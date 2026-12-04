# ZCHECK-2: the 13 attachments dropped from hmw_weapons must still resolve from HMW's zones.
# Starts the client, waits for the main menu, asks the debug RPC `asset_exists` for each
# attachment (type 38) and prints exists/default.
param(
    [int]$Port = 27290,
    [string]$GameDir = $env:HMW_GAME_DIR,
    [string]$Names = 'acog,akimbo,fmj,heartbeat,holo,reflex,silencerpistol,silencershotgun,silencersmg,silencersniper,tacknifeusp,thermal,xmag'
)
$ErrorActionPreference = 'Stop'
if (-not $GameDir) { throw "no game folder" }
$exe = Join-Path $GameDir 'mwx.exe'

function Rpc([string]$method, $params = @{}, [int]$timeout = 20) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 10 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec $timeout }
    catch { return [pscustomobject]@{ error = "no answer: $($_.Exception.Message)" } }
}

$p = Start-Process -FilePath $exe -ArgumentList @('-mwx-test', '-debugport', "$Port", '+set', 'mwx_test_mode', '1') -WorkingDirectory $GameDir -PassThru
$up = $false
for ($i = 0; $i -lt 240; $i++) {
    if ($p.HasExited) { break }
    $s = Rpc 'status' @{} 3
    if ($s.result -and $s.result.main_menu) { $up = $true; break }
    Start-Sleep -Seconds 1
}
if (-not $up) { "FAIL: no main menu (exited=$($p.HasExited))"; exit 1 }

$bad = 0
foreach ($n in ($Names -split ',')) {
    $r = Rpc 'asset_exists' @{ type = 38; name = $n.Trim() } 10
    $exists = if ($r.result) { $r.result.exists } else { $null }
    $default = if ($r.result) { $r.result.default } else { $null }
    $ok = ($exists -eq $true -and $default -ne $true)
    if (-not $ok) { $bad++ }
    "{0,-8} {1,-18} exists={2} default={3}" -f $(if ($ok) { 'OK' } else { 'MISSING' }), $n.Trim(), $exists, $default
}
Rpc 'command' @{ command = 'quit' } 10 | Out-Null
Start-Sleep -Seconds 3
if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
if ($bad -eq 0) { "PASS: all 13 dropped attachments resolve"; exit 0 }
"FAIL: $bad attachment(s) missing"; exit 1
