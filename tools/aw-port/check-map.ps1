#Requires -Version 5.1
<#
    check-map.ps1 - the automatic checks every ported AW map must pass (AW-FIX-1 item F).

        powershell -File tools\aw-port\check-map.ps1 -Map mp_dam
        powershell -File tools\aw-port\check-map.ps1 -Map mp_dam -Port 27099   # + live checks
        powershell -File tools\aw-port\check-map.ps1 -All                      # every installed AW port

    Offline checks (no game):
      files      <map>.ff / <map>.pak / <map>_load.ff / <map>.arena present, sizes non-zero
      zone       x64zt verifyzone passes and listzone lists assets
      arena      longname/description/mapimage/factions/gametypes set, longname is not the load name
      loadscreen the mapimage material+image are in mwx_ui
      load       the _load zone carries $levelbriefing/$levelbriefingcrossfade + its loadscreen
                 image (the in-match loading screen, L9)
      script     the map GSC exists, calls setupminimap and sets level.mapsize
      strings    MPUI_<NAME> and MPUI_DESC_MAP_<NAME> exist in aw_map_strings.cpp
      modes      the map entities carry what H1's gametypes look up (N39): dom flag_primary,
                 sd/sr sd_bomb + pickup + 2 bombzone, sab the AW set or the SD retag set,
                 hp hp_zone_trigger, koth 2 hq_hardpoint + radiotrigger (or >= 2 hp zone centres -
                 mwx_mode_tags() spawns the radios there); every arena mode has
                 a prop list (ph) / needs no map entity (dm war twar gun conf infect ball)
      closure    (AW-CLOSURE-1) every xmodel/fx/material/image/sound/rawfile of the AW source
                 zone that our built zone does not ship: A = the AW dump of the map (the AW
                 install's dump\<map>, everything the map's zone carries), B = our <map>.zone +
                 <map>_load.zone listings, C = the startup zones (patches.cpp) + the H1/HMW
                 common zones. Missing = A - B - C - tools\aw-port\closure-exclusions.txt (AW-only
                 systems, one reason per name). The full list goes to work\aw-closure\<map>.txt
                 (append it to the CSV with port-map -ClosureCsv). Runtime default-asset
                 fallbacks (mwx-logs\missing-assets.log) are added as a separate section.
      materials  (AW-FINAL P1) every material the zone ships resolves: its techset is a techset
                 of the zone or the stock set, every textureTable image is an image of the zone or
                 the stock set, and a zone techset resolves each of its techniques. The material
                 data is the build source (GAME\zonetool\<map>\materials\*.json), cached in
                 work\aw-closure\materials\<map>.json for when the source is cleaned up.

    Live checks (-Port, a client started with -mwx-test -debugport <port> in a match):
      live       the loadscreen material resolves and level.mapsize is defined

    Exit 1 when any check fails; the summary is one line per check, "map: PASS/FAIL <check> <detail>".
    -DumpSets <dir> writes the A/B/C sets of every processed map (debugging the closure check).
#>
[CmdletBinding()]
param(
    [string]$Map = '',
    [switch]$All,
    # -All means "every installed AW port" (the 30 names in aw_map_strings.cpp); the H1 usermaps in
    # the same folder (mp_moab, mp_*_ss) are not ports and never had a .pak/_load.ff/strings
    [switch]$AllMaps,
    [string]$GameDir = '',
    [string]$AwDir = '',
    [int]$Port = 0,
    [switch]$Json,
    [switch]$NoClosure,
    [string]$ClosureOut = '',
    [string]$DumpSets = '',
    [string]$Out = ''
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
$tool = Join-Path $GameDir 'x64zt.exe'
$usermaps = Join-Path $GameDir 'hmw-usermaps'
$listing = Join-Path $GameDir 'asset_listing\h1'
# N39: the map_ents dump is cached here so -All does not dump 30 maps on every run
# (everything stays on F:, AGENTS.md - no %TEMP% work dirs)
$tempRoot = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\tmp'
$cacheDir = Join-Path $tempRoot 'mwx-check-map-ents'

$results = New-Object System.Collections.Generic.List[object]
# MW3-MAPS: the MW3 ports (tools\mw3-port\templates) ship no .pak/_load.ff and no MPUI_* strings,
# and their mode entities already use H1's names (6/6 dumps: 3 flag_primary, 2 bombzone, sd_bomb,
# sab_bomb(_allies/_axis), 5 hq_hardpoint + 5 radiotrigger).
$mw3Maps = @(Get-ChildItem (Join-Path $repo 'tools\mw3-port\templates') -Filter '*.gsc' -ErrorAction SilentlyContinue |
    ForEach-Object { $_.BaseName })
# base MW3 maps (inside the iwds, no template yet)
$mw3Maps += @('mp_carbon', 'mp_exchange', 'mp_interchange', 'mp_radar', 'mp_village')
function Check([string]$map, [string]$name, [bool]$ok, [string]$detail) {
    $results.Add([pscustomobject]@{ map = $map; check = $name; ok = $ok; detail = $detail })
}

# --- closure (AW-CLOSURE-1): the AW source zone vs our built zone -------------------------------
# generatecsv builds the CSV from what the level itself references (entities, d3dbsp, map script),
# so models/fx/sounds the scripts spawn (turrets, destructible _dest models, vehicles, killstreak
# props, water/bubble fx) never reach the zone. A is the AW dump of the map (everything the AW
# zone carries), B our zone, C what the client loads around every map anyway.
$workspace = Join-Path (Split-Path -Parent $repo) 'hmw-workspace'
$closureDir = Join-Path $workspace 'work\aw-closure'
$closureTypes = @('xmodel', 'fx', 'material', 'image', 'sound', 'rawfile')
$exclusionFile = Join-Path $PSScriptRoot 'closure-exclusions.txt'
$closureExclusions = @{}
$closurePatterns = New-Object System.Collections.Generic.List[string]
if (Test-Path $exclusionFile) {
    $exLine = 0
    foreach ($line in [IO.File]::ReadLines($exclusionFile)) {
        $exLine++
        $t = $line.Trim()
        if (-not $t -or $t.StartsWith('#')) { continue }
        $parts = $t -split ',', 3
        if ($parts.Count -lt 3 -or -not $parts[2].Trim()) { throw "closure-exclusions.txt line ${exLine}: '$t' is not type,name,reason" }
        $key = "$($parts[0].Trim()),$($parts[1].Trim())"
        if ($parts[1].Trim().EndsWith('*')) { $closurePatterns.Add($key) } else { $closureExclusions[$key] = $parts[2].Trim() }
    }
}

# one exact entry or a "type,name*" pattern
function Test-ClosureExcluded([string]$row) {
    if ($script:closureExclusions.ContainsKey($row)) { return $true }
    foreach ($p in $script:closurePatterns) { if ($row -like $p) { return $true } }
    return $false
}

function New-RowSet { New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase) }

# "type,name" from a listing row. "type,,name" is a STUB row: the zone references the name but
# carries no data for it (an asset the AW zone takes from a linked zone, or the name reference the
# build writes for a model it leaves to the client). In A a stub is still a needed name; in B and C
# it is not data, so those sets drop it.
function ConvertTo-Row([string]$line) {
    $comma = $line.IndexOf(',')
    if ($comma -lt 1) { return $null }
    $t = $line.Substring(0, $comma)
    $n = $line.Substring($comma + 1)
    if ($n.StartsWith(',')) { $n = $n.Substring(1) }
    if (-not $n) { return $null }
    return "$t,$n"
}

# the rows of the six closure types from zone listing files (asset_listing\h1\<zone>.zone)
function Get-ZoneRowSet([string[]]$zones, [switch]$KeepStubs) {
    $set = New-RowSet
    foreach ($z in $zones) {
        $file = Join-Path $listing "$z.zone"
        if (-not (Test-Path $file)) { continue }
        foreach ($line in [IO.File]::ReadLines($file)) {
            if ($line -notmatch '^(xmodel|fx|material|image|sound|rawfile),') { continue }
            if (-not $KeepStubs -and $line -match '^(xmodel|fx|material|image|sound|rawfile),,') { continue }
            $row = ConvertTo-Row $line
            if ($row) { [void]$set.Add($row) }
        }
    }
    return ,$set
}

# A: the AW zone's own asset listing (zonetool listzone, cached in tmp\aw-closure\aw-listing),
# read back in the "<type>,<name>" form of the H1 listings. AW scripts are scriptfile assets
# (H1 ships them as rawfile <name>.gsc); the dump's d3dbsp parts and the AW-only baseline tables
# are not H1 assets.
function Get-AwZoneListing([string]$map) {
    $cache = Join-Path $tempRoot "aw-closure\aw-listing\$map.zone"
    $ff = Join-Path $AwDir "zone\$map.ff"
    if ((Test-Path $cache) -and ((Test-Path $ff) -and (Get-Item $cache).LastWriteTime -ge (Get-Item $ff).LastWriteTime)) { return $cache }
    $work = Join-Path $tempRoot 'aw-closure\listzone'
    New-Item -ItemType Directory -Force -Path $work | Out-Null
    $tool = Join-Path $AwDir 'zonetool.exe'
    if (-not (Test-Path $tool)) { throw "no $tool (the AW install's zonetool, for the source listing)" }
    $log = Join-Path $tempRoot "aw-closure\listzone-$map.log"
    $p = Start-Process -FilePath $tool -ArgumentList "-game s1 -path `"$AwDir`" listzone $map" -WorkingDirectory $work -PassThru `
        -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    $null = $p.Handle
    if (-not $p.WaitForExit(600000)) { try { $p.Kill() } catch {}; throw "AW listzone $map timed out ($log)" }
    $written = Join-Path $work "asset_listing\s1\$map.zone"
    if (-not (Test-Path $written)) { throw "AW listzone $map wrote no listing ($log)" }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $cache) | Out-Null
    Copy-Item $written $cache -Force
    Remove-Item $written -Force
    return $cache
}

# A2: the AW dump of the map (dump\<map> in the AW install, or zonetool\<map> in the game folder
# once the port has moved it). The dump is the map's *loaded set*: it follows the zone's links, so
# it carries the models/fx/sounds/materials the map references from AW's shared zones - which is
# exactly what generatecsv leaves out. The dumper writes a name's leading '*' as '_' (the lightmap
# and reflection-probe materials/images), so a material's name comes from its JSON.
function Get-AwDumpRowSet([string]$map) {
    $src = Join-Path $AwDir "dump\$map"
    if (-not (Test-Path $src)) { $src = Join-Path $GameDir "zonetool\$map" }
    if (-not (Test-Path $src)) { return $null }
    $set = New-RowSet
    $root = Join-Path $src 'xmodel'
    if (Test-Path $root) {
        # the dump keeps the name's own folders (mv/, ml/, me/ are part of the asset name)
        $cut = $root.Length + 1
        foreach ($f in Get-ChildItem $root -Recurse -File) {
            [void]$set.Add('xmodel,' + $f.FullName.Substring($cut).Replace('\', '/').Substring(0, $f.FullName.Substring($cut).LastIndexOf('.')))
        }
    }
    foreach ($d in @(@('effects', 'fx'), @('materials', 'material'), @('sounds', 'sound'))) {
        $root = Join-Path $src $d[0]
        if (-not (Test-Path $root)) { continue }
        $cut = $root.Length + 1
        foreach ($f in Get-ChildItem $root -Recurse -File) {
            $rel = $f.FullName.Substring($cut).Replace('\', '/')
            $rel = $rel.Substring(0, $rel.LastIndexOf('.'))
            if ($d[1] -ne 'fx') {
                $reader = New-Object System.IO.StreamReader($f.FullName)
                try {
                    for ($i = 0; $i -lt 4 -and -not $reader.EndOfStream; $i++) {
                        $line = $reader.ReadLine()
                        if ($d[1] -eq 'material' -and $line -match '"name"\s*:\s*"([^"]+)"') { $rel = $Matches[1]; break }
                        if ($d[1] -eq 'sound' -and $line -match '"aliasName"\s*:\s*"([^"]+)"') { $rel = $Matches[1]; break }
                    }
                }
                finally { $reader.Dispose() }
            }
            [void]$set.Add("$($d[1]),$rel")
        }
    }
    foreach ($d in @('images', 'streamed_images')) {
        $root = Join-Path $src $d
        if (-not (Test-Path $root)) { continue }
        foreach ($f in Get-ChildItem $root -Recurse -File -Filter *.h1Image) {
            $n = $f.BaseName
            if ($n.StartsWith('_')) { $n = '*' + $n.Substring(1) }
            [void]$set.Add("image,$n")
        }
    }
    # the dump's map scripts; the d3dbsp parts it splits out are not rawfiles (the zone ships the
    # d3dbsp itself as "rawfile,<map>")
    $maps = Join-Path $src 'maps'
    if (Test-Path $maps) {
        $cut = $maps.Length + 1
        foreach ($f in Get-ChildItem $maps -Recurse -File) {
            if ($f.Name -match '\.d3dbsp') { continue }
            [void]$set.Add('rawfile,maps/' + $f.FullName.Substring($cut).Replace('\', '/'))
        }
    }
    return ,$set
}

function Get-AwZoneRowSet([string]$map) {
    $set = New-RowSet
    $file = Get-AwZoneListing $map
    foreach ($line in [IO.File]::ReadLines($file)) {
        $row = ConvertTo-Row $line
        if (-not $row) { continue }
        $t = $row.Substring(0, $row.IndexOf(','))
        if ($t -eq 'scriptfile') {
            $n = $row.Substring($row.IndexOf(',') + 1)
            if ($n -match '^[A-Za-z]') { [void]$set.Add("rawfile,$n.gsc") }
        }
        elseif ($closureTypes -contains $t) { [void]$set.Add($row) }
    }
    return ,$set
}

# C: what the client loads for every map anyway - the startup zones (patches.cpp) + the H1/HMW base
$script:closureBase = $null
$script:closureZones = $null
function Get-ClosureZoneNames {
    if ($script:closureZones) { return ,$script:closureZones }
    $startup = @()
    $patches = Join-Path $repo 'src\client\component\patches.cpp'
    if (Test-Path $patches) {
        $m = [regex]::Match([IO.File]::ReadAllText($patches), 'std::vector<std::string>\s+zones\s*\{(.*?)\};', 'Singleline')
        if ($m.Success) { $startup = @([regex]::Matches($m.Groups[1].Value, '"([^"]+)"') | ForEach-Object { $_.Groups[1].Value }) }
    }
    $base = @(
        'common', 'common_mp', 'common_core_mp', 'common_depot_mp', 'common_bots_mp', 'common_ignore', 'common_wet_mp',
        'code_post_gfx', 'code_post_gfx_mp', 'code_pre_gfx', 'code_pre_gfx_mp', 'ui', 'ui_mp',
        'patch_common', 'patch_common_mp', 'patch_common_core_mp', 'patch_common_depot_mp', 'patch_common_bots_mp', 'patch_common_wet_mp',
        'patch_code_post_gfx', 'patch_code_post_gfx_mp', 'patch_code_pre_gfx', 'patch_code_pre_gfx_mp', 'patch_ui', 'patch_ui_mp',
        'techsets_common_mp', 'techsets_common_core_mp', 'techsets_common_depot_mp', 'techsets_common_wet_mp', 'techsets_ui_mp',
        'hmw_pre_gfx', 'hmw_files', 'hmw_post_gfx', 'hmw_common', 'hmw_killstreak', 'hmw_shotgun', 'hmw_rangers',
        'hmw_ar1', 'hmw_smg', 'hmw_dlc_killstreaks', 'hmw_nightshade', 'hmw_attachments', 'hmw_dlc_factions',
        'eng_hmw_common', 'de_hmw_common', 'deu_hmw_common', 'ens_hmw_common', 'rus_hmw_common', 'spa_hmw_common', 'mod'
    )
    $script:closureZones = @($startup) + $base
    return ,$script:closureZones
}

function Get-ClosureBase {
    if ($script:closureBase) { return ,$script:closureBase }   # the comma keeps the HashSet: a bare return enumerates it into an array (case-sensitive .Contains, 12 Dec)
    $script:closureBase = Get-ZoneRowSet (Get-ClosureZoneNames)
    return ,$script:closureBase
}

# the stock set of one asset type (techset/image) the client always loads: the same zones as C
$script:stockTypeSets = @{}
function Get-StockTypeSet([string]$type) {
    if ($script:stockTypeSets.ContainsKey($type)) { return ,$script:stockTypeSets[$type] }
    $set = New-RowSet
    $prefix = "$type,"
    foreach ($z in (Get-ClosureZoneNames)) {
        $file = Join-Path $listing "$z.zone"
        if (-not (Test-Path $file)) { continue }
        foreach ($line in [IO.File]::ReadLines($file)) {
            if (-not $line.StartsWith($prefix)) { continue }
            $n = $line.Substring($prefix.Length)
            if ($n.StartsWith(',')) { continue }   # stub row: a name, not data
            [void]$set.Add($n)
        }
    }
    $script:stockTypeSets[$type] = $set
    return ,$set
}


function Test-Closure([string]$map) {
    if ($NoClosure) { return }
    $ff = if ($AwDir) { Join-Path $AwDir "zone\$map.ff" } else { $null }
    if (-not $ff -or -not (Test-Path $ff)) {
        Check $map 'closure' $true "skipped: no AW zone at $ff"
        return
    }
    $A = Get-AwZoneRowSet $map
    $dumpRows = Get-AwDumpRowSet $map
    if ($dumpRows) { $A.UnionWith($dumpRows) }
    $B = Get-ZoneRowSet @($map, "${map}_load")
    $C = Get-ClosureBase
    $missing = New-Object System.Collections.Generic.List[string]
    foreach ($row in ($A | Sort-Object)) {
        if ($B.Contains($row) -or $C.Contains($row) -or (Test-ClosureExcluded $row)) { continue }
        $missing.Add($row)
    }
    # runtime fallbacks (mwx-logs\missing-assets.log, one "<type>,<name>" per line): the names the
    # game asked for and got a default for - the listing cannot know every script-spawned asset
    $runtime = New-Object System.Collections.Generic.List[string]
    $missingLog = Join-Path $GameDir 'mwx-logs\missing-assets.log'
    if (Test-Path $missingLog) {
        foreach ($line in [IO.File]::ReadLines($missingLog)) {
            $t = $line.Trim()
            if (-not $t -or $missing.Contains($t) -or $B.Contains($t) -or $C.Contains($t) -or (Test-ClosureExcluded $t)) { continue }
            if ($t -match '^(xmodel|fx|material|image|sound|rawfile),') { $runtime.Add($t) }
        }
    }
    $out = if ($ClosureOut) { $ClosureOut } else { Join-Path $closureDir "$map.txt" }
    if ($DumpSets) {
        New-Item -ItemType Directory -Force -Path $DumpSets | Out-Null
        [IO.File]::WriteAllLines((Join-Path $DumpSets 'C.txt'), @($C | Sort-Object))
        [IO.File]::WriteAllLines((Join-Path $DumpSets "$map-A.txt"), @($A | Sort-Object))
        [IO.File]::WriteAllLines((Join-Path $DumpSets "$map-B.txt"), @($B | Sort-Object))
    }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $out) | Out-Null
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("# AW-CLOSURE-1 closure list: $map (check-map.ps1)")
    $lines.Add("# A = the AW zone's own listing ($ff), B = our $map.zone + ${map}_load.zone, C = startup + H1/HMW common zones")
    $lines.Add("# missing = A - B - C - closure-exclusions.txt ($($closureExclusions.Count) exact + $($closurePatterns.Count) pattern entries)")
    $lines.Add("# append these rows to GAME\zone_source\$map.csv (port-map.ps1 -ClosureCsv) before the build")
    foreach ($row in $missing) { $lines.Add($row) }
    if ($runtime.Count) {
        $lines.Add('')
        $lines.Add("# runtime fallbacks (mwx-logs\missing-assets.log, the last game run - any map)")
        foreach ($row in $runtime) { $lines.Add($row) }
    }
    [IO.File]::WriteAllLines($out, $lines)

    $byType = @{}
    foreach ($row in $missing) { $t = ($row -split ',')[0]; $byType[$t] = 1 + [int]$byType[$t] }
    $detail = ($closureTypes | ForEach-Object { "$_=$([int]$byType[$_])" }) -join ' '
    $detail += " runtime=$($runtime.Count) of $($A.Count) AW assets (B=$($B.Count) C=$($C.Count)); list $out"
    Check $map 'closure' ($missing.Count -eq 0) $detail
}

# the 30 AW ports, from the MPUI_* strings (src\client\component\aw_map_strings.cpp)
$script:awPorts = $null
function Get-AwPortNames {
    if ($script:awPorts) { return ,$script:awPorts }
    $src = Join-Path $repo 'src\client\component\aw_map_strings.cpp'
    $script:awPorts = @([regex]::Matches([IO.File]::ReadAllText($src), '"MPUI_([A-Z0-9_]+)"') | ForEach-Object { 'mp_' + $_.Groups[1].Value.ToLower() })
    return ,$script:awPorts
}

# The materials the client's own H1/HMW zones ship (every data row of every zone listing except our
# AW ports' own zones). A zone material without a build-source json is only "stock" when it is in
# here: its data then comes from a zone the client always has (an H1 map's techset zone, hmw_*, ...).
# A zone material that is in no listing at all has no data source anywhere and must fail.
$script:stockMaterials = $null
function Get-StockMaterialSet {
    if ($script:stockMaterials) { return ,$script:stockMaterials }
    $set = New-RowSet
    $skip = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
    foreach ($p in (Get-AwPortNames)) { [void]$skip.Add($p); [void]$skip.Add("${p}_load") }
    foreach ($f in @(Get-ChildItem $listing -Filter '*.zone' -ErrorAction SilentlyContinue)) {
        if ($skip.Contains($f.BaseName)) { continue }
        foreach ($line in [IO.File]::ReadLines($f.FullName)) {
            if (-not $line.StartsWith('material,')) { continue }
            $n = $line.Substring(9)
            if ($n.StartsWith(',')) { continue }   # stub row: a name, not data
            [void]$set.Add($n)
        }
    }
    $script:stockMaterials = $set
    return ,$set
}

# --- materials (AW-FINAL P1, AW-REBUILD step 1) -------------------------------------------------
# A material renders with the default (red) material when its techset cannot be resolved, and a
# texture slot without its image gets the default (checkerboard) image. For every material the map
# zone ships, this checks:
#   techset  the material's techniqueSet->name is a techset of this zone or of the stock set (C)
#   image    every textureTable image is an image of this zone or of the stock set (C)
#   technique a techset this zone ships resolves each of its techniques (the dump writes the
#             technique list as <techset>.techset.txt, the technique assets as <name>.technique)
# The material data comes from the build source (GAME\zonetool\<map>\materials, the JSON the build
# reads); when the source has been cleaned up, the cached name/techset/images rows are used
# (work\aw-closure\materials\<map>.json, written by this check). Materials the map does not ship
# data for (stock materials from C) are skipped.
function Test-Materials([string]$map) {
    $B = Get-ZoneRowSet @($map, "${map}_load")
    $materials = @($B | Where-Object { $_ -like 'material,*' } | ForEach-Object { $_.Substring(9) } | Sort-Object)
    if (-not $materials.Count) { Check $map 'materials' $false 'no material rows in the zone listing'; return }
    $zoneTechsets = New-RowSet
    $zoneImages = New-RowSet
    # the listing files carry every asset type; Get-ZoneRowSet only keeps the closure types
    foreach ($zone in @($map, "${map}_load")) {
        $file = Join-Path $listing "$zone.zone"
        if (-not (Test-Path $file)) { continue }
        foreach ($line in [IO.File]::ReadLines($file)) {
            if ($line.StartsWith('techset,')) { $n = $line.Substring(8); if (-not $n.StartsWith(',')) { [void]$zoneTechsets.Add($n) } }
            elseif ($line.StartsWith('image,')) { $n = $line.Substring(6); if (-not $n.StartsWith(',')) { [void]$zoneImages.Add($n) } }
        }
    }
    $stockTechsets = Get-StockTypeSet 'techset'
    $stockImages = Get-StockTypeSet 'image'

    $src = Join-Path $GameDir "zonetool\$map"
    $cacheDir = Join-Path $closureDir 'materials'
    $cache = Join-Path $cacheDir "$map.json"
    $stockMaterials = Get-StockMaterialSet
    $stock = New-Object System.Collections.Generic.List[string]      # no json, but a stock asset (C)
    $noSource = New-Object System.Collections.Generic.List[string]   # no json and in no zone: fail
    $rows = $null
    if (Test-Path $src) {
        $materialsDir = Join-Path $src 'materials'
        $techsetsDir = Join-Path $src 'techsets'
        $rows = New-Object System.Collections.Generic.List[object]
        $techniqueMissing = New-Object System.Collections.Generic.List[string]
        $cacheRows = New-Object System.Collections.Generic.List[object]
        foreach ($name in $materials) {
            # the in-match loading screen materials are built by port-map (Write-LoadZone) with the
            # renamed loadscreen image; the dump's copies still name AW's own image - the 'load'
            # check covers them
            if ($name -eq '$levelbriefing' -or $name -eq '$levelbriefingcrossfade') { continue }
            # the dumper writes a leading '*' (lightmap/probe names) as '_'
            $file = Join-Path $materialsDir (($name -replace '^\*', '_') + '.json')
            if (-not (Test-Path $file)) {
                # no build-source json: a stock material of the client's own zones is fine, a name
                # no zone of the game ships has no data source at all (a fail row, not "skipped")
                if ($stockMaterials.Contains($name)) { $stock.Add($name) } else { $noSource.Add($name) }
                continue
            }
            try { $text = [IO.File]::ReadAllText($file) } catch { continue }
            $ts = ''
            $m = [regex]::Match($text, '"techniqueSet->name"\s*:\s*"([^"]*)"')
            if ($m.Success) { $ts = $m.Groups[1].Value }
            $images = @([regex]::Matches($text, '"image"\s*:\s*"([^"]*)"') | ForEach-Object { $_.Groups[1].Value } | Where-Object { $_ -and $_ -ne 'default' } | Sort-Object -Unique)
            $rows.Add([pscustomobject]@{ name = $name; techset = $ts; images = $images })
            $cacheRows.Add([pscustomobject]@{ name = $name; techset = $ts; images = $images })
            if ($ts -and $zoneTechsets.Contains($ts)) {
                $list = Join-Path $techsetsDir "$ts.techset.txt"
                if (Test-Path $list) {
                    foreach ($line in [IO.File]::ReadLines($list)) {
                        $t = ($line -split ':\s*', 2)[-1].Trim()
                        if (-not $t -or $t -eq 'nullptr') { continue }
                        if (-not (Test-Path (Join-Path $techsetsDir "$t.technique"))) { $techniqueMissing.Add("$name->$t") }
                    }
                }
            }
        }
        if ($cacheRows.Count) {
            New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
            $cacheRows.ToArray() | ConvertTo-Json -Depth 4 | Set-Content -Path $cache -Encoding UTF8
        }
    }
    elseif (Test-Path $cache) {
        # ConvertFrom-Json hands a JSON array back as ONE pipeline object in PS 5.1: enumerating it
        # with foreach is the only reliable unwrap (mp_venus 13 Dec: checked=1 and every techset "missing")
        $rows = New-Object System.Collections.Generic.List[object]
        foreach ($r in (Get-Content $cache -Raw | ConvertFrom-Json)) { $rows.Add($r) }
        $techniqueMissing = New-Object System.Collections.Generic.List[string]   # no source: no technique data
        # the cache holds the rows of the last run that still had the build source; a zone material
        # the cache does not know had no json then either - same classification as above
        $cached = New-RowSet
        foreach ($r in $rows) { [void]$cached.Add($r.name) }
        foreach ($name in $materials) {
            if ($name -eq '$levelbriefing' -or $name -eq '$levelbriefingcrossfade') { continue }
            if ($cached.Contains($name)) { continue }
            if ($stockMaterials.Contains($name)) { $stock.Add($name) } else { $noSource.Add($name) }
        }
    }
    else {
        # no way to check any material of the zone: that is a failure of the check, not a pass
        Check $map 'materials' $false "no build source at $src and no cache at $cache"
        return
    }

    $missTechset = New-Object System.Collections.Generic.List[string]
    $missImage = New-Object System.Collections.Generic.List[string]
    foreach ($r in $rows) {
        if (-not $r.techset) { $missTechset.Add("$($r.name) (no techset)") }
        elseif (-not $zoneTechsets.Contains($r.techset) -and -not $stockTechsets.Contains($r.techset)) { $missTechset.Add("$($r.name) -> $($r.techset)") }
        foreach ($img in $r.images) {
            if (-not $zoneImages.Contains($img) -and -not $stockImages.Contains($img)) { $missImage.Add("$($r.name) -> $img") }
        }
    }
    $examples = @()
    if ($missTechset.Count) { $examples += "techset: $($missTechset[0])" }
    if ($missImage.Count) { $examples += "image: $($missImage[0])" }
    if ($techniqueMissing.Count) { $examples += "technique: $($techniqueMissing[0])" }
    $ok = ($missTechset.Count -eq 0 -and $missImage.Count -eq 0 -and $techniqueMissing.Count -eq 0 -and $noSource.Count -eq 0)
    $detail = "materials=$($materials.Count) checked=$($rows.Count) zone-techsets=$($zoneTechsets.Count) zone-images=$($zoneImages.Count) " +
        "missing techset=$($missTechset.Count) image=$($missImage.Count) technique=$($techniqueMissing.Count) " +
        "stock-no-source=$($stock.Count) no-data-source=$($noSource.Count)"
    if ($noSource.Count) { $detail += "; no data source: $(($noSource | Select-Object -First 5) -join ', ')" }
    if ($examples.Count) { $detail += "; " + ($examples -join '; ') }
    Check $map 'materials' $ok $detail
}


function Invoke-ZoneTool([string]$arguments, [string]$logName) {
    $log = Join-Path $tempRoot "check-map-$logName.log"
    $p = Start-Process -FilePath $tool -ArgumentList $arguments -WorkingDirectory $GameDir `
        -NoNewWindow -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    $null = $p.Handle
    if (-not $p.WaitForExit(600000)) { try { $p.Kill() } catch {}; throw "x64zt $arguments timed out" }
    return @{ code = $p.ExitCode; text = (Get-Content $log -Raw -ErrorAction SilentlyContinue) }
}

function Get-ZoneListing([string]$zone) {
    $file = Join-Path $listing "$zone.zone"
    $ff = Join-Path $GameDir "mwx\zone\$zone.ff"
    if (-not (Test-Path $ff)) { $ff = Join-Path $GameDir "zone\$zone.ff" }
    $stale = (-not (Test-Path $file)) -or ((Test-Path $ff) -and ((Get-Item $ff).LastWriteTime -gt (Get-Item $file).LastWriteTime))
    # x64zt listzone searches GAME\zone only; a zone of ours (mwx\zone\mwx_ui) needs its relative path,
    # else the listing never refreshed and the loadscreen check read a stale mwx_ui list (15 Dec)
    $arg = if ($ff -like '*\mwx\zone\*') { "mwx/zone/$zone" } else { $zone }
    if ($stale) { Invoke-ZoneTool "listzone $arg" "list-$zone" | Out-Null }
    if (-not (Test-Path $file)) { return @() }
    return @(Get-Content $file)
}

function Test-Map([string]$map) {
    $dir = Join-Path $usermaps $map
    $isMw3 = $mw3Maps -contains $map

    # 1. files (MW3 ports ship the .ff only; no .pak, no _load.ff)
    $files = if ($isMw3) { @("$map.ff", "$map.arena") } else { @("$map.ff", "$map.pak", "${map}_load.ff", "$map.arena") }
    $missing = @($files | Where-Object { -not (Test-Path (Join-Path $dir $_)) })
    $empty = @($files | Where-Object { (Test-Path (Join-Path $dir $_)) -and (Get-Item (Join-Path $dir $_)).Length -eq 0 })
    Check $map 'files' ($missing.Count -eq 0 -and $empty.Count -eq 0) $(if ($missing) { "missing $($missing -join ', ')" } elseif ($empty) { "empty $($empty -join ', ')" } elseif ($isMw3) { 'ff/arena present (MW3 flow)' } else { 'ff/pak/load/arena present' })

    # 2. zone
    $ff = Join-Path $dir "$map.ff"
    if (Test-Path $ff) {
        $verify = Invoke-ZoneTool "verifyzone `"$ff`"" "verify-$map"
        $passed = ($verify.text -match 'passed') -and ($verify.code -eq 0)
        $assets = 0
        $listFile = Join-Path $listing "$map.zone"
        Invoke-ZoneTool "listzone `"$ff`"" "listmap-$map" | Out-Null
        if (Test-Path $listFile) { $assets = @(Get-Content $listFile).Count }
        Check $map 'zone' ($passed -and $assets -gt 1000) "verifyzone=$(if ($passed) { 'passed' } else { 'FAILED' }), $assets assets"
    }
    else {
        Check $map 'zone' $false 'no .ff'
    }

    # 3. arena
    $arena = Join-Path $dir "$map.arena"
    if (Test-Path $arena) {
        $text = [IO.File]::ReadAllText($arena)
        $get = { param($key) if ($text -match "(?m)^\s*$key\s+`"([^`"]*)`"") { $Matches[1] } else { '' } }
        $longname = & $get 'longname'
        $desc = & $get 'description'
        $image = & $get 'mapimage'
        $allies = & $get 'allieschar'
        $axis = & $get 'axischar'
        $gametype = & $get 'gametype'
        $ok = $longname -and $longname -ne $map -and $desc -and $image -and $allies -and $axis -and $gametype
        $detail = "longname=$longname image=$image factions=$allies/$axis modes=$((($gametype -split '\s+') | Where-Object { $_ }).Count)"
        Check $map 'arena' ([bool]$ok) $detail
    }
    else {
        Check $map 'arena' $false 'no .arena'
        $image = ''
    }

    # 4. loadscreen material + image in mwx_ui
    if ($image) {
        $rows = Get-ZoneListing 'mwx_ui'
        $hasImage = $rows -contains "image,$image"
        $hasMaterial = $rows -contains "material,$image"
        Check $map 'loadscreen' ($hasImage -and $hasMaterial) "image=$(if ($hasImage) { 'yes' } else { 'no' }) material=$(if ($hasMaterial) { 'yes' } else { 'no' }) ($image)"
    }

    # 4b. the in-match loading screen (L9): the _load zone's $levelbriefing materials + its image
    $loadFf = Join-Path $dir "${map}_load.ff"
    if (Test-Path $loadFf) {
        $loadList = Join-Path $listing "${map}_load.zone"
        $staleLoad = (-not (Test-Path $loadList)) -or ((Get-Item $loadFf).LastWriteTime -gt (Get-Item $loadList).LastWriteTime)
        if ($staleLoad) { Invoke-ZoneTool "listzone `"$loadFf`"" "listload-$map" | Out-Null }
        if (Test-Path $loadList) {
            $loadRows = @(Get-Content $loadList)
            $brief = ($loadRows -contains 'material,$levelbriefing') -and ($loadRows -contains 'material,$levelbriefingcrossfade')
            $loadImg = @($loadRows | Where-Object { $_ -match '^image,.*loadscreen' }).Count
            Check $map 'load' ($brief -and $loadImg -ge 1) "levelbriefing=$brief image=$(if ($loadImg -ge 1) { 'yes' } else { 'no' })"
        }
        else { Check $map 'load' $false 'no _load zone listing' }
    }
    else { if (-not $isMw3) { Check $map 'load' $false 'no _load.ff' } }

    # 5. map script: loose copy first (it wins), then the port source
    $script = @(
        (Join-Path $repo "data\mwx\maps\mp\$map.gsc"),
        (Join-Path $GameDir "mwx\maps\mp\$map.gsc"),
        (Join-Path $GameDir "zonetool\$map\maps\mp\$map.gsc")
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
    $gsc = ''
    if ($script) {
        $gsc = [IO.File]::ReadAllText($script)
        # _compass::setupminimap sets level.mapsize itself; the literal only exists in scripts that
        # override it, so setupminimap is the proof
        $ok = [bool]($gsc -match 'setupminimap')
        Check $map 'script' $ok "$([IO.Path]::GetFileName($script)): setupminimap=$([bool]($gsc -match 'setupminimap')) mapsize-literal=$([bool]($gsc -match 'mapsize'))"
    }
    else {
        # the port source may be cleaned up; then only the zone listing can prove the script is packed
        # (the zone check above ran listzone on the .ff and wrote asset_listing\h1\<map>.zone)
        $rows = @()
        $listFile = Join-Path $listing "$map.zone"
        if (Test-Path $listFile) { $rows = @(Get-Content $listFile) }
        $inZone = $rows -contains "rawfile,maps/mp/$map.gsc"
        Check $map 'script' $inZone $(if ($inZone) { 'in the zone only (content not checked offline)' } else { 'no loose/source map script and none listed in the zone' })
    }

    # 5b. minimap: the setupminimap material of the map script must be a material of the map zone
    # (mp_fracture 13 Dec: the loose script asked for compass_map_mp_fracture, the zone ships
    # compass_map_mp_cargoship2 - AW renamed the map, and the only ..._fracture row is a stub - so
    # the widget fell back to the checkerboard backing with no error anywhere)
    if ($gsc) {
        $mm = [regex]::Match($gsc, 'setupminimap\(\s*"([^"]+)"')
        if (-not $mm.Success) {
            Check $map 'minimap' $false "$([IO.Path]::GetFileName($script)): no setupminimap material"
        }
        else {
            $mat = $mm.Groups[1].Value
            $zoneRows = Get-ZoneListing $map
            $inZone = $zoneRows -contains "material,$mat"
            Check $map 'minimap' $inZone "$mat material-in-zone=$inZone"
        }
    }
    else {
        # no loose script to read: the zone's own copy cannot be read offline, so only a zone that
        # ships a compass material can pass
        $zoneRows = Get-ZoneListing $map
        $mmRows = @($zoneRows | Where-Object { $_ -match '^material,compass_map_' })
        Check $map 'minimap' ($mmRows.Count -gt 0) $(if ($mmRows.Count) { "no loose script; zone carries $($mmRows[0].Substring(9))" } else { 'no loose script and no compass_map material in the zone' })
    }

    # 6. localized strings (MW3 ports use their own arena longname, no MPUI_* rows)
    if (-not $isMw3) {
        $strings = [IO.File]::ReadAllText((Join-Path $repo 'src\client\component\aw_map_strings.cpp'))
        $name = $map -replace '^mp_', ''
        $key = "MPUI_$($name.ToUpper())"
        $dkey = "MPUI_DESC_MAP_$($name.ToUpper())"
        $ok = ($strings -match [regex]::Escape("`"$key`"")) -and ($strings -match [regex]::Escape("`"$dkey`""))
        Check $map 'strings' $ok "$key/$dkey"
    }

    # 6b. modes (N39): the entities H1's gametypes look up, and the arena's mode list
    if (Test-Path $ff) {
        $entsCache = Join-Path $cacheDir "$map.ents"
        if (-not (Test-Path $entsCache) -or (Get-Item $ff).LastWriteTime -gt (Get-Item $entsCache).LastWriteTime) {
            Invoke-ZoneTool "dumpasset map_ents maps/mp/$map.d3dbsp `"$ff`"" "ents-$map" | Out-Null
            $dumped = Join-Path $GameDir "dump\assets\maps\mp\$map.d3dbsp.ents"
            if (Test-Path $dumped) {
                New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
                Copy-Item $dumped $entsCache -Force
            }
        }
        if (Test-Path $entsCache) {
            $ents = @()
            $text = [IO.File]::ReadAllText($entsCache)
            foreach ($block in [regex]::Matches($text, '\{([^{}]*)\}')) {
                $kv = @{}
                foreach ($m in [regex]::Matches($block.Groups[1].Value, '"([^"]+)"\s+"([^"]*)"')) { $kv[$m.Groups[1].Value] = $m.Groups[2].Value }
                if ($kv.Count) { $ents += $kv }
            }
            $count = { param($field, $value) @($ents | Where-Object { $_.ContainsKey($field) -and $_[$field] -eq $value }).Count }
            $sdBomb = (& $count 'targetname' 'sd_bomb') -gt 0 -and (& $count 'targetname' 'sd_bomb_pickup_trig') -gt 0 -and (& $count 'targetname' 'bombzone') -ge 2
            $sab = (& $count 'targetname' 'sab_bomb_allies') -gt 0 -and (& $count 'targetname' 'sab_bomb_axis') -gt 0
            $kothRadios = & $count 'targetname' 'hq_hardpoint'
            # A1: mwx_mode_tags() spawns a radio + trigger_radius on every hp zone centre when the
            # map carries fewer than 2 hq_hardpoint radios, so a map with >= 2 centres is koth-ready
            # even though its ents ship 0/1 radios (the static dump cannot see the GSC spawn).
            $hpCentres = & $count 'targetname' 'hp_zone_center'
            # D0: only the modes mwx implements (data\mwx\ui_scripts\gamemodes\__init__.lua
            # Standard + Party). ball/gtnw/sr/twar are not implemented and left the lists.
            # hp: H1 maps use hp_zone_trigger; HMW's hp.gsc uses radiotrigger on non-H1 maps (MW3).
            $hpTriggers = (& $count 'targetname' 'hp_zone_trigger') + (& $count 'targetname' 'hp_zone_trigger_augmented')
            $radioTriggers = & $count 'targetname' 'radiotrigger'
            $tdmSpawns = & $count 'classname' 'mp_tdm_spawn'
            $tdmAlliesStart = & $count 'classname' 'mp_tdm_spawn_allies_start'
            $tdmAxisStart = & $count 'classname' 'mp_tdm_spawn_axis_start'
            # PARALLEL-3: AW maps ship no spawn entities at all; their CTF bases are the two sides
            $ctfBases = (& $count 'targetname' 'ctf_zone_allies') + (& $count 'targetname' 'ctf_zone_axis')
            $modeSides = (($tdmAlliesStart -gt 0) -and ($tdmAxisStart -gt 0)) -or ($tdmSpawns -ge 4) -or ($ctfBases -ge 2)
            $modes = [ordered]@{
                dm = $true; war = $true; dz = $true; conf = $true
                infect = $true; gun = $true; slasher = $true; rpg = $true; oic = $true; aon = $true
                cranked = $true; sharpshooter = $true; reinforce = $true; srescue = $true
                mugger = $true; arena = $true; mprops = $true; sas = $true
                # PARALLEL-3: Gunfight/Gridiron/Hunted derive everything at runtime from the map's
                # own entities (sides: start spawns -> tdm spawns -> CTF bases -> bounds; goals:
                # bomb sites -> spawn sides; ball: ball_start -> sab bomb -> centre), so the map
                # needs the two sides only (the same rule as reports\PARALLEL-3-mapdata.md).
                gunfight = $modeSides
                gridiron = $modeSides
                hunted = $modeSides
                dom = (& $count 'targetname' 'flag_primary') -ge 2
                sd = $sdBomb
                sab = ($sab -or $sdBomb)
                hp = (($hpTriggers -ge 2) -or ($radioTriggers -ge 2))
                koth = ((($kothRadios -ge 2) -and ($radioTriggers -ge 1)) -or ($hpCentres -ge 2))
                ph = Test-Path (Join-Path $repo "data\mwx\ph_props\ph_props_$map.csv")
            }
            $listed = @()
            if ($gametype) { $listed = @($gametype -split '\s+' | Where-Object { $_ }) }
            $missing = @($listed | Where-Object { -not $modes.Contains($_) -or -not $modes[$_] })
            $detail = ($modes.Keys | ForEach-Object { "$_=$(if ($modes[$_]) { 'ok' } else { 'NO' })" }) -join ' '
            if ($missing.Count) { $detail += "; not supported by the map but listed: $($missing -join ',')" }
            Check $map 'modes' ($missing.Count -eq 0 -and $modes['ph'] -and $modes['sab']) $detail
        }
        else {
            Check $map 'modes' $false 'no map ents dump'
        }
    }

    # 7. closure (AW-CLOSURE-1)
    Test-Closure $map

    # 7b. materials (AW-FINAL P1): techset/technique/image of every material the zone ships
    Test-Materials $map

    # 8. live
    if ($Port -gt 0) {
        function Rpc([string]$m, $p, [int]$t = 30) {
            $b = @{ method = $m; params = $p } | ConvertTo-Json -Compress -Depth 6
            Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $b -ContentType 'application/json' -TimeoutSec $t
        }
        try {
            $st = (Rpc 'status' @{}).result
            $live = ($st.map -eq $map)
            $detail = "map=$($st.map) in_game=$($st.in_game)"
            if ($live) {
                $exists = (Rpc 'asset_exists' @{ type = 'material'; name = $image }).result
                $size = (Rpc 'gsc_eval' @{ code = 'if (isdefined(level.mapsize)) { mwx_result(level.mapsize) } else { mwx_result("undefined") }' }).result
                $live = $live -and $exists -and ($size -notmatch 'undefined')
                $detail += " loadscreen_exists=$exists mapsize=$size"
            }
            Check $map 'live' ([bool]$live) $detail
        }
        catch {
            Check $map 'live' $false "rpc: $($_.Exception.Message)"
        }
    }
}

# --- which maps ---------------------------------------------------------------------------
$maps = @()
if ($All -or $AllMaps) {
    $maps = @(Get-ChildItem $usermaps -Directory | Where-Object { Test-Path (Join-Path $_.FullName "$($_.Name).arena") } |
        ForEach-Object { $_.Name } | Sort-Object)
    if (-not $AllMaps) {
        # the AW ports are exactly the maps with an MPUI_<NAME> string (aw_map_strings.cpp)
        $ports = Get-AwPortNames
        $maps = @($maps | Where-Object { $ports -contains $_ })
    }
}
elseif ($Map) {
    $maps = @($Map)
}
else {
    throw 'give -Map <load name> or -All'
}

foreach ($m in $maps) { Test-Map $m }

# --- report -------------------------------------------------------------------------------
$failed = @($results | Where-Object { -not $_.ok })
foreach ($r in $results) {
    $state = if ($r.ok) { 'PASS' } else { 'FAIL' }
    Write-Host ("{0,-18} {1,-4} {2,-11} {3}" -f $r.map, $state, $r.check, $r.detail)
}
Write-Host ''
Write-Host ("{0} map(s), {1} check(s), {2} failed" -f $maps.Count, $results.Count, $failed.Count)

if ($Out) {
    $results | ConvertTo-Json -Depth 4 | Set-Content -Path $Out -Encoding UTF8
}
if ($Json) { $results | ConvertTo-Json -Depth 4 }

if ($failed.Count) { exit 1 }
