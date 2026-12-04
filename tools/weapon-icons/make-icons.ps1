# QUEUE-19 part 9 icons: render the AW crossbow CAC/header/HUD icons with hmw-workbench and
# write them (plus their 2d materials) into the aw_crossbow part source.
#
#   powershell -File tools\weapon-icons\make-icons.ps1 [-Workbench <exe>] [-Dump <dir>] [-DryRun]
#
# The workbench renders the world model on a transparent background (no grid). The crossbow's
# albedo is almost black, so the render is gamma-lifted (0.45) and trimmed/centred like the stock
# MWR CAC icons (the R700/Dragunov rows are bright side-on renders, gun pointing left).
# tools\zone\repack.ps1 lists these images/materials (aw_crossbow part 'extra' rows) and points
# the weapon def's hudIcon/killIcon at them.
param(
    [string]$Workbench = "F:\hmw-workbench\build\bin\Release\hmw-workbench.exe",
    [string]$Dump = "F:\games\Call of Duty Modern Warfare Remastered\dump\hmw_aw_weapons",
    [string]$Weapon = "iw5_exocrossbow_mp",
    [double]$Gamma = 0.45,
    [switch]$DryRun
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

$sizes = [ordered]@{
    "wpn_iw5_exocrossbow_icon_cac"    = @(512, 256)
    "wpn_iw5_exocrossbow_icon_header" = @(512, 256)
    "wpn_iw5_exocrossbow_icon_hud"    = @(256, 128)
}

$tmp = Join-Path $env:TEMP "mwx-crossbow-icon"
New-Item -ItemType Directory -Force -Path $tmp | Out-Null

# one high-res render, then downscale each target (a single camera/framing for all three)
$raw = Join-Path $tmp "raw.png"
& $Workbench -screenshot $raw -weapon $Weapon -world -view orbit -nogrid -alpha `
    -width 1024 -height 512 -yaw 90 -pitch 9 -dist 58 -fov 30 -light 1.5 | Out-Null
if (-not (Test-Path $raw)) { throw "workbench render failed: $raw" }

function Get-ContentBounds([System.Drawing.Bitmap]$img) {
    $minX = $img.Width; $minY = $img.Height; $maxX = -1; $maxY = -1
    for ($y = 0; $y -lt $img.Height; $y++) {
        for ($x = 0; $x -lt $img.Width; $x++) {
            if ($img.GetPixel($x, $y).A -gt 8) {
                if ($x -lt $minX) { $minX = $x }
                if ($x -gt $maxX) { $maxX = $x }
                if ($y -lt $minY) { $minY = $y }
                if ($y -gt $maxY) { $maxY = $y }
            }
        }
    }
    if ($maxX -lt 0) { throw "render has no opaque pixels" }
    return @($minX, $minY, ($maxX - $minX + 1), ($maxY - $minY + 1))
}

# gamma LUT (RGB only, alpha untouched)
$lut = New-Object 'byte[]' 256
for ($i = 0; $i -lt 256; $i++) {
    $lut[$i] = [byte][math]::Min(255, [math]::Round([math]::Pow($i / 255.0, $Gamma) * 255.0))
}

$src = New-Object System.Drawing.Bitmap $raw
$b = Get-ContentBounds $src
$contentW = $b[2]
$contentH = $b[3]

foreach ($name in $sizes.Keys) {
    $w = [int]$sizes[$name][0]
    $h = [int]$sizes[$name][1]
    $padX = [int]($w * 0.04)
    $padY = [int]($h * 0.04)
    $scale = [math]::Min(($w - 2 * $padX) / $contentW, ($h - 2 * $padY) / $contentH)
    $drawW = [int]($contentW * $scale)
    $drawH = [int]($contentH * $scale)
    $dstX = [int](($w - $drawW) / 2)
    $dstY = [int](($h - $drawH) / 2)

    $canvas = New-Object System.Drawing.Bitmap ([int]$w), ([int]$h)
    $g = [System.Drawing.Graphics]::FromImage($canvas)
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    # gamma-lifted copy of the content box
    $lifted = New-Object System.Drawing.Bitmap ([int]$contentW), ([int]$contentH)
    for ($y = 0; $y -lt $contentH; $y++) {
        for ($x = 0; $x -lt $contentW; $x++) {
            $c = $src.GetPixel($b[0] + $x, $b[1] + $y)
            $lifted.SetPixel($x, $y, [System.Drawing.Color]::FromArgb($c.A, $lut[$c.R], $lut[$c.G], $lut[$c.B]))
        }
    }
    $g.DrawImage($lifted,
        (New-Object System.Drawing.Rectangle $dstX, $dstY, $drawW, $drawH),
        (New-Object System.Drawing.Rectangle 0, 0, $contentW, $contentH),
        [System.Drawing.GraphicsUnit]::Pixel)
    $g.Dispose()
    $lifted.Dispose()

    $out = Join-Path (Join-Path $Dump "images") ($name + ".png")
    if (-not $DryRun) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $out) | Out-Null
        $canvas.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
    }
    $canvas.Dispose()
    Write-Host ("icon {0}: {1}x{2} -> {3}" -f $name, $w, $h, $out)
}

# 2d materials: the AW crossbow's own HUD icon material (2d_s1, one image) with the new image name
$template = Join-Path (Join-Path $Dump "materials") "hud_icon_exocrossbow.json"
if (-not (Test-Path $template)) { throw "material template missing: $template" }
$text = [IO.File]::ReadAllText($template)
foreach ($name in $sizes.Keys) {
    $json = $text.Replace('"name": "hud_icon_exocrossbow"', ('"name": "' + $name + '"'))
    # the image field of the texture table (the only image reference in the template)
    $json = [regex]::Replace($json, '"image":\s*"[^"]*"', ('"image": "' + $name + '"'), 1)
    $out = Join-Path (Join-Path $Dump "materials") ($name + ".json")
    if (-not $DryRun) { [IO.File]::WriteAllText($out, $json, (New-Object System.Text.UTF8Encoding($false))) }
    Write-Host ("material {0}: {1}" -f $name, $out)
}

$src.Dispose()
"icons written to $Dump"
