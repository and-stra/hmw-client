# weapon-lane - the fast lane for CLEAN-DAY row 1 (Claude, 24 Dec: sweep-test11 is enough,
# the CAC click path is a sample; the classes are written, not clicked).
#
#   powershell -File tools\test\weapon-lane.ps1 [-Set guns|equipment|all] [-Guns a,b] [-Only h2_]
#     [-Out reports\CN\lane-<build>.tsv] [-Batch 10] [-Map mp_shipment]
#
# One frontend session writes 5 custom classes (the in-match class panel shows 5 custom slots,
# primary + secondary per slot, the way cn-cacstore.ps1 writes them: Engine.SetPlayerData, mirrored to the private set by class_sync),
# then one match on $Map walks the slots: the class panel picks the slot, a suicide respawns on it,
# and the player record (MCP players: current_weapon, weapons[] with clip/stock) says what is in
# hand and whether a shot takes ammo. The secondary is put in hand with switchToWeapon. A picture
# per row. Between two batches: disconnect (no client restart) -> write the next ten -> map again.
#
# Negative control (proves the lane can fail): with 2d208fc4's rows taken out of
# GAME\mwx\scripts\mp\mwr_weapons.gsc, h2_iw5acr must come out as the L86 LSW (h2_sa80).
param(
    [int]$Port = 27290,
    [string]$GameDir = $env:HMW_GAME_DIR,
    [string]$Out = "",
    [string]$Build = "",
    [string]$Only = "",
    [string[]]$Guns = @(),
    [string]$Set = "guns",
    [int]$Batch = 5,
    [string]$Map = "mp_shipment",
    [string]$Gametype = "war",
    [string]$Exe = "",
    [string]$Screenshots = "",
    [int]$Limit = 0
)
$ErrorActionPreference = "Stop"
if (-not $GameDir) { throw "no game folder: pass -GameDir or set HMW_GAME_DIR (bin\env.ps1)" }
$Guns = @($Guns | ForEach-Object { $_ -split ',' } | Where-Object { $_ })
$Exe = if ($Exe) { if ([IO.Path]::IsPathRooted($Exe)) { $Exe } else { Join-Path $GameDir $Exe } } else { Join-Path $GameDir "mwx.exe" }
if (-not $Out) { $Out = "F:\hmw-workspace\reports\CN\lane-$Build.tsv" }
if (-not $Screenshots) { $Screenshots = Join-Path $GameDir "mwx-logs\lane" }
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
function Me { return (@((Rpc "players" @{} 20).result.players) | Where-Object { -not $_.bot }) | Select-Object -First 1 }
function Shot([string]$name) {
    $path = Join-Path $Screenshots $name
    Rpc "screenshot" @{ path = $path } 30 | Out-Null
    return $path
}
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
function Wait-Element([string]$id, [int]$seconds = 15) {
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
function Dismiss-Dialog {
    for ($i = 0; $i -lt 4; $i++) {
        $sn = (Rpc "ui_snapshot" @{} 20).result
        if (-not ($sn.elements -and @($sn.elements | Where-Object { $_.id -eq "yes_button_id" }).Count -gt 0)) { return }
        Rpc "ui_click" @{ id = "yes_button_id"; wait = $false } 20 | Out-Null
        Start-Sleep -Milliseconds 800
    }
}
function Start-Until([string[]]$arguments, [scriptblock]$ready, [string]$label, [int]$tries = 3) {
    for ($t = 1; $t -le $tries; $t++) {
        $proc = Start-Process -FilePath $Exe -ArgumentList $arguments -WorkingDirectory $GameDir -PassThru
        if (& $ready $proc) { Dismiss-Dialog; return $proc }
        if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
        "start $t of $tries for $label failed (crashed: $($proc.HasExited))"
        Start-Sleep -Seconds 5
    }
    throw "${label}: no client after $tries starts"
}

$rows = @()
function Add-Row($row, $class, $weapon, $fires, $picture, $verdict) {
    $script:rows += [pscustomobject]@{ row = $row; class = $class; weapon = $weapon; fires = $fires; picture = $picture; verdict = $verdict }
    Write-Rows
}
function Write-Rows {
    $lines = @("row`toption`tlist`tindex`tshown`tclass`tweapon`tfires`tpicture`tverdict")
    foreach ($r in $script:rows) {
        $lines += ("{0}`t{1}`t{2}`t{3}`t{4}`t{5}`t{6}`t{7}`t{8}`t{9}" -f $r.row.Ref, $r.row.Option, $r.row.List, $r.row.Index, $r.row.Shown, $r.class, $r.weapon, $r.fires, $r.picture, $r.verdict)
    }
    Set-Content -Path $Out -Value $lines -Encoding UTF8
}

# --- the rows, from the CAC's own tables ---------------------------------------------------------
function Get-CacRows {
    $text = Lua @"
local out = {}
local function add(opt, list, field, rows, kind)
  for i, it in ipairs(rows) do
    local n = type(it) == 'table' and it[1] or it
    if type(n) == 'string' and n ~= '' and n ~= 'none' then
      local shown = tostring(Cac.GetWeaponName(opt, n))
      shown = shown:gsub('[\1-\31]', '')
      out[#out+1] = opt .. '\t' .. list .. '\t' .. i .. '\t' .. n .. '\t' .. shown .. '\t' .. field .. '\t' .. kind
    end
  end
end
local P = Cac.Weapons.Primary
for _, cls in ipairs({ 'weapon_assault', 'weapon_smg', 'weapon_sniper', 'weapon_shotgun', 'weapon_heavy' }) do
  if type(P[cls]) == 'table' then add('Primary', cls, 'weaponSetups,0,weapon', P[cls], 'gun') end
end
local S = Cac.Weapons.Secondary
for _, cls in ipairs({ 'weapon_pistol', 'weapon_secondary_machine_pistol', 'weapon_secondary_shotgun', 'weapon_projectile' }) do
  if type(S[cls]) == 'table' then add('Secondary', cls, 'weaponSetups,1,weapon', S[cls], 'gun') end
end
local E = Cac.Weapons.Equipment
if type(E.equipment_lethal) == 'table' then add('Lethal', 'equipment_lethal', 'equipment,0', E.equipment_lethal, 'equipment') end
if type(E.equipment_tactical) == 'table' then add('Tactical', 'equipment_tactical', 'equipment,1', E.equipment_tactical, 'equipment') end
if type(Cac.Weapons.Melee.weapon_melee) == 'table' then add('Melee', 'weapon_melee', 'meleeWeapon', Cac.Weapons.Melee.weapon_melee, 'deathstreak') end
return table.concat(out, '\n')
"@
    $list = @()
    foreach ($line in ($text -split "`n")) {
        if (-not $line.Trim()) { continue }
        $p = $line -split "`t"
        if ($p.Count -lt 7) { continue }
        $list += [pscustomobject]@{ Option = $p[0]; List = $p[1]; Index = [int]$p[2]; Ref = $p[3]; Shown = $p[4]; Field = $p[5]; Kind = $p[6] }
    }
    return $list
}

# --- class writes -------------------------------------------------------------------------------
function Write-Classes($slots) {
    $lines = @()
    $checks = @()
    for ($i = 0; $i -lt $slots.Count; $i++) {
        $s = $slots[$i]
        if ($s.Primary) {
            $lines += ("Engine.SetPlayerData(0, CoD.StatsGroup.Ranked, 'customClasses', $i, 'weaponSetups', 0, 'weapon', '{0}')" -f $s.Primary.Ref)
            $checks += ("t[#t+1] = 'p$i=' .. tostring(Engine.GetPlayerData(0, CoD.StatsGroup.Private, 'privateMatchCustomClasses', $i, 'weaponSetups', 0, 'weapon'))")
        }
        if ($s.Secondary) {
            $lines += ("Engine.SetPlayerData(0, CoD.StatsGroup.Ranked, 'customClasses', $i, 'weaponSetups', 1, 'weapon', '{0}')" -f $s.Secondary.Ref)
            $checks += ("t[#t+1] = 's$i=' .. tostring(Engine.GetPlayerData(0, CoD.StatsGroup.Private, 'privateMatchCustomClasses', $i, 'weaponSetups', 1, 'weapon'))")
        }
        foreach ($e in @($s.Equipment)) {
            if (-not $e) { continue }
            $fa = ($e.Field -split ',' | ForEach-Object { if ($_ -match '^-?\d+$') { $_ } else { "'$_'" } }) -join ','
            $lines += ("Engine.SetPlayerData(0, CoD.StatsGroup.Ranked, 'customClasses', $i, $fa, '{0}')" -f $e.Ref)
            $checks += ("t[#t+1] = 'e$i=' .. tostring(Engine.GetPlayerData(0, CoD.StatsGroup.Private, 'privateMatchCustomClasses', $i, $fa))")
        }
    }
    if ($lines.Count -eq 0) { return "nothing" }
    # the private set is what a LAN private match reads (class_sync mirrors every ranked write); read
    # it back, and write again when a slot did not take (a write right after a disconnect can be lost)
    $want = @{}
    for ($i = 0; $i -lt $slots.Count; $i++) {
        $s = $slots[$i]
        if ($s.Primary) { $want["p$i"] = $s.Primary.Ref }
        if ($s.Secondary) { $want["s$i"] = $s.Secondary.Ref }
        foreach ($e in @($s.Equipment)) { if ($e) { $want["e$i"] = $e.Ref } }
    }
    $got = ""
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $got = Lua (($lines -join "`n") + "`nlocal t = {}`n" + ($checks -join "`n") + "`nreturn table.concat(t, ',')")
        $bad = @()
        foreach ($k in $want.Keys) {
            if ($got -notmatch ([regex]::Escape("$k=" + $want[$k]) + '(,|$)')) { $bad += $k }
        }
        if ($bad.Count -eq 0) { return "written+verified (attempt $attempt)" }
        Start-Sleep -Seconds 2
    }
    return ("written, NOT verified: " + ($bad -join ",") + " readback " + $got)
}

# --- match ---------------------------------------------------------------------------------------
function Spawn-Slot([int]$slot, [bool]$first) {
    if ($first) {
        $deadline = (Get-Date).AddSeconds(150)
        while ((Get-Date) -lt $deadline) {
            $m = Menu
            if ($m -eq "team_select_main") { Rpc "ui_click" @{ id = "team_select_main_button_1"; wait = $false } 20 | Out-Null; Start-Sleep -Seconds 2; continue }
            if ($m -eq "class_select_main") {
                if (Wait-Element "cac_class_button_$slot" 10) { Rpc "ui_click" @{ id = "cac_class_button_$slot"; wait = $false } 20 | Out-Null; Start-Sleep -Seconds 4; break }
            }
            Start-Sleep -Seconds 1
        }
    } else {
        Rpc "ui_open" @{ name = "class_select_main"; timeout_ms = 15000 } 20 | Out-Null
        Start-Sleep -Milliseconds 900
        if (-not (Wait-Element "cac_class_button_$slot" 10)) { return $false }
        Rpc "ui_click" @{ id = "cac_class_button_$slot"; wait = $false } 20 | Out-Null
        Start-Sleep -Milliseconds 900
        Gsc 'p = level.players[0]; p maps\mp\_utility::_suicide(); mwx_result("ok");' | Out-Null
    }
    $want = "custom" + ($slot + 1)
    for ($i = 0; $i -lt 15; $i++) {
        Start-Sleep -Seconds 1
        $me = Me
        if ($me -and $me.alive -and $me.class -eq $want) { return $true }
    }
    $me = Me
    return ($me -and $me.alive -and $me.class -eq $want)
}

function Hold-And-Fire($row, $me) {
    # returns @{ ok; weapon; fires; why }
    $weapons = @($me.weapons)
    $ref = $row.Ref
    $entry = $weapons | Where-Object { $_.name -eq $ref -or $_.name -like ($ref + "_*") } | Select-Object -First 1
    if (-not $entry) {
        $names = @($weapons | ForEach-Object { $_.name }) -join ","
        return @{ ok = $false; weapon = $names; fires = "no"; why = "not in the loadout" }
    }
    $cur = $me.current_weapon
    if ($cur -ne $entry.name) {
        Gsc ("p = level.players[0]; p switchToWeapon(`"$($entry.name)`"); mwx_result(`"ok`");") | Out-Null
        Start-Sleep -Milliseconds 1200
        $me = Me
        $cur = $me.current_weapon
    }
    if ($cur -ne $entry.name) {
        return @{ ok = $false; weapon = $cur; fires = "no"; why = "held '$cur', not '$($entry.name)'" }
    }
    $before = ($me.weapons | Where-Object { $_.name -eq $cur } | Select-Object -First 1).clip
    $fires = "n/a"
    # the clip can read 0 for a moment after the spawn: wait for it instead of calling it n/a
    for ($w = 0; $w -lt 4 -and ($null -eq $before -or [int]$before -le 0); $w++) {
        Start-Sleep -Seconds 1
        $me = Me
        $before = ($me.weapons | Where-Object { $_.name -eq $cur } | Select-Object -First 1).clip
    }
    if ($null -ne $before -and [int]$before -gt 0) {
        # a shot right at the spawn can be swallowed: settle, fire, and retry once
        Start-Sleep -Milliseconds 900
        $me = Me
        $before = ($me.weapons | Where-Object { $_.name -eq $cur } | Select-Object -First 1).clip
        for ($try = 0; $try -lt 2; $try++) {
            Rpc "input" @{ action = "press"; command = "+attack"; ms = 400 } 15 | Out-Null
            Start-Sleep -Milliseconds 900
            $me = Me
            $after = ($me.weapons | Where-Object { $_.name -eq $cur } | Select-Object -First 1).clip
            if ($null -ne $after -and [int]$after -lt [int]$before) { $fires = "yes"; break }
            Start-Sleep -Milliseconds 700
        }
        Rpc "input" @{ action = "press"; command = "+toggleads"; ms = 100 } 10 | Out-Null
        Start-Sleep -Milliseconds 400
    } elseif ($null -ne $before) {
        # a launcher with no clip: the stock has to fall instead
        $stockBefore = ($me.weapons | Where-Object { $_.name -eq $cur } | Select-Object -First 1).stock
        if ($null -ne $stockBefore -and [int]$stockBefore -gt 0) {
            Rpc "input" @{ action = "press"; command = "+attack"; ms = 500 } 15 | Out-Null
            Start-Sleep -Seconds 1
            $me = Me
            $stockAfter = ($me.weapons | Where-Object { $_.name -eq $cur } | Select-Object -First 1).stock
            if ($null -ne $stockAfter -and [int]$stockAfter -lt [int]$stockBefore) { $fires = "yes (stock $stockBefore -> $([int]$stockAfter))" }
        }
    }
    return @{ ok = $true; weapon = $cur; fires = $fires; why = "" }
}

# --- run -----------------------------------------------------------------------------------------
$proc = Start-Until @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1") { param($p) Wait-MainMenu $p } "frontend"
$lobby = $false
for ($t = 0; $t -lt 4 -and -not $lobby; $t++) {
    Dismiss-Dialog
    Rpc "ui_click" @{ id = "mp_main_menu_play_online"; wait = $false } 20 | Out-Null
    $lobby = Wait-Menu "menu_xboxlive" 20
    if (-not $lobby) { Rpc "ui_click" @{ text = "PLAY ONLINE"; wait = $false } 20 | Out-Null; $lobby = Wait-Menu "menu_xboxlive" 20 }
}
if (-not $lobby) { throw "the lobby menu did not open" }
Start-Sleep -Seconds 3

$all = @(Get-CacRows)
if ($Set -eq "guns") { $all = @($all | Where-Object { $_.Kind -eq "gun" }) }
elseif ($Set -eq "equipment") { $all = @($all | Where-Object { $_.Kind -eq "equipment" }) }
if ($Guns.Count -gt 0) { $all = @($all | Where-Object { $Guns -contains $_.Ref }) }
if ($Only) { $all = @($all | Where-Object { $_.Ref -match $Only }) }
if ($Limit -gt 0 -and $all.Count -gt $Limit) { $all = $all[0..($Limit - 1)] }
"weapon-lane: $($all.Count) row(s) [$Set], $Batch slots per load, map $Map"

$prim = @($all | Where-Object { $_.Option -eq "Primary" })
$sec = @($all | Where-Object { $_.Option -eq "Secondary" })
$equip = @($all | Where-Object { $_.Kind -ne "gun" })
$loads = [Math]::Max([Math]::Ceiling($prim.Count / $Batch), [Math]::Max([Math]::Ceiling($sec.Count / $Batch), [Math]::Ceiling($equip.Count / $Batch)))
$first = $true
for ($l = 0; $l -lt $loads; $l++) {
    $slots = @()
    for ($i = 0; $i -lt $Batch; $i++) {
        $pIdx = $l * $Batch + $i
        $slots += [pscustomobject]@{
            Primary = if ($pIdx -lt $prim.Count) { $prim[$pIdx] } else { $null }
            Secondary = if ($pIdx -lt $sec.Count) { $sec[$pIdx] } else { $null }
            Equipment = @(if ($pIdx -lt $equip.Count) { $equip[$pIdx] })
        }
    }
    $write = Write-Classes $slots
    "load $($l+1)/${loads}: classes written ($write)"
    $first = $true
    Rpc "command" @{ command = "g_gametype $Gametype" } 20 | Out-Null
    Rpc "command" @{ command = "map $Map" } 20 | Out-Null
    $started = $false
    for ($k = 0; $k -lt 120; $k++) {
        Start-Sleep -Seconds 2
        $st = (Rpc "status" @{} 5).result
        if ($st -and $st.in_game -and $st.map -eq $Map -and -not $st.virtual_lobby) { $started = $true; break }
        if ($k -eq 30 -or $k -eq 60) { Rpc "command" @{ command = "map $Map" } 20 | Out-Null }  # a map right after a disconnect can be swallowed
    }
    if (-not $started) { throw "the match on $Map did not start" }
    Start-Sleep -Seconds 8   # the "MATCH BEGINS IN" countdown: before it ends the clip reads 0
    Rpc "bots" @{ action = "add"; count = 1; team = "auto" } 20 | Out-Null
    for ($i = 0; $i -lt $Batch; $i++) {
        $s = $slots[$i]
        $slotRows = @()
        if ($s.Primary) { $slotRows += $s.Primary }
        if ($s.Secondary) { $slotRows += $s.Secondary }
        foreach ($e in $s.Equipment) { if ($e) { $slotRows += $e } }
        if ($slotRows.Count -eq 0) { continue }
        $ok = $false
        for ($try = 0; $try -lt 3 -and -not $ok; $try++) {
            $ok = Spawn-Slot $i ($first -and $try -eq 0)
            if (-not $ok) { Start-Sleep -Seconds 2 }
        }
        $first = $false
        if (-not $ok) {
            $me = Me
            $cls = if ($me) { [string]$me.class } else { "none" }
            $alive = if ($me) { [string]$me.alive } else { "none" }
            foreach ($row in $slotRows) { Add-Row $row ("custom" + ($i + 1)) "" "no" "no" ("no spawn (class '" + $cls + "', alive " + $alive + ")") }
            continue
        }
        foreach ($row in $slotRows) {
            $me = Me
            if ($row.Kind -eq "equipment") {
                $names = @($me.weapons | ForEach-Object { $_.name })
                $plain = $row.Ref -replace '_mp$', ''
                $hit = @($names | Where-Object { $_ -eq $row.Ref -or $_ -eq $plain -or $_ -like ($plain + "_mp*") -or $_ -like ($plain + "_*") })
                $verdict = if ($hit.Count -gt 0) { "ok" } else { "absent (" + ($names -join ",") + ")" }
                $pic = Shot "$($row.Ref)-1p.png"
                Add-Row $row $me.class ($names -join ",") "n/a" "ok" $verdict
            } else {
                $r = Hold-And-Fire $row $me
                $pic = Shot "$($row.Ref)-1p.png"
                $verdict = "ok"
                if ($r.why) { $verdict = $r.why }
                elseif (-not ($r.fires -like "yes*") -and $r.fires -ne "n/a") { $verdict = "no fire" }
                Add-Row $row $me.class $r.weapon $r.fires "ok" $verdict
            }
            "slot $($i): $($row.Ref) -> $($row.Kind) $($script:rows[-1].verdict)"
        }
    }
    if ($l -lt $loads - 1) {
        # the class data is read when the client loads the frontend stats: back to the lobby (no
        # client restart), write the next five there, then map again. A write made inside a running
        # match does NOT reach the next map (08:23 run: load 2 spawned on load 1's classes).
        Rpc "command" @{ command = "disconnect" } 20 | Out-Null
        for ($i = 0; $i -lt 40; $i++) { if ((Menu) -eq "menu_xboxlive") { break }; Start-Sleep -Seconds 1 }
        Start-Sleep -Seconds 4
    }
}

Rpc "command" @{ command = "quit" } 10 | Out-Null
Start-Sleep -Seconds 4
if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
Write-Rows
$bad = @($script:rows | Where-Object { $_.verdict -ne "ok" })
"weapon-lane: $($script:rows.Count) row(s), $($bad.Count) not ok -> $Out"
exit $(if ($bad.Count -gt 0) { 1 } else { 0 })
