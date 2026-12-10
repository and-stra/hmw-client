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
    [int]$Edge = 2,
    # icon-scale.csv written by render-hmw-icons.ps1: checks drawnPx against the class target
    [string]$Scale = "",
    [double]$Tolerance = 0.10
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
if ($cut.Count) { "cut: " + ($cut -join ", ") }

# Part 4 proof: our icon pixel length vs the model length, per class, against the class ratio.
if ($Scale) {
    if (-not (Test-Path $Scale)) { throw "no scale record: $Scale" }
    $scaleRows = Import-Csv $Scale
    $bad = @(); $table = @()
    foreach ($r in $scaleRows) {
        if (-not $r.targetPx -or [double]::Parse($r.targetPx, [Globalization.CultureInfo]::InvariantCulture) -le 0) { continue }
        $drawn = [double]::Parse($r.drawnPx, [Globalization.CultureInfo]::InvariantCulture)
        $target = [double]::Parse($r.targetPx, [Globalization.CultureInfo]::InvariantCulture)
        $len = [double]::Parse($r.worldLength, [Globalization.CultureInfo]::InvariantCulture)
        $ratio = $drawn / $target
        $ok = [math]::Abs(1.0 - $ratio) -le $Tolerance
        $table += [pscustomobject]@{ ref = $r.ref; klass = $r.klass; worldLength = $r.worldLength
                                     unitsPerPx = $r.unitsPerPx; targetPx = $r.targetPx
                                     drawnPx = $r.drawnPx; ratio = [math]::Round($ratio, 3)
                                     result = if ($ok) { "ok" } else { "OFF" } }
        if (-not $ok) { $bad += $r.ref }
    }
    $table | Sort-Object klass, ref | Format-Table -AutoSize
    "scale: {0} icons, off by more than {1:P0}: {2}" -f $table.Count, $Tolerance, $bad.Count
    if ($bad.Count) { "off: " + ($bad -join ", ") }
    $byClass = $table | Group-Object klass | ForEach-Object {
        $pairs = $_.Group | ForEach-Object { [double]::Parse($_.worldLength, [Globalization.CultureInfo]::InvariantCulture) / [double]::Parse($_.drawnPx, [Globalization.CultureInfo]::InvariantCulture) }
        [pscustomobject]@{ klass = $_.Name; icons = $_.Count
                           unitsPerPx = [math]::Round((($pairs | Measure-Object -Average).Average), 4)
                           min = [math]::Round(($pairs | Measure-Object -Minimum).Minimum, 4)
                           max = [math]::Round(($pairs | Measure-Object -Maximum).Maximum, 4) }
    }
    "per class (units per icon pixel, measured from the drawn width):"
    $byClass | Format-Table -AutoSize
}

if ($cut.Count) { "cut: " + ($cut -join ", "); }
if ($cut.Count -or ($bad -and $bad.Count)) { exit 1 }