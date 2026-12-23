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
-- `image` is the large loadscreen_<map> material in mwx_ui (20 Dec: preview_<map> is only 324x184 and looked blurry). A port
-- without a card in mwx_ui keeps "" (checkerboard) - add its card to mwx_ui first (tools\mw3-port\stage-cards.ps1).
-- CLEAN-STATE M12 (14 Dec): the cards were in the zone but this list still said "", so neither the tab
-- nor the lobby card used them.
--
-- MAPTEXT (21 Dec): `description` is the one-line text under the map name (stock MWR style, <= 78
-- characters, the stock MWR/MW2/MW3 set runs 27-85) and `game` is the second, smaller line. Until
-- then `description` carried the game name and `game` was set for every entry in ensure_mw3_maps(),
-- so the details window printed "Modern Warfare 3 (DLC)" twice and no map text at all. Where HMW
-- ships the MW3 text already (eng_hmw_common, e.g. MPUI_DESC_MAP_VILLAGE) the key is used so the
-- other languages keep working; the DLC/Face Off maps HMW has no row for carry a written one-line
-- text (marked "written" in reports\SIDE-MAPTEXT.md). The .arena of a port keeps the game name in
-- its own `description` field; the select window reads this table, not the arena.
local mw3_all = {
    { loadName = "mp_hillside_ss", name = "Getaway", description = "Hillside villa with a pool. Tight fights in and around the house.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_hillside_ss" },
    { loadName = "mp_aground_ss", name = "Aground", description = "Stranded ship on a rocky coast. Fights across the wreck and cliffs.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_aground_ss" },
    { loadName = "mp_boardwalk", name = "Boardwalk", description = "Seaside boardwalk. Open beach lanes and tight shop fronts.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_boardwalk" },
    { loadName = "mp_burn_ss", name = "U-Turn", description = "Desert scrap yard. Fast fights between wrecks and containers.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_burn_ss" },
    { loadName = "mp_cement", name = "Foundation", description = "Cement plant. Fights among silos, catwalks and conveyor belts.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_cement" },
    -- mp_courtyard_ss (Erosion) is a stock HMW MW3 map (data.iw5_maps, own loadscreen card): not listed here (CLEAN-STATE M12)
    { loadName = "mp_crosswalk_ss", name = "Intersection", description = "City alley crossing. Tight corners and short sightlines.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_crosswalk_ss" },
    { loadName = "mp_italy", name = "Piazza", description = "Italian seaside town. Narrow streets around a sunlit piazza.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_italy" },
    { loadName = "mp_meteora", name = "Sanctuary", description = "Monastery on a cliff top. Long drops and tight stone paths.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_meteora" },
    { loadName = "mp_moab", name = "Gulch", description = "Desert village and oil field. Long sightlines and tight huts.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_moab" },
    { loadName = "mp_morningwood", name = "Blackbox", description = "MPUI_DESC_MAP_MORNINGWOOD", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_morningwood" },
    { loadName = "mp_nola", name = "Parish", description = "New Orleans parish. Fights around a church and flooded streets.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_nola" },
    { loadName = "mp_overwatch", name = "Overwatch", description = "MPUI_DESC_MAP_OVERWATCH", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_overwatch" },
    { loadName = "mp_park", name = "Liberation", description = "Central Park at night. Open lawns and long bridge sightlines.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_park" },
    { loadName = "mp_qadeem", name = "Oasis", description = "Desert oasis resort. Pools, terraces and open sightlines.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_qadeem" },
    { loadName = "mp_restrepo_ss", name = "Lookout", description = "Afghan hilltop outpost. Steep paths and tight fights.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_restrepo_ss" },
    { loadName = "mp_roughneck", name = "Offshore", description = "Oil rig at sea. Tight walkways above open water.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_roughneck" },
    { loadName = "mp_shipbreaker", name = "Decommission", description = "Ship-breaking yard. Fights across beached hulls and scrap.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_shipbreaker" },
    { loadName = "mp_six_ss", name = "Vortex", description = "Farmland under a tornado. Tight fights around the wreckage.", game = "Modern Warfare 3 DLC", image = "loadscreen_mp_six_ss" },
    -- E1 (17 Dec, user): mp_terminal_cls removed (duplicate of MW2 Terminal; archived).
    -- MW3-AFTERNOON: the four base maps + Village (HMW's own iw5_maps table has 12 stock maps;
    -- these are not among them, so a ported usermap needs an entry here to be selectable).
    { loadName = "mp_carbon", name = "Carbon", description = "Hillside oil refinery. Tight interiors and open loading yards.", game = "Modern Warfare 3", image = "loadscreen_mp_carbon" },
    { loadName = "mp_exchange", name = "Downturn", description = "New York financial district. Long sightlines down the main street.", game = "Modern Warfare 3", image = "loadscreen_mp_exchange" },
    { loadName = "mp_interchange", name = "Interchange", description = "Desert highway interchange. Fast fights around parked traffic.", game = "Modern Warfare 3", image = "loadscreen_mp_interchange" },
    { loadName = "mp_radar", name = "Outpost", description = "MPUI_DESC_MAP_RADAR", game = "Modern Warfare 3", image = "loadscreen_mp_radar" },
    { loadName = "mp_village", name = "Village", description = "MPUI_DESC_MAP_VILLAGE", game = "Modern Warfare 3", image = "loadscreen_mp_village" },
    -- P2 (23 Dec): the eight Plutonium MW3 ports (MERGE-11 plut-maps) were never in this table, so
    -- the MW3 tab could not list them and their arena carried the game name "Plutonium MW3 port" as
    -- the only text. Written texts, one line of stock-MWR length like the rows above.
    { loadName = "mp_boomtown", name = "Western Paradise", description = "Western town of timber fronts. Close fights on a dusty main street.", game = "Modern Warfare 3", image = "loadscreen_mp_boomtown" },
    { loadName = "mp_cha_quad", name = "Monastery", description = "Cliff-side monastery. Long courtyards and tight cloister lanes.", game = "Modern Warfare 3", image = "loadscreen_mp_cha_quad" },
    { loadName = "mp_firingrange", name = "Firing Range", description = "Narrow jungle shooting lanes. Fast duels with little cover.", game = "Modern Warfare 3", image = "loadscreen_mp_firingrange" },
    { loadName = "mp_melee_resort", name = "Melee Resort", description = "Hillside resort hotel. Tight rooms and a pool terrace.", game = "Modern Warfare 3", image = "loadscreen_mp_melee_resort" },
    { loadName = "mp_nuked", name = "Nuketown", description = "Twin suburban houses on a test street. Frantic close fights.", game = "Modern Warfare 3", image = "loadscreen_mp_nuked" },
    { loadName = "mp_raid", name = "Raid", description = "Beverly Hills estate. Fast fights around the mansion and pool.", game = "Modern Warfare 3", image = "loadscreen_mp_raid" },
    { loadName = "mp_tunisia", name = "Tunisia", description = "North African town. Rooftop lanes above narrow alleys.", game = "Modern Warfare 3", image = "loadscreen_mp_tunisia" },
    { loadName = "mp_wasteland_sh", name = "Short Wasteland", description = "Wasteland cut down. Open field with a few concrete shelters.", game = "Modern Warfare 3", image = "loadscreen_mp_wasteland_sh" },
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
            -- description and game come from the table (MAPTEXT, 21 Dec); the feeder's details
            -- window reads both fields
            map.mw3_port = true
            table.insert(iw5_maps, map)
            count = count + 1
        end
    end
    return count > 0
end

-- CLEAN-FIX-3 C1 (16 Dec): one MW3 tab. ensure_mw3_maps() appends the installed ports to
-- data.iw5_maps, so HMW's own "MW3 (2011)" / iw5 tab now lists them alongside the stock MW3 maps.
-- We no longer hide the mw3_port entries from the iw5 feeder; this wrapper just guarantees the
-- append has run before the feeder builds. The aw wrapper this chains into still removes aw_port
-- entries, so AW maps do NOT leak into the MW3 tab. The separate MW3 ports tab is dropped (AddTabs).
local iw5_feeder = LUI.IW5Maps.MapFeeder
LUI.IW5Maps.MapFeeder = function(...)
    ensure_mw3_maps()
    return iw5_feeder(...)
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

    -- CLEAN-FIX-3 C1: no separate MW3 ports tab; the ports live in the iw5 ("MW3 (2011)") tab.
    local tabs = { "h1_tab", "iw4_tab", "iw5_tab" }
    if LUI.AWMaps and LUI.AWMaps.MapFeeder then
        tabs = { "h1_tab", "iw4_tab", "iw5_tab", "aw_tab" }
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
