# icon-sheets.ps1 - contact sheets for the CAC icon set: one per weapon class, each row
# "current in-game icon | new render", plus a calibration sheet (stock MWR art next to our render
# of the same gun) and a CSV with the measured framing/brightness of both sides.
#
#   powershell -File tools\weapon-icons\icon-sheets.ps1 [-Icons <dir>] [-List icons-all.txt] [-Out reports\icons-all]
#
# <Icons>\<image>.png = the new render, <Icons>\current\<image>.png = the image the game shows now
# (exported by icon-inventory.ps1). No zone wiring: the user approves the sheet first.
param(
    [string]$Icons = "F:\hmw-workspace\work\icons-all",
    [string]$List = (Join-Path $PSScriptRoot "icons-all.txt"),
    [string]$Out = "F:\hmw-workspace\reports\icons-all",
    [string]$Stats = "F:\hmw-workspace\work\p2\icon-stats.ps1"
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing
New-Item -ItemType Directory -Force $Out | Out-Null

$cellW = 320; $cellH = 150; $labelH = 26; $rowH = $cellH + $labelH
$rows = @()
foreach ($line in (Get-Content $List | Where-Object { $_.Trim() -and -not $_.StartsWith("#") })) {
    $f = $line.Split("=")
    $rows += [pscustomobject]@{ ref = $f[0]; image = $f[1]; klass = $f[2].Trim() }
}

$font = New-Object System.Drawing.Font "Segoe UI", 9
$fontBold = New-Object System.Drawing.Font "Segoe UI", 12, ([System.Drawing.FontStyle]::Bold)
$fontSmall = New-Object System.Drawing.Font "Segoe UI", 8

function New-Sheet([string]$title, [object[]]$items, [string]$path) {
    $w = $cellW * 2 + 20
    $h = 34 + $items.Count * $rowH + 8
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear([System.Drawing.Color]::FromArgb(30, 31, 34))
    $g.DrawString($title, $fontBold, [System.Drawing.Brushes]::White, 8, 6)
    $g.DrawString("left: current in-game image", $fontSmall, [System.Drawing.Brushes]::DarkGray, $cellW - 130, 10)
    $g.DrawString("right: new workbench render", $fontSmall, [System.Drawing.Brushes]::DarkGray, $cellW * 2 - 150, 10)
    for ($i = 0; $i -lt $items.Count; $i++) {
        $y = 34 + $i * $rowH
        foreach ($side in 0, 1) {
            $file = if ($side -eq 0) { $items[$i].current } else { $items[$i].render }
            $x = $side * $cellW
            $g.DrawRectangle([System.Drawing.Pens]::DimGray, $x + 2, $y + 2, $cellW - 4, $cellH - 4)
            if ($file -and (Test-Path $file)) {
                $img = [System.Drawing.Image]::FromFile($file)
                $scale = [math]::Min(($cellW - 12) / $img.Width, ($cellH - 12) / $img.Height)
                $dw = [int]($img.Width * $scale); $dh = [int]($img.Height * $scale)
                $g.DrawImage($img, [int]($x + ($cellW - $dw) / 2), [int]($y + ($cellH - $dh) / 2), $dw, $dh)
                $img.Dispose()
            } else {
                $g.DrawString("(no in-game image exported)", $fontSmall, [System.Drawing.Brushes]::Goldenrod, $x + 12, $y + $cellH / 2 - 8)
            }
        }
        $g.DrawString(("{0}  [{1}]  {2}" -f $items[$i].ref, $items[$i].klass, $items[$i].image),
                      $font, [System.Drawing.Brushes]::Gainsboro, 6, $y + $cellH + 4)
    }
    $g.Dispose()
    $bmp.Save($path, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    $path
}

$made = @()
foreach ($group in ($rows | Group-Object klass | Sort-Object Name)) {
    $items = @()
    foreach ($r in ($group.Group | Sort-Object ref)) {
        $cur = Join-Path (Join-Path $Icons "current") ($r.image + ".png")
        if (-not (Test-Path $cur)) {
            # the cell shows the stock MWR image under a different name (h1_weaponicons_<gun>)
            $alt = Join-Path (Join-Path $Icons "current") ("h1_weaponicons_" + ($r.image -replace '^weapon_','') + ".png")
            if (Test-Path $alt) { $cur = $alt }
        }
        $items += [pscustomobject]@{ ref = $r.ref; klass = $group.Name; image = $r.image
                                    current = $cur; render = (Join-Path $Icons ($r.image + ".png")) }
    }
    $made += New-Sheet (("CAC {0} icons - {1} weapons" -f $group.Name, $group.Count)) $items (Join-Path $Out ("sheet-" + $group.Name + ".png"))
}

# calibration: the same gun, stock MWR art vs our render (MWR DLC weapons whose art HMW re-ships)
$cal = @()
foreach ($pair in @(
        @("h1_xmlar", "asl_xmlar", "rifle"), @("h1_bos14", "asl_bos14", "rifle"),
        @("h1_kam12", "sho_kamchatka12", "shotgun"), @("h1_mac10", "smg_mac10", "smg"),
        @("h1_feblmg", "lmg_pkm", "lmg"), @("h1_febsnp", "sni_dmr25", "sniper"))) {
    $cal += [pscustomobject]@{ ref = $pair[0]; klass = $pair[2]; image = $pair[1]
                               current = (Join-Path (Join-Path $Icons "current") ($pair[1] + ".png"))
                               render = (Join-Path $Icons ($pair[1] + ".png")) }
}
$made += New-Sheet "Calibration: the same MWR gun, stock art vs our render" $cal (Join-Path $Out "sheet-calibration.png")

# measurements for both sides of the calibration sheet
if (Test-Path $Stats) {
    $files = @()
    foreach ($c in $cal) { $files += $c.current; $files += $c.render }
    & powershell -NoProfile -ExecutionPolicy Bypass -File $Stats -Files ($files -join ",") -Out (Join-Path $Out "calibration-stats.csv") | Out-Null
}
$made | ForEach-Object { $_ }
"sheets: {0}" -f $made.Count
