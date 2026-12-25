-- Shared era list helper (tasks\ERA-CONTRACT.md).
--
-- One place that answers "which refs does the current era offer": the CAC (HMW's menu layer and the
-- stock MWR menus), the camo tabs and the mode list all filter through it, so nobody keeps a second
-- copy of the lists. In era hmw every function answers nil/false and every caller keeps today's
-- behaviour. The lists come from MWXEra.Data() (MAIN's loader joins data\mwx\eras\*.json) and are
-- rebuilt when the era name changes - the era switches at run time, no restart.
if MWXEraLists == nil then
	MWXEraLists = {}
end

local function era_name()
	if type(MWXEra) ~= "table" or type(MWXEra.Name) ~= "function" then
		return "hmw"
	end
	local ok, name = pcall(MWXEra.Name)
	if ok and type(name) == "string" and name ~= "" then
		return name
	end
	return "hmw"
end

local function new_set()
	return {}
end

local function allow(set, list)
	if type(list) ~= "table" then
		return
	end
	for _, v in ipairs(list) do
		if type(v) == "string" then
			set[v] = true
		elseif type(v) == "table" then
			if type(v.ref) == "string" then
				set[v.ref] = true
			elseif type(v[1]) == "string" then
				set[v[1]] = true
			end
		end
	end
end

local function build()
	-- MWXEra.Data() is the whole joined table; the lists sit in the era's own part. (Until 25 Dec this
	-- read data.guns of the whole table - nil, so the filter never did anything.)
	local ok, data = pcall(MWXEra.Era, era_name())
	if not ok or type(data) ~= "table" then
		return nil
	end
	local sets = {weapons = new_set(), camos = new_set()}
	if type(data.guns) == "table" then
		for _, group in pairs(data.guns) do
			if type(group) == "table" then
				for _, list in pairs(group) do
					allow(sets.weapons, list)
				end
			end
		end
	end
	allow(sets.weapons, data.lethal)
	allow(sets.weapons, data.tactical)
	allow(sets.weapons, data.deathstreaks) -- HMW's death streak row is a "Melee" weapon
	-- the class stores equipment with the "_mp" of the perk table
	for _, list in ipairs({ data.lethal or {}, data.tactical or {} }) do
		for _, ref in ipairs(list) do
			if string.sub(ref, -3) ~= "_mp" then sets.weapons[ref .. "_mp"] = true end
		end
	end
	sets.weapons.none = true
	allow(sets.camos, data.camos)
	sets.camos.none = true

	-- the era's perk slots (1..3): a row the era does not list is dropped from the CAC
	sets.perks = {}
	if type(data.perks) == "table" then
		for slot = 1, 3 do
			local list = data.perks[tostring(slot)] or data.perks[slot]
			if type(list) == "table" then
				sets.perks[tostring(slot)] = new_set()
				allow(sets.perks[tostring(slot)], list)
				if sets.perks[tostring(slot)].specialty_gpsjammer then
					sets.perks[tostring(slot)].specialty_radarimmune = true -- UAV Jammer's name in a class
				end
				-- an unlocked pro version takes the place of its perk in the list
				for _, ref in ipairs(list) do
					local pro = type(data.perk_pro) == "table" and data.perk_pro[ref] or nil
					if type(pro) == "string" then sets.perks[tostring(slot)][pro] = true end
				end
			end
		end
	end
	sets.modes = {}
	if type(data.modes) == "table" then
		for mode, state in pairs(data.modes) do
			sets.modes[mode] = state
		end
	end
	if next(sets.weapons) == nil and next(sets.camos) == nil then
		return nil
	end
	return sets
end

-- nil in era hmw (or with no era data): callers then do exactly what they do today.
function MWXEraLists.Data()
	local name = era_name()
	if name == "hmw" then
		MWXEraLists.__sets = nil
		MWXEraLists.__for = nil
		return nil
	end
	if MWXEraLists.__for ~= name then
		MWXEraLists.__for = name
		MWXEraLists.__sets = build()
	end
	return MWXEraLists.__sets
end

-- Which set a CAC storage category answers from. Reticles, attachment kits and furniture kits are
-- not era content (every era shows the same ones), so they are never filtered.
local function set_for(sets, category)
	if type(category) ~= "string" then
		return nil
	end
	if category == "Primary" or category == "Secondary" or category == "Melee"
		or category == "Lethal" or category == "Tactical" or category == "Equipment"
		or category == "Offhand" or category == "SpecialGrenade" then
		return sets.weapons
	end
	if category == "Primary_Camo" or category == "Secondary_Camo" or category == "Camo" then
		return sets.camos
	end
	-- v25 (MAIN, era mwr CAC showed MW2's Bling/Quickdraw): the perk rows are a native list built
	-- from mp/perktable.csv, and the CAC asks for it with the SLOT as the storage category
	-- (cacloadouteditor.lua: storageCategory = "Perk_Slot1".."Perk_Slot3"). The era's perk table is
	-- the filter for them.
	if category == "Perk_Slot1" or category == "Perk_Slot2" or category == "Perk_Slot3" then
		return sets.perks and sets.perks[string.sub(category, -1)] or nil
	end
	return nil
end

-- keeps the rows of a Cac list whose ref the era offers; the list is returned unchanged when the
-- category is not era content or when there is no era filter.
function MWXEraLists.Keep(category, list)
	local sets = MWXEraLists.Data()
	if sets == nil or type(list) ~= "table" then
		return list
	end
	local allowed = set_for(sets, category)
	if allowed == nil or next(allowed) == nil then
		return list
	end
	local kept = {}
	for i = 1, #list do
		local item = list[i]
		local ref = type(item) == "table" and item[1] or item
		if type(ref) ~= "string" or ref == "" or allowed[ref] then
			kept[#kept + 1] = item
		end
	end
	return kept
end

-- v24 point 2: the rows of a CAC list in the era's own ORDER (MW2's M4A1, FAMAS, SCAR-H, TAR-21 ...).
-- The engine's table order is HMW's; the era's gun lists are the original order (reports\ERA\mw2.tsv).
-- The index is flat over primary then secondary, so a list of one class keeps that class's order.
local SIDE_ORDER = {
	primary = { "assault", "smg", "lmg", "sniper", "shotgun", "marksman", "launcher", "special" },
	secondary = { "shotgun", "machine_pistol", "pistol", "launcher", "special", "melee" },
}

local function flat_index()
	local name = era_name()
	if name == "hmw" then return nil end
	if MWXEraLists.__order_for == name then return MWXEraLists.__order end

	local ok, data = pcall(MWXEra.Era, name)
	if not ok or type(data) ~= "table" or type(data.guns) ~= "table" then
		return nil
	end

	local index, position = {}, 0
	for _, side in ipairs({ "primary", "secondary" }) do
		local groups = data.guns[side]
		if type(groups) == "table" then
			for _, group in ipairs(SIDE_ORDER[side]) do
				local refs = groups[group]
				if type(refs) == "table" then
					for _, ref in ipairs(refs) do
						position = position + 1
						if type(ref) == "string" and index[ref] == nil then
							index[ref] = position
						end
					end
				end
			end
		end
	end

	MWXEraLists.__order_for = name
	MWXEraLists.__order = next(index) ~= nil and index or nil
	return MWXEraLists.__order
end

-- the same list, in the era's order; unchanged when there is no era order for these refs
function MWXEraLists.Order(category, list)
	if type(list) ~= "table" or #list < 2 then return list end
	local index = flat_index()
	if index == nil then return list end

	-- only gun lists have an order here; camos, perks and equipment keep theirs ("none" first)
	local ordered = {}
	for i = 1, #list do
		ordered[i] = list[i]
		local ref = type(list[i]) == "table" and list[i][1] or list[i]
		if type(ref) ~= "string" or index[ref] == nil then return list end
	end
	table.sort(ordered, function(a, b)
		local ra = type(a) == "table" and a[1] or a
		local rb = type(b) == "table" and b[1] or b
		local ia = type(ra) == "string" and index[ra] or nil
		local ib = type(rb) == "string" and index[rb] or nil
		if ia ~= nil and ib ~= nil then return ia < ib end
		if ia ~= nil then return true end
		if ib ~= nil then return false end
		return tostring(ra) < tostring(rb)
	end)
	return ordered
end

-- "hidden" when the era's mode table says so (MODES' eras\modes.json); every mode is visible in
-- era hmw and when the table has no row for it.
function MWXEraLists.ModeHidden(mode)
	local sets = MWXEraLists.Data()
	if sets == nil or type(sets.modes) ~= "table" or type(mode) ~= "string" then
		return false
	end
	return sets.modes[mode] == "hidden"
end
