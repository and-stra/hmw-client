# STALL-1: cold-start + map-start hang rate. One client per run:
#   start mwx.exe (listen host) -> wait for the main menu -> start `map` per -Case -> wait
#   for in-game. A run is a hang when the client's own console log makes no progress for
#   -NoProgressSeconds (the client's hang watchdog is off; the runner classifies).
#
#   -Case A|B  map as soon as the main menu is up (the normal runner behaviour)
#   -Case C    map only after `done <LastZone>` (the last startup zone) appears in the log
#   -Case D    map 30 s after the main menu
#
# Every run logs the game's own ms for `main menu` and the last `done` before it
# (MenuToLastZoneMs), so the overlap hypothesis can be checked per start.
param(
    [ValidateSet('A', 'B', 'C', 'D')]
    [string]$Case = 'B',
    [int]$Runs = 20,
    [string]$Map = 'mp_crash',
    [string]$Gametype = 'war',
    [string]$LastZone = 'hmw_dlc_factions',
    [int]$MenuTimeout = 180,
    [int]$MapTimeout = 180,
    [int]$NoProgressSeconds = 60,
    [switch]$Dump,
    [string]$Label = '',
    [string]$ClientDir = $env:HMW_CLIENT_DIR,
    [string]$GameDir = $env:HMW_GAME_DIR
)

$ErrorActionPreference = 'Stop'

if (-not $ClientDir) { $ClientDir = $env:HMW_CLIENT_DIR }
if (-not $GameDir) { $GameDir = $env:HMW_GAME_DIR }
if (-not $GameDir) { $GameDir = 'F:\games\Call of Duty Modern Warfare Remastered' }
if (-not $Label) { $Label = "case$Case" }

$exe = Join-Path $GameDir 'mwx.exe'
$loadTimes = Join-Path $GameDir 'mwx-logs\load_times.log'
$dumpDir = if ($env:HMW_HANG_DUMP_DIR) { $env:HMW_HANG_DUMP_DIR } else { Join-Path $GameDir 'minidumps' }

function Rpc([int]$port, [string]$method, $params = @{}, [int]$timeout = 3) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 10 -Compress
    try {
        return Invoke-RestMethod -Uri "http://127.0.0.1:$port/rpc" -Method Post -Body $body `
            -ContentType 'application/json' -TimeoutSec $timeout
    } catch {
        return $null
    }
}

function Log-Ms([string[]]$Lines, [string]$Pattern) {
    # last "[load_timing]   <ms> ms  ... <Pattern>" line -> the ms value
    $ms = $null
    foreach ($line in $Lines) {
        if ($line -match '^\[load_timing\]\s+(\d+) ms\s+.*' + [regex]::Escape($Pattern)) {
            $ms = [int]$Matches[1]
        }
    }
    return $ms
}

$results = @()
for ($i = 1; $i -le $Runs; $i++) {
    $port = 27500 + (($i - 1) % 40)
    $argList = @('-memoryfix', '-debugport', "$port", '+set', 'mwx_test_mode', '1',
        '+set', 'mwx_hang_dump', $(if ($Dump) { '1' } else { '0' }))
    $out = Join-Path $env:TEMP "stall11-$Label-$i-$(Get-Date -Format 'HHmmss').out.log"
    $err = Join-Path $env:TEMP "stall11-$Label-$i-$(Get-Date -Format 'HHmmss').err.log"

    $watch = [Diagnostics.Stopwatch]::StartNew()
    $process = Start-Process -FilePath $exe -ArgumentList $argList -WorkingDirectory $GameDir `
        -PassThru -RedirectStandardOutput $out -RedirectStandardError $err

    $state = 'timeout'
    $menuMs = $null
    $lastDoneMs = $null
    $lastDoneAt = $null
    $mapMs = $null
    $lastSize = -1
    $lastChange = Get-Date
    $mapped = $false
    $menuAt = $null
    $doneCount = 0

    # phase 1: main menu
    while ($watch.Elapsed.TotalSeconds -lt $MenuTimeout) {
        if ($process.HasExited) { $state = 'exited'; break }
        $s = Rpc $port 'status'
        if ($s -and $s.result -and $s.result.main_menu) { $state = 'menu'; $menuAt = Get-Date; break }

        $size = if (Test-Path $out) { (Get-Item $out).Length } else { 0 }
        if ($size -ne $lastSize)
        {
            $lastSize = $size
            $lastChange = Get-Date
            # the last startup zone's `done` line, wall-clock (the game's ms is logged too)
            $now = @(Select-String -Path $out -Pattern '^\[load_timing\]\s+\d+ ms\s+done\s' -ErrorAction SilentlyContinue)
            if ($now.Count -ne $doneCount) { $doneCount = $now.Count; $lastDoneAt = Get-Date }
        }
        elseif (((Get-Date) - $lastChange).TotalSeconds -ge $NoProgressSeconds) { $state = 'hang'; break }
        Start-Sleep -Milliseconds 500
    }

    if ($state -eq 'menu') {
        if ($Case -eq 'D') { Start-Sleep -Seconds 30 }

        if ($Case -eq 'C') {
            # wait for the last startup zone's done line (it can follow the menu)
            $cWatch = [Diagnostics.Stopwatch]::StartNew()
            while ($cWatch.Elapsed.TotalSeconds -lt 120) {
                if ($process.HasExited) { $state = 'exited'; break }
                $lines = if (Test-Path $out) { Get-Content $out } else { @() }
                if ($lines | Select-String -Pattern ('done\s+' + [regex]::Escape($LastZone) + '\s')) { break }
                Start-Sleep -Milliseconds 250
            }
        }

        if (-not $process.HasExited) {
            Rpc $port 'set_dvar' @{ name = 'g_gametype'; value = $Gametype } 5 | Out-Null
            Rpc $port 'set_dvar' @{ name = 'ui_gametype'; value = $Gametype } 5 | Out-Null
            Rpc $port 'set_dvar' @{ name = 'ui_mapname'; value = $Map } 5 | Out-Null
            Rpc $port 'command' @{ command = "map $Map" } 10 | Out-Null
            $mapped = $true
            $mapMs = [int]$watch.Elapsed.TotalMilliseconds
            $state = 'mapped'
        }
    }

    # phase 2: in game
    if ($state -eq 'mapped') {
        $lastSize = if (Test-Path $out) { (Get-Item $out).Length } else { 0 }
        $lastChange = Get-Date
        $mapWatch = [Diagnostics.Stopwatch]::StartNew()
        while ($mapWatch.Elapsed.TotalSeconds -lt $MapTimeout) {
            if ($process.HasExited) { $state = 'exited'; break }
            $s = Rpc $port 'status'
            if ($s -and $s.result -and $s.result.in_game) { $state = 'ingame'; break }
            $size = if (Test-Path $out) { (Get-Item $out).Length } else { 0 }
            if ($size -ne $lastSize) { $lastSize = $size; $lastChange = Get-Date }
            elseif (((Get-Date) - $lastChange).TotalSeconds -ge $NoProgressSeconds) { $state = 'hang'; break }
            Start-Sleep -Milliseconds 500
        }
    }

    $seconds = [math]::Round($watch.Elapsed.TotalSeconds, 1)

    # the log's own numbers: main menu and the last done before it
    $lines = if (Test-Path $out) { Get-Content $out } else { @() }
    $menuMs = Log-Ms $lines '---- main menu'
    $lastDoneMs = $null
    foreach ($line in $lines) {
        if ($line -match '^\[load_timing\]\s+(\d+) ms\s+done\s') {
            $ms = [int]$Matches[1]
            if ($menuMs -eq $null -or $ms -le $menuMs) { $lastDoneMs = $ms }
        }
    }

    $dumpFile = $null
    if ($state -eq 'hang') {
        $dumpFile = Get-ChildItem $dumpDir -Filter 'hang-*.dmp' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($dumpFile -and $dumpFile.LastWriteTime -lt (Get-Date).AddMinutes(-10)) { $dumpFile = $null }
    }

    Write-Host ("{0} run {1}/{2}: {3} ({4}s) menu->last-zone-done {5} ms{6}" -f $Label, $i, $Runs, $state, $seconds,
        $(if ($menuAt -and $lastDoneAt) { [int]($menuAt - $lastDoneAt).TotalMilliseconds } else { "?" }),
        $(if ($dumpFile) { " dump $($dumpFile.Name)" } else { "" }))

    if (-not $process.HasExited) {
        Rpc $port 'command' @{ command = 'quit' } | Out-Null
        if (-not $process.WaitForExit(10000)) { try { $process.Kill() } catch {} }
    }
    $process.WaitForExit(5000) | Out-Null

    $results += [pscustomobject]@{
        run = $i; state = $state; seconds = $seconds
        menu_ms = $menuMs; last_done_ms = $lastDoneMs
        menu_to_last_zone_ms = if ($menuAt -and $lastDoneAt) { [int]($menuAt - $lastDoneAt).TotalMilliseconds } else { $null }
        map_at_ms = $mapMs; dump = if ($dumpFile) { $dumpFile.Name } else { $null }
    }

    Start-Sleep -Seconds 8
}

$results | Group-Object state | ForEach-Object {
    Write-Host ("{0}: {1}/{2}" -f $_.Name, $_.Count, $Runs)
}
$results | ConvertTo-Json -Depth 5 | Set-Content -Encoding utf8 (Join-Path $env:TEMP "stall11-$Label.json")
