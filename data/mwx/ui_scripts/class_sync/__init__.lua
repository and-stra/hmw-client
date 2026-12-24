-- WEAPONS-1 (N19, 3 Dec 2026): one set of custom classes for menu and match.
--
-- The main-menu Create-a-Class writes the ranked set (CoD.StatsGroup.Ranked, "customClasses"),
-- but every LAN match runs as a private match (xblive_privatematch 1, party.cpp/dedicated.cpp)
-- and reads the private set (CoD.StatsGroup.Private, "privateMatchCustomClasses") - so a picked
-- weapon never reached the match (QUEUE-15 W b: XM-LAR saved, spawned with the M4A1 from
-- stats.cpp's private defaults). HMW's own servers are dedicated with xblive_privatematch 0,
-- so stock HMW reads the ranked set and never sees this.
--
-- Fix: every class write in one set is mirrored to the other, and once per session the ranked
-- classes (the ones the menu edits) are copied to the private set. The private set has 10 slots.

-- SIDE v12 (24 Dec 2026): era mwr runs MWR's own stock menus and its own Create-a-Class. This patch
-- targets HMW's layer (HMW's CAC / class storage / lobby card) and must not touch the stock one.
-- era hmw and era mw2 are unchanged.
if type(MWXEra) == "table" and type(MWXEra.Name) == "function" then
    local ok, era_name = pcall(MWXEra.Name)
    if ok and era_name == "mwr" then return end
end

if Engine == nil or CoD == nil or type(Engine.SetPlayerData) ~= "function" then
    return
end

local RANKED_KEY = "customClasses"
local PRIVATE_KEY = "privateMatchCustomClasses"
local PRIVATE_SLOTS = 10

local FIELDS = {
    { "weaponSetups", 0, "weapon" },
    { "weaponSetups", 0, "camo" },
    { "weaponSetups", 0, "reticle" },
    { "weaponSetups", 0, "kit", "attachKit" },
    { "weaponSetups", 0, "kit", "furnitureKit" },
    { "weaponSetups", 1, "weapon" },
    { "weaponSetups", 1, "camo" },
    { "weaponSetups", 1, "reticle" },
    { "weaponSetups", 1, "kit", "attachKit" },
    { "weaponSetups", 1, "kit", "furnitureKit" },
    { "equipment", 0 },
    { "equipment", 1 },
    { "perkSlots", 0 },
    { "perkSlots", 1 },
    { "perkSlots", 2 },
    { "meleeWeapon" },
}

local function groups()
    local g = CoD.StatsGroup
    if type(g) ~= "table" or g.Ranked == nil or g.Private == nil then
        return nil, nil
    end
    return g.Ranked, g.Private
end

-- the module can run more than once (LUI reloads); wrap the engine function only once
if rawget(_G, "__mwx_class_sync") == nil then
    local raw_set = Engine.SetPlayerData
    local raw_get = Engine.GetPlayerData

    local function mirror(controller, group, key, slot, ...)
        local ranked, private = groups()
        slot = tonumber(slot)
        if ranked == nil or slot == nil or slot < 0 or slot >= PRIVATE_SLOTS then
            return
        end
        if group == ranked and key == RANKED_KEY then
            pcall(raw_set, controller, private, PRIVATE_KEY, slot, ...)
        elseif group == private and key == PRIVATE_KEY then
            pcall(raw_set, controller, ranked, RANKED_KEY, slot, ...)
        end
    end

    local ok = pcall(function()
        Engine.SetPlayerData = function(controller, group, key, ...)
            local result = raw_set(controller, group, key, ...)
            mirror(controller, group, key, ...)
            return result
        end
    end)

    local function copy_ranked_to_private(controller)
        local ranked, private = groups()
        if ranked == nil or type(raw_get) ~= "function" then
            return 0
        end
        local copied = 0
        for slot = 0, PRIVATE_SLOTS - 1 do
            for _, field in ipairs(FIELDS) do
                local got, value = pcall(raw_get, controller, ranked, RANKED_KEY, slot, unpack(field))
                if got and value ~= nil then
                    local have_ok, have = pcall(raw_get, controller, private, PRIVATE_KEY, slot, unpack(field))
                    if not have_ok or have ~= value then
                        -- unpack() mid-list would be cut to one value: build the argument list
                        local args = { controller, private, PRIVATE_KEY, slot }
                        for _, part in ipairs(field) do
                            args[#args + 1] = part
                        end
                        args[#args + 1] = value
                        if pcall(raw_set, unpack(args)) then
                            copied = copied + 1
                        end
                    end
                end
            end
        end
        return copied
    end

    _G.__mwx_class_sync = {
        wrapped = ok,
        copy = copy_ranked_to_private,
        synced = false,
    }
end

-- WEAPONS-1 (3 Dec 2026): HMW's DEATH STREAK row stores into "meleeWeapon" (a Weapon enum
-- field). Before the ddl_weapon_enum fix, writing "none" could land on a reused duplicate
-- index that now carries a ported weapon, so saved classes show a gun (AK-47, G3) as their
-- deathstreak. Anything that is not one of the deathstreaks is reset to "none".
local function valid_deathstreaks()
    local valid = { none = true }
    local list = Cac ~= nil and type(Cac.Weapons) == "table" and type(Cac.Weapons.Melee) == "table"
        and Cac.Weapons.Melee.weapon_melee or nil
    if type(list) ~= "table" or #list == 0 then
        return nil
    end
    for _, item in ipairs(list) do
        local name = type(item) == "table" and item[1] or item
        if type(name) == "string" then
            valid[name] = true
        end
    end
    return valid
end

local function fix_deathstreaks(controller)
    local valid = valid_deathstreaks()
    local ranked, private = groups()
    if valid == nil or ranked == nil then
        return 0
    end
    local fixed = 0
    for _, set in ipairs({ { ranked, RANKED_KEY }, { private, PRIVATE_KEY } }) do
        for slot = 0, PRIVATE_SLOTS - 1 do
            local got, value = pcall(Engine.GetPlayerData, controller, set[1], set[2], slot, "meleeWeapon")
            if got and type(value) == "string" and not valid[value] then
                if pcall(Engine.SetPlayerData, controller, set[1], set[2], slot, "meleeWeapon", "none") then
                    fixed = fixed + 1
                end
            end
        end
    end
    return fixed
end

local function sync_once()
    local state = rawget(_G, "__mwx_class_sync")
    if state == nil then
        return
    end
    if not state.deathstreaks_fixed then
        local ok, fixed = pcall(fix_deathstreaks, 0)
        if ok and valid_deathstreaks() ~= nil then
            state.deathstreaks_fixed = true
            state.deathstreaks_reset = fixed
        end
    end
    if state.synced then
        return
    end
    state.synced = true
    state.copied = state.copy(0)
end

if LUI ~= nil and LUI.onmenuopen ~= nil then
    -- PLAY ONLINE (the private lobby) is where every LAN match starts
    LUI.onmenuopen("menu_xboxlive", sync_once)
    -- Cac.Weapons (the deathstreak list) can still be empty in the lobby; retry in the CAC
    LUI.onmenuopen("CacMenu", sync_once)
end
