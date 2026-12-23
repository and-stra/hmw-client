# MWX faction table for every MW3 + AW port (P3, P10, P21) - read-only report.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File tools\factions\faction-table.ps1
#   powershell ... -Map mp_village        # one map
#   powershell ... -Write                 # write docs\subsystems\ports\faction-table.tsv/.md
#
# Sources (all read-only, no game start, no zone build):
#   GAME\hmw-usermaps\<map>\<map>.arena        the arena's allieschar/axischar = game["allies"]/["axis"]
#   GAME\dump\assets\mp\factiontable.csv       the table the game loads (hmw_pre_gfx); columns below
#   src\client\component\factions.cpp          rows the client appends (atlas/sentinel/marines/sas)
#                                              and the localized_strings::override() names
#   data\mwx\scripts\mp_patches\custom_teams.gsc  charset -> body/head/viewhands/voice per weapon class
#   tools\zone-check\index\prior.json          every asset name our zones ship
#   GAME\asset_listing\h1\*.zone               every asset name the game zones ship
#
# factiontable.csv columns (0-based, `_teams.gsc` getteam*col): 1 name, 2 short name, 3 eliminated,
# 4 forfeited, 5 emblem material, 6 hud/soft icon, 7 voice prefix, 8 spawn music, 9 win music,
# 10 flag model, 11 flag carry, 12 flag icon, 13 ctf marker fx, 17 head icon, 18 crate model,
# 19 deploy sound, 20 name key again.
#
# HMW's HUD asks for `<emblem>_soft` (data\cdata\ui_scripts\patches\scoreboard.lua), so a faction
# whose emblem has no `_soft` material logs a missing asset every time its score box draws.
param(
  [string]$Map = "",
  [switch]$Write
)

$ErrorActionPreference = 'Stop'
$Repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$Game = 'F:\games\Call of Duty Modern Warfare Remastered'

$arenaRoot = Join-Path $Game 'hmw-usermaps'
$factionCsv = Join-Path $Game 'dump\assets\mp\factiontable.csv'
$clientRows = Join-Path $Repo 'src\client\component\factions.cpp'
$charsets = Join-Path $Repo 'data\mwx\scripts\mp_patches\custom_teams.gsc'
$priorJson = Join-Path $Repo 'tools\zone-check\index\prior.json'
$listing = Join-Path $Game 'asset_listing\h1'

foreach ($f in @($arenaRoot, $factionCsv, $clientRows, $charsets, $priorJson, $listing)) {
  if (-not (Test-Path $f)) { throw "missing input: $f" }
}

# ---------------------------------------------------------------- shipped asset names
$shipped = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
foreach ($line in [IO.File]::ReadLines($priorJson)) {
  if ($line -match '^\s*"([^"]+)"\s*:') { [void]$shipped.Add($Matches[1]) }
}
Get-ChildItem $listing -Recurse -Filter *.zone | ForEach-Object {
  foreach ($line in [IO.File]::ReadLines($_.FullName)) {
    $i = $line.IndexOf(',')
    if ($i -gt 0 -and $i + 1 -lt $line.Length) { [void]$shipped.Add($line.Substring($i + 1).Trim()) }
  }
}

function Test-Shipped([string]$name) {
  if ([string]::IsNullOrWhiteSpace($name)) { return $false }
  return $shipped.Contains($name.Trim())
}

# ---------------------------------------------------------------- faction table
$rows = @{}
$header = $null
$n = 0
foreach ($line in [IO.File]::ReadLines($factionCsv)) {
  $n++
  $cells = $line -split ','
  if ($n -eq 1) { $header = $cells; continue }
  if ($cells.Count -lt 3 -or [string]::IsNullOrWhiteSpace($cells[0])) { continue }
  $rows[$cells[0].Trim()] = $cells
}
function Cell($key, [int]$col) {
  if ($cellPatches.ContainsKey($key + '#' + $col)) { return $cellPatches[$key + '#' + $col] }
  if (-not $rows.ContainsKey($key)) { return '' }
  $r = $rows[$key]
  if ($col -ge $r.Count) { return '' }
  return $r[$col].Trim()
}

# rows the client appends at runtime (factions.cpp faction_rows[]): ref, template, then the
# column overrides 1 name, 2 short, 5 emblem, 8 spawn music, 9 victory music, 17 head, 18 crate.
# The rows span several lines, so the block is read as one text.
$clientAdded = @{}
$clientColumns = @{}
$clientText = [IO.File]::ReadAllText($clientRows)
$blockStart = $clientText.IndexOf('faction_rows[] =')
if ($blockStart -ge 0) {
  $blockEnd = $clientText.IndexOf('};', $blockStart)
  $block = $clientText.Substring($blockStart, $blockEnd - $blockStart)
  foreach ($m in [regex]::Matches($block, '\{([^{}]*)\}')) {
    $values = [regex]::Matches($m.Groups[1].Value, '"([^"]*)"') | ForEach-Object { $_.Groups[1].Value }
    if ($values.Count -lt 2) { continue }
    $ref = $values[0]
    $clientAdded[$ref] = $values[1]
    $columnMap = @(1, 2, 5, 8, 9, 17, 18)
    $cols = @{}
    for ($i = 0; $i -lt $columnMap.Count -and ($i + 2) -lt $values.Count; $i++) {
      if ($values[$i + 2]) { $cols[$columnMap[$i]] = $values[$i + 2] }
    }
    $clientColumns[$ref] = $cols
  }
}

# localized_strings::override("KEY", "value") from the client
$overrides = @{}
foreach ($line in [IO.File]::ReadLines($clientRows)) {
  if ($line -match 'localized_strings::override\("([^"]+)"\s*,\s*"([^"]*)"\)') {
    $overrides[$Matches[1]] = $Matches[2]
  }
}

# row_patches[] from the client: it rewrites single cells of existing rows at runtime
$cellPatches = @{}
foreach ($line in [IO.File]::ReadLines($clientRows)) {
  if ($line -match '^\s*\{\s*"([a-z0-9_]+)"\s*,\s*(\d+)\s*,\s*"([^"]*)"\s*\}') {
    $cellPatches[$Matches[1] + '#' + $Matches[2]] = $Matches[3]
  }
}
function Localized([string]$key) {
  if ([string]::IsNullOrWhiteSpace($key)) { return '' }
  if ($overrides.ContainsKey($key)) { return $overrides[$key] }
  return $key
}

# ---------------------------------------------------------------- charsets (bodies/hands/voice)
# custom_teams.gsc: `<charset>_<class>_main() { self setmodel("..."); self attach("head..."); self
# setviewmodel("..."); self.voice = "..."; }` and `case "<charset>":` in register_charset.
$charsetBodies = @{}
$charsetAlias = @{}
$current = $null
$pendingCases = @()
foreach ($line in [IO.File]::ReadLines($charsets)) {
  if ($line -match '^\s*case\s+"([a-z0-9_]+)"\s*:\s*$') {
    $pendingCases += $Matches[1]
  }
  elseif ($line -match 'game\[team \+ "_model"\]\["(ASSAULT|SMG|LMG)"\]\s*=\s*::([a-z0-9_]+);') {
    $target = $Matches[2] -replace '_(assault|smg|lmg)_main$', ''
    foreach ($c in $pendingCases) { $charsetAlias[$c] = $target }
    $pendingCases = @()
  }
  elseif ($line -match '^([a-z0-9_]+)_(assault|smg|lmg)_main\(\)') {
    $current = $Matches[1]
    if (-not $charsetBodies.ContainsKey($current)) { $charsetBodies[$current] = @{} }
  }
  elseif ($line -match '^[a-zA-Z0-9_]+\s*\(' -or $line -match '^[a-zA-Z0-9_]+\s*$') {
    # a function definition that is not a charset main: the body we were reading ended
    $current = $null
  }
  elseif ($current -and $line -match 'self setmodel\(\s*"([^"]+)"') {
    $charsetBodies[$current]['body'] = $Matches[1]
  }
  elseif ($current -and $line -match 'self attach\(\s*"([^"]+)"') {
    if (-not $charsetBodies[$current].ContainsKey('head')) { $charsetBodies[$current]['head'] = $Matches[1] }
  }
  elseif ($current -and $line -match 'self setviewmodel\(\s*"([^"]+)"') {
    $charsetBodies[$current]['hands'] = $Matches[1]
  }
  elseif ($current -and $line -match 'self\.voice\s*=\s*"([^"]+)"') {
    $charsetBodies[$current]['voice'] = $Matches[1]
  }
}

# ---------------------------------------------------------------- arenas
$arenas = Get-ChildItem $arenaRoot -Filter *.arena -Recurse
if ($Map) { $arenas = $arenas | Where-Object { $_.BaseName -eq $Map } }
if (-not $arenas) { throw "no arena found for '$Map'" }

$records = @()
foreach ($a in $arenas) {
  $text = [IO.File]::ReadAllText($a.FullName)
  $mapName = $a.BaseName
  $desc = ''
  if ($text -match 'description\s+"([^"]*)"') { $desc = $Matches[1] }

  # MW3 / AW from the faction pair: AW's arenas name Atlas vs Sentinel, MW3's name the MW3
  # factions; anything else (the WaW ports: marines_waw/japanese/german) is out of scope here
  $alliesKey = ''
  $axisKey = ''
  if ($text -match 'allieschar\s+"([^"]*)"') { $alliesKey = $Matches[1] }
  if ($text -match 'axischar\s+"([^"]*)"') { $axisKey = $Matches[1] }
  $awFactions = @('atlas', 'sentinel')
  $mw3Factions = @('delta', 'ic', 'pmcmw3', 'africa', 'russian', 'sas', 'gign', 'militia', 'tf141',
                   'opfor', 'seals', 'rangers', 'marines')
  $kind = 'other'
  if ($awFactions -contains $alliesKey -or $awFactions -contains $axisKey) { $kind = 'AW' }
  elseif ($mw3Factions -contains $alliesKey -or $mw3Factions -contains $axisKey) { $kind = 'MW3' }

  foreach ($side in @(@('allies', 'allieschar'), @('axis', 'axischar'))) {
    $key = ''
    if ($text -match ($side[1] + '\s+"([^"]*)"')) { $key = $Matches[1] }

    $rec = [ordered]@{
      map       = $mapName
      kind      = $kind
      side      = $side[0]
      faction   = $key
      name      = ''
      short     = ''
      emblem    = ''
      soft      = ''
      head      = ''
      body      = ''
      hands     = ''
      voice     = ''
      spawn     = ''
      win       = ''
      crate     = ''
      flag      = ''
      problems  = ''
    }

    $problems = @()
    if (-not $key) {
      $problems += 'arena has no ' + $side[1]
    }
    else {
      # a client-added row inherits the template's columns, then overrides its own
      $source = $key
      $clientRow = $false
      if (-not $rows.ContainsKey($key) -and $clientAdded.ContainsKey($key)) {
        $source = $clientAdded[$key]
        $clientRow = $true
      }
      elseif (-not $rows.ContainsKey($key)) {
        $problems += 'no factiontable row'
      }

      $rec.name = Localized((Cell $source 1))
      $rec.short = Localized((Cell $source 2))
      $rec.emblem = Cell $source 5
      $rec.soft = Cell $source 6
      $rec.head = Cell $source 17
      $rec.spawn = Cell $source 8
      $rec.win = Cell $source 9
      $rec.crate = Cell $source 18
      $rec.flag = Cell $source 10

      if ($clientRow -and $clientColumns.ContainsKey($key)) {
        $cols = $clientColumns[$key]
        if ($cols.ContainsKey(1)) { $rec.name = Localized($cols[1]) }
        if ($cols.ContainsKey(2)) { $rec.short = Localized($cols[2]) }
        if ($cols.ContainsKey(5)) { $rec.emblem = $cols[5] }
        if ($cols.ContainsKey(8)) { $rec.spawn = $cols[8] }
        if ($cols.ContainsKey(9)) { $rec.win = $cols[9] }
        if ($cols.ContainsKey(17)) { $rec.head = $cols[17] }
        if ($cols.ContainsKey(18)) { $rec.crate = $cols[18] }
      }

      $charset = $key
      if ($charsetAlias.ContainsKey($key)) { $charset = $charsetAlias[$key] }
      if ($charsetBodies.ContainsKey($charset)) {
        $rec.body = $charsetBodies[$charset]['body']
        $rec.hands = $charsetBodies[$charset]['hands']
        $rec.voice = $charsetBodies[$charset]['voice']
        $rec.head = $charsetBodies[$charset]['head']
        if ($rec.voice -eq 'american' -and $mw3Factions -contains $key -and $key -ne 'tf141' -and $key -ne 'rangers' -and $key -ne 'seals') {
          $problems += 'voice american (no MW3/AW voice in the zones)'
        }
      }
      else {
        $problems += "no charset in custom_teams.gsc (bodies = template's)"
      }

      # only the factions HMW added are checked against the zones; the stock H1 rows carry H1's
      # own bodies/voices and their empty crate (militia) is stock behaviour
      $stockFactions = @('tf141', 'rangers', 'seals', 'russian', 'opfor', 'militia')
      $added = ($mw3Factions -contains $key) -and -not ($stockFactions -contains $key)
      foreach ($pair in @(@('emblem', $rec.emblem), @('head icon', $rec.head), @('body', $rec.body),
                          @('hands', $rec.hands), @('crate', $rec.crate), @('flag', $rec.flag),
                          @('spawn music', $rec.spawn), @('win music', $rec.win))) {
        if (-not $pair[1]) {
          if ($added -or $pair[0] -eq 'emblem' -or $pair[0] -eq 'flag') { $problems += ('no ' + $pair[0]) }
        }
        elseif (-not (Test-Shipped $pair[1])) { $problems += ('missing ' + $pair[0] + ' ' + $pair[1]) }
      }

      # HMW's HUD probes <emblem>_soft (scoreboard.lua): a faction without it logs a missing asset
      if ($rec.emblem -and -not (Test-Shipped ($rec.emblem + '_soft'))) {
        $problems += ('no ' + $rec.emblem + '_soft (HUD probe)')
      }
    }

    $rec.problems = ($problems -join '; ')
    $records += [pscustomobject]$rec
  }
}

# ---------------------------------------------------------------- output
$cols = @('map', 'kind', 'side', 'faction', 'name', 'short', 'emblem', 'soft', 'head', 'body',
          'hands', 'voice', 'spawn', 'win', 'crate', 'flag', 'problems')
$tsv = ($cols -join "`t")
foreach ($r in $records) {
  $tsv += "`n" + (($cols | ForEach-Object { "$($r.$_)" }) -join "`t")
}

$bad = $records | Where-Object { $_.problems -and $_.kind -ne 'other' }
$summary = @()
$summary += "# Faction table, MW3 + AW ports ($(($records | Where-Object { $_.kind -ne 'other' }).Count / 2) maps)"
$summary += ''
$summary += "Generated by ``tools\factions\faction-table.ps1`` (read-only: arenas, ``mp/factiontable.csv``,"
$summary += '``factions.cpp`` rows + cell patches + name overrides, ``custom_teams.gsc`` charsets, the'
$summary += "shipped asset names). The per-map/per-side table is ``faction-table.tsv``."
$summary += ''
$summary += "## Mismatches ($($bad.Count) of $((($records | Where-Object { $_.kind -ne 'other' }).Count)) faction rows)"
$summary += ''
$summary += 'Grouped; the full list per map is in the TSV `problems` column.'
$summary += ''
$summary += '| what | rows | maps |'
$summary += '|---|---|---|'
foreach ($g in ($bad | Group-Object problems | Sort-Object Count -Descending)) {
  $maps = ($g.Group | ForEach-Object { $_.map } | Sort-Object -Unique) -join ', '
  $summary += "| $($g.Name) | $($g.Count) | $maps |"
}
$summary += ''
$summary += '## Needs a zone build (assets no zone ships)'
$summary += ''
$summary += '- `faction_128_sas_soft`: the client-added `sas` row (mp_aground_ss, mp_italy, mp_meteora)'
$summary += '  uses `faction_128_sas`; only `_fade` exists, and `scoreboard.lua` probes `<emblem>_soft`'
$summary += '  (`faction_128_sas_soft` miss in console-errors.log, 17 Dec). Stage it as a copy of'
$summary += '  `faction_128_sas` into mwx_ui (part `aw_factions`), or give the row an emblem that has'
$summary += '  a soft variant.'
$summary += '- MW3 + AW faction **voices**: every MW3 charset in `custom_teams.gsc` sets'
$summary += '  `self.voice = "american"` (russian = "russian"), so PMC/Africa Militia/Inner Circle/Delta/'
$summary += '  GIGN/Atlas/Sentinel speak American. Needs the MW3/AW voice files.'
$summary += '- MW3 flag **icons** (column 12 `objpoint_flag_<faction>`) are empty for the five MW3 rows; the'
$summary += '  HUD flag icon falls back. Cosmetic, needs the MW3 icons.'
$summary += ''
$summary += '## Fixed in the client (this branch)'
$summary += ''
$summary += '- `factions.cpp` patches these cells of the existing MW3 rows (every value is a shipped asset):'
$summary += '  africa spawn/win music `mp_spawn_africa`/`mp_victory_africa` (were `*_rumw3`, absent),'
$summary += '  africa head icon `faction_128_af` (was Inner Circle''s), pmcmw3 head icon `faction_128_pmc`,'
$summary += '  flags `prop_flag_africa|pmc|ic|delta|gign` + `_carry` (were `prop_flag_<faction>`, absent),'
$summary += '  crates `com_plasticcase_africa|pmcmw3|ic|delta|gign` (column was empty - the HQ crate drew'
$summary += '  the militia crate, P21), and column 20 `MP_<faction>` (was `MP_<faction>_NAME`, no string).'
$summary += '  atlas/sentinel inherit delta''s/gign''s patched crate and flag.'
$summary += '- `factions.cpp` also gives the client-added rows their own crate: atlas `com_plasticcase_atlas`,'
$summary += '  sentinel `com_plasticcase_sentinel`, sas `com_plasticcase_sas` (their templates'' crates are'
$summary += '  delta/gign''s and `com_plasticcase_tf141`, which no zone ships - the model is'
$summary += '  `com_plasticcase_taskforce141`; the stock tf141 row still names the absent one).'
$summary += ''
$summary += '## Read this'
$summary += ''
$summary += '- `name`/`short` are the resolved strings: `factions.cpp` `localized_strings::override()`'
$summary += '  first, then the factiontable key.'
$summary += '- `body`/`hands`/`voice` come from `custom_teams.gsc`; a faction with no charset case keeps'
$summary += "  the template's bodies (the port's bodies then do not match its name - the Offshore case)."
$summary += '- HMW''s own usermaps (`mp_alpha`, `mp_lambeth`, ...) have no `.arena` at all (backlog X23), so'
$summary += '  they run with H1''s default factions (Militia vs TF 141) whatever the map is - that is the'
$summary += '  Village/Offshore/Drift report if the arena is missing, not the table. The in-game proof is'
$summary += '  the `[mwx-faction] <map>: allies=.. axis=..` line (`mwx_faction_music.gsc`).'

if ($Write) {
  $outDir = Join-Path $Repo 'docs\subsystems\ports'
  New-Item -ItemType Directory -Force -Path $outDir | Out-Null
  [IO.File]::WriteAllText((Join-Path $outDir 'faction-table.tsv'), $tsv + "`n", [Text.UTF8Encoding]::new($false))
  [IO.File]::WriteAllText((Join-Path $outDir 'faction-table.md'), (($summary -join "`n") + "`n"), [Text.UTF8Encoding]::new($false))
  "wrote docs\subsystems\ports\faction-table.tsv ($($records.Count) rows) and faction-table.md"
}
else {
  $tsv
  ''
  ($summary -join "`n")
}

