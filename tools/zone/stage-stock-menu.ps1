#Requires -Version 5.1
<#
    stage-stock-menu.ps1 - stage the stock patch-zone menu art that HMW's rebuilt zones drop.

        powershell -File tools\zone\stage-stock-menu.ps1            # stage what is missing
        powershell -File tools\zone\stage-stock-menu.ps1 -Force     # dump everything again

    PT-FIX round 2 (10 Dec): HMW's hmw_patch_common_mp / hmw_patch_ui_mp replace the stock
    patch_common_mp / patch_ui_mp (fastfiles.cpp overrides them), and HMW's rebuild does not carry
    the stock menu art: the personalisation screen asked for 300 char_h1_camo_*_col images and the
    depot cards for 41 materials that no loaded zone had (mwx-logs\missing-assets.log, 387 rows).

    The list is `zone_source\stock-menu-stage.txt` (one `type,name` per line, generated from the
    missing-asset log against the zone listings; images from patch_common_mp, materials from
    patch_ui_mp). Each asset is dumped with `dumpasset` (which also writes its techset state), then
    copied into work\stage\stock_menu for the repack.ps1 part `stock_menu` (mwx_ui). Adding only.
#>
param(
    [string]$GameDir = '',
    [string]$List = '',
    [string]$StageDir = '',
    [switch]$Force
)
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$pathsFile = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\paths.json'
$doc = if (Test-Path $pathsFile) { Get-Content $pathsFile -Raw | ConvertFrom-Json } else { $null }
$game = if ($GameDir) { $GameDir } elseif ($doc.games.mwr_hmw) { $doc.games.mwr_hmw } else { 'F:\games\Call of Duty Modern Warfare Remastered' }
$stage = if ($StageDir) { $StageDir } elseif ($doc.zones.stage) { Join-Path $doc.zones.stage 'stock_menu' } else { Join-Path $game 'stage\stock_menu' }
$list = if ($List) { $List } else { Join-Path $game 'zone_source\stock-menu-stage.txt' }
$tool = Join-Path $game 'x64zt.exe'
if (-not (Test-Path $tool)) { throw "x64zt not found: $tool" }
if (-not (Test-Path $list)) { throw "list not found: $list (see the header)" }

$work = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\work\stock-menu-dump'
New-Item -ItemType Directory -Force -Path $stage | Out-Null
New-Item -ItemType Directory -Force -Path $work | Out-Null

$rows = @(Get-Content $list | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
$staged = 0; $skipped = 0; $failed = @()
foreach ($row in $rows) {
    $pair = $row -split ',', 2
    $type = $pair[0].Trim(); $name = $pair[1].Trim()
    # images live in patch_common_mp, the depot/card materials in patch_ui_mp
    $zone = if ($type -eq 'material') { 'patch_ui_mp' } else { 'patch_common_mp' }
    $dir = switch ($type) { 'image' { 'images' } 'material' { 'materials' } default { $null } }
    if (-not $dir) { continue }
    $ext = if ($type -eq 'image') { '.h1Image' } else { '.json' }
    $dst = Join-Path $stage "$dir\$name$ext"
    if (-not $Force -and (Test-Path $dst)) { $skipped++; continue }

    Remove-Item (Join-Path $work 'dump') -Recurse -Force -ErrorAction SilentlyContinue
    Push-Location $work
    try { $out = & $tool -game h1 dumpasset $type $name $zone 2>&1 | Select-Object -Last 1 } finally { Pop-Location }
    if ($out -notmatch 'dumped to') { $failed += $row; continue }

    New-Item -ItemType Directory -Force -Path (Join-Path $stage $dir) | Out-Null
    Copy-Item (Join-Path $work "dump\assets\$dir\$name$ext") $dst -Force
    $techsets = Join-Path $work 'dump\assets\techsets'
    if (Test-Path $techsets) {
        Copy-Item $techsets (Join-Path $stage 'techsets') -Recurse -Force
    }
    $staged++
}
Write-Host "[stock-menu] staged $staged, $skipped already there, $($failed.Count) failed"
if ($failed.Count) { $failed | ForEach-Object { Write-Host "  failed: $_" }; exit 1 }
