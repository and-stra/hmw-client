#Requires -Version 5.1
<#
    check-map.ps1 - the automatic checks every ported AW map must pass (AW-FIX-1 item F).

        powershell -File tools\aw-port\check-map.ps1 -Map mp_dam
        powershell -File tools\aw-port\check-map.ps1 -Map mp_dam -Port 27099   # + live checks
        powershell -File tools\aw-port\check-map.ps1 -All                      # every installed AW port

    Offline checks (no game):
      files      <map>.ff / <map>.pak / <map>_load.ff / <map>.arena present, sizes non-zero
      zone       x64zt verifyzone passes and listzone lists assets
      arena      longname/description/mapimage/factions/gametypes set, longname is not the load name
      loadscreen the mapimage material+image are in mwx_ui
      load       the _load zone carries $levelbriefing/$levelbriefingcrossfade + its loadscreen
                 image (the in-match loading screen, L9)
      script     the map GSC exists, calls setupminimap and sets level.mapsize
      strings    MPUI_<NAME> and MPUI_DESC_MAP_<NAME> exist in aw_map_strings.cpp
      modes      the map entities carry what H1's gametypes look up (N39): dom flag_primary,
                 sd/sr sd_bomb + pickup + 2 bombzone, sab the AW set or the SD retag set,
                 hp hp_zone_trigger, koth 2 hq_hardpoint + radiotrigger; every arena mode has
                 a prop list (ph) / needs no map entity (dm war twar gun conf infect ball)

    Live checks (-Port, a client started with -mwx-test -debugport <port> in a match):
      live       the loadscreen material resolves and level.mapsize is defined

    Exit 1 when any check fails; the summary is one line per check, "map: PASS/FAIL <check> <detail>".
#>
[CmdletBinding()]
param(
    [string]$Map = '',
    [switch]$All,
    # -All means "every installed AW port" (the 30 names in aw_map_strings.cpp); the H1 usermaps in
    # the same folder (mp_moab, mp_*_ss) are not ports and never had a .pak/_load.ff/strings
    [switch]$AllMaps,
    [string]$GameDir = '',
    [int]$Port = 0,
    [switch]$Json,
    [string]$Out = ''
)

$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$pathsFile = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\paths.json'
if (-not $GameDir -and (Test-Path $pathsFile)) {
    $GameDir = (Get-Content $pathsFile -Raw | ConvertFrom-Json).games.mwr_hmw
}
if (-not $GameDir) { throw 'no game dir (paths.json games.mwr_hmw or -GameDir)' }
$tool = Join-Path $GameDir 'x64zt.exe'
$usermaps = Join-Path $GameDir 'hmw-usermaps'
$listing = Join-Path $GameDir 'asset_listing\h1'
# N39: the map_ents dump is cached here so -All does not dump 30 maps on every run
# (everything stays on F:, AGENTS.md - no %TEMP% work dirs)
$tempRoot = Join-Path (Split-Path -Parent $repo) 'hmw-workspace\tmp'
$cacheDir = Join-Path $tempRoot 'mwx-check-map-ents'

$results = New-Object System.Collections.Generic.List[object]
# MW3-MAPS: the MW3 ports (tools\mw3-port\templates) ship no .pak/_load.ff and no MPUI_* strings,
# and their mode entities already use H1's names (6/6 dumps: 3 flag_primary, 2 bombzone, sd_bomb,
# sab_bomb(_allies/_axis), 5 hq_hardpoint + 5 radiotrigger).
$mw3Maps = @(Get-ChildItem (Join-Path $repo 'tools\mw3-port\templates') -Filter '*.gsc' -ErrorAction SilentlyContinue |
    ForEach-Object { $_.BaseName })
# base MW3 maps (inside the iwds, no template yet)
$mw3Maps += @('mp_carbon', 'mp_exchange', 'mp_interchange', 'mp_radar', 'mp_village')
function Check([string]$map, [string]$name, [bool]$ok, [string]$detail) {
    $results.Add([pscustomobject]@{ map = $map; check = $name; ok = $ok; detail = $detail })
}

function Invoke-ZoneTool([string]$arguments, [string]$logName) {
    $log = Join-Path $tempRoot "check-map-$logName.log"
    $p = Start-Process -FilePath $tool -ArgumentList $arguments -WorkingDirectory $GameDir `
        -NoNewWindow -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    $null = $p.Handle
    if (-not $p.WaitForExit(600000)) { try { $p.Kill() } catch {}; throw "x64zt $arguments timed out" }
    return @{ code = $p.ExitCode; text = (Get-Content $log -Raw -ErrorAction SilentlyContinue) }
}

function Get-ZoneListing([string]$zone) {
    $file = Join-Path $listing "$zone.zone"
    $ff = Join-Path $GameDir "mwx\zone\$zone.ff"
    if (-not (Test-Path $ff)) { $ff = Join-Path $GameDir "zone\$zone.ff" }
    $stale = (-not (Test-Path $file)) -or ((Test-Path $ff) -and ((Get-Item $ff).LastWriteTime -gt (Get-Item $file).LastWriteTime))
    if ($stale) { Invoke-ZoneTool "listzone $zone" "list-$zone" | Out-Null }
    if (-not (Test-Path $file)) { return @() }
    return @(Get-Content $file)
}

function Test-Map([string]$map) {
    $dir = Join-Path $usermaps $map
    $isMw3 = $mw3Maps -contains $map

    # 1. files (MW3 ports ship the .ff only; no .pak, no _load.ff)
    $files = if ($isMw3) { @("$map.ff", "$map.arena") } else { @("$map.ff", "$map.pak", "${map}_load.ff", "$map.arena") }
    $missing = @($files | Where-Object { -not (Test-Path (Join-Path $dir $_)) })
    $empty = @($files | Where-Object { (Test-Path (Join-Path $dir $_)) -and (Get-Item (Join-Path $dir $_)).Length -eq 0 })
    Check $map 'files' ($missing.Count -eq 0 -and $empty.Count -eq 0) $(if ($missing) { "missing $($missing -join ', ')" } elseif ($empty) { "empty $($empty -join ', ')" } elseif ($isMw3) { 'ff/arena present (MW3 flow)' } else { 'ff/pak/load/arena present' })

    # 2. zone
    $ff = Join-Path $dir "$map.ff"
    if (Test-Path $ff) {
        $verify = Invoke-ZoneTool "verifyzone `"$ff`"" "verify-$map"
        $passed = ($verify.text -match 'passed') -and ($verify.code -eq 0)
        $assets = 0
        $listFile = Join-Path $listing "$map.zone"
        Invoke-ZoneTool "listzone `"$ff`"" "listmap-$map" | Out-Null
        if (Test-Path $listFile) { $assets = @(Get-Content $listFile).Count }
        Check $map 'zone' ($passed -and $assets -gt 1000) "verifyzone=$(if ($passed) { 'passed' } else { 'FAILED' }), $assets assets"
    }
    else {
        Check $map 'zone' $false 'no .ff'
    }

    # 3. arena
    $arena = Join-Path $dir "$map.arena"
    if (Test-Path $arena) {
        $text = [IO.File]::ReadAllText($arena)
        $get = { param($key) if ($text -match "(?m)^\s*$key\s+`"([^`"]*)`"") { $Matches[1] } else { '' } }
        $longname = & $get 'longname'
        $desc = & $get 'description'
        $image = & $get 'mapimage'
        $allies = & $get 'allieschar'
        $axis = & $get 'axischar'
        $gametype = & $get 'gametype'
        $ok = $longname -and $longname -ne $map -and $desc -and $image -and $allies -and $axis -and $gametype
        $detail = "longname=$longname image=$image factions=$allies/$axis modes=$((($gametype -split '\s+') | Where-Object { $_ }).Count)"
        Check $map 'arena' ([bool]$ok) $detail
    }
    else {
        Check $map 'arena' $false 'no .arena'
        $image = ''
    }

    # 4. loadscreen material + image in mwx_ui
    if ($image) {
        $rows = Get-ZoneListing 'mwx_ui'
        $hasImage = $rows -contains "image,$image"
        $hasMaterial = $rows -contains "material,$image"
        Check $map 'loadscreen' ($hasImage -and $hasMaterial) "image=$(if ($hasImage) { 'yes' } else { 'no' }) material=$(if ($hasMaterial) { 'yes' } else { 'no' }) ($image)"
    }

    # 4b. the in-match loading screen (L9): the _load zone's $levelbriefing materials + its image
    $loadFf = Join-Path $dir "${map}_load.ff"
    if (Test-Path $loadFf) {
        $loadList = Join-Path $listing "${map}_load.zone"
        $staleLoad = (-not (Test-Path $loadList)) -or ((Get-Item $loadFf).LastWriteTime -gt (Get-Item $loadList).LastWriteTime)
        if ($staleLoad) { Invoke-ZoneTool "listzone `"$loadFf`"" "listload-$map" | Out-Null }
        if (Test-Path $loadList) {
            $loadRows = @(Get-Content $loadList)
            $brief = ($loadRows -contains 'material,$levelbriefing') -and ($loadRows -contains 'material,$levelbriefingcrossfade')
            $loadImg = @($loadRows | Where-Object { $_ -match '^image,.*loadscreen' }).Count
            Check $map 'load' ($brief -and $loadImg -ge 1) "levelbriefing=$brief image=$(if ($loadImg -ge 1) { 'yes' } else { 'no' })"
        }
        else { Check $map 'load' $false 'no _load zone listing' }
    }
    else { if (-not $isMw3) { Check $map 'load' $false 'no _load.ff' } }

    # 5. map script: loose copy first (it wins), then the port source
    $script = @(
        (Join-Path $repo "data\mwx\maps\mp\$map.gsc"),
        (Join-Path $GameDir "mwx\maps\mp\$map.gsc"),
        (Join-Path $GameDir "zonetool\$map\maps\mp\$map.gsc")
    ) | Where-Object { Test-Path $_ } | Select-Object -First 1
    if ($script) {
        $gsc = [IO.File]::ReadAllText($script)
        # _compass::setupminimap sets level.mapsize itself; the literal only exists in scripts that
        # override it, so setupminimap is the proof
        $ok = [bool]($gsc -match 'setupminimap')
        Check $map 'script' $ok "$([IO.Path]::GetFileName($script)): setupminimap=$([bool]($gsc -match 'setupminimap')) mapsize-literal=$([bool]($gsc -match 'mapsize'))"
    }
    else {
        # the port source may be cleaned up; then only the zone listing can prove the script is packed
        # (the zone check above ran listzone on the .ff and wrote asset_listing\h1\<map>.zone)
        $rows = @()
        $listFile = Join-Path $listing "$map.zone"
        if (Test-Path $listFile) { $rows = @(Get-Content $listFile) }
        $inZone = $rows -contains "rawfile,maps/mp/$map.gsc"
        Check $map 'script' $inZone $(if ($inZone) { 'in the zone only (content not checked offline)' } else { 'no loose/source map script and none listed in the zone' })
    }

    # 6. localized strings (MW3 ports use their own arena longname, no MPUI_* rows)
    if (-not $isMw3) {
        $strings = [IO.File]::ReadAllText((Join-Path $repo 'src\client\component\aw_map_strings.cpp'))
        $name = $map -replace '^mp_', ''
        $key = "MPUI_$($name.ToUpper())"
        $dkey = "MPUI_DESC_MAP_$($name.ToUpper())"
        $ok = ($strings -match [regex]::Escape("`"$key`"")) -and ($strings -match [regex]::Escape("`"$dkey`""))
        Check $map 'strings' $ok "$key/$dkey"
    }

    # 6b. modes (N39): the entities H1's gametypes look up, and the arena's mode list
    if (Test-Path $ff) {
        $entsCache = Join-Path $cacheDir "$map.ents"
        if (-not (Test-Path $entsCache) -or (Get-Item $ff).LastWriteTime -gt (Get-Item $entsCache).LastWriteTime) {
            Invoke-ZoneTool "dumpasset map_ents maps/mp/$map.d3dbsp `"$ff`"" "ents-$map" | Out-Null
            $dumped = Join-Path $GameDir "dump\assets\maps\mp\$map.d3dbsp.ents"
            if (Test-Path $dumped) {
                New-Item -ItemType Directory -Force -Path $cacheDir | Out-Null
                Copy-Item $dumped $entsCache -Force
            }
        }
        if (Test-Path $entsCache) {
            $ents = @()
            $text = [IO.File]::ReadAllText($entsCache)
            foreach ($block in [regex]::Matches($text, '\{([^{}]*)\}')) {
                $kv = @{}
                foreach ($m in [regex]::Matches($block.Groups[1].Value, '"([^"]+)"\s+"([^"]*)"')) { $kv[$m.Groups[1].Value] = $m.Groups[2].Value }
                if ($kv.Count) { $ents += $kv }
            }
            $count = { param($field, $value) @($ents | Where-Object { $_.ContainsKey($field) -and $_[$field] -eq $value }).Count }
            $sdBomb = (& $count 'targetname' 'sd_bomb') -gt 0 -and (& $count 'targetname' 'sd_bomb_pickup_trig') -gt 0 -and (& $count 'targetname' 'bombzone') -ge 2
            $sab = (& $count 'targetname' 'sab_bomb_allies') -gt 0 -and (& $count 'targetname' 'sab_bomb_axis') -gt 0
            $kothRadios = & $count 'targetname' 'hq_hardpoint'
            # D0: only the modes mwx implements (data\mwx\ui_scripts\gamemodes\__init__.lua
            # Standard + Party). ball/gtnw/sr/twar are not implemented and left the lists.
            # hp: H1 maps use hp_zone_trigger; HMW's hp.gsc uses radiotrigger on non-H1 maps (MW3).
            $hpTriggers = (& $count 'targetname' 'hp_zone_trigger') + (& $count 'targetname' 'hp_zone_trigger_augmented')
            $radioTriggers = & $count 'targetname' 'radiotrigger'
            $modes = [ordered]@{
                dm = $true; war = $true; dz = $true; conf = $true
                infect = $true; gun = $true; slasher = $true; rpg = $true; oic = $true; aon = $true
                cranked = $true; sharpshooter = $true; reinforce = $true; srescue = $true
                mugger = $true; arena = $true; mprops = $true; sas = $true
                dom = (& $count 'targetname' 'flag_primary') -ge 2
                sd = $sdBomb
                sab = ($sab -or $sdBomb)
                hp = (($hpTriggers -ge 2) -or ($radioTriggers -ge 2))
                koth = ($kothRadios -ge 2) -and ($radioTriggers -ge 1)
                ph = Test-Path (Join-Path $repo "data\mwx\ph_props\ph_props_$map.csv")
            }
            $listed = @()
            if ($gametype) { $listed = @($gametype -split '\s+' | Where-Object { $_ }) }
            $missing = @($listed | Where-Object { -not $modes.Contains($_) -or -not $modes[$_] })
            $detail = ($modes.Keys | ForEach-Object { "$_=$(if ($modes[$_]) { 'ok' } else { 'NO' })" }) -join ' '
            if ($missing.Count) { $detail += "; not supported by the map but listed: $($missing -join ',')" }
            Check $map 'modes' ($missing.Count -eq 0 -and $modes['ph'] -and $modes['sab']) $detail
        }
        else {
            Check $map 'modes' $false 'no map ents dump'
        }
    }

    # 7. live
    if ($Port -gt 0) {
        function Rpc([string]$m, $p, [int]$t = 30) {
            $b = @{ method = $m; params = $p } | ConvertTo-Json -Compress -Depth 6
            Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $b -ContentType 'application/json' -TimeoutSec $t
        }
        try {
            $st = (Rpc 'status' @{}).result
            $live = ($st.map -eq $map)
            $detail = "map=$($st.map) in_game=$($st.in_game)"
            if ($live) {
                $exists = (Rpc 'asset_exists' @{ type = 'material'; name = $image }).result
                $size = (Rpc 'gsc_eval' @{ code = 'if (isdefined(level.mapsize)) { mwx_result(level.mapsize) } else { mwx_result("undefined") }' }).result
                $live = $live -and $exists -and ($size -notmatch 'undefined')
                $detail += " loadscreen_exists=$exists mapsize=$size"
            }
            Check $map 'live' ([bool]$live) $detail
        }
        catch {
            Check $map 'live' $false "rpc: $($_.Exception.Message)"
        }
    }
}

# --- which maps ---------------------------------------------------------------------------
$maps = @()
if ($All -or $AllMaps) {
    $maps = @(Get-ChildItem $usermaps -Directory | Where-Object { Test-Path (Join-Path $_.FullName "$($_.Name).arena") } |
        ForEach-Object { $_.Name } | Sort-Object)
    if (-not $AllMaps) {
        # the AW ports are exactly the maps with an MPUI_<NAME> string (aw_map_strings.cpp)
        $stringsSrc = [IO.File]::ReadAllText((Join-Path $repo 'src\client\component\aw_map_strings.cpp'))
        $ports = @([regex]::Matches($stringsSrc, '"MPUI_([A-Z0-9_]+)"') | ForEach-Object { 'mp_' + $_.Groups[1].Value.ToLower() })
        $maps = @($maps | Where-Object { $ports -contains $_ })
    }
}
elseif ($Map) {
    $maps = @($Map)
}
else {
    throw 'give -Map <load name> or -All'
}

foreach ($m in $maps) { Test-Map $m }

# --- report -------------------------------------------------------------------------------
$failed = @($results | Where-Object { -not $_.ok })
foreach ($r in $results) {
    $state = if ($r.ok) { 'PASS' } else { 'FAIL' }
    Write-Host ("{0,-18} {1,-4} {2,-11} {3}" -f $r.map, $state, $r.check, $r.detail)
}
Write-Host ''
Write-Host ("{0} map(s), {1} check(s), {2} failed" -f $maps.Count, $results.Count, $failed.Count)

if ($Out) {
    $results | ConvertTo-Json -Depth 4 | Set-Content -Path $Out -Encoding UTF8
}
if ($Json) { $results | ConvertTo-Json -Depth 4 }

if ($failed.Count) { exit 1 }
