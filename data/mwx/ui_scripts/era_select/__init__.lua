-- MWX era selector in the main menu (SIDE, era-mw2, 24 Dec 2026, v11).
--
-- SIDE.md v11: "today's main menu stays exactly as it is (background, 3D scene, fonts, buttons,
-- animations); era_select only adds logo + name and tints the accents." So this file draws NO panel,
-- no line, no hint and moves nothing: it adds the era's logo in the free bottom-left corner (the
-- stock friends widget is bottom-right, the news ticker runs across the top -
-- ui\lui\common_menus\friendswidget.dec.lua:118-121, ui\lui\mp_menus\newsticker.dec.lua:31) and, only
-- when the era has no logo material, the era name as a text. In era hmw it adds nothing and restores
-- the stock colours, so era hmw = today's menu exactly.
--
-- Controls (SIDE.md item 3): LB / RB and Q / E in the main menu, player 1 only, never in a lobby.
--   * LB/RB: the raw button events of the menu root (H1 names them button_shoulderr/button_shoulderl,
--     ui\lui\cod.dec.lua:926-934, h1menutab.dec.lua:466-477).
--   * Q/E: the client polls them while a menu has the keyboard and calls LUI.MWXMenuKeys.OnKey
--     (src\client\component\menu_keys.cpp, ui_scripts\menu_keys). That helper is a separate ui_script,
--     so its OnKey is wrapped as soon as it exists; every other menu still goes to it.
-- The switch itself: MWXEra.Set (MAIN's generated Lua API) -> Engine.MWXEraSet (the engine binding) ->
-- the dvar `mwx_era` MAIN watches (E1). The path that worked is in MWX.SelfTest(). Colours and logo
-- change at once, a 0.45 s fade covers the menu rebuild, and the dvar keeps the last era.
if not Engine.InFrontend() or not Engine.IsMultiplayer() then
	return
end
if LUI == nil or LUI.onmenuopen == nil then
	return
end

LUI.MWXEraSelect = LUI.MWXEraSelect or {}
local MWX = LUI.MWXEraSelect

-- the help-bar label of the bumper prompt (stock help bar, see add_era_help below)
pcall(function()
	game:addlocalizedstring("MWX_ERA_HELP", "ERA")
end)

MWX.order = { "mwr", "mw2" }
MWX.menu = nil
MWX.logo = nil
MWX.name = nil
MWX.key_wrapped = false

-- Fallback rows, used until MWXEra.Data(era) exists (MAIN generates it from data\mwx\eras.json).
-- MWR's accent is H1's own menu green (ui\lui\cod.dec.lua: Colors.mw1_green = 0.27/0.65/0.32); MW2's
-- is HMW's own accent (the era mw2 look is today's HMW look, v11; same values as frame hmw in
-- eras.json), which is also the 2009 game's orange-gold.
-- logo_size is [width, height] in pixels for the plate (1024x256) or the stock logo (571x256).
MWX.fallback = {
	mwr = {
		name = "Modern Warfare Remastered",
		short = "MWR",
		logo = "h1_logo_mw_medium",
		logo_size = { 360, 161 },
		colors = { accent = { 0.27, 0.65, 0.32 }, accent_dim = { 0.15, 0.36, 0.18 },
			background = { 0.07, 0.10, 0.11 } }
	},
	mw2 = {
		name = "Modern Warfare 2",
		short = "MW2",
		logo = "mwx_era_logo_mw2",
		logo_size = { 320, 80 },
		colors = { accent = { 0.95, 0.55, 0.10 }, accent_dim = { 0.38, 0.22, 0.04 },
			background = { 0.06, 0.06, 0.07 } }
	}
}

local function color(rgb)
	if type(rgb) ~= "table" then return Colors.white end
	return { r = rgb[1] or 1, g = rgb[2] or 1, b = rgb[3] or 1 }
end

-- MAIN's generated API first, the local table second. Integration (era-int): MWXEra.Data() returns
-- the WHOLE joined table ({eras = {hmw = .., mwr = .., mw2 = ..}}) and MWXEra.Era(name) one era of it;
-- a bare era table is still accepted (older stub), so the selector works on every branch.
function MWX.Data(era)
	if type(MWXEra) == "table" then
		if type(MWXEra.Era) == "function" then
			local ok, one = pcall(MWXEra.Era, era)
			if ok and type(one) == "table" and next(one) ~= nil then return one end
		end
		if type(MWXEra.Data) == "function" then
			local ok, all = pcall(MWXEra.Data)
			if ok and type(all) == "table" then
				if type(all.eras) == "table" and type(all.eras[era]) == "table" then
					return all.eras[era]
				end
				if type(all[era]) == "table" then return all[era] end
				if all.guns ~= nil or all.name ~= nil then return all end
			end
		end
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
	-- the console command is the path this build definitely has; Engine.SetDvarString is tried too
	-- and may not exist in the Lua binding
	local ok_exec = pcall(function() Engine.Exec("mwx_era " .. era) end)
	local ok_set = pcall(function() Engine.SetDvarString("mwx_era", era) end)
	if ok_exec or ok_set then
		MWX.last_set_path = "dvar mwx_era"
	end
	return ok_exec or ok_set
end

-- Tint the accents. H1's menu builds every element with Colors.mw1_green / Colors.s1.text_focused /
-- Swatches.HUD at build time (ui\lui\menutemplate.dec.lua:77,350-368), so the values are
-- changed here and the menu rebuild in MWX.Switch makes them visible everywhere; our own two
-- elements take the accent immediately.
local function remember_colors()
	if MWX.stock_colors ~= nil then return end
	MWX.stock_colors = {
		mw1_green = Colors.mw1_green,
		text_focused = Colors.s1 and Colors.s1.text_focused,
		hud_alt = Swatches and Swatches.HUD and Swatches.HUD.HighlightAlt,
		hud_line = Swatches and Swatches.HUD and Swatches.HUD.AccentLine
	}
end

local function apply_colors(data)
	remember_colors()
	if data == nil then
		-- era hmw: put the stock colours back (today's menu)
		local stock = MWX.stock_colors or {}
		pcall(function() Colors.mw1_green = stock.mw1_green end)
		pcall(function() if Colors.s1 ~= nil then Colors.s1.text_focused = stock.text_focused end end)
		pcall(function()
			if Swatches == nil or Swatches.HUD == nil then return end
			Swatches.HUD.HighlightAlt = stock.hud_alt
			Swatches.HUD.AccentLine = stock.hud_line
		end)
		return nil
	end
	local accent = color(data.colors and data.colors.accent)
	local dim = color(data.colors and data.colors.accent_dim)
	pcall(function() Colors.mw1_green = accent end)
	pcall(function() if Colors.s1 ~= nil then Colors.s1.text_focused = accent end end)
	pcall(function()
		if Swatches == nil or Swatches.HUD == nil then return end
		Swatches.HUD.HighlightAlt = accent
		Swatches.HUD.AccentLine = dim
	end)
	return accent
end

local function register(material)
	if type(material) ~= "string" or material == "" then return nil end
	local ok, mat = pcall(RegisterMaterial, material)
	if ok and mat ~= nil then return mat end
	return nil
end

local function set_alpha(element, value)
	if element == nil then return end
	local ok = pcall(function() element:setAlpha(value) end)
	if not ok then pcall(function() element.alpha = value end) end
end

-- The stock help bar is the place for a prompt that costs no layout (MenuTemplate.AddHelp, the same
-- calls the stock menus use, ui\lui\menus... : mpmapsetupmenu.dec.lua:229-247): LB/RB (and Q/E) change
-- the era. Added once per menu build; the stock bar rebuilds with the menu.
local function add_era_help(menu)
	if type(menu.AddHelp) ~= "function" then return end
	pcall(function()
		menu:AddHelp({
			name = "add_button_helper_text",
			button_ref = "button_shoulderr",
			helper_text = Engine.Localize("@MWX_ERA_HELP"),
			side = "right",
			clickable = true,
			priority = -1000,
		}, function() MWX.Step(1, 0) end)
	end)
	pcall(function()
		menu:AddHelp({
			name = "add_button_helper_text",
			button_ref = "button_shoulderl",
			helper_text = Engine.Localize("@MWX_ERA_HELP"),
			side = "left",
			clickable = true,
			priority = -1000,
		}, function() MWX.Step(-1, 0) end)
	end)
end

-- Two elements, bottom-left, no panel: the era logo and (only without a logo) the era name.
local function build(menu)
	if MWX.logo ~= nil then return true end
	local ok = pcall(function()
		local logoState = CoD.CreateState(28, -30, nil, nil, CoD.AnchorTypes.BottomLeft)
		logoState.width = 320
		logoState.height = 80
		logoState.material = nil
		logoState.color = Colors.white
		logoState.alpha = 0
		MWX.logo = LUI.UIImage.new(logoState)
		MWX.logo.id = "mwx_era_logo"
		menu:addElement(MWX.logo)

		local nameState = CoD.CreateState(30, -44, nil, nil, CoD.AnchorTypes.BottomLeft)
		nameState.width = 420
		nameState.height = 26
		nameState.font = CoD.TextSettings.BodyFont.Font
		nameState.alignment = LUI.Alignment.Left
		nameState.color = Colors.white
		nameState.alpha = 0
		MWX.name = LUI.UIText.new(nameState)
		MWX.name.id = "mwx_era_name"
		menu:addElement(MWX.name)
	end)
	if not ok then
		MWX.logo = nil
		MWX.name = nil
		return false
	end
	return true
end

-- Show one era: logo (or name), accent. era hmw shows nothing at all.
function MWX.Show(era)
	local data = MWX.Data(era)
	local accent = apply_colors(data)
	if MWX.logo == nil and MWX.name == nil then return end

	if data == nil then
		set_alpha(MWX.logo, 0)
		set_alpha(MWX.name, 0)
		MWX.shown = nil
		return
	end

	local mat = register(data.logo)
	-- era mwr: the stock main menu already draws MWR's own logo (h1_logo_mw_medium,
	-- ui\lui\mp_menus\s1mpmainmenu.dec.lua:246-249), so a second one would sit next to it. There the
	-- era is shown as a small accent tag instead; era mw2 has no logo of its own in the game, so the
	-- plate is drawn.
	if mat ~= nil and era ~= "mwr" then
		pcall(function()
			-- the stock MWR logo is 571x256, our MW2 plate 1024x256: keep each one's own aspect
			local size = data.logo_size
			if type(size) ~= "table" then
				local fallback = MWX.fallback[era]
				size = fallback and fallback.logo_size
			end
			if type(size) == "table" then
				MWX.logo:setWidth(size[1])
				MWX.logo:setHeight(size[2])
			end
			MWX.logo:setImage(mat)
		end)
		set_alpha(MWX.logo, 1)
		set_alpha(MWX.name, 0)
	else
		-- no logo asset: the era name is the title
		set_alpha(MWX.logo, 0)
		pcall(function()
			MWX.name:setText(string.upper(data.name or data.short or era))
			if accent ~= nil then MWX.name:setColor(accent) end
		end)
		set_alpha(MWX.name, 1)
	end
	MWX.shown = era
end

-- The short fade over the menu while it rebuilds (ERA-SPLIT: target < 3 s; the fade is 0.45 s).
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
-- restart. The client answers the era by name already, so the rebuild only re-reads the tables
-- (classes, guns, colours). If the menu does not come back, ask for it again.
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

	local tries = 0
	local function check()
		tries = tries + 1
		local open = false
		if fm ~= nil and type(fm.IsMenuOpenAndVisible) == "function" then
			local ok, result = pcall(fm.IsMenuOpenAndVisible, Engine.GetLuiRoot(), "mp_main_menu")
			open = ok and result ~= nil and result ~= false
		end
		if not open and tries < 3 then
			pcall(function() fm.RequestAddMenu(nil, "mp_main_menu", false, 0, false, {}) end)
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

-- One step through the era list. current == nil means "era hmw, which is not in the menu": going
-- right lands on the first era, going left on the last.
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
	MWX.Switch(MWX.order[next_index])
	return true
end

function MWX.Switch(era)
	if era == nil then return end
	MWX.Set(era)
	-- logo, name and accent change at once; the rest of the menu follows the rebuild
	MWX.Show(era)
	local menu = MWX.menu
	if menu ~= nil then
		fade(menu, reload_menu)
	else
		reload_menu()
	end
end

-- Q / E: wrap the client's key helper (menu_keys) as soon as it exists.
function MWX.WrapKeys()
	if type(LUI.MWXMenuKeys) ~= "table" or type(LUI.MWXMenuKeys.OnKey) ~= "function" then return false end
	if LUI.MWXMenuKeys.OnKey == MWX.wrapped_onkey then return true end
	local original = LUI.MWXMenuKeys.OnKey
	MWX.wrapped_onkey = function(direction)
		if MWX.logo ~= nil and main_menu_open() and not in_lobby() then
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
	MWX.logo = nil
	MWX.name = nil
	build(menu)
	MWX.Show(MWX.Current())
	MWX.WrapKeys()
	add_era_help(menu)

	pcall(function()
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
	-- a lobby is not the place for the era: drop our elements, the main menu builds them again
	MWX.logo = nil
	MWX.name = nil
	MWX.menu = nil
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
		.. " logo_el=" .. tostring(MWX.logo ~= nil)
		.. " logo=" .. logo
		.. " reloading=" .. tostring(MWX.menu_reloading)
end
