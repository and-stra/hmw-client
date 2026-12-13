# icon-inventory.ps1 - every CAC weapon, its statstable icon name, the IMAGE the CAC cell ends up
# showing, and where that image comes from today (stock MWR / HMW original / our workbench re-render).
#
#   powershell -File tools\weapon-icons\icon-inventory.ps1 [-OutDir F:\hmw-workspace\work\icons-all]
#
# Sources (all read-only):
#   - docs\weapons\hmw-reference.md section 1.2: HMW's runtime statstable weapon rows (ref, class,
#     origin). HMW's own table is not dumped, so the refs come from this table;
#   - src\client\component\stock_weapons_data.hpp: the rows we append (MWR stock/DLC, the h2_ guns,
#     the AW crossbow) - field 4 = ref, field 6 = the CAC icon name (statstable column 6);
#   - tools\weapon-icons\hmw-icons.txt: ref -> icon image for the HMW guns we re-render (7 Dec);
#   - F:\refs\binaries\h1_dump\h1_dump\mp\statstable.csv: the stock MWR table, column 6 for h1_ rows;
#   - GAME\mwx-logs\image_trace.log: every image the game actually loaded and from which zone
#     (the CAC cell shows material <column 6>; for stock MWR guns that material's image is
#     h1_weaponicons_<gun>, which no dump contains as a material).
#
# For every ref the script exports the resolved image with `hmw-workbench -image` (proof that the
# name is real and a PNG for the contact sheets) and writes inventory.csv + inventory.md.
param(
    [string]$Workbench = "F:\hmw-workbench\build\bin\Release\hmw-workbench.exe",
    [string]$OutDir = "F:\hmw-workspace\work\icons-all",
    [string]$Repo = "F:\hmw-client-p3",
    [string]$StockTable = "F:\refs\binaries\h1_dump\h1_dump\mp\statstable.csv",
    [string]$ImageTrace = "F:\games\Call of Duty Modern Warfare Remastered\mwx-logs\image_trace.log",
    [string[]]$WeaponDirs = @("F:\games\Call of Duty Modern Warfare Remastered\zonetool\*",
                              "F:\hmw-workspace\work\dump\*",
                              "F:\refs\dumps\patch_common_mp",
                              "F:\refs\dumps\hmw_patch_common_mp"),
    [switch]$SkipExport
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

# CAC weapon slots: primary, secondary, melee. Grenades are the lethal/tactical slots (perk table
# images), so weapon_grenade rows are listed but not rendered.
$CAC_CLASSES = @("weapon_assault", "weapon_smg", "weapon_heavy", "weapon_sniper", "weapon_shotgun",
                 "weapon_pistol", "weapon_projectile", "weapon_melee")

$rows = New-Object System.Collections.Generic.List[object]
$seen = @{}
function Add-Row([string]$ref, [string]$name, [string]$klass, [string]$origin, [string]$icon) {
    if (-not $ref -or $seen.ContainsKey($ref)) { return }
    if ($ref -like "specialty_*") { return }   # perks that share the weapon_ classes in the doc table
    $seen[$ref] = $true
    $rows.Add([pscustomobject]@{ ref = $ref; name = $name; klass = $klass; origin = $origin; icon = $icon })
}

# --- our appended rows (they are in the game's table too, so they win) -------------------------
$hpp = Join-Path $Repo "src\client\component\stock_weapons_data.hpp"
foreach ($line in (Get-Content $hpp)) {
    if ($line -notmatch '^\s*\{ "') { continue }
    $fields = @()
    $parts = $line.Split('"')
    for ($i = 1; $i -lt $parts.Count; $i += 2) { $fields += $parts[$i] }
    if ($fields.Count -lt 60) { continue }
    Add-Row $fields[4] $fields[3] $fields[2] "our row" $fields[6]
}

# --- HMW runtime table rows (docs\weapons\hmw-reference.md section 1.2) ------------------------
$doc = Join-Path $Repo "docs\weapons\hmw-reference.md"
foreach ($m in (Select-String -Path $doc -Pattern '^\| `([a-z0-9_]+)` \| ([^|]+) \| (weapon_[a-z]+) \| ([^|]+) \|')) {
    $g = $m.Matches[0].Groups
    Add-Row $g[1].Value $g[2].Value.Trim() $g[3].Value $g[4].Value.Trim() ""
}

# --- statstable column 6 for the MWR (h1_) rows, from the stock table --------------------------
$stockIcons = @{}
if (Test-Path $StockTable) {
    foreach ($line in (Get-Content $StockTable)) {
        $f = $line.Split(",")
        if ($f.Count -lt 7) { continue }
        $stockIcons[$f[4]] = $f[6]
    }
}

# --- our re-renders (7 Dec): ref -> icon image; commented lines are the shared stock cells ------
$ours = @{}
foreach ($line in (Get-Content (Join-Path $Repo "tools\weapon-icons\hmw-icons.txt"))) {
    $t = $line -replace '^#\s*', ''
    if ($t -match '^(h2_[a-z0-9_]+)=([a-z0-9_]+)') { $ours[$Matches[1]] = $Matches[2] }
}
# HMW's melee weapons use the stock MWR melee icons (no re-render, not in hmw-icons.txt)
$HMW_MELEE_ICONS = @{
    h2_hatchet  = "melee_hatchet"
    h2_icepick  = "melee_ice_pick"
    h2_karambit = "melee_karambit"
    h2_sickle   = "melee_sickle"
    h2_shovel   = "melee_shovel"
}

# --- images the game actually loaded (name -> zone), cached next to the output ------------------
$traceCache = Join-Path $OutDir "trace-images.txt"
$loaded = @{}
if ((Test-Path $traceCache) -and ((Get-Item $traceCache).LastWriteTime -gt (Get-Item $ImageTrace).LastWriteTime)) {
    foreach ($line in (Get-Content $traceCache)) {
        $f = $line.Split(" ")
        if ($f.Count -ge 2) { $loaded[$f[0]] = $f[1] }
    }
} elseif (Test-Path $ImageTrace) {
    foreach ($m in (Select-String -Path $ImageTrace -Pattern "load\s+zone=(\S+) img=(\S+)")) {
        $loaded[$m.Matches[0].Groups[2].Value] = $m.Matches[0].Groups[1].Value
    }
    $loaded.GetEnumerator() | ForEach-Object { "{0} {1}" -f $_.Key, $_.Value } |
        Sort-Object | Set-Content -Path $traceCache -Encoding UTF8
} else {
    Write-Warning "no image trace at $ImageTrace - the stock MWR image names stay unresolved"
}

$work = Join-Path $OutDir "current"
New-Item -ItemType Directory -Force $work | Out-Null
$tmp = Join-Path $env:TEMP "mwx-icon-inventory"
New-Item -ItemType Directory -Force $tmp | Out-Null

# --- weapon defs: <ref>_mp.json in the zonetool/work dumps gives the world model -----------------
$weaponJson = @{}
foreach ($dir in $WeaponDirs) {
    foreach ($root in (Resolve-Path $dir -ErrorAction SilentlyContinue)) {
        $w = Join-Path $root "weapons"
        if (-not (Test-Path $w)) { continue }
        foreach ($file in (Get-ChildItem $w -Filter "*.json" -File)) {
            if (-not $weaponJson.ContainsKey($file.BaseName)) { $weaponJson[$file.BaseName] = $file.FullName }
        }
    }
}
function Get-WorldModel([string]$ref) {
    foreach ($name in @("${ref}_mp", $ref)) {
        if (-not $weaponJson.ContainsKey($name)) { continue }
        try { $j = Get-Content $weaponJson[$name] -Raw | ConvertFrom-Json } catch { continue }
        $w = @($j.worldModel | Where-Object { $_ }) | Select-Object -First 1
        if (-not $w) { $w = @($j.gunModel | Where-Object { $_ }) | Select-Object -First 1 }
        return @($name, $w)
    }
    return @("", "")
}


function Test-Image([string]$name) {
    # -image writes nothing when the name is not in an asset root
    $out = Join-Path $tmp ($name + ".png")
    if (Test-Path $out) { Remove-Item $out -Force }
    $p = Start-Process -FilePath $Workbench -ArgumentList @("-image", $name, "-out", $out) -PassThru -NoNewWindow `
        -RedirectStandardOutput (Join-Path $tmp "o.txt") -RedirectStandardError (Join-Path $tmp "e.txt")
    try { $p.PriorityClass = "BelowNormal" } catch {}
    $p.WaitForExit()
    return (Test-Path $out)
}

# Resolve the image behind a CAC icon name: the name itself, else h1_weaponicons_<gun> for the
# stock MWR cells (the material weapon_<gun> is in MWR's ui zone, only the image is dumped).
# An image already exported into <OutDir>\current is reused, so a rerun is fast.
function Get-Zone([string]$name) { if ($loaded.ContainsKey($name)) { return $loaded[$name] } return "" }
function Resolve-Image([string]$icon) {
    if (-not $icon) { return @("", "", "no icon name") }
    $cached = Join-Path $work ($icon + ".png")
    if (Test-Path $cached) { return @($icon, (Get-Zone $icon), "ok") }
    if (Test-Image $icon) { return @($icon, (Get-Zone $icon), "ok") }
    if ($icon -like "weapon_*") {
        $suffix = $icon.Substring(7)
        foreach ($cand in @("h1_weaponicons_$suffix", "h1_weaponicons_${suffix}_mp")) {
            if ((Test-Path (Join-Path $work ($cand + ".png"))) -or (Test-Image $cand)) {
                return @($cand, (Get-Zone $cand), "stock image")
            }
        }
        # the suffix differs for a few guns (g36c -> g36c_mp, w1200 -> ...): match the loaded list
        $best = $null
        foreach ($key in $loaded.Keys) {
            if ($key -notlike "h1_weaponicons_*") { continue }
            $s = $key.Substring(16)
            if ($s -like "$suffix*" -or $suffix -like "$s*") { $best = $key; break }
        }
        if ($best) { return @($best, $loaded[$best], "stock image (fuzzy)") }
    }
    return @("", "", "missing")
}

$result = New-Object System.Collections.Generic.List[object]
foreach ($r in $rows) {
    $icon = $r.icon
    if (-not $icon) {
        if ($ours.ContainsKey($r.ref)) { $icon = $ours[$r.ref] }
        elseif ($HMW_MELEE_ICONS.ContainsKey($r.ref)) { $icon = $HMW_MELEE_ICONS[$r.ref] }
        elseif ($stockIcons.ContainsKey($r.ref)) { $icon = $stockIcons[$r.ref] }
    }
    $image = ""; $zone = ""; $how = ""
    if (-not $SkipExport) {
        $res = Resolve-Image $icon
        $image = $res[0]; $zone = $res[1]; $how = $res[2]
        if ($image) {
            Copy-Item (Join-Path $tmp ($image + ".png")) (Join-Path $work ($image + ".png")) -Force
        }
    }
    $source = "stock MWR"
    if ($ours.ContainsKey($r.ref)) { $source = "our re-render (7 Dec, shipped as mwx_*)" }
    elseif ($icon -like "h2m_weapon_*" -or ($icon -like "weapon_*" -and $r.ref -like "h2_*")) { $source = "HMW original" }
    if ($r.ref -like "iw5_exocrossbow*") { $source = "our render (crossbow, make-icons.ps1)" }
    if ($how -eq "missing" -and -not $ours.ContainsKey($r.ref)) { $source = "$source (image not in the dumps)" }
    $def = Get-WorldModel $r.ref
    $result.Add([pscustomobject]@{
        ref = $r.ref; name = $r.name; klass = $r.klass; origin = $r.origin
        weaponDef = $def[0]; worldModel = $def[1]
        icon = $icon; image = $image; zone = $zone; source = $source; status = $how
    })
}

$csv = Join-Path $OutDir "inventory.csv"
$result | Export-Csv -Path $csv -NoTypeInformation -Encoding UTF8

# markdown table for the report
$md = Join-Path $OutDir "inventory.md"
$out = New-Object System.Collections.Generic.List[string]
$out.Add("| ref | class | weapon def | world model | CAC icon (column 6) | image the cell shows | zone | today's art |")
$out.Add("|---|---|---|---|---|---|---|---|")
foreach ($r in ($result | Where-Object { $_.klass -in $CAC_CLASSES })) {
    $out.Add(("| ``{0}`` | {1} | {2} | ``{3}`` | ``{4}`` | ``{5}`` | {6} | {7} |" -f $r.ref, ($r.klass -replace "weapon_",""),
        $r.weaponDef, $r.worldModel, $r.icon, $r.image, $r.zone, $r.source))
}
$out | Set-Content -Path $md -Encoding UTF8

"rows: {0}, CAC classes: {1}, resolved: {2}, missing: {3}" -f $result.Count,
    ($result | Where-Object { $_.klass -in $CAC_CLASSES }).Count,
    ($result | Where-Object { $_.image }).Count, ($result | Where-Object { $_.status -eq "missing" }).Count
$result | Group-Object source | Select-Object Count, Name | Format-Table -AutoSize
"missing: " + (($result | Where-Object { $_.status -eq "missing" } | ForEach-Object { $_.ref }) -join ", ")
"csv: $csv`nmd: $md`ncurrent icons: $work"
