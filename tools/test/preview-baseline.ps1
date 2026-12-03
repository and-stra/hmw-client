# CAC preview baseline: for every weapon in Cac.Weapons, send the same vlobby notify the CAC sends on
# row focus, then record what the vlobby GSC resolved (level.cac_weapon), how long streaming took and a
# window screenshot. Client must already be in the class editor (CacLoadoutEditorMenu).
param(
    [int]$Port = 27270,
    [string]$OutDir,
    [int]$WaitSeconds = 20,
    [string]$Only = "",          # comma list of refs
    [switch]$NoShots,
    [string]$Exclude = ""
)
$ErrorActionPreference = "Stop"
New-Item -ItemType Directory -Force $OutDir | Out-Null
. (Join-Path $PSScriptRoot "shot-lib.ps1")

function Rpc([string]$method, $params = @{}, [int]$timeout = 30) {
    $body = @{ method = $method; params = $params } | ConvertTo-Json -Depth 20 -Compress
    try { return Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -Body $body -ContentType "application/json" -TimeoutSec $timeout }
    catch { return [pscustomobject]@{ error = "no answer: $($_.Exception.Message)" } }
}
function Lua($code) { $r = Rpc "lua_eval" @{ code = $code } 20; if (-not $r.result.ok) { return "ERR:" + $r.result.error + $r.error }; return [string]$r.result.result }
function Gsc($code) { $r = Rpc "gsc_eval" @{ code = $code } 20; if (-not $r.result.ok) { return "ERR:" + $r.result.error + $r.error }; return (@($r.result.results) -join ",") + [string]$r.result.result }

# all weapons: category|class|ref|id
$list = Lua @"
local out = {}
for _, cat in ipairs({'Primary','Secondary'}) do
  local cats = Cac.Weapons[cat]
  if type(cats) == 'table' then
    for class, l in pairs(cats) do
      if type(l) == 'table' then
        for i, it in ipairs(l) do
          local n = type(it) == 'table' and it[1] or it
          if type(n) == 'string' and n ~= '' and n ~= 'none' then
            out[#out+1] = cat .. '|' .. class .. '|' .. i .. '|' .. n .. '|' .. tostring(Cac.GetVLOptionsString(cat, n))
          end
        end
      end
    end
  end
end
return table.concat(out, ';')
"@
if ($list.StartsWith("ERR:")) { throw $list }
$rows = @($list -split ';' | ForEach-Object { $p = $_ -split '\|'; [pscustomobject]@{ cat = $p[0]; class = $p[1]; pos = [int]$p[2]; ref = $p[3]; vl = $p[4] } } | Sort-Object cat, class, pos)
$rows = @($rows | Where-Object { $_.class -like 'weapon_*' })
if ($Only) { $want = $Only -split ','; $rows = @($rows | Where-Object { $want -contains $_.ref }) }
if ($Exclude) { $ex = $Exclude -split ','; $rows = @($rows | Where-Object { $ex -notcontains $_.ref }) }
"weapons: $($rows.Count)"

$results = @()
foreach ($r in $rows) {
    $id = ($r.vl -split '_')[-1]
    $resolved = Lua "return tostring(Engine.TableLookup('mp/statstable.csv', 0, '$id', 4))"
    $t0 = Get-Date
    Lua "Cac.NotifyVirtualLobby('weapon_highlighted', '0_' .. Cac.GetVLOptionsString('$($r.cat)', '$($r.ref)')); return 1" | Out-Null
    $seen = $false; $done = $false
    while (((Get-Date) - $t0).TotalSeconds -lt $WaitSeconds) {
        Start-Sleep -Milliseconds 150
        $loading = Lua "return tostring(Game.GetOmnvar('ui_cac_weapon_loading'))"
        if ($loading -eq "true" -or $loading -eq "1") { $seen = $true }
        elseif ($seen -or ((Get-Date) - $t0).TotalSeconds -gt 2.5) { $done = $true; break }
    }
    if (-not $seen) { $resolved = "$resolved (no loading flag)" }
    if (-not $done) { $resolved = "__pending__" }
    $secs = [Math]::Round(((Get-Date) - $t0).TotalSeconds, 1)
    $shot = ""
    if (-not $NoShots) { Start-Sleep -Milliseconds 700; $shot = Join-Path $OutDir ("{0}-{1}-{2:D2}-{3}.png" -f $r.cat, $r.class, $r.pos, $r.ref); try { Save-WindowShot $shot | Out-Null } catch { $shot = "shot failed: $_" } }
    $row = [pscustomobject]@{ cat = $r.cat; class = $r.class; pos = $r.pos; ref = $r.ref; vl = $r.vl; resolved = $resolved; seconds = $secs; timeout = ($resolved -eq "__pending__"); shot = (Split-Path $shot -Leaf) }
    $results += $row
    "{0,-9} {1,-15} {2,2} {3,-22} vl={4,-12} -> {5} ({6}s)" -f $r.cat, $r.class, $r.pos, $r.ref, $r.vl, $resolved, $secs
}
$results | ConvertTo-Json -Depth 4 | Set-Content (Join-Path $OutDir "results.json") -Encoding UTF8



