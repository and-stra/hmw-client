#Requires -Version 5.1
<#
    camo-tabs - verify the Create-a-Class camo TAB layout in game (PT-FIX-3 item 5)

    Opens the CAC for a class, sets the primary weapon to a given ref, opens the camo screen and
    captures it. `-Probe` dumps the UI tree + a screenshot; `-Tabs` reads the loaded camo table's
    groups (the data the UI builds its tabs from), clicks every tab and screenshots it.

        powershell -File bin\camo-tabs.ps1 -Weapon h2_m4 -Probe -KeepClient
        powershell -File bin\camo-tabs.ps1 -Weapon h1_xmlar -Tabs -KeepClient
#>
param(
    [string]$Weapon = 'h2_m4',
    [string]$Out = 'F:\hmw-workspace\reports\PTFIX3\camo-tabs',
    [string]$GameDir = 'F:\games\Call of Duty Modern Warfare Remastered',
    [int]$Port = 27099,
    [switch]$Probe,
    [switch]$Tabs,
    [switch]$KeepClient
)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $Out | Out-Null

function Rpc([string]$method, $params, [int]$timeout = 30) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Compress -Depth 8
    return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType 'application/json' -TimeoutSec $timeout
}
function Lua([string]$code) {
    $r = Rpc 'lua_eval' @{ code = $code } 30
    if ($r.result -and $r.result.ok) { return $r.result.result }
    throw "lua_eval failed: $($r | ConvertTo-Json -Compress -Depth 6)"
}
function Say($t) { Write-Host "[camo] $t" }
function Menu { try { return (Rpc 'ui_snapshot' @{} 20).result.menu } catch { return '' } }
function Click($params, [int]$timeout = 40) {
    $r = Rpc 'ui_click' $params $timeout
    if ($r.result -and $r.result.error) { throw "ui_click $($params | ConvertTo-Json -Compress): $($r.result.error)" }
    return $r
}
function Wait-Menu([string]$name, [int]$seconds = 60) {
    for ($i = 0; $i -lt $seconds; $i += 2) {
        if ((Menu) -eq $name) { return $true }
        Start-Sleep -Seconds 2
    }
    return $false
}
function Shot([string]$name) {
    $path = Join-Path $Out $name
    Rpc 'screenshot' @{ path = $path; scale = 0.6 } 30 | Out-Null
    return $path
}

$p = $null
$status = $null
try { $status = (Rpc 'status' @{} 10).result } catch {}
if (-not ($status -and ($status.main_menu -or $status.in_game))) {
    $p = Start-Process -FilePath (Join-Path $GameDir 'mwx.exe') -WorkingDirectory $GameDir -PassThru -ArgumentList @(
        '-debugport', "$Port", '+set', 'net_port', '27031', '-mwx-test', '+set', 'mwx_test_mode', '1')
    for ($i = 0; $i -lt 80; $i++) {
        Start-Sleep -Seconds 3
        try { $status = (Rpc 'status' @{} 10).result; if ($status.main_menu) { break } } catch {}
    }
}
Say ("menu={0}" -f $status.main_menu)

# main menu -> play online -> create a class -> class -> primary -> camo
Click @{ text = 'PLAY ONLINE'; expect_menu = 'menu_xboxlive'; expect_timeout_ms = 40000 } | Out-Null
Wait-Menu 'menu_xboxlive' 90 | Out-Null
Start-Sleep -Seconds 3
Click @{ text = 'CREATE A CLASS'; expect_menu = 'CacMenu'; expect_timeout_ms = 30000 } | Out-Null
Wait-Menu 'CacMenu' 60 | Out-Null
Click @{ id = 'cac_class_button_0'; expect_menu = 'CacLoadoutEditorMenu'; expect_timeout_ms = 30000 } | Out-Null
Start-Sleep -Milliseconds 1000

# the class primary (the same path cac-smoke uses). PT-FIX-3 follow-up 4: the class camo is reset
# to "none" too - the earlier test left an elemental camo (Ice) on the class and that is the only
# remaining source of the removed element materials.
$lua = "Engine.SetPlayerData(0, CoD.GetStatsGroupForGameMode(), 'customClasses', 0, 'weaponSetups', 0, 'weapon', '$Weapon')"
Lua $lua | Out-Null
Lua "Engine.SetPlayerData(0, CoD.GetStatsGroupForGameMode(), 'customClasses', 0, 'weaponSetups', 0, 'camo', 'none')" | Out-Null
Lua "Engine.SetPlayerData(0, CoD.GetStatsGroupForGameMode(), 'customClasses', 0, 'weaponSetups', 1, 'camo', 'none')" | Out-Null
Say ("set weapon {0}" -f $Weapon)
Start-Sleep -Seconds 2

Click @{ id = 'CacLoadoutEditorMenu_optionsList_Primary_button_0'; expect_timeout_ms = 20000 } | Out-Null
Start-Sleep -Seconds 3
Shot ("{0}-preview.png" -f $Weapon) | Out-Null
Rpc 'ui_back' @{} 15 | Out-Null
Start-Sleep -Milliseconds 800

Click @{ id = 'optionsList_Primary_option_3'; expect_timeout_ms = 20000 } | Out-Null
Start-Sleep -Seconds 3
$snap = (Rpc 'ui_snapshot' @{} 20).result
Say ("camo screen menu={0}" -f $snap.menu)
Shot ("{0}-camos.png" -f $Weapon) | Out-Null

if ($Probe) {
    $dump = Join-Path $Out ("{0}-snapshot.json" -f $Weapon)
    $snap | ConvertTo-Json -Depth 8 | Set-Content -Path $dump -Encoding UTF8
    Say ("snapshot -> {0}" -f $dump)
    $snap.elements | Where-Object { $_.text } | ForEach-Object {
        "  {0}  text='{1}'" -f $_.id, (($_.text -replace "[\x01-\x1f]", '').Trim())
    } | Select-Object -First 60
}

if ($Tabs) {
    # the loaded camo table (the data the UI builds its tabs from): groups = separator rows
    $luaTable = @'
local n = Engine.TableGetRowCount( "mp/camotable.csv" )
local groups, cur = {}, {}
for i = 0, n - 1 do
  local idx = Engine.TableLookupByRow( "mp/camotable.csv", i, 0 )
  local ref = Engine.TableLookupByRow( "mp/camotable.csv", i, 1 )
  if idx == nil or idx == "" then
    if #cur > 0 then groups[#groups + 1] = cur end
    cur = {}
  elseif ref ~= nil and ref ~= "" then
    cur[#cur + 1] = ref
  end
end
if #cur > 0 then groups[#groups + 1] = cur end
local out = ""
for g = 1, #groups do
  out = out .. "GROUP " .. g .. ": " .. table.concat( groups[g], "," ) .. "\n"
end
return out
'@
    $table = Lua $luaTable
    $table | Set-Content -Path (Join-Path $Out ("{0}-table-groups.txt" -f $Weapon)) -Encoding UTF8
    Say 'loaded camo table groups:'
    ($table -split "`n") | ForEach-Object { if ($_) { Say ("  " + $_) } }

    $tabNames = @('CLASSIC', 'SOLID', 'POLYATOMIC', 'BONUS')
    $i = 0
    foreach ($t in $tabNames) {
        $i++
        if ($i -gt 1) {
            # the camo tabs switch with the right bumper (MFTabManager), one step at a time
            try { Lua "return mwx_debug.next_tab()" | Out-Null } catch { Say ("tab {0}: next_tab failed: {1}" -f $t, $_.Exception.Message) }
            Start-Sleep -Seconds 2
        }
        $file = Shot ("{0}-tab{1}-{2}.png" -f $Weapon, $i, $t.ToLower())
        Say ("tab {0} -> {1}" -f $t, (Split-Path -Leaf $file))
    }
}

if (-not $KeepClient -and $p) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }





