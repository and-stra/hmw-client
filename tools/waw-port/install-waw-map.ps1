# Build one ported WaW map into the game and install it as a usermap (WAW-PILOT-1-18 item 4).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\waw-port\install-waw-map.ps1 -Map dome
#   ... -Map mp_waw_dome -KeepZoneCopy     (also keeps GAME\zone\<map>.ff)
#
# -Map takes the WaW map (`dome`, `mp_dome`) or the port (`mp_waw_dome`). The steps are the ones the
# READY describes: stage the build tree, copy the shipped csv and the scripts, build + verify with
# x64zt, install into hmw-usermaps, then remove the copy in GAME\zone (the game loads the usermap).
#
# It never runs for you: the caller runs it. Nothing here touches D: or the H1 install files.
param(
    [Parameter(Mandatory = $true)][string]$Map,
    [string]$Game = 'F:\games\Call of Duty Modern Warfare Remastered',
    [string]$Root = 'F:\hmw-workspace\work\waw',
    [string]$Zonetool = '',
    [switch]$KeepZoneCopy,
    [switch]$NoBuild
)

$ErrorActionPreference = 'Stop'

$short = $Map -replace '^mp_waw_', '' -replace '^mp_', ''
$port = "mp_waw_$short"
$src = Join-Path $Root "pipeline\$port"
$dump = Join-Path $src "dump\$port"
$csv = Join-Path $src "zone_source\$port.csv"
$arena = Join-Path $src "scripts\$port.arena"

function Step($text) { Write-Output ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $text) }

foreach ($required in @($dump, $csv, $arena)) {
    if (-not (Test-Path $required)) { throw "missing $required - run the pipeline for $port first" }
}
$zonetool = if ($Zonetool) { $Zonetool } else { Join-Path $Game 'x64zt.exe' }
if (-not $NoBuild -and -not (Test-Path $zonetool)) { throw "no zonetool at $zonetool" }
$freeGb = (Get-PSDrive F).Free / 1GB
if ($freeGb -lt 15) { throw ("only {0:N1} GB free on F:, stop (DISK-FULL-22DEC)" -f $freeGb) }

Step "1/6 build tree -> $Game\zonetool\$port"
$target = Join-Path $Game "zonetool\$port"
New-Item -ItemType Directory -Force -Path $target | Out-Null
robocopy $dump $target /E /NFL /NDL /NJH /NJS /NP /R:1 /W:1 | Out-Null
if ($LASTEXITCODE -ge 8) { throw "robocopy failed ($LASTEXITCODE)" }

Step "2/6 csv -> $Game\zone_source\$port.csv"
New-Item -ItemType Directory -Force -Path (Join-Path $Game 'zone_source') | Out-Null
Copy-Item $csv (Join-Path $Game "zone_source\$port.csv") -Force

Step "3/6 scripts -> $Game\mwx\maps\..."
# the zone carries the scripts as rawfiles too (the csv's rawfile rows), so a loose copy is only a
# convenience for editing a script without a rebuild; the paths are the game's
foreach ($folder in @('mp', 'createfx', 'createart')) {
    $from = Join-Path $src "scripts\$folder"
    if (-not (Test-Path $from)) { continue }
    $to = Join-Path $Game "mwx\maps\$folder"
    New-Item -ItemType Directory -Force -Path $to | Out-Null
    Copy-Item (Join-Path $from '*.gsc') $to -Force
}

if (-not $NoBuild) {
    Step "4/6 buildzone $port"
    Push-Location $Game
    try {
        & $zonetool -game h1 buildzone $port | Tee-Object -FilePath (Join-Path $src 'install-build.log') | Out-Null
        $built = Join-Path $Game "zone\$port.ff"
        if (-not (Test-Path $built) -or (Get-Item $built).Length -eq 0) { throw "buildzone wrote no $port.ff (see install-build.log)" }
        $red = (Select-String -Path (Join-Path $src 'install-build.log') -Pattern 'probably look messed up' | Measure-Object).Count
        if ($red -gt 0) { throw "$red image(s) not found in the build (see install-build.log)" }

        Step "5/6 verifyzone $port"
        & $zonetool -game h1 verifyzone $port | Tee-Object -FilePath (Join-Path $src 'install-verify.log') | Out-Null
        if (-not (Select-String -Path (Join-Path $src 'install-verify.log') -Pattern 'passed' -Quiet)) { throw "verifyzone failed (see install-verify.log)" }
    }
    finally {
        Pop-Location
    }
}

Step "6/6 install as a usermap"
$usermap = Join-Path $Game "hmw-usermaps\$port"
New-Item -ItemType Directory -Force -Path $usermap | Out-Null
Copy-Item (Join-Path $Game "zone\$port.ff") $usermap -Force
Copy-Item $arena $usermap -Force
if (-not $KeepZoneCopy) {
    Remove-Item (Join-Path $Game "zone\$port.ff") -Force -ErrorAction SilentlyContinue
    Step "    removed GAME\zone\$port.ff (the game loads hmw-usermaps\$port)"
}

Step "done: $port -> $usermap (run it with: mwx.exe +devmap $port)"
