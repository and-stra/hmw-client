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
--   * a left click on a tab name selects that tab.
--   * a "Q / E" hint under the tab bar while the player is on keyboard/mouse.
-- The gamepad path is untouched: the shoulder buttons still reach the manager's own handler, and
-- splitscreen player 2 (gamepad) keeps using them.
--
-- Loaded like every mwx ui_script (data\mwx\ui_scripts\<name>\__init__.lua) after HMW's own.
if not Engine.InFrontend() or not Engine.IsMultiplayer() then return end
if not LUI or not LUI.MenuBuilder or not LUI.ButtonMap then return end

LUI.MWXMenuKeys = LUI.MWXMenuKeys or {}
local MWX = LUI.MWXMenuKeys

MWX.managers = MWX.managers or {}
MWX.blocked = MWX.blocked or false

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

-- Switch with the manager's own documented interface: tabSelected + the addTab callback (the menu's
-- ChangeTab). refreshTab redraws the tab bar afterwards.
function MWX.Select(manager, index, controller)
	local callbacks = manager.mwx_callbacks
	local count = manager.mwx_tab_count or 0
	if not callbacks or count < 1 then return false end
	index = wrap_index(index, count)
	if manager.tabSelected == index then return true end
	manager.tabSelected = index
	local callback = callbacks[index]
	if callback then
		local ok, err = pcall(callback)
		if not ok then return false end
	end
	if manager.refreshTab then
		pcall(function() manager:refreshTab(controller or manager.mwx_controller or 0) end)
	end
	return true
end

-- One step left/right. The manager's own shoulder handler runs first (it also moves its highlight
-- and calls the tab callbacks); only when it did not react do we drive the interface above.
function MWX.Step(manager, delta, controller)
	if not manager then return false end
	local before = manager.tabSelected
	manager:processEvent({
		name = delta > 0 and "button_shoulderr" or "button_shoulderl",
		controller = controller or 0
	})
	if manager.tabSelected ~= before then
		return true
	end
	return MWX.Select(manager, (before or 1) + delta, controller)
end

-- Called from the client while a menu has the keyboard (Q = "prev", E = "next").
function MWX.OnKey(direction)
	if MWX.blocked then return end
	local manager = active_manager()
	if not manager then return end
	if text_field_focused(manager) then return end
	MWX.Step(manager, direction == "next" and 1 or -1, manager.mwx_controller)
end

local function bind_clicks(manager)
	local list = manager.tabsList
	if type(list) ~= "table" then return end
	for index, entry in ipairs(list) do
		local header = entry
		if type(entry) == "table" and entry.tabHeader then
			header = entry.tabHeader
		end
		if header and not entry.mwx_click_bound then
			entry.mwx_click_bound = true
			pcall(function() header:setHandleMouse(true) end)
			-- addEventHandler chains with what the tab already does, so a header that is a real
			-- button keeps its own click; the guard below stops a double switch
			pcall(function()
				header:addEventHandler("leftmouseup", function(element, event)
					if manager.tabSelected ~= index then
						MWX.Select(manager, index, event and event.controller)
					end
					return true
				end)
			end)
		end
	end
end

local function add_hint(manager)
	if manager.mwx_hint or Engine.IsConsoleGame() or Engine.IsGamepadEnabled() then return end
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
	manager.mwx_callbacks = {}
	manager.mwx_tab_count = 0
	manager.mwx_controller = (props and props.controller) or 0

	local add_tab = manager.addTab
	if add_tab then
		manager.addTab = function(self, controller, label, callback)
			local count = (self.mwx_tab_count or 0) + 1
			self.mwx_tab_count = count
			self.mwx_callbacks[count] = callback
			self.mwx_controller = controller or self.mwx_controller
			local result = add_tab(self, controller, label, callback)
			pcall(bind_clicks, self)
			return result
		end
	end

	local refresh = manager.refreshTab
	if refresh then
		manager.refreshTab = function(self, controller)
			local result = refresh(self, controller)
			pcall(bind_clicks, self)
			return result
		end
	end

	table.insert(MWX.managers, manager)
	add_hint(manager)
end

-- Every tab bar is built through this one call, so wrapping it covers HMW's menus and ours.
local build_registered_type = LUI.MenuBuilder.BuildRegisteredType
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
