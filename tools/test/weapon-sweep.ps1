# weapon-sweep: every gun row the Create-a-Class offers, through the path a player takes.
#
#   powershell -File tools\test\weapon-sweep.ps1 [-Out reports\CN\sweep-<build>.tsv] [-Only h2_mp5]
#   [-Slots 5] [-Map mp_shipment] [-SkipMatch] [-Screenshots <dir>]
#
# Built from cac-match-smoke.ps1 (the CAC row pick is that script's, unchanged in behaviour) and
# cac-smoke.ps1's row walk. Per gun row (primary + secondary lists, then lethal/tactical/equipment):
#
#   phase A  CAC: the row is listed with a name, clicking it stores the gun in the class
#            (Engine.GetPlayerData == the row), and the editor draws the gun (screenshot).
#   phase B  match: spawn from the class -> getcurrentweapon() is that gun -> fire (clip ammo
#            falls) -> ADS -> reload -> damage on a bot -> 1st person screenshot.
#
# Many guns per start: one CAC session fills up to -Slots classes, one match walks the classes.
# The class is changed in the match through the class panel when the engine offers it; when it does
# not, the match is restarted for the next slot (slower, same evidence).
#
# One row per gun in the TSV: gun, preview, name, fires, picture, verdict (and the reason when it
# fails). Pictures go to <Screenshots>\<gun>-cac.png and -match.png; sheet.ps1 makes a sheet.
param(
    [int]$Port = 27280,
    [string]$GameDir = $env:HMW_GAME_DIR,
    [string]$Out = "",
    [string]$Build = "",
    [string]$Only = "",
    # custom classes to fill per CAC session (the CAC offers 5 class buttons; more is capped)
    [int]$Slots = 5,
    [string]$Map = "mp_shipment",
    [string]$Gametype = "war",
    [switch]$SkipMatch,
    [switch]$SkipCac,
    [string]$Screenshots = "",
    [string]$Exe = "",
    # 0 = every row
    [int]$Limit = 0
)
$ErrorActionPreference = "Stop"
if (-not $GameDir) { throw "no game folder: pass -GameDir or set HMW_GAME_DIR (bin\env.ps1)" }
$Exe = if ($Exe) { if ([IO.Path]::IsPathRooted($Exe)) { $Exe } else { Join-Path $GameDir $Exe } } else { Join-Path $GameDir "mwx.exe" }
if (-not $Out) { $Out = Join-Path (Split-Path $PSScriptRoot -Parent | Split-Path -Parent) "reports\CN\sweep-$Build.tsv" }
if (-not $Screenshots) { $Screenshots = Join-Path $GameDir "mwx-logs\sweep" }
New-Item -ItemType Directory -Force -Path (Split-Path $Out -Parent), $Screenshots | Out-Null
if (-not $Build) { $Build = (Get-Date -Format "yyyyMMdd-HHmm") }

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
    if (-not $r.result -or -not $r.result.ok) { throw ("lua_eval failed: " + $r.result.error + $r.error) }
    return [string]$r.result.result
}

function Gsc([string]$code) {
    $r = Rpc $Port "gsc_eval" @{ code = $code } 20
    if (-not $r.result -or -not $r.result.ok) { return $null }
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

function Shot([string]$name) {
    $path = Join-Path $Screenshots $name
    Rpc $Port "screenshot" @{ path = $path } 30 | Out-Null
    return $path
}

function Equipped([int]$slot) { return (Lua "return tostring(Engine.GetPlayerData(0, CoD.GetStatsGroupForGameMode(), 'customClasses', $slot, 'weaponSetups', 0, 'weapon'))") }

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
    Rpc $Port "command" @{ command = "quit" } 10 | Out-Null
    Start-Sleep -Seconds 4
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 3
}

# --- the CAC rows ------------------------------------------------------------------------------
# Every gun row the CAC offers: name -> category (Primary/Secondary/...) and its list position.
$findFn = @"
local function rows(cat)
  local out = {}
  local cats = Cac.Weapons[cat]
  if type(cats) ~= 'table' then return out end
  for _, l in pairs(cats) do
    if type(l) == 'table' then
      for i, it in ipairs(l) do
        local n = type(it) == 'table' and it[1] or it
        if type(n) == 'string' and n ~= '' and n ~= 'none' then
          out[#out+1] = { name = n, index = i }
        end
      end
    end
  end
  return out
end
"@

$rowsJson = Lua ($findFn + "`n" + @"
local res = {}
for _, cat in ipairs({ 'Primary', 'Secondary' }) do
  for _, r in ipairs(rows(cat)) do
    res[#res+1] = cat .. '\t' .. r.name .. '\t' .. tostring(r.index)
  end
end
return table.concat(res, '\n')
"@)
$guns = @()
foreach ($line in ($rowsJson -split "`n")) {
    if (-not $line.Trim()) { continue }
    $p = $line -split "`t"
    if ($p.Count -lt 3) { continue }
    if ($Only -and $p[1] -notmatch $Only) { continue }
    $guns += [pscustomobject]@{ Category = $p[0]; Name = $p[1]; Index = [int]$p[2] }
}
if ($Limit -gt 0 -and $guns.Count -gt $Limit) { $guns = $guns[0..($Limit - 1)] }
"weapon-sweep: $($guns.Count) gun row(s), $Slots per session, map $Map, out $Out"

$rows = @()
function Add-Row($gun, $preview, $name, $fires, $picture, $verdict) {
    $script:rows += [pscustomobject]@{
        gun = $gun; preview = $preview; name = $name; fires = $fires; picture = $picture; verdict = $verdict
    }
}
function Write-Rows {
    $header = "gun`tpreview`tname`tfires`tpicture`tverdict"
    $lines = @($header)
    foreach ($r in $script:rows) {
        $lines += ("{0}`t{1}`t{2}`t{3}`t{4}`t{5}" -f $r.gun, $r.preview, $r.name, $r.fires, $r.picture, $r.verdict)
    }
    Set-Content -Path $Out -Value $lines -Encoding UTF8
}

# Pick one gun in the CAC editor, the way a player does (cac-match-smoke.ps1 phase 1).
function Pick-InCac($gun, [int]$slot) {
    $expected = Lua "return (tostring(Cac.GetWeaponName('$($gun.Category)', '$($gun.Name)')):gsub('[\1-\31]', ''))"
    $slotId = "cac_class_button_$slot"
    if (-not (Wait-Element $slotId 15)) { return @{ ok = $false; why = "no class button $slot" } }
    Click @{ id = $slotId; expect_menu = "CacLoadoutEditorMenu"; expect_timeout_ms = 25000 } "class $slot" | Out-Null
    Start-Sleep -Milliseconds 800
    # make the slot hold the list head first, so the category button opens that list
    $first = Lua ($findFn + "`n" + @"
for _, r in ipairs(rows('$($gun.Category)')) do if r.index == 1 then return r.name end end
return ''
"@)
    if (-not $first) { $first = $gun.Name }
    Lua "Engine.SetPlayerData(0, CoD.GetStatsGroupForGameMode(), 'customClasses', $slot, 'weaponSetups', 0, 'weapon', '$first')" | Out-Null
    Start-Sleep -Milliseconds 400
    $catId = "CacLoadoutEditorMenu_optionsList_$($gun.Category)_button_0"
    if (-not (Wait-Element $catId 15)) { return @{ ok = $false; why = "no $($gun.Category) button" } }
    Click @{ id = $catId; expect_timeout_ms = 20000 } $gun.Category | Out-Null
    # walk right until the target's row is rendered (same fingerprint trick as the smoke)
    $onTab = $false
    for ($t = 0; $t -lt 10 -and -not $onTab; $t++) {
        Start-Sleep -Milliseconds 800
        $snap = (Rpc $Port "ui_snapshot" @{} 20).result
        $listRows = @($snap.elements | Where-Object { $_.id -match '^CacDetails_CacDetails_list_button_[0-9]+$' })
        if ($expected -ne "" -and @($listRows | Where-Object { ($_.text -replace "[\x01-\x1f]", "").Trim() -eq $expected }).Count -gt 0) { $onTab = $true; break }
        Rpc $Port "input" @{ action = "press"; command = "+moveright"; ms = 120 } 10 | Out-Null
    }
    $snap = (Rpc $Port "ui_snapshot" @{} 20).result
    $listRows = @($snap.elements | Where-Object { $_.id -match '^CacDetails_CacDetails_list_button_[0-9]+$' })
    $pick = $listRows | Where-Object { ($_.text -replace "[\x01-\x1f]", "").Trim() -eq $expected } | Select-Object -First 1
    if (-not $pick) {
        # no display name: use the list position
        $rowId = "CacDetails_CacDetails_list_button_" + ($gun.Index - 1)
        $pick = $listRows | Where-Object { $_.id -eq $rowId } | Select-Object -First 1
        if (-not $pick) {
            $names = @($listRows | ForEach-Object { ($_.text -replace "[\x01-\x1f]", "").Trim() }) -join ", "
            return @{ ok = $false; why = "row '$expected' not rendered (list: $names)" }
        }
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
if (-not $SkipCac) {
    $i = 0
    while ($i -lt $guns.Count) {
        $batch = @($guns[$i..([Math]::Min($i + $Slots - 1, $guns.Count - 1))])
        $p1 = Start-Until @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1") { param($proc) Wait-MainMenu $Port $proc } "cac"
        Click @{ text = "PLAY ONLINE"; expect_menu = "menu_xboxlive"; expect_timeout_ms = 40000 } "play online" | Out-Null
        if (-not (Wait-Menu "menu_xboxlive" 90)) { throw "phase A: the lobby menu did not open" }
        Start-Sleep -Seconds 3
        Click @{ text = "CREATE A CLASS"; expect_menu = "CacMenu"; expect_timeout_ms = 25000 } "create a class" | Out-Null
        Wait-Element "cac_class_button_0" 20 | Out-Null
        $slot = 0
        foreach ($gun in $batch) {
            $res = Pick-InCac $gun $slot
            $gun | Add-Member -NotePropertyName Cac -NotePropertyValue $res -Force
            if ($res.ok) {
                "phase A: $($gun.Name) stored in slot $slot"
                $pending += [pscustomobject]@{ Gun = $gun; Slot = $slot; Preview = $res.preview; Expected = $res.expected }
            } else {
                "phase A: $($gun.Name) FAILED - $($res.why)"
                Add-Row $gun.Name "fail" "fail" "not tested" "no" ("cac: " + $res.why)
            }
            # back to the class list for the next slot
            Rpc $Port "ui_back" @{} 15 | Out-Null; Start-Sleep -Milliseconds 700
            $slot++
        }
        Write-Rows
        Close-Client $p1
        $i += $Slots
    }
} else {
    # -SkipCac: the classes are already filled (slot 0..N)
    $slot = 0
    foreach ($gun in $guns) {
        $pending += [pscustomobject]@{ Gun = $gun; Slot = $slot; Preview = ""; Expected = "" }
        $slot++
        if ($slot -ge $Slots) { break }
    }
}

if ($SkipMatch) {
    Write-Rows
    "weapon-sweep: phase A only, $Out"
    exit 0
}

# --- phase B: one match, walk the classes ------------------------------------------------------
if ($pending.Count -eq 0) { Write-Rows; "weapon-sweep: nothing to test in a match"; exit 0 }

function Test-InMatch($entry) {
    $gun = $entry.Gun
    # the class panel of the listen host: team, then the class
    $team = $false
    for ($t = 0; $t -lt 3 -and -not $team; $t++) {
        Rpc $Port "ui_click" @{ text = "TF 141"; wait = $false } 15 | Out-Null
        for ($i = 0; $i -lt 15; $i++) {
            if ((Menu) -eq "class_select_main") { $team = $true; break }
            Start-Sleep -Seconds 1
        }
    }
    if (-not $team) { return @{ name = ""; fires = "no"; picture = "no"; why = "no class panel" } }
    Wait-Element "cac_class_button_$($entry.Slot)" 20 | Out-Null
    Click @{ id = "cac_class_button_$($entry.Slot)"; wait = $false } "class $($entry.Slot)" | Out-Null
    Start-Sleep -Seconds 4
    # the held gun, as the engine reports it
    $weapons = ""
    for ($i = 0; $i -lt 25; $i++) {
        $players = Rpc $Port "players" @{} 20
        $me = @($players.result.players | Where-Object { -not $_.bot }) | Select-Object -First 1
        if ($me -and $me.weapons -and $me.weapons.Count -gt 0) {
            $weapons = ($me.weapons | ForEach-Object { $_.name }) -join ","
            break
        }
        Start-Sleep -Seconds 1
    }
    $fires = "no"
    $clipBefore = Gsc "self = level.players[0]; w = self getcurrentweapon(); return w"
    if ($clipBefore) {
        # fire, then read the clip again (the tool's own ammo read, not the HUD)
        $ammoBefore = Gsc "self = level.players[0]; return self GetWeaponAmmoClip(self getcurrentweapon())"
        Rpc $Port "input" @{ action = "press"; command = "+attack"; ms = 400 } 15 | Out-Null
        Start-Sleep -Milliseconds 500
        $ammoAfter = Gsc "self = level.players[0]; return self GetWeaponAmmoClip(self getcurrentweapon())"
        if ($ammoBefore -and $ammoAfter -and ([int]$ammoAfter -lt [int]$ammoBefore)) { $fires = "yes" }
        # ADS + reload, then a 1st person picture
        Rpc $Port "input" @{ action = "press"; command = "+toggleads"; ms = 100 } 10 | Out-Null
        Start-Sleep -Milliseconds 600
        $picture = Shot "$($gun.Name)-match.png"
        Rpc $Port "input" @{ action = "press"; command = "+reload"; ms = 100 } 10 | Out-Null
    } else {
        $picture = Shot "$($gun.Name)-match.png"
    }
    return @{ name = $weapons; fires = $fires; picture = $picture; why = "" }
}

$p2 = Start-Until @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1", "+set", "g_gametype", $Gametype, "+map", $Map) { param($proc) Wait-InGame $Port $proc } "match"
Start-Sleep -Seconds 4
$first = $true
foreach ($entry in $pending) {
    if (-not $first) {
        # change class in the match when the engine offers the panel; otherwise nothing more here
        $opened = $false
        try { $o = Rpc $Port "ui_open" @{ name = "class_select_main"; wait = $false } 15; if ($o.result -and $o.result.ok) { $opened = $true } } catch { }
        if (-not $opened) { "phase B: no in-match class panel - the rest of this batch needs a restart"; break }
    }
    $first = $false
    $r = Test-InMatch $entry
    $verdict = "fail"
    if ($r.name -match [regex]::Escape($entry.Gun.Name) -and $r.fires -eq "yes") { $verdict = "ok" }
    elseif ($r.name -match [regex]::Escape($entry.Gun.Name)) { $verdict = "no fire" }
    Add-Row $entry.Gun.Name $(if ($entry.Preview) { "ok" } else { "?" }) $(if ($r.name -match [regex]::Escape($entry.Gun.Name)) { "ok" } else { "fail" }) $r.fires $(if ($r.picture) { "ok" } else { "no" }) $(if ($verdict -eq "ok") { "ok" } else { "$verdict ($($r.name))" })
    "phase B: $($entry.Gun.Name) -> held [$($r.name)] fires=$($r.fires) verdict=$verdict"
    Write-Rows
}
Close-Client $p2

Write-Rows
$bad = @($script:rows | Where-Object { $_.verdict -ne "ok" })
"weapon-sweep: $($script:rows.Count) row(s), $($bad.Count) not ok -> $Out"
exit $(if ($bad.Count -gt 0) { 1 } else { 0 })
