# cn-cacstore.ps1 - CLEAN-NIGHT step 1: every CAC row's value must survive the class write.
#
#   powershell -File tools\test\cn-cacstore.ps1 [-Out reports\CN\cac-store.tsv]
#
# One frontend session. For every gun row the Create-a-Class offers (Cac.Weapons Primary and
# Secondary lists) the script writes the row into custom class 0 the same way a pick does
# (Engine.SetPlayerData on the ranked set, which class_sync mirrors to the private set the match
# reads) and reads it back from BOTH sets. A gun whose value does not come back is a row that falls
# back to the class default in the match - that is the "it became the L86 LSW" symptom, found here
# without a match.
#
# Then it asks the client which of those refs the weapon enum knows (`ddl_extend`), so a missing
# enum slot and a missing DDL row are told apart.
param(
    [int]$Port = 27295,
    [string]$GameDir = "F:\games\Call of Duty Modern Warfare Remastered",
    [string]$Out = "F:\hmw-workspace\reports\CN\cac-store.tsv",
    [string]$Only = "",
    [switch]$KeepOpen
)
$ErrorActionPreference = "Stop"
$Exe = Join-Path $GameDir "mwx.exe"
New-Item -ItemType Directory -Force -Path (Split-Path $Out -Parent) | Out-Null

function Rpc([string]$method, $params = @{}, [int]$timeout = 30) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 20 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout }
    catch { return [pscustomobject]@{ error = "no answer: $($_.Exception.Message)" } }
}
function Lua([string]$code) {
    $r = Rpc "lua_eval" @{ code = $code } 25
    if ($r.result -and $r.result.ok) { return [string]$r.result.result }
    return ""
}
function Click($params, [string]$label) {
    for ($try = 1; $try -le 4; $try++) {
        $a = Rpc "ui_click" $params 40
        if ($a.result -and $a.result.ok) { return $a.result }
        Start-Sleep -Milliseconds 1200
    }
    throw "click '$label' failed: $($a.error)$($a.result.error)"
}

$proc = Start-Process -FilePath $Exe -ArgumentList @("-mwx-test", "-debugport", "$Port", "+set", "mwx_test_mode", "1") -WorkingDirectory $GameDir -PassThru
$ready = $false
for ($i = 0; $i -lt 180; $i++) {
    if ($proc.HasExited) { break }
    $s = Rpc "status" @{} 3
    if ($s.result -and $s.result.main_menu) { $ready = $true; break }
    Start-Sleep -Seconds 1
}
if (-not $ready) { throw "no main menu" }
Click @{ text = "PLAY ONLINE"; expect_timeout_ms = 40000 } "play online" | Out-Null
Start-Sleep -Seconds 3

# every row the CAC offers, with the name the editor shows (may be "")
$json = Lua @"
local res = {}
for _, cat in ipairs({ 'Primary', 'Secondary' }) do
  local cats = Cac.Weapons[cat]
  if type(cats) == 'table' then
    for _, l in pairs(cats) do
      if type(l) == 'table' then
        for i, it in ipairs(l) do
          local n = type(it) == 'table' and it[1] or it
          if type(n) == 'string' and n ~= '' and n ~= 'none' then
            local shown = tostring(Cac.GetWeaponName(cat, n))
            shown = shown:gsub('[\1-\31]', '')
            res[#res+1] = cat .. '\t' .. n .. '\t' .. tostring(i) .. '\t' .. shown
          end
        end
      end
    end
  end
end
return table.concat(res, '\n')
"@
$rows = @()
foreach ($line in ($json -split "`n")) {
    if (-not $line.Trim()) { continue }
    $p = $line -split "`t"
    if ($p.Count -lt 4) { continue }
    if ($Only -and $p[1] -notmatch $Only) { continue }
    $rows += [pscustomobject]@{ Cat = $p[0]; Ref = $p[1]; Index = [int]$p[2]; Shown = $p[3] }
}
"cn-cacstore: $($rows.Count) CAC row(s)"

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add("gun`tcategory`trow`tshown`tstored_ranked`tstored_private`tverdict")
$bad = 0
foreach ($r in $rows) {
    $code = ("Engine.SetPlayerData(0, CoD.StatsGroup.Ranked, 'customClasses', 0, 'weaponSetups', 0, 'weapon', '{0}') " -f $r.Ref) + "return tostring(Engine.GetPlayerData(0, CoD.StatsGroup.Ranked, 'customClasses', 0, 'weaponSetups', 0, 'weapon')) .. '|' .. tostring(Engine.GetPlayerData(0, CoD.StatsGroup.Private, 'privateMatchCustomClasses', 0, 'weaponSetups', 0, 'weapon'))"
    $read = Lua $code
    $parts = $read -split '\|'
    $ranked = if ($parts.Count -gt 0) { $parts[0] } else { "" }
    $private = if ($parts.Count -gt 1) { $parts[1] } else { "" }
    $verdict = "ok"
    if ($ranked -ne $r.Ref) { $verdict = "ranked kept '$ranked'"; $bad++ }
    elseif ($private -ne $r.Ref) { $verdict = "private kept '$private'"; $bad++ }
    $lines.Add(("{0}`t{1}`t{2}`t{3}`t{4}`t{5}`t{6}" -f $r.Ref, $r.Cat, $r.Index, $r.Shown, $ranked, $private, $verdict))
    Set-Content -Path $Out -Value $lines -Encoding UTF8
}
"cn-cacstore: $($rows.Count) row(s), $bad not stored -> $Out"

# what the weapon enum knows (a missing slot would be the other way to fall back)
$e = Rpc "ddl_extend" @{} 30
if ($e.result) {
    $line = "enum: count={0} free_after={1} appended={2} added={3} present={4} skipped=[{5}]" -f $e.result.enum_count, $e.result.free_after, $e.result.appended, @($e.result.added).Count, @($e.result.present).Count, (@($e.result.skipped) -join ',')
    $line | Add-Content $Out
    "cn-cacstore: $line"
}

if (-not $KeepOpen) {
    Rpc "command" @{ command = "quit" } 10 | Out-Null
    Start-Sleep -Seconds 3
    if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
}
exit $(if ($bad -gt 0) { 1 } else { 0 })
