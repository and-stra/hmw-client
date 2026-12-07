# Q20 2e: rebuild the q20_mwx part manifest with its surface rows and make sure every LOD0 surface
# file is in the part source.
#
# The repack builds a part from its manifest (work\dump\q20_mwx\q20_mwx.csv). A manifest with only
# `xmodel` rows builds the models without their surfaces: the game then draws the missing-model
# plane (the h2 guns, 7 Dec). Each .xmb carries its LOD0 surface name; copy that .xsb from the dumps
# and list it as `xmodelsurfs,<name>`.
param(
    [string]$DumpRoot = "F:\hmw-workspace\work\dump",
    [string]$Dst = "F:\hmw-workspace\work\dump\q20_mwx"
)
$ErrorActionPreference = "Stop"
$surfaceDirs = @(
    (Join-Path $DumpRoot 'weapon_models\xsurface'),
    (Join-Path $DumpRoot 'q20_stock\xsurface'),
    (Join-Path $DumpRoot 'hmw_ar1\xsurface'),
    (Join-Path $DumpRoot 'hmw_nightshade\xsurface'),
    (Join-Path $DumpRoot 'hmw_shotgun\xsurface'),
    (Join-Path $DumpRoot 'hmw_mwr_weapons\xsurface'),
    (Join-Path $DumpRoot 'mwr_stock_models\xsurface'),
    (Join-Path $DumpRoot 'hmw_smg\xsurface')
) | Where-Object { Test-Path $_ }
$dstSurf = Join-Path $Dst 'xsurface'
New-Item -ItemType Directory -Force -Path $dstSurf | Out-Null

$rows = New-Object System.Collections.Generic.List[string]
$missing = New-Object System.Collections.Generic.List[string]
$copied = 0
foreach ($file in (Get-ChildItem (Join-Path $Dst 'xmodel') -Filter *.xmb | Sort-Object Name)) {
    $rows.Add("xmodel,$($file.BaseName)")
    $text = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($file.FullName))
    $surfaces = [regex]::Matches($text, '[a-z0-9_]{6,}') | ForEach-Object { $_.Value } |
        Sort-Object -Unique |
        Where-Object { $_ -match '_lod[a-z0-9]*\d+$' -or $_ -match '^[0-9a-f]{8}_[0-9a-f]{8}_\d{3}$' }
    foreach ($s in $surfaces) {
        $rows.Add("xmodelsurfs,$s")
        $target = Join-Path $dstSurf "$s.xsb"
        if (Test-Path $target) { continue }
        $src = $null
        foreach ($d in $surfaceDirs) {
            $candidate = Join-Path $d "$s.xsb"
            if (Test-Path $candidate) { $src = $candidate; break }
        }
        if ($src) { Copy-Item $src $target; $copied++ }
        else { $missing.Add("$($file.BaseName): $s") }
    }
}
Set-Content (Join-Path $Dst 'q20_mwx.csv') -Value $rows -Encoding ASCII
"manifest: $($rows.Count) rows ($((@($rows | Where-Object { $_ -like 'xmodel,*' })).Count) models, $((@($rows | Where-Object { $_ -like 'xmodelsurfs,*' })).Count) surfaces), $copied surface file(s) copied"
if ($missing.Count) { "MISSING surface file(s):"; $missing | ForEach-Object { "  $_" } }
