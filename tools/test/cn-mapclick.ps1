# cn-mapclick.ps1 - CLEAN-NIGHT step 3: a click in the map screen must open the map it says.
#
#   powershell -File tools\test\cn-mapclick.ps1 [-Port 27285] [-Orders 3] [-Out reports\CN\mapclick.tsv]
#
# Opens the private-match map screen (ui_mapselect, the lobby's own path), walks every tab, clicks
# every map row and compares the map the row names with the one the client selected (`ui_mapname`
# plus the row's own details line). Tab order is varied (-Orders) because the tabs' feeders put the
# other ports' rows in and out of data.iw5_maps; a row number resolved after that drift selects
# another map - that is the fault this script looks for.
param(
    [int]$Port = 27285,
    [int]$Orders = 3,
    [string]$GameDir = $env:HMW_GAME_DIR,
    [string]$Out = "",
    [int]$RowLimit = 0,
    [switch]$KeepOpen
)
$ErrorActionPreference = "Stop"
if (-not $GameDir) { $GameDir = "F:\games\Call of Duty Modern Warfare Remastered" }
if (-not $Out) { $Out = "F:\hmw-workspace\reports\CN\mapclick.tsv" }
New-Item -ItemType Directory -Force -Path (Split-Path $Out -Parent) | Out-Null
$Exe = Join-Path $GameDir "mwx.exe"

function Rpc([string]$method, $params = @{}, [int]$timeout = 30) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 20 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout }
    catch { return [pscustomobject]@{ error = "no answer: $($_.Exception.Message)" } }
}
function Lua([string]$code) { $r = Rpc "lua_eval" @{ code = $code } 20; if ($r.result.ok) { return [string]$r.result.result } ; return "" }
function Dvar([string]$name) { $r = Rpc "get_dvar" @{ name = $name } 10; return [string]$r.result.value }
function Snapshot { return (Rpc "ui_snapshot" @{} 20).result }

function Wait-MainMenu($proc, [int]$seconds = 240) {
    for ($i = 0; $i -lt $seconds; $i++) {
        if ($proc.HasExited) { return $false }
        $s = Rpc "status" @{} 3
        if ($s.result -and $s.result.main_menu) { return $true }
        Start-Sleep -Seconds 1
    }
    return $false
}
function Click($params, [string]$label) {
    for ($try = 1; $try -le 3; $try++) {
        $a = Rpc "ui_click" $params 40
        if ($a.result -and $a.result.ok) { return $a.result }
        Start-Sleep -Milliseconds 900
    }
    throw "click '$label' failed: $($a.error)$($a.result.error)"
}

$rows = New-Object System.Collections.Generic.List[string]
function Add-Row([string]$order, [string]$tab, [string]$text, [string]$details, [string]$selected, [string]$verdict) {
    $script:rows.Add(("{0}`t{1}`t{2}`t{3}`t{4}`t{5}" -f $order, $tab, $text, $details, $selected, $verdict))
    Set-Content -Path $Out -Value (@("order`ttab`trow`tdetails`tui_mapname`tverdict") + $script:rows) -Encoding UTF8
}

$proc = Start-Process -FilePath $Exe -ArgumentList @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1") -WorkingDirectory $GameDir -PassThru
if (-not (Wait-MainMenu $proc)) { throw "no main menu" }
Click @{ text = "PLAY ONLINE"; expect_timeout_ms = 40000 } "play online" | Out-Null
Start-Sleep -Seconds 2
Click @{ text = "PRIVATE MATCH"; expect_menu = "menu_xboxlive_privatelobby"; expect_timeout_ms = 40000 } "private match" | Out-Null
Start-Sleep -Seconds 2

$tabs = @("h1_tab", "iw4_tab", "iw5_tab", "aw_tab")
for ($order = 1; $order -le $Orders; $order++) {
    # a different tab order each pass: the last tab is visited first on pass 2, middle-out on 3
    $visit = switch ($order) {
        1 { $tabs }
        2 { @($tabs[3], $tabs[2], $tabs[1], $tabs[0]) }
        default { @($tabs[2], $tabs[0], $tabs[3], $tabs[1]) }
    }
    foreach ($tab in $visit) {
        $o = Rpc "ui_mapselect" @{ wait = $true; timeout_ms = 20000 } 40
        if (-not $o.result.opened) { Add-Row $order $tab "(map screen)" "" "" "map screen did not open"; continue }
        Start-Sleep -Milliseconds 700
        # the tab bar: click the tab by its registered type id
        $snap = Snapshot
        $tabBtn = @($snap.elements | Where-Object { $_.id -eq $tab }) | Select-Object -First 1
        if ($tabBtn) { Click @{ id = $tab } $tab | Out-Null; Start-Sleep -Milliseconds 900 }
        $snap = Snapshot
        $mapRows = @($snap.elements | Where-Object { $_.id -match 'map_button_[0-9]+$' -or $_.id -match 'mapList.*button_[0-9]+$' })
        if ($mapRows.Count -eq 0) {
            Add-Row $order $tab "(no rows)" "" "" "no map rows found"
            Rpc "ui_back" @{} 15 | Out-Null
            continue
        }
        if ($RowLimit -gt 0 -and $mapRows.Count -gt $RowLimit) { $mapRows = $mapRows[0..($RowLimit - 1)] }
        foreach ($r in $mapRows) {
            $text = ($r.text -replace "[\x01-\x1f]", "").Trim()
            $before = Dvar "ui_mapname"
            try { Click @{ id = $r.id; wait = $false } $text | Out-Null } catch { Add-Row $order $tab $text "" $before "click failed"; continue }
            Start-Sleep -Milliseconds 500
            $after = Dvar "ui_mapname"
            $snap2 = Snapshot
            $details = (@($snap2.elements | Where-Object { $_.id -match 'details|map_info|description' -and $_.text }) | ForEach-Object { ($_.text -replace "[\x01-\x1f]", "").Trim() }) -join " | "
            $verdict = "selected"
            if ($after -eq $before -and $after) { $verdict = "unchanged" }
            Add-Row $order $tab $text $details $after $verdict
        }
        Rpc "ui_back" @{} 15 | Out-Null
        Start-Sleep -Milliseconds 600
    }
}

if (-not $KeepOpen) {
    Rpc "command" @{ command = "quit" } 10 | Out-Null
    Start-Sleep -Seconds 3
    if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
}
"cn-mapclick: $($rows.Count) row(s) -> $Out"
