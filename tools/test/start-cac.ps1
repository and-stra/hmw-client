# Start the test client (mwx-w1.exe by default) and open Create-a-Class custom slot 1.
param([string]$Exe = "mwx-w1.exe", [int]$Port = 27270, [string[]]$Extra = @())
$g = 'F:\games\Call of Duty Modern Warfare Remastered'
$sp = $PSScriptRoot
function Send-Rpc($m, $j, $t = 60) { & "$sp\rpc.ps1" $m $j $Port $t }
$pidFile = Join-Path $env:TEMP "mwx-w1-$Port.pid"
$old = Get-Content $pidFile -ErrorAction SilentlyContinue
if ($old) { $op = Get-Process -Id $old -ErrorAction SilentlyContinue; if ($op -and $op.Path -like "*\mwx-w1.exe") { Stop-Process -Id $old -Force; Start-Sleep 3 } }
$args = @('-mwx-test', '-debugport', "$Port", '+set', 'mwx_test_mode', '1') + $Extra
$p = Start-Process (Join-Path $g $Exe) -ArgumentList $args -WorkingDirectory $g -PassThru
$p.Id | Set-Content $pidFile
$ok = $false
for ($i = 0; $i -lt 200; $i++) {
    if ($p.HasExited) { throw "client exited ($($p.ExitCode))" }
    $st = Send-Rpc status '{}' 3
    if ($st -match '"main_menu":true') { $ok = $true; break }
    Start-Sleep 1
}
if (-not $ok) { throw "no main menu" }
Start-Sleep 2
Send-Rpc ui_click '{"text":"PLAY ONLINE","expect_menu":"menu_xboxlive","expect_timeout_ms":60000}' 90 | Out-Null
Start-Sleep 4
Send-Rpc ui_click '{"text":"CREATE A CLASS","expect_menu":"CacMenu","expect_timeout_ms":25000}' | Out-Null
Start-Sleep 3
$r = Send-Rpc ui_click '{"id":"cac_class_button_0","expect_menu":"CacLoadoutEditorMenu","expect_timeout_ms":25000}'
Start-Sleep 2
"pid $($p.Id): $r"
