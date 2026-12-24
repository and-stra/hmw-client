-- MWX survival shop (24 Dec 2026, MODES): the popup the mode opens when a player uses a station.
--
-- The mode writes the state into dvars and reads the answer back:
--   mwx_shop_open   "1" while the shop is open
--   mwx_shop_title  the station's name key
--   mwx_shop_money  that player's money
--   mwx_shop_items  "ref|price|kind;ref|price|kind;..."
--   mwx_shop_buy    <- the ref the player picked (the mode buys and clears it)
--
-- The popup is a normal LUI menu (the same pattern as ui_scripts\mods), opened on the controller of
-- the player who used the station, so in splitscreen each half gets its own. Everything is inside
-- pcall: if the menu cannot be built the mode keeps running and closes the shop itself.
if Engine == nil or Engine.InFrontend == nil then return end
if LUI == nil or LUI.MenuBuilder == nil then return end

-- ui_scripts load ONCE, in the frontend: the game HUD module does not exist yet and a match is not
-- running. The client calls MWXSurvivalShop_Install() while the survival mode runs
-- (ui_scripting::eval from gamemodes.cpp); it is idempotent.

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

local function item_label(item)
    local name = item.ref
    -- a readable name: the ref without its _mp and prefix
    name = string.gsub(name, "_mp$", "")
    name = string.gsub(name, "^h1_", "")
    name = string.gsub(name, "^h2_", "")
    return string.upper(name) .. "   $" .. tostring(item.price)
end

local function buy(item)
    pcall(function() Engine.SetDvarString("mwx_shop_buy", item.ref) end)
    pcall(function() Engine.SetDvarInt("mwx_shop_open", 0) end)
end

LUI.MenuBuilder.registerType("mwx_survival_shop", function(root)
    local menu = LUI.MenuTemplate.new(root, {
        menu_title = Engine.GetDvarString("mwx_shop_title"),
        menu_width = 520,
        showTopRightSmallBar = true,
        uppercase_title = true,
    })

    local money = Engine.GetDvarString("mwx_shop_money")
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
        menu:AddButton(item_label(item), function()
            buy(item)
            pcall(function() LUI.FlowManager.RequestLeaveMenu(menu) end)
        end, nil, true, nil, { desc_text = item.kind })
    end

    menu:AddBackButton(function(m)
        pcall(function() Engine.SetDvarInt("mwx_shop_open", 0) end)
        pcall(function() LUI.FlowManager.RequestLeaveMenu(m) end)
    end)

    pcall(function() LUI.Options.InitScrollingList(menu.list, nil) end)
    pcall(function() menu:CreateBottomDivider() end)

    open_menu = menu
    return menu
end)

-- the mode's dvar opens the popup; the HUD side already ticks, so this is a small watcher of its own
-- (the install flag is a module-local: LUI module tables forbid new members, "Tried to create module
-- variable __mwx_survival_shop")
local installed = false

MWXSurvivalShop_Install = function()
    if installed then return end
    installed = true

    local was_open = false

    local function tick()
        pcall(function()
            local open = Engine.GetDvarString("mwx_shop_open")
            -- two clients: the server marks the shopper's client (split screen is one client, and
            -- mwx_shop_player then picks the half); without the mark every screen went modal
            local mine = Engine.GetDvarString("mwx_shop_open_client")

            if open == "1" and (mine == nil or mine == "" or mine == "1") and not was_open then
                was_open = true
                -- the split-screen half that used the station owns the popup (controller index)
                local controller = tonumber(Engine.GetDvarString("mwx_shop_player") or "0") or 0
                LUI.FlowManager.RequestAddMenu(nil, "mwx_survival_shop", true, controller, false)
            elseif open ~= "1" and was_open then
                was_open = false
                if open_menu ~= nil then
                    local menu = open_menu
                    open_menu = nil
                    pcall(function() LUI.FlowManager.RequestLeaveMenu(menu) end)
                end
            end
        end)
    end

    -- a timer element needs a parent menu; use the HUD root the survival HUD installs, else the
    -- game's own hud element when it exists
    local ok, MPHud = pcall(function() return luiglobals.require("LUI.mp_hud.MPHud") end)

    if not ok or type(MPHud) ~= "table" or type(MPHud.initWidgets) ~= "function" then
        return
    end

    local original = MPHud.initWidgets
    MPHud.initWidgets = function(hud, ...)
        original(hud, ...)

        pcall(function()
            if hud == nil then return end
            local watcher = LUI.UIElement.new({ topAnchor = true, leftAnchor = true, width = 1, height = 1 })
            watcher:registerEventHandler("mwx_shop_watch", function() tick() end)
            watcher:addElement(LUI.UITimer.new(250, "mwx_shop_watch", nil, true))
            MPHud.addWidget(hud, watcher, {})
        end)
    end

    MWXSurvivalShop_Installed = true
end
