# contact sheet for in-match first person shots: the weapon sits in the lower middle/right of the
# screen, so crop that area and label each picture 3 per row.
param([string]$Dir, [string]$Out, [int]$Cols = 3, [string]$Filter = "*.png")
Add-Type -AssemblyName System.Drawing
$files = @(Get-ChildItem $Dir -Filter $Filter | Where-Object { $_.Name -notlike 'sheet*' } | Sort-Object Name)
if ($files.Count -eq 0) { throw "no pictures in $Dir" }
$cw = 620; $ch = 400
$rows = [Math]::Ceiling($files.Count / $Cols)
$bmp = New-Object System.Drawing.Bitmap ($cw * $Cols), ($ch * $rows)
$gr = [System.Drawing.Graphics]::FromImage($bmp)
$gr.Clear([System.Drawing.Color]::Black)
$font = New-Object System.Drawing.Font 'Arial', 15, ([System.Drawing.FontStyle]::Bold)
for ($i = 0; $i -lt $files.Count; $i++) {
    $img = [System.Drawing.Image]::FromFile($files[$i].FullName)
    $sx = [int]($img.Width * 0.42); $sy = [int]($img.Height * 0.42)
    $sw = [int]($img.Width * 0.58); $sh = [int]($img.Height * 0.58)
    $x = ($i % $Cols) * $cw; $y = [Math]::Floor($i / $Cols) * $ch
    $gr.DrawImage($img, (New-Object System.Drawing.Rectangle $x, $y, $cw, ($ch - 26)), (New-Object System.Drawing.Rectangle $sx, $sy, $sw, $sh), [System.Drawing.GraphicsUnit]::Pixel)
    $gr.DrawString($files[$i].BaseName, $font, [System.Drawing.Brushes]::Yellow, $x + 4, $y + $ch - 26)
    $img.Dispose()
}
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
$gr.Dispose(); $bmp.Dispose()
$Out
