# contact sheet: crop the preview area of every png in a folder, label it, 4 per row
param([string]$Dir, [string]$Out, [int]$Cols = 4)
Add-Type -AssemblyName System.Drawing
$files = @(Get-ChildItem $Dir -Filter *.png | Where-Object { $_.Name -notlike 'sheet*' } | Sort-Object Name)
$cw = 460; $ch = 250
$rows = [Math]::Ceiling($files.Count / $Cols)
$bmp = New-Object System.Drawing.Bitmap ($cw * $Cols), ($ch * $rows)
$gr = [System.Drawing.Graphics]::FromImage($bmp)
$gr.Clear([System.Drawing.Color]::Black)
$font = New-Object System.Drawing.Font 'Arial', 13, ([System.Drawing.FontStyle]::Bold)
for ($i = 0; $i -lt $files.Count; $i++) {
    $img = [System.Drawing.Image]::FromFile($files[$i].FullName)
    $sx = [int]($img.Width * 0.36); $sy = [int]($img.Height * 0.25); $sw = [int]($img.Width * 0.46); $sh = [int]($img.Height * 0.55)
    $x = ($i % $Cols) * $cw; $y = [Math]::Floor($i / $Cols) * $ch
    $gr.DrawImage($img, (New-Object System.Drawing.Rectangle $x, $y, $cw, ($ch - 22)), (New-Object System.Drawing.Rectangle $sx, $sy, $sw, $sh), [System.Drawing.GraphicsUnit]::Pixel)
    $gr.DrawString(($files[$i].BaseName -replace '^(Primary|Secondary)-', ''), $font, [System.Drawing.Brushes]::Yellow, $x + 4, $y + $ch - 22)
    $img.Dispose()
}
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
$gr.Dispose(); $bmp.Dispose()
$Out
