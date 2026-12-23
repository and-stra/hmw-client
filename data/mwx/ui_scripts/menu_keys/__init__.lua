-- MWX: keyboard and mouse for the tab bars (SIDE-MENU-KEYS, 22 Dec 2026).
--
-- HMW's tab bar (the LUI.MenuBuilder type "MFTabManager", used by MAP SELECT, the CAC weapon tabs
-- and every mwx menu with tabs) is driven only by the gamepad shoulder buttons: the engine turns
-- keys into UI button events through a fixed table (LUI\luibindbutton.dec.lua GetButtonEventName,
-- LUI\cod.dec.lua ButtonMap) and no letter key is in it, so a keyboard player cannot switch tabs at
-- all. This helper gives every tab manager, once:
--   * Q / E = previous / next tab. The engine cannot see a letter key in LUI, so the client
--     (src\client\component\menu_keys.cpp) polls Q/E while a menu has the keyboard and calls
--     LUI.MWXMenuKeys.OnKey("prev"/"next"). Q/E stay the player's lean keys in game: nothing is
--     rebound and nothing is consumed.
--   * a left click on a tab name selects that tab (MFTabManager does it itself).
--   * a "Q / E" hint under the tab bar while the player is on keyboard/mouse.
-- The gamepad path is untouched: the shoulder buttons still reach the manager's own handler, and
-- splitscreen player 2 (gamepad) keeps using them.
--
-- SIDE-FIX-3 (22 Dec): the first version set tabSelected and called the tab's creator function
-- itself. The tab bar moved but the content did not: MFTabManager only rebuilds the pane in its own
-- LoadTab (ui\lui\mftabmanager.lua), which the shoulder handler reaches through ChangeTab. So send
-- the manager the event its own bumper prompts send ("aar_button_prompt_shoulderr/l", registered by
-- MBh.NewButtonPrompt in MFTabManager.new) and, when the prompt widgets are not built (keyboard
-- only UI), call the handler that prompt is wired to (CoD.MFTabManager.buttonRightShoulder/Left).
--
-- SIDE-FIX-4 (22 Dec): in game LUI.MWXMenuKeys was nil, so every Q/E went nowhere. The helper
-- returned at load time unless Engine.InFrontend(), Engine.IsMultiplayer() and LUI.ButtonMap were
-- already true, and ui_scripts load while LUI boots. The guard is gone: the table always exists,
-- the BuildRegisteredType wrap is installed as soon as LUI.MenuBuilder is a table (MWX.Install),
-- retried on the first menu open and on every key, and a tab bar built before the wrap is picked
-- up by a walk of the open menu tree (MWX.Scan). MWX.SelfTest() prints the state for the console.
--
-- Loaded like every mwx ui_script (data\mwx\ui_scripts\<name>\__init__.lua) after HMW's own.
if not LUI then return end

LUI.MWXMenuKeys = LUI.MWXMenuKeys or {}
local MWX = LUI.MWXMenuKeys

MWX.managers = MWX.managers or {}
MWX.blocked = MWX.blocked or false
MWX.installed = MWX.installed or false

-- Menus with a text field call this while the field has focus (Q/E must not change tabs then).
function MWX.Block(value)
	MWX.blocked = value and true or false
end

local function is_closed(element)
	if not element then return true end
	local ok, closed = pcall(function() return element:isClosed() end)
	if ok then return closed and true or false end
	return false
end

local function root_of(element)
	local ok, root = pcall(function() return element:getRootParent() end)
	if ok and root then return root end
	return element
end

-- The newest manager whose menu is still open is the one the player is looking at.
local function active_manager()
	for index = #MWX.managers, 1, -1 do
		local manager = MWX.managers[index]
		if is_closed(manager) or is_closed(root_of(manager)) then
			table.remove(MWX.managers, index)
		else
			return manager
		end
	end
	return nil
end

-- The player is typing in a text field (the CAC name, the server browser, a chat line): the
-- engine's key catcher cannot tell us, the focused element can.
local function text_field_focused(manager)
	local root = root_of(manager)
	local ok, focused = pcall(function() return root:getFirstInFocus() end)
	if not ok or not focused then return false end
	local id = ""
	pcall(function() id = focused.id or "" end)
	if type(id) ~= "string" then id = "" end
	id = string.lower(id)
	return string.find(id, "text", 1, true) ~= nil or string.find(id, "edit", 1, true) ~= nil
		or string.find(id, "chat", 1, true) ~= nil
end

local function wrap_index(index, count)
	if count < 1 then return 1 end
	while index < 1 do index = index + count end
	while index > count do index = index - count end
	return index
end

local function tab_count(manager)
	local tabs = manager.tabsList
	if type(tabs) ~= "table" then return 0 end
	return #tabs
end

local function manager_load_tab(manager, controller, index)
	local load = CoD.MFTabManager and CoD.MFTabManager.LoadTab
	if type(load) ~= "function" then return false end
	local ok = pcall(load, manager, controller or 0, index)
	return ok and manager.tabSelected == index
end

-- Select one tab the way a click on its header does: MFTabManager.TabClicked sets tabSelected and
-- calls LoadTab, which closes the old pane, builds the new one and redraws the headers.
function MWX.Select(manager, index, controller)
	local count = tab_count(manager)
	if count < 1 then return false end
	index = wrap_index(index, count)
	if manager.tabSelected == index then return true end
	local controller_index = controller or manager.mwx_controller or 0
	pcall(function()
		manager:processEvent({ name = "tab_clicked", controller = controller_index, tabIndex = index })
	end)
	if manager.tabSelected == index then return true end
	-- the tab_clicked handler is only registered on PC builds of the manager
	return manager_load_tab(manager, controller_index, index)
end

-- One step left/right, through the manager's own bumper path.
function MWX.Step(manager, delta, controller)
	if not manager then return false end
	local before = manager.tabSelected
	local controller_index = controller or manager.mwx_controller or 0

	-- what the on-screen bumper prompts send (MBh.NewButtonPrompt in MFTabManager.new)
	pcall(function()
		manager:processEvent({
			name = delta > 0 and "aar_button_prompt_shoulderr" or "aar_button_prompt_shoulderl",
			controller = controller_index
		})
	end)
	if manager.tabSelected ~= before then return true end

	-- keyboard/mouse UI: the prompts are not built, so call the handler they are wired to
	local handler = CoD.MFTabManager
		and (delta > 0 and CoD.MFTabManager.buttonRightShoulder or CoD.MFTabManager.buttonLeftShoulder)
	if type(handler) == "function" then
		pcall(handler, manager, { controller = controller_index })
		if manager.tabSelected ~= before then return true end
	end

	-- last resort: the same wrap ChangeTab does, then the manager's own content rebuild
	local count = tab_count(manager)
	if count > 0 then
		local index = wrap_index((before or 1) + delta, count)
		if index ~= before and manager_load_tab(manager, controller_index, index) then
			return true
		end
	end

	return false
end

-- Called from the client while a menu has the keyboard (Q = "prev", E = "next").
function MWX.OnKey(direction)
	if MWX.blocked then return end
	MWX.Install()
	local manager = active_manager()
	if not manager then
		-- the menu was opened before the wrap was installed: attach its tab bar now
		MWX.Scan()
		manager = active_manager()
	end
	if not manager then return end
	if text_field_focused(manager) then return end
	MWX.Step(manager, direction == "next" and 1 or -1, manager.mwx_controller)
end

local function add_hint(manager)
	if manager.mwx_hint then return end
	-- SIDE-FIX-4: Attach can now run from the key path as well, so the engine queries are guarded
	local ok_engine, gamepad = pcall(function()
		return Engine.IsConsoleGame() or Engine.IsGamepadEnabled()
	end)
	if not ok_engine or gamepad then return end
	local ok, hint = pcall(function()
		local state = CoD.CreateState(-110, -12, nil, nil, CoD.AnchorTypes.BottomRight)
		state.width = 110
		state.height = 12
		state.alignment = LUI.Alignment.Right
		state.font = CoD.TextSettings.BodyFontSmall.Font
		state.color = Colors.white
		state.alpha = 0.6
		local text = LUI.UIText.new(state)
		text.id = "mwx_menu_keys_hint"
		text:setText("Q / E")
		return text
	end)
	if ok and hint then
		manager.mwx_hint = hint
		manager:addElement(hint)
	end
end

function MWX.Attach(manager, props)
	if manager.mwx_attached then return end
	manager.mwx_attached = true
	manager.mwx_controller = (props and props.controller) or 0
	table.insert(MWX.managers, manager)
	add_hint(manager)
end

-- Every tab bar is built through this one call, so wrapping it covers HMW's menus and ours.
-- SIDE-FIX-4: installed by MWX.Install() and not at load time, so a load that runs before
-- LUI.MenuBuilder is registered still leaves a working helper behind.
function MWX.Install()
	if MWX.installed then return true end
	if type(LUI.MenuBuilder) ~= "table" then return false end
	local build_registered_type = LUI.MenuBuilder.BuildRegisteredType
	if type(build_registered_type) ~= "function" then return false end
	LUI.MenuBuilder.BuildRegisteredType = function(name, props)
		local element = build_registered_type(name, props)
		if name == "MFTabManager" and element then
			local ok = pcall(MWX.Attach, element, props)
			if not ok then
				element.mwx_attached = nil
			end
		end
		return element
	end
	MWX.installed = true
	return true
end

-- A tab bar that was built before the wrap is attached here, from the open menu tree (the element
-- that carries a tabsList, which only MFTabManager does).
function MWX.Scan()
	MWX.Install()
	local ok, root = pcall(function() return Engine.GetLuiRoot() end)
	if not ok or not root then return 0 end
	local found = 0
	local budget = 4000
	local function walk(element)
		while element and budget > 0 do
			budget = budget - 1
			if type(element.tabsList) == "table" and #element.tabsList > 0 then
				if not element.mwx_attached and pcall(MWX.Attach, element) then
					found = found + 1
				end
			end
			local child_ok, child = pcall(function() return element:getFirstChild() end)
			if child_ok and child then
				walk(child)
			end
			local next_ok, next_sibling = pcall(function() return element:getNextSibling() end)
			element = next_ok and next_sibling or nil
		end
	end
	walk(root)
	return found
end

-- Console check for the READY file: lua_eval "return LUI.MWXMenuKeys.SelfTest()"
function MWX.SelfTest()
	local frontend, multiplayer = "?", "?"
	pcall(function() frontend = tostring(Engine.InFrontend() and true or false) end)
	pcall(function() multiplayer = tostring(Engine.IsMultiplayer() and true or false) end)
	-- SIDE-FIX-5 (22 Dec): `buttonmap` read LUI.ButtonMap, which this build does not expose, so the
	-- line always said false although nothing uses it. Report what Install() actually needs: the
	-- MenuBuilder and its BuildRegisteredType (the function the MFTabManager wrap replaces).
	local build = false
	pcall(function() build = type(LUI.MenuBuilder.BuildRegisteredType) == "function" end)
	return "MWXMenuKeys installed=" .. tostring(MWX.installed)
		.. " frontend=" .. frontend
		.. " multiplayer=" .. multiplayer
		.. " builder=" .. tostring(LUI.MenuBuilder ~= nil)
		.. " build=" .. tostring(build)
		.. " managers=" .. tostring(#MWX.managers)
end

MWX.Install()
if not MWX.installed and type(LUI.onmenuopen) == "function" then
	-- LUI.MenuBuilder comes from HMW's own boot scripts: install with the first menu that opens
	pcall(function()
		LUI.onmenuopen("mp_main_menu", function() MWX.Install() end)
	end)
end
