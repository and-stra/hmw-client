-- MWX: all ten custom class slots open in every era (REPLY-ERA-SHOTS-1 point E).
--
-- The menu shows one slot per class the profile has (`Cac.GetCustomClassCount`, the stock class menu);
-- a fresh era profile (v15: every era has its own) starts at rank 1, so slots 6-10 came up locked.
-- The user wants all ten open everywhere, so the count is raised to ten when it is lower. Ten is the
-- menu's own maximum (HMW draws ten slots) and below H1's class pick limit (13,
-- docs/subsystems/weapons/hmw-reference.md 2.5), so nothing is exceeded.
if not Engine.InFrontend() or not Engine.IsMultiplayer() then
	return
end
if Cac == nil or type(Cac.GetCustomClassCount) ~= "function" then
	return
end

if not Cac.__mwx_slots then
	local original = Cac.GetCustomClassCount
	Cac.GetCustomClassCount = function(...)
		local ok, count = pcall(original, ...)
		if not ok or type(count) ~= "number" then
			return 10
		end
		if count < 10 then
			return 10
		end
		return count
	end
	Cac.__mwx_slots = true
end
