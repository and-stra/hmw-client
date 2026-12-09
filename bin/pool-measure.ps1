#Requires -Version 5.1
<#
    pool-measure - material pool use at the menu and after every map (PT-FIX-3 step 1)

    Starts one client per row (fresh) or one client that loads map A and then map B (-After), reads
    the engine's material pool through the debug RPC `asset_pool` (fastfiles::enum_assets, the same
    count the "Exceeded limit" check uses) and writes a table.

        powershell -File bin\pool-measure.ps1                       # menu + every select-list map, fresh
        powershell -File bin\pool-measure.ps1 -After                # after another map (mp_crash -> X)
        powershell -File bin\pool-measure.ps1 -Maps mp_crash,mp_backlot -Out reports\pool.tsv

    The select list = the arena maps (mp/basemaps.arena) + the installed AW usermaps.
#>
[CmdletBinding()]
param(
    [string]$ClientDir = 'F:\hmw-client-pt',
    [string]$GameDir = '',
    [string[]]$Maps = @(),
    [switch]$After,
    [string]$First = 'mp_crash',
    [string]$Out = 'F:\hmw-workspace\reports\pool-measure.tsv',
    [int]$Port = 27099,
    [int]$NetPort = 27031,
    [int]$WaitSeconds = 180
)

$ErrorActionPreference = 'Stop'

if (-not $GameDir) {
    $paths = Get-Content 'F:\hmw-workspace\paths.json' -Raw | ConvertFrom-Json
    $GameDir = $paths.games.mwr_hmw
}
$exe = Join-Path $GameDir 'mwx.exe'

function Invoke-Rpc([string]$method, $params, [int]$timeout = 30) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Compress -Depth 6
    return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec $timeout
}
function Status { try { return (Invoke-Rpc 'status' @{} 10).result } catch { return $null } }
function Pool { return (Invoke-Rpc 'asset_pool' @{ type = 8 } 30).result }
function Say($t) { Write-Host "[pool] $t" }

function Start-Game([string]$map) {
    $args = @('-debugport', "$Port", '+set', 'net_port', "$NetPort", '-mwx-test', '+set', 'mwx_test_mode', '1',
        '+set', 'sv_bots', '0', '+set', 'g_gametype', 'war')
    if ($map) { $args += @('+map', $map) }
    return Start-Process -FilePath $exe -WorkingDirectory $GameDir -ArgumentList $args -PassThru
}
function Wait-Map([string]$map, [int]$seconds = 180) {
    for ($i = 0; $i -lt $seconds; $i += 3) {
        Start-Sleep -Seconds 3
        $st = Status
        if ($st -and $st.in_game -and $st.map -eq $map) { return $true }
    }
    return $false
}
function Stop-Game($p) {
    if ($p) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 4
}

# --- the select list: arena maps + installed AW usermaps
function Get-SelectMaps {
    $list = New-Object System.Collections.Generic.List[string]
    $arena = Join-Path $GameDir 'dump\assets\mp\basemaps.arena'
    if (Test-Path $arena) {
        foreach ($m in [regex]::Matches((Get-Content $arena -Raw), 'map\s+"([^"]+)"')) {
            if (-not $list.Contains($m.Groups[1].Value)) { $list.Add($m.Groups[1].Value) }
        }
    }
    $aw = @('mp_refraction', 'mp_dam', 'mp_lab2', 'mp_spark', 'mp_climate_3', 'mp_comeback', 'mp_sector17',
        'mp_lost', 'mp_laser2', 'mp_detroit', 'mp_torqued', 'mp_fracture', 'mp_greenband', 'mp_levity',
        'mp_instinct', 'mp_kremlin', 'mp_lair', 'mp_bigben2', 'mp_perplex_1', 'mp_liberty', 'mp_recovery',
        'mp_venus', 'mp_prison', 'mp_clowntown3', 'mp_blackbox', 'mp_highrise2', 'mp_solar', 'mp_seoul2',
        'mp_terrace', 'mp_urban')
    foreach ($m in $aw) {
        if ((Test-Path (Join-Path $GameDir "hmw-usermaps\$m\$m.ff")) -and -not $list.Contains($m)) { $list.Add($m) }
    }
    return $list
}

$rows = New-Object System.Collections.Generic.List[object]

# menu row (startup zones only)
Say 'menu ...'
$p = Start-Game ''
$ok = $false
for ($i = 0; $i -lt 40; $i++) { Start-Sleep -Seconds 3; $st = Status; if ($st -and $st.main_menu) { $ok = $true; break } }
$pool = if ($ok) { Pool } else { $null }
$rows.Add([pscustomobject]@{ map = '(menu)'; loaded = $ok; count = $pool.count; size = $pool.size; free = ($pool.size - $pool.count) })
Say ("menu: {0} / {1} ({2} free)" -f $pool.count, $pool.size, ($pool.size - $pool.count))
Stop-Game $p

if ($Maps) { $Maps = @($Maps | ForEach-Object { $_ -split ',' } | Where-Object { $_ }) }
if (-not $Maps -or $Maps.Count -eq 0) { $Maps = @(Get-SelectMaps) }
Say ("{0} map(s), {1}" -f $Maps.Count, $(if ($After) { "after $First" } else { 'fresh client each' }))

foreach ($m in $Maps) {
    $p = $null
    $loaded = $false
    if ($After) {
        $p = Start-Game $First
        if (Wait-Map $First $WaitSeconds) {
            try { Invoke-Rpc 'command' @{ command = "map $m" } 20 | Out-Null } catch {}
            $loaded = Wait-Map $m $WaitSeconds
        }
    } else {
        $p = Start-Game $m
        $loaded = Wait-Map $m $WaitSeconds
    }
    $pool = $null
    if ($loaded) { try { $pool = Pool } catch {} }
    $count = if ($pool) { $pool.count } else { -1 }
    $size = if ($pool) { $pool.size } else { 17536 }
    $rows.Add([pscustomobject]@{ map = $m; loaded = $loaded; count = $count; size = $size; free = ($size - $count) })
    Say ("{0}: {1} {2} / {3} ({4} free)" -f $m, $(if ($loaded) { 'ok' } else { 'FAILED' }), $count, $size, ($size - $count))
    Stop-Game $p
}

$rows | ForEach-Object { "{0}`t{1}`t{2}`t{3}`t{4}" -f $_.map, $_.loaded, $_.count, $_.size, $_.free } |
    Set-Content -Path $Out -Encoding ASCII
Say "wrote $Out"

