# weapon-sweep: every gun row the Create-a-Class offers, through the path a player takes.
#
#   powershell -File tools\test\weapon-sweep.ps1 [-Guns h2_kriss,h1_m16] [-Only h2_] [-Limit 20]
#     [-Out reports\CN\sweep-<build>.tsv] [-Slots 5] [-Map mp_shipment] [-SkipMatch] [-SkipCac]
#
# Built from cac-match-smoke.ps1 (its CAC row pick is the same code) and cac-smoke.ps1's row walk.
# Per gun row (the CAC's own primary + secondary lists):
#
#   phase A  CAC: the row is listed with a name, clicking it stores the gun in the class
#            (Engine.GetPlayerData == the row, both sets), and the editor draws it (screenshot).
#   phase B  match: spawn from the class -> the player holds that gun -> fire (clip ammo falls) ->
#            ADS -> reload -> 1st person screenshot. A class only takes effect on a spawn, and the
#            in-match class panel does not respawn, so the next class comes from a map reload of the
#            same map (the user's own way to the next round) and its class panel.
#
# 5 classes per CAC session (the panel's custom slots), 5 guns per match session.
#
# One row per gun in the TSV: gun, preview, name, fires, picture, verdict.
# Pictures go to GAME\mwx-logs\sweep\<gun>-cac.png / -match.png; tools\test\sheet.ps1 makes a sheet.
param(
    [int]$Port = 27280,
    [string]$GameDir = $env:HMW_GAME_DIR,
    [string]$Out = "",
    [string]$Build = "",
    [string]$Only = "",
    [string[]]$Guns = @(),
    [int]$Slots = 5,
    [string]$Map = "mp_shipment",
    [string]$Gametype = "war",
    [switch]$SkipMatch,
    [switch]$SkipCac,
    [string]$Screenshots = "",
    [string]$Exe = "",
    [int]$Limit = 0
)
$ErrorActionPreference = "Stop"
if (-not $GameDir) { throw "no game folder: pass -GameDir or set HMW_GAME_DIR (bin\env.ps1)" }
$Exe = if ($Exe) { if ([IO.Path]::IsPathRooted($Exe)) { $Exe } else { Join-Path $GameDir $Exe } } else { Join-Path $GameDir "mwx.exe" }
if (-not $Out) { $Out = "F:\hmw-workspace\reports\CN\sweep-$Build.tsv" }
if (-not $Screenshots) { $Screenshots = Join-Path $GameDir "mwx-logs\sweep" }
New-Item -ItemType Directory -Force -Path (Split-Path $Out -Parent), $Screenshots | Out-Null
if (-not $Build) { $Build = (Get-Date -Format "yyyyMMdd-HHmm") }

function Rpc([string]$method, $params = @{}, [int]$timeout = 30) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 20 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout }
    catch { return [pscustomobject]@{ error = "no answer: $($_.Exception.Message)" } }
}
function Lua([string]$code) {
    $r = Rpc "lua_eval" @{ code = $code } 25
    if ($r.result -and $r.result.ok) { return [string]$r.result.result }
    return ""
}
function Gsc([string]$code) {
    $r = Rpc "gsc_eval" @{ code = $code } 25
    if ($r.result -and $r.result.ok) { return [string]$r.result.result }
    return ""
}
function Menu { return (Rpc "ui_snapshot" @{} 20).result.menu }
function Wait-MainMenu($process, [int]$seconds = 240) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if ($process.HasExited) { return $false }
        $s = Rpc "status" @{} 3
        if ($s.result -and $s.result.main_menu) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}
function Wait-InGame($process, [int]$seconds = 180) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if ($process.HasExited) { return $false }
        $s = Rpc "status" @{} 3
        if ($s.result -and $s.result.in_game) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}
function Wait-Element([string]$id, [int]$seconds = 20) {
    for ($i = 0; $i -lt ($seconds * 2); $i++) {
        $snap = (Rpc "ui_snapshot" @{} 20).result
        if ($snap.elements -and @($snap.elements | Where-Object { $_.id -eq $id }).Count -gt 0) { return $true }
        Start-Sleep -Milliseconds 500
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
function Open-Lobby {
    # the lobby menu builds after the click: click by id, then wait, then retry by text once
    Rpc "ui_click" @{ id = "mp_main_menu_play_online"; wait = $false } 20 | Out-Null
    if (Wait-Menu "menu_xboxlive" 30) { return $true }
    Rpc "ui_click" @{ text = "PLAY ONLINE"; wait = $false } 20 | Out-Null
    return (Wait-Menu "menu_xboxlive" 30)
}
function Open-Cac {
    for ($t = 0; $t -lt 3; $t++) {
        Rpc "ui_click" @{ text = "CREATE A CLASS"; wait = $false } 20 | Out-Null
        if (Wait-Menu "CacMenu" 20) { return $true }
    }
    return $false
}
function Click($params, [string]$label) {
    for ($try = 1; $try -le 4; $try++) {
        $a = Rpc "ui_click" $params 40
        if ($a.result -and $a.result.ok) { return $a.result }
        Start-Sleep -Milliseconds 1200
    }
    throw "click '$label' failed: $($a.error)$($a.result.error)"
}
function Shot([string]$name) {
    $path = Join-Path $Screenshots $name
    Rpc "screenshot" @{ path = $path } 30 | Out-Null
    return $path
}
function Equipped([int]$slot) { return (Lua "return tostring(Engine.GetPlayerData(0, CoD.StatsGroup.Ranked, 'customClasses', $slot, 'weaponSetups', 0, 'weapon'))") }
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
function Close-Client($proc) {
    Rpc "command" @{ command = "quit" } 10 | Out-Null
    Start-Sleep -Seconds 4
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 3
}

$rows = @()
function Add-Row($gun, $preview, $name, $fires, $picture, $verdict) {
    $script:rows += [pscustomobject]@{ gun = $gun; preview = $preview; name = $name; fires = $fires; picture = $picture; verdict = $verdict }
    Write-Rows
}
function Write-Rows {
    $lines = @("gun`tpreview`tname`tfires`tpicture`tverdict")
    foreach ($r in $script:rows) { $lines += ("{0}`t{1}`t{2}`t{3}`t{4}`t{5}" -f $r.gun, $r.preview, $r.name, $r.fires, $r.picture, $r.verdict) }
    Set-Content -Path $Out -Value $lines -Encoding UTF8
}

# --- the CAC rows, from the CAC itself ---------------------------------------------------------
$findFn = @"
local function rows(cat)
  local out = {}
  local cats = Cac.Weapons[cat]
  if type(cats) ~= 'table' then return out end
  -- the editor's rows are the numbered lists; the named tables repeat them or hold other data
  for key = 1, 40 do
    local l = cats[key]
    if type(l) == 'table' then
      for i, it in ipairs(l) do
        local n = type(it) == 'table' and it[1] or it
        if type(n) == 'string' and n ~= '' and n ~= 'none' then
          out[#out+1] = { name = n, index = i, list = key }
        end
      end
    end
  end
  return out
end
"@

function Get-CacRows {
    $text = Lua ($findFn + "`n" + @"
local res = {}
for _, cat in ipairs({ 'Primary', 'Secondary' }) do
  for _, r in ipairs(rows(cat)) do
    res[#res+1] = cat .. '\t' .. r.name .. '\t' .. tostring(r.index) .. '\t' .. tostring(r.list)
  end
end
return table.concat(res, '\n')
"@)
    $list = @()
    foreach ($line in ($text -split "`n")) {
        if (-not $line.Trim()) { continue }
        $p = $line -split "`t"
        if ($p.Count -lt 4) { continue }
        $list += [pscustomobject]@{ Category = $p[0]; Name = $p[1]; Index = [int]$p[2]; List = [int]$p[3] }
    }
    return $list
}

# Pick one gun in the CAC editor, the way a player does (cac-match-smoke.ps1 phase 1).
function Pick-InCac($gun, [int]$slot) {
    $expected = Lua "return (tostring(Cac.GetWeaponName('$($gun.Category)', '$($gun.Name)')):gsub('[\1-\31]', ''))"
    $slotId = "cac_class_button_$slot"
    if (-not (Wait-Element $slotId 15)) { return @{ ok = $false; why = "no class button $slot" } }
    Click @{ id = $slotId; expect_menu = "CacLoadoutEditorMenu"; expect_timeout_ms = 25000 } "class $slot" | Out-Null
    Start-Sleep -Milliseconds 800
    $catId = "CacLoadoutEditorMenu_optionsList_$($gun.Category)_button_0"
    if (-not (Wait-Element $catId 15)) { return @{ ok = $false; why = "no $($gun.Category) button" } }
    Click @{ id = $catId; expect_timeout_ms = 20000 } $gun.Category | Out-Null
    # walk right until the target's row is rendered
    $onTab = $false
    for ($t = 0; $t -lt 12 -and -not $onTab; $t++) {
        Start-Sleep -Milliseconds 800
        $snap = (Rpc "ui_snapshot" @{} 20).result
        $listRows = @($snap.elements | Where-Object { $_.id -match '^CacDetails_CacDetails_list_button_[0-9]+$' })
        if ($expected -ne "" -and @($listRows | Where-Object { ($_.text -replace "[\x01-\x1f]", "").Trim() -eq $expected }).Count -gt 0) { $onTab = $true; break }
        Rpc "input" @{ action = "press"; command = "+moveright"; ms = 120 } 10 | Out-Null
    }
    $snap = (Rpc "ui_snapshot" @{} 20).result
    $listRows = @($snap.elements | Where-Object { $_.id -match '^CacDetails_CacDetails_list_button_[0-9]+$' })
    $pick = $listRows | Where-Object { ($_.text -replace "[\x01-\x1f]", "").Trim() -eq $expected } | Select-Object -First 1
    if (-not $pick -and $expected -eq "") {
        # no display name: use the rendered position of the row's list index
        $rowId = "CacDetails_CacDetails_list_button_" + ($gun.Index - 1)
        $pick = $listRows | Where-Object { $_.id -eq $rowId } | Select-Object -First 1
    }
    if (-not $pick) {
        $names = @($listRows | ForEach-Object { ($_.text -replace "[\x01-\x1f]", "").Trim() }) -join ", "
        return @{ ok = $false; why = "row '$expected' not rendered (list: $names)" }
    }
    Click @{ id = $pick.id; expect_timeout_ms = 20000 } $gun.Name | Out-Null
    Start-Sleep -Milliseconds 900
    $stored = Equipped $slot
    $preview = Shot "$($gun.Name)-cac.png"
    if ($stored -ne $gun.Name) { return @{ ok = $false; why = "CAC stored '$stored'"; preview = $preview } }
    return @{ ok = $true; preview = $preview; expected = $expected }
}

# --- phase A: fill the classes -----------------------------------------------------------------
$pending = @()
$index = 0
$all = @()
while ($true) {
    $batch = @()
    if (-not $SkipCac) {
        $p1 = Start-Until @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1") { param($proc) Wait-MainMenu $proc } "cac"
        if (-not (Open-Lobby)) { throw "the lobby menu did not open" }
        Start-Sleep -Seconds 3
        if (-not (Open-Cac)) { throw "the class menu did not open" }
        Wait-Element "cac_class_button_0" 20 | Out-Null
        if ($all.Count -eq 0) {
            $all = @(Get-CacRows)
            if ($Guns.Count -gt 0) {
                $all = @($all | Where-Object { $Guns -contains $_.Name })
            }
            if ($Only) { $all = @($all | Where-Object { $_.Name -match $Only }) }
            if ($Limit -gt 0 -and $all.Count -gt $Limit) { $all = $all[0..($Limit - 1)] }
            "weapon-sweep: $($all.Count) gun row(s), $Slots per session, map $Map"
        }
        $batch = @($all[$index..([Math]::Min($index + $Slots - 1, $all.Count - 1))] | Where-Object { $_ })
        if ($batch.Count -eq 0) { Close-Client $p1; break }
        $slot = 0
        foreach ($gun in $batch) {
            $res = Pick-InCac $gun $slot
            if ($res.ok) {
                "phase A: $($gun.Name) stored in slot $slot"
                $pending += [pscustomobject]@{ Gun = $gun; Slot = $slot; Preview = $res.preview }
            } else {
                "phase A: $($gun.Name) FAILED - $($res.why)"
                Add-Row $gun.Name "fail" "fail" "not tested" "no" ("cac: " + $res.why)
            }
            Rpc "ui_back" @{} 15 | Out-Null; Start-Sleep -Milliseconds 700
            $slot++
        }
        Close-Client $p1
    } else {
        # -SkipCac: the classes are already filled in slot 0..N
        $batch = @($all[$index..([Math]::Min($index + $Slots - 1, $all.Count - 1))] | Where-Object { $_ })
        $slot = 0
        foreach ($gun in $batch) { $pending += [pscustomobject]@{ Gun = $gun; Slot = $slot; Preview = "" }; $slot++ }
    }
    $index += $Slots
    if ($SkipCac -or $SkipMatch -or $index -ge $all.Count) { break }
}

if ($SkipMatch) {
    Write-Rows
    "weapon-sweep: phase A only, $Out"
    exit 0
}

# --- phase B: one match session, a map reload per class ----------------------------------------
if ($pending.Count -eq 0) { Write-Rows; "weapon-sweep: nothing to test in a match"; exit 0 }

function Test-InMatch($entry) {
    $gun = $entry.Gun
    $team = $false
    for ($t = 0; $t -lt 3 -and -not $team; $t++) {
        Rpc "ui_click" @{ text = "TF 141"; wait = $false } 15 | Out-Null
        for ($i = 0; $i -lt 15; $i++) {
            if ((Menu) -eq "class_select_main") { $team = $true; break }
            Start-Sleep -Seconds 1
        }
    }
    if (-not $team) { return @{ name = ""; fires = "no"; picture = ""; why = "no class panel" } }
    Wait-Element "cac_class_button_$($entry.Slot)" 20 | Out-Null
    Click @{ id = "cac_class_button_$($entry.Slot)"; wait = $false } "class $($entry.Slot)" | Out-Null
    Start-Sleep -Seconds 4
    $weapons = ""
    for ($i = 0; $i -lt 25; $i++) {
        $players = Rpc "players" @{} 20
        $me = @($players.result.players | Where-Object { -not $_.bot }) | Select-Object -First 1
        if ($me -and $me.weapons -and $me.weapons.Count -gt 0) { $weapons = ($me.weapons | ForEach-Object { $_.name }) -join ","; break }
        Start-Sleep -Seconds 1
    }
    $fires = "no"
    $clip = Gsc 'p = level.players[0]; mwx_result(p GetWeaponAmmoClip(p getcurrentweapon()));'
    $picture = ""
    if ($clip -ne "" -and $clip -ne $null) {
        $ammoBefore = [int]$clip
        Rpc "input" @{ action = "press"; command = "+attack"; ms = 400 } 15 | Out-Null
        Start-Sleep -Milliseconds 600
        $after = Gsc 'p = level.players[0]; mwx_result(p GetWeaponAmmoClip(p getcurrentweapon()));'
        if ($after -ne "" -and [int]$after -lt $ammoBefore) { $fires = "yes" }
        Rpc "input" @{ action = "press"; command = "+toggleads"; ms = 100 } 10 | Out-Null
        Start-Sleep -Milliseconds 600
        $picture = Shot "$($gun.Name)-match.png"
        Rpc "input" @{ action = "press"; command = "+reload"; ms = 100 } 10 | Out-Null
    } else {
        $picture = Shot "$($gun.Name)-match.png"
    }
    return @{ name = $weapons; fires = $fires; picture = $picture; why = "" }
}

# the classes live in the profile, so one match session can walk every batch with a map reload
$p2 = Start-Until @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1", "+set", "g_gametype", $Gametype, "+map", $Map) { param($proc) Wait-InGame $proc } "match"
Start-Sleep -Seconds 4
$n = 0
foreach ($entry in $pending) {
    if ($n -gt 0) {
        Rpc "command" @{ command = "map $Map" } 20 | Out-Null
        if (-not (Wait-InGame $p2 180)) { Add-Row $entry.Gun.Name "?" "?" "not tested" "no" "map reload failed"; break }
        Start-Sleep -Seconds 3
    }
    $n++
    $r = Test-InMatch $entry
    $held = ($r.name -match [regex]::Escape($entry.Gun.Name))
    $verdict = "ok"
    if (-not $held) { $verdict = "wrong gun ($($r.name))" }
    elseif ($r.fires -ne "yes") { $verdict = "no fire" }
    Add-Row $entry.Gun.Name $(if ($entry.Preview) { "ok" } else { "?" }) $(if ($held) { "ok" } else { "fail" }) $r.fires $(if ($r.picture) { "ok" } else { "no" }) $verdict
    "phase B: $($entry.Gun.Name) -> held [$($r.name)] fires=$($r.fires) verdict=$verdict"
}
Close-Client $p2

Write-Rows
$bad = @($script:rows | Where-Object { $_.verdict -ne "ok" })
"weapon-sweep: $($script:rows.Count) row(s), $($bad.Count) not ok -> $Out"
exit $(if ($bad.Count -gt 0) { 1 } else { 0 })
