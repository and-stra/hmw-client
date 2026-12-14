-- MWX: "AW (2014)" tab in the Private Match map selection, for Advanced Warfare maps ported to H1 with x64-zt
-- (docs/aw-map-porting.md). HMW's map selection (hmw_files.ff: ui_scripts/mp/map_selection) resolves map data
-- only for its own tabs (h1 / iw4 / iw5) through local functions, so the AW maps are appended to the shared
-- iw5 data table (package.loaded["data.iw5_maps"]) and the AW tab reports itself as "iw5". The MW3 tab's
-- feeder hides them again.
if not Engine.InFrontend() or not Engine.IsMultiplayer() then return end
if not LUI.MapSetup or not LUI.IW5Maps or not package or not package.loaded then return end

-- Advanced Warfare maps (community H1 ports in GAME\hmw-usermaps\<loadName>\); only installed ones are listed
local aw_all = {
    { loadName = "mp_refraction", name = "Ascend", description = "MPUI_DESC_MAP_REFRACTION", image = "loadscreen_mp_refraction", game = "Advanced Warfare" },
    { loadName = "mp_dam", name = "Atlas Gorge", description = "MPUI_DESC_MAP_DAM", image = "loadscreen_mp_dam", game = "Advanced Warfare" },
    { loadName = "mp_lab2", name = "Bio Lab", description = "MPUI_DESC_MAP_LAB2", image = "loadscreen_mp_lab2", game = "Advanced Warfare" },
    { loadName = "mp_spark", name = "Chop Shop", description = "MPUI_DESC_MAP_SPARK", image = "s1_loadscreen_mp_spark", game = "Advanced Warfare" },
    { loadName = "mp_climate_3", name = "Climate", description = "MPUI_DESC_MAP_CLIMATE_3", image = "loadscreen_mp_climate_3", game = "Advanced Warfare" },
    { loadName = "mp_comeback", name = "Comeback", description = "MPUI_DESC_MAP_COMEBACK", image = "loadscreen_mp_comeback", game = "Advanced Warfare" },
    { loadName = "mp_sector17", name = "Compound", description = "MPUI_DESC_MAP_SECTOR17", image = "loadscreen_mp_sector17", game = "Advanced Warfare" },
    { loadName = "mp_lost", name = "Core", description = "MPUI_DESC_MAP_LOST", image = "loadscreen_mp_lost", game = "Advanced Warfare" },
    { loadName = "mp_laser2", name = "Defender", description = "MPUI_DESC_MAP_LASER2", image = "loadscreen_mp_laser2", game = "Advanced Warfare" },
    { loadName = "mp_detroit", name = "Detroit", description = "MPUI_DESC_MAP_DETROIT", image = "loadscreen_mp_detroit", game = "Advanced Warfare" },
    { loadName = "mp_torqued", name = "Drift", description = "MPUI_DESC_MAP_TORQUED", image = "loadscreen_mp_torqued", game = "Advanced Warfare" },
    { loadName = "mp_fracture", name = "Fracture", description = "MPUI_DESC_MAP_FRACTURE", image = "loadscreen_mp_fracture", game = "Advanced Warfare" },
    { loadName = "mp_greenband", name = "Greenband", description = "MPUI_DESC_MAP_GREENBAND", image = "loadscreen_mp_greenband", game = "Advanced Warfare" },
    { loadName = "mp_levity", name = "Horizon", description = "MPUI_DESC_MAP_LEVITY", image = "loadscreen_mp_levity", game = "Advanced Warfare" },
    { loadName = "mp_instinct", name = "Instinct", description = "MPUI_DESC_MAP_INSTINCT", image = "loadscreen_mp_instinct", game = "Advanced Warfare" },
    { loadName = "mp_kremlin", name = "Kremlin", description = "MPUI_DESC_MAP_KREMLIN", image = "loadscreen_mp_kremlin", game = "Advanced Warfare" },
    { loadName = "mp_lair", name = "Overload", description = "MPUI_DESC_MAP_LAIR", image = "loadscreen_mp_lair", game = "Advanced Warfare" },
    { loadName = "mp_bigben2", name = "Parliament", description = "MPUI_DESC_MAP_BIGBEN2", image = "loadscreen_mp_bigben2", game = "Advanced Warfare" },
    { loadName = "mp_perplex_1", name = "Perplex", description = "MPUI_DESC_MAP_PERPLEX_1", image = "loadscreen_mp_perplex_1", game = "Advanced Warfare" },
    { loadName = "mp_liberty", name = "Quarantine", description = "MPUI_DESC_MAP_LIBERTY", image = "loadscreen_mp_liberty", game = "Advanced Warfare" },
    { loadName = "mp_recovery", name = "Recovery", description = "MPUI_DESC_MAP_RECOVERY", image = "loadscreen_mp_recovery", game = "Advanced Warfare" },
    { loadName = "mp_venus", name = "Retreat", description = "MPUI_DESC_MAP_VENUS", image = "loadscreen_mp_venus", game = "Advanced Warfare" },
    { loadName = "mp_prison", name = "Riot", description = "MPUI_DESC_MAP_PRISON", image = "loadscreen_mp_prison", game = "Advanced Warfare" },
    { loadName = "mp_clowntown3", name = "Sideshow", description = "MPUI_DESC_MAP_CLOWNTOWN3", image = "loadscreen_mp_clowntown3", game = "Advanced Warfare" },
    { loadName = "mp_blackbox", name = "Site 244", description = "MPUI_DESC_MAP_BLACKBOX", image = "loadscreen_mp_blackbox", game = "Advanced Warfare" },
    { loadName = "mp_highrise2", name = "Skyrise", description = "MPUI_DESC_MAP_HIGHRISE2", image = "loadscreen_mp_highrise2", game = "Advanced Warfare" },
    { loadName = "mp_solar", name = "Solar", description = "MPUI_DESC_MAP_SOLAR", image = "loadscreen_mp_solar", game = "Advanced Warfare" },
    { loadName = "mp_seoul2", name = "Swarm", description = "MPUI_DESC_MAP_SEOUL2", image = "loadscreen_mp_seoul2", game = "Advanced Warfare" },
    { loadName = "mp_terrace", name = "Terrace", description = "MPUI_DESC_MAP_TERRACE", image = "s1_loadscreen_mp_terrace", game = "Advanced Warfare" },
    { loadName = "mp_urban", name = "Urban", description = "MPUI_DESC_MAP_URBAN", image = "s1_loadscreen_mp_urban", game = "Advanced Warfare" },
}

-- The lobby map card used to get an EMPTY image name for maps the engine's map table did not know,
-- which drew as a checkerboard (L9, 8 Dec). Since the arena list holds every AW map (arena.cpp, 128
-- slots) the engine passes the arena's `mapimage` itself: with the old LUI.MPLobbyMap.SetMapImage
-- wrapper disabled the private-match card shows the real image and "ATLAS GORGE" (verified 9 Dec),
-- so the wrapper is gone. The table stays - fix_details_lines uses it to spot the AW entries.
local aw_image = {}
for _, map in ipairs(aw_all) do
    aw_image[map.loadName] = map.image
end

-- AWFIX: the AW descriptions are two lines (the stock MWR ones are one) and the details window puts
-- the game label ("Advanced Warfare", one line) 20 px under the description, so the second line ran
-- into it (map_selection_new.lua AddDetailsWindow). The description itself wraps correctly; hiding
-- the game label for the AW maps is enough (the tab already says AW (2014), and the label read like
-- placeholder text). The other tabs get it back.
local function fix_details_lines(root, is_aw)
    local game = root:getFirstDescendentById("mapsetup_mapgame")
    if game == nil then
        return
    end
    if is_aw then
        game:hide()
    else
        game:show()
    end
end

-- The details update is an event emitted to the root (asynchronously), so hiding the label from the
-- button's over handler would run before HMW's UpdateMap re-shows the window. Wrap the emit instead:
-- the returned function updates the details first, then fixes the label.
if MBh and type(MBh.EmitEventToRoot) == "function" and not MBh.mwx_aw_details then
    MBh.mwx_aw_details = true
    local base_emit = MBh.EmitEventToRoot
    MBh.EmitEventToRoot = function(event, ...)
        local emit = base_emit(event, ...)
        if type(event) ~= "table" or event.name ~= "update_map_new" or type(emit) ~= "function" then
            return emit
        end
        return function(...)
            local result = emit(...)
            local root = Engine.GetLuiRoot()
            local menu = root and root:getFirstDescendentById("mapsetup_root")
            if menu then
                local is_aw = false
                local iw5_maps = package.loaded and package.loaded["data.iw5_maps"]
                if iw5_maps and event.idx and iw5_maps[event.idx] then
                    is_aw = aw_image[iw5_maps[event.idx].loadName] ~= nil
                end
                fix_details_lines(menu, is_aw)
            end
            return result
        end
    end
end

-- M2: the map probe (Engine.ControllerHasMap) is an engine/database call. Running it here executes it
-- on a LUI (re)start (entering the lobby / starting a match) and killed the client at one point. The
-- AW maps are only needed when the map setup menu is built, so the probe runs lazily there.
-- CLEAN-STATE (14 Dec): the AW entries are marked (aw_port) instead of remembered by index range. The
-- MW3 ports wrapper (ui_scripts/mw3_maps) removes and re-inserts its own entries around this one, so a
-- remembered range went stale; table.remove past the end then returned nothing and
-- table.insert(removed, 1, <nothing>) put the number 1 into data.iw5_maps ("attempt to index a
-- number value" in the MW3 tab feeder, menu stack lost).
local aw_count = 0
local aw_ready = false
local function ensure_aw_maps()
    if aw_ready then
        return aw_count > 0
    end
    aw_ready = true

    local iw5_maps = package.loaded["data.iw5_maps"]
    if type(iw5_maps) ~= "table" then
        return false
    end

    -- N35: only installed usermaps (the client writes the list into the mwx_usermaps dvar at startup;
    -- no Engine call that touches the database here - ControllerHasMap never filtered and killed the
    -- client at one point, M2).
    local installed_names = nil
    local function is_installed(load_name)
        if installed_names == nil then
            installed_names = {}
            local ok, value = pcall(function() return Engine.GetDvarString("mwx_usermaps") end)
            if ok and type(value) == "string" then
                for name in string.gmatch(value, "[^,]+") do
                    installed_names[name] = true
                end
            end
        end
        return installed_names[load_name] == true
    end

    local installed = {}
    for _, map in ipairs(aw_all) do
        if is_installed(map.loadName) then
            table.insert(installed, map)
        end
    end
    if #installed == 0 then
        return false
    end

    for _, map in ipairs(installed) do
        map.aw_port = true
        table.insert(iw5_maps, map)
    end
    aw_count = #installed
    return true
end

-- MW3 tab: hide the appended AW entries while it builds its buttons
local iw5_feeder = LUI.IW5Maps.MapFeeder
LUI.IW5Maps.MapFeeder = function(...)
    if not ensure_aw_maps() then
        return iw5_feeder(...)
    end

    local iw5_maps = package.loaded["data.iw5_maps"]
    local removed = {}
    for i = #iw5_maps, 1, -1 do
        if type(iw5_maps[i]) == "table" and iw5_maps[i].aw_port then
            table.insert(removed, 1, { index = i, entry = table.remove(iw5_maps, i) })
        end
    end
    local ok, err = pcall(iw5_feeder, ...)
    for _, item in ipairs(removed) do
        table.insert(iw5_maps, item.index, item.entry)
    end
    if not ok then error(err) end
end

LUI.AWMaps = InheritFrom(LUI.UIElement)
LUI.AWMaps.Buttons = {}

LUI.AWMaps.MapFeeder = function(menu, list)
    LUI.AWMaps.Buttons = {}
    if not ensure_aw_maps() then
        return
    end

    local iw5_maps = package.loaded["data.iw5_maps"]
    for idx = 1, #iw5_maps do
        local mapData = iw5_maps[idx]
        if type(mapData) == "table" and mapData.aw_port then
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
        LUI.AWMaps.Buttons[#LUI.AWMaps.Buttons + 1] = mapButton
        end
    end
end

LUI.AWMaps.GetTabLabel = function()
    return "AW (2014)"
end

LUI.AWMaps.GetTabReferrer = function()
    return "iw5" -- see the header: the data lives in the iw5 table
end

LUI.AWMaps.new = function(menu, controller)
    local state = CoD.CreateState(0, 80, 100, 200, CoD.AnchorTypes.TopLeft)
    state.alpha = 0
    local root = LUI.UIElement.new(state)
    root.id = "AWMapsRoot"
    root:setClass(LUI.AWMaps)
    root:registerAnimationState("disabled", { alpha = 0 })
    root:registerAnimationState("enabled", { alpha = 1 })
    root:animateToState("enabled", 1000)
    return root
end

LUI.MenuBuilder.registerType("aw_tab", LUI.AWMaps.new)

-- HMW's AddTabs with a fourth tab (its tab count is a local, so the whole function is replaced).
-- Without installed AW maps, HMW's own tab list is used unchanged.
local base_add_tabs = LUI.MapSetup.AddTabs
LUI.MapSetup.AddTabs = function(menu)
    if not ensure_aw_maps() then
        return base_add_tabs(menu)
    end

    local tabManager = LUI.MenuBuilder.BuildRegisteredType("MFTabManager", {
        defState = CoD.CreateState(nil, nil, nil, nil, CoD.AnchorTypes.TopLeftRight),
        numOfTabs = 4
    })
    tabManager:keepRightBumperAlignedToHeader(false)
    tabManager.tabSelected = 1

    local tabs = {}
    for _, name in ipairs({ "h1_tab", "iw4_tab", "iw5_tab", "aw_tab" }) do
        local tab = LUI.MenuBuilder.BuildRegisteredType(name, { controller = menu.controller })
        tabs[#tabs + 1] = tab
        menu:addElement(tab)
    end

    tabs[1]:MapFeeder(menu)

    for count = 1, #tabs do
        local counter = count
        local tab_name = ({ "h1_tab", "iw4_tab", "iw5_tab", "aw_tab" })[count]
        tabManager:addTab(menu.controller, tabs[counter]:GetTabLabel(), function()
            menu:ChangeTab(tabs[counter], tabManager)
            -- AWFIX: back to the stock one-line details layout on the other tabs
            if tab_name ~= "aw_tab" then
                fix_details_lines(menu, false)
            end
        end)
    end

    tabManager:refreshTab(menu.controller)
    menu:addElement(tabManager)
end
