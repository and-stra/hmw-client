<#
  Runs MWX game mode tests (GAME\mwx\tests\tests.json) through the debug RPC,
  without the MCP bridge (same logic as mcp.cpp run_test / run_all_tests).

  Usage:
    .\run-tests.ps1                      # all tests, one server at a time
    .\run-tests.ps1 -Parallel 4          # four dedicated servers at once
    .\run-tests.ps1 -Name infect         # one test
    .\run-tests.ps1 -Name infect -KeepServer

  Writes one line per test to stdout and a JSON summary at the end. With -Parallel N the
  tests are split over N child runner processes (block, not round-robin: each child takes
  the next test when it is done); every test still gets its own debug and net port and its
  own log file, and the child result JSONs are merged into the one summary.
#>
param(
    [string]$Name = "all",
    # regex on the test name (e.g. "^(mwr_|hmw_)" runs only the T1 weapon tests)
    [string]$Match = "",
    # default: the game folder from the host env (bin\env.ps1 sets HMW_GAME_DIR)
    [string]$GameDir = $env:HMW_GAME_DIR,
    [string]$Manifest = "",
    [switch]$KeepServer,
    [int]$BasePort = 27200,
    [int]$BaseNetPort = 27016,
    [int]$Parallel = 4,
    # hard cap for one child runner (startup + test). A child that hangs never writes its
    # result file and used to stall the parallel parent forever.
    [int]$ChildTimeoutSec = 360,
    # child-runner mode: write the summary here instead of the default location
    [string]$JsonOut = "",
    # QUEUE-14: run a build that is not the deployed mwx.exe (e.g. GAME\mwx-pageheap.exe)
    [string]$Exe = ""
)

$ErrorActionPreference = "Stop"

# TOOLS-1: a client/server that writes no new load_times line for 60 s is hung; the client's
# mwx_hang_dump writes the full dump itself. Returns the newest hang dump path for the report.
function Get-HangDumpPath {
    $d = Get-ChildItem (Join-Path $GameDir "minidumps") -Filter "hang-*.dmp" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($d) { return $d.FullName } else { return "none" }
}

if (-not $GameDir) { throw "no game folder: pass -GameDir or set HMW_GAME_DIR (bin\env.ps1)" }
if (-not $Manifest) { $Manifest = Join-Path $GameDir "mwx\tests\tests.json" }
$exe = if ($Exe) { $Exe } else { Join-Path $GameDir "mwx.exe" }
if (-not (Test-Path $exe)) { throw "missing $exe" }
if (-not (Test-Path $Manifest)) { throw "missing $Manifest" }

# "disabled": true entries stay in the file (the zone or the content they need is not loaded);
# they only run when the test is asked for by name
$all = Get-Content $Manifest -Raw | ConvertFrom-Json
$tests = @($all | Where-Object { -not $_.disabled })
if ($Match) { $tests = @($all | Where-Object { $_.name -match $Match }); if (-not $tests) { throw "no test matches $Match" } }
elseif ($Name -ne "all") { $tests = @($all | Where-Object { $_.name -eq $Name }) ; if (-not $tests) { throw "unknown test $Name" } }

$script:portCounter = $BasePort
$script:netPortCounter = $BaseNetPort
$script:assignedNetPorts = @{}

# QUEUE-19 N32: every process this script starts goes into one job that kills its members when the
# runner dies, so a killed batch cannot leave 12 GB servers behind; and a batch refuses to start
# when the commit limit is nearly used up (4 servers x ~12 GB).
if (-not ("MwxJobApi" -as [type]))
{
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class MwxJobApi
{
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr CreateJobObject(IntPtr attributes, string name);
    [DllImport("kernel32.dll")] public static extern bool SetInformationJobObject(IntPtr job, int infoClass, IntPtr info, uint length);
    [DllImport("kernel32.dll")] public static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
    [StructLayout(LayoutKind.Sequential)] public struct BasicLimit { public long PerProcessUserTimeLimit; public long PerJobUserTimeLimit; public uint LimitFlags; public UIntPtr MinimumWorkingSetSize; public UIntPtr MaximumWorkingSetSize; public uint ActiveProcessLimit; public UIntPtr Affinity; public uint PriorityClass; public uint SchedulingClass; }
    [StructLayout(LayoutKind.Sequential)] public struct IoCounters { public ulong ReadOperationCount; public ulong WriteOperationCount; public ulong OtherOperationCount; public ulong ReadTransferCount; public ulong WriteTransferCount; public ulong OtherTransferCount; }
    [StructLayout(LayoutKind.Sequential)] public struct ExtendedLimit { public BasicLimit BasicLimitInformation; public IoCounters IoInfo; public UIntPtr ProcessMemoryLimit; public UIntPtr JobMemoryLimit; public UIntPtr PeakProcessMemoryUsed; public UIntPtr PeakJobMemoryUsed; }
    public static IntPtr CreateKillOnClose()
    {
        var job = CreateJobObject(IntPtr.Zero, null);
        var info = new ExtendedLimit();
        info.BasicLimitInformation.LimitFlags = 0x2000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
        var size = Marshal.SizeOf(info);
        var ptr = Marshal.AllocHGlobal(size);
        try { Marshal.StructureToPtr(info, ptr, false); SetInformationJobObject(job, 9, ptr, (uint)size); }
        finally { Marshal.FreeHGlobal(ptr); }
        return job;
    }
}
'@
}
$script:killJob = [MwxJobApi]::CreateKillOnClose()
function Add-ToKillJob($process)
{
    if ($process -and $script:killJob -ne [IntPtr]::Zero)
    {
        [MwxJobApi]::AssignProcessToJobObject($script:killJob, $process.Handle) | Out-Null
    }
}
$osInfo = Get-CimInstance Win32_OperatingSystem
$freeCommitGb = [math]::Round($osInfo.FreeVirtualMemory / 1MB, 1)
if (-not $JsonOut -and $freeCommitGb -lt 15)
{
    Write-Host ("refusing to start: free commit {0} GB (floor 15 GB); top commit holders:" -f $freeCommitGb)
    Get-Process | Sort-Object -Property PrivateMemorySize64 -Descending | Select-Object -First 5 Id, ProcessName, @{n = 'GB'; e = { [math]::Round($_.PrivateMemorySize64 / 1GB, 1) } } | Format-Table -AutoSize | Out-String | Write-Host
    throw "free commit below 15 GB"
}

function Find-FreeNetPort([int]$start) {
    # Steam holds UDP ports in the 2700x-2704x range on some PCs (27036 here). A port that is
    # taken by another program never becomes free, so do not wait for it - take the next one.
    for ($p = $start; $p -lt ($start + 200); $p++) {
        if ($script:assignedNetPorts.ContainsKey($p)) { continue }
        $used = Get-NetUDPEndpoint -LocalPort $p -ErrorAction SilentlyContinue
        if (-not $used) {
            $script:assignedNetPorts[$p] = 1
            return $p
        }
    }
    return $start
}

function Wait-NetPortFree([int]$netPort) {
    # a stopped server can hold its UDP port for a moment; the next server would exit on bind
    for ($i = 0; $i -lt 30; $i++) {
        $used = Get-NetUDPEndpoint -LocalPort $netPort -ErrorAction SilentlyContinue
        if (-not $used) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}

function Stop-Tree([int]$rootPid)
{
    # kill a process and everything it started (the game and its helper processes), by PID only
    foreach ($child in @(Get-CimInstance Win32_Process -Filter "ParentProcessId=$rootPid" -ErrorAction SilentlyContinue)) {
        Stop-Tree ([int]$child.ProcessId)
    }
    Stop-Process -Id $rootPid -Force -ErrorAction SilentlyContinue
}

function Rpc([int]$port, [string]$method, $params = @{}, [int]$timeout = 5) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 20 -Compress
    try {
        $answer = Invoke-RestMethod -Uri "http://127.0.0.1:$port/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout
        return $answer
    } catch {
        return [pscustomobject]@{ error = "no answer: $($_.Exception.Message)"; not_running = $true }
    }
}

function Stop-Server($process, [int]$port) {
    if (-not $process) { return }
    try { Rpc $port "command" @{ command = "quit" } 2 | Out-Null } catch {}
    if (-not $process.HasExited) {
        if (-not $process.WaitForExit(10000)) {
            try { $process.Kill() } catch {}
            return "terminated"
        }
    }
    return "quit"
}

function Run-TestOnce($test) {
    $port = $script:portCounter++
    $netPort = Find-FreeNetPort $script:netPortCounter
    $script:netPortCounter = $netPort + 1

    $dvars = @{}
    if ($test.dvars) { foreach ($p in $test.dvars.PSObject.Properties) { $dvars[$p.Name] = "$($p.Value)" } }
    $dvars["mwx_test"] = $test.script
    if (-not $dvars.ContainsKey("net_port")) { $dvars["net_port"] = "$netPort" }

    # the mod flag must come before +set commands (the game flag parser ignores it after them)
    $listen = [bool]$test.listen
    # QUEUE-19 N21: -mwx-test enables the dev tools (debug HTTP server, screenshot hook, hang
    # watchdog, first-chance dumps); a normal start has none of them.
    $argList = if ($listen) { "-mwx-test -memoryfix -debugport $port" } else { "-mwx-test -dedicated -memoryfix -debugport $port" }
    if ($test.mod) { $argList += " -mod `"$($test.mod)`"" }
    $argList += " +set mwx_test_mode 1"
    foreach ($k in ($dvars.Keys | Sort-Object)) { $argList += " +set $k `"$($dvars[$k])`"" }
    if ($test.gametype -and -not $listen) { $argList += " +set g_gametype `"$($test.gametype)`"" }
    if ($test.map -and -not $listen) { $argList += " +map `"$($test.map)`"" }
    if ($test.args) { $argList += " $($test.args)" }

    if (-not (Wait-NetPortFree $netPort)) {
        return [ordered]@{ test = $test.name; error = "net port $netPort is still in use"; port = $port; net_port = $netPort }
    }

    $start = Get-Date
    $log = Join-Path $env:TEMP "mwx-test-$($test.name)-$port.log"
    $errLog = Join-Path $env:TEMP "mwx-test-$($test.name)-$port.err.log"
    Write-Host ("  $($test.name): debug port $port, net port $netPort")
    # output goes to files: no console window opens, so the run does not take the focus
    $process = Start-Process -FilePath $exe -ArgumentList $argList -WorkingDirectory $GameDir -PassThru `
        -RedirectStandardOutput $log -RedirectStandardError $errLog
    Add-ToKillJob $process
    # the parallel parent reads this to kill exactly this game process when the child hangs
    if ($JsonOut) { Set-Content -Path ($JsonOut + ".pid") -Value $process.Id -Encoding ASCII }

    $result = [ordered]@{
        test = $test.name
        script = $test.script
        map = $test.map
        gametype = $test.gametype
        mod = $test.mod
        port = $port
        net_port = $netPort
        pid = $process.Id
        passed = 0
        failed = 0
        failures = @()
        steps = @()
        script_errors = 0
        done = $false
        duration_s = 0
        total_s = 0
    }

    try {
        # a listen client boots to the menu: wait for its debug server, set the gametype/map
        # dvars, then issue `map` (the engine's `map` works from the menu; a map on the command
        # line would load before the client is up)
        # TOOLS-1 stall check: use this process's own console log, not load_times.log (the
        # parallel runners share that one, so another server's lines would mask a stall).
        # Script scope: the check runs in a child scope and must see the updates.
        $stallLog = $log
        $script:ltSize = if (Test-Path $stallLog) { (Get-Item $stallLog).Length } else { 0 }
        $script:ltChanged = Get-Date
        $stalled = $false
        $checkStall = {
            $now = if (Test-Path $stallLog) { (Get-Item $stallLog).Length } else { 0 }
            if ($now -ne $script:ltSize) { $script:ltSize = $now; $script:ltChanged = Get-Date; return $false }
            return (((Get-Date) - $script:ltChanged).TotalSeconds -ge 60)
        }

        if ($listen) {
            $up = $false
            $status = $null
            for ($i = 0; $i -lt 240; $i++) {
                $status = Rpc $port "status" @{} 2
                # ZONE-4: the debug server answers before the startup zones are loaded, and a
                # `map`/`set_dvar` sent then is a lookup during the load that stalls the loader
                # (main thread in DB_FindXAssetHeader, hang dumps 23:02-00:26). Wait for the
                # main menu (the startup zones are loaded) instead of the first answer.
                if ($status.result -and $status.result.main_menu) { $up = $true; break }
                if ($process.HasExited) {
                    $null = $process.WaitForExit(2000)
                    # QUEUE-19 12f: N20 self-restart (0xA20) - the child binds the same debug port.
                    if ($process.ExitCode -eq 0xA20) {
                        Start-Sleep -Seconds 3
                        $child = Get-CimInstance Win32_Process -Filter "name='mwx.exe'" -ErrorAction SilentlyContinue |
                            Where-Object { $_.CommandLine -match ("-debugport " + $port + "(\s|$)") } | Select-Object -First 1
                        if ($child) {
                            $process = Get-Process -Id $child.ProcessId -ErrorAction SilentlyContinue
                            Write-Host "  $($test.name): N20 self-restart, following pid $($child.ProcessId)"
                            continue
                        }
                    }
                    break
                }
                if (& $checkStall) { $stalled = $true; break }
                Start-Sleep -Seconds 1
            }

            if ($up) {
                # ST-2 (STABILITY-PLAN S1, 34 crash zips): a map start while the virtual lobby is
                # still loading crashes at game+0x1C7CB5. `main_menu` can be true before that
                # (the offline/LAN menu is the LUI frontend), so give the lobby up to 5 s - the
                # plan's "start the map only after the virtual lobby, or 5 s after the first
                # main-menu frame" - before the dvars and the map command.
                $lobby = $false
                for ($i = 0; $i -lt 5; $i++) {
                    $status = Rpc $port "status" @{} 2
                    if ($status.result -and $status.result.virtual_lobby) { $lobby = $true; break }
                    Start-Sleep -Seconds 1
                }
                if (-not $lobby) {
                    Write-Host "  $($test.name): virtual lobby not loaded after 5 s, starting anyway"
                }
                Rpc $port "set_dvar" @{ name = "g_gametype"; value = "$($test.gametype)" } 5 | Out-Null
                Rpc $port "set_dvar" @{ name = "ui_gametype"; value = "$($test.gametype)" } 5 | Out-Null
                Rpc $port "set_dvar" @{ name = "ui_mapname"; value = "$($test.map)" } 5 | Out-Null
                Rpc $port "set_dvar" @{ name = "mwx_test"; value = "$($test.script)" } 5 | Out-Null
                foreach ($k in $dvars.Keys) {
                    if ($k -eq "mwx_test") { continue }
                    Rpc $port "set_dvar" @{ name = $k; value = "$($dvars[$k])" } 5 | Out-Null
                }
                Rpc $port "command" @{ command = "map $($test.map)" } 10 | Out-Null
            }
        }

        $running = $false
        for ($i = 0; $i -lt 240; $i++) {
            $status = Rpc $port "status" @{} 2
            if ($status.result -and $status.result.sv_running -and (-not $listen -or $status.result.in_game)) { $running = $true; break }
            if ($process.HasExited) {
                $null = $process.WaitForExit(2000)
                # QUEUE-19 12f: N20 self-restart (0xA20) - the child binds the same debug port.
                if ($process.ExitCode -eq 0xA20) {
                    Start-Sleep -Seconds 3
                    $child = Get-CimInstance Win32_Process -Filter "name='mwx.exe'" -ErrorAction SilentlyContinue |
                        Where-Object { $_.CommandLine -match ("-debugport " + $port + "(\s|$)") } | Select-Object -First 1
                    if ($child) {
                        $process = Get-Process -Id $child.ProcessId -ErrorAction SilentlyContinue
                        Write-Host "  $($test.name): N20 self-restart, following pid $($child.ProcessId)"
                        continue
                    }
                }
                break
            }
            if (& $checkStall) { $stalled = $true; break }
            Start-Sleep -Seconds 1
        }

        if (-not $running) {
            if ($stalled) {
                # the client writes its own full dump at the same 60 s mark; one is 11.6 GB and
                # takes ~25 s, so give it time before the caller kills the process (a dump cut
                # short is useless)
                Write-Host "  $($test.name): no load progress, waiting for the hang dump"
                Start-Sleep -Seconds 45
            }
            $result.error = if ($stalled) { "hung: no load_times progress for 60 s, dump: $(Get-HangDumpPath)" }
                elseif ($process.HasExited) {
                    # QUEUE-19 16:20 note: record the code (dec + hex) - a STAB-16 path shows up as
                    # an exception code, a plain exit as 0 or a small number.
                    $null = $process.WaitForExit(2000)
                    $code = $process.ExitCode
                    "server exited (code $code 0x{0:X8}, log $log)" -f ([int64]$code -band 0xFFFFFFFFL)
                }
                else { "the server did not start the map" }
            # N35 item 2 (X4): a child that hangs before the map loaded (no load_times progress for
            # 60 s) is the same startup class as a silent exit - retry it once in Run-Test.
            $result.startup_hang = [bool]$stalled
            if ($process.HasExited -and (Test-Path $log) -and (Get-Item $log).Length -eq 0) {
                # Startup hazard: the engine can exit before it writes a single console line
                # ("silent startup exit", no dump). A huge process-spacing window or a failed
                # startup lock is the usual reason - retry once like menu-smoke does.
                $result.silent_exit = $true
            }
            elseif ($process.HasExited -and -not $stalled) {
                # QUEUE-19 N32: the same shape with console output - the death reports an empty
                # or 0 exit code at techsets_common_mp (~16 s, no [exit], no dump), ~1/24 at
                # -Parallel 4. Retry every pre-test server exit once.
                $result.silent_exit = $true
            }
            if (Test-Path $log) { $result.console_tail = Get-Content $log -Tail 25 }
            return $result
        }

        $bots = 0
        if ($dvars.ContainsKey("mwx_test_bots")) { $bots = [int]$dvars["mwx_test_bots"] }
        if ($bots -gt 0) {
            Rpc $port "command" @{ command = "spawnBot $bots" } 10 | Out-Null
            Start-Sleep -Seconds 3
        }

        $timeout = if ($test.timeout_s) { [int]$test.timeout_s } else { 300 }
        $deadline = (Get-Date).AddSeconds($timeout)
        $events = @()
        $handled = @{}

        while ((Get-Date) -lt $deadline) {
            $answer = Rpc $port "events" @{ since = 0; limit = 5000 } 20
            if ($answer.result -and $answer.result.events) { $events = $answer.result.events }
            foreach ($e in $events) {
                if ($e.type -eq "test_action" -and $e.data.command -and -not $handled[$e.id]) {
                    $handled[$e.id] = $true
                    Write-Host ("  test command: {0}" -f $e.data.command)
                    Rpc $port "command" @{ command = $e.data.command } 10 | Out-Null
                }
            }
            if ($events | Where-Object { $_.type -eq "test_done" }) { break }
            if ($process.HasExited) { break }
            Start-Sleep -Seconds 1
        }

        $startedMs = 0; $doneMs = 0
        $failures = New-Object System.Collections.ArrayList
        $steps = New-Object System.Collections.ArrayList
        $logs = New-Object System.Collections.ArrayList
        $killWeapons = New-Object System.Collections.Generic.HashSet[string]
        $killCount = 0

        foreach ($e in $events) {
            switch ($e.type) {
                "script_error" { $result.script_errors++ }
                "test_started" { $startedMs = [int64]$e.time_ms }
                "test_step" { [void]$steps.Add($e.data) }
                "test_log" { [void]$logs.Add($e.data) }
                "test_done" { $doneMs = [int64]$e.time_ms; $result.done = ($e.data.ok -ne 0) }
                "kill" {
                    $killCount++
                    if ($e.data.weapon) { [void]$killWeapons.Add([string]$e.data.weapon) }
                }
                "test_assert" {
                    $ok = $false
                    if ($null -ne $e.data.ok) { $ok = ([double]$e.data.ok -ne 0) }
                    if ($ok) { $result.passed++ } else { $result.failed++; [void]$failures.Add($e.data) }
                }
            }
        }

        $result.kills = $killCount
        $result.kill_weapons = @($killWeapons)

        $result.failures = $failures.ToArray()
        $result.steps = $steps.ToArray()
        $result.logs = $logs.ToArray()
        $result.duration_s = if ($doneMs -gt $startedMs) { [math]::Round(($doneMs - $startedMs) / 1000.0, 1) } else { 0 }
        if (-not ($events | Where-Object { $_.type -eq "test_done" })) {
            if ($process.HasExited) {
                $result.error = "server exited (code $($process.ExitCode) 0x$([Convert]::ToString(([int64]$process.ExitCode -band 0xFFFFFFFFL), 16).PadLeft(8, '0')))"
            } else {
                $result.error = "timeout waiting for test_done"
            }
            # keep the tail of the console for the report
            $console = Rpc $port "console" @{ lines = 40 } 5
            if ($console.result) { $result.console_tail = $console.result }
        }
    } finally {
        if (-not $KeepServer) { $result.stop = Stop-Server $process $port }
        $result.total_s = [math]::Round(((Get-Date) - $start).TotalSeconds, 1)
    }

    return $result
}

function Run-Test($test) {
    $first = Run-TestOnce $test
    if (-not $first.silent_exit -and -not $first.startup_hang) { return $first }

    if ($first.startup_hang) {
        Write-Host ("  {0}: startup hang (no load progress); retrying once" -f $test.name)
    }
    else {
        Write-Host ("  {0}: startup exit (code 0 / empty log); retrying once" -f $test.name)
    }
    Start-Sleep -Seconds 20
    $second = Run-TestOnce $test
    $second.retried_after_silent_exit = [bool]$first.silent_exit
    $second.retried_after_startup_hang = [bool]$first.startup_hang
    return $second
}

function Write-Summary($all)
{
    # Windows PowerShell 5.1 ConvertTo-Json hangs (100% CPU, no end) on an ordered hashtable that
    # holds an untyped Object[] of strings (a Get-Content / RPC tail). Build a flat summary with
    # typed [string[]] arrays: fast, and it is the format the parallel parent merges.
    $flat = @(foreach ($r in $all) {
        [ordered]@{
            test = [string]$r.test
            script = [string]$r.script
            map = [string]$r.map
            gametype = [string]$r.gametype
            mod = [string]$r.mod
            port = [int]$r.port
            net_port = [int]$r.net_port
            passed = [int]$r.passed
            failed = [int]$r.failed
            script_errors = [int]$r.script_errors
            done = [bool]$r.done
            error = [string]$r.error
            total_s = [double]$r.total_s
            duration_s = [double]$r.duration_s
            kills = [int]$r.kills
            retried_after_silent_exit = [bool]$r.retried_after_silent_exit
            console_tail = [string[]]@($r.console_tail | ForEach-Object { [string]$_ })
            failures = @($r.failures | ForEach-Object {
                [ordered]@{ name = [string]$_.name; expected = [string]$_.expected; actual = [string]$_.actual }
            })
        }
    })

    $summary = [ordered]@{
        tests = $flat.Count
        green = @($flat | Where-Object { -not $_.error -and $_.failed -eq 0 -and $_.script_errors -eq 0 -and $_.done }).Count
        results = $flat
    }

    $json = $summary | ConvertTo-Json -Depth 8
    $out = if ($JsonOut) { $JsonOut } else { Join-Path (Split-Path $PSCommandPath) ("test-results-{0}.json" -f (Get-Date -Format "yyyyMMdd-HHmmss")) }
    $json | Set-Content -Path $out -Encoding UTF8
    Write-Host "summary written to $out"
    Write-Host ("GREEN {0}/{1}" -f $summary.green, $summary.tests)
    return $summary
}
function Write-TestResult($r, $name)
{
    $state = if ($r.error) { "ERROR: $($r.error)" } elseif ($r.failed -eq 0 -and $r.script_errors -eq 0 -and $r.done) { "PASS" } else { "FAIL" }
    Write-Host ("{0}: passed={1} failed={2} script_errors={3} {4}s {5}" -f $name, $r.passed, $r.failed, $r.script_errors, $r.total_s, $state)
    foreach ($f in $r.failures) { Write-Host ("  FAIL {0}: expected {1}, got {2}" -f $f.name, $f.expected, $f.actual) }
}

$all = New-Object System.Collections.ArrayList

if ($Parallel -gt 1 -and @($tests).Count -gt 1)
{
    # Child processes: one runner per slot, each child runs one test and writes its own JSON.
    $tmp = Join-Path $env:TEMP ("mwx-parallel-" + (Get-Date -Format "yyyyMMdd-HHmmss") + "-" + $PID)
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null

    $queue = New-Object System.Collections.Queue
    $i = 0
    foreach ($test in $tests) {
        $queue.Enqueue([pscustomobject]@{ index = $i; test = $test; port = $BasePort + $i; netPort = (Find-FreeNetPort ($BaseNetPort + $i)) })
        $i++
    }

    $workerArgs = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`""
    $workerArgs += " -GameDir `"$GameDir`""
    if ($Manifest) { $workerArgs += " -Manifest `"$Manifest`"" }
    if ($Exe) { $workerArgs += " -Exe `"$Exe`"" }

    $running = @()
    $results = @($null) * (@($tests).Count)
    $jobs = New-Object System.Collections.ArrayList

    function Start-Worker($item)
    {
        $outJson = Join-Path $tmp ("result-{0}-{1}.json" -f $item.index, $item.test.name)
        $outLog = Join-Path $tmp ("run-{0}-{1}.log" -f $item.index, $item.test.name)
        # dedupe -BasePort/-BaseNetPort: the child only needs the ports of its one test
        $a = $workerArgs + " -Name `"$($item.test.name)`" -BasePort $($item.port) -BaseNetPort $($item.netPort) -JsonOut `"$outJson`""
        $p = Start-Process -FilePath powershell.exe -ArgumentList $a -NoNewWindow -PassThru `
            -RedirectStandardOutput $outLog -RedirectStandardError ($outLog + ".err")
        Add-ToKillJob $p
        return [pscustomobject]@{ process = $p; item = $item; json = $outJson; log = $outLog; start = (Get-Date) }
    }

    while ($queue.Count -gt 0 -or $running.Count -gt 0)
    {
        while ($running.Count -lt $Parallel -and $queue.Count -gt 0)
        {
            # The engine's early startup cannot overlap another instance's early startup: a
            # second process started while the first is still initializing exits silently (no
            # output, no dump). Start the next worker only after the previous game answers the
            # debug RPC. The client itself also serializes init with a named mutex
            # (load_timing::acquire_startup_lock), so manual launches are safe too.
            if ($running.Count -gt 0)
            {
                $previous = $running[$running.Count - 1]
                $deadline = (Get-Date).AddSeconds(180)
                while ((Get-Date) -lt $deadline -and -not $previous.process.HasExited)
                {
                    $ready = Rpc $previous.item.port "status" @{} 1
                    if ($ready.result) { break }
                    # a child that never answers is the watchdog's business: do not block here
                    if (((Get-Date) - $previous.start).TotalSeconds -gt $ChildTimeoutSec) { break }
                    Start-Sleep -Milliseconds 500
                }
            }
            $running += Start-Worker $queue.Dequeue()
        }

        # Per-child watchdog: a child that never writes its result file and never exits used to
        # stall this parent forever (cranked, PATHS-1). Kill only that child's tree - the runner
        # and the game/server it started, by PID - mark it FAIL "hung" and keep the other slots.
        $hung = @($running | Where-Object { -not $_.process.HasExited -and ((Get-Date) - $_.start).TotalSeconds -gt $ChildTimeoutSec })
        foreach ($w in $hung)
        {
            $running = @($running | Where-Object { $_.process.Id -ne $w.process.Id })
            $gamePid = $null
            $pidFile = $w.json + ".pid"
            if (Test-Path $pidFile) { $gamePid = (Get-Content $pidFile -Raw).Trim() }
            $what = if ($gamePid) { "child $($w.process.Id) and its game process $gamePid" } else { "child $($w.process.Id)" }
            Write-Host ("  {0}: hung after {1}s, killing {2}" -f $w.item.test.name, $ChildTimeoutSec, $what)
            if ($gamePid) { Stop-Tree ([int]$gamePid) }
            Stop-Tree ([int]$w.process.Id)
            $r = [ordered]@{
                test = $w.item.test.name
                error = "hung: killed after $ChildTimeoutSec s ($what)"
                port = $w.item.port
                net_port = $w.item.netPort
                passed = 0
                failed = 0
                script_errors = 0
                done = $false
                failures = @()
                total_s = $ChildTimeoutSec
            }
            $results[$w.item.index] = $r
            Write-TestResult $r $w.item.test.name
        }

        $finished = @($running | Where-Object { $_.process.HasExited })
        if (-not $finished) {
            Start-Sleep -Milliseconds 500
            continue
        }

        foreach ($w in $finished) {
            $running = @($running | Where-Object { $_.process.Id -ne $w.process.Id })
            $r = $null
            if (Test-Path $w.json) {
                try { $r = (Get-Content $w.json -Raw | ConvertFrom-Json).results[0] } catch { $r = $null }
            }
            if (-not $r) {
                $tail = @()
                if (Test-Path $w.log) { $tail = Get-Content $w.log -Tail 20 }
                $r = [ordered]@{ test = $w.item.test.name; error = "child runner failed (exit $($w.process.ExitCode))"; port = $w.item.port; net_port = $w.item.netPort; console_tail = $tail }
            }
            $results[$w.item.index] = $r
            Write-TestResult $r $w.item.test.name
        }
    }

    foreach ($r in $results) { [void]$all.Add($r) }
}
else
{
    foreach ($test in $tests) {
        Write-Host ("=== {0} ({1} on {2}) ===" -f $test.name, $test.gametype, $test.map)
        $r = Run-Test $test
        [void]$all.Add($r)
        Write-TestResult $r $test.name
    }
}

# Which tests needed the startup-exit retry (silent exit before any console line).
$retried = @($all | Where-Object { $_.retried_after_silent_exit })
$retriedHang = @($all | Where-Object { $_.retried_after_startup_hang })
if ($retried.Count -gt 0) {
    Write-Host ("retried after a silent startup exit: {0}" -f (($retried | ForEach-Object { $_.test }) -join ", "))
} else {
    Write-Host "retried after a silent startup exit: none"
}
if ($retriedHang.Count -gt 0) {
    Write-Host ("retried after a startup hang: {0}" -f (($retriedHang | ForEach-Object { $_.test }) -join ", "))
}

$summary = Write-Summary $all
