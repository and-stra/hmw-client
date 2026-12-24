-- MWX: local splitscreen (see component/splitscreen.cpp).
--
-- Player 1: a SPLITSCREEN entry in the main menu starts the second instance.
-- Player 2: goes straight to a lobby of her own (classes, killstreaks, card, controls)
-- that shows what player 1 is doing, and joins the match on its own.
--
-- The role comes from the mwx_ss_role dvar (0 none, 1 player 1, 2 player 2), the
-- status from mwx_ss_state / mwx_ss_map / mwx_ss_gametype, both written by the
-- component. Everything is polled with vanilla LUI timers, so no menu is left
-- holding a stale event handler.

if not Engine.InFrontend() or not Engine.IsMultiplayer() then return end

local STRINGS = {
    { "MWX_SS_MENU", "SPLITSCREEN" },
    { "MWX_SS_MENU_DESC", "Two players on this PC: player 1 hosts, player 2 joins" },
    { "MWX_SS_LEAVE", "LEAVE SPLITSCREEN" },
    { "MWX_SS_LEAVE_DESC", "Close player 2 and go back to a full window" },
    { "MWX_SS_TITLE", "PLAYER 2" },
    { "MWX_SS_WAITING", "WAITING FOR PLAYER 1" },
    { "MWX_SS_HOST_MENU", "Player 1 is in the main menu" },
    { "MWX_SS_HOST_LOBBY", "Player 1 is setting up a match" },
    { "MWX_SS_JOINING", "JOINING PLAYER 1..." },
    { "MWX_SS_IN_GAME", "IN MATCH" },
    { "MWX_SS_CONTROLS", "CONTROLS" },
    { "MWX_SS_OPTIONS", "OPTIONS" },
    { "MWX_SS_FOV_SCALE", "FOV SCALE" },
    { "MWX_SS_PAD", "CONTROLLER" },
    { "MWX_SS_CONNECT_PAD", "CONNECT A CONTROLLER" },
}

for _, entry in ipairs(STRINGS) do
    game:addlocalizedstring(entry[1], entry[2])
end

local function role()
    return Engine.GetDvarInt("mwx_ss_role") or 0
end

local function dvar(name)
    local value = Engine.GetDvarString(name)
    if value == nil then return "" end
    return value
end

local function status_line()
    local state = dvar("mwx_ss_state")
    if state == "menu" then return Engine.Localize("@MWX_SS_HOST_MENU") end
    if state == "lobby" then return Engine.Localize("@MWX_SS_HOST_LOBBY") end
    if state == "joining" then return Engine.Localize("@MWX_SS_JOINING") end
    if state == "ingame" then return Engine.Localize("@MWX_SS_IN_GAME") end
    return Engine.Localize("@MWX_SS_WAITING")
end

local function detail_line()
    local map = dvar("mwx_ss_map")
    local gametype = dvar("mwx_ss_gametype")
    if map == "" then return "" end
    if gametype == "" then return map end
    return gametype .. " - " .. map
end

local function pad_line()
    local pad = dvar("mwx_ss_pad")
    if pad == "" or pad == "none" then
        return Engine.Localize("@MWX_SS_CONNECT_PAD")
    end
    return Engine.Localize("@MWX_SS_PAD") .. " " .. pad
end

local function is_top(menu_name)
    local ok, result = pcall(function()
        return LUI.FlowManager.IsMenuTopmost(Engine.GetLuiRoot(), menu_name)
    end)
    return ok and result == true
end

local function controller_of(event)
    if event ~= nil and event.controller ~= nil then return event.controller end
    return 0
end

-- --- player 2: the lobby ------------------------------------------------------
--
-- Player 2 sits in the game's own online lobby (menu_xboxlive): only there are the
-- stats, the player card and the 3D preview loaded that Create a Class, Killstreaks
-- and Personalization need. The menu itself is ours: no find match / barracks /
-- private match, which make no sense for a guest that joins player 1 by itself.

-- what PLAY ONLINE does (HMW mp_main_menu.lua, OnPlayButton), without its dialogs
local function enter_lobby()
    Engine.ExecNow("resetSplitscreenSignIn", 0)
    Engine.ExecNow("forcenosplitscreencontrol main_XBOXLIVE_3", 0)
    Engine.SetOnlineGame(true)
    Engine.SetSystemLink(false)
    Engine.SetSplitScreen(false)
    Engine.SetDvarBool("xblive_privatematch", false)
    AAR.ClearAAR()
    Engine.SetDvarBool("squad_match", false)
    Engine.ExecNow(MPConfig.default_xboxlive, 0)
    Engine.SetDvarInt("party_maxplayers", 9)
    Engine.ExecNow("xstartprivateparty", 0)
    Engine.ExecNow("upload_playercard", 0)
    Cac.SetSelectedControllerIndex(0)
    Engine.CacheUserDataForController(0)
    LUI.FlowManager.RequestAddMenu(nil, "menu_xboxlive", false, 0, false, { initialController = 0 })
end

local function status_text(menu, top, font, shade, text_func)
    local element = LUI.UIText.new({
        topAnchor = true, bottomAnchor = false, leftAnchor = true, rightAnchor = false,
        left = 0, width = 500, top = top, height = font.Height, font = font.Font,
        alignment = LUI.Alignment.Left,
        color = { r = shade, g = shade, b = shade }
    })
    element:setText(text_func())
    element:addElement(LUI.UITimer.new(500, "mwx_ss_refresh"))
    element:registerEventHandler("mwx_ss_refresh", function(self)
        self:setText(text_func())
    end)
    menu:addElement(element)
end

local function guest_lobby(root, args)
    if Engine.GetDvarBool("virtualLobbyReady") then
        PersistentBackground.FadeFromBlackSlow()
    end

    local menu = LUI.MPLobbyBase.new(root, {
        menu_title = "@MWX_SS_TITLE",
        memberListState = Lobby.MemberListStates.Prelobby
    })
    menu:setClass(LUI.MPLobbyOnline)

    menu:AddCACButton()
    -- HMW's version adds the KILLSTREAKS button as well
    menu:AddPersonalizationButton()
    menu:AddButton("@MWX_SS_CONTROLS", function(element, event)
        LUI.FlowManager.RequestAddMenu(nil, "gamepad_controls", true, controller_of(event), false)
    end)
    menu:AddButton("@MWX_SS_OPTIONS", function(element, event)
        LUI.FlowManager.RequestAddMenu(nil, "pc_controls", true, controller_of(event), false)
    end)
    menu:AddButton("@MWX_SS_LEAVE", function()
        Engine.Exec("mwx_splitscreen stop")
    end)

    status_text(menu, 400, CoD.TextSettings.TitleFontSmallBold, 1, status_line)
    status_text(menu, 428, CoD.TextSettings.BodyFontVeryTiny, 0.8, detail_line)
    status_text(menu, 446, CoD.TextSettings.BodyFontVeryTiny, 0.7, pad_line)

    menu.isSignInMenu = true
    menu:registerEventHandler("gain_focus", LUI.MPLobbyOnline.OnGainFocus)
    -- Back must not leave the lobby: there is nothing behind it for player 2
    menu:registerEventHandler("exit_live_lobby", function() end)

    return menu
end

-- Player 2's options: the window belongs to the split, so display mode, resolution and
-- the settings that restart the renderer are left out. Field of view stays.
local function fov_slider(menu, title, desc, dvar, low, high, step)
    local function change(by)
        local value = math.min(high, math.max(low, Engine.GetDvarFloat(dvar) + by))
        Engine.SetDvarFloat(dvar, value)
        pcall(Engine.SetDvarFloat, "ui_" .. dvar, value)
    end
    LUI.Options.AddButtonOptionVariant(menu, GenericButtonSettings.Variants.Slider, title, desc, function()
        return (Engine.GetDvarFloat(dvar) - low) / (high - low)
    end, function() change(-step) end, function() change(step) end)
end

local options_trimmed = false
local function trim_options()
    if options_trimmed then return end
    options_trimmed = true

    local categories = LUI.PCGraphicOptions.Categories
    for i = #categories, 1, -1 do
        if categories[i].menuType == "advanced_video" then table.remove(categories, i) end
    end
    LUI.PCControlOptions.AddOptimalVideoButton = function() end
    LUI.PCVideo.CreateOptions = function(menu)
        fov_slider(menu, "@PLATFORM_FOV", "@PLATFORM_FOV_OPTION_SUB", "cg_fov", 65, 120, 1)
        fov_slider(menu, "@MWX_SS_FOV_SCALE", "@PLATFORM_FOV_OPTION_SUB", "cg_fovScale", 1, 2, 0.1)
        LUI.Options.InitScrollingList(menu.list, nil)
    end
end

-- --- the main menu hook ------------------------------------------------------

local function move_before_last(list)
    local children = {}
    local child = list:getFirstChild()
    while child ~= nil do
        children[#children + 1] = child
        child = child:getNextSibling()
    end

    local count = #children
    if count < 2 then return end

    -- the last element is the button AddButton just added, the one before it is Quit
    local added = children[count]
    for i = 1, count do
        list:removeElement(children[i])
    end

    for i = 1, count - 2 do
        list:addElement(children[i])
    end

    list:addElement(added)
    list:addElement(children[count - 1])
end

-- SIDE v12 (24 Dec 2026): the hook is installed lazily and retried. In era mwr HMW's frontend does
-- not load, so the stock menus register their types later than our ui_script runs; the old code
-- returned at load time when "mp_main_menu" was not registered yet and the SPLITSCREEN entry never
-- appeared (the same load-order fault menu_keys hit in SIDE-FIX-4). The wrap is idempotent.
local installed = false

local function install()
    if installed then return true end
    local builder = LUI.MenuBuilder and LUI.MenuBuilder.m_types_build
    if type(builder) ~= "table" then return false end
    local build_main_menu = builder["mp_main_menu"]
    if type(build_main_menu) ~= "function" then return false end
    installed = true
    return true
end

-- Player 2 is kept in the lobby by a timer on the LUI root. It must not sit on the
-- main menu: that element is closed as soon as another menu covers it, and a guest who
-- pressed A quickly was left in the normal online menu for good (20 Dec). The role dvar
-- appears on the first main-thread frame, around the first menu build; the timer also
-- makes that order irrelevant.
local GUARD_ID = "mwx_ss_guard_element"
local cooldown = 0
local signin_wait = 0
local error_ticks = 0

local function start_signin()
    -- "data fetched" presses PLAY ONLINE by itself; player 2's lobby is opened below instead
    local play = Engine.GetLuiRoot():getFirstDescendentById("mp_main_menu_play_online")
    if play ~= nil then
        play:registerEventHandler("onOnlineDataFetched", function() end)
    end
    Engine.ExecNow("forcenosplitscreencontrol main_XBOXLIVE_1", 0)
    Engine.Exec("xrequirelivesignin", 0)
    SetWaitingForNetworkType(WaitingForNetworkType.Online, 0)
end

local function guard_tick()
    if role() ~= 2 then return end
    trim_options()

    if cooldown > 0 then
        cooldown = cooldown - 1
        return
    end

    -- the lobby says which controller is missing; the popup only blocks the way there
    if is_top("no_controller_initial_popup") then
        LUI.FlowManager.RequestLeaveMenuByName("no_controller_initial_popup")
        return
    end

    -- S2 (21 Dec): when player 1 ends or leaves a match, player 2 gets "Disconnected from
    -- server" and had to press A. Player 2 joins again by itself and the lobby line says what
    -- player 1 is doing, so the box only blocks: close it after about a second (5 ticks).
    if is_top("error_popmenu_party") then
        error_ticks = error_ticks + 1
        if error_ticks >= 5 then
            error_ticks = 0
            LUI.FlowManager.RequestLeaveMenuByName("error_popmenu_party")
        end
        return
    end
    error_ticks = 0

    if is_top("mp_main_menu") then
        -- right after the start the sign-in is still running: a lobby opened then stays
        -- offline (no 3D room, no card, no stats). Same check as the PLAY ONLINE button.
        if not Engine.UserCanAccessMPLiveMenu(0) then
            -- the two steps of the button that fetch the online data; asking again restarts
            -- them, so only every 10 s
            if signin_wait % 50 == 0 then start_signin() end
            signin_wait = signin_wait + 1
            return
        end
        signin_wait = 0
        cooldown = 10
        SetWaitingForNetworkType(WaitingForNetworkType.None)
        enter_lobby()
    end
end

local function add_guard()
    local root = Engine.GetLuiRoot()
    if root == nil or root:getFirstDescendentById(GUARD_ID) ~= nil then return end

    local element = LUI.UIElement.new({})
    element.id = GUARD_ID
    element:addElement(LUI.UITimer.new(200, "mwx_ss_guard"))
    element:registerEventHandler("mwx_ss_guard", guard_tick)
    root:addElement(element)
end

local build_lobby = LUI.MenuBuilder and LUI.MenuBuilder.m_types_build
    and LUI.MenuBuilder.m_types_build["menu_xboxlive"]
local wrapped = false

-- Wraps both menu types once; safe to call on every menu open (era mwr registers them later).
local function wrap_menus()
    local builder = LUI.MenuBuilder and LUI.MenuBuilder.m_types_build
    if type(builder) ~= "table" or wrapped then return wrapped end
    if not install() then return false end
    wrapped = true

    -- v22 point 8: era mwr loads MWR's OWN menus, and a wrapper that captured a nil builder (the
    -- stock type registered after this chunk) threw at every menu open - LUI then dropped back to the
    -- main menu (that is what "PRIVATE MATCH returns to the main menu" looked like). The base is read
    -- at CALL time, and our own extras never run without a pcall.
    build_lobby = builder["menu_xboxlive"]
    if type(build_lobby) == "function" then
        builder["menu_xboxlive"] = function(menu, args)
            local base = build_lobby or builder["menu_xboxlive"]
            if type(base) ~= "function" or base == builder["menu_xboxlive"] then
                return
            end
            pcall(add_guard)
            if role() == 2 then
                local ok, result = pcall(function()
                    trim_options()
                    return guest_lobby(menu, args)
                end)
                if ok then return result end
            end
            return base(menu, args)
        end
    end

    local build_main_menu = builder["mp_main_menu"]
    if type(build_main_menu) == "function" then
        builder["mp_main_menu"] = function(menu, event)
            local result = build_main_menu(menu, event)

            pcall(function()
                add_guard()

                if role() == 2 then
                    return
                end

                if role() == 1 then
                    result:AddButton("@MWX_SS_LEAVE", function()
                        Engine.Exec("mwx_splitscreen stop")
                    end, nil, true, nil, { desc_text = Engine.Localize("@MWX_SS_LEAVE_DESC") })
                else
                    result:AddButton("@MWX_SS_MENU", function()
                        local layout = dvar("mwx_ss_layout")
                        if layout ~= "side" then layout = "top" end
                        Engine.Exec("mwx_splitscreen start " .. layout)
                    end, nil, true, nil, { desc_text = Engine.Localize("@MWX_SS_MENU_DESC") })
                end

                pcall(move_before_last, result.list)
            end)

            return result
        end
    end
    return true
end

wrap_menus()
if not wrapped then
    -- the stock types were not registered yet: retry with the first menu that opens
    pcall(function()
        LUI.onmenuopen("mp_main_menu", function() wrap_menus() end)
        LUI.onmenuopen("menu_xboxlive", function() wrap_menus() end)
    end)
end
