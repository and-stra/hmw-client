# Dump the Create-a-Class weapon -> attachment kit list FROM THE GAME (the CAC's own
# Cac.GetValidAttachKits + attachkits.csv), so the static attachment check uses exactly what a
# player can pick. Needs a running client started with -mwx-test that is in the PLAY ONLINE lobby
# (the weapon defs load with the vlobby; in the main menu every attachment reads as unsupported).
#
#   powershell -File tools\weapon-check\dump-cac-kits.ps1 [-Out tools\weapon-check\cac-kits.txt]
#
# Line format: <Primary|Secondary>|<sub category>|<weapon>|<kit>=<att>[+<att>],...
param(
    [string]$Out = (Join-Path $PSScriptRoot "cac-kits.txt"),
    [int]$Port = 27099
)
$ErrorActionPreference = "Stop"
$lua = @'
local lines, seen = {}, {}
local f = AttachKitTable.File
for _, cat in ipairs({"Primary", "Secondary"}) do
  for sub, items in pairs(Cac.Weapons[cat]) do
    if type(items) == "table" then
      for _, it in ipairs(items) do
        local w = type(it) == "table" and it[1] or it
        if type(w) == "string" and w ~= "none" and not seen[w] then
          seen[w] = true
          local ok, kits = pcall(Cac.GetValidAttachKits, 0, w)
          local parts = {}
          if ok and type(kits) == "table" then
            for _, k in ipairs(kits) do
              local ref = k[1]
              if ref ~= "none" then
                local atts = {}
                for col = AttachKitTable.Cols.Attach1, AttachKitTable.Cols.Attach4 do
                  local a = Engine.TableLookup(f, AttachKitTable.Cols.Ref, ref, col)
                  if a ~= nil and a ~= "" then atts[#atts+1] = a end
                end
                parts[#parts+1] = ref .. "=" .. table.concat(atts, "+")
              end
            end
          else
            parts[1] = "ERR:" .. tostring(kits)
          end
          lines[#lines+1] = cat .. "|" .. tostring(sub) .. "|" .. w .. "|" .. table.concat(parts, ",")
        end
      end
    end
  end
end
table.sort(lines)
return table.concat(lines, "\n")
'@
$check = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -ContentType 'application/json' -TimeoutSec 30 `
    -Body (@{ method = "lua_eval"; params = @{ code = 'return tostring(Engine.DoesWeaponSupportAttachment("h2_m4_mp", "reflex"))' } } | ConvertTo-Json -Compress)
if ($check.result.result -ne "true") { throw "weapon defs not loaded: open PLAY ONLINE first (h2_m4 + reflex reads unsupported)" }
$r = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/rpc" -Method Post -ContentType 'application/json' -TimeoutSec 120 `
    -Body (@{ method = "lua_eval"; params = @{ code = $lua } } | ConvertTo-Json -Compress)
if (-not $r.result.ok) { throw "lua_eval failed: $($r | ConvertTo-Json -Compress -Depth 5)" }
$text = $r.result.result -replace "`r", ""
[System.IO.File]::WriteAllText($Out, $text + "`n", (New-Object System.Text.UTF8Encoding($false)))
"cac-kits: $(($text -split "`n").Count) weapon(s) -> $Out"
