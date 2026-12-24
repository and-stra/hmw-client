-- PT-FIX-3: the M320 GLM (h2_m320) still offered CAMO and ATTACHMENT in Create-a-Class.
-- P25 / S14 (user, 20 Dec): melee weapons hide ATTACHMENT and CAMO as well.
--
-- HMW's class editor (ui_scripts/mp/create_a_class/loadout_editor.lua) hides both options for
-- the launchers it knows in LauncherInUseCheck: at4, h2_rpg, javelin, h2_m79, stinger. The M320
-- is not in that list, so its option list was built with the camo and attachment buttons while
-- every other launcher got an empty list. MeleeInUseCheck knows only HMW's five h2_ melee
-- weapons, and for those it shows a second CAMO entry; the MWR melee (h1_melee*) got every
-- option.
--
-- The list is a local in that script, so it cannot be extended from here. The checks only read
-- Cac.GetEquippedWeapon("Secondary", 0, ClassLoc) while the menu is built, so report the M320
-- and every melee weapon as a launcher for the duration of the build and restore the function
-- afterwards. The first "Secondary" read of a build is the one the SECONDARY button takes its
-- name and image from (loadout_editor.lua: weaponRef of the category), so that one stays real;
-- only the option checks after it see the launcher.

-- SIDE v12 (24 Dec 2026): era mwr runs MWR's own stock menus and its own Create-a-Class. This patch
-- targets HMW's layer (HMW's CAC / class storage / lobby card) and must not touch the stock one.
-- era hmw and era mw2 are unchanged.
if type(MWXEra) == "table" and type(MWXEra.Name) == "function" then
    local ok, era_name = pcall(MWXEra.Name)
    if ok and era_name == "mwr" then return end
end

local M320 = 'h2_m320'
local LAUNCHER = 'h2_rpg' -- any ref LauncherInUseCheck knows
local H2_MELEE = { h2_shovel = true, h2_karambit = true, h2_hatchet = true, h2_icepick = true, h2_sickle = true }

local function hides_options(weapon)
    if type(weapon) ~= 'string' then
        return false
    end
    return weapon == M320 or H2_MELEE[weapon] == true or weapon:sub(1, 8) == 'h1_melee'
end

local function install()
    local types = LUI and LUI.MenuBuilder and LUI.MenuBuilder.m_types_build
    if types == nil or types.__mwx_launcher_options then
        return false
    end

    local base = types['CacLoadoutEditorMenu']
    if type(base) ~= 'function' then
        return false
    end

    types['CacLoadoutEditorMenu'] = function(...)
        local original = Cac.GetEquippedWeapon
        local secondary_reads = 0
        Cac.GetEquippedWeapon = function(category, ...)
            local weapon = original(category, ...)
            if category == 'Secondary' then
                secondary_reads = secondary_reads + 1
                if secondary_reads > 1 and hides_options(weapon) then
                    return LAUNCHER
                end
            end
            return weapon
        end

        local ok, menu = pcall(base, ...)
        Cac.GetEquippedWeapon = original
        if not ok then
            error(menu)
        end
        return menu
    end

    types.__mwx_launcher_options = true
    return true
end

if not install() then
    -- the menu script can load after this chunk (or a LUI reload can replace the builder)
    local request = LUI and LUI.FlowManager and LUI.FlowManager.RequestAddMenu
    local flagged = false
    pcall(function() flagged = LUI.FlowManager.__mwx_launcher_options ~= nil end)
    if type(request) == "function" and not flagged then
        LUI.FlowManager.RequestAddMenu = function(self, ...)
            install()
            return request(self, ...)
        end
        -- v22 point 8: LUI.FlowManager is a MODULE table - a new field raises "LUI Error: Tried to
        -- create module variable" at load time (ui_script_load.log). rawset writes it without the
        -- module guard; rawget reads it back.
        pcall(rawset, LUI.FlowManager, "__mwx_launcher_options", true)
    end
end
