# start-rate - cold-start reliability of one client build (QUEUE-18 step 6).
#
# Starts the client N times, waits for the main menu, quits it, and counts:
#   clean  - reached the main menu
#   crash  - exited (or hung past the timeout) with a STAB-16 / "execute fault at 0x0" line for that
#            start (the line's thread id matches the "==== MWX start (client pid N thread T) ===="
#            header, so a parallel start's crash is not attributed to this run)
#   silent - exited before the main menu and wrote no load_times line at all (the engine's silent exit)
#   hang   - no main menu within -TimeoutSec and still running (killed)
#
# The official client has no debug RPC: it is started with -NoRpc, which waits for a main window
# instead and quits it with Stop-Process.
#
#   start-rate.ps1 -Exe mwx.exe -Runs 40                       # arm A
#   start-rate.ps1 -Exe mwx.exe -Runs 40 -Parallel 4           # arm B
#   start-rate.ps1 -Exe mwx.exe -Args "-no-fault-recovery" -Runs 40   # arm C
#   start-rate.ps1 -Exe hmw-mod.exe -Runs 40 -NoRpc            # arm D
param(
    [string]$Exe = "mwx.exe",
    [string]$ExtraArgs = "",
    [int]$Runs = 40,
    [int]$Parallel = 1,
    [int]$PortBase = 27300,
    [int]$TimeoutSec = 120,
    [switch]$NoRpc,
    [switch]$LogMenu,
    [string]$Label = "",
    [string]$GameDir = $env:HMW_GAME_DIR
)

$ErrorActionPreference = "Stop"
if (-not $GameDir) { $GameDir = "F:\games\Call of Duty Modern Warfare Remastered" }
$exePath = Join-Path $GameDir $Exe
if (-not (Test-Path $exePath)) { throw "missing $exePath" }
$loadLog = Join-Path $GameDir "mwx-logs\load_times.log"
if (-not $Label) { $Label = ($Exe -replace '\.exe$', '') + $(if ($ExtraArgs) { "-" + ($ExtraArgs -replace '[^a-z0-9]+', '') } else { "" }) }

# QUEUE-19 N32: refuse a batch when the commit limit is nearly used up (each client/server commits
# ~12 GB); free commit < 15 GB prints the top holders and stops.
$osInfo = Get-CimInstance Win32_OperatingSystem
$freeCommitGb = [math]::Round($osInfo.FreeVirtualMemory / 1MB, 1)
if ($freeCommitGb -lt 15)
{
    Write-Host ("refusing to start: free commit {0} GB (floor 15 GB); top commit holders:" -f $freeCommitGb)
    Get-Process | Sort-Object -Property PrivateMemorySize64 -Descending | Select-Object -First 5 Id, ProcessName, @{n = 'GB'; e = { [math]::Round($_.PrivateMemorySize64 / 1GB, 1) } } | Format-Table -AutoSize | Out-String | Write-Host
    throw "free commit below 15 GB"
}

function Rpc([int]$port, [string]$method, $params = @{}, [int]$timeout = 3) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 10 -Compress
    try {
        $answer = Invoke-RestMethod -Uri "http://127.0.0.1:$port/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout
        return $answer
    } catch {
        return $null
    }
}

function Get-LogLines {
    if (Test-Path $loadLog) { return (Get-Content $loadLog | Measure-Object -Line).Lines }
    return 0
}

$results = New-Object System.Collections.ArrayList
$next = 0
while ($next -lt $Runs) {
    $batch = @()
    for ($i = 0; $i -lt $Parallel -and $next -lt $Runs; $i++) {
        $slot = $i
        $batch += Start-Job -ScriptBlock {
            param($exePath, $ExtraArgs, $GameDir, $loadLog, $NoRpc, $TimeoutSec, $slot, $PortBase)
            # the job re-runs the same helpers (Start-Job has no shared scope)
            function Rpc([int]$port, [string]$method, $params = @{}, [int]$timeout = 3) {
                $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 10 -Compress
                try {
                    $answer = Invoke-RestMethod -Uri "http://127.0.0.1:$port/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout
                    return $answer
                } catch { return $null }
            }
            function Get-LogLines { if (Test-Path $loadLog) { return (Get-Content $loadLog | Measure-Object -Line).Lines } return 0 }
            $port = $PortBase + $slot
            $before = Get-LogLines
            $argList = @('-mwx-test', '-debugport', "$port") + ($ExtraArgs -split '\s+' | Where-Object { $_ })
            $start = Get-Date
            $p = Start-Process -FilePath $exePath -ArgumentList $argList -WorkingDirectory $GameDir -PassThru
            $state = "hang"
            $restarted = $false
            $crashAt = $null
            $mineThread = $null
            $lastCheck = $start
            while (((Get-Date) - $start).TotalSeconds -lt $TimeoutSec) {
                if ($p.HasExited) {
                    # QUEUE-19 n20: read the code only after the process object is final (1 of 3
                    # forced-restart runs was counted as "exit" when the code was read too early).
                    $null = $p.WaitForExit(2000)
                    # QUEUE-19 12f: N20 self-restart (0xA20) - follow the child (same debug port).
                    if ($p.ExitCode -eq 0xA20) {
                        $restarted = $true
                        $child = $null
                        for ($k = 0; $k -lt 20 -and -not $child; $k++) {
                            Start-Sleep -Milliseconds 500
                            $c = Get-CimInstance Win32_Process -Filter "name='mwx.exe'" -ErrorAction SilentlyContinue |
                                Where-Object { $_.CommandLine -match ("-debugport " + $port + "(\s|$)") } | Select-Object -First 1
                            if ($c) { $child = Get-Process -Id $c.ProcessId -ErrorAction SilentlyContinue }
                        }
                        if ($child) { $p = $child; $state = "clean"; continue }
                        $state = "crash"; break
                    }
                    $state = "exit"; break
                }
                if ($NoRpc) {
                    $p.Refresh()
                    if ($p.MainWindowHandle -ne 0) { $state = "clean"; break }
                } elseif ($LogMenu) {
                    # QUEUE-19 12d arm F: no debug-server request during startup - read the menu mark
                    # from mwx-logs\load_times.log, attributed by the "==== MWX start (pid N" header
                    # that precedes it (4 clients interleave their blocks).
                    $tail = @(Get-Content $loadLog -Tail 400 -ErrorAction SilentlyContinue)
                    $owner = 0
                    $menu = $false
                    foreach ($line in $tail) {
                        if ($line -match "==== MWX start \(.*pid (\d+) ") { $owner = [int]$Matches[1] }
                        if ($owner -eq $p.Id -and $line -match "main menu \(virtual lobby loaded\)") { $menu = $true; break }
                    }
                    if ($menu) { $state = "clean"; break }
                } else {
                    $s = Rpc $port "status" @{} 2
                    if ($s -and $s.result -and $s.result.main_menu) { $state = "clean"; break }
                }
                # QUEUE-19 12/S9: a crashed child can keep the startup mutex and deadlock the next
                # starts. Watch for THIS process's own STAB line (its start header carries the thread
                # id) and kill it 30 s after that line, never 30 s after the start.
                if (((Get-Date) - $lastCheck).TotalSeconds -ge 2) {
                    $lastCheck = Get-Date
                    $tail = @(Get-Content $loadLog -Tail 300 -ErrorAction SilentlyContinue)
                    if (-not $mineThread) {
                        $mineHeader = @($tail | Where-Object { $_ -match "==== MWX start \(.*pid $($p.Id) thread (\d+)" } | Select-Object -Last 1)
                        if ($mineHeader -and $mineHeader -match 'thread (\d+)') { $mineThread = $Matches[1] }
                    }
                    if ($mineThread -and -not $crashAt -and
                        @($tail | Where-Object { $_ -match "on thread $mineThread\b" -and $_ -match 'STAB-|execute fault' }).Count -gt 0) {
                        $crashAt = Get-Date
                    }
                }
                if ($crashAt -and ((Get-Date) - $crashAt).TotalSeconds -ge 30) {
                    try { $p.Kill() } catch {}
                    $state = "crash"
                    break
                }
                Start-Sleep -Milliseconds 700
            }
            $after = Get-LogLines
            $new = @()
            if ($after -gt $before) { $new = @(Get-Content $loadLog | Select-Object -Skip $before) }
            # QUEUE-19 12: attribute the STAB lines to this process. The start header carries
            # "pid <n> thread <t>" (load_timing.cpp); a STAB-16/STAB-0 line names its thread, so a
            # parallel start's crash no longer lands in this run (the old clean+stab column).
            $thread = $null
            $header = @($new | Where-Object { $_ -match "==== MWX start \(.*pid $($p.Id) thread (\d+)" } | Select-Object -Last 1)
            if ($header -and $header -match 'thread (\d+)') { $thread = $Matches[1] }
            $mine = $new
            if ($thread) { $mine = @($new | Where-Object { $_ -match "on thread $thread\b" -or $_ -notmatch 'STAB-|execute fault' }) }
            $stab = @($mine | Where-Object { $_ -match 'STAB-16' }).Count
            $fault = @($mine | Where-Object { $_ -match 'execute fault at 0x0' }).Count
            $lines = $after - $before
            if ($state -eq "clean") {
                if (-not $NoRpc) {
                    Rpc $port "command" @{ command = "quit" } 3 | Out-Null
                    if (-not $p.WaitForExit(20000)) { try { $p.Kill() } catch {} }
                } else {
                    Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
                    Start-Sleep -Milliseconds 800
                }
                if ($stab -gt 0 -or $fault -gt 0) { $state = "crash" }
            } else {
                if ($stab -gt 0 -or $fault -gt 0) { $state = "crash" }
                elseif ($lines -eq 0) { $state = "silent" }
                if (-not $p.HasExited) { Start-Sleep -Seconds 2; try { $p.Kill() } catch {} }
            }
            # QUEUE-19 12f: a 0xA20 restart that reached the menu counts as "restarted", not clean.
            if ($restarted -and $state -eq "clean") { $state = "restarted" }
            [pscustomobject]@{ run = 0; slot = $slot; state = $state; seconds = [math]::Round(((Get-Date) - $start).TotalSeconds, 1); lines = $lines; stab16 = $stab; fault0 = $fault; thread = $thread; pid = $p.Id; exit_code = $(if ($p.HasExited) { $p.ExitCode } else { $null }) }
        } -ArgumentList $exePath, $ExtraArgs, $GameDir, $loadLog, $NoRpc.IsPresent, $TimeoutSec, $slot, $PortBase
        $next++
    }
    foreach ($j in $batch) {
        $r = Receive-Job -Job $j -Wait -AutoRemoveJob
        $r.run = $results.Count + 1
        [void]$results.Add($r)
        "{0,3}  {1,-10} {2,6}s  lines={3}" -f $r.run, $r.state, $r.seconds, $r.lines
    }
}

$summary = [ordered]@{
    label    = $Label
    exe      = $Exe
    args     = $ExtraArgs
    runs     = $results.Count
    clean    = @($results | Where-Object { $_.state -eq "clean" }).Count
    crash    = @($results | Where-Object { $_.state -eq "crash" }).Count
    silent   = @($results | Where-Object { $_.state -eq "silent" }).Count
    hang     = @($results | Where-Object { $_.state -eq "hang" }).Count
    exit     = @($results | Where-Object { $_.state -eq "exit" }).Count
    restarted = @($results | Where-Object { $_.state -eq "restarted" }).Count
    avg_s    = [math]::Round((($results | Measure-Object seconds -Average).Average), 1)
    results  = @($results)
}
$out = Join-Path $PSScriptRoot ("start-rate-{0}-{1}.json" -f $Label, (Get-Date -Format "yyyyMMdd-HHmmss"))
$summary | ConvertTo-Json -Depth 6 | Set-Content $out -Encoding UTF8
"SUMMARY {0}: runs={1} clean={2} crash={3} silent={4} hang={5} exit={6} restarted={7} avg={8}s" -f $Label, $summary.runs, $summary.clean, $summary.crash, $summary.silent, $summary.hang, $summary.exit, $summary.restarted, $summary.avg_s
"json: $out"

