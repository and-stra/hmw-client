-- Ported Advanced Warfare weapons: Create-a-Class glue (QUEUE-19 part 9: the crossbow).
--
-- The crossbow is a SNIPER now (weapon_sniper row, Primary/sniper group), so the normal
-- customweapons path in cac_weapons/__init__.lua lists it. Its attachment kits need one help:
-- HMW's Cac kit filter asks the weapon type for the ref, and the CAC builds the kit list from
-- mp/attachkits.csv (kit name + attach1..4 + the "Valid" weapon-class column). For the crossbow
-- that gives "none" and "acogh2" (the H1 ACOG kit; its attach1 is "acog", which the AW def
-- supports), so ACOG is already offered.
--
-- N36 (5 Dec): the third, blank row was OUR entry: this file appended the MW2 attachment name
-- "acog", which is not a kit name in attachkits.csv, so the row had no name and no icon. The def
-- also supports "reflex" (the red dot sight); its kit row is valid for ast/smg/lmg/sht/pst only,
-- so the class filter never offers it for a sniper. Add that one kit by name, exactly in the base
-- entry shape ({ kitName, 0 }). The crossbow's statstable attachment columns list the kit names
-- (acogh2, reflex), which is what getweaponattachmentarrayfromstats/isvalidattachment read.
--
-- No Engine calls at load time: this chunk runs while the LUI/zones are still loading, and an
-- engine call in that window is the 0xC0000005 at 0x1400BCB13 crash pattern (see the note in
-- gamemodes/__init__.lua). In a VM without the class menus (Cac absent) there is nothing to wrap;
-- return without touching any engine binding.
-- SIDE v12 (24 Dec 2026): era mwr runs MWR's own stock menus and its own Create-a-Class. This patch
-- targets HMW's layer (HMW's CAC / class storage / lobby card) and must not touch the stock one.
-- era hmw and era mw2 are unchanged.
if type(MWXEra) == "table" and type(MWXEra.Name) == "function" then
    local ok, era_name = pcall(MWXEra.Name)
    if ok and era_name == "mwr" then return end
end

if Cac == nil then
    return
end

local CROSSBOW = "iw5_exocrossbow"
-- kit names (mp/attachkits.csv column "attach kit name"), not attachment asset names: the ACOG
-- kit is "acogh2" and the base list already has it; only the red dot sight has to be added.
local OPTICS = { "reflex" }

local function list_has(list, name)
    for i = 1, #list do
        local item = list[i]
        local value = type(item) == "table" and item[1] or item
        if value == name then
            return true
        end
    end
    return false
end

if type(Cac.GetValidAttachKits) == "function" and not Cac.__mwx_aw_attach then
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
    Cac.__mwx_aw_attach = true
end
