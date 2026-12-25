-- MWX era CAC: Create a Class shows the current era's content and nothing else (NIGHT 25 Dec).
--
-- Both Create-a-Class menus (MWR's stock one in era mwr, HMW's in era mw2) read their rows from
-- Cac.Weapons[<storage category>][<weapon class>], a list of { ref, 0 }, and from the tab index
-- Cac.Weapons[<category>][1..n] (named by .Keys). In another era than hmw this script BUILDS those
-- lists from the era's data (data\mwx\eras\<era>.json) - the era's content in the era's order. Building
-- instead of removing rows matters: era mwr offers guns that HMW's lists do not have at all (h1_ak47,
-- h1_m4, h1_usp ...).
--
-- The menu Lua starts fresh at every era switch, so nothing has to be put back; era hmw never gets
-- past the first check.
if not Engine.InFrontend() or not Engine.IsMultiplayer() then
	return
end
if LUI == nil or type(Cac) ~= "table" or type(Cac.Weapons) ~= "table" then
	return
end

LUI.MWXEraCac = LUI.MWXEraCac or {}
local MWX = LUI.MWXEraCac
MWX.log = "not run"

local era = type(MWXEra) == "table" and MWXEra.Name() or "hmw"
if era == "hmw" then
	MWX.log = "era hmw: HMW's lists"
end

local data = era ~= "hmw" and MWXEra.Era(era) or nil

-- the era json names equipment by weapon ("h2_semtex"), the class stores the perk table's ref
local function equipment_ref(ref)
	if string.sub(ref, -3) == "_mp" or string.sub(ref, 1, 10) == "specialty_" then return ref end
	return ref .. "_mp"
end

-- MWR's UAV Jammer: the script perk is specialty_gpsjammer, the class stores the table's own name
local function perk_ref(ref)
	return ref == "specialty_gpsjammer" and "specialty_radarimmune" or ref
end

local function rows(refs, first, convert)
	local list, seen = {}, {}
	local function add(ref)
		if type(ref) == "table" then ref = ref.ref end
		if type(ref) ~= "string" then return end
		if convert ~= nil then ref = convert(ref) end
		if not seen[ref] then
			seen[ref] = true
			list[#list + 1] = { ref, 0 }
		end
	end
	if first ~= nil then add(first) end
	for _, ref in ipairs(refs or {}) do add(ref) end
	return list
end

-- one list, in its class and in the tab that shows it
local function put(category, class, list)
	local group = Cac.Weapons[category]
	if type(group) ~= "table" then return end
	group[class] = list
	for index, name in pairs(group.Keys or {}) do
		if name == class then group[index] = list end
	end
	MWX.rows = (MWX.rows or 0) + #list
end

-- the tabs of a category without rows go (from the end, so the numbers stay 1..n)
local function drop_empty_tabs(category)
	local group = Cac.Weapons[category]
	local keys = type(group) == "table" and group.Keys or nil
	if keys == nil then return end
	for index = #keys, 1, -1 do
		local list = group[index]
		if type(list) ~= "table" or #list == 0 then
			for i = index, #keys do
				keys[i] = keys[i + 1]
				group[i] = group[i + 1]
			end
		end
	end
	if type(group.Indices) == "table" then
		for index, name in ipairs(keys) do group.Indices[name] = index end
	end
end

function MWX.Apply()
	if data == nil then return MWX.log end
	MWX.rows = 0

	local primary, secondary = data.guns.primary or {}, data.guns.secondary or {}
	put("Primary", "weapon_assault", rows(primary.assault))
	put("Primary", "weapon_smg", rows(primary.smg))
	put("Primary", "weapon_heavy", rows(primary.lmg))
	put("Primary", "weapon_shotgun", rows(primary.shotgun))
	put("Primary", "weapon_sniper", rows(primary.sniper))
	put("Secondary", "weapon_pistol", rows(secondary.pistol))

	if era == "mwr" then
		-- MWR carries the RPG as a perk and the melee weapons in their own slot
		put("Melee", "weapon_melee", rows(secondary.melee, "none"))
	else
		put("Secondary", "weapon_secondary_machine_pistol", rows(secondary.machine_pistol))
		put("Secondary", "weapon_secondary_shotgun", rows(secondary.shotgun))
		put("Secondary", "weapon_projectile", rows(secondary.launcher))
		put("Secondary", "weapon_melee", rows(secondary.melee))
		-- HMW's CAC keeps the death streak in the melee slot
		put("Melee", "weapon_melee", rows(data.deathstreaks))
	end
	drop_empty_tabs("Primary")
	drop_empty_tabs("Secondary")

	local lethal = rows(data.lethal, nil, equipment_ref)
	local tactical = rows(data.tactical, nil, equipment_ref)
	-- the match gives the tactical insertion from the lethal slot (HMW's perk table says so too)
	for i = #tactical, 1, -1 do
		if tactical[i][1] == "specialty_tacticalinsertion" then
			lethal[#lethal + 1] = table.remove(tactical, i)
		end
	end
	put("Lethal", "equipment_lethal", lethal)
	put("Tactical", "equipment_tactical", tactical)
	put("Equipment", "equipment_lethal", lethal)
	put("Equipment", "equipment_tactical", tactical)
	for slot = 1, 3 do
		put("Perk_Slot" .. slot, "perk", rows(data.perks[tostring(slot)], nil, perk_ref))
	end

	for _, side in ipairs({ "Primary", "Secondary" }) do
		put(side .. "_Camo", "camo", rows(data.camos, "none"))
		if era == "mw2" then
			put(side .. "_Reticle", "reticle", rows({}, "none")) -- MW2 has no reticles to pick
		end
	end

	put("Streak", "streak", rows(data.killstreaks))
	if type(Cac.Weapons.Primary.streak) == "table" then
		Cac.Weapons.Primary.streak = Cac.Weapons.Streak.streak
	end

	MWX.log = ("era %s: %d rows"):format(era, MWX.rows)
	return MWX.log
end

if data ~= nil then
	print("mwx era: Create a Class, " .. MWX.Apply())

	-- MW2 has no reticles: the row goes, not only its content
	if era == "mw2" and type(Cac.DoesAttachKitAllowReticles) == "function" then
		Cac.DoesAttachKitAllowReticles = function() return false end
	end

	-- MWR's weapon kits (Reactive, Lawman ...) are depot models. The match script of this client reads the
	-- kit slot as a second attachment, so a picked kit would put a wrong attachment on the gun.
	if era == "mwr" then
		Cac.GetValidFurnitureKits = function() return { { "none", 0 } } end
	end

	-- the attachments of a gun: only kits that the era lists for it ("none" always stays)
	local allowed = data.attachments
	local kits = Cac.GetValidAttachKits
	if type(kits) == "function" and type(allowed) == "table" then
		Cac.GetValidAttachKits = function(controller, weapon, ...)
			local list = kits(controller, weapon, ...)
			local names = type(weapon) == "string" and allowed[weapon] or nil
			if type(list) ~= "table" or type(names) ~= "table" then return list end
			local set = { none = true }
			for _, name in ipairs(names) do
				set[name] = true
				-- MWR's kit table calls the kit "reflex", the attachment is "reflexmwr"
				if string.sub(name, -3) == "mwr" then set[string.sub(name, 1, -4)] = true end
			end
			local kept = {}
			for _, item in ipairs(list) do
				if set[item[1]] then kept[#kept + 1] = item end
			end
			return kept
		end
	end
end

function MWX.SelfTest()
	return "MWXEraCac era=" .. era .. " last=" .. tostring(MWX.log)
end
