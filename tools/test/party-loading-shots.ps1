# QUEUE-19 part 6 (N11/N22): party-mode loading screen shots.
#
# Starts a client, sets a party mode (slasher / ph / mprops / rpg) and starts a map, then takes
# one screenshot per second while the loading screen runs. The engine's loading screen translates
# the gametype table entry directly (not UI_GetGameTypeDisplayName), which is what gamemodes.cpp
# patches while a party mode is active.
#
#   powershell -File tools\test\party-loading-shots.ps1 -Gametype slasher -Tag slasher
#   powershell -File tools\test\party-loading-shots.ps1 -Gametype war -Tag tdm
param(
    [string]$Gametype = "slasher",
    [string]$Tag = "",
    [int]$Port = 27620,
    [int]$Shots = 14,
    [string]$Map = "mp_crash",
    [string]$ShotDir = "",
    [string]$GameDir = $env:HMW_GAME_DIR
)

$ErrorActionPreference = 'Stop'
if (-not $GameDir) { throw "no game folder: pass -GameDir or set HMW_GAME_DIR (bin\env.ps1)" }
if (-not $Tag) { $Tag = $Gametype }
if (-not $ShotDir) { $ShotDir = Join-Path (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)) '..\hmw-workspace\reports\q19-shots' }
New-Item -ItemType Directory -Force -Path $ShotDir | Out-Null
$Exe = Join-Path $GameDir 'mwx.exe'

function Rpc([string]$method, $params = @{}, [int]$timeout = 20) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 20 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec $timeout }
    catch { return $null }
}

$log = Join-Path $env:TEMP "party-loading-$Tag-$Port.log"
$err = Join-Path $env:TEMP "party-loading-$Tag-$Port.err.log"
$process = Start-Process -FilePath $Exe -ArgumentList @('-mwx-test', '-memoryfix', '-debugport', "$Port") `
    -WorkingDirectory $GameDir -PassThru -RedirectStandardOutput $log -RedirectStandardError $err
Write-Host "client pid=$($process.Id) gametype=$Gametype"

$up = $false
for ($i = 0; $i -lt 240; $i++) {
    if ($process.HasExited) { throw "client exited ($($process.ExitCode))" }
    $s = Rpc 'status' @{} 3
    if ($s.result -and $s.result.main_menu) { $up = $true; break }
    Start-Sleep -Seconds 1
}
if (-not $up) { throw 'no main menu' }
Write-Host "main menu after $($i)s"

Rpc 'set_dvar' @{ name = 'g_gametype'; value = $Gametype } 5 | Out-Null
Rpc 'set_dvar' @{ name = 'ui_gametype'; value = $Gametype } 5 | Out-Null
if ($Gametype -ne 'war') { Rpc 'set_dvar' @{ name = 'mwx_gamemode'; value = $Gametype } 5 | Out-Null }
Rpc 'set_dvar' @{ name = 'ui_mapname'; value = $Map } 5 | Out-Null
Rpc 'command' @{ command = "map $Map" } 10 | Out-Null

$texts = New-Object System.Collections.Generic.List[string]
for ($i = 1; $i -le $Shots; $i++) {
    $shot = Join-Path $ShotDir ("loading-{0}-{1:D2}.png" -f $Tag, $i)
    Rpc 'screenshot' @{ path = $shot } 20 | Out-Null
    $snap = Rpc 'ui_snapshot' @{} 10
    $text = ''
    if ($snap.result -and $snap.result.elements) {
        $text = (@($snap.result.elements | Where-Object { $_.text -and $_.visible } | ForEach-Object { $_.text } |
            ForEach-Object { $_ -replace '[\x01-\x1f]', '' } | Select-Object -Unique) -join ' | ')
    }
    $texts.Add($text)
    $st = Rpc 'status' @{} 3
    $state = if ($st.result) { "in_game=$($st.result.in_game) map=$($st.result.map)" } else { '?' }
    Write-Host ("shot {0}: {1} text={2}" -f $i, $state, $text.Substring(0, [Math]::Min(160, $text.Length)))
    Start-Sleep -Milliseconds 900
}

if (-not $process.HasExited) {
    Rpc 'command' @{ command = 'quit' } 5 | Out-Null
    if (-not $process.WaitForExit(10000)) { try { $process.Kill() } catch {} }
}
Write-Host "shots in $ShotDir"
