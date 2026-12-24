# cn-maps.ps1 - CLEAN-NIGHT 2a + 3b: many map changes in ONE session, one faction line per map.
#
#   powershell -File tools\test\cn-maps.ps1 -Maps mp_village,mp_offshore -Bots 4 -Shots mp_village
#
# One client, one session: the first map is the start map, every further map comes from the
# in-game `map` command (the user's path between matches, no restart). Per map it records
#   - whether the client is still alive (a crash dump or a dead process fails the row),
#   - the `[mwx-faction] <map>: allies=.. axis=..` line (mwx_faction_music.gsc),
#   - the missing-asset log delta,
#   - optionally two pictures with one bot per team in view.
# That is both the faction table (3b) and the "10 map changes in one splitsession" gate (2a).
param(
    [string[]]$Maps = @("mp_crash", "mp_afghan", "mp_terminal", "mp_village", "mp_offshore", "mp_carbon",
        "mp_dome", "mp_aground_ss", "mp_shipment", "mp_six_ss", "mp_radar", "mp_moab"),
    [int]$Port = 27290,
    [string]$GameDir = "F:\games\Call of Duty Modern Warfare Remastered",
    [string]$Gametype = "war",
    [int]$Bots = 0,
    [string[]]$Shots = @(),
    [string]$Out = "F:\hmw-workspace\reports\CN\cn-maps.tsv",
    [int]$LoadTimeoutS = 180,
    [int]$StayS = 12,
    [switch]$Quit,
    [string]$Exe = ""
)
$ErrorActionPreference = "Stop"
# -File passes a comma list as ONE string: split it
if ($Maps.Count -eq 1 -and $Maps[0] -match ",") { $Maps = @($Maps[0] -split ",") }
$Exe = if ($Exe) { if ([IO.Path]::IsPathRooted($Exe)) { $Exe } else { Join-Path $GameDir $Exe } } else { Join-Path $GameDir "mwx.exe" }
New-Item -ItemType Directory -Force -Path (Split-Path $Out -Parent) | Out-Null
$shotDir = Join-Path $GameDir "mwx-logs\cn-maps"
New-Item -ItemType Directory -Force -Path $shotDir | Out-Null
$missingLog = Join-Path $GameDir "mwx-logs\missing-assets.log"
$dumpDir = Join-Path $GameDir "minidumps"

function Rpc([string]$method, $params = @{}, [int]$timeout = 30) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 20 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout }
    catch { return [pscustomobject]@{ error = "no answer: $($_.Exception.Message)" } }
}
function Wait-MainMenu($proc, [int]$seconds = 240) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if ($proc.HasExited) { return $false }
        $s = Rpc "status" @{} 3
        if ($s.result -and $s.result.main_menu) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}
function Wait-InMap([string]$map, $proc, [int]$seconds) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if ($proc.HasExited) { return $false }
        $s = Rpc "status" @{} 3
        if ($s.result -and $s.result.in_game -and ($s.result.map -eq $map -or -not $s.result.map)) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}
function Shot([string]$name) {
    $path = Join-Path $shotDir $name
    Rpc "screenshot" @{ path = $path } 30 | Out-Null
    return $path
}

$dumpsBefore = @(Get-ChildItem $dumpDir -Filter "*.zip" -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
$missingBefore = if (Test-Path $missingLog) { (Get-Content $missingLog | Measure-Object -Line).Lines } else { 0 }
$rows = New-Object System.Collections.Generic.List[string]
$consoleSeen = New-Object System.Collections.Generic.HashSet[string]

function Read-Console {
    $lines = @((Rpc "console" @{ lines = 500 } 25).result)
    $new = New-Object System.Collections.Generic.List[string]
    foreach ($l in $lines) {
        if (-not $l) { continue }
        $s = [string]$l
        if ($consoleSeen.Add($s)) { $new.Add($s) }
    }
    return $new
}

$first = $Maps[0]
$proc = Start-Process -FilePath $Exe -ArgumentList @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1",
    "+set", "g_gametype", $Gametype, "+set", "scr_" + $Gametype + "_timelimit", "30", "+map", $first) -WorkingDirectory $GameDir -PassThru
if (-not (Wait-InMap $first $proc $LoadTimeoutS)) { throw "the start map $first did not load" }

$i = 0
foreach ($map in $Maps) {
    if ($i -gt 0) {
        $null = Rpc "command" @{ command = "map $map" } 20
        $ok = Wait-InMap $map $proc $LoadTimeoutS
    } else {
        $ok = $true
    }
    $i++
    if (-not $ok) {
        $rows.Add(("{0}`t`t`t`t`t{1}" -f $map, "did not load / client died"))
        Set-Content -Path $Out -Value (@("map`tfaction`tallies`tmissing`tshot`tverdict") + $rows) -Encoding UTF8
        break
    }
    Start-Sleep -Seconds 3
    if ($Bots -gt 0) { $null = Rpc "command" @{ command = "spawnBot $Bots" } 20; Start-Sleep -Seconds 3 }
    $shot = ""
    if ($Shots -contains $map) {
        $shot = Shot "$map-a.png"
        Start-Sleep -Milliseconds 1200
        $null = Shot "$map-b.png"
    }
    Start-Sleep -Seconds $StayS
    $new = Read-Console
    $faction = @($new | Where-Object { $_ -match '\[mwx-faction\]' }) -join " ;; "
    if (-not $faction) {
        # the line can be older than the console window: ask the log file directly
        $gamesLog = Join-Path $GameDir "hmw-mod\logs\games_mp.log"
        $faction = (Select-String -Path $gamesLog -Pattern '\[mwx-faction\]' -ErrorAction SilentlyContinue | Select-Object -Last 1).Line
    }
    $tallies = @($new | Where-Object { $_ -match 'mwx-faction.*tall|faction.*(allies|axis)' } | Select-Object -First 4) -join " ;; "
    $missingNow = if (Test-Path $missingLog) { (Get-Content $missingLog | Measure-Object -Line).Lines } else { 0 }
    $verdict = if ($faction) { "ok" } else { "no faction line" }
    if ($proc.HasExited) { $verdict = "client died" }
    $rows.Add(("{0}`t{1}`t{2}`t{3}`t{4}`t{5}" -f $map, ($faction -replace "`t", " "), ($tallies -replace "`t", " "), ($missingNow - $missingBefore), $shot, $verdict))
    Set-Content -Path $Out -Value (@("map`tfaction`tallies`tmissing`tshot`tverdict") + $rows) -Encoding UTF8
    "cn-maps: $map -> $verdict"
    if ($proc.HasExited) { break }
}

$dumpsAfter = @(Get-ChildItem $dumpDir -Filter "*.zip" -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
$newDumps = @($dumpsAfter | Where-Object { $dumpsBefore -notcontains $_ })
$missingAfter = if (Test-Path $missingLog) { (Get-Content $missingLog | Measure-Object -Line).Lines } else { 0 }
"cn-maps: $($Maps.Count) map(s), new dumps: $(if ($newDumps) { $newDumps -join ', ' } else { 'none' }), missing-asset lines: $($missingAfter - $missingBefore)"

if ($Quit -or -not $proc.HasExited) {
    $null = Rpc "command" @{ command = "quit" } 10
    Start-Sleep -Seconds 4
    if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
}
exit $(if ($newDumps -or $proc.HasExited -and $i -lt $Maps.Count) { 1 } else { 0 })
