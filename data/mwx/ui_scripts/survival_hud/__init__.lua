-- MWX survival HUD (24 Dec 2026, MODES): wave, enemies left, money, the between-waves timer and the
-- wave summary, per player (one per split-screen half), drawn from the dvars the
-- mode writes (mwx_surv_hud = "state|wave|total|enemies|timer|summary", mwx_surv_money_0/1).
--
-- Every step is inside pcall: a HUD that cannot be built must leave the stock HUD alone.
if Engine == nil or Engine.InFrontend == nil then return end

-- ui_scripts load once, in the frontend: the client installs the HUD when the mode runs (below).

local function update()
    local hud = Engine.GetDvarString("mwx_surv_hud")
    if hud == nil or hud == "" then return end

    local state, wave, total, enemies, timer, summary = string.match(hud, "^([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|(.*)$")
    if state == nil then return end

    local lines = {}

    if state == "wait" then
        lines[#lines + 1] = "SURVIVAL"
    elseif state == "break" then
        -- total 0 = endless (wave 16+), no "x / 15" any more
        local waveText = "WAVE " .. tostring(wave)

        if tostring(total) ~= "0" then
            waveText = waveText .. " / " .. tostring(total)
        end

        lines[#lines + 1] = waveText
        lines[#lines + 1] = "NEXT WAVE IN " .. tostring(timer)
    elseif state == "cleared" then
        lines[#lines + 1] = summary ~= "" and summary or "WAVE CLEARED"
    elseif state == "end" then
        lines[#lines + 1] = summary ~= "" and summary or "SURVIVAL OVER"
    else
        -- total 0 = endless (wave 16+), no "x / 15" any more
        if tostring(total) == "0" then
            lines[#lines + 1] = "WAVE " .. tostring(wave)
        else
            lines[#lines + 1] = "WAVE " .. tostring(wave) .. " / " .. tostring(total)
        end
        lines[#lines + 1] = "ENEMIES " .. tostring(enemies)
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
        topAnchor = true, top = 40, rightAnchor = true, right = -60, width = 420, height = 110,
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
    local enemies = line(30, 22, 0.85, 0.85, 0.85)
    local money = line(56, 26, 0.55, 0.95, 0.45)
    root:addElement(column)

    local shown = {}
    local function set(element, key, text)
        if shown[key] ~= text then
            shown[key] = text
            element:setText(text)
        end
    end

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
                set(enemies, "enemies", "")
                set(money, "money", "")
                return
            end

            local cash = Engine.GetDvarString("mwx_surv_money")
            -- the per-client dvar (setclientdvar) is the player's own money; the half index is the
            -- fallback for a single client with two halves
            if cash == nil or cash == "" then
                cash = Engine.GetDvarString("mwx_surv_money_" .. index)
            end
            set(wave, "wave", lines[1] or "")
            set(enemies, "enemies", lines[2] or "")
            set(money, "money", (cash ~= nil and cash ~= "") and ("$" .. cash) or "")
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
