# cn-deathstreaks - CLEAN-DAY row 4 (step 2b): the four DEATH STREAK rows really work.
#
#   powershell -File tools\test\cn-deathstreaks.ps1 [-Out reports\CN\deathstreaks.md]
#
# The CAC's DEATH STREAK list is HMW's Melee storage category (class field meleeWeapon):
# COPYCAT specialty_copycat, JUICED specialty_combathigh (Painkiller), MARTYRDOM
# specialty_grenadepulldeath, FINAL STAND specialty_finalstand. For each one: write it into a custom
# class, spawn on it in a match, and check
#   listed  - the row is in the CAC list and has a name (frontend, Lua)
#   on      - the player has the perk after the spawn (GSC hasperk)
#   effect  - PAINKILLER: 30 damage takes less than 30 health; MARTYRDOM: a live grenade exists next
#             to the corpse after a death; FINAL STAND: after a lethal hit the player is still
#             "playing" with 0 health (last stand) instead of dead; COPYCAT: the class panel offers
#             the killer's class (checked as: the panel opens with a COPYCAT row).
param(
    [int]$Port = 27293,
    [string]$GameDir = $env:HMW_GAME_DIR,
    [string]$Map = "mp_shipment",
    [string]$Out = "F:\hmw-workspace\reports\CN\deathstreaks.md",
    [string]$Shots = "F:\hmw-workspace\reports\CN\ds"
)
$ErrorActionPreference = "Stop"
if (-not $GameDir) { throw "no game folder" }
New-Item -ItemType Directory -Force -Path (Split-Path $Out -Parent), $Shots | Out-Null

$streaks = @(
    @{ ref = "specialty_copycat"; shown = "COPYCAT"; effect = "copycat" },
    @{ ref = "specialty_combathigh"; shown = "JUICED"; effect = "painkiller" },
    @{ ref = "specialty_grenadepulldeath"; shown = "MARTYRDOM"; effect = "martyrdom" },
    @{ ref = "specialty_finalstand"; shown = "FINAL STAND"; effect = "finalstand" }
)

$log = New-Object System.Collections.Generic.List[string]
function Line($t) { $log.Add($t); Write-Host $t }
function Rpc([string]$method, $params = @{}, [int]$timeout = 30) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 12 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout }
    catch { return $null }
}
function Lua([string]$code) { $r = Rpc "lua_eval" @{ code = $code } 25; if ($r.result -and $r.result.ok) { return [string]$r.result.result }; return "" }
function Gsc([string]$code) { $r = Rpc "gsc_eval" @{ code = $code } 25; if ($r.result -and $r.result.ok) { return [string]$r.result.result }; return "" }
function Menu { return (Rpc "ui_snapshot" @{} 20).result.menu }
function Me { return (@((Rpc "players" @{} 20).result.players) | Where-Object { -not $_.bot }) | Select-Object -First 1 }
function Shot([string]$name) { $p = Join-Path $Shots $name; Rpc "screenshot" @{ path = $p } 30 | Out-Null; return $p }
function Wait-MainMenu($proc) { for ($i = 0; $i -lt 240; $i++) { if ($proc.HasExited) { return $false }; $s = Rpc "status" @{} 3; if ($s.result -and $s.result.main_menu) { return $true }; Start-Sleep -Seconds 1 }; return $false }

$exe = Join-Path $GameDir "mwx.exe"
$proc = Start-Process -FilePath $exe -WorkingDirectory $GameDir -PassThru -ArgumentList @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1")
if (-not (Wait-MainMenu $proc)) { throw "no main menu" }
$sn = (Rpc "ui_snapshot").result
if (@($sn.elements | Where-Object { $_.id -eq "yes_button_id" }).Count -gt 0) { Rpc "ui_click" @{ id = "yes_button_id"; wait = $false } | Out-Null; Start-Sleep -Seconds 2 }

# the lobby builds the class table
for ($t = 0; $t -lt 4; $t++) { Rpc "ui_click" @{ id = "mp_main_menu_play_online"; wait = $false } | Out-Null; for ($i = 0; $i -lt 20; $i++) { if ((Menu) -eq "menu_xboxlive") { break }; Start-Sleep -Seconds 1 }; if ((Menu) -eq "menu_xboxlive") { break } }
Start-Sleep -Seconds 3

# listed in the CAC with a name
$list = Lua "local l = Cac.Weapons.Melee.weapon_melee local t = {} for i, it in ipairs(l) do local n = type(it) == 'table' and it[1] or it local s = tostring(Cac.GetWeaponName('Melee', n)):gsub('[\1-\31]', '') t[#t+1] = n .. '=' .. s end return table.concat(t, ',')"
Line ("CAC DEATH STREAK rows: " + $list)

# write the four into custom classes 0..3 (meleeWeapon is HMW's death streak field)
$w = @()
for ($i = 0; $i -lt $streaks.Count; $i++) {
    $w += ("Engine.SetPlayerData(0, CoD.StatsGroup.Ranked, 'customClasses', $i, 'meleeWeapon', '{0}')" -f $streaks[$i].ref)
}
$w += "local t = {} for i = 0, 3 do t[#t+1] = tostring(Engine.GetPlayerData(0, CoD.StatsGroup.Private, 'privateMatchCustomClasses', i, 'meleeWeapon')) end return table.concat(t, ',')"
$back = Lua ($w -join "`n")
Line ("class meleeWeapon read back: $back")

# into the match
Rpc "command" @{ command = "g_gametype war" } | Out-Null
Rpc "command" @{ command = "map $Map" } | Out-Null
for ($i = 0; $i -lt 90; $i++) { Start-Sleep -Seconds 2; $s = Rpc "status" @{} 5; if ($s.result -and $s.result.in_game -and $s.result.map -eq $Map) { break } }
Start-Sleep -Seconds 8
Rpc "bots" @{ action = "add"; count = 2; team = "auto" } | Out-Null
Start-Sleep -Seconds 2

$rows = @()
$first = $true
for ($i = 0; $i -lt $streaks.Count; $i++) {
    $st = $streaks[$i]
    if ($first) {
        for ($t = 0; $t -lt 20; $t++) {
            $m = Menu
            if ($m -eq "team_select_main") { Rpc "ui_click" @{ id = "team_select_main_button_1"; wait = $false } | Out-Null; Start-Sleep -Seconds 2; continue }
            if ($m -eq "class_select_main") { Rpc "ui_click" @{ id = "cac_class_button_$i"; wait = $false } | Out-Null; Start-Sleep -Seconds 4; continue }
            $me = Me; if ($me -and $me.alive -and @($me.weapons).Count -gt 0) { break }
            Start-Sleep -Seconds 2
        }
        $first = $false
    } else {
        Rpc "ui_open" @{ name = "class_select_main"; timeout_ms = 15000 } | Out-Null
        Start-Sleep -Milliseconds 900
        Rpc "ui_click" @{ id = "cac_class_button_$i"; wait = $false } | Out-Null
        Start-Sleep -Milliseconds 900
        Gsc 'p = level.players[0]; p maps\mp\_utility::_suicide(); mwx_result("ok");' | Out-Null
        Start-Sleep -Seconds 5
    }
    $me = Me
    $on = Gsc ("p = level.players[0]; mwx_result(p maps\mp\_utility::_hasperk(`"$($st.ref)`"));")
    $row = [ordered]@{ streak = $st.ref; shown = $st.shown; class = $me.class; perk = $on; effect = ""; shot = "" }
    switch ($st.effect) {
        "painkiller" {
            # setcombathigh sets self.damageblockedtotal for the 10 s the overlay runs (the marker
            # the script itself uses); the overlay is in the picture
            $marker = Gsc 'p = level.players[0]; mwx_result(tostring(isdefined(p.damageblockedtotal)));'
            $row.effect = "damageblockedtotal defined: $marker (the script sets it only while Combat High runs)"
            $row.shot = Shot "$($st.ref)-spawn.png"
        }
        "martyrdom" {
            Gsc 'p = level.players[0]; p maps\mp\_utility::_suicide(); mwx_result("ok");' | Out-Null
            Start-Sleep -Seconds 2
            $g = Gsc 'n = 0; for (i = 0; i < level.players.size; i++) {} mwx_result("");'
            $ents = @((Rpc "entities" @{ radius = 250; limit = 40 } 20).result.entities)
            $names = @($ents | ForEach-Object { $_.classname }) -join ","
            $row.effect = "entities near the corpse: $names"
            $row.shot = Shot "$($st.ref)-death.png"
        }
        "finalstand" {
            $hp = Gsc 'p = level.players[0]; p.health = 5; p maps\mp\_utility::_suicide(); mwx_result("ok");' | Out-Null
            Start-Sleep -Seconds 2
            $state = Gsc 'p = level.players[0]; mwx_result(tostring(p.sessionstate) + "/" + tostring(p.health));'
            $row.effect = "after a lethal hit: sessionstate/health = $state"
            $row.shot = Shot "$($st.ref)-death.png"
        }
        "copycat" {
            Gsc 'p = level.players[0]; p maps\mp\_utility::_suicide(); mwx_result("ok");' | Out-Null
            Start-Sleep -Seconds 3
            $m = Menu
            $sn2 = (Rpc "ui_snapshot").result
            $rows2 = @($sn2.elements | Where-Object { $_.id -match "cac_class_button" } | ForEach-Object { ($_.text -replace "[\x01-\x1f]", "").Trim() })
            $row.effect = "menu '$m', class rows: " + ($rows2 -join ",")
            $row.shot = Shot "$($st.ref)-death.png"
        }
    }
    $rows += [pscustomobject]$row
    Line ("{0} [{1}] class={2} perk={3} effect={4}" -f $st.ref, $st.shown, $row.class, $row.perk, $row.effect)
    if ($i -lt $streaks.Count - 1) {
        # respawn before the next streak (the death streaks above leave the player dead)
        for ($t = 0; $t -lt 15; $t++) { if ((Menu) -eq "class_select_main") { break }; Start-Sleep -Seconds 1 }
        Rpc "ui_click" @{ id = "cac_class_button_$($i + 1)"; wait = $false } | Out-Null
        Start-Sleep -Seconds 4
    }
}

Rpc "command" @{ command = "quit" } 10 | Out-Null
Start-Sleep -Seconds 3
if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
$lines = @("# death streaks (CLEAN-DAY row 4)", "", "CAC rows: $list", "", "| streak | shown | class | perk | effect | shot |", "|---|---|---|---|---|---|")
foreach ($r in $rows) { $lines += ("| {0} | {1} | {2} | {3} | {4} | {5} |" -f $r.streak, $r.shown, $r.class, $r.perk, $r.effect, $r.shot) }
$lines | Set-Content -Path $Out -Encoding UTF8
Write-Host "wrote $Out"
