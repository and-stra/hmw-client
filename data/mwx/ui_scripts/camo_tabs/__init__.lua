-- PT-FIX-3 item 5: make the CAC camo tabs filter by the category the camo data really has.
--
-- HMW's ui_scripts/mp/create_a_class/loadout_editor.lua defines the camo tabs by loot category
-- (CLASSIC=Gold, SOLID=LootDrop5, POLYATOMIC=ReflectiveSolid, ELEMENTAL=Elements, BONUS=Bonus) and
-- cacdetails.lua PopulateList filters with LUI.InventoryUtils.GetLootGuidForRef + Cac.ItemsForProdLevel.
-- HMW's camo refs (camo016..., gold, golddiamond, toxicwaste) are not in the loot table this install
-- loads, so GetLootGuidForRef returns "" and the Gold branch of the filter treats an empty GUID as
-- "show": every camo appeared in CLASSIC (the user's report). The statstable carries the category in
-- its last column (ref col 4 -> category col 66); the refs without a statstable row (golddiamond,
-- toxicwaste) are mapped here. A synthetic GUID "mwx_camo:<category>" is answered by the
-- ItemsForProdLevel wrapper, so the stock filter works unchanged.

local EXTRA = {
    golddiamond = "ReflectiveSolid",   -- Diamond belongs to the reflective tab
    toxicwaste = "Elements",           -- Toxic Waste belongs to the elemental tab
}

local function category_of(ref)
    if type(ref) ~= "string" or ref == "" then
        return nil
    end
    if EXTRA[ref] ~= nil then
        return EXTRA[ref]
    end
    local ok, value = pcall(function()
        return Engine.TableLookup("mp/statstable.csv", 4, ref, 66)
    end)
    if ok and type(value) == "string" and value ~= "" then
        return value
    end
    return nil
end

local function install()
    if LUI == nil or LUI.InventoryUtils == nil or type(LUI.InventoryUtils.GetLootGuidForRef) ~= "function" then
        return false
    end
    if not LUI.InventoryUtils.__mwx_camo_tabs then
        local base = LUI.InventoryUtils.GetLootGuidForRef
        LUI.InventoryUtils.GetLootGuidForRef = function(storage, ref, ...)
            local guid = base(storage, ref, ...)
            if guid == nil or guid == "" then
                local category = category_of(ref)
                if category ~= nil then
                    return "mwx_camo:" .. category
                end
            end
            return guid
        end
        LUI.InventoryUtils.__mwx_camo_tabs = true
    end
    if Cac ~= nil and type(Cac.ItemsForProdLevel) == "function" and not Cac.__mwx_camo_tabs then
        local base = Cac.ItemsForProdLevel
        Cac.ItemsForProdLevel = function(guid, category)
            if type(guid) == "string" and guid:sub(1, 9) == "mwx_camo:" then
                return guid == "mwx_camo:" .. tostring(category)
            end
            return base(guid, category)
        end
        Cac.__mwx_camo_tabs = true
    end
    return LUI.InventoryUtils.__mwx_camo_tabs and (Cac == nil or Cac.__mwx_camo_tabs == true)
end

install()

if LUI ~= nil and LUI.onmenuopen ~= nil then
    -- the globals may be rebuilt with the LUI (a vid_restart / frontend reload)
    for _, name in ipairs({ "CacMenu", "CacLoadoutEditorMenu", "CacDetails" }) do
        LUI.onmenuopen(name, function()
            install()
        end)
    end
end
