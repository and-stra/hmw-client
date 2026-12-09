-- PT-FIX-3 follow-up 4 (user decision, 9 Dec): the elemental camos are removed, so the CAC camo
-- screen has no ELEMENTAL tab. `CamoTabs` is a local in HMW's ui_scripts/mp/create_a_class/
-- loadout_editor.lua, but it is passed to the CacDetails menu as args.cacLootTabs; wrap the menu
-- type (same pattern as cac_launcher_options) and hand it a filtered copy without "Elements".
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

local function install()
    local types = LUI and LUI.MenuBuilder and LUI.MenuBuilder.m_types_build
    if types == nil or types.__mwx_no_elements then
        return false
    end
    local base = types["CacDetails"]
    if type(base) ~= "function" then
        return false
    end
    types["CacDetails"] = function(controller, args, ...)
        filter_tabs(args)
        return base(controller, args, ...)
    end
    types.__mwx_no_elements = true
    return true
end

if not install() then
    -- HMW's menu script can load after this chunk (or a LUI reload replaces the builder)
    local request = LUI and LUI.FlowManager and LUI.FlowManager.RequestAddMenu
    if type(request) == "function" and not LUI.FlowManager.__mwx_no_elements then
        LUI.FlowManager.RequestAddMenu = function(self, ...)
            install()
            return request(self, ...)
        end
        LUI.FlowManager.__mwx_no_elements = true
    end
end
