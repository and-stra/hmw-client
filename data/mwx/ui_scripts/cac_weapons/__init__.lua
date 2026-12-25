-- The CAC builds Cac.Weapons from mp/customweapons.csv in its own __init__.lua, and reads the row
-- count once at UI load - before the weapon zones have finished loading. The rows that
-- stock_weapons.cpp appends for the CoD4/MWR weapons (and the MWR DLC melee) are therefore left
-- out of the class menu. Add any missing row when the class menu opens (idempotent, cheap).
-- WEAPONS-1 (3 Dec 2026): out of scope, never listed (docs/subsystems/weapons/mwr.md): the D1 duplicates
-- (.44 Magnum, Rangers), the two MWR rows outside the 11-gun DLC set, and every iw5_* ref (the AW
-- port; AW is out since 30 Nov). Their assets are not loaded, so they showed as nameless
-- checkerboard rows and a pick fell back to another weapon (QUEUE-15 W a).
-- QUEUE-19 (4 Dec): the one exception is the AW exo crossbow (iw5_exocrossbow), in scope as a
-- sniper; its content is in hmw_weapons (part aw_crossbow).
-- N36 (5 Dec): the CAC kick ("bad argument #1 to 'tostring'", LUI resets to the main menu) is the
-- nameless-row path from CAC-KICK-FINDINGS.md: a name lookup that returns no values makes every
-- caller that wraps it in tostring() throw, and table.remove during an open CAC list renumbers the
-- rows under the widget (stale index -> a ref the lookup does not know). Three fixes here:
--   1. the name lookups are total (a string always comes back),
--   2. a row whose name cannot be resolved is not listed,
--   3. the destructive part of the sync (remove/dedupe) runs once per UI session and never while a
--      CacDetails list is open; later opens only append missing rows.
-- SIDE v12 (24 Dec 2026): era mwr runs MWR's own stock menus and its own Create-a-Class. This patch
-- targets HMW's layer (HMW's CAC / class storage / lobby card) and must not touch the stock one.
-- era hmw and era mw2 are unchanged.
if type(MWXEra) == "table" and type(MWXEra.Name) == "function" then
    local ok, era_name = pcall(MWXEra.Name)
    if ok and era_name == "mwr" then return end
end

local out_of_scope = {
    h1_janpst = true,
    h1_junsho = true,
    h1_feblmg = true,
    h1_febsnp = true,
    -- F7 (6 Dec): melee weapons the user removed. HMW's own customweapons still lists some of
    -- them, so our table alone (stock_weapons_data.hpp) does not take them out of the CAC.
    h1_meleeapr3 = true,   -- Diabolical (duplicate)
    h1_meleebottle = true, -- Brawler's Brew
    h1_meleefeb5 = true,   -- Leprechaun
    h1_meleejun4 = true,   -- Tidal (its icon now belongs to the Shamrock Blade)
    h1_meleejun5 = true,   -- Tribal
    h1_meleejun6 = true,   -- Sarsaparilla
    -- P28 (21 Dec): specialty_tacticalinsertion was in this table, which was wrong: it is
    -- not a weapon asset but HMW's lethal row that gives the marker flare_mp (weapon.cpp registers
    -- flare_mp for the CAC since WEQUIP), so the row is back in the Lethal list.
    -- P29 (22 Dec, PLAYTEST-21DEC-FINDINGS): the four specialty_* rows are gone from here too. They
    -- are HMW's DEATH STREAK rows (utils.lua builds the row from the Melee storage category), not
    -- weapons: "no weapon asset of that name" (PT-FIX-2's reason) is expected. With them filtered the
    -- DEATH STREAK row had nothing left and showed "None". class_sync keeps them valid on load.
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

-- Era (tasks\ERA-CONTRACT.md): era mwr lists the stock MWR guns and nothing of the HMW layer, and
-- every stock gun is in there (the user hid some of them only for era hmw). The refs come from
-- data\mwx\eras\mwr.json through MWXEraLists (ui_scripts\mwx_era_lists), which rebuilds them when
-- the era changes; in era hmw nothing changes. Nobody caches the era for good: the sync below runs
-- on every class-menu open and reads the era again.
local era_sets = nil
if type(MWXEraLists) == "table" and type(MWXEraLists.Data) == "function" then
    local ok, sets = pcall(MWXEraLists.Data)
    if ok then
        era_sets = sets
    end
end

local function in_scope(weap, weapon_type)
    if type(weap) ~= "string" then
        return false
    end
    -- a non-hmw era answers from its own weapon list for the weapon groups (Primary/Secondary/
    -- Lethal/Tactical); the other groups are not era content
    if era_sets ~= nil and era_sets.weapons ~= nil then
        local group = (weapon_type == "Primary" or weapon_type == "Secondary"
            or weapon_type == "Lethal" or weapon_type == "Tactical")
        if group then
            return era_sets.weapons[weap] == true
        end
    end
    if out_of_scope[weap] then
        return false
    end
    -- QUEUE-19 part 9: the AW exo crossbow is in scope (sniper); every other iw5_ ref stays out
    if weap:sub(1, 4) == "iw5_" and weap ~= "iw5_exocrossbow" then
        return false
    end
    return true
end

-- N36 fix 1 (CAC-KICK-FINDINGS.md §5.1): a native with no entry for a ref returns NO values, so
-- tostring(Cac.GetWeaponName(...)) throws "bad argument #1 to 'tostring' (value expected)" and LUI
-- drops the flow to the main menu. Wrap the lookups once so every caller always gets a string.
local function guard_name(fn, fallback)
    if type(fn) ~= "function" then
        return nil
    end
    return function(a, b)
        local ok, value = pcall(fn, a, b)
        if ok and type(value) == "string" and value ~= "" then
            return value
        end
        return fallback(a, b)
    end
end

local function install_name_guards()
    if Cac == nil then
        return
    end
    local function fallback(cat, ref)
        -- GetWeaponName(cat, ref) -> ref; GetNameFromStatsTable(ref) -> ref
        if type(ref) == "string" then
            return ref
        end
        return type(cat) == "string" and cat or ""
    end
    -- wrap each lookup on its own (one may not be defined yet when this chunk loads); keep the raw
    -- GetWeaponName for the "is this row nameless" check in sync_cac_weapons
    if type(Cac.GetWeaponName) == "function" and not Cac.__mwx_name_guard then
        Cac.__mwx_raw_name = Cac.GetWeaponName
        Cac.GetWeaponName = guard_name(Cac.GetWeaponName, fallback)
        Cac.__mwx_name_guard = true
    end
    if type(Cac.GetNameFromStatsTable) == "function" and not Cac.__mwx_stats_name_guard then
        Cac.GetNameFromStatsTable = guard_name(Cac.GetNameFromStatsTable, fallback)
        Cac.__mwx_stats_name_guard = true
    end
end

local function remove_out_of_scope(node, depth, group)
    if type(node) ~= "table" or depth > 4 then
        return
    end
    for i = #node, 1, -1 do
        local item = node[i]
        if type(item) == "table" and type(item[1]) == "string" and not in_scope(item[1], group) then
            table.remove(node, i)
        end
    end
    for k, v in pairs(node) do
        if type(v) == "table" and k ~= "Keys" then
            remove_out_of_scope(v, depth + 1, k)
        end
    end
end

-- N36 fix 2: a row whose display name cannot be resolved is not added (it would render blank and
-- a pick on it is the kick). The raw lookup (before the guard) tells us: no values = nameless.
local function row_has_name(weapon_type, weap)
    local raw = Cac ~= nil and Cac.__mwx_raw_name or nil
    if type(raw) ~= "function" then
        return true
    end
    local ok, name = pcall(raw, weapon_type, weap)
    return ok and type(name) == "string" and name ~= ""
end

local function sync_cac_weapons(cleanup)
    if Cac == nil or Cac.Weapons == nil or Engine == nil then
        return
    end

    -- any other era: ui_scripts\era_cac built the lists from the era's data; adding and removing rows
    -- of HMW's table here would only mix the eras again
    if type(MWXEra) == "table" and MWXEra.Name() ~= "hmw" then
        return
    end

    -- v27 (MAIN: era mwr's CAC showed UMP45 / MP412): `era_sets` was read ONCE when this chunk
    -- loaded - in era hmw, i.e. nil - so the era filter did nothing after a switch to mwr and HMW's
    -- MW2 guns stayed in Cac.Weapons. Read the era again on every sync (MWXEraLists caches per era).
    if type(MWXEraLists) == "table" and type(MWXEraLists.Data) == "function" then
        local sets_ok, sets = pcall(MWXEraLists.Data)
        era_sets = sets_ok and sets or nil
    end

    local csv = "mp/customweapons.csv"
    local ok, rows = pcall(function() return Engine.TableGetRowCount(csv) end)
    if not ok or rows == nil then
        return
    end

    local skipped = 0

    local function add(list, weap, weapon_type)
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
        if not row_has_name(weapon_type, weap) then
            skipped = skipped + 1
            return
        end
        table.insert(list, { weap, 0 })
    end

    for i = 0, rows - 1 do
        local weap = Engine.TableLookupByRow(csv, i, 0)
        local class = Engine.TableLookupByRow(csv, i, 1)
        local weapon_type = Engine.TableLookupByRow(csv, i, 2)
        if weap and weap ~= "" and in_scope(weap, weapon_type) and class and class ~= "" and weapon_type and weapon_type ~= "" then
            local group = Cac.Weapons[weapon_type]
            if group then
                add(group[class], weap, weapon_type)
                if group.Keys then
                    for k, v in pairs(group.Keys) do
                        if v == class then
                            add(group[k], weap, weapon_type)
                        end
                    end
                end
            end
        end
    end

    -- the destructive half: only at the first open of a UI session, never under an open list
    if cleanup then
        -- HMW's own Cac.Weapons (built from the same csv at UI load) lists them too
        remove_out_of_scope(Cac.Weapons, 0, nil)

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

    if skipped > 0 and type(print) == "function" then
        -- one line per open, only when a row really has no name (it stays out of the CAC)
        print(("mwx cac: %i nameless row(s) left out of Cac.Weapons"):format(skipped))
    end
end

-- HMW's CacDataProvider.GetRestricted asks the match rules for a per-weapon
-- "perkRestricted" entry, and MatchRules.GetData is a native that throws for a name it
-- does not know. HMW guards three special names only; the ported weapons (h1_* MWR,
-- iw5_* AW) are not in the rules data, so opening a CAC details tab threw
-- "Error processing event" and LUI dropped back to the multiplayer main menu.
-- Treat an unknown (or failed) restriction query as "not restricted".
local function install_restricted_guard()
    if LUI == nil or LUI.CacDataProvider == nil then
        return
    end
    -- v22 point 8: a new field on a MODULE table raises "Tried to create module variable"
    local guarded = false
    pcall(function() guarded = rawget(LUI.CacDataProvider, "__mwx_guard") ~= nil end)
    if guarded then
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
    pcall(rawset, LUI.CacDataProvider, "__mwx_guard", true)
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

-- N36 fix 3: is a CacDetails weapon list on screen? Its widget caches weaponNameArray[index];
-- table.remove under it is what moves the rows and makes a pick land on a stale ref.
local function cac_details_open()
    local fm = LUI ~= nil and LUI.FlowManager or nil
    if fm == nil or type(fm.IsMenuOpenAndVisible) ~= "function" then
        return false
    end
    local ok, open = pcall(fm.IsMenuOpenAndVisible, nil, "CacDetails")
    return ok and open == true
end

local function on_cac_open()
    install_name_guards()
    install_plain_rows()
    install_restricted_guard()
    local state = rawget(_G, "__mwx_cac_sync")
    local cleanup = state == nil or not state.synced
    if cleanup and cac_details_open() then
        -- the first open of the session is a CacMenu (class list), not a weapon list; if it is
        -- not, wait for a safe open instead of renumbering rows under the open widget
        cleanup = false
    end
    sync_cac_weapons(cleanup)
    if cleanup then
        _G.__mwx_cac_sync = { synced = true }
    end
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

    -- v27: back in the lobby the CAC is closed, so the NEXT open may prune again. Without this the
    -- destructive pass ran once per UI session and a switch to era mwr left HMW's MW2 guns in
    -- Cac.Weapons until a restart (MAIN: UMP45 / MP412 in era mwr's CAC).
    pcall(function() rawset(_G, "__mwx_cac_sync", nil) end)
end

install_name_guards()

if LUI ~= nil and LUI.onmenuopen ~= nil then
    LUI.onmenuopen("CacMenu", on_cac_open)
    LUI.onmenuopen("CacLoadoutEditorMenu", on_cac_open)
    -- back in the lobby: release the zone again (a map load afterwards must not see it)
    LUI.onmenuopen("menu_xboxlive", on_cac_closed)
    install_restricted_guard()
    install_plain_rows()
end
