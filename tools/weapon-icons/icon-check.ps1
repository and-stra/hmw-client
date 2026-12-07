# icon-check.ps1 - cut-off / framing check for the rendered CAC icons.
#
#   powershell -File tools\weapon-icons\icon-check.ps1 [-Dir F:\hmw-workspace\work\icons] [-Edge 2]
#
# The user's rule (7 Dec 2026): a model must never touch the outer edge of the icon (the .44
# Magnum's barrel was cut at the left). For every <image>.png it reports the leftmost/rightmost/
# top/bottom opaque pixel and the content box, and flags an icon whose opaque pixels reach into the
# outer <Edge> columns/rows. Exit 1 when something is cut.
param(
    [string]$Dir = "F:\hmw-workspace\work\icons",
    [int]$Edge = 2
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

function Get-AlphaBox([System.Drawing.Bitmap]$src) {
    $rect = New-Object System.Drawing.Rectangle 0, 0, $src.Width, $src.Height
    $data = $src.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly,
                          [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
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

$cut = @()
$rows = @()
foreach ($file in (Get-ChildItem $Dir -Filter *.png | Where-Object { $_.Name -ne "sheet.png" })) {
    $bitmap = New-Object System.Drawing.Bitmap $file.FullName
    $box = Get-AlphaBox $bitmap
    if (-not $box) {
        $rows += [pscustomobject]@{ icon = $file.BaseName; result = "EMPTY" }
        $bitmap.Dispose()
        $cut += $file.BaseName
        continue
    }
    $touch = $box.X -lt $Edge -or $box.Y -lt $Edge -or
             ($box.X + $box.Width) -gt ($bitmap.Width - $Edge) -or
             ($box.Y + $box.Height) -gt ($bitmap.Height - $Edge)
    $rows += [pscustomobject]@{ icon = $file.BaseName
                                result = if ($touch) { "CUT" } else { "ok" }
                                box = "{0},{1} {2}x{3}" -f $box.X, $box.Y, $box.Width, $box.Height
                                canvas = "{0}x{1}" -f $bitmap.Width, $bitmap.Height
                                left = $box.X; right = $bitmap.Width - ($box.X + $box.Width) }
    if ($touch) { $cut += $file.BaseName }
    $bitmap.Dispose()
}

$rows | Sort-Object result, icon | Format-Table -AutoSize
"icons: {0}, cut/empty: {1}" -f $rows.Count, $cut.Count
if ($cut.Count) { "cut: " + ($cut -join ", "); exit 1 }