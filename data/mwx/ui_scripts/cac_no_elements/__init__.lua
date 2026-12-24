-- PT-FIX-3 follow-up 4 (user decision, 9 Dec): the elemental camos are removed, so the CAC camo
-- screen has no ELEMENTAL tab. `CamoTabs` is a local in HMW's ui_scripts/mp/create_a_class/
-- loadout_editor.lua, but it is passed to the CacDetails menu as args.cacLootTabs; wrap the menu
-- type (same pattern as cac_launcher_options) and hand it a filtered copy without "Elements".
-- P8 (21 Dec): the same module drops the elemental rows themselves (they are listed as a second
-- "None" in the Classic tab), see drop_none_rows.
-- SIDE v12 (24 Dec 2026): era mwr runs MWR's own stock menus and its own Create-a-Class. This patch
-- targets HMW's layer (HMW's CAC / class storage / lobby card) and must not touch the stock one.
-- era hmw and era mw2 are unchanged.
if type(MWXEra) == "table" and type(MWXEra.Name) == "function" then
    local ok, era_name = pcall(MWXEra.Name)
    if ok and era_name == "mwr" then return end
end

local function filter_tabs(args)
    if type(args) ~= "table" then return end
    local function drop(list)
        if type(list) ~= "table" then return list end
        local kept = {}
        for i = 1, #list do
            local tab = list[i]
            if type(tab) ~= "table" or tab.category ~= "Elements" then
                kept[#kept + 1] = tab
            end
        end
        return kept
    end
    if type(args.cacLootTabs) == "table" then
        args.cacLootTabs = drop(args.cacLootTabs)
    end
    -- the online accessory button carries the same list (loadout_editor.lua:691)
    if type(args.accessoryButton) == "table" and type(args.accessoryButton.cacLootTabs) == "table" then
        args.accessoryButton.cacLootTabs = drop(args.accessoryButton.cacLootTabs)
    end
end

-- A class saved with an elemental camo keeps a ref the camo screen no longer offers. The class
-- editor then asks for the image of a camo it does not know and crashes in the engine's material
-- lookup (0x1403A6C71, 21 Dec), so write "none" over it - the row renders no camo anyway.
local function reset_equipped(category, kept)
    local ok_engine = type(Engine) == "table" and type(Engine.SetPlayerData) == "function"
        and type(Engine.GetPlayerData) == "function"
    if not ok_engine or type(CoD) ~= "table" or type(Cac.GetCustomClassLoc) ~= "function" then
        return
    end
    local slot = 0
    if category == "Secondary_Camo" then
        slot = 1
    elseif category ~= "Primary_Camo" then
        return
    end
    local loc = Cac.GetCustomClassLoc()
    local index = Cac.GetSelectedClassIndex(loc)
    local group = CoD.GetStatsGroupForGameMode()
    local got, equipped = pcall(Engine.GetPlayerData, 0, group, loc, index, "weaponSetups", slot, "camo")
    if not got or type(equipped) ~= "string" or equipped == "" or equipped == "none" then
        return
    end
    for i = 1, #kept do
        local item = kept[i]
        if (type(item) == "table" and item[1] or item) == equipped then
            return
        end
    end
    pcall(Engine.SetPlayerData, 0, group, loc, index, "weaponSetups", slot, "camo", "none")
end

-- P8 (21 Dec): no second "None" in the CLASSIC tab. The 8 elemental camo rows stay in
-- mp/camotable.csv (a saved class stores the index) with the "none" name, desc, image and suffix
-- (stock_weapons.cpp patch_camo_table, follow-up 4) and no loot GUID, and HMW's Classic filter
-- (utils.lua: a row whose loot GUID is "") lists every one of them as "None". Giving the rows a
-- GUID of their own crashes the class editor (the engine marks a material name of "", 0x1403A6C71),
-- so drop them here instead: every camo row that shows the same name as the real "none" row.
local function drop_none_rows(category, list)
    if type(category) ~= "string" or category:sub(-5) ~= "_Camo" or type(list) ~= "table" then
        return list
    end
    if type(Cac) ~= "table" or type(Cac.GetWeaponName) ~= "function" then
        return list
    end
    local ok, none_name = pcall(Cac.GetWeaponName, category, "none")
    if not ok or type(none_name) ~= "string" or none_name == "" then
        return list
    end
    none_name = none_name:gsub("[\1-\31]", "")
    local kept = {}
    for i = 1, #list do
        local item = list[i]
        local ref = type(item) == "table" and item[1] or item
        local drop = false
        if type(ref) == "string" and ref ~= "" and ref ~= "none" then
            local named, name = pcall(Cac.GetWeaponName, category, ref)
            -- a row that shows the same name as the real "none" row is an elemental leftover
            drop = named and type(name) == "string" and name:gsub("[\1-\31]", "") == none_name
        end
        if not drop then
            kept[#kept + 1] = item
        end
    end
    reset_equipped(category, kept)
    return kept
end

local function install()
    -- the camo screen builds its rows with this one (utils.lua PopulateListCamo)
    if type(Cac) == "table" and type(Cac.GetAllDefinedAndValidWeapons) == "function"
        and not Cac.__mwx_no_elements then
        local base_list = Cac.GetAllDefinedAndValidWeapons
        Cac.GetAllDefinedAndValidWeapons = function(storageCategory, ...)
            local kept = drop_none_rows(storageCategory, base_list(storageCategory, ...))
            -- era mwr: the stock CAC reads its rows from this native (there is no Cac.Weapons
            -- table in the stock menus), so the era filter has to sit here too.
            if type(MWXEraLists) == "table" and type(MWXEraLists.Keep) == "function" then
                local ok, filtered = pcall(MWXEraLists.Keep, storageCategory, kept)
                if ok and type(filtered) == "table" then
                    kept = filtered
                end
                -- v24 point 2: the era's own order (MW2's M4A1, FAMAS, SCAR-H ...)
                if type(MWXEraLists.Order) == "function" then
                    local ordered_ok, ordered = pcall(MWXEraLists.Order, storageCategory, kept)
                    if ordered_ok and type(ordered) == "table" then
                        kept = ordered
                    end
                end
            end
            return kept
        end
        Cac.__mwx_no_elements = true
    end

    local types = LUI and LUI.MenuBuilder and LUI.MenuBuilder.m_types_build
    if types == nil or types.__mwx_no_elements then
        return false
    end
    local base = types["CacDetails"]
    if type(base) ~= "function" then
        return false
    end
    types["CacDetails"] = function(controller, args, ...)
        -- v27: a throw inside a menu builder closes the menu and drops to the main menu - our extra
        -- runs in a pcall, the stock builder always runs
        pcall(filter_tabs, args)
        return base(controller, args, ...)
    end
    types.__mwx_no_elements = true
    return true
end

if not install() then
    -- HMW's menu script can load after this chunk (or a LUI reload replaces the builder)
    local request = LUI and LUI.FlowManager and LUI.FlowManager.RequestAddMenu
    local flagged = false
    pcall(function() flagged = LUI.FlowManager.__mwx_no_elements ~= nil end)
    if type(request) == "function" and not flagged then
        LUI.FlowManager.RequestAddMenu = function(self, ...)
            install()
            return request(self, ...)
        end
        -- v22 point 8: LUI.FlowManager is a MODULE table - a new field raises "LUI Error: Tried to
        -- create module variable" at load time (ui_script_load.log). rawset writes it without the
        -- module guard; rawget reads it back.
        pcall(rawset, LUI.FlowManager, "__mwx_no_elements", true)
    end
end
