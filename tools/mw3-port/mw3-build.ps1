# Stage an H1 dump of an MW3 map, generate and fix its CSV, build the zone, verify it, deploy it
# as an MWX usermap. See docs/subsystems/ports/mw3-maps.md sections 4 and 8.
#
# Run mw3-dump.ps1 first (needs the 32-bit MW3 + ZoneTool's zonetool_iw5.exe and zonetool.dll).
param(
    [string]$Map = 'mp_hillside_ss',
    [string]$Mw3 = '',
    [string]$H1 = 'F:\games\Call of Duty Modern Warfare Remastered',
    [string]$X64ZT = 'F:\games\Call of Duty Modern Warfare Remastered\x64zt.exe',
    [switch]$Stage,
    [switch]$Csv,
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
if ($All) { $Stage = $true; $Csv = $true; $Build = $true; $Deploy = $true }
if (-not ($Stage -or $Csv -or $Build -or $Deploy)) { throw 'nothing to do: pass -Stage -Csv -Build -Deploy (or -All)' }
if (-not (Test-Path $X64ZT)) { throw "x64zt not found: $X64ZT" }

$source = Join-Path $Mw3 "dump\$Map"
$tree = Join-Path $H1 "zonetool\$Map"
$csvPath = Join-Path $H1 "zone_source\$Map.csv"

function Invoke-ZoneTool {
    param([string[]]$Arguments)
    Push-Location $H1
    try { & $X64ZT @Arguments 2>&1 } finally { Pop-Location }
}

if ($Stage) {
    if (-not (Test-Path $source)) { throw "no dump at $source (run mw3-dump.ps1 -Map $Map)" }
    if (-not (Test-Path (Join-Path $source "$Map.csv"))) { throw "no CSV in the dump: $source" }
    "staging $source -> $tree"
    robocopy $source $tree /E /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy failed: $LASTEXITCODE" }
}

if ($Csv) {
    if (-not (Test-Path $tree)) { throw "no staged tree at $tree (pass -Stage)" }
    $template = Join-Path $PSScriptRoot "templates\$Map.gsc"
    if (Test-Path $template) {
        $target = Join-Path $tree "maps\mp\$Map.gsc"
        New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
        Copy-Item $template $target -Force
        "map script from templates\$Map.gsc"
    }
    "generatecsv $Map"
    Invoke-ZoneTool @('generatecsv', $Map) | Select-Object -Last 5
    if (-not (Test-Path $csvPath)) { throw "generatecsv wrote no CSV: $csvPath" }

    Copy-Item $csvPath "$csvPath.bak" -Force
    $rows = Get-Content $csvPath
    $added = @()
    foreach ($name in @("maps/mp/$Map.gsc", "maps/mp/${Map}_bots.gsc", "maps/mp/${Map}_fx.gsc", "maps/createfx/${Map}_fx.gsc",
                        "maps/mp/${Map}_precache.gsc", "maps/createart/${Map}_art.gsc",
                        "maps/createart/${Map}_fog.gsc", "maps/createart/${Map}_fog_hdr.gsc")) {
        $file = Join-Path $tree ($name -replace '/', '\')
        if (-not (Test-Path $file)) { continue }
        if ($rows -contains "rawfile,$name") { continue }
        Add-Content $csvPath "rawfile,$name"
        $added += $name
    }
    # CLEAN-STATE M2 (15 Dec): mp_village never got in game - "script link error ... unknown script
    # 'common_scripts/_destructible_types_anim_chicken'" from its precache. generatecsv only pulls such a
    # script in through a model that names it (six_ss: xmodel chicken; village has chicken_black_white),
    # so list each staged common_scripts\*.gsc / maps\animated_models\*.gsc that the map's own scripts call
    # (village precache: the chicken + hanging_sheet_wind_medium) and let the build compile it.
    $callers = ''
    foreach ($own in @("maps\mp\$Map.gsc", "maps\mp\${Map}_precache.gsc", "maps\mp\${Map}_fx.gsc")) {
        $ownPath = Join-Path $tree $own
        if (Test-Path $ownPath) { $callers += [IO.File]::ReadAllText($ownPath).ToLowerInvariant() }
    }
    foreach ($sub in @('common_scripts', 'maps/animated_models')) {
    $common = Join-Path $tree ($sub -replace '/', '\')
    if (Test-Path $common) {
        foreach ($gsc in Get-ChildItem $common -Filter '*.gsc') {
            $name = "$sub/$($gsc.Name)"
            $call = (($sub -replace '/', '\') + '\' + $gsc.BaseName + '::').ToLowerInvariant()
            if (-not $callers.Contains($call)) { continue }
            $rows = Get-Content $csvPath
            if ($rows -contains "rawfile,$name") { continue }
            Add-Content $csvPath "rawfile,$name"
            $added += $name
        }
    }
    }
    if ($added.Count -gt 0) { "added rawfile rows: $($added -join ', ')" } else { 'script block already complete' }
    # CLEAN-STATE G9 (15 Dec): runtime fx gaps (tools\mw3-port\fx-gaps.csv) - stage the effect into the tree
    # and list it; generatecsv never names them (the H1 scripts ask for them by name).
    $gapTable = Join-Path $PSScriptRoot 'fx-gaps.csv'
    $stageRoot = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\work\stage'
    if (Test-Path $pathsFile) { $pj = Get-Content $pathsFile -Raw | ConvertFrom-Json; if ($pj.zones -and $pj.zones.stage) { $stageRoot = $pj.zones.stage } }
    $fxAdded = @()
    foreach ($line in (Get-Content $gapTable | Where-Object { $_ -and -not $_.StartsWith('#') })) {
        $f = $line.Split(',')
        if ($f[0] -ne $Map) { continue }
        $fx = $f[1]; $src = $f[2]
        if ($src -eq 'stage') {
            $from = Join-Path $stageRoot ("mw3_fx_gaps\effects\" + ($fx -replace '/', '\') + '.fxe')
            $to = Join-Path $tree ('effects\' + ($fx -replace '/', '\') + '.fxe')
            if (-not (Test-Path $from)) { throw "fx gap $fx`: no staged $from (x64zt dumpasset fx $fx $($f[3]))" }
            New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null
            Copy-Item $from $to -Force
        } elseif ($src.StartsWith('map:')) {
            $own = $src.Substring(4)
            $from = Join-Path $tree ('effects\' + ($own -replace '/', '\') + '.json')
            $to = Join-Path $tree ('effects\' + ($fx -replace '/', '\') + '.json')
            if (-not (Test-Path $from)) { throw "fx gap $fx`: the map has no $from" }
            New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null
            $text = [IO.File]::ReadAllText($from)
            $needle = '"name": "' + $own + '"'
            if (-not $text.Contains($needle)) { throw "fx gap $fx`: $from has no $needle" }
            [IO.File]::WriteAllText($to, $text.Replace($needle, '"name": "' + $fx + '"'))
        } elseif ($src.StartsWith('mw3:')) {
            # an MW3 shared-zone effect, from its H1 dump (mw3-dump-cdb.ps1 -Map <zone>): the json and
            # the materials it names (their images come from the iwds in the -Textures step)
            $zoneDump = Join-Path $Mw3 ('dump\' + $src.Substring(4))
            $from = Join-Path $zoneDump ('effects\' + ($fx -replace '/', '\') + '.json')
            # H1 asks for some effects under an fx/ prefix (fx/misc/light_glow_industrial) while the MW3
            # dump stores the same effect without it (effects\misc\light_glow_industrial.json): the fx/
            # is H1's folder namespace, not part of the MW3 asset name.
            if (-not (Test-Path $from) -and $fx.StartsWith('fx/')) {
                $from = Join-Path $zoneDump ('effects\' + ($fx.Substring(3) -replace '/', '\') + '.json')
            }
            if (-not (Test-Path $from)) { throw "fx gap $fx`: no $from (mw3-dump-cdb.ps1 -Map $($src.Substring(4)))" }
            $to = Join-Path $tree ('effects\' + ($fx -replace '/', '\') + '.json')
            New-Item -ItemType Directory -Force (Split-Path $to) | Out-Null
            Copy-Item $from $to -Force
            foreach ($mm in [regex]::Matches([IO.File]::ReadAllText($from), '"material": "([^"]+)"')) {
                $mat = $mm.Groups[1].Value
                $mTo = Join-Path $tree "materials\$mat.json"
                if (Test-Path $mTo) { continue }
                $mFrom = Join-Path $zoneDump "materials\$mat.json"
                if (-not (Test-Path $mFrom)) { throw "fx gap $fx`: material $mat not in $zoneDump" }
                Copy-Item $mFrom $mTo -Force
            }
        } else { throw "fx gap $fx`: unknown source '$src'" }
        $rows = Get-Content $csvPath
        if ($rows -contains "fx,$fx") { continue }
        Add-Content $csvPath "fx,$fx"
        $fxAdded += $fx
    }
    if ($fxAdded.Count -gt 0) { "added fx gap rows: $($fxAdded -join ', ')" }
    "rows=$((Get-Content $csvPath).Count) (backup: $csvPath.bak)"
}

if ($Build) {
    "buildzone $Map"
    Invoke-ZoneTool @('buildzone', $Map) | Select-Object -Last 8
    $ff = Join-Path $H1 "zone\$Map.ff"
    if (-not (Test-Path $ff)) { throw "buildzone wrote no zone: $ff" }
    "verifyzone $Map"
    $verify = Invoke-ZoneTool @('verifyzone', $Map)
    $verify | Select-Object -Last 3
    if ($verify -notmatch 'passed') { throw "verifyzone failed for the built zone" }
    Get-ChildItem (Join-Path $H1 'zone') -Filter "$Map.*" | ForEach-Object { "{0,12} {1}" -f $_.Length, $_.Name }
}

if ($Deploy) {
    $target = Join-Path $H1 "hmw-usermaps\$Map"
    New-Item -ItemType Directory -Force $target | Out-Null
    $copied = 0
    foreach ($ext in @('ff', 'pak')) {
        $file = Join-Path $H1 "zone\$Map.$ext"
        if (Test-Path $file) { Copy-Item $file $target -Force; $copied++ }
    }
    if ($copied -eq 0) { throw "nothing to deploy: no $Map.ff in $H1\zone" }
    $arena = Join-Path $PSScriptRoot "templates\$Map.arena"
    if (Test-Path $arena) {
        Copy-Item $arena (Join-Path $target "$Map.arena") -Force
        "arena from templates\$Map.arena"
    }
    "deployed $copied file(s) to $target"
    Get-ChildItem $target | ForEach-Object { "{0,12} {1}" -f $_.Length, $_.Name }
    # MW3-AFTERNOON: the copy in zone\ makes the client treat the map as a stock map
    # (fastfiles::is_stock_map -> usermap_exists false), so it never shows in the MW3 tab.
    # The usermap copy above is the one the game loads; remove the build output.
    foreach ($ext in @('ff', 'pak')) {
        $file = Join-Path $H1 "zone\$Map.$ext"
        if (Test-Path $file) { Remove-Item $file -Force; "removed the zone\ copy: $Map.$ext" }
    }
}

