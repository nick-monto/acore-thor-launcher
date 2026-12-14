-- Invasion - client half of mod-faction-invasion.
--
-- The server sends one tab-separated INVS line on start, one on end, and a
-- chest line when a reward chest is available. It answers INVS<TAB>hello with
-- the current event and chest state. The lines carry WorldMapArea world bounds,
-- so markers are placed with the same transform the client uses for its own pins:
--
--   u = (left - worldY) / (left - right)      -- left = max world Y
--   v = (top  - worldX) / (top  - bottom)     -- top  = max world X
--
-- and the minimap arrow inverts it to recover the player's world position.
-- No DBC data ships with the add-on; a zone the server sends is enough.

local ADDON = "Invasion"
local PREFIX = "INVS"
local VERSION = "1"

local MAP_TO_CONTINENT = {
    [0] = 1,      -- Eastern Kingdoms
    [1] = 2,      -- Kalimdor
    [530] = 3,    -- Outland
    [571] = 4,    -- Northrend
}

-- The server sends a zone id (AreaTable id), while the client's world map works
-- in continent/zone indexes. Keep the 20 supported zone ids here so /invasion can
-- select the zone and markers only draw on that zone's map.
local ZONE_NAMES = {
    [495] = "Howling Fjord",
    [210] = "Icecrown",
    [3537] = "Borean Tundra",
    [65] = "Dragonblight",
    [85] = "Tirisfal Glades",
    [3520] = "Shadowmoon Valley",
    [17] = "The Barrens",
    [12] = "Elwynn Forest",
    [3483] = "Hellfire Peninsula",
    [3519] = "Terokkar Forest",
    [3521] = "Zangarmarsh",
    [3523] = "Netherstorm",
    [394] = "Grizzly Hills",
    [3518] = "Nagrand",
    [66] = "Zul'Drak",
    [3522] = "Blade's Edge Mountains",
    [3524] = "Azuremyst Isle",
    [440] = "Tanaris",
    [3711] = "Sholazar Basin",
    [1] = "Dun Morogh",
}

local function sameZoneName(a, b)
    if not a or not b then
        return false
    end
    return a:lower():gsub("^the%s+", "") == b:lower():gsub("^the%s+", "")
end

local event = nil
local chest = nil
local worldFrame = nil
local chestWorldFrame = nil
local minimapFrame = nil
local chestMinimapFrame = nil
local minimapDriver = nil
local hudFrame = nil
local minimapCircle = nil
local announcedLogin = false
local debugMessages = false
local worldMapHooked = false

local function zoneIndexFor(zoneId, mapId)
    local continent = MAP_TO_CONTINENT[mapId]
    if not continent then
        return nil
    end
    local zoneName = ZONE_NAMES[zoneId]
    if not zoneName then
        return nil, continent
    end
    local zones = { GetMapZones(continent) }
    for i, name in ipairs(zones) do
        if sameZoneName(name, zoneName) then
            return i, continent, zoneName
        end
    end
    return nil, continent
end

local function eventZoneIndex()
    if not event then
        return nil
    end
    return zoneIndexFor(event.zone, event.map)
end

local function playerInZone(zoneId)
    local zoneName = ZONE_NAMES[zoneId]
    local playerZone = GetRealZoneText and GetRealZoneText() or nil
    return not zoneName or not playerZone or sameZoneName(playerZone, zoneName)
end

local function now()
    return GetTime and GetTime() or 0
end

local function announce(text, sound)
    DEFAULT_CHAT_FRAME:AddMessage("|cffff7f00Invasion|r " .. text)
    if sound then
        PlaySoundFile("Sound\\Interface\\RaidWarning.wav")
    end
end

local function ensureWorldFrame()
    if worldFrame then
        return worldFrame
    end
    if not WorldMapButton then
        return nil
    end

    local frame = CreateFrame("Frame", "InvasionWorldOverlay", WorldMapButton)
    frame:SetFrameStrata("HIGH")
    frame:SetFrameLevel(WorldMapButton:GetFrameLevel() + 20)
    frame:SetWidth(100)
    frame:SetHeight(100)

    frame.fill = frame:CreateTexture(nil, "ARTWORK")
    frame.fill:SetAllPoints(frame)
    frame.fill:SetTexture("Interface\\AddOns\\Invasion\\disc.tga")
    frame.fill:SetVertexColor(1.0, 0.40, 0.05, 0.45)

    frame.ring = frame:CreateTexture(nil, "OVERLAY")
    frame.ring:SetAllPoints(frame)
    frame.ring:SetTexture("Interface\\AddOns\\Invasion\\ring.tga")
    frame.ring:SetVertexColor(1.0, 0.60, 0.10, 0.95)

    frame:Hide()
    worldFrame = frame
    return frame
end

local function placeOnWorldMap()
    local frame = ensureWorldFrame()
    if not frame then
        return
    end

    if not event or not event.x or not event.y then
        frame:Hide()
        return
    end

    local zoneIndex, eventContinent = eventZoneIndex()
    local currentContinent = (GetCurrentMapContinent() or -1) + 1
    local currentZone = GetCurrentMapZone() or 0
    if eventContinent and currentContinent ~= eventContinent then
        frame:Hide()
        return
    end

    -- The server sends start only to players in the event zone, so a positive
    -- current zone is the event zone even when the client's zone-name list
    -- cannot resolve it.
    local onZone = currentZone > 0 and
        (not zoneIndex or currentZone == zoneIndex or currentZone == zoneIndex - 1)
    local onContinent = eventContinent and not onZone and currentZone < 1
    if not onZone and not onContinent then
        frame:Hide()
        return
    end

    local w = WorldMapButton:GetWidth()
    local h = WorldMapButton:GetHeight()
    if w <= 0 or h <= 0 then
        frame:Hide()
        return
    end

    local u, v, rx, ry
    if onZone then
        if not event.left or not event.right or not event.top or not event.bottom then
            frame:Hide()
            return
        end
        local spanX = event.left - event.right
        local spanY = event.top - event.bottom
        if spanX == 0 or spanY == 0 then
            frame:Hide()
            return
        end
        u = (event.left - event.y) / spanX
        v = (event.top - event.x) / spanY
        rx = (event.radius or 0) / spanX * w
        ry = (event.radius or 0) / spanY * h
    else
        -- Continent view: convert world yards to the client's 1024-unit
        -- continent map so the site is still visible when zoomed out.
        local units = 33.3333
        local span = 1024
        u = (event.x / units + span / 2) / span
        v = (-event.y / units + span / 2) / span
        local r = (event.radius or 0) / units / span
        rx = r * w
        ry = r * h
    end

    frame:ClearAllPoints()
    frame:SetPoint("CENTER", WorldMapButton, "TOPLEFT", u * w, -v * h)
    frame:SetSize(math.max(2 * rx, 18), math.max(2 * ry, 18))
    frame:Show()
end

local function clearChest()
    chest = nil
    if chestWorldFrame then
        chestWorldFrame:Hide()
    end
    if chestMinimapFrame then
        chestMinimapFrame:Hide()
    end
end

local function ensureChestFrames()
    if not chestMinimapFrame and Minimap then
        local frame = CreateFrame("Frame", "InvasionChestMinimap", Minimap)
        frame:SetSize(20, 20)
        frame:SetFrameStrata("HIGH")
        frame:SetFrameLevel((Minimap:GetFrameLevel() or 0) + 10)

        frame.back = frame:CreateTexture(nil, "BACKGROUND")
        frame.back:SetAllPoints(frame)
        frame.back:SetTexture("Interface\\Buttons\\WHITE8X8")
        frame.back:SetVertexColor(1.0, 0.80, 0.15, 1.0)

        frame.icon = frame:CreateTexture(nil, "ARTWORK")
        frame.icon:SetPoint("TOPLEFT", frame, "TOPLEFT", 2, -2)
        frame.icon:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -2, 2)
        frame.icon:SetTexture("Interface\\Icons\\INV_Box_01")

        frame:Hide()
        chestMinimapFrame = frame
    end

    if not chestWorldFrame and WorldMapButton then
        local frame = CreateFrame("Frame", "InvasionChestWorld", WorldMapButton)
        frame:SetSize(24, 24)
        frame:SetFrameStrata("HIGH")
        frame:SetFrameLevel(WorldMapButton:GetFrameLevel() + 25)

        frame.back = frame:CreateTexture(nil, "BACKGROUND")
        frame.back:SetAllPoints(frame)
        frame.back:SetTexture("Interface\\Buttons\\WHITE8X8")
        frame.back:SetVertexColor(1.0, 0.80, 0.15, 1.0)

        frame.icon = frame:CreateTexture(nil, "ARTWORK")
        frame.icon:SetPoint("TOPLEFT", frame, "TOPLEFT", 2, -2)
        frame.icon:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -2, 2)
        frame.icon:SetTexture("Interface\\Icons\\INV_Box_01")

        frame:Hide()
        chestWorldFrame = frame
    end
end

local function placeChestOnWorldMap()
    ensureChestFrames()
    local frame = chestWorldFrame
    if not frame then
        return
    end
    if not chest or not chest.x or not chest.y then
        frame:Hide()
        return
    end
    if chest.expires and chest.expires > 0 and now() > chest.expires then
        clearChest()
        return
    end

    local zoneIndex, chestContinent = zoneIndexFor(chest.zone, chest.map)
    local currentContinent = (GetCurrentMapContinent() or -1) + 1
    local currentZone = GetCurrentMapZone() or 0
    if chestContinent and currentContinent ~= chestContinent then
        frame:Hide()
        return
    end

    local onZone = currentZone > 0 and
        (not zoneIndex or currentZone == zoneIndex or currentZone == zoneIndex - 1)
    local onContinent = chestContinent and not onZone and currentZone < 1
    if not onZone and not onContinent then
        frame:Hide()
        return
    end

    local w = WorldMapButton:GetWidth()
    local h = WorldMapButton:GetHeight()
    if w <= 0 or h <= 0 then
        frame:Hide()
        return
    end

    local u, v
    if onZone then
        if not chest.left or not chest.right or not chest.top or not chest.bottom then
            frame:Hide()
            return
        end
        local spanX = chest.left - chest.right
        local spanY = chest.top - chest.bottom
        if spanX == 0 or spanY == 0 then
            frame:Hide()
            return
        end
        u = (chest.left - chest.y) / spanX
        v = (chest.top - chest.x) / spanY
    else
        local units = 33.3333
        local span = 1024
        u = (chest.x / units + span / 2) / span
        v = (-chest.y / units + span / 2) / span
    end

    frame:ClearAllPoints()
    frame:SetPoint("CENTER", WorldMapButton, "TOPLEFT", u * w, -v * h)
    frame:Show()
end

local MINIMAP_DIAMETER = {
    outdoor = { 466 + 2 / 3, 400, 333 + 1 / 3, 266 + 2 / 6, 200, 133 + 1 / 3 },
    indoor = { 300, 240, 180, 120, 80, 50 },
}

local function normalizeAngle(angle)
    angle = angle % (2 * math.pi)
    if angle > math.pi then
        angle = angle - 2 * math.pi
    end
    return angle
end

local function playerInEventZone()
    return event and playerInZone(event.zone)
end

local function minimapDiameter()
    local zoom = (Minimap and Minimap:GetZoom()) or 0
    local sizes = (IsIndoors and IsIndoors()) and MINIMAP_DIAMETER.indoor or MINIMAP_DIAMETER.outdoor
    return sizes[zoom + 1] or MINIMAP_DIAMETER.outdoor[1]
end

local function minimapRotation()
    if GetCVar and GetCVar("rotateMinimap") == "1" and MiniMapCompassRing then
        return -(MiniMapCompassRing:GetFacing() or 0)
    end
    return 0
end

local function updateChestMinimap()
    if not chestMinimapFrame then
        return
    end
    if not chest or not chest.left or not chest.right or not chest.top or not chest.bottom then
        chestMinimapFrame:Hide()
        return
    end
    if chest.expires and chest.expires > 0 and now() > chest.expires then
        clearChest()
        return
    end
    if not playerInZone(chest.zone) then
        chestMinimapFrame:Hide()
        return
    end

    local u, v = GetPlayerMapPosition("player")
    if not u or not v or (u == 0 and v == 0) then
        chestMinimapFrame:Hide()
        return
    end

    local spanX = chest.left - chest.right
    local spanY = chest.top - chest.bottom
    if spanX == 0 or spanY == 0 then
        chestMinimapFrame:Hide()
        return
    end

    local width = Minimap:GetWidth() or 140
    local scale = width / minimapDiameter()
    local targetU = (chest.left - chest.y) / spanX
    local targetV = (chest.top - chest.x) / spanY
    local cx = (targetU - u) * spanX * scale
    local cy = -(targetV - v) * spanY * scale
    local theta = minimapRotation()
    if theta ~= 0 then
        local c, s = math.cos(theta), math.sin(theta)
        cx, cy = cx * c - cy * s, cx * s + cy * c
    end

    if math.sqrt(cx * cx + cy * cy) > width / 2 - 8 then
        chestMinimapFrame:Hide()
        return
    end

    chestMinimapFrame:ClearAllPoints()
    chestMinimapFrame:SetPoint("CENTER", Minimap, "CENTER", cx, cy)
    chestMinimapFrame:Show()
end

local function ensureMinimapFrame()
    if minimapFrame then
        return minimapFrame
    end
    if not Minimap then
        return nil
    end

    local frame = CreateFrame("Frame", "InvasionMinimapArrow", Minimap)
    frame:SetWidth(32)
    frame:SetHeight(32)

    frame.arrow = frame:CreateTexture(nil, "OVERLAY")
    frame.arrow:SetAllPoints(frame)
    frame.arrow:SetTexture("Interface\\Minimap\\MinimapArrow")
    frame.arrow:SetVertexColor(1.0, 0.55, 0.10, 1.0)

    frame.distance = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    frame.distance:SetPoint("TOP", frame, "BOTTOM", 0, 2)
    frame.distance:SetTextColor(1.0, 0.80, 0.30)

    frame:Hide()
    minimapFrame = frame

    local hud = CreateFrame("Frame", "InvasionHudArrow", UIParent)
    hud:SetSize(64, 64)
    hud:SetPoint("CENTER", UIParent, "CENTER", 0, 120)
    hud:SetFrameStrata("HIGH")
    hud:SetFrameLevel(100)
    hud.title = hud:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hud.title:SetPoint("BOTTOM", hud, "TOP", 0, 2)
    hud.title:SetText("Invasion")
    hud.title:SetTextColor(1.0, 0.70, 0.20)
    hud.arrow = hud:CreateTexture(nil, "ARTWORK")
    hud.arrow:SetSize(40, 40)
    hud.arrow:SetPoint("CENTER", hud, "CENTER", 0, 4)
    hud.arrow:SetTexture("Interface\\Minimap\\MinimapArrow")
    hud.arrow:SetVertexColor(1.0, 0.55, 0.10, 1.0)
    hud.distance = hud:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    hud.distance:SetPoint("TOP", hud, "BOTTOM", 0, -2)
    hud.distance:SetTextColor(1.0, 0.80, 0.30)
    hud:Hide()
    hudFrame = hud

    local circle = CreateFrame("Frame", "InvasionMinimapCircle", Minimap)
    circle:SetFrameStrata(Minimap:GetFrameStrata() or "MEDIUM")
    circle:SetFrameLevel(Minimap:GetFrameLevel() + 3)
    circle.ring = circle:CreateTexture(nil, "OVERLAY")
    circle.ring:SetAllPoints(circle)
    circle.ring:SetTexture("Interface\\AddOns\\Invasion\\ring.tga")
    circle.ring:SetVertexColor(1.0, 0.60, 0.10, 0.90)
    circle.ring:Hide()

    -- A solid ring wider than the minimap is not clipped by the minimap's
    -- circular border. When the site is near the edge, draw the visible arc
    -- as dots along the ring instead.
    circle.segments = {}
    for i = 1, 48 do
        local seg = circle:CreateTexture(nil, "OVERLAY")
        seg:SetTexture("Interface\\Buttons\\WHITE8X8")
        seg:SetSize(3, 3)
        seg:SetVertexColor(1.0, 0.55, 0.10, 0.95)
        seg:Hide()
        circle.segments[i] = seg
    end

    circle.dots = {}
    for i = 1, 32 do
        local dot = circle:CreateTexture(nil, "OVERLAY")
        dot:SetTexture("Interface\\Buttons\\WHITE8X8")
        dot:SetSize(5, 5)
        dot:Hide()
        circle.dots[i] = dot
    end
    circle:Hide()
    minimapCircle = circle

    -- A hidden frame stops OnUpdate, so the markers cannot drive their own visibility.
    -- Keep a small always-shown driver on UIParent and let it show/hide them.
    minimapDriver = CreateFrame("Frame", nil, UIParent)
    minimapDriver:SetScript("OnUpdate", function()
        updateChestMinimap()
        local function hideAll()
            frame:Hide()
            if hudFrame then hudFrame:Hide() end
            if minimapCircle then minimapCircle:Hide() end
        end

        if not event or not event.left or not event.right or not event.top or not event.bottom then
            hideAll()
            return
        end
        if not playerInEventZone() then
            hideAll()
            return
        end

        local u, v = GetPlayerMapPosition("player")
        if not u or not v or (u == 0 and v == 0) then
            hideAll()
            return
        end

        local spanX = event.left - event.right
        local spanY = event.top - event.bottom
        if spanX == 0 or spanY == 0 then
            hideAll()
            return
        end

        local playerX = event.top - v * spanY
        local playerY = event.left - u * spanX
        local dx = event.x - playerX
        local dy = event.y - playerY
        local distance = math.sqrt(dx * dx + dy * dy)
        local facing = GetPlayerFacing and GetPlayerFacing() or 0
        local bearing = math.atan2(dy, dx)
        local relative = normalizeAngle(bearing - facing)
        local label = string.format("%d yd", math.floor(distance + 0.5))

        local theta = minimapRotation()
        local circleVisible = false
        if minimapCircle then
            local width = Minimap:GetWidth() or 140
            local scale = width / minimapDiameter()
            local targetU = (event.left - event.y) / spanX
            local targetV = (event.top - event.x) / spanY
            local cx = (targetU - u) * spanX * scale
            local cy = -(targetV - v) * spanY * scale
            local r = (event.radius or 0) * scale
            if theta ~= 0 then
                local c, s = math.cos(theta), math.sin(theta)
                cx, cy = cx * c - cy * s, cx * s + cy * c
            end
            local mapRadius = width / 2
            local circleDistance = math.sqrt(cx * cx + cy * cy)

            minimapCircle:ClearAllPoints()
            minimapCircle:SetPoint("CENTER", Minimap, "CENTER", cx, cy)
            minimapCircle:SetSize(math.max(2 * r, 1), math.max(2 * r, 1))
            minimapCircle:Show()

            local full = r > 0 and circleDistance + r <= mapRadius - 2
            if full then
                minimapCircle.ring:Show()
                circleVisible = true
            else
                minimapCircle.ring:Hide()
            end
            for i, seg in ipairs(minimapCircle.segments) do
                if full or r <= 0 then
                    seg:Hide()
                else
                    local angle = 2 * math.pi * i / #minimapCircle.segments
                    local sx = cx + math.cos(angle) * r
                    local sy = cy + math.sin(angle) * r
                    if math.sqrt(sx * sx + sy * sy) <= mapRadius - 2 then
                        seg:ClearAllPoints()
                        seg:SetPoint("CENTER", Minimap, "CENTER", sx, sy)
                        seg:Show()
                        circleVisible = true
                    else
                        seg:Hide()
                    end
                end
            end

            local markers = event.markers or {}
            for i, dot in ipairs(minimapCircle.dots) do
                local marker = markers[i]
                if marker then
                    local markerX = event.x + marker.dx
                    local markerY = event.y + marker.dy
                    local markerU = (event.left - markerY) / spanX
                    local markerV = (event.top - markerX) / spanY
                    local mx = (markerU - u) * spanX * scale
                    local my = -(markerV - v) * spanY * scale
                    if theta ~= 0 then
                        local c, s = math.cos(theta), math.sin(theta)
                        mx, my = mx * c - my * s, mx * s + my * c
                    end
                    if math.sqrt(mx * mx + my * my) <= mapRadius - 4 then
                        dot:ClearAllPoints()
                        dot:SetPoint("CENTER", Minimap, "CENTER", mx, my)
                        if marker.elite then
                            dot:SetVertexColor(1.0, 0.20, 0.10, 1.0)
                        else
                            dot:SetVertexColor(1.0, 0.65, 0.10, 1.0)
                        end
                        dot:Show()
                    else
                        dot:Hide()
                    end
                else
                    dot:Hide()
                end
            end
        end

        if hudFrame then
            if circleVisible then
                hudFrame:Hide()
            else
                hudFrame.arrow:SetRotation(relative)
                hudFrame.distance:SetText(label)
                hudFrame:Show()
            end
        end

        if circleVisible then
            frame:Hide()
        else
            local edge = math.atan2(-dy, dx)
            local radius = math.max(20, (Minimap:GetWidth() or 140) / 2 - 18)
            local ex, ey = math.sin(edge) * radius, math.cos(edge) * radius
            if theta ~= 0 then
                local c, s = math.cos(theta), math.sin(theta)
                ex, ey = ex * c - ey * s, ex * s + ey * c
                edge = edge + theta
            end
            frame:ClearAllPoints()
            frame:SetPoint("CENTER", Minimap, "CENTER", ex, ey)
            frame.arrow:SetRotation(-edge)
            frame.distance:SetText(label)
            frame:Show()
        end
    end)
    minimapDriver:Show()

    return frame
end

local function clearEvent()
    event = nil
    if worldFrame then
        worldFrame:Hide()
    end
    if minimapFrame then
        minimapFrame:Hide()
    end
    if hudFrame then
        hudFrame:Hide()
    end
    if minimapCircle then
        minimapCircle:Hide()
    end
end

local function parseStart(rest)
    local map, zone, x, y, radius, left, right, top, bottom, theme, faction, mobs, elites, difficulty, remaining, announceFlag =
        strsplit("\t", rest)

    map = tonumber(map)
    zone = tonumber(zone)
    if not map or not zone then
        return
    end

    event = {
        map = map,
        zone = zone,
        x = tonumber(x) or 0,
        y = tonumber(y) or 0,
        radius = tonumber(radius) or 0,
        left = tonumber(left) or 0,
        right = tonumber(right) or 0,
        top = tonumber(top) or 0,
        bottom = tonumber(bottom) or 0,
        markers = {},
        theme = theme or "Invasion",
        faction = faction or "",
        mobs = tonumber(mobs) or 0,
        elites = tonumber(elites) or 0,
        difficulty = tonumber(difficulty) or 1,
        remaining = tonumber(remaining) or 0,
        announce = tonumber(announceFlag) ~= 0,
        seen = now(),
    }

    if event.announce then
        local where = GetRealZoneText and GetRealZoneText() or "your zone"
        announce(string.format("%s is invading %s: %d mobs, %d elites. Type /invasion to open the site on the map.",
            event.theme, where, event.mobs, event.elites), true)
    end
    ensureMinimapFrame()
    placeOnWorldMap()
end

local function parseMessage(message)
    if type(message) ~= "string" then
        return
    end

    local version, kind, rest = strsplit("\t", message, 3)
    if version ~= VERSION then
        return
    end

    if kind == "start" then
        parseStart(rest)
    elseif kind == "mobs" then
        if not event or not rest then
            return
        end
        local parts = { strsplit("\t", rest) }
        local seq = tonumber(parts[1]) or 0
        if seq == 0 then
            event.markers = {}
        end
        for i = 2, #parts do
            local dx, dy, elite = parts[i]:match("^(-?%d+) (-?%d+) (%d)$")
            if dx then
                event.markers[#event.markers + 1] = {
                    dx = tonumber(dx),
                    dy = tonumber(dy),
                    elite = elite == "1",
                }
            end
        end
    elseif kind == "chest" then
        if rest == "clear" then
            clearChest()
            placeChestOnWorldMap()
            return
        end
        local map, zone, x, y, expires, left, right, top, bottom = strsplit("\t", rest)
        map = tonumber(map)
        zone = tonumber(zone)
        if not map or not zone then
            return
        end
        ensureChestFrames()
        ensureMinimapFrame()
        local remaining = tonumber(expires) or 0
        chest = {
            map = map,
            zone = zone,
            x = tonumber(x) or 0,
            y = tonumber(y) or 0,
            expires = remaining > 0 and (now() + remaining) or 0,
            left = tonumber(left) or 0,
            right = tonumber(right) or 0,
            top = tonumber(top) or 0,
            bottom = tonumber(bottom) or 0,
        }
        placeChestOnWorldMap()
    elseif kind == "none" then
        clearEvent()
        clearChest()
    elseif kind == "end" then
        local result, _item, _count, announceFlag = strsplit("\t", rest)
        if announceFlag ~= "0" then
            if result == "win" then
                announce("the invasion has been broken. The reward chest is at the site.", true)
            else
                local faction = event and event.faction
                if not faction or faction == "" then
                    faction = event and event.theme
                end
                announce(string.format("%s has retreated, for now.",
                    faction and faction ~= "" and faction or "The invasion"), false)
            end
        end
        clearEvent()
    end
end

if type(RegisterAddonMessagePrefix) == "function" then
    RegisterAddonMessagePrefix(PREFIX)
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("CHAT_MSG_ADDON")
frame:RegisterEvent("WORLD_MAP_UPDATE")

frame:SetScript("OnEvent", function(self, eventName, prefix, message, _, target)
    if eventName == "PLAYER_LOGIN" then
        if WorldMapFrame and not worldMapHooked then
            worldMapHooked = true
            WorldMapFrame:HookScript("OnShow", function()
                placeOnWorldMap()
                placeChestOnWorldMap()
            end)
        end
        SendAddonMessage(PREFIX, "hello", "WHISPER", UnitName("player"))
    elseif eventName == "PLAYER_ENTERING_WORLD" then
        if not announcedLogin then
            announcedLogin = true
            SendAddonMessage(PREFIX, "hello", "WHISPER", UnitName("player"))
        end
    elseif eventName == "CHAT_MSG_ADDON" then
        if debugMessages and (prefix == PREFIX or
            (type(message) == "string" and message:find("start", 1, true))) then
            DEFAULT_CHAT_FRAME:AddMessage(string.format(
                "|cffff7f00Invasion|r debug prefix=%s target=%s message=%s",
                tostring(prefix), tostring(target), tostring(message)))
        end
        if prefix ~= PREFIX or target ~= UnitName("player") then
            return
        end
        parseMessage(message)
    elseif eventName == "WORLD_MAP_UPDATE" then
        placeOnWorldMap()
        placeChestOnWorldMap()
    end
end)

SLASH_INVASION1 = "/invasion"
SlashCmdList["INVASION"] = function(msg)
    msg = (msg or ""):lower()
    if msg == "test" then
        SendAddonMessage(PREFIX, "hello", "WHISPER", UnitName("player"))
        DEFAULT_CHAT_FRAME:AddMessage("|cffff7f00Invasion|r requested the current invasion.")
        return
    end

    if msg == "debug" then
        debugMessages = not debugMessages
        DEFAULT_CHAT_FRAME:AddMessage("|cffff7f00Invasion|r debug " ..
            (debugMessages and "on" or "off"))
        return
    end

    if msg == "where" then
        local zoneIndex, continent = eventZoneIndex()
        DEFAULT_CHAT_FRAME:AddMessage(string.format(
            "|cffff7f00Invasion|r event=%s map=%s zone=%s continent=%s zoneIndex=%s view=%s/%s button=%sx%s overlay=%s",
            event and "yes" or "no",
            event and tostring(event.map) or "-",
            event and tostring(event.zone) or "-",
            tostring(continent), tostring(zoneIndex),
            tostring(GetCurrentMapContinent()), tostring(GetCurrentMapZone()),
            tostring(WorldMapButton and WorldMapButton:GetWidth() or "-"),
            tostring(WorldMapButton and WorldMapButton:GetHeight() or "-"),
            tostring(worldFrame and worldFrame:IsShown() or "-")))
        return
    end

    if event then
        if WorldMapFrame and not WorldMapFrame:IsShown() then
            ToggleFrame(WorldMapFrame)
        end
        local zoneIndex, continent = eventZoneIndex()
        if continent and zoneIndex then
            SetMapZoom(continent, zoneIndex)
        end
        placeOnWorldMap()
    else
        DEFAULT_CHAT_FRAME:AddMessage("|cffff7f00Invasion|r no invasion is active right now.")
    end
end

DEFAULT_CHAT_FRAME:AddMessage("|cffff7f00Invasion|r 1.3.0 loaded. /invasion opens the current invasion; /invasion debug traces INVS messages.")
