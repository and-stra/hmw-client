-- MWX survival HUD (24 Dec 2026, MODES): wave, enemies left, money, the between-waves timer and the
-- wave summary, per player (left half = player 1, right half = player 2), drawn from the dvars the
-- mode writes (mwx_surv_hud = "state|wave|total|enemies|timer|summary", mwx_surv_money_0/1).
--
-- HMW extends the in-game HUD by wrapping LUI.mp_hud.MPHud.initWidgets (ui_scripts/mp/hud/mp_hud.lua
-- does the same for its killstreak widgets); this module does exactly that and nothing else. Every
-- step is inside pcall: a HUD that cannot be built must leave the stock HUD alone, never break it.
if Engine == nil or Engine.InFrontend == nil then return end

-- ui_scripts load ONCE, in the frontend: the HUD module of the game (LUI.mp_hud.MPHud) does not exist
-- yet, so nothing is required at load. The client calls MWXSurvivalHud_Install() when the survival mode
-- is running (ui_scripting::eval from gamemodes.cpp), and that installs the widget wrapper.

local function build_text(left, top, width, alignment)
    return LUI.UIText.new({
        leftAnchor = (alignment == "left"),
        rightAnchor = (alignment == "right"),
        topAnchor = true,
        left = left,
        right = left,
        top = top,
        width = width,
        height = 22,
        alignment = (alignment == "left") and LUI.Alignment.Left or LUI.Alignment.Right,
        color = Colors.white,
        font = CoD.TextSettings.BodyFont.Font,
    })
end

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

        lines[#lines + 1] = waveText .. "  NEXT IN " .. tostring(timer)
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

local function build_hud()
    local root = LUI.UIElement.new({
        topAnchor = true, bottomAnchor = true, leftAnchor = true, rightAnchor = true
    })
    root.id = "mwx_survival_hud"

    local columns = {}

    for player = 0, 1 do
        local column = LUI.UIVerticalList.new({
            topAnchor = true, top = 90,
            leftAnchor = (player == 0), rightAnchor = (player == 1),
            left = (player == 0) and 40 or -400,
            right = (player == 0) and 400 or -40,
            width = 360,
            spacing = 2,
            alignment = (player == 0) and LUI.Alignment.Left or LUI.Alignment.Right,
        })
        column.id = "mwx_survival_hud_" .. player

        local waveText = build_text(0, 0, 360, (player == 0) and "left" or "right")
        local moneyText = build_text(0, 0, 360, (player == 0) and "left" or "right")
        local timerText = build_text(0, 0, 360, (player == 0) and "left" or "right")

        column:addElement(waveText)
        column:addElement(moneyText)
        column:addElement(timerText)

        column.texts = { waveText, moneyText, timerText }
        columns[player] = column
        root:addElement(column)
    end

    -- one tick for the whole HUD
    root:registerEventHandler("mwx_survival_tick", function(element, _)
        pcall(function()
            local lines = update()

            for player = 0, 1 do
                local column = columns[player]
                if column == nil then return end

                local money = Engine.GetDvarString("mwx_surv_money_" .. player)
                local text = (lines ~= nil and lines[1]) or ""
                local text2 = (lines ~= nil and lines[2]) or ""

                column.texts[1]:setText(text)
                column.texts[2]:setText(text2)

                if money ~= nil and money ~= "" then
                    column.texts[3]:setText("$" .. tostring(money))
                else
                    column.texts[3]:setText("")
                end
            end
        end)
    end)
    root:addElement(LUI.UITimer.new(250, "mwx_survival_tick", nil, true))

    return root
end

-- LUI module tables forbid new members ("Tried to create module variable"): the install flag is a
-- module-local, not a field on MPHud (MODES, lane 2)
local installed = false

MWXSurvivalHud_Install = function()
    local ok, MPHud = pcall(function()
        return luiglobals.require("LUI.mp_hud.MPHud")
    end)

    if not ok or type(MPHud) ~= "table" or type(MPHud.initWidgets) ~= "function" then
        if type(mwx_trace) == "function" then mwx_trace("survival_hud: no MPHud") end
        return
    end

    if installed then return end
    installed = true

    local original = MPHud.initWidgets
    MPHud.initWidgets = function(hud, ...)
        original(hud, ...)

        pcall(function()
            if hud ~= nil then
                MPHud.addWidget(hud, build_hud(), {})
            end
        end)
    end

    MWXSurvivalHud_Installed = true
end
