-- MWX: the main menu background (N37).
--
-- HMW's UI sets CoD.Background.Default = "h2_sp_menus_bg_start_screen" (mp_main_menu.lua:300,
-- visual_config.lua) and hands it to the native persistent background. That material does not
-- exist anywhere in this install (checked with x64zt listzone over all HMW + stock zones), so the
-- background draws black. The stock MWR menu background is a Bink video (GAME\zone\
-- menus_bg_comp2.bik); the engine renders a menu video onto the "cinematic" material, so a
-- full-screen LUI.UIImage with RegisterMaterial("cinematic") + the menu video shows it behind the
-- menu (the persistent background container is behind the menu root).
--
-- The video is started and kept alive by one LUI timer that lives on the persistent background
-- container, never in the menu-open event and never as a child of the menu:
--  - starting it in the menu-open event stalled the frontend's per-gun transient zone load on a
--    return from a match (N37, mp_wm_h2_cheytac_base_tr);
--  - a timer on the menu dies with the menu, so a direct +map start (no lobby) kept the video
--    playing during the map/class-select transient load and stalled it (mp_wm_h2_m4_base_tr, Q3).
-- The timer only plays while the frontend main menu is open; anywhere else it stops the video.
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
local stop

local function main_menu_open()
    local fm = LUI.FlowManager
    if fm == nil or type(fm.IsMenuOpenAndVisible) ~= "function" then
        return true
    end
    local ok, open = pcall(fm.IsMenuOpenAndVisible, nil, "mp_main_menu")
    return ok and open == true
end

local function background_wanted()
    return image ~= nil and main_menu_open() and Engine.InFrontend()
end

local function play()
    if background_wanted() and Engine.IsVideoFinished() then
        pcall(function() PersistentBackground.ChangeBackground(nil, VIDEO) end)
    end
end

local function ensure_background()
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

    if timer == nil then
        local t = LUI.UITimer.new(TICK_MS, "mwx_menu_bg_tick", nil, false)
        t.id = "mwx_menu_bg_timer"
        bg:addElement(t)
        timer = t
        bg:registerEventHandler("mwx_menu_bg_tick", function()
            if background_wanted() then
                play()
            else
                stop()
            end
        end)
    end
    return true
end

function stop()
    pcall(function() Engine.StopMenuVideo() end)
    if image ~= nil then
        local old = image
        image = nil
        pcall(function() old:close() end)
    end
end

local function on_open()
    if ensure_background() then
        pcall(function() image:show() end)
        -- the timer starts the video on its next tick (not here: see the header)
    end
end

LUI.onmenuopen("mp_main_menu", on_open)
-- leaving the frontend (a match) must not keep the menu video
LUI.onmenuopen("menu_xboxlive", stop)

-- A vid_restart (or any LUI restart) rebuilds the UI without reopening the menu: this chunk is
-- re-run, but no mp_main_menu open event follows, so put the background back if the container
-- exists; the timer then starts the video.
do
    ensure_background()
end
