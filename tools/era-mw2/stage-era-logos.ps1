# Era logo plate for the mwx_ui zone (SIDE, era-mw2, 24 Dec 2026, v11).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\era-mw2\stage-era-logos.ps1
#       -> writes assets\ui\era\images\mwx_era_logo_mw2.png + materials\*.json + rows.txt (repo only)
#   powershell ... stage-era-logos.ps1 -Stage
#       -> the same, and copies them into <GAME>\stage\mwx_ui (the part `loadscreens` of mwx_ui)
#
# Only a worker with the game folder may use -Stage; SIDE is read-only there (AGENTS.md). ZONES then
# runs tools\zone\repack.ps1 -Zone mwx_ui to build the zone.
#
# v11: MWR uses the real stock logo `h1_logo_mw_medium` (ui_mp.zone, drawn by the stock main menu,
# ui\lui\mp_menus\s1mpmainmenu.dec.lua:246) - no plate of ours. MW2: no wordmark exists in HMW's or
# our zones (checked every asset listing; only `mw2_main_background`, and that one sits in
# common_ignore), so the MW2 plate is our own plain title (ERA-SPLIT E3 allows that). White text on
# transparent; LUI does not tint it, the era accent tints the menu itself.
param(
    [string]$GameDir = 'F:\games\Call of Duty Modern Warfare Remastered',
    [switch]$Stage
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$outDir = Join-Path $repo 'assets\ui\era'
$imgDir = Join-Path $outDir 'images'
$matDir = Join-Path $outDir 'materials'
New-Item -ItemType Directory -Force $imgDir, $matDir | Out-Null

function New-Plate {
    param([string]$Name, [string]$Line1, [string]$Line2)
    $w = 1024; $h = 256
    $bmp = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $white = [System.Drawing.Brushes]::White
    $fmt = New-Object System.Drawing.StringFormat
    $fmt.Alignment = [System.Drawing.StringAlignment]::Center
    $fmt.LineAlignment = [System.Drawing.StringAlignment]::Center
    $rect1 = New-Object System.Drawing.RectangleF(0, 28, $w, 120)
    $rect2 = New-Object System.Drawing.RectangleF(0, 140, $w, 80)
    $font1 = New-Object System.Drawing.Font('Arial', 62, [System.Drawing.FontStyle]::Bold)
    $font2 = New-Object System.Drawing.Font('Arial', 34, [System.Drawing.FontStyle]::Bold)
    $g.DrawString($Line1, $font1, $white, $rect1, $fmt)
    $g.DrawString($Line2, $font2, $white, $rect2, $fmt)
    $g.Dispose()
    $path = Join-Path $imgDir ($Name + '.png')
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    return $path
}

function New-Material {
    param([string]$Name)
    # same shape as the mwx_ui loadscreen materials (2d technique, colorMap semantic 0)
    $material = [ordered]@{
        name                      = $Name
        'techniqueSet->name'      = '2d'
        gameFlags                 = 0
        sortKey                   = 60
        renderFlags               = 0
        textureAtlasRowCount      = 1
        textureAtlasColumnCount   = 1
        textureAtlasFrameBlend    = 0
        textureAtlasAsArray       = 0
        surfaceTypeBits           = 0
        cameraRegion              = 12
        materialType              = 0
        assetFlags                = 0
        constantTable             = $null
        textureTable              = @(
            [ordered]@{
                image = $Name; semantic = 0; samplerState = 226
                lastCharacter = 112; firstCharacter = 99; typeHash = 2695565377
            }
        )
        subMaterials              = $null
    }
    $path = Join-Path $matDir ($Name + '.json')
    ($material | ConvertTo-Json -Depth 8) | Set-Content -Path $path -Encoding UTF8
    return $path
}

$plates = @(
    @{ name = 'mwx_era_logo_mw2'; line1 = 'MODERN WARFARE 2'; line2 = 'MULTIPLAYER' }
)
$rows = New-Object System.Collections.Generic.List[string]
foreach ($p in $plates) {
    $img = New-Plate -Name $p.name -Line1 $p.line1 -Line2 $p.line2
    $mat = New-Material -Name $p.name
    $rows.Add("image,$($p.name)")
    $rows.Add("material,$($p.name)")
    Write-Host ("wrote {0} and {1}" -f $img, $mat)
}
$rows | Set-Content -Path (Join-Path $outDir 'rows.txt') -Encoding UTF8

if ($Stage) {
    $stage = Join-Path $GameDir 'stage\mwx_ui'
    if (-not (Test-Path $GameDir)) { throw "game folder $GameDir not found" }
    New-Item -ItemType Directory -Force (Join-Path $stage 'images'), (Join-Path $stage 'materials') | Out-Null
    foreach ($p in $plates) {
        Copy-Item (Join-Path $imgDir ($p.name + '.png')) (Join-Path $stage ('images\' + $p.name + '.png')) -Force
        Copy-Item (Join-Path $matDir ($p.name + '.json')) (Join-Path $stage ('materials\' + $p.name + '.json')) -Force
    }
    # rows.txt is additive: the part keeps whatever it already lists
    $stageRows = Join-Path $stage 'rows.txt'
    $existing = @()
    if (Test-Path $stageRows) { $existing = Get-Content $stageRows }
    foreach ($r in $rows) { if ($existing -notcontains $r) { $existing += $r } }
    $existing | Set-Content -Path $stageRows -Encoding UTF8
    Write-Host ("staged into {0} - ZONES: repack.ps1 -Zone mwx_ui -NoDump" -f $stage)
} else {
    Write-Host ("staged in the repo only: {0} (use -Stage with the game folder, ZONES builds)" -f $outDir)
}
