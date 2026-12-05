-- MWX: the main menu background (N37).
--
-- HMW's UI sets CoD.Background.Default = "h2_sp_menus_bg_start_screen" (mp_main_menu.lua:300,
-- visual_config.lua) and hands it to the native persistent background. That material does not
-- exist anywhere in this install (checked with xzt listzone over all HMW + stock zones), so the
-- background draws black. The stock MWR menu background is a Bink video (GAME\zone\
-- menus_bg_comp2.bik); the engine renders a menu video onto the "cinematic" material, so a
-- full-screen LUI.UIImage with RegisterMaterial("cinematic") + the menu video shows it behind the
-- menu (the persistent background container is behind the menu root).
--
-- Stop the video when the menu closes (a map load or the lobby must not keep a menu video running).
if not Engine.InFrontend() or not Engine.IsMultiplayer() then
    return
end
if LUI == nil or LUI.onmenuopen == nil then
    return
end

local VIDEO = "menus_bg_comp2"
local TICK_MS = 2000
local image = nil

local function menu_is_open()
    local fm = LUI.FlowManager
    if fm == nil or type(fm.IsMenuOpenAndVisible) ~= "function" then
        return true
    end
    local ok, open = pcall(fm.IsMenuOpenAndVisible, nil, "mp_main_menu")
    return ok and open == true
end

local function play()
    if menu_is_open() and Engine.IsVideoFinished() then
        pcall(function() PersistentBackground.ChangeBackground(nil, VIDEO) end)
    end
end

local function ensure_image()
    if image ~= nil then
        return true
    end
    local ok, root = pcall(function() return Engine.GetLuiRoot() end)
    if not ok or root == nil then
        return false
    end
    local bg = root:getChildById("persistent_bg_container")
    if bg == nil then
        return false
    end
    local ok2, cine = pcall(function()
        return LUI.UIImage.new({state = {
            topAnchor = true, leftAnchor = true, bottomAnchor = true, rightAnchor = true,
            top = 0, left = 0, bottom = 0, right = 0,
            material = RegisterMaterial("cinematic"), alpha = 1
        }})
    end)
    if not ok2 or cine == nil then
        return false
    end
    pcall(function() cine:setupLetterboxElement() end)
    bg:addElement(cine)
    image = cine
    return true
end

local function stop()
    pcall(function() Engine.StopMenuVideo() end)
    if image ~= nil then
        pcall(function() image:hide() end)
        image = nil
    end
end

local function on_open(menu)
    if not ensure_image() then
        return
    end
    pcall(function() image:show() end)
    -- the video is started by the timer below, not here: on a return from a match the frontend
    -- zones (the per-gun transient zones) are still loading while the menu opens, and starting a
    -- menu video then stalls that load (N37: disconnect hung at mp_wm_h2_cheytac_base_tr). The LUI
    -- timer only ticks once the frontend is up again, so the first tick starts the video after it.
    if menu ~= nil and type(menu.addElement) == "function" then
        local timer = LUI.UITimer.new(TICK_MS, "mwx_menu_bg_tick", nil, false)
        timer.id = "mwx_menu_bg_timer"
        menu:addElement(timer)
        menu:registerEventHandler("mwx_menu_bg_tick", function()
            if menu_is_open() then
                play()
            else
                stop()
            end
        end)
        pcall(function()
            menu:registerEventHandler("menu_close", function()
                stop()
            end)
        end)
    end
end

LUI.onmenuopen("mp_main_menu", on_open)
-- leaving the frontend (a match) must not keep the menu video
LUI.onmenuopen("menu_xboxlive", stop)