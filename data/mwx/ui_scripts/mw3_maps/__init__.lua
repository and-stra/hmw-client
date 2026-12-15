-- MWX: "MW3 ports" tab in the Private Match map selection, for Modern Warfare 3 (2011) maps ported
-- to H1 with zonetool + x64-zt (docs/subsystems/ports/mw3-maps.md).
--
-- HMW already has its own "MW3 (2011)" tab for the stock maps it ships. Its map data lives in
-- package.loaded["data.iw5_maps"] and its feeder marks every map that ControllerHasMap() does not
-- know as "not installed" (download arrow), so the ports get their own tab and their own feeder
-- like the AW maps (ui_scripts/aw_maps). The entries are still appended to data.iw5_maps, because
-- the select_map_new / update_map_new events resolve the map by index in that table.
--
-- Only installed usermaps are listed: the client writes GAME\hmw-usermaps folder names into the
-- mwx_usermaps dvar at startup (fastfiles.cpp, N35).
if not Engine.InFrontend() or not Engine.IsMultiplayer() then return end
if not LUI.MapSetup or not LUI.IW5Maps or not package or not package.loaded then return end

-- The map zones of the MW3 install that are not stock HMW maps (the DLC/Face Off set). Port one at a
-- time; a map is listed as soon as its usermap folder exists. Names are the retail map names (the
-- zone name and the map name differ: mp_hillside_ss is "Getaway", mp_courtyard_ss is "Erosion", ...).
-- `image` is the card material preview_<map> in mwx_ui (MW3-CARDS, AFTERNOON-FIX S4: 22 cards). A port
-- without a card in mwx_ui keeps "" (checkerboard) - add its card to mwx_ui first (tools\mw3-port\stage-cards.ps1).
-- CLEAN-STATE M12 (14 Dec): the cards were in the zone but this list still said "", so neither the tab
-- nor the lobby card used them.
local mw3_all = {
    { loadName = "mp_hillside_ss", name = "Getaway", description = "Modern Warfare 3 DLC", image = "preview_mp_hillside_ss" },
    { loadName = "mp_aground_ss", name = "Aground", description = "Modern Warfare 3 DLC", image = "preview_mp_aground_ss" },
    { loadName = "mp_boardwalk", name = "Boardwalk", description = "Modern Warfare 3 DLC", image = "preview_mp_boardwalk" },
    { loadName = "mp_burn_ss", name = "U-Turn", description = "Modern Warfare 3 DLC", image = "preview_mp_burn_ss" },
    { loadName = "mp_cement", name = "Foundation", description = "Modern Warfare 3 DLC", image = "preview_mp_cement" },
    -- mp_courtyard_ss (Erosion) is a stock HMW MW3 map (data.iw5_maps, own loadscreen card): not listed here (CLEAN-STATE M12)
    { loadName = "mp_crosswalk_ss", name = "Intersection", description = "Modern Warfare 3 DLC", image = "preview_mp_crosswalk_ss" },
    { loadName = "mp_italy", name = "Piazza", description = "Modern Warfare 3 DLC", image = "preview_mp_italy" },
    { loadName = "mp_meteora", name = "Sanctuary", description = "Modern Warfare 3 DLC", image = "preview_mp_meteora" },
    { loadName = "mp_moab", name = "Gulch", description = "Modern Warfare 3 DLC", image = "preview_mp_moab" },
    { loadName = "mp_morningwood", name = "Blackbox", description = "Modern Warfare 3 DLC", image = "preview_mp_morningwood" },
    { loadName = "mp_nola", name = "Parish", description = "Modern Warfare 3 DLC", image = "preview_mp_nola" },
    { loadName = "mp_overwatch", name = "Overwatch", description = "Modern Warfare 3 DLC", image = "preview_mp_overwatch" },
    { loadName = "mp_park", name = "Liberation", description = "Modern Warfare 3 DLC", image = "preview_mp_park" },
    { loadName = "mp_qadeem", name = "Oasis", description = "Modern Warfare 3 DLC", image = "preview_mp_qadeem" },
    { loadName = "mp_restrepo_ss", name = "Lookout", description = "Modern Warfare 3 DLC", image = "preview_mp_restrepo_ss" },
    { loadName = "mp_roughneck", name = "Offshore", description = "Modern Warfare 3 DLC", image = "preview_mp_roughneck" },
    { loadName = "mp_shipbreaker", name = "Decommission", description = "Modern Warfare 3 DLC", image = "preview_mp_shipbreaker" },
    { loadName = "mp_six_ss", name = "Vortex", description = "Modern Warfare 3 DLC", image = "preview_mp_six_ss" },
    { loadName = "mp_terminal_cls", name = "Terminal", description = "Modern Warfare 3 DLC", image = "preview_mp_terminal_cls" },
    -- MW3-AFTERNOON: the four base maps + Village (HMW's own iw5_maps table has 12 stock maps;
    -- these are not among them, so a ported usermap needs an entry here to be selectable).
    { loadName = "mp_carbon", name = "Carbon", description = "Modern Warfare 3", image = "preview_mp_carbon" },
    { loadName = "mp_exchange", name = "Downturn", description = "Modern Warfare 3", image = "preview_mp_exchange" },
    { loadName = "mp_interchange", name = "Interchange", description = "Modern Warfare 3", image = "preview_mp_interchange" },
    { loadName = "mp_radar", name = "Outpost", description = "Modern Warfare 3", image = "preview_mp_radar" },
    { loadName = "mp_village", name = "Village", description = "Modern Warfare 3", image = "preview_mp_village" },
}

local mw3_ready = false

local function installed_names()
    local names = {}
    local ok, value = pcall(function() return Engine.GetDvarString("mwx_usermaps") end)
    if ok and type(value) == "string" then
        for name in string.gmatch(value, "[^,]+") do
            names[name] = true
        end
    end
    return names
end

-- Appends the installed ports to data.iw5_maps one time; every entry carries mw3_port so the
-- stock tab's feeder can skip them.
local function ensure_mw3_maps()
    if mw3_ready then return true end
    mw3_ready = true

    local iw5_maps = package.loaded["data.iw5_maps"]
    if type(iw5_maps) ~= "table" then return false end

    local installed = installed_names()
    local count = 0
    for _, map in ipairs(mw3_all) do
        if installed[map.loadName] then
            map.game = "Modern Warfare 3"
            map.mw3_port = true
            table.insert(iw5_maps, map)
            count = count + 1
        end
    end
    return count > 0
end

-- HMW's MW3 tab: hide the ported entries while it builds its own buttons, then put every entry
-- back at its exact index (indices are what the select events carry).
local iw5_feeder = LUI.IW5Maps.MapFeeder
LUI.IW5Maps.MapFeeder = function(...)
    if not ensure_mw3_maps() then
        return iw5_feeder(...)
    end

    local iw5_maps = package.loaded["data.iw5_maps"]
    local removed = {}
    for i = #iw5_maps, 1, -1 do
        if type(iw5_maps[i]) == "table" and iw5_maps[i].mw3_port then
            table.insert(removed, 1, { index = i, entry = table.remove(iw5_maps, i) })
        end
    end
    local ok, err = pcall(iw5_feeder, ...)
    for _, item in ipairs(removed) do
        table.insert(iw5_maps, item.index, item.entry)
    end
    if not ok then error(err) end
end

LUI.MW3Ports = InheritFrom(LUI.UIElement)
LUI.MW3Ports.Buttons = {}

LUI.MW3Ports.MapFeeder = function(menu, list)
    LUI.MW3Ports.Buttons = {}
    if not ensure_mw3_maps() then return end

    local iw5_maps = package.loaded["data.iw5_maps"]
    for idx = 1, #iw5_maps do
        local mapData = iw5_maps[idx]
        if mapData.mw3_port then
            local selectMapEvent = MBh.EmitEventToRoot({ name = "select_map_new", idx = idx, game = "iw5" })
            local updateMapEvent = MBh.EmitEventToRoot({ name = "update_map_new", idx = idx, game = "iw5" })
            local isSelectedMap = mapData.loadName == Engine.GetDvarString("ui_mapname")

            local buttonData = {
                button_text = Engine.Localize(mapData.name),
                variant = GenericButtonSettings.Variants.FlatButton,
                content_margin = 0,
                content_width = 60,
                button_over_func = updateMapEvent
            }
            if isSelectedMap then
                buttonData.text_default_color = Colors.mw1_green
            end

            local mapButton = list:AddButton(Engine.Localize(mapData.name), selectMapEvent, nil, nil, nil, buttonData)
            mapButton.listDefaultFocus = isSelectedMap
            mapButton:registerEventHandler("element_refresh", function(element, event)
                element:setText(Engine.Localize(mapData.name))
            end)
            LUI.MW3Ports.Buttons[#LUI.MW3Ports.Buttons + 1] = mapButton
        end
    end
end

LUI.MW3Ports.GetTabLabel = function()
    return "MW3 ports"
end

LUI.MW3Ports.GetTabReferrer = function()
    return "iw5" -- the data lives in the iw5 table (see the header)
end

LUI.MW3Ports.new = function(menu, controller)
    local state = CoD.CreateState(0, 80, 100, 200, CoD.AnchorTypes.TopLeft)
    state.alpha = 0
    local root = LUI.UIElement.new(state)
    root.id = "MW3PortsRoot"
    root:setClass(LUI.MW3Ports)
    root:registerAnimationState("disabled", { alpha = 0 })
    root:registerAnimationState("enabled", { alpha = 1 })
    root:animateToState("enabled", 1000)
    return root
end

LUI.MenuBuilder.registerType("mw3_ports_tab", LUI.MW3Ports.new)

-- HMW's AddTabs with one more tab when ported maps are installed (its tab count is a local, so
-- the whole function is replaced); the AW tab keeps its own replacement of the same function.
local base_add_tabs = LUI.MapSetup.AddTabs
LUI.MapSetup.AddTabs = function(menu)
    if not ensure_mw3_maps() then
        return base_add_tabs(menu)
    end

    local tabs = { "h1_tab", "iw4_tab", "iw5_tab", "mw3_ports_tab" }
    if LUI.AWMaps and LUI.AWMaps.MapFeeder then
        tabs = { "h1_tab", "iw4_tab", "iw5_tab", "aw_tab", "mw3_ports_tab" }
    end

    local tabManager = LUI.MenuBuilder.BuildRegisteredType("MFTabManager", {
        defState = CoD.CreateState(nil, nil, nil, nil, CoD.AnchorTypes.TopLeftRight),
        numOfTabs = #tabs
    })
    tabManager:keepRightBumperAlignedToHeader(false)
    tabManager.tabSelected = 1

    local elements = {}
    for _, name in ipairs(tabs) do
        local tab = LUI.MenuBuilder.BuildRegisteredType(name, { controller = menu.controller })
        elements[#elements + 1] = tab
        menu:addElement(tab)
    end

    elements[1]:MapFeeder(menu)

    for count = 1, #elements do
        local counter = count
        tabManager:addTab(menu.controller, elements[counter]:GetTabLabel(), function()
            menu:ChangeTab(elements[counter], tabManager)
        end)
    end

    tabManager:refreshTab(menu.controller)
    menu:addElement(tabManager)
end
