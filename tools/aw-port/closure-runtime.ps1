#Requires -Version 5.1
<#
    closure-runtime.ps1 - ship the assets the game asked for at runtime but the map zone lacks.

        powershell -File tools\aw-port\closure-runtime.ps1 -Map mp_greenband
        powershell -File tools\aw-port\closure-runtime.ps1 -Map mp_greenband -DryRun

    check-map's closure check covers what the AW zone and its dump carry. A few names the map's
    scripts/fx use live only in AW's shared zones (common_mp): the game requests them at runtime and
    mwx-logs\missing-assets.log records the default-asset fallback. This tool takes those rows (minus
    tools\aw-port\closure-exclusions.txt), dumps each from the AW shared zone into the map's build
    source (GAME\zonetool\<map>) and appends the CSV rows, so the next port-map -SkipDump build
    ships them. Run it after a test run, then rebuild and run again until the log is empty.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Map,
    [string]$GameDir = '',
    [string]$AwDir = '',
    [string]$Log = '',
    [string]$Zone = 'common_mp',
    [switch]$DryRun
)

$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$pathsFile = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\paths.json'
if (Test-Path $pathsFile) {
    $paths = Get-Content $pathsFile -Raw | ConvertFrom-Json
    if (-not $GameDir -and $paths.games.mwr_hmw) { $GameDir = $paths.games.mwr_hmw }
    if (-not $AwDir -and $paths.games.aw) { $AwDir = $paths.games.aw }
}
if (-not $GameDir) { throw 'no game dir (paths.json games.mwr_hmw or -GameDir)' }
if (-not $AwDir) { throw 'no AW dir (paths.json games.aw or -AwDir)' }
if (-not $Log) { $Log = Join-Path $GameDir 'mwx-logs\missing-assets.log' }
$tempRoot = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\tmp'
$source = Join-Path $GameDir "zonetool\$Map"
$csv = Join-Path $GameDir "zone_source\$Map.csv"
$tool = Join-Path $AwDir 'zonetool.exe'
if (-not (Test-Path $source)) { throw "no build source at $source (run port-map first)" }
if (-not (Test-Path $tool)) { throw "no $tool" }

# the exclusion list (same file the closure check uses): type,name[,reason], name may end with *
$exact = @{}
$patterns = New-Object System.Collections.Generic.List[string]
$exclusionFile = Join-Path $PSScriptRoot 'closure-exclusions.txt'
if (Test-Path $exclusionFile) {
    foreach ($line in [IO.File]::ReadLines($exclusionFile)) {
        $t = $line.Trim()
        if (-not $t -or $t.StartsWith('#')) { continue }
        $parts = $t -split ',', 3
        if ($parts.Count -lt 2) { continue }
        $key = "$($parts[0].Trim()),$($parts[1].Trim())"
        if ($parts[1].Trim().EndsWith('*')) { $patterns.Add($key) } else { $exact[$key] = $true }
    }
}

# where the build looks for each type inside the source
$dirs = @{ xmodel = 'xmodel'; fx = 'effects'; material = 'materials'; image = 'images'; sound = 'sounds'; rawfile = 'maps' }

$rows = @()
if (Test-Path $Log) {
    foreach ($line in [IO.File]::ReadLines($Log)) {
        $t = $line.Trim()
        if ($t -match '^(xmodel|fx|material|image|sound|rawfile),') { $rows += $t }
    }
}
$rows = @($rows | Sort-Object -Unique)
if (-not $rows.Count) { Write-Output "nothing to do: $Log is empty"; exit 0 }

$work = Join-Path $tempRoot "aw-closure\runtime-$Map"
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force -Path $work | Out-Null
$logFile = Join-Path $work 'dump.log'
$have = @(Get-Content $csv)
$done = 0; $skipped = 0; $failed = @()
foreach ($row in $rows) {
    if ($exact.ContainsKey($row) -or @($patterns | Where-Object { $row -like $_ }).Count) { Write-Output "excluded: $row"; $skipped++; continue }
    $parts = $row -split ',', 2
    $type = $parts[0]; $name = $parts[1]
    # the file is already in the build source but the CSV may not name it (the dump carries more than
    # the CSV): append the row so the rebuild ships it, do not skip it silently (mp_solar 12 Dec:
    # vfx/explosion/spark_death was in the source, the CSV lacked it, the build dropped it)
    $probe = Join-Path $source $dirs[$type]
    $hit = @(Get-ChildItem $probe -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.BaseName -eq ($name -split '/')[-1] })
    if ($hit.Count) {
        if ($have -notcontains $row) { Add-Content $csv $row; $have += $row; Write-Output "already in the source, CSV row added: $row" }
        else { Write-Output "already in the source and the CSV: $row (the build dropped it)" }
        $skipped++
        continue
    }
    if ($DryRun) { Write-Output "would dump: $row from $Zone"; continue }
    $p = Start-Process -FilePath $tool -ArgumentList "-game s1 dumpasset $type $name $Zone --target h1" -WorkingDirectory $work -PassThru `
        -RedirectStandardOutput $logFile -RedirectStandardError "$logFile.err"
    $null = $p.Handle
    if (-not $p.WaitForExit(600000)) { try { $p.Kill() } catch {} }
    $dumped = @(Get-ChildItem (Join-Path $work 'dump\assets') -Recurse -File -ErrorAction SilentlyContinue)
    if ($p.ExitCode -ne 0 -or -not $dumped.Count -or -not (Select-String -Path $logFile -Pattern 'dumped to' -Quiet)) {
        $failed += $row
        Write-Output "FAILED: $row (not in $Zone)"
        continue
    }
    Copy-Item (Join-Path $work 'dump\assets\*') $source -Recurse -Force
    Remove-Item -Recurse -Force (Join-Path $work 'dump')
    if ($have -notcontains $row) { Add-Content $csv $row; $have += $row }
    $done++
    Write-Output "shipped: $row"
}
Write-Output "closure-runtime $Map`: $done dumped, $skipped skipped, $($failed.Count) failed"
if ($failed.Count) { Write-Output ("not in {0} (needs a stand-in or an exclusion): {1}" -f $Zone, ($failed -join ', ')) }
