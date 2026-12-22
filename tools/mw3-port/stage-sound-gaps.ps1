# MW3 ports: sound aliases a map script asks for at runtime that generatecsv does not list
# (CF3-FX, 17 Dec 2026).
#
#   powershell -File tools\mw3-port\stage-sound-gaps.ps1
#   powershell -File tools\mw3-port\stage-sound-gaps.ps1 -Map mp_village
#
# Run after `mw3-build.ps1 -Map <map> -Csv` and before `-Build -Deploy`: -Csv regenerates
# zone_source\<map>.csv and drops rows generatecsv never sees.
#
#  mp_morningwood: sound,smallfire - the HMW stock alias (mp_afghan ships it); dumped from the
#                  installed mp_afghan.ff into zonetool\mp_morningwood\sounds\smallfire.json.
#  mp_village:     ambientplay("ambient_mp_village") in the map script - MW3's own alias file was
#                  not converted by the dump. Staged from the port's other ambient alias pair
#                  (ambient_mp_morningwood*) pointed at MW3's mountain-farm ambient track
#                  (sound/ambient/amb_mp_mountainfarm_lr.mp3 in main\iw_11.iwd); assumed stand-in.
# Anything written stays on F: (build-source files, not in the repo).
param(
    [string[]]$Maps = @(),
    [string]$GameDir = 'F:\games\Call of Duty Modern Warfare Remastered',
    [string]$X64ZT = 'F:\games\Call of Duty Modern Warfare Remastered\x64zt.exe'
)
$ErrorActionPreference = 'Stop'
$list = @($Maps | ForEach-Object { $_ -split '[,\s]+' } | Where-Object { $_ })
if ($list.Count -eq 0) { $list = @('mp_morningwood', 'mp_village') }
$treeRoot = Join-Path $GameDir 'zonetool'
$srcRoot = Join-Path $GameDir 'zone_source'
$enc = New-Object System.Text.UTF8Encoding($false)

function Ensure-Row([string]$csv, [string]$row) {
    if (-not (Test-Path $csv)) { throw "no $csv (run mw3-build.ps1 -Map <map> -Csv first)" }
    if (@(Get-Content $csv) -contains $row) { return $false }
    Add-Content -Path $csv -Value $row
    return $true
}

foreach ($m in $list) {
    $tree = Join-Path $treeRoot $m
    if (-not (Test-Path $tree)) { throw "no build source $tree" }
    if ($m -eq 'mp_morningwood') {
        $dst = Join-Path $tree 'sounds\smallfire.json'
        if (-not (Test-Path $dst)) {
            $tmp = 'F:\hmw-workspace\tmp\sound-gap-smallfire'
            if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
            New-Item -ItemType Directory -Force $tmp | Out-Null
            $ff = Join-Path $GameDir 'hmw-usermaps\mp_afghan\mp_afghan.ff'
            Push-Location $tmp
            try {
                $out = & $X64ZT -game h1 -path $GameDir dumpasset sound smallfire "`"$ff`"" 2>&1
                if (($out -join "`n") -notmatch 'dumped to') { throw "dumpasset sound smallfire failed: $($out | Select-Object -Last 3)" }
            } finally { Pop-Location }
            $src = Join-Path $tmp 'dump\assets\sounds\smallfire.json'
            if (-not (Test-Path $src)) { throw "no $src from dumpasset" }
            New-Item -ItemType Directory -Force (Split-Path $dst) | Out-Null
            Copy-Item $src $dst -Force
            Remove-Item -Recurse -Force $tmp
            "staged $dst"
        }
        if (Ensure-Row (Join-Path $srcRoot "$m.csv") 'sound,smallfire') { "added sound,smallfire row to $m.csv" }
    }
    if ($m -eq 'mp_village') {
        $from = Join-Path $treeRoot 'mp_morningwood\sounds'
        foreach ($suf in @('', '_sur')) {
            $dst = Join-Path $tree "sounds\ambient_mp_village$suf.json"
            if (Test-Path $dst) { continue }
            $src = Join-Path $from "ambient_mp_morningwood$suf.json"
            if (-not (Test-Path $src)) { throw "no template $src (run this for mp_morningwood first)" }
            $c = [IO.File]::ReadAllText($src)
            $c = $c.Replace('"aliasName": "ambient_mp_morningwood', '"aliasName": "ambient_mp_village')
            $c = $c.Replace('"secondaryAliasName": "ambient_mp_morningwood_sur"', '"secondaryAliasName": "ambient_mp_village_sur"')
            $c = $c.Replace('raven/ambient/amb_mp_morningwood_lr', 'ambient/amb_mp_mountainfarm_lr')
            $c = $c.Replace('raven/ambient/amb_mp_morningwood_lsrs', 'ambient/amb_mp_mountainfarm_lsrs')
            New-Item -ItemType Directory -Force (Split-Path $dst) | Out-Null
            [IO.File]::WriteAllText($dst, $c, $enc)
            "staged $dst"
        }
        $csv = Join-Path $srcRoot "$m.csv"
        if (Ensure-Row $csv 'sound,ambient_mp_village') { "added sound,ambient_mp_village row to $m.csv" }
        if (Ensure-Row $csv 'sound,ambient_mp_village_sur') { "added sound,ambient_mp_village_sur row to $m.csv" }
    }
    if ($m -eq 'mp_nuked') {
        # Q23-2 (22 Dec): mp_nuked is a Plutonium map; its script asks for the glass-break alias every
        # H1 map zone ships (mp_afghan's is the reference, like smallfire). Without the row the alias
        # falls back to the default sound (mwx-logs\missing-assets.log: sound,glass_pane_breakout).
        $dst = Join-Path $tree 'sounds\glass_pane_breakout.json'
        if (-not (Test-Path $dst)) {
            $tmp = 'F:\hmw-workspace\tmp\sound-gap-glassbreak'
            if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
            New-Item -ItemType Directory -Force $tmp | Out-Null
            $ff = Join-Path $GameDir 'hmw-usermaps\mp_afghan\mp_afghan.ff'
            Push-Location $tmp
            try {
                $out = & $X64ZT -game h1 -path $GameDir dumpasset sound glass_pane_breakout "`"$ff`"" 2>&1
                if (($out -join "`n") -notmatch 'dumped to') { throw "dumpasset sound glass_pane_breakout failed: $($out | Select-Object -Last 3)" }
            } finally { Pop-Location }
            $src = Join-Path $tmp 'dump\assets\sounds\glass_pane_breakout.json'
            if (-not (Test-Path $src)) { throw "no $src from dumpasset" }
            New-Item -ItemType Directory -Force (Split-Path $dst) | Out-Null
            Copy-Item $src $dst -Force
            Remove-Item -Recurse -Force $tmp
            "staged $dst"
        }
        if (Ensure-Row (Join-Path $srcRoot "$m.csv") 'sound,glass_pane_breakout') { "added sound,glass_pane_breakout row to $m.csv" }
    }
}
'stage-sound-gaps: done'
