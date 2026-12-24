-- MWX: the main menu background (N37, reworked 7 Dec).
--
-- HMW's UI sets CoD.Background.Default = "h2_sp_menus_bg_start_screen" (mp_main_menu.lua:300,
-- visual_config.lua) and hands it to the native persistent background. That material (and the video
-- of the same name) exists in no zone on this install, so the background drew as a white plate or
-- black. We point the persistent background at the flat "black" material and play the stock MWR
-- menu video h1_menu_background_vignette (grey animated smoke); the engine's persistent background
-- draws a playing menu video by itself.
--
-- 7 Dec findings:
-- - the engine opens videos only from <game>\raw\video; the client hard-links zone\*.bik there
--   at startup (videos.cpp). Before that every menu video failed to open (a black menu).
-- - no LUI element with the "cinematic" material: on top of the engine's video it drew a white plate.
-- - LUI.FlowManager.IsMenuOpenAndVisible takes an element (the LUI root) first; with nil it errors.
--
-- The video is started by a LUI timer as well as on open: on a return from a match the frontend's
-- per-gun transient zones are still loading, and the timer keeps retrying until the video runs.
-- Stop the video when the menu closes (the lobby / a map load must not keep it).
if not Engine.InFrontend() or not Engine.IsMultiplayer() then
    return
end
if LUI == nil or LUI.onmenuopen == nil then
    return
end

-- v21: in era mwr the menus are MWR's own (ZONES' A file): they set their own background, so this
-- HMW fix (HMW's MainMenu points the persistent background at a material that exists in no zone) is
-- neither needed nor wanted there - the video would overwrite the stock background every 2 s.
do
    local ok, name = pcall(function()
        if type(MWXEra) == "table" and type(MWXEra.Name) == "function" then return MWXEra.Name() end
        return "hmw"
    end)
    if ok and name == "mwr" then
        return
    end
end

local VIDEO = "h1_menu_background_vignette"
local TICK_MS = 2000
local timer = nil

local function menu_is_open()
    local fm = LUI.FlowManager
    if fm == nil or type(fm.IsMenuOpenAndVisible) ~= "function" then
        return true
    end
    local ok, open = pcall(fm.IsMenuOpenAndVisible, Engine.GetLuiRoot(), "mp_main_menu")
    return ok and open ~= nil and open ~= false
end

local function play()
    if not menu_is_open() then
        return
    end
    -- HMW's MainMenu re-points the persistent background at its missing material after our
    -- menu-open handler ran, so set it again on every tick
    pcall(function() PersistentBackground.ChangeBackground(nil, "black") end)
    if Engine.IsVideoPlaying(VIDEO) then
        return
    end
    pcall(function() Engine.PlayMenuVideo(VIDEO, 1) end)
end

local function stop()
    pcall(function() Engine.StopMenuVideo() end)
    if timer ~= nil then
        local old = timer
        timer = nil
        pcall(function() old:close() end)
    end
end

local function on_open(menu)
    if menu == nil or type(menu.addElement) ~= "function" then
        return
    end
    pcall(function() PersistentBackground.ChangeBackground(nil, "black") end)
    play()
    if timer ~= nil then
        pcall(function() timer:close() end)
        timer = nil
    end
    local t = LUI.UITimer.new(TICK_MS, "mwx_menu_bg_tick", nil, false)
    t.id = "mwx_menu_bg_timer"
    timer = t
    menu:addElement(t)
    menu:registerEventHandler("mwx_menu_bg_tick", function()
        if not menu_is_open() then
            stop()
        else
            play()
        end
    end)
    pcall(function()
        menu:registerEventHandler("menu_close", function()
            stop()
        end)
    end)
end

LUI.onmenuopen("mp_main_menu", on_open)
-- leaving the frontend (a match) must not keep the menu video
LUI.onmenuopen("menu_xboxlive", stop)
-- A vid_restart (or any LUI restart) rebuilds the UI without reopening the menu: this chunk is
-- re-run, but no mp_main_menu open event follows. Start the video at once if the menu is up; this
-- path has no timer (the next menu open adds one), so the video plays once and keeps its last frame.
do
    play()
end
