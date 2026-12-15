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
    # AW-BOTS: write the raw `players` samples (spawn+MoveWaitS, +MoveWaitS, and end of stay) as JSON
    [string]$PlayersOut = '',
    # AW-FINISH F5: bot movement + bot score, read from two `players` samples 10 s apart
    [switch]$MoveCheck,
    [int]$MoveWaitS = 10,
    [switch]$NoQuit
)
$ErrorActionPreference = 'Stop'
$GameDir = 'F:\games\Call of Duty Modern Warfare Remastered'
$Exe = Join-Path $GameDir 'mwx.exe'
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
    bots = 0; moved_bots = 0; bot_score = 0; bot_kills = 0; spawn_menu = ''
    level = $null; level_end = $null; level_best = $null
    evals = [ordered]@{}; missing = @(); errors = @() }

try {
    # a cold start that dies in Arxan (STAB-16, ~5%) is retried once, like the test runners
    foreach ($attempt in 1..2) {
        $proc = Start-Process -FilePath $Exe -WorkingDirectory $GameDir -PassThru -RedirectStandardOutput $log -RedirectStandardError $err -ArgumentList @(
            '-mwx-test', '+set', 'mwx_test_mode', '1', '-debugport', "$Port", '+set', 'r_mode', '-1',
            '+set', 'r_customwidth', '1280', '+set', 'r_customheight', '720', '+set', 'net_port', "$NetPort")
        $script:proc = $proc
        $result.pid = $proc.Id
        $result.menu = Wait-MainMenu 180
        if ($result.menu) { break }
        $result.errors += "no main menu (attempt $attempt)"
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
            $null = Rpc 'set_dvar' @{ name = 'ui_gametype'; value = $Gametype }
            $null = Rpc 'set_dvar' @{ name = 'g_gametype'; value = $Gametype }
        }
        if ($ShotDir) {
            Start-Sleep -Seconds 3   # let the map card redraw for the selected map
            $card = Join-Path $ShotDir ("lobby-card-{0}.png" -f $Map)
            Shot $card
            $result.shots += $card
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
        if ($Bots -gt 0) { $null = Rpc 'command' @{ command = "spawnBot $Bots" } 20; Start-Sleep -Seconds 2 }
        Start-Sleep -Seconds 3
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
        # AW-FINISH F5: "bots move" + "bots score" - two players samples MoveWaitS apart
        if ($MoveCheck) {
            $p1 = @((Rpc 'players' @{} 30).result.players)
            Start-Sleep -Seconds $MoveWaitS
            $p2 = @((Rpc 'players' @{} 30).result.players)
            $moved = 0
            foreach ($a in @($p2 | Where-Object { $_.bot })) {
                $b = @($p1 | Where-Object { $_.name -eq $a.name }) | Select-Object -First 1
                if ($b -and $b.origin -and $a.origin) {
                    $d = [math]::Sqrt([math]::Pow($a.origin[0] - $b.origin[0], 2) + [math]::Pow($a.origin[1] - $b.origin[1], 2) + [math]::Pow($a.origin[2] - $b.origin[2], 2))
                    if ($d -gt 40) { $moved++ }
                }
            }
            $result.bots = @($p2 | Where-Object { $_.bot }).Count
            $result.moved_bots = $moved
            $result.bot_score = [int](@($p2 | Where-Object { $_.bot } | Measure-Object -Property score -Sum).Sum)
            $result.bot_kills = [int](@($p2 | Where-Object { $_.bot } | Measure-Object -Property kills -Sum).Sum)
            if ($PlayersOut) { $script:playerSamples = @($p1, $p2) }
        }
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
        $sampleAt = 15
        while ((Get-Date) -lt $stayDeadline) {
            if ($proc.HasExited) { $result.died = $true; break }
            Start-Sleep -Seconds 5
            $result.stayed_s = [int]((Get-Date) - $t0).TotalSeconds
            # EVENING-FIX-14DEC: sample the match state during the stay. A koth match can end before
            # the stay does (then the end-of-stay read is the lobby, mp_vlobby_room), so keep the
            # sample with the highest team score of the map's own level.
            if ($result.stayed_s -ge $sampleAt) {
                $sampleAt += 15
                $s = Rpc 'level_info' @{} 20
                if ($s -and $s.result -and $s.result.map -eq $Map) {
                    $score = [int]$s.result.allies + [int]$s.result.axis
                    $best = if ($result.level_best) { [int]$result.level_best.allies + [int]$result.level_best.axis } else { -1 }
                    if ($score -gt $best) {
                        $s.result | Add-Member -NotePropertyName at_s -NotePropertyValue $result.stayed_s -Force
                        $result.level_best = $s.result
                    }
                }
            }
            if ($ShotDir -and $result.stayed_s -ge 60 -and $result.stayed_s % 60 -lt 5) {
                Shot (Join-Path $ShotDir ('{0}-stay-{1:D3}.png' -f $Map, $result.stayed_s))
            }
        }
        # AW-BOTS: the third players sample (end of stay) + the raw samples as JSON, for the
        # per-bot alive/origin evidence (the GSC side cannot read level.players here).
        if ($PlayersOut)
        {
            $p3 = @((Rpc 'players' @{} 30).result.players)
            $script:playerSamples = @($script:playerSamples) + @(, $p3)
            ($script:playerSamples | ConvertTo-Json -Depth 6) | Set-Content -Path $PlayersOut -Encoding UTF8
        }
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
    if ($ConsoleOut -and $consoleSeen) { $consoleSeen | Set-Content $ConsoleOut -Encoding utf8 }
    $result.exit_code = if ($proc.HasExited) { $proc.ExitCode } else { $null }
    Start-Sleep -Seconds 2
    $after = @(Get-ChildItem (Join-Path $GameDir 'minidumps') -Filter '*.zip' | Sort-Object Name | Select-Object -ExpandProperty Name)
    $new = @($after | Where-Object { $before -notcontains $_ })
    # F6: with several lanes one GAME\minidumps folder is shared, so a dump that appeared during this
    # run is only ours when our client actually exited (a first-chance dump is written while it lives).
    if ($new.Count -and $result.died) { $result.crash_dump = $new[-1] }
    # CLEAN-STATE (15 Dec): list every dump that appeared during the run too - a C1 trap at PLAY ONLINE
    # writes a first-chance dump and the client may live on stalled (died stays false), so a failed
    # start was reported with no dump at all. Single-lane runs: these are this client's.
    $result.new_dumps = $new
    if (Test-Path $missingLog) {
        $lines = @([IO.File]::ReadAllLines($missingLog))
        # the log is per run (test mode starts it empty): a written log holds this run's names only
        $written = (Get-Item $missingLog).LastWriteTimeUtc -ne $missingTimeBefore
        if ($written) {
            $result.missing = $lines
            if ($MissingLogOut) { $lines | Set-Content -Path $MissingLogOut -Encoding UTF8 }
        }
    }
    if (-not $NoQuit -and -not $proc.HasExited) {
        $null = Rpc 'command' @{ command = 'quit' } 5
        if (-not $proc.WaitForExit(15000)) { try { $proc.Kill() } catch {} }
    }
}

$line = $result | ConvertTo-Json -Compress -Depth 5
if ($Out) { $line | Set-Content $Out -Encoding utf8 }
$summary = [ordered]@{ map = $Map; gametype = $Gametype; in_game = $result.in_game
    stayed_s = $result.stayed_s; died = $result.died; crash_dump = $result.crash_dump; new_dumps = @($result.new_dumps)
    bots = $result.bots; moved_bots = $result.moved_bots; bot_score = $result.bot_score; bot_kills = $result.bot_kills
    level = if ($result.level_best) { $result.level_best } elseif ($result.level_end) { $result.level_end } else { $result.level }
    missing = @($result.missing).Count; errors = $result.errors; evals = $result.evals }
Write-Output ($summary | ConvertTo-Json -Compress -Depth 4)
