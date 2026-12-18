# streaks.ps1 - the killstreak-in-a-row driver (L11: mp_torqued crashed after ~8 streaks).
#
# Starts a test-mode client through the private-match lobby (the supported path), spawns in,
# grants the 13 hardpoints of H1's `_hardpoints.gsc` one after the other through the normal
# `_hardpoints::givehardpoint(name, level)` path and triggers each with actionslot 2, waiting
# between them. Reports in game / died / crash dump / the hardpoints that were triggered.
#
#   powershell -File tools\test\streaks.ps1 -Map mp_torqued -Runs 3 -StayS 30
#
# Everything stays on F: (logs in F:\hmw-workspace\tmp, results next to -Out).
param(
    [string]$Map = 'mp_torqued',
    [string]$Gametype = 'war',
    [int]$Port = 27099,
    [int]$NetPort = 27030,
    [int]$Runs = 3,
    [int]$WaitS = 8,
    [int]$StayS = 30,
    [string]$Out = '',
    [string]$GameDir = ''
)
$ErrorActionPreference = 'Stop'
if (-not $GameDir) {
    $paths = 'F:\hmw-workspace\paths.json'
    $GameDir = (Get-Content $paths -Raw | ConvertFrom-Json).games.mwr_hmw
}
$Exe = Join-Path $GameDir 'mwx.exe'
$tmp = 'F:\hmw-workspace\tmp'
New-Item -ItemType Directory -Force $tmp | Out-Null
if (-not $Out) { $Out = Join-Path $tmp "streaks-$Map.csv" }
$hardpoints = @(
    'radar_mp', 'counter_radar_mp', 'airdrop_marker_mp', 'airdrop_trap_mp', 'sentry_mp',
    'predator_mp', 'airstrike_mp', 'helicopter_mp', 'harrier_airstrike_mp', 'advanced_uav_mp',
    'stealth_airstrike_mp', 'ah6_mp', 'pavelow_mp'
)

function Rpc([string]$method, $params = @{}, [int]$timeout = 20) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 20 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec $timeout }
    catch { return $null }
}
function Click($params) {
    for ($try = 0; $try -lt 10; $try++) {
        $a = Rpc 'ui_click' $params 45
        if ($a -and $a.result -and $a.result.ok) { return $a.result }
        Start-Sleep -Milliseconds 800
    }
    return $null
}
function Wait-Menu([string]$name, [int]$seconds = 60) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if ($script:proc.HasExited) { return $false }
        $s = Rpc 'ui_snapshot' @{} 15
        if ($s -and $s.result -and $s.result.menu -eq $name) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}

. (Join-Path $PSScriptRoot 'crash-lib.ps1')
# CF4-A: a client that still owns the debug port would answer for the new one
if (@(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue).Count) {
    throw "debug port $Port is already in use (another client is running): close it or pass -Port"
}
$rows = @()
foreach ($run in 1..$Runs) {
    $log = Join-Path $tmp "streaks-$Map-$run.out.log"
    $err = Join-Path $tmp "streaks-$Map-$run.err.log"
    $before = @(Get-ChildItem (Join-Path $GameDir 'minidumps') -Filter '*.zip' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty Name)
    $result = [ordered]@{ run = $run; map = $Map; in_game = $false; granted = 0; triggered = 0
        died = $false; exit_code = $null; crash_dump = $null; errors = @() }
    $proc = Start-Process -FilePath $Exe -WorkingDirectory $GameDir -PassThru -RedirectStandardOutput $log -RedirectStandardError $err -ArgumentList @(
        '-mwx-test', '+set', 'mwx_test_mode', '1', '-debugport', "$Port", '+set', 'r_mode', '-1',
        '+set', 'r_customwidth', '1280', '+set', 'r_customheight', '720', '+set', 'net_port', "$NetPort")
    $script:proc = $proc
    try {
        $menu = $false
        for ($i = 0; $i -lt 180; $i++) {
            $s = Rpc 'status' @{} 5
            if ($s -and $s.result -and $s.result.main_menu) { $menu = $true; break }
            if ($proc.HasExited) { break }
            Start-Sleep -Seconds 1
        }
        if (-not $menu) { $result.errors += 'no main menu'; continue }
        Click @{ text = 'PLAY ONLINE'; expect_timeout_ms = 30000 } | Out-Null
        $null = Wait-Menu 'menu_xboxlive' 60
        Click @{ text = 'PRIVATE MATCH'; expect_menu = 'menu_xboxlive_privatelobby'; expect_timeout_ms = 30000 } | Out-Null
        $null = Wait-Menu 'menu_xboxlive_privatelobby' 60
        $null = Rpc 'set_dvar' @{ name = 'ui_mapname'; value = $Map }
        if ($Gametype) {
            $null = Rpc 'set_dvar' @{ name = 'ui_gametype'; value = $Gametype }
            $null = Rpc 'set_dvar' @{ name = 'g_gametype'; value = $Gametype }
        }
        Start-Sleep -Seconds 2
        Click @{ id = 'menu_xboxlive_privatelobby_button_0'; wait = $false } | Out-Null
        for ($i = 0; $i -lt 240; $i++) {
            if ($proc.HasExited) { break }
            $s = Rpc 'status' @{} 5
            if ($s -and $s.result -and $s.result.in_game) { $result.in_game = $true; break }
            Start-Sleep -Seconds 1
        }
        if ($result.in_game) {
            # team select -> class pick, so the player has a class and the streaks have a target
            Click @{ id = 'team_select_main_button_0'; expect_timeout_ms = 20000 } | Out-Null
            $snap = $null
            for ($k = 0; $k -lt 30; $k++) {
                $snap = (Rpc 'ui_snapshot' @{} 15).result
                if ($snap -and $snap.menu -eq 'class_select_main') { break }
                Start-Sleep -Seconds 1
            }
            if ($snap -and $snap.menu -eq 'class_select_main') {
                $btn = @($snap.elements | Where-Object { $_.id -match 'button_0$' -and $_.id -notmatch 'team_select' }) | Select-Object -First 1
                if ($btn) { Click @{ id = $btn.id; expect_timeout_ms = 20000 } | Out-Null }
            }
            Start-Sleep -Seconds 6
            $level = 1
            foreach ($hp in $hardpoints) {
                if ($proc.HasExited) { $result.died = $true; break }
                $code = "foreach (p in level.players) { if (isdefined(p)) { p thread maps\mp\gametypes\_hardpoints::givehardpoint(""$hp"", $level); } } mwx_result(""given $hp"");"
                $a = Rpc 'gsc_eval' @{ code = $code } 30
                if ($a -and $a.result -and $a.result.ok) { $result.granted++ } else { $result.errors += "give ${hp}: $($a.result.error)" }
                Start-Sleep -Seconds 2
                $null = Rpc 'input' @{ action = 'press'; command = '+actionslot 4'; ms = 200 } 10
                Start-Sleep -Seconds $WaitS
                $result.triggered++
                $level++
            }
            Start-Sleep -Seconds $StayS
            if ($proc.HasExited) { $result.died = $true }
        }
    } finally {
        # CF4-A: a client that is writing its dump has not exited yet
        if ($menu -and (Test-ClientCrashed $proc $GameDir $before { [bool](Rpc 'status' @{} 10) })) {
            $result.died = $true
            $null = $proc.WaitForExit(30000)
        }
        if (-not $proc.HasExited) { $null = Rpc 'command' @{ command = 'quit' } 5; if (-not $proc.WaitForExit(15000)) { try { $proc.Kill() } catch {} } }
        $result.exit_code = if ($proc.HasExited) { $proc.ExitCode } else { $null }
        Start-Sleep -Seconds 2
        $own = @(Get-OwnDumps $GameDir $proc.Id $before | Where-Object { -not $_.first_chance })
        if ($own.Count) {
            $result.died = $true
            $result.crash_dump = ($own[0].address + ' ' + $own[0].name + ' ' + (@($own[0].assets) -join ' ')).Trim()
        }
    }
    $row = [pscustomobject]$result
    $rows += $row
    $rows | Export-Csv -NoTypeInformation -Path $Out
    "run $run : in_game=$($row.in_game) granted=$($row.granted) triggered=$($row.triggered) died=$($row.died) crash=$($row.crash_dump) errors=$($row.errors.Count)"
}
$rows | Format-Table -AutoSize | Out-String
