-- MWX: local splitscreen (see component/splitscreen.cpp).
--
-- Player 1: a SPLITSCREEN entry in the main menu starts the second instance.
-- Player 2: the normal frontend is replaced by a waiting screen that follows what
-- player 1 is doing and joins the match on its own.
--
-- The role comes from the mwx_ss_role dvar (0 none, 1 player 1, 2 player 2), the
-- status from mwx_ss_state / mwx_ss_map / mwx_ss_gametype, both written by the
-- component. Everything is polled with vanilla LUI timers, so no menu is left
-- holding a stale event handler.

if not Engine.InFrontend() or not Engine.IsMultiplayer() then return end

local STRINGS = {
    { "MWX_SS_MENU", "SPLITSCREEN (NATIVE)" },
    { "MWX_SS_MENU_DESC", "Official splitscreen: player 2 joins as a guest (test)" },
    { "MWX_SS_MENU_TWO", "SPLITSCREEN (2 WINDOWS)" },
    { "MWX_SS_MENU_TWO_DESC", "Second instance: player 2 joins in a second window" },
    { "MWX_SS_LEAVE", "LEAVE SPLITSCREEN" },
    { "MWX_SS_LEAVE_DESC", "Close player 2 and go back to a full window" },
    { "MWX_SS_TITLE", "PLAYER 2" },
    { "MWX_SS_WAITING", "WAITING FOR PLAYER 1" },
    { "MWX_SS_HOST_MENU", "Player 1 is in the main menu" },
    { "MWX_SS_HOST_LOBBY", "Player 1 is setting up a match" },
    { "MWX_SS_JOINING", "JOINING PLAYER 1..." },
    { "MWX_SS_IN_GAME", "IN MATCH" },
    { "MWX_SS_CONTROLS", "CONTROLS" },
    { "MWX_SS_CAC", "CREATE A CLASS" },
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

-- The game's own lobby runs MPMatchmaking.Setup() when it is pushed, and CacMenu
-- needs that state: opened without it, the build fails inside LUI
-- ("operator < is not supported for number < nil") and the menu is dropped.
local function lobby_context()
    pcall(function() MPMatchmaking.Setup() end)
end

local function controller_of(event)
    if event ~= nil and event.controller ~= nil then return event.controller end
    return 0
end

-- CacMenu (and the killstreak menu) pick their stats source from `onlinegame` in C,
-- and that flag only takes effect on the next frame: the dvar is set here and the
-- menu is opened one guard tick later. It stays on while the menu *and its
-- sub-menus* (edit class, weapon/attachment/camo pickers) are open and is only
-- dropped once the frontend is on top again - resetting it when CacMenu stops
-- being the top menu would switch the stats buffer in the middle of an edit.
local open_request = nil
local online_flag = false

local function drop_online_flag()
    if online_flag then
        online_flag = false
        Engine.Exec("onlinegame 0")
    end
end

local function request_lobby_menu(parent, menu_name, controller, props)
    Engine.Exec("onlinegame 1")
    online_flag = true
    open_request = {
        parent = parent,
        menu = menu_name,
        controller = controller,
        props = props,
        state = "wait",
        ticks = 0,
    }
    -- leave our own menu first: the lobby menu then sits directly on the frontend,
    -- and the guard brings the waiting screen back when it closes
    pcall(function() LUI.FlowManager.RequestLeaveMenu(parent) end)
end

local function open_cac(element, event)
    lobby_context()
    request_lobby_menu(element, "CacMenu", controller_of(event), nil)
end

local function open_killstreaks(element, event)
    lobby_context()
    request_lobby_menu(element, "killstreak_selection", controller_of(event), {
        storageCategory = "Primary",
        weaponType = "streak",
        parentCategory = nil,
        overrideStorageCategory = nil,
        menuTitle = "@LUA_MENU_KILLSTREAKS",
        showAttributes = false,
        subCategories = {},
        statsPrefix = nil,
        attributesDelta = false,
        optionsForVL = {},
        showUnlocks = true,
        cacLootTabs = nil,
    })
end

local function open_personalization(element, event)
    local controller = controller_of(event)
    lobby_context()
    Cac.SetSelectedControllerIndex(controller)
    LUI.FlowManager.RequestAddMenu(element, "PlayercardMenu", true, controller, false, {})
end

local function open_waiting()
    if is_top("mwx_ss_waiting") then return end
    local ok = pcall(function()
        LUI.FlowManager.RequestAddMenu(nil, "mwx_ss_waiting", false, 0, false, {})
    end)
    if not ok then
        pcall(function() LUI.FlowManager.RequestAddMenu(nil, "mwx_ss_waiting") end)
    end
end

-- --- player 2: the waiting screen -------------------------------------------

LUI.MenuBuilder.registerType("mwx_ss_waiting", function(root)
    -- a lobby menu can have been open when the frontend went away (a match started);
    -- never leave the online flag on
    if online_flag then
        online_flag = false
        Engine.Exec("onlinegame 0")
    end

    local menu = LUI.MenuTemplate.new(root, {
        menu_title = "@MWX_SS_TITLE",
        exclusiveController = 0,
        menu_width = 420,
        menu_top_indent = LUI.MenuTemplate.spMenuOffset,
        showTopRightSmallBar = true,
        uppercase_title = true
    })

    menu.type = "mwx_ss_waiting"
    menu.OnCAC = open_cac
    menu.OnPersonalization = open_personalization

    -- HMW replaces LUI.MPLobbyBase.AddPersonalizationButton with one that adds a
    -- KILLSTREAKS button first and then calls the original, so both are added here
    -- with our own handlers (the lobby setup runs before each one opens)
    menu:AddButton("@LUA_MENU_KILLSTREAKS", open_killstreaks)
    menu:AddButton("@LUA_MENU_PERSONALIZATION", open_personalization)
    menu:AddButton("@MWX_SS_CAC", open_cac)
    menu:AddButton("@MWX_SS_CONTROLS", function()
        LUI.FlowManager.RequestAddMenu(nil, "pc_controls", true, 0, false)
    end)
    menu:AddOptionsButton(false, true)
    menu:AddButton("@MWX_SS_LEAVE", function()
        Engine.Exec("mwx_splitscreen stop")
    end, nil, true, nil, { desc_text = Engine.Localize("@MWX_SS_LEAVE_DESC") })

    -- status block, bottom left: the menu list owns the centre
    local status = LUI.UIText.new({
        leftAnchor = true, left = 26,
        topAnchor = false, bottomAnchor = true, bottom = 150,
        height = CoD.TextSettings.TitleFontSmallBold.Height,
        font = CoD.TextSettings.TitleFontSmallBold.Font,
        color = { r = 1, g = 1, b = 1, a = 1 }
    })
    status:setText(status_line())
    menu:addElement(status)

    local detail = LUI.UIText.new({
        leftAnchor = true, left = 26,
        topAnchor = false, bottomAnchor = true, bottom = 118,
        height = CoD.TextSettings.BodyFontVeryTiny.Height,
        font = CoD.TextSettings.BodyFontVeryTiny.Font,
        color = { r = 0.8, g = 0.8, b = 0.8, a = 1 }
    })
    detail:setText(detail_line())
    menu:addElement(detail)

    local pad = LUI.UIText.new({
        leftAnchor = true, left = 26,
        topAnchor = false, bottomAnchor = true, bottom = 94,
        height = CoD.TextSettings.BodyFontVeryTiny.Height,
        font = CoD.TextSettings.BodyFontVeryTiny.Font,
        color = { r = 0.7, g = 0.7, b = 0.7, a = 1 }
    })
    pad:setText(pad_line())
    menu:addElement(pad)

    menu:addElement(LUI.UITimer.new(500, "mwx_ss_refresh"))
    menu:registerEventHandler("mwx_ss_refresh", function()
        status:setText(status_line())
        detail:setText(detail_line())
        pad:setText(pad_line())
    end)

    LUI.Options.InitScrollingList(menu.list, nil)
    menu:CreateBottomDivider()
    menu.optionTextInfo = LUI.Options.AddOptionTextInfo(menu)

    return menu
end)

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

-- --- native splitscreen spike ------------------------------------------------
-- The engine, the stock UI and the stock GSC still contain the console
-- splitscreen mode; the PC main menu never adds its button. These steps mirror
-- the stock OnSplitscreenButton (s1mpmainmenu) and log every step to the game
-- console with the [mwx-native] prefix, so a run shows exactly where the PC
-- build stops. This is test-only; the two-instance entry stays below it.
local function native_splitscreen(menu, event)
    local controller = 0
    if event ~= nil and event.controller ~= nil then
        controller = event.controller
    end

    -- `echo` does not reach the console log on this build; write the last step
    -- into the registered mwx_ss_state dvar instead, the harness reads it.
    local function log(text)
        Engine.Exec("set mwx_ss_state \"native " .. text .. "\"")
        Engine.Exec("echo [mwx-native] " .. text)
    end

    local function step(name, fn)
        local ok, err = pcall(fn)
        if ok then
            log(name .. " ok")
        else
            log(name .. " FAILED " .. tostring(err))
        end
        return ok
    end

    local max_controllers, p2_active = 0, false
    pcall(function() max_controllers = Engine.GetMaxControllerCount() end)
    pcall(function() p2_active = Engine.HasActiveLocalClient(1) end)
    log("start controller " .. tostring(controller) .. " max " .. tostring(max_controllers) ..
        " p2active " .. tostring(p2_active))

    step("stopparty", function() Engine.Exec("xstopprivateparty") end)
    step("resetsignin", function() Engine.Exec("resetSplitscreenSignIn") end)
    step("forcecontrol", function() Engine.Exec("forcesplitscreencontrol main_SPLITSCREEN") end)
    step("systemlink", function() Engine.SetSystemLink(false) end)
    step("setsplit", function() Engine.SetSplitScreen(true) end)
    step("onlinegame", function() Engine.SetOnlineGame(false) end)
    step("privatematch", function() Engine.SetDvarBool("xblive_privatematch", false) end)
    step("config", function()
        if MPConfig == nil or MPConfig.default_splitscreen == nil then
            error("MPConfig.default_splitscreen missing")
        end
        Engine.Exec(MPConfig.default_splitscreen)
    end)
    step("cache", function() Engine.CacheUserDataForController(controller) end)
    step("active", function() Engine.MakeLocalClientActive(1) end)
    pcall(function() p2_active = Engine.HasActiveLocalClient(1) end)
    log("active p2active " .. tostring(p2_active))
    Engine.Exec("set mwx_ss_pad \"" .. (p2_active and "p2active" or "p2inactive") .. "\"")
    -- the PC UI has no menu_splitscreensignin LUI menu (assert: unknown type);
    -- try the old .menu path once, the only official sign-in left
    step("signin_old", function()
        Engine.SetDvarBool("lui_splitscreensignin_menu", false)
        LUI.FlowManager.RequestOldMenu(menu, "menu_splitscreensignin", false)
    end)
    log("done")
end

if LUI.MenuBuilder == nil or LUI.MenuBuilder.m_types_build == nil then return end
local build_main_menu = LUI.MenuBuilder.m_types_build["mp_main_menu"]
if type(build_main_menu) ~= "function" then return end

-- Player 2 is kept on the waiting screen by a timer on the main menu: the LUI
-- root does not exist yet when this script loads, but it does when the menu is
-- built. The role dvar appears on the first main-thread frame, i.e. right around
-- the first menu build, so the timer is what makes it reliable.
local function add_guard(menu, controller)
    menu:addElement(LUI.UITimer.new(500, "mwx_ss_guard"))
    menu:registerEventHandler("mwx_ss_guard", function()
        if role() ~= 2 then return end

        -- deferred lobby menu (CAC / killstreaks): open one tick after `onlinegame`
        -- was set, then leave the flag alone until the frontend is back on top
        if open_request ~= nil then
            local r = open_request
            r.ticks = r.ticks + 1
            if r.state == "wait" then
                if r.ticks >= 1 then
                    Cac.SetSelectedControllerIndex(r.controller)
                    LUI.FlowManager.RequestAddMenu(r.parent, r.menu, true, r.controller, false,
                        r.props or {})
                    r.state = "opened"
                    r.ticks = 0
                end
            elseif r.ticks >= 2 then
                -- two ticks of grace for the build; from here the normal path below
                -- decides, and it only drops the flag once the frontend is topmost
                open_request = nil
            end
            return
        end

        -- only while the vanilla frontend is the top menu: not during a match,
        -- and not while player 2 has one of our own sub-menus open
        if is_top("mwx_ss_waiting") then return end
        if not is_top("mp_main_menu") then return end

        -- the frontend is on top: the lobby menu and every sub-menu of it are gone
        drop_online_flag()
        open_waiting()
    end)
end

LUI.MenuBuilder.m_types_build["mp_main_menu"] = function(menu, event)
    local result = build_main_menu(menu, event)

    local controller = 0
    if event ~= nil and event.controller ~= nil then
        controller = event.controller
    end

    add_guard(result, controller)

    if role() == 2 then
        return result
    end

    if role() == 1 then
        result:AddButton("@MWX_SS_LEAVE", function()
            Engine.Exec("mwx_splitscreen stop")
        end, nil, true, nil, { desc_text = Engine.Localize("@MWX_SS_LEAVE_DESC") })
    else
        result:AddButton("@MWX_SS_MENU", native_splitscreen, nil, true, nil,
            { desc_text = Engine.Localize("@MWX_SS_MENU_DESC") })
        pcall(move_before_last, result.list)
        result:AddButton("@MWX_SS_MENU_TWO", function()
            local layout = dvar("mwx_ss_layout")
            if layout ~= "side" then layout = "top" end
            Engine.Exec("mwx_splitscreen start " .. layout)
        end, nil, true, nil, { desc_text = Engine.Localize("@MWX_SS_MENU_TWO_DESC") })
    end

    pcall(move_before_last, result.list)

    return result
end
