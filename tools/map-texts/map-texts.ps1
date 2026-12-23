# MWX map texts for the MW3 + AW ports (P2, P13) - read-only report.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\map-texts\map-texts.ps1
#   powershell ... -Write        # write docs\subsystems\ports\map-texts.tsv/.md
#
# The private-match details window shows two lines per map: `description` (one line, stock-MWR
# length) and `game` (the smaller second line). The map list reads
# data\mwx\ui_scripts\mw3_maps\__init__.lua and ...\aw_maps\__init__.lua, not the .arena; an entry
# may carry the text itself or a MPUI_DESC_MAP_* key, which the client fills in
# (src\client\component\aw_map_strings.cpp, and HMW's own strings for its MW3 maps).
#
# Status per entry:
#   ok        text, <= 90 characters, game line set
#   long      text longer than 90 characters
#   raw key   the key is not defined anywhere (the window would print the key)
#   missing   no description at all
#   no entry  the map has an arena in GAME\hmw-usermaps but no row in either table (not selectable)
param(
  [switch]$Write
)

$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$Game = 'F:\games\Call of Duty Modern Warfare Remastered'

$mw3Lua = Join-Path $Repo 'data\mwx\ui_scripts\mw3_maps\__init__.lua'
$awLua = Join-Path $Repo 'data\mwx\ui_scripts\aw_maps\__init__.lua'
$clientStrings = Join-Path $Repo 'src\client\component\aw_map_strings.cpp'
$factionCpp = Join-Path $Repo 'src\client\component\factions.cpp'
$hmwStrings = Join-Path $Game 'dump\eng_hmw_common\localizedstrings'
$arenaRoot = Join-Path $Game 'hmw-usermaps'
$maxLength = 90

# localized strings the client registers (aw_map_strings.cpp, factions.cpp)
$clientKeys = @{}
foreach ($file in @($clientStrings, $factionCpp)) {
  foreach ($m in [regex]::Matches([IO.File]::ReadAllText($file), '\{"([A-Z0-9_]+)"\s*,\s*"([^"]*)"\}')) {
    $clientKeys[$m.Groups[1].Value] = $m.Groups[2].Value
  }
  foreach ($m in [regex]::Matches([IO.File]::ReadAllText($file), 'localized_strings::override\("([^"]+)"\s*,\s*"([^"]*)"\)')) {
    $clientKeys[$m.Groups[1].Value] = $m.Groups[2].Value
  }
}

function Resolve-Text([string]$value) {
  if ([string]::IsNullOrWhiteSpace($value)) { return @('', 'missing') }
  if ($value -notmatch '^[A-Z0-9_]+$') { return @($value, 'ok') }

  if ($clientKeys.ContainsKey($value)) { return @($clientKeys[$value], 'ok') }

  $file = Join-Path $hmwStrings $value
  if (Test-Path $file) {
    $text = ([IO.File]::ReadAllText($file)).Trim()
    if ($text -and $text -ne $value) { return @($text, 'ok') }
  }

  return @($value, 'raw key')
}

function Read-Table([string]$path, [string]$kind) {
  $text = [IO.File]::ReadAllText($path)
  $rows = @()
  foreach ($m in [regex]::Matches($text, '\{\s*loadName\s*=\s*"([^"]*)"[^{}]*\}')) {
    $entry = $m.Value
    $row = [ordered]@{ kind = $kind; map = $m.Groups[1].Value; name = ''; description = ''; length = 0; game = ''; status = ''; source = '' }
    if ($entry -match 'name\s*=\s*"([^"]*)"') { $row.name = $Matches[1] }
    if ($entry -match 'description\s*=\s*"([^"]*)"') { $row.description = $Matches[1] }
    if ($entry -match 'game\s*=\s*"([^"]*)"') { $row.game = $Matches[1] }

    $resolved = Resolve-Text $row.description
    $text2 = $resolved[0]
    $status = $resolved[1]
    $row.source = if ($row.description -match '^[A-Z0-9_]+$') { 'key ' + $row.description } else { 'written' }
    $row.length = $text2.Length
    if ($status -eq 'ok' -and $text2.Length -gt $maxLength) { $status = 'long' }
    if ($status -eq 'ok' -and -not $row.game) { $status = 'no game line' }
    $row.description = $text2
    $row.status = $status
    $rows += [pscustomobject]$row
  }
  return $rows
}

$rows = @()
$rows += Read-Table $mw3Lua 'MW3'
$rows += Read-Table $awLua 'AW'

# every installed MW3/AW port needs a row: an arena without one cannot be picked in the lobby
$known = $rows | ForEach-Object { $_.map }
foreach ($arena in Get-ChildItem $arenaRoot -Filter *.arena -Recurse) {
  $mapName = $arena.BaseName
  if ($known -contains $mapName) { continue }

  $text = [IO.File]::ReadAllText($arena.FullName)
  $allies = ''
  $axis = ''
  if ($text -match 'allieschar\s+"([^"]*)"') { $allies = $Matches[1] }
  if ($text -match 'axischar\s+"([^"]*)"') { $axis = $Matches[1] }
  $aw = @('atlas', 'sentinel')
  $mw3 = @('delta', 'ic', 'pmcmw3', 'africa', 'russian', 'sas', 'gign', 'militia', 'tf141', 'opfor',
           'seals', 'rangers', 'marines')
  $waw = @('german', 'japanese', 'marines_waw')
  if ($waw -contains $allies -or $waw -contains $axis) { continue }
  if ($aw -contains $allies -or $aw -contains $axis) { $kind = 'AW' }
  elseif ($mw3 -contains $allies -or $mw3 -contains $axis) { $kind = 'MW3' }
  else { continue }

  $desc = ''
  if ($text -match 'description\s+"([^"]*)"') { $desc = $Matches[1] }
  $rows += [pscustomobject][ordered]@{
    kind = $kind; map = $mapName; name = ''; description = $desc; length = $desc.Length;
    game = ''; status = 'no entry'; source = 'arena only'
  }
}

$cols = @('kind', 'map', 'name', 'description', 'length', 'game', 'status', 'source')
$tsv = ($cols -join "`t")
foreach ($r in ($rows | Sort-Object kind, name)) {
  $tsv += "`n" + (($cols | ForEach-Object { "$($r.$_)" }) -join "`t")
}

$bad = $rows | Where-Object { $_.status -ne 'ok' }
$summary = @()
$summary += "# Map texts, MW3 + AW ports ($($rows.Count) entries)"
$summary += ''
$summary += "Generated by ``tools\map-texts\map-texts.ps1``. ``description`` is the one-line text under"
$summary += "the map name in the private-match details window, ``game`` the smaller second line; the"
$summary += "per-map table is ``map-texts.tsv``. Rule: one written line, at most $maxLength characters,"
$summary += 'then the game name on the second line.'
$summary += ''
$summary += "## Not ok ($($bad.Count))"
$summary += ''
if ($bad.Count) {
  $summary += '| map | kind | status | description | source |'
  $summary += '|---|---|---|---|---|'
  foreach ($r in ($bad | Sort-Object kind, map)) {
    $summary += "| $($r.map) | $($r.kind) | $($r.status) | $($r.description) | $($r.source) |"
  }
}
else {
  $summary += 'Every MW3 and AW port has a one-line text (<= ' + $maxLength + ' characters) and a game line.'
}
$summary += ''
$summary += '## Notes'
$summary += ''
$summary += '- `raw key`: the entry names a `MPUI_DESC_MAP_*` key that neither `aw_map_strings.cpp` nor'
$summary += "  HMW's own strings define; the window would print the key."
$summary += '- `no entry`: the map has an arena in `GAME\hmw-usermaps` but no row in `mw3_maps` or'
$summary += '  `aw_maps`, so the MW3/AW tab cannot list it at all (the Plutonium ports until 23 Dec).'

if ($Write) {
  $outDir = Join-Path $Repo 'docs\subsystems\ports'
  New-Item -ItemType Directory -Force -Path $outDir | Out-Null
  [IO.File]::WriteAllText((Join-Path $outDir 'map-texts.tsv'), $tsv + "`n", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText((Join-Path $outDir 'map-texts.md'), (($summary -join "`n") + "`n"), [Text.UTF8Encoding]::new($false))
  "wrote docs\subsystems\ports\map-texts.tsv ($($rows.Count) rows) and map-texts.md"
}
else {
  $tsv
  ''
  ($summary -join "`n")
}
