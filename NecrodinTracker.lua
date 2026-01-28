local GHOST_NAME, GHOST_DUR, FEAST_DUR = "The Lost", 20, 10
local ICON_PATH = "Interface\\Icons\\Spell_Shadow_Haunting"
local FONT_PATH = "Fonts\\FRIZQT__.TTF"

-- WoW Quality Colors (for Percentages)
local Q_GREY, Q_WHITE, Q_GREEN, Q_BLUE, Q_EPIC, Q_LEG = "|cff9d9d9d", "|cffffffff", "|cff1eff00", "|cff0070dd", "|cffa335ee", "|cffff8000"
-- HUD Category Colors (Fixed)
local C_BLUE, C_YELLOW, C_PURPLE, C_CYAN, C_SCARLET, C_DGREEN, C_LPURPLE = "|cff00ccff", "|cffffff00", "|cffcc33ff", "|cff00ffff", "|cffff2400", "|cff228b22", "|cffda70d6"

-- 1. Helper: Quality Gradient Logic
local function GetQualityColor(current, target)
    if current == 0 then return Q_GREY end
    local ratio = current / target
    if ratio < 0.60 then return Q_GREY -- Way below (Poor)
    elseif ratio < 0.85 then return Q_GREEN -- Slightly below (Uncommon)
    elseif ratio <= 1.15 then return Q_BLUE -- Around Target (Rare)
    elseif ratio <= 1.40 then return Q_EPIC -- Slightly above (Epic)
    else return Q_LEG end -- Way above (Legendary)
end

-- 2. Create Main HUD Frame
local liveHUD = CreateFrame("Frame", "NT_LiveHUD", UIParent)
liveHUD:SetWidth(190); liveHUD:SetHeight(255); liveHUD:SetPoint("CENTER", 100, 0); liveHUD:SetMovable(true); liveHUD:SetClampedToScreen(true)
liveHUD:SetBackdrop({ bgFile = "Interface\\TutorialFrame\\TutorialFrameBackground", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", tile = true, tileSize = 16, edgeSize = 16, insets = { left = 4, right = 4, top = 4, bottom = 4 } })
liveHUD:SetBackdropColor(0.1, 0.1, 0.1, 0.9); liveHUD:SetBackdropBorderColor(0.4, 0.4, 0.4, 1)

local modeText = liveHUD:CreateFontString(nil, "OVERLAY"); modeText:SetFont(FONT_PATH, 11, "OUTLINE"); modeText:SetPoint("TOPLEFT", 12, -12); modeText:SetTextColor(1, 0.82, 0)
local timerText = liveHUD:CreateFontString(nil, "OVERLAY"); timerText:SetFont(FONT_PATH, 11, "OUTLINE"); timerText:SetPoint("TOPRIGHT", -12, -12); timerText:SetTextColor(1, 1, 1)
local liveText = liveHUD:CreateFontString(nil, "OVERLAY"); liveText:SetFont(FONT_PATH, 10, "OUTLINE"); liveText:SetPoint("TOPLEFT", 12, -35); liveText:SetJustifyH("LEFT")

-- 3. Drag Handle
local function CreateHandle(p) 
    local h = CreateFrame("Button", nil, p); h:SetAllPoints(p); h:SetFrameStrata("TOOLTIP")
    local tex = h:CreateTexture(nil, "OVERLAY"); tex:SetAllPoints(); tex:SetTexture(1, 1, 0, 0.3); h:Hide()
    h:RegisterForDrag("LeftButton"); h:SetScript("OnDragStart", function() this:GetParent():StartMoving() end)
    h:SetScript("OnDragStop", function() this:GetParent():StopMovingOrSizing(); NT_Settings.hx, NT_Settings.hy = liveHUD:GetPoint() end)
    return h 
end
liveHUD.drag = CreateHandle(liveHUD)

-- 4. Data Structures
local function NewData() 
    return { 
        meleeHits=0, misses=0, dsHits=0, dsMissed=0, ghostsSummoned=0, peak=0, combatSecs=0, feastUptime=0, ghostUptime=0, startTime=0,
        insom = {tot=0, full=0, half=0}, accord = {tot=0, full=0, half=0}, decay = {tot=0, full=0, half=0}, feast = {tot=0, full=0, half=0}
    } 
end
local NT_Current, NT_Total, NT_History = NewData(), NewData(), NewData()
local isCurrentlyInCombat, needsResetOnNextAction, viewMode = false, false, "Current"
local lastTick, feastActive, activeGhosts = 0, false, {}
local decayEchoCounter = 0 

-- 5. Hover Frame (Proc Details)
local hoverFrame = CreateFrame("Frame", nil, liveHUD)
hoverFrame:SetWidth(160); hoverFrame:SetHeight(85); hoverFrame:SetPoint("TOPLEFT", liveHUD, "TOPLEFT", 10, -85); hoverFrame:EnableMouse(true)
hoverFrame:SetScript("OnEnter", function()
    local d = (viewMode == "Overall") and NT_Total or (viewMode == "History" and NT_History or NT_Current)
    GameTooltip:SetOwner(this, "ANCHOR_RIGHT"); GameTooltip:SetText("|cff00ccffDetailed Proc Breakdown|r")
    local function AddLine(n, s, color)
        GameTooltip:AddDoubleLine(color..n.."|r", "|cff00ff00Attempts: "..s.tot.."|r")
        if s.tot > 0 then
            GameTooltip:AddDoubleLine("  Full Resists:", string.format("%d (%.1f%%)", s.full, (s.full/s.tot)*100), 1, 0.1, 0.1, 1, 0.1, 0.1)
            GameTooltip:AddDoubleLine("  Half Resists:", string.format("%d (%.1f%%)", s.half, (s.half/s.tot)*100), 1, 0.6, 0.1, 1, 0.6, 0.1)
        end
    end
    AddLine("Insomnius Ret.", d.insom, C_DGREEN); AddLine("Ancient Accord", d.accord, C_LPURPLE); AddLine("Decaying Flesh", d.decay, C_SCARLET); AddLine("Feast of Hakkar", d.feast, C_SCARLET)
    GameTooltip:Show()
end)
hoverFrame:SetScript("OnLeave", function() GameTooltip:Hide() end)

-- 6. HUD Update Logic
local function UpdateStats()
    local d = NT_Current; if viewMode == "Overall" then d = NT_Total elseif viewMode == "History" then d = NT_History end
    local cTime = d.combatSecs
    if isCurrentlyInCombat and viewMode ~= "History" and d.startTime and d.startTime > 0 then 
        local curFight = GetTime() - d.startTime
        cTime = (viewMode == "Overall") and (NT_Total.combatSecs + curFight) or curFight 
    end
    
    local gpm = (cTime > 0) and (d.ghostsSummoned / (cTime / 60)) or 0
    local gRatio = (d.dsHits > 0) and (d.ghostsSummoned / d.dsHits * 100) or 0
    local insRate = (d.dsHits > 0) and (d.insom.tot / d.dsHits * 100) or 0
    local accRate = (d.dsHits > 0) and (d.accord.tot / d.dsHits * 100) or 0
    local decRate = (d.dsHits > 0) and (d.decay.tot / d.dsHits * 100) or 0
    
    modeText:SetText(viewMode); timerText:SetText(string.format("%02d:%02d", math.floor(cTime/60), math.mod(cTime, 60)))
    
    liveText:SetText(string.format(
        "Melee Atks: %d | %sMisses: %d|r\n%sDS Hits: %d|r | %sDS Missed: %d|r\n%sSummoned: %d (%s%.1f%%|r)\n%sPeak: %d|r | %sGPM: %.1f|r\n\n%sInsomnius: %d (%s%.1f%%|r)\n%sAccord: %d (%s%.1f%%|r)\n%sDecay: %d (%s%.1f%%|r)\n%sFeast: %d|r\n---------------------------\n%sFoH: %.1f%%|r | %sGhost: %.1f%%|r", 
        d.meleeHits, C_BLUE, d.misses, 
        C_YELLOW, d.dsHits, C_BLUE, d.dsMissed, 
        C_PURPLE, d.ghostsSummoned, GetQualityColor(gRatio, 4), gRatio,
        C_CYAN, d.peak, C_CYAN, gpm,
        C_DGREEN, (d.insom.tot - d.insom.full), GetQualityColor(insRate, 7), insRate, 
        C_LPURPLE, (d.accord.tot - d.accord.full), GetQualityColor(accRate, 8), accRate, 
        C_SCARLET, (d.decay.tot - d.decay.full), GetQualityColor(decRate, 15), decRate, 
        C_SCARLET, (d.feast.tot - d.feast.full), 
        C_SCARLET, (cTime > 0 and d.feastUptime/cTime*100 or 0), C_PURPLE, (cTime > 0 and d.ghostUptime/cTime*100 or 0)
    ))
end

-- 7. Sniffer & Event Handling
local tracker = CreateFrame("Frame")
tracker:RegisterAllEvents(); tracker:SetScript("OnEvent", function()
    if event == "VARIABLES_LOADED" then 
        if not NT_Settings then NT_Settings = {hx=100, hy=0} end
        liveHUD:SetPoint("CENTER", NT_Settings.hx, NT_Settings.hy); UpdateStats()
    elseif event == "PLAYER_REGEN_DISABLED" then isCurrentlyInCombat = true; NT_Current.startTime = GetTime()
    elseif event == "PLAYER_REGEN_ENABLED" then
        local dur = GetTime() - NT_Current.startTime; NT_Current.combatSecs = dur; NT_Total.combatSecs = NT_Total.combatSecs + dur; isCurrentlyInCombat = false; needsResetOnNextAction = true; feastActive = false; decayEchoCounter = 0; activeGhosts = {}
    elseif arg1 then
        local msg = string.lower(arg1); local now = GetTime()
        if needsResetOnNextAction and not isCurrentlyInCombat then NT_Current = NewData(); needsResetOnNextAction = false end
        
        local isRes = string.find(msg, "resisted"); local isHit = string.find(msg, "hit") or string.find(msg, "crit")
        local isFullRes = isRes and not isHit; local isHalfRes = isRes and isHit
        local isAvoid = string.find(msg, "miss") or string.find(msg, "dodge") or string.find(msg, "parry") or string.find(msg, "parried")

        local function LogProc(s) 
            s.tot = s.tot+1; if isFullRes then s.full = s.full+1 elseif isHalfRes then s.half = s.half+1 end 
        end

        if string.find(msg, "decaying flesh") then
            if not (string.find(msg, "fades") or string.find(msg, "removed")) then
                decayEchoCounter = decayEchoCounter + 1
                if math.mod(decayEchoCounter, 2) == 1 then LogProc(NT_Current.decay); LogProc(NT_Total.decay) end
            else decayEchoCounter = 0 end
        elseif string.find(msg, "feast of hakkar") then
            if string.find(msg, "fades") or string.find(msg, "removed") then feastActive = false
            elseif string.find(msg, "afflicted") or string.find(msg, "gain") or isRes then
                LogProc(NT_Current.feast); LogProc(NT_Total.feast); if not isFullRes then feastActive = true end
            end
        elseif string.find(msg, "insomnius") then LogProc(NT_Current.insom); LogProc(NT_Total.insom)
        elseif string.find(msg, "ancient accord") then LogProc(NT_Current.accord); LogProc(NT_Total.accord)
        elseif string.find(msg, "divine strike") then
            if isHit then NT_Current.dsHits = NT_Current.dsHits + 1; NT_Total.dsHits = NT_Total.dsHits + 1
            elseif isAvoid or string.find(msg, "immune") or string.find(msg, "absorb") or isFullRes then
                NT_Current.dsMissed = NT_Current.dsMissed + 1; NT_Total.dsMissed = NT_Total.dsMissed + 1
            end
        elseif string.find(msg, "crusader strike") or string.find(msg, "holy strike") or string.find(msg, "judgement") then
            if isHit then NT_Current.meleeHits = NT_Current.meleeHits + 1; NT_Total.meleeHits = NT_Total.meleeHits + 1
            elseif isAvoid then NT_Current.misses = NT_Current.misses + 1; NT_Total.misses = NT_Total.misses + 1 end
        elseif event == "CHAT_MSG_COMBAT_SELF_MISSES" or (event == "CHAT_MSG_SPELL_SELF_DAMAGE" and isAvoid) then 
            NT_Current.misses = NT_Current.misses + 1; NT_Total.misses = NT_Total.misses + 1
        elseif event == "CHAT_MSG_COMBAT_SELF_HITS" and isHit then
            NT_Current.meleeHits = NT_Current.meleeHits + 1; NT_Total.meleeHits = NT_Total.meleeHits + 1
        elseif string.find(msg, "summon the lost") then 
            table.insert(activeGhosts, {expiry = now + GHOST_DUR})
            NT_Current.ghostsSummoned = NT_Current.ghostsSummoned + 1; NT_Total.ghostsSummoned = NT_Total.ghostsSummoned + 1
        end
    end
    UpdateStats()
end)

tracker:SetScript("OnUpdate", function()
    local now = GetTime(); local delta = (lastTick > 0) and (now - lastTick) or 0; lastTick = now
    if isCurrentlyInCombat then
        if feastActive then NT_Current.feastUptime = NT_Current.feastUptime + delta; NT_Total.feastUptime = NT_Total.feastUptime + delta end
        if table.getn(activeGhosts) > 0 then NT_Current.ghostUptime = NT_Current.ghostUptime + delta; NT_Total.ghostUptime = NT_Total.ghostUptime + delta end
    end
    for i = table.getn(activeGhosts), 1, -1 do if now > activeGhosts[i].expiry then table.remove(activeGhosts, i) end end
    local currentPeak = table.getn(activeGhosts)
    if currentPeak > NT_Current.peak then NT_Current.peak = currentPeak end
    if currentPeak > NT_Total.peak then NT_Total.peak = currentPeak end
    if isCurrentlyInCombat or liveHUD.drag:IsShown() then UpdateStats() end
end)

-- 8. Buttons
local btnTab = CreateFrame("Button", nil, liveHUD, "UIPanelButtonTemplate"); btnTab:SetWidth(45); btnTab:SetHeight(18); btnTab:SetPoint("BOTTOMLEFT", 10, 10); btnTab:SetText("Mode")
btnTab:SetScript("OnClick", function() if viewMode == "Current" then viewMode = "Overall" elseif viewMode == "Overall" then viewMode = "History" else viewMode = "Current" end; UpdateStats() end)
local btnSave = CreateFrame("Button", nil, liveHUD, "UIPanelButtonTemplate"); btnSave:SetWidth(45); btnSave:SetHeight(18); btnSave:SetPoint("LEFT", btnTab, "RIGHT", 2, 0); btnSave:SetText("Save")
btnSave:SetScript("OnClick", function() for k,v in pairs(NT_Current) do NT_History[k] = v end; DEFAULT_CHAT_FRAME:AddMessage("NT: Saved to History.") end)
local btnReset = CreateFrame("Button", nil, liveHUD, "UIPanelButtonTemplate"); btnReset:SetWidth(45); btnReset:SetHeight(18); btnReset:SetPoint("BOTTOMRIGHT", -10, 10); btnReset:SetText("Reset")
btnReset:SetScript("OnClick", function() if viewMode == "Overall" then NT_Total = NewData() elseif viewMode == "History" then NT_History = NewData() else NT_Current = NewData(); if isCurrentlyInCombat then NT_Current.startTime = GetTime() end end; UpdateStats() end)

-- 9. Minimap Button
local mm = CreateFrame("Button", "NT_MinimapButton", Minimap); mm:SetWidth(31); mm:SetHeight(31); mm:SetPoint("TOPLEFT", Minimap, "TOPLEFT", 10, -10); mm.tex = mm:CreateTexture(nil, "BACKGROUND"); mm.tex:SetTexture(ICON_PATH); mm.tex:SetWidth(20); mm.tex:SetHeight(20); mm.tex:SetPoint("CENTER", 0, 0); mm.border = mm:CreateTexture(nil, "OVERLAY"); mm.border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder"); mm.border:SetWidth(52); mm.border:SetHeight(52); mm.border:SetPoint("TOPLEFT", 0, 0)
mm.glow = mm:CreateTexture(nil, "OVERLAY"); mm.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border"); mm.glow:SetBlendMode("ADD"); mm.glow:SetAlpha(0.8); mm.glow:SetWidth(38); mm.glow:SetHeight(38); mm.glow:SetPoint("CENTER", 0, 0); mm.glow:Hide()
mm:SetScript("OnEnter", function() mm.glow:Show(); GameTooltip:SetOwner(this, "ANCHOR_LEFT"); GameTooltip:SetText("|cff9933ffNecrodin Tracker|r"); GameTooltip:AddLine("Left: HUD | Right: Lock/Unlock"); GameTooltip:Show() end)
mm:SetScript("OnLeave", function() mm.glow:Hide(); GameTooltip:Hide() end)
mm:RegisterForClicks("LeftButtonUp", "RightButtonUp"); mm:SetScript("OnClick", function() if arg1 == "LeftButton" then if liveHUD:IsShown() then liveHUD:Hide() else liveHUD:Show() end else if liveHUD.drag:IsShown() then liveHUD.drag:Hide() else liveHUD.drag:Show() end end end)

SLASH_NT1 = "/nt"; SlashCmdList["NT"] = function(msg) if msg == "posreset" then liveHUD:SetPoint("CENTER", 0, 0) else if liveHUD:IsShown() then liveHUD:Hide() else liveHUD:Show() end end end