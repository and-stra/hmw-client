# mode-run.ps1 - one private-match run of one map + gametype (the e2e checker's worker).
#
# AW-FINISH F5: this is the proven live driver from work\aw-last\aw-run.ps1 (AW-FIX-2 v2), moved into
# tools\test so tools\test\e2e-map.ps1 can drive it without depending on a work folder. It starts a
# test-mode client, goes through the private-match lobby (the user's path), sets map/gametype, starts,
# waits in game, spawns 6 bots, spawns the player, optionally runs gsc_evals, stays N seconds (crash
# gate), and reports in game / died / crash dump / console errors / missing-asset log delta.
#
# AW-FINISH additions: -MoveCheck (bot movement + bot score, for the e2e "bots move / bots score"
# check) and -Quit (default: quit at the end, so a lane runs one mode at a time).
#
#   powershell -File tools\test\mode-run.ps1 -Map mp_greenband -Gametype war -Bots 6 -Spawn -StayS 45
#   ... -MoveCheck -Out <json> -MissingLogOut <txt> -ConsoleOut <txt> -ShotDir <dir>
param(
    [string]$Map = 'mp_greenband',
    [string]$Gametype = '',
    # the lobby group the mode lives in: Standard, Party (gunfight/gridiron/hunted), ...
    [string]$Group = 'Standard',
    [int]$Bots = 0,
    [int]$Port = 27099,
    [int]$NetPort = 27030,
    [string]$ShotDir = '',
    [int]$LoadTimeoutS = 240,
    [int]$StayS = 0,
    [int]$ShotEveryS = 3,
    [string]$Out = '',
    [string[]]$Eval = @(),
    [string]$EvalFile = '',
    [int]$EvalWaitS = 8,
    [switch]$UseStreaks,
    [switch]$Spawn,
    [string]$MissingLogOut = '',
    [string[]]$LateEval = @(),
    [int]$LateWaitS = 6,
    [string]$ConsoleOut = '',
    # AW-BOTS: write the raw `players` samples (one per SampleEveryS of the stay) as JSON
    [string]$PlayersOut = '',
    # AW-FINISH F5: bot movement + bot score. CLEAN-FIX-1 F1b: sampled every SampleEveryS during the
    # whole stay (two samples right after the spawn sat inside the prematch freeze and read 0 of 6).
    [switch]$MoveCheck,
    [int]$SampleEveryS = 15,
    # CLEAN-FIX-1 F1f: the match-end check runs through this lobby path; -Dvars are set before the
    # start click (scr_war_timelimit=1), -MatchEnd watches for the end from this client's own RPC only.
    [string[]]$Dvars = @(),
    [switch]$MatchEnd,
    # CF4-A: end the match with the end_match RPC after this many seconds of the stay (with -MatchEnd)
    [int]$EndMatchAtS = 45,
    [switch]$NoQuit,
    # ERA (OC-TESTS): the era of the run; empty = the client's default (hmw). Set on the command
    # line, before any zone loads (a dvar change later is too late for the map).
    [string]$Era = '',
    # a second game folder (the lane); default: the real game folder
    [string]$GameDir = 'F:\games\Call of Duty Modern Warfare Remastered'
)
$ErrorActionPreference = 'Stop'
$Exe = Join-Path $GameDir 'mwx.exe'
. (Join-Path $PSScriptRoot 'crash-lib.ps1')
# CF4-A: a client that still owns the debug port would answer for the new one
if (@(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue).Count) {
    throw "debug port $Port is already in use (another client is running): close it or pass -Port"
}
$missingLog = Join-Path $GameDir 'mwx-logs\missing-assets.log'
$before = @(Get-ChildItem (Join-Path $GameDir 'minidumps') -Filter '*.zip' | Sort-Object Name | Select-Object -ExpandProperty Name)
$missingBefore = if (Test-Path $missingLog) { (Get-Content $missingLog | Measure-Object -Line).Lines } else { 0 }
$missingTimeBefore = if (Test-Path $missingLog) { (Get-Item $missingLog).LastWriteTimeUtc } else { [datetime]::MinValue }
if ($ShotDir) { New-Item -ItemType Directory -Force $ShotDir | Out-Null }

function Rpc([string]$method, $params = @{}, [int]$timeout = 20) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 20 -Compress
    try {
        return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec $timeout
    } catch {
        return $null
    }
}
function Click($params) {
    for ($try = 0; $try -lt 10; $try++) {
        $answer = Rpc 'ui_click' $params 45
        if ($answer -and $answer.result -and $answer.result.ok) { return $answer.result }
        Start-Sleep -Milliseconds 800
    }
    return $null
}
function Wait-MainMenu([int]$seconds = 180) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if ($script:proc -and $script:proc.HasExited) { return $false }
        $s = Rpc 'status' @{} 15
        if ($s -and $s.result -and $s.result.main_menu) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}
function Wait-Menu([string]$name, [int]$seconds = 60) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if ($script:proc -and $script:proc.HasExited) { return $false }
        $s = Rpc 'ui_snapshot' @{} 15
        if ($s -and $s.result -and $s.result.menu -eq $name) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}
function Shot([string]$path) {
    if (-not $path) { return }
    $null = Rpc 'screenshot' @{ path = ($path -replace '\\', '/') } 30
}

$log = Join-Path 'F:\hmw-workspace\tmp' "aw-run-$Port.out.log"
$err = Join-Path 'F:\hmw-workspace\tmp' "aw-run-$Port.err.log"
$proc = $null
$script:proc = $null
$result = [ordered]@{ map = $Map; gametype = $Gametype; pid = $null; menu = $false; started = $false
    in_game = $false; stayed_s = 0; died = $false; exit_code = $null; crash_dump = $null; shots = @(); new_dumps = @()
    # CF4-A: outcome = ok | start-fail (no main menu, or the Arxan crash C1/C5 before the map) |
    # load-fail | crash | quit-crash (the match was fine, the client died while closing)
    com_error = ''; rules = ''; outcome = ''; crash_address = ''; crash_assets = @(); quit_crash = $null; start_fails = @(); end_match = ''
    bots = 0; moved_bots = 0; bot_score = 0; bot_kills = 0; spawn_menu = ''; players_error = ''
    player_samples = @(); match_ended = $false; match_end_s = 0; match_end_menu = ''
    level = $null; level_end = $null; level_best = $null
    evals = [ordered]@{}; missing = @(); errors = @() }

try {
    # a cold start that dies in Arxan (STAB-16, ~5%) is retried once, like the test runners
    foreach ($attempt in 1..2) {
        $proc = Start-Process -FilePath $Exe -WorkingDirectory $GameDir -PassThru -RedirectStandardOutput $log -RedirectStandardError $err -ArgumentList (@(
            '-mwx-test', '+set', 'mwx_test_mode', '1', '-debugport', "$Port", '+set', 'r_mode', '-1',
            '+set', 'r_customwidth', '1280', '+set', 'r_customheight', '720', '+set', 'net_port', "$NetPort") +
            $(if ($Era) { @('+set', 'mwx_era', $Era) } else { @() }))
        $script:proc = $proc
        $result.pid = $proc.Id
        $result.menu = Wait-MainMenu 180
        if ($result.menu) { break }
        $result.errors += "no main menu (attempt $attempt)"
        $own = @(Get-OwnDumps $GameDir $proc.Id $before)
        $result.start_fails += [pscustomobject]@{ pid = $proc.Id; exit_code = if ($proc.HasExited) { $proc.ExitCode } else { $null }
            dumps = @($own | ForEach-Object { $_.name + ' ' + $_.address }) }
        if (-not $proc.HasExited) { $null = Rpc 'command' @{ command = 'quit' } 5; if (-not $proc.WaitForExit(10000)) { try { $proc.Kill() } catch {} } }
        Start-Sleep -Seconds 5
    }
    if ($result.menu) {
        $result.errors = @($result.errors | Where-Object { $_ -notmatch 'no main menu' })
        Click @{ text = 'PLAY ONLINE'; expect_timeout_ms = 30000 } | Out-Null
        if (-not (Wait-Menu 'menu_xboxlive' 60)) { $result.errors += 'play online failed' }
        Click @{ text = 'PRIVATE MATCH'; expect_menu = 'menu_xboxlive_privatelobby'; expect_timeout_ms = 30000 } | Out-Null
        if (-not (Wait-Menu 'menu_xboxlive_privatelobby' 60)) { $result.errors += 'private match failed' }

        $null = Rpc 'set_dvar' @{ name = 'ui_mapname'; value = $Map }
        if ($Gametype) {
            # CF4-PRE (18 Dec): pick the mode like the mode menu does. The dvars alone left Team Deathmatch's match
            # rules in place, so sab ran with a 1 s bomb, no plant time and a score limit of 75.
            # The menu's own loader: gametype + the mode's default rules (+ our party mode defaults).
            $lua = "local label = Cac.GameModes.Data.Party.Label; mwx_choosing_mode = true; " +
                "local ok, err = pcall(LUI.mp_menus.MPGameModeSelectMenu.LoadGameTypeRecipe, '$Gametype', Cac.GameModes.Group.$Group); mwx_choosing_mode = false; " +
                "if not ok then return 'error: ' .. tostring(err) end; local s = '$Gametype'; " +
                "for _, k in ipairs({'timeLimit', 'scoreLimit', 'numLives'}) do s = s .. ' ' .. k .. '=' .. tostring(MatchRules.GetData('commonOption', k)) end; return s"
            $rules = Rpc 'lua_eval' @{ code = $lua } 20
            $result.rules = if ($rules -and $rules.result) { [string]$rules.result.result } else { '' }
            $null = Rpc 'set_dvar' @{ name = 'ui_gametype'; value = $Gametype }
            $null = Rpc 'set_dvar' @{ name = 'g_gametype'; value = $Gametype }
        }
        if ($ShotDir) {
            Start-Sleep -Seconds 3   # let the map card redraw for the selected map
            $card = Join-Path $ShotDir ("lobby-card-{0}.png" -f $Map)
            Shot $card
            $result.shots += $card
        }
        # CLEAN-FIX-1 F1f: match settings before the start click (e.g. scr_war_timelimit=1)
        foreach ($dv in @($Dvars)) {
            if (-not $dv) { continue }
            $kv = $dv -split '=', 2
            if ($kv.Count -eq 2) { $null = Rpc 'set_dvar' @{ name = $kv[0].Trim(); value = $kv[1].Trim() } }
        }
        $click = Click @{ id = 'menu_xboxlive_privatelobby_button_0'; wait = $false }
        $result.started = [bool]$click
        if (-not $result.started) { $result.errors += 'start click failed' }
    }

    # loading: screenshot + poll for in game
    $deadline = (Get-Date).AddSeconds($LoadTimeoutS)
    $i = 0
    $consoleSeen = New-Object System.Collections.Generic.List[string]
    while ($result.started -and (Get-Date) -lt $deadline) {
        $i++
        if ($proc.HasExited) { $result.died = $true; break }
        if ($ConsoleOut) {
            $cl = @((Rpc 'console' @{ lines = 400 } 25).result)
            foreach ($l in $cl) { if ($l -and -not $consoleSeen.Contains([string]$l)) { $consoleSeen.Add([string]$l) } }
        }
        if ($ShotDir) {
            $shot = Join-Path $ShotDir ('{0}-load-{1:D2}.png' -f $Map, $i)
            Shot $shot
            $result.shots += $shot
        }
        $s = Rpc 'status' @{} 20
        if ($s -and $s.result -and $s.result.in_game) { $result.in_game = $true; break }
        Start-Sleep -Seconds $ShotEveryS
    }

    if ($result.in_game) {
        # CLEAN-FIX-1 F1c: spawnBot is sent once and bots.cpp drops it silently when can_add() is
        # false, so the count is polled for up to 30 s and the missing bots are asked for again
        # (max 3 times). A `players` error is recorded as players_error, not as "no bots".
        if ($Bots -gt 0) {
            $null = Rpc 'command' @{ command = "spawnBot $Bots" } 20
            $want = $Bots
            for ($try = 0; $try -lt 3; $try++) {
                Start-Sleep -Seconds 5
                $p = Rpc 'players' @{} 30
                if (-not $p -or -not $p.result) { $result.players_error = 'players rpc failed'; break }
                $have = @($p.result.players | Where-Object { $_.bot }).Count
                if ($have -ge $want) { break }
                $null = Rpc 'command' @{ command = "spawnBot $($want - $have)" } 20
            }
        }
        Start-Sleep -Seconds 2
        if ($Spawn) {
            # team select -> AUTO-ASSIGN -> class pick, so the HUD and the streaks exist. Not every
            # mode has a team select (dm/free-for-all goes straight to the class list), so the menu is
            # polled first and a mode without either menu is not a failure (AW-FINISH F5: a blind
            # click retried 10x with 45 s timeouts and cost 7 min per dm run).
            $snap = $null
            for ($k = 0; $k -lt 20; $k++) {
                $snap = (Rpc 'ui_snapshot' @{} 15).result
                if ($snap -and $snap.menu -match 'team_select_main|class_select_main') { break }
                Start-Sleep -Seconds 1
            }
            if ($snap -and $snap.menu -eq 'team_select_main') {
                Click @{ id = 'team_select_main_button_0'; expect_timeout_ms = 20000 } | Out-Null
                for ($k = 0; $k -lt 25; $k++) {
                    $snap = (Rpc 'ui_snapshot' @{} 15).result
                    if ($snap -and $snap.menu -eq 'class_select_main') { break }
                    Start-Sleep -Seconds 1
                }
            }
            if ($snap -and $snap.menu -eq 'class_select_main') {
                $btn = @($snap.elements | Where-Object { $_.id -match 'cac_class_button_5$' }) | Select-Object -First 1
                if (-not $btn) { $btn = @($snap.elements | Where-Object { $_.id -match 'button_0$' -and $_.id -notmatch 'team_select' }) | Select-Object -First 1 }
                if ($btn) { Click @{ id = $btn.id; expect_timeout_ms = 20000 } | Out-Null }
                Start-Sleep -Seconds 5
            }
            else { $result.spawn_menu = 'none' }
            if ($ShotDir) { Shot (Join-Path $ShotDir ("{0}-spawned.png" -f $Map)) }
        }
        # EVENING-FIX-14DEC: the match state (team score, nodes, objective flags) from the
        # level-loaded _debug.gsc. The gsc_eval path compiles an _eval_N script per process and
        # answered on 1 of 4 runs, so the score is read here and not with -LateEval.
        $lvl = Rpc 'level_info' @{} 30
        if ($lvl -and $lvl.result) { $result.level = $lvl.result }
        # AW-FINISH F5: "bots move" + "bots score". CLEAN-FIX-1 F1b: the samples are taken every
        # SampleEveryS during the stay (see the stay loop) - two samples 10 s after the spawn sat
        # inside the prematch freeze and reported "0 of 6 moved" on maps where the bots played.
        $evals = @($Eval)
        if ($EvalFile -and (Test-Path $EvalFile)) {
            $evals += @([IO.File]::ReadAllLines($EvalFile) | Where-Object { $_ -and -not $_.StartsWith('#') })
        }
        $n = 0
        foreach ($code in $evals) {
            $n++
            $answer = Rpc 'gsc_eval' @{ code = $code } 30
            $inner = if ($answer) { $answer.result } else { $null }
            $value = if ($inner -and $inner.ok) { [string]$inner.result } else { "ERROR: $($inner.error)" }
            $result.evals["eval$n"] = "$code => $value"
            if ($ShotDir) {
                Start-Sleep -Seconds $EvalWaitS
                Shot (Join-Path $ShotDir ("{0}-eval-{1:D2}.png" -f $Map, $n))
            }
        }
        if ($UseStreaks) {
            # a granted hardpoint is used with the actionslot key (keys_mp.cfg: N/7/5/6 = slot 1..4)
            foreach ($slot in 1..4) {
                $null = Rpc 'input' @{ action = 'press'; command = "+actionslot $slot"; ms = 200 } 10
                Start-Sleep -Seconds 2
                if ($ShotDir) { Shot (Join-Path $ShotDir ("{0}-slot{1}.png" -f $Map, $slot)) }
            }
        }
        if ($ShotDir) {
            $ingame = Join-Path $ShotDir ("{0}-ingame.png" -f $Map)
            Shot $ingame
            $result.shots += $ingame
        }
        # script errors of the load/spawn (mode sweep, sab/ph): the console tail after in game
        $lines = @((Rpc 'console' @{ lines = 400 } 20).result)
        $errs = @($lines | Where-Object { $_ -match 'Error processing event|LUA ERROR|\[string "|Sys_Error|script error|^Error' })
        foreach ($e in $errs) { $result.errors += [string]$e }
        # stay in game: the crash gate (>= 2 min) and the shot of a late HUD state
        $stayDeadline = (Get-Date).AddSeconds($StayS)
        $t0 = Get-Date
        $sampleAt = 0
        $samples = @()
        while ((Get-Date) -lt $stayDeadline) {
            if ($proc.HasExited) { $result.died = $true; break }
            Start-Sleep -Seconds 5
            $result.stayed_s = [int]((Get-Date) - $t0).TotalSeconds
            # EVENING-FIX-14DEC: sample the match state during the stay. A koth match can end before
            # the stay does (then the end-of-stay read is the lobby, mp_vlobby_room), so keep the
            # sample with the highest team score of the map's own level.
            # CLEAN-FIX-1 F1b: the same 15 s tick takes a `players` sample (per bot: alive, origin,
            # team, score, kills), so "moved" is measured over the whole stay, not in the freeze.
            if ($result.stayed_s -ge $sampleAt) {
                $sampleAt = $result.stayed_s + $SampleEveryS
                $s = Rpc 'level_info' @{} 20
                if ($s -and $s.result -and $s.result.map -eq $Map) {
                    $score = [int]$s.result.allies + [int]$s.result.axis
                    $best = if ($result.level_best) { [int]$result.level_best.allies + [int]$result.level_best.axis } else { -1 }
                    if ($score -gt $best) {
                        $s.result | Add-Member -NotePropertyName at_s -NotePropertyValue $result.stayed_s -Force
                        $result.level_best = $s.result
                    }
                }
                if ($MoveCheck) {
                    $pp = Rpc 'players' @{} 25
                    if ($pp -and $pp.result) {
                        $snap = @($pp.result.players | ForEach-Object {
                            [pscustomobject]@{ name = [string]$_.name; bot = [bool]$_.bot; alive = [bool]$_.alive
                                origin = @($_.origin); team = $_.team; score = [int]$_.score; kills = [int]$_.kills } })
                        $samples += , [pscustomobject]@{ at_s = $result.stayed_s; players = $snap }
                    }
                    elseif (-not $result.players_error) { $result.players_error = 'players rpc failed' }
                }
                # CLEAN-FIX-1 F1e: the console every 15 s - the per-map missing-asset names and the
                # script errors come from this client, not from the shared missing-assets.log.
                $cl = @((Rpc 'console' @{ lines = 400 } 25).result)
                foreach ($l in $cl) { if ($l -and -not $consoleSeen.Contains([string]$l)) { $consoleSeen.Add([string]$l) } }
                # CF4-A: end the match for real (the gametype's own time-limit handler)
                if ($MatchEnd -and -not $result.end_match -and $result.stayed_s -ge $EndMatchAtS) {
                    $em = Rpc 'end_match' @{} 20
                    $result.end_match = if ($em -and $em.result -and $em.result.answer) { [string]$em.result.answer }
                        elseif ($em -and $em.result) { 'error: ' + $em.result.error } else { '' }
                }
                # CLEAN-FIX-1 F1f: the match end, from this client's own RPC only
                if ($MatchEnd -and -not $result.match_ended) {
                    $st = Rpc 'status' @{} 20
                    $sn = (Rpc 'ui_snapshot' @{} 15).result
                    $li = Rpc 'level_info' @{} 20
                    $menu = if ($sn) { [string]$sn.menu } else { '' }
                    if ($menu -match 'postgame|intermission|gameover|scoreboard' -or
                        ($li -and $li.result -and $li.result.map -eq 'mp_vlobby_room') -or
                        ($st -and $st.result -and -not $st.result.in_game -and $menu)) {
                        $result.match_ended = $true
                        $result.match_end_s = $result.stayed_s
                        $result.match_end_menu = $menu
                    }
                }
            }
            if ($ShotDir -and $result.stayed_s -ge 60 -and $result.stayed_s % 60 -lt 5) {
                Shot (Join-Path $ShotDir ('{0}-stay-{1:D3}.png' -f $Map, $result.stayed_s))
            }
        }
        # CLEAN-FIX-1 F1b: "moved" = two samples of the same bot, both alive, more than 40 units apart;
        # score/kills = the highest value seen per bot. Bots = the highest count in any sample.
        if ($MoveCheck -and $samples.Count)
        {
            $byName = @{}
            foreach ($smp in $samples) {
                foreach ($p in @($smp.players | Where-Object { $_.bot })) {
                    if (-not $byName.ContainsKey($p.name)) { $byName[$p.name] = @() }
                    $byName[$p.name] += , [pscustomobject]@{ at_s = $smp.at_s; alive = $p.alive; origin = $p.origin
                        score = $p.score; kills = $p.kills }
                }
            }
            $moved = 0
            $scoreMax = 0
            $killsMax = 0
            foreach ($name in $byName.Keys) {
                $list = @($byName[$name])
                $smax = 0; $kmax = 0
                foreach ($e in $list) { if ($e.score -gt $smax) { $smax = $e.score }; if ($e.kills -gt $kmax) { $kmax = $e.kills } }
                $scoreMax += $smax
                $killsMax += $kmax
                $didMove = $false
                for ($a = 0; $a -lt $list.Count -and -not $didMove; $a++) {
                    if (-not $list[$a].alive) { continue }
                    for ($b = $a + 1; $b -lt $list.Count; $b++) {
                        if (-not $list[$b].alive) { continue }
                        $o1 = @($list[$a].origin); $o2 = @($list[$b].origin)
                        if ($o1.Count -lt 3 -or $o2.Count -lt 3) { continue }
                        $d = [math]::Sqrt([math]::Pow($o2[0] - $o1[0], 2) + [math]::Pow($o2[1] - $o1[1], 2) + [math]::Pow($o2[2] - $o1[2], 2))
                        if ($d -gt 40) { $didMove = $true; break }
                    }
                }
                if ($didMove) { $moved++ }
            }
            $result.bots = $byName.Count
            $result.moved_bots = $moved
            $result.bot_score = [int]$scoreMax
            $result.bot_kills = [int]$killsMax
        }
        if ($MoveCheck) { $result.player_samples = @($samples) }
        if ($PlayersOut) { ($samples | ConvertTo-Json -Depth 6) | Set-Content -Path $PlayersOut -Encoding UTF8 }
        # AW-LAST: a second eval round after the stay (capture/move checks that need time)
        # EVENING-FIX-14DEC: the end-of-stay level state, read the same way (level_info, no compile)
        $lvl = Rpc 'level_info' @{} 30
        if ($lvl -and $lvl.result) { $result.level_end = $lvl.result }
        $n = 100
        foreach ($code in @($LateEval)) {
            if (-not $code) { continue }
            $n++
            if ($proc.HasExited) { $result.died = $true; break }
            $answer = Rpc 'gsc_eval' @{ code = $code } 30
            $inner = if ($answer) { $answer.result } else { $null }
            $value = if ($inner -and $inner.ok) { [string]$inner.result } else { "ERROR: $($inner.error)" }
            $result.evals["late$n"] = "$code => $value"
            Start-Sleep -Seconds $LateWaitS
        }
        if ($ShotDir) { Shot (Join-Path $ShotDir ("{0}-late.png" -f $Map)) }
    }
} finally {
    if (-not $proc.HasExited) { $proc.Refresh() }
    # CF4-A: a client that is busy writing its crash dump has not exited yet - matrix 3 counted those as ok
    if ($result.menu -and (Test-ClientCrashed $proc $GameDir $before { [bool](Rpc 'status' @{} 10) })) {
        $result.died = $true
        $null = $proc.WaitForExit(30000)
    }
    if ($ConsoleOut -and $consoleSeen) { $consoleSeen | Set-Content $ConsoleOut -Encoding utf8 }
    $result.exit_code = if ($proc.HasExited) { $proc.ExitCode } else { $null }
    Start-Sleep -Seconds 2
    $after = @(Get-ChildItem (Join-Path $GameDir 'minidumps') -Filter '*.zip' | Sort-Object Name | Select-Object -ExpandProperty Name)
    $new = @($after | Where-Object { $before -notcontains $_ })
    # F6: with several lanes one GAME\minidumps folder is shared, so a dump that appeared during this
    # run is only ours when our client actually exited (a first-chance dump is written while it lives).
    # CF4-A: matched by the process id inside the dump.
    $own = @(Get-OwnDumps $GameDir $proc.Id $before | Where-Object { -not $_.first_chance })
    if ($own.Count) {
        $result.died = $true
        $result.crash_dump = $own[0].name
        $result.crash_address = $own[0].address
        $result.crash_assets = @($own[0].assets)
    }
    # CLEAN-STATE (15 Dec): list every dump that appeared during the run too - a C1 trap at PLAY ONLINE
    # writes a first-chance dump and the client may live on stalled (died stays false), so a failed
    # start was reported with no dump at all. Single-lane runs: these are this client's.
    $result.new_dumps = $new
    # CLEAN-FIX-1 F1e: 3 lanes share ONE mwx-logs\missing-assets.log, so a name lands on the wrong
    # map. Take this client's own lines instead: its redirected stdout (tmp\aw-run-<port>.out.log,
    # "missing asset (default fallback): <type>,<name>") plus the console samples taken in the stay.
    $missingNames = New-Object System.Collections.Generic.List[string]
    # CLEAN-FIX-1 (Claude 16 Dec): the client still holds the stdout redirect handle here (the quit is
    # below), so [IO.File]::ReadAllLines threw a sharing violation. Read with FileShare.ReadWrite.
    if (Test-Path $log) {
        $logText = ''
        try {
            $fs = [IO.FileStream]::new($log, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
            $sr = [IO.StreamReader]::new($fs); $logText = $sr.ReadToEnd(); $sr.Dispose(); $fs.Dispose()
        } catch { }
        foreach ($l in ($logText -split "`r?`n")) {
            $mm = [regex]::Match([string]$l, 'missing asset \(default fallback\):\s*(\S.*)$')
            if ($mm.Success) { $n = $mm.Groups[1].Value.Trim(); if (-not $missingNames.Contains($n)) { $missingNames.Add($n) } }
        }
    }
    foreach ($l in @($consoleSeen)) {
        $mm = [regex]::Match([string]$l, 'missing asset \(default fallback\):\s*(\S.*)$')
        if ($mm.Success) { $n = $mm.Groups[1].Value.Trim(); if (-not $missingNames.Contains($n)) { $missingNames.Add($n) } }
    }
    $result.missing = @($missingNames)
    if ($MissingLogOut -and $missingNames.Count) { $missingNames | Set-Content -Path $MissingLogOut -Encoding UTF8 }
    if (-not $NoQuit -and -not $proc.HasExited) {
        $null = Rpc 'command' @{ command = 'quit' } 5
        $closed = $proc.WaitForExit(15000)
        if (-not $closed) { Start-Sleep -Seconds 5 }
        $own = @(Get-OwnDumps $GameDir $proc.Id $before | Where-Object { -not $_.first_chance })
        if ($own.Count -and -not $result.died) {
            $result.quit_crash = $own[0].name + ' ' + $own[0].address
        }
        if (-not $proc.HasExited) { try { $proc.Kill() } catch {} }
    }
    # C1/C5, the known Arxan start crashes, also hit after the menu (PLAY ONLINE, lobby). Before the map is
    # loaded they say nothing about the map; any other address stays a crash.
    # They often leave only a first-chance dump, so those count here too.
    # CLEAN-FIX-5 item 8: a Com_Error closes the client without a crash dump ("silent exit" in matrix 4);
    # the client writes the reason with its pid into hang.log.
    $hangLog = Join-Path $GameDir 'mwx-logs\hang.log'
    if (Test-Path $hangLog) {
        $mine = @([IO.File]::ReadAllText($hangLog) -split '(?m)^(?=\d{4}(?:-\d\d){5}  )' |
            Where-Object { $_ -match ("^\S+  pid {0}: " -f $proc.Id) })
        if ($mine.Count) {
            $result.com_error = (($mine[-1] -replace ('^\S+  pid {0}: ' -f $proc.Id), '') -replace '\s+', ' ' -replace ', (dump skipped|writing) .*$', '').Trim()
        }
    }
    $arxanDump = @(Get-OwnDumps $GameDir $proc.Id $before | Where-Object { $_.address -match '^0x0*(14031FF13|1401C7CB5)$' })
    $otherDump = $result.crash_address -and $result.crash_address -notmatch '^0x0*(14031FF13|1401C7CB5)$'
    $arxanStart = $result.died -and -not $result.in_game -and $arxanDump.Count -gt 0 -and -not $otherDump
    if ($arxanStart -and -not $result.crash_address) {
        $result.crash_address = $arxanDump[0].address
        $result.crash_dump = $arxanDump[0].name
    }
    $result.outcome = if (-not $result.menu -or $arxanStart) { 'start-fail' } elseif ($result.died) { 'crash' }
        elseif (-not $result.in_game) { 'load-fail' } elseif ($result.quit_crash) { 'quit-crash' } else { 'ok' }
}

$line = $result | ConvertTo-Json -Compress -Depth 5
if ($Out) { $line | Set-Content $Out -Encoding utf8 }
$summary = [ordered]@{ map = $Map; gametype = $Gametype; in_game = $result.in_game
    stayed_s = $result.stayed_s; died = $result.died; crash_dump = $result.crash_dump; new_dumps = @($result.new_dumps)
    bots = $result.bots; moved_bots = $result.moved_bots; bot_score = $result.bot_score; bot_kills = $result.bot_kills
    players_error = $result.players_error; match_ended = $result.match_ended; match_end_s = $result.match_end_s
    match_end_menu = $result.match_end_menu; rules = $result.rules; outcome = $result.outcome; crash_address = $result.crash_address; com_error = $result.com_error
    crash_assets = @($result.crash_assets); quit_crash = $result.quit_crash; start_fails = @($result.start_fails).Count; end_match = $result.end_match
    level = if ($result.level_best) { $result.level_best } elseif ($result.level_end) { $result.level_end } else { $result.level }
    missing = @($result.missing).Count; errors = $result.errors; evals = $result.evals }
Write-Output ($summary | ConvertTo-Json -Compress -Depth 4)
