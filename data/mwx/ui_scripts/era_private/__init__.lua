-- MWX era mwr: PRIVATE MATCH must reach a lobby (NIGHT goal: a lobby in every era).
--
-- MAIN, 24 Dec 22:22: in era mwr the stock PRIVATE MATCH button (id `menu_xboxlive_private_match`,
-- mplobbyonline.lua OnPrivateMatch) closes the lobby and lands back on the main menu - no private
-- lobby, so no map select and no TDM from the lobby. Our own scripts on that path are all pcall'd, so
-- the fault is in the stock sequence (or in a native step it needs).
--
-- This script does not replace the stock handler: it waits 400 ms after the press and, only when
-- NOTHING opened, does the same engine steps and opens the private lobby itself (falling back to the
-- gamesetup menu if that menu type is missing). Era mwr only; hmw / mw2 are untouched.
if not Engine.InFrontend() or not Engine.IsMultiplayer() then
	return
end
if LUI == nil or LUI.onmenuopen == nil then
	return
end

LUI.MWXEraPrivate = LUI.MWXEraPrivate or {}
local MWX = LUI.MWXEraPrivate

local BUTTON_ID = "menu_xboxlive_private_match"
local LOBBY = "menu_xboxlive_privatelobby"
local SETUP = "gamesetup_menu_main"

local function era()
	if type(MWXEra) == "table" and type(MWXEra.Name) == "function" then
		local ok, name = pcall(MWXEra.Name)
		if ok and type(name) == "string" and name ~= "" then return name end
	end
	return "hmw"
end

local function is_open(name)
	local fm = LUI.FlowManager
	if fm == nil or type(fm.IsMenuOpenAndVisible) ~= "function" then return false end
	local ok, open = pcall(fm.IsMenuOpenAndVisible, Engine.GetLuiRoot(), name)
	return ok and open ~= nil and open ~= false
end

local function menu_exists(name)
	local types = LUI.MenuBuilder and LUI.MenuBuilder.m_types_build
	if type(types) ~= "table" then return false end
	return type(types[name]) == "function"
end

-- the same steps the stock handler does, then the menu we know is registered
function MWX.OpenLobby(controller)
	controller = controller or 0
	pcall(function() Engine.Exec(MPConfig and MPConfig.default_xboxlive or "exec default_xboxlive.cfg", controller) end)
	pcall(function() Engine.SetDvarBool("xblive_privatematch", true) end)
	pcall(function() Engine.ExecNow("xstartprivatematch") end)

	-- the lobby type exists but its STOCK builder throws in era mwr (MAIN's log, lui_common:103), so
	-- "it exists" is not "it opens": try it, look 250 ms later, and open the setup menu if it did not
	if menu_exists(LOBBY) then
		pcall(function() LUI.FlowManager.RequestAddMenu(nil, LOBBY, true, controller, false) end)

		local root = Engine.GetLuiRoot()
		if root ~= nil then
			local timer = LUI.UITimer.new(250, "mwx_era_private_lobby_check", nil, true)
			timer.id = "mwx_era_private_lobby_timer"
			root:addElement(timer)
			root:registerEventHandler("mwx_era_private_lobby_check", function()
				pcall(function() timer:close() end)
				if not is_open(LOBBY) and menu_exists(SETUP) then
					local ok = pcall(function()
						LUI.FlowManager.RequestAddMenu(nil, SETUP, false, controller, false)
					end)
					print(("[mwx era] private match: lobby did not open, setup menu = %s"):format(tostring(ok)))
				else
					print("[mwx era] private match: lobby open")
				end
				return true
			end)
		end

		return true
	end

	local opened = false
	if menu_exists(SETUP) then
		opened = pcall(function() LUI.FlowManager.RequestAddMenu(nil, SETUP, false, controller, false) end)
	end

	print(("[mwx era] private match: opened %s = %s"):format(SETUP, tostring(opened)))
	return opened
end

local function watch(menu)
	if menu == nil or era() ~= "mwr" then return end

	local button = nil
	pcall(function() button = menu:getFirstDescendById(BUTTON_ID) end)
	if button == nil then return end

	pcall(function()
		button:registerEventHandler("button_action", function(element, event)
			local controller = event and event.controller or 0
			-- did the stock handler get anywhere? give it 400 ms
			local timer = LUI.UITimer.new(400, "mwx_era_private_check", nil, true)
			timer.id = "mwx_era_private_timer"
			menu:addElement(timer)
			menu:registerEventHandler("mwx_era_private_check", function()
				pcall(function() timer:close() end)
				if not is_open(LOBBY) and not is_open(SETUP) then
					MWX.OpenLobby(controller)
				end
				return true
			end)
			return false
		end)
	end)
end

LUI.onmenuopen("menu_xboxlive", watch)

function MWX.SelfTest()
	return "MWXEraPrivate era=" .. tostring(era())
		.. " lobby=" .. tostring(menu_exists(LOBBY))
		.. " setup=" .. tostring(menu_exists(SETUP))
end
