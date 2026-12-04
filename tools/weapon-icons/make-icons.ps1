# QUEUE-19 part 9 icons: render the CAC/header/HUD icons with hmw-workbench's icon mode and write
# them (plus their 2d materials) into the aw_crossbow part source.
#
#   powershell -File tools\weapon-icons\make-icons.ps1 [-Weapon iw5_exocrossbow_mp] [-Dump <dir>]
#
# The workbench `-icon` command renders the studio icon (linear HDR, three lights, ACES tonemap,
# sRGB, 4x supersampled) as TGA + PNG. This script trims each render to its alpha box, pads it to
# the MWR icon sizes with a small margin, writes <name>_icon_{cac,header,hud}.tga (32-bit BGRA,
# top-left origin - x64-zt reads TGA without WIC/COM) + .png (review) into the dump's images\ and
# the three 2d materials into the dump's materials\.
# tools\zone\repack.ps1 lists them as the aw_crossbow part's `extra` rows.
param(
    [string]$Workbench = "F:\hmw-workbench\build\bin\Release\hmw-workbench.exe",
    [string]$Dump = "F:\games\Call of Duty Modern Warfare Remastered\dump\hmw_aw_weapons",
    [string]$Weapon = "iw5_exocrossbow_mp",
    [string]$Prefix = "wpn_iw5_exocrossbow",
    [double]$Margin = 0.01,
    [switch]$DryRun
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

$sizes = [ordered]@{
    "cac"    = @(512, 256)
    "header" = @(512, 256)
    "hud"    = @(256, 128)
}

$tmp = Join-Path $env:TEMP "mwx-icon-render"
if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

& $Workbench -icon -weapon $Weapon -world -out $tmp | Out-Null
$rendered = Get-ChildItem $tmp -Filter "*.png"
if ($rendered.Count -eq 0) { throw "workbench rendered no icons into $tmp" }

function Write-Tga([System.Drawing.Bitmap]$bitmap, [string]$path) {
    # uncompressed 32-bit BGRA, image type 2, top-left origin + 8 alpha bits (0x28)
    $header = New-Object 'byte[]' 18
    $header[2] = 2
    $header[12] = [byte]($bitmap.Width -band 0xFF)
    $header[13] = [byte](($bitmap.Width -shr 8) -band 0xFF)
    $header[14] = [byte]($bitmap.Height -band 0xFF)
    $header[15] = [byte](($bitmap.Height -shr 8) -band 0xFF)
    $header[16] = 32
    $header[17] = 0x28
    $pixels = New-Object 'byte[]' ($bitmap.Width * $bitmap.Height * 4)
    $i = 0
    for ($y = 0; $y -lt $bitmap.Height; $y++) {
        for ($x = 0; $x -lt $bitmap.Width; $x++) {
            $c = $bitmap.GetPixel($x, $y)
            $pixels[$i++] = $c.B
            $pixels[$i++] = $c.G
            $pixels[$i++] = $c.R
            $pixels[$i++] = $c.A
        }
    }
    $stream = [IO.File]::Create($path)
    $stream.Write($header, 0, 18)
    $stream.Write($pixels, 0, $pixels.Length)
    $stream.Dispose()
}

foreach ($kind in $sizes.Keys) {
    $w = [int]$sizes[$kind][0]
    $h = [int]$sizes[$kind][1]
    $render = Join-Path $tmp ("{0}_icon_{1}.png" -f $Weapon, $kind)
    if (-not (Test-Path $render)) { throw "missing render $render" }

    $src = New-Object System.Drawing.Bitmap $render
    $minX = $src.Width; $minY = $src.Height; $maxX = -1; $maxY = -1
    for ($y = 0; $y -lt $src.Height; $y++) {
        for ($x = 0; $x -lt $src.Width; $x++) {
            if ($src.GetPixel($x, $y).A -gt 8) {
                if ($x -lt $minX) { $minX = $x }
                if ($x -gt $maxX) { $maxX = $x }
                if ($y -lt $minY) { $minY = $y }
                if ($y -gt $maxY) { $maxY = $y }
            }
        }
    }
    if ($maxX -lt 0) { throw "no opaque pixels in $render" }
    $contentW = $maxX - $minX + 1
    $contentH = $maxY - $minY + 1
    $padX = [int]($w * $Margin)
    $padY = [int]($h * $Margin)
    $scale = [math]::Min(($w - 2 * $padX) / $contentW, ($h - 2 * $padY) / $contentH)
    $drawW = [int]($contentW * $scale)
    $drawH = [int]($contentH * $scale)
    $dstX = [int](($w - $drawW) / 2)
    $dstY = [int](($h - $drawH) / 2) + [int]($h * 0.04)

    $canvas = New-Object System.Drawing.Bitmap ([int]$w), ([int]$h)
    $graphics = [System.Drawing.Graphics]::FromImage($canvas)
    $graphics.Clear([System.Drawing.Color]::Transparent)
    $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $graphics.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $graphics.DrawImage($src,
        (New-Object System.Drawing.Rectangle $dstX, $dstY, $drawW, $drawH),
        (New-Object System.Drawing.Rectangle $minX, $minY, $contentW, $contentH),
        [System.Drawing.GraphicsUnit]::Pixel)
    $graphics.Dispose()

    $name = "{0}_icon_{1}" -f $Prefix, $kind
    $images = Join-Path $Dump "images"
    if (-not $DryRun) {
        New-Item -ItemType Directory -Force -Path $images | Out-Null
        Write-Tga $canvas (Join-Path $images ($name + ".tga"))
        $canvas.Save((Join-Path $images ($name + ".png")), [System.Drawing.Imaging.ImageFormat]::Png)
    }
    Write-Host ("icon {0}: {1}x{2} from {3} (content {4}x{5})" -f $name, $w, $h, $render, $contentW, $contentH)
    $canvas.Dispose()
    $src.Dispose()
}

# 2d materials: the AW crossbow's own HUD icon material (2d_s1, one image) with the new image name
$template = Join-Path (Join-Path $Dump "materials") "hud_icon_exocrossbow.json"
if (-not (Test-Path $template)) { throw "material template missing: $template" }
$text = [IO.File]::ReadAllText($template)
foreach ($kind in $sizes.Keys) {
    $name = "{0}_icon_{1}" -f $Prefix, $kind
    $json = $text.Replace('"name": "hud_icon_exocrossbow"', ('"name": "' + $name + '"'))
    $json = [regex]::Replace($json, '"image":\s*"[^"]*"', ('"image": "' + $name + '"'), 1)
    $out = Join-Path (Join-Path $Dump "materials") ($name + ".json")
    if (-not $DryRun) { [IO.File]::WriteAllText($out, $json, (New-Object System.Text.UTF8Encoding($false))) }
    Write-Host ("material {0}: {1}" -f $name, $out)
}

"icons written to $Dump"
