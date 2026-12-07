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
    [string[]]$Only = @(),
    [double]$Margin = 0.01,
    [int]$Width = 512,
    [int]$Height = 256,
    [switch]$Sheet
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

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
New-Item -ItemType Directory -Force $OutDir | Out-Null
$tmp = Join-Path $env:TEMP "mwx-hmw-icons"
$done = New-Object System.Collections.Generic.List[object]
foreach ($line in (Get-Content $List | Where-Object { $_.Trim() -and -not $_.StartsWith("#") })) {
    $ref, $image = $line.Split("=")
    if ($Only.Count -and $ref -notin $Only) { continue }
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    New-Item -ItemType Directory -Force $tmp | Out-Null
    # one 3x render (same framing as the icon set: margin 1.5), trimmed and downscaled below -> sharp
    $render = Join-Path $tmp ($ref + "_mp_icon_big.png")
    & $Workbench -screenshot $render -weapon ($ref + "_mp") -world -icon -icon-margin 1.5 -alpha `
        -width ($Width * 3) -height ($Height * 3) | Out-Null
    if (-not (Test-Path $render)) { Write-Warning "$ref : workbench rendered nothing"; continue }

    $src = New-Object System.Drawing.Bitmap $render
    $box = Get-AlphaBox $src
    if (-not $box) { $src.Dispose(); Write-Warning "$ref : empty render"; continue }
    $padX = [int]($Width * $Margin); $padY = [int]($Height * $Margin)
    $scale = [math]::Min(($Width - 2 * $padX) / $box.Width, ($Height - 2 * $padY) / $box.Height)
    $drawW = [int]($box.Width * $scale); $drawH = [int]($box.Height * $scale)
    $dstX = [int](($Width - $drawW) / 2)
    $dstY = [math]::Min([int](($Height - $drawH) / 2) + [int]($Height * 0.04), $Height - $drawH)

    $canvas = New-Object System.Drawing.Bitmap $Width, $Height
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
    Write-Host ("{0} -> {1} ({2}x{3} content)" -f $ref, $image, $box.Width, $box.Height)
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
