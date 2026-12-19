#Requires -Version 5.1
<#
    e2e-map.ps1 - the AW-FINISH F5 end-to-end check of one ported AW map.

        powershell -File tools\test\e2e-map.ps1 -Map mp_dam              # core modes, the whole check
        powershell -File tools\test\e2e-map.ps1 -Map mp_dam              # every mode the arena lists (default)
        powershell -File tools\test\e2e-map.ps1 -Map mp_dam -CoreModes     # only the core set (quick pass)
        powershell -File tools\test\e2e-map.ps1 -Map mp_dam -Modes war,koth -SkipStreaks

    One map, one private-match lobby per run, 6 bots (the user's path). Per map:
      a) modes     every mode (the arena's list, or -Modes / the core set) is loaded, 45 s in game:
                   0 console script errors, bots move (two `players` samples 40+ units apart), and for
                   the objective modes the bots score > 0. A crash fails the row and the run goes on.
      b) streaks   tools\test\streaks.ps1 - every hardpoint granted and used once, no crash.
      c) end       war with a 1-minute time limit: the match ends, the end screen appears, and the
                   next map of the rotation loads.
      d) missing   mwx-logs\missing-assets.log (union over the runs) may only hold names listed in
                   work\aw-rebuild\stock-gaps.txt (its "type,name" rows are the accepted stock gaps).
      e) hud       a war HUD shot (score box, minimap, hint) -> reports\shots\awfinish\<map>.png
    Output: <OutDir>\<map>.json (per-run details) and one row in reports\AW-FINISH-matrix.md.

    Everything stays on F:. Logs/JSONs in work\awfinish\e2e, shots in reports\shots\awfinish.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Map,
    [string[]]$Modes = @(),
    [switch]$CoreModes,
    # F6 stop rule: write a 'not run' row without touching the game (the deadline passed)
    [switch]$NotRun,
    # rebuild the row from an earlier run's per-mode JSONs / streaks CSV / match-end JSON, run nothing
    [switch]$RowOnly,
    [int]$StayS = 60,
    # AW-BOTS: the objective modes (dom/koth/hp/sab/sd) run this long, so a hill/flag can tick
    [int]$ObjectiveS = 180,
    [int]$Bots = 6,
    [int]$Port = 27099,
    [int]$NetPort = 27030,
    [string]$OutDir = 'F:\hmw-workspace\work\awfinish\e2e',
    [string]$ShotDir = 'F:\hmw-workspace\reports\shots\awfinish',
    [string]$Matrix = 'F:\hmw-workspace\reports\AW-FINISH-matrix.md',
    [string]$GameDir = 'F:\games\Call of Duty Modern Warfare Remastered',
    [string]$StockGaps = 'F:\hmw-workspace\work\aw-rebuild\stock-gaps.txt',
    [switch]$SkipModes,
    [switch]$SkipStreaks,
    [switch]$SkipMatchEnd,
    [switch]$KeepQuiet
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
if ($NotRun)
{
    New-Item -ItemType Directory -Force $OutDir | Out-Null
    $row = ('| {0} | - | - | - | - | - | - | - | - | - | {1} | not run (F6 stop at 05:00) |' -f $Map, (Get-Date).ToString('HH:mm'))
    Set-Content -Path (Join-Path $OutDir ($Map + '.row')) -Value $row -Encoding UTF8
    Write-Host ("[e2e] {0}: not run" -f $Map)
    return
}
$Exe = Join-Path $GameDir 'mwx.exe'
$missingLog = Join-Path $GameDir 'mwx-logs\missing-assets.log'
New-Item -ItemType Directory -Force $OutDir | Out-Null
New-Item -ItemType Directory -Force $ShotDir | Out-Null
$mapDir = Join-Path (Join-Path $GameDir 'hmw-usermaps') $Map

# the core set (the modes with real map content on the AW ports); -CoreModes limits a run to it.
# By default EVERY mode the map's arena lists is checked (F6 rule, user 13 Dec).
$CORE = @('war', 'dm', 'dom', 'sab', 'koth', 'hp')
# AW-BOTS: the modes whose progress must be shown by the OBJECTIVE, not by kills. The team score
# (getteamscore allies + axis) is read at the end of the stay next to the kill-based bot score, and
# these modes run -ObjectiveS (180 s): a koth/hp hill or a dom flag needs longer than 60 s before it
# ticks, and a 60 s window made "bots score 0" rows that said nothing about the mode.
# The round-based bomb modes (sd, sab) cannot finish a round in 180 s, so their objective only has to
# be UP (the mode's bomb object exists); that still separates "bots play" from the "bots frozen in
# spectator" class (AW-BOTS: sab on 8 AW maps).
$SCORE_MODES = @('dom', 'koth', 'hp', 'sab', 'sd')
$OBJECTIVE_PROBE = @{
    'hp'   = 'return isdefined(level.zone);'
    # AW-BOTS-2: H1 koth has no level.zone (that is hp's); its hills are level.radios
    # (setupradios(): hq_hardpoint + radiotrigger). The old probe read 0 on stock mp_crash too.
    'koth' = 'return isdefined(level.radios);'
    'sab'  = 'return isdefined(level.sabbomb);'
    'sd'   = 'return isdefined(level.sdbomb) || isdefined(level.bombplanted);'
    'dom'  = 'return isdefined(level.flags) || isdefined(level.flag);'
}
$OBJECTIVE = $SCORE_MODES

function Say([string]$text) { if (-not $KeepQuiet) { Write-Host ("[e2e] " + $text) } }

function Rpc([string]$method, $params = @{}, [int]$timeout = 20)
{
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 20 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec $timeout }
    catch { return $null }
}

function Get-ArenaModes
{
    $arena = Join-Path $mapDir "$Map.arena"
    if (-not (Test-Path $arena)) { return @() }
    $text = [IO.File]::ReadAllText($arena)
    $m = [regex]::Match($text, 'gametype\s+"([^"]+)"')
    if (-not $m.Success) { return @() }
    return @($m.Groups[1].Value -split '\s+' | Where-Object { $_ })
}

# One row for one mode run, from the mode-run json (live or re-read with -RowOnly).
function Get-EvalNumber($value)
{
    # mode-run stores "<code> => <answer>"; a script error is the answer "ERROR: ..."
    if (-not $value) { return $null }
    $m = [regex]::Match([string]$value, '=>\s*(-?\d+)\s*$')
    if ($m.Success) { return [int]$m.Groups[1].Value }
    return $null
}

function New-RunRow([string]$gt, $j, [int]$secs)
{
    $missing = if ($j) { @($j.missing) } else { @() }
    $errors = if ($j) { @($j.errors).Count } else { -1 }
    $objective = $OBJECTIVE -contains $gt
    # AW-BOTS: mode-run stores the post-stay evals as late101, late102, ... (late1 is not used);
    # late101 = team score (allies + axis), late102 = the objective probe
    $late = @()
    if ($j -and $j.evals)
    {
        $late = @($j.evals.PSObject.Properties | Where-Object { $_.Name -match '^late\d+$' } |
            Sort-Object { [int]($_.Name -replace '^late', '') } | ForEach-Object { $_.Value })
    }
    $team = if ($late.Count -ge 1) { Get-EvalNumber $late[0] } else { $null }
    $probe = if ($late.Count -ge 2) { Get-EvalNumber $late[1] } else { $null }
    # EVENING-FIX-14DEC: the team score, the node count and the objective probes come from the
    # level_info RPC (mwx_debug_level in the level-loaded _debug.gsc); a gsc_eval compiles its
    # _eval_N script per process and answered on 1 of 4 runs (backlog: runtime gsc_eval load). The
    # late evals stay as the fallback.
    $lvl = if ($j -and $j.level_best) { $j.level_best } elseif ($j -and $j.level_end) { $j.level_end } elseif ($j) { $j.level } else { $null }
    if ($lvl -and $null -ne $lvl.allies)
    {
        $team = [int]$lvl.allies + [int]$lvl.axis
        $flag = if ($gt -eq 'sd') { 'sdbomb' } elseif ($OBJECTIVE -contains $gt) { @{ koth = 'radios'; hp = 'zone'; sab = 'sabbomb'; dom = 'flags' }[$gt] } else { '' }
        $probe = if ($flag) { if ($lvl.$flag -or ($gt -eq 'sd' -and $lvl.bombplanted)) { 1 } else { 0 } } else { $null }
    }
    # a dump file alone is not a failure (several lanes share GAME\minidumps); the client exiting is.
    # F5 a): in game, 0 console script errors, bots move. AW-BOTS a): an objective mode must also show
    # the objective working - team score > 0, or the mode's objective is up (bots that never get a spawn
    # stay in spectator, and on sab the bomb object never appears).
    # CLEAN-FIX-1 F1d: koth/hp need team score > 0 AND bot kills > 0 (the objective being up is not
    # enough - bots standing on the hill score 0); sd/sab need the objective up and the bots moving.
    $kills = if ($j) { [int]$j.bot_kills } else { 0 }
    $movedN = if ($j) { [int]$j.moved_bots } else { 0 }
    $objectiveok = switch ($gt)
    {
        'koth' { (($null -ne $team) -and ($team -gt 0) -and $kills -ge 1) }
        'hp' { (($null -ne $team) -and ($team -gt 0) -and $kills -ge 1) }
        'sd' { ($probe -eq 1) -and ($movedN -ge 1) }
        'sab' { ($probe -eq 1) -and ($movedN -ge 1) }
        'dom' { (($null -ne $team) -and ($team -gt 0)) }
        default { $true }
    }
    $ok = [bool]($j -and $j.in_game -and -not $j.died -and -not $j.quit_crash -and $errors -eq 0 -and $j.bots -ge 1 -and
        $movedN -ge 1 -and $objectiveok)
    $why = @()
    if (-not $j) { $why += 'no result json' }
    else
    {
        if (-not $j.in_game) { $why += 'not in game' }
        if ($j.outcome -eq 'start-fail') { $why += 'start-fail (Arxan cold start, not the map)' }
        if ($j.died) { $why += ('died ' + $j.crash_address + ' ' + $j.crash_dump + ' ' + (@($j.crash_assets) -join ' ')).Trim() }
        if ($j.com_error) { $why += $j.com_error }
        if ($j.quit_crash) { $why += ('crashed on quit ' + $j.quit_crash) }
        if ($errors -ne 0) { $why += ("$errors console error(s)") }
        if ($j.bots -lt 1) { $why += 'no bots' }
        elseif ($j.moved_bots -lt 1) { $why += ('bots static (0 of ' + $j.bots + ' moved)') }
        if ($objective -and -not $objectiveok)
        {
            $why += ('team score ' + $(if ($null -ne $team) { $team } else { '?' }) +
                ', objective ' + $(if ($null -ne $probe) { $probe } else { '?' }) +
                ', bot kills ' + $kills)
        }
    }
    return [pscustomobject]@{
        mode = $gt; in_game = [bool]($j -and $j.in_game); died = [bool]($j -and $j.died)
        crash = if ($j) { [string]$j.crash_dump } else { '' }
        stayed_s = if ($j) { $j.stayed_s } else { 0 }; secs = $secs
        bots = if ($j) { $j.bots } else { 0 }; moved = if ($j) { $j.moved_bots } else { 0 }
        bot_score = if ($j) { $j.bot_score } else { 0 }; bot_kills = if ($j) { $j.bot_kills } else { 0 }
        team_score = $team; objective_up = $probe
        nodes = if ($lvl) { $lvl.nodes } else { $null }
        missing = @($missing).Count; errors = $errors; objective = $objective
        pass = $ok; reason = ($why -join '; ')
    }
}

function Get-Accepted
{
    # stock-gaps.txt rows are `type,name,map,where,note`; the accepted key is "type,name"
    $accepted = @{}
    if (Test-Path $StockGaps)
    {
        foreach ($line in [IO.File]::ReadAllLines($StockGaps))
        {
            if (-not $line -or $line.StartsWith('name,')) { continue }
            $p = $line.Split(',')
            if ($p.Length -ge 2) { $accepted[($p[0].Trim() + ',' + $p[1].Trim())] = $true }
        }
    }
    return $accepted
}

$arenaModes = Get-ArenaModes
# F6 rule (user, 13 Dec): every mode the map's arena lists is checked by default; -CoreModes limits
# the run to the core set (a quick pass), -Modes names an explicit list.
$modeList = if ($Modes.Count -gt 0) { @($Modes) }
    elseif ($CoreModes) { @($arenaModes | Where-Object { $CORE -contains $_ }) }
    else { @($arenaModes) }
if ($modeList.Count -eq 0) { $modeList = @($CORE) }

Say ("map {0}: arena modes [{1}] -> checking [{2}]" -f $Map, ($arenaModes -join ' '), ($modeList -join ' '))

$report = [ordered]@{
    map = $Map; started = (Get-Date).ToString('s'); arena_modes = $arenaModes; modes_checked = $modeList
    runs = @(); streaks = $null; match_end = $null; missing = @(); missing_unaccepted = @()
    checks = [ordered]@{ a_modes = $false; b_streaks = $false; c_match_end = $false; d_missing = $false; e_hud = $false }
    reasons = [ordered]@{}
}

# ---------------------------------------------------------------- a) modes
if ($RowOnly)
{
    # rebuild the row from the per-mode JSONs / streaks CSV / match-end JSON of an earlier run (a map
    # whose e2e-map died before writing its row, or a re-report after a checker fix). Nothing is run.
    Say ("{0}: rebuilding the row from the existing results" -f $Map)
    foreach ($gt in $modeList)
    {
        $json = Join-Path $OutDir ("{0}-{1}.json" -f $Map, $gt)
        # only the modes that were actually run (a Tier-1 map has the 8-mode list, a full sweep 24)
        if (-not (Test-Path $json)) { continue }
        $j = Get-Content $json -Raw | ConvertFrom-Json
        foreach ($n in @($j.missing)) { if ($report.missing -notcontains $n) { $report.missing += $n } }
        $report.runs += (New-RunRow $gt $j 0)
    }
    $failed = @($report.runs | Where-Object { -not $_.pass })
    $report.checks.a_modes = ($failed.Count -eq 0)
    if ($failed.Count) { $report.reasons.a_modes = (($failed | ForEach-Object { $_.mode + ': ' + $_.reason }) -join ' | ') }
    $csv = Join-Path $OutDir ("{0}-streaks.csv" -f $Map)
    if (Test-Path $csv)
    {
        $s = Import-Csv $csv | Select-Object -Last 1
        $granted = [int]$s.granted; $triggered = [int]$s.triggered
        # Import-Csv yields strings: "False" is truthy in PowerShell, so compare explicitly
        $okS = [bool](("$($s.in_game)" -eq "True") -and ("$($s.died)" -ne "True") -and $granted -ge 13 -and $triggered -ge 13)
        $report.streaks = [pscustomobject]@{ in_game = [bool]$s.in_game; died = [bool]$s.died; crash = [string]$s.crash_dump
            granted = $granted; triggered = $triggered }
        $report.checks.b_streaks = $okS
        if (-not $okS) { $report.reasons.b_streaks = ("granted $granted of 13, used $triggered, died " + $s.died + " " + $s.problems) }
    }
    else { $report.checks.b_streaks = $null; $report.reasons.b_streaks = 'not run' }
    $meFile = Join-Path $OutDir ("{0}-matchend.json" -f $Map)
    if (Test-Path $meFile)
    {
        $me = Get-Content $meFile -Raw | ConvertFrom-Json
        $okE = ($me.first_map_loaded -and $me.end_screen -and -not $me.died)
        $report.match_end = $me
        $report.checks.c_match_end = [bool]$okE
        if (-not $okE)
        {
            $why2 = @()
            if (-not $me.first_map_loaded) { $why2 += 'first map did not load' }
            if (-not $me.end_screen) { $why2 += 'no end screen' }
            if (-not $me.next_map_loaded) { $why2 += ('next map ' + $me.next_map + ' did not load') }
            if ($me.died) { $why2 += 'client died' }
            $report.reasons.c_match_end = ($why2 -join '; ')
        }
    }
    else { $report.checks.c_match_end = $null; $report.reasons.c_match_end = 'not run' }
    $SkipModes = $true; $SkipStreaks = $true; $SkipMatchEnd = $true
}

if (-not $SkipModes)
{
    foreach ($gt in $modeList)
    {
        $json = Join-Path $OutDir ("{0}-{1}.json" -f $Map, $gt)
        # CLEAN-FIX-1 F1a: PowerShell variables ignore case, so a loop variable named $shotDir
        # overwrote the -ShotDir parameter (Join-Path '' threw and the row was never written).
        $runShots = if ($gt -eq 'war') { Join-Path $OutDir ("shots-{0}-{1}" -f $Map, $gt) } else { '' }
        $consoleOut = Join-Path $OutDir ("{0}-{1}-console.txt" -f $Map, $gt)
        $missingOut = Join-Path $OutDir ("{0}-{1}-missing.txt" -f $Map, $gt)
        # AW-BOTS: the objective modes run longer and read the team score + the objective probe at
        # the end of the stay (mode-run -LateEval).
        $stay = if ($SCORE_MODES -contains $gt) { $ObjectiveS } else { $StayS }
        $lateEval = @()
        if ($SCORE_MODES -contains $gt)
        {
            $lateEval = @('return getteamscore("allies") + getteamscore("axis");', $OBJECTIVE_PROBE[$gt])
        }
        Say ("{0} {1}: run (stay {2}s)" -f $Map, $gt, $stay)
        $sw = [Diagnostics.Stopwatch]::StartNew()
        # F6 rule (user, 13 Dec): a crash or silent exit gets ONE rerun before the row fails. The
        # rerun is a fresh client from this lane right away; with two lanes it is not always "solo"
        # (the other lane may be loading) - a true solo rerun is only possible once both are idle.
        # CF4-A (18 Dec): the rerun must not hide the crash. Matrix 3 overwrote the first run's JSON, so
        # crashes that passed on the second try were invisible. Every attempt keeps its own JSON
        # (<map>-<mode>-try1.json) and a crash in any attempt fails the row; the rerun only tells
        # "always" from "sometimes". A start-fail (Arxan, before the menu) is not the map's fault: the
        # rerun decides.
        $attempts = 0
        $crashes = @()
        do
        {
            $attempts++
            try
            {
                $null = & (Join-Path $here 'mode-run.ps1') -Map $Map -Gametype $gt -Bots $Bots -Spawn -StayS $stay `
                    -Port $Port -NetPort $NetPort -Out $json -ConsoleOut $consoleOut -MissingLogOut $missingOut `
                    -ShotDir $runShots -MoveCheck -LoadTimeoutS 300 -LateEval $lateEval -LateWaitS 6 | Select-Object -Last 1
            }
            catch { Say ("{0} {1}: runner error {2}" -f $Map, $gt, $_.Exception.Message) }
            if (Test-Path $json) { Copy-Item $json (Join-Path $OutDir ("{0}-{1}-try{2}.json" -f $Map, $gt, $attempts)) -Force }
            $j = if (Test-Path $json) { Get-Content $json -Raw | ConvertFrom-Json } else { $null }
            $broken = (-not $j) -or $j.died -or [bool]$j.quit_crash -or (-not $j.in_game)
            if ($j -and $j.outcome -eq 'crash') { $crashes += ('try{0} crash {1} {2} {3} {4}' -f $attempts, $j.crash_address, $j.crash_dump, (@($j.crash_assets) -join ' '), $j.com_error).Trim() }
            elseif ($j -and $j.outcome -eq 'quit-crash') { $crashes += ('try{0} quit-crash {1}' -f $attempts, $j.quit_crash) }
            if ($broken -and $attempts -lt 2)
            {
                Say ("{0} {1}: {2} - one rerun" -f $Map, $gt, $(if ($j -and $j.died) { 'died ' + $j.crash_dump } elseif ($j -and $j.crash_dump) { 'crashed ' + $j.crash_dump } else { 'no in-game' }))
                Start-Sleep -Seconds 5
            }
        } while ($broken -and $attempts -lt 2)
        $sw.Stop()
        if ($j) { foreach ($n in @($j.missing)) { if ($report.missing -notcontains $n) { $report.missing += $n } } }
        $row = New-RunRow $gt $j ([int]$sw.Elapsed.TotalSeconds)
        $row | Add-Member -NotePropertyName crashes -NotePropertyValue @($crashes) -Force
        if ($crashes.Count)
        {
            $row.reason = ((@($row.reason) + @($crashes) + $(if ($row.pass) { 'rerun ok' } else { @() })) | Where-Object { $_ }) -join '; '
            $row.pass = $false
        }
        $report.runs += $row
        Say ("{0} {1}: {2} ({3}s) team {4} obj {5} nodes {6} {7}" -f $Map, $gt, $(if ($row.pass) { 'pass' } else { 'FAIL' }), $row.secs,
            $(if ($null -ne $row.team_score) { $row.team_score } else { '-' }),
            $(if ($null -ne $row.objective_up) { $row.objective_up } else { '-' }),
            $(if ($null -ne $row.nodes) { $row.nodes } else { '-' }), $row.reason)
    }
    $failed = @($report.runs | Where-Object { -not $_.pass })
    $report.checks.a_modes = ($failed.Count -eq 0)
    if ($failed.Count) { $report.reasons.a_modes = (($failed | ForEach-Object { $_.mode + ': ' + $_.reason }) -join ' | ') }
}

# ---------------------------------------------------------------- b) streaks
if (-not $SkipStreaks)
{
    Say ("{0} streaks: 13 hardpoints, one run" -f $Map)
    $csv = Join-Path $OutDir ("{0}-streaks.csv" -f $Map)
    # CLEAN-FIX-1 F1g: "not in game" at the start is the C1 trap (0x14031FF13), not a map bug - rerun
    # once before the row fails.
    $row = $null
    for ($attempt = 1; $attempt -le 2; $attempt++)
    {
        try
        {
            $null = & (Join-Path $here 'streaks.ps1') -Map $Map -Runs 1 -StayS 20 -Port $Port -NetPort $NetPort -Out $csv -GameDir $GameDir | Select-Object -Last 3
        }
        catch { Say ("{0} streaks: runner error {1}" -f $Map, $_.Exception.Message) }
        $lines = if (Test-Path $csv) { @(Import-Csv $csv) } else { @() }
        $row = $lines | Select-Object -Last 1
        $inGame = [bool]($row -and ("$($row.in_game)" -eq "True"))
        $died = [bool]($row -and ("$($row.died)" -eq "True"))
        # CF4-A: only a failed start is rerun; a crash in the match is the result
        if ($inGame -or $attempt -ge 2) { break }
        Say ("{0} streaks: not in game ({1}) - one rerun" -f $Map, $(if ($died) { 'the start crashed ' + $row.crash_dump } else { 'no crash' }))
        Start-Sleep -Seconds 5
    }
    $granted = if ($row) { [int]$row.granted } else { 0 }
    $triggered = if ($row) { [int]$row.triggered } else { 0 }
    $ok = [bool]($row -and ("$($row.in_game)" -eq "True") -and ("$($row.died)" -ne "True") -and $granted -ge 13 -and $triggered -ge 13)
    $report.streaks = [pscustomobject]@{ in_game = $inGame; died = $died
        crash = if ($row) { [string]$row.crash_dump } else { '' }; granted = $granted; triggered = $triggered }
    $report.checks.b_streaks = $ok
    if (-not $ok)
    {
        $report.reasons.b_streaks = if (-not $row) { 'no streaks result' }
            elseif ($died) { 'died ' + $row.crash_dump }
            elseif (-not $inGame) { 'not in game' }
            else { ("granted $granted of 13, used $triggered " + $row.problems) }
    }
}
else { $report.checks.b_streaks = $null; $report.reasons.b_streaks = 'not run' }   # -SkipStreaks showed FAIL (15 Dec)

# ---------------------------------------------------------------- c) match end
if (-not $SkipMatchEnd)
{
    # CLEAN-FIX-1 F1f: the old check started the client with `+map` (the C5 crash path 0x1401C7CB5:
    # aground, crosswalk, exchange - a path no user takes) and accepted "ShutdownGame" from the SHARED
    # games_mp.log (another lane's match end = false pass). Now the match is started through the lobby
    # like every mode run (mode-run -Dvars scr_war_timelimit=1, set before the start click) and the end
    # is counted only from this client's own RPC: a postgame/scoreboard menu or the lobby level.
    # CF4-A: the end_match RPC ends the match after 45 s through the gametype's own time-limit handler,
    # so the column is a real end screen again.
    Say ("{0} match end: war, end_match after 45 s, through the lobby" -f $Map)
    $meJson = Join-Path $OutDir ("{0}-matchend.json" -f $Map)
    $meConsole = Join-Path $OutDir ("{0}-matchend-console.txt" -f $Map)
    $end = [ordered]@{ first_map_loaded = $false; end_screen = $false; menu = ''; died = $false; crash = ''; quit_crash = ''; outcome = ''; end_match = ''; seconds = 0 }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try
    {
        $null = & (Join-Path $here 'mode-run.ps1') -Map $Map -Gametype 'war' -Bots 4 -Spawn -StayS 150 -MatchEnd `
            -Port $Port -NetPort $NetPort -Out $meJson -ConsoleOut $meConsole `
            -LoadTimeoutS 300 | Select-Object -Last 1
    }
    catch { Say ("{0} match end: runner error {1}" -f $Map, $_.Exception.Message) }
    $sw.Stop()
    $j = if (Test-Path $meJson) { Get-Content $meJson -Raw | ConvertFrom-Json } else { $null }
    $end.first_map_loaded = [bool]($j -and $j.in_game)
    $end.end_screen = [bool]($j -and $j.match_ended)
    $end.menu = if ($j) { [string]$j.match_end_menu } else { '' }
    $end.died = [bool]($j -and $j.died)
    $end.crash = if ($j) { ([string]$j.crash_address + ' ' + $j.crash_dump).Trim() } else { '' }
    $end.quit_crash = if ($j) { [string]$j.quit_crash } else { '' }
    $end.outcome = if ($j) { [string]$j.outcome } else { '' }
    $end.end_match = if ($j) { [string]$j.end_match } else { '' }
    $end.seconds = [int]$sw.Elapsed.TotalSeconds
    ($end | ConvertTo-Json -Depth 4) | Set-Content $meJson -Encoding UTF8
    $ok = ($end.first_map_loaded -and -not $end.died -and -not $end.crash -and -not $end.quit_crash -and $end.end_screen)
    $report.match_end = [pscustomobject]$end
    $report.checks.c_match_end = $ok
    if (-not $ok)
    {
        $why = @()
        if (-not $end.first_map_loaded) { $why += 'war + bots did not load' }
        if ($end.died) { $why += 'client died during the match' }
        if ($end.crash) { $why += "crash dump: $($end.crash)" }
        if ($end.quit_crash) { $why += "crashed on quit: $($end.quit_crash)" }
        if (-not $end.end_screen) { $why += "no end screen (end_match: $($end.end_match))" }
        $report.reasons.c_match_end = ($why -join '; ')
    }
    Say ("{0} match end: survived={1} loaded={2} end_screen={3} menu='{4}' in {5}s" -f $Map, $ok, $end.first_map_loaded, $end.end_screen, $end.menu, $end.seconds)
}
else { $report.checks.c_match_end = $null; $report.reasons.c_match_end = 'not run' }

# ---------------------------------------------------------------- d) missing assets
$accepted = Get-Accepted
$unaccepted = @($report.missing | Where-Object { -not $accepted.ContainsKey($_) })
$report.missing_unaccepted = $unaccepted
$report.checks.d_missing = ($unaccepted.Count -eq 0)
if ($unaccepted.Count) { $report.reasons.d_missing = ($unaccepted -join ', ') }
Say ("{0} missing: {1} name(s), {2} not in stock-gaps.txt" -f $Map, @($report.missing).Count, $unaccepted.Count)

# ---------------------------------------------------------------- e) HUD shot
$warShotDir = Join-Path $OutDir ("shots-{0}-war" -f $Map)
$warShots = if (Test-Path $warShotDir) { @(Get-ChildItem $warShotDir -Filter '*.png' | Sort-Object Name) } else { @() }
$spawned = @($warShots | Where-Object { $_.Name -match 'spawned' }) | Select-Object -First 1
$ingame = @($warShots | Where-Object { $_.Name -match 'ingame' }) | Select-Object -First 1
$src = if ($ingame) { $ingame } elseif ($spawned) { $spawned } else { $null }
if ($src)
{
    $dst = Join-Path $ShotDir ("{0}.png" -f $Map)
    Copy-Item $src.FullName $dst -Force
    $report.checks.e_hud = $true
    $report | Add-Member -NotePropertyName hud_shot -NotePropertyValue $dst -Force
    Say ("{0} hud: {1}" -f $Map, $dst)
    # CLEAN-FIX-5 item 8: one-colour areas in the war shots = props without textures. A hint, no gate.
    $flat = @(& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'flat-scan.ps1') -Path $src.FullName 6>&1 |
        ForEach-Object { [string]$_ } | Where-Object { $_ -match ' cells ' })
    $report | Add-Member -NotePropertyName flat_areas -NotePropertyValue $flat -Force
    foreach ($line in $flat) { Say ("{0} flat area, look at the shot: {1}" -f $Map, $line) }
}
elseif ($SkipModes -or $modeList -notcontains 'war')
{
    # CLEAN-FIX-5 item 8: the shot comes from the war run, so without war there is nothing to judge
    $report.checks.e_hud = $null
}
else { $report.reasons.e_hud = 'no war shot captured' }

# ---------------------------------------------------------------- output
# The row file is written FIRST: a later failure (JSON serialisation, matrix update) must never cost
# the row again (a bad -Filter in the HUD step did exactly that on the first 9 maps of F6).
function Mark($ok) { if ($null -eq $ok) { '-' } elseif ($ok) { 'pass' } else { 'FAIL' } }
$cell = @($report.checks.a_modes, $report.checks.b_streaks, $report.checks.c_match_end, $report.checks.d_missing, $report.checks.e_hud) |
    ForEach-Object { Mark $_ }
$why = @()
foreach ($k in @('a_modes', 'b_streaks', 'c_match_end', 'd_missing', 'e_hud'))
{
    if ($report.reasons.Contains($k) -and $report.reasons[$k]) { $why += ($k + ': ' + $report.reasons[$k]) }
}
$modeCounts = if (@($report.runs).Count) { ('{0}/{1}' -f @($report.runs | Where-Object { $_.pass }).Count, @($report.runs).Count) } else { '-' }
# AW-BOTS: the objective modes' team score (allies + axis) at the end of the stay, per mode
$teamCell = @($report.runs | Where-Object { $_.objective -and $null -ne $_.team_score } |
    ForEach-Object { '{0} {1}' -f $_.mode, $_.team_score }) -join ' '
if (-not $teamCell) { $teamCell = '-' }
$row = ('| {0} | {1} | {2} | {3} | {4} | {5} | {6} | {7} |' -f $Map, ($cell -join ' | '), $modeCounts, $teamCell,
    @($report.missing).Count, (@($report.missing_unaccepted).Count), ((Get-Date).ToString('HH:mm')), ($why -join '; '))
Set-Content -Path (Join-Path $OutDir ($Map + '.row')) -Value $row -Encoding UTF8
Say ("{0}: row -> {1}" -f $Map, (Join-Path $OutDir ($Map + '.row')))

try
{
    $jsonOut = Join-Path $OutDir ("{0}.json" -f $Map)
    ($report | ConvertTo-Json -Depth 8) | Set-Content $jsonOut -Encoding UTF8
    Say ("{0}: json -> {1}" -f $Map, $jsonOut)
}
catch { Say ("{0}: json write failed: {1}" -f $Map, $_.Exception.Message) }

# the matrix: keep the header, replace this map's row, keep the map order
$header = @(
    '# AW-FINISH e2e matrix (F5 checker: tools\test\e2e-map.ps1)',
    '',
    'Columns: a = every checked mode loads, in game, 0 console errors, bots move (AW-BOTS: the objective modes dom/koth/hp/sab/sd run 180 s',
    'and need team score > 0 or the objective up; dm/war stay at 60 s);',
    'modes pass = passed / checked on that map (8 = F6 Tier 1 list, 24 = the full arena list, Tier 2); team = the objective modes''',
    'team score (getteamscore allies + axis) at the end of the stay, per mode;',
    'b = streaks.ps1 (13 hardpoints granted + really used, no crash); c = war 1-min limit -> the match ends (end screen) and the client survives;',
    'd = missing-assets.log empty except stock-gaps.txt names; e = war HUD shot in reports\shots\awfinish\.',
    'c does NOT test the map rotation: a client-hosted private match does not rotate (sv_maprotation is a server feature).',
    '',
    '| map | a | b | c | d | e | modes pass | team | missing | unaccepted | at | reason |',
    '|---|---|---|---|---|---|---|---|---|---|---|---|'
)
$rows = @{}
if (Test-Path $Matrix)
{
    foreach ($line in [IO.File]::ReadAllLines($Matrix))
    {
        if ($line -match '^\|\s*(mp_[a-z0-9_]+)\s*\|')
        {
            $name = $Matches[1]
            # AW-BOTS: rows written before the team column have 11 cells; pad them with '-' after
            # "modes pass" so the whole table stays aligned
            $cells = @($line.Trim().Trim('|').Split('|') | ForEach-Object { $_.Trim() })
            if ($cells.Count -eq 11) { $cells = @($cells[0..6] + @('-') + $cells[7..10]) }
            $rows[$name] = ('| ' + ($cells -join ' | ') + ' |')
        }
    }
}
Set-Content -Path (Join-Path $OutDir ($Map + '.row')) -Value $row -Encoding UTF8
$rows[$Map] = $row
$order = @($rows.Keys | Sort-Object)
$out = $header + @($order | ForEach-Object { $rows[$_] })
[IO.File]::WriteAllLines($Matrix, $out, (New-Object System.Text.UTF8Encoding($false)))
Say ("{0}: matrix row updated" -f $Map)
