-- MWX: the private-lobby player card draws its background/emblem from the party member data, which the
-- retail client fills from the online service. MWX has no online service, so the values are empty and
-- the images fall back to the white default material (the white block above the callsign and the small
-- white patch square). When there is no patch, hide those images so the card shows name/rank cleanly.
-- The real fix (a patch/background per LAN player) is docs/todo-callsigns.md.
if not Engine.IsMultiplayer() then return end

-- M2: this script is loaded on every LUI (re)start; do not depend on lobby/menu globals being ready.
if Lobby == nil or LUI.MenuBuilder == nil or LUI.MenuBuilder.m_types_build == nil then return end

local function hide(element)
    if element == nil then return end
    -- alpha 0 keeps the layout (close() would reflow the card)
    local ok = pcall(function() element:setAlpha(0) end)
    if not ok then pcall(function() element:hide() end) end
end

-- R7: the local card comes from the MWX profile dvars (the retail party member data is empty on
-- LAN). The lobby wrappers below answer for member 0 (the local player) from those dvars and for
-- every member from the LAN table (X3: mwx_cards, filled by party.cpp from the client's answer).
-- Host -> client and client -> host both travel through that exchange.
local function dvar_int(name)
    -- the card ids are INT dvars (party.cpp): GetDvarString on an int dvar reads the int bits as a
    -- string pointer and crashes in the engine (strlen(NULL), Z3-3: 0xC0000005 at 0x1400BCB13)
    local ok, value = pcall(function() return Engine.GetDvarInt(name) end)
    if not ok or value == nil then return nil end
    local number = tonumber(value)
    if number == nil then return nil end
    return number
end

local function local_card(name)
    local value = dvar_int("mwx_card_" .. name)
    if value ~= nil and value ~= 0 then return value end
    return nil
end

-- X3 (10 Dec): the LAN card table published by the client (party.cpp -> the mwx_cards dvar).
-- One entry per player: "name\x1fpatch\x1fbacking\x1fbackground", entries joined by \x1e.
local CARD_ENTRY_SEP = string.char(30)
local CARD_FIELD_SEP = string.char(31)
local CARD_ENTRY_PATTERN = "[^" .. CARD_ENTRY_SEP .. "]+"
local CARD_ENTRY_MATCH = "^([^" .. CARD_FIELD_SEP .. "]*)" .. CARD_FIELD_SEP .. "([^" .. CARD_FIELD_SEP ..
    "]*)" .. CARD_FIELD_SEP .. "([^" .. CARD_FIELD_SEP .. "]*)" .. CARD_FIELD_SEP .. "([^" .. CARD_FIELD_SEP ..
    "]*)" .. CARD_FIELD_SEP .. "([^" .. CARD_FIELD_SEP .. "]*)$"

local function cards_table()
    local ok, raw = pcall(function() return Engine.GetDvarString("mwx_cards") end)
    if not ok or type(raw) ~= "string" or raw == "" then return {} end

    -- keyed by xuid and by name: party.cpp sends "xuid\x1fname\x1fpatch\x1fbacking\x1fbackground"
    local cards = {}
    for entry in string.gmatch(raw, CARD_ENTRY_PATTERN) do
        local xuid, name, patch, backing, background = string.match(entry, CARD_ENTRY_MATCH)
        if name ~= nil and name ~= "" then
            local card = { patch = tonumber(patch), backing = tonumber(backing), background = tonumber(background) }
            cards[name] = card
            if xuid ~= nil and xuid ~= "" and xuid ~= "0" then cards[xuid] = card end
        end
    end
    return cards
end

local function member_card(member, name)
    local ok, member_name = pcall(function() return Lobby.GetMemberName(member) end)
    if not ok or type(member_name) ~= "string" or member_name == "" then return nil end

    local cards = cards_table()
    local card = cards[member_name]
    if card == nil then
        local ok_xuid, xuid = pcall(function() return Lobby.GetMemberXuid(member) end)
        if ok_xuid and type(xuid) == "string" and xuid ~= "" then card = cards[xuid] end
    end
    if card == nil then return nil end

    local value = card[name]
    if value ~= nil and value ~= 0 then return value end
    return nil
end

local function wrap_card(name, api)
    local original = Lobby[api]
    if type(original) ~= "function" then return end

    Lobby[api] = function(member, ...)
        if member == nil or member == 0 then
            local card = local_card(name)
            if card ~= nil then return card end
        end

        -- another LAN player's card (or our own when the server echoed it back)
        local card = member_card(member, name)
        if card ~= nil then return card end

        return original(member, ...)
    end
end

wrap_card("patch", "GetMemberPatch")
wrap_card("backing", "GetMemberPatchbacking")
wrap_card("background", "GetMemberBackground")

local function has_patch()
    local card = local_card("patch")
    if card ~= nil then return true end
    -- U3 (15 Dec): the local card is drawn from the player's own PERSONALIZATION choice
    -- (Common player data emblemPatchIndex / callingCardIndex, 0 = dog tags + FNG is valid). Hiding
    -- the images whenever the LAN ids were 0 blanked a card that renders fine (live: a0c4d703).
    local ok_pd, index = pcall(function()
        return Engine.GetPlayerData(0, CoD.StatsGroup.Common, "emblemPatchIndex")
    end)
    if ok_pd and type(index) == "number" and index >= 0 then return true end
    local ok, patch = pcall(function() return Lobby.GetMemberPatch(0) end)
    if not ok then return false end -- the call is not available here: treat it as "no patch"
    return patch ~= nil and patch ~= 0 and patch ~= ""
end

local function local_name()
    local ok, name = pcall(function() return Lobby.GetMemberName(0) end)
    if ok and type(name) == "string" and name ~= "" then return name end
    return Engine.GetDvarString("name")
end

local function find_text(element, text, depth)
    if element == nil or depth > 12 then return nil end

    local ok, value = pcall(function() return element:getText() end)
    if ok and value == text then return element end

    local ok_count, count = pcall(function() return element:getNumChildren() end)
    local ok_child, child = pcall(function() return element:getFirstChild() end)
    if not ok_count or not ok_child then return nil end

    local index = 0
    while child ~= nil and index < count do
        local found = find_text(child, text, depth + 1)
        if found ~= nil then return found end

        local current = child
        local ok_next, next_child = pcall(function() return current:getNextSibling() end)
        if not ok_next then return nil end
        child = next_child
        index = index + 1
    end

    return nil
end

local function clean_card(menu)
    if has_patch() then return end

    local name = local_name()
    if name == nil or name == "" then return end

    local name_element = find_text(menu, name, 0)
    if name_element == nil then return end

    local ok, card = pcall(function() return name_element:getParent() end)
    if not ok or card == nil then return end

    -- the card: backgroundContainer, the background image, the name, the patch image, another text
    local function walk(element, depth)
        if element == nil or depth > 2 then return end

        local ok_id, id = pcall(function() return element.id end)
        if ok_id and (tostring(id) == "background" or tostring(id) == "LUIImage") then
            hide(element)
        end

        local ok_count, count = pcall(function() return element:getNumChildren() end)
        local ok_child, child = pcall(function() return element:getFirstChild() end)
        if not ok_count or not ok_child then return end

        local index = 0
        while child ~= nil and index < count do
            walk(child, depth + 1)
            local current = child
            local ok_next, next_child = pcall(function() return current:getNextSibling() end)
            if not ok_next then return end
            child = next_child
            index = index + 1
        end
    end

    walk(card, 0)
end

local build = LUI.MenuBuilder.m_types_build["menu_xboxlive_privatelobby"]
if type(build) == "function" then
    LUI.MenuBuilder.m_types_build["menu_xboxlive_privatelobby"] = function(menu, event)
        local result = build(menu, event)

        -- the card is filled by a feeder after the build; check it on a slow timer
        result:registerEventHandler("mwx_lobby_card", function(element, _)
            clean_card(element)
        end)
        result:addElement(LUI.UITimer.new(500, "mwx_lobby_card", nil, true))

        return result
    end
end
