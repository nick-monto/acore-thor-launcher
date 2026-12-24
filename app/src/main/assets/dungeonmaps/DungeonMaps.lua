-- DungeonMaps - client half of mod-dungeon-maps.
--
-- The map items borrow a stock Hearthstone-cast spell so the client plays the
-- cast bar and animation without a client Spell.dbc patch. That makes the
-- default tooltip render the stock Hearthstone spell text. This add-on rebuilds
-- the item tooltip for the module's items with their real use line and
-- description, and shows rolled modifiers, the run timer, and the boss tracker.

local Data = DungeonMapsData
if type(Data) ~= "table" or type(Data.items) ~= "table" then
    DEFAULT_CHAT_FRAME:AddMessage("|cffff5050DungeonMaps|r data file is missing.")
    return
end

local function ItemEntry(tooltip)
    local _, link = tooltip:GetItem()
    if not link then
        return nil, nil
    end
    local id = link:match("|Hitem:(%d+):") or link:match("item:(%d+):")
    return id and tonumber(id), link
end

local function RestoreIcon(iconName, texture)
    local icon = _G[iconName]
    if not icon or not texture then
        return
    end
    icon:SetTexture(texture)
    icon:Show()
end

local function RebuildTooltip(tooltip, link, item)
    local tooltipName = tooltip:GetName()
    local iconName = tooltipName and (tooltipName .. "Icon") or nil
    local icon = iconName and _G[iconName]
    local iconTexture = icon and icon.GetTexture and icon:GetTexture()
    local iconWasShown = icon and icon.IsShown and icon:IsShown()

    local itemName, _, quality = GetItemInfo(link)
    local oldName = tooltip:GetItem()

    tooltip:ClearLines()
    if iconWasShown then
        RestoreIcon(iconName, iconTexture)
    end

    local r, g, b = 1, 1, 1
    if quality and GetItemQualityColor then
        r, g, b = GetItemQualityColor(quality)
    end
    tooltip:AddLine(item.name or itemName or oldName or "", r, g, b)
    tooltip:AddLine(" ")
    if item.use then
        tooltip:AddLine(item.use, 1, 1, 1, true)
    end
    if item.description then
        tooltip:AddLine(item.description, 1, 1, 1, true)
    end
    if item.use == "Use: Dungeon Map" then
        tooltip:AddLine("Modifiers and the cursed option are chosen when the map is used.", 1, 1, 1, true)
    end
    if item.extraLines then
        for _, line in ipairs(item.extraLines) do
            if type(line) == "table" then
                tooltip:AddLine(line.text or "", 1, 1, 1, true)
            elseif type(line) == "string" then
                tooltip:AddLine(line, 1, 1, 1, true)
            end
        end
    end
    tooltip:Show()
end

local function HookTooltip(tooltip)
    if not tooltip or not tooltip.HookScript then
        return
    end
    tooltip:HookScript("OnTooltipSetItem", function(self)
        local entry, link = ItemEntry(self)
        local item = entry and Data.items[entry]
        if not item then
            return
        end
        RebuildTooltip(self, link, item)
    end)
end

HookTooltip(GameTooltip)
HookTooltip(ItemRefTooltip)

 local ADDON_PREFIX = "DMAP"

 local trackerFrame
 local trackerLines = {}
 local trackerState = {
     title = "Dungeon Map",
     progress = "",
     bosses = {},
     modifiers = {},
     elapsed = nil,
     timerStartedAt = nil,
     perfect = true,
     par = nil,
 }

 local function SplitTabs(text)
     local parts = {}
     for part in string.gmatch(text .. "\t", "(.-)\t") do
         table.insert(parts, part)
     end
     return parts
 end

 local function FormatTime(seconds)
     seconds = math.max(0, math.floor(tonumber(seconds) or 0))
     return string.format("%02d:%02d", math.floor(seconds / 60), seconds % 60)
 end

 local function RenderTracker()
     if not trackerFrame then
         return
     end

     local frame = trackerFrame
     local progress = trackerState.progress or ""
     if progress ~= "" then
         frame.title:SetText((trackerState.title or "Dungeon Map") .. " (" .. progress .. ")")
     else
         frame.title:SetText(trackerState.title or "Dungeon Map")
     end

     local lines = {}
     if trackerState.elapsed ~= nil then
         local elapsed = trackerState.elapsed
         if trackerState.timerStartedAt then
             elapsed = math.max(0, math.floor(GetTime() - trackerState.timerStartedAt))
         end
         local status = FormatTime(elapsed)
         if trackerState.perfect then
             status = status .. "  Perfect Run"
         else
             status = status .. "  No perfect"
         end
         lines[#lines + 1] = "|cffd8c080" .. status .. "|r"
     end
     for _, modifier in ipairs(trackerState.modifiers or {}) do
         lines[#lines + 1] = "|cff8080ff" .. modifier .. "|r"
     end
     for _, boss in ipairs(trackerState.bosses or {}) do
         if boss.done then
             lines[#lines + 1] = "|cff00ff00[X]|r " .. boss.name
         else
             lines[#lines + 1] = "|cffffffff[ ]|r " .. boss.name
         end
     end

     for i = 1, #lines do
         local line = trackerLines[i]
         if not line then
             line = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
             line:SetWidth(230)
             line:SetJustifyH("LEFT")
             trackerLines[i] = line
         end
         line:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -28 - (i - 1) * 16)
         line:SetText(lines[i])
         line:Show()
     end
     for i = #lines + 1, #trackerLines do
         trackerLines[i]:Hide()
     end

     frame:SetHeight(36 + math.max(#lines, 1) * 16)
 end

 local function CreateTrackerFrame()
     if trackerFrame then
         return trackerFrame
     end

     trackerFrame = CreateFrame("Frame", "DungeonMapsTrackerFrame", UIParent)
     trackerFrame:SetWidth(250)
    trackerFrame:SetHeight(60)
    if Minimap then
        trackerFrame:SetPoint("TOPRIGHT", Minimap, "TOPLEFT", -8, 0)
    else
        trackerFrame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -30, -120)
    end
    trackerFrame:SetClampedToScreen(true)
    trackerFrame:SetMovable(true)
    trackerFrame:EnableMouse(true)
    trackerFrame:RegisterForDrag("LeftButton")
    trackerFrame:SetScript("OnDragStart", function(self)
        self:StartMoving()
    end)
    trackerFrame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
    end)
    trackerFrame:SetFrameStrata("MEDIUM")
    trackerFrame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true,
        tileSize = 16,
        edgeSize = 16,
        insets = { left = 6, right = 6, top = 6, bottom = 6 },
    })
    trackerFrame:SetBackdropColor(0, 0, 0, 0.65)

    trackerFrame.title = trackerFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    trackerFrame.title:SetPoint("TOPLEFT", trackerFrame, "TOPLEFT", 10, -8)
    trackerFrame.title:SetWidth(230)
    trackerFrame.title:SetJustifyH("LEFT")
     trackerFrame.title:SetText("")
     trackerFrame:SetScript("OnUpdate", function(self)
         if not trackerState.timerStartedAt or not self:IsShown() then
             return
         end
         local elapsed = math.max(0, math.floor(GetTime() - trackerState.timerStartedAt))
         if elapsed ~= self.lastSecond then
             self.lastSecond = elapsed
             RenderTracker()
         end
     end)

     trackerFrame:Hide()
     return trackerFrame
 end

 local function ResetTrackerState()
     trackerState.title = "Dungeon Map"
     trackerState.progress = ""
     trackerState.bosses = {}
     trackerState.modifiers = {}
     trackerState.elapsed = nil
     trackerState.timerStartedAt = nil
     trackerState.perfect = true
     trackerState.par = nil
 end

 local function HideTracker()
     if trackerFrame then
         trackerFrame:Hide()
     end
 end

 local function UpdateTracker(payload)
     local parts = SplitTabs(payload)
     if #parts < 3 or parts[1] ~= "tracker" then
         return
     end

    trackerState.title = parts[2] or "Dungeon Map"
    trackerState.progress = parts[3] or ""
    trackerState.bosses = {}
    for i = 4, #parts do
         local name, state = parts[i]:match("^(.-)|([01])$")
         if name then
             table.insert(trackerState.bosses, { name = name, done = state == "1" })
         end
     end
     CreateTrackerFrame()
     RenderTracker()
     trackerFrame:Show()
 end

 local function UpdateModifiers(payload)
     local parts = SplitTabs(payload)
     if parts[1] ~= "mods" then
         return
     end

     trackerState.modifiers = {}
     for i = 2, #parts do
         local name = parts[i]:match("^(.-)|") or parts[i]
         if name and name ~= "" then
             table.insert(trackerState.modifiers, name)
         end
     end
     CreateTrackerFrame()
     RenderTracker()
     if trackerFrame and trackerFrame:IsShown() then
         trackerFrame:Show()
     end
 end

 local function UpdateRunStatus(payload)
     local parts = SplitTabs(payload)
     if parts[1] ~= "run" or #parts < 4 then
         return
     end

     local elapsed = tonumber(parts[2]) or 0
     trackerState.elapsed = elapsed
     trackerState.timerStartedAt = GetTime() - elapsed
     trackerState.perfect = parts[3] == "1"
     trackerState.par = tonumber(parts[4])
     CreateTrackerFrame()
     RenderTracker()
     if trackerFrame and trackerFrame:IsShown() then
         trackerFrame:Show()
     end
 end

local roleFrame
local function CreateRoleFrame()
    if roleFrame then
        return roleFrame
    end

    roleFrame = CreateFrame("Frame", "DungeonMapsRoleFrame", UIParent)
    roleFrame:SetWidth(320)
    roleFrame:SetHeight(230)
    roleFrame:SetPoint("CENTER")
    roleFrame:SetFrameStrata("DIALOG")
    roleFrame:SetClampedToScreen(true)
    roleFrame:EnableMouse(true)
    roleFrame:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true,
        tileSize = 32,
        edgeSize = 32,
        insets = { left = 8, right = 8, top = 8, bottom = 8 },
    })
    roleFrame:SetBackdropColor(0, 0, 0, 0.9)

    local title = roleFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", roleFrame, "TOP", 0, -20)
    title:SetText("Choose your dungeon role")

    local function AddButton(label, token, y)
        local button = CreateFrame("Button", nil, roleFrame, "UIPanelButtonTemplate")
        button:SetWidth(120)
        button:SetHeight(26)
        button:SetPoint("TOP", roleFrame, "TOP", 0, y)
        button:SetText(label)
        button:SetScript("OnClick", function()
            if type(SendAddonMessage) == "function" then
                local payload = "role\t" .. token
                if roleFrame.isOwner and roleFrame.cursed then
                    payload = payload .. "\t1"
                end
                SendAddonMessage(ADDON_PREFIX, payload, "WHISPER", UnitName("player"))
            end
            roleFrame:Hide()
        end)
    end

    AddButton("Tank", "tank", -62)
    AddButton("Healer", "healer", -96)
    AddButton("Damage", "damage", -130)

    local cursedCheck = CreateFrame("CheckButton", "DungeonMapsCursedCheck", roleFrame, "UICheckButtonTemplate")
    cursedCheck:SetPoint("TOPLEFT", roleFrame, "TOPLEFT", 52, -164)
    cursedCheck:SetWidth(24)
    cursedCheck:SetHeight(24)
    cursedCheck:SetScript("OnClick", function(self)
        roleFrame.cursed = self:GetChecked() and true or false
    end)

    local cursedLabel = roleFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    cursedLabel:SetPoint("LEFT", cursedCheck, "RIGHT", 4, 0)
    cursedLabel:SetWidth(210)
    cursedLabel:SetJustifyH("LEFT")
    cursedLabel:SetText("Cursed: +1 modifier, stronger enemies, richer rewards")
    roleFrame.cursedCheck = cursedCheck
    roleFrame.cursedLabel = cursedLabel

    return roleFrame
end

local function ShowRoleMenu(isOwner)
    local frame = CreateRoleFrame()
    frame.isOwner = isOwner and true or false
    frame.cursed = false
    if frame.cursedCheck then
        frame.cursedCheck:SetChecked(false)
        if frame.isOwner then
            frame.cursedCheck:Show()
            frame.cursedLabel:Show()
        else
            frame.cursedCheck:Hide()
            frame.cursedLabel:Hide()
        end
    end
    frame:Raise()
    frame:Show()
end

local function HideRoleMenu()
    if roleFrame then
        roleFrame:Hide()
    end
end

if type(RegisterAddonMessagePrefix) == "function" then
    RegisterAddonMessagePrefix(ADDON_PREFIX)
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("CHAT_MSG_ADDON")
frame:SetScript("OnEvent", function(_, event, prefix, message, _, target)
    if event ~= "CHAT_MSG_ADDON" then
        return
    end
    if prefix ~= ADDON_PREFIX or target ~= UnitName("player") then
        return
    end
    if message == "role" then
        ShowRoleMenu(false)
    elseif message == "role\towner" then
        ShowRoleMenu(true)
    elseif message == "close" then
        HideRoleMenu()
    elseif message == "tracker_clear" then
        ResetTrackerState()
        HideTracker()
    elseif type(message) == "string" and message:sub(1, 8) == "tracker\t" then
        UpdateTracker(message)
    elseif type(message) == "string" and message == "mods" then
        UpdateModifiers(message)
    elseif type(message) == "string" and message:sub(1, 5) == "mods\t" then
        UpdateModifiers(message)
    elseif type(message) == "string" and message:sub(1, 4) == "run\t" then
        UpdateRunStatus(message)
    end
end)
