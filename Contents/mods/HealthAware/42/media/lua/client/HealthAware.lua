-- HealthAware: adds a percentage and a trend to every status in the Health panel.
-- Display only: it reads values the game already sends to the client and changes nothing.

require "XpSystem/ISUI/ISHealthPanel"

HealthAware = HealthAware or {}

local TREND_DOWN = -1
local TREND_STEADY = 0
local TREND_UP = 1

-- Times are in game hours.
local SAMPLE_INTERVAL = 0.9 / 60
-- Muscle strain rises in steps 10 game minutes apart, so the hold time must be longer than that.
local TREND_HOLD = 15 / 60

local TEXTURE_BY_TREND = {
    [TREND_DOWN] = "media/ui/HealthAware_Down.png",
    [TREND_STEADY] = "media/ui/HealthAware_Steady.png",
    [TREND_UP] = "media/ui/HealthAware_Up.png",
}

local COLOR_BETTER = { r = 0.28, g = 0.89, b = 0.28 }
local COLOR_WORSE = { r = 0.89, g = 0.28, b = 0.28 }
local COLOR_STEADY = { r = 0.7, g = 0.7, b = 0.7 }

---------------------------------------------------------------------------------------------------
-- What 100% means
---------------------------------------------------------------------------------------------------

local function severityFactor()
    local severity = SandboxVars and SandboxVars.InjurySeverity
    if severity == 1 then return 0.5 end
    if severity == 3 then return 1.5 end
    return 1
end

-- The worst fresh wound depends on the Fast Healer and Slow Healer traits.
local function byHealer(bodyPart, normal, fast, slow)
    local character = bodyPart:getParentChar()
    if character and character:hasTrait(CharacterTrait.FAST_HEALER) then return fast end
    if character and character:hasTrait(CharacterTrait.SLOW_HEALER) then return slow end
    return normal
end

local function maxScratch(bodyPart)
    return byHealer(bodyPart, 20, 10, 30) * severityFactor()
end

local function maxDeepWound(bodyPart)
    return byHealer(bodyPart, 23, 18, 32) * severityFactor()
end

local function maxBite(bodyPart)
    return byHealer(bodyPart, 80, 50, 150)
end

local function maxFracture(bodyPart)
    return byHealer(bodyPart, 80, 48, 144) * severityFactor()
end

local function maxBurn()
    return 100 * severityFactor()
end

-- The bleeding of the worst fresh deep wound on this body part.
local function maxBleeding(bodyPart)
    local modifier = BodyPartType.getBleedingTimeModifyer(BodyPartType.ToIndex(bodyPart:getType()))
    return maxDeepWound(bodyPart) * severityFactor() * modifier
end

local bandagePowers = {}

local function bandagePower(itemType)
    if not itemType or itemType == "" then return 0 end
    if not bandagePowers[itemType] then
        local item = instanceItem(itemType)
        bandagePowers[itemType] = item and item:getBandagePower() or 0
    end
    return bandagePowers[itemType]
end

-- The starting life of a bandage or poultice is random and is not sent to the client. Use the
-- highest value seen, but at least the lowest value a fresh one can have.
local function maxBandage(bodyPart, track)
    return math.max(track.peak, bandagePower(bodyPart:getBandageType()) + 0.5)
end

local function maxPoultice(_, track)
    return math.max(track.peak, 10.5)
end

---------------------------------------------------------------------------------------------------
-- Statuses
---------------------------------------------------------------------------------------------------

-- labels:   translation keys of the lines this status can have in the panel
-- get:      current value
-- max:      value shown as 100% (number or function); none for a status that is only yes or no
-- better:   the trend that is good for the patient
-- limit:    First Aid must be above this level, as for the severity the game shows on that line
-- isActive: whether the line can be on screen, if that is not simply "value above 0"
local STATUSES = {
    { id = "plantain", labels = { "ContextMenu_PlantainCataplasm" }, better = TREND_UP, max = maxPoultice,
      get = function(bp) return bp:getPlantainFactor() end },
    { id = "comfrey", labels = { "ContextMenu_ComfreyCataplasm" }, better = TREND_UP, max = maxPoultice,
      get = function(bp) return bp:getComfreyFactor() end },
    { id = "garlic", labels = { "ContextMenu_GarlicCataplasm" }, better = TREND_UP, max = maxPoultice,
      get = function(bp) return bp:getGarlicFactor() end },
    { id = "scratch", labels = { "IGUI_health_Scratched" }, better = TREND_DOWN, max = maxScratch, limit = 2,
      get = function(bp) return bp:getScratchTime() end },
    { id = "cut", labels = { "IGUI_health_Cut" }, better = TREND_DOWN, max = maxScratch, limit = 2,
      get = function(bp) return bp:getCutTime() end },
    { id = "deepWound", labels = { "IGUI_health_DeepWound" }, better = TREND_DOWN, max = maxDeepWound, limit = 4,
      get = function(bp) return bp:getDeepWoundTime() end },
    { id = "bite", labels = { "IGUI_health_Bitten" }, better = TREND_DOWN, max = maxBite,
      get = function(bp) return bp:getBiteTime() end },
    { id = "pain", labels = { "IGUI_health_Pain", "IGUI_health_HeavyPain" }, better = TREND_DOWN, max = 100,
      get = function(bp) return bp:getAdditionalPain() end },
    { id = "stiffness", labels = { "IGUI_health_Stiffness", "IGUI_health_MinorStiffness" }, better = TREND_DOWN,
      max = 100, get = function(bp) return bp:getStiffness() end },
    { id = "bleeding", labels = { "IGUI_health_Bleeding" }, better = TREND_DOWN, max = maxBleeding,
      get = function(bp) return bp:getBleedingTime() end },
    { id = "fracture", labels = { "IGUI_health_Fracture" }, better = TREND_DOWN, max = maxFracture, limit = 6,
      get = function(bp) return bp:getFractureTime() end },
    -- The splint itself never changes, so its line shows the fracture under it.
    { id = "splint", labels = { "IGUI_health_Splinted" }, better = TREND_DOWN, max = maxFracture, limit = 4,
      get = function(bp) return bp:getFractureTime() end,
      isActive = function(bp) return bp:getSplintFactor() > 0 end },
    { id = "bandage", labels = { "IGUI_health_Bandaged", "IGUI_health_DirtyBandage" }, better = TREND_UP,
      max = maxBandage, get = function(bp) return bp:getBandageLife() end,
      isActive = function(bp) return bp:bandaged() end },
    { id = "infection", labels = { "IGUI_health_Infected" }, better = TREND_DOWN, max = 10,
      get = function(bp) return bp:getWoundInfectionLevel() end,
      isActive = function(bp) return bp:isInfectedWound() end },
    { id = "bullet", labels = { "IGUI_health_LodgedBullet" },
      isActive = function(bp) return bp:haveBullet() end },
    { id = "burn", labels = { "IGUI_health_Burned" }, better = TREND_DOWN, max = maxBurn,
      get = function(bp) return bp:getBurnTime() end },
    -- 100% is when the stitch can be removed without opening the wound again.
    { id = "stitch", labels = { "IGUI_health_Stitched" }, better = TREND_UP, max = 40, limit = 6,
      get = function(bp) return bp:getStitchTime() end },
    { id = "glass", labels = { "IGUI_health_LodgedGlassShards" },
      isActive = function(bp) return bp:haveGlass() end },
}

local OVERALL_HEALTH = {
    id = "overall", better = TREND_UP, max = 100,
    get = function(bodyDamage) return bodyDamage:getHealth() end,
}

---------------------------------------------------------------------------------------------------
-- Trends
---------------------------------------------------------------------------------------------------

local localTracks = {}

local function isRemotePatient(character)
    return isClient() and not character:isLocalPlayer()
end

local function getBodyDamage(character)
    if isRemotePatient(character) then return character:getBodyDamageRemote() end
    return character:getBodyDamage()
end

-- Local players are sampled all the time. Another player's values only arrive while their panel is
-- open, so their tracks live and die with the panel.
local function getTracks(character, panel)
    if isRemotePatient(character) then
        panel.healthAwareTracks = panel.healthAwareTracks or {}
        return panel.healthAwareTracks
    end
    local playerNum = character:getPlayerNum()
    local entry = localTracks[playerNum]
    if not entry or entry.character ~= character then
        entry = { character = character, tracks = {} }
        localTracks[playerNum] = entry
    end
    return entry.tracks
end

-- The server sends another player's value only when its whole number changes. No change then does
-- not mean steady, so the last known trend is kept.
local function sample(tracks, partKey, status, source, isRemote)
    local now = getGameTime():getWorldAgeHours()
    local value = status.get(source)
    tracks[partKey] = tracks[partKey] or {}
    local track = tracks[partKey][status.id]
    if not track or now < track.time or now - track.time > TREND_HOLD then
        track = { value = value, peak = value, time = now, changedAt = now }
        tracks[partKey][status.id] = track
        return track
    end
    if now - track.time < SAMPLE_INTERVAL then return track end
    track.time = now
    if value ~= track.value then
        if value > track.value then
            track.trend = TREND_UP
            track.peak = value
        else
            track.trend = TREND_DOWN
        end
        track.value = value
        track.changedAt = now
    elseif not isRemote and now - track.changedAt > TREND_HOLD then
        track.trend = TREND_STEADY
    end
    return track
end

local function sampleLocalPlayers()
    for playerNum = 0, getNumActivePlayers() - 1 do
        local character = getSpecificPlayer(playerNum)
        if character and not character:isDead() then
            local tracks = getTracks(character)
            local bodyDamage = character:getBodyDamage()
            sample(tracks, "overall", OVERALL_HEALTH, bodyDamage, false)
            local bodyParts = bodyDamage:getBodyParts()
            for i = 0, bodyParts:size() - 1 do
                local bodyPart = bodyParts:get(i)
                for _, status in ipairs(STATUSES) do
                    if status.get then sample(tracks, bodyPart:getIndex(), status, bodyPart, false) end
                end
            end
        end
    end
end

---------------------------------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------------------------------

local function isActive(status, bodyPart)
    if status.isActive then return status.isActive(bodyPart) end
    return status.get(bodyPart) > 0
end

-- Finds the status a line belongs to. The game draws "- <label>", optionally followed by a space
-- and a severity. In some languages one label starts with another, so the longest match wins.
local function findStatus(str, bodyPart)
    local found, foundLength = nil, 0
    for _, status in ipairs(STATUSES) do
        for _, key in ipairs(status.labels) do
            local label = "- " .. getText(key)
            local length = #label
            if length > foundLength and string.sub(str, 1, length) == label then
                local nextChar = string.sub(str, length + 1, length + 1)
                if (nextChar == "" or nextChar == " ") and isActive(status, bodyPart) then
                    found, foundLength = status, length
                end
            end
        end
    end
    return found
end

local function formatPercentage(value, max)
    local percentage = max > 0 and value / max * 100 or 0
    if percentage <= 0 then return "0%" end
    if percentage < 1 then return "<1%" end
    return tostring(math.floor(math.min(percentage, 100))) .. "%"
end

-- Returns the text to add to a line and its track (nil for a status that is only yes or no).
local function describe(status, partKey, source, character, panel)
    if not status.get then
        return getText(status.isActive(source) and "UI_Yes" or "UI_No")
    end
    local track = sample(getTracks(character, panel), partKey, status, source, isRemotePatient(character))
    local max = status.max
    if type(max) == "function" then max = max(source, track) end
    return formatPercentage(status.get(source), max), track
end

-- `element` is the health panel itself or its list of body parts: the game gives both the same
-- drawText function.
local function describeLine(element, str)
    local bodyPart = element.healthAwareBodyPart
    if bodyPart then
        local panel = element.parent
        local status = findStatus(str, bodyPart)
        if not status then return nil end
        if status.limit and panel.doctorLevel <= status.limit and not ISHealthPanel.cheat then return nil end
        local text, track = describe(status, bodyPart:getIndex(), bodyPart, panel:getPatient(), panel)
        return status, text, track
    end
    if element.healthPanel and str == element.healthPanel.javaObject:getDamageStatusString() then
        local character = element:getPatient()
        local text, track = describe(OVERALL_HEALTH, "overall", getBodyDamage(character), character, element)
        return OVERALL_HEALTH, text, track
    end
    return nil
end

local function trendColor(status, trend)
    if trend == TREND_STEADY then return COLOR_STEADY end
    return trend == status.better and COLOR_BETTER or COLOR_WORSE
end

local originalDrawText = ISHealthPanel.drawText

function ISHealthPanel:drawText(str, x, y, r, g, b, a, font)
    local status, text, track = describeLine(self, str)
    if not status then
        return originalDrawText(self, str, x, y, r, g, b, a, font)
    end
    str = string.gsub(str, "%s+$", "") .. " " .. text
    originalDrawText(self, str, x, y, r, g, b, a, font)
    if track and track.trend then
        font = font or UIFont.Small
        local size = math.floor(getTextManager():getFontHeight(font) * 0.6)
        local arrowX = x + getTextManager():MeasureStringX(font, str) + 5
        local arrowY = y + math.floor((getTextManager():getFontHeight(font) - size) / 2)
        local color = trendColor(status, track.trend)
        local texture = getTexture(TEXTURE_BY_TREND[track.trend])
        self:drawTextureScaled(texture, arrowX, arrowY, size, size, a, color.r, color.g, color.b)
        self.textRight = math.max(self.textRight or 0, arrowX + size + 10)
    end
end

local originalDoDrawItem = ISHealthBodyPartListBox.doDrawItem

function ISHealthBodyPartListBox:doDrawItem(y, item, alt)
    self.healthAwareBodyPart = item.item.bodyPart
    local nextY = originalDoDrawItem(self, y, item, alt)
    self.healthAwareBodyPart = nil
    return nextY
end

Events.EveryOneMinute.Add(sampleLocalPlayers)
