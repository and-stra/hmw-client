# Renders handoff\ERA-MENU-PREVIEW.png: the main menu as the era selector draws it, both looks side
# by side (SIDE, era-mw2, 24 Dec 2026).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\era-mw2\make-menu-preview.ps1
#
# It is a mock-up, not a screenshot: this branch never starts the game (only MAIN does). Everything
# in it comes from files in this branch - the two logo plates (assets\ui\era\images), the era colours
# (data\mwx\eras\mw2.json, and MWR's H1 menu green from ui\lui\cod.dec.lua Colors.mw1_green), the
# plate layout and the hint text of data\mwx\ui_scripts\era_select\__init__.lua, and the stock main
# menu's button list (ui\lui\mp_menus\s1mpmainmenu.dec.lua:264-297).
param(
    [string]$OutFile = 'F:\hmw-workspace\handoff\ERA-MENU-PREVIEW.png'
)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing

$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$imgDir = Join-Path $repo 'assets\ui\era\images'

$eras = @(
    @{ key = 'mwr'; name = 'MODERN WARFARE REMASTERED'; accent = @(0.27, 0.65, 0.32)
       dim = @(0.15, 0.36, 0.18); bg = @(0.07, 0.10, 0.11); logo = 'mwx_era_logo_mwr.png' },
    @{ key = 'mw2'; name = 'MODERN WARFARE 2'; accent = @(0.55, 0.66, 0.24)
       dim = @(0.32, 0.39, 0.14); bg = @(0.05, 0.06, 0.05); logo = 'mwx_era_logo_mw2.png' }
)

function ToColor([double[]]$rgb, [int]$alpha = 255) {
    return [System.Drawing.Color]::FromArgb($alpha,
        [int]([math]::Round($rgb[0] * 255)),
        [int]([math]::Round($rgb[1] * 255)),
        [int]([math]::Round($rgb[2] * 255)))
}

$w = 1600; $h = 900
$bmp = New-Object System.Drawing.Bitmap($w, $h)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
$g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit

$titleFont = New-Object System.Drawing.Font('Arial', 15, [System.Drawing.FontStyle]::Bold)
$buttonFont = New-Object System.Drawing.Font('Arial', 20, [System.Drawing.FontStyle]::Bold)
$smallFont = New-Object System.Drawing.Font('Arial', 12, [System.Drawing.FontStyle]::Regular)
$capFont = New-Object System.Drawing.Font('Arial', 13, [System.Drawing.FontStyle]::Bold)

$buttons = @('PLAY ONLINE', 'BARRACKS', 'CREATE A CLASS', 'OPTIONS')
$panelW = [int]($w / 2)

for ($i = 0; $i -lt 2; $i++) {
    $era = $eras[$i]
    $x0 = $i * $panelW
    $accent = ToColor $era.accent
    $dim = ToColor $era.dim
    $bg = ToColor $era.bg

    # background: era colour, darker to the right like H1's own menu vignette
    $rect = New-Object System.Drawing.Rectangle($x0, 0, $panelW, $h)
    $bgDark = ToColor @(($era.bg[0] * 0.4), ($era.bg[1] * 0.4), ($era.bg[2] * 0.4))
    $brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rect, $bg, $bgDark, 0)
    $g.FillRectangle($brush, $rect)
    $brush.Dispose()

    # era label at the top
    $g.DrawString(('era = ' + $era.key), $capFont, (New-Object System.Drawing.SolidBrush($accent)),
        ($x0 + 28), 24)

    # the menu list (stock H1 order)
    $y = 120
    for ($b = 0; $b -lt $buttons.Count; $b++) {
        $bw = 380; $bh = 44
        if ($b -eq 0) {
            $hi = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(60, $accent))
            $g.FillRectangle($hi, ($x0 + 24), $y, $bw, $bh)
            $hi.Dispose()
            $g.DrawRectangle((New-Object System.Drawing.Pen($accent, 2)), ($x0 + 24), $y, $bw, $bh)
        }
        $g.DrawString($buttons[$b], $buttonFont,
            (New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(235, 235, 235))),
            ($x0 + 40), ($y + 8))
        $y += 62
    }

    # the era plate (era_select: back, accent line, logo, hint)
    $px = $x0 + 24; $py = $h - 210; $pw = 560; $ph = 150
    $plate = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(150, 0, 0, 0))
    $g.FillRectangle($plate, $px, $py, $pw, $ph)
    $plate.Dispose()
    $g.FillRectangle((New-Object System.Drawing.SolidBrush($accent)), $px + 4, ($py + 4), ($pw - 8), 3)
    $logoPath = Join-Path $imgDir $era.logo
    if (Test-Path $logoPath) {
        $logo = [System.Drawing.Image]::FromFile($logoPath)
        $lw = 400; $lh = [int]($lw * $logo.Height / $logo.Width)
        $g.DrawImage($logo, ($px + 20), ($py + 14), $lw, $lh)
        $logo.Dispose()
    } else {
        # no logo asset: the selector draws the era name as the title instead
        $g.DrawString($era.name, $titleFont, (New-Object System.Drawing.SolidBrush($dim)),
            ($px + 22), ($py + 40))
    }
    $g.DrawString('LB / RB   or   Q / E    era', $smallFont,
        (New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(160, 255, 255, 255))),
        ($px + 22), ($py + 122))
}

# divider + caption
$g.DrawLine((New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb(90, 255, 255, 255), 1)),
    $panelW, 0, $panelW, $h)
$g.DrawString('mock-up from this branch (no game start on era-mw2): assets\ui\era logos, eras\mw2.json colours, era_select layout',
    $smallFont, (New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(150, 255, 255, 255))),
    20, ($h - 26))

$g.Dispose()
$dir = Split-Path $OutFile -Parent
if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
$bmp.Save($OutFile, [System.Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
Write-Host ("wrote {0}" -f $OutFile)
