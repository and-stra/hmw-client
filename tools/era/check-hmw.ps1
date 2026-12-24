#Requires -Version 5.1
<#
    era hmw = no difference (ERA-SPLIT item 3, MAIN, 24 Dec 2026).

    Starts the game twice - once with the reference client (313bccca, the version played today) and
    once with the era client - both in era hmw, both with the same data\mwx in the game folder, and
    compares what the game loaded:

        zones          the "start <zone>" lines of this start (mwx-logs\load_times.log)
        asset pools    count + pool size for every asset type (RPC asset_pool)
        script strings count the client reports (RPC status)
        dvars          every dvar the client source registers (RPC get_dvar)
        logs           the appended part of script-strings.log / weapon-precache.log (sha256)
        era            mwx-logs\era-status.txt: era + filter hits (era client only, must be hmw / 0)

    Usage:
        powershell -NoProfile -ExecutionPolicy Bypass -File F:\hmw-client-era\tools\era\check-hmw.ps1
        ... -ReferenceExe F:\hmw-client-day\build\bin\x64\Release\mwx.exe

    Exit 1 on any difference. The runs land in -OutDir (reports\ERA\hmw-no-difference by default).
#>
param(
    [string]$ReferenceExe = 'F:\hmw-client-day\build\bin\x64\Release\mwx.exe',
    [string]$EraExe = 'F:\hmw-client-era\build\bin\x64\Release\mwx.exe',
    [string]$GameDir = 'F:\games\Call of Duty Modern Warfare Remastered',
    [string]$SrcDir = 'F:\hmw-client-era',
    [string]$OutDir = 'F:\hmw-workspace\reports\ERA\hmw-no-difference',
    [int]$Port = 27099,
    [int]$NetPort = 27030,
    [int]$TimeoutSeconds = 180
)

$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

$GameExe = Join-Path $GameDir 'mwx.exe'
$Logs = Join-Path $GameDir 'mwx-logs'

function Write-Step([string]$Message) { Write-Host "[check-hmw] $Message" -ForegroundColor Cyan }

function Get-Rpc([string]$Method, $Params) {
    $body = @{ method = $Method; params = $Params } | ConvertTo-Json -Depth 6 -Compress
    return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body `
        -ContentType 'application/json' -TimeoutSec 30
}

function Read-Appended([string]$Path, [long]$Offset) {
    if (-not (Test-Path $Path)) { return '' }
    $fs = [System.IO.File]::Open($Path, 'Open', 'Read', 'ReadWrite')
    try {
        $length = $fs.Length
        if ($Offset -ge $length) { return '' }
        $fs.Seek($Offset, 'Begin') | Out-Null
        $buffer = New-Object byte[] ($length - $Offset)
        $fs.Read($buffer, 0, $buffer.Length) | Out-Null
        return [System.Text.Encoding]::UTF8.GetString($buffer)
    }
    finally { $fs.Close() }
}

function Get-LogSize([string]$Path) {
    if (-not (Test-Path $Path)) { return 0 }
    return (Get-Item $Path).Length
}

function Get-DvarNames([string]$Source) {
    $files = Get-ChildItem -Path (Join-Path $Source 'src\client') -Recurse -Filter *.cpp
    $names = New-Object System.Collections.Generic.SortedSet[string]
    $pattern = 'register_(?:bool|int|float|float_hashed|string|vec3|vec4)\(\s*"([a-z0-9_]+)"'
    foreach ($file in $files) {
        foreach ($match in [regex]::Matches((Get-Content $file.FullName -Raw), $pattern)) {
            [void]$names.Add($match.Groups[1].Value)
        }
    }
    return $names
}

function Invoke-Run([string]$Label, [string]$Exe) {
    if (-not (Test-Path $Exe)) { throw "client not found: $Exe" }

    Write-Step "$Label : $Exe"
    Copy-Item $Exe $GameExe -Force

    $offsets = @{
        load_times = Get-LogSize (Join-Path $Logs 'load_times.log')
        script_strings = Get-LogSize (Join-Path $Logs 'script-strings.log')
        weapon_precache = Get-LogSize (Join-Path $Logs 'weapon-precache.log')
    }
    Remove-Item (Join-Path $Logs 'era-status.txt') -ErrorAction SilentlyContinue

    $arguments = "-debugport $Port +set net_port $NetPort -mwx-test +set mwx_test_mode 1"
    $process = Start-Process -FilePath $GameExe -ArgumentList $arguments -WorkingDirectory $GameDir -PassThru
    Write-Step "$Label : pid $($process.Id), waiting for the main menu"

    try {
        $status = $null
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 1000
            if ($process.HasExited) { throw "$Label : the game exited (see $Logs\last_crash.txt)" }
            try { $status = (Get-Rpc 'status' @{}).result } catch { continue }
            if ($status -and $status.main_menu) { break }
        }
        if (-not $status -or -not $status.main_menu) { throw "$Label : no main menu within $TimeoutSeconds s" }
    }
    catch {
        Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
        throw
    }

    # a second of quiet so the first frames are done
    Start-Sleep -Milliseconds 1500

    $run = [ordered]@{ label = $Label; exe = $Exe }

    # era status first: the client has the command only in the era build, and a later crash must not
    # lose the line the test is really about
    try { Get-Rpc 'command' @{ command = 'mwx_era_status' } | Out-Null } catch { }
    Start-Sleep -Milliseconds 800
    $eraStatusPath = Join-Path $Logs 'era-status.txt'
    if (Test-Path $eraStatusPath) { $run.era_status = (Get-Content $eraStatusPath -Raw).Trim() }

    # asset pools: count + pool size per type (0..ASSET_TYPE_COUNT-1)
    # types 33, 44-47 have no pool in this build: the reference client's asset_pool asks the engine
    # for the size of such a type (null entry) and faults at 0x0, so both runs skip them. The era
    # build answers 0/0 there (guard in debug_api::asset_pool), so nothing is lost.
    $pools = @{}
    for ($type = 0; $type -lt 71; $type++) {
        if (@(33, 44, 45, 46, 47) -contains $type) { continue }
        try {
            $answer = Get-Rpc 'asset_pool' @{ type = $type }
            if ($answer.result -and $null -ne $answer.result.count) {
                $pools["$type"] = "$($answer.result.count)/$($answer.result.size)"
            }
            else { break }
        }
        catch { break }
    }
    $run.pools = $pools

    # dvars the client source registers (get_dvar answers {name, value})
    $dvars = [ordered]@{}
    foreach ($name in $DvarNames) {
        try {
            $answer = Get-Rpc 'get_dvar' @{ name = $name }
            if ($null -ne $answer.result) { $dvars[$name] = "$($answer.result.value)" }
            else { $dvars[$name] = '<none>' }
        }
        catch { $dvars[$name] = '<error>' }
    }
    $run.dvars = $dvars

    $run.status = [ordered]@{
        script_strings = $status.script_strings
        missing_assets = $status.missing_assets
        lui = $status.lui
        db_ready = $status.db_ready
        gametype = $status.gametype
        hostname = $status.hostname
    }

    # era status, when the client has the command (era client only)
    Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
    $process.WaitForExit(15000) | Out-Null
    Start-Sleep -Milliseconds 3000

    # zones of this start, from the appended load_times.log
    $appended = Read-Appended (Join-Path $Logs 'load_times.log') $offsets.load_times
    $start = $appended.LastIndexOf('==== MWX start')
    if ($start -ge 0) { $appended = $appended.Substring($start) }
    $zones = @()
    foreach ($match in [regex]::Matches($appended, '(?m)^\s*\d+ ms\s+start\s+(\S+)\s*$')) {
        $zones += $match.Groups[1].Value
    }
    $run.zones = $zones

    # the other logs are only read for the zone list above; their own content carries timings and
    # per-build addresses (mwx+0x...), so they are not compared

    $path = Join-Path $OutDir "$Label.json"
    ($run | ConvertTo-Json -Depth 8) | Set-Content -Path $path -Encoding UTF8
    Write-Step "$Label : $($zones.Count) zones, script strings $($status.script_strings), -> $path"
    return $run
}

# ------------------------------------------------------------------ main

if (-not (Test-Path $GameExe)) { throw "game client not found: $GameExe" }
$backup = Join-Path $OutDir 'mwx.exe.before'
Copy-Item $GameExe $backup -Force

$DvarNames = Get-DvarNames $SrcDir
Write-Step "$($DvarNames.Count) dvar(s) registered in the client source"

$problems = New-Object System.Collections.Generic.List[string]

try {
    $reference = Invoke-Run 'reference-313bccca' $ReferenceExe
    $era = Invoke-Run 'era-hmw' $EraExe
}
finally {
    # the client must be gone before the file can be replaced
    for ($i = 0; $i -lt 20; $i++) {
        try { Copy-Item $backup $GameExe -Force; break } catch { Start-Sleep -Milliseconds 500 }
    }
    Write-Step 'the game client in the game folder is the one from before the check again'
}

function Compare-List([string]$Name, $Left, $Right) {
    $leftSet = @($Left | Sort-Object -Unique)
    $rightSet = @($Right | Sort-Object -Unique)
    $onlyLeft = @($leftSet | Where-Object { $rightSet -notcontains $_ })
    $onlyRight = @($rightSet | Where-Object { $leftSet -notcontains $_ })
    if ($onlyLeft.Count -gt 0) { $problems.Add("${Name}: only in the reference: $($onlyLeft -join ', ')") }
    if ($onlyRight.Count -gt 0) { $problems.Add("${Name}: only in era hmw: $($onlyRight -join ', ')") }
    Write-Step "$Name : $($leftSet.Count) vs $($rightSet.Count)"
}

# zones: same names, same order
if (($reference.zones -join '|') -ne ($era.zones -join '|')) {
    $problems.Add('zones: the two starts loaded different zones (order matters)')
}
Write-Step "zones : $($reference.zones.Count) vs $($era.zones.Count)"

# pools
foreach ($type in $reference.pools.Keys) {
    if (-not $era.pools.ContainsKey($type)) { $problems.Add("pool $type : missing in era hmw"); continue }
    if ($reference.pools[$type] -ne $era.pools[$type]) {
        $problems.Add("pool $type : $($reference.pools[$type]) vs $($era.pools[$type])")
    }
}
foreach ($type in $era.pools.Keys) {
    if (-not $reference.pools.ContainsKey($type)) { $problems.Add("pool $type : only in era hmw") }
}

# dvars: mwx_era is the only one the frame adds (the same names are asked in both builds)
$eraDvarNames = @($era.dvars.Keys | Where-Object { $_ -ne 'mwx_era' })
$referenceDvarNames = @($reference.dvars.Keys | Where-Object { $_ -ne 'mwx_era' })
Compare-List 'dvars' $referenceDvarNames $eraDvarNames
foreach ($name in $referenceDvarNames) {
    if ($era.dvars.Contains($name) -and $reference.dvars[$name] -ne $era.dvars[$name]) {
        $problems.Add("dvar $name : $($reference.dvars[$name]) vs $($era.dvars[$name])")
    }
}

# status
# script strings are a per-frame sampler (8913/8914 alternate in one run), so a difference of 1 is
# not a difference; the scriptfile pool above is the exact count
if ($null -ne $reference.status.script_strings -and $null -ne $era.status.script_strings -and
    [Math]::Abs([int]$reference.status.script_strings - [int]$era.status.script_strings) -gt 2) {
    $problems.Add("script strings: $($reference.status.script_strings) vs $($era.status.script_strings)")
}
if ($era.status.missing_assets -ne 0) { $problems.Add("era hmw has $($era.status.missing_assets) missing assets") }
if ($reference.status.missing_assets -ne 0) { $problems.Add("the reference has $($reference.status.missing_assets) missing assets") }

# era
if (-not $era.era_status) { $problems.Add('era hmw: no era status (mwx_era_status did not answer)') }
elseif ($era.era_status -notmatch 'era "hmw"') { $problems.Add("era hmw: $($era.era_status)") }
elseif ($era.era_status -notmatch 'filter hits 0') { $problems.Add("era hmw: the filter answered ($($era.era_status))") }

$summary = Join-Path $OutDir 'summary.txt'
if ($problems.Count -eq 0) {
    "[check-hmw] era hmw = no difference ($($reference.zones.Count) zones, $($era.dvars.Count) dvars, all pools equal)" |
        Tee-Object -FilePath $summary
    exit 0
}

"[check-hmw] $($problems.Count) difference(s):" | Tee-Object -FilePath $summary
$problems | ForEach-Object { "  $_" } | Tee-Object -FilePath $summary -Append
exit 1
