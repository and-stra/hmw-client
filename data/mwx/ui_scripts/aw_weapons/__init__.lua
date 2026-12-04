-- Ported Advanced Warfare weapons: Create-a-Class glue (QUEUE-19 part 9: the crossbow).
--
-- The crossbow is a SNIPER now (weapon_sniper row, Primary/sniper group), so the normal
-- customweapons path in cac_weapons/__init__.lua lists it. Its attachment kits need one help:
-- HMW's Cac kit filter asks the weapon type for the ref, and an iw5_ ref has no HMW type, so the
-- CAC offered only "No attachment" although the def supports acog/reflex. ACOG is a sniper kit in
-- mp/attachkits.csv ("ast smg lmg snp"); the reflex kit's classes exclude snp, so it is not added.
--
-- No Engine calls at load time: this chunk runs while the LUI/zones are still loading, and an
-- engine call in that window is the 0xC0000005 at 0x1400BCB13 crash pattern (see the note in
-- gamemodes/__init__.lua). In a VM without the class menus (Cac absent) there is nothing to wrap;
-- return without touching any engine binding.
if Cac == nil then
    return
end

local CROSSBOW = "iw5_exocrossbow"
local OPTICS = { "acog" }

local function list_has(list, name)
    for i = 1, #list do
        if list[i][1] == name then
            return true
        end
    end
    return false
end

if type(Cac.GetValidAttachKits) == "function" then
    local base_get_valid_attach_kits = Cac.GetValidAttachKits
    Cac.GetValidAttachKits = function(controller, weaponName, storageCategory)
        local kits = base_get_valid_attach_kits(controller, weaponName, storageCategory)
        if weaponName == CROSSBOW then
            if type(kits) ~= "table" then
                kits = {}
            end
            for i = 1, #OPTICS do
                if not list_has(kits, OPTICS[i]) then
                    kits[#kits + 1] = { OPTICS[i], 0 }
                end
            end
        end
        return kits
    end
end
