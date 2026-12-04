# STALL-1: cold-start + map-start hang rate. One listen client per run. Everything the
# harness watches comes from the client's own console log, because the debug server's RPC
# answers "main thread is busy" (or hangs) while the game is stalled:
#   menu      = "---- first main-thread frame ----" (the startup zones are done), +2 s settle
#   case C    = "done <LastZone>" (the last startup zone), then map
#   hang      = no new log bytes for -NoProgressSeconds
#   in game   = "---- in game on <map> ----"
#
#   -Case A|B  map 2 s after the first main-thread frame
#   -Case C    map right after `done <LastZone>`
#   -Case D    map 30 s after the first main-thread frame
#
# Per run: the wall-clock time from the menu trigger back to the last startup zone's `done`.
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
    [switch]$NoTestMode,
    [hashtable]$Dvars = @{},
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
$dumpDir = if ($env:HMW_HANG_DUMP_DIR) { $env:HMW_HANG_DUMP_DIR } else { Join-Path $GameDir 'minidumps' }

function Rpc([int]$port, [string]$method, $params = @{}, [int]$timeout = 3) {
    # curl.exe with --max-time: the client's HTTP handler waits on the (possibly stalled) main
    # thread, and Invoke-RestMethod's timeout does not always fire in that case.
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 10 -Compress
    $tmp = Join-Path $env:TEMP ("rpc-" + [guid]::NewGuid().ToString('N') + ".json")
    Set-Content -Path $tmp -Value $body -Encoding UTF8
    try {
        $out = & curl.exe -s --max-time $timeout -X POST -H 'Content-Type: application/json' `
            --data-binary "@$tmp" "http://127.0.0.1:$port/rpc" 2>$null
        if (-not $out) { return $null }
        return ($out | ConvertFrom-Json)
    } catch {
        return $null
    }
}

function Log-Lines([string]$path) {
    if (-not (Test-Path $path)) { return @() }
    try {
        # Get-Content opens with FileShare.Read and fails while the client holds the redirected
        # stdout open (every read then looked like "no progress" and healthy clients were
        # killed as hangs). Read with FileShare.ReadWrite instead.
        $fs = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        $sr = New-Object IO.StreamReader($fs)
        $text = $sr.ReadToEnd()
        $sr.Close()
        $fs.Close()
        return @($text -split "`r?`n")
    } catch {
        return @()
    }
}

$results = @()
for ($i = 1; $i -le $Runs; $i++) {
    $port = 27500 + (($i - 1) % 40)
    # -NoTestMode: stable-1 ignores the dump-dir env and writes 11.6 GB full dumps at the 60 s
    # mark; without test mode its watchdog stays off (and nothing else in the run changes).
    $argList = @('-mwx-test', '-memoryfix', '-debugport', "$port")
    if (-not $NoTestMode) {
        $argList += @('+set', 'mwx_test_mode', '1',
            '+set', 'mwx_hang_dump', $(if ($Dump) { '1' } else { '0' }))
    }
    foreach ($k in $Dvars.Keys) { $argList += @('+set', $k, "$($Dvars[$k])") }
    $out = Join-Path $env:TEMP "stall11-$Label-$i-$(Get-Date -Format 'HHmmss').out.log"
    $err = Join-Path $env:TEMP "stall11-$Label-$i-$(Get-Date -Format 'HHmmss').err.log"

    $watch = [Diagnostics.Stopwatch]::StartNew()
    $process = Start-Process -FilePath $exe -ArgumentList $argList -WorkingDirectory $GameDir `
        -PassThru -RedirectStandardOutput $out -RedirectStandardError $err

    $state = 'timeout'
    $busy = 0
    $lastDoneAt = $null
    $menuAt = $null
    $menuToDone = $null
    $mapMs = $null

    # phase 1: main menu. The debug server answers while the main thread is free; "main thread
    # is busy" during the startup load is normal, 60 s of it is the stall.
    while ($watch.Elapsed.TotalSeconds -lt $MenuTimeout) {
        if ($process.HasExited) { $state = 'exited'; break }

        $s = Rpc $port 'status' 2
        if ($s -and $s.result -and $s.result.main_menu) {
            $state = 'menu'
            $menuAt = Get-Date
            break
        }

        if ($s -and $s.error -and $s.error -match 'main thread is busy') {
            $busy++
            if ($busy -ge $NoProgressSeconds) { $state = 'hang'; break }
        } else {
            $busy = 0
        }

        Start-Sleep -Milliseconds 1000
    }

    if ($state -eq 'menu') {
        # the last startup zone's `done` was logged right before the menu (the client's stdout
        # is block-buffered, so the file cannot be used as a clock)
        $lastDoneAt = $menuAt

        # menu -> last startup zone done: the game's own ms from mwx-logs\load_times.log (it is
        # flushed per line) against the harness clock at the menu. Must be read BEFORE the map.
        $lt = Join-Path $GameDir 'mwx-logs\load_times.log'
        $lastDone = $null
        try {
            $text = [IO.File]::ReadAllText($lt)
            $parts = $text -split '==== MWX start'
            foreach ($line in ($parts[-1] -split "`r?`n")) {
                if ($line -match '^\s+(\d+) ms\s+done\s') { $lastDone = [int]$Matches[1] }
            }
        } catch {
        }
        if ($lastDone -ne $null) {
            $menuToDone = [int]$menuAt.Subtract($process.StartTime).TotalMilliseconds - $lastDone
        }

        if ($Case -eq 'D') { Start-Sleep -Seconds 30 }
        elseif ($Case -eq 'C') { Start-Sleep -Seconds 2 }

        $mapped = $false
        for ($try = 1; $try -le 6; $try++) {
            if ($process.HasExited) { $state = 'exited'; break }
            Rpc $port 'set_dvar' @{ name = 'g_gametype'; value = $Gametype } 5 | Out-Null
            Rpc $port 'set_dvar' @{ name = 'ui_gametype'; value = $Gametype } 5 | Out-Null
            Rpc $port 'set_dvar' @{ name = 'ui_mapname'; value = $Map } 5 | Out-Null
            $answer = Rpc $port 'command' @{ command = "map $Map" } 10
            if ($answer -and -not $answer.error) { $mapped = $true; break }
            Start-Sleep -Seconds 2
        }

        if ($mapped) {
            $state = 'mapped'
            $mapMs = [int]$watch.Elapsed.TotalMilliseconds
        } elseif ($state -ne 'exited') {
            $state = 'map_failed'
        }
    }

    # phase 2: in game
    if ($state -eq 'mapped') {
        $busy = 0
        $mapWatch = [Diagnostics.Stopwatch]::StartNew()
        while ($mapWatch.Elapsed.TotalSeconds -lt $MapTimeout) {
            if ($process.HasExited) { $state = 'exited'; break }

            $s = Rpc $port 'status' 2
            if ($s -and $s.result -and $s.result.in_game) { $state = 'ingame'; break }

            if ($s -and $s.error -and $s.error -match 'main thread is busy') {
                $busy++
                if ($busy -ge $NoProgressSeconds) { $state = 'hang'; break }
            } else {
                $busy = 0
            }

            Start-Sleep -Milliseconds 1000
        }
    }

    $seconds = [math]::Round($watch.Elapsed.TotalSeconds, 1)

    $dumpFile = $null
    if ($state -eq 'hang') {
        $dumpFile = Get-ChildItem $dumpDir -Filter 'hang-*.dmp' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($dumpFile -and $dumpFile.LastWriteTime -lt (Get-Date).AddMinutes(-10)) { $dumpFile = $null }
    }

    Write-Host ("{0} run {1}/{2}: {3} ({4}s) menu->last-zone-done {5} ms{6}" -f $Label, $i, $Runs, $state,
        $seconds, $(if ($menuToDone -ne $null) { $menuToDone } else { "?" }),
        $(if ($dumpFile) { " dump $($dumpFile.Name)" } else { "" }))

    if (-not $process.HasExited) {
        if ($state -eq 'hang' -and $Dump) {
            Write-Host "  $Label run ${i}: waiting for the hang dump"
            Start-Sleep -Seconds 45
        }
        Rpc $port 'command' @{ command = 'quit' } 5 | Out-Null
        if (-not $process.WaitForExit(10000)) { try { $process.Kill() } catch {} }
    }
    $process.WaitForExit(5000) | Out-Null

    $results += [pscustomobject]@{
        run = $i; state = $state; seconds = $seconds
        menu_to_last_zone_ms = $menuToDone
        map_at_ms = $mapMs; dump = if ($dumpFile) { $dumpFile.Name } else { $null }
    }

    Start-Sleep -Seconds 8
}

$results | Group-Object state | ForEach-Object {
    Write-Host ("{0}: {1}/{2}" -f $_.Name, $_.Count, $Runs)
}
$results | ConvertTo-Json -Depth 5 | Set-Content -Encoding utf8 (Join-Path $env:TEMP "stall11-$Label.json")
