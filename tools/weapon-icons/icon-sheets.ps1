# icon-sheets.ps1 - contact sheets for the CAC icon set: one per weapon class, each row
# "current in-game icon | new render", plus a calibration sheet (stock MWR art next to our render
# of the same gun) and a before/after sheet for the guns the f1/f3 correction changed most.
#
#   powershell -File tools\weapon-icons\icon-sheets.ps1 [-Icons <dir>] [-List icons-all.txt] [-Out reports\icons-all]
#
# <Icons>\<image>.png = the new render, <Icons>\current\<image>.png = the image the game shows now
# (exported by icon-inventory.ps1), <Icons>\v1\<image>.png = the render before the calibration.
# -Plan <csv> (work\p2\calibration-plan.csv) prints the measured luma under each pair, -BeforeAfter
# adds the 10 worst-before guns as v1 | v2. No zone wiring: the user approves the sheet first.
param(
    [string]$Icons = "F:\hmw-workspace\work\icons-all",
    [string]$List = (Join-Path $PSScriptRoot "icons-all.txt"),
    [string]$Out = "F:\hmw-workspace\reports\icons-all",
    [string]$Stats = "F:\hmw-workspace\work\p2\icon-stats.ps1",
    [string]$Plan = "",
    [string]$PlanBefore = "",
    [switch]$BeforeAfter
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

# measured numbers per ref, for the label under each pair
$luma = @{}
$load = {
    param($path, $tag)
    if (-not $path -or -not (Test-Path $path)) { return }
    foreach ($p in (Import-Csv $path)) {
        if (-not $luma.ContainsKey($p.ref)) { $luma[$p.ref] = @{} }
        $luma[$p.ref]["$tag`Render"] = ($p.renderMeanL -replace ",", ".")
        if ($p.stockMeanL) { $luma[$p.ref]["$tag`Stock"] = ($p.stockMeanL -replace ",", ".") }
    }
}
if ($Plan) { & $load $Plan "v2" }
if ($PlanBefore) { & $load $PlanBefore "v1" }

$font = New-Object System.Drawing.Font "Segoe UI", 9
$fontBold = New-Object System.Drawing.Font "Segoe UI", 12, ([System.Drawing.FontStyle]::Bold)
$fontSmall = New-Object System.Drawing.Font "Segoe UI", 8

function Get-Label([string]$ref, [string]$klass, [string]$image, [string]$extra) {
    $line = "{0}  [{1}]  {2}" -f $ref, $klass, $image
    if ($extra) { $line = $line + "   " + $extra }
    return $line
}

function New-Sheet([string]$title, [object[]]$items, [string]$leftHead, [string]$rightHead, [string]$path) {
    $w = $cellW * 2 + 20
    $h = 34 + $items.Count * $rowH + 8
    $bmp = New-Object System.Drawing.Bitmap $w, $h
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.Clear([System.Drawing.Color]::FromArgb(30, 31, 34))
    $g.DrawString($title, $fontBold, [System.Drawing.Brushes]::White, 8, 6)
    $g.DrawString($leftHead, $fontSmall, [System.Drawing.Brushes]::DarkGray, $cellW - 130, 10)
    $g.DrawString($rightHead, $fontSmall, [System.Drawing.Brushes]::DarkGray, $cellW * 2 - 150, 10)
    for ($i = 0; $i -lt $items.Count; $i++) {
        $y = 34 + $i * $rowH
        foreach ($side in 0, 1) {
            $file = if ($side -eq 0) { $items[$i].left } else { $items[$i].right }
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
        $g.DrawString((Get-Label $items[$i].ref $items[$i].klass $items[$i].image $items[$i].note),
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
        $note = ""
        if ($luma.ContainsKey($r.ref)) {
            $m = $luma[$r.ref]
            $note = ("luma {0} (stock {1})" -f $m["v2Render"], $(if ($m["v2Stock"]) { $m["v2Stock"] } else { "-" }))
        }
        $items += [pscustomobject]@{ ref = $r.ref; klass = $group.Name; image = $r.image
                                    left = $cur; right = (Join-Path $Icons ($r.image + ".png")) }
        $items[-1] | Add-Member -NotePropertyName note -NotePropertyValue $note -Force
    }
    $made += New-Sheet (("CAC {0} icons - {1} weapons" -f $group.Name, $group.Count)) $items `
        "left: current in-game image" "right: new workbench render" (Join-Path $Out ("sheet-" + $group.Name + ".png"))
}

# calibration: the same gun, stock MWR art vs our render (MWR DLC weapons whose art HMW re-ships)
$cal = @()
foreach ($pair in @(
        @("h1_xmlar", "asl_xmlar", "rifle"), @("h1_bos14", "asl_bos14", "rifle"),
        @("h1_kam12", "sho_kamchatka12", "shotgun"), @("h1_mac10", "smg_mac10", "smg"),
        @("h1_feblmg", "lmg_pkm", "lmg"), @("h1_febsnp", "sni_dmr25", "sniper"))) {
    $note = ""
    if ($luma.ContainsKey($pair[0])) {
        $m = $luma[$pair[0]]
        $note = ("luma {0} vs stock {1}" -f $m["v2Render"], $m["v2Stock"])
    }
    $cal += [pscustomobject]@{ ref = $pair[0]; klass = $pair[2]; image = $pair[1]; note = $note
                               left = (Join-Path (Join-Path $Icons "current") ($pair[1] + ".png"))
                               right = (Join-Path $Icons ($pair[1] + ".png")) }
}
$made += New-Sheet "Calibration: the same MWR gun, stock art vs our render" $cal `
    "left: stock MWR art" "right: new render" (Join-Path $Out "sheet-calibration.png")

# the 10 guns the correction changed most: v1 render | v2 render
if ($BeforeAfter -and $PlanBefore) {
    $before = Import-Csv $PlanBefore
    $worst = @($before | Sort-Object { [double](($_.renderMeanL -replace ",", ".")) } -Descending | Select-Object -First 10)
    $items = @()
    foreach ($b in $worst) {
        $note = "luma {0} -> {1}" -f ($b.renderMeanL -replace ",", "."), $luma[$b.ref]["v2Render"]
        $items += [pscustomobject]@{ ref = $b.ref; klass = $b.klass; image = $b.image; note = $note
                                     left = (Join-Path (Join-Path $Icons "v1") ($b.image + ".png"))
                                     right = (Join-Path $Icons ($b.image + ".png")) }
    }
    $made += New-Sheet "The 10 brightest renders before the correction: before | after" $items `
        "left: before (v1)" "right: after (v2)" (Join-Path $Out "sheet-before-after.png")
}

# measurements for both sides of the calibration sheet
if (Test-Path $Stats) {
    $files = @()
    foreach ($c in $cal) { $files += $c.left; $files += $c.right }
    & powershell -NoProfile -ExecutionPolicy Bypass -File $Stats -Files ($files -join ",") -Out (Join-Path $Out "calibration-stats.csv") | Out-Null
}
$made | ForEach-Object { $_ }
"sheets: {0}" -f $made.Count