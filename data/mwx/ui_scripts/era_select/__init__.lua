-- MWX era selector in the main menu (SIDE, era-int, 24 Dec 2026, v15 look pass).
--
-- ONE block in the free space at the top right (MWR's own menu draws its logo top left, the friends
-- widget sits bottom right, the help bar at the bottom): `[LB]  <logo of the era>  [RB]` and under it
-- the three eras as small names, the current one lit. Keyboard players see Q / E instead of LB / RB
-- (the menu knows the last input device). Nothing overlaps the help bar at 16:9, 16:10, 21:9 or in
-- splitscreen: the block is anchored to the top right corner and never grows downward past 200 px.
--
-- Colours: the era's accent on the selected button, the title line and the small lines (Colors.mw1_green
-- and Colors.s1Hud_gold are what the stock menu template and HMW's buttons use); nothing else changes.
-- Era hmw: today's colours and no block at all.
--
-- Controls (SIDE.md item 3): LB / RB and Q / E in the main menu, player 1 only, never in a lobby.
--   * LB/RB: the raw button events of the menu root (H1 names them button_shoulderr/button_shoulderl,
--     ui\lui\cod.dec.lua:926-934, h1menutab.dec.lua:466-477).
--   * Q/E: the client polls them while a menu has the keyboard and calls LUI.MWXMenuKeys.OnKey
--     (src\client\component\menu_keys.cpp); that helper is wrapped as soon as it exists.
-- The switch: MWXEra.Set (MAIN's API) -> Engine.MWXEraSet -> the dvar `mwx_era` MAIN watches.
--
-- Look fixes from the first pictures (REPLY-ERA-MENU-LOOK, REPLY-ERA-SHOTS-1):
--   A  a logo whose image is not in the game is not drawn - the era name is text then, never a white
--      box (the material's aspect is the probe: our plate is 4:1, a default image is 1:1);
--   B  the block is one group, small font, no wrapping, and the back/quit button is moved last in
--      every era (NormaliseMainMenu);
--   C  the accent reaches the selected button and the title line (s1Hud_gold, mw1_green, swatches);
--   G  the build number ("play-24dec") is not drawn in any menu any more - it stays in the console.
if not Engine.InFrontend() or not Engine.IsMultiplayer() then
	return
end
if LUI == nil or LUI.onmenuopen == nil then
	return
end

LUI.MWXEraSelect = LUI.MWXEraSelect or {}
local MWX = LUI.MWXEraSelect

MWX.order = { "mwr", "mw2" }   -- ring; hmw is out for now (user, 25 Dec)
MWX.menu = nil
MWX.block = nil
MWX.key_wrapped = false

-- Fallback rows, used until MWXEra.Era(name) answers (MAIN generates it from data\mwx\eras.json).
-- logo: a material that a loaded zone has; logo_size keeps the picture's own aspect.
MWX.fallback = {
	mwr = {
		name = "Modern Warfare Remastered",
		short = "MWR",
		logo = "mwx_era_logo_mwr",
		logo_size = { 320, 80 },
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
	},
	hmw = {
		name = "Horizon MW",
		short = "HMW",
		logo = "mwx_era_logo_hmw",
		logo_size = { 320, 80 },
		colors = { accent = { 0.95, 0.55, 0.10 }, accent_dim = { 0.38, 0.22, 0.04 },
			background = { 0.06, 0.06, 0.07 } }
	}
}

local function color(rgb)
	if type(rgb) == "string" then -- "#rrggbb"
		local red, green, blue = string.match(rgb, "^#(%x%x)(%x%x)(%x%x)$")
		if red ~= nil then
			return { r = tonumber(red, 16) / 255, g = tonumber(green, 16) / 255, b = tonumber(blue, 16) / 255 }
		end
	end
	if type(rgb) ~= "table" then return Colors.white end
	return { r = rgb[1] or 1, g = rgb[2] or 1, b = rgb[3] or 1 }
end

-- MAIN's API: Era(name) is one era, Data() the whole joined table; a bare era table still works.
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
	local ok_exec = pcall(function() Engine.Exec("mwx_era " .. era) end)
	local ok_set = pcall(function() Engine.SetDvarString("mwx_era", era) end)
	if ok_exec or ok_set then
		MWX.last_set_path = "dvar mwx_era"
	end
	return ok_exec or ok_set
end

-- --- colours ----------------------------------------------------------------

local function remember_colors()
	if MWX.stock_colors ~= nil then return end
	MWX.stock_colors = {
		mw1_green = Colors.mw1_green,
		s1hud_gold = Colors.s1Hud_gold,
		text_focused = Colors.s1 and Colors.s1.text_focused,
		hud_highlight = Swatches and Swatches.HUD and Swatches.HUD.Highlight,
		hud_alt = Swatches and Swatches.HUD and Swatches.HUD.HighlightAlt,
		hud_line = Swatches and Swatches.HUD and Swatches.HUD.AccentLine
	}
end

local function set_colors(accent, dim)
	pcall(function() Colors.mw1_green = accent end)
	pcall(function() Colors.s1Hud_gold = accent end)
	pcall(function() if Colors.s1 ~= nil then Colors.s1.text_focused = accent end end)
	pcall(function()
		if Swatches == nil or Swatches.HUD == nil then return end
		Swatches.HUD.Highlight = accent
		Swatches.HUD.HighlightAlt = accent
		Swatches.HUD.AccentLine = dim
	end)
end

local function apply_colors(data)
	remember_colors()
	local stock = MWX.stock_colors or {}
	if data == nil then
		pcall(function() Colors.mw1_green = stock.mw1_green end)
		pcall(function() Colors.s1Hud_gold = stock.s1hud_gold end)
		pcall(function() if Colors.s1 ~= nil then Colors.s1.text_focused = stock.text_focused end end)
		pcall(function()
			if Swatches == nil or Swatches.HUD == nil then return end
			Swatches.HUD.Highlight = stock.hud_highlight
			Swatches.HUD.HighlightAlt = stock.hud_alt
			Swatches.HUD.AccentLine = stock.hud_line
		end)
		return nil, nil
	end

	local accent = color(data.colors and data.colors.accent)
	local dim = color(data.colors and data.colors.accent_dim)
	set_colors(accent, dim)

	-- C (REPLY-ERA-SHOTS-2 7): the title line is an element of its own, tint it directly - the colour
	-- table alone does not reach it because the widget copied its colour when it was built
	--
	-- v23 point 2: and it carries the era's own name ("MODERN WARFARE 2"); the stock text is kept once
	-- and restored for era mwr, which shows MWR's own menu title.
	if MWX.menu ~= nil then
		pcall(function()
			local title = MWX.menu:getFirstDescendById("generic_title")
			if title ~= nil then
				if MWX.title_stock == nil then
					local ok, text = pcall(function() return title:getText() end)
					if ok and type(text) == "string" and text ~= "" then MWX.title_stock = text end
				end
				title:setColor(accent)
				local era_name = MWX.Data(MWX.shown or MWX.Current())
				local wanted = era_name and era_name.title
				if type(wanted) == "string" and wanted ~= "" then
					pcall(function() title:setText(wanted) end)
				elseif MWX.title_stock ~= nil then
					pcall(function() title:setText(MWX.title_stock) end)
				end
			end
		end)
	end
	return accent, dim
end

-- --- the era's accent on the selected button (v23 point 2) ---------------------------------
--
-- MWR's menus draw the focused button with the stroke material
-- `h1_ui_btn_focused_stroke_square` (RegisterMaterial in the stock lists/cards, HMW's menutemplate
-- does the same), so the accent is not a colour but a PICTURE: ZONES ships mwx_btn_accent_mwr /
-- mwx_btn_accent_mw2 / mwx_btn_accent_neutral. Wrapping RegisterMaterial swaps the picture for every
-- menu that draws a focus stroke, in the era's colour. Era hmw keeps the stock material.
local ACCENT_MATERIALS = {
	mwr = "mwx_btn_accent_mwr",
	mw2 = "mwx_btn_accent_mw2",
	hmw = "mwx_btn_accent_neutral",
}

local ACCENT_STOCK = {
	["h1_ui_btn_focused_stroke_square"] = true,
	["h1_ui_btn_focused"] = true,
	["btn_focused_rect_innerglow"] = true,
}

function MWX.InstallAccentMaterial()
	if type(RegisterMaterial) ~= "function" then return false end
	if MWX.accent_wrapped then return true end

	local original = RegisterMaterial
	MWX.accent_original = original
	RegisterMaterial = function(name)
		local current = "hmw"
		pcall(function() current = MWX.Current() end)
		local accent = ACCENT_MATERIALS[current]
		if accent ~= nil and ACCENT_STOCK[name] then
			local ok, mat = pcall(original, accent)
			if ok and mat ~= nil then return mat end
		end
		return original(name)
	end
	MWX.accent_wrapped = true
	return true
end

-- --- small helpers ----------------------------------------------------------

local function register(material)
	if type(material) ~= "string" or material == "" then return nil end
	local ok, mat = pcall(RegisterMaterial, material)
	if ok and mat ~= nil then return mat end
	return nil
end

-- A: a material whose image is missing draws as a white box. The stock logo materials are 2.2:1 and
-- our plate is 4:1, a default/white image is 1:1 - so a sane aspect is what makes a picture usable.
local function usable_image(material)
	local mat = register(material)
	if mat == nil then return nil end
	local ok, aspect = pcall(function() return Engine.GetMaterialAspectRatio(mat) end)
	if ok and type(aspect) == "number" and aspect > 1.4 and aspect < 8 then
		return mat, aspect
	end
	return nil
end

local function set_alpha(element, value)
	if element == nil then return end
	local ok = pcall(function() element:setAlpha(value) end)
	if not ok then pcall(function() element.alpha = value end) end
end

local function gamepad()
	local ok, value = pcall(function() return Engine.IsConsoleGame() or Engine.IsGamepadEnabled() end)
	return ok and value or false
end

-- B: the back/quit button last, our own buttons together just before it.
local OUR_LABELS = { "MODS", "SPLITSCREEN", "LEAVE SPLITSCREEN", "LAN GAME" }
local QUIT_LABELS = { "QUIT", "EXIT", "BACK", "LEAVE", "QUIT GAME", "EXIT GAME" }

local function label_of(element)
	local text = nil
	local ok, value = pcall(function() return element:getText() end)
	if ok and type(value) == "string" and value ~= "" then
		text = value
	else
		-- a composite button keeps its label in a child (HMW's own Quit button does)
		pcall(function()
			local child = element:getFirstChild()
			local guard = 0
			while child ~= nil and guard < 8 and text == nil do
				guard = guard + 1
				local child_ok, child_text = pcall(function() return child:getText() end)
				if child_ok and type(child_text) == "string" and child_text ~= "" then
					text = child_text
				end
				child = child:getNextSibling()
			end
		end)
	end
	if type(text) ~= "string" then return "" end
	text = string.upper(text)
	-- a button that was built with its key and not localized yet still tells us what it is
	if string.sub(text, 1, 1) == "@" then
		text = string.gsub(text, "^@[A-Z0-9_]*_", "")
		text = string.gsub(text, "_CAPS$", "")
	end
	return text
end

local function in_list(label, list)
	for _, value in ipairs(list) do
		if label == value then return true end
	end
	return false
end

function MWX.NormaliseMainMenu(menu)
	if menu == nil or menu.list == nil then return end

	-- v22 point 3: MWR's own main menu has no QUIT entry (it is under B Back / Options). Add one as
	-- the last entry, as in era hmw; the order becomes Play Online, Options, Mods, Splitscreen,
	-- LAN Game, Quit.
	if MWX.Current() == "mwr" then -- every time: the menu is built new when the player comes back to it
		local present = false
		pcall(function()
			local child = menu.list:getFirstChild()
			while child ~= nil do
				if in_list(label_of(child), QUIT_LABELS) then present = true end
				child = child:getNextSibling()
			end
		end)
		if not present and type(menu.AddButton) == "function" then
			pcall(function()
				menu:AddButton("QUIT", function()
					pcall(function() Engine.Exec("quit") end)
				end)
			end)
		end
	end

	local children = {}
	local child = menu.list:getFirstChild()
	while child ~= nil do
		children[#children + 1] = child
		child = child:getNextSibling()
	end
	if #children < 3 then return end

	local rest, ours, quit = {}, {}, {}
	for _, element in ipairs(children) do
		local label = label_of(element)
		if in_list(label, QUIT_LABELS) then
			quit[#quit + 1] = element
		elseif in_list(label, OUR_LABELS) then
			ours[#ours + 1] = element
		else
			rest[#rest + 1] = element
		end
	end
	if #ours == 0 and #quit == 0 then return end

	for _, element in ipairs(children) do
		pcall(function() menu.list:removeElement(element) end)
	end
	for _, element in ipairs(rest) do menu.list:addElement(element) end
	for _, element in ipairs(ours) do menu.list:addElement(element) end
	for _, element in ipairs(quit) do menu.list:addElement(element) end
	MWX.normalised = true
end

-- G: no build number in the menus (it read "play-24dec" above MULTIPLAYER); the console keeps it.
if type(LUI.MenuTemplate) == "table" and type(LUI.MenuTemplate.AddBuildNumber) == "function" then
	LUI.MenuTemplate.AddBuildNumber = function() end
end

-- --- the block --------------------------------------------------------------

local function build(menu)
	if MWX.block ~= nil then return true end
	local ok = pcall(function()
		local block = LUI.UIElement.new({
			rightAnchor = true, topAnchor = true, right = -40, top = 40,
			width = 520, height = 132
		})
		block.id = "mwx_era_block"
		menu:addElement(block)
		MWX.block = block

		local hintFont = CoD.TextSettings.BodyFontSmall
		-- v22 point 2: the bumpers are drawn by the HELP BAR (LUI.ButtonHelperText draws the pad
		-- picture from button_shoulderl / button_shoulderr - the same way the CAC pager draws its
		-- LB/RB); a text element shows "[{+shoulderl}]" literally, so there is none any more.
		MWX.hint_left = nil

		-- v22 point 1: NO logo picture any more. Three attempts, three white boxes: the era's own
		-- picture is never drawn by us. In era mwr the stock logo in the middle says it all; hmw / mw2
		-- show the name as text above the line.
		MWX.logo = nil

		local name = LUI.UIText.new({
			leftAnchor = true, topAnchor = true, left = 48, top = 24, width = 420,
			height = CoD.TextSettings.TitleFontSmallBold.Height,
			font = CoD.TextSettings.TitleFontSmallBold.Font, alignment = LUI.Alignment.Left, alpha = 0
		})
		name.id = "mwx_era_name"
		block:addElement(name)
		MWX.name = name

		MWX.hint_right = nil

		-- the three eras as small names, the current one lit, and each one CLICKABLE (v17 point 4):
		-- a LUI.UIButton per name (the stock clickable element: it handles the mouse itself), the text
		-- inside it is what the colours touch.
		local names = LUI.UIHorizontalList.new({
			leftAnchor = true, topAnchor = true, left = 48, top = 60, height = hintFont.Height,
			spacing = 18
		})
		names.id = "mwx_era_names"
		block:addElement(names)
		MWX.dots = {}
		MWX.dot_buttons = {}
		for _, era in ipairs(MWX.order) do
			local holder = LUI.UIButton.new({
				leftAnchor = true, topAnchor = true, width = 84, height = hintFont.Height
			})
			holder.id = "mwx_era_tab_" .. era
			holder:registerEventHandler("button_action", function()
				MWX.Switch(era)
			end)
			holder:registerEventHandler("button_over", function()
				MWX.Hover(era, true)
			end)
			holder:registerEventHandler("button_up", function()
				MWX.Hover(era, false)
			end)
			local dot = LUI.UIText.new({
				leftAnchor = true, topAnchor = true, width = 84, height = hintFont.Height,
				font = hintFont.Font, alignment = LUI.Alignment.Left, alpha = 0.45
			})
			local data = MWX.Data(era)
			dot:setText(string.upper((data and data.short) or era))
			holder:addElement(dot)
			names:addElement(holder)
			MWX.dots[era] = dot
			MWX.dot_buttons[era] = holder
		end
	end)
	if not ok then
		MWX.block = nil
		return false
	end
	return true
end

local function refresh_hints()
	local pad = gamepad()
	-- the help bar draws a pad button from its raw name in brackets (the stock "B Back" prompt uses
	-- the same form); the raw names are shoulderl / shoulderr (ui\lui\cod.dec.lua:926-934)
	if MWX.hint_left ~= nil then
		pcall(function() MWX.hint_left:setText(pad and "[{+shoulderl}]" or "Q") end)
	end
	if MWX.hint_right ~= nil then
		pcall(function() MWX.hint_right:setText(pad and "[{+shoulderr}]" or "E") end)
	end
end

-- v22 point 5: this build has no depot, so the depot credit widget ("NEXT DEPOT CREDIT" and its
-- three images) is a row of checkerboards. Hide the elements by id, in every menu, in every era
-- (there is no depot anywhere here). Social does nothing in a LAN build either.
local HIDDEN_IDS = { "depot", "credit", "social", "parts" }

local function id_is_hidden(id)
	if type(id) ~= "string" or id == "" then return false end
	local lower = string.lower(id)
	for _, marker in ipairs(HIDDEN_IDS) do
		if string.find(lower, marker, 1, true) ~= nil then return true end
	end
	return false
end

function MWX.HideDepot(root, depth)
	if root == nil or type(root.getFirstChild) ~= "function" then return 0 end
	depth = depth or 0
	if depth > 6 then return 0 end

	local hidden = 0
	local ok, child = pcall(function() return root:getFirstChild() end)
	while ok and child ~= nil do
		local child_ok, id = pcall(function() return child.id end)
		if child_ok and id_is_hidden(id) then
			pcall(function() child:setAlpha(0) end)
			pcall(function() child:close() end)
			hidden = hidden + 1
		else
			hidden = hidden + MWX.HideDepot(child, depth + 1)
		end
		local next_ok, next_child = pcall(function() return child:getNextSibling() end)
		if not next_ok then break end
		child = next_child
	end
	return hidden
end

function MWX.Hover(era, on)
	if MWX.dots == nil or MWX.dots[era] == nil then return end
	if on then
		local data = MWX.Data(era)
		local accent = data and color(data.colors and data.colors.accent) or Colors.white
		pcall(function() MWX.dots[era]:setColor(accent) end)
		set_alpha(MWX.dots[era], 1)
	end
end

function MWX.Show(era)
	local data = MWX.Data(era)
	local accent, dim = apply_colors(data)
	if MWX.block == nil then return end
	refresh_hints()

	if data == nil then
		set_alpha(MWX.logo, 0)
		set_alpha(MWX.name, 0)
		MWX.shown = nil
		for _, dot in pairs(MWX.dots or {}) do set_alpha(dot, 0.45) end
		return
	end

	-- v22 point 1: never a picture, never a white box. era mwr: the stock logo in the middle of the
	-- menu says it; hmw / mw2: the name as one line of text above the era names.
	if era == "mwr" then
		set_alpha(MWX.name, 0)
	else
		pcall(function()
			MWX.name:setText(string.upper(data.short or era))
			MWX.name:setFont(CoD.TextSettings.TitleFontSmallBold.Font)
			if accent ~= nil then MWX.name:setColor(accent) end
		end)
		set_alpha(MWX.name, 1)
	end

	for name, dot in pairs(MWX.dots or {}) do
		if name == era then
			pcall(function() dot:setColor(accent or Colors.white) end)
			set_alpha(dot, 1)
		else
			pcall(function() dot:setColor(dim or Colors.white) end)
			set_alpha(dot, 0.45)
		end
	end
	MWX.shown = era
end

-- --- the switch -------------------------------------------------------------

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

function MWX.Step(delta, controller)
	if controller ~= nil and controller ~= 0 then return false end   -- player 1 only
	if MWX.loading then return true end
	if not main_menu_open() or in_lobby() then return false end

	MWX.OpenPicker(delta)
	return true
end

-- The loading picture of a switch (25 Dec): every era loads only its own zones (era_zones.cpp), which
-- takes some seconds. The picture is drawn first, the era is set after it was on screen, and the menu
-- Lua restarts when the zones are in - with it the picture goes. The bar has no real percentage: it
-- runs quickly to two thirds and then slower and slower.
local LOADING_LIMIT = 90000 -- ms; if the restart never comes the menu must not stay covered

local function loading_picture(era, start_load)
	local data = MWX.Data(era) or {}
	local accent = color(data.colors and data.colors.accent) or Colors.white
	local root = Engine.GetLuiRoot()

	local cover_state = CoD.CreateState(0, 0, 0, 0, CoD.AnchorTypes.All)
	cover_state.alpha = 1
	local screen = LUI.UIElement.new(cover_state)
	screen.id = "mwx_era_loading"
	pcall(function() screen:setPriority(2000) end)

	local back = CoD.CreateState(0, 0, 0, 0, CoD.AnchorTypes.All)
	back.material = register("white")
	back.color = Colors.black
	back.alpha = 1
	screen:addElement(LUI.UIImage.new(back))

	local function text(value, top, height, tint, alpha)
		local state = CoD.CreateState(-500, top, 500, nil, CoD.AnchorTypes.None)
		state.height = height
		state.font = CoD.TextSettings.TitleFontSmallBold.Font
		state.alignment = LUI.Alignment.Center
		state.color = tint
		state.alpha = alpha
		local element = LUI.UIText.new(state)
		element:setText(value)
		screen:addElement(element)
	end
	text(string.upper(data.title or data.short or era), -40, 34, accent, 1)
	text("LOADING", 44, 12, Colors.white, 0.6)

	local width = 420
	local rail = CoD.CreateState(-width / 2, 24, width / 2, 27, CoD.AnchorTypes.None)
	rail.material = register("white")
	rail.color = Colors.white
	rail.alpha = 0.15
	screen:addElement(LUI.UIImage.new(rail))

	local fill = CoD.CreateState(-width / 2, 24, -width / 2 + 2, 27, CoD.AnchorTypes.None)
	fill.material = register("white")
	fill.color = accent
	fill.alpha = 1
	local bar = LUI.UIImage.new(fill)
	screen:addElement(bar)

	local elapsed, started = 0, false
	local timer = LUI.UITimer.new(50, "mwx_era_loading_tick", nil, false)
	screen:addElement(timer)
	screen:registerEventHandler("mwx_era_loading_tick", function()
		elapsed = elapsed + 50
		local part = 1 - math.exp(-elapsed / 6000)
		pcall(function()
			bar:registerAnimationState("run", {
				leftAnchor = false, topAnchor = false, rightAnchor = false, bottomAnchor = false,
				left = -width / 2, top = 24, right = -width / 2 + width * part, bottom = 27,
				alpha = 1
			})
			bar:animateToState("run", 50)
		end)
		if elapsed >= 200 and not started then
			started = true
			start_load()
		end
		if elapsed > LOADING_LIMIT then
			MWX.loading = false
			pcall(function() screen:close() end)
		end
		return true
	end)
	root:addElement(screen)
end

function MWX.Switch(era)
	if era == nil or MWX.loading then return end
	MWX.loading = true
	local ok, message = pcall(loading_picture, era, function() MWX.Set(era) end)
	if not ok then
		-- without the picture the switch still works
		print("[mwx era] loading picture: " .. tostring(message))
		MWX.Set(era)
	end
end

-- The era picker (user, 25 Dec): LB/RB opens it on the neighbour of the present era, moving costs
-- nothing, only A loads. So an era far down the list is one load away, not one per step.
local PICKER = "mwx_era_picker"
local CARD_W, CARD_H, CARD_GAP, MAX_CARDS = 230, 120, 16, 5

local function era_index(era)
	for i = 1, #MWX.order do
		if MWX.order[i] == era then return i end
	end
	return 1
end

local function build_picker()
	local cover = CoD.CreateState(0, 0, 0, 0, CoD.AnchorTypes.All)
	cover.alpha = 1
	local screen = LUI.UIElement.new(cover)
	screen.id = PICKER

	local back = CoD.CreateState(0, 0, 0, 0, CoD.AnchorTypes.All)
	back.material = register("white")
	back.color = Colors.black
	back.alpha = 0.82
	screen:addElement(LUI.UIImage.new(back))

	local current = MWX.Current()
	local picker = { index = MWX.picker_start or era_index(current), cards = {} }
	MWX.picker = picker

	local function text(parent, value, left, top, right, height, tint, alpha, font)
		local state = CoD.CreateState(left, top, right, nil, CoD.AnchorTypes.None)
		state.height = height
		state.font = font or CoD.TextSettings.TitleFontSmallBold.Font
		state.alignment = LUI.Alignment.Center
		state.color = tint
		state.alpha = alpha
		local element = LUI.UIText.new(state)
		element:setText(value)
		parent:addElement(element)
		element.mwx_state = state
		return element
	end

	-- setColor does nothing on these elements: the colour is a state, like the alpha
	local function paint(element, tint, alpha)
		local state = {}
		for key, value in pairs(element.mwx_state) do state[key] = value end
		state.color, state.alpha = tint, alpha
		element:registerAnimationState("mwx_paint", state)
		element:animateToState("mwx_paint", 0)
	end

	text(screen, "CHOOSE ERA", -400, -130, 400, 26, Colors.white, 1)

	-- the cards that fit; with more eras than cards the row slides so that the choice is always in it
	local count = math.min(#MWX.order, MAX_CARDS)
	local width = count * CARD_W + (count - 1) * CARD_GAP
	for slot = 1, count do
		local left = -width / 2 + (slot - 1) * (CARD_W + CARD_GAP)
		local card = { left = left }

		local frame = CoD.CreateState(left - 2, -CARD_H / 2 - 2, left + CARD_W + 2, CARD_H / 2 + 2, CoD.AnchorTypes.None)
		frame.material = register("white")
		frame.alpha = 0
		card.frame = LUI.UIImage.new(frame)
		card.frame.mwx_state = frame
		screen:addElement(card.frame)

		local fill = CoD.CreateState(left, -CARD_H / 2, left + CARD_W, CARD_H / 2, CoD.AnchorTypes.None)
		fill.material = register("white")
		fill.color = { r = 0.07, g = 0.07, b = 0.08 }
		fill.alpha = 1
		screen:addElement(LUI.UIImage.new(fill))

		card.short = text(screen, "", left, -26, left + CARD_W, 32, Colors.white, 1)
		card.title = text(screen, "", left + 6, 14, left + CARD_W - 6, 11, Colors.white, 0.7)
		card.state = text(screen, "", left, 36, left + CARD_W, 10, Colors.white, 0.6)

		-- the mouse: over = choose, click = take it
		local area = CoD.CreateState(left, -CARD_H / 2, left + CARD_W, CARD_H / 2, CoD.AnchorTypes.None)
		local button = LUI.UIButton.new(area)
		button.id = "mwx_era_card_" .. slot
		-- the menu gives its first button the focus by itself: that is no choice of the player
		button.m_requireFocusType = FocusType.MouseOver
		button:registerEventHandler("button_over", function()
			picker.index = picker.first + slot - 1
			picker.show()
		end)
		button:registerEventHandler("button_action", function() picker.take() end)
		screen:addElement(button)
		picker.cards[slot] = card
	end

	picker.show = function()
		picker.first = math.max(1, math.min(picker.index - math.floor(count / 2), #MWX.order - count + 1))
		for slot, card in ipairs(picker.cards) do
			local era = MWX.order[picker.first + slot - 1]
			local data = MWX.Data(era) or {}
			local accent = color(data.colors and data.colors.accent) or Colors.white
			local chosen = picker.first + slot - 1 == picker.index
			card.short:setText(string.upper(data.short or era))
			card.title:setText((string.gsub(string.upper(data.title or data.name or ""), "^CALL OF DUTY:%s*", "")))
			card.state:setText(era == current and "PLAYING NOW" or "")
			paint(card.short, chosen and accent or Colors.white, chosen and 1 or 0.55)
			paint(card.frame, accent, chosen and 1 or 0)
		end
	end

	picker.move = function(delta)
		picker.index = (picker.index - 1 + delta) % #MWX.order + 1
		picker.show()
	end

	picker.close = function()
		MWX.picker = nil
		LUI.FlowManager.RequestLeaveMenu(screen)
	end

	picker.take = function()
		local era = MWX.order[picker.index]
		picker.close()
		if era ~= MWX.Current() then MWX.Switch(era) end
	end

	local keys = LUI.UIBindButton.new()
	keys.id = "mwx_era_picker_keys"
	keys.handlePrimary = true
	local function on(event, action)
		keys:registerEventHandler(event, function()
			action()
			return true
		end)
	end
	on("button_action", function() picker.take() end)
	on("button_secondary", function() picker.close() end)
	on("button_left", function() picker.move(-1) end)
	on("button_right", function() picker.move(1) end)
	on("button_shoulderl", function() picker.move(-1) end)
	on("button_shoulderr", function() picker.move(1) end)
	screen:addElement(keys)

	text(screen, gamepad() and "LB / RB  CHOOSE     A  LOAD     B  BACK" or "Q / E  CHOOSE     ENTER  LOAD     ESC  BACK",
		-400, 92, 400, 11, Colors.white, 0.6)

	picker.show()
	return screen
end

pcall(function()
	LUI.MenuBuilder.registerPopupType(PICKER, build_picker)
end)

function MWX.OpenPicker(delta)
	MWX.picker_start = (era_index(MWX.Current()) - 1 + delta) % #MWX.order + 1
	LUI.FlowManager.RequestPopupMenu(nil, PICKER, true, 0, false)
end

function MWX.WrapKeys()
	if type(LUI.MWXMenuKeys) ~= "table" or type(LUI.MWXMenuKeys.OnKey) ~= "function" then return false end
	if LUI.MWXMenuKeys.OnKey == MWX.wrapped_onkey then return true end
	local original = LUI.MWXMenuKeys.OnKey
	MWX.wrapped_onkey = function(direction)
		if MWX.picker ~= nil then
			MWX.picker.move(direction == "next" and 1 or -1)
			return
		end
		if MWX.block ~= nil and main_menu_open() and not in_lobby() then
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
	MWX.block = nil
	pcall(MWX.InstallAccentMaterial)
	build(menu)
	pcall(function() add_private_match(menu) end)
	MWX.Show(MWX.Current())
	MWX.WrapKeys()

	-- the bumpers in the help bar (point 2): the bar draws the pad picture itself
	pcall(function()
		if type(LUI.ButtonHelperText) == "table"
			and type(LUI.ButtonHelperText.AddHelperTextObject) == "function" then
			local help = menu.help or menu
			LUI.ButtonHelperText.AddHelperTextObject(help, {
				name = "add_button_helper_text",
				button_ref = "button_shoulderl",
				helper_text = "ERA",
				side = "left",
				clickable = false
			})
			LUI.ButtonHelperText.AddHelperTextObject(help, {
				name = "add_button_helper_text",
				button_ref = "button_shoulderr",
				helper_text = "ERA",
				side = "left",
				clickable = false
			})
		end
	end)

	-- point 5: no depot in this build - hide the depot credit widget (and Social when it does
	-- nothing) in era mwr, in every menu that shows it
	pcall(function() MWX.HideDepot(menu) end)

	pcall(function()
		-- v23 point 4: player 2's bumpers must do nothing in the host's menu - the era is one setting
		-- for the whole process, and only the primary controller (0) switches it
		local function era_key(delta)
			return function(element, event)
				local controller = event and event.controller or 0
				if controller ~= 0 then
					return false
				end
				return MWX.Step(delta, controller)
			end
		end
		-- 25 Dec: a handler on the menu itself never fires - only a UIBindButton turns the pad's raw
		-- "gamepad_button" into button_shoulderr / button_shoulderl, and then only for itself
		local bumpers = LUI.UIBindButton.new()
		bumpers.id = "mwx_era_bumpers"
		bumpers:registerEventHandler("button_shoulderr", era_key(1))
		bumpers:registerEventHandler("button_shoulderl", era_key(-1))
		menu:addElement(bumpers)
	end)

	-- B: after every script that adds a button has run, put the back/quit button last
	pcall(function()
		local timer = LUI.UITimer.new(60, "mwx_era_normalise", nil, true)
		menu:addElement(timer)
		menu:registerEventHandler("mwx_era_normalise", function()
			MWX.NormaliseMainMenu(menu)
			refresh_hints()
			return true
		end)
	end)
end

-- v22 point 4: the era's name on the other frontend menus that carry a title line (lobby, map
-- select); the same element id as the main menu
local function title_only(menu)
	if menu == nil then return end
	pcall(function()
		local data = MWX.Data(MWX.Current())
		if data == nil or type(data.title) ~= "string" or data.title == "" then return end
		local title = menu:getFirstDescendById("generic_title")
		if title ~= nil then
			title:setText(data.title)
		end
	end)
end

-- v27 (MAIN, 23:15: the stock PRIVATE MATCH button throws "function expected instead of nil" in era
-- mwr because the lobby builder is nil): a plain PRIVATE MATCH entry of our own that opens the setup
-- menu directly (mode / rules / map select). It only appears in era mwr, is added once per menu and
-- says in the log whether the setup builder exists at all.
local function add_private_match(menu)
	if menu == nil or type(menu.AddButton) ~= "function" then return end
	if MWX.Current() ~= "mwr" or MWX.private_added then return end

	local types = LUI.MenuBuilder and LUI.MenuBuilder.m_types_build
	local has_setup = type(types) == "table" and type(types["gamesetup_menu_main"]) == "function"

	pcall(function()
		local button = menu:AddButton("PRIVATE MATCH", function()
			if has_setup then
				LUI.FlowManager.RequestAddMenu(nil, "gamesetup_menu_main", false, 0, false)
				print("[mwx era] private match: our button opened gamesetup_menu_main")
			else
				print("[mwx era] private match: gamesetup_menu_main has no builder either")
			end
		end, nil, true, nil, { desc_text = "Era mwr private match (mode, rules, map select)" })
		if button ~= nil then
			button.id = "mwx_era_private_match"
			MWX.private_added = true
			print(("[mwx era] private match: button added (setup builder %s)"):format(tostring(has_setup)))
		end
	end)
end

LUI.onmenuopen("menu_xboxlive", function() title_only(nil) end)
LUI.onmenuopen("menu_xboxlive_privatelobby", title_only)
LUI.onmenuopen("mapsetup_menu_main", title_only)
LUI.onmenuopen("mp_main_menu", on_open)
LUI.onmenuopen("menu_xboxlive", function()
	MWX.block = nil
	MWX.menu = nil
end)

-- console check: lua_eval "return LUI.MWXEraSelect.SelfTest()"
function MWX.SelfTest()
	local current, shown = "?", "?"
	pcall(function() current = tostring(MWX.Current()) end)
	pcall(function() shown = tostring(MWX.shown) end)
	local data = MWX.Data(shown ~= "?" and shown or "mw2")
	local logo, aspect = "?", "?"
	pcall(function()
		logo = tostring(data and data.logo)
		local mat = data and usable_image(data.logo)
		aspect = mat ~= nil and "usable" or "text"
	end)
	return "MWXEraSelect current=" .. current .. " shown=" .. shown
		.. " set=" .. tostring(MWX.last_set_path)
		.. " keys=" .. tostring(MWX.key_wrapped)
		.. " block=" .. tostring(MWX.block ~= nil)
		.. " logo=" .. logo .. "(" .. aspect .. ")"
		.. " normalised=" .. tostring(MWX.normalised)
end

-- --- the faction preview (LT / RT in the lobby) -----------------------------
-- The user, 25 Dec 2026: only the factions of the era can be previewed. The widget walks the rows of
-- the faction table by number; custom_teams.gsc draws the soldier of the same number:
-- 0 tf141, 1 seals, 2 rangers, 3 airborne, 4 opfor, 5 militia, 6 africa, 7 pmc, 8 inner circle,
-- 9 delta, 10 gign. In a match the map decides the armies, never the era.
MWX.factions = {
	mw2 = { 0, 2, 1, 4, 5, 3 },
	mw3 = { 9, 10, 7, 3, 6, 8 },
}

local function era_factions()
	return MWX.factions[MWX.Current()]
end

local function faction_index(list, faction)
	for index, value in ipairs(list) do
		if value == faction then return index end
	end
	return nil
end

if type(LUI.CacFactionWidget) == "table" and not MWX.factions_wrapped then
	MWX.factions_wrapped = true
	local widget = LUI.CacFactionWidget
	local change, new = widget.ChangeFaction, widget.new

	rawset(widget, "ChangeFaction", function(self, event, step)
		local list = era_factions()
		if list == nil then return change(self, event, step) end
		local index = faction_index(list, self.currentFaction) or (step > 0 and 0 or 1)
		index = (index - 1 + step) % #list + 1
		-- the stock function adds the step itself and wraps at the table's end
		self.currentFaction = list[index] - step
		return change(self, event, step)
	end)

	rawset(widget, "new", function(menu, controller, ...)
		local list = era_factions()
		if list ~= nil then
			pcall(function()
				local current = Cac.GetPlayerFaction(controller)
				if faction_index(list, current) == nil then
					Cac.SetPlayerFaction(controller, list[1])
					Cac.NotifyVirtualLobby("faction_changed", list[1] .. ":" .. (controller or 0))
				end
			end)
		end
		return new(menu, controller, ...)
	end)
end

-- the melee slot of MWR's class editor (28 weapons) stood there without its label (25 Dec)
if MWX.Current() == "mwr" then
	pcall(function() game:addlocalizedstring("MENU_MELEE_CAPS", "MELEE") end)
end
