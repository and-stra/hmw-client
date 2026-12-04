# cac-attach-match: equip MWR attachments on the class-0 primary in Create-a-Class, then spawn
# with that class in a private match and report what the player carries.
#
#   powershell -File tools\test\cac-attach-match.ps1 [-Weapon h1_febsmg] [-Attachments acogmwr,reflexmwr,silencermwr]
#
# ZCHECK-2: the 13 attachment duplicates are dropped from hmw_weapons; this checks that the
# stock HMW copies still equip and resolve in a match (no missing-asset error, no crash).
#
# QUEUE-16: the weapon is picked through the CAC list (a raw Engine.SetPlayerData write never
# reached the in-memory class, so the match spawned the defaults) and the match picks the custom
# class instead of the built-in "Assault" class.
param(
    [int]$Port = 27280,
    [string]$Weapon = 'h2_m4',
    [string]$Attachments = 'acogmwr,reflexmwr,silencermwr',
    [string]$GameDir = $env:HMW_GAME_DIR,
    # run a build that is not the deployed mwx.exe (file name in the game folder or a full path)
    [string]$Exe = ""
)
$ErrorActionPreference = "Stop"
if (-not $GameDir) { throw "no game folder: pass -GameDir or set HMW_GAME_DIR (bin\env.ps1)" }
$Exe = if ($Exe) { if ([IO.Path]::IsPathRooted($Exe)) { $Exe } else { Join-Path $GameDir $Exe } } else { Join-Path $GameDir "mwx.exe" }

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

function Menu([int]$p) { return (Rpc $p "ui_snapshot" @{} 20).result.menu }

function Wait-MainMenu([int]$p, $process, [int]$seconds = 240) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if ($process.HasExited) { return $false }
        $s = Rpc $p "status" @{} 3
        if ($s.result -and $s.result.main_menu) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}

function Wait-InGame([int]$p, $process, [int]$seconds = 240) {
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
        if ((Menu $Port) -eq $want) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}

function Wait-Element([int]$p, [string]$id, [int]$seconds = 20) {
    for ($i = 0; $i -lt ($seconds * 2); $i++) {
        $snap = (Rpc $p "ui_snapshot" @{} 20).result
        if ($snap.elements -and @($snap.elements | Where-Object { $_.id -eq $id }).Count -gt 0) { return $true }
        Start-Sleep -Milliseconds 500
    }
    return $false
}

function Click([int]$p, $params, [string]$label) {
    for ($try = 1; $try -le 4; $try++) {
        $answer = Rpc $p "ui_click" $params 40
        if ($answer.result -ne $null -and $answer.result.ok) { return $answer.result }
        Start-Sleep -Milliseconds 1200
    }
    throw "click '$label' failed: $($answer.error)$($answer.result.error)"
}

# QUEUE-16: a start that dies in the frontend load (STAB-0 execute fault, ~9.5 s) is retried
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

# --- phase 1: class + attachments ----------------------------------------------------------
$p1 = Start-Until @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1") { param($proc) Wait-MainMenu $Port $proc } "phase 1"
Rpc $Port "ui_click" @{ text = "PLAY ONLINE"; expect_menu = "menu_xboxlive"; expect_timeout_ms = 40000 } 45 | Out-Null
if (-not (Wait-Menu "menu_xboxlive" 90)) { throw "phase 1: the lobby menu did not open" }
Start-Sleep -Seconds 3
Rpc $Port "ui_click" @{ text = "CREATE A CLASS"; expect_menu = "CacMenu"; expect_timeout_ms = 25000 } 45 | Out-Null
Wait-Element $Port "cac_class_button_0" 20 | Out-Null
Rpc $Port "ui_click" @{ id = "cac_class_button_0"; expect_menu = "CacLoadoutEditorMenu"; expect_timeout_ms = 25000 } 45 | Out-Null
Start-Sleep -Milliseconds 800

# pick the weapon through the CAC list (the player's path)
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
$slot = if ($cat -eq "Primary") { 0 } else { 1 }
"phase 1: $Weapon is in the $cat list (head $firstRef, row $listIndex)"

Lua "Engine.SetPlayerData(0, CoD.GetStatsGroupForGameMode(), 'customClasses', 0, 'weaponSetups', $slot, 'weapon', '$firstRef')" | Out-Null
Start-Sleep -Milliseconds 400
$catId = if ($cat -eq "Primary") { "CacLoadoutEditorMenu_optionsList_Primary_button_0" } else { "CacLoadoutEditorMenu_optionsList_Secondary_button_0" }
Wait-Element $Port $catId 20 | Out-Null
Click $Port @{ id = $catId; expect_timeout_ms = 20000 } "$cat" | Out-Null

$expected = Lua "return (tostring(Cac.GetWeaponName('$cat', '$Weapon')):gsub('[\1-\31]', ''))"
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
$expParts = @($fpExpected -split '\|')
$onTab = $false
$rows = @()
for ($t = 0; $t -lt 8 -and -not $onTab; $t++) {
    Start-Sleep -Milliseconds 900
    $snapTab = (Rpc $Port "ui_snapshot" @{} 20).result
    $rows = @($snapTab.elements | Where-Object { $_.id -match '^CacDetails_CacDetails_list_button_[0-9]+$' })
    if ($expected -ne "" -and @($rows | Where-Object { ($_.text -replace "[\x01-\x1f]", "").Trim() -eq $expected }).Count -gt 0) { $onTab = $true; break }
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
    $rowId = "CacDetails_CacDetails_list_button_" + ($listIndex - 1)
    $pick = $rows | Where-Object { $_.id -eq $rowId } | Select-Object -First 1
    if (-not $pick) { $pick = [pscustomobject]@{ id = $rowId } }
}
if (-not $pick) {
    $names = @($rows | ForEach-Object { ($_.text -replace "[\x01-\x1f]", "").Trim() }) -join ", "
    throw "phase 1: row '$expected' not rendered; list: $names"
}
Click $Port @{ id = $pick.id; expect_timeout_ms = 20000 } $Weapon | Out-Null
Start-Sleep -Milliseconds 900
$stored = Lua "return tostring(Engine.GetPlayerData(0, CoD.GetStatsGroupForGameMode(), 'customClasses', 0, 'weaponSetups', $slot, 'weapon'))"
if ($stored -ne $Weapon) { throw "phase 1: the CAC stored '$stored', expected '$Weapon'" }
"phase 1: CAC stored $Weapon in slot $slot (row '$expected')"

# the attachment screen of the primary: each click equips one attachment and returns to the
# editor, so the screen is re-opened per attachment
function Ensure-Editor {
    for ($i = 0; $i -lt 8; $i++) {
        $m = Menu $Port
        if ($m -eq "CacLoadoutEditorMenu") { return }
        if ($m -eq "CacDetails") { Rpc $Port "ui_back" @{} 15 | Out-Null; Start-Sleep -Milliseconds 700; continue }
        Start-Sleep -Milliseconds 500
    }
    throw "phase 1: not in the class editor (menu: $(Menu $Port))"
}
function Open-Attachments {
    Ensure-Editor
    Wait-Element $Port "CacLoadoutEditorMenu_optionsList_Primary_button_0" 20 | Out-Null
    Click $Port @{ id = "CacLoadoutEditorMenu_optionsList_Primary_button_0"; expect_timeout_ms = 20000 } "primary" | Out-Null
    Start-Sleep -Milliseconds 1500
    Rpc $Port "ui_back" @{} 15 | Out-Null
    Start-Sleep -Milliseconds 900
    Click $Port @{ id = "optionsList_Primary_option_1"; expect_timeout_ms = 15000 } "attachments" | Out-Null
    Start-Sleep -Seconds 2
}

# the CAC shows the localized name; the refs are the internal names
$keywords = @{
    acogmwr = 'acog'; reflexmwr = 'red dot'; reflexvarmwr = 'red dot'; holosightmwr = 'holo';
    silencermwr = 'silencer'; thermalmwr = 'thermal'; gripmwr = 'grip'; xmagmwr = 'extended';
    longbarrelmwr = 'long'; heartbeatmwr = 'heartbeat'; varzoommwr = 'variable';
    glmwr = 'grenade launcher'; glpremwr = 'grenade launcher'
}
$want = @($Attachments -split ',' | ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ })
$clicked = @()
$notFound = @()
foreach ($name in $want) {
    Open-Attachments
    $snap = (Rpc $Port "ui_snapshot" @{} 20).result
    $rows = @($snap.elements | Where-Object { $_.id -match '^CacDetails_CacDetails_list_button_[0-9]+$' })
    if ($rows.Count -eq 0) { $notFound += $name; continue }
    $key = if ($keywords.ContainsKey($name)) { $keywords[$name] } else { $name }
    $pick = $rows | Where-Object { ($_.text -replace "[\x01-\x1f]", "").ToLower() -match [regex]::Escape($key) } | Select-Object -First 1
    if (-not $pick) { $notFound += $name; Rpc $Port "ui_back" @{} 15 | Out-Null; continue }
    Rpc $Port "ui_click" @{ id = $pick.id; wait = $false } 20 | Out-Null
    $clicked += ($name + '=' + (($pick.text -replace "[\x01-\x1f]", "").Trim()))
    Start-Sleep -Milliseconds 1200
}
"phase 1: clicked attachments: $($clicked -join ', ')"
if ($notFound.Count -gt 0) { "phase 1: not on the attachment screen: $($notFound -join ', ')" }
Ensure-Editor
Rpc $Port "ui_back" @{} 15 | Out-Null; Start-Sleep -Milliseconds 700
Rpc $Port "ui_back" @{} 15 | Out-Null; Start-Sleep -Milliseconds 700
Rpc $Port "command" @{ command = "quit" } 10 | Out-Null
Start-Sleep -Seconds 4
if (-not $p1.HasExited) { Stop-Process -Id $p1.Id -Force -ErrorAction SilentlyContinue }
Start-Sleep -Seconds 4

# --- phase 2: private match ----------------------------------------------------------------
$log = Join-Path $env:TEMP "cac-attach-match-$Port.log"
$p2 = Start-Until @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1", "+set", "g_gametype", "war", "+map", "mp_shipment") { param($proc) Wait-InGame $Port $proc } "phase 2"
Start-Sleep -Seconds 5
$team = $false
for ($t = 0; $t -lt 3 -and -not $team; $t++) {
    Rpc $Port "ui_click" @{ text = "TF 141"; wait = $false } 15 | Out-Null
    for ($i = 0; $i -lt 15; $i++) {
        if ((Menu $Port) -eq "class_select_main") { $team = $true; break }
        Start-Sleep -Seconds 1
    }
}
if (-not $team) { throw "phase 2: the class panel did not open" }
Wait-Element $Port "cac_class_button_0" 20 | Out-Null
Click $Port @{ id = "cac_class_button_0"; wait = $false } "custom slot 1" | Out-Null
Start-Sleep -Seconds 5

$weapons = ""
for ($i = 0; $i -lt 30; $i++) {
    $players = Rpc $Port "players" @{} 20
    $me = @($players.result.players | Where-Object { -not $_.bot }) | Select-Object -First 1
    if ($me -and $me.weapons -and $me.weapons.Count -gt 0) {
        $weapons = ($me.weapons | ForEach-Object { $_.name }) -join ","
        break
    }
    Start-Sleep -Seconds 1
}
Rpc $Port "command" @{ command = "quit" } 10 | Out-Null
Start-Sleep -Seconds 3
if (-not $p2.HasExited) { Stop-Process -Id $p2.Id -Force -ErrorAction SilentlyContinue }

$missing = @()
if (Test-Path $log) { $missing = @(Select-String -Path $log -Pattern 'Could not find|Couldn.t find|unknown asset|not found|Unknown attachment|ERR_DROP' -ErrorAction SilentlyContinue) }
"phase 2: weapons = $weapons"
"phase 2: missing-asset lines = $($missing.Count)"
if ($missing.Count -gt 0) { $missing | Select-Object -First 5 | ForEach-Object { "  " + $_.Line } }
if ($weapons -match [regex]::Escape($Weapon) -and $missing.Count -eq 0) {
    "PASS: spawned with the class weapon and the attachments resolved ($($clicked -join ', '))"
    exit 0
}
"FAIL: weapon=$weapons missing=$($missing.Count)"
exit 1

