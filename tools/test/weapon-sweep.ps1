# weapon-sweep v2 - every row the Create-a-Class offers, through the path a player takes.
#
#   powershell -File tools\test\weapon-sweep.ps1 [-Set guns|equipment|all] [-Only h2_] [-Guns a,b]
#     [-Out reports\CN\sweep-<build>.tsv] [-Slots 5] [-Map mp_shipment] [-SkipMatch] [-SkipCac] [-Limit n]
#
# Rows come from the CAC's own tables (named lists, the ones the editor shows):
#   Primary  weapon_assault/smg/sniper/shotgun/heavy      -> weaponSetups[0].weapon
#   Secondary weapon_pistol/..._machine_pistol/..._shotgun/weapon_projectile -> weaponSetups[1].weapon
#   Lethal   equipment_lethal                            -> equipment[0]
#   Tactical equipment_tactical                          -> equipment[1]
#   Deathstreak Melee.weapon_melee (the four specialty_*) -> meleeWeapon
#
# phase A (frontend, one session per batch of $Slots rows):
#   class button -> option button (PRIMARY/SECONDARY/EQUIPMENT/TACTICAL/DEATH STREAK) -> the tab of
#   the row's list (found by name fingerprint, +moveright) -> the row (by its index in the list, with
#   the rendered-name offset) -> the value read back from the class -> CAC preview picture.
# phase B (one match session per batch, class slot -> respawn):
#   class panel (ui_open class_select_main) -> class slot -> _suicide() -> respawn applies the class ->
#   held weapon (getcurrentweapon) / equipment (players list) -> fire (clip falls) -> 1st person picture.
#   A class only takes effect on a spawn, so each row is one death+respawn, not a map reload.
#
# One TSV row per CAC row: row, option, list, index, shown, cac, match, fires, picture, verdict.
param(
    [int]$Port = 27280,
    [string]$GameDir = $env:HMW_GAME_DIR,
    [string]$Out = "",
    [string]$Build = "",
    [string]$Only = "",
    [string[]]$Guns = @(),
    [string]$Set = "all",
    [int]$Slots = 5,
    [string]$Map = "mp_shipment",
    [string]$Gametype = "war",
    [switch]$SkipMatch,
    [switch]$SkipCac,
    [switch]$OneSession,
    [string]$Screenshots = "",
    [string]$Exe = "",
    [int]$Skip = 0,
    [int]$Limit = 0,
)
$ErrorActionPreference = "Stop"
if (-not $GameDir) { throw "no game folder: pass -GameDir or set HMW_GAME_DIR (bin\env.ps1)" }
# powershell -File hands a comma list over as one string: split it
$Guns = @($Guns | ForEach-Object { $_ -split ',' } | Where-Object { $_ })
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
function Norm([string]$text) {
    if ($null -eq $text) { return "" }
    return (($text -replace "[\x01-\x1f]", "").Trim()).ToLower()
}
function Dismiss-Dialog {
    # the "no gamepad attached" prompt blocks every click until answered (yes = mouse and keyboard)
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
function Close-Client($proc) {
    Rpc "command" @{ command = "quit" } 10 | Out-Null
    Start-Sleep -Seconds 4
    if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 3
}

$rows = @()
function Add-Row($row, $cac, $match, $fires, $picture, $verdict) {
    $script:rows += [pscustomobject]@{ row = $row; cac = $cac; match = $match; fires = $fires; picture = $picture; verdict = $verdict }
    Write-Rows
}
function Write-Rows {
    $lines = @("row`toption`tlist`tindex`tshown`tcac`tmatch`tfires`tpicture`tverdict")
    foreach ($r in $script:rows) {
        $lines += ("{0}`t{1}`t{2}`t{3}`t{4}`t{5}`t{6}`t{7}`t{8}`t{9}" -f $r.row.Ref, $r.row.Option, $r.row.List, $r.row.Index, $r.row.Shown, $r.cac, $r.match, $r.fires, $r.picture, $r.verdict)
    }
    Set-Content -Path $Out -Value $lines -Encoding UTF8
}

# --- the CAC rows, from the CAC's own tables ----------------------------------------------------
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

# the display names of one list, for the tab fingerprint and the row offset
function Get-ListNames($row) {
    $text = Lua ("local l = Cac.Weapons['$($row.Option)']['$($row.List)'] if type(l) ~= 'table' then return '' end local t = {} for i, it in ipairs(l) do local n = type(it) == 'table' and it[1] or it t[#t+1] = (tostring(Cac.GetWeaponName('$($row.Option)', n)):gsub('[\1-\31]', '')) end return table.concat(t, '|')")
    return @($text -split '\|')
}

$optionIds = @{
    Primary = "CacLoadoutEditorMenu_optionsList_Primary_button_0"
    Secondary = "CacLoadoutEditorMenu_optionsList_Secondary_button_0"
    Lethal = "CacLoadoutEditorMenu_CacLoadoutEditorMenu_list_button_0"
    Tactical = "CacLoadoutEditorMenu_CacLoadoutEditorMenu_list_button_1"
    Melee = "CacLoadoutEditorMenu_CacLoadoutEditorMenu_list_button_5"
}

# Pick one row in the CAC editor, the way a player does. Returns @{ ok; why; preview }.
function Pick-InCac($row, [int]$slot) {
    # the menu can be one step off after a previous pick (the ui_back is asynchronous): walk back
    # to the class list and reopen it instead of failing the row
    for ($b = 0; $b -lt 4 -and (Menu) -ne "CacMenu"; $b++) { Rpc "ui_back" @{} 15 | Out-Null; Start-Sleep -Milliseconds 900 }
    if ((Menu) -ne "CacMenu") {
        if ((Menu) -eq "mp_main_menu") { Rpc "ui_click" @{ id = "mp_main_menu_play_online"; wait = $false } 20 | Out-Null; Wait-Menu "menu_xboxlive" 30 | Out-Null }
        if ((Menu) -eq "menu_xboxlive") { Open-Cac | Out-Null }
    }
    $slotId = "cac_class_button_$slot"
    if (-not (Wait-Element $slotId 15)) { return @{ ok = $false; why = "no class button $slot (menu $(Menu))" } }
    Click @{ id = $slotId; expect_menu = "CacLoadoutEditorMenu"; expect_timeout_ms = 25000 } "class $slot" | Out-Null
    Start-Sleep -Milliseconds 700
    $optId = $optionIds[$row.Option]
    if (-not (Wait-Element $optId 15)) { return @{ ok = $false; why = "no $($row.Option) button" } }
    Click @{ id = $optId; expect_menu = "CacDetails"; expect_timeout_ms = 20000 } $row.Option | Out-Null
    Start-Sleep -Milliseconds 900

    $names = @(Get-ListNames $row | ForEach-Object { Norm $_ })
    # find the tab: the rendered rows must be names of this list
    $onTab = $false
    for ($t = 0; $t -lt 10 -and -not $onTab; $t++) {
        $snap = (Rpc "ui_snapshot" @{} 20).result
        $rendered = @($snap.elements | Where-Object { $_.id -match '^CacDetails_CacDetails_list_button_[0-9]+$' })
        $texts = @($rendered | ForEach-Object { Norm $_.text })
        $same = 0
        foreach ($x in ($texts | Select-Object -First 4)) { if ($x -ne "" -and $names -contains $x) { $same++ } }
        if ($same -ge [Math]::Min(2, [Math]::Max(1, $names.Count))) { $onTab = $true; break }
        Rpc "input" @{ action = "press"; command = "+moveright"; ms = 120 } 10 | Out-Null
        Start-Sleep -Milliseconds 800
    }
    if (-not $onTab) { return @{ ok = $false; why = "tab not found (want '$($row.List)')" } }

    $snap = (Rpc "ui_snapshot" @{} 20).result
    $rendered = @($snap.elements | Where-Object { $_.id -match '^CacDetails_CacDetails_list_button_[0-9]+$' })
    if ($rendered.Count -eq 0) { return @{ ok = $false; why = "list empty" } }
    # the rendered row 0 is the list's first name; the offset covers a scrolled list
    $offset = 0
    $firstRow = $rendered | Where-Object { $_.id -eq "CacDetails_CacDetails_list_button_0" } | Select-Object -First 1
    $firstText = if ($firstRow) { Norm $firstRow.text } else { "" }
    $firstIdx = [array]::IndexOf($names, $firstText)
    if ($firstIdx -gt 0) { $offset = $firstIdx }
    $wantId = "CacDetails_CacDetails_list_button_" + ($offset + $row.Index - 1)
    $pick = $rendered | Where-Object { $_.id -eq $wantId } | Select-Object -First 1
    if (-not $pick -and $row.Shown -ne "") {
        $pick = $rendered | Where-Object { (Norm $_.text) -eq (Norm $row.Shown) } | Select-Object -First 1
    }
    if (-not $pick) {
        $vis = @($rendered | ForEach-Object { ($_.text -replace "[\x01-\x1f]", "").Trim() }) -join ","
        return @{ ok = $false; why = "row $($row.Index) not rendered (visible: $vis)" }
    }
    Click @{ id = $pick.id; expect_timeout_ms = 20000 } $row.Ref | Out-Null
    Start-Sleep -Milliseconds 900
    $fa = ($row.Field -split ',' | ForEach-Object { if ($_ -match '^-?\d+$') { $_ } else { "'$_'" } }) -join ','
    $read = Rpc "lua_eval" @{ code = "local v = Engine.GetPlayerData(0, CoD.StatsGroup.Ranked, 'customClasses', $slot, $fa) return tostring(v)" } 25
    if (-not ($read.result -and $read.result.ok)) {
        return @{ ok = $false; why = ("read failed: " + $read.result.error) }
    }
    $stored = [string]$read.result.result
    $preview = Shot "$($row.Ref)-cac.png"
    if ($stored -ne $row.Ref) { return @{ ok = $false; why = "stored '$stored'"; preview = $preview } }
    return @{ ok = $true; preview = $preview }
}

# --- pick the rows to test ----------------------------------------------------------------------
$all = @()
$batchQueue = @()
$p0 = $null
if (-not $SkipCac) {
    $p0 = Start-Until @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1") { param($proc) Wait-MainMenu $proc } "cac"
    if (-not (Open-Lobby)) { throw "the lobby menu did not open" }
    Start-Sleep -Seconds 3
    if (-not (Open-Cac)) { throw "the class menu did not open" }
    Wait-Element "cac_class_button_0" 20 | Out-Null
    $all = @(Get-CacRows)
    if ($Set -eq "guns") { $all = @($all | Where-Object { $_.Kind -eq "gun" }) }
    elseif ($Set -eq "equipment") { $all = @($all | Where-Object { $_.Kind -ne "gun" }) }
    if ($Guns.Count -gt 0) { $all = @($all | Where-Object { $Guns -contains $_.Ref }) }
    if ($Only) { $all = @($all | Where-Object { $_.Ref -match $Only }) }
    if ($Limit -gt 0 -and $all.Count -gt $Limit) { $all = $all[0..($Limit - 1)] }
    if ($Skip -gt 0) { $all = @($all | Select-Object -Skip $Skip) }
    "weapon-sweep: $($all.Count) row(s) [$Set], $Slots per session, map $Map"
    Close-Client $p0
} else {
    $cacOk = Lua "if type(Cac) == 'table' and type(Cac.Weapons) == 'table' then return 'yes' end return 'no'"
    if ($cacOk -ne "yes") { throw "-SkipCac needs a running client with the class menu loaded (Cac is nil)" }
    $all = @(Get-CacRows)   # -SkipCac: rows for the TSV only, classes are assumed filled
    if ($Set -eq "guns") { $all = @($all | Where-Object { $_.Kind -eq "gun" }) }
    if ($Set -eq "equipment") { $all = @($all | Where-Object { $_.Kind -ne "gun" }) }
    if ($Guns.Count -gt 0) { $all = @($all | Where-Object { $Guns -contains $_.Ref }) }
    if ($Only) { $all = @($all | Where-Object { $_.Ref -match $Only }) }
    if ($Limit -gt 0 -and $all.Count -gt $Limit) { $all = $all[0..($Limit - 1)] }
    if ($Skip -gt 0) { $all = @($all | Select-Object -Skip $Skip) }
}

$pending = @()
$i = 0
while ($i -lt $all.Count) {
    $batch = @($all[$i..([Math]::Min($i + $Slots - 1, $all.Count - 1))])
    $i += $Slots
    if (-not $SkipCac) {
        if ($OneSession -and $script:keepClient -and -not $script:keepClient.HasExited) {
            # one frontend session for all batches: back to the class list and go on. After the
            # last pick the ui_back already left CacDetails, so only step back when we are not
            # there (an extra back walks out of the class menu - that stopped the 08:50 run).
            for ($b = 0; $b -lt 4 -and (Menu) -ne "CacMenu"; $b++) { Rpc "ui_back" @{} 15 | Out-Null; Start-Sleep -Milliseconds 900 }
            if ((Menu) -ne "CacMenu") {
                $m = Menu
                if ($m -eq "mp_main_menu") { Rpc "ui_click" @{ id = "mp_main_menu_play_online"; wait = $false } 20 | Out-Null; Wait-Menu "menu_xboxlive" 30 | Out-Null }
                if ((Menu) -eq "menu_xboxlive" -and -not (Open-Cac)) { throw "the class menu did not open" }
            }
            if ((Menu) -ne "CacMenu") { throw "not in the class menu (menu $(Menu))" }
            Wait-Element "cac_class_button_0" 20 | Out-Null
        } else {
            $p1 = Start-Until @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1") { param($proc) Wait-MainMenu $proc } "cac"
            $script:keepClient = $p1
            if (-not (Open-Lobby)) { throw "the lobby menu did not open" }
            Start-Sleep -Seconds 3
            if (-not (Open-Cac)) { throw "the class menu did not open" }
            Wait-Element "cac_class_button_0" 20 | Out-Null
        }
        $slot = 0
        foreach ($row in $batch) {
            $res = Pick-InCac $row $slot
            if ($res.ok) {
                "phase A: $($row.Ref) [$($row.Option)/$($row.List) #$($row.Index)] stored in slot $slot"
                $pending += [pscustomobject]@{ Row = $row; Slot = $slot; Preview = $res.preview }
                if ($SkipMatch) { Add-Row $row "ok" "not tested" "n/a" $(if ($res.preview) { "ok" } else { "no" }) "cac ok, match skipped" }
            } else {
                "phase A: $($row.Ref) FAILED - $($res.why)"
                Add-Row $row "fail" "not tested" "no" "no" ("cac: " + $res.why)
            }
            Rpc "ui_back" @{} 15 | Out-Null
            Start-Sleep -Milliseconds 700
            $slot++
        }
        if (-not $OneSession) { Close-Client $p1 }
    } else {
        $slot = 0
        foreach ($row in $batch) { $pending += [pscustomobject]@{ Row = $row; Slot = $slot; Preview = "" }; $slot++ }
    }
}

if ($SkipMatch) {
    foreach ($entry in $pending) {
        Add-Row $entry.Row $(if ($entry.Preview) { "ok" } else { "?" }) "not tested" "n/a" $(if ($entry.Preview) { "ok" } else { "no" }) "cac ok, match skipped"
    }
    Write-Rows; "weapon-sweep: phase A only, $Out"; exit 0
}
if ($pending.Count -eq 0) { Write-Rows; "weapon-sweep: nothing to test in a match"; exit 0 }

# --- phase B: one match session, a map reload per class ------------------------------------------
function Read-Weapons {
    $players = Rpc "players" @{} 20
    $me = @($players.result.players | Where-Object { -not $_.bot }) | Select-Object -First 1
    if ($me -and $me.weapons) { return @($me.weapons | ForEach-Object { $_.name }) }
    return @()
}
function Get-Me {
    $st = (Rpc "status" @{} 15).result
    return @($st.players | Where-Object { -not $_.bot }) | Select-Object -First 1
}

# spawn the player on the class in $slot (team menu first, then the class panel; a map reload per row)
function Spawn-OnClass([int]$slot, [bool]$first) {
    $log = "F:\hmw-workspace\logs\sweep-spawn.log"
    Add-Content $log ("--- slot $slot first=$first " + (Get-Date -Format HH:mm:ss))
    if (-not $first) {
        Rpc "command" @{ command = "map $Map" } 20 | Out-Null
        Start-Sleep -Seconds 6
    }
    $deadline = (Get-Date).AddSeconds(150)
    $clicked = $false
    $n = 0
    while ((Get-Date) -lt $deadline) {
        $sn = (Rpc "ui_snapshot" @{} 20).result
        $me = Get-Me
        Add-Content $log ("  t=$n menu=$($sn.menu) team=$($me.team) weapons=$(@($me.weapons).Count) clicked=$clicked")
        $n++
        if ($sn.menu -eq "team_select_main") {
            Rpc "ui_click" @{ id = "team_select_main_button_1"; wait = $false } 20 | Out-Null
            Start-Sleep -Seconds 2
            continue
        }
        if ($sn.menu -eq "class_select_main") {
            if (Wait-Element "cac_class_button_$slot" 10) {
                Rpc "ui_click" @{ id = "cac_class_button_$slot"; wait = $false } 20 | Out-Null
                $clicked = $true
                Start-Sleep -Seconds 3
                continue
            }
        }
        if ($me -and $me.weapons -and $me.weapons.Count -gt 0) { return $me }
        Start-Sleep -Seconds 1
    }
    return $null
}

function Test-InMatch($entry, [bool]$first) {
    $row = $entry.Row
    $me = Spawn-OnClass $entry.Slot $first
    if (-not $me) { return @{ name = ""; fires = "no"; picture = ""; why = "not spawned" } }
    $weapons = @(Read-Weapons)
    $ref = $row.Ref
    $plain = $ref -replace '_mp$', ''
    $entryName = $null
    if ($row.Kind -eq "gun") {
        $entryName = $weapons | Where-Object { $_ -eq $ref -or $_ -like ($ref + "_*") } | Select-Object -First 1
    } else {
        $entryName = $weapons | Where-Object { $_ -eq $ref -or $_ -eq $plain -or $_ -like ($plain + "_mp*") -or $_ -like ($plain + "_*") } | Select-Object -First 1
    }
    if (-not $entryName) { return @{ name = ($weapons -join ","); fires = "no"; picture = (Shot "$($row.Ref)-match.png"); why = "not in the loadout" } }
    $fires = "n/a"
    if ($row.Kind -eq "gun") {
        # hold it: the primary is in the hand at spawn, a secondary/launcher needs the switch
        $cur = Gsc 'p = level.players[0]; mwx_result(p getcurrentweapon());'
        if ($cur -ne $entryName) {
            Gsc ("p = level.players[0]; p switchToWeapon(`"$entryName`"); mwx_result(`"ok`");") | Out-Null
            Start-Sleep -Milliseconds 900
            $cur = Gsc 'p = level.players[0]; mwx_result(p getcurrentweapon());'
        }
        if ($cur -ne $entryName) { return @{ name = ($weapons -join ","); fires = "no"; picture = (Shot "$($row.Ref)-match.png"); why = "held '$cur', not '$entryName'" } }
        $clip = Gsc 'p = level.players[0]; mwx_result(p GetWeaponAmmoClip(p getcurrentweapon()));'
        if ($clip -ne "" -and [int]$clip -gt 0) {
            $before = [int]$clip
            Rpc "input" @{ action = "press"; command = "+attack"; ms = 400 } 15 | Out-Null
            Start-Sleep -Milliseconds 800
            $after = Gsc 'p = level.players[0]; mwx_result(p GetWeaponAmmoClip(p getcurrentweapon()));'
            $fires = if ($after -ne "" -and [int]$after -lt $before) { "yes" } else { "no" }
            Rpc "input" @{ action = "press"; command = "+toggleads"; ms = 100 } 10 | Out-Null
            Start-Sleep -Milliseconds 500
        } else { $fires = "n/a" }
    }
    $picture = Shot "$($row.Ref)-match.png"
    Rpc "input" @{ action = "press"; command = "+reload"; ms = 100 } 10 | Out-Null
    return @{ name = $entryName; fires = $fires; picture = $picture; why = "" }
}

$p2 = Start-Until @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1") { param($proc) Wait-MainMenu $proc } "match"
Rpc "command" @{ command = "g_gametype $Gametype" } 20 | Out-Null
Rpc "command" @{ command = "map $Map" } 20 | Out-Null
if (-not (Wait-InGame $p2 180)) { throw "the match on $Map did not start" }
Start-Sleep -Seconds 3
Rpc "bots" @{ action = "add"; count = 4; team = "auto" } 20 | Out-Null
Start-Sleep -Seconds 2

$first = $true
foreach ($entry in $pending) {
    $row = $entry.Row
    $r = Test-InMatch $entry $first
    $first = $false
    $verdict = "ok"
    if ($r.why) { $verdict = $r.why }
    elseif ($row.Kind -eq "gun" -and $r.fires -ne "yes") { $verdict = "no fire" }
    Add-Row $row $(if ($entry.Preview) { "ok" } else { "?" }) $r.name $r.fires $(if ($r.picture) { "ok" } else { "no" }) $verdict
    "phase B: $($row.Ref) -> [$($r.name)] fires=$($r.fires) verdict=$verdict"
}

Close-Client $p2
Write-Rows
$bad = @($script:rows | Where-Object { $_.verdict -ne "ok" })
"weapon-sweep: $($script:rows.Count) row(s), $($bad.Count) not ok -> $Out"
exit $(if ($bad.Count -gt 0) { 1 } else { 0 })
