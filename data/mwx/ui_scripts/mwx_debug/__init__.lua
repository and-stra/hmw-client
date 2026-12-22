-- MWX test interface: LUI helpers (see docs/mcp.md).
-- Loaded with the other MWX ui_scripts; nothing runs until the debug RPC calls it.
--
-- H1's LUI elements are userdata with a dynamic __index: only a few fields (id) and the methods
-- of the class are readable. Children: getNumChildren() / getFirstChild() / getNextSibling();
-- text: getText() (UIText only); layout: getRect(); visibility: isClosed().
-- The menu stack is LUI.FlowManager + LUI.MenuBuilder.m_types_build (all registered menu names).

mwx_debug = mwx_debug or {}

mwx_debug.max_depth = 6
mwx_debug.max_nodes = 400

local function encode_string(value)
    local escapes = {
        ['\\'] = '\\\\',
        ['"'] = '\\"',
        ['\n'] = '\\n',
        ['\r'] = '\\r',
        ['\t'] = '\\t',
        ['\b'] = '\\b',
        ['\f'] = '\\f'
    }
    -- control characters must be escaped, nlohmann::json rejects them raw
    return '"' .. string.gsub(value, '[%z\1-\31\\"]', function(character)
        return escapes[character] or string.format('\\u%04x', string.byte(character))
    end) .. '"'
end

local function encode(value, depth, seen)
    local value_type = type(value)

    if value == nil then
        return 'null'
    end
    if value_type == 'boolean' then
        return value and 'true' or 'false'
    end
    if value_type == 'number' then
        if value ~= value or value == math.huge or value == -math.huge then
            return 'null'
        end
        if value == math.floor(value) then
            return string.format('%d', value)
        end
        return string.format('%.4f', value)
    end
    if value_type == 'string' then
        return encode_string(value)
    end
    if value_type ~= 'table' then
        return encode_string(tostring(value))
    end
    if depth <= 0 or seen[value] then
        return 'null'
    end

    seen[value] = true

    local count = 0
    for key, entry in pairs(value) do
        count = count + 1
    end

    local is_array = count > 0
    for i = 1, count do
        if value[i] == nil then
            is_array = false
            break
        end
    end

    local result
    if is_array or count == 0 then
        local parts = {}
        for i = 1, count do
            parts[i] = encode(value[i], depth - 1, seen)
        end
        result = '[' .. table.concat(parts, ',') .. ']'
    else
        local parts = {}
        for key, entry in pairs(value) do
            parts[#parts + 1] = encode_string(tostring(key)) .. ':' .. encode(entry, depth - 1, seen)
        end
        result = '{' .. table.concat(parts, ',') .. '}'
    end

    seen[value] = nil
    return result
end

function mwx_debug.to_json(value)
    return encode(value, 6, {})
end

function mwx_debug.keys(value)
    local result = {}
    for key, entry in pairs(value) do
        result[#result + 1] = tostring(key) .. ' = ' .. tostring(entry)
    end
    table.sort(result)
    return table.concat(result, '\n')
end

local function safe(fn, default)
    local ok, value = pcall(fn)
    if ok then
        return value
    end
    return default
end

local function upper(value)
    return string.upper(tostring(value or ''))
end

local function get_root()
    return safe(function() return Engine.GetLuiRoot() end, nil)
end

-- name of the top open menu ('' when none); used for the synthetic element ids
local function menu_name()
    return tostring(safe(function() return LUI.FlowManager.GetTopOpenAndVisibleMenuName() end, ''))
end

local function describe(element, focus_id)
    local id = safe(function() return element.id end, nil)
    local text = safe(function() return element:getText() end, nil)

    local node = {
        id = tostring(id),
        full_id = tostring(safe(function() return element:getFullID() end, '')),
        visible = not safe(function() return element:isClosed() end, false)
    }

    if type(text) == 'string' and text ~= '' then
        node.text = text
    end

    if focus_id ~= nil and id ~= nil and tostring(id) == tostring(focus_id) then
        node.focused = true
    end

    local rect = safe(function() return element:getRect() end, nil)
    if type(rect) == 'table' then
        node.rect = rect
    end

    return node
end

-- walks the tree below `element`; `visit(element, node, depth)` is called for every child
local function walk(element, visit, depth, budget, seen)
    if depth > mwx_debug.max_depth or budget.count >= mwx_debug.max_nodes then
        return
    end

    local count = safe(function() return element:getNumChildren() end, 0)
    if type(count) ~= 'number' or count <= 0 then
        return
    end

    local child = safe(function() return element:getFirstChild() end, nil)
    local index = 0

    while child ~= nil and index < count and budget.count < mwx_debug.max_nodes do
        if seen[child] then
            break
        end
        seen[child] = true

        if visit(child, depth) ~= false then
            walk(child, visit, depth + 1, budget, seen)
        end

        child = safe(function() return child:getNextSibling() end, nil)
        index = index + 1
    end
end

local function open_menu_names()
    local root = get_root()
    local names = {}

    if root == nil then
        return names
    end

    local types = LUI.MenuBuilder and LUI.MenuBuilder.m_types_build or {}
    for name, _ in pairs(types) do
        local open = safe(function() return LUI.FlowManager.IsMenuOpenAndVisible(root, name) end, false)
        if open then
            names[#names + 1] = tostring(name)
        end
    end

    table.sort(names)
    return names
end

function mwx_debug.snapshot()
    local root = get_root()
    if root == nil then
        return mwx_debug.to_json({ error = 'no LUI root (frontend not loaded)' })
    end

    local focus_id = safe(function() return LUI.UIRoot.GetFirstButtonActionInFocusId(root) end, nil)
    local budget = { count = 0 }
    local seen = {}
    local menu = menu_name()
    local ordinal = 0
    local result = {
        menu = menu,
        open_menus = open_menu_names(),
        elements = {}
    }

    local function visit(element, depth)
        budget.count = budget.count + 1
        ordinal = ordinal + 1
        local node = describe(element, focus_id)
        -- menus do not name every widget; give the unnamed ones a stable id so the
        -- whole tree is clickable by id (menu name + position in the walk)
        if node.id == '' then
            node.id = menu .. '#' .. tostring(ordinal)
            node.synthetic = true
        end
        node.depth = depth
        result.elements[#result.elements + 1] = node
        return true
    end

    walk(root, visit, 0, budget, seen)
    result.count = budget.count

    -- buttons carry their caption in a child label, so let every node that has no own
    -- text inherit the first text below it (the button then shows "PRIVATE MATCH")
    local elements = result.elements
    for i = #elements, 1, -1 do
        local node = elements[i]
        if node.text == nil then
            local j = i + 1
            while j <= #elements and elements[j].depth > node.depth do
                if elements[j].text ~= nil then
                    node.text = elements[j].text
                    break
                end
                j = j + 1
            end
        end
    end

    return mwx_debug.to_json(result)
end


-- finds a visible element by id (exact, then substring; also the synthetic `<menu>#<n>`
-- ids from snapshot) or by its text
local function find_element(id, text, index)
    local root = get_root()
    if root == nil then
        return nil
    end

    local wanted_id = id ~= nil and string.lower(tostring(id)) or nil
    local wanted_text = text ~= nil and string.lower(tostring(text)) or nil
    local wanted_index = index ~= nil and tonumber(index) or 1
    local menu = menu_name()

    local matches = {}
    local exact = {}

    local function consider(element, synthetic)
        local element_id = safe(function() return element.id end, nil)
        local element_text = safe(function() return element:getText() end, nil)

        if wanted_id ~= nil then
            local current = string.lower(tostring(element_id or ''))
            local current_synthetic = synthetic ~= nil and string.lower(synthetic) or nil

            if current == wanted_id or current_synthetic == wanted_id then
                exact[#exact + 1] = element
                return
            end
            if (current ~= '' and string.find(current, wanted_id, 1, true) ~= nil)
                or (current_synthetic ~= nil and string.find(current_synthetic, wanted_id, 1, true) ~= nil) then
                matches[#matches + 1] = element
                return
            end
        end

        if wanted_text ~= nil and type(element_text) == 'string' then
            local current = string.lower(element_text)
            if current == wanted_text then
                exact[#exact + 1] = element
                return
            end
            if string.find(current, wanted_text, 1, true) ~= nil then
                matches[#matches + 1] = element
            end
        end
    end

    consider(root, nil)

    local ordinal = 0
    walk(root, function(element)
        ordinal = ordinal + 1
        consider(element, menu .. '#' .. tostring(ordinal))
        return true
    end, 0, { count = 0 }, {})

    local list = #exact > 0 and exact or matches
    return list[wanted_index], #list
end


local function element_info(element)
    return {
        id = tostring(safe(function() return element.id end, '')),
        full_id = tostring(safe(function() return element:getFullID() end, '')),
        text = safe(function() return element:getText() end, nil)
    }
end

local pending_actions = {}
local action_counter = 0

-- Runs `action` from the game's own LUI event loop. Calling Engine.ExecNow (which the menu
-- button handlers do) directly from a loadstring chunk fails, so the click has to happen in a
-- timer event like the game's own button presses do.
local function queue_action(root, action)
    -- U1 (15 Dec): a new handler name per click kept every closure (and the element it captured, e.g. a
    -- whole closed CacDetails tree) on the root: ~110 kB of Lua heap per ui_click, which the CAC stress
    -- runs read as a game leak (key-driven opens: flat). Reuse 8 names so a new click replaces an old one.
    action_counter = action_counter % 8 + 1
    local name = 'mwx_debug_action_' .. tostring(action_counter)

    local function run()
        local result = { }
        local ok, error = pcall(action)
        result.ok = ok
        if not ok then
            result.error = tostring(error)
        end
        pending_actions[#pending_actions + 1] = result
        -- no cap: debug_server's wait_action counts this array (a tiny {ok} per click)
    end

    local registered = safe(function()
        root:registerEventHandler(name, function(_, _) run() end)
        return true
    end, false)

    if not registered then
        return false
    end

    local added = safe(function()
        root:addElement(LUI.UITimer.new(50, name, nil, true))
        return true
    end, false)

    return added
end

local function get_action_root(element)
    return safe(function() return element:getRootParent() end, nil) or get_root()
end

-- widget ids that only describe a part of a row (a label or the button background);
-- a click on those does not reach the menu handler, so climb to the real button
local generic_ids = {
    text_label = true,
    buttoncontainer = true,
    button = true,
    luitext = true,
    luiimage = true,
    luielement = true,
    container = true,
}

local function interactive_ancestor(element)
    local node = safe(function() return element:getParent() end, nil)
    local hops = 0
    local menu = string.lower(menu_name())

    while node ~= nil and hops < 12 do
        local id = tostring(safe(function() return node.id end, '') or '')
        local lower = string.lower(id)
        if id ~= '' and not generic_ids[lower] and lower ~= menu
            and string.find(lower, '_container$') == nil then
            return node
        end
        node = safe(function() return node:getParent() end, nil)
        hops = hops + 1
    end

    return nil
end

function mwx_debug.click(element_id, text, index)
    local element, count = find_element(element_id, text, index)
    if element == nil then
        return mwx_debug.to_json({ ok = false, error = 'no matching element', count = count or 0 })
    end

    local info = element_info(element)
    info.matches = count or 1

    local real_id = string.lower(info.id)
    if text ~= nil or real_id == '' or generic_ids[real_id] then
        local ancestor = interactive_ancestor(element)
        if ancestor ~= nil then
            element = ancestor
            info.clicked_id = tostring(safe(function() return ancestor.id end, ''))
        end
    end

    local root = get_action_root(element)
    if root == nil then
        info.ok = false
        info.error = 'no LUI root'
        return mwx_debug.to_json(info)
    end

    local queued = queue_action(root, function()
        -- stock menu handlers read event.controller (older LUI API), newer ones
        -- controllerIndex; send both so Play Online / game setup work from the debug UI
        element:processEvent({ name = 'button_action', controller = 0, controllerIndex = 0 })
    end)

    info.ok = queued
    info.queued = queued
    if not queued then
        info.error = 'could not schedule the click'
    end

    return mwx_debug.to_json(info)
end

-- PT-FIX-3: click a tab of a tabbed menu (MFTabManager). A tab header's text lives on its child
-- label, so the generic text click matched the label's ancestor container instead; find the
-- MFTabHeader itself and send it the button action.
-- PT-FIX-3: the camo screen switches tabs with the bumpers (MFTabManager.button_rb). The tab bar
-- is the manager under CacDetails_container; send it one right-bumper event.
function mwx_debug.next_tab()
    local root = get_root()
    if root == nil then
        return mwx_debug.to_json({ ok = false, error = 'no root' })
    end
    local container = safe(function() return root:getFirstDescendentById('CacDetails_container') end, nil)
    if container == nil then
        return mwx_debug.to_json({ ok = false, error = 'no CacDetails' })
    end
    local tmEl = nil
    local function find(node, depth)
        if tmEl ~= nil or node == nil or depth > 8 then
            return
        end
        if tostring(node.id or '') == 'MFTabManager' then
            tmEl = node
            return
        end
        local n = safe(function() return node:getNumChildren() end, 0)
        local child = safe(function() return node:getFirstChild() end, nil)
        local i = 0
        while child ~= nil and i < n do
            find(child, depth + 1)
            child = safe(function() return child:getNextSibling() end, nil)
            i = i + 1
        end
    end
    find(container, 0)
    if tmEl == nil then
        return mwx_debug.to_json({ ok = false, error = 'no tab manager' })
    end
    local ok = queue_action(root, function()
        tmEl:processEvent({ name = 'button_rb', controller = 0, controllerIndex = 0 })
    end)
    return mwx_debug.to_json({ ok = ok })
end

function mwx_debug.tabs()
    local root = get_root()
    if root == nil then
        return mwx_debug.to_json({})
    end
    local menu = menu_name()
    local out = {}
    local ordinal = 0
    walk(root, function(element)
        ordinal = ordinal + 1
        local id = safe(function() return element.id end, '')
        if string.lower(tostring(id or '')) == 'mftabheader' then
            local t = safe(function() return element:getText() end, nil)
            if t == nil then
                local child = safe(function() return element:getFirstChild() end, nil)
                if child ~= nil then
                    t = safe(function() return child:getText() end, nil)
                end
            end
            out[#out + 1] = { text = tostring(t or ''), id = menu .. '#' .. tostring(ordinal) }
        end
        return true
    end, 0, { count = 0 }, {})
    return mwx_debug.to_json(out)
end

function mwx_debug.click_tab(text)
    local root = get_root()
    if root == nil then
        return mwx_debug.to_json({ ok = false, error = 'no root' })
    end
    local wanted = string.lower(tostring(text))
    local target = nil
    walk(root, function(element)
        -- a tab header carries its caption on a child label; match the label, click the header
        local id = safe(function() return element.id end, '')
        if string.lower(tostring(id or '')) == 'luitext' then
            local t = safe(function() return element:getText() end, nil)
            if type(t) == 'string' and string.find(string.lower(t), wanted, 1, true) ~= nil then
                local parent = safe(function() return element:getParent() end, nil)
                local pid = parent ~= nil and safe(function() return parent.id end, '') or ''
                if string.lower(tostring(pid or '')) == 'mftabheader' then
                    target = parent
                    return false
                end
            end
        end
        return true
    end, 0, { count = 0 }, {})
    if target == nil then
        return mwx_debug.to_json({ ok = false, error = 'no tab ' .. tostring(text) })
    end
    local ok = queue_action(root, function()
        target:processEvent({ name = 'button_action', controller = 0, controllerIndex = 0 })
    end)
    return mwx_debug.to_json({ ok = ok, tab = tostring(text) })
end


-- PT-FIX-3 item 5: drive the CAC camo screen from the debug RPC (bin/camo-tabs.ps1 uses it, and
-- docs/tooling/mcp.md lists it): list/select a tab, list the items of the current tab, pick one.
-- The tab bar is a row of MFTabHeader elements; the manager is the parent of that row and keeps
-- tabsList[i].tabHeader/.tabCreatorFn plus tabSelected, and refreshTab(controllerIndex) rebuilds
-- the list for the selected tab (that is also what the game calls when the menu opens).
-- The grid is the LUIGrid under cacbuttongrid_cacdetails; its buttons are
-- cacdetails_luigrid_vlist_button_<n> (0-based), the label is the first text below the button.

local function cac_tab_manager()
    local root = get_root()
    if root == nil then
        return nil
    end
    local container = safe(function() return root:getFirstDescendentById('CacDetails_container') end, nil)
    if container == nil then
        return nil
    end

    local header = nil
    local function find(node, depth)
        if header ~= nil or node == nil or depth > 8 then
            return
        end
        if string.lower(tostring(safe(function() return node.id end, '') or '')) == 'mftabheader' then
            header = node
            return
        end
        local count = safe(function() return node:getNumChildren() end, 0)
        local child = safe(function() return node:getFirstChild() end, nil)
        local index = 0
        while child ~= nil and index < count do
            find(child, depth + 1)
            child = safe(function() return child:getNextSibling() end, nil)
            index = index + 1
        end
    end
    find(container, 0)

    if header == nil then
        return nil
    end
    local row = safe(function() return header:getParent() end, nil)
    if row == nil then
        return nil
    end
    return safe(function() return row:getParent() end, nil)
end

local function first_text(element)
    local text = safe(function() return element:getText() end, nil)
    if type(text) == 'string' and text ~= '' then
        return (string.gsub(text, '[%z\1-\31]', ''))
    end
    local count = safe(function() return element:getNumChildren() end, 0)
    local child = safe(function() return element:getFirstChild() end, nil)
    local index = 0
    while child ~= nil and index < count do
        text = first_text(child)
        if text ~= '' then
            return text
        end
        child = safe(function() return child:getNextSibling() end, nil)
        index = index + 1
    end
    return ''
end

local function cac_grid_buttons()
    local root = get_root()
    if root == nil then
        return {}
    end
    -- the grid is created at runtime, so getFirstDescendentById does not index it: walk the menu
    local container = safe(function() return root:getFirstDescendentById('CacDetails_container') end, nil)
    if container == nil then
        return {}
    end

    local buttons = {}
    local function visit(node, depth)
        if node == nil or depth > 9 then
            return
        end
        local id = string.lower(tostring(safe(function() return node.id end, '') or ''))
        if string.find(id, 'cacdetails_luigrid_vlist_button_', 1, true) ~= nil then
            buttons[#buttons + 1] = node
        end
        local count = safe(function() return node:getNumChildren() end, 0)
        local child = safe(function() return node:getFirstChild() end, nil)
        local index = 0
        while child ~= nil and index < count do
            visit(child, depth + 1)
            child = safe(function() return child:getNextSibling() end, nil)
            index = index + 1
        end
    end
    visit(container, 0)
    return buttons
end

function mwx_debug.camo_tabs()
    local manager = cac_tab_manager()
    if manager == nil then
        return mwx_debug.to_json({ ok = false, error = 'no CAC camo tab bar (open the camo screen)' })
    end

    local tabs = {}
    local list = safe(function() return manager.tabsList end, nil) or {}
    for index, entry in ipairs(list) do
        tabs[index] = {
            index = index,
            name = first_text(safe(function() return entry.tabHeader end, nil) or {})
        }
    end

    return mwx_debug.to_json({
        ok = true,
        selected = safe(function() return manager.tabSelected end, 0),
        tabs = tabs
    })
end

function mwx_debug.camo_tab(index_or_name)
    local manager = cac_tab_manager()
    if manager == nil then
        return mwx_debug.to_json({ ok = false, error = 'no CAC camo tab bar (open the camo screen)' })
    end

    local list = safe(function() return manager.tabsList end, nil) or {}
    local selected = nil
    if type(index_or_name) == 'number' then
        if index_or_name >= 1 and index_or_name <= #list then
            selected = index_or_name
        end
    elseif index_or_name ~= nil then
        local wanted = string.upper(tostring(index_or_name))
        for index, entry in ipairs(list) do
            if string.find(string.upper(first_text(entry.tabHeader or {})), wanted, 1, true) ~= nil then
                selected = index
                break
            end
        end
    end

    if selected == nil then
        return mwx_debug.to_json({ ok = false, error = 'no such tab', count = #list })
    end

    local controller = safe(function() return Cac.GetSelectedControllerIndex() end, 0)
    local ok = safe(function()
        manager.tabSelected = selected
        manager:refreshTab(controller)
        return true
    end, false)

    return mwx_debug.to_json({
        ok = ok,
        selected = selected,
        note = 'the list rebuilds on the next frame'
    })
end

function mwx_debug.camo_items()
    local items = {}
    for index, button in ipairs(cac_grid_buttons()) do
        items[index] = {
            index = index,
            id = tostring(safe(function() return button.id end, '')),
            text = first_text(button)
        }
    end
    return mwx_debug.to_json({ ok = true, items = items })
end

function mwx_debug.camo_pick(index_or_text)
    local buttons = cac_grid_buttons()
    local target = nil
    if type(index_or_text) == 'number' then
        target = buttons[index_or_text]
    elseif index_or_text ~= nil then
        local wanted = string.upper(tostring(index_or_text))
        for _, button in ipairs(buttons) do
            if string.find(string.upper(first_text(button)), wanted, 1, true) ~= nil then
                target = button
                break
            end
        end
    end

    if target == nil then
        return mwx_debug.to_json({ ok = false, error = 'no such camo item', count = #buttons })
    end

    local root = get_root()
    local label = first_text(target)
    local queued = queue_action(root, function()
        target:processEvent({ name = 'button_action', controller = 0, controllerIndex = 0 })
    end)

    return mwx_debug.to_json({ ok = queued, item = label })
end

function mwx_debug.actions()
    return mwx_debug.to_json(pending_actions)
end

function mwx_debug.back()
    local name = safe(function() return LUI.FlowManager.GetTopOpenAndVisibleMenuName() end, nil)
    if name == nil or name == '' then
        return mwx_debug.to_json({ ok = false, error = 'no open menu' })
    end

    local root = get_root()
    if root == nil then
        return mwx_debug.to_json({ ok = false, error = 'no LUI root' })
    end

    local queued = queue_action(root, function()
        LUI.FlowManager.RequestLeaveMenuByName(name)
    end)

    return mwx_debug.to_json({ ok = queued, queued = queued, left = tostring(name) })
end

function mwx_debug.open(name)
    if name == nil or name == '' then
        return mwx_debug.to_json({ ok = false, error = 'name is required' })
    end

    local root = get_root()
    if root == nil then
        return mwx_debug.to_json({ ok = false, error = 'no LUI root' })
    end

    local queued = queue_action(root, function()
        LUI.FlowManager.RequestAddMenu(nil, tostring(name))
    end)

    return mwx_debug.to_json({ ok = queued, queued = queued, opened = tostring(name) })
end

-- SIDE-FIX-3 (22 Dec): MAP SELECT for the test interface. The private-match map screen is the
-- registered type "mapsetup_menu_main" (ui/lui/mp_menus/mpmapsetupmenu.lua); "map_setup" and the
-- other names ui_open was tried with are not types. Open it the way the lobby's Setup Map button
-- does (mpgamesetupmenu.lua PrivatePartyHostSetupMapAction), so it gets its scoped data.
function mwx_debug.mapselect()
    local root = get_root()
    if root == nil then
        return mwx_debug.to_json({ ok = false, error = 'no LUI root' })
    end

    -- DONE-Q26-3 item 1 (22 Dec): RequestAddMenu(nil, 'mapsetup_menu_main', ...) crashes the client
    -- at 0x14028ED7B - the map screen builds its scoped data from its owner. HMW's own Setup Map
    -- button (PrivatePartyHostSetupMapAction in mpgamesetupmenu.lua) passes the calling menu
    -- (`RequestAddMenu(menu, "mapsetup_menu_main", true, controller, false, {rotationAllowed=true})`),
    -- so look the open menu up and refuse instead of passing nil.
    local owner = safe(function() return LUI.FlowManager.GetTopOpenAndVisibleMenu() end, nil)
    if owner == nil then
        owner = safe(function() return LUI.FlowManager.GetTopOpenAndVisibleMenuElement() end, nil)
    end
    if owner == nil then
        return mwx_debug.to_json({
            ok = false,
            error = 'no open menu to own mapsetup_menu_main (open PLAY ONLINE / a menu first); ' ..
                'RequestAddMenu(nil, ...) crashes the client (0x14028ED7B)',
            menu = menu_name()
        })
    end

    local queued = queue_action(root, function()
        LUI.FlowManager.RequestAddMenu(owner, 'mapsetup_menu_main', true, 0, false, { rotationAllowed = true })
    end)

    return mwx_debug.to_json({ ok = queued, queued = queued, opened = 'mapsetup_menu_main' })
end

function mwx_debug.menu_open(name)
    local root = get_root()
    if root == nil or name == nil then
        return false
    end

    return safe(function()
        return LUI.FlowManager.IsMenuOpenAndVisible(root, tostring(name)) and true or false
    end, false)
end

-- current top menu ('' when none), for the wait handling in the debug server
function mwx_debug.menu()
    return mwx_debug.to_json({ menu = menu_name(), open_menus = open_menu_names() })
end

-- does an element with this id (real or synthetic) exist?
function mwx_debug.has_element(element_id)
    local element, count = find_element(element_id, nil, 1)
    if element == nil then
        return mwx_debug.to_json({ found = false, count = count or 0 })
    end
    return mwx_debug.to_json({ found = true, count = count })
end

