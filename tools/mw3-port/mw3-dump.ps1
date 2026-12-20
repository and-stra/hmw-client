# Dump a Modern Warfare 3 (IW5) map for H1 with Joelrau's zonetool DLL.
# The DLL runs inside the game process (iw5mp.exe) and converts the assets while it dumps them;
# x64zt.exe then builds the H1 zone (mw3-build.ps1). See docs/subsystems/ports/mw3-maps.md section 1-3.
#
# Needs in the MW3 run root: iw5mp.exe, zonetool_iw5.exe (ZoneTool/zonetool-binaries), zonetool.dll
# (Joelrau/zonetool, tag latest, branch x64). The run root is F:\games\mw3-run (paths.json
# games.mw3Game): the root files are copies and zone/main/dlc/miles/Redist are junctions to the
# read-only source install (paths.json games.mw3Source). Nothing is ever written on the source.
param(
    [string]$Map = 'mp_hillside_ss',
    [string]$Game = '',
    [string]$Target = 'H1',
    [int]$ReadySeconds = 75,
    [int]$MaxMinutes = 120,
    [int]$StableSeconds = 150,
    [ValidateSet('BelowNormal', 'Normal', 'AboveNormal', 'High')][string]$Priority = 'BelowNormal'
)
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$pathsFile = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\paths.json'
if (-not $Game -and (Test-Path $pathsFile)) {
    $paths = Get-Content $pathsFile -Raw | ConvertFrom-Json
    if ($paths.games.mw3Game) { $Game = $paths.games.mw3Game }
}
if (-not $Game) { throw 'no MW3 run root (paths.json games.mw3Game or -Game)' }
if ($Game -match '^[Dd]:') {
    throw "the MW3 run root must stay on F: (got $Game); the source install is read-only"
}
$Game = (Resolve-Path $Game).Path
if ($Game -match '^[Dd]:') {
    throw "the MW3 run root resolves to $Game; the source install is read-only"
}

$launcher = Join-Path $Game 'zonetool_iw5.exe'
$dll = Join-Path $Game 'zonetool.dll'
$exe = Join-Path $Game 'iw5mp.exe'
foreach ($file in @($launcher, $dll, $exe)) {
    if (-not (Test-Path $file)) { throw "missing: $file (see docs/subsystems/ports/mw3-maps.md section 1)" }
}

$dump = Join-Path $Game "dump\$Map"
$log = Join-Path $Game "dump\mw3-dump-$Map.log"
New-Item -ItemType Directory -Force (Join-Path $Game 'dump') | Out-Null
if (Test-Path $dump) { "note: $dump exists, the dump continues into it" }

$psi = New-Object System.Diagnostics.ProcessStartInfo
$psi.FileName = $launcher
# no arguments: the patched 32-bit server exits cleanly on -unbuffered-io or any unknown switch
$psi.Arguments = ''
$psi.WorkingDirectory = $Game
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.CreateNoWindow = $true
$p = New-Object System.Diagnostics.Process
$p.StartInfo = $psi
[void]$p.Start()
try { $p.PriorityClass = $Priority } catch { "could not set priority $Priority : $($_.Exception.Message)" }
"pid=$($p.Id) priority=$Priority waiting ${ReadySeconds}s for initialization"
$outTask = $p.StandardOutput.ReadToEndAsync()
$errTask = $p.StandardError.ReadToEndAsync()
Start-Sleep -Seconds $ReadySeconds
if ($p.HasExited) {
    "exited early, code=$($p.ExitCode)"
    $o = $outTask.GetAwaiter().GetResult(); if ($o) { $o | Set-Content $log }
    Get-Content $log -ErrorAction SilentlyContinue | Select-Object -Last 15
    exit 1
}

$command = "dumpzone $Map $Target"
$p.StandardInput.WriteLine($command)
$p.StandardInput.Flush()
"sent: $command"

$deadline = (Get-Date).AddMinutes($MaxMinutes)
$lastSize = -1
$stableSince = Get-Date
$done = $false
$resent = 0
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 10
    if ($p.HasExited) { "exited, code=$($p.ExitCode)"; break }
    $size = -1
    if (Test-Path $dump) {
        $size = (Get-ChildItem $dump -Recurse -File -ErrorAction SilentlyContinue |
                 Measure-Object -Property Length -Sum).Sum
    }
    if ($size -ne $lastSize) {
        $lastSize = $size
        $stableSince = Get-Date
        "{0:HH:mm:ss} dump size {1:N0}" -f (Get-Date), $size
    }
    elseif ($size -le 0 -and $resent -lt 3) {
        # the console reads and drops lines that arrive before it is ready: repeat until files appear
        $resent++
        $p.StandardInput.WriteLine($command)
        $p.StandardInput.Flush()
        "no files yet, resent ($resent): $command"
    }
    elseif ($size -gt 0 -and ((Get-Date) - $stableSince).TotalSeconds -ge $StableSeconds) {
        "dump stable for ${StableSeconds}s"; $done = $true; break
    }
}
if (-not $p.HasExited) { $p.Kill(); Start-Sleep -Seconds 2 }

try { $out = $outTask.GetAwaiter().GetResult() } catch { $out = '' }
try { $err = $errTask.GetAwaiter().GetResult() } catch { $err = '' }
if ($out) { $out | Set-Content $log }
if ($err) { $err | Add-Content $log }
"done=$done log=$log"
Get-Content $log -ErrorAction SilentlyContinue | Select-Object -Last 25
