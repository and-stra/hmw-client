# icon-calibrate.ps1 (PARALLEL-2 F1/F3) - measure every rendered icon against the stock art of the
# same gun and write the correction plan render-hmw-icons.ps1 applies.
#
#   powershell -File work\p2\icon-calibrate.ps1 [-Plan <csv>]
#
# For each row of tools\weapon-icons\icons-all.txt:
#   - stock file: work\icons-all\current\<image>.png, else current\h1_weaponicons_<gun>.png
#   - mean luma of the solid content (alpha > 200) and of all covered pixels (alpha > 8)
#   - bbox width/height as a fraction of the canvas
# The gain (F1) is the exposure factor that makes the render's mean luma (alpha > 8, the number in
# calibration-stats.csv) equal the stock icon's, solved in linear light and clamped to 0.7..1.3.
# Guns without stock art take the median gain of their class. The fill (F3) is the median stock
# bbox-width fraction of the class.
param(
    [string]$List = (Join-Path $PSScriptRoot "icons-all.txt"),
    [string]$Icons = "F:\hmw-workspace\work\icons-all",
    [string]$Out = "F:\hmw-workspace\work\p2",
    [string]$Plan = "F:\hmw-workspace\work\p2\calibration-plan.csv"
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

function Get-Stats([string]$path) {
    $bmp = New-Object System.Drawing.Bitmap $path
    $rect = New-Object System.Drawing.Rectangle 0, 0, $bmp.Width, $bmp.Height
    $data = $bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly,
                          [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $bytes = New-Object 'byte[]' ($data.Stride * $bmp.Height)
    [Runtime.InteropServices.Marshal]::Copy($data.Scan0, $bytes, 0, $bytes.Length)
    $bmp.UnlockBits($data)
    $w = $bmp.Width; $h = $bmp.Height
    $bmp.Dispose()
    $minX = $w; $minY = $h; $maxX = -1; $maxY = -1
    $sum8 = 0.0; $n8 = 0; $sum200 = 0.0; $n200 = 0; $bright = 0
    for ($y = 0; $y -lt $h; $y++) {
        $row = $y * $data.Stride
        for ($x = 0; $x -lt $w; $x++) {
            $a = $bytes[$row + $x * 4 + 3]
            if ($a -le 8) { continue }
            if ($x -lt $minX) { $minX = $x }
            if ($x -gt $maxX) { $maxX = $x }
            if ($y -lt $minY) { $minY = $y }
            if ($y -gt $maxY) { $maxY = $y }
            $b = $bytes[$row + $x * 4] / 255.0
            $g = $bytes[$row + $x * 4 + 1] / 255.0
            $r = $bytes[$row + $x * 4 + 2] / 255.0
            $l = 0.2126 * $r + 0.7152 * $g + 0.0722 * $b
            $sum8 += $l; $n8++
            if ($a -gt 200) { $sum200 += $l; $n200++; if ($l -gt 0.85) { $bright++ } }
        }
    }
    if ($maxX -lt 0) { return $null }
    [pscustomobject]@{
        w = $w; h = $h
        bboxW = $maxX - $minX + 1; bboxH = $maxY - $minY + 1
        bboxWFrac = [math]::Round(($maxX - $minX + 1) / $w, 4)
        bboxHFrac = [math]::Round(($maxY - $minY + 1) / $h, 4)
        meanL8 = [math]::Round($sum8 / [math]::Max($n8, 1), 4)
        meanL200 = [math]::Round($sum200 / [math]::Max($n200, 1), 4)
        brightFrac = [math]::Round($bright / [math]::Max($n200, 1), 4)
    }
}

# mean luma (sRGB, per pixel) of a file after scaling its linear light by gain
# (bisection over a 256-bin histogram of the per-pixel linear luma, so it is exact and fast)
function Get-GainFor([string]$path, [double]$target, [double]$lo = 0.3, [double]$hi = 1.8) {
    $bmp = New-Object System.Drawing.Bitmap $path
    $rect = New-Object System.Drawing.Rectangle 0, 0, $bmp.Width, $bmp.Height
    $data = $bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly,
                          [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $bytes = New-Object 'byte[]' ($data.Stride * $bmp.Height)
    [Runtime.InteropServices.Marshal]::Copy($data.Scan0, $bytes, 0, $bytes.Length)
    $bmp.UnlockBits($data)
    $h = $bmp.Height; $w = $bmp.Width
    $bmp.Dispose()
    $toLinear = {
        param([double]$v)
        if ($v -le 0.04045) { return $v / 12.92 }
        return [math]::Pow(($v + 0.055) / 1.055, 2.4)
    }
    $hist = New-Object 'int[]' 256
    $count = 0
    for ($y = 0; $y -lt $h; $y++) {
        $row = $y * $data.Stride
        for ($x = 0; $x -lt $w; $x++) {
            if ($bytes[$row + $x * 4 + 3] -le 200) { continue }   # solid content only
            $b = $bytes[$row + $x * 4] / 255.0
            $g = $bytes[$row + $x * 4 + 1] / 255.0
            $r = $bytes[$row + $x * 4 + 2] / 255.0
            $l = 0.2126 * (& $toLinear $r) + 0.7152 * (& $toLinear $g) + 0.0722 * (& $toLinear $b)
            $bin = [int][math]::Round($l * 255.0)
            if ($bin -gt 255) { $bin = 255 }
            if ($bin -lt 0) { $bin = 0 }
            $hist[$bin]++
            $count++
        }
    }
    if ($count -eq 0) { return 1.0 }
    $eval = {
        param($gain)
        $sum = 0.0
        for ($i = 0; $i -lt 256; $i++) {
            if ($hist[$i] -eq 0) { continue }
            $v = ($i / 255.0) * $gain
            if ($v -gt 1.0) { $v = 1.0 }
            $s = if ($v -le 0.0031308) { 12.92 * $v } else { 1.055 * [math]::Pow($v, 1.0 / 2.4) - 0.055 }
            $sum += $s * $hist[$i]
        }
        return $sum / $count
    }
    if ((& $eval $lo) -ge $target) { return $lo }
    if ((& $eval $hi) -le $target) { return $hi }
    for ($i = 0; $i -lt 24; $i++) {
        $mid = ($lo + $hi) / 2
        if ((& $eval $mid) -lt $target) { $lo = $mid } else { $hi = $mid }
    }
    return [math]::Round(($lo + $hi) / 2, 3)
}

$rows = @()
foreach ($line in (Get-Content $List | Where-Object { $_.Trim() -and -not $_.StartsWith("#") })) {
    $f = $line.Split("=")
    $rows += [pscustomobject]@{ ref = $f[0]; image = $f[1]; klass = $f[2].Trim() }
}

$rowsOut = @()
foreach ($r in $rows) {
    $render = Join-Path $Icons ($r.image + ".png")
    if (-not (Test-Path $render)) { continue }
    $stock = Join-Path $Icons ("current\" + $r.image + ".png")
    if (-not (Test-Path $stock)) {
        $alt = Join-Path $Icons ("current\h1_weaponicons_" + ($r.image -replace '^weapon_','') + ".png")
        if (Test-Path $alt) { $stock = $alt } else { $stock = $null }
    }
    $rs = Get-Stats $render
    $ss = if ($stock) { Get-Stats $stock } else { $null }
    $gain = if ($ss) { Get-GainFor $render $ss.meanL200 } else { $null }
    $rowsOut += [pscustomobject]@{
        ref = $r.ref; image = $r.image; klass = $r.klass; stock = if ($stock) { Split-Path $stock -Leaf } else { "" }
        stockMeanL = if ($ss) { $ss.meanL8 } else { "" }
        stockMeanL200 = if ($ss) { $ss.meanL200 } else { "" }
        renderMeanL = $rs.meanL8
        renderMeanL200 = $rs.meanL200
        gain = if ($gain) { $gain } else { "" }
        stockBboxW = if ($ss) { $ss.bboxWFrac } else { "" }
        renderBboxW = $rs.bboxWFrac
        stockBboxH = if ($ss) { $ss.bboxHFrac } else { "" }
        renderBboxH = $rs.bboxHFrac
        stockBright = if ($ss) { $ss.brightFrac } else { "" }
        renderBright = $rs.brightFrac
        classFill = 0.0; classGain = 1.0; rawGain = 1.0
    }
}

# class medians for the guns without stock art + the class fill target
$byClass = $rowsOut | Group-Object klass
$classGain = @{}
$classFill = @{}
# sidearm keeps its own canvas aspect (256x256) while the stock DLC art is 2:1, so its stock
# width fraction is not comparable - keep the current fill there.
$CLASS_FILL_OVERRIDE = @{ sidearm = 0.9844 }
foreach ($g in $byClass) {
    $gains = @($g.Group | Where-Object { $_.gain -ne "" } | ForEach-Object { [double]$_.gain } | Sort-Object)
    $fills = @($g.Group | Where-Object { $_.stockBboxW -ne "" } | ForEach-Object { [double]$_.stockBboxW } | Sort-Object)
    $classGain[$g.Name] = if ($gains.Count) { [math]::Round($gains[[int][math]::Floor($gains.Count / 2)], 3) } else { 1.0 }
    $classFill[$g.Name] = if ($CLASS_FILL_OVERRIDE.ContainsKey($g.Name)) { $CLASS_FILL_OVERRIDE[$g.Name] }
                           elseif ($fills.Count) { [math]::Round($fills[[int][math]::Floor($fills.Count / 2)], 4) } else { 0.984 }
}
foreach ($o in $rowsOut) {
    if ($o.gain -eq "") { $o.gain = $classGain[$o.klass] }
    # the user's clamp: never move the exposure more than +-30 %
    $o.rawGain = $o.gain
    $o.gain = [math]::Round([math]::Min(1.3, [math]::Max(0.7, [double]$o.rawGain)), 3)
    $o.classFill = $classFill[$o.klass]
    $o.classGain = $classGain[$o.klass]
}
$rowsOut | Export-Csv -Path $Plan -NoTypeInformation -Encoding UTF8

"plan: $Plan ($($rowsOut.Count) icons)"
"per class: gain median / stock fill median"
$byClass | ForEach-Object { "  {0,-9} gain={1,-5} fill={2,-6} n={3}" -f $_.Name, $classGain[$_.Name], $classFill[$_.Name], $_.Count }
"mean luma: render {0:N3} vs stock {1:N3} (median over the {2} guns with stock art)" -f
    (($rowsOut | Measure-Object renderMeanL -Average).Average),
    (($rowsOut | Where-Object { $_.stockMeanL -ne "" } | Measure-Object { [double]$_.stockMeanL } -Average).Average),
    ($rowsOut | Where-Object { $_.stockMeanL -ne "" }).Count
"brightest renders (brightFrac, alpha>200 luma>0.85):"
$rowsOut | Sort-Object { [double]$_.renderBright } -Descending | Select-Object -First 8 ref, klass, renderBright, stockBright, renderMeanL, stockMeanL | Format-Table -AutoSize
