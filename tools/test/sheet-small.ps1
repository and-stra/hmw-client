# contact sheet (small): the lower middle of each 1st person shot, scaled down, saved as JPEG so it
# can be looked at in one go.   sheet-small.ps1 -Dir <shots> -Out <jpg> [-Cols 4] [-Filter *.png]
param([string]$Dir, [string]$Out, [int]$Cols = 4, [string]$Filter = "*.png", [int]$Cw = 380, [int]$Ch = 250)
Add-Type -AssemblyName System.Drawing
$files = @(Get-ChildItem $Dir -Filter $Filter | Where-Object { $_.Name -notlike 'sheet*' } | Sort-Object Name)
if ($files.Count -eq 0) { throw "no pictures in $Dir" }
$rows = [Math]::Ceiling($files.Count / $Cols)
$bmp = New-Object System.Drawing.Bitmap ($Cw * $Cols), ($Ch * $rows)
$gr = [System.Drawing.Graphics]::FromImage($bmp)
$gr.Clear([System.Drawing.Color]::Black)
$gr.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
$font = New-Object System.Drawing.Font 'Arial', 11, ([System.Drawing.FontStyle]::Bold)
for ($i = 0; $i -lt $files.Count; $i++) {
    $img = [System.Drawing.Image]::FromFile($files[$i].FullName)
    $sx = [int]($img.Width * 0.40); $sy = [int]($img.Height * 0.40)
    $sw = [int]($img.Width * 0.60); $sh = [int]($img.Height * 0.60)
    $x = ($i % $Cols) * $Cw; $y = [Math]::Floor($i / $Cols) * $Ch
    $gr.DrawImage($img, (New-Object System.Drawing.Rectangle $x, $y, $Cw, ($Ch - 18)), (New-Object System.Drawing.Rectangle $sx, $sy, $sw, $sh), [System.Drawing.GraphicsUnit]::Pixel)
    $gr.DrawString($files[$i].BaseName, $font, [System.Drawing.Brushes]::Yellow, $x + 3, $y + $Ch - 18)
    $img.Dispose()
}
$codec = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' }
$ep = New-Object System.Drawing.Imaging.EncoderParameters 1
$ep.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter ([System.Drawing.Imaging.Encoder]::Quality), 82
$bmp.Save($Out, $codec, $ep)
$gr.Dispose(); $bmp.Dispose()
"$Out ($($files.Count) shots)"
