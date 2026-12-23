# W0 reference lint (CLEANUP-PLAN.md): run tools\zone-check\zone_check.py refs with the paths of
# this machine. Reports\lint.md in the workspace; exits 1 when the lint has an error.
#
#   powershell -File tools\zone-check\refs.ps1 [-Out <file>] [-Json <file>] [-Quiet]
#
# The load set is the per-zone asset listing the game ships (asset_listing\h1\*.zone) plus the
# merged build CSVs of our zones (zone_source\*.csv); localized keys come from the stock H1 dump,
# the localizedstrings dumps on this machine and our own localize sources.
param(
    [string]$Out = "",
    [string]$Json = "",
    [switch]$Quiet
)
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$workspace = Join-Path (Split-Path -Parent $repo) "hmw-workspace"
$game = if ($env:HMW_GAME_DIR) { $env:HMW_GAME_DIR } else { "F:\games\Call of Duty Modern Warfare Remastered" }
$dumpRoot = Join-Path $workspace "work\dump"
$refs = "F:\refs"
$pathsFile = Join-Path $workspace "paths.json"
if (Test-Path $pathsFile) {
    $doc = Get-Content $pathsFile -Raw | ConvertFrom-Json
    if ($doc.games -and $doc.games.mwr_hmw) { $game = $doc.games.mwr_hmw }
    if ($doc.zones -and $doc.zones.dump) { $dumpRoot = $doc.zones.dump }
    if ($doc.refs) { $refs = $doc.refs }
}
if (-not $Out) { $Out = Join-Path $workspace "reports\lint.md" }

$python = $null
foreach ($candidate in @((Join-Path $workspace "tools\python\python.exe"), (Get-Command py -ErrorAction SilentlyContinue).Source, (Get-Command python -ErrorAction SilentlyContinue).Source)) {
    if ($candidate -and (Test-Path $candidate)) { $python = $candidate; break }
}
if (-not $python) { throw "python is required for the reference lint (workspace tools\python, py -3 or python on PATH)" }
$pythonArgs = @()
$tool = Join-Path $PSScriptRoot "zone_check.py"

$lintArgs = @($tool, "refs", "--out", $Out)
if ($Quiet) { $lintArgs += "--quiet" }
if ($Json) { $lintArgs += @("--json", $Json) }

# load set: every per-zone asset listing the game ships + our merged build CSVs
Get-ChildItem -Path (Join-Path $game "asset_listing\h1") -Filter *.zone -ErrorAction SilentlyContinue | ForEach-Object {
    $lintArgs += @("--load-set", ("{0}={1}" -f $_.BaseName, $_.FullName))
}
# our zones: the startup list in patches.cpp, the transient zones and the mod zones.
# (zone_source also holds parked AW zones and probes, which no client loads.)
$patches = Join-Path $repo "src\client\component\patches.cpp"
$startupZones = @()
if (Test-Path $patches) {
    $text = Get-Content $patches -Raw
    $match = [regex]::Match($text, 'std::vector<std::string>\s+zones\s*\{(.*?)\};', 'Singleline')
    if ($match.Success) { $startupZones = [regex]::Matches($match.Groups[1].Value, '"([^"]+)"') | ForEach-Object { $_.Groups[1].Value } }
}
$loadedZones = @($startupZones) + @("hmw_pre_gfx", "hmw_files", "hmw_post_gfx", "hmw_common")
foreach ($name in $loadedZones) {
    $csv = Join-Path $game "zone_source\$name.csv"
    if (Test-Path $csv) { $lintArgs += @("--load-set", ("{0}={1}" -f $name, $csv)) }
}
Get-ChildItem -Path (Join-Path $game "zone_source") -Filter "mp_*_tr.csv" -ErrorAction SilentlyContinue | ForEach-Object {
    $lintArgs += @("--load-set", ("{0}={1}" -f $_.BaseName, $_.FullName))
}
Get-ChildItem -Path (Join-Path $game "zone_source") -Filter "mod*.csv" -ErrorAction SilentlyContinue | ForEach-Object {
    $lintArgs += @("--load-set", ("{0}={1}" -f $_.BaseName, $_.FullName))
}
# map zones: the dumped `*_load` zones hold the per-map models and materials
Get-ChildItem -Path (Join-Path $game "dump") -Directory -ErrorAction SilentlyContinue | Where-Object {
    $_.Name -match '_load$'
} | ForEach-Object {
    $lintArgs += @("--load-set", ("{0}={1}" -f $_.Name, $_.FullName))
}

# WAW (23 Dec): the 23 WaW usermap zones. The installed folder (hmw-usermaps\mp_waw_*) holds only
# the .ff/.pak, so the zone's asset list is its build source in zonetool (the same CSV the deployed
# .ff was built from: effects, models, sounds). The map cards the WAW tab names
# (loadscreen_mp_waw_<map>, ui_scripts\waw_maps) are staged for the mwx_ui build in
# work\stage\mwx_ui_waw; they are a load set of their own until the zone build takes them.
# Both are read-only.
$usermaps = Join-Path $game "hmw-usermaps"
if (Test-Path $usermaps) {
    Get-ChildItem -Path $usermaps -Directory -Filter "mp_waw_*" -ErrorAction SilentlyContinue | ForEach-Object {
        $csv = Join-Path $game ("zonetool\{0}\{0}.csv" -f $_.Name)
        if (Test-Path $csv) { $lintArgs += @("--load-set", ("{0}={1}" -f $_.Name, $csv)) }
    }
}
$wawStage = Join-Path $workspace "work\stage\mwx_ui_waw"
if (Test-Path $wawStage) { $lintArgs += @("--load-set", ("mwx_ui_waw={0}" -f $wawStage)) }

# localized keys: the stock H1 dump + every localizedstrings dump on this machine + our sources
$stockLocalize = Join-Path $refs "binaries\h1_dump\h1_dump\localize.json"
if (Test-Path $stockLocalize) { $lintArgs += @("--localize", $stockLocalize) }
foreach ($root in @($refs, (Join-Path $game "dump"), $dumpRoot)) {
    if (-not (Test-Path $root)) { continue }
    Get-ChildItem -Path $root -Recurse -Directory -Filter localizedstrings -ErrorAction SilentlyContinue |
        ForEach-Object { $lintArgs += @("--localize", $_.FullName) }
}
Get-ChildItem -Path (Join-Path $repo "data\zonetool") -Recurse -Directory -Filter localizedstrings -ErrorAction SilentlyContinue |
    ForEach-Object { $lintArgs += @("--localize", $_.FullName) }

# our content, the weapon def dumps and the installed maps
$lintArgs += @("--content", (Join-Path $repo "data\mwx"))
$lintArgs += @("--content", (Join-Path $repo "data\mods"))
# built zone sources first: they carry the build-time changes (hasTransientModels, repointed models)
Get-ChildItem -Path (Join-Path $game "zonetool") -Directory -ErrorAction SilentlyContinue | Where-Object {
    $_.Name -match '^(mwx_|hmw_gameplay$|hmw_weapons$|hmw_nightshade$|hmw_mwr_weapons$)'
} | ForEach-Object {
    if (Test-Path (Join-Path $_.FullName "weapons")) { $lintArgs += @("--weapons", $_.FullName) }
}
Get-ChildItem -Path $dumpRoot -Directory -ErrorAction SilentlyContinue | Where-Object {
    $_.Name -match '^(mwx_|hmw_gameplay$|hmw_weapons$|hmw_nightshade$|hmw_mwr_weapons$)'
} | ForEach-Object {
    if (Test-Path (Join-Path $_.FullName "weapons")) { $lintArgs += @("--weapons", $_.FullName) }
}
$maps = Join-Path $game "hmw-usermaps"
if (Test-Path $maps) { $lintArgs += @("--maps", $maps) }
$lintArgs += @("--overrides-src", (Join-Path $repo "src\client"))
$transients = Join-Path $repo "tools\zone\transients.csv"
if (Test-Path $transients) { $lintArgs += @("--transients", $transients) }
$gscSource = "F:\cod-gsc-source"
if (Test-Path $pathsFile) { $doc2 = Get-Content $pathsFile -Raw | ConvertFrom-Json; if ($doc2.gsc_source) { $gscSource = $doc2.gsc_source } }
foreach ($name in @("H1-GSC", "HMW-GSC")) {
    $root = Join-Path $gscSource $name
    if (Test-Path $root) { $lintArgs += @("--hmw-src", $root) }
}

# the refs load set is thousands of arguments; a response file keeps the launch under the Windows
# 32K command line limit (the old direct call failed with "filename or extension is too long")
$argsFile = Join-Path $env:TEMP ("zone-check-refs-{0}.args" -f (Get-Date -Format 'yyyyMMddHHmmss'))
Set-Content -Path $argsFile -Value ($lintArgs | Where-Object { $_ -ne $tool }) -Encoding ASCII
try {
    & $python @pythonArgs $tool --args-file $argsFile
    $code = $LASTEXITCODE
} finally {
    Remove-Item $argsFile -Force -ErrorAction SilentlyContinue
}
exit $code

