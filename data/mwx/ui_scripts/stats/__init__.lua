-- MWX: HMW's cdata stats menu (data/cdata/ui_scripts/stats/__init__.lua) never reaches its
-- LUI.MenuBuilder.registerType("stats_menu", ...) call: the chunk aborts there when it loads with the
-- cdata zone, so the personalization menu gets the STATS button (added a few lines earlier) but the
-- menu itself is missing and the click does nothing. The prestige/rank buttons and the
-- Cac.IsCustomClassLocked wrapper after that line are missing for the same reason
-- (type(prestigeeditbutton) == nil in the live VM, 30 Nov 2026).
--
-- Register the same menu from here, lazily: registering at script load has the same problem, so it
-- happens when the personalization menu opens (the only place the STATS button exists). The original
-- registration is left alone when it works (the pcall fails on a duplicate name).
if not Engine.IsMultiplayer() then return end
if LUI == nil or LUI.onmenuopen == nil or LUI.MenuBuilder == nil then return end

local registered = false

local function createdivider(menu, text)
    local element = LUI.UIElement.new({
        leftAnchor = true,
        rightAnchor = true,
        left = 0,
        right = 0,
        topAnchor = true,
        bottomAnchor = false,
        top = 0,
        bottom = 33.33
    })

    element.scrollingToNext = true
    element:addElement(LUI.MenuBuilder.BuildRegisteredType("h1_option_menu_titlebar", {
        title_bar_text = Engine.ToUpperCase(Engine.Localize(text))
    }))

    menu.list:addElement(element)
end

local function prestigeeditbutton(menu, callback)
    local options = {}
    local max = Lobby.GetMaxPrestigeLevel()
    local prestige = Engine.GetPlayerData(0, CoD.StatsGroup.Ranked, "prestige") or 0

    for i = 0, max do
        game:addlocalizedstring("LUA_MENU_" .. i, i .. "")

        table.insert(options, {
            text = "@" .. i,
            value = i .. ""
        })
    end

    Engine.SetDvarFromString("ui_prestige_level", prestige .. "")

    LUI.Options.CreateOptionButton(menu, "ui_prestige_level", "@LUA_MENU_PRESTIGE", "@LUA_MENU_PRESTIGE_DESC",
        options, nil, nil, callback)
end

local function rankeditbutton(menu, callback)
    local options = {}
    local prestige = Engine.GetPlayerData(0, CoD.StatsGroup.Ranked, "prestige") or 0
    local experience = Engine.GetPlayerData(0, CoD.StatsGroup.Ranked, "experience") or 0

    local rank = Lobby.GetRankForXP(experience, prestige)
    local max = Rank.GetMaxRank(prestige)

    for i = 0, max do
        game:addlocalizedstring("LUA_MENU_" .. i, i .. "")

        table.insert(options, {
            text = "@" .. (i + 1),
            value = i .. ""
        })
    end

    Engine.SetDvarFromString("ui_rank_level_", rank .. "")

    return LUI.Options.CreateOptionButton(menu, "ui_rank_level_", "@LUA_MENU_RANK", "@LUA_MENU_RANK_DESC", options,
        nil, nil, callback)
end

local function build(a1)
    local menu = LUI.MenuTemplate.new(a1, {
        menu_title = Engine.ToUpperCase(Engine.Localize("@LUA_MENU_STATS")),
        menu_width = luiglobals.GenericMenuDims.OptionMenuWidth
    })

    createdivider(menu, "LUA_MENU_SETTINGS")

    LUI.Options.CreateOptionButton(menu, "cg_unlockall_items", "@LUA_MENU_UNLOCKALL_ITEMS",
        "@LUA_MENU_UNLOCKALL_ITEMS_DESC", {{
            text = "@LUA_MENU_ENABLED",
            value = true
        }, {
            text = "@LUA_MENU_DISABLED",
            value = false
        }}, nil, nil)

    LUI.Options.CreateOptionButton(menu, "cg_unlockall_loot", "@LUA_MENU_UNLOCKALL_LOOT",
        "@LUA_MENU_UNLOCKALL_LOOT_DESC", {{
            text = "@LUA_MENU_ENABLED",
            value = true
        }, {
            text = "@LUA_MENU_DISABLED",
            value = false
        }}, nil, nil)

    LUI.Options.CreateOptionButton(menu, "cg_unlockall_classes", "@LUA_MENU_UNLOCKALL_CLASSES",
        "@LUA_MENU_UNLOCKALL_CLASSES_DESC", {{
            text = "@LUA_MENU_ENABLED",
            value = true
        }, {
            text = "@LUA_MENU_DISABLED",
            value = false
        }}, nil, nil)

    createdivider(menu, "LUA_MENU_EDIT_STATS")

    local prestige = Engine.GetPlayerData(0, CoD.StatsGroup.Ranked, "prestige") or 0
    local experience = Engine.GetPlayerData(0, CoD.StatsGroup.Ranked, "experience") or 0

    prestigeeditbutton(menu, function(value)
        Engine.SetPlayerData(0, CoD.StatsGroup.Ranked, "prestige", tonumber(value))
    end)

    rankeditbutton(menu, function(value)
        local new_rank = tonumber(value)
        local new_prestige = Engine.GetPlayerData(0, CoD.StatsGroup.Ranked, "prestige") or 0
        local new_experience = new_rank == 0 and 0 or Rank.GetRankMaxXP(tonumber(value) - 1, new_prestige)

        Engine.SetPlayerData(0, CoD.StatsGroup.Ranked, "experience", new_experience)
    end)

    LUI.Options.InitScrollingList(menu.list, nil)
    LUI.Options.AddOptionTextInfo(menu)

    menu:AddBackButton()

    return menu
end

local function register()
    if registered then return end
    local ok = pcall(LUI.MenuBuilder.registerType, "stats_menu", build)
    if ok then registered = true end
end

-- The personalization menu is the only place with the STATS button; register before it can be clicked.
pcall(LUI.onmenuopen, "PlayercardMenu", register)
register()

-- The class-lock wrapper from the same cdata script (it never ran either): keep custom classes
-- unlocked while cg_unlockall_classes is on.
pcall(function()
    if Cac == nil or type(Cac.IsCustomClassLocked) ~= "function" then return end
    local isclasslocked = Cac.IsCustomClassLocked
    Cac.IsCustomClassLocked = function(...)
        if Engine.GetDvarBool("cg_unlockall_classes") then
            return false
        end

        return isclasslocked(...)
    end
end)
