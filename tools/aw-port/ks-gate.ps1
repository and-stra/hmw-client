# Killstreak gate for a map (AW maps plan, A2/A4): call every registered streak once in a running match
# and report script errors / a dead client per streak. Needs a client with the debug server
# (-mwx-test -debugport <port>) in a match with the player spawned (bots optional).
#
#   powershell -File tools\aw-port\ks-gate.ps1 [-Port 27099] [-Out report.json] [-ShotDir dir]
#
# The streaks are called through HMW's registry (level.killstreakFuncs[<name>], filled by
# _hardpoints / _helicopter / h2_killstreaks init), so nothing has to be linked from the console.
# Streaks that ask for a location get a "confirm_location" at the map centre; the airdrop markers
# need a thrown marker grenade and are reported as "manual".
param(
    [int]$Port = 27099,
    [string]$Out = "",
    [string]$ShotDir = "",
    [int]$WaitSeconds = 14,
    [string[]]$Only = @()
)
$ErrorActionPreference = "Stop"

function Rpc([string]$m, $p, [int]$t = 60) {
    $b = @{ method = $m; params = $p } | ConvertTo-Json -Compress -Depth 6
    Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $b -ContentType 'application/json' -TimeoutSec $t
}
function Gsc([string]$code) { (Rpc "gsc_eval" @{ code = $code }).result }

$streaks = @(
    @{ name = 'radar_mp' }, @{ name = 'counter_radar_mp' }, @{ name = 'advanced_uav_mp' },
    @{ name = 'airstrike_mp'; locate = $true }, @{ name = 'stealth_airstrike_mp'; locate = $true },
    @{ name = 'harrier_airstrike_mp'; locate = $true },
    @{ name = 'predator_mp' }, @{ name = 'reaper_mp' }, @{ name = 'helicopter_mp' }, @{ name = 'pavelow_mp' },
    @{ name = 'chopper_gunner_mp' }, @{ name = 'ac130_mp' }, @{ name = 'emp_mp' },
    @{ name = 'airdrop_marker_mp'; manual = $true }, @{ name = 'airdrop_mega_marker_mp'; manual = $true },
    @{ name = 'airdrop_trap_mp'; manual = $true }
)
$Only = @($Only | ForEach-Object { $_.Split(',') } | Where-Object { $_ })
if ($Only.Count) { $streaks = @($streaks | Where-Object { $Only -contains $_.name }) }
$map = (Rpc "status" @{}).result.map
$rows = @()
foreach ($s in $streaks) {
    $k = $s.name
    if ($s.manual) { $rows += [pscustomobject]@{ streak = $k; result = "manual"; errors = @() }; continue }
    $has = Gsc ('mwx_result(isdefined(level.killstreakfuncs["' + $k + '"]));')
    if ("$($has.result)" -ne "1") { $rows += [pscustomobject]@{ streak = $k; result = "not registered"; errors = @() }; continue }
    $cursor = (Rpc "events" @{ since = 0; limit = 1 }).result.cursor
    $null = Gsc ('p = level.players[0]; p.health = 100000; p thread [[level.killstreakfuncs["' + $k + '"]]](0); mwx_result(1);')
    if ($s.locate) {
        Start-Sleep -Milliseconds 1500
        $null = Gsc 'p = level.players[0]; c = level.mapcenter; if (!isdefined(c)) c = p.origin; p notify("confirm_location", c, 0); mwx_result(1);'
    }
    Start-Sleep -Seconds ([Math]::Max(4, $WaitSeconds / 2))
    if ($ShotDir) { $null = Rpc "screenshot" @{ path = ((Join-Path $ShotDir "$map-$k.png") -replace '\\', '/') } 60 }
    Start-Sleep -Seconds ([Math]::Max(2, $WaitSeconds / 2))
    $alive = $true
    try { $null = Rpc "status" @{} 10 } catch { $alive = $false }
    $errs = @()
    if ($alive) {
        $ev = (Rpc "events" @{ since = $cursor }).result.events
        $errs = @($ev | Where-Object { $_.type -in @('script_error', 'console_error') } | ForEach-Object { $_.data.text } | Select-Object -First 5)
    }
    $result = if (-not $alive) { "CLIENT DEAD" } elseif ($errs.Count) { "errors" } else { "ok" }
    $rows += [pscustomobject]@{ streak = $k; result = $result; errors = $errs }
    "{0,-24} {1}" -f $k, $result
    if (-not $alive) { break }
    # end what the streak left running on the player (remote views, helicopters keep flying)
    $null = Gsc 'p = level.players[0]; p notify("stopped_using_remote"); p notify("end_remote"); mwx_result(1);'
}
if ($Out) { @{ map = $map; streaks = $rows } | ConvertTo-Json -Depth 5 | Set-Content $Out -Encoding utf8 }
$bad = @($rows | Where-Object { $_.result -in @('errors', 'CLIENT DEAD') })
"ks-gate $map : $(@($rows | Where-Object result -eq 'ok').Count) ok, $($bad.Count) bad, $(@($rows | Where-Object result -eq 'manual').Count) manual"
if ($bad.Count) { exit 1 }
