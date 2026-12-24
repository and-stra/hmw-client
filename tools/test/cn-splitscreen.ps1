# cn-splitscreen - CLEAN-DAY row 2: player 2 really spawns and plays.
#
#   powershell -File tools\test\cn-splitscreen.ps1 [-Map mp_rust] [-Out reports\CN\splitscreen.md]
#
# Player 1 (debug port $Port) starts SPLITSCREEN with mwx_ss_test_pad2 1 (the guest gets its own
# synthetic pad) and mwx_ss_min_commit 0; the guest runs as mwx-p2.exe on $Port+1 (splitscreen.cpp
# own_debug_port() + 1). Player 1 hosts a private match; player 2 joins on its own. Then both pick
# a team + class through their own menus, both are read from the host's player list (alive, weapons),
# both fire (clip falls), and each looks at the other for a picture.
param(
    [int]$Port = 27291,
    [string]$GameDir = $env:HMW_GAME_DIR,
    [string]$Map = "mp_rust",
    [string]$Gametype = "war",
    [string]$Out = "F:\hmw-workspace\reports\CN\splitscreen.md",
    [string]$Shots = "F:\hmw-workspace\reports\CN\ss"
)
$ErrorActionPreference = "Stop"
if (-not $GameDir) { throw "no game folder: pass -GameDir" }
New-Item -ItemType Directory -Force -Path (Split-Path $Out -Parent), $Shots | Out-Null
$P2 = $Port + 1

$log = New-Object System.Collections.Generic.List[string]
function Line($t) { $log.Add($t); Write-Host $t }
function Rpc([int]$port, [string]$method, $params = @{}, [int]$timeout = 30) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 12 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$port/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout }
    catch { return $null }
}
function Menu([int]$port) { return (Rpc $port "ui_snapshot" @{} 20).result.menu }
function Me([int]$port) {
    $st = (Rpc $port "status" @{} 15).result
    return @($st.players | Where-Object { -not $_.bot }) | Select-Object -First 1
}
function Shot([int]$port, [string]$name) {
    $path = Join-Path $Shots $name
    Rpc $port "screenshot" @{ path = $path } 30 | Out-Null
    return $path
}
function Dismiss([int]$port) {
    for ($i = 0; $i -lt 3; $i++) {
        $sn = (Rpc $port "ui_snapshot" @{} 20).result
        if (-not ($sn.elements -and @($sn.elements | Where-Object { $_.id -eq "yes_button_id" }).Count -gt 0)) { return }
        Rpc $port "ui_click" @{ id = "yes_button_id"; wait = $false } 20 | Out-Null
        Start-Sleep -Milliseconds 800
    }
}

$exe = Join-Path $GameDir "mwx.exe"
$p1 = Start-Process -FilePath $exe -WorkingDirectory $GameDir -PassThru -ArgumentList @(
    "-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1",
    "+set", "mwx_ss_test_pad2", "1", "+set", "mwx_ss_min_commit", "0")
for ($i = 0; $i -lt 60; $i++) {
    Start-Sleep -Seconds 2
    $s = Rpc $Port "status" @{} 5
    if ($s.result -and $s.result.main_menu) { break }
    if ($p1.HasExited) { throw "player 1 exited during startup" }
}
Dismiss $Port
Line ("player 1 pid {0} up, menu {1}" -f $p1.Id, (Menu $Port))

# SPLITSCREEN -> the guest starts on port $P2
$sn = (Rpc $Port "ui_snapshot" @{} 20).result
$btn = @($sn.elements | Where-Object { $_.text -and (($_.text -replace "[\x01-\x1f]", "").Trim() -match '^SPLITSCREEN$') }) | Select-Object -First 1
if (-not $btn) { throw "no SPLITSCREEN button in the main menu" }
Rpc $Port "ui_click" @{ id = $btn.id; wait = $false } 20 | Out-Null
$guest = $false
for ($i = 0; $i -lt 40; $i++) {
    Start-Sleep -Seconds 2
    $s = Rpc $P2 "status" @{} 5
    if ($s.result) { $guest = $true; break }
}
Line ("guest debug port {0} answers: {1}; mwx-p2 process: {2}" -f $P2, $guest, (@(Get-Process mwx-p2 -ErrorAction SilentlyContinue).Count))
if (-not $guest) { throw "player 2 did not start" }
Dismiss $P2

# player 1 hosts the match; player 2 joins on its own
Rpc $Port "command" @{ command = "g_gametype $Gametype" } 20 | Out-Null
Rpc $Port "command" @{ command = "map $Map" } 20 | Out-Null
$inGame = $false
for ($i = 0; $i -lt 90; $i++) { Start-Sleep -Seconds 2; $s = Rpc $Port "status" @{} 5; if ($s.result -and $s.result.in_game) { $inGame = $true; break } }
Line ("player 1 in game: {0} (map {1})" -f $inGame, $Map)

# both pick a team and a class through their own menu
function Spawn([int]$port, [string]$who) {
    for ($t = 0; $t -lt 20; $t++) {
        $m = Menu $port
        if ($m -eq "team_select_main") { Rpc $port "ui_click" @{ id = "team_select_main_button_1"; wait = $false } 20 | Out-Null; Start-Sleep -Seconds 2; continue }
        if ($m -eq "class_select_main") { Rpc $port "ui_click" @{ id = "cac_class_button_0"; wait = $false } 20 | Out-Null; Start-Sleep -Seconds 4; continue }
        $me = Me $port
        if ($me -and $me.alive -and @($me.weapons).Count -gt 0) { return $me }
        Start-Sleep -Seconds 2
    }
    return $null
}
$me1 = Spawn $Port "p1"
$me2 = Spawn $P2 "p2"
$t1 = if ($me1) { "team=$($me1.team) class=$($me1.class) weapon=$($me1.current_weapon)" } else { "none" }
$t2 = if ($me2) { "team=$($me2.team) class=$($me2.class) weapon=$($me2.current_weapon)" } else { "none" }
Line ("p1 spawn: $t1")
Line ("p2 spawn: $t2")

# the host's server view: two humans alive
$players = @((Rpc $Port "players" @{} 20).result.players)
$humans = @($players | Where-Object { -not $_.bot })
Line ("host sees {0} player(s), {1} human(s): {2}" -f $players.Count, $humans.Count, (($humans | ForEach-Object { "$($_.name)/$($_.team)/$($_.current_weapon)" }) -join " ; "))

# both fire
function Fire([int]$port) {
    $me = Me $port
    if (-not $me -or -not $me.current_weapon) { return "no weapon" }
    $w = @($me.weapons | Where-Object { $_.name -eq $me.current_weapon }) | Select-Object -First 1
    if (-not $w -or [int]$w.clip -le 0) { return "no clip" }
    $before = [int]$w.clip
    Rpc $port "input" @{ action = "press"; command = "+attack"; ms = 500 } 15 | Out-Null
    Start-Sleep -Milliseconds 900
    $me2 = Me $port
    $w2 = @($me2.weapons | Where-Object { $_.name -eq $me2.current_weapon }) | Select-Object -First 1
    if ($w2 -and [int]$w2.clip -lt $before) { return "fired ($before -> $([int]$w2.clip))" }
    return "no shot ($before -> $(if ($w2) { [int]$w2.clip } else { '?' }))"
}
Line ("p1 fire: " + (Fire $Port))
Line ("p2 fire: " + (Fire $P2))

# each looks at the other
$o1 = $me1.origin; $o2 = $me2.origin
if ($o1 -and $o2) {
    Rpc $Port "input" @{ action = "look_at"; look_at = @($o2[0], $o2[1], ($o2[2] + 60)) } 15 | Out-Null
    Rpc $P2 "input" @{ action = "look_at"; look_at = @($o1[0], $o1[1], ($o1[2] + 60)) } 15 | Out-Null
    Start-Sleep -Seconds 1
}
Line ("p1 sees p2: " + (Shot $Port "p1-looks-at-p2.png"))
Line ("p2 sees p1: " + (Shot $P2 "p2-looks-at-p1.png"))
Line ("p1 origin {0} / p2 origin {1}" -f ($o1 -join ","), ($o2 -join ","))

$log | Set-Content -Path $Out -Encoding UTF8
Write-Host "wrote $Out"
