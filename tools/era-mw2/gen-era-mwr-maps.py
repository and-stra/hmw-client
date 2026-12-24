#!/usr/bin/env python
# SIDE (era-mw2), 24 Dec 2026, v12 item 2: generates data\mwx\ui_scripts\era_mwr_lobby\__init__.lua -
# the stock MWR map select with our four tabs (MWR | MW2 | MW3 | AW).
#
#   python tools\era-mw2\gen-era-mwr-maps.py
#
# Where the map data comes from (nothing is invented):
#   * the install itself: F:\games\...\asset_listing\h1\mp_*.zone = the MP map zones this game folder
#     has (the same listing the zone tools read);
#   * our own port tables: data\mwx\ui_scripts\mw3_maps and aw_maps (load name, retail name,
#     description, card) - the maps the user ports/plays, already curated;
#   * the MW2 retail names below, for the MW2 zones that are installed;
#   * a zone that none of the above names is listed with its zone name and no text, so the list is
#     complete and nothing is made up (README of the folder says so).
# MWR's own maps are NOT in this file: the stock menu's engine feeder already has them (indices are
# only valid for those - see reports\ERA\stock-lobby.md).
import glob
import io
import json
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
GAME = r'F:\games\Call of Duty Modern Warfare Remastered'
OUT = os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'era_mwr_lobby', '__init__.lua')

# MW2 (2009) retail maps that are installed as zones, with a one-line text in the stock style.
MW2_NAMES = {
    'mp_afghan': ('Afghan', 'Desert hills around a crashed plane. Long sightlines and open ground.'),
    'mp_boneyard': ('Boneyard', 'Aircraft graveyard. Fights between wrecks and the tower.'),
    'mp_derail': ('Derail', 'Snowbound railyard. Long lanes around frozen train cars.'),
    'mp_estate': ('Estate', 'Lakeside estate. Fights around the house, boathouse and woods.'),
    'mp_favela': ('Favela', 'Brazilian shanty town. Rooftops and tight alleys.'),
    'mp_highrise': ('Highrise', 'Rooftop office complex. Fast fights around the helipads.'),
    'mp_invasion': ('Invasion', 'Occupied desert town. Wide streets and broken buildings.'),
    'mp_karachi': ('Karachi', 'Dense city blocks. Snipers in the alleys and on the rooftops.'),
    'mp_quarry': ('Quarry', 'Open pit mine. Long sightlines from the ridge.'),
    'mp_rundown': ('Rundown', 'River village. Bridges, rooftops and tight corners.'),
    'mp_rust': ('Rust', 'Desert oil yard. Fast fights in the open.'),
    'mp_scrapyard': ('Scrapyard', 'Airplane scrapyard. Close fights between the hulls.'),
    'mp_skidrow': ('Skidrow', 'Urban block. Fights in the apartment and the alleys.'),
    'mp_subbase': ('Sub Base', 'Naval dockyard. Wide lanes between the dry docks.'),
    'mp_terminal': ('Terminal', 'Airport terminal. Fights in the gates and the plane.'),
    'mp_underpass': ('Underpass', 'Wet underpass and fields. Long lanes on the bridge.'),
    'mp_wasteland': ('Wasteland', 'Open field around a bunker. Snipers everywhere.'),
    'mp_trailerpark': ('Trailer Park', 'Trailer park by the railway. Tight fights in the lanes.'),
}

# HMW's own grouping of its usermaps (docs\backlog.md X23: "hmw-usermaps also holds 34 maps HMW
# ships itself (MW2: ...; MW3: ...)"). This is the only evidence in the archive for which tab a
# codenamed port belongs to, so it wins over my own guesses.
MW2_SET = {
    'mp_afghan', 'mp_favela', 'mp_highrise', 'mp_rust', 'mp_terminal', 'mp_underpass', 'mp_quarry',
    'mp_estate', 'mp_invasion', 'mp_rundown', 'mp_derail', 'mp_subbase', 'mp_storm', 'mp_trailerpark',
}
MW3_SET = {
    'mp_dome', 'mp_hardhat', 'mp_alpha', 'mp_boneyard', 'mp_bootleg', 'mp_bravo', 'mp_lambeth',
    'mp_mogadishu', 'mp_paris', 'mp_plaza2', 'mp_seatown', 'mp_underground', 'mp_courtyard_ss',
    'mp_compact',
}

# MW3 zones HMW ships under their retail name; the rest of the MW3 tab comes from our port table.
MW3_NAMES = {
    'mp_bootleg': ('Bootleg', 'Istanbul back streets. Tight corners and long side lanes.'),
    'mp_dome': ('Dome', 'Desert bunker on a hill. Fast fights around the dome.'),
    'mp_seatown': ('Seatown', 'Seaside village. Fights up the hill and along the beach.'),
    'mp_storm': ('Storm', 'Rain-soaked industrial yard. Long lanes and tight halls.'),
    'mp_hardhat': ('Hardhat', 'Construction site. Fights between containers and scaffolds.'),
    'mp_underground': ('Underground', 'London underground station. Tight platforms and stairs.'),
}

ZONE_SKIP = {'mp_vlobby_room'}


def installed_zones():
    names = set()
    for path in glob.glob(os.path.join(GAME, 'asset_listing', 'h1', 'mp_*.zone')):
        base = os.path.basename(path)[:-5]
        if base.endswith('_load') or base.endswith('_path') or base.endswith('_tr'):
            continue
        if base in ZONE_SKIP:
            continue
        names.add(base)
    return names


def parse_table(path, var_hint):
    """our port tables: { loadName = "x", name = "Y", description = "Z", image = "w", game = "G" }"""
    text = io.open(path, encoding='utf-8', errors='replace').read()
    rows = []
    for match in re.finditer(r'\{[^{}]*loadName\s*=\s*"([^"]+)"[^{}]*\}', text):
        body = match.group(0)
        row = {'loadName': match.group(1)}
        for key in ('name', 'description', 'image', 'game'):
            m = re.search(key + r'\s*=\s*"([^"]*)"', body)
            if m:
                row[key] = m.group(1)
        rows.append(row)
    return rows


def lua_row(row):
    parts = []
    for key in ('loadName', 'name', 'description', 'image', 'game'):
        value = row.get(key, '')
        parts.append('%s = %s' % (key, json.dumps(value, ensure_ascii=False)))
    return '        { ' + ', '.join(parts) + ' },'


TEMPLATE = r'''-- GENERATED by tools\era-mw2\gen-era-mwr-maps.py - do not edit by hand.
--
-- MWX era mwr: our four map tabs inside MWR's STOCK map select (SIDE, 24 Dec 2026, v12 item 2).
--
-- In era mwr HMW's frontend does not load, so the stock menus are what the player sees
-- (reports\ERA\stock-lobby.md). The stock map select ("mapsetup_menu_main",
-- ui\lui\mp_menus\mpmapsetupmenu.dec.lua) lists only MWR's own maps, from the engine's map feeder.
-- This script replaces that menu type while the era is mwr: same MenuTemplate, same details window,
-- plus a header line with the four tabs (LB/RB or Q/E switch) and one checkbox row per installed map.
--
-- A row selects BY LOAD NAME - Engine.SetDvarString("ui_mapname", loadName) - never by a row number:
-- our ports are not in the engine feeder, so an index into it would open a different map (the
-- "wrong map opens" fault of 23 Dec). The rotation checkbox uses Lobby.IsMapInRotation(loadName) /
-- Lobby.IncludeMapInRotation(loadName, bool), which are load-name based as well.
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
%(iw4)s
    },
    iw5 = {
%(iw5)s
    },
    aw = {
%(aw)s
    },
}

local TABS = {
    { id = "h1", label = "MWR" },
    { id = "iw4", label = "MW2" },
    { id = "iw5", label = "MW3" },
    { id = "aw", label = "AW" },
}

MWX.tab = MWX.tab or "h1"
MWX.menu = nil
MWX.visible = {}
MWX.original_build = nil
MWX.installed = false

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

local function localize(text)
    if type(text) ~= "string" or text == "" then return "" end
    local ok, value = pcall(function() return Engine.Localize(text) end)
    if ok and type(value) == "string" and value ~= "" then return value end
    return text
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

-- MWR's own maps: the engine's feeder, indices are valid only here
local function h1_rows()
    local rows = {}
    local count = 0
    pcall(function() count = Lobby.GetMapFeederCount() end)
    for index = 0, count - 1 do
        local load, name, desc, image = nil, nil, nil, nil
        pcall(function() load = Lobby.GetMapLoadNameByIndex(index) end)
        if type(load) == "string" and load ~= "" and load ~= "bonus_map" and load ~= "more_maps" then
            pcall(function() name = Lobby.GetMapNameByIndex(index) end)
            pcall(function() desc = Lobby.GetMapDescByIndex(index) end)
            pcall(function() image = Lobby.GetMapImageByIndex(index) end)
            rows[#rows + 1] = {
                loadName = load,
                name = name or load,
                description = desc or "",
                image = image or "",
                game = "Modern Warfare Remastered",
            }
        end
    end
    return rows
end

-- the rows of one tab, installed only
function MWX.Rows(tab)
    if tab == "h1" then return h1_rows() end
    local ports = installed_ports()
    local rows = {}
    for _, row in ipairs(MWX.maps[tab] or {}) do
        -- HMW's MW2/MW3 maps and our AW ports are all usermaps (docs\backlog.md X23: hmw-usermaps
        -- holds 34 maps HMW ships itself); the client lists the installed folder names. An empty
        -- dvar means the list is unknown (an older build), so nothing is hidden then.
        if ports.unknown or ports[row.loadName] then
            rows[#rows + 1] = row
        end
    end
    return rows
end

local function tab_line()
    local parts = {}
    for _, tab in ipairs(TABS) do
        parts[#parts + 1] = (tab.id == MWX.tab) and ("[ " .. tab.label .. " ]") or tab.label
    end
    return table.concat(parts, "   ")
end

function MWX.ShowDetails(row)
    local menu = MWX.menu
    if menu == nil or row == nil then return end
    local details = nil
    pcall(function() details = menu:getChildById("mapsetup_details_window") end)
    if details ~= nil then
        pcall(function() details:show() end)
        local name = nil
        pcall(function() name = details:getChildById("mapsetup_mapname") end)
        if name ~= nil then pcall(function() name:setText(Engine.ToUpperCase(localize(row.name))) end) end
        local desc = nil
        pcall(function() desc = details:getChildById("mapsetup_mapdesc") end)
        if desc ~= nil then pcall(function() desc:setText(localize(row.description)) end) end
        local image = nil
        pcall(function() image = details:getChildById("mapsetup_mapimage") end)
        if image ~= nil then
            local material = row.image
            if type(material) ~= "string" or material == "" then material = "loadscreen_" .. row.loadName end
            pcall(function() image:setImage(RegisterMaterial(material)) end)
        end
    end
    -- the stock "chosen" hint: the row of ui_mapname is drawn in the menu accent
    if MWX.chosen_row ~= nil and MWX.chosen_row ~= row then
        pcall(function() MWX.chosen_row.properties.text_default_color = nil end)
    end
    if row.loadName == Engine.GetDvarString("ui_mapname") then MWX.chosen_row = row end
end

-- one row picked: rotation toggle when the stock menu is in rotation mode, else select the map
function MWX.Activate(row)
    if row == nil then return end
    local rotation_allowed = false
    local custom = false
    if MWX.menu ~= nil and MWX.menu.properties ~= nil then
        rotation_allowed = MWX.menu.properties.rotationAllowed and true or false
    end
    pcall(function() custom = MatchRules.IsUsingCustomMapRotation() and true or false end)

    if rotation_allowed and custom then
        local in_rotation = false
        pcall(function() in_rotation = Lobby.IsMapInRotation(row.loadName) and true or false end)
        pcall(function() Lobby.IncludeMapInRotation(row.loadName, not in_rotation) end)
        pcall(function() Engine.ExecNow("xupdatepartystate") end)
        return
    end

    -- BY LOAD NAME, never by an index (see the header)
    pcall(function() Engine.SetDvarString("ui_mapname", row.loadName) end)
    pcall(function() Engine.ExecNow("xupdatepartystate") end)
    if MWX.menu ~= nil then
        pcall(function() LUI.FlowManager.RequestLeaveMenu(MWX.menu) end)
    end
end

local function add_rows(menu)
    local rows = MWX.Rows(MWX.tab)
    MWX.visible = rows

    -- v17 point 4/K: the tabs are CLICKABLE (a row of stock LUI.UIButtons inside the list, where the
    -- header text used to be) - a click switches the tab, LB/RB and Q/E still work.
    pcall(function()
        local strip = LUI.UIHorizontalList.new({
            leftAnchor = true, topAnchor = true, height = CoD.TextSettings.BodyFontSmall.Height + 4,
            spacing = 26
        })
        strip.id = "mwx_era_tab_strip"
        for _, tab in ipairs(TABS) do
            local holder = LUI.UIButton.new({
                leftAnchor = true, topAnchor = true, width = 96,
                height = CoD.TextSettings.BodyFontSmall.Height
            })
            holder.id = "mwx_era_map_tab_" .. tab.id
            holder:registerEventHandler("button_action", function()
                MWX.SetTab(tab.id)
            end)
            local label = LUI.UIText.new({
                leftAnchor = true, topAnchor = true, width = 96,
                height = CoD.TextSettings.BodyFontSmall.Height,
                font = CoD.TextSettings.BodyFontSmall.Font, alignment = LUI.Alignment.Left
            })
            if tab.id == MWX.tab then
                label:setText("[ " .. tab.label .. " ]")
                label:setColor(Colors.mw1_green)
            else
                label:setText(tab.label)
                label:setColor(Colors.white)
                label:setAlpha(0.6)
            end
            holder:addElement(label)
            strip:addElement(holder)
        end
        menu.list:addElement(strip)
    end)

    local rotation_allowed = menu.properties ~= nil and menu.properties.rotationAllowed
    local custom = false
    pcall(function() custom = MatchRules.IsUsingCustomMapRotation() and true or false end)
    local selected_load = Engine.GetDvarString("ui_mapname")

    local first_focus = nil
    for index, row in ipairs(rows) do
        local selected = (selected_load ~= nil and selected_load == row.loadName)
        local props = {
            button_text = localize(row.name),
            variant = GenericButtonSettings.Variants.Checkbox,
            content_margin = 0,
            content_width = 60,
            button_over_func = function() MWX.ShowDetails(row) end,
        }
        if selected then props.text_default_color = Colors.mw1_green end
        local button = menu:AddButton(localize(row.name), function() MWX.Activate(row) end, nil, nil, nil, props)
        if button ~= nil then
            button.properties.button_map_index = index
            button.properties.button_load_name = row.loadName
            button.listDefaultFocus = selected
            if first_focus == nil then first_focus = button end
            if rotation_allowed and custom then
                local in_rotation = false
                pcall(function() in_rotation = Lobby.IsMapInRotation(row.loadName) and true or false end)
                pcall(function()
                    button:processEvent({ name = "set_checked", checkBox = in_rotation, dispatchChildren = true })
                end)
            end
            if selected then MWX.chosen_row = row end
        end
    end
    -- REPLY-ERA-SHOTS-1 point F: after a tab change the FIRST row of the new list gets focus, and the
    -- card/background follow it - before this the details window kept the previous tab's map (AMBUSH).
    if rows[1] ~= nil then
        if MWX.chosen_row == nil and first_focus ~= nil then
            pcall(function() first_focus.listDefaultFocus = true end)
        end
        MWX.ShowDetails(rows[1])
    end
    if #rows == 0 then
        pcall(function() menu:AddHeader("@MWX_ERA_NO_MAPS") end)
    end
end

function MWX.Rebuild()
    local menu = MWX.menu
    if menu == nil or menu.list == nil then return end
    MWX.chosen_row = nil
    local child = menu.list:getFirstChild()
    while child ~= nil do
        local next_child = child:getNextSibling()
        pcall(function() menu.list:removeElement(child) end)
        child = next_child
    end
    add_rows(menu)
    pcall(function() menu:processEvent({ name = "gain_focus" }) end)
end

function MWX.SetTab(id)
    if not is_mwr() or id == nil then return false end
    if MWX.tab == id then return false end
    MWX.tab = id
    MWX.Rebuild()
    return true
end

function MWX.SwitchTab(delta)
    if not is_mwr() then return false end
    local index = 1
    for i, tab in ipairs(TABS) do
        if tab.id == MWX.tab then index = i end
    end
    index = index + delta
    if index < 1 then index = #TABS end
    if index > #TABS then index = 1 end
    MWX.tab = TABS[index].id
    MWX.Rebuild()
    return true
end

-- the menu itself: the stock MapSetup.new, with our rows and the tab header
local function build(menu, controller)
    local root = LUI.UIElement.new(CoD.CreateState(0, 0, 0, 0, CoD.AnchorTypes.All))
    root.id = "mwx_era_mapselect_root"

    local template = LUI.MenuTemplate.new(menu, {
        menu_title = Engine.Localize("@LUA_MENU_MAP_SELECT_CAPS"),
        spacing = H1MenuDims.spacing,
    })
    template.properties = { rotationAllowed = true }
    template:SetBreadCrumb(Engine.ToUpperCase(Engine.Localize("@LUA_MENU_GAME_SETUP_CAPS")))
    MWX.menu = template
    MWX.chosen_row = nil

    local bind = LUI.UIBindButton.new()
    bind.id = "mwx_era_mapselect_bind"
    bind:registerEventHandler("button_secondary", function()
        pcall(function() LUI.FlowManager.RequestLeaveMenu(template) end)
    end)
    bind:registerEventHandler("button_shoulderr", function() MWX.SwitchTab(1) end)
    bind:registerEventHandler("button_shoulderl", function() MWX.SwitchTab(-1) end)
    template:addElement(bind)

    -- the stock details window (ids mapsetup_details_window / mapname / mapdesc / mapimage)
    if type(LUI.MapSetup) == "table" and type(LUI.MapSetup.AddDetailsWindow) == "function" then
        pcall(function() LUI.MapSetup.AddDetailsWindow(template) end)
    end

    add_rows(template)
    pcall(function() template:InitScrolling() end)
    root:addElement(template)
    return root
end

-- install / restore the replacement, era-gated
function MWX.Install()
    local builder = LUI.MenuBuilder and LUI.MenuBuilder.m_types_build
    if type(builder) ~= "table" then return false end
    local current = builder["mapsetup_menu_main"]
    if type(current) ~= "function" then return false end
    -- keep the latest foreign build: after a ui_scripting restart the closure is new, and a stale
    -- captured one would restore the wrong menu
    if current ~= build then MWX.original_build = current end
    if is_mwr() then
        if builder["mapsetup_menu_main"] ~= build then builder["mapsetup_menu_main"] = build end
        MWX.installed = true
        return true
    end
    if builder["mapsetup_menu_main"] == build then
        builder["mapsetup_menu_main"] = MWX.original_build
    end
    MWX.installed = false
    return true
end

-- Q / E: wrap the client's key helper (menu_keys) while this menu is open
function MWX.WrapKeys()
    if type(LUI.MWXMenuKeys) ~= "table" or type(LUI.MWXMenuKeys.OnKey) ~= "function" then return false end
    if LUI.MWXMenuKeys.OnKey == MWX.wrapped_onkey then return true end
    local original = LUI.MWXMenuKeys.OnKey
    MWX.wrapped_onkey = function(direction)
        if MWX.menu ~= nil and is_mwr() and MWX.SwitchTab(direction == "next" and 1 or -1) then return end
        if type(original) == "function" then original(direction) end
    end
    LUI.MWXMenuKeys.OnKey = MWX.wrapped_onkey
    return true
end

LUI.onmenuopen("gamesetup_menu_main", function() MWX.Install() end)
LUI.onmenuopen("mapsetup_menu_main", function() MWX.Install(); MWX.WrapKeys() end)
LUI.onmenuopen("mp_main_menu", function() MWX.Install(); MWX.WrapKeys(); MWX.InstallMainMenu() end)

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
'''


def main():
    zones = installed_zones()
    if not zones:
        raise SystemExit('no mp_*.zone in %s\\asset_listing\\h1' % GAME)

    iw5_ports = parse_table(os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'mw3_maps', '__init__.lua'), 'mw3')
    aw_ports = parse_table(os.path.join(REPO, 'data', 'mwx', 'ui_scripts', 'aw_maps', '__init__.lua'), 'aw')
    by_load = {}
    for row in iw5_ports + aw_ports:
        by_load[row['loadName']] = row

    iw4 = []
    iw5 = []
    aw = []
    unknown = []
    for zone in sorted(zones):
        if zone in MW2_NAMES or zone in MW2_SET:
            name, desc = MW2_NAMES.get(zone, (zone, ''))
            iw4.append({'loadName': zone, 'name': name, 'description': desc,
                        'image': 'loadscreen_' + zone, 'game': 'Modern Warfare 2'})
            continue
        port = by_load.get(zone)
        if port is not None:
            target = aw if port in aw_ports else iw5
            target.append(port)
            continue
        if zone in MW3_NAMES or zone in MW3_SET:
            name, desc = MW3_NAMES.get(zone, (zone, ''))
            iw5.append({'loadName': zone, 'name': name, 'description': desc,
                        'image': 'loadscreen_' + zone, 'game': 'Modern Warfare 3'})
            continue
        # MWR's own maps are the engine feeder's business; everything else is listed by zone name
        unknown.append(zone)

    # zones that are neither MWR's nor named above: HMW's codenamed ports. MWR stock zones are the
    # ones the engine feeder answers with; keep the ones we know HMW ported (they have a gsc map file
    # in hmw-files.tsv) and drop the rest.
    hmw_ported = set()
    files = os.path.join(r'F:\hmw-workspace\reports\ERA', 'hmw-files.tsv')
    if os.path.isfile(files):
        for line in io.open(files, encoding='utf-8'):
            parts = line.split('\t')
            if len(parts) > 1 and parts[1] == 'gsc-map':
                hmw_ported.add(parts[0].replace('maps\\mp\\', '').replace('.gsc', ''))
    for zone in sorted(unknown):
        if zone in hmw_ported:
            iw5.append({'loadName': zone, 'name': zone, 'description': '', 'image': 'loadscreen_' + zone,
                        'game': 'Modern Warfare 3'})

    body = {
        'iw4': '\n'.join(lua_row(r) for r in iw4),
        'iw5': '\n'.join(lua_row(r) for r in iw5),
        'aw': '\n'.join(lua_row(r) for r in aw),
    }
    lua = TEMPLATE % body
    if not os.path.isdir(os.path.dirname(OUT)):
        os.makedirs(os.path.dirname(OUT))
    io.open(OUT, 'w', encoding='utf-8', newline='\n').write(lua)
    print('wrote %s: %d MW2, %d MW3, %d AW rows (from %d installed map zones)'
          % (OUT, len(iw4), len(iw5), len(aw), len(zones)))


if __name__ == '__main__':
    main()
