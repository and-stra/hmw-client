-- PT-FIX-3: the M320 GLM (h2_m320) still offered CAMO and ATTACHMENT in Create-a-Class.
--
-- HMW's class editor (ui_scripts/mp/create_a_class/loadout_editor.lua) hides both options for
-- the launchers it knows in LauncherInUseCheck: at4, h2_rpg, javelin, h2_m79, stinger. The M320
-- is not in that list, so its option list was built with the camo and attachment buttons while
-- every other launcher got an empty list.
--
-- The list is a local in that script, so it cannot be extended from here. The check itself only
-- reads Cac.GetEquippedWeapon("Secondary", 0, ClassLoc) while the menu is built, so report the
-- M320 as a launcher for the duration of the build and restore the function afterwards.

local M320 = 'h2_m320'
local LAUNCHER = 'h2_rpg' -- any ref LauncherInUseCheck knows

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
        Cac.GetEquippedWeapon = function(category, ...)
            local weapon = original(category, ...)
            if category == 'Secondary' and weapon == M320 then
                return LAUNCHER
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
    if type(request) == 'function' and not LUI.FlowManager.__mwx_launcher_options then
        LUI.FlowManager.RequestAddMenu = function(self, ...)
            install()
            return request(self, ...)
        end
        LUI.FlowManager.__mwx_launcher_options = true
    end
end
