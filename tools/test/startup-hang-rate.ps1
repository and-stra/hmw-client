# ZONE-4: cold-start hang rate. Starts mwx.exe N times with a given startup zone list,
# waits for the main menu, and classifies each run:
#   ok      - main menu reached
#   hang    - the process is alive but load_times.log made no progress for -NoProgressSeconds
#             (the client's own mwx_hang_dump writes the full dump, see load_timing.cpp)
#   exited  - the process exited before the menu (crash dump in minidumps\*.zip)
#   timeout - no menu and no hang detected within -StartTimeout (should not happen)
#
# The zone list is written to mwx-logs\zone-list.txt (the mwx_test_mode hook) and restored
# afterwards. -Dump 1 leaves mwx_hang_dump on (a full dump is >10 GB, so it is off by default).
param(
    [int]$Runs = 20,
    [string[]]$Zones = @(),
    [hashtable]$Dvars = @{},
    [int]$StartTimeout = 180,
    [int]$NoProgressSeconds = 60,
    [switch]$Dump,
    [string]$Label = 'case',
    [string]$ClientDir = $env:HMW_CLIENT_DIR,
    [string]$GameDir = $env:HMW_GAME_DIR,
    # QUEUE-14: test a build that is not the deployed mwx.exe (e.g. GAME\mwx-stab0.exe)
    [string]$Exe = '',
    # extra game flags before +set (e.g. -no-driver-pin)
    [string[]]$ExtraArgs = @()
)

$ErrorActionPreference = 'Stop'

if (-not $ClientDir) { $ClientDir = $env:HMW_CLIENT_DIR }
if (-not $GameDir) { $GameDir = $env:HMW_GAME_DIR }
if (-not $GameDir) { $GameDir = 'F:\games\Call of Duty Modern Warfare Remastered' }

$exe = if ($Exe) { $Exe } else { Join-Path $GameDir 'mwx.exe' }
$loadTimes = Join-Path $GameDir 'mwx-logs\load_times.log'
$zoneList = Join-Path $GameDir 'mwx-logs\zone-list.txt'
# DUMP-1: the client writes hang dumps to HMW_HANG_DUMP_DIR (bin\env.ps1 -> paths.json
# dumps.hang_dumps), GAME\minidumps when unset.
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

if ($Zones.Count -gt 0) {
    if (Test-Path $zoneList) { Copy-Item $zoneList "$zoneList.bak" -Force }
    $Zones | Set-Content -Encoding ASCII $zoneList
}
$restoreZones = $Zones.Count -gt 0

$results = @()
$beforeDumps = @(Get-ChildItem $dumpDir -Filter 'hang-*.dmp' -ErrorAction SilentlyContinue |
    Select-Object -ExpandProperty Name)

# HARNESS-1: a start that overlaps the previous process's teardown exits silently before
# game init (~15 s, 0-byte logs, no dump). The client's startup mutex only covers the
# loading window and is released on the first frame, so a harness must not rely on it
# alone: before every start wait for every process this harness started to exit, for the
# single-instance mutex to be free, and 5 s of quiet. Log what was waited for.
$script:startedProcesses = New-Object System.Collections.ArrayList

function Wait-PreStart {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $waited = 0
    foreach ($p in @($script:startedProcesses)) {
        if ($p -and -not $p.HasExited) {
            $waited++
            $p.WaitForExit(60000) | Out-Null
            if (-not $p.HasExited) { try { $p.Kill() } catch {}; $p.WaitForExit(5000) | Out-Null }
        }
        try { $p.Dispose() } catch {}
    }
    $script:startedProcesses.Clear()

    $mutex = $null
    $mutexWait = 0
    try { $mutex = New-Object System.Threading.Mutex($false, 'Local\mwx-startup-lock') } catch {}
    if ($mutex) {
        $mw = [Diagnostics.Stopwatch]::StartNew()
        while ($mw.Elapsed.TotalSeconds -lt 60) {
            try {
                if ($mutex.WaitOne(0)) { $mutex.ReleaseMutex(); break }
            } catch [System.Threading.AbandonedMutexException] { break }
            Start-Sleep -Milliseconds 250
        }
        $mutexWait = [math]::Round($mw.Elapsed.TotalSeconds, 1)
        try { $mutex.Dispose() } catch {}
    }

    Start-Sleep -Seconds 5
    Write-Host ("  pre-start: {0} process(es) waited, mutex free after {1}s, 5s quiet (total {2}s)" -f
        $waited, $mutexWait, [math]::Round($watch.Elapsed.TotalSeconds, 1))
}

for ($i = 1; $i -le $Runs; $i++) {
    Wait-PreStart
    $port = 27400 + (($i - 1) % 20)
    $argList = @('-mwx-test', '-debugport', "$port", '+set', 'mwx_test_mode', '1',
        '+set', 'mwx_hang_dump', $(if ($Dump) { '1' } else { '0' }))
    if ($ExtraArgs.Count -gt 0) { $argList = @($ExtraArgs) + $argList }
    foreach ($k in $Dvars.Keys) { $argList += @('+set', $k, "$($Dvars[$k])") }

    $out = Join-Path $env:TEMP "zone4-$Label-$i.out.log"
    $err = Join-Path $env:TEMP "zone4-$Label-$i.err.log"
    $start = Get-Date
    $process = Start-Process -FilePath $exe -ArgumentList $argList -WorkingDirectory $GameDir `
        -PassThru -RedirectStandardOutput $out -RedirectStandardError $err
    [void]$script:startedProcesses.Add($process)

    $state = 'timeout'
    $lastSize = -1
    $lastChange = Get-Date
    $watch = [Diagnostics.Stopwatch]::StartNew()

    while ($watch.Elapsed.TotalSeconds -lt $StartTimeout) {
        if ($process.HasExited) { $state = 'exited'; break }

        $s = Rpc $port 'status'
        if ($s -and $s.result -and $s.result.main_menu) { $state = 'ok'; break }

        $size = if (Test-Path $loadTimes) { (Get-Item $loadTimes).Length } else { 0 }
        if ($size -ne $lastSize) { $lastSize = $size; $lastChange = Get-Date }
        elseif (((Get-Date) - $lastChange).TotalSeconds -ge $NoProgressSeconds) {
            $state = 'hang'; break
        }

        Start-Sleep -Milliseconds 500
    }

    $seconds = [math]::Round($watch.Elapsed.TotalSeconds, 1)
    $dumpFile = $null
    if ($state -eq 'hang' -or $state -eq 'exited') {
        $dumpFile = Get-ChildItem $dumpDir -Filter 'hang-*.dmp' -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($dumpFile -and ($beforeDumps -contains $dumpFile.Name)) { $dumpFile = $null }
    }

    if (-not $process.HasExited) {
        Rpc $port 'command' @{ command = 'quit' } | Out-Null
        if (-not $process.WaitForExit(10000)) { try { $process.Kill() } catch {} }
    }
    $process.WaitForExit(5000) | Out-Null

    # HARNESS-1: a start that dies before game init is a crash, not a clean exit - Windows
    # logs it as Application Error 1000 (BEX64/0xC0000005, DEP execute at a NULL address)
    # while the client's own filter writes nothing. Record the code in the run line.
    $crashCode = ''
    if ($state -eq 'exited') {
        for ($k = 0; $k -lt 12 -and -not $crashCode; $k++) {
            try {
                $ev = Get-WinEvent -FilterHashtable @{LogName = 'Application'; Id = 1000; StartTime = $start.AddSeconds(-3) } `
                    -MaxEvents 30 -ErrorAction SilentlyContinue |
                    Where-Object { $_.Message -match 'mwx\.exe' } | Select-Object -First 1
                if ($ev -and $ev.Message -match 'Ausnahmecode:\s*0x([0-9a-fA-F]{8})') { $crashCode = '0x' + $matches[1] }
            } catch {}
            if (-not $crashCode) { Start-Sleep -Seconds 1 }
        }
    }
    $exitCode = if ($crashCode) { $crashCode } elseif ($process.HasExited) { "$($process.ExitCode)" } else { 'running' }

    # one line per run with its own counts (QUEUE-12's Z5-fix1 file said ok but hid 3/10
    # `created empty`): outcome, seconds, created-empty lines, hang yes/no, exit code.
    $createdEmpty = 0
    $logBytes = 0
    foreach ($f in @($out, $err)) {
        if (Test-Path $f) {
            $logBytes += (Get-Item $f).Length
            $createdEmpty += @(Select-String -Path $f -Pattern 'created empty' -SimpleMatch).Count
        }
    }
    # a silent exit: the process died before writing a single console line and left no dump
    $silentExit = ($state -eq 'exited' -and $logBytes -eq 0 -and -not $dumpFile)
    $hung = if ($state -eq 'hang') { 'hang=yes' } else { 'hang=no' }
    Write-Host ("{0} run {1}/{2}: {3} ({4}s) created-empty={5} {6} exit={7} silent={8}{9}" -f
        $Label, $i, $Runs, $state, $seconds, $createdEmpty, $hung, $exitCode,
        $(if ($silentExit) { 'yes' } else { 'no' }),
        $(if ($dumpFile) { " dump $($dumpFile.Name)" } else { "" }))

    $results += [pscustomobject]@{ run = $i; state = $state; seconds = $seconds
        created_empty = $createdEmpty; hang = ($state -eq 'hang'); exit_code = $exitCode
        silent_exit = $silentExit
        dump = if ($dumpFile) { $dumpFile.Name } else { $null } }

    Start-Sleep -Seconds 4
}

if ($restoreZones) {
    if (Test-Path "$zoneList.bak") { Move-Item "$zoneList.bak" $zoneList -Force }
}

$results | Group-Object state | ForEach-Object {
    Write-Host ("{0}: {1}/{2}" -f $_.Name, $_.Count, $Runs)
}
$silentCount = @($results | Where-Object { $_.silent_exit }).Count
$emptyRuns = @($results | Where-Object { $_.created_empty -gt 0 }).Count
Write-Host ("silent exits: {0}/{1}; runs with created-empty: {2}/{3}" -f $silentCount, $Runs, $emptyRuns, $Runs)
$results | ConvertTo-Json -Depth 5 | Set-Content -Encoding utf8 (Join-Path $env:TEMP "zone4-$Label.json")
