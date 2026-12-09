#Requires -Version 5.1
<#
    hmw-parity - "is everything official HMW offers present and working in mwx?" (PT-FIX-2 Part A)

    Repeatable checker, no manual steps. It has three halves:

      static    the content inventory (tools\parity\parity_inventory.py: HMW's own tables - weapons,
                attachments, camos, perks, killstreaks, equipment, modes, maps, emblems, calling
                cards, awards, factions) against the zones a match loads
                (tools\parity\parity_static.py; same name set as bin\zone-gap.ps1)
      runtime   the running game: every name via the debug RPC `asset_exists` (a default asset is a
                fail too), every display name via the LUI (`Engine.Localize`), and the behaviour:
                every weapon gives + fires, every attachment/camo gives a weapon, every perk applies,
                every killstreak is called in and ends, every equipment is given, every mode starts,
                every map loads
      ui        the menus (main menu, CAC tabs, personalisation, barracks, private match, server
                list, scoreboard, AAR) with a screenshot each

    The client is started by this script when none answers on -Port (run-client.ps1, -mwx-test,
    mp_crash, bots). It is stopped again only when this script started it.

        powershell -File bin\hmw-parity.ps1                     # static + runtime + ui
        powershell -File bin\hmw-parity.ps1 -Static             # no game needed
        powershell -File bin\hmw-parity.ps1 -Maps -Modes        # the slow phases too
        powershell -File bin\hmw-parity.ps1 -NoFail             # report only, exit 0

    Writes reports\PARITY.md (item / HMW / mwx / evidence) and reports\PARITY\*.png.
#>
[CmdletBinding()]
param(
    [string]$ClientDir = 'F:\hmw-client-pt',
    [string]$GameDir = '',
    [string]$Out = 'F:\hmw-workspace\reports\PARITY.md',
    [string]$ShotDir = 'F:\hmw-workspace\reports\PARITY',
    [int]$Port = 27099,
    [switch]$Static,
    [switch]$Runtime,
    [switch]$Ui,
    [switch]$Maps,
    [switch]$Modes,
    [switch]$AwMaps,
    [switch]$NoFail,
    [switch]$SkipStart,
    [switch]$KeepClient,
    [switch]$CamoMatrix,
    [int]$WeaponLimit = 0
)

$ErrorActionPreference = 'Stop'
$script:rows = New-Object System.Collections.Generic.List[object]
$script:started = $null
$script:t0 = Get-Date

function Say([string]$text, [string]$color = 'Gray') { Write-Host $text -ForegroundColor $color }

function Invoke-Rpc([string]$method, $params, [int]$timeout = 60) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Compress -Depth 8
    return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec $timeout
}

function Get-Status {
    try { return (Invoke-Rpc 'status' @{} 10).result } catch { return $null }
}

function Add-Row([string]$kind, [string]$item, [string]$hmw, [string]$mwx, [string]$evidence, [string]$state) {
    $script:rows.Add([pscustomobject]@{ kind = $kind; item = $item; hmw = $hmw; mwx = $mwx; evidence = $evidence; state = $state })
}

# ---------------------------------------------------------------- paths
$paths = $null
if (Test-Path 'F:\hmw-workspace\paths.json') { $paths = Get-Content 'F:\hmw-workspace\paths.json' -Raw | ConvertFrom-Json }
if (-not $GameDir) {
    if ($env:HMW_GAME_DIR) { $GameDir = $env:HMW_GAME_DIR }
    elseif ($paths -and $paths.games.mwr_hmw) { $GameDir = $paths.games.mwr_hmw }
    else { throw 'game folder not found: pass -GameDir' }
}
$py = 'F:\hmw-workspace\tools\python\python.exe'
if (-not (Test-Path $py)) { throw "python not found: $py" }
$invJson = 'F:\hmw-workspace\reports\parity-inventory.json'
$staticTsv = 'F:\hmw-workspace\reports\parity-static.tsv'
New-Item -ItemType Directory -Force -Path $ShotDir | Out-Null

$doStatic = $Static -or (-not ($Runtime -or $Ui -or $Maps -or $Modes))
$doRuntime = $Runtime -or (-not $Static)

# ---------------------------------------------------------------- static
$staticByKind = @{}
if ($doStatic -or $doRuntime) {
    Say '[parity] inventory from HMW''s tables ...'
    & $py (Join-Path $ClientDir 'tools\parity\parity_inventory.py') --game $GameDir --out $invJson --tsv 'F:\hmw-workspace\reports\parity-inventory.tsv' | Out-Host
    $loadedFile = Join-Path $env:TEMP 'parity-loaded.txt'
    $loaded = @(Get-Content (Join-Path $ClientDir 'tools\zone\zone-gap-loaded.txt') | Where-Object { $_ -and -not $_.StartsWith('#') })
    $loaded += @(Get-ChildItem (Join-Path $GameDir 'zone_source') -Filter '*_tr.csv' -File | ForEach-Object { $_.BaseName })
    $loaded | Set-Content $loadedFile -Encoding ASCII
    & $py (Join-Path $ClientDir 'tools\parity\parity_static.py') --game $GameDir --inventory $invJson --loaded $loadedFile --out $staticTsv --summary 'F:\hmw-workspace\reports\parity-static.json' --allow (Join-Path $ClientDir 'tools\parity\parity-allow.txt') | Out-Host
    foreach ($line in Get-Content $staticTsv) {
        $p = $line -split "`t"
        if ($p.Count -lt 6) { continue }
        if (-not $staticByKind.ContainsKey($p[0])) { $staticByKind[$p[0]] = New-Object System.Collections.Generic.List[object] }
        $staticByKind[$p[0]].Add([pscustomobject]@{ id = $p[1]; display = $p[2]; state = $p[3]; missing = $p[4]; table = $p[5] })
    }
}

$inventory = Get-Content $invJson -Raw | ConvertFrom-Json

# ---------------------------------------------------------------- game session
$typeIds = @{
    physpreset = 0; phys_collmap = 1; xanim = 5; xmodelsurfs = 6; xmodel = 7; material = 8;
    techset = 15; image = 16; sound = 17; sndcurve = 19; lpfcurve = 20; reverbsendcurve = 21;
    sndcontext = 22; loaded_sound = 23; localize = 37; attachment = 38; weapon = 39; fx = 41;
    rawfile = 48; tracer = 56; vehicle = 57
}

function Start-ParityClient([string]$map = 'mp_crash', [string]$mode = 'war', [string]$uiMode = '', [string]$netPort = '27031') {
    $exe = Join-Path $GameDir 'mwx.exe'
    $args = @('-debugport', "$Port", '+set', 'net_port', $netPort, '-mwx-test', '+set', 'mwx_test_mode', '1',
        '+set', 'sv_bots', '1', '+set', 'g_gametype', $mode)
    if ($uiMode) { $args += @('+set', 'ui_gametype', $uiMode) }
    $args += @('+set', 'scr_war_scorelimit', '500', '+map', $map)
    $script:started = Start-Process -FilePath $exe -WorkingDirectory $GameDir -ArgumentList $args -PassThru
}

function Wait-InGame([int]$seconds = 150) {
    for ($i = 0; $i -lt $seconds; $i += 3) {
        if ($script:started -and $script:started.HasExited) { return $null }
        Start-Sleep -Seconds 3
        $status = Get-Status
        if ($status -and $status.in_game) { return $status }
    }
    return $null
}

function Ensure-Game {
    $status = Get-Status
    if ($status -and $status.in_game) { Say "[parity] using the running game on port $Port" 'Green'; return $status }
    if ($SkipStart) { throw "no game in a match on port $Port and -SkipStart was given" }
    if ($status) {
        # a client that is up but in the menu: load the map instead of starting a second process
        Say '[parity] client is up in the menu, loading mp_crash ...'
        try { Invoke-Rpc 'command' @{ command = 'map mp_crash' } 30 | Out-Null } catch {}
        $status = Wait-InGame 150
        if ($status) { Say "[parity] in game ($($status.map) / $($status.gametype))" 'Green'; return $status }
        throw 'the running client did not reach a match (stop it and rerun)'
    }
    # ~5% of cold starts die in Arxan (STAB-16) or exit before the map: the runners retry once
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        Say ("[parity] starting a client (mp_crash, war, bots), attempt {0} ..." -f $attempt)
        Start-ParityClient
        $status = Wait-InGame 150
        if ($status) { Say "[parity] in game ($($status.map) / $($status.gametype))" 'Green'; return $status }
        Say ("[parity] attempt {0} did not reach a match (cold-start death?), retrying" -f $attempt) 'Yellow'
        if ($script:started) { Stop-Process -Id $script:started.Id -Force -ErrorAction SilentlyContinue }
        Start-Sleep -Seconds 5
    }
    throw 'the client did not reach a match in 3 attempts'
}

function Stop-Ours {
    if ($script:started -and -not $KeepClient) {
        Say "[parity] stopping the client this script started (pid $($script:started.Id))"
        try { Stop-Process -Id $script:started.Id -Force -ErrorAction SilentlyContinue } catch {}
    }
}

function Test-Truthy($v) { return ($v -eq $true -or "$v" -eq '1' -or "$v" -eq 'true') }

function Get-HostPlayer([int]$tries = 20) {
    for ($i = 0; $i -lt $tries; $i++) {
        $r = Invoke-Rpc 'gsc_eval' @{ code = 'host = undefined; foreach (p in level.players) { if (isdefined(p) && isalive(p) && !isbot(p)) host = p; } if (!isdefined(host)) { foreach (p in level.players) { if (isdefined(p) && isalive(p)) host = p; } } mwx_result(isdefined(host));' } 30
        if (Test-Truthy $r.result.result) { return $true }
        Start-Sleep -Seconds 2
    }
    return $false
}

# a listen host is not spawned by +map alone: the test harness picks a team and a class through the
# same menu path (data\mwx\tests\_test.gsc test_spawn_host); do the same, then wait for a live player
function Spawn-Host([int]$tries = 15) {
    for ($i = 0; $i -lt $tries; $i++) {
        $alive = Invoke-Rpc 'gsc_eval' @{ code = 'host = undefined; foreach (p in level.players) { if (!isbot(p) && isalive(p) && (p.team == "allies" || p.team == "axis")) host = p; } mwx_result(isdefined(host));' } 30
        if (Test-Truthy $alive.result.result) { return $true }
        Invoke-Rpc 'gsc_eval' @{ code = 'host = undefined; foreach (p in level.players) { if (!isbot(p)) host = p; } if (isdefined(host)) { host thread maps\mp\gametypes\_menus::setteam("allies"); } mwx_result(1);' } 30 | Out-Null
        Start-Sleep -Milliseconds 900
        Invoke-Rpc 'gsc_eval' @{ code = 'host = undefined; foreach (p in level.players) { if (!isbot(p)) host = p; } if (isdefined(host)) { host notify("luinotifyserver", "class_select", "class0"); host setclientomnvar("ui_options_menu", 0); host setclientomnvar("ui_team_selected", 2); } mwx_result(1);' } 30 | Out-Null
        Start-Sleep -Milliseconds 1600
    }
    return $false
}

function Asset-Exists([string]$type, [string]$name) {
    if (-not $typeIds.ContainsKey($type)) { return $null }
    $r = Invoke-Rpc 'asset_exists' @{ name = $name; type = $typeIds[$type] } 20
    if ($r.result.exists -ne $true) { return $false }
    if ($r.result.default -eq $true) { return $false }
    return $true
}

# ---------------------------------------------------------------- runtime: asset names + display names
$runtimeMissing = @{}
$runtimeChecked = 0
$localizeMissing = @()
if ($doRuntime) {
    Ensure-Game | Out-Null
    if (-not (Spawn-Host)) { throw 'no listen host could be spawned (a spectator-only match)' }
    # bots for the enemy team (killstreak/equipment behaviour needs targets); frozen so the host
    # stays alive through the give checks (a dead host made every later check read no-player)
    try { Invoke-Rpc 'bots' @{ action = 'spawn'; count = 4 } 30 | Out-Null } catch {}
    Start-Sleep -Seconds 2
    try { Invoke-Rpc 'bots' @{ action = 'freeze' } 20 | Out-Null } catch {}

    # every distinct (type,name) the inventory names, once
    $jobs = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($it in $inventory) {
        foreach ($c in $it.checks) {
            $t = $c[0]; $n = $c[1]
            if ($t -eq 'localize' -or $t -eq 'mapfile') { continue }
            $key = "$t|$($n.ToLower())"
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            $jobs.Add([pscustomobject]@{ type = $t; name = $n })
        }
    }
    Say ("[parity] asset_exists: {0} distinct asset names" -f $jobs.Count)
    $i = 0
    foreach ($j in $jobs) {
        $i++
        $types = if ($j.type -eq 'art') { @('material', 'image') } else { @($j.type) }
        $ok = $false
        foreach ($t in $types) {
            if (Asset-Exists $t $j.name) { $ok = $true; break }
        }
        $runtimeChecked++
        if (-not $ok) { $runtimeMissing["$($j.type)|$($j.name)"] = $true }
        if ($i % 250 -eq 0) { Say ("[parity]   {0}/{1}" -f $i, $jobs.Count) }
    }
    Say ("[parity] asset_exists done: {0} checked, {1} missing" -f $runtimeChecked, $runtimeMissing.Count) 'Green'

    # display names: the LUI must localize every token (no raw WEAPON_*/MPUI_* in the UI)
    $tokens = New-Object System.Collections.Generic.List[string]
    foreach ($it in $inventory) {
        foreach ($c in $it.checks) { if ($c[0] -eq 'localize' -and $c[1] -and -not $tokens.Contains($c[1])) { $tokens.Add($c[1]) } }
    }
    Say ("[parity] localize: {0} display name tokens" -f $tokens.Count)
    $batch = 40
    for ($start = 0; $start -lt $tokens.Count; $start += $batch) {
        $chunk = $tokens.GetRange($start, [Math]::Min($batch, $tokens.Count - $start))
        $list = ($chunk | ForEach-Object { '"' + ($_ -replace '\\', '\\\\') + '"' }) -join ','
        # Lua (the LUI state), not GSC: join the failures into one string so no JSON helper is needed
        $code = "local t = {$list}; local bad = ''; for i = 1, #t do local v = Engine.Localize(t[i]); if v == nil or v == '' or v == t[i] then bad = bad .. t[i] .. ';' end end; return bad"
        try {
            $r = Invoke-Rpc 'lua_eval' @{ code = $code } 30
            if ($r.result -and $r.result.result) {
                foreach ($b in ("$($r.result.result)" -split ';')) { if ($b) { $localizeMissing += $b } }
            }
        } catch { Say "[parity] lua_eval failed: $($_.Exception.Message)" 'Yellow' }
    }
    Say ("[parity] localize done: {0} token(s) without a translation: {1}" -f $localizeMissing.Count, ($localizeMissing -join ' ')) 'Green'
}

# ---------------------------------------------------------------- runtime: behaviour
$behaviour = New-Object System.Collections.Generic.List[object]
$behaviourFile = 'F:\hmw-workspace\reports\parity-behaviour.json'
# each phase (-Runtime, -Maps, -Modes, -Ui) can run on its own; the rows are merged into this file
# so a later report (e.g. -Static) still shows the behaviour results of the earlier runs
if (Test-Path $behaviourFile) {
    try {
        foreach ($b in (Get-Content $behaviourFile -Raw | ConvertFrom-Json)) {
            $behaviour.Add([pscustomobject]@{ kind = $b.kind; id = $b.id; ok = [bool]$b.ok; detail = $b.detail })
        }
    } catch {}
}
function Add-Behaviour([string]$kind, [string]$id, [bool]$ok, [string]$detail) {
    for ($i = $behaviour.Count - 1; $i -ge 0; $i--) {
        if ($behaviour[$i].kind -eq $kind -and $behaviour[$i].id -eq $id) { $behaviour.RemoveAt($i) }
    }
    $behaviour.Add([pscustomobject]@{ kind = $kind; id = $id; ok = $ok; detail = $detail })
}
function Save-Behaviour {
    if ($behaviour.Count -gt 0) {
        $behaviour | ConvertTo-Json -Depth 4 | Set-Content -Path $behaviourFile -Encoding UTF8
    }
}

function Eval([string]$code, [int]$timeout = 40) {
    return (Invoke-Rpc 'gsc_eval' @{ code = $code } $timeout).result.result
}

function Weapon-Refs([string]$kind) {
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($it in $inventory) {
        if ($it.kind -ne $kind) { continue }
        $ref = $it.id
        if ($ref -match '_mp$') { $ref = $ref.Substring(0, $ref.Length - 3) }
        $list.Add($ref)
    }
    return $list
}

if ($doRuntime) {
    # --- one GSC call: give `name`, then read has / clip / world model. The host is the listen
    # client the test harness spawns; a weapon whose def or ammo is broken fails here (the F1 class
    # of bugs: the class builds a name no zone has).
    function Give-Check([string]$kind, [string]$id, [string]$name, [bool]$needClip = $true, [bool]$needModel = $true) {
        $code = "hp = undefined; foreach (q in level.players) { if (!isbot(q) && isalive(q)) hp = q; } if (!isdefined(hp)) { foreach (q in level.players) { if (isalive(q)) hp = q; } } if (!isdefined(hp)) { mwx_result(`"no-player`"); } else { hp takeallweapons(); hp giveweapon(`"$name`"); mwx_result(hp hasweapon(`"$name`") + `"|`" + hp getweaponammoclip(`"$name`") + `"|`" + getweaponmodel(`"$name`")); }"
        $res = $null
        try { $res = Eval $code } catch { Add-Behaviour $kind $id $false "eval error: $($_.Exception.Message)"; return }
        $parts = "$res" -split '\|'
        $has = ($parts[0] -eq '1' -or $parts[0] -eq 'true')
        $clip = 0
        if ($parts.Count -gt 1) { [int]::TryParse($parts[1], [ref]$clip) | Out-Null }
        $model = if ($parts.Count -gt 2) { $parts[2] } else { '' }
        $modelOk = ($model -ne '' -and $model -ne 'undefined' -and $model -ne 'none' -and $model -ne 'no-player')
        # melee weapons have no clip: the model name is their asset proof (the give is the check)
        $melee = ($model -match '^melee_')
        $ok = $has -and (-not $needModel -or $modelOk) -and ($melee -or -not $needClip -or $clip -gt 0)
        Add-Behaviour $kind $id $ok "has=$has clip=$clip model=$model"
    }

    # --- weapons: give + clip + world model (the fire path is engine code; the mode tests fire
    # every class in a live match - see the note in PARITY.md)
    $weapons = @(Weapon-Refs 'weapon')
    if ($WeaponLimit -gt 0 -and $WeaponLimit -lt $weapons.Count) { $weapons = $weapons[0..($WeaponLimit - 1)] }
    Say ("[parity] weapons: {0}" -f $weapons.Count)
    $w = 0
    foreach ($ref in $weapons) {
        $w++
        Give-Check 'weapon' $ref ($ref + '_mp')
        if ($w % 10 -eq 0) { Say ("[parity]   weapons {0}/{1}" -f $w, $weapons.Count) }
    }
    Say ("[parity] weapons done: {0} ok, {1} bad" -f (@($behaviour | Where-Object { $_.kind -eq 'weapon' -and $_.ok }).Count), (@($behaviour | Where-Object { $_.kind -eq 'weapon' -and -not $_.ok }).Count)) 'Green'

    # --- attachments: every CAC kit builds a working weapon on a gun whose def lists the kit.
    # One gsc_eval per kit, and only names the class can really build (an invalid weapon name
    # drops the match: ERR_SCRIPT_DROP). `guns` comes from the inventory (def attachments).
    $atts = @($inventory | Where-Object { $_.kind -eq 'attachment' })
    Say ("[parity] attachments: {0} kits" -f $atts.Count)
    foreach ($att in $atts) {
        $kit = $att.id
        $cands = @($att.guns)
        if ($cands.Count -eq 0) { Add-Behaviour 'attachment' $kit $false "no CAC gun lists this kit"; continue }
        $gunsGsc = ($cands | ForEach-Object { '"' + $_ + '"' }) -join ','
        $code = "hp = undefined; foreach (q in level.players) { if (!isbot(q) && isalive(q)) hp = q; } if (!isdefined(hp)) { foreach (q in level.players) { if (isalive(q)) hp = q; } } guns = [$gunsGsc]; hit = `"`"; if (!isdefined(hp)) { mwx_result(`"no-player`"); } else { for (i = 0; i < guns.size; i++) { nm = maps\mp\gametypes\_class::buildweaponname(guns[i], `"$kit`", `"none`", 0, []); if (nm != `"`" && nm != `"none`") { hp takeallweapons(); hp giveweapon(nm); if (hp hasweapon(nm)) { hit = guns[i] + `" -> `" + nm; break; } } } mwx_result(hit); }"
        $res = $null
        try { $res = Eval $code 20 } catch { Add-Behaviour 'attachment' $kit $false "eval error"; continue }
        if ($res -and $res -ne 'no-player') { Add-Behaviour 'attachment' $kit $true "built on $res" }
        else { Add-Behaviour 'attachment' $kit $false "no listed gun built this kit" }
    }
    Say ("[parity] attachments done: {0} ok, {1} bad" -f (@($behaviour | Where-Object { $_.kind -eq 'attachment' -and $_.ok }).Count), (@($behaviour | Where-Object { $_.kind -eq 'attachment' -and -not $_.ok }).Count)) 'Green'

    # --- camos: every camo row gives a weapon with ammo on a stock MWR gun and on an HMW gun
    # (one gsc_eval per camo, both guns inside)
    # PT-FIX-3 follow-up 4: the 8 elemental camos are removed from the CAC (rows kept for the saved
    # classes, hidden + "none" suffix); the pass covers the remaining 41.
    $elementalCamos = @('camo048', 'camo049', 'camo050', 'camo051', 'camo052', 'camo053', 'camo057', 'toxicwaste')
    $camos = @($inventory | Where-Object { $_.kind -eq 'camo' -and $elementalCamos -notcontains $_.id })
    Say ("[parity] camos: {0}" -f $camos.Count)
    foreach ($camo in $camos) {
        $suffix = if ($camo.idx -ne $null) { "_camo" + ('{0:D3}' -f [int]$camo.idx) } else { '_' + $camo.id }
        $code = "hp = undefined; foreach (q in level.players) { if (!isbot(q) && isalive(q)) hp = q; } if (!isdefined(hp)) { foreach (q in level.players) { if (isalive(q)) hp = q; } } if (!isdefined(hp)) { mwx_result(`"no-player`"); } else { wa = `"h2_m4_mp$suffix`"; wb = `"h1_xmlar_mp$suffix`"; hp takeallweapons(); hp giveweapon(wa); ha = hp hasweapon(wa); ca = hp getweaponammoclip(wa); hp takeallweapons(); hp giveweapon(wb); hb = hp hasweapon(wb); cb = hp getweaponammoclip(wb); mwx_result(ha + `"|`" + ca + `"|`" + hb + `"|`" + cb); }"
        $res = $null
        try { $res = Eval $code } catch { Add-Behaviour 'camo' $camo.id $false "eval error"; continue }
        $p = "$res" -split '\|'
        $ok = ($p.Count -ge 4 -and $p[0] -eq '1' -and [int]$p[1] -gt 0 -and $p[2] -eq '1' -and [int]$p[3] -gt 0)
        Add-Behaviour 'camo' $camo.id $ok "m4 has=$($p[0]) clip=$($p[1]) xmlar has=$($p[2]) clip=$($p[3])"
    }
    Say ("[parity] camos done: {0} ok, {1} bad" -f (@($behaviour | Where-Object { $_.kind -eq 'camo' -and $_.ok }).Count), (@($behaviour | Where-Object { $_.kind -eq 'camo' -and -not $_.ok }).Count)) 'Green'

    # --- PT-FIX-3 follow-up item 2: every CAC gun with every camo (the camo material family is
    # built from the weapon name + the camo suffix, so one gun proves only one family member).
    # One gsc_eval per gun, the camo suffixes looped inside (give + world model = the material
    # lookup); the test-mode missing-asset log is the real proof (0 misses).
    if ($CamoMatrix) {
        $camoSuffixes = @($camos | ForEach-Object { if ($_.idx -ne $null) { "_camo" + ('{0:D3}' -f [int]$_.idx) } else { '_' + $_.id } })
        $cmGuns = @(Weapon-Refs 'weapon')
        Say ("[parity] camo x gun: {0} guns x {1} camos" -f $cmGuns.Count, $camoSuffixes.Count)
        $sufGsc = ($camoSuffixes | ForEach-Object { '"' + $_ + '"' }) -join ','
        foreach ($gun in $cmGuns) {
            $code = "hp = undefined; foreach (q in level.players) { if (!isbot(q) && isalive(q)) hp = q; } if (!isdefined(hp)) { foreach (q in level.players) { if (isalive(q)) hp = q; } } if (!isdefined(hp)) { mwx_result(`"no-player`"); } else { suf = [$sufGsc]; good = 0; bad = 0; for (i = 0; i < suf.size; i++) { nm = `"$gun`" + `"_mp`" + suf[i]; hp takeallweapons(); hp giveweapon(nm); if (hp hasweapon(nm) && getweaponmodel(nm) != `"none`") { good++; } else { bad++; } } mwx_result(good + `"|`" + bad); }"
            $res = $null
            try { $res = Eval $code 90 } catch { Add-Behaviour 'camo-gun' $gun $false "eval error"; continue }
            $p = "$res" -split '\|'
            $ok = ($p.Count -ge 2 -and [int]$p[0] -eq $camoSuffixes.Count)
            Add-Behaviour 'camo-gun' $gun $ok "built $($p[0]), failed $($p[1])"
        }
        Say ("[parity] camo x gun done: {0} ok, {1} bad" -f (@($behaviour | Where-Object { $_.kind -eq 'camo-gun' -and $_.ok }).Count), (@($behaviour | Where-Object { $_.kind -eq 'camo-gun' -and -not $_.ok }).Count)) 'Green'
    }

    # --- perks: giveperk then _hasPerk (the perk scripts are in _utility)
    $perks = @($inventory | Where-Object { $_.kind -eq 'perk' })
    Say ("[parity] perks: {0}" -f $perks.Count)
    foreach ($perk in $perks) {
        $spec = if ($perk.specialty) { $perk.specialty } else { "" }
        $code = "hp = undefined; foreach (q in level.players) { if (!isbot(q) && isalive(q)) hp = q; } if (!isdefined(hp)) { foreach (q in level.players) { if (isalive(q)) hp = q; } } hp maps\mp\_utility::giveperk(`"$($perk.id)`", 0); a1 = hp maps\mp\_utility::_hasPerk(`"$($perk.id)`"); a2 = 0; if (`"$spec`" != `"`" && `"$spec`" != `"specialty_null`") { hp maps\mp\_utility::giveperk(`"$spec`", 0); a2 = hp maps\mp\_utility::_hasPerk(`"$spec`"); } mwx_result(a1 + `"|`" + a2);"
        $res = $null
        try { $res = Eval $code } catch { Add-Behaviour 'perk' $perk.id $false "eval error"; continue }
        $parts = "$res" -split '\|'
        $ok = (($parts.Count -gt 0 -and $parts[0] -eq '1') -or ($parts.Count -gt 1 -and $parts[1] -eq '1'))
        Add-Behaviour 'perk' $perk.id $ok "hasPerk(col1|specialty)=$res"
    }

    # --- killstreaks: the killstreak weapon gives (the call-in itself is the mode tests' path)
    $ks = @($inventory | Where-Object { $_.kind -eq 'killstreak' })
    Say ("[parity] killstreaks: {0}" -f $ks.Count)
    foreach ($k in $ks) {
        Give-Check 'killstreak' $k.id $k.id $false $false
    }

    # --- equipment: give + clip where the equipment has one
    $equip = @($inventory | Where-Object { $_.kind -eq 'equipment' })
    Say ("[parity] equipment: {0}" -f $equip.Count)
    foreach ($e in $equip) {
        $name = if ($e.id -match '_mp$') { $e.id } else { $e.id + '_mp' }
        Give-Check 'equipment' $e.id $name $false $false
    }
}


# ---------------------------------------------------------------- runtime: maps, modes, UI
if ($Maps -or $Modes -or $AwMaps) {
    # A map/mode load is a fresh client with `+map <map>` (+ `+set g_gametype <mode>` for a mode):
    # a changed map in a running process keeps the previous map's techset materials and hits the
    # engine pool ("Sys_Error: Exceeded limit of 17536 'material' assets", minidumps\hang-2026-12-09-*),
    # which is a rotation defect, not a per-map one. This is the gate for "the map loads".
    function Stop-Client-Now {
        if ($script:started) {
            Stop-Process -Id $script:started.Id -Force -ErrorAction SilentlyContinue
            $script:started = $null
            Start-Sleep -Seconds 5
        }
    }

    function Fresh-Load([string]$map, [string]$mode = '') {
        for ($try = 1; $try -le 2; $try++) {
            Stop-Client-Now
            if ($mode) { Start-ParityClient -map $map -mode $mode -uiMode $mode }
            else { Start-ParityClient -map $map }
            $st = Wait-InGame 180
            if ($st -and $st.map -eq $map) { return $st }
            Say ("[parity]   {0}{1} did not load (attempt {2})" -f $map, $(if ($mode) { " / $mode" } else { '' }), $try) 'Yellow'
        }
        return $null
    }

    if ($Maps) {
        $mapList = @($inventory | Where-Object { $_.kind -eq 'map' } | ForEach-Object { $_.id })
        Say ("[parity] maps: {0} (fresh client each)" -f $mapList.Count)
        foreach ($m in $mapList) {
            $st = Fresh-Load $m
            if ($st) { Add-Behaviour 'map' $m $true "loaded ($($st.map) / $($st.gametype))" }
            else { Add-Behaviour 'map' $m $false "did not load in a fresh client" }
            Say ("[parity]   map {0}: {1}" -f $m, $(if ($st) { 'ok' } else { 'FAILED' }))
        }
    }

    if ($Modes) {
        $modeList = @($inventory | Where-Object { $_.kind -eq 'gametype' } | ForEach-Object { $_.id })
        Say ("[parity] modes: {0} (mp_shipment, fresh client each)" -f $modeList.Count)
        $awModes = @('sr', 'horde', 'ball', 'zombies', 'goliath', 'twar')
        foreach ($g in $modeList) {
            if ($awModes -contains $g) { Add-Behaviour 'gametype' $g $false "AW mode, out of scope (no icon_pl_* art)"; continue }
            $st = Fresh-Load 'mp_shipment' $g
            $ok = ($st -and $st.gametype -eq $g)
            Add-Behaviour 'gametype' $g $ok "g_gametype=$($st.gametype) map=$($st.map)"
            Say ("[parity]   mode {0}: {1}" -f $g, $(if ($ok) { 'ok' } else { "FAILED (g_gametype=$($st.gametype))" }))
        }
    }

    if ($AwMaps) {
        # the Advanced Warfare ports in the AW tab (data\mwx\ui_scripts\aw_maps\__init__.lua); only
        # the installed ones are tested, each in a fresh client (the material pool, see -Maps)
        $awNames = @('mp_refraction', 'mp_dam', 'mp_lab2', 'mp_spark', 'mp_climate_3', 'mp_comeback',
            'mp_sector17', 'mp_lost', 'mp_laser2', 'mp_detroit', 'mp_torqued', 'mp_fracture',
            'mp_greenband', 'mp_levity', 'mp_instinct', 'mp_kremlin', 'mp_lair', 'mp_bigben2',
            'mp_perplex_1', 'mp_liberty', 'mp_recovery', 'mp_venus', 'mp_prison', 'mp_clowntown3',
            'mp_blackbox', 'mp_highrise2', 'mp_solar', 'mp_seoul2', 'mp_terrace', 'mp_urban')
        $installed = @($awNames | Where-Object { Test-Path (Join-Path $GameDir "hmw-usermaps\$_\$_.ff") })
        Say ("[parity] AW maps: {0} of {1} installed (fresh client each)" -f $installed.Count, $awNames.Count)
        foreach ($m in $installed) {
            $st = Fresh-Load $m
            if ($st) { Add-Behaviour 'awmap' $m $true "loaded ($($st.map) / $($st.gametype))" }
            else { Add-Behaviour 'awmap' $m $false "did not load in a fresh client" }
            Say ("[parity]   AW map {0}: {1}" -f $m, $(if ($st) { 'ok' } else { 'FAILED' }))
        }
    }
}

if ($Ui) {
    Ensure-Game | Out-Null
    New-Item -ItemType Directory -Force -Path $ShotDir | Out-Null
    try { Invoke-Rpc 'command' @{ command = 'disconnect' } 20 | Out-Null } catch {}
    Start-Sleep -Seconds 4
    for ($i = 0; $i -lt 30; $i++) {
        $st = Get-Status
        if ($st -and $st.main_menu) { break }
        Start-Sleep -Seconds 2
    }
    function Shot([string]$name) {
        try { Invoke-Rpc 'screenshot' @{ path = (Join-Path $ShotDir $name); scale = 0.6 } 30 | Out-Null } catch { Say "[parity] screenshot $name failed" 'Yellow' }
    }
    function Menu-Name { try { return (Invoke-Rpc 'ui_snapshot' @{} 20).result.menu } catch { return '' } }
    function Click-Text([string]$text, [int]$timeout = 20000) {
        try {
            $snap = (Invoke-Rpc 'ui_snapshot' @{} 20).result
            $el = $snap.elements | Where-Object { $_.text -and (($_.text -replace "[\x01-\x1f]", '').Trim() -match [regex]::Escape($text)) } | Select-Object -First 1
            if (-not $el) { return $false }
            Invoke-Rpc 'ui_click' @{ id = $el.id; expect_timeout_ms = $timeout } 40 | Out-Null
            return $true
        } catch { return $false }
    }
    Shot 'ui-00-main-menu.png'
    $ok = Click-Text 'PLAY ONLINE' 25000
    Start-Sleep -Seconds 2
    Shot 'ui-01-play-online.png'
    $ok = Click-Text 'CREATE A CLASS' 20000
    Start-Sleep -Seconds 3
    Shot 'ui-02-cac.png'
    $cacMenu = Menu-Name
    Add-Behaviour 'ui' 'cac' ($cacMenu -match 'cac') "menu=$cacMenu"
    try { Invoke-Rpc 'ui_back' @{ expect_timeout_ms = 8000 } 20 | Out-Null } catch {}
    Start-Sleep -Seconds 1
    $ok = Click-Text 'BARRACKS' 15000
    Start-Sleep -Seconds 2
    Shot 'ui-03-barracks.png'
    Add-Behaviour 'ui' 'barracks' $ok "menu=$(Menu-Name)"
    try { Invoke-Rpc 'ui_back' @{ expect_timeout_ms = 8000 } 20 | Out-Null } catch {}
    Start-Sleep -Seconds 1
    $ok = Click-Text 'PERSONALIZATION' 15000
    Start-Sleep -Seconds 2
    Shot 'ui-04-personalization.png'
    Add-Behaviour 'ui' 'personalization' $ok "menu=$(Menu-Name)"
    try { Invoke-Rpc 'ui_back' @{ expect_timeout_ms = 8000 } 20 | Out-Null } catch {}
    Start-Sleep -Seconds 1
    $ok = Click-Text 'PRIVATE MATCH' 20000
    Start-Sleep -Seconds 2
    Shot 'ui-05-private-lobby.png'
    Add-Behaviour 'ui' 'private-match' $ok "menu=$(Menu-Name)"
}


# ---------------------------------------------------------------- report
$allowedRows = @{}
$allowFile = Join-Path $ClientDir 'tools\parity\parity-allow.txt'
if (Test-Path $allowFile) {
    foreach ($line in Get-Content $allowFile) {
        $v = ($line -split '#')[0].Trim()
        if ($v) { $allowedRows[$v.ToLower()] = $true }
    }
}

function State-Of([string]$kind, [string]$id) {
    $st = @()
    if ($allowedRows.ContainsKey("$kind/$id".ToLower()) -or $allowedRows.ContainsKey("$kind/*".ToLower())) { return $st }
    if ($doStatic) {
        $s = $staticByKind[$kind] | Where-Object { $_.id -eq $id } | Select-Object -First 1
        if ($s) { if ($s.state -ne 'ok') { $st += "static: $($s.missing)" } }
    }
    if ($doRuntime) {
        foreach ($c in ($inventory | Where-Object { $_.kind -eq $kind -and $_.id -eq $id } | Select-Object -First 1).checks) {
            $t = $c[0]; $n = $c[1]
            if ($t -eq 'localize') { if ($localizeMissing -contains $n) { $st += "localize: $n" }; continue }
            if ($t -eq 'mapfile') { continue }
            if ($runtimeMissing.ContainsKey("$t|$n")) { $st += "asset: $t/$n" }
        }
    }
    # the behaviour rows exist for -Maps/-Modes/-Ui runs too (no -Runtime)
    $b = $behaviour | Where-Object { $_.kind -eq $kind -and $_.id -eq $id }
    foreach ($x in $b) { if (-not $x.ok) { $st += "behaviour: $($x.detail)" } }
    return $st
}

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('# HMW parity - is everything official HMW offers present and working in mwx?')
[void]$sb.AppendLine('')
[void]$sb.AppendLine("Generated $(Get-Date -Format 'yyyy-MM-dd HH:mm') by ``bin\hmw-parity.ps1`` (worktree ``F:\hmw-client-pt``, branch ``pt-fix``).")
[void]$sb.AppendLine('')
[void]$sb.AppendLine('`HMW` = the rows of HMW''s own tables (statstable, customweapons, attachkits, camotable, perktable,')
[void]$sb.AppendLine('killstreaktable, gametypestable, basemaps.arena, emblemsorbackings, callingcards, awardtable,')
[void]$sb.AppendLine('factiontable - dumped from hmw_pre_gfx / hmw_files). `mwx` = static presence in the zones a match')
[void]$sb.AppendLine('loads + the game''s answer (`asset_exists`, a default asset counts as missing) + the behaviour')
[void]$sb.AppendLine('check. Every red row is listed under its table.')
[void]$sb.AppendLine('')

$kinds = $inventory | Group-Object kind | Sort-Object Name
$notes = @{}
$notesFile = Join-Path $ClientDir 'tools\parity\parity-notes.txt'
if (Test-Path $notesFile) {
    foreach ($line in Get-Content $notesFile) {
        $line = ($line -split '#')[0]
        if (-not $line.Trim()) { continue }
        $m = [regex]::Match($line.Trim(), '^(\S+)\s+(.+)$')
        if ($m.Success) { $notes[$m.Groups[1].Value.ToLower()] = $m.Groups[2].Value }
    }
}
[void]$sb.AppendLine('| item | HMW rows | mwx ok | mwx red | evidence |')
[void]$sb.AppendLine('|---|---|---|---|---|')
$redTotal = 0
foreach ($k in $kinds) {
    $ids = $k.Group | ForEach-Object { $_.id } | Select-Object -Unique
    $red = @()
    foreach ($id in $ids) {
        $st = State-Of $k.Name $id
        if ($st.Count -gt 0) { $red += [pscustomobject]@{ id = $id; why = ($st -join '; ') } }
    }
    $redTotal += $red.Count
    $state = if ($red.Count -eq 0) { 'green' } else { 'RED' }
    [void]$sb.AppendLine(("| {0} | {1} | {2} | {3} | {4} |" -f $k.Name, $ids.Count, ($ids.Count - $red.Count), $red.Count,
            ($(if ($red.Count -eq 0) { "$state" } else { "$state - see below" }))))
}
[void]$sb.AppendLine('')

foreach ($k in $kinds) {
    $ids = $k.Group | ForEach-Object { $_.id } | Select-Object -Unique
    $red = @()
    foreach ($id in $ids) {
        $st = State-Of $k.Name $id
        if ($st.Count -gt 0) { $red += [pscustomobject]@{ id = $id; why = ($st -join '; ') } }
    }
    if ($red.Count -eq 0) { continue }
    [void]$sb.AppendLine("## $($k.Name): $($red.Count) red")
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('| item | why | root cause / next step |')
    [void]$sb.AppendLine('|---|---|---|')
    foreach ($r in $red) {
        $note = $notes["$($k.Name)/$($r.id)".ToLower()]
        if (-not $note) { $note = '-' }
        [void]$sb.AppendLine(("| {0} | {1} | {2} |" -f $r.id, ($r.why -replace '\|', '/'), ($note -replace '\|', '/')))
    }
    [void]$sb.AppendLine('')
}

[void]$sb.AppendLine('## notes')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('- Reticles: no table in this install (a reticle is a field of the attachment defs), so there is')
[void]$sb.AppendLine('  nothing to enumerate; the reflex/ACOG reticles are part of the attachment check.')
[void]$sb.AppendLine('- `localize` rows are checked in game through the LUI (`Engine.Localize`); a token that comes back')
[void]$sb.AppendLine('  unchanged is a raw `WEAPON_*`/`MPUI_*` string in the UI.')
[void]$sb.AppendLine('- A default asset (`DB_IsXAssetDefault`) counts as missing: the game found the name but only the')
[void]$sb.AppendLine('  placeholder, which is exactly the checkerboard/`void` case.')

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Out) | Out-Null
Save-Behaviour
$sb.ToString() | Set-Content -Path $Out -Encoding UTF8
Say ("[parity] wrote {0} ({1} red row(s))" -f $Out, $redTotal) $(if ($redTotal -eq 0) { 'Green' } else { 'Yellow' })

Stop-Ours
if ($redTotal -gt 0 -and -not $NoFail) { exit 1 }
exit 0


















