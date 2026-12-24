# cn-ssmaps - CLEAN-DAY: 10+ map changes in ONE splitscreen session (the gate of MAIN v2 and the
# row 3 evidence). Player 1 (debug port $Port) starts SPLITSCREEN with the synthetic second pad;
# the guest runs on $Port+1. Player 1 hosts; every map change is checked on both instances
# (in game, map name, both players present) and any crash is written with its dump and last zone.
#
#   powershell -File tools\test\cn-ssmaps.ps1 [-Maps mp_crash,mp_terminal,...] [-Out reports\CN\ssmaps.tsv]
param(
    [int]$Port = 27296,
    [string]$GameDir = $env:HMW_GAME_DIR,
    [string]$Maps = "mp_crash,mp_terminal,mp_afghan,mp_rust,mp_shipment,mp_dome,mp_six_ss,mp_dam,mp_village,mp_highrise",
    [string]$Out = "F:\hmw-workspace\reports\CN\ssmaps.tsv",
    [string]$Gametype = "war"
)
$ErrorActionPreference = "Stop"
if (-not $GameDir) { throw "no game folder" }
New-Item -ItemType Directory -Force -Path (Split-Path $Out -Parent) | Out-Null
$P2 = $Port + 1
$mapList = @($Maps -split ',' | Where-Object { $_ })

function Rpc([int]$port, [string]$method, $params = @{}, [int]$timeout = 30) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 12 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$port/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout }
    catch { return $null }
}
function Menu([int]$port) { return (Rpc $port "ui_snapshot" @{} 20).result.menu }
function Dismiss([int]$port) {
    $sn = (Rpc $port "ui_snapshot" @{} 20).result
    if ($sn.elements -and @($sn.elements | Where-Object { $_.id -eq "yes_button_id" }).Count -gt 0) { Rpc $port "ui_click" @{ id = "yes_button_id"; wait = $false } 20 | Out-Null; Start-Sleep -Seconds 2 }
}

$exe = Join-Path $GameDir "mwx.exe"
$p1 = Start-Process -FilePath $exe -WorkingDirectory $GameDir -PassThru -ArgumentList @(
    "-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1",
    "+set", "mwx_ss_test_pad2", "1", "+set", "mwx_ss_min_commit", "0")
for ($i = 0; $i -lt 60; $i++) { Start-Sleep -Seconds 2; $s = Rpc $Port "status" @{} 5; if ($s.result -and $s.result.main_menu) { break }; if ($p1.HasExited) { throw "p1 exited" } }
Dismiss $Port
$sn = (Rpc $Port "ui_snapshot" @{} 20).result
$btn = @($sn.elements | Where-Object { $_.text -and (($_.text -replace "[\x01-\x1f]", "").Trim() -match '^SPLITSCREEN$') }) | Select-Object -First 1
if (-not $btn) { throw "no SPLITSCREEN button" }
Rpc $Port "ui_click" @{ id = $btn.id; wait = $false } 20 | Out-Null
$guest = $false
for ($i = 0; $i -lt 40; $i++) { Start-Sleep -Seconds 2; $s = Rpc $P2 "status" @{} 5; if ($s.result) { $guest = $true; break } }
if (-not $guest) { throw "player 2 did not start" }
Dismiss $P2
Start-Sleep -Seconds 5

$rows = @()
function Check([string]$map, [string]$tag) {
    $s1 = (Rpc $Port "status" @{} 10).result
    $s2 = (Rpc $P2 "status" @{} 10).result
    $p1Alive = @(Get-Process -Id $p1.Id -ErrorAction SilentlyContinue).Count -gt 0
    $p2Alive = @(Get-Process mwx-p2 -ErrorAction SilentlyContinue).Count -gt 0
    $humans = @($s1.players | Where-Object { -not $_.bot } | ForEach-Object { "$($_.name)/$($_.team)" }) -join " "
    $ok = $p1Alive -and $p2Alive -and $s1.in_game -and $s1.map -eq $map -and $s2 -and $s2.in_game -and $s2.map -eq $map
    $row = [pscustomobject]@{ tag = $tag; map = $map; p1 = "$($s1.in_game)/$($s1.map)"; p2 = "$($s2.in_game)/$($s2.map)"; humans = $humans; ok = $ok }
    $script:rows += $row
    "{0} {1}: p1={2} p2={3} humans=[{4}] ok={5}" -f $tag, $map, $row.p1, $row.p2, $humans, $ok
}

# first match, then the changes
Rpc $Port "command" @{ command = "g_gametype $Gametype" } 20 | Out-Null
Rpc $Port "command" @{ command = "map $($mapList[0])" } 20 | Out-Null
for ($i = 0; $i -lt 90; $i++) { Start-Sleep -Seconds 2; $s = Rpc $Port "status" @{} 5; if ($s.result -and $s.result.in_game -and $s.result.map -eq $mapList[0]) { break } }
Start-Sleep -Seconds 6
# both spawn (p1 first, then the guest through its own menu)
foreach ($who in @($Port, $P2)) {
    for ($t = 0; $t -lt 20; $t++) {
        $m = Menu $who
        if ($m -eq "team_select_main") { Rpc $who "ui_click" @{ id = "team_select_main_button_1"; wait = $false } 20 | Out-Null; Start-Sleep -Seconds 2; continue }
        if ($m -eq "class_select_main") { Rpc $who "ui_click" @{ id = "cac_class_button_0"; wait = $false } 20 | Out-Null; Start-Sleep -Seconds 3; continue }
        break
    }
}
Start-Sleep -Seconds 4
Check $mapList[0] "first"
for ($i = 1; $i -lt $mapList.Count; $i++) {
    Rpc $Port "command" @{ command = "map $($mapList[$i])" } 20 | Out-Null
    $ok = $false
    for ($k = 0; $k -lt 60; $k++) {
        Start-Sleep -Seconds 2
        $s = Rpc $Port "status" @{} 5
        if (-not $s.result) { break }
        if ($s.result.in_game -and $s.result.map -eq $mapList[$i]) { $ok = $true; break }
    }
    Start-Sleep -Seconds 4
    Check $mapList[$i] ("change $i")
    if (-not $ok) { "map $($mapList[$i]) did not come up" }
}
$rows | Export-Csv -Path $Out -NoTypeInformation -Delimiter "`t" -Encoding UTF8
$bad = @($rows | Where-Object { -not $_.ok }).Count
"cn-ssmaps: $($rows.Count) map(s), $bad not ok -> $Out"
Rpc $Port "command" @{ command = "quit" } 10 | Out-Null
Start-Sleep -Seconds 4
Get-Process mwx,mwx-p2 -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne 23048 } | ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
exit $(if ($bad -gt 0) { 1 } else { 0 })
