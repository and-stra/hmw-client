-- MWX: the private lobby's map picture (P15, PLAYTEST-20DEC).
--
-- HMW's LUI.MPLobbyMap (hmw_patch_common_mp, ui\lui\mp_menus\mplobbymap.lua) draws the map with
-- Lobby.GetMapImage() .. "_vote": a 512x128 (4:1) vote thumbnail. The card sizes itself from that
-- material, so the picture fits the card - but the vote art itself is the whole map squeezed into
-- 4:1, which is the "stretched" lobby picture the user saw on Vortex (mp_six_ss, one of our MW3
-- ports). Our ports set the arena's mapimage to the full loadscreen_mp_<map> (1280x720, 16:9, 20 Dec),
-- so the undistorted picture is available.
--
-- This wrapper keeps the stock behaviour for every map whose image is not a full map picture (the
-- stock MWR maps, a missing material) and for images that are not wider than 6:5, and otherwise draws
-- the full image at its own aspect ratio in the same card slot (the height stays the stock vote-card
-- height, the width follows the material; a 16:9 picture is therefore narrower than the 4:1 card,
-- which reads as a letterboxed picture instead of a squashed one).
--
-- Loaded like every mwx ui_script (data\mwx\ui_scripts\<name>\__init__.lua) after HMW's own.
-- SIDE v12 (24 Dec 2026): era mwr runs MWR's own stock menus and its own Create-a-Class. This patch
-- targets HMW's layer (HMW's CAC / class storage / lobby card) and must not touch the stock one.
-- era hmw and era mw2 are unchanged.
if type(MWXEra) == "table" and type(MWXEra.Name) == "function" then
    local ok, era_name = pcall(MWXEra.Name)
    if ok and era_name == "mwr" then return end
end

if not Engine.InFrontend() or not Engine.IsMultiplayer() then return end
if not LUI or not LUI.MPLobbyMap then return end
if type(LUI.MPLobbyMap.SetMapImage) ~= "function" then return end

local function material_size(material)
    if type(GetMaterialDimensions) ~= "function" then return nil, nil end
    local ok, w, h = pcall(GetMaterialDimensions, material)
    if not ok then return nil, nil end
    return tonumber(w), tonumber(h)
end

local function card_height()
    if LUI.MPLobbyMapVote ~= nil and tonumber(LUI.MPLobbyMapVote.Height) ~= nil then
        return tonumber(LUI.MPLobbyMapVote.Height)
    end
    return nil
end

local function install()
    local map = LUI.MPLobbyMap
    if map.mwx_p15 then return end
    map.mwx_p15 = true

    local original = map.SetMapImage
    map.SetMapImage = function(self, image)
        if type(image) ~= "string" or image == "" or self == nil or self.image == nil then
            return original(self, image)
        end
        -- Refresh runs on a 200 ms timer; the stock code skips the work when the picture did not
        -- change, and so do we (an animation state per refresh would churn the LUI pool).
        local vote_name = image .. "_vote"
        if self.image.materialName == image or self.image.materialName == vote_name then
            return
        end

        local material = RegisterMaterial(image)
        local w, h = material_size(material)
        local height = card_height()
        -- 6:5: the stock vote thumbnail (4:1) and a full map picture (16:9) pass, a small icon or the
        -- 1x1 default material (a mapimage that is in no zone) does not and keeps the stock path.
        if not w or not h or w <= 0 or h <= 0 or w / h < 1.2 or not height or height <= 0 then
            return original(self, image)
        end

        local width = height * w / h
        self:registerAnimationState("mwx_map_image", {
            leftAnchor = true,
            topAnchor = true,
            height = height,
            width = width
        })
        self:animateToState("mwx_map_image")
        self.image:registerAnimationState("mwx_map_image", {
            material = material
        })
        self.image:animateToState("mwx_map_image")
        self.image.materialName = image
    end
end

install()
