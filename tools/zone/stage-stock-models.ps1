#Requires -Version 5.1
<#
    stage-stock-models.ps1 - stage stock MWR transient gun models (with their materials and streamed
    images) as a dump source for repack.ps1 / transients.py.

        powershell -File tools\zone\stage-stock-models.ps1                 # the default zone list
        powershell -File tools\zone\stage-stock-models.ps1 -Zones mp_vm_aprsmg_base_tr,...

    Why (6 Dec 2026): some MWR DLC weapon defs name a different model than the one the stock game
    shows. The furniture kit's "base" row (mp/furniturekits/base.csv) is the real body; the def's
    gunModel is a placeholder (Fang 45 def -> the Skorpion wpn_h1_smg_vz61_*, S-TAC def -> the
    M40A3 wpn_h1_sni_m40a3_*, whose built-in scope plus the S-TAC scope attachment drew two
    scopes). The real models are only in the stock transient zones (mp_vm/mp_wm_<ref>_base_tr), and
    their materials and textures are in the stock patch_common_mp, which is not loaded in a match.

    What it does, per zone:
      1. x64zt dumpzone <zone> (into GAME\dump\weapon_models, flat) unless already dumped
      2. copies the zone's xmodel/xsurface files into WORK\dump\mwr_stock_models
      3. for every material the zone references (not the *_wet_* ones, no def uses the wet models):
         copies its JSON from GAME\dump\patch_common_mp and dumps each of its textures that
         patch_common_mp has with `x64zt dumpasset image <name> patch_common_mp -dump_streamed_image`
         (the zone dump only has 270-byte stream headers)
      4. writes WORK\dump\mwr_stock_models\mwr_stock_models.csv (built material/image/model rows,
         techsets as references)
    repack.ps1's part `mwr_stock_models` builds it into mwx_weapons; transients.csv points the gun
    at it (`zone` = mwr_stock_models), so the models stream from our transient and the materials
    stay resident. Re-run after changing the zone list. Nothing is deleted.
#>
[CmdletBinding()]
param(
    [string[]]$Zones = @('mp_vm_aprsmg_base_tr', 'mp_wm_aprsmg_base_tr', 'mp_vm_junsnp_base_tr', 'mp_wm_junsnp_base_tr'),
    # extra stock materials to stage (referenced by stock models we already build elsewhere)
    [string[]]$ExtraMaterials = @('m/mtl_wpn_h1_asl_bos14_sling_camo'),
    # materials a loaded zone already has and whose techset our zone cannot build (x64zt: "stateinfo
    # for techset ... missing"): kept as references
    [string[]]$ReferenceMaterials = @('m/mtl_wpn_h1_shared_lens'),
    [string]$GameDir = '',
    [string]$Source = 'mwr_stock_models'
)
$ErrorActionPreference = 'Stop'

$paths = Get-Content 'F:\hmw-workspace\paths.json' -Raw | ConvertFrom-Json
$game = if ($GameDir) { $GameDir } else { $paths.games.mwr_hmw }
$dumpRoot = if ($paths.zones -and $paths.zones.dump) { $paths.zones.dump } else { 'F:\hmw-workspace\work\dump' }
$tool = Join-Path $game 'x64zt.exe'
$flat = Join-Path $game 'dump\weapon_models'
$common = Join-Path $game 'dump\patch_common_mp'
$assets = Join-Path $game 'dump\assets\streamed_images'
$out = Join-Path $dumpRoot $Source

function Say([string]$t) { Write-Host "[stage-stock-models] $t" }
function Invoke-Zt([string[]]$arguments)
{
    Push-Location $game
    try { & $tool @arguments *> $null; if ($LASTEXITCODE -ne 0) { throw "x64zt $($arguments -join ' ') failed ($LASTEXITCODE)" } }
    finally { Pop-Location }
}

if (-not (Test-Path (Join-Path $common 'materials'))) { throw "no patch_common_mp dump at $common (x64zt dumpzone patch_common_mp)" }
foreach ($d in 'xmodel', 'xsurface', 'materials', 'streamed_images') { New-Item -ItemType Directory -Force -Path (Join-Path $out $d) | Out-Null }

$rows = New-Object System.Collections.Generic.List[string]
$materials = New-Object System.Collections.Generic.HashSet[string]
$techsets = New-Object System.Collections.Generic.HashSet[string]
foreach ($m in $ExtraMaterials) { [void]$materials.Add($m) }

foreach ($zone in $Zones)
{
    $csv = Join-Path $flat "$zone.csv"
    if (-not (Test-Path $csv)) { Say "dump $zone"; Invoke-Zt @('dumpzone', $zone, '-dump_streamed_image') }
    foreach ($line in Get-Content $csv)
    {
        $p = $line.Split(',')
        switch ($p[0])
        {
            'xmodel' {
                Copy-Item (Join-Path $flat "xmodel\$($p[1]).xmb") (Join-Path $out 'xmodel') -Force
                $rows.Add("xmodel,$($p[1])")
            }
            'xmodelsurfs' {
                Copy-Item (Join-Path $flat "xsurface\$($p[1]).xsb") (Join-Path $out 'xsurface') -Force
                $rows.Add("xmodelsurfs,$($p[1])")
            }
            'material' { if ($p[2] -notmatch '_wet_') { [void]$materials.Add($p[2]) } }
            'techset' { [void]$techsets.Add($p[2]) }
        }
    }
}

$images = New-Object System.Collections.Generic.HashSet[string]
foreach ($m in $materials)
{
    if ($ReferenceMaterials -contains $m) { $rows.Add("material,,$m"); continue }
    $src = Join-Path $common ("materials\" + $m + '.json')
    if (-not (Test-Path $src)) { Say "material $m not in patch_common_mp, left as a reference"; $rows.Add("material,,$m"); continue }
    $dst = Join-Path $out ("materials\" + $m + '.json')
    New-Item -ItemType Directory -Force -Path (Split-Path $dst) | Out-Null
    Copy-Item $src $dst -Force
    $rows.Add("material,$m")
    $json = Get-Content $src -Raw | ConvertFrom-Json
    foreach ($t in $json.textureTable) { if ($t.image) { [void]$images.Add($t.image) } }
}

$dumped = 0
foreach ($img in $images)
{
    # only textures patch_common_mp carries; shared ones (camo_nml, envbrdflut, ...) are in loaded zones
    if (-not (Test-Path (Join-Path $common "images\$img.h1Image"))) { continue }
    $have = Get-ChildItem (Join-Path $out 'streamed_images') -Filter "$img*" -ErrorAction SilentlyContinue
    if (-not $have)
    {
        Invoke-Zt @('dumpasset', 'image', $img, 'patch_common_mp', '-dump_streamed_image')
        $files = @(Get-ChildItem $assets -File | Where-Object { $_.Name -eq "$img.h1Image" -or $_.Name -like "${img}_stream*" })
        if ($files.Count -eq 0) { throw "dumpasset image $img wrote nothing to $assets" }
        $files | Copy-Item -Destination (Join-Path $out 'streamed_images') -Force
        $dumped++
    }
    $rows.Add("image,$img")
}

foreach ($t in $techsets) { $rows.Insert(0, "techset,,$t") }
$csvOut = Join-Path $out "$Source.csv"
[IO.File]::WriteAllLines($csvOut, [string[]]($rows | Select-Object -Unique))
Say ("{0}: {1} rows ({2} materials, {3} images, {4} newly dumped) -> {5}" -f $Source, ($rows | Select-Object -Unique).Count, $materials.Count, $images.Count, $dumped, $csvOut)
