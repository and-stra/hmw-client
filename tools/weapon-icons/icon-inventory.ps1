# icon-inventory.ps1 - every CAC icon in the game, exported and marked "ours" or not.
#
#   powershell -File tools\weapon-icons\icon-inventory.ps1 [-OutDir F:\hmw-workspace\work\icons-all]
#
# Sources of the (ref -> CAC icon image) pairs:
#   - src\client\component\stock_weapons_data.hpp (the rows we append: MWR stock/DLC, the 5 h2_ guns,
#     the crossbow);
#   - the statstable of the loaded HMW table, if it is dumped:
#     GAME\dump\assets\mp\statstable.csv (85 weapon rows; dump it with
#     `GAME\x64zt.exe dumpasset rawfile "mp/statstable.csv" hmw_patch_common_mp`).
# Every unique icon image is exported with `hmw-workbench -image`, a marker tells whether we render
# it ourselves (tools\weapon-icons\hmw-icons.txt) or it is stock MWR / HMW art, and a sheet with the
# refs is written to <OutDir>\sheet.png (Part 4: "one style for all CAC weapon icons").
param(
    [string]$Workbench = "F:\hmw-workbench\build\bin-q21\Release\hmw-workbench.exe",
    [string]$OutDir = "F:\hmw-workspace\work\icons-all",
    [string]$Repo = "F:\hmw-client-b",
    [string]$HmwStatstable = "F:\games\Call of Duty Modern Warfare Remastered\dump\assets\mp\statstable.csv"
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

$pairs = New-Object System.Collections.Generic.List[object]
# our rows: field 4 = ref, field 6 = icon
$line = ""
foreach ($line in (Get-Content (Join-Path $Repo "src\client\component\stock_weapons_data.hpp"))) {
    if ($line -notmatch '^\s*\{ "') { continue }
    $parts = $line.Split('"'); $fields = @()
    for ($i = 1; $i -lt $parts.Count; $i += 2) { $fields += $parts[$i] }
    if ($fields.Count -lt 60) { continue }
    $pairs.Add([pscustomobject]@{ ref = $fields[4]; icon = $fields[6]; source = "ours/stock row" })
}
if (Test-Path $HmwStatstable) {
    foreach ($row in (Get-Content $HmwStatstable)) {
        $f = $row.Split(",")
        if ($f.Count -lt 7 -or $f[2] -notlike "weapon_*") { continue }
        $pairs.Add([pscustomobject]@{ ref = $f[4]; icon = $f[6]; source = "hmw statstable" })
    }
}

$ours = @{}
foreach ($entry in (Get-Content (Join-Path $Repo "tools\weapon-icons\hmw-icons.txt"))) {
    if (-not $entry -or $entry.StartsWith("#")) { continue }
    $f = $entry.Split("="); $ours[$f[1].Trim()] = $true
}

New-Item -ItemType Directory -Force $OutDir | Out-Null
$byIcon = @{}
foreach ($p in ($pairs | Where-Object { $_.icon })) {
    if (-not $byIcon.ContainsKey($p.icon)) { $byIcon[$p.icon] = New-Object System.Collections.Generic.List[string] }
    if (-not $byIcon[$p.icon].Contains($p.ref)) { $byIcon[$p.icon].Add($p.ref) }
}

$rows = @(); $missing = @()
$ErrorActionPreference = "Continue"   # the workbench writes "image not found" to stderr for HMW's own art
foreach ($icon in ($byIcon.Keys | Sort-Object)) {
    $png = Join-Path $OutDir ($icon + ".png")
    $out = & $Workbench -image $icon -out $png 2>&1 | Out-String
    $ok = Test-Path $png
    if (-not $ok) { $missing += $icon }
    $rows += [pscustomobject]@{
        icon = $icon; refs = ($byIcon[$icon] -join ","); ours = $ours.ContainsKey($icon); exported = $ok
    }
}
$ErrorActionPreference = "Stop"

$rows | Sort-Object @{ e = "ours"; Descending = $true }, icon | Format-Table -AutoSize
"icons: {0}, ours: {1}, not ours: {2}, not exported: {3}" -f $rows.Count,
    ($rows | Where-Object { $_.ours }).Count, ($rows | Where-Object { -not $_.ours }).Count, $missing.Count
if ($missing.Count) { "missing: " + ($missing -join ", ") }

# sheet: 6 columns, one cell per icon, label = first ref + a marker
$icons = @($rows | Where-Object { $_.exported } | Sort-Object @{ e = "ours"; Descending = $true }, icon)
$cols = 6; $cw = 256; $ch = 128 + 34
$lineCount = [math]::Ceiling($icons.Count / $cols)
$bmp = New-Object System.Drawing.Bitmap ($cols * $cw), ($lineCount * $ch + 30)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.Clear([System.Drawing.Color]::FromArgb(30, 31, 34))
$font = New-Object System.Drawing.Font "Segoe UI", 9
$g.DrawString("CAC weapon icons - 'PW' = ours (workbench icon mode), else MWR/HMW art",
              (New-Object System.Drawing.Font "Segoe UI", 11, ([System.Drawing.FontStyle]::Bold)),
              [System.Drawing.Brushes]::White, 6, 4)
for ($i = 0; $i -lt $icons.Count; $i++) {
    $x = ($i % $cols) * $cw; $y = 30 + [math]::Floor($i / $cols) * $ch
    $img = [System.Drawing.Image]::FromFile((Join-Path $OutDir ($icons[$i].icon + ".png")))
    $g.DrawImage($img, $x + 4, $y, $cw - 8, 100)
    $img.Dispose()
    $mark = if ($icons[$i].ours) { "PW " } else { "" }
    $label = $mark + $icons[$i].icon
    if ($label.Length -gt 34) { $label = $label.Substring(0, 34) }
    $g.DrawString($label, $font, $(if ($icons[$i].ours) { [System.Drawing.Brushes]::Gainsboro } else { [System.Drawing.Brushes]::Goldenrod }), $x + 4, $y + 104)
    $g.DrawString($icons[$i].refs.Substring(0, [Math]::Min(32, $icons[$i].refs.Length)), $font, [System.Drawing.Brushes]::DimGray, $x + 4, $y + 118)
}
$g.Dispose()
$bmp.Save((Join-Path $OutDir "sheet.png"), [System.Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
"sheet: " + (Join-Path $OutDir "sheet.png")