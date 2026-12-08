-- MWX (7 Dec, F11; 8 Dec): display names of the installed AW map ports. Lobby.GetMapName (lobby, map
-- vote, scoreboard) and Game.GetMapDisplayName (in-match screens such as CHANGE TEAM) read the engine's
-- map table, which has no rows for the AW ports, so they returned the raw load name ("mp_dam"). The
-- names exist as localized strings (aw_map_strings.cpp: MPUI_<LOADNAME without mp_>); answer with
-- those for any map the engine does not know. Loaded on every LUI (re)start; wrap only once.
local function strip(text)
    -- Engine.Localize marks a localized string with \31 ... \30; the engine's own map name has none
    return (string.gsub(text, "[\30\31]", ""))
end

local function aw_name(load_name)
    if type(load_name) ~= "string" or string.sub(string.lower(load_name), 1, 3) ~= "mp_" then
        return nil
    end
    local key = "MPUI_" .. string.upper(string.sub(load_name, 4))
    local ok, localized = pcall(function() return Engine.Localize(key) end)
    if not ok or type(localized) ~= "string" then
        return nil
    end
    localized = strip(localized)
    if localized == "" or localized == key then
        return nil
    end
    return localized
end

local function wrap(tbl, fn_name)
    if tbl == nil or type(tbl[fn_name]) ~= "function" or tbl["mwx_aw_" .. fn_name] then return end
    tbl["mwx_aw_" .. fn_name] = true
    local engine_fn = tbl[fn_name]
    tbl[fn_name] = function(...)
        local name = engine_fn(...)
        -- the engine answers with the load name for a map it does not know
        if type(name) == "string" then
            return aw_name(name) or name
        end
        return name
    end
end

wrap(Lobby, "GetMapName")
wrap(Game, "GetMapDisplayName")
