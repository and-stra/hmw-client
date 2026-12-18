#Requires -Version 5.1
<#
    e2e-all.ps1 - AW-FINISH F6: run tools\test\e2e-map.ps1 over every installed AW map.

        powershell -File tools\test\e2e-all.ps1                    # all maps, 1 lane, skip done rows
        powershell -File tools\test\e2e-all.ps1 -Lanes 2           # 2 lanes (ports/net ports 27099/27030 + lane)
        powershell -File tools\test\e2e-all.ps1 -Maps mp_dam,mp_greenband -Force

    Map order: smallest <map>.ff first (the task's rule). A map that already has a row in the matrix
    is skipped unless -Force (so an interrupted run resumes). One crash never stops the run: e2e-map
    records the failed row and goes on.

    Lanes: each lane is its own powershell process with its own debug port (27099+lane) and net port
    (27030+lane); the queue is dealt out round-robin, so the lanes never share a map or a port.
#>
[CmdletBinding()]
param(
    [string[]]$Maps = @(),
    [int]$Lanes = 1,
    [switch]$Force,
    # F6 tiers: the ports this run uses (one run per lane when several runs share the PC), the mode
    # list for every map (empty = the arena's full list) and the in-game stay
    [int]$PortBase = 27099,
    [int]$NetPortBase = 27030,
    [string]$ModeList = '',
    [int]$StaySeconds = 0,
    # F6: stop starting maps after this local time (the rest become 'not run' rows)
    [string]$Deadline = (Get-Date -Hour 5 -Minute 0 -Second 0).AddDays(1).ToString('yyyy-MM-dd HH:mm:ss'),
    [string]$Matrix = 'F:\hmw-workspace\reports\AW-FINISH-matrix.md',
    # CLEAN-FIX-1 F1h: one output folder per run (JSONs, .row, shots); passed on to e2e-map
    [string]$OutDir = 'F:\hmw-workspace\work\awfinish\e2e',
    [string]$GameDir = 'F:\games\Call of Duty Modern Warfare Remastered',
    [string]$LogDir = 'F:\hmw-workspace\logs',
    [string[]]$Extra = @()
)
$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$usermaps = Join-Path $GameDir 'hmw-usermaps'
# a comma-separated -Maps value arrives as one string when the script is started with -File
$Maps = @($Maps | ForEach-Object { $_ -split ',' } | Where-Object { $_ })

if ($Maps.Count -eq 0)
{
    $Maps = @(Get-ChildItem $usermaps -Directory |
        Where-Object { Test-Path (Join-Path $_.FullName "$($_.Name).arena") } |
        ForEach-Object {
            $ff = Join-Path $_.FullName "$($_.Name).ff"
            [pscustomobject]@{ map = $_.Name; size = if (Test-Path $ff) { (Get-Item $ff).Length } else { 0 } }
        } | Sort-Object size | Select-Object -ExpandProperty map)
}

$done = @{}
if (-not $Force -and (Test-Path $Matrix))
{
    foreach ($line in [IO.File]::ReadAllLines($Matrix))
    {
        if ($line -match '^\|\s*(mp_[a-z0-9_]+)\s*\|') { $done[$Matches[1]] = $true }
    }
}
$queue = @($Maps | Where-Object { -not $done.ContainsKey($_) })
Write-Host ("[e2e-all] {0} map(s) installed, {1} already in the matrix, {2} to run, {3} lane(s)" -f
    $Maps.Count, $done.Count, $queue.Count, $Lanes)
if ($queue.Count -eq 0) { return }

New-Item -ItemType Directory -Force $LogDir | Out-Null
New-Item -ItemType Directory -Force $OutDir | Out-Null
$runStart = (Get-Date).AddSeconds(-1)
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$laneProcs = @()
for ($lane = 0; $lane -lt [Math]::Max(1, $Lanes); $lane++)
{
    $laneMaps = @($queue | Where-Object { ([array]::IndexOf($queue, $_)) % [Math]::Max(1, $Lanes) -eq $lane })
    if ($laneMaps.Count -eq 0) { continue }
    $log = Join-Path $LogDir ("awfinish-e2e-{0}-lane{1}-{2}.log" -f $PortBase, $lane, $stamp)
    # F6 stop rule (user, 13 Dec): at the deadline the lane stops starting maps and writes a
    # "not run" row for every map it did not reach.
    $lines = @()
    foreach ($m in $laneMaps)
    {
        $lines += ('if ((Get-Date) -gt [datetime]"{0}") {{ & "{1}" -Map {2} -NotRun; continue }}' -f
            $Deadline, (Join-Path $here 'e2e-map.ps1'), $m)
        $modeArg = if ($ModeList) { '-Modes ' + $ModeList } else { '' }
        $stayArg = if ($StaySeconds -gt 0) { '-StayS ' + $StaySeconds } else { '' }
        $lines += ('& "{0}" -Map {1} -Port {2} -NetPort {3} -Matrix "{4}" -GameDir "{5}" -OutDir "{6}" {7} {8} {9} *>> "{10}"' -f
            (Join-Path $here 'e2e-map.ps1'), $m, ($PortBase + $lane), ($NetPortBase + $lane), $Matrix, $GameDir, $OutDir,
            ($Extra -join ' '), $modeArg, $stayArg, $log)
    }
    $script = Join-Path $LogDir ("awfinish-e2e-{0}-lane{1}-{2}.ps1" -f $PortBase, $lane, $stamp)
    Set-Content -Path $script -Value ($lines -join "`r`n") -Encoding UTF8
    Write-Host ("[e2e-all] lane {0}: {1} map(s) -> {2}" -f $lane, $laneMaps.Count, $log)
    $laneProcs += Start-Process -FilePath 'powershell' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $script) -PassThru
}

foreach ($p in $laneProcs) { $p.WaitForExit() }

# summary: the matrix is rebuilt from the per-map .row files (two lanes must not clobber each other's
# row in the shared file), then the rows are counted. CLEAN-FIX-1 F1h: only the .row files written
# since this run started - an old row from an earlier run must not count as this run's result.
$rowFiles = @(Get-ChildItem $OutDir -Filter '*.row' -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -gt $runStart })
if ($rowFiles.Count -gt 0)
{
    $header = @(
        '# AW-FINISH e2e matrix (F5 checker: tools\test\e2e-map.ps1)',
        '',
        'Columns: a = every checked mode loads, 45 s in game, 0 console errors, bots move (objective modes: bots score > 0);',
        'b = streaks.ps1 (13 hardpoints granted + used, no crash); c = war, ended by the end_match RPC after 45 s -> real end screen, no crash, clean quit; a crash in any try = FAIL;',
        'd = missing-assets.log empty except stock-gaps.txt names; e = war HUD shot in reports\shots\awfinish\.',
        '',
        '| map | a | b | c | d | e | modes pass | missing | unaccepted | at | reason |',
        '|---|---|---|---|---|---|---|---|---|---|---|'
    )
    $rows = @($rowFiles | ForEach-Object { [pscustomobject]@{ map = ($_.BaseName); text = (Get-Content $_.FullName -Raw).Trim() } } |
        Sort-Object map | ForEach-Object { $_.text })
    [IO.File]::WriteAllLines($Matrix, ($header + $rows), (New-Object System.Text.UTF8Encoding($false)))
}
$rows = if (Test-Path $Matrix) { @(Get-Content $Matrix | Where-Object { $_ -match '^\|\s*mp_' }) } else { @() }
$pass = @($rows | Where-Object { $_ -notmatch 'FAIL' }).Count
$fail = @($rows | Where-Object { $_ -match 'FAIL' }).Count
Write-Host ("[e2e-all] done: {0} map row(s) in the matrix, {1} pass all 5 checks, {2} with a FAIL" -f $rows.Count, $pass, $fail)
