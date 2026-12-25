-- KAM-12 (CLEAN-DAY row 1b, Claude 24 Dec): HMW's Create-a-Class has no primary SHOTGUNS tab.
--
-- ui_scripts/mp/create_a_class/loadout_editor.lua keeps its primary tab list in a local
-- (PrimaryWeaponTabs: assault, smg, sniper, heavy) and hands it to the CacDetails menu as
-- args.subCategories, so Cac.Weapons.Primary.weapon_shotgun (our h1_kam12) can never be opened:
-- the tab is not built at all. The local cannot be reached from here, but the args table can:
-- this module wraps the CacDetails menu type and appends the shotgun tab to the primary list.
--
-- Same shape as ui_scripts/cac_no_elements (args filter) and cac_launcher_options (type wrap):
-- no engine call at load time, the wrap is installed when LUI.MenuBuilder exists, retried on
-- the first menu open.
-- SIDE v12 (24 Dec 2026): era mwr runs MWR's own stock menus and its own Create-a-Class. This patch
-- targets HMW's layer (HMW's CAC / class storage / lobby card) and must not touch the stock one.
-- era hmw and era mw2 are unchanged.
if type(MWXEra) == "table" and type(MWXEra.Name) == "function" then
    local ok, era_name = pcall(MWXEra.Name)
    if ok and era_name == "mwr" then return end
end

if not LUI then return end

local TAB = {
    name = "@LUA_MENU_SHOTGUNS_CAPS",
    weaponCategory = "weapon_shotgun"
}

local function is_primary_list(tabs)
    if type(tabs) ~= "table" then return false end
    for i = 1, #tabs do
        local t = tabs[i]
        if type(t) == "table" and t.weaponCategory == "weapon_assault" then
            return true
        end
    end
    return false
end

local function add_tab(args)
    if type(args) ~= "table" or type(args.subCategories) ~= "table" then return end
    if not is_primary_list(args.subCategories) then return end
    for i = 1, #args.subCategories do
        local t = args.subCategories[i]
        if type(t) == "table" and t.weaponCategory == "weapon_shotgun" then
            return -- already there
        end
    end
    args.subCategories[#args.subCategories + 1] = TAB
end

-- another era: a tab without a gun of that era goes (MW2 has no primary shotguns, no melee weapons)
local function drop_empty_tabs(args)
    if type(MWXEra) ~= "table" or MWXEra.Name() == "hmw" then return end
    if type(args) ~= "table" or type(args.subCategories) ~= "table" then return end
    local kept = {}
    for _, tab in ipairs(args.subCategories) do
        local rows = nil
        for _, category in ipairs({ args.storageCategory, "Primary", "Secondary" }) do
            local group = Cac.Weapons[category]
            rows = rows or (type(group) == "table" and group[tab.weaponCategory]) or nil
        end
        if type(rows) ~= "table" or #rows > 0 then kept[#kept + 1] = tab end
    end
    -- a new list: the menu script keeps its own one for the next open
    if #kept > 0 then args.subCategories = kept end
end

local function install()
    local types = LUI and LUI.MenuBuilder and LUI.MenuBuilder.m_types_build
    if types == nil or types.__mwx_shotgun_tab then return false end
    local base = types["CacDetails"]
    if type(base) ~= "function" then return false end
    types["CacDetails"] = function(...)
        local args
        for i = 1, select("#", ...) do
            local v = select(i, ...)
            if type(v) == "table" and type(v.subCategories) == "table" then
                args = v
                break
            end
        end
        -- v27: our tab insert must never break the menu (a throw in a builder closes the menu)
        pcall(add_tab, args)
        pcall(drop_empty_tabs, args)
        return base(...)
    end
    types.__mwx_shotgun_tab = true
    return true
end

install()

-- LUI may still be booting when this chunk loads: try again when a menu opens
if LUI.onmenuopen ~= nil then
    LUI.onmenuopen("CacDetails", function()
        install()
    end)
end
