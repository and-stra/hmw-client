# Dump one MW3 map for H1 with the 32-bit zonetool DLL running under cdb (CLEAN-STATE M7, 15 Dec 2026).
#
#   powershell -File tools\mw3-port\mw3-dump-cdb.ps1 -Map mp_park
#
# Why cdb: the DLL (Debug build, no source here) crashes converting the weapon `turret_minigun_mp`
# (mp_park, mp_restrepo_ss): a NULL string field reaches strlen inside the helper that builds a
# std::string (call at zonetool+0x18355, `push edx` of the char*). Everything after the weapon in
# zone order was never dumped, so the CSV stopped at row 1 919. A cdb breakpoint at that push swaps a
# NULL pointer for "" (zonetool+3, the zero byte in the MZ header) - the meaning of a missing field -
# and the dump completes (mp_park: 2 735 files, 385 MB, 9 301 CSV rows, 1 NULL fixed).
# The DLL on disk is not modified. A second-chance access violation still writes a full dump.
#
# Notes that cost runs: cdb runs the -cf commands at the FIRST stop, so do not pass -g (the first
# stop would be the crash); do not `sxi wos` (32-bit breakpoints arrive as WOW64 breakpoints);
# the tool ignores stdin - commands go to its console through zt-input.py.
param(
    [Parameter(Mandatory = $true)][string]$Map,
    [string]$RunRoot = 'F:\games\mw3-run',
    [string]$Cdb = "$env:LOCALAPPDATA\Microsoft\WindowsApps\cdbX64.exe",
    [string]$Python = 'F:\hmw-workspace\tools\python\python.exe',
    [string]$Work = 'F:\hmw-workspace\work\mw3-port',
    [int]$ReadySeconds = 125,
    [int]$StableSeconds = 150,
    [int]$MaxMinutes = 40
)
$ErrorActionPreference = 'Stop'
if ($RunRoot -match '^[Dd]:') { throw "the MW3 run root must stay on F: (got $RunRoot)" }
$exe = Join-Path $RunRoot 'zonetool_iw5.exe'
if (-not (Test-Path $exe)) { throw "missing: $exe" }
if (-not (Test-Path $Cdb)) { throw "missing cdb: $Cdb (WinDbg)" }
$dump = Join-Path $RunRoot "dump\$Map"
if (Test-Path $dump) { throw "$dump exists - move it aside first (a dump does not resume)" }

$dir = Join-Path $Work "$Map-dumpcdb"
New-Item -ItemType Directory -Force $dir | Out-Null
$fwd = $dir -replace '\\', '/'
$onCrash = Join-Path $dir 'oncrash.txt'
@('.echo SECOND-CHANCE', '.effmach x86', 'r', 'kv 40', 'u @eip L6', 'lm m zonetool',
  ".dump /ma /o $fwd/crash.dmp", '.logclose', 'q') | Set-Content -Encoding ASCII $onCrash
$cmds = Join-Path $dir 'cdb-cmds.txt'
@(".logopen $fwd/cdb.log", 'sxi ld',
  'bu zonetool+0x18355 ".if (@edx == 0) { r edx = zonetool+3; .echo NULLSTR-FIXED; kv 3 }; gc"',
  "sxd -c2 `"`$`$<$fwd/oncrash.txt`" av", 'g', 'bl', 'g') | Set-Content -Encoding ASCII $cmds
$out = Join-Path $dir 'cdb-out.txt'

$cdbProc = Start-Process -FilePath $Cdb -ArgumentList @('-2', '-cf', "`"$cmds`"", "`"$exe`"") `
    -WorkingDirectory $RunRoot -PassThru -RedirectStandardOutput $out -RedirectStandardError (Join-Path $dir 'cdb-err.txt')
"cdb pid=$($cdbProc.Id); waiting ${ReadySeconds}s for the tool"
Start-Sleep -Seconds $ReadySeconds
$zt = Get-Process zonetool_iw5 -ErrorAction SilentlyContinue | Where-Object { $_.StartTime -ge $cdbProc.StartTime } | Select-Object -First 1
if (-not $zt) { throw 'zonetool_iw5 did not start under cdb' }
& $Python -I (Join-Path $PSScriptRoot 'zt-input.py') $zt.Id "dumpzone $Map H1" 0 (Join-Path $dir 'send.txt') | Out-Null
"sent: dumpzone $Map H1 (pid $($zt.Id))"

$deadline = (Get-Date).AddMinutes($MaxMinutes); $last = -1; $since = Get-Date; $crashed = $false
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 10
    if (Select-String -Path $out -Pattern '^SECOND-CHANCE' -Quiet) { $crashed = $true; break }
    if ($zt.HasExited) { break }
    $n = @(Get-ChildItem $dump -Recurse -File -ErrorAction SilentlyContinue).Count
    if ($n -ne $last) { $last = $n; $since = Get-Date; '{0:HH:mm:ss} files {1}' -f (Get-Date), $n }
    elseif (((Get-Date) - $since).TotalSeconds -ge $StableSeconds) { "stable ${StableSeconds}s"; break }
}
Start-Sleep -Seconds 5
foreach ($p in @($zt, $cdbProc)) { if ($p -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force } }
$fixed = @(Select-String -Path $out -Pattern '^NULLSTR-FIXED').Count
$rows = if (Test-Path "$dump\$Map.csv") { @(Get-Content "$dump\$Map.csv").Count } else { 0 }
"result: crashed=$crashed nullFixed=$fixed files=$last csvRows=$rows log=$dir"
if ($crashed) { exit 1 }
