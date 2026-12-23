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
-- name is the name WaW itself shows, read from the game's own localized tables
-- (work\waw\waw_map_names.py): the MPUI_<ZONE> key of the base maps and, for the DLC maps, the retail
-- name of the PATCH_<ZONE> key, because their MPUI_* entries are pre-release leftovers (mp_kwai is
-- "Kwai" there, mp_docks "Docks", mp_stalingrad "Stalingrad" with the placeholder text "Stalingrad map
-- description"; the retail names are Banzai, Sub Pens and Corrosion). The loadName stays the zone name.
--
-- description is one plain English line per map, written from the map's own loading screen and WaW's
-- description, with the setting from the map script (marines vs japanese = Pacific, russian vs german
-- = Europe). No em dashes. image is the port's own card (work\stage\mwx_ui_waw); docks and subway
-- ship "Temp" placeholder art in WaW, so their card is the map's own compass picture instead.
if not Engine.InFrontend() or not Engine.IsMultiplayer() then return end
if not LUI.MapSetup or not LUI.IW5Maps or not package or not package.loaded then return end

-- CLEAN-NIGHT step 2.1 (user, 23 Dec: WaW is parked completely): one switch, default off. Off means
-- no WORLD AT WAR tab, no WaW rows in data.iw5_maps and no wrapping of HMW's map feeder - the
-- client also leaves the mp_waw_* entries out of mwx_usermaps and out of the arena store
-- (armies::waw_maps_enabled in the C++ side). `mwx_waw_maps 1` brings the ports back.
local waw_ok, waw_on = pcall(function() return Engine.GetDvarBool("mwx_waw_maps") end)
if not waw_ok or not waw_on then return end

local waw_all = {
    { loadName = "mp_waw_airfield", name = "Airfield", description = "A wrecked plane on a Pacific beach at the end of the runway", image = "loadscreen_mp_waw_airfield" },
    { loadName = "mp_waw_asylum", name = "Asylum", description = "Dark wards and corridors of an asylum at night", image = "loadscreen_mp_waw_asylum" },
    { loadName = "mp_waw_bgate", name = "Breach", description = "A shelled gate and wet streets in Berlin", image = "loadscreen_mp_waw_bgate" },
    { loadName = "mp_waw_castle", name = "Castle", description = "A Japanese hilltop castle above the mist", image = "loadscreen_mp_waw_castle" },
    { loadName = "mp_waw_courtyard", name = "Courtyard", description = "A burning Japanese courtyard and temple", image = "loadscreen_mp_waw_courtyard" },
    { loadName = "mp_waw_docks", name = "Sub Pens", description = "A harbour of submarine pens, cranes and deep water", image = "loadscreen_mp_waw_docks" },
    { loadName = "mp_waw_dome", name = "Dome", description = "The ruined top floor and dome of the Reichstag", image = "loadscreen_mp_waw_dome" },
    { loadName = "mp_waw_downfall", name = "Downfall", description = "The Reichstag in ruins under artillery fire", image = "loadscreen_mp_waw_downfall" },
    { loadName = "mp_waw_drum", name = "Battery", description = "A gun battery on a harbour at dusk", image = "loadscreen_mp_waw_drum" },
    { loadName = "mp_waw_hangar", name = "Hangar", description = "A vast aircraft hangar with a plane inside", image = "loadscreen_mp_waw_hangar" },
    { loadName = "mp_waw_kneedeep", name = "Knee Deep", description = "Huts on stilts in a flooded swamp", image = "loadscreen_mp_waw_kneedeep" },
    { loadName = "mp_waw_kwai", name = "Banzai", description = "A wooden bridge over a jungle river with a Japanese flag", image = "loadscreen_mp_waw_kwai" },
    { loadName = "mp_waw_makin", name = "Makin", description = "A palm hut on a beach at dusk", image = "loadscreen_mp_waw_makin" },
    { loadName = "mp_waw_makin_day", name = "Makin Day", description = "Makin in daylight, white sand and shallow water", image = "loadscreen_mp_waw_makin_day" },
    { loadName = "mp_waw_nachtfeuer", name = "Nightfire", description = "A burning Berlin street at night", image = "loadscreen_mp_waw_nachtfeuer" },
    { loadName = "mp_waw_outskirts", name = "Outskirts", description = "A country village on the edge of Berlin", image = "loadscreen_mp_waw_outskirts" },
    { loadName = "mp_waw_roundhouse", name = "Roundhouse", description = "A rail yard of sheds, trains and smoke", image = "loadscreen_mp_waw_roundhouse" },
    { loadName = "mp_waw_seelow", name = "Seelow", description = "Trenches and a bridge over the river at Seelow", image = "loadscreen_mp_waw_seelow" },
    { loadName = "mp_waw_shrine", name = "Cliffside", description = "Cliffs above the sea with a Japanese bunker", image = "loadscreen_mp_waw_shrine" },
    { loadName = "mp_waw_stalingrad", name = "Corrosion", description = "A factory yard in Stalingrad", image = "loadscreen_mp_waw_stalingrad" },
    { loadName = "mp_waw_suburban", name = "Upheaval", description = "A Berlin suburb of houses, gardens and fences", image = "loadscreen_mp_waw_suburban" },
    { loadName = "mp_waw_subway", name = "Station", description = "A metro station under a ruined city", image = "loadscreen_mp_waw_subway" },
    { loadName = "mp_waw_vodka", name = "Revolution", description = "A wooden church in a Russian village", image = "loadscreen_mp_waw_vodka" },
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
