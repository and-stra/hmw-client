# Port one Modern Warfare 3 (IW5) map to H1/MWX in one run: stage the dump, generate and fix the
# CSV, pull the streamed textures out of the iwds, apply the techset tables, build, verify, deploy.
# See docs/subsystems/ports/mw3-maps.md (sections 3-8) for what each step does and why.
#
#   powershell -File tools\mw3-port\port-map.ps1 -Map mp_aground_ss -All       # -All does not include -Bots
#   powershell -File tools\mw3-port\port-map.ps1 -Map mp_aground_ss -Stage -Csv     # first part
#   powershell -File tools\mw3-port\port-map.ps1 -Map mp_aground_ss -Build -Deploy  # after a fix
#   powershell -File tools\mw3-port\port-map.ps1 -Map mp_hillside_ss -Bots -Build -Deploy `
#       -Waypoints F:\hmw-workspace\work\mwx3-hillside\bw\wps_getaway.gsc
#
# The dump itself (MW3 + zonetool DLL) is NOT part of this script: run
#   tools\mw3-port\mw3-dump-cdb.ps1 -Map <map>
# first (under cdb: it works around the DLL's turret_minigun_mp crash; mw3-dump.ps1 writes to stdin,
# which the tool's console does not read).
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
$Ports = ''
$PlutIwd = ''
if (Test-Path $pathsFile) {
    $paths = Get-Content $pathsFile -Raw | ConvertFrom-Json
    if (-not $Mw3 -and $paths.games.mw3Game) { $Mw3 = $paths.games.mw3Game }
    $Ports = [string]$paths.games.mw3Ports
    $PlutIwd = [string]$paths.games.plutoniumIw5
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
    # a Plutonium port ships its own textures in <map>.iwd; index it before the retail iwds
    # (paths.json games.mw3Ports = the port dump roots, games.plutoniumIw5 = Plutonium's iw5 storage)
    $iwdArgs = @()
    foreach ($candidate in @(
        (Join-Path $Ports "$Map\$Map.iwd"),
        (Join-Path $Ports "$Map\$Map\$Map.iwd"),
        (Join-Path $PlutIwd "$Map.iwd"),
        (Join-Path $Work "..\nuked\$Map.iwd")
    )) {
        if ($candidate -and (Test-Path $candidate)) { $iwdArgs += @('--iwd', (Resolve-Path $candidate).Path) }
    }
    if ($iwdArgs.Count) { "   map iwd: $(($iwdArgs | Where-Object { $_ -ne '--iwd' }) -join ', ')" }
    else { '   map iwd: none found (retail iwds only)' }
    # compass + both preview images are streamed like every other map texture: add them to the CSV
    # so the zone carries them. A plain image that no iwd has fails the extractor.
    # only the compass image has to exist (the minimap); the card images come from the mwx_ui zone
    $extra = @("compass_map_$Map")
    Invoke-Python (@((Join-Path $PSScriptRoot 'mw3-extract-textures.py'), '--mw3', $Mw3, '--tree', $tree,
        '--csv', $csvPath, '--list') + $extra + $iwdArgs)
    foreach ($name in $extra) {
        if (Test-Path (Join-Path $tree "images\$name.iwi")) {
            if (-not (Has-CsvRow "image,$name")) { Add-Content $csvPath "image,$name"; "   ${name}: CSV row added" }
        }
        else { "   ${name}: not in the iwds (skip)" }
    }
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
    Step 'texture slots: envbrdf LUT for lmpb materials (F3, crosswalk marquee crash)'
    Invoke-Python @((Join-Path $PSScriptRoot 'fix-materials.py'), '--listing', (Join-Path $H1 'asset_listing\h1'),
        '--available', (Join-Path $H1 'zonetool_paths'), '--tree', $tree, '--fix-texture-slots', '--write')
}

if ($Bots) {
    Step 'bot paths: Bot Warfare waypoints -> aipaths CSV + zone row'
    if (-not $Waypoints) { throw 'no waypoint file: pass -Waypoints <wps_<name>.gsc> (retail names in guide 7)' }
    if (-not (Test-Path $Waypoints)) { throw "waypoint file not found: $Waypoints" }
    $aipathsDir = Join-Path $tree 'aipaths'
    New-Item -ItemType Directory -Force $aipathsDir | Out-Null
    # --spawn-ents: spawns and mode goals far from the waypoint graph get a linked node
    # (Liberation, 15 Dec); --goal-gap 16 puts the node inside every koth radio / flag / bomb trigger
    # (CF3-OBJ 17 Dec: radios with no trigger node left bots walking to a node outside the trigger).
    Invoke-Python @((Join-Path $PSScriptRoot 'bw-waypoints.py'), '--gsc', $Waypoints, '--map', $Map,
        '--csv-out', (Join-Path $aipathsDir "$Map.csv"), '--spawn-ents', (Join-Path $tree "maps\mp\$Map.d3dbsp.ents"),
        '--goal-gap', '16')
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

    # SIDE-FIX-3 (22 Dec): the spawn list H1 reads (x64zt h1 map_ents::parse_spawn_list). The
    # converter builds it from the entity string but keeps every "mp_*_spawn*" classname, and H1's
    # gametype scripts only use a fixed set: MW3's mp_war_spawn is H1's mp_twar_spawn, and names
    # like mp_aon_spawn/mp_gun_spawn/mp_dom_spawn_flag_a are dead weight. tools\zone\spawnlist.py
    # keeps the H1 set (and renames the modes H1 has under another name); it reports what it drops.
    Step 'spawn list (H1 classnames)'
    if (Test-Path $ents) {
        Invoke-Python @((Join-Path (Split-Path -Parent $PSScriptRoot) 'zone\spawnlist.py'), $ents)
    }
}

# MW3 misc_turret weapons (mp_park, mp_restrepo_ss: turret_minigun_mp) are not H1 weapons: the server
# drops to the menu with 'Bad weaponinfo "turret_minigun_mp" specified for turret' (CLEAN-STATE M7,
# 15 Dec). Same fix as the AW port (docs/subsystems/ports/aw-maps.md, user's choice 8 Dec): Backlot's
# SAW turret - swap the entity keys, drop the MW3 weapon row, build the turret's 17 assets from
# mp_backlot into the map. Idempotent; runs whenever the CSV or the zone is (re)made.
$mw3Turrets = @{ 'turret_minigun_mp' = $true }
$entsTurret = Join-Path $tree "maps\mp\$Map.d3dbsp.ents"
if (($Csv -or $Build) -and (Test-Path $entsTurret) -and (Test-Path $csvPath)) {
    $ents = [IO.File]::ReadAllText($entsTurret)
    $found = @([regex]::Matches($ents, '"weaponinfo" "([^"]+)"') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $mw3Turrets.ContainsKey($_) })
    $rows = @(Get-Content $csvPath)
    $needRows = $rows -notcontains 'weapon,saw_bipod_crouch_mp'
    if ($found.Count -gt 0 -or ($needRows -and $ents -match '"weaponinfo" "saw_bipod_crouch_mp"')) {
        Step "misc_turret: Backlot SAW turret ($($found.Count) MW3 turret entities)"
        $ents = [regex]::Replace($ents, '\{[^{}]*"classname" "misc_turret"[^{}]*\}', {
            param($m)
            $t = $m.Value -replace '"weaponinfo" "[^"]*"', '"weaponinfo" "saw_bipod_crouch_mp"'
            $t = $t -replace '"model" "[^"]*"', '"model" "weapon_saw_MG_setup"'
            $t -replace '"ltindices" "[^"]*"\r?\n', ''
        })
        [IO.File]::WriteAllText($entsTurret, $ents, (New-Object System.Text.UTF8Encoding($false)))
        $kept = @($rows | Where-Object { -not ($_ -match '^weapon,(.+)$' -and $mw3Turrets.ContainsKey($Matches[1])) })
        if ($kept.Count -ne $rows.Count) { Set-Content -Path $csvPath -Value $kept; "   dropped the MW3 turret weapon row" }
        $turretAssets = @(
            'weapon saw_bipod_crouch_mp', 'xmodel weapon_saw_mg_setup',
            'xmodelsurfs wpn_h1_turret_m249_lod0100', 'xmodelsurfs wpn_h1_turret_m249_lod1100', 'xmodelsurfs wpn_h1_turret_m249_lod2100',
            'xanim h1_wpn_turret_m249saw_idle', 'xanim h1_wpn_turret_m249saw_fire', 'image h1_weaponicons_m249saw_mounted',
            'sound weap_m249saw_turret_fire_plr', 'sound weap_m249saw_turret_fire_npc_mid', 'sound weap_m249saw_turret_fire_npc_far',
            'sound h1_wep_M249_trt_fire_lp', 'sound h1_wep_M249_trt_fire_tl', 'sound weap_special_turret',
            'sound weap_m249saw_fire_npc', 'sound weap_saw_fire_npc_far', 'sound weap_saw_fire_npc_tail')
        $tw = Join-Path $Work "$Map-turret"
        if (Test-Path $tw) { Remove-Item -Recurse -Force $tw }
        New-Item -ItemType Directory -Force -Path $tw | Out-Null
        foreach ($a in $turretAssets) {
            $p = Start-Process -FilePath $X64ZT -ArgumentList "-game h1 -path `"$H1`" dumpasset $a mp_backlot" -WorkingDirectory $tw `
                -NoNewWindow -PassThru -RedirectStandardOutput (Join-Path $tw 'dump.log') -RedirectStandardError (Join-Path $tw 'dump.err')
            $p.WaitForExit()
            if (-not (Select-String -Path (Join-Path $tw 'dump.log') -Pattern 'dumped to' -Quiet)) { throw "turret: dumpasset $a mp_backlot failed" }
            $row = $a -replace ' ', ','
            if (@(Get-Content $csvPath) -notcontains $row) { Add-Content -Path $csvPath -Value $row }
        }
        Copy-Item (Join-Path $tw 'dump\assets\*') $tree -Recurse -Force
        "   $($turretAssets.Count) assets from mp_backlot"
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


