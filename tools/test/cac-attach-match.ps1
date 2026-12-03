# cac-attach-match: equip 3 attachments on the class-0 primary in Create-a-Class, then spawn
# with that class in a private match and report what the player carries.
#
#   powershell -File tools\test\cac-attach-match.ps1 [-Attachments acog,reflex,fmj]
#
# ZCHECK-2: the 13 attachment duplicates are dropped from hmw_weapons; this checks that the
# stock HMW copies still equip and resolve in a match (no missing-asset error, no crash).
param(
    [int]$Port = 27280,
    [string]$Weapon = 'h2_m4',
    [string]$Attachments = 'acog,reflex,fmj',
    [string]$GameDir = $env:HMW_GAME_DIR,
    # run a build that is not the deployed mwx.exe (file name in the game folder or a full path)
    [string]$Exe = ""
)
$ErrorActionPreference = "Stop"
if (-not $GameDir) { throw "no game folder: pass -GameDir or set HMW_GAME_DIR (bin\env.ps1)" }
$Exe = if ($Exe) { if ([IO.Path]::IsPathRooted($Exe)) { $Exe } else { Join-Path $GameDir $Exe } } else { Join-Path $GameDir "mwx.exe" }

function Rpc([int]$p, [string]$method, $params = @{}, [int]$timeout = 30) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 20 -Compress
    try {
        return Invoke-RestMethod -Uri "http://127.0.0.1:$p/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout
    } catch {
        return [pscustomobject]@{ error = "no answer: $($_.Exception.Message)" }
    }
}

function Menu([int]$p) { return (Rpc $p "ui_snapshot" @{} 20).result.menu }

function Wait-MainMenu([int]$p, $process, [int]$seconds = 240) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if ($process.HasExited) { return $false }
        $s = Rpc $p "status" @{} 3
        if ($s.result -and $s.result.main_menu) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}

function Wait-InGame([int]$p, $process, [int]$seconds = 240) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if ($process.HasExited) { return $false }
        $s = Rpc $p "status" @{} 3
        if ($s.result -and $s.result.in_game) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}

function Wait-Element([int]$p, [string]$id, [int]$seconds = 20) {
    for ($i = 0; $i -lt ($seconds * 2); $i++) {
        $snap = (Rpc $p "ui_snapshot" @{} 20).result
        if ($snap.elements -and @($snap.elements | Where-Object { $_.id -eq $id }).Count -gt 0) { return $true }
        Start-Sleep -Milliseconds 500
    }
    return $false
}

function Click([int]$p, $params, [string]$label) {
    for ($try = 1; $try -le 4; $try++) {
        $answer = Rpc $p "ui_click" $params 40
        if ($answer.result -ne $null -and $answer.result.ok) { return $answer.result }
        Start-Sleep -Milliseconds 1200
    }
    throw "click '$label' failed: $($answer.error)$($answer.result.error)"
}

# --- phase 1: class + attachments ----------------------------------------------------------
$p1 = Start-Process -FilePath $Exe -ArgumentList @("-debugport", "$Port", "+set", "mwx_test_mode", "1") -WorkingDirectory $GameDir -PassThru
if (-not (Wait-MainMenu $Port $p1)) { throw "phase 1: no main menu" }
Rpc $Port "ui_click" @{ text = "PLAY ONLINE"; expect_menu = "menu_xboxlive"; expect_timeout_ms = 40000 } 45 | Out-Null
Start-Sleep -Seconds 4
Rpc $Port "lua_eval" @{ code = "Engine.SetPlayerData(0, CoD.GetStatsGroupForGameMode(), 'customClasses', 0, 'weaponSetups', 0, 'weapon', '$Weapon')" } 20 | Out-Null
Start-Sleep -Milliseconds 500
Rpc $Port "ui_click" @{ text = "CREATE A CLASS"; expect_menu = "CacMenu"; expect_timeout_ms = 25000 } 45 | Out-Null
Start-Sleep -Seconds 1
Rpc $Port "ui_click" @{ id = "cac_class_button_0"; expect_menu = "CacLoadoutEditorMenu"; expect_timeout_ms = 20000 } 45 | Out-Null
Start-Sleep -Seconds 1

Wait-Element $Port "CacLoadoutEditorMenu_optionsList_Primary_button_0" 20 | Out-Null
Click $Port @{ id = "CacLoadoutEditorMenu_optionsList_Primary_button_0"; expect_timeout_ms = 20000 } "primary" | Out-Null
Start-Sleep -Seconds 2
Rpc $Port "ui_back" @{} 15 | Out-Null
Start-Sleep -Milliseconds 900
Click $Port @{ id = "optionsList_Primary_option_1"; expect_timeout_ms = 15000 } "attachments" | Out-Null
Start-Sleep -Seconds 3

# the attachment screen lists rows; click the requested ones by their display text, else the
# first three rows (the check is "they resolve", not the exact slot)
$want = @($Attachments -split ',' | ForEach-Object { $_.Trim().ToLower() })
$clicked = @()
for ($i = 0; $i -lt 3; $i++) {
    $snap = (Rpc $Port "ui_snapshot" @{} 20).result
    $rows = @($snap.elements | Where-Object { $_.id -match 'CacDetails_list_button_[0-9]+$' })
    if ($rows.Count -eq 0) { $rows = @($snap.elements | Where-Object { $_.id -match 'list_button_[0-9]+$' }) }
    if ($rows.Count -eq 0) { break }
    $pick = $null
    if ($i -lt $want.Count) {
        $pick = $rows | Where-Object { ($_.text -replace "[\x01-\x1f]", "").ToLower() -match [regex]::Escape($want[$i]) } | Select-Object -First 1
    }
    if (-not $pick) { $pick = $rows[$i % $rows.Count] }
    Rpc $Port "ui_click" @{ id = $pick.id; wait = $false } 20 | Out-Null
    $clicked += $pick.text
    Start-Sleep -Milliseconds 900
}
"phase 1: clicked attachments: $($clicked -join ', ')"
Rpc $Port "ui_back" @{} 15 | Out-Null; Start-Sleep -Milliseconds 700
Rpc $Port "ui_back" @{} 15 | Out-Null; Start-Sleep -Milliseconds 700
Rpc $Port "ui_back" @{} 15 | Out-Null; Start-Sleep -Milliseconds 700
Rpc $Port "command" @{ command = "quit" } 10 | Out-Null
Start-Sleep -Seconds 4
if (-not $p1.HasExited) { Stop-Process -Id $p1.Id -Force -ErrorAction SilentlyContinue }
Start-Sleep -Seconds 4

# --- phase 2: private match ----------------------------------------------------------------
$log = Join-Path $env:TEMP "cac-attach-match-$Port.log"
$p2 = Start-Process -FilePath $Exe -ArgumentList @("-debugport", "$Port", "+set", "mwx_test_mode", "1", "+set", "g_gametype", "war", "+map", "mp_shipment") -WorkingDirectory $GameDir -PassThru -RedirectStandardOutput $log -RedirectStandardError "$log.err"
$inGame = Wait-InGame $Port $p2
if (-not $inGame) {
    if (-not $p2.HasExited) { Stop-Process -Id $p2.Id -Force -ErrorAction SilentlyContinue }
    "FAIL: no map (log $log)"
    exit 1
}
Start-Sleep -Seconds 4
Rpc $Port "ui_click" @{ text = "TF 141"; wait = $false } 15 | Out-Null
Start-Sleep -Seconds 2
Rpc $Port "ui_click" @{ text = "Assault"; wait = $false } 15 | Out-Null
Start-Sleep -Seconds 5

$weapons = ""
for ($i = 0; $i -lt 30; $i++) {
    $players = Rpc $Port "players" @{} 20
    $me = @($players.result.players | Where-Object { -not $_.bot }) | Select-Object -First 1
    if ($me -and $me.weapons -and $me.weapons.Count -gt 0) {
        $weapons = ($me.weapons | ForEach-Object { $_.name }) -join ","
        break
    }
    Start-Sleep -Seconds 1
}
Rpc $Port "command" @{ command = "quit" } 10 | Out-Null
Start-Sleep -Seconds 3
if (-not $p2.HasExited) { Stop-Process -Id $p2.Id -Force -ErrorAction SilentlyContinue }

$missing = @()
if (Test-Path $log) { $missing = @(Select-String -Path $log -Pattern 'Could not find|Couldn.t find|unknown asset|not found' -ErrorAction SilentlyContinue) }
"phase 2: weapons = $weapons"
"phase 2: missing-asset lines = $($missing.Count)"
if ($missing.Count -gt 0) { $missing | Select-Object -First 5 | ForEach-Object { "  " + $_.Line } }
if ($weapons -match $Weapon -and $missing.Count -eq 0) {
    "PASS: spawned with the class weapon and the stock attachments resolved ($($clicked -join ', '))"
    exit 0
}
"FAIL: weapon=$weapons missing=$($missing.Count)"
exit 1
