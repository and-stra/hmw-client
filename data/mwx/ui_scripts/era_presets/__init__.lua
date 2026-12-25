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
--   * every value is read back after the write; what the profile did not take is named in the log;
--   * the writes go through the same Engine.SetPlayerData the CAC menu uses, into both class sets.
--   * C++ (era_classes.cpp) calls this when the era's profile IS in memory; nothing here runs by itself.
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

-- the two class sets of the profile: the ranked one is what PLAY ONLINE's Create a Class edits, the
-- private one is what every LAN / private match reads (see class_sync). An era owns both.
MWX.sets = {
	{ group = "Ranked", key = "customClasses" },
	{ group = "Private", key = "privateMatchCustomClasses" },
}

-- a kit is stored as its number in the kit table of the era
local function kit_id(ref)
	if type(ref) ~= "string" or ref == "" or ref == "none" then return 0 end
	for _, name in ipairs({ ref, (string.gsub(ref, "mwr$", "")) }) do
		local id = tonumber(Engine.TableLookup(AttachKitTable.File, AttachKitTable.Cols.Ref, name,
			AttachKitTable.Cols.Id))
		if id ~= nil then return id end
	end
	return 0
end

local function equipment_ref(ref)
	if type(ref) ~= "string" or string.sub(ref, -3) == "_mp" or string.sub(ref, 1, 10) == "specialty_" then
		return ref
	end
	return ref .. "_mp"
end

local function perk_ref(ref)
	return (ref == nil or ref == "none") and "specialty_null" or ref
end

local function get(controller, group, key, slot, field)
	local args = { controller, group, key, slot }
	for _, part in ipairs(field) do args[#args + 1] = part end
	local ok, value = pcall(Engine.GetPlayerData, unpack(args))
	if ok then return value end
	return nil
end

-- true only when the value really arrived (a name the profile does not know is dropped silently)
local function set(controller, group, key, slot, field, value)
	local args = { controller, group, key, slot }
	for _, part in ipairs(field) do args[#args + 1] = part end
	args[#args + 1] = value
	pcall(Engine.SetPlayerData, unpack(args))
	return get(controller, group, key, slot, field) == value
end

-- Called by C++ (era_classes.cpp, through era_class_fix) once the era's profile is in memory.
-- `fresh`: the profile was just made from era hmw's - every slot becomes a preset. Otherwise only a
-- slot whose primary is no gun of this era is replaced (a class made in this era is never touched).
function MWX.Apply(fresh)
	local name = era()
	if name == "hmw" then return "era hmw" end

	local data = era_data(name)
	if data == nil or type(data.presets) ~= "table" or #data.presets == 0 then
		return "no presets for " .. name
	end

	local controller = 0
	local guns = era_guns(data)
	local written, missed = 0, {}
	for _, target in ipairs(MWX.sets) do
		local group = CoD.StatsGroup[target.group]
		if group ~= nil and get(controller, group, target.key, 0, { "weaponSetups", 0, "weapon" }) ~= nil then
			for slot = 0, math.min(#data.presets, MWX.slots) - 1 do
				local preset = data.presets[slot + 1]
				local primary = get(controller, group, target.key, slot, { "weaponSetups", 0, "weapon" })
				if fresh or not is_ref(primary) or not guns[primary] then
					local values = {
						{ { "weaponSetups", 0, "weapon" }, preset.primary },
						{ { "weaponSetups", 0, "camo" }, preset.camo or "none" },
						{ { "weaponSetups", 0, "reticle" }, preset.reticle or "none" },
						{ { "weaponSetups", 0, "kit", "attachKit" }, kit_id(preset.primary_kit) },
						{ { "weaponSetups", 0, "kit", "furnitureKit" }, 0 },
						{ { "weaponSetups", 1, "weapon" }, preset.secondary },
						{ { "weaponSetups", 1, "camo" }, "none" },
						{ { "weaponSetups", 1, "reticle" }, "none" },
						{ { "weaponSetups", 1, "kit", "attachKit" }, kit_id(preset.secondary_kit) },
						{ { "weaponSetups", 1, "kit", "furnitureKit" }, 0 },
						{ { "equipment", 0 }, equipment_ref(preset.lethal) },
						{ { "equipment", 1 }, equipment_ref(preset.tactical) },
						{ { "perkSlots", 0 }, perk_ref(preset.perk1) },
						{ { "perkSlots", 1 }, perk_ref(preset.perk2) },
						{ { "perkSlots", 2 }, perk_ref(preset.perk3) },
						{ { "meleeWeapon" }, preset.deathstreak or "none" },
					}
					for _, entry in ipairs(values) do
						if entry[2] ~= nil and not set(controller, group, target.key, slot, entry[1], entry[2]) then
							missed[#missed + 1] = ("%s %d %s=%s"):format(target.group, slot,
								tostring(entry[1][#entry[1]]), tostring(entry[2]))
						end
					end
					written = written + 1
				end
			end
		end
	end

	MWX.log = ("era %s: %d slot(s) with its presets"):format(name, written)
	if #missed > 0 then MWX.log = MWX.log .. ", NOT taken: " .. table.concat(missed, "; ") end
	print("mwx era: " .. MWX.log)
	return MWX.log
end

function MWX.SelfTest()
	local name = "?"
	pcall(function() name = era() end)
	return "MWXEraPresets era=" .. tostring(name) .. " last=" .. tostring(MWX.log)
end
