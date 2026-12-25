-- MWX survival shop (24 Dec 2026, MODES; layout from the reference 25 Dec, SURVPORT).
--
-- The reference's armory popup (h2-survival-mod: survival_ui\popups\specops_ui_weaponstore.lua and
-- storemenu.lua) is a store menu with the station's title, the player's credits, one row per item
-- with its price and its class, the credit share row and a back button. This is that layout in H1's
-- LUI (same LUI family, our own ids and the dvars the mode writes):
--   mwx_shop_open   "1" while the shop is open
--   mwx_shop_title  the station's name key (MWX_SURV_STATION_*)
--   mwx_shop_money  that player's money
--   mwx_shop_items  "ref|price|kind;ref|price|kind;..."
--   mwx_shop_buy    <- the ref the player picked (the mode buys and clears it)
--
-- The popup is a normal LUI menu (the same pattern as ui_scripts\mods), opened on the controller of
-- the player who used the station, so in splitscreen each half gets its own. Everything is inside
-- pcall: if the menu cannot be built the mode keeps running and closes the shop itself.
if Engine == nil or Engine.InFrontend == nil then return end
if LUI == nil or LUI.MenuBuilder == nil then return end

local open_menu = nil

local function parse_items(text)
    local items = {}
    if type(text) ~= "string" or text == "" then return items end

    for record in string.gmatch(text, "([^;]+)") do
        local ref, price, kind = string.match(record, "^([^|]*)|([^|]*)|([^|]*)$")
        if ref ~= nil and ref ~= "" then
            items[#items + 1] = { ref = ref, price = tonumber(price) or 0, kind = kind or "weapon" }
        end
    end

    return items
end

-- The reference's item names (survival_armories.csv name strings). Our refs are the same names, so
-- the label is a small table plus a fallback that reads the ref (h2_ak47_mp -> AK47).
local names = {
    ammo = "AMMO REFILL",
    armor = "BODY ARMOUR",
    laststand = "SELF-REVIVE",
    sentry = "SENTRY GUN",
    rpg = "RPG",
    fraggrenade = "FRAG GRENADE",
    flash_grenade = "FLASH GRENADE",
    claymore = "CLAYMORE",
    c4 = "C4",
    remote_missile = "PREDATOR MISSILE",
    precision_airstrike = "PRECISION AIRSTRIKE",
    friendly_support_delta = "DELTA SQUAD",
    friendly_support_riotshield = "RIOT SHIELD SQUAD",
    specialty_fastreload = "SLEIGHT OF HAND",
    specialty_bulletaccuracy = "STEADY AIM",
    specialty_longersprint = "LONGER SPRINT",
    share = "SHARE $500 WITH YOUR PARTNER",
}

local kinds = {
    weapon = "WEAPON",
    lethal = "EQUIPMENT",
    tactical = "EQUIPMENT",
    armor = "ARMOUR",
    revive = "SELF-REVIVE",
    ammo = "AMMO",
    sentry = "KILLSTREAK",
    missile = "KILLSTREAK",
    airstrike = "KILLSTREAK",
    ally_delta = "FRIENDLY SQUAD",
    ally_riot = "FRIENDLY SQUAD",
    perk = "PERK",
    share = "CREDITS",
}

local function item_label(item)
    local name = names[item.ref]
    if name == nil then
        name = string.gsub(item.ref, "_mp$", "")
        name = string.gsub(name, "^h1_", "")
        name = string.gsub(name, "^h2_", "")
        name = string.upper(name)
    end

    if item.kind == "share" then
        return name
    end

    return name .. "   $" .. tostring(item.price)
end

local function item_desc(item)
    return kinds[item.kind] or string.upper(item.kind or "")
end

-- a name key the mode wrote (MWX_SURV_STATION_WEAPONS) through the engine's localizer
local function localize(text)
    if type(text) ~= "string" or text == "" then return "" end
    if string.match(text, "^[A-Z][A-Z0-9_]+$") then
        local ok, value = pcall(function() return Engine.Localize("@" .. text) end)
        if ok and value ~= nil and value ~= "" then return value end
    end
    return text
end

local function buy(item)
    pcall(function() Engine.SetDvarString("mwx_shop_buy", item.ref) end)
    pcall(function() Engine.SetDvarInt("mwx_shop_open", 0) end)
end

LUI.MenuBuilder.registerType("mwx_survival_shop", function(root)
    local menu = LUI.MenuTemplate.new(root, {
        menu_title = localize(Engine.GetDvarString("mwx_shop_title")),
        menu_width = 560,
        showTopRightSmallBar = true,
        uppercase_title = true,
    })

    local money = tonumber(Engine.GetDvarString("mwx_shop_money") or "0") or 0
    local header = LUI.UIText.new({
        leftAnchor = true, rightAnchor = true, topAnchor = true, top = 0,
        height = 24, alignment = LUI.Alignment.Left, color = Colors.white,
    })
    header:setText("$" .. tostring(money))
    menu.list:addElement(header)

    local items = parse_items(Engine.GetDvarString("mwx_shop_items"))

    if #items == 0 then
        menu:AddButton("@MWX_SURV_SHOP_EMPTY", function() end, nil, true, nil, {})
    end

    for _, item in ipairs(items) do
        -- every row stays selectable (the proven AddButton call); the mode refuses a purchase the
        -- player cannot pay for, with the "not enough money" hint
        menu:AddButton(item_label(item), function()
            buy(item)
            open_menu = nil
            pcall(function() LUI.FlowManager.RequestLeaveMenu(menu) end)
        end, nil, true, nil, { desc_text = item_desc(item) })
    end

    menu:AddBackButton(function(m)
        open_menu = nil
        pcall(function() Engine.SetDvarInt("mwx_shop_open", 0) end)
        pcall(function() LUI.FlowManager.RequestLeaveMenu(m) end)
    end)

    pcall(function() LUI.Options.InitScrollingList(menu.list, nil) end)
    pcall(function() menu:CreateBottomDivider() end)

    open_menu = menu
    return menu
end)

-- The mode's dvar opens the popup: one small watcher per LUI root (split screen has one root per
-- half), and only the half that used the station (mwx_shop_player) opens it, so the popup belongs to
-- that controller. The client calls the install once a second while the mode runs (gamemodes.cpp).
local function build_watcher(index)
    local watcher = LUI.UIElement.new({ topAnchor = true, leftAnchor = true, width = 1, height = 1 })
    watcher.id = "mwx_survival_shop_watch"
    local was_open = false

    watcher:registerEventHandler("mwx_shop_watch", function()
        pcall(function()
            local open = Engine.GetDvarString("mwx_shop_open") == "1"
            -- two clients: the server marks the shopper's client; split screen is one client and
            -- mwx_shop_player then picks the half
            local mine = Engine.GetDvarString("mwx_shop_open_client")
            local half = tonumber(Engine.GetDvarString("mwx_shop_player") or "0") or 0

            if open and mine ~= "0" and (half < 0 or half == index) and not was_open then
                was_open = true
                LUI.FlowManager.RequestAddMenu(nil, "mwx_survival_shop", true, index, false)
            elseif not open and was_open then
                was_open = false
                if open_menu ~= nil then
                    local menu = open_menu
                    open_menu = nil
                    pcall(function() LUI.FlowManager.RequestLeaveMenu(menu) end)
                end
            end
        end)
    end)
    watcher:addElement(LUI.UITimer.new(250, "mwx_shop_watch", nil, false))
    return watcher
end

MWXSurvivalShop_Install = function()
    if LUI.roots == nil or Engine.InFrontend() then return end

    for name, lui in pairs(LUI.roots) do
        if lui.mwx_survival_shop == nil then
            local index = tonumber(string.match(tostring(name), "%d+") or "0") or 0
            local watcher = build_watcher(index)
            lui.mwx_survival_shop = watcher
            lui:addElement(watcher)
        end
    end

    MWXSurvivalShop_Installed = true
end
