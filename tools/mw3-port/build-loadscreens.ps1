# MW3 ports: real loadscreen zones + sharp map-select images (CF3-UI C2/C3)
#
#   powershell -File tools\mw3-port\build-loadscreens.ps1
#   powershell -File tools\mw3-port\build-loadscreens.ps1 -Maps "mp_carbon mp_village"
#   powershell -File tools\mw3-port\build-loadscreens.ps1 -StageOnly
#
# For every MW3 port map (the 24 MP maps in tools\mw3-port\mw3_maps.txt - the same list as
# data\mwx\ui_scripts\mw3_maps\__init__.lua):
#   1. extracts images\loadscreen_mp_<map>.iwi from MW3's main\iw_*.iwd into work\stage\mwx_ui
#      (image + 2d material loadscreen_mp_<map> + loadscreen_mp_<map>_vote) - the next
#      tools\zone\repack.ps1 -Zone mwx_ui -NoDump builds them into the UI zone;
#   2. builds the per-map <map>_load zone (the in-match loading screen: $levelbriefing /
#      $levelbriefingcrossfade + loadscreen_mp_<map>) the same way tools\aw-port\port-map.ps1 does,
#      with the image straight from the MW3 iwd (x64-zt reads IW5 .iwi, see gfx_image::parse_custom);
#   3. points the arena's mapimage at loadscreen_mp_<map> (high-res) instead of preview_mp_<map>
#      (the low-res card) in both the deployed usermap arena and the repo template.
#
# Everything stays on F:. The staged images are game-derived and are not in the repo.
param(
    [string[]]$Maps = @(),
    [string]$GameDir = 'F:\games\Call of Duty Modern Warfare Remastered',
    [string]$Mw3 = 'F:\games\mw3-run',
    [string]$Stage = 'F:\hmw-workspace\work\stage\mwx_ui',
    [string]$X64ZT = 'F:\games\Call of Duty Modern Warfare Remastered\x64zt.exe',
    [switch]$StageOnly
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$allMaps = @(
    'mp_hillside_ss', 'mp_aground_ss', 'mp_boardwalk', 'mp_burn_ss', 'mp_cement',
    'mp_crosswalk_ss', 'mp_italy', 'mp_meteora', 'mp_moab', 'mp_morningwood',
    'mp_nola', 'mp_overwatch', 'mp_park', 'mp_qadeem', 'mp_restrepo_ss',
    'mp_roughneck', 'mp_shipbreaker', 'mp_six_ss', 'mp_terminal_cls',
    'mp_carbon', 'mp_exchange', 'mp_interchange', 'mp_radar', 'mp_village'
)
$list = @($Maps | ForEach-Object { $_ -split '[,\s]+' } | Where-Object { $_ })
if ($list.Count -eq 0) { $list = $allMaps }

Add-Type -AssemblyName System.IO.Compression.FileSystem
$template = @'
{
    "name": "%NAME%",
    "techniqueSet->name": "2d",
    "gameFlags": 0,
    "sortKey": 60,
    "renderFlags": 0,
    "textureAtlasRowCount": 1,
    "textureAtlasColumnCount": 1,
    "textureAtlasFrameBlend": 0,
    "textureAtlasAsArray": 0,
    "surfaceTypeBits": 0,
    "cameraRegion": 12,
    "materialType": 0,
    "assetFlags": 0,
    "constantTable": null,
    "textureTable": [
        {
            "image": "%IMAGE%",
            "semantic": 0,
            "samplerState": 226,
            "lastCharacter": 112,
            "firstCharacter": 99,
            "typeHash": 2695565377
        }
    ],
    "subMaterials": null
}
'@
$reference = Join-Path $GameDir 'dump\mp_spark_load'
if (-not (Test-Path $reference)) { throw "no loadscreen reference $reference" }
New-Item -ItemType Directory -Force (Join-Path $Stage 'images'), (Join-Path $Stage 'materials') | Out-Null

# index MW3 iwd entries once: images/loadscreen_mp_<map>.iwi -> (iwd path, entry name)
$wanted = @{}
foreach ($m in $allMaps) { $wanted["images/loadscreen_$m.iwi"] = $m }
$found = @{}
foreach ($iwd in (Get-ChildItem (Join-Path $Mw3 'main') -Filter 'iw_*.iwd' | Sort-Object Name)) {
    $zip = [IO.Compression.ZipFile]::OpenRead($iwd.FullName)
    try {
        foreach ($e in $zip.Entries) {
            $key = $e.FullName.ToLowerInvariant()
            if ($wanted.ContainsKey($key) -and -not $found.ContainsKey($wanted[$key])) {
                $found[$wanted[$key]] = [pscustomobject]@{ iwd = $iwd.FullName; entry = $e.FullName }
            }
        }
    } finally { $zip.Dispose() }
}

$stageOk = 0
foreach ($m in $list) {
    if (-not $found.ContainsKey($m)) { throw "no loadscreen image for $m in MW3 main\iw_*.iwd" }
    $img = "loadscreen_$m"
    $dst = Join-Path $Stage "images\$img.iwi"
    $zip = [IO.Compression.ZipFile]::OpenRead($found[$m].iwd)
    try {
        $e = $zip.GetEntry($found[$m].entry)
        [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $dst, $true)
    } finally { $zip.Dispose() }
    [IO.File]::WriteAllText((Join-Path $Stage "materials\$img.json"), $template.Replace('%NAME%', $img).Replace('%IMAGE%', $img), (New-Object System.Text.UTF8Encoding($false)))
    $voteImg = "preview_${m}_vote"
    if (Test-Path (Join-Path $Stage "images\$voteImg.iwi")) {
        [IO.File]::WriteAllText((Join-Path $Stage "materials\${img}_vote.json"), $template.Replace('%NAME%', "${img}_vote").Replace('%IMAGE%', $voteImg), (New-Object System.Text.UTF8Encoding($false)))
    } else {
        Write-Warning "no $voteImg.iwi in stage - vote material skipped for $m"
    }
    $stageOk++
}
"staged $stageOk loadscreen image(s) + materials into $Stage"

# arena mapimage -> loadscreen_mp_<map> (deployed + repo templates)
$arenaChanged = 0
foreach ($m in $list) {
    foreach ($arena in @((Join-Path $GameDir "hmw-usermaps\$m\$m.arena"), (Join-Path $PSScriptRoot "templates\$m.arena"))) {
        if (-not (Test-Path $arena)) { continue }
        $text = [IO.File]::ReadAllText($arena)
        if ($text -notmatch ("mapimage\s+`"preview_$([regex]::Escape($m))`"")) { continue }
        $text = $text -replace ("mapimage\s+`"preview_$([regex]::Escape($m))`""), ("mapimage    `"loadscreen_$m`"")
        [IO.File]::WriteAllText($arena, $text, (New-Object System.Text.UTF8Encoding($false)))
        $arenaChanged++
    }
}
"arena mapimage updated: $arenaChanged file(s)"
if ($StageOnly) { return }

# build one <map>_load zone per map
$built = 0
foreach ($m in $list) {
    $img = "loadscreen_$m"
    $load = Join-Path $GameDir "zonetool\${m}_load"
    New-Item -ItemType Directory -Force "$load\images", "$load\materials", "$load\techsets" | Out-Null
    Copy-Item (Join-Path $Stage "images\$img.iwi") (Join-Path $load "images\$img.iwi") -Force
    foreach ($n in @('$levelbriefing', '$levelbriefingcrossfade')) {
        $c = Get-Content (Join-Path $reference "materials\$n.json") -Raw
        $c = $c -replace '"image": "[^"]+"', "`"image`": `"$img`""
        [IO.File]::WriteAllText((Join-Path $load "materials\$n.json"), $c, (New-Object System.Text.UTF8Encoding($false)))
    }
    Get-ChildItem (Join-Path $reference 'techsets') -Recurse -File | ForEach-Object {
        $rel = $_.FullName.Substring((Join-Path $reference 'techsets').Length).TrimStart('\')
        $dst = Join-Path "$load\techsets" $rel
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dst) | Out-Null
        Copy-Item $_.FullName $dst -Force
    }
    @('techset,,2d', 'material,,$victorybackdrop', 'material,,$defeatbackdrop', "image,$img",
        'material,$levelbriefing', 'material,$levelbriefingcrossfade') |
        Set-Content -Path (Join-Path $GameDir "zone_source\${m}_load.csv") -Encoding UTF8
    Push-Location $GameDir
    try {
        $out = & $X64ZT buildzone "${m}_load" 2>&1
        if ($LASTEXITCODE -ne 0) { throw "buildzone ${m}_load failed ($LASTEXITCODE): $($out | Select-Object -Last 5)" }
        $verify = & $X64ZT verifyzone "${m}_load" 2>&1
        if (($verify -join "`n") -notmatch 'passed') { throw "verifyzone ${m}_load failed: $($verify | Select-Object -Last 5)" }
    } finally { Pop-Location }
    $ff = Join-Path $GameDir "zone\${m}_load.ff"
    if (-not (Test-Path $ff)) { throw "buildzone wrote no $ff" }
    $target = Join-Path $GameDir "hmw-usermaps\$m\${m}_load.ff"
    Copy-Item $ff $target -Force
    Remove-Item $ff -Force
    "built ${m}_load.ff -> $target ($((Get-Item $target).Length) B)"
    $built++
}
"built $built load zone(s)"
