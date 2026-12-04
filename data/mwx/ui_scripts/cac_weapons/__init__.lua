-- The CAC builds Cac.Weapons from mp/customweapons.csv in its own __init__.lua, and reads the row
-- count once at UI load - before the weapon zones have finished loading. The rows that
-- stock_weapons.cpp appends for the CoD4/MWR weapons (and the MWR DLC melee) are therefore left
-- out of the class menu. Add any missing row when the class menu opens (idempotent, cheap).
-- WEAPONS-1 (3 Dec 2026): out of scope, never listed (docs/weapons/mwr.md): the D1 duplicates
-- (.44 Magnum, Rangers), the two MWR rows outside the 11-gun DLC set, and every iw5_* ref (the AW
-- port; AW is out since 30 Nov). Their assets are not loaded, so they showed as nameless
-- checkerboard rows and a pick fell back to another weapon (QUEUE-15 W a).
-- QUEUE-19 (4 Dec): the one exception is the AW exo crossbow (iw5_exocrossbow), in scope as a
-- sniper; its content is in hmw_weapons (part aw_crossbow).
local out_of_scope = {
    h1_janpst = true,
    h1_junsho = true,
    h1_feblmg = true,
    h1_febsnp = true,
}

-- WEAPONS-1 (3 Dec 2026): the MWR stock guns HMW already offers as h2_* (D1). stock_weapons.cpp
-- (in_cac_scope) no longer adds their rows; this also drops them if another source lists them.
-- A deny-list, not an allow-list: HMW's own equipment is h1_* too (h1_fraggrenade, ...).
local hmw_duplicates = {
    "h1_ak47", "h1_g36c", "h1_m16", "h1_m4", "h1_ak74u", "h1_mp5", "h1_p90", "h1_uzi", "h1_rpd",
    "h1_m1014", "h1_winchester1200", "h1_barrett", "h1_m21", "h1_m40a3", "h1_beretta",
    "h1_colt45", "h1_deserteagle", "h1_usp", "h1_deserteagle55", "h1_rpg",
}
for _, ref in ipairs(hmw_duplicates) do
    out_of_scope[ref] = true
end

local function in_scope(weap)
    if type(weap) ~= "string" or out_of_scope[weap] then
        return false
    end
    -- QUEUE-19 part 9: the AW exo crossbow is in scope (sniper); every other iw5_ ref stays out
    if weap:sub(1, 4) == "iw5_" and weap ~= "iw5_exocrossbow" then
        return false
    end
    return true
end

local function remove_out_of_scope(node, depth)
    if type(node) ~= "table" or depth > 4 then
        return
    end
    for i = #node, 1, -1 do
        local item = node[i]
        if type(item) == "table" and type(item[1]) == "string" and not in_scope(item[1]) then
            table.remove(node, i)
        end
    end
    for k, v in pairs(node) do
        if type(v) == "table" and k ~= "Keys" then
            remove_out_of_scope(v, depth + 1)
        end
    end
end

local function sync_cac_weapons()
    if Cac == nil or Cac.Weapons == nil or Engine == nil then
        return
    end

    local csv = "mp/customweapons.csv"
    local ok, rows = pcall(function() return Engine.TableGetRowCount(csv) end)
    if not ok or rows == nil then
        return
    end

    local function add(list, weap)
        if type(list) ~= "table" then
            return
        end
        for _, item in ipairs(list) do
            -- HMW's own lists hold tables {ref, 0}, some index lists hold plain strings
            local name = type(item) == "table" and item[1] or item
            if name == weap then
                return
            end
        end
        table.insert(list, { weap, 0 })
    end

    for i = 0, rows - 1 do
        local weap = Engine.TableLookupByRow(csv, i, 0)
        local class = Engine.TableLookupByRow(csv, i, 1)
        local weapon_type = Engine.TableLookupByRow(csv, i, 2)
        if weap and weap ~= "" and in_scope(weap) and class and class ~= "" and weapon_type and weapon_type ~= "" then
            local group = Cac.Weapons[weapon_type]
            if group then
                add(group[class], weap)
                if group.Keys then
                    for k, v in pairs(group.Keys) do
                        if v == class then
                            add(group[k], weap)
                        end
                    end
                end
            end
        end
    end

    -- HMW's own Cac.Weapons (built from the same csv at UI load) lists them too
    remove_out_of_scope(Cac.Weapons, 0)

    -- QUEUE-18 (4 Dec): the tab index lists (Cac.Weapons.<group>[1..7]) are built by HMW's CAC
    -- from the class lists and can hold a ref twice (h1_aprpst/h1_augpst in Secondary[1]).
    -- Keep the last occurrence of each ref so every weapon shows once.
    local function dedupe_list(list)
        local seen = {}
        for i = #list, 1, -1 do
            local item = list[i]
            local name = type(item) == "table" and item[1] or item
            if type(name) == "string" and name ~= "" then
                if seen[name] then
                    table.remove(list, i)
                else
                    seen[name] = true
                end
            end
        end
    end

    local function dedupe_group(node, depth)
        if type(node) ~= "table" or depth > 3 then
            return
        end
        if #node > 0 then
            dedupe_list(node)
        end
        for k, v in pairs(node) do
            if type(v) == "table" and k ~= "Keys" then
                dedupe_group(v, depth + 1)
            end
        end
    end

    dedupe_group(Cac.Weapons, 0)
end

-- HMW's CacDataProvider.GetRestricted asks the match rules for a per-weapon
-- "perkRestricted" entry, and MatchRules.GetData is a native that throws for a name it
-- does not know. HMW guards three special names only; the ported weapons (h1_* MWR,
-- iw5_* AW) are not in the rules data, so opening a CAC details tab threw
-- "Error processing event" and LUI dropped back to the multiplayer main menu.
-- Treat an unknown (or failed) restriction query as "not restricted".
local function install_restricted_guard()
    if LUI == nil or LUI.CacDataProvider == nil or LUI.CacDataProvider.__mwx_guard then
        return
    end
    local original = LUI.CacDataProvider.GetRestricted
    if type(original) ~= "function" then
        return
    end
    LUI.CacDataProvider.GetRestricted = function(category, weapon, ref)
        local ok, restricted = pcall(original, category, weapon, ref)
        if not ok then
            return false
        end
        return restricted
    end
    LUI.CacDataProvider.__mwx_guard = true
end

-- WEAPONS-1 (N17): the loot weapons (MWR DLC: PROKOLOT, BR9, XM-LAR, ...) carry depot loot data,
-- so their CAC rows got the depot rarity frame (left strip, glow, corner). Its materials live in
-- stock patch_ui_mp, which HMW replaces with hmw_patch_ui_mp, so the frame was a checkerboard.
-- There is no depot on LAN: every row gets the plain background of the other weapons.
local function install_plain_rows()
    local bg = LUI ~= nil and LUI.H1ButtonBackground or nil
    if bg == nil or type(bg.new) ~= "function" or bg.__mwx_plain then
        return
    end
    local raw_new = bg.new
    bg.new = function(data, ...)
        if type(data) == "table" and (data.strip ~= nil or data.glow ~= nil or data.corner ~= nil) then
            local plain = {}
            for k, v in pairs(data) do
                plain[k] = v
            end
            plain.strip, plain.glow, plain.corner, plain.rarity = nil, nil, nil, nil
            data = plain
        end
        return raw_new(data, ...)
    end
    bg.__mwx_plain = true
end

local function on_cac_open()
    install_plain_rows()
    install_restricted_guard()
    sync_cac_weapons()
    -- the lazy HMW DLC zone (mwx_cac_zones) is obsolete since hmw_weapons carries that content
    -- and is off by default (repack-1); the command stays wired for diagnostics
    if Engine ~= nil then
        pcall(function() Engine.ExecNow("mwx_cac_zone 1") end)
    end
end

local function on_cac_closed()
    if Engine ~= nil then
        pcall(function() Engine.ExecNow("mwx_cac_zone 0") end)
    end
end

if LUI ~= nil and LUI.onmenuopen ~= nil then
    LUI.onmenuopen("CacMenu", on_cac_open)
    LUI.onmenuopen("CacLoadoutEditorMenu", on_cac_open)
    -- back in the lobby: release the zone again (a map load afterwards must not see it)
    LUI.onmenuopen("menu_xboxlive", on_cac_closed)
    install_restricted_guard()
    install_plain_rows()
end
