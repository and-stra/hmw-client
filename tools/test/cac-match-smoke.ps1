# cac-match-smoke: a weapon picked in Create-a-Class must spawn with it in a match.
#
#   powershell -File tools\test\cac-match-smoke.ps1 [-Port 27270] [-Weapon h1_febsmg] [-Slot 0]
#
# Phase 1: client without a map -> PLAY ONLINE -> CREATE A CLASS -> pick the weapon in the CAC
#          list of the slot's category (the same UI path the player uses) -> quit (profile saved).
# Phase 2: client with +map mp_shipment -> wait in game -> the player must hold the weapon.
# No sv_cheats / give: the weapon comes from the class, which is the thing under test.
#
# QUEUE-16: the old phase 1 wrote the class with Engine.SetPlayerData only. That reaches the DDL
# but not the in-memory class the profile save writes back, so the match always spawned the
# private-match defaults (N19). The pick now goes through the CAC rows, like cac-smoke.ps1.
param(
    [int]$Port = 27270,
    # the class weapon: DDL name without _mp, and the weapon name the spawn must show
    [string]$Weapon = 'iw5_dlcgun23',
    [string]$SpawnWeapon = "",
    # QUEUE-16: 0 = primary, 1 = secondary (weaponSetups slot)
    [int]$Slot = 0,
    [string]$GameDir = $env:HMW_GAME_DIR,
    # QUEUE-14: run a build that is not the deployed mwx.exe
    [string]$Exe = ""
)
$ErrorActionPreference = "Stop"
if (-not $GameDir) { throw "no game folder: pass -GameDir or set HMW_GAME_DIR (bin\env.ps1)" }
$Exe = if ($Exe) { if ([IO.Path]::IsPathRooted($Exe)) { $Exe } else { Join-Path $GameDir $Exe } } else { Join-Path $GameDir "mwx.exe" }
if (-not $SpawnWeapon) { $SpawnWeapon = "${Weapon}_mp" }

function Rpc([int]$p, [string]$method, $params = @{}, [int]$timeout = 30) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 20 -Compress
    try {
        return Invoke-RestMethod -Uri "http://127.0.0.1:$p/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout
    } catch {
        return [pscustomobject]@{ error = "no answer: $($_.Exception.Message)" }
    }
}

function Lua([string]$code) {
    $r = Rpc $Port "lua_eval" @{ code = $code } 20
    if (-not $r.result.ok) { throw ("lua_eval failed: " + $r.result.error + $r.error) }
    return [string]$r.result.result
}

function Menu { return (Rpc $Port "ui_snapshot" @{} 20).result.menu }

function Wait-MainMenu([int]$p, $process, [int]$seconds = 240) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if ($process.HasExited) { return $false }
        $s = Rpc $p "status" @{} 3
        if ($s.result -and $s.result.main_menu) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}

function Wait-InGame([int]$p, $process, [int]$seconds = 180) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if ($process.HasExited) { return $false }
        $s = Rpc $p "status" @{} 3
        if ($s.result -and $s.result.in_game) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}

function Wait-Menu([string]$want, [int]$seconds = 60) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if ((Menu) -eq $want) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}

function Wait-Element([string]$id, [int]$seconds = 20) {
    for ($i = 0; $i -lt ($seconds * 2); $i++) {
        $snap = (Rpc $Port "ui_snapshot" @{} 20).result
        if ($snap.elements -and @($snap.elements | Where-Object { $_.id -eq $id }).Count -gt 0) { return $true }
        Start-Sleep -Milliseconds 500
    }
    return $false
}

function Click($params, [string]$label) {
    for ($try = 1; $try -le 4; $try++) {
        $answer = Rpc $Port "ui_click" $params 40
        if ($answer.result -ne $null -and $answer.result.ok) { return $answer.result }
        Start-Sleep -Milliseconds 1200
    }
    throw "click '$label' failed: $($answer.error)$($answer.result.error)"
}

function Equipped([int]$slot) { return (Lua "return tostring(Engine.GetPlayerData(0, CoD.GetStatsGroupForGameMode(), 'customClasses', 0, 'weaponSetups', $slot, 'weapon'))") }

# QUEUE-16: a client start occasionally dies in the frontend load (STAB-0 execute fault at 0x0
# on a worker thread, ~9.5 s, before the main menu; 2 of 5 starts on 3 Dec). The runners retry a
# silent start once; a crashed start is retried here (up to 3).
function Start-Until([string[]]$arguments, [scriptblock]$ready, [string]$label, [int]$tries = 3) {
    for ($t = 1; $t -le $tries; $t++) {
        $proc = Start-Process -FilePath $Exe -ArgumentList $arguments -WorkingDirectory $GameDir -PassThru
        if (& $ready $proc) { return $proc }
        if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
        "start $t of $tries for $label failed (crashed: $($proc.HasExited))"
        Start-Sleep -Seconds 5
    }
    throw "${label}: no client after $tries starts"
}

# --- phase 1: pick the weapon in the CAC ---------------------------------------------------
$p1 = Start-Until @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1") { param($proc) Wait-MainMenu $Port $proc } "phase 1"
Click @{ text = "PLAY ONLINE"; expect_menu = "menu_xboxlive"; expect_timeout_ms = 40000 } "play online" | Out-Null
if (-not (Wait-Menu "menu_xboxlive" 90)) { throw "phase 1: the lobby menu did not open" }
Start-Sleep -Seconds 3   # class_sync copies the ranked classes to the private set here
Click @{ text = "CREATE A CLASS"; expect_menu = "CacMenu"; expect_timeout_ms = 25000 } "create a class" | Out-Null
Wait-Element "cac_class_button_0" 20 | Out-Null
Click @{ id = "cac_class_button_0"; expect_menu = "CacLoadoutEditorMenu"; expect_timeout_ms = 25000 } "custom slot 1" | Out-Null
Start-Sleep -Milliseconds 800

# where the weapon lives: category (tab), the list's head (to make the tab open) and its row
$findFn = @"
local function find(cat, want)
  local cats = Cac.Weapons[cat]
  if type(cats) ~= 'table' then return nil, nil, -1 end
  for _, l in pairs(cats) do
    if type(l) == 'table' then
      local first
      for i, it in ipairs(l) do
        local n = type(it) == 'table' and it[1] or it
        if type(n) == 'string' and n ~= '' and n ~= 'none' then
          if not first then first = n end
          if n == want then return l, first, i end
        end
      end
    end
  end
  return nil, nil, -1
end
"@
$info = Lua ($findFn + "`n" + @"
local l, first, idx = find('Primary', '$Weapon')
if l then return 'Primary|' .. first .. '|' .. tostring(idx) end
l, first, idx = find('Secondary', '$Weapon')
if l then return 'Secondary|' .. first .. '|' .. tostring(idx) end
return ''
"@)
if (-not $info) { throw "phase 1: $Weapon is not in Cac.Weapons" }
$parts = $info -split '\|'
$cat = $parts[0]; $firstRef = $parts[1]; $listIndex = [int]$parts[2]
"phase 1: $Weapon is in the $cat list (head $firstRef, row $listIndex)"

$catId = if ($cat -eq "Primary") { "CacLoadoutEditorMenu_optionsList_Primary_button_0" } else { "CacLoadoutEditorMenu_optionsList_Secondary_button_0" }
# make the slot hold the list head first, so the category button opens that tab
Lua "Engine.SetPlayerData(0, CoD.GetStatsGroupForGameMode(), 'customClasses', 0, 'weaponSetups', $Slot, 'weapon', '$firstRef')" | Out-Null
Start-Sleep -Milliseconds 400
Wait-Element $catId 20 | Out-Null
Click @{ id = $catId; expect_timeout_ms = 20000 } "$cat" | Out-Null

# press right until the rendered rows 2..5 match the target list (fingerprint; row 0 is not
# reliable - some lists start with a nameless null entry)
$fpExpected = Lua ($findFn + "`n" + @"
local l = find('$cat', '$Weapon')
local t = {}
for i = 2, 5 do
  local it = l[i]
  if not it then break end
  local n = type(it) == 'table' and it[1] or it
  t[#t+1] = (tostring(Cac.GetWeaponName('$cat', n)):gsub('[\1-\31]', ''))
end
return table.concat(t, '|')
"@)
$expected = Lua "return (tostring(Cac.GetWeaponName('$cat', '$Weapon')):gsub('[\1-\31]', ''))"
$expParts = @($fpExpected -split '\|')
$onTab = $false
$rows = @()
for ($t = 0; $t -lt 8 -and -not $onTab; $t++) {
    Start-Sleep -Milliseconds 900
    $snapTab = (Rpc $Port "ui_snapshot" @{} 20).result
    $rows = @($snapTab.elements | Where-Object { $_.id -match '^CacDetails_CacDetails_list_button_[0-9]+$' })
    # the weapon's row is rendered: that is its list
    if ($expected -ne "" -and @($rows | Where-Object { ($_.text -replace "[\x01-\x1f]", "").Trim() -eq $expected }).Count -gt 0) { $onTab = $true; break }
    # otherwise the fingerprint: rendered rows 1..4 match the list's rows 2..5
    $rendered = @()
    for ($r = 1; $r -le 4; $r++) {
        $row = @($snapTab.elements | Where-Object { $_.id -eq ("CacDetails_CacDetails_list_button_" + $r) }) | Select-Object -First 1
        $rendered += if ($row) { ($row.text -replace "[\x01-\x1f]", "").Trim() } else { "" }
    }
    $same = 0
    for ($i = 0; $i -lt [Math]::Min($expParts.Count, $rendered.Count); $i++) {
        if ($expParts[$i] -ne "" -and $rendered[$i] -eq $expParts[$i]) { $same++ }
    }
    if ($same -ge 2) { $onTab = $true; break }
    Rpc $Port "input" @{ action = "press"; command = "+moveright"; ms = 120 } 10 | Out-Null
}
if (-not $onTab) { throw "phase 1: the $cat list tab was not reached (expected '$fpExpected' / '$expected')" }

$snap = (Rpc $Port "ui_snapshot" @{} 20).result
$rows = @($snap.elements | Where-Object { $_.id -match '^CacDetails_CacDetails_list_button_[0-9]+$' })
$pick = $rows | Where-Object { ($_.text -replace "[\x01-\x1f]", "").Trim() -eq $expected } | Select-Object -First 1
if (-not $pick -and $listIndex -gt 0) {
    # no display name (e.g. the AW combat knife): use the list position
    $rowId = "CacDetails_CacDetails_list_button_" + ($listIndex - 1)
    $pick = $rows | Where-Object { $_.id -eq $rowId } | Select-Object -First 1
    if (-not $pick) { $pick = [pscustomobject]@{ id = $rowId } }
}
if (-not $pick) {
    $names = @($rows | ForEach-Object { ($_.text -replace "[\x01-\x1f]", "").Trim() }) -join ", "
    throw "phase 1: row '$expected' not rendered; list: $names"
}
Click @{ id = $pick.id; expect_timeout_ms = 20000 } $Weapon | Out-Null
Start-Sleep -Milliseconds 900
$stored = Equipped $Slot
if ($stored -ne $Weapon) { throw "phase 1: the CAC stored '$stored', expected '$Weapon'" }
"phase 1: CAC stored $Weapon in slot $Slot (row '$expected')"
# QUEUE-16: is class_sync's mirror reaching the set the match reads?
"phase 1: ranked=$(Lua "return tostring(Engine.GetPlayerData(0, CoD.StatsGroup.Ranked, 'customClasses', 0, 'weaponSetups', $Slot, 'weapon'))") private=$(Lua "return tostring(Engine.GetPlayerData(0, CoD.StatsGroup.Private, 'privateMatchCustomClasses', 0, 'weaponSetups', $Slot, 'weapon'))")"

Rpc $Port "ui_back" @{} 15 | Out-Null; Start-Sleep -Milliseconds 700
Rpc $Port "ui_back" @{} 15 | Out-Null; Start-Sleep -Milliseconds 700
Rpc $Port "command" @{ command = "quit" } 10 | Out-Null
Start-Sleep -Seconds 4
if (-not $p1.HasExited) { Stop-Process -Id $p1.Id -Force -ErrorAction SilentlyContinue }
Start-Sleep -Seconds 3

# --- phase 2: the match must spawn with it ------------------------------------------------
$p2 = Start-Until @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1", "+set", "g_gametype", "war", "+map", "mp_shipment") { param($proc) Wait-InGame $Port $proc } "phase 2"
Start-Sleep -Seconds 5
# the listen host is a spectator: pick the team, then the class under test (the panel after the
# team pick lists Custom Slot 1..5 and HMW's built-in classes; the old script picked "Assault",
# the built-in assault class, so the match always spawned its default guns)
$team = $false
for ($t = 0; $t -lt 3 -and -not $team; $t++) {
    Rpc $Port "ui_click" @{ text = "TF 141"; wait = $false } 15 | Out-Null
    for ($i = 0; $i -lt 15; $i++) {
        if ((Menu) -eq "class_select_main") { $team = $true; break }
        Start-Sleep -Seconds 1
    }
}
if (-not $team) { throw "phase 2: the class panel did not open" }
Wait-Element "cac_class_button_0" 20 | Out-Null
Click @{ id = "cac_class_button_0"; wait = $false } "custom slot 1" | Out-Null
Start-Sleep -Seconds 5

$weapons = ""
for ($i = 0; $i -lt 30; $i++) {
    $players = Rpc $Port "players" @{} 20
    $me = @($players.result.players | Where-Object { -not $_.bot }) | Select-Object -First 1
    if ($me -and $me.weapons -and $me.weapons.Count -gt 0) {
        $weapons = ($me.weapons | ForEach-Object { $_.name }) -join ","
        break
    }
    if (($i % 5) -eq 4) {
        # not spawned yet: the class click may have been swallowed, try it again
        $m = Menu
        "phase 2: waiting for the spawn (menu $m)"
        if ($m -eq "class_select_main") { Rpc $Port "ui_click" @{ id = "cac_class_button_0"; wait = $false } 15 | Out-Null }
    }
    Start-Sleep -Seconds 1
}
"phase 2: weapons = $weapons"
if (-not $weapons) {
    "phase 2: menu=$(Menu) players=$(@($players.result.players | ForEach-Object { $_.name }) -join ',')"
}

$screenshot = Join-Path $GameDir "mwx-logs\cac-smoke\match-$Weapon-spawn.png"
Rpc $Port "screenshot" @{ path = $screenshot } 30 | Out-Null
Rpc $Port "command" @{ command = "quit" } 10 | Out-Null
Start-Sleep -Seconds 3
if (-not $p2.HasExited) { Stop-Process -Id $p2.Id -Force -ErrorAction SilentlyContinue }

if ($weapons -match [regex]::Escape($SpawnWeapon)) {
    "PASS: spawned with the class weapon ($SpawnWeapon)"
    exit 0
}
"FAIL: the class weapon is not in the loadout ($weapons)"
exit 1

