-- MWX: MODS button in the main menu and the mods menu (folders in GAME\mods\, see mods.cpp).
-- Loading or unloading a mod relaunches the game.
if not Engine.InFrontend() or not Engine.IsMultiplayer() then return end

local function list_mods()
    local result = {}
    local data = game:listmods()
    for record in string.gmatch(data, "([^\31]+)") do
        local path, name, desc = string.match(record, "^([^\t]*)\t([^\t]*)\t(.*)$")
        if path and path ~= "" then
            table.insert(result, { path = path, name = name ~= "" and name or path, desc = desc or "" })
        end
    end
    return result
end

local function add_divider(menu, text)
    local element = LUI.UIElement.new({
        leftAnchor = true, rightAnchor = true, left = 0, right = 0,
        topAnchor = true, bottomAnchor = false, top = 0, bottom = 33.33
    })
    element.scrollingToNext = true
    element:addElement(LUI.MenuBuilder.BuildRegisteredType("h1_option_menu_titlebar", {
        title_bar_text = Engine.ToUpperCase(text)
    }))
    menu.list:addElement(element)
end

LUI.MenuBuilder.registerType("mwx_mods_menu", function(root)
    local menu = LUI.MenuTemplate.new(root, {
        menu_title = "@MWX_MENU_MODS",
        exclusiveController = 0,
        menu_width = 400,
        menu_top_indent = LUI.MenuTemplate.spMenuOffset,
        showTopRightSmallBar = true,
        uppercase_title = true
    })

    local loaded = game:getloadedmod()
    local mods = list_mods()

    if loaded ~= "" then
        local loaded_name = loaded
        for _, mod in ipairs(mods) do
            if mod.path == loaded then loaded_name = mod.name end
        end
        add_divider(menu, Engine.Localize("@MWX_MODS_LOADED") .. ": " .. loaded_name)
        menu:AddButton("@MWX_MODS_UNLOAD", function()
            Engine.Exec("unloadmod")
        end, nil, true, nil, { desc_text = Engine.Localize("@MWX_MODS_UNLOAD_DESC") })
    end

    add_divider(menu, Engine.Localize("@MWX_MODS_AVAILABLE"))

    local count = 0
    for _, mod in ipairs(mods) do
        if mod.path ~= loaded then
            count = count + 1
            game:addlocalizedstring("MWX_MOD_NAME_" .. count, mod.name)
            game:addlocalizedstring("MWX_MOD_DESC_" .. count, mod.desc)
            local path = mod.path
            menu:AddButton("@MWX_MOD_NAME_" .. count, function()
                Engine.Exec("loadmod \"" .. path .. "\"")
            end, nil, true, nil, { desc_text = Engine.Localize("@MWX_MOD_DESC_" .. count) })
        end
    end

    if count == 0 and loaded == "" then
        add_divider(menu, Engine.Localize("@MWX_MODS_NONE"))
    end

    menu:AddBackButton(function(m)
        Engine.PlaySound(CoD.SFX.MenuBack)
        LUI.FlowManager.RequestLeaveMenu(m)
    end)

    LUI.Options.InitScrollingList(menu.list, nil)
    menu:CreateBottomDivider()
    menu.optionTextInfo = LUI.Options.AddOptionTextInfo(menu)

    return menu
end)

-- HMW has no LUI.addmenubutton (calling it threw at frontend load and crashed the
-- client in the engine's error path); wrap the registered mp_main_menu builder instead.
local function move_before_last(list)
    local children = {}
    local child = list:getFirstChild()
    while child ~= nil do
        children[#children + 1] = child
        child = child:getNextSibling()
    end

    local count = #children
    if count < 2 then return end

    -- the last element is the button AddButton just added (MODS), the one before it is Quit
    local mods = children[count]
    for i = 1, count do
        list:removeElement(children[i])
    end

    for i = 1, count - 2 do
        list:addElement(children[i])
    end

    list:addElement(mods)
    list:addElement(children[count - 1])
end

-- SIDE v12 (24 Dec 2026): installed lazily and retried - in era mwr HMW's frontend does not load,
-- so the stock menus register their types after this ui_script runs, and the old "return if the type
-- is not there yet" left the MODS button out (same fault as menu_keys SIDE-FIX-4).
local wrapped = false

local function wrap_main_menu()
    if wrapped then return true end
    local builder = LUI.MenuBuilder and LUI.MenuBuilder.m_types_build
    if type(builder) ~= "table" then return false end
    local build_main_menu = builder["mp_main_menu"]
    if type(build_main_menu) ~= "function" then return false end
    wrapped = true
    builder["mp_main_menu"] = function(menu, event)
        local result = build_main_menu(menu, event)
        result:AddButton("@MWX_MENU_MODS", function()
            LUI.FlowManager.RequestAddMenu(nil, "mwx_mods_menu")
        end)

        if result.list ~= nil then
            move_before_last(result.list)
        end

        return result
    end
    return true
end

wrap_main_menu()
if not wrapped then
    pcall(function() LUI.onmenuopen("mp_main_menu", function() wrap_main_menu() end) end)
end
