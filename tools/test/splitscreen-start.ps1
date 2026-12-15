# PT-FIX-2: splitscreen start check (docs\architecture\splitscreen.md). Starts a client in the frontend,
# reads the memory gate (mwx_ss_min_commit, default 12 GB), clicks SPLITSCREEN and reports whether the
# guest process starts; repeats with mwx_ss_min_commit 0 and the synthetic pad (mwx_ss_test_pad2 1).
param([int]$Port = 27099, [string]$GameDir = "F:\games\Call of Duty Modern Warfare Remastered",
      [string]$Out = "F:\hmw-workspace\reports\PTFIX2\splitscreen.md")
$ErrorActionPreference = "Stop"

function Rpc($method, $params, [int]$timeout = 30) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Compress -Depth 6
    return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout
}
function Count-Mwx { return @(Get-Process mwx -ErrorAction SilentlyContinue).Count }

$log = New-Object System.Collections.Generic.List[string]
function Line($t) { $log.Add($t); Write-Host $t }

$exe = Join-Path $GameDir "mwx.exe"
$p = Start-Process -FilePath $exe -WorkingDirectory $GameDir -PassThru -ArgumentList @(
    '-debugport', "$Port", '+set', 'net_port', '27031', '-mwx-test', '+set', 'mwx_test_mode', '1')
for ($i = 0; $i -lt 40; $i++) {
    Start-Sleep -Seconds 3
    try { $st = (Rpc 'status' @{} 8).result; if ($st.main_menu) { break } } catch {}
}
Line ("client pid {0}; main menu {1}" -f $p.Id, $st.main_menu)
$minCommit = (Rpc 'get_dvar' @{ name = 'mwx_ss_min_commit' } 10).result.value
$freeCommit = (Get-CimInstance Win32_OperatingSystem).FreeVirtualMemory / 1MB
Line ("mwx_ss_min_commit = {0} GB; free commit now {1:N1} GB" -f $minCommit, $freeCommit)

function Click-Split {
    $snap = (Rpc 'ui_snapshot' @{} 20).result
    $el = $snap.elements | Where-Object { $_.text -and (($_.text -replace "[\x01-\x1f]", '').Trim() -match 'SPLITSCREEN') } | Select-Object -First 1
    if (-not $el) { return $false }
    Rpc 'ui_click' @{ id = $el.id; wait = $false } 20 | Out-Null
    return $true
}

$before = Count-Mwx
$clicked = Click-Split
Start-Sleep -Seconds 12
$after = Count-Mwx
Line ("default settings: clicked={0}; mwx processes {1} -> {2}; mwx_ss_state='{3}'" -f `
    $clicked, $before, $after, (Rpc 'get_dvar' @{ name = 'mwx_ss_state' } 10).result.value)
Rpc 'screenshot' @{ path = (Join-Path (Split-Path $Out) 'splitscreen-default.png'); scale = 0.5 } 30 | Out-Null

# the memory gate off + the synthetic second pad
Rpc 'set_dvar' @{ name = 'mwx_ss_min_commit'; value = '0' } 10 | Out-Null
Rpc 'set_dvar' @{ name = 'mwx_ss_test_pad2'; value = '1' } 10 | Out-Null
$before2 = Count-Mwx
$clicked2 = Click-Split
Start-Sleep -Seconds 20
$after2 = Count-Mwx
Line ("min_commit 0 + synthetic pad: clicked={0}; mwx processes {1} -> {2}; state='{3}' role='{4}'" -f `
    $clicked2, $before2, $after2, (Rpc 'get_dvar' @{ name = 'mwx_ss_state' } 10).result.value,
    (Rpc 'get_dvar' @{ name = 'mwx_ss_role' } 10).result.value)
Rpc 'screenshot' @{ path = (Join-Path (Split-Path $Out) 'splitscreen-guest.png'); scale = 0.5 } 30 | Out-Null

Line ("p2 profile dir exists: {0}" -f (Test-Path (Join-Path $GameDir 'mwx-ss\p2')))
$log | Set-Content -Path $Out -Encoding UTF8
Write-Host "wrote $Out"
