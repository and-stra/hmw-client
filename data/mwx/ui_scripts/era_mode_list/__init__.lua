-- Era mwr: the mode list of the era (item 2 of the MWR v3 order, tasks\ERA-CONTRACT.md).
--
-- The stock mode select builds its buttons from Cac.GetGameModeList(controller) and looks each ref
-- up in the gametype table (mpgamemodeselectmenu.dec.lua AddModeButtons), so the era's hidden modes
-- have to leave that list. HMW's menu layer reads Cac.GameModes.Data.<group>.List instead; both are
-- filtered here through MWXEraLists.ModeHidden (MODES' eras\modes.json).
--
-- In era hmw ModeHidden() is always false, so both lists are returned unchanged - today's behaviour.
if type(Cac) ~= "table" then
	return
end

local function hidden(mode)
	return type(MWXEraLists) == "table" and type(MWXEraLists.ModeHidden) == "function"
		and MWXEraLists.ModeHidden(mode)
end

-- the stock list: an array of gametype refs
if type(Cac.GetGameModeList) == "function" and not Cac.__mwx_era_mode_list then
	local base = Cac.GetGameModeList
	Cac.GetGameModeList = function(...)
		local ok, list = pcall(base, ...)
		if not ok or type(list) ~= "table" then
			return list
		end
		local kept = {}
		for i = 1, #list do
			local mode = list[i]
			if type(mode) ~= "string" or not hidden(mode) then
				kept[#kept + 1] = mode
			end
		end
		return kept
	end
	Cac.__mwx_era_mode_list = true
end

-- HMW's data table (Cac.GameModes.Data.<group>.List), same rule. The original list is kept so a
-- second run (LUI reload after an era switch) filters the unfiltered list, not the filtered one.
if type(Cac.GameModes) == "table" and type(Cac.GameModes.Data) == "table" then
	for group, data in pairs(Cac.GameModes.Data) do
		if type(data) == "table" and type(data.List) == "table" then
			if type(data.__mwx_era_original) ~= "table" then
				data.__mwx_era_original = {}
				for i = 1, #data.List do
					data.__mwx_era_original[i] = data.List[i]
				end
			end
			local kept = {}
			for i = 1, #data.__mwx_era_original do
				local mode = data.__mwx_era_original[i]
				if type(mode) ~= "string" or not hidden(mode) then
					kept[#kept + 1] = mode
				end
			end
			data.List = kept
		end
	end
end
