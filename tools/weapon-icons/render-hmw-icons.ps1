# Re-render HMW CAC weapon icons in the MWR style (user, 7 Dec: some HMW icons are MW2/MW3 icons with
# another camera angle than MWR's). Same pipeline as make-icons.ps1 (workbench -icon, trim to the alpha
# box, pad to 512x256, TGA for x64-zt + PNG for review); the output keeps the icon IMAGE's name, so the
# zone build replaces the image the HMW material already uses (repack.ps1 $ICON_IMAGES).
#
#   powershell -File tools\weapon-icons\render-hmw-icons.ps1 [-Only h2_mp7,h2_aac] [-Sheet]
#
# -List: lines "<weapon ref>=<icon image name>" (weapon def = <ref>_mp, world model).
param(
    [string]$Workbench = "F:\hmw-workbench\build\bin\Release\hmw-workbench.exe",
    [string]$List = (Join-Path $PSScriptRoot "hmw-icons.txt"),
    [string]$OutDir = "F:\hmw-workspace\work\icons",
    # per-gun exposure + per-class frame fill from work\p2\icon-calibrate.ps1 (PARALLEL-2 F1/F3):
    # columns ref, gain (linear exposure factor), classFill (bbox width / canvas width)
    [string]$Plan = "",
    [string[]]$Only = @(),
    [double]$Margin = 0.008,
    [int]$Width = 512,
    [int]$Height = 256,
    [switch]$Sheet
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

# exposure/fill plan (F1: match the stock icon's mean luma, clamp +-30 %; F3: match the stock fill)
$gainOf = @{}
$fillOf = @{}
if ($Plan -and (Test-Path $Plan)) {
    foreach ($p in (Import-Csv $Plan)) {
        # Export-Csv writes the decimal comma of this PC; parse it explicitly (InvariantCulture
        # would read 0,7 as 7)
        if ($p.gain) { $gainOf[$p.ref] = [double]($p.gain -replace ",", ".") }
        if ($p.classFill) { $fillOf[$p.klass] = [double]($p.classFill -replace ",", ".") }
    }
    "plan: $Plan ($($gainOf.Count) exposures, $($fillOf.Count) class fills)"
}

# sRGB 0..255 -> linear, scaled, back to sRGB 0..255 (one LUT per gain, so the pixel loop stays fast)
function New-ExposureLut([double]$gain) {
    $lut = New-Object 'byte[]' 256
    for ($i = 0; $i -lt 256; $i++) {
        $v = $i / 255.0
        $lin = if ($v -le 0.04045) { $v / 12.92 } else { [math]::Pow(($v + 0.055) / 1.055, 2.4) }
        $lin = [math]::Min(1.0, $lin * $gain)
        $s = if ($lin -le 0.0031308) { 12.92 * $lin } else { 1.055 * [math]::Pow($lin, 1.0 / 2.4) - 0.055 }
        $lut[$i] = [byte][math]::Round([math]::Max(0.0, [math]::Min(1.0, $s)) * 255.0)
    }
    return $lut
}

function Set-Exposure([System.Drawing.Bitmap]$bitmap, [double]$gain) {
    if ([math]::Abs($gain - 1.0) -lt 0.001) { return }
    $lut = New-ExposureLut $gain
    $rect = New-Object System.Drawing.Rectangle 0, 0, $bitmap.Width, $bitmap.Height
    $data = $bitmap.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadWrite,
                             [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $bytes = New-Object 'byte[]' ($data.Stride * $bitmap.Height)
    [Runtime.InteropServices.Marshal]::Copy($data.Scan0, $bytes, 0, $bytes.Length)
    for ($i = 0; $i -lt $bytes.Length; $i += 4) {
        if ($bytes[$i + 3] -eq 0) { continue }
        $bytes[$i] = $lut[$bytes[$i]]
        $bytes[$i + 1] = $lut[$bytes[$i + 1]]
        $bytes[$i + 2] = $lut[$bytes[$i + 2]]
    }
    [Runtime.InteropServices.Marshal]::Copy($bytes, 0, $data.Scan0, $bytes.Length)
    $bitmap.UnlockBits($data)
}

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
    $rect = New-Object System.Drawing.Rectangle 0, 0, $bitmap.Width, $bitmap.Height
    $data = $bitmap.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $pixels = New-Object 'byte[]' ($bitmap.Width * $bitmap.Height * 4)
    for ($y = 0; $y -lt $bitmap.Height; $y++) {
        [Runtime.InteropServices.Marshal]::Copy([IntPtr]($data.Scan0.ToInt64() + $y * $data.Stride), $pixels, $y * $bitmap.Width * 4, $bitmap.Width * 4)
    }
    $bitmap.UnlockBits($data)
    $stream = [IO.File]::Create($path)
    $stream.Write($header, 0, 18)
    $stream.Write($pixels, 0, $pixels.Length)
    $stream.Dispose()
}

function Get-AlphaBox([System.Drawing.Bitmap]$src) {
    $rect = New-Object System.Drawing.Rectangle 0, 0, $src.Width, $src.Height
    $data = $src.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $bytes = New-Object 'byte[]' ($data.Stride * $src.Height)
    [Runtime.InteropServices.Marshal]::Copy($data.Scan0, $bytes, 0, $bytes.Length)
    $src.UnlockBits($data)
    $minX = $src.Width; $minY = $src.Height; $maxX = -1; $maxY = -1
    for ($y = 0; $y -lt $src.Height; $y++) {
        $row = $y * $data.Stride
        for ($x = 0; $x -lt $src.Width; $x++) {
            if ($bytes[$row + $x * 4 + 3] -gt 8) {
                if ($x -lt $minX) { $minX = $x }
                if ($x -gt $maxX) { $maxX = $x }
                if ($y -lt $minY) { $minY = $y }
                if ($y -gt $maxY) { $maxY = $y }
            }
        }
    }
    if ($maxX -lt 0) { return $null }
    return New-Object System.Drawing.Rectangle $minX, $minY, ($maxX - $minX + 1), ($maxY - $minY + 1)
}

$Only = @($Only | ForEach-Object { $_.Split(",") } | Where-Object { $_ })   # powershell -File passes "a,b" as one string

# Part 4 (user, 7 Dec 2026): one scale per class instead of fill-to-box, so a short gun stays
# short and our icons line up with the stock MWR ones. World units per icon pixel, calibrated on
# the stock MWR icons: asl_ak47 506 px for a 0.91 m rifle (~1.78 mm/px), smg_mp5 400 px for the
# 0.68 m MP5 (~1.70), sni_dragunov 507 px for the 1.22 m SVD (~2.41) and pst_m9 251 px on its
# 256-wide canvas for the 0.217 m M9 (~0.86 = the same slot drawn at 2x). Canvas per class as the
# stock art uses it: secondaries 256x256, everything else 512x256.
$CLASS_UNITS_PER_PX = @{
    rifle    = 0.070
    smg      = 0.067
    shotgun  = 0.070
    lmg      = 0.070
    sniper   = 0.095
    launcher = 0.070
    sidearm  = 0.034
    melee    = 0.030
}
$CLASS_CANVAS = @{
    sidearm = @(256, 256)
    melee   = @(512, 512)
}
function Get-ClassOf([string]$name) {
    if ($name.StartsWith("pistol_")) { return "sidearm" }
    return "rifle"
}

New-Item -ItemType Directory -Force $OutDir | Out-Null
$tmp = Join-Path $env:TEMP "mwx-hmw-icons"
$done = New-Object System.Collections.Generic.List[object]
$scaleRecord = New-Object System.Collections.Generic.List[object]
foreach ($line in (Get-Content $List | Where-Object { $_.Trim() -and -not $_.StartsWith("#") })) {
    $fields = $line.Split("=")
    $ref = $fields[0]; $image = $fields[1]
    # optional third field: the CAC class, so a pistol is not drawn at rifle scale
    $class = if ($fields.Count -ge 3 -and $fields[2]) { $fields[2].Trim() } else { Get-ClassOf $image }
    $canvasW = $Width; $canvasH = $Height
    if ($CLASS_CANVAS.ContainsKey($class)) { $canvasW = $CLASS_CANVAS[$class][0]; $canvasH = $CLASS_CANVAS[$class][1] }
    if ($Only.Count -and $ref -notin $Only) { continue }
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    New-Item -ItemType Directory -Force $tmp | Out-Null
    # one 3x render (same framing as the icon set: margin 1.5), trimmed and downscaled below -> sharp
    $render = Join-Path $tmp ($ref + "_mp_icon_big.png")
    $log = & $Workbench -screenshot $render -weapon ($ref + "_mp") -world -icon -icon-margin 1.5 -alpha `
        -width ($canvasW * 3) -height ($canvasH * 3) 2>&1 | Out-String
    if (-not (Test-Path $render)) { Write-Warning "$ref : workbench rendered nothing"; continue }

    $src = New-Object System.Drawing.Bitmap $render
    # F1: per-gun exposure from the calibration plan (linear light, +-30 %)
    if ($gainOf.ContainsKey($ref)) { Set-Exposure $src $gainOf[$ref] }
    $box = Get-AlphaBox $src
    if (-not $box) { $src.Dispose(); Write-Warning "$ref : empty render"; continue }
    $padX = [int]($canvasW * $Margin); $padY = [int]($canvasH * $Margin)
    # The icon set sits slightly low, but never flush with an edge: the extra downward shift is
    # taken out of the available height, so the bottom keeps its margin too (user, 7 Dec: the
    # .44 Magnum's barrel was cut at the left).
    $shiftY = 0   # centred like the stock MWR art (user: same anchor)
    $availH = $canvasH - 2 * $padY - $shiftY
    # All sizes below are in the 3x render's pixels; the box and the draw rect are 3x, the canvas is
    # 1x, so the source box maps onto a rect 3x smaller.
    $scaleMax = [math]::Min((($canvasW - 2 * $padX) * 3.0) / $box.Width,
                            ($availH * 3.0) / $box.Height)
    # the class scale: the model's world length (from the render's camera line) at units-per-pixel
    $scale = $scaleMax
    $half = [regex]::Match($log, "half \(([-\d.]+) ([-\d.]+) ([-\d.]+)\)")
    if ($half.Success) {
        $worldLength = 2.0 * [double]::Parse($half.Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture)
        $unitsPerPx = $CLASS_UNITS_PER_PX[$class]
        if (-not $unitsPerPx) { $unitsPerPx = 0.0 }
        if ($worldLength -gt 0.1 -and $unitsPerPx -gt 0) {
            $targetPx3 = ($worldLength / $unitsPerPx) * 3.0
            $scale = [math]::Min($scaleMax, $targetPx3 / $box.Width)
        }
    } else {
        Write-Warning "$ref : no camera line, using fill-to-box"
    }
    # F3 (PARALLEL-2): the class scale keeps the relative gun sizes, but a gun that ends up smaller
    # than the stock art in the same class grows to the class fill (bbox width / canvas width) -
    # never more than scaleMax, so nothing is cropped.
    if ($fillOf.ContainsKey($class) -and $fillOf[$class] -gt 0) {
        $fillScale = ($fillOf[$class] * $canvasW * 3.0) / $box.Width
        $scale = [math]::Min($scaleMax, [math]::Max($scale, $fillScale))
    }
    $drawW3 = [int]($box.Width * $scale); $drawH3 = [int]($box.Height * $scale)
    $drawW = [int]($drawW3 / 3); $drawH = [int]($drawH3 / 3)
    $dstX = [int](($canvasW - $drawW) / 2)
    $dstY = [int]($padY + ($availH - $drawH) / 2 + $shiftY)

    $canvas = New-Object System.Drawing.Bitmap $canvasW, $canvasH
    $g = [System.Drawing.Graphics]::FromImage($canvas)
    $g.Clear([System.Drawing.Color]::Transparent)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.DrawImage($src, (New-Object System.Drawing.Rectangle $dstX, $dstY, $drawW, $drawH), $box, [System.Drawing.GraphicsUnit]::Pixel)
    $g.Dispose(); $src.Dispose()

    Write-Tga $canvas (Join-Path $OutDir ($image + ".tga"))
    $png = Join-Path $OutDir ($image + ".png")
    $canvas.Save($png, [System.Drawing.Imaging.ImageFormat]::Png)
    $canvas.Dispose()
    $done.Add([pscustomobject]@{ ref = $ref; image = $image; png = $png })
    # scale record for icon-check.ps1: the model's world length, the class target and what was drawn
    $worldLength = 0.0
    if ($half.Success) { $worldLength = 2.0 * [double]::Parse($half.Groups[1].Value, [Globalization.CultureInfo]::InvariantCulture) }
    $unitsPerPx = $CLASS_UNITS_PER_PX[$class]
    if (-not $unitsPerPx) { $unitsPerPx = 0.0 }
    $targetPx = 0
    if ($worldLength -gt 0.1 -and $unitsPerPx -gt 0) { $targetPx = [math]::Round($worldLength / $unitsPerPx, 1) }
    $canvasText = "{0}x{1}" -f $canvasW, $canvasH
    $scaleRecord.Add([pscustomobject]@{
        ref = $ref; image = $image; klass = $class
        worldLength = [math]::Round($worldLength, 2).ToString([Globalization.CultureInfo]::InvariantCulture)
        unitsPerPx = $unitsPerPx.ToString([Globalization.CultureInfo]::InvariantCulture)
        targetPx = $targetPx.ToString([Globalization.CultureInfo]::InvariantCulture)
        drawnPx = [math]::Round($drawW, 1).ToString([Globalization.CultureInfo]::InvariantCulture)
        fillPct = [math]::Round(100.0 * $drawW / $canvasW, 1).ToString([Globalization.CultureInfo]::InvariantCulture)
        gain = $(if ($gainOf.ContainsKey($ref)) { $gainOf[$ref].ToString([Globalization.CultureInfo]::InvariantCulture) } else { "1" })
        canvas = $canvasText
    })
    Write-Host ("{0} -> {1} ({2}x{3} content)" -f $ref, $image, $box.Width, $box.Height)
}

if ($scaleRecord.Count) {
    $scalePath = Join-Path $OutDir "icon-scale.csv"
    $scaleRecord | Export-Csv -Path $scalePath -NoTypeInformation -Encoding UTF8
    "scale record: $scalePath ($($scaleRecord.Count) icons)"
}

if ($Sheet -and $done.Count) {
    $cols = 4; $cw = 384; $ch = 192 + 20
    $rows = [math]::Ceiling($done.Count / $cols)
    $bmp = New-Object System.Drawing.Bitmap ($cols * $cw), ($rows * $ch + 30)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear([System.Drawing.Color]::FromArgb(30, 31, 34))
    $font = New-Object System.Drawing.Font "Segoe UI", 10
    $g.DrawString("HMW icons re-rendered (workbench icon mode, MWR style)", (New-Object System.Drawing.Font "Segoe UI", 12, ([System.Drawing.FontStyle]::Bold)), [System.Drawing.Brushes]::White, 6, 4)
    for ($i = 0; $i -lt $done.Count; $i++) {
        $x = ($i % $cols) * $cw; $y = 30 + [math]::Floor($i / $cols) * $ch
        $img = [System.Drawing.Image]::FromFile($done[$i].png)
        $g.DrawImage($img, $x, $y, $cw, 192)
        $img.Dispose()
        $g.DrawString($done[$i].ref, $font, [System.Drawing.Brushes]::Gainsboro, $x + 4, $y + 192)
    }
    $g.Dispose()
    $sheetPath = Join-Path $OutDir "sheet.png"
    $bmp.Save($sheetPath, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    "sheet: $sheetPath"
}
