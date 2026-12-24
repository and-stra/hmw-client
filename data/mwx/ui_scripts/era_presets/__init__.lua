-- MWX: the era's class presets in the ten slots (v17 point 3).
--
-- A new era starts with its own profile (players2/user/era_<era>/, v15/v16) - the engine fills it with
-- default classes, which are HMW's/MWR's own and can carry weapons the era does not offer. This script
-- puts the era's presets (eras.<era>.presets, written by SIDE/MWR: MW2's ten classes, MWR's ten) into
-- the ten custom class slots.
--
-- Safety rules, learned from the class-file evening:
--   * only a slot whose CURRENT primary is not one of the era's guns is written (a class the player
--     made in this era is never touched);
--   * the value FORMAT is checked first: slot 0's primary must look like a bare ref ("h2_m4",
--     "h1_m16", "iw5_..."). If it looks like something else (an id, a full name), nothing is written
--     and a line says so - a wrong format would corrupt the classes;
--   * the writes go through the same Engine.SetPlayerData the CAC menu uses (class_sync mirrors them
--     into the private set), one log line per slot.
-- Era hmw does nothing.
if not Engine.InFrontend() or not Engine.IsMultiplayer() then
	return
end
if type(Engine.GetPlayerData) ~= "function" or type(Engine.SetPlayerData) ~= "function" then
	return
end
if CoD == nil or type(CoD.StatsGroup) ~= "table" then
	return
end

LUI.MWXEraPresets = LUI.MWXEraPresets or {}
local MWX = LUI.MWXEraPresets

MWX.slots = 10
MWX.fields = {
	{ "weaponSetups", 0, "weapon" },
	{ "weaponSetups", 0, "camo" },
	{ "weaponSetups", 0, "reticle" },
	{ "weaponSetups", 0, "kit", "attachKit" },
	{ "weaponSetups", 0, "kit", "furnitureKit" },
	{ "weaponSetups", 1, "weapon" },
	{ "weaponSetups", 1, "camo" },
	{ "weaponSetups", 1, "reticle" },
	{ "weaponSetups", 1, "kit", "attachKit" },
	{ "weaponSetups", 1, "kit", "furnitureKit" },
	{ "equipment", 0 },
	{ "equipment", 1 },
	{ "perkSlots", 0 },
	{ "perkSlots", 1 },
	{ "perkSlots", 2 },
	{ "meleeWeapon" },
}

local function era()
	if type(MWXEra) == "table" and type(MWXEra.Name) == "function" then
		local ok, name = pcall(MWXEra.Name)
		if ok and type(name) == "string" and name ~= "" then return name end
	end
	return "hmw"
end

local function era_data(name)
	if type(MWXEra) == "table" and type(MWXEra.Era) == "function" then
		local ok, one = pcall(MWXEra.Era, name)
		if ok and type(one) == "table" and next(one) ~= nil then return one end
	end
	return nil
end

local function is_ref(value)
	return type(value) == "string" and (string.sub(value, 1, 3) == "h1_" or string.sub(value, 1, 3) == "h2_"
		or string.sub(value, 1, 4) == "iw5_")
end

-- every gun the era offers, as a set of refs
local function era_guns(data)
	local set = {}
	if data == nil or type(data.guns) ~= "table" then return set end
	for _, group in pairs(data.guns) do
		if type(group) == "table" then
			for _, list in pairs(group) do
				if type(list) == "table" then
					for _, ref in ipairs(list) do set[ref] = true end
				end
			end
		end
	end
	return set
end

local function get(controller, group, slot, field)
	local args = { controller, group, "customClasses", slot }
	for _, part in ipairs(field) do args[#args + 1] = part end
	local ok, value = pcall(Engine.GetPlayerData, unpack(args))
	if ok then return value end
	return nil
end

local function set(controller, group, slot, field, value)
	local args = { controller, group, "customClasses", slot }
	for _, part in ipairs(field) do args[#args + 1] = part end
	args[#args + 1] = value
	return pcall(Engine.SetPlayerData, unpack(args))
end

-- v18 point 1: the presets may only be written when the MEMORY belongs to the era the game runs as.
-- C++ owns that answer (era_classes publishes it as mwx_era_classes_loaded after every profile read);
-- this side never decides it. hmw -> mwr without a re-read keeps memory = hmw's classes, and writing
-- the presets then would put them into the user's own file on the next save.
local function memory_is_this_era(name)
	local ok, loaded = pcall(function() return Engine.GetDvarString("mwx_era_classes_loaded") end)
	if not ok or type(loaded) ~= "string" or loaded == "" then
		return false, "memory era unknown"
	end
	if loaded ~= name then
		return false, ("memory holds \"%s\""):format(loaded)
	end
	return true, "ok"
end

function MWX.Apply()
	local name = era()
	if name == "hmw" then return "era hmw" end

	local ready, why = memory_is_this_era(name)
	if not ready then
		MWX.log = "not applied: " .. why
		print("mwx era: presets " .. MWX.log)
		return MWX.log
	end

	local data = era_data(name)
	if data == nil or type(data.presets) ~= "table" or #data.presets == 0 then
		return "no presets for " .. name
	end

	local group = CoD.StatsGroup.Ranked
	if group == nil then return "no ranked group" end

	local controller = 0
	local first = get(controller, group, 0, { "weaponSetups", 0, "weapon" })
	if not is_ref(first) then
		-- a wrong format would corrupt the classes: say it and do nothing
		MWX.log = "format check failed (slot 0 primary = " .. tostring(first) .. ")"
		return MWX.log
	end

	local guns = era_guns(data)
	local written = 0
	for slot = 0, math.min(#data.presets, MWX.slots) - 1 do
		local preset = data.presets[slot + 1]
		local primary = get(controller, group, slot, { "weaponSetups", 0, "weapon" })
		if type(preset) == "table" and (not is_ref(primary) or not guns[primary]) then
			local values = {
				{ { "weaponSetups", 0, "weapon" }, preset.primary },
				{ { "weaponSetups", 0, "camo" }, preset.camo or "none" },
				{ { "weaponSetups", 0, "reticle" }, preset.reticle or "none" },
				{ { "weaponSetups", 0, "kit", "attachKit" }, preset.primary_kit or "none" },
				{ { "weaponSetups", 0, "kit", "furnitureKit" }, "none" },
				{ { "weaponSetups", 1, "weapon" }, preset.secondary },
				{ { "weaponSetups", 1, "camo" }, "none" },
				{ { "weaponSetups", 1, "reticle" }, "none" },
				{ { "weaponSetups", 1, "kit", "attachKit" }, preset.secondary_kit or "none" },
				{ { "weaponSetups", 1, "kit", "furnitureKit" }, "none" },
				{ { "equipment", 0 }, preset.lethal },
				{ { "equipment", 1 }, preset.tactical },
				{ { "perkSlots", 0 }, preset.perk1 },
				{ { "perkSlots", 1 }, preset.perk2 },
				{ { "perkSlots", 2 }, preset.perk3 },
				{ { "meleeWeapon" }, "none" },
			}
			local ok = 0
			for _, entry in ipairs(values) do
				if entry[2] ~= nil and set(controller, group, slot, entry[1], entry[2]) then
					ok = ok + 1
				end
			end
			written = written + 1
			print(("mwx era: slot %d -> %s (%d/%d fields)"):format(slot, tostring(preset.name), ok, #values))
		end
	end

	MWX.log = ("era %s: %d slot(s) with its presets"):format(name, written)
	print("mwx era: " .. MWX.log)
	return MWX.log
end

function MWX.SelfTest()
	local name = "?"
	pcall(function() name = era() end)
	return "MWXEraPresets era=" .. tostring(name) .. " last=" .. tostring(MWX.log)
end

-- v19 point 4: at a switch the order is era::set -> (main thread) switch_blob -> UI reload. This
-- script can load before the blob is in, so a refused attempt is retried for a few seconds instead of
-- being dropped (and each attempt checks the era again: a second switch cancels the first).
function MWX.ApplyWithRetry(attempt)
	attempt = attempt or 1
	local name = era()
	if name == "hmw" then return end

	local result = MWX.Apply()
	if type(result) == "string" and string.find(result, "not applied", 1, true) and attempt <= 6 then
		local token = (MWX.retry_token or 0) + 1
		MWX.retry_token = token
		-- v23 point 3: close the previous retry timer before the next one is added - two timers with
		-- the same id made LUI throw "Element has duplicate id mwx_era_presets_retry_timer" (and the era change
		-- callback failed). The id carries the token as well.
		if MWX.retry_timer ~= nil then
			pcall(function() MWX.retry_timer:close() end)
			MWX.retry_timer = nil
		end
		local timer = LUI.UITimer.new(500, "mwx_era_presets_retry", nil, true)
		timer.id = "mwx_era_presets_retry_timer_" .. token
		MWX.retry_timer = timer
		local root = Engine.GetLuiRoot()
		if root ~= nil then
			root:addElement(timer)
			root:registerEventHandler("mwx_era_presets_retry", function()
				if MWX.retry_token ~= token then return true end
				pcall(function() timer:close() end)
				if MWX.retry_timer == timer then MWX.retry_timer = nil end
				MWX.ApplyWithRetry(attempt + 1)
				return true
			end)
		end
	end
end

-- on every era change (MAIN's generated API), and once at load when the game starts in an era
if type(MWXEra) == "table" and type(MWXEra.OnChange) == "function" then
	pcall(function() MWXEra.OnChange(function() MWX.ApplyWithRetry(1) end) end)
end
if era() ~= "hmw" then
	pcall(function() MWX.ApplyWithRetry(1) end)
end
