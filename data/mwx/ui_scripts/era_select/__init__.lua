-- MWX era selector in the main menu (SIDE, era-mw2, 24 Dec 2026).
--
-- SIDE.md item 3: the logo and the name of the era in the main menu, LB/RB and Q/E, the colours
-- change at once, the switch happens at once without a restart (era::set through the Lua API,
-- MAIN builds it), a short fade while the menu reloads, the last era remembered. Splitscreen: only
-- player 1 can change it, in the main menu, never in a lobby.
--
-- How it fits the rest of the era work (ERA-CONTRACT.md):
--   * the era itself is set through MAIN's API. Three ways are tried in order, so this file works
--     before and after MAIN's frame is merged: MWXEra.Set(name) (the generated Lua API), the engine
--     binding Engine.MWXEraSet(name), and last the dvar `mwx_era` MAIN watches (E1). The path that
--     worked is in MWX.SelfTest().
--   * the logo, the name and the colours are read from MWXEra.Data(era) when it exists; the table at
--     the top of this file is the same data for the two eras the menu offers (MWR, MW2) and keeps
--     the menu working before that API lands. data\mwx\eras\mw2.json is the source of the MW2 row.
--   * nothing is unloaded: the switch is a lookup choice in the client, so the fade is only the
--     visual cover for the menu rebuild (ERA-SPLIT "The switch").
--
-- Loaded like every mwx ui_script (data\mwx\ui_scripts\<name>\__init__.lua) after HMW's own.
if not Engine.InFrontend() or not Engine.IsMultiplayer() then
	return
end
if LUI == nil or LUI.onmenuopen == nil then
	return
end

LUI.MWXEraSelect = LUI.MWXEraSelect or {}
local MWX = LUI.MWXEraSelect

MWX.order = { "mwr", "mw2" }
MWX.menu = nil
MWX.plate = nil
MWX.key_wrapped = false

-- Fallback rows: colours are [r, g, b] 0..1. MWR's accent is H1's own menu green
-- (ui\lui\cod.dec.lua: Colors.mw1_green), MW2's is our approximation of the 2009 look (MW2 is not
-- installed here). logo = a material name that a loaded zone has; "" = draw the name only.
MWX.fallback = {
	mwr = {
		name = "Modern Warfare Remastered",
		short = "MWR",
		logo = "h1_logo_mw_medium",
		colors = { accent = { 0.27, 0.65, 0.32 }, accent_dim = { 0.15, 0.36, 0.18 },
			background = { 0.07, 0.10, 0.11 } }
	},
	mw2 = {
		name = "Modern Warfare 2",
		short = "MW2",
		logo = "mwx_era_logo_mw2",
		colors = { accent = { 0.55, 0.66, 0.24 }, accent_dim = { 0.32, 0.39, 0.14 },
			background = { 0.05, 0.06, 0.05 } }
	}
}

local function color(rgb)
	if type(rgb) ~= "table" then return Colors.white end
	return { r = rgb[1] or 1, g = rgb[2] or 1, b = rgb[3] or 1 }
end

-- MAIN's generated API first, the local table second.
function MWX.Data(era)
	if type(MWXEra) == "table" and type(MWXEra.Data) == "function" then
		local ok, data = pcall(MWXEra.Data, era)
		if ok and type(data) == "table" then return data end
	end
	return MWX.fallback[era]
end

function MWX.Current()
	if type(MWXEra) == "table" and type(MWXEra.Name) == "function" then
		local ok, name = pcall(MWXEra.Name)
		if ok and type(name) == "string" and name ~= "" then return name end
	end
	local ok, name = pcall(function() return Engine.GetDvarString("mwx_era") end)
	if ok and type(name) == "string" and name ~= "" then return name end
	return "hmw"
end

-- era::set: MAIN's API, else the dvar it watches (E1 registers `mwx_era`, hmw | mwr | mw2).
function MWX.Set(era)
	if type(MWXEra) == "table" and type(MWXEra.Set) == "function" then
		local ok = pcall(MWXEra.Set, era)
		if ok then
			MWX.last_set_path = "MWXEra.Set"
			return true
		end
	end
	if type(Engine.MWXEraSet) == "function" then
		local ok = pcall(Engine.MWXEraSet, era)
		if ok then
			MWX.last_set_path = "Engine.MWXEraSet"
			return true
		end
	end
	-- the dvar MAIN watches (E1); the console command is the path this build definitely has,
	-- Engine.SetDvarString is tried as well and may not exist in the Lua binding
	local ok_exec = pcall(function() Engine.Exec("mwx_era " .. era) end)
	local ok_set = pcall(function() Engine.SetDvarString("mwx_era", era) end)
	if ok_exec or ok_set then
		MWX.last_set_path = "dvar mwx_era"
	end
	return ok_exec or ok_set
end

-- The era's colours, applied to the shared colour table so every element the next menu build
-- creates uses them (H1's menu accent is Colors.mw1_green, ui\lui\menutemplate.dec.lua:77,350-368).
local function apply_colors(data)
	local accent = color(data.colors and data.colors.accent)
	local dim = color(data.colors and data.colors.accent_dim)
	pcall(function() Colors.mw1_green = accent end)
	pcall(function() Colors.s1.text_focused = accent end)
	pcall(function()
		if Colors.Swatches == nil then return end
		if Colors.Swatches.HUD ~= nil then
			Colors.Swatches.HUD.HighlightAlt = accent
			Colors.Swatches.HUD.AccentLine = dim
		end
	end)
	return accent, dim
end

local function register(material)
	if type(material) ~= "string" or material == "" then return nil end
	local ok, mat = pcall(RegisterMaterial, material)
	if ok and mat ~= nil then return mat end
	return nil
end

-- The plate: era background behind a logo and the era name, bottom-left (nothing of H1's own main
-- menu draws there: its logo is the h1_logo_mw_medium element at the top).
local function build_plate(menu)
	if MWX.plate ~= nil then return MWX.plate end
	local plate = {}
	local ok = pcall(function()
		local back = CoD.CreateState(24, -24, nil, nil, CoD.AnchorTypes.BottomLeft)
		back.width = 520
		back.height = 96
		back.material = register("white") or nil
		back.color = Colors.black
		back.alpha = 0.55
		plate.back = LUI.UIImage.new(back)
		plate.back.id = "mwx_era_plate_back"
		menu:addElement(plate.back)

		local line = CoD.CreateState(28, -104, nil, nil, CoD.AnchorTypes.BottomLeft)
		line.width = 512
		line.height = 2
		line.material = register("white") or nil
		line.color = Colors.white
		line.alpha = 0.9
		plate.line = LUI.UIImage.new(line)
		plate.line.id = "mwx_era_plate_line"
		menu:addElement(plate.line)

		local nameState = CoD.CreateState(28, -76, nil, nil, CoD.AnchorTypes.BottomLeft)
		nameState.width = 420
		nameState.height = 28
		nameState.font = CoD.TextSettings.BodyFont.Font
		nameState.alignment = LUI.Alignment.Left
		nameState.color = Colors.white
		plate.name = LUI.UIText.new(nameState)
		plate.name.id = "mwx_era_plate_name"
		menu:addElement(plate.name)

		local logoState = CoD.CreateState(28, -68, nil, nil, CoD.AnchorTypes.BottomLeft)
		logoState.width = 320
		logoState.height = 72
		logoState.material = nil
		logoState.color = Colors.white
		logoState.alpha = 0
		plate.logo = LUI.UIImage.new(logoState)
		plate.logo.id = "mwx_era_plate_logo"
		menu:addElement(plate.logo)

		local hintState = CoD.CreateState(28, -18, nil, nil, CoD.AnchorTypes.BottomLeft)
		hintState.width = 420
		hintState.height = 14
		hintState.font = CoD.TextSettings.BodyFontSmall.Font
		hintState.alignment = LUI.Alignment.Left
		hintState.color = Colors.white
		hintState.alpha = 0.55
		plate.hint = LUI.UIText.new(hintState)
		plate.hint.id = "mwx_era_plate_hint"
		plate.hint:setText("LB / RB  or  Q / E   era")
		menu:addElement(plate.hint)
	end)
	if not ok then
		MWX.plate = nil
		return nil
	end
	MWX.plate = plate
	return plate
end

local function set_alpha(element, value)
	if element == nil then return end
	local ok = pcall(function() element:setAlpha(value) end)
	if not ok then pcall(function() element.alpha = value end) end
end

-- Draw the era in the plate, and the accent everywhere it can be applied at once.
function MWX.Show(era)
	local data = MWX.Data(era)
	local accent = data ~= nil and apply_colors(data) or nil
	local plate = MWX.plate
	if plate == nil then return end

	if data == nil then
		-- era hmw: today's behaviour, not one of the menu's eras. Say so instead of showing an
		-- empty plate; the first bumper press picks the first era.
		pcall(function() plate.name:setText("TODAY'S GAME - LB / RB TO PICK AN ERA") end)
		set_alpha(plate.logo, 0)
		set_alpha(plate.name, 1)
		pcall(function() plate.line:setColor(Colors.white) end)
		MWX.shown = nil
		return
	end

	pcall(function()
		if plate.name ~= nil then
			plate.name:setText(string.upper(data.name or data.short or era))
		end
	end)
	pcall(function()
		if plate.line ~= nil then plate.line:setColor(accent) end
	end)
	if plate.logo ~= nil then
		local mat = register(data.logo)
		pcall(function()
			if mat ~= nil then
				plate.logo:setImage(mat)
				set_alpha(plate.logo, 1)
				if plate.name ~= nil then set_alpha(plate.name, 0) end
			else
				-- no logo asset (yet): the name is the title
				set_alpha(plate.logo, 0)
				if plate.name ~= nil then set_alpha(plate.name, 1) end
			end
		end)
	end
	if plate.back ~= nil then
		local bg = color(data.colors and data.colors.background)
		pcall(function() plate.back:setColor(bg) end)
	end
	MWX.shown = era
end

-- The short fade over the menu while it rebuilds (ERA-SPLIT: target < 3 s; the fade itself is
-- 0.45 s and the rebuild happens under it).
local function fade(menu, done)
	local ok = pcall(function()
		local state = CoD.CreateState(0, 0, 0, 0, CoD.AnchorTypes.None)
		state.material = register("white") or nil
		state.color = Colors.black
		state.alpha = 0
		local cover = LUI.UIImage.new(state)
		cover.id = "mwx_era_fade"
		menu:addElement(cover)

		local step, elapsed = 0, 0
		local timer = LUI.UITimer.new(16, "mwx_era_fade_tick", nil, false)
		menu:addElement(timer)
		menu:registerEventHandler("mwx_era_fade_tick", function()
			elapsed = elapsed + 16
			if elapsed <= 200 then
				step = elapsed / 200 * 0.85
			elseif elapsed <= 450 then
				step = (1 - (elapsed - 200) / 250) * 0.85
			else
				step = 0
			end
			set_alpha(cover, step)
			if elapsed > 470 then
				pcall(function() timer:close() end)
				pcall(function() cover:close() end)
				if done ~= nil then done() end
				return true
			end
			return true
		end)
	end)
	if not ok and done ~= nil then done() end
end

-- Leave and rebuild the main menu: the LUI rebuild we know from vid_restart without the renderer
-- restart. The era lookup in the client answers by name already, so the rebuild only re-reads the
-- tables (classes, guns, colours). If the menu does not come back, ask for it again.
local function reload_menu()
	if MWX.menu_reloading then return end
	MWX.menu_reloading = true
	local fm = LUI.FlowManager
	if fm == nil then
		MWX.menu_reloading = false
		return
	end
	pcall(function() fm.RequestLeaveMenuByName("mp_main_menu", nil) end)
	pcall(function() fm.RequestAddMenu(nil, "mp_main_menu", false, 0, false, {}) end)

	-- verify: a main menu has to be open again, otherwise the player sits in front of nothing
	local tries = 0
	local check
	check = function()
		tries = tries + 1
		local open = false
		if fm ~= nil and type(fm.IsMenuOpenAndVisible) == "function" then
			local ok, result = pcall(fm.IsMenuOpenAndVisible, Engine.GetLuiRoot(), "mp_main_menu")
			open = ok and result ~= nil and result ~= false
		end
		if not open then
			if tries < 3 then
				pcall(function() fm.RequestAddMenu(nil, "mp_main_menu", false, 0, false, {}) end)
			else
				MWX.menu_reloading = false
			end
		else
			MWX.menu_reloading = false
		end
	end
	pcall(function()
		local timer = LUI.UITimer.new(500, "mwx_era_reload_check", nil, false)
		timer.id = "mwx_era_reload_timer"
		local root = Engine.GetLuiRoot()
		if root ~= nil then root:addElement(timer) end
		root:registerEventHandler("mwx_era_reload_check", function()
			check()
			if not MWX.menu_reloading then
				pcall(function() timer:close() end)
			end
			return true
		end)
	end)
end

-- Is a lobby open? The era may only be changed in the main menu (SIDE.md item 3).
local function in_lobby()
	local fm = LUI.FlowManager
	if fm == nil or type(fm.IsMenuOpenAndVisible) ~= "function" then return false end
	local ok, open = pcall(fm.IsMenuOpenAndVisible, Engine.GetLuiRoot(), "menu_xboxlive")
	return ok and open ~= nil and open ~= false
end

local function main_menu_open()
	local fm = LUI.FlowManager
	if fm == nil or type(fm.IsMenuOpenAndVisible) ~= "function" then return MWX.menu ~= nil end
	local ok, open = pcall(fm.IsMenuOpenAndVisible, Engine.GetLuiRoot(), "mp_main_menu")
	return ok and open ~= nil and open ~= false
end

-- One step through the era list. from == nil means "the era is hmw, which is not in the menu":
-- going right lands on the first era, going left on the last.
function MWX.Step(delta, controller)
	if controller ~= nil and controller ~= 0 then return false end   -- player 1 only
	if not main_menu_open() or in_lobby() then return false end

	local current = MWX.shown or MWX.Current()
	local index = nil
	for i = 1, #MWX.order do
		if MWX.order[i] == current then index = i end
	end
	local next_index
	if index == nil then
		next_index = delta > 0 and 1 or #MWX.order
	else
		next_index = index + delta
		if next_index < 1 then next_index = #MWX.order end
		if next_index > #MWX.order then next_index = 1 end
	end
	local era = MWX.order[next_index]
	MWX.Switch(era)
	return true
end

function MWX.Switch(era)
	if era == nil then return end
	MWX.Set(era)
	-- the logo, the name and the colours change at once; the rest of the menu follows the rebuild
	MWX.Show(era)
	local menu = MWX.menu
	if menu ~= nil then
		fade(menu, reload_menu)
	else
		reload_menu()
	end
end

-- Q / E: the client polls them while a menu has the keyboard and calls LUI.MWXMenuKeys.OnKey
-- (src\client\component\menu_keys.cpp, docs\subsystems\menu_keys). That helper is loaded by its own
-- ui_script; wrap it as soon as it exists and leave every other menu to it.
function MWX.WrapKeys()
	if type(LUI.MWXMenuKeys) ~= "table" or type(LUI.MWXMenuKeys.OnKey) ~= "function" then return false end
	if LUI.MWXMenuKeys.OnKey == MWX.wrapped_onkey then return true end
	MWX.key_original = LUI.MWXMenuKeys.OnKey
	local original = MWX.key_original
	MWX.wrapped_onkey = function(direction)
		if MWX.plate ~= nil and main_menu_open() and not in_lobby() then
			if MWX.Step(direction == "next" and 1 or -1, 0) then return end
		end
		if type(original) == "function" then original(direction) end
	end
	LUI.MWXMenuKeys.OnKey = MWX.wrapped_onkey
	MWX.key_wrapped = true
	return true
end

local function on_open(menu)
	if menu == nil or type(menu.addElement) ~= "function" then return end
	MWX.menu = menu
	-- the menu we saw before may be the one this rebuild replaced: its elements are gone
	MWX.plate = nil
	build_plate(menu)
	MWX.Show(MWX.Current())
	MWX.WrapKeys()

	pcall(function()
		-- H1's raw button events are "button_<raw_button>" (ui\lui\cod.dec.lua:926-934,
		-- h1menutab.dec.lua:466-477): the shoulder buttons are button_shoulderr / button_shoulderl.
		menu:registerEventHandler("button_shoulderr", function(element, event)
			return MWX.Step(1, event and event.controller or 0)
		end)
		menu:registerEventHandler("button_shoulderl", function(element, event)
			return MWX.Step(-1, event and event.controller or 0)
		end)
	end)
end

LUI.onmenuopen("mp_main_menu", on_open)
LUI.onmenuopen("menu_xboxlive", function()
	-- a lobby is not the place for the era: drop our plate, the main menu builds it again
	MWX.plate = nil
	MWX.menu = nil
end)

-- menu_keys may load after this file: retry the wrap with the first menu open and on every key
pcall(function()
	LUI.onmenuopen("mp_main_menu", function() MWX.WrapKeys() end)
end)

-- Console check for the READY file: lua_eval "return LUI.MWXEraSelect.SelfTest()"
function MWX.SelfTest()
	local current, shown = "?", "?"
	pcall(function() current = tostring(MWX.Current()) end)
	pcall(function() shown = tostring(MWX.shown) end)
	local data = MWX.Data(shown ~= "?" and shown or "mw2")
	local logo = "?"
	pcall(function() logo = tostring(data and data.logo) end)
	return "MWXEraSelect current=" .. current .. " shown=" .. shown
		.. " set=" .. tostring(MWX.last_set_path)
		.. " keys=" .. tostring(MWX.key_wrapped)
		.. " plate=" .. tostring(MWX.plate ~= nil)
		.. " logo=" .. logo
		.. " reloading=" .. tostring(MWX.menu_reloading)
end
