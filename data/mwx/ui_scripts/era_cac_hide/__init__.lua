-- MWX era mwr: no death streak in the class summary (REPLY-ERA-SHOTS-3 point 6).
--
-- MWR's own CAC has primary, secondary, lethal, tactical and 3 perks - no death streak. The class
-- summary still showed a DEATHSTREAK field in era mwr (the label is a menu string, the row is not in
-- mp/perktable.csv, so it comes from a menu script of HMW's that the era filter does not map). Instead
-- of guessing which script draws it, the element is hidden by its text in the era's own CAC menus.
--
-- Era hmw / mw2 keep everything (HMW's CAC has the death streak, as MW2 does).
if not Engine.InFrontend() or not Engine.IsMultiplayer() then
	return
end
if LUI == nil or LUI.onmenuopen == nil then
	return
end

LUI.MWXEraCacHide = LUI.MWXEraCacHide or {}
local MWX = LUI.MWXEraCacHide

local HIDDEN_TEXT = { "DEATHSTREAK", "DEATH STREAK" }

local function era()
	if type(MWXEra) == "table" and type(MWXEra.Name) == "function" then
		local ok, name = pcall(MWXEra.Name)
		if ok and type(name) == "string" and name ~= "" then return name end
	end
	return "hmw"
end

local function text_of(element)
	local ok, value = pcall(function() return element:getText() end)
	if ok and type(value) == "string" then return value end
	return nil
end

local function is_hidden(text)
	if type(text) ~= "string" then return false end
	local upper = string.upper(text)
	for _, marker in ipairs(HIDDEN_TEXT) do
		if string.find(upper, marker, 1, true) ~= nil then return true end
	end
	return false
end

function MWX.Walk(root, depth)
	if root == nil or type(root.getFirstChild) ~= "function" then return 0 end
	depth = depth or 0
	if depth > 8 then return 0 end

	local hidden = 0
	local ok, child = pcall(function() return root:getFirstChild() end)
	while ok and child ~= nil do
		if is_hidden(text_of(child)) then
			pcall(function() child:setAlpha(0) end)
			pcall(function() child:close() end)
			hidden = hidden + 1
		else
			hidden = hidden + MWX.Walk(child, depth + 1)
		end
		local next_ok, next_child = pcall(function() return child:getNextSibling() end)
		if not next_ok then break end
		child = next_child
	end
	return hidden
end

function MWX.Apply(menu)
	if menu == nil or era() ~= "mwr" then return 0 end
	local hidden = MWX.Walk(menu, 0)
	if hidden > 0 then
		print(("mwx era: %d death streak element(s) hidden in era mwr"):format(hidden))
	end
	return hidden
end

for _, name in ipairs({ "CacMenu", "CacDetails", "CacLoadoutEditorMenu" }) do
	pcall(function()
		LUI.onmenuopen(name, function(menu)
			-- after the menu is built: one slow pass
			pcall(function()
				local timer = LUI.UITimer.new(250, "mwx_era_cac_hide", nil, true)
				timer.id = "mwx_era_cac_hide_timer"
				menu:addElement(timer)
				menu:registerEventHandler("mwx_era_cac_hide", function()
					pcall(function() timer:close() end)
					pcall(function() MWX.Apply(menu) end)
					return true
				end)
			end)
		end)
	end)
end

function MWX.SelfTest()
	return "MWXEraCacHide era=" .. tostring(era())
end
