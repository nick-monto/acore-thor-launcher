-- DungeonMaps - client half of mod-dungeon-maps.
--
-- The map items borrow a stock Hearthstone-cast spell so the client plays the
-- cast bar and animation without a client Spell.dbc patch. That makes the
-- default tooltip render the stock Hearthstone spell text. This add-on rebuilds
-- the item tooltip for the module's items with their real use line, description
-- and, later, per-map modifier lines.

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

local function SplitTabs(text)
    local parts = {}
    for part in string.gmatch(text .. "\t", "(.-)\t") do
        table.insert(parts, part)
    end
    return parts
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

    trackerFrame:Hide()
    return trackerFrame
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

    local frame = CreateTrackerFrame()
    local title = parts[2] or "Dungeon Map"
    local progress = parts[3] or ""
    if progress ~= "" then
        frame.title:SetText(title .. " (" .. progress .. ")")
    else
        frame.title:SetText(title)
    end

    local count = 0
    for i = 4, #parts do
        local name, state = parts[i]:match("^(.-)|([01])$")
        if name then
            count = count + 1
            local line = trackerLines[count]
            if not line then
                line = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                line:SetWidth(230)
                line:SetJustifyH("LEFT")
                trackerLines[count] = line
            end
            line:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -28 - (count - 1) * 16)
            if state == "1" then
                line:SetText("|cff00ff00[X]|r " .. name)
            else
                line:SetText("|cffffffff[ ]|r " .. name)
            end
            line:Show()
        end
    end

    for i = count + 1, #trackerLines do
        trackerLines[i]:Hide()
    end

    frame:SetHeight(36 + math.max(count, 1) * 16)
    frame:Show()
end

local roleFrame
local function CreateRoleFrame()
    if roleFrame then
        return roleFrame
    end

    roleFrame = CreateFrame("Frame", "DungeonMapsRoleFrame", UIParent)
    roleFrame:SetWidth(320)
    roleFrame:SetHeight(190)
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
                SendAddonMessage(ADDON_PREFIX, "role\t" .. token, "WHISPER", UnitName("player"))
            end
            roleFrame:Hide()
        end)
    end

    AddButton("Tank", "tank", -62)
    AddButton("Healer", "healer", -96)
    AddButton("Damage", "damage", -130)

    return roleFrame
end

local function ShowRoleMenu()
    local frame = CreateRoleFrame()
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
        ShowRoleMenu()
    elseif message == "close" then
        HideRoleMenu()
    elseif message == "tracker_clear" then
        HideTracker()
    elseif type(message) == "string" and message:sub(1, 8) == "tracker\t" then
        UpdateTracker(message)
    end
end)
