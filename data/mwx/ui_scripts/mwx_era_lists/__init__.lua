-- Shared era list helper (tasks\ERA-CONTRACT.md).
--
-- One place that answers "which refs does the current era offer": the CAC (both HMW's menu layer
-- and the stock MWR menus), the camo tabs and the class editor all filter through it, so nobody
-- keeps a second copy of the lists. In era hmw Allowed() returns nil and every caller keeps today's
-- behaviour. The lists come from MWXEra.Data() (MAIN's loader joins data\mwx\eras\*.json); the
-- helper rebuilds them when the era name changes (the era switches at run time, no restart).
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

local function build()
	local ok, data = pcall(MWXEra.Data)
	if not ok or type(data) ~= "table" then
		return nil
	end
	local set = {}
	local function allow(list)
		if type(list) ~= "table" then
			return
		end
		for _, v in ipairs(list) do
			if type(v) == "string" then
				set[v] = true
			elseif type(v) == "table" then
				if type(v.ref) == "string" then
					set[v.ref] = true
				end
				-- guns{kills} entries in killstreaks
				if type(v[1]) == "string" then
					set[v[1]] = true
				end
			end
		end
	end
	if type(data.guns) == "table" then
		for _, group in pairs(data.guns) do
			if type(group) == "table" then
				for _, list in pairs(group) do
					allow(list)
				end
			end
		end
	end
	if type(data.attachments) == "table" then
		for _, list in pairs(data.attachments) do
			allow(list)
		end
	end
	allow(data.lethal)
	allow(data.tactical)
	allow(data.camos)
	allow(data.killstreaks)
	allow(data.deathstreaks)
	if type(data.perks) == "table" then
		for _, list in pairs(data.perks) do
			allow(list)
		end
	end
	if next(set) == nil then
		return nil
	end
	return set
end

-- nil in era hmw (or when no era data is loaded): callers then do exactly what they do today.
function MWXEraLists.Allowed()
	local name = era_name()
	if name == "hmw" then
		MWXEraLists.__set = nil
		MWXEraLists.__for = nil
		return nil
	end
	if MWXEraLists.__for ~= name then
		MWXEraLists.__for = name
		MWXEraLists.__set = build()
	end
	return MWXEraLists.__set
end

-- keeps the rows of a Cac list whose ref the era offers; the list itself is returned unchanged
-- when there is no era filter.
function MWXEraLists.Keep(list)
	local allowed = MWXEraLists.Allowed()
	if allowed == nil or type(list) ~= "table" then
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
