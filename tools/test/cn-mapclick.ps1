# cn-mapclick.ps1 - CLEAN-NIGHT step 3: a click in the map screen must select the map it names.
#
#   powershell -File tools\test\cn-mapclick.ps1 [-Orders 2] [-TabLimit 0] [-Out reports\CN\mapclick.tsv]
#
# Opens the private lobby the user's way (PLAY ONLINE -> PRIVATE MATCH -> GAME SETUP -> MAPS), then
# for every tab (MWR/MW2/MW3/AW, in -Orders different orders) clicks every map row and compares
#   - the map the row names (the data.iw5_maps entry whose localized name is the row's text), with
#   - the map the client selected (`ui_mapname` dvar).
# A row that selects another map is the fault this looks for (the tabs' feeders put the other
# ports' rows in and out of data.iw5_maps while HMW's own feeder runs, so a stored row number can
# point at another map).
param(
    [int]$Port = 27360,
    [int]$Orders = 2,
    [int]$TabLimit = 0,
    [string]$GameDir = "F:\games\Call of Duty Modern Warfare Remastered",
    [string]$Out = "F:\hmw-workspace\reports\CN\mapclick.tsv",
    [switch]$KeepOpen
)
$ErrorActionPreference = "Stop"
$Exe = Join-Path $GameDir "mwx.exe"
New-Item -ItemType Directory -Force -Path (Split-Path $Out -Parent) | Out-Null

function Rpc([string]$method, $params = @{}, [int]$timeout = 25) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 20 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout }
    catch { return [pscustomobject]@{ error = "no answer: $($_.Exception.Message)" } }
}
function Lua([string]$code) { $r = Rpc "lua_eval" @{ code = $code } 20; if ($r.result -and $r.result.ok) { return [string]$r.result.result }; return "" }
function Dvar([string]$name) { $r = Rpc "get_dvar" @{ name = $name } 10; return [string]$r.result.value }
function Snapshot { return (Rpc "ui_snapshot" @{} 20).result }
function Wait-Menu([string]$want, [int]$seconds = 40) {
    for ($i = 0; $i -lt $seconds; $i++) { if ((Snapshot).menu -eq $want) { return $true }; Start-Sleep -Seconds 1 }
    return $false
}
function Click($params, [string]$label) {
    for ($try = 1; $try -le 3; $try++) {
        $a = Rpc "ui_click" $params 40
        if ($a.result -and $a.result.ok) { return $a.result }
        Start-Sleep -Milliseconds 800
    }
    return $null
}

$rows = New-Object System.Collections.Generic.List[string]
function Add-Row([string]$order, [string]$tab, [string]$text, [string]$expected, [string]$selected, [string]$verdict) {
    $rows.Add(("{0}`t{1}`t{2}`t{3}`t{4}`t{5}" -f $order, $tab, $text, $expected, $selected, $verdict))
    Set-Content -Path $Out -Value (@("order`ttab`trow`texpected`tselected`tverdict") + $rows) -Encoding UTF8
}

$proc = Start-Process -FilePath $Exe -ArgumentList @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1") -WorkingDirectory $GameDir -PassThru
$ok = $false
for ($i = 0; $i -lt 180; $i++) { if ($proc.HasExited) { break }; $s = Rpc "status" @{} 3; if ($s.result -and $s.result.main_menu) { $ok = $true; break }; Start-Sleep -Seconds 1 }
if (-not $ok) { throw "no main menu" }
$snap = Snapshot
if (($snap.open_menus -join ",") -match "controllerremoved") { Click @{ id = "exit_button_id"; wait = $false } "popup" | Out-Null; Start-Sleep -Seconds 1 }

Click @{ id = "mp_main_menu_play_online"; wait = $false } "play online" | Out-Null
if (-not (Wait-Menu "menu_xboxlive" 40)) { throw "no lobby menu" }
Click @{ text = "PRIVATE MATCH"; wait = $false } "private match" | Out-Null
if (-not (Wait-Menu "menu_xboxlive_privatelobby" 40)) { throw "no private lobby" }
Click @{ id = "menu_xboxlive_privatelobby_button_1"; wait = $false } "game setup" | Out-Null
if (-not (Wait-Menu "gamesetup_menu_main" 40)) { throw "no game setup menu" }

$tabs = @("MWR (2016)", "MW2 (2009)", "MW3 (2011)", "AW (2014)")
# a click on a map row selects the map and returns to the lobby, so every row needs the way back
function Open-Maps {
    $m = (Snapshot).menu
    if ($m -eq "mapsetup_menu_main") { return $true }
    if ($m -eq "menu_xboxlive_privatelobby") {
        Click @{ id = "menu_xboxlive_privatelobby_button_1"; wait = $false } "game setup" | Out-Null
        if (-not (Wait-Menu "gamesetup_menu_main" 30)) { return $false }
    }
    if ((Snapshot).menu -eq "gamesetup_menu_main") {
        Click @{ id = "gamesetup_menu_main_button_0"; wait = $false } "maps" | Out-Null
    }
    return (Wait-Menu "mapsetup_menu_main" 30)
}

for ($order = 1; $order -le $Orders; $order++) {
    $visit = switch ($order) {
        1 { $tabs }
        2 { @($tabs[3], $tabs[2], $tabs[1], $tabs[0]) }
        default { @($tabs[2], $tabs[0], $tabs[3], $tabs[1]) }
    }
    foreach ($tab in $visit) {
        if (-not (Open-Maps)) { Add-Row $order $tab "(screen)" "" "" "map screen did not open"; continue }
        $snap = Snapshot
        $tabEl = @($snap.elements | Where-Object { $_.id -eq "MFTabHeader" -and (($_.text -replace "[\x01-\x1f]", "").Trim() -eq $tab) }) | Select-Object -First 1
        if (-not $tabEl) { Add-Row $order $tab "(tab)" "" "" "tab not in the bar"; continue }
        Click @{ text = $tab; wait = $false } $tab | Out-Null
        Start-Sleep -Seconds 2
        $snap = Snapshot
        $mapRows = @($snap.elements | Where-Object { $_.id -match '^mapsetup_menu_main_button_[0-9]+$' })
        if ($TabLimit -gt 0 -and $mapRows.Count -gt $TabLimit) { $mapRows = $mapRows[0..($TabLimit - 1)] }
        $index = 0
        foreach ($r in $mapRows) {
            $text = ($r.text -replace "[\x01-\x1f]", "").Trim()
            if (-not (Open-Maps)) { Add-Row $order $tab $text "" "" "map screen did not open"; break }
            Click @{ text = $tab; wait = $false } $tab | Out-Null
            Start-Sleep -Milliseconds 600
            $snap = Snapshot
            $row = @($snap.elements | Where-Object { $_.id -match '^mapsetup_menu_main_button_[0-9]+$' }) | Select-Object -Index $index
            if (-not $row) { Add-Row $order $tab $text "" "" "row $index missing"; break }
            $text = ($row.text -replace "[\x01-\x1f]", "").Trim()
            Click @{ id = $row.id; wait = $false } $text | Out-Null
            Start-Sleep -Milliseconds 800
            $selected = Dvar "ui_mapname"
            # the display name the game itself has for the selected map
            $selName = Lua ("local m = '$selected' local n = Engine.Localize('MPUI_' .. string.upper(m)) if n == '' then n = Engine.Localize('MPUI_' .. string.upper(m):gsub('_SS$', '')) end return n")
            $verdict = "ok"
            if ($selected -eq "" ) { $verdict = "nothing selected" }
            elseif ($selName -ne "" -and $selName -ne $text) { $verdict = "selected $selected ($selName)" }
            Add-Row $order $tab $text $selName $selected $verdict
            $index++
        }
    }
}

if (-not $KeepOpen) {
    Rpc "command" @{ command = "quit" } 10 | Out-Null
    Start-Sleep -Seconds 3
    if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
}
$bad = @($rows | Where-Object { $_ -notmatch "`tok$" })
"cn-mapclick: $($rows.Count) row(s), $($bad.Count) not ok -> $Out"
exit $(if ($bad.Count -gt 0) { 1 } else { 0 })
