if not Engine.InFrontend() or not Engine.IsMultiplayer() then
    if type(mwx_trace) == "function" then mwx_trace("gamemodes: not frontend") end
    return
end
if not Cac or not Cac.GameModes or not Cac.GameModes.Data then
    if type(mwx_trace) == "function" then mwx_trace("gamemodes: no cac") end
    return
end

Cac.GameModes.Group.Party = "Party"

-- M2: this chunk runs on every LUI (re)start (hks_start), while the LUI bindings can still be
-- incomplete. Calling Engine.* here killed the client (0xC0000005 at 0x1400BCB13; the step trace
-- stopped between "mod list" and "survival", i.e. at Engine.GetDvarString("mwx_show_survival")).
-- Load only pure Lua; every engine call happens when a menu first reads the Party table.
local base_party = { "survival", "infect", "gun", "slasher", "rpg", "oic", "aon", "cranked", "sharpshooter", "reinforce", "srescue", "mugger", "arena", "gunfight", "gridiron", "hunted", "ph", "mprops", "sas" }
local party = {
    Image = "h1_ui_icon_playlist_weekend"
}

local function build_list()
    local list = {}
    for i, ref in ipairs(base_party) do
        list[i] = ref
    end

    -- gametypes of the loaded mod (mod.json "gametypes", registered in C++ by mods.cpp)
    if game and game.getmodgametypes then
        for ref in string.gmatch(game:getmodgametypes(), "%S+") do
            table.insert(list, ref)
        end
    end

    return list
end

-- ERA-CONTRACT E5b (MODES): a mode the current era hides is not offered. Two sources, both are
-- read: the client's mwx_hidden_modes (what the gametype table and whitelist were built from) and
-- the generated MWXEra table itself (eras.<era>.modes), so the menu is right even if the dvar lags
-- behind a switch. Empty = era hmw, nothing hidden. The engine call stays inside this function: at
-- load the LUI bindings can still be incomplete (M2).
local function hidden_modes()
    local hidden = {}
    local ok, list = pcall(function() return Engine.GetDvarString("mwx_hidden_modes") end)
    if ok and type(list) == "string" then
        for ref in string.gmatch(list, "%S+") do
            hidden[ref] = true
        end
    end

    local ok2, modes = pcall(function()
        return MWXEra and MWXEra.Data and MWXEra.Data().eras[MWXEra.Name()].modes
    end)
    if ok2 and type(modes) == "table" then
        for ref, state in pairs(modes) do
            if state == "hidden" then
                hidden[ref] = true
            end
        end
    end

    return hidden
end

local function visible(ref, hidden)
    return not hidden[ref]
end

-- 7 Dec: private match rules for our modes. The stock "Game" options page only knows the stock
-- gametypes (GameOptionsFeeder in mpgamesetupoptionsmenu: a time limit for war/dm/dom/..., a score
-- limit per gametype) and MatchRules keeps "war" for our refs, so every party mode showed Team
-- Deathmatch's options and defaults. Each mode gets its defaults written into the match rules when it
-- is picked, and its own Game options page; the mode scripts read these values
-- (setcommonrulesfrommatchrulesdata) and keep everything else that defines the mode fixed.
local T = function(minutes, key)
    return { text = key or (tostring(minutes) .. " Minutes"), value = minutes }
end
local P = function(points)
    return { text = "@LUA_MENU_RULES_" .. tostring(points) .. "POINTS", value = points }
end
local UNLIMITED = { text = "@LUA_MENU_RULES_UNLIMITED", value = 0 }
-- a score step that has no string in the game's tables (Drop Zone's 2500..10000)
local N = function(points)
    return { text = tostring(points), value = points }
end
local TIMES = {
    UNLIMITED, T(2.5, "@LUA_MENU_RULES_2_5MINUTES"), T(3, "@LUA_MENU_RULES_3MINUTES"), T(4),
    T(5, "@LUA_MENU_RULES_5MINUTES"), T(8, "@LUA_MENU_RULES_8MINUTES"), T(10, "@LUA_MENU_RULES_10MINUTES"),
    T(15, "@LUA_MENU_RULES_15MINUTES"), T(20, "@LUA_MENU_RULES_20MINUTES"), T(30, "@LUA_MENU_RULES_30MINUTES")
}
local LIVES = {
    UNLIMITED, { text = "@LUA_MENU_RULES_ITEM_LIFE", value = 1 }, { text = "@LUA_MENU_RULES_ITEM_2LIVES", value = 2 },
    { text = "@LUA_MENU_RULES_ITEM_3LIVES", value = 3 }, { text = "@LUA_MENU_RULES_ITEM_5LIVES", value = 5 },
    { text = "@LUA_MENU_RULES_ITEM_9LIVES", value = 9 }
}
-- per mode: defaults (time, score, lives) and which of them the host may change (score/lives lists)
local mode_rules = {
    -- MW2-GAPS (25 Dec): Demolition, MW2's own numbers (3 minutes a side, unlimited respawns,
    -- both sites, +2 minutes after the first; dd.gsc registers the same)
    dd = { time = 3, score = 0, lives = 0 },
    ph = { time = 4, score = 0, lives = 1 },    mprops = { time = 4, score = 0, lives = 4 },
    slasher = { time = 10, score = 0, lives = 1 },
    rpg = { time = 10, score = 75, lives = 0, scores = { UNLIMITED, P(25), P(50), P(75), P(100), P(150) }, lives_menu = true },
    cranked = { time = 10, score = 75, lives = 0, scores = { UNLIMITED, P(25), P(50), P(75), P(100), P(150) } },
    sharpshooter = { time = 10, score = 75, lives = 0, scores = { UNLIMITED, P(25), P(50), P(75), P(100), P(150) } },
    aon = { time = 10, score = 20, lives = 0, scores = { P(5), P(10), P(15), P(20), P(25), P(30), P(50) } },
    mugger = { time = 10, score = 30, lives = 0, scores = { P(10), P(20), P(30), P(50), P(75), P(100) } },
    oic = { time = 10, score = 0, lives = 3, lives_menu = true },
    sas = { time = 10, score = 0, lives = 0 },
    infect = { time = 10, score = 0, lives = 0 },
    arena = { time = 5, score = 0, lives = 1 },
    reinforce = { time = 5, score = 0, lives = 1 },
    srescue = { time = 5, score = 0, lives = 1 },
    -- CF4-12 (21 Dec): HMW's Drop Zone (dz.gsc defaults: 10 minutes, 7500, no lives). The score
    -- steps have no LUA_MENU_RULES_* string, so they carry the literal number.
    dz = { time = 10, score = 7500, lives = 0,
        scores = { UNLIMITED, N(2500), N(5000), N(7500), N(10000) } },
    -- PARALLEL-3 (the round length of Gunfight is the mode's own scr_gunfight_roundtime)
    -- the waves decide when it ends, not the clock
    survival = { time = 0, score = 0, lives = 0 },
    gunfight = { time = 10, score = 0, lives = 1 },
    gridiron = { time = 10, score = 50, lives = 0, scores = { P(20), P(30), P(50), P(75), P(100) } },
    hunted = { time = 10, score = 65, lives = 0, scores = { P(25), P(50), P(65), P(75), P(100) } }
}

local function selected_mode()
    local ok, ref = pcall(function() return Engine.GetDvarString("mwx_selected_gametype") end)
    if ok and ref and mode_rules[ref] then
        return ref
    end
    return nil
end

local function apply_mode_defaults(ref)
    local rules = mode_rules[ref]
    if not rules then
        return
    end
    pcall(function()
        MatchRules.SetData("commonOption", "timeLimit", rules.time)
        MatchRules.SetData("commonOption", "scoreLimit", rules.score)
        MatchRules.SetData("commonOption", "numLives", rules.lives)
    end)
end

-- KNOWN-OPEN 1 (18 Dec): MatchRules keeps the previously picked mode for a ref it does not know, so the options
-- page showed that mode's title (and its categories: Gun Game has no killstreak page). Returns the picked mode
-- when it differs from the engine's one; ui_gametype is checked too, so an old pick does not count.
local function picked_unknown_mode(current)
    local ok, ref = pcall(function()
        local picked = Engine.GetDvarString("mwx_selected_gametype")
        return picked == Engine.GetDvarString("ui_gametype") and picked or nil
    end)
    if ok and ref and ref ~= "" and ref ~= current then
        return ref
    end
    return nil
end

local function hook_options_title(mod)
    local current = GetCurrentGameType
    local original = rawget(mod, "GetCurrentGameTypeLocalizedInfo")
    if type(current) ~= "function" or type(original) ~= "function" then
        return
    end
    rawset(mod, "GetCurrentGameType", function()
        local ref = current()
        return picked_unknown_mode(ref) and "war" or ref
    end)
    rawset(mod, "GetCurrentGameTypeLocalizedInfo", function(column, ...)
        local ref = picked_unknown_mode(current())
        local key = ref and Engine.TableLookup(GameTypesTable.File, GameTypesTable.Cols.Ref, ref, column)
        if not key or key == "" then
            return original(column, ...)
        end
        return Engine.Localize("@" .. key .. (column == GameTypesTable.Cols.Name and "_CAPS" or ""))
    end)
end

-- the options menu module (module(..., package.seeall) + LockTable): replace its GameOptionsFeeder
-- with rawset (LockTable only blocks normal assignment); OptionsFeeder looks the name up at call time
local function hook_options_feeder()
    if mwx_options_feeder_hooked then
        return
    end
    for name, mod in pairs(package.loaded) do
        if type(mod) == "table" and type(rawget(mod, "GameOptionsFeeder")) == "function"
            and type(rawget(mod, "OptionFactory")) == "function" then
            local original = rawget(mod, "GameOptionsFeeder")
            local factory = rawget(mod, "OptionFactory")
            rawset(mod, "GameOptionsFeeder", function(...)
                local ref = selected_mode()
                if not ref then
                    return original(...)
                end
                local rules = mode_rules[ref]
                local list = {}
                list[#list + 1] = factory("commonOption", "timeLimit", "@LUA_MENU_RULES_TIME_LIMIT", TIMES)
                if rules.scores then
                    list[#list + 1] = factory("commonOption", "scoreLimit", "@LUA_MENU_RULES_SCORE_LIMIT", rules.scores)
                end
                if rules.lives_menu then
                    list[#list + 1] = factory("commonOption", "numLives", "@LUA_MENU_RULES_NUMBER_OF_LIVES", LIVES)
                end
                return list
            end)
            hook_options_title(mod)
            mwx_options_feeder_hooked = true
            if type(mwx_trace) == "function" then mwx_trace("gamemodes: options feeder in " .. tostring(name)) end
            return
        end
    end
end

-- M4b: MatchRules.SetData("gametype", ref) only accepts the gametypes of the base fastfile table;
-- for the party refs it returns false and leaves ui_gametype at "war", so the private match started
-- as Team Deathmatch. Remember the pick (read by the C++ side when xpartygo starts) and keep the
-- lobby label on ui_gametype. Installed lazily with the first menu read, never at load.
-- CLEAN-STATE G2/X10 (14 Dec): "top menu is the chooser" was not enough - the chooser also calls
-- MatchRules.SetData("gametype") outside a row click (hover updates, the menu restore after a match with
-- the cursor still over the previous row), and the Party second start ran that row's mode (ph -> mugger).
-- Only a pick made inside the row action (HMW mpgamemodeselectmenu GameModeChooseAction) is stored now;
-- if that function is not found the old top-menu check stays the fallback.
mwx_choosing_mode = mwx_choosing_mode or false
local function hook_choose_action()
    if mwx_choose_action_hooked then
        return true
    end
    for name, mod in pairs(package.loaded) do
        if type(mod) == "table" and type(rawget(mod, "GameModeChooseAction")) == "function" then
            local original = rawget(mod, "GameModeChooseAction")
            rawset(mod, "GameModeChooseAction", function(...)
                mwx_choosing_mode = true
                local results = { pcall(original, ...) }
                mwx_choosing_mode = false
                if not results[1] then
                    error(results[2], 0)
                end
                return unpack(results, 2)
            end)
            -- CF4-PRE (18 Dec): the recipe load sets the gametype and then loads the stock rules again
            -- (MLG.SetMLGRulesEnabled -> LoadMatchRules), so our mode's defaults have to go in after it.
            local load_recipe = rawget(mod, "LoadGameTypeRecipe")
            if type(load_recipe) == "function" then
                rawset(mod, "LoadGameTypeRecipe", function(mode, ...)
                    load_recipe(mode, ...)
                    if mwx_choosing_mode then
                        apply_mode_defaults(tostring(mode))
                    end
                end)
            end
            mwx_choose_action_hooked = true
            if type(mwx_trace) == "function" then mwx_trace("gamemodes: choose action in " .. tostring(name)) end
            return true
        end
    end
    return false
end

-- P14 (PLAYTEST-20DEC): the mode select menu (LUI.ModeSelect, HMW's mpgamemodeselectmenu) was made
-- for the 11 modes of the Standard group. Our Party group has 15, and with all rows on one page the
-- last one is drawn over the "ESC Back" hint. Page the list at the number of rows that fit above the
-- hint when a group is longer; HMW's own long lists page the same way (ListPaging.InitList, see
-- hmw_files ui_scripts/mp/patches/mpcustomclassrestrictions.lua:288).
local MODE_LIST_ROWS = 12
local function hook_mode_list()
    if mwx_mode_list_hooked then
        return
    end
    local mode_select = LUI and LUI.ModeSelect
    if type(mode_select) ~= "table" or type(rawget(mode_select, "AddModeButtons")) ~= "function" then
        return
    end
    if type(ListPaging) ~= "table" or type(ListPaging.InitList) ~= "function" then
        return
    end
    local original = rawget(mode_select, "AddModeButtons")
    rawset(mode_select, "AddModeButtons", function(menu, group, panel)
        original(menu, group, panel)
        if menu == nil or menu.list == nil then
            return
        end
        local ok, count = pcall(function() return menu.list:getNumChildren() end)
        if not ok or type(count) ~= "number" or count <= MODE_LIST_ROWS then
            return
        end
        pcall(function()
            ListPaging.InitList(menu.list, MODE_LIST_ROWS, MODE_LIST_ROWS, false, false,
                { enabled = true }, nil)
        end)
        if type(mwx_trace) == "function" then
            mwx_trace("gamemodes: mode list paged at " .. MODE_LIST_ROWS .. " (" .. count .. " rows)")
        end
    end)
    mwx_mode_list_hooked = true
    if type(mwx_trace) == "function" then mwx_trace("gamemodes: mode list hook") end
end

-- installed at load (the menu module is there before our scripts run); install_hooks retries in case
-- this LUI start loaded HMW's menus after ours
hook_mode_list()

local hooks_done = false
local function install_hooks()
    if hooks_done then
        return
    end
    hooks_done = true
    -- before any chooser is built: its rows capture button_action when the menu is built
    hook_choose_action()
    hook_mode_list()

    if not mwx_gametype_capture then
        mwx_gametype_capture = true

        local set_data = MatchRules.SetData

        -- only a pick made in the mode menu counts: the engine re-applies the current match-rules
        -- gametype when the lobby/setup is built, and that must not replace the user's choice
        local function picking_mode()
            local ok, name = pcall(function() return LUI.FlowManager.GetTopOpenAndVisibleMenuName() end)
            return ok and tostring(name) == "settings_recipe_choosetype"
        end

        local function is_pick()
            if hook_choose_action() then
                return mwx_choosing_mode
            end
            return picking_mode()
        end

        -- CF4-PRE (18 Dec): options are written with three or more arguments ("commonOption", "timeLimit", 10).
        -- The wrapper passed on only two, so every option change was lost: the Game options page did nothing and
        -- the party modes kept the limits of the mode picked before them.
        MatchRules.SetData = function(field, value, ...)
            if tostring(field) == "gametype" and is_pick() then
                local wanted = tostring(value)
                if wanted ~= "" and wanted ~= "nil" then
                    pcall(function() Engine.SetDvarString("mwx_selected_gametype", wanted) end)
                end
            end

            local ok, result = pcall(set_data, field, value, ...)
            if tostring(field) == "gametype" and is_pick() then
                hook_options_feeder()
            end
            return ok and result or false
        end
    end
    hook_options_feeder()

    -- the party state still says "war" for a party ref; the lobby panel reads ui_gametype
    if Lobby ~= nil and type(Lobby.GameTypeNameAbbreviated) == "function" and not mwx_lobby_name_hook then
        mwx_lobby_name_hook = true
        local original_name = Lobby.GameTypeNameAbbreviated
        Lobby.GameTypeNameAbbreviated = function(...)
            local ui = Engine.GetDvarString("ui_gametype")
            local private = Engine.GetDvarBool("xblive_privatematch")
            if private and ui ~= nil and ui ~= "" then
                local name = Engine.TableLookup(GameTypesTable.File, GameTypesTable.Cols.Ref, ui,
                    GameTypesTable.Cols.Name)
                if name ~= nil and name ~= "" then
                    return Engine.Localize(name)
                end
            end
            return original_name(...)
        end
    end

    if type(mwx_trace) == "function" then mwx_trace("gamemodes: hooks") end
end

setmetatable(party, {
    __index = function(table, key)
        install_hooks()

        if key == "Label" then
            local ok, value = pcall(function() return Engine.Localize("@MWX_PARTY_CAPS") end)
            value = ok and value or "@MWX_PARTY_CAPS"
            rawset(table, key, value)
            return value
        end

        if key == "List" then
            local list = build_list()
            local hidden = hidden_modes()
            local shown = {}
            for _, ref in ipairs(list) do
                if visible(ref, hidden) then
                    shown[#shown + 1] = ref
                end
            end
            rawset(table, key, shown)
            return shown
        end
    end
})

Cac.GameModes.Data.Party = party

-- Standard list: HMW's own script (liam_tests) sets it with "gtnw", which has no script in any zone.
-- dz = HMW's Drop Zone (dz.gsc in hmw_files.ff).
if Cac.GameModes.Data.Standard then
    -- ERA-CONTRACT E5b (MODES): the same hidden filter as the party list, lazily: the engine call
    -- (mwx_hidden_modes) must not run at load (M2, see the top of this file)
    local standard = Cac.GameModes.Data.Standard
    local base_standard = { "dm", "war", "sd", "dd", "dom", "conf", "sab", "koth", "hp", "dz" }
    rawset(standard, "List", nil)
    setmetatable(standard, {
        __index = function(t, key)
            if key == "List" then
                local hidden = hidden_modes()
                local shown = {}
                for _, ref in ipairs(base_standard) do
                    if visible(ref, hidden) then
                        shown[#shown + 1] = ref
                    end
                end
                rawset(t, key, shown)
                return shown
            end
            return nil
        end
    })
end

if type(mwx_trace) == "function" then mwx_trace("gamemodes: done") end
