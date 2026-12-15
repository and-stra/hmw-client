# Port one Modern Warfare 3 (IW5) map to H1/MWX in one run: stage the dump, generate and fix the
# CSV, pull the streamed textures out of the iwds, apply the techset tables, build, verify, deploy.
# See docs/subsystems/ports/mw3-maps.md (sections 3-8) for what each step does and why.
#
#   powershell -File tools\mw3-port\port-map.ps1 -Map mp_aground_ss -All
#   powershell -File tools\mw3-port\port-map.ps1 -Map mp_aground_ss -Stage -Csv     # first part
#   powershell -File tools\mw3-port\port-map.ps1 -Map mp_aground_ss -Build -Deploy  # after a fix
#   powershell -File tools\mw3-port\port-map.ps1 -Map mp_hillside_ss -Bots -Build -Deploy `
#       -Waypoints F:\hmw-workspace\work\mwx3-hillside\bw\wps_getaway.gsc
#
# The dump itself (MW3 + zonetool DLL) is NOT part of this script: run
#   F:\hmw-workspace\work\mwx3-hillside\zt-run.ps1 -Map <map> -Target H1
# first (mw3-dump.ps1 writes to stdin, which the tool's console does not read).
param(
    [Parameter(Mandatory = $true)][string]$Map,
    [string]$Mw3 = '',
    [string]$H1 = 'F:\games\Call of Duty Modern Warfare Remastered',
    [string]$X64ZT = 'F:\games\Call of Duty Modern Warfare Remastered\x64zt.exe',
    [string]$Python = 'F:\hmw-workspace\tools\python\python.exe',
    [string]$Work = 'F:\hmw-workspace\work\mw3-port',
    [string]$Waypoints = '',
    [switch]$Stage,
    [switch]$Csv,
    [switch]$Textures,
    [switch]$Materials,
    [switch]$Bots,
    [switch]$Build,
    [switch]$Deploy,
    [switch]$All
)
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$pathsFile = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\paths.json'
if (-not $Mw3 -and (Test-Path $pathsFile)) {
    $paths = Get-Content $pathsFile -Raw | ConvertFrom-Json
    if ($paths.games.mw3Game) { $Mw3 = $paths.games.mw3Game }
}
if (-not $Mw3) { throw 'no MW3 run root (paths.json games.mw3Game or -Mw3)' }
if ((Resolve-Path $Mw3).Path -match '^[Dd]:') { throw "the MW3 run root must stay on F: (got $Mw3)" }
$Mw3 = (Resolve-Path $Mw3).Path
if ($All) { $Stage = $true; $Csv = $true; $Textures = $true; $Materials = $true; $Build = $true; $Deploy = $true }
if (-not ($Stage -or $Csv -or $Textures -or $Materials -or $Bots -or $Build -or $Deploy)) {
    throw 'nothing to do: pass -Stage -Csv -Textures -Materials -Bots -Build -Deploy (or -All)'
}

$buildScript = Join-Path $PSScriptRoot 'mw3-build.ps1'
$source = Join-Path $Mw3 "dump\$Map"
$tree = Join-Path $H1 "zonetool\$Map"
$csvPath = Join-Path $H1 "zone_source\$Map.csv"
New-Item -ItemType Directory -Force $Work | Out-Null
$report = Join-Path $Work "$Map-techsets.txt"

function Step([string]$text) { "== $text" }
function Invoke-Python([string[]]$arguments) {
    & $Python @arguments 2>&1 | ForEach-Object { "   $_" }
    if ($LASTEXITCODE -ne 0) { throw "python failed: $($arguments -join ' ')" }
}
function Has-CsvRow([string]$row) { (Get-Content $csvPath) -contains $row }
# the aipaths row must sit above map_ents: map_ents::add_entity_string() appends the node_pathnode
# entities while the map_ents asset is parsed (guide 10c, trap 1).
function Set-AipathsRow {
    $row = "aipaths,aipaths/$Map.csv"
    $rows = @(Get-Content $csvPath | Where-Object { $_ -notmatch '^aipaths,' })
    $out = @()
    $placed = $false
    foreach ($line in $rows) {
        if (-not $placed -and $line -match '^map_ents,') { $out += $row; $placed = $true }
        $out += $line
    }
    if (-not $placed) { $out += $row }
    [System.IO.File]::WriteAllLines($csvPath, $out, (New-Object System.Text.UTF8Encoding($false)))
    "   $row (above map_ents)"
}
function Invoke-Build([hashtable]$Switches) {
    $arguments = @{ Map = $Map; Mw3 = $Mw3; H1 = $H1; X64ZT = $X64ZT }
    foreach ($key in $Switches.Keys) { $arguments[$key] = $true }
    & $buildScript @arguments
}

if ($Stage) {
    Step "stage $source -> $tree"
    if (-not (Test-Path (Join-Path $source "$Map.csv"))) { throw "no dump at $source (run zt-run.ps1 -Map $Map)" }
    Invoke-Build -Switches @{ Stage = $true }
}

if ($Csv) {
    Step 'csv (map script, generatecsv, rawfile rows)'
    Invoke-Build -Switches @{ Csv = $true }
    # T9: -Csv regenerates the CSV from scratch; a map that already has bot paths (an earlier -Bots run)
    # would silently lose its aipaths row, so put it back.
    if (-not $Bots -and (Test-Path (Join-Path $tree "aipaths\$Map.csv"))) {
        Step 'csv: keep the existing bot paths'
        Set-AipathsRow
    }
}

if ($Textures) {
    Step 'textures from the iwds'
    if (-not (Test-Path $csvPath)) { throw "no CSV at $csvPath (pass -Csv)" }
    # compass + both preview images are streamed like every other map texture: add them to the CSV
    # so the extractor and the zone carry them.
    foreach ($name in @("compass_map_$Map", "preview_$Map", "preview_${Map}_lobby")) {
        $iwd = & $Python (Join-Path $PSScriptRoot 'mw3-extract-textures.py') --mw3 $Mw3 --tree $tree --csv $csvPath --list $name 2>&1
        if (($iwd -join "`n") -match 'missing' -or -not (Test-Path (Join-Path $tree "images\$name.iwi"))) {
            "   ${name}: not in the iwds (skip)"
            continue
        }
        if (-not (Has-CsvRow "image,$name")) { Add-Content $csvPath "image,$name"; "   ${name}: CSV row added" }
    }
    Invoke-Python @((Join-Path $PSScriptRoot 'mw3-extract-textures.py'), '--mw3', $Mw3, '--tree', $tree, '--csv', $csvPath)
}

if ($Materials) {
    Step 'techsets: report'
    Invoke-Python @((Join-Path $PSScriptRoot 'fix-materials.py'), '--listing', (Join-Path $H1 'asset_listing\h1'),
        '--available', (Join-Path $H1 'zonetool_paths'), '--tree', $tree, '--report', '--out', $report)
    Get-Content $report | Select-Object -First 12 | ForEach-Object { "   $_" }
    Step 'techsets: apply techset-overrides.txt (unmapped) + techset-forced.txt (--force)'
    Invoke-Python @((Join-Path $PSScriptRoot 'fix-materials.py'), '--listing', (Join-Path $H1 'asset_listing\h1'),
        '--available', (Join-Path $H1 'zonetool_paths'), '--tree', $tree,
        '--apply', (Join-Path $PSScriptRoot 'techset-overrides.txt'), '--write')
    Invoke-Python @((Join-Path $PSScriptRoot 'fix-materials.py'), '--listing', (Join-Path $H1 'asset_listing\h1'),
        '--available', (Join-Path $H1 'zonetool_paths'), '--tree', $tree,
        '--apply', (Join-Path $PSScriptRoot 'techset-forced.txt'), '--force', '--write')
}

if ($Bots) {
    Step 'bot paths: Bot Warfare waypoints -> aipaths CSV + zone row'
    if (-not $Waypoints) { throw 'no waypoint file: pass -Waypoints <wps_<name>.gsc> (retail names in guide 7)' }
    if (-not (Test-Path $Waypoints)) { throw "waypoint file not found: $Waypoints" }
    $aipathsDir = Join-Path $tree 'aipaths'
    New-Item -ItemType Directory -Force $aipathsDir | Out-Null
    Invoke-Python @((Join-Path $PSScriptRoot 'bw-waypoints.py'), '--gsc', $Waypoints, '--map', $Map,
        '--csv-out', (Join-Path $aipathsDir "$Map.csv"))
    Set-AipathsRow
    # MW3 maps carry their own node_pathnode entities (moab 364). The engine pairs the FIRST
    # entities with the aipaths nodes, so the appended waypoint entities never get used and
    # getallnodes() is 0 (moab). Drop the map's own node entities; the build appends the waypoint
    # ones.
    $ents = Join-Path $tree "maps\mp\$Map.d3dbsp.ents"
    if (Test-Path $ents) {
        $text = [IO.File]::ReadAllText($ents)
        $kept = New-Object System.Text.StringBuilder
        $dropped = 0
        foreach ($m in [regex]::Matches($text, '(?s)\{[^{}]*\}')) {
            if ($m.Value -match '"classname"\s+"node_pathnode"') { $dropped++; continue }
            [void]$kept.Append($m.Value).Append("
")
        }
        if ($dropped -gt 0) {
            [IO.File]::WriteAllText($ents, $kept.ToString(), (New-Object System.Text.UTF8Encoding($false)))
            "   dropped $dropped map node_pathnode entities (the waypoint set replaces them)"
        }
    }
}

if ($Build -or $Deploy) {
    Step 'build/deploy'
    $sw = @{}
    if ($Build) { $sw['Build'] = $true }
    if ($Deploy) { $sw['Deploy'] = $true }
    Invoke-Build -Switches $sw
}

Step 'next'
"   python tools\aw-port\check-map.ps1 -Map $Map   (after the .arena exists)"
"   catalogue: $report"


