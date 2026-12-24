-- MWX: all ten custom class slots open in every era, for both players (REPLY-ERA-SHOTS-1 E, v17 point 2).
--
-- The stock class list gates the slots itself: `Cac.IsCustomClassLocked(controller, loc, slot)` in
-- ui\lui\mp_menus\s1cacutils.dec.lua:7780 locks slot > 4 unless the player's prestige is high enough
-- (`Lobby.GetPlayerPrestigeLevel(controller) < slot - 4`), and the stock class table
-- (mp_hud\charselectmenu.dec.lua createClassTable) stops at the first locked slot. A fresh era profile
-- starts at prestige 0, so slots 6-10 came up locked (the picture). The user wants all ten open in
-- every era, so the gate answers "not locked" and the count is raised to ten.
if not Engine.InFrontend() or not Engine.IsMultiplayer() then
	return
end
if Cac == nil then
	return
end

if type(Cac.IsCustomClassLocked) == "function" and not Cac.__mwx_slots then
	-- keep the original reachable for a later, stricter rule per era
	Cac.__mwx_class_locked = Cac.IsCustomClassLocked
	Cac.IsCustomClassLocked = function(...)
		return false
	end
end

if type(Cac.GetCustomClassCount) == "function" and not Cac.__mwx_slot_count then
	local original = Cac.GetCustomClassCount
	Cac.GetCustomClassCount = function(...)
		local ok, count = pcall(original, ...)
		if not ok or type(count) ~= "number" or count < 10 then
			return 10
		end
		return count
	end
	Cac.__mwx_slot_count = true
end
