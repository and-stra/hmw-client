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
-- The video is started by a LUI timer, never in the menu-open event: on a return from a match the
-- frontend's per-gun transient zones are still loading while the menu opens, and starting a menu
-- video then stalls that load (mp_wm_h2_cheytac_base_tr, N37). The timer only ticks once the
-- frontend is up. Stop the video when the menu closes (the lobby / a map load must not keep it).
if not Engine.InFrontend() or not Engine.IsMultiplayer() then
    return
end
if LUI == nil or LUI.onmenuopen == nil then
    return
end

local VIDEO = "menus_bg_comp2"
local TICK_MS = 2000
local image = nil
local timer = nil

local function menu_is_open()
    local fm = LUI.FlowManager
    if fm == nil or type(fm.IsMenuOpenAndVisible) ~= "function" then
        return true
    end
    local ok, open = pcall(fm.IsMenuOpenAndVisible, nil, "mp_main_menu")
    return ok and open == true
end

local function play()
    if not menu_is_open() then
        return
    end
    -- HMW's MainMenu sets the persistent background to "h2_sp_menus_bg_start_screen" (a material
    -- that is in no zone, drawn as a white plate). Our on_open runs before that call, so re-point
    -- it here, after HMW has set it.
    pcall(function() PersistentBackground.ChangeBackground(nil, "black") end)
    if Engine.IsVideoPlaying(VIDEO) then
        -- the video is up: show the cinematic element (it starts transparent, see ensure_image)
        if image ~= nil then
            pcall(function() image:setAlpha(1) end)
        end
        return
    end
    -- the stock MWR frontend plays the menu smoke through the engine's menu video: the
    -- `cinematic` material only shows it while a video plays (without it the full-screen
    -- element draws a white plate). Same API the CAC uses for its weapon-load video.
    pcall(function() Engine.PlayMenuVideo(VIDEO, 1) end)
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
            material = RegisterMaterial("cinematic"), alpha = 0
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
        local old = image
        image = nil
        pcall(function() old:close() end)
    end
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
    if not ensure_image() then
        return
    end
    -- HMW sets the persistent background to "h2_sp_menus_bg_start_screen", a material that is in
    -- no zone: it draws as a white plate here. Point it at an existing flat material (black) so the
    -- first frames look like the official client (black), until the smoke video is up.
    pcall(function() PersistentBackground.ChangeBackground(nil, "black") end)
    pcall(function() image:show() end)
    -- play at once: the first 2 s (until the timer ticks) otherwise show the unbound cinematic
    -- material as a white plate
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
        if image == nil or not menu_is_open() then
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
-- re-run, but no mp_main_menu open event follows, so the background would stay the missing-material
-- black (N37/Q3 gate). Put it back immediately if the container already exists; this path has no
-- timer (the next menu open adds one), so the video plays once and keeps its last frame.
do
    if ensure_image() then
        pcall(function() PersistentBackground.ChangeBackground(nil, "black") end)
        pcall(function() image:show() end)
        play()
    end
end
