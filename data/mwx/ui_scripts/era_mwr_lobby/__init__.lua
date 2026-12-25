-- MWX era mwr: our four map tabs inside MWR's STOCK map select (SIDE, 24 Dec 2026, v12 item 2).
--
-- In era mwr HMW's frontend does not load, so the stock menus are what the player sees
-- (reports\ERA\stock-lobby.md). The stock map select ("mapsetup_menu_main",
-- ui\lui\mp_menus\mpmapsetupmenu.dec.lua) lists only MWR's own maps, from the engine's map feeder.
-- This script keeps that stock menu while the era is mwr and adds the stock tab bar (MFTabManager, as in
-- the CAC): MWR | MW2 | MW3 | AW, one row per installed map, sorted by name.
--
-- A row selects BY LOAD NAME - Engine.SetDvarString("ui_mapname", loadName) - never by a row number:
-- our ports are not in the engine feeder, so an index into it would open a different map (the
-- "wrong map opens" fault of 23 Dec).
--
-- Era gate: the replacement is installed only while MWXEra.Name() == "mwr"; era hmw and era mw2 get
-- the original build function back untouched. Nothing here calls HMW's Lua (reports\ERA\hmw-files.tsv
-- lists it: none of it is needed in era mwr).
if not Engine.InFrontend() or not Engine.IsMultiplayer() then
    return
end
if LUI == nil or LUI.onmenuopen == nil then
    return
end

LUI.MWXEraLobby = LUI.MWXEraLobby or {}
local MWX = LUI.MWXEraLobby

-- map tables for the tabs that are not MWR's own (generated from the install + our port tables)
MWX.maps = {
    iw4 = {
        { loadName = "mp_afghan", name = "Afghan", description = "Desert hills around a crashed plane. Long sightlines and open ground.", image = "loadscreen_mp_afghan", game = "Modern Warfare 2" },
        { loadName = "mp_boneyard", name = "Boneyard", description = "Aircraft graveyard. Fights between wrecks and the tower.", image = "loadscreen_mp_boneyard", game = "Modern Warfare 2" },
        { loadName = "mp_derail", name = "Derail", description = "Snowbound railyard. Long lanes around frozen train cars.", image = "loadscreen_mp_derail", game = "Modern Warfare 2" },
        { loadName = "mp_estate", name = "Estate", description = "Lakeside estate. Fights around the house, boathouse and woods.", image = "loadscreen_mp_estate", game = "Modern Warfare 2" },
        { loadName = "mp_favela", name = "Favela", description = "Brazilian shanty town. Rooftops and tight alleys.", image = "loadscreen_mp_favela", game = "Modern Warfare 2" },
        { loadName = "mp_highrise", name = "Highrise", description = "Rooftop office complex. Fast fights around the helipads.", image = "loadscreen_mp_highrise", game = "Modern Warfare 2" },
        { loadName = "mp_invasion", name = "Invasion", description = "Occupied desert town. Wide streets and broken buildings.", image = "loadscreen_mp_invasion", game = "Modern Warfare 2" },
        { loadName = "mp_quarry", name = "Quarry", description = "Open pit mine. Long sightlines from the ridge.", image = "loadscreen_mp_quarry", game = "Modern Warfare 2" },
        { loadName = "mp_rundown", name = "Rundown", description = "River village. Bridges, rooftops and tight corners.", image = "loadscreen_mp_rundown", game = "Modern Warfare 2" },
        { loadName = "mp_rust", name = "Rust", description = "Desert oil yard. Fast fights in the open.", image = "loadscreen_mp_rust", game = "Modern Warfare 2" },
        { loadName = "mp_storm", name = "mp_storm", description = "", image = "loadscreen_mp_storm", game = "Modern Warfare 2" },
        { loadName = "mp_subbase", name = "Sub Base", description = "Naval dockyard. Wide lanes between the dry docks.", image = "loadscreen_mp_subbase", game = "Modern Warfare 2" },
        { loadName = "mp_terminal", name = "Terminal", description = "Airport terminal. Fights in the gates and the plane.", image = "loadscreen_mp_terminal", game = "Modern Warfare 2" },
        { loadName = "mp_trailerpark", name = "Trailer Park", description = "Trailer park by the railway. Tight fights in the lanes.", image = "loadscreen_mp_trailerpark", game = "Modern Warfare 2" },
        { loadName = "mp_underpass", name = "Underpass", description = "Wet underpass and fields. Long lanes on the bridge.", image = "loadscreen_mp_underpass", game = "Modern Warfare 2" },
    },
    iw5 = {
        { loadName = "mp_aground_ss", name = "Aground", description = "Stranded ship on a rocky coast. Fights across the wreck and cliffs.", image = "loadscreen_mp_aground_ss", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_alpha", name = "mp_alpha", description = "", image = "loadscreen_mp_alpha", game = "Modern Warfare 3" },
        { loadName = "mp_boardwalk", name = "Boardwalk", description = "Seaside boardwalk. Open beach lanes and tight shop fronts.", image = "loadscreen_mp_boardwalk", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_bootleg", name = "Bootleg", description = "Istanbul back streets. Tight corners and long side lanes.", image = "loadscreen_mp_bootleg", game = "Modern Warfare 3" },
        { loadName = "mp_bravo", name = "mp_bravo", description = "", image = "loadscreen_mp_bravo", game = "Modern Warfare 3" },
        { loadName = "mp_burn_ss", name = "U-Turn", description = "Desert scrap yard. Fast fights between wrecks and containers.", image = "loadscreen_mp_burn_ss", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_carbon", name = "Carbon", description = "Hillside oil refinery. Tight interiors and open loading yards.", image = "loadscreen_mp_carbon", game = "Modern Warfare 3" },
        { loadName = "mp_cement", name = "Foundation", description = "Cement plant. Fights among silos, catwalks and conveyor belts.", image = "loadscreen_mp_cement", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_compact", name = "mp_compact", description = "", image = "loadscreen_mp_compact", game = "Modern Warfare 3" },
        { loadName = "mp_crosswalk_ss", name = "Intersection", description = "City alley crossing. Tight corners and short sightlines.", image = "loadscreen_mp_crosswalk_ss", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_dome", name = "Dome", description = "Desert bunker on a hill. Fast fights around the dome.", image = "loadscreen_mp_dome", game = "Modern Warfare 3" },
        { loadName = "mp_exchange", name = "Downturn", description = "New York financial district. Long sightlines down the main street.", image = "loadscreen_mp_exchange", game = "Modern Warfare 3" },
        { loadName = "mp_hardhat", name = "Hardhat", description = "Construction site. Fights between containers and scaffolds.", image = "loadscreen_mp_hardhat", game = "Modern Warfare 3" },
        { loadName = "mp_hillside_ss", name = "Getaway", description = "Hillside villa with a pool. Tight fights in and around the house.", image = "loadscreen_mp_hillside_ss", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_interchange", name = "Interchange", description = "Desert highway interchange. Fast fights around parked traffic.", image = "loadscreen_mp_interchange", game = "Modern Warfare 3" },
        { loadName = "mp_italy", name = "Piazza", description = "Italian seaside town. Narrow streets around a sunlit piazza.", image = "loadscreen_mp_italy", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_lambeth", name = "mp_lambeth", description = "", image = "loadscreen_mp_lambeth", game = "Modern Warfare 3" },
        { loadName = "mp_meteora", name = "Sanctuary", description = "Monastery on a cliff top. Long drops and tight stone paths.", image = "loadscreen_mp_meteora", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_moab", name = "Gulch", description = "Desert village and oil field. Long sightlines and tight huts.", image = "loadscreen_mp_moab", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_mogadishu", name = "mp_mogadishu", description = "", image = "loadscreen_mp_mogadishu", game = "Modern Warfare 3" },
        { loadName = "mp_morningwood", name = "Blackbox", description = "MPUI_DESC_MAP_MORNINGWOOD", image = "loadscreen_mp_morningwood", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_nola", name = "Parish", description = "New Orleans parish. Fights around a church and flooded streets.", image = "loadscreen_mp_nola", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_nuked", name = "Nuketown", description = "Twin suburban houses on a test street. Frantic close fights.", image = "loadscreen_mp_nuked", game = "Modern Warfare 3" },
        { loadName = "mp_overwatch", name = "Overwatch", description = "MPUI_DESC_MAP_OVERWATCH", image = "loadscreen_mp_overwatch", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_paris", name = "mp_paris", description = "", image = "loadscreen_mp_paris", game = "Modern Warfare 3" },
        { loadName = "mp_park", name = "Liberation", description = "Central Park at night. Open lawns and long bridge sightlines.", image = "loadscreen_mp_park", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_plaza2", name = "mp_plaza2", description = "", image = "loadscreen_mp_plaza2", game = "Modern Warfare 3" },
        { loadName = "mp_qadeem", name = "Oasis", description = "Desert oasis resort. Pools, terraces and open sightlines.", image = "loadscreen_mp_qadeem", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_radar", name = "Outpost", description = "MPUI_DESC_MAP_RADAR", image = "loadscreen_mp_radar", game = "Modern Warfare 3" },
        { loadName = "mp_restrepo_ss", name = "Lookout", description = "Afghan hilltop outpost. Steep paths and tight fights.", image = "loadscreen_mp_restrepo_ss", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_roughneck", name = "Offshore", description = "Oil rig at sea. Tight walkways above open water.", image = "loadscreen_mp_roughneck", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_seatown", name = "Seatown", description = "Seaside village. Fights up the hill and along the beach.", image = "loadscreen_mp_seatown", game = "Modern Warfare 3" },
        { loadName = "mp_shipbreaker", name = "Decommission", description = "Ship-breaking yard. Fights across beached hulls and scrap.", image = "loadscreen_mp_shipbreaker", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_six_ss", name = "Vortex", description = "Farmland under a tornado. Tight fights around the wreckage.", image = "loadscreen_mp_six_ss", game = "Modern Warfare 3 DLC" },
        { loadName = "mp_underground", name = "Underground", description = "London underground station. Tight platforms and stairs.", image = "loadscreen_mp_underground", game = "Modern Warfare 3" },
        { loadName = "mp_village", name = "Village", description = "MPUI_DESC_MAP_VILLAGE", image = "loadscreen_mp_village", game = "Modern Warfare 3" },
    },
    aw = {
        { loadName = "mp_bigben2", name = "Parliament", description = "MPUI_DESC_MAP_BIGBEN2", image = "loadscreen_mp_bigben2", game = "Advanced Warfare DLC" },
        { loadName = "mp_blackbox", name = "Site 244", description = "MPUI_DESC_MAP_BLACKBOX", image = "loadscreen_mp_blackbox", game = "Advanced Warfare DLC" },
        { loadName = "mp_climate_3", name = "Climate", description = "MPUI_DESC_MAP_CLIMATE_3", image = "loadscreen_mp_climate_3", game = "Advanced Warfare DLC" },
        { loadName = "mp_clowntown3", name = "Sideshow", description = "MPUI_DESC_MAP_CLOWNTOWN3", image = "loadscreen_mp_clowntown3", game = "Advanced Warfare DLC" },
        { loadName = "mp_comeback", name = "Comeback", description = "MPUI_DESC_MAP_COMEBACK", image = "loadscreen_mp_comeback", game = "Advanced Warfare" },
        { loadName = "mp_dam", name = "Atlas Gorge", description = "MPUI_DESC_MAP_DAM", image = "loadscreen_mp_dam", game = "Advanced Warfare" },
        { loadName = "mp_detroit", name = "Detroit", description = "MPUI_DESC_MAP_DETROIT", image = "loadscreen_mp_detroit", game = "Advanced Warfare" },
        { loadName = "mp_fracture", name = "Fracture", description = "MPUI_DESC_MAP_FRACTURE", image = "loadscreen_mp_fracture", game = "Advanced Warfare DLC" },
        { loadName = "mp_greenband", name = "Greenband", description = "MPUI_DESC_MAP_GREENBAND", image = "loadscreen_mp_greenband", game = "Advanced Warfare" },
        { loadName = "mp_highrise2", name = "Skyrise", description = "MPUI_DESC_MAP_HIGHRISE2", image = "loadscreen_mp_highrise2", game = "Advanced Warfare DLC" },
        { loadName = "mp_instinct", name = "Instinct", description = "MPUI_DESC_MAP_INSTINCT", image = "loadscreen_mp_instinct", game = "Advanced Warfare" },
        { loadName = "mp_kremlin", name = "Kremlin", description = "MPUI_DESC_MAP_KREMLIN", image = "loadscreen_mp_kremlin", game = "Advanced Warfare DLC" },
        { loadName = "mp_lab2", name = "Bio Lab", description = "MPUI_DESC_MAP_LAB2", image = "loadscreen_mp_lab2", game = "Advanced Warfare" },
        { loadName = "mp_lair", name = "Overload", description = "MPUI_DESC_MAP_LAIR", image = "loadscreen_mp_lair", game = "Advanced Warfare DLC" },
        { loadName = "mp_laser2", name = "Defender", description = "MPUI_DESC_MAP_LASER2", image = "loadscreen_mp_laser2", game = "Advanced Warfare" },
        { loadName = "mp_levity", name = "Horizon", description = "MPUI_DESC_MAP_LEVITY", image = "loadscreen_mp_levity", game = "Advanced Warfare" },
        { loadName = "mp_liberty", name = "Quarantine", description = "MPUI_DESC_MAP_LIBERTY", image = "loadscreen_mp_liberty", game = "Advanced Warfare DLC" },
        { loadName = "mp_lost", name = "Core", description = "MPUI_DESC_MAP_LOST", image = "loadscreen_mp_lost", game = "Advanced Warfare DLC" },
        { loadName = "mp_perplex_1", name = "Perplex", description = "MPUI_DESC_MAP_PERPLEX_1", image = "loadscreen_mp_perplex_1", game = "Advanced Warfare DLC" },
        { loadName = "mp_prison", name = "Riot", description = "MPUI_DESC_MAP_PRISON", image = "loadscreen_mp_prison", game = "Advanced Warfare" },
        { loadName = "mp_recovery", name = "Recovery", description = "MPUI_DESC_MAP_RECOVERY", image = "loadscreen_mp_recovery", game = "Advanced Warfare" },
        { loadName = "mp_refraction", name = "Ascend", description = "MPUI_DESC_MAP_REFRACTION", image = "loadscreen_mp_refraction", game = "Advanced Warfare" },
        { loadName = "mp_sector17", name = "Compound", description = "MPUI_DESC_MAP_SECTOR17", image = "loadscreen_mp_sector17", game = "Advanced Warfare DLC" },
        { loadName = "mp_seoul2", name = "Swarm", description = "MPUI_DESC_MAP_SEOUL2", image = "loadscreen_mp_seoul2", game = "Advanced Warfare DLC" },
        { loadName = "mp_solar", name = "Solar", description = "MPUI_DESC_MAP_SOLAR", image = "loadscreen_mp_solar", game = "Advanced Warfare" },
        { loadName = "mp_spark", name = "Chop Shop", description = "MPUI_DESC_MAP_SPARK", image = "s1_loadscreen_mp_spark", game = "Advanced Warfare DLC" },
        { loadName = "mp_terrace", name = "Terrace", description = "MPUI_DESC_MAP_TERRACE", image = "s1_loadscreen_mp_terrace", game = "Advanced Warfare" },
        { loadName = "mp_torqued", name = "Drift", description = "MPUI_DESC_MAP_TORQUED", image = "loadscreen_mp_torqued", game = "Advanced Warfare DLC" },
        { loadName = "mp_urban", name = "Urban", description = "MPUI_DESC_MAP_URBAN", image = "s1_loadscreen_mp_urban", game = "Advanced Warfare DLC" },
        { loadName = "mp_venus", name = "Retreat", description = "MPUI_DESC_MAP_VENUS", image = "loadscreen_mp_venus", game = "Advanced Warfare" },
    },
}

local TABS = {
    { id = "h1", label = "MWR (2016)" },
    { id = "iw4", label = "MW2 (2009)" },
    { id = "iw5", label = "MW3 (2011)" },
    { id = "aw", label = "AW (2014)" },
}

-- origin of the maps the engine's feeder names (HMW's arena lists all games in one list). A name that
-- is in none of the lists stays reachable on the MWR tab. The WaW ports are parked and not listed.
local ORIGIN = {}
local function origin(id, names)
    for name in string.gmatch(names, "%S+") do ORIGIN[name] = id end
end
origin("h1", "mp_convoy mp_backlot mp_bloc mp_bog mp_broadcast mp_carentan mp_countdown mp_crash mp_creek "
    .. "mp_crossfire mp_citystreets mp_farm mp_killhouse mp_overgrown mp_pipeline mp_shipment mp_showdown "
    .. "mp_strike mp_vacant mp_cargoship mp_crash_snow mp_farm_spring mp_bog_summer mp_shipmentlong")
origin("iw4", "mp_abandon mp_afghan mp_boneyard mp_brecourt mp_checkpoint mp_compact mp_complex mp_derail "
    .. "mp_estate mp_favela mp_fuel2 mp_highrise mp_invasion mp_nightshift mp_quarry mp_rundown mp_rust mp_storm "
    .. "mp_subbase mp_terminal mp_trailerpark mp_underpass")
origin("hidden", "mp_virtual_lobb mp_vlobby_refra mp_vlobby_laser mp_vlobby_room bonus_map more_maps airport "
    .. "boneyard cliffhanger contingency estate oilrig gulag dc_whitehouse dcburning")

MWX.tab = MWX.tab or "h1"
MWX.menu = nil
MWX.installed = false
MWX.original_build = nil

local function era()
    if type(MWXEra) == "table" and type(MWXEra.Name) == "function" then
        local ok, name = pcall(MWXEra.Name)
        if ok and type(name) == "string" and name ~= "" then return name end
    end
    local ok, name = pcall(function() return Engine.GetDvarString("mwx_era") end)
    if ok and type(name) == "string" and name ~= "" then return name end
    return "hmw"
end

local function is_mwr()
    return era() == "mwr"
end

-- installed usermaps (the client writes GAME\hmw-usermaps into this dvar at startup, N35)
local function installed_ports()
    local set = {}
    local ok, value = pcall(function() return Engine.GetDvarString("mwx_usermaps") end)
    if ok and type(value) == "string" then
        for name in string.gmatch(value, "[^,]+") do set[name] = true end
    end
    if next(set) == nil then set.unknown = true end
    return set
end

local function map_name(load, fallback)
    local ok, name = pcall(Game.GetMapDisplayName, load)
    if ok and type(name) == "string" and name ~= "" and name ~= load then return name end
    return fallback or load
end

-- every map once, by origin: first the engine's feeder (names, descriptions, pictures of MWR and HMW),
-- then our own lists for the ports the feeder does not name
function MWX.Rows(tab)
    local rows, seen, ports = {}, {}, installed_ports()
    local function add(load, id, desc, image, fallback)
        if seen[load] then return end
        seen[load] = true
        if id ~= tab then return end
        rows[#rows + 1] = { loadName = load, name = map_name(load, fallback), description = desc or "", image = image }
    end

    local ids = {}
    for id, list in pairs(MWX.maps) do
        for _, row in ipairs(list) do ids[row.loadName] = id end
    end
    local count = 0
    pcall(function() count = Lobby.GetMapFeederCount() end)
    for index = 0, count - 1 do
        local ok, load = pcall(Lobby.GetMapLoadNameByIndex, index)
        if ok and type(load) == "string" and load ~= "" then
            add(load, ORIGIN[load] or ids[load] or (string.find(load, "^mp_") and "iw5" or "hidden"),
                Lobby.GetMapDescByIndex(index), Lobby.GetMapImageByIndex(index), Lobby.GetMapNameByIndex(index))
        end
    end
    for id, list in pairs(MWX.maps) do
        for _, row in ipairs(list) do
            if ports.unknown or ports[row.loadName] then
                add(row.loadName, ORIGIN[row.loadName] or id, row.description, row.image, row.name)
            end
        end
    end
    table.sort(rows, function(a, b) return string.upper(a.name) < string.upper(b.name) end)
    return rows
end

local function tab_of(load)
    if load ~= nil and load ~= "" then
        for index, tab in ipairs(TABS) do
            for _, row in ipairs(MWX.Rows(tab.id)) do
                if row.loadName == load then return index end
            end
        end
    end
    return 1
end

function MWX.ShowDetails(row)
    local menu = MWX.menu
    if menu == nil or row == nil then return end
    -- the ids exist twice (the hidden "missing map" window has a mapimage of its own and is found
    -- first): look inside the details window only, or the picture stays white
    local details = menu:getChildById("mapsetup_details_window")
    if details == nil then return end
    local name = details:getFirstDescendentById("mapsetup_mapname")
    local desc = details:getFirstDescendentById("mapsetup_mapdesc")
    local image = details:getFirstDescendentById("mapsetup_mapimage")
    if name ~= nil then name:setText(Engine.ToUpperCase(row.name)) end
    if desc ~= nil then desc:setText(row.description ~= "" and Engine.Localize(row.description) or "") end
    if image ~= nil then
        image:setImage(RegisterMaterial((row.image and row.image ~= "") and row.image or ("loadscreen_" .. row.loadName)))
    end
    details:show()
end

-- BY LOAD NAME, never by a feeder index: the ports are not all in the feeder
function MWX.Activate(row)
    Engine.SetDvarString("ui_mapname", row.loadName)
    Engine.ExecNow("xupdatepartystate")
    if MWX.menu ~= nil then LUI.FlowManager.RequestLeaveMenu(MWX.menu) end
end

MWX.buttons = {}

local function fill(menu)
    local selected_load = Engine.GetDvarString("ui_mapname")
    local rows = MWX.Rows(MWX.tab)
    local focus = nil
    MWX.buttons = {}
    for _, row in ipairs(rows) do
        local selected = selected_load == row.loadName
        local props = {
            button_text = row.name,
            variant = GenericButtonSettings.Variants.FlatButton,
            content_margin = 0,
            content_width = 60,
            button_over_func = function() pcall(MWX.ShowDetails, row) end,
        }
        if selected then props.text_default_color = Colors.mw1_green end
        local button = menu:AddButton(row.name, function() MWX.Activate(row) end, nil, nil, nil, props)
        button.listDefaultFocus = selected
        if selected then focus = row end
        MWX.buttons[#MWX.buttons + 1] = button
    end
    if focus == nil and MWX.buttons[1] ~= nil then
        MWX.buttons[1].listDefaultFocus = true
        focus = rows[1]
    end
    pcall(MWX.ShowDetails, focus)
end

local function change_tab(menu, id)
    MWX.tab = id
    for _, button in ipairs(MWX.buttons) do
        local parent = button:getParent()
        if parent ~= nil then parent:removeElement(button) end
    end
    ListPaging.Reset(menu.list)
    fill(menu)
    menu:InitScrolling()
    menu.list:processEvent({ name = "gain_focus" })
end

-- MWR's own map select (LUI.MapSetup.new with its details window), two changes: the list comes from
-- MWX.Rows and the stock tab bar (MFTabManager, as in the CAC and in HMW's map select) sits above it
local function build(menu, controller)
    local setup = LUI.MapSetup
    local feeder, template_new = setup.MapFeeder, LUI.MenuTemplate.new
    local template = nil
    -- the list is filled by the first tab: an empty list must not start its paging (it has no rows to count)
    rawset(setup, "MapFeeder", function(element) template = element end)
    rawset(setup, "InitScrolling", function() end)
    rawset(LUI.MenuTemplate, "new", function(root, options)
        options.menu_top_indent = 22
        return template_new(root, options)
    end)
    local ok, result = pcall(MWX.original_build, menu, controller)
    rawset(setup, "MapFeeder", feeder)
    rawset(setup, "InitScrolling", nil) -- MapSetup inherits it from MenuTemplate
    rawset(LUI.MenuTemplate, "new", template_new)
    if not ok or template == nil then error(tostring(result)) end

    MWX.menu = template
    local start = tab_of(Engine.GetDvarString("ui_mapname"))
    MWX.tab = TABS[start].id

    local tabs = LUI.MenuBuilder.BuildRegisteredType("MFTabManager", {
        defState = CoD.CreateState(nil, nil, nil, nil, CoD.AnchorTypes.TopLeftRight),
        numOfTabs = #TABS
    })
    tabs:keepRightBumperAlignedToHeader(false)
    tabs.tabSelected = start
    for _, tab in ipairs(TABS) do
        tabs:addTab(template.controller, tab.label, function() change_tab(template, tab.id) end)
    end
    tabs:refreshTab(template.controller)

    -- the details window starts under the tab bar (stock: 61)
    local details = template:getChildById("mapsetup_details_window")
    if details ~= nil then
        local low = CoD.CreateState(GenericMenuDims.menu_right_standard + 12, 92, nil, nil, CoD.AnchorTypes.TopLeft)
        low.width, low.height = 468, 403
        details:registerAnimationState("mwx_below_tabs", low)
        details:animateToState("mwx_below_tabs")
    end
    template:addElement(tabs)
    return result
end

-- install / restore the replacement, era-gated
function MWX.Install()
    local builder = LUI.MenuBuilder and LUI.MenuBuilder.m_types_build
    if type(builder) ~= "table" or type(builder["mapsetup_menu_main"]) ~= "function" then return false end
    if not is_mwr() or MWX.installed then return MWX.installed end
    MWX.original_build = builder["mapsetup_menu_main"]
    builder["mapsetup_menu_main"] = function(menu, controller)
        local ok, result = pcall(build, menu, controller)
        if ok and result ~= nil then return result end
        -- a mistake here costs the tabs, never the menu
        print("[mwx era] map select: the stock one is used: " .. tostring(result))
        return MWX.original_build(menu, controller)
    end
    MWX.installed = true
    return true
end

LUI.onmenuopen("gamesetup_menu_main", function() MWX.Install() end)
LUI.onmenuopen("mp_main_menu", function() MWX.Install(); MWX.InstallMainMenu() end)

-- v12 item 4: MWR's stock PC main menu has no LAN entry (SYSTEM LINK is console only,
-- ui\lui\mp_menus\s1mpmainmenu.dec.lua:269-273) and our server browser depends on HMW's Lua
-- (ui_scripts\server_list: it extends HMW's LUI.mp_menus.SystemLinkJoinMenu and the imgui
-- `serverlist` object), which era mwr does not load. So era mwr gets a LAN GAME button that runs the
-- same engine steps as the stock console button and opens MWR's own system link browser
-- (`menu_systemlink`, systemlinkmenu.dec.lua) - our client's LAN discovery feeds it.
local function open_lan(controller)
    pcall(function() Engine.Exec("xstopprivateparty") end)
    pcall(function() Engine.ExecNow("resetSplitscreenSignIn", controller) end)
    pcall(function() Engine.Exec("forcenosplitscreencontrol main_SYSTEMLINK_3", controller) end)
    pcall(function() Engine.SetSystemLink(true) end)
    pcall(function() Engine.SetSplitScreen(false) end)
    pcall(function() Engine.Exec("clearcontrollermap") end)
    pcall(function() Engine.SetOnlineGame(false) end)
    pcall(function() AAR.ClearAAR() end)
    pcall(function() Engine.SetDvarBool("ui_opensummary", false) end)
    pcall(function() Engine.Exec(MPConfig.default_systemlink, controller) end)
    pcall(function() Engine.MakeLocalClientActive(controller) end)
    pcall(function() Engine.CacheUserDataForController(controller) end)
    pcall(function() Cac.SetSelectedControllerIndex(controller) end)
    pcall(function() LUI.FlowManager.RequestAddMenu(nil, "menu_systemlink", false, controller, false) end)
end

function MWX.InstallMainMenu()
    local builder = LUI.MenuBuilder and LUI.MenuBuilder.m_types_build
    if type(builder) ~= "table" or MWX.menu_wrapped then return false end
    local original = builder["mp_main_menu"]
    if type(original) ~= "function" then return false end
    MWX.menu_wrapped = true
    MWX.menu_original = original
    builder["mp_main_menu"] = function(menu, event)
        local result = original(menu, event)
        if result == nil or not is_mwr() then return result end
        pcall(function()
            result:AddButton("@MWX_ERA_LAN", function(element, button_event)
                local controller = 0
                if button_event ~= nil and button_event.controller ~= nil then
                    controller = button_event.controller
                end
                open_lan(controller)
            end, nil, nil, nil, { desc_text = Engine.Localize("@MWX_ERA_LAN_DESC") })
        end)
        return result
    end
    return true
end

pcall(function()
    game:addlocalizedstring("MWX_ERA_NO_MAPS", "No map of this game is installed")
    game:addlocalizedstring("MWX_ERA_LAN", "LAN GAME")
    game:addlocalizedstring("MWX_ERA_LAN_DESC", "Join a game on this network (system link)")
end)

-- Entries of Activision's online services: no depot, no store, no matchmaking on a LAN client. The
-- stock menus ask these functions themselves; FIND GAME is taken out of the finished menu.
function MWX.HideOnline()
    if MWX.online_hidden then return end
    MWX.online_hidden = true
    pcall(function()
        local depot = Engine.IsDepotEnabled
        Engine.IsDepotEnabled = function(...)
            if is_mwr() then return false end
            return depot(...)
        end
    end)
    pcall(function()
        local store = LUI.MenuTemplate.CanShowStore
        rawset(LUI.MenuTemplate, "CanShowStore", function(...)
            if is_mwr() then return false end
            return store(...)
        end)
    end)

    local builder = LUI.MenuBuilder.m_types_build
    local online = builder["menu_xboxlive"]
    if type(online) ~= "function" then return end
    builder["menu_xboxlive"] = function(menu, event)
        if not is_mwr() then return online(menu, event) end
        local add, find_game = LUI.MenuTemplate.AddButton, nil
        rawset(LUI.MenuTemplate, "AddButton", function(self, text, ...)
            local button = add(self, text, ...)
            if text == "@PLATFORM_FIND_GAME" then find_game = button end
            return button
        end)
        local ok, result = pcall(online, menu, event)
        rawset(LUI.MenuTemplate, "AddButton", add)
        if not ok then error(tostring(result)) end
        pcall(function()
            if find_game ~= nil then find_game:getParent():removeElement(find_game) end
        end)
        return result
    end
end

-- Create a Class of era mwr. The prestige shop asks the player data for challenges that HMW's data file
-- does not have ("Error processing event" -> the perk page threw the player back to the main menu);
-- every item is unlocked here, so there is nothing to ask. Weapon kits are depot models and switched
-- off (era_cac): their empty slot leaves the finished editor.
function MWX.InstallCac()
    if not is_mwr() or MWX.cac_done or type(Cac) ~= "table" then return end
    MWX.cac_done = true
    pcall(function() Cac.GetPrestigeShopChallenge = function() return "" end end)
    local builder = LUI.MenuBuilder.m_types_build
    local editor = builder["CacLoadoutEditorMenu"]
    if type(editor) ~= "function" then return end
    builder["CacLoadoutEditorMenu"] = function(menu, event)
        local result = editor(menu, event)
        pcall(function()
            for _, side in ipairs({ "Primary", "Secondary" }) do
                local kit = result:getFirstDescendentById("optionsList_" .. side .. "_option_3")
                if kit ~= nil then kit:getParent():removeElement(kit) end
            end
        end)
        return result
    end
end

-- console check: lua_eval "return LUI.MWXEraLobby.SelfTest()"
function MWX.SelfTest()
    local counts = {}
    for _, tab in ipairs(TABS) do
        local ok, rows = pcall(MWX.Rows, tab.id)
        counts[#counts + 1] = tab.id .. "=" .. tostring(ok and #rows or "?")
    end
    return "MWXEraLobby era=" .. tostring(era())
        .. " installed=" .. tostring(MWX.installed)
        .. " tab=" .. tostring(MWX.tab)
        .. " rows " .. table.concat(counts, " ")
end

MWX.Install()
MWX.InstallMainMenu()
MWX.HideOnline()
MWX.InstallCac()
