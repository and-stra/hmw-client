-- MWX (7 Dec, F11): display names of the installed AW map ports in the lobby / map vote / scoreboard.
-- Lobby.GetMapName reads the engine's map table, which has no rows for the AW ports, so it returned
-- the raw load name ("mp_spark"). The names exist as localized strings (aw_map_strings.cpp:
-- MPUI_<LOADNAME without mp_>, e.g. MPUI_SPARK = "Chop Shop"); answer with those for any map the
-- engine does not know. Loaded on every LUI (re)start; wrap only once.
if Lobby == nil or type(Lobby.GetMapName) ~= "function" then return end
if Lobby.mwx_aw_map_names then return end
Lobby.mwx_aw_map_names = true

local engine_get_map_name = Lobby.GetMapName

local function strip(text)
    -- Engine.Localize marks a localized string with \31 ... \30; the engine's own map name has none
    return (string.gsub(text, "[\30\31]", ""))
end

Lobby.GetMapName = function(map, ...)
    local name = engine_get_map_name(map, ...)
    if type(map) ~= "string" or name ~= map or string.sub(map, 1, 3) ~= "mp_" then
        return name
    end
    local key = "MPUI_" .. string.upper(string.sub(map, 4))
    local ok, localized = pcall(function() return Engine.Localize(key) end)
    if not ok or type(localized) ~= "string" then
        return name
    end
    localized = strip(localized)
    if localized == "" or localized == key then
        return name
    end
    return localized
end
