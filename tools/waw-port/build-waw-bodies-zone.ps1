# Build the zone part `mwx_factions_waw_bodies` offline, into a scratch root (never GAME).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\waw-port\build-waw-bodies-zone.ps1
#
# Steps: stage the part (models/surfaces/materials/images) -> copy the techsets the H1 dumps wrote
# for the materials -> drop the stale state bits of the 11 remapped materials -> buildzone +
# verifyzone with x64zt into <Scratch>. The game folder is only read (the x64zt binary and its
# zonetool_paths are not needed: the techsets travel with the dumps).
param(
    [string]$Root = 'F:\hmw-workspace\work\stage\mwx_factions_waw_bodies',
    [string]$Scratch = 'F:\hmw-workspace\work\waw-armies\soldierzone',
    [string]$Zone = 'mwx_factions_waw_bodies',
    [string]$Zonetool = 'F:\games\Call of Duty Modern Warfare Remastered\x64zt.exe',
    [string]$Python = 'F:\hmw-workspace\tools\python\python.exe'
)
$ErrorActionPreference = 'Stop'
$dumps = @('F:\hmw-workspace\work\dump\waw_soldier2', 'F:\hmw-workspace\work\dump\waw_soldier3')

function Step($text) { Write-Output ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $text) }

$freeGb = (Get-PSDrive F).Free / 1GB
if ($freeGb -lt 6) { throw ("only {0:N1} GB free on F:, stop" -f $freeGb) }
foreach ($tool in @($Zonetool, $Python, (Join-Path $Root "$Zone.csv"))) {
    if (-not (Test-Path $tool)) { throw "missing $tool" }
}

Step "1/5 build tree -> $Scratch\zonetool\$Zone"
$tree = Join-Path $Scratch "zonetool\$Zone"
if (Test-Path $tree) { Remove-Item $tree -Recurse -Force }
New-Item -ItemType Directory -Force -Path (Join-Path $Scratch 'zone'), (Join-Path $Scratch 'zone_source') | Out-Null
Copy-Item $Root $tree -Recurse -Force

Step "2/5 techsets from the two dumps"
foreach ($dump in $dumps) {
    foreach ($sub in @('techsets', 'dumped_techsets')) {
        $from = Join-Path $dump $sub
        if (-not (Test-Path $from)) { continue }
        robocopy $from (Join-Path $tree $sub) /E /NFL /NDL /NJH /NJS /NP /R:1 /W:1 | Out-Null
        if ($LASTEXITCODE -ge 8) { throw "robocopy failed ($LASTEXITCODE) for $from" }
    }
}

Step "3/5 drop the stale state bits of the remapped materials"
& $Python (Join-Path $PSScriptRoot 'fix-waw-statebits.py') --tree $tree --write | Out-Null

Step "4/5 csv -> $Scratch\zone_source\$Zone.csv"
Copy-Item (Join-Path $Root "$Zone.csv") (Join-Path $Scratch "zone_source\$Zone.csv") -Force

Step "5/5 buildzone + verifyzone"
Push-Location $Scratch
try {
    & $Zonetool -game h1 -path $Scratch buildzone $Zone *> (Join-Path $Scratch 'build.log')
    if ($LASTEXITCODE -ne 0) { throw "buildzone failed, see $Scratch\build.log" }
    $ff = Join-Path $Scratch "zone\$Zone.ff"
    if (-not (Test-Path $ff)) { throw "no $ff" }
    $red = (Select-String -Path (Join-Path $Scratch 'build.log') -Pattern 'probably look messed up' | Measure-Object).Count
    if ($red -gt 0) { throw "$red image(s) not found in the build" }
    & $Zonetool -game h1 -path $Scratch verifyzone $Zone *> (Join-Path $Scratch 'verify.log')
    if (-not (Select-String -Path (Join-Path $Scratch 'verify.log') -Pattern 'passed' -Quiet)) {
        throw "verifyzone failed, see $Scratch\verify.log"
    }
}
finally { Pop-Location }

Step ("done: {0} -> {1:N1} MB, verifyzone passed" -f $Zone, ((Get-Item (Join-Path $Scratch "zone\$Zone.ff")).Length / 1MB))
