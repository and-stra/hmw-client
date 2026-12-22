-- MWX: "WORLD AT WAR" tab in the Private Match map selection, for the 23 World at War (T4) maps
-- ported to H1 with wawport + x64-zt (docs/subsystems/ports/waw-maps.md, tools/waw-port).
--
-- Same shape as ui_scripts/mw3_maps and ui_scripts/aw_maps: HMW's map selection resolves map data
-- only for its own tabs (h1 / iw4 / iw5) through local functions, so the WaW entries are appended to
-- the shared data.iw5_maps table (package.loaded["data.iw5_maps"]) and this tab reports itself as
-- "iw5". The entries carry waw_port so the other feeders skip them.
--
-- Only installed usermaps are listed: the client writes the GAME\hmw-usermaps folder names into the
-- mwx_usermaps dvar at startup (fastfiles.cpp, N35).
--
-- description is one plain English line about the place (reviewed by the user, no em dashes);
-- image is the port's own loading screen (work\stage\mwx_ui_waw, loadscreen_mp_waw_<x>).
if not Engine.InFrontend() or not Engine.IsMultiplayer() then return end
if not LUI.MapSetup or not LUI.IW5Maps or not package or not package.loaded then return end

local waw_all = {
    { loadName = "mp_waw_airfield", name = "Airfield", description = "A wrecked Pacific airfield with a downed bomber in the middle", image = "loadscreen_mp_waw_airfield" },
    { loadName = "mp_waw_asylum", name = "Asylum", description = "A dark hospital of wards, corridors and padded cells", image = "loadscreen_mp_waw_asylum" },
    { loadName = "mp_waw_bgate", name = "Banzai", description = "A rain soaked Japanese gate and bunker line", image = "loadscreen_mp_waw_bgate" },
    { loadName = "mp_waw_castle", name = "Castle", description = "A Japanese hilltop castle above a stone courtyard", image = "loadscreen_mp_waw_castle" },
    { loadName = "mp_waw_courtyard", name = "Courtyard", description = "A burning Japanese courtyard with a temple gate", image = "loadscreen_mp_waw_courtyard" },
    { loadName = "mp_waw_docks", name = "Docks", description = "A harbour of cranes, crates and deep water", image = "loadscreen_mp_waw_docks" },
    { loadName = "mp_waw_dome", name = "Dome", description = "A walled Berlin compound around a shattered dome", image = "loadscreen_mp_waw_dome" },
    { loadName = "mp_waw_downfall", name = "Downfall", description = "The Reichstag in ruins under artillery fire", image = "loadscreen_mp_waw_downfall" },
    { loadName = "mp_waw_drum", name = "Drum", description = "A jungle clearing of huts and supply drums", image = "loadscreen_mp_waw_drum" },
    { loadName = "mp_waw_hangar", name = "Hangar", description = "A vast aircraft hangar with a wrecked plane inside", image = "loadscreen_mp_waw_hangar" },
    { loadName = "mp_waw_kneedeep", name = "Knee Deep", description = "Flooded trenches and palm trees in a swamp", image = "loadscreen_mp_waw_kneedeep" },
    { loadName = "mp_waw_kwai", name = "Kwai", description = "A jungle bridge over a river gorge", image = "loadscreen_mp_waw_kwai" },
    { loadName = "mp_waw_makin", name = "Makin", description = "A tropical beach of palm huts above a lagoon", image = "loadscreen_mp_waw_makin" },
    { loadName = "mp_waw_makin_day", name = "Makin Day", description = "Makin in daylight, white sand and shallow water", image = "loadscreen_mp_waw_makin_day" },
    { loadName = "mp_waw_nachtfeuer", name = "Nightfire", description = "A burning village at night, lit by the fires", image = "loadscreen_mp_waw_nachtfeuer" },
    { loadName = "mp_waw_outskirts", name = "Outskirts", description = "Rubble streets on the edge of Berlin with a tank", image = "loadscreen_mp_waw_outskirts" },
    { loadName = "mp_waw_roundhouse", name = "Roundhouse", description = "A rail roundhouse of locomotives and coal", image = "loadscreen_mp_waw_roundhouse" },
    { loadName = "mp_waw_seelow", name = "Seelow", description = "Open heights of trenches, a farmhouse and a river", image = "loadscreen_mp_waw_seelow" },
    { loadName = "mp_waw_shrine", name = "Shrine", description = "A hillside shrine above a coastal village", image = "loadscreen_mp_waw_shrine" },
    { loadName = "mp_waw_stalingrad", name = "Stalingrad", description = "The Stalingrad factory district in ruins", image = "loadscreen_mp_waw_stalingrad" },
    { loadName = "mp_waw_suburban", name = "Suburban", description = "A Berlin suburb of houses, gardens and fences", image = "loadscreen_mp_waw_suburban" },
    { loadName = "mp_waw_subway", name = "Subway", description = "A metro station under a ruined city", image = "loadscreen_mp_waw_subway" },
    { loadName = "mp_waw_vodka", name = "Vodka", description = "A Russian village with a wooden church", image = "loadscreen_mp_waw_vodka" },
}

local waw_ready = false
local waw_count = 0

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

-- Appends the installed ports to data.iw5_maps one time; every entry carries waw_port so the stock
-- and the other ports' feeders skip them.
local function ensure_waw_maps()
    if waw_ready then return waw_count > 0 end
    waw_ready = true

    local iw5_maps = package.loaded["data.iw5_maps"]
    if type(iw5_maps) ~= "table" then return false end

    local installed = installed_names()
    for _, map in ipairs(waw_all) do
        if installed[map.loadName] then
            map.game = "World at War"
            map.waw_port = true
            table.insert(iw5_maps, map)
            waw_count = waw_count + 1
        end
    end
    return waw_count > 0
end

-- The other tabs' feeders must not list the WaW entries: wrap the current feeder and take them out
-- while it runs (the MW3 and AW wrappers keep doing the same for their own entries).
local iw5_feeder = LUI.IW5Maps.MapFeeder
LUI.IW5Maps.MapFeeder = function(...)
    if not ensure_waw_maps() then
        return iw5_feeder(...)
    end

    local iw5_maps = package.loaded["data.iw5_maps"]
    local removed = {}
    for i = #iw5_maps, 1, -1 do
        if type(iw5_maps[i]) == "table" and iw5_maps[i].waw_port then
            table.insert(removed, 1, { index = i, entry = table.remove(iw5_maps, i) })
        end
    end
    local ok, err = pcall(iw5_feeder, ...)
    for _, item in ipairs(removed) do
        table.insert(iw5_maps, item.index, item.entry)
    end
    if not ok then error(err) end
end

LUI.WAWMaps = InheritFrom(LUI.UIElement)
LUI.WAWMaps.Buttons = {}

LUI.WAWMaps.MapFeeder = function(menu, list)
    LUI.WAWMaps.Buttons = {}
    if not ensure_waw_maps() then return end

    local iw5_maps = package.loaded["data.iw5_maps"]
    for idx = 1, #iw5_maps do
        local mapData = iw5_maps[idx]
        if type(mapData) == "table" and mapData.waw_port then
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
            LUI.WAWMaps.Buttons[#LUI.WAWMaps.Buttons + 1] = mapButton
        end
    end
end

LUI.WAWMaps.GetTabLabel = function()
    return "WORLD AT WAR"
end

LUI.WAWMaps.GetTabReferrer = function()
    return "iw5" -- see the header: the data lives in the iw5 table
end

LUI.WAWMaps.new = function(menu, controller)
    local state = CoD.CreateState(0, 80, 100, 200, CoD.AnchorTypes.TopLeft)
    state.alpha = 0
    local root = LUI.UIElement.new(state)
    root.id = "WAWMapsRoot"
    root:setClass(LUI.WAWMaps)
    root:registerAnimationState("disabled", { alpha = 0 })
    root:registerAnimationState("enabled", { alpha = 1 })
    root:animateToState("enabled", 1000)
    return root
end

LUI.MenuBuilder.registerType("waw_tab", LUI.WAWMaps.new)

-- HMW's AddTabs with the World at War tab after the ones the other ports add (its tab count is a
-- local, so the whole function is replaced). Without installed WaW maps HMW's own list is used.
local base_add_tabs = LUI.MapSetup.AddTabs
LUI.MapSetup.AddTabs = function(menu)
    if not ensure_waw_maps() then
        return base_add_tabs(menu)
    end

    local names = { "h1_tab", "iw4_tab", "iw5_tab" }
    if LUI.AWMaps and LUI.AWMaps.MapFeeder then
        names[#names + 1] = "aw_tab"
    end
    names[#names + 1] = "waw_tab"

    local tabManager = LUI.MenuBuilder.BuildRegisteredType("MFTabManager", {
        defState = CoD.CreateState(nil, nil, nil, nil, CoD.AnchorTypes.TopLeftRight),
        numOfTabs = #names
    })
    tabManager:keepRightBumperAlignedToHeader(false)
    tabManager.tabSelected = 1

    local tabs = {}
    for _, name in ipairs(names) do
        local tab = LUI.MenuBuilder.BuildRegisteredType(name, { controller = menu.controller })
        tabs[#tabs + 1] = tab
        menu:addElement(tab)
    end

    tabs[1]:MapFeeder(menu)

    for count = 1, #tabs do
        local counter = count
        tabManager:addTab(menu.controller, tabs[counter]:GetTabLabel(), function()
            menu:ChangeTab(tabs[counter], tabManager)
        end)
    end

    tabManager:refreshTab(menu.controller)
    menu:addElement(tabManager)
end
