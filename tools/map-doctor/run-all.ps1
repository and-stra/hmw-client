<#
run-all.ps1 - run the three static checks and print one summary. Read-only: no game, no build.

    # everything: every installed usermap + the tables + our scripts + the last matrix shots
    powershell -NoProfile -ExecutionPolicy Bypass -File tools\map-doctor\run-all.ps1 -All

    # one map, no screenshots
    ... -Map mp_carbon -Shots ''

    -Out     output folder (default F:\hmw-workspace\reports\map-doctor\<stamp>)
    -Zones   file with one loaded zone per line (default: derived from mwx-logs\load_times.log)
    -Fail    exit 1 when any check reports a finding (gate a build/test step)

Exit code: 0 clean, 1 findings (with -Fail), 2 a check crashed.
#>
[CmdletBinding()]
param(
    [string]$Map = '',        # comma separated; -File does not split arrays
    [switch]$All,
    [AllowEmptyString()][string]$Shots = 'F:\hmw-workspace\reports\CLEAN-MATRIX-2',
    [string]$Out,
    [string]$Zones,
    [switch]$Fail,
    [int]$Show = 10
)

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path

$python = 'F:\hmw-workspace\tools\python\python.exe'
if (-not (Test-Path $python)) {
    $command = Get-Command python -ErrorAction SilentlyContinue
    if (-not $command) { throw 'no python: expected F:\hmw-workspace\tools\python\python.exe' }
    $python = $command.Source
}

if (-not $Out) { $Out = Join-Path 'F:\hmw-workspace\reports\map-doctor' (Get-Date -Format 'yyyyMMdd-HHmmss') }
New-Item -ItemType Directory -Force -Path $Out | Out-Null

$common = @('--out', $Out)
if ($Zones) { $common += @('--zones', $Zones) }
$targets = @()
$maps = @($Map -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
if ($maps.Count -gt 0) { foreach ($m in $maps) { $targets += @('--map', $m) } }
else { $targets += '--all' }

$codes = @{}
$started = Get-Date

'== map-doctor: materials -> images/techsets, arena cards'
& $python (Join-Path $here 'map_doctor.py') @targets @common --show $Show
$codes['map_doctor'] = $LASTEXITCODE

''
'== name-lint: ents + tables + asset calls in our scripts'
& $python (Join-Path $here 'name_lint.py') @targets @common --tables --text --show $Show
$codes['name_lint'] = $LASTEXITCODE

$codes['shot_scan'] = -1
if ($Shots -and $Shots -ne 'none' -and (Test-Path $Shots)) {
    ''
    "== shot-scan: fallback colours in $Shots"
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'shot-scan.ps1') `
        -Dir $Shots -Out (Join-Path $Out 'shot-scan.tsv') | Select-Object -Last 12
    $codes['shot_scan'] = $LASTEXITCODE
}

''
'== summary ({0:N0}s) -> {1}' -f ((Get-Date) - $started).TotalSeconds, $Out
foreach ($key in $codes.Keys) {
    $state = if ($codes[$key] -eq 2) { 'CRASHED' } elseif ($codes[$key] -eq 1) { 'findings' } else { 'ok' }
    '  {0,-12} {1}' -f $key, $state
}
$crashed = @($codes.Values | Where-Object { $_ -eq 2 }).Count
$dirty = @($codes.Values | Where-Object { $_ -eq 1 }).Count
if ($crashed -gt 0) { exit 2 }
if ($Fail -and $dirty -gt 0) { exit 1 }
exit 0
