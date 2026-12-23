# cn-gate.ps1 - CLEAN-NIGHT gate parts that are not a match: cold starts and "class kept after a restart".
#
#   powershell -File tools\test\cn-gate.ps1 [-Starts 5] [-Port 27270] [-Out reports\CN\gate-starts.tsv]
#
# Part 1: -Starts cold starts, each: start -> main menu -> quit. Records seconds, menu, missing
#         assets and whether the process died before the menu (Arxan ~5% / the 0x1602F7630 start).
# Part 2: the class a player picked must survive a restart: PLAY ONLINE -> CREATE A CLASS -> pick
#         the slot-0 primary through the CAC rows -> quit (the profile is written on exit) ->
#         start again -> the ranked and the private set still carry the gun.
param(
    [int]$Starts = 5,
    [int]$Port = 27270,
    [string]$GameDir = "F:\games\Call of Duty Modern Warfare Remastered",
    [string]$Out = "F:\hmw-workspace\reports\CN\gate-starts.tsv",
    [string]$Weapon = "h2_kriss"
)
$ErrorActionPreference = "Stop"
$Exe = Join-Path $GameDir "mwx.exe"
New-Item -ItemType Directory -Force -Path (Split-Path $Out -Parent) | Out-Null

function Rpc([string]$method, $params = @{}, [int]$timeout = 20) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 20 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout }
    catch { return [pscustomobject]@{ error = "no answer: $($_.Exception.Message)" } }
}
function Lua([string]$code) { $r = Rpc "lua_eval" @{ code = $code } 20; if ($r.result -and $r.result.ok) { return [string]$r.result.result }; return "" }
function Menu { return (Rpc "ui_snapshot" @{} 15).result.menu }
function Wait-Menu([string]$want, [int]$seconds = 60) {
    for ($i = 0; $i -lt $seconds; $i++) { if ((Menu) -eq $want) { return $true }; Start-Sleep -Seconds 1 }
    return $false
}
function Start-Client {
    return Start-Process -FilePath $Exe -ArgumentList @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1") -WorkingDirectory $GameDir -PassThru
}
function Stop-Client($proc) {
    Rpc "command" @{ command = "quit" } 8 | Out-Null
    Start-Sleep -Seconds 3
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 2
}

$rows = @()
for ($i = 1; $i -le $Starts; $i++) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $proc = Start-Client
    $ok = $false
    $missing = ""
    for ($k = 0; $k -lt 180; $k++) {
        if ($proc.HasExited) { break }
        $s = Rpc "status" @{} 3
        if ($s.result -and $s.result.main_menu) { $ok = $true; $missing = $s.result.missing_assets; break }
        Start-Sleep -Seconds 1
    }
    $sw.Stop()
    $rows += ("{0}`t{1}`t{2}`t{3}`t{4}" -f $i, $(if ($ok) { "menu" } else { "FAILED" }), [int]$sw.Elapsed.TotalSeconds, $missing, $(if ($proc.HasExited) { "exited" } else { "running" }))
    "cn-gate: start $i -> $(if ($ok) { 'menu' } else { 'FAILED' }) in $([int]$sw.Elapsed.TotalSeconds) s"
    if ($ok) {
        # a popup ("please reconnect your controller") can sit on top: dismiss it so the next step works
        $snap = (Rpc "ui_snapshot" @{} 15).result
        if ($snap.open_menus -and ($snap.open_menus -join ",") -match "controllerremoved") { Rpc "ui_click" @{ id = "exit_button_id"; wait = $false } 15 | Out-Null; Start-Sleep -Seconds 1 }
    }
    Stop-Client $proc
}
Set-Content -Path $Out -Value (@("start`tresult`tseconds`tmissing`tprocess") + $rows) -Encoding UTF8

# part 2: the class survives a restart
$proc = Start-Client
$ok = $false
for ($k = 0; $k -lt 180; $k++) { if ($proc.HasExited) { break }; $s = Rpc "status" @{} 3; if ($s.result -and $s.result.main_menu) { $ok = $true; break }; Start-Sleep -Seconds 1 }
if (-not $ok) { "cn-gate: class test: no main menu"; exit 1 }
$snap = (Rpc "ui_snapshot" @{} 15).result
if ($snap.open_menus -and ($snap.open_menus -join ",") -match "controllerremoved") { Rpc "ui_click" @{ id = "exit_button_id"; wait = $false } 15 | Out-Null; Start-Sleep -Seconds 1 }
Rpc "ui_click" @{ id = "mp_main_menu_play_online"; wait = $false } 20 | Out-Null
if (-not (Wait-Menu "menu_xboxlive" 30)) { Rpc "ui_click" @{ text = "PLAY ONLINE"; wait = $false } 20 | Out-Null; Wait-Menu "menu_xboxlive" 30 | Out-Null }
Start-Sleep -Seconds 2
$cacOk = $false
for ($t = 0; $t -lt 3 -and -not $cacOk; $t++) { Rpc "ui_click" @{ text = "CREATE A CLASS"; wait = $false } 20 | Out-Null; $cacOk = Wait-Menu "CacMenu" 20 }
if (-not $cacOk) { "cn-gate: class test: no class menu"; Stop-Client $proc; exit 1 }
Start-Sleep -Seconds 2
# the row click, same as cac-match-smoke
$expected = Lua "return (tostring(Cac.GetWeaponName('Primary', '$Weapon')):gsub('[\1-\31]', ''))"
Rpc "ui_click" @{ id = "cac_class_button_0"; expect_menu = "CacLoadoutEditorMenu"; expect_timeout_ms = 25000 } 40 | Out-Null
Start-Sleep -Seconds 1
$catId = "CacLoadoutEditorMenu_optionsList_Primary_button_0"
Rpc "ui_click" @{ id = $catId; expect_timeout_ms = 20000 } 40 | Out-Null
$pick = $null
for ($t = 0; $t -lt 12 -and -not $pick; $t++) {
    Start-Sleep -Milliseconds 800
    $sn = (Rpc "ui_snapshot" @{} 20).result
    $pick = @($sn.elements | Where-Object { $_.id -match '^CacDetails_CacDetails_list_button_' -and (($_.text -replace "[\x01-\x1f]", "").Trim() -eq $expected) }) | Select-Object -First 1
    if (-not $pick) { Rpc "input" @{ action = "press"; command = "+moveright"; ms = 120 } 10 | Out-Null }
}
if ($pick) { Rpc "ui_click" @{ id = $pick.id; expect_timeout_ms = 20000 } 40 | Out-Null; Start-Sleep -Seconds 1 }
$before = Lua "return tostring(Engine.GetPlayerData(0, CoD.StatsGroup.Ranked, 'customClasses', 0, 'weaponSetups', 0, 'weapon')) .. '|' .. tostring(Engine.GetPlayerData(0, CoD.StatsGroup.Private, 'privateMatchCustomClasses', 0, 'weaponSetups', 0, 'weapon'))"
"cn-gate: picked $Weapon -> $before"
Stop-Client $proc
Start-Sleep -Seconds 3

$proc = Start-Client
$ok = $false
for ($k = 0; $k -lt 180; $k++) { if ($proc.HasExited) { break }; $s = Rpc "status" @{} 3; if ($s.result -and $s.result.main_menu) { $ok = $true; break }; Start-Sleep -Seconds 1 }
if (-not $ok) { "cn-gate: class test: no main menu after restart"; exit 1 }
$after = ""
# the class DDL only exists once the private lobby is open (it is what the match reads)
Rpc "ui_click" @{ id = "mp_main_menu_play_online"; wait = $false } 20 | Out-Null
Wait-Menu "menu_xboxlive" 30 | Out-Null
Start-Sleep -Seconds 3
$after = Lua "local r = Engine.GetPlayerData(0, CoD.StatsGroup.Ranked, 'customClasses', 0, 'weaponSetups', 0, 'weapon') local p = Engine.GetPlayerData(0, CoD.StatsGroup.Private, 'privateMatchCustomClasses', 0, 'weaponSetups', 0, 'weapon') return tostring(r) .. '|' .. tostring(p)"
Stop-Client $proc
$kept = ($after -eq $before -and $after -match [regex]::Escape($Weapon))
"cn-gate: after restart -> $after (kept: $kept)"
Add-Content $Out ("class`t{0}`t{1}`t{2}" -f $(if ($kept) { "kept" } else { "LOST" }), $before, $after)
exit $(if ($kept) { 0 } else { 1 })
