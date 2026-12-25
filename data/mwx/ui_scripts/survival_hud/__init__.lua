-- MWX survival HUD (24 Dec 2026, MODES; layout from the reference 25 Dec, SURVPORT).
--
-- The layout follows the reference's own HUD (h2-survival-mod: survival_ui\hud\score.lua,
-- wavesummary.lua, laststand.lua), adapted to H1's LUI: wave counter and wave time, enemies left
-- (singular/plural), the credits counter with its "+N" splash, the wave summary panel, the partner
-- down prompt and the armour line. The mode writes the state into dvars:
--   mwx_surv_hud        "state|wave|total|enemies|timer|summary|elapsed"
--   mwx_surv_money      this client's money (setclientdvar), fallback mwx_surv_money_<half>
--   mwx_surv_reward     this client's last wave reward (the splash)
--   mwx_surv_armor      this client's armour points (0 = none)
--   mwx_surv_partnerdown 1 while the partner is down
--
-- Every step is inside pcall: a HUD that cannot be built must leave the stock HUD alone.
if Engine == nil or Engine.InFrontend == nil then return end

local SPLASH_TICKS = 8     -- 8 x 250 ms: the "+$N" splash stays two seconds
local SUMMARY_TICKS = 20   -- 20 x 250 ms: the wave summary panel stays five seconds

-- the reference's own HUD phrases are localized strings; ours are keys the client registers
-- (gamemodes.cpp localized_strings::override). A key that is not registered falls back to the text.
local function L(key, fallback)
    local ok, value = pcall(function() return Engine.Localize("@" .. key) end)
    if ok and value ~= nil and value ~= "" and value ~= "@" .. key and value ~= key then
        return value
    end
    return fallback
end

local function update()
    local hud = Engine.GetDvarString("mwx_surv_hud")
    if hud == nil or hud == "" then return nil end

    local state, wave, total, enemies, timer, summary, elapsed =
        string.match(hud, "^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$")
    if state == nil then return nil end

    local lines = {}
    local endless = tostring(total) == "0"
    local waveword = L("MWX_SURV_WAVE_TITLE", "WAVE")

    if state == "wait" then
        lines.title = L("SURVIVAL", "SURVIVAL")
        lines.detail = L("MWX_SURV_GET_READY", "GET READY")
    elseif state == "break" then
        lines.title = endless and (waveword .. " " .. tostring(wave))
            or (waveword .. " " .. tostring(wave) .. " / " .. tostring(total))
        lines.detail = L("MWX_SURV_NEXT_WAVE", "NEXT WAVE IN") .. " " .. tostring(timer)
    elseif state == "cleared" then
        lines.title = waveword .. " " .. tostring(wave) .. " " .. L("MWX_SURV_CLEARED", "CLEARED")
        lines.detail = summary ~= "" and summary or ""
        lines.summary = true
    elseif state == "end" then
        lines.title = summary ~= "" and summary or L("MWX_SURV_OVER", "SURVIVAL OVER")
        lines.detail = ""
    else
        lines.title = endless and (waveword .. " " .. tostring(wave))
            or (waveword .. " " .. tostring(wave) .. " / " .. tostring(total))
        -- the reference's SO_SURVIVAL_ENEMY_LEFT / SO_SURVIVAL_ENEMIES_LEFT
        local left = tonumber(enemies) or 0
        if left == 1 then
            lines.detail = L("MWX_SURV_ENEMY_LEFT", "1 ENEMY LEFT")
        else
            lines.detail = tostring(left) .. " " .. L("MWX_SURV_ENEMIES_LEFT", "ENEMIES LEFT")
        end
        if tonumber(elapsed) ~= nil and tonumber(elapsed) > 0 then
            lines.clock = tostring(elapsed) .. " S"
        end
    end

    return lines
end

-- one HUD per LUI root: split screen has one root per half, so each half shows its own player's money
local function build_hud(index)
    local root = LUI.UIElement.new({
        topAnchor = true, bottomAnchor = true, leftAnchor = true, rightAnchor = true
    })
    root.id = "mwx_survival_hud"

    local column = LUI.UIElement.new({
        topAnchor = true, top = 40, rightAnchor = true, right = -60, width = 460, height = 150,
    })
    column.id = "mwx_survival_hud_column"

    local function line(top, height, r, g, b)
        local text = LUI.UIText.new({
            topAnchor = true, top = top, height = height, leftAnchor = true, rightAnchor = true,
            left = 0, right = 0,
            alignment = LUI.Alignment.Right,
            font = CoD.TextSettings.BodyFont.Font,
            color = { r = r, g = g, b = b }, alpha = 1,
        })
        text.id = "mwx_survival_hud_line_" .. top
        column:addElement(text)
        return text
    end

    local wave = line(0, 26, 1, 1, 1)
    local detail = line(30, 22, 0.85, 0.85, 0.85)
    local money = line(56, 26, 0.55, 0.95, 0.45)
    local splash = line(84, 20, 0.55, 0.95, 0.45)
    local armor = line(106, 20, 0.45, 0.7, 1.0)
    local partner = line(126, 20, 1.0, 0.35, 0.3)
    root:addElement(column)

    local shown = {}
    local function set(element, key, text)
        if shown[key] ~= text then
            shown[key] = text
            element:setText(text)
        end
    end

    local splash_left = 0
    local last_money = nil
    local summary_left = 0
    local last_reward = 0

    root:registerEventHandler("mwx_survival_tick", function(element, _)
        pcall(function()
            local lines = update()
            local visible = lines ~= nil and not Engine.InFrontend()

            -- the pause menu, the shop and the class menu own the screen while they are open
            pcall(function()
                local lui = LUI.roots[element.mwx_root_name]
                if visible and lui ~= nil and lui:AnyActiveMenusInStack() then visible = false end
            end)

            if not visible then
                set(wave, "wave", "")
                set(detail, "detail", "")
                set(money, "money", "")
                set(splash, "splash", "")
                set(armor, "armor", "")
                set(partner, "partner", "")
                return
            end

            local cash = Engine.GetDvarString("mwx_surv_money")
            -- the per-client dvar (setclientdvar) is the player's own money; the half index is the
            -- fallback for a single client with two halves
            if cash == nil or cash == "" then
                cash = Engine.GetDvarString("mwx_surv_money_" .. index)
            end

            local value = tonumber(cash)

            -- the reference's credit splash: "+N" for two seconds after the money went up
            if value ~= nil then
                if last_money ~= nil and value > last_money then
                    splash_left = SPLASH_TICKS
                    set(splash, "splash", "+$" .. tostring(value - last_money))
                end
                last_money = value
            end

            if splash_left > 0 then
                splash_left = splash_left - 1
                if splash_left == 0 then set(splash, "splash", "") end
            end

            -- the wave reward splash (the reference's wave summary: "+N" credits)
            local reward = tonumber(Engine.GetDvarString("mwx_surv_reward") or "0") or 0
            if reward > 0 and reward ~= last_reward then
                last_reward = reward
                summary_left = SUMMARY_TICKS
                set(splash, "splash", "+$" .. tostring(reward))
            end

            if summary_left > 0 then
                summary_left = summary_left - 1
                if summary_left == 0 then
                    set(splash, "splash", "")
                    last_reward = 0
                end
            end

            local armor_points = tonumber(Engine.GetDvarString("mwx_surv_armor") or "0") or 0
            local partner_down = Engine.GetDvarString("mwx_surv_partnerdown") == "1"

            set(wave, "wave", lines.title or "")
            set(detail, "detail", lines.detail or "")
            set(money, "money", (value ~= nil) and ("$" .. tostring(value)) or "")
            set(armor, "armor", armor_points > 0 and (L("MWX_SURV_ARMOUR", "ARMOUR") .. " " .. tostring(armor_points)) or "")
            set(partner, "partner", partner_down and L("MWX_SURV_PARTNER_DOWN", "PARTNER DOWN - REVIVE") or "")
        end)
    end)
    root:addElement(LUI.UITimer.new(250, "mwx_survival_tick", nil, false))

    return root
end

-- The client calls this once a second while the survival mode runs (gamemodes.cpp). The match HUD is
-- built before the mode's first line runs, so wrapping MPHud.initWidgets came too late for the
-- running match; the HUD therefore sits on the LUI root itself, and a root that lost it (a rebuilt
-- LUI) gets it again.
MWXSurvivalHud_Install = function()
    if LUI.roots == nil or Engine.InFrontend() then return end

    for name, lui in pairs(LUI.roots) do
        if lui.mwx_survival_hud == nil then
            local index = tonumber(string.match(tostring(name), "%d+") or "0") or 0
            local hud = build_hud(index)
            hud.mwx_root_name = name
            lui.mwx_survival_hud = hud
            lui:addElement(hud)
        end
    end

    MWXSurvivalHud_Installed = true
end
