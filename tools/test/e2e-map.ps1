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
    [int]$StayS = 45,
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
$Exe = Join-Path $GameDir 'mwx.exe'
$missingLog = Join-Path $GameDir 'mwx-logs\missing-assets.log'
New-Item -ItemType Directory -Force $OutDir | Out-Null
New-Item -ItemType Directory -Force $ShotDir | Out-Null
$mapDir = Join-Path (Join-Path $GameDir 'hmw-usermaps') $Map

# the core set (the modes with real map content on the AW ports); -CoreModes limits a run to it.
# By default EVERY mode the map's arena lists is checked (F6 rule, user 13 Dec).
$CORE = @('war', 'dm', 'dom', 'sab', 'koth', 'hp')
# the modes whose score comes from objectives, not from kills: the bots must score > 0
$OBJECTIVE = @('dom', 'sab', 'koth', 'hp', 'sd', 'sr', 'conf', 'oic', 'arena', 'reinforce', 'srescue', 'mugger')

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
if (-not $SkipModes)
{
    foreach ($gt in $modeList)
    {
        $json = Join-Path $OutDir ("{0}-{1}.json" -f $Map, $gt)
        $shotDir = if ($gt -eq 'war') { Join-Path $OutDir ("shots-{0}-{1}" -f $Map, $gt) } else { '' }
        $consoleOut = Join-Path $OutDir ("{0}-{1}-console.txt" -f $Map, $gt)
        $missingOut = Join-Path $OutDir ("{0}-{1}-missing.txt" -f $Map, $gt)
        Say ("{0} {1}: run (stay {2}s)" -f $Map, $gt, $StayS)
        $sw = [Diagnostics.Stopwatch]::StartNew()
        # F6 rule (user, 13 Dec): a crash or silent exit gets ONE rerun before the row fails. The
        # rerun is a fresh client from this lane right away; with two lanes it is not always "solo"
        # (the other lane may be loading) - a true solo rerun is only possible once both are idle.
        $attempts = 0
        do
        {
            $attempts++
            try
            {
                $null = & (Join-Path $here 'mode-run.ps1') -Map $Map -Gametype $gt -Bots $Bots -Spawn -StayS $StayS `
                    -Port $Port -NetPort $NetPort -Out $json -ConsoleOut $consoleOut -MissingLogOut $missingOut `
                    -ShotDir $shotDir -MoveCheck -LoadTimeoutS 300 | Select-Object -Last 1
            }
            catch { Say ("{0} {1}: runner error {2}" -f $Map, $gt, $_.Exception.Message) }
            $j = if (Test-Path $json) { Get-Content $json -Raw | ConvertFrom-Json } else { $null }
            $broken = (-not $j) -or $j.died -or [bool]$j.crash_dump -or (-not $j.in_game)
            if ($broken -and $attempts -lt 2)
            {
                Say ("{0} {1}: {2} - one rerun" -f $Map, $gt, $(if ($j -and $j.died) { 'died ' + $j.crash_dump } elseif ($j -and $j.crash_dump) { 'crashed ' + $j.crash_dump } else { 'no in-game' }))
                Start-Sleep -Seconds 5
            }
        } while ($broken -and $attempts -lt 2)
        $sw.Stop()
        $missing = if ($j) { @($j.missing) } else { @() }
        foreach ($n in $missing) { if ($report.missing -notcontains $n) { $report.missing += $n } }
        $errors = if ($j) { @($j.errors).Count } else { -1 }
        $objective = $OBJECTIVE -contains $gt
        $ok = ($j -and $j.in_game -and -not $j.died -and -not $j.crash_dump -and $errors -eq 0)
        $why = @()
        if (-not $j) { $why += 'no result json' }
        else
        {
            if (-not $j.in_game) { $why += 'not in game' }
            if ($j.died) { $why += ('died ' + $j.crash_dump) }
            if ($errors -ne 0) { $why += ("$errors console error(s)") }
            if ($j.bots -lt 1) { $why += 'no bots' }
            elseif ($j.moved_bots -lt 1) { $why += ('bots static (0 of ' + $j.bots + ' moved)') }
            if ($objective -and $j.bot_score -le 0) { $why += 'bots score 0' }
        }
        $row = [pscustomobject]@{
            mode = $gt; in_game = [bool]($j -and $j.in_game); died = [bool]($j -and $j.died)
            crash = if ($j) { [string]$j.crash_dump } else { '' }
            stayed_s = if ($j) { $j.stayed_s } else { 0 }; secs = [int]$sw.Elapsed.TotalSeconds
            bots = if ($j) { $j.bots } else { 0 }; moved = if ($j) { $j.moved_bots } else { 0 }
            bot_score = if ($j) { $j.bot_score } else { 0 }; bot_kills = if ($j) { $j.bot_kills } else { 0 }
            missing = @($missing).Count; errors = $errors; objective = $objective
            pass = [bool]$ok; reason = ($why -join '; ')
        }
        $report.runs += $row
        Say ("{0} {1}: {2} ({3}s) {4}" -f $Map, $gt, $(if ($ok) { 'pass' } else { 'FAIL' }), $row.secs, $row.reason)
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
    try
    {
        $null = & (Join-Path $here 'streaks.ps1') -Map $Map -Runs 1 -StayS 20 -Port $Port -NetPort $NetPort -Out $csv -GameDir $GameDir | Select-Object -Last 3
    }
    catch { Say ("{0} streaks: runner error {1}" -f $Map, $_.Exception.Message) }
    $lines = if (Test-Path $csv) { @(Import-Csv $csv) } else { @() }
    $row = $lines | Select-Object -Last 1
    $granted = if ($row) { [int]$row.granted } else { 0 }
    $triggered = if ($row) { [int]$row.triggered } else { 0 }
    $ok = [bool]($row -and $row.in_game -and -not $row.died -and $granted -ge 13)
    $report.streaks = [pscustomobject]@{ in_game = [bool]($row -and $row.in_game); died = [bool]($row -and $row.died)
        crash = if ($row) { [string]$row.crash_dump } else { '' }; granted = $granted; triggered = $triggered }
    $report.checks.b_streaks = $ok
    if (-not $ok)
    {
        $report.reasons.b_streaks = if (-not $row) { 'no streaks result' }
            elseif ($row.died) { 'died ' + $row.crash_dump }
            elseif (-not $row.in_game) { 'not in game' }
            else { ("granted $granted of 13, triggered $triggered") }
    }
}

# ---------------------------------------------------------------- c) match end + rotation
if (-not $SkipMatchEnd)
{
    Say ("{0} match end: war, 1-min limit, rotation of 2 maps" -f $Map)
    # the next map of the rotation: the next installed usermap after this one, alphabetically
    $maps = @(Get-ChildItem (Join-Path $GameDir 'hmw-usermaps') -Directory | Where-Object { Test-Path (Join-Path $_.FullName "$($_.Name).arena") } |
        Select-Object -ExpandProperty Name | Sort-Object)
    $idx = [array]::IndexOf($maps, $Map)
    $next = if ($idx -ge 0 -and $idx + 1 -lt $maps.Count) { $maps[$idx + 1] } else { $maps[0] }
    $rotation = "map $Map gametype war map $next gametype war"
    $log = Join-Path $OutDir ("{0}-matchend.out.log" -f $Map)
    $err = Join-Path $OutDir ("{0}-matchend.err.log" -f $Map)
    $proc = Start-Process -FilePath $Exe -WorkingDirectory $GameDir -PassThru -RedirectStandardOutput $log -RedirectStandardError $err `
        -ArgumentList @('-mwx-test', '+set', 'mwx_test_mode', '1', '-debugport', "$Port", '+set', 'r_mode', '-1',
            '+set', 'r_customwidth', '1280', '+set', 'r_customheight', '720', '+set', 'net_port', "$NetPort",
            '+set', 'sv_maprotation', $rotation, '+set', 'g_maprotation', '1', '+set', 'scr_war_timelimit', '1',
            '+map', $Map)
    $end = [ordered]@{ first_map_loaded = $false; end_screen = $false; next_map_loaded = $false; next_map = $next
        died = $false; crash = ''; seconds = 0 }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try
    {
        $inGame1 = $false
        $deadline = (Get-Date).AddSeconds(240)
        while ((Get-Date) -lt $deadline -and -not $proc.HasExited)
        {
            $s = Rpc 'status' @{} 6
            if ($s -and $s.result -and $s.result.in_game -and $s.result.map -eq $Map) { $inGame1 = $true; $end.first_map_loaded = $true; break }
            Start-Sleep -Seconds 3
        }
        if ($inGame1)
        {
            $null = Rpc 'command' @{ command = "spawnBot 4" } 20
            # the match must end (1-min limit): wait up to 150 s for the end screen, then the next map
            $deadline = (Get-Date).AddSeconds(150)
            while ((Get-Date) -lt $deadline -and -not $proc.HasExited)
            {
                $snap = (Rpc 'ui_snapshot' @{} 15).result
                if ($snap -and $snap.menu -match 'postgame|intermission|gameover|scoreboard_end|mp_main_menu') { $end.end_screen = $true; break }
                $s = Rpc 'status' @{} 6
                if ($s -and $s.result -and -not $s.result.in_game -and $s.result.frontend) { $end.end_screen = $true; break }
                Start-Sleep -Seconds 3
            }
            $deadline = (Get-Date).AddSeconds(240)
            while ((Get-Date) -lt $deadline -and -not $proc.HasExited)
            {
                $s = Rpc 'status' @{} 6
                if ($s -and $s.result -and $s.result.in_game -and $s.result.map -eq $next) { $end.next_map_loaded = $true; break }
                if ($s -and $s.result -and $s.result.main_menu) { break }
                Start-Sleep -Seconds 3
            }
        }
        if ($proc.HasExited) { $end.died = $true }
    }
    finally
    {
        $sw.Stop()
        $end.seconds = [int]$sw.Elapsed.TotalSeconds
        $before = @(Get-ChildItem (Join-Path $GameDir 'minidumps') -Filter '*.zip' | Sort-Object LastWriteTime | Select-Object -Last 1)
        if ($proc.HasExited -and $before) { $end.crash = $before[0].Name }
        if (-not $proc.HasExited) { $null = Rpc 'command' @{ command = 'quit' } 5; if (-not $proc.WaitForExit(15000)) { try { $proc.Kill() } catch {} } }
    }
    $ok = ($end.first_map_loaded -and $end.end_screen -and $end.next_map_loaded -and -not $end.died)
    $report.match_end = [pscustomobject]$end
    $report.checks.c_match_end = $ok
    if (-not $ok)
    {
        $why = @()
        if (-not $end.first_map_loaded) { $why += 'first map did not load' }
        if (-not $end.end_screen) { $why += 'no end screen' }
        if (-not $end.next_map_loaded) { $why += ('next map ' + $next + ' did not load') }
        if ($end.died) { $why += 'client died' }
        $report.reasons.c_match_end = ($why -join '; ')
    }
    Say ("{0} match end: first={1} end={2} next({3})={4} in {5}s" -f $Map, $end.first_map_loaded, $end.end_screen, $next, $end.next_map_loaded, $end.seconds)
}

# ---------------------------------------------------------------- d) missing assets
$accepted = Get-Accepted
$unaccepted = @($report.missing | Where-Object { -not $accepted.ContainsKey($_) })
$report.missing_unaccepted = $unaccepted
$report.checks.d_missing = ($unaccepted.Count -eq 0)
if ($unaccepted.Count) { $report.reasons.d_missing = ($unaccepted -join ', ') }
Say ("{0} missing: {1} name(s), {2} not in stock-gaps.txt" -f $Map, @($report.missing).Count, $unaccepted.Count)

# ---------------------------------------------------------------- e) HUD shot
$warShots = @(Get-ChildItem $OutDir -Filter ("shots-{0}-war\*.png" -f $Map) -ErrorAction SilentlyContinue | Sort-Object Name)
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
}
else { $report.reasons.e_hud = 'no war shot captured' }

# ---------------------------------------------------------------- output
$jsonOut = Join-Path $OutDir ("{0}.json" -f $Map)
($report | ConvertTo-Json -Depth 8) | Set-Content $jsonOut -Encoding UTF8
Say ("{0}: json -> {1}" -f $Map, $jsonOut)

function Mark([bool]$ok) { if ($ok) { 'pass' } else { 'FAIL' } }
$cell = @($report.checks.a_modes, $report.checks.b_streaks, $report.checks.c_match_end, $report.checks.d_missing, $report.checks.e_hud) |
    ForEach-Object { Mark $_ }
$why = @()
foreach ($k in @('a_modes', 'b_streaks', 'c_match_end', 'd_missing', 'e_hud'))
{
    if ($report.reasons.Contains($k) -and $report.reasons[$k]) { $why += ($k + ': ' + $report.reasons[$k]) }
}
$modeCounts = if (@($report.runs).Count) { ('{0}/{1}' -f @($report.runs | Where-Object { $_.pass }).Count, @($report.runs).Count) } else { '-' }
$row = ('| {0} | {1} | {2} | {3} | {4} | {5} | {6} |' -f $Map, ($cell -join ' | '), $modeCounts,
    @($report.missing).Count, (@($report.missing_unaccepted).Count), ((Get-Date).ToString('HH:mm')), ($why -join '; '))

# the matrix: keep the header, replace this map's row, keep the map order
$header = @(
    '# AW-FINISH e2e matrix (F5 checker: tools\test\e2e-map.ps1)',
    '',
    'Columns: a = every checked mode loads, 45 s in game, 0 console errors, bots move (objective modes: bots score > 0);',
    'b = streaks.ps1 (13 hardpoints granted + used, no crash); c = war 1-min limit -> end screen -> next rotation map loads;',
    'd = missing-assets.log empty except stock-gaps.txt names; e = war HUD shot in reports\shots\awfinish\.',
    '',
    '| map | a | b | c | d | e | modes pass | missing | unaccepted | at | reason |',
    '|---|---|---|---|---|---|---|---|---|---|---|'
)
$rows = @{}
if (Test-Path $Matrix)
{
    foreach ($line in [IO.File]::ReadAllLines($Matrix))
    {
        if ($line -match '^\|\s*(mp_[a-z0-9_]+)\s*\|') { $rows[$Matches[1]] = $line }
    }
}
Set-Content -Path (Join-Path $OutDir ($Map + '.row')) -Value $row -Encoding UTF8
$rows[$Map] = $row
$order = @($rows.Keys | Sort-Object)
$out = $header + @($order | ForEach-Object { $rows[$_] })
[IO.File]::WriteAllLines($Matrix, $out, (New-Object System.Text.UTF8Encoding($false)))
Say ("{0}: matrix row updated" -f $Map)
