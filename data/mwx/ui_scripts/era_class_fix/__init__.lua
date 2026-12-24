-- MWX: foreign guns leave the CLASS DATA before the spawn (v19 follow-up, Claude 24 Dec 20:40).
--
-- Why: the engine announces a class' weapons when it applies the loadout, and only for the weapons
-- it announced does it request the weapon's transient zones (the view model's materials, e.g.
-- mp_vm_ak47_base_tr, mp_viewarm_006_p_tr). A gun that the class never announced therefore renders
-- with the default material - the grey AK / red-white hands of the pictures. Replacing the gun in the
-- HAND after the spawn (mwx_era_loadout.gsc) cannot fix that; the class data has to carry the era's
-- gun before the spawn.
--
-- This script rewrites the ten custom classes in the FRONTEND, with the game's own writer
-- (Engine.SetPlayerData - the CAC uses the same call), so the engine saves them like a class the
-- player edited. It only touches a weapon that is a ref of another era and not one of this era's
-- guns; a class made in this era is never touched. It runs after the profile blob switch (same retry
-- as era_presets) and only when the memory belongs to the era the game runs as.
--
-- The in-match enforcement (mwx_era_loadout.gsc) stays as the net for classes changed during a
-- match and for LAN guests whose profile we never see.
if not Engine.InFrontend() or not Engine.IsMultiplayer() then
	return
end
if type(Engine.GetPlayerData) ~= "function" or type(Engine.SetPlayerData) ~= "function" then
	return
end
if CoD == nil or type(CoD.StatsGroup) ~= "table" then
	return
end

LUI.MWXEraClassFix = LUI.MWXEraClassFix or {}
local MWX = LUI.MWXEraClassFix

MWX.slots = 10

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

-- primary/secondary -> group name -> list of refs
local function gun_groups(data, side)
	local out = {}
	if data == nil or type(data.guns) ~= "table" or type(data.guns[side]) ~= "table" then return out end
	for group, list in pairs(data.guns[side]) do
		if type(list) == "table" and #list > 0 then out[group] = list end
	end
	return out
end

local function in_list(list, ref)
	for _, value in ipairs(list) do
		if value == ref then return true end
	end
	return false
end

-- the group a foreign ref belongs to, asked of every era we know (the refs are unique per gun)
local function group_of(ref, side)
	if type(MWXEra) ~= "table" or type(MWXEra.Era) ~= "function" then return nil end
	for _, name in ipairs({ "mwr", "mw2", "modes", "survival" }) do
		local groups = gun_groups(era_data(name), side)
		for group, list in pairs(groups) do
			if in_list(list, ref) then return group end
		end
	end
	return nil
end

-- the era's gun for a foreign ref: the same group first, else the era's default of that side
local function replacement_for(ref, side, data)
	local groups = gun_groups(data, side)
	local group = group_of(ref, side)
	if group ~= nil and groups[group] ~= nil then
		return groups[group][1], group
	end

	-- no group known: the era's first gun of the side, assault/pistol first
	local order = side == "primary" and { "assault", "smg", "lmg", "shotgun", "sniper", "marksman" }
		or { "pistol", "machine_pistol", "shotgun", "launcher" }
	for _, key in ipairs(order) do
		if groups[key] ~= nil then return groups[key][1], key end
	end
	for _, list in pairs(groups) do
		return list[1], "?"
	end
	return nil, nil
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

-- one weapon slot of one class: returns true when it was rewritten
local function fix_weapon(controller, group, slot, side, data, name, log)
	local index = side == "primary" and 0 or 1
	local weapon = get(controller, group, slot, { "weaponSetups", index, "weapon" })
	if not is_ref(weapon) then
		return false
	end

	local groups = gun_groups(data, side)
	for _, list in pairs(groups) do
		if in_list(list, weapon) then
			return false -- this era's own gun: never touched
		end
	end

	local replacement, why = replacement_for(weapon, side, data)
	if replacement == nil then
		return false
	end

	set(controller, group, slot, { "weaponSetups", index, "weapon" }, replacement)
	set(controller, group, slot, { "weaponSetups", index, "camo" }, "none")
	set(controller, group, slot, { "weaponSetups", index, "reticle" }, "none")
	set(controller, group, slot, { "weaponSetups", index, "kit", "attachKit" }, "none")
	set(controller, group, slot, { "weaponSetups", index, "kit", "furnitureKit" }, "none")

	log[#log + 1] = ("slot %d %s: %s -> %s (%s)"):format(slot, side, weapon, replacement, tostring(why))
	return true
end

function MWX.Apply()
	local name = era()
	if name == "hmw" then return "era hmw" end

	local ready, why = memory_is_this_era(name)
	if not ready then
		MWX.log = "not applied: " .. why
		print("mwx era: class data " .. MWX.log)
		return MWX.log
	end

	-- the presets own a slot whose primary is not an era gun (they write the whole class: guns,
	-- perks, equipment). They run first, so this script only fixes what they left - otherwise the
	-- single gun swap here would make the slot look "era-owned" and the preset would never be written.
	if type(LUI.MWXEraPresets) == "table" and type(LUI.MWXEraPresets.Apply) == "function" then
		local ok, result = pcall(LUI.MWXEraPresets.Apply)
		if ok and type(result) == "string" and string.find(result, "not applied", 1, true) then
			MWX.log = "not applied: presets not ready (" .. result .. ")"
			print("mwx era: class data " .. MWX.log)
			return MWX.log
		end
	end

	local data = era_data(name)
	if data == nil then
		return "no era data for " .. name
	end

	local group = CoD.StatsGroup.Ranked
	if group == nil then return "no ranked group" end

	local controller = 0
	local log = {}
	local changed = 0
	for slot = 0, MWX.slots - 1 do
		if fix_weapon(controller, group, slot, "primary", data, name, log) then changed = changed + 1 end
		if fix_weapon(controller, group, slot, "secondary", data, name, log) then changed = changed + 1 end
	end

	for _, line in ipairs(log) do
		print("mwx era: class " .. line)
	end

	MWX.log = ("era %s: %d weapon(s) rewritten in the class data"):format(name, changed)
	print("mwx era: " .. MWX.log)
	return MWX.log
end

function MWX.SelfTest()
	local name = "?"
	pcall(function() name = era() end)
	return "MWXEraClassFix era=" .. tostring(name) .. " last=" .. tostring(MWX.log)
end

-- the same retry as era_presets: the blob switch runs on the main thread after era::set, so this
-- script can load while the memory still belongs to the old era
function MWX.ApplyWithRetry(attempt)
	attempt = attempt or 1
	local name = era()
	if name == "hmw" then return end

	local result = MWX.Apply()
	if type(result) == "string" and string.find(result, "not applied", 1, true) and attempt <= 6 then
		local token = (MWX.retry_token or 0) + 1
		MWX.retry_token = token
		-- v23 point 3: close the previous retry timer before the next one is added - two timers with
		-- the same id made LUI throw "Element has duplicate id mwx_era_class_fix_retry_timer" (and the era change
		-- callback failed). The id carries the token as well.
		if MWX.retry_timer ~= nil then
			pcall(function() MWX.retry_timer:close() end)
			MWX.retry_timer = nil
		end
		local timer = LUI.UITimer.new(500, "mwx_era_class_fix_retry", nil, true)
		timer.id = "mwx_era_class_fix_retry_timer_" .. token
		MWX.retry_timer = timer
		local root = Engine.GetLuiRoot()
		if root ~= nil then
			root:addElement(timer)
			root:registerEventHandler("mwx_era_class_fix_retry", function()
				if MWX.retry_token ~= token then return true end
				pcall(function() timer:close() end)
				if MWX.retry_timer == timer then MWX.retry_timer = nil end
				MWX.ApplyWithRetry(attempt + 1)
				return true
			end)
		end
	end
end

if type(MWXEra) == "table" and type(MWXEra.OnChange) == "function" then
	pcall(function() MWXEra.OnChange(function() MWX.ApplyWithRetry(1) end) end)
end
if era() ~= "hmw" then
	pcall(function() MWX.ApplyWithRetry(1) end)
end
