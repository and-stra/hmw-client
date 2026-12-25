# streaks.ps1 - the killstreak-in-a-row driver (L11: mp_torqued crashed after ~8 streaks).
#
# Starts a test-mode client through the private-match lobby (the supported path), spawns in,
# grants the 13 hardpoints of H1's `_hardpoints.gsc` one after the other through the normal
# `_hardpoints::givehardpoint(name, level)` path and triggers each with actionslot 2, waiting
# between them. Reports in game / died / crash dump / the hardpoints that were triggered.
#
#   powershell -File tools\test\streaks.ps1 -Map mp_torqued -Runs 3 -StayS 30
#
# Everything stays on F: (logs in F:\hmw-workspace\tmp, results next to -Out).
param(
    [string]$Map = 'mp_torqued',
    [string]$Gametype = 'war',
    [int]$Port = 27099,
    [int]$NetPort = 27030,
    [int]$Runs = 3,
    [int]$WaitS = 3,
    [int]$StayS = 30,
    [string]$Out = '',
    [string]$GameDir = '',
    # ERA (OC-TESTS): the era of the run; empty = the client's default (hmw). Set on the command
    # line, before any zone loads (a dvar change later is too late for the map).
    [string]$Era = '',
    # the hardpoints of that era (era mwr 3, era mw2 15); default: H1's 13
    [string[]]$Streaks = @()
)
$ErrorActionPreference = 'Stop'
if (-not $GameDir) {
    $paths = 'F:\hmw-workspace\paths.json'
    $GameDir = (Get-Content $paths -Raw | ConvertFrom-Json).games.mwr_hmw
}
$Exe = Join-Path $GameDir 'mwx.exe'
$tmp = 'F:\hmw-workspace\tmp'
New-Item -ItemType Directory -Force $tmp | Out-Null
if (-not $Out) { $Out = Join-Path $tmp "streaks-$Map.csv" }
$hardpoints = @(
    'radar_mp', 'counter_radar_mp', 'airdrop_marker_mp', 'airdrop_trap_mp', 'sentry_mp',
    'predator_mp', 'ah6_mp', 'airstrike_mp', 'harrier_airstrike_mp', 'advanced_uav_mp',
    'stealth_airstrike_mp', 'helicopter_mp', 'pavelow_mp'
)
if ($Streaks.Count -gt 0) {
    # a comma/space separated list works from the command line ("-Streaks a,b,c" arrives as one
    # element of a [string[]] parameter)
    $list = @()
    foreach ($s in $Streaks) { $list += @($s -split '[,\s]+' | Where-Object { $_ }) }
    if ($list.Count -gt 0) { $hardpoints = $list }
}
# CF4-PRE (18 Dec): the streaks that refuse while something else is in the air (stock rule)
$needsAirspace = @('ah6_mp', 'harrier_airstrike_mp', 'helicopter_mp', 'pavelow_mp')
$hostGsc = 'h = undefined; foreach (p in level.players) { if (isdefined(p) && !isbot(p)) h = p; } '

function Rpc([string]$method, $params = @{}, [int]$timeout = 20) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 20 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec $timeout }
    catch { return $null }
}
function Gsc([string]$code) {
    $a = Rpc 'gsc_eval' @{ code = $hostGsc + $code } 30
    if ($a -and $a.result -and $a.result.ok) { return [string]$a.result.result }
    return 'error: ' + $(if ($a -and $a.result) { $a.result.error } else { 'no answer' })
}
function Press([string]$command) { $null = Rpc 'input' @{ action = 'press'; command = $command; ms = 200 } 10 }
# is the streak still in the player's list, and which step is he in: kept/used, weapon, remote, map selector
function Streak-State([string]$name) {
    return Gsc ('s = "used"; if (isdefined(h.pers["killstreaks"])) { foreach (k in h.pers["killstreaks"]) { if (isdefined(k) && k.streakname == "' + $name +
        '") s = "kept"; } } r = ""; if (h maps\mp\_utility::isusingremote()) r = " remote"; if (isdefined(h.selectinglocation)) r = r + " selector"; ' +
        'mwx_result(s + " " + h getcurrentweapon() + r);')
}
function Click($params) {
    for ($try = 0; $try -lt 10; $try++) {
        $a = Rpc 'ui_click' $params 45
        if ($a -and $a.result -and $a.result.ok) { return $a.result }
        Start-Sleep -Milliseconds 800
    }
    return $null
}
function Wait-Menu([string]$name, [int]$seconds = 60) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if ($script:proc.HasExited) { return $false }
        $s = Rpc 'ui_snapshot' @{} 15
        if ($s -and $s.result -and $s.result.menu -eq $name) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}

. (Join-Path $PSScriptRoot 'crash-lib.ps1')
# CF4-A: a client that still owns the debug port would answer for the new one
if (@(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue).Count) {
    throw "debug port $Port is already in use (another client is running): close it or pass -Port"
}
$rows = @()
foreach ($run in 1..$Runs) {
    $log = Join-Path $tmp "streaks-$Map-$run.out.log"
    $err = Join-Path $tmp "streaks-$Map-$run.err.log"
    $before = @(Get-ChildItem (Join-Path $GameDir 'minidumps') -Filter '*.zip' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
    $result = [ordered]@{ run = $run; map = $Map; in_game = $false; granted = 0; triggered = 0
        died = $false; exit_code = $null; crash_dump = $null; errors = @(); notes = @(); problems = '' }
    $proc = Start-Process -FilePath $Exe -WorkingDirectory $GameDir -PassThru -RedirectStandardOutput $log -RedirectStandardError $err -ArgumentList (@(
        '-mwx-test', '+set', 'mwx_test_mode', '1', '-debugport', "$Port", '+set', 'r_mode', '-1',
        '+set', 'r_customwidth', '1280', '+set', 'r_customheight', '720', '+set', 'net_port', "$NetPort") +
        $(if ($Era) { @('+set', 'mwx_era', $Era) } else { @() }))
    $script:proc = $proc
    try {
        $menu = $false
        for ($i = 0; $i -lt 180; $i++) {
            $s = Rpc 'status' @{} 5
            if ($s -and $s.result -and $s.result.main_menu) { $menu = $true; break }
            if ($proc.HasExited) { break }
            Start-Sleep -Seconds 1
        }
        if (-not $menu) { $result.errors += 'no main menu'; continue }
        Click @{ text = 'PLAY ONLINE'; expect_timeout_ms = 30000 } | Out-Null
        $null = Wait-Menu 'menu_xboxlive' 60
        Click @{ text = 'PRIVATE MATCH'; expect_menu = 'menu_xboxlive_privatelobby'; expect_timeout_ms = 30000 } | Out-Null
        $null = Wait-Menu 'menu_xboxlive_privatelobby' 60
        $null = Rpc 'set_dvar' @{ name = 'ui_mapname'; value = $Map }
        if ($Gametype) {
            # CF4-PRE (18 Dec): pick the mode like the mode menu does. The dvars alone left Team Deathmatch's match
            # rules in place, so sab ran with a 1 s bomb, no plant time and a score limit of 75.
            # The menu's own loader: gametype + the mode's default rules (+ our party mode defaults).
            $lua = "local label = Cac.GameModes.Data.Party.Label; mwx_choosing_mode = true; " +
                "local ok, err = pcall(LUI.mp_menus.MPGameModeSelectMenu.LoadGameTypeRecipe, '$Gametype', Cac.GameModes.Group.Standard); mwx_choosing_mode = false; " +
                "if not ok then return 'error: ' .. tostring(err) end; local s = '$Gametype'; " +
                "for _, k in ipairs({'timeLimit', 'scoreLimit', 'numLives'}) do s = s .. ' ' .. k .. '=' .. tostring(MatchRules.GetData('commonOption', k)) end; return s"
            $rules = Rpc 'lua_eval' @{ code = $lua } 20
            if (-not $rules -or $rules.result.result -notmatch 'timeLimit') { $result.errors += 'match rules not set' }
            $null = Rpc 'set_dvar' @{ name = 'ui_gametype'; value = $Gametype }
            $null = Rpc 'set_dvar' @{ name = 'g_gametype'; value = $Gametype }
        }
        # the run takes about 7 min with the airspace waits: no match end in between
        $null = Rpc 'lua_eval' @{ code = "return tostring(pcall(MatchRules.SetData, 'commonOption', 'timeLimit', 0))" } 20
        Start-Sleep -Seconds 2
        Click @{ id = 'menu_xboxlive_privatelobby_button_0'; wait = $false } | Out-Null
        for ($i = 0; $i -lt 240; $i++) {
            if ($proc.HasExited) { break }
            $s = Rpc 'status' @{} 5
            if ($s -and $s.result -and $s.result.in_game) { $result.in_game = $true; break }
            Start-Sleep -Seconds 1
        }
        if ($result.in_game) {
            # team select -> class pick, so the player has a class and the streaks have a target
            Click @{ id = 'team_select_main_button_0'; expect_timeout_ms = 20000 } | Out-Null
            $snap = $null
            for ($k = 0; $k -lt 30; $k++) {
                $snap = (Rpc 'ui_snapshot' @{} 15).result
                if ($snap -and $snap.menu -eq 'class_select_main') { break }
                Start-Sleep -Seconds 1
            }
            if ($snap -and $snap.menu -eq 'class_select_main') {
                $btn = @($snap.elements | Where-Object { $_.id -match 'button_0$' -and $_.id -notmatch 'team_select' }) | Select-Object -First 1
                if ($btn) { Click @{ id = $btn.id; expect_timeout_ms = 20000 } | Out-Null }
            }
            # no streak works before the prematch countdown has ended
            for ($k = 0; $k -lt 30; $k++) {
                if ((Gsc 'r = "wait"; if (maps\mp\_utility::gameflag("prematch_done") && isalive(h)) r = "go"; mwx_result(r);') -eq 'go') { break }
                Start-Sleep -Seconds 2
            }
            Start-Sleep -Seconds 3
            # CF4-PRE (18 Dec): "triggered" counted key presses, so a sentry that was never put down and an airstrike
            # without a target passed. A streak counts now when it has left the player's list (the script's own
            # "used" state). The player cannot die, and the streaks go to the player only.
            foreach ($hp in $hardpoints) {
                if ($proc.HasExited) { $result.died = $true; break }
                if ($needsAirspace -contains $hp) {
                    for ($k = 0; $k -lt 30; $k++) {
                        $busy = Gsc 'r = "free"; if (isdefined(level.littlebirdguard) || level.littlebirds > 0 || isdefined(level.chopper) || level.planes > 0) r = "busy"; mwx_result(r);'
                        if ($busy -ne 'busy') { break }
                        Start-Sleep -Seconds 4
                    }
                }
                $state = ''
                foreach ($attempt in 1..2) {
                    $given = Gsc ('h.maxhealth = 100000; h.health = 100000; h.pers["killstreaks"] = []; h thread maps\mp\gametypes\_hardpoints::givehardpoint("' + $hp + '", 1); mwx_result("given");')
                    if ($attempt -eq 1) { if ($given -eq 'given') { $result.granted++ } else { $result.errors += "give ${hp}: $given" } }
                    Start-Sleep -Seconds 2
                    if ($hp -eq 'sentry_mp') {
                        # CLEAN-FIX-5: a wall or a care package in front of the player blocks the sentry (aground_ss),
                        # that is not the map's fault: turn to a free direction, else go to a spawn point that has one
                        $free = Gsc ('spots = getentarray("mp_tdm_spawn", "classname"); r = "no free spot"; for (i = -1; i < spots.size && r != "free"; i++) { ' +
                            'if (i >= 0) { h setorigin(spots[i].origin); wait 0.5; } yaw = h getplayerangles()[1]; ' +
                            'for (y = 0; y < 360 && r != "free"; y += 45) { h setplayerangles((0, yaw + y, 0)); if (h canplayerplacesentry(1, 22)["result"]) r = "free"; } } mwx_result(r);')
                        if ($free -ne 'free') { $result.notes += "sentry_mp: $free" }
                    }
                    Press '+actionslot 4'
                    Start-Sleep -Seconds 2
                    # marker = throw, sentry = put down, predator = fire, airstrikes = place + direction
                    if ($hp -match 'airdrop|sentry|predator|airstrike') {
                        Press '+attack'
                        Start-Sleep -Milliseconds 1500
                        if ($hp -match 'airstrike') { Press '+attack'; Start-Sleep -Seconds 1 }
                    }
                    Start-Sleep -Seconds 3
                    $state = Streak-State $hp
                    if ($state -match '^used' -or $proc.HasExited) { break }
                    if ($attempt -eq 1) { $result.notes += "${hp}: second try ($state)" }
                }
                if ($state -match '^used') { $result.triggered++ } else { $result.errors += "not used ${hp}: $state" }
                for ($k = 0; $k -lt 15 -and $state -match ' remote'; $k++) { Start-Sleep -Seconds 2; $state = Streak-State $hp }
                if ($state -match ' remote') { $result.errors += "${hp}: the player did not come back from the remote view" }
                Start-Sleep -Seconds $WaitS
            }
            Start-Sleep -Seconds $StayS
            if ($proc.HasExited) { $result.died = $true }
        }
    } finally {
        # CF4-A: a client that is writing its dump has not exited yet
        if ($menu -and (Test-ClientCrashed $proc $GameDir $before { [bool](Rpc 'status' @{} 10) })) {
            $result.died = $true
            $null = $proc.WaitForExit(30000)
        }
        if (-not $proc.HasExited) { $null = Rpc 'command' @{ command = 'quit' } 5; if (-not $proc.WaitForExit(15000)) { try { $proc.Kill() } catch {} } }
        $result.exit_code = if ($proc.HasExited) { $proc.ExitCode } else { $null }
        Start-Sleep -Seconds 2
        $own = @(Get-OwnDumps $GameDir $proc.Id $before | Where-Object { -not $_.first_chance })
        if ($own.Count) {
            $result.died = $true
            $result.crash_dump = ($own[0].address + ' ' + $own[0].name + ' ' + (@($own[0].assets) -join ' ')).Trim()
        }
    }
    $result.problems = (@($result.errors) + @($result.notes)) -join ' | '
    $row = [pscustomobject]$result
    $rows += $row
    $rows | Select-Object -Property * -ExcludeProperty errors, notes | Export-Csv -NoTypeInformation -Path $Out
    "run $run : in_game=$($row.in_game) granted=$($row.granted) triggered=$($row.triggered) died=$($row.died) crash=$($row.crash_dump) errors=$($row.errors.Count) $($row.problems)"
}
$rows | Format-Table -AutoSize | Out-String
