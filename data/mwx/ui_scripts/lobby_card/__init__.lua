-- MWX: the private-lobby player card draws its background/emblem from the party member data, which the
-- retail client fills from the online service. MWX has no online service, so the values are empty and
-- the images fall back to the white default material (the white block above the callsign and the small
-- white patch square). When there is no patch, hide those images so the card shows name/rank cleanly.
-- The real fix (a patch/background per LAN player) is docs/todo-callsigns.md.
if not Engine.IsMultiplayer() then return end

-- M2: this script is loaded on every LUI (re)start; do not depend on lobby/menu globals being ready.
if LUI.MenuBuilder == nil then return end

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

-- U3 (15 Dec): HMW's LUI.Playercard.FeedContent (hmw zone, mp/main_menu) forces background = 0 and
-- emblem = 0 whenever xblive_privatematch is set, so every card in a private match shows the default dog
-- tags + FNG card whatever the player picked under PERSONALIZATION. The engine already answers
-- Lobby.GetMemberPatch/Background with the pick (live: 12/3 while the card showed 0/0). Re-apply the real
-- ids after HMW's feed: the local player's from Common player data, other LAN players' from the X3 table.
local function own_card()
    local ok_bg, background = pcall(function() return Cao.GetCallingCard(0) end)
    local ok_em, emblem = pcall(function() return Cao.GetEmblemPatch(0) end)
    return ok_bg and tonumber(background) or nil, ok_em and tonumber(emblem) or nil
end

-- the X3 exchange sends mwx_card_* to the other players: mirror the PERSONALIZATION picks into them
local function sync_card_dvars()
    local background, emblem = own_card()
    for name, value in pairs({ mwx_card_patch = emblem, mwx_card_background = background }) do
        if value ~= nil and dvar_int(name) ~= value then
            pcall(function() Engine.Exec("set " .. name .. " " .. tostring(value)) end)
        end
    end
end

local function is_own(gamertag)
    if gamertag == nil then return true end -- tag/name refresh events and the PERSONALIZATION card
    local name = local_name()
    if name == nil or name == "" then return true end
    local plain = string.gsub(tostring(gamertag), "%^%d", "")
    return plain == name or string.sub(plain, -string.len(name) - 1) == "]" .. name
end

local function card_ids(card, data)
    if data.gamertag ~= nil then card.mwx_owner = data.gamertag end
    local owner = card.mwx_owner
    if is_own(owner) then return own_card() end
    local plain = string.gsub(tostring(owner), "%^%d", "")
    plain = string.gsub(plain, "^%[[^%]]*%]", "")
    local entry = cards_table()[plain]
    if entry == nil and data.xuid ~= nil then entry = cards_table()[tostring(data.xuid)] end
    if entry == nil then return nil, nil end
    return entry.background, entry.patch
end

local function apply_ids(card, background, emblem)
    if background ~= nil and card.background ~= nil and CallingCardTable ~= nil then
        card.backgroundImage = background
        pcall(function() card.background:closeChildren() end)
        local animated = Engine.TableLookupByRow(CallingCardTable.File, background, CallingCardTable.Cols.AnimatedTable)
        if animated ~= nil and animated ~= "" and LUI.Playercard.CreateAnimatedCallingCard ~= nil then
            local element = LUI.Playercard.CreateAnimatedCallingCard(animated)
            if element then
                card.background:addElement(element)
                card.background:setImage(RegisterMaterial("black"))
            end
        else
            local image = Engine.TableLookupByRow(CallingCardTable.File, background, CallingCardTable.Cols.Image)
            if image ~= nil and image ~= "" then
                card.background:animateToState("default")
                local material = RegisterMaterial(image)
                Engine.CacheMaterial(material)
                card.background:setImage(material)
            end
        end
    end
    if emblem ~= nil and card.emblem ~= nil and EmblemIconTable ~= nil then
        local image = Engine.TableLookupByRow(EmblemIconTable.File, emblem, EmblemIconTable.Cols.Image)
        if image ~= nil and image ~= "" then
            local material = RegisterMaterial(image)
            Engine.CacheMaterial(material)
            card.emblem:setImage(material)
        end
    end
end

if LUI.Playercard ~= nil and type(LUI.Playercard.FeedContent) == "function" and not LUI.Playercard.mwx_u3 then
    local feed = LUI.Playercard.FeedContent
    LUI.Playercard.mwx_u3 = true
    -- cards bind feedContent when they are built (mainElement.feedContent = LUI.Playercard.FeedContent)
    LUI.Playercard.FeedContent = function(card, data)
        feed(card, data)
        if data == nil or Engine.GetDvarBool("xblive_privatematch") ~= true then return end
        local ok, background, emblem = pcall(card_ids, card, data)
        if ok and (background ~= nil or emblem ~= nil) then
            pcall(apply_ids, card, background, emblem)
        end
    end
end

-- SIDE v12 (24 Dec 2026): installed lazily and retried - in era mwr HMW's frontend does not load, so
-- the stock menus register their types after this ui_script runs (same fault as menu_keys SIDE-FIX-4).
local card_wrapped = false

local function wrap_lobby()
    if card_wrapped then return true end
    local builder = LUI.MenuBuilder and LUI.MenuBuilder.m_types_build
    if type(builder) ~= "table" then return false end
    local build = builder["menu_xboxlive_privatelobby"]
    if type(build) ~= "function" then return false end
    card_wrapped = true
    builder["menu_xboxlive_privatelobby"] = function(menu, event)
        -- MAIN's log (21:32 / 21:53): the STOCK private-lobby builder throws inside lui_common:103 and
        -- the error surfaced at our line 286, so LUI dropped the menu. Keep the stock call in a pcall:
        -- a broken stock builder then yields an empty lobby instead of the main menu.
        local ok, result = pcall(build, menu, event)
        if not ok then
            print("[mwx] private lobby: the stock builder failed: " .. tostring(result))
            return LUI.UIElement.new(CoD.CreateState(0, 0, 0, 0, CoD.AnchorTypes.All))
        end

        -- v22 point 8: PRIVATE MATCH opened the private lobby and landed back on the main menu - a
        -- wrapper that threw here (nil result, a handler on a menu that is not built) makes LUI close
        -- the menu. Our extras never run without a pcall, and the stock result is always returned.
        pcall(function()
            if result == nil then
                return
            end

            -- the card is filled by a feeder after the build; check it on a slow timer
            result:registerEventHandler("mwx_lobby_card", function(element, _)
                pcall(sync_card_dvars)
                pcall(clean_card, element)
            end)
            result:addElement(LUI.UITimer.new(500, "mwx_lobby_card", nil, true))
        end)

        return result
    end
    return true
end

wrap_lobby()
if not card_wrapped then
    pcall(function()
        LUI.onmenuopen("menu_xboxlive_privatelobby", function() wrap_lobby() end)
        LUI.onmenuopen("menu_xboxlive", function() wrap_lobby() end)
    end)
end
