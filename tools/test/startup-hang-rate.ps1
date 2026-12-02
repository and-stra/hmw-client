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
    [string]$GameDir = $env:HMW_GAME_DIR
)

$ErrorActionPreference = 'Stop'

if (-not $ClientDir) { $ClientDir = $env:HMW_CLIENT_DIR }
if (-not $GameDir) { $GameDir = $env:HMW_GAME_DIR }
if (-not $GameDir) { $GameDir = 'F:\games\Call of Duty Modern Warfare Remastered' }

$exe = Join-Path $GameDir 'mwx.exe'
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

for ($i = 1; $i -le $Runs; $i++) {
    $port = 27400 + (($i - 1) % 20)
    $argList = @('-debugport', "$port", '+set', 'mwx_test_mode', '1',
        '+set', 'mwx_hang_dump', $(if ($Dump) { '1' } else { '0' }))
    foreach ($k in $Dvars.Keys) { $argList += @('+set', $k, "$($Dvars[$k])") }

    $out = Join-Path $env:TEMP "zone4-$Label-$i.out.log"
    $err = Join-Path $env:TEMP "zone4-$Label-$i.err.log"
    $start = Get-Date
    $process = Start-Process -FilePath $exe -ArgumentList $argList -WorkingDirectory $GameDir `
        -PassThru -RedirectStandardOutput $out -RedirectStandardError $err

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

    Write-Host ("{0} run {1}/{2}: {3} ({4}s){5}" -f $Label, $i, $Runs, $state, $seconds,
        $(if ($dumpFile) { " dump $($dumpFile.Name)" } else { "" }))

    if (-not $process.HasExited) {
        Rpc $port 'command' @{ command = 'quit' } | Out-Null
        if (-not $process.WaitForExit(10000)) { try { $process.Kill() } catch {} }
    }
    $process.WaitForExit(5000) | Out-Null

    $results += [pscustomobject]@{ run = $i; state = $state; seconds = $seconds
        dump = if ($dumpFile) { $dumpFile.Name } else { $null } }

    Start-Sleep -Seconds 4
}

if ($restoreZones) {
    if (Test-Path "$zoneList.bak") { Move-Item "$zoneList.bak" $zoneList -Force }
}

$results | Group-Object state | ForEach-Object {
    Write-Host ("{0}: {1}/{2}" -f $_.Name, $_.Count, $Runs)
}
$results | ConvertTo-Json -Depth 5 | Set-Content -Encoding utf8 (Join-Path $env:TEMP "zone4-$Label.json")
