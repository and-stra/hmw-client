# In-game weapon contact sheets: every CAC weapon with each attachment kit and a camo set, rendered
# by the GAME (real lighting, materials, camos), captured at a fixed spot/angle and put together
# into one sheet per weapon (System.Drawing, no extra installs).
#
# Needs a client started with -mwx-test in a match with a spawned host (match helper), map and
# spot fixed below so every sheet has the same light. Weapon names are built by the game's own
# maps\mp\gametypes\_class::buildweaponname (HMW's replacement: kit -> attachment names, sniper
# scopes, camo suffix), i.e. the exact name a class with that kit/camo gives.
#
#   powershell -File tools\weapon-check\weapon-shots.ps1 [-Weapon h2_m4] [-Camos 0,1,12] [-NoKits]
param(
    [string]$Weapon = "",
    [string]$Kits = (Join-Path $PSScriptRoot "cac-kits.txt"),
    [int[]]$Camos = @(),
    [switch]$NoKits,
    [string]$OutDir = "F:\hmw-workspace\reports\weapon-shots",
    [int]$Port = 27099,
    [int]$CellWidth = 640,
    [double]$Settle = 1.6,
    [string]$Spot = "",          # "x y z yaw pitch": fixed camera spot (same light on every sheet)
    [switch]$ThirdPerson,        # also capture in third person (cg_thirdperson; not applied in a -mwx-test match yet)
    [switch]$Resume,             # skip weapons whose sheet already exists (after a match died)
    [int]$MaxWeapons = 0         # stop after this many sheets: one match holds at most ~128 distinct
                                 # weapon/attachment config strings (G_FindConfigstringIndex overflow
                                 # = fatal), so run in batches with a fresh match each (-Resume)
)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Drawing

function Invoke-Rpc([string]$method, $params, [int]$timeout = 90) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Compress -Depth 6
    return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec $timeout
}
function Invoke-Gsc([string]$code) {
    $r = Invoke-Rpc "gsc_eval" @{ code = $code }
    if (-not $r.result.ok) { throw "gsc_eval: $($r | ConvertTo-Json -Compress -Depth 5)" }
    return $r.result.result
}

New-Item -ItemType Directory -Force $OutDir | Out-Null
$raw = Join-Path $OutDir "raw"
New-Item -ItemType Directory -Force $raw | Out-Null

# fixed view: HUD off, fixed FOV, the host frozen at the spot in $spot (set once by the caller via
# -Spot or the first run's default: where the host stands, looking level)
$null = Invoke-Rpc "command" @{ command = "cg_draw2d 0; cg_drawCrosshair 0; cg_fov 65; cg_fovScale 1" }
$setSpot = ''
if ($Spot) { $s = $Spot.Split(" "); $setSpot = "p setorigin(($($s[0]), $($s[1]), $($s[2]))); p setplayerangles(($($s[4]), $($s[3]), 0)); " }
else { $setSpot = 'p setplayerangles((0, p.angles[1], 0)); ' }
$null = Invoke-Gsc ('p = level.players[0]; p freezecontrols(1); ' + $setSpot + 'p.health = 100000; p.maxhealth = 100000; mwx_result(p.origin + " " + p.angles);')

$done = 0
$rows = Get-Content $Kits | Where-Object { $_.Trim() }
$statOnly = '^(xmag|fmj|grip|longbarrel|rof|fastfire|stock|quickdraw|damage|range)'
foreach ($line in $rows) {
    $f = $line.Split("|")
    $base = $f[2]
    if ($Weapon -and $base -ne $Weapon) { continue }
    if (-not $f[3]) { continue }   # no kits: launchers, melee, killstreak rows
    if ($Resume -and (Test-Path (Join-Path $OutDir "$base.png"))) { continue }
    if ($MaxWeapons -gt 0 -and $done -ge $MaxWeapons) { break }
    $done++
    $kitList = @("none")   # not $kits: PowerShell names ignore case, $Kits is the [string] path parameter
    if (-not $NoKits) {
        foreach ($k in $f[3].Split(",")) {
            $ref = $k.Split("=")[0]
            $atts = $k.Split("=")[1]
            if ($atts -match $statOnly) { continue }   # stat-only: draws like the bare gun
            $kitList += $ref
        }
    }
    $variants = @()
    foreach ($k in $kitList) { $variants += ,@($k, 0) }
    foreach ($c in $Camos) { if ($c -ne 0) { $variants += ,@("none", $c) } }

    $cells = New-Object System.Collections.Generic.List[object]
    foreach ($v in $variants) {
        $kit = $v[0]; $camo = $v[1]
        # the game builds the name and gives it. gsc_eval returns at the first wait, so the waiting
        # for the raise is done here (poll getcurrentweapon), not in the script.
        $code = 'p = level.players[0]; ' +
            'w = p maps\mp\gametypes\_class::buildweaponname("' + $base + '", "' + $kit + '", "none", ' + $camo + ', undefined); ' +
            'p takeallweapons(); p giveweapon(w); p switchtoweapon(w); mwx_result(w);'
        $name = [string](Invoke-Gsc $code)
        $held = ""
        for ($i = 0; $i -lt 60; $i++) {
            Start-Sleep -Milliseconds 250
            $held = [string](Invoke-Gsc 'mwx_result(level.players[0] getcurrentweapon());')
            if ($held -eq $name) { break }
        }
        Start-Sleep -Milliseconds ([int]($Settle * 1000))
        $views = @("fp"); if ($ThirdPerson) { $views += "tp" }
        foreach ($view in $views) {
            if ($view -eq "tp") { $null = Invoke-Rpc "command" @{ command = "cg_thirdperson 1" }; Start-Sleep -Milliseconds 600 }
            $png = Join-Path $raw ("{0}__{1}__c{2}__{3}.png" -f $base, $kit, $camo, $view)
            $null = Invoke-Rpc "screenshot" @{ path = ($png -replace '\\', '/') } 60
            if ($view -eq "tp") { $null = Invoke-Rpc "command" @{ command = "cg_thirdperson 0" } }
            $cells.Add([pscustomobject]@{ png = $png; label = ("{0}{1}{2}" -f $name, $(if ($view -eq "tp") { " (3rd)" } else { "" }), $(if ($held -ne $name) { "  [HELD: $held]" } else { "" })); ok = ($held -eq $name) })
        }
    }

    # contact sheet: 3 columns, label under each cell
    $cols = $(if ($ThirdPerson) { 2 } else { 3 })   # third person: first/third pairs per row
    $firstPng = @($cells | Where-Object { Test-Path $_.png } | Select-Object -First 1)
    if (-not $firstPng) { "{0}: no capture" -f $base; continue }
    $first = [System.Drawing.Image]::FromFile($firstPng[0].png)
    $cellH = [int]($first.Height * $CellWidth / $first.Width); $first.Dispose()
    $labelH = 26
    $sheetRows = [Math]::Ceiling($cells.Count / $cols)
    $bmp = New-Object System.Drawing.Bitmap ($cols * $CellWidth), ($sheetRows * ($cellH + $labelH) + 36)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $g.Clear([System.Drawing.Color]::FromArgb(24, 24, 24))
    $font = New-Object System.Drawing.Font "Segoe UI", 11
    $title = New-Object System.Drawing.Font "Segoe UI", 15, ([System.Drawing.FontStyle]::Bold)
    $g.DrawString("$base  ($($cells.Count) variants, in-game capture)", $title, [System.Drawing.Brushes]::White, 8, 6)
    for ($i = 0; $i -lt $cells.Count; $i++) {
        $x = ($i % $cols) * $CellWidth
        $y = 36 + [Math]::Floor($i / $cols) * ($cellH + $labelH)
        if (-not (Test-Path $cells[$i].png)) { $g.DrawString("(no capture)", $font, [System.Drawing.Brushes]::OrangeRed, $x + 8, $y + 8); continue }   # screenshot timed out
        $img = [System.Drawing.Image]::FromFile($cells[$i].png)
        $g.DrawImage($img, $x, $y, $CellWidth, $cellH); $img.Dispose()
        $brush = if ($cells[$i].ok) { [System.Drawing.Brushes]::Gainsboro } else { [System.Drawing.Brushes]::OrangeRed }
        $g.DrawString($cells[$i].label, $font, $brush, $x + 4, $y + $cellH + 3)
    }
    $sheet = Join-Path $OutDir "$base.png"
    $bmp.Save($sheet, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose()
    $bad = @($cells | Where-Object { -not $_.ok }).Count
    "{0}: {1} variant(s){2} -> {3}" -f $base, $cells.Count, $(if ($bad) { ", $bad NOT HELD" } else { "" }), $sheet
}
$null = Invoke-Gsc 'p = level.players[0]; p freezecontrols(0); mwx_result(1);'; $null = Invoke-Rpc "command" @{ command = "cg_thirdperson 0" }
$null = Invoke-Rpc "command" @{ command = "cg_draw2d 1; cg_drawCrosshair 1" }
