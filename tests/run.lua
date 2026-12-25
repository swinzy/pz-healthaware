-- Runs the mod against the game's own ISHealthPanel.lua with a stubbed engine.
-- Usage: lua tests/run.lua <game media folder>
local media = assert(arg[1], "usage: lua tests/run.lua <game media folder>")
local root = arg[0]:gsub("tests/run%.lua$", "")
if root == "" then root = "./" end

local realRequire = require
function require(name) if name:find("/") then return true end return realRequire(name) end

local Element = {}
Element.__index = Element
function Element:derive() local c = setmetatable({}, self) c.__index = c return c end
function Element:getWidth() return 400 end
local lines, arrows = {}, {}
function Element:drawText(str) lines[#lines + 1] = str end
function Element:drawTextureScaled(texture, _, _, _, _, _, r, g)
    arrows[#lines] = texture:match("_(%a+)%.png") .. (r > 0.8 and " worse" or g > 0.8 and " better" or "")
end
function Element:drawRect() end
function Element:drawRectBorder() end
ISUIElement, ISPanelJoypad, ISBodyPartPanel, ISScrollingListBox = Element, Element, Element, Element
ISBaseTimedAction, ISBaseObject = Element, Element
UIFont = { Small = 1 }
local textManager = {
    getFontHeight = function() return 20 end,
    MeasureStringX = function(_, _, s) return #s * 8 end,
}
function getTextManager() return textManager end
function getDebug() return false end
function isDebugEnabled() return false end
local text = { UI_Yes = "Yes", UI_No = "No" }
for _, name in ipairs({ "IG_UI", "ContextMenu" }) do
    for line in io.lines(media .. "/lua/shared/Translate/EN/" .. name .. ".json") do
        local k, v = line:match('^%s*"([%w_]+)":%s*"(.*)",?%s*$')
        if k then text[k] = v end
    end
end
function getText(k) return text[k] or k end
function getTexture(path) return path end
local client, now = true, 100
function isClient() return client end
function getGameTime() return { getWorldAgeHours = function() return now end } end
function round(v) return v end
SandboxVars = { InjurySeverity = 2 }
CharacterTrait = { FAST_HEALER = "fast", SLOW_HEALER = "slow" }
BodyPartType = {
    getDisplayName = function() return "Neck" end,
    ToIndex = function() return 9 end,
    getBleedingTimeModifyer = function() return 1.5 end,
}
function instanceItem() return { getBandagePower = function() return 4 end } end
ISTimedActionQueue = { getTimedActionQueue = function() return nil end }
local sampler
local event = { Add = function() end }
Events = setmetatable({ EveryOneMinute = { Add = function(f) sampler = f end } }, { __index = function() return event end })

dofile(media .. "/lua/client/XpSystem/ISUI/ISHealthPanel.lua")
dofile(root .. "Contents/mods/HealthAware/42/media/lua/client/HealthAware.lua")

local character = { traits = {}, isLocal = true }
function character:hasTrait(t) return self.traits[t] == true end
function character:isLocalPlayer() return self.isLocal end
function character:getPlayerNum() return 0 end
function character:isDead() return false end

local FIELDS = { "PlantainFactor", "ComfreyFactor", "GarlicFactor", "ScratchTime", "CutTime", "DeepWoundTime", "BiteTime",
    "AdditionalPain", "Stiffness", "BleedingTime", "FractureTime", "SplintFactor", "BandageLife",
    "WoundInfectionLevel", "BurnTime", "StitchTime" }
local v
local part = { getParentChar = function() return character end, getIndex = function() return 9 end,
    getType = function() return 9 end, getBandageType = function() return "Base.Bandage" end,
    isNeedBurnWash = function() return false end }
for _, f in ipairs(FIELDS) do part["get" .. f] = function() return v[f] or 0 end end
local FLAGS = { scratched = "ScratchTime", isCut = "CutTime", deepWounded = "DeepWoundTime", bitten = "BiteTime",
    bleeding = "BleedingTime", stitched = "StitchTime", isInfectedWound = "WoundInfectionLevel" }
for name, f in pairs(FLAGS) do part[name] = function() return (v[f] or 0) > 0 and not v.bandaged end end
for _, name in ipairs({ "bandaged", "haveBullet", "haveGlass" }) do part[name] = function() return v[name] == true end end
local bodyDamage = { getHealth = function() return v.health or 100 end,
    getBodyParts = function() return { size = function() return 1 end, get = function() return part end } end }
function character:getBodyDamage() return bodyDamage end
function character:getBodyDamageRemote() return bodyDamage end
function getNumActivePlayers() return 1 end
function getSpecificPlayer() return character end

local panel = setmetatable({ character = character, doctorLevel = 10,
    healthPanel = { javaObject = { getDamageStatusString = function() return "Minor damage" end } } }, ISHealthPanel)
local list = setmetatable({ parent = panel, drawText = panel.drawText }, ISHealthBodyPartListBox)

local function draw()
    lines, arrows = {}, {}
    list:doDrawItem(0, { item = { bodyPart = part }, itemindex = 1, height = 20 }, false)
    local out = {}
    for i = 2, #lines do out[#out + 1] = lines[i] .. (arrows[i] and " [" .. arrows[i] .. "]" or "") end
    return table.concat(out, "\n")
end
local function check(name, got, want)
    if got ~= want then error(name .. "\n--- got\n" .. got .. "\n--- want\n" .. want, 2) end
    print("ok  " .. name)
end
local function minutes(n, step)
    for _ = 1, n do now = now + 1 / 60 if step then step() end sampler() end
end

v = { ScratchTime = 18, CutTime = 10, DeepWoundTime = 11.5, BiteTime = 40, AdditionalPain = 60, Stiffness = 63,
    BleedingTime = 17.25, FractureTime = 40, WoundInfectionLevel = 0.05, BurnTime = 25, StitchTime = 30,
    haveBullet = true, haveGlass = true, PlantainFactor = 21 }
check("all statuses", draw(), [[
- Plantain Poultice 100%
- Scratched (Severe) 90%
- Laceration 50%
- Deep Wound  (Severe) 50%
- Bitten 50%
- Heavy Pain 60%
- Muscle Strain 63%
- Bleeding 50%
- Fracture  (Moderate) 50%
- Infected <1%
- Lodged Bullet Yes
- Burned 25%
- Stitched (Need Time) 75%
- Lodged Glass Shards Yes]])

panel.doctorLevel = 0
v = { ScratchTime = 18, CutTime = 10, DeepWoundTime = 11.5, FractureTime = 40, StitchTime = 30, Stiffness = 63 }
check("First Aid limits", draw(), [[
- Scratched
- Laceration
- Deep Wound 
- Muscle Strain 63%
- Fracture 
- Stitched]])
panel.doctorLevel = 4
v = { SplintFactor = 2, FractureTime = 40 }
check("splint limit, level 4", draw(), "- Splinted ")
panel.doctorLevel = 5
check("splint limit, level 5", draw(), "- Splinted  (Moderate) 50%")

panel.doctorLevel = 10
v = { Stiffness = 50 }
now = now + 10
minutes(1)
check("no trend before a change", draw(), "- Muscle Strain 50%")
minutes(2, function() v.Stiffness = v.Stiffness - 0.01 end)
check("falling", draw(), "- Muscle Strain 49% [Down better]")
minutes(10)
check("held between steps", draw(), "- Muscle Strain 49% [Down better]")
minutes(10)
check("steady", draw(), "- Muscle Strain 49% [Steady]")
minutes(1, function() v.Stiffness = v.Stiffness + 2.5 end)
check("rising", draw(), "- Muscle Strain 52% [Up worse]")

v = { bandaged = true, BandageLife = 8 }
minutes(1)
minutes(1, function() v.BandageLife = 4 end)
check("bandage against its peak", draw(), "- Bandaged 50% [Down worse]")
v.BandageLife = 0
check("dirty bandage", draw(), "- Dirty Bandage 0% [Down worse]")

character.traits.slow = true
SandboxVars.InjurySeverity = 3
v = { CutTime = 22.5 }
now = now + 10
check("trait and sandbox maximum", draw(), "- Laceration (Severe) 50%")
character.traits = {}
SandboxVars.InjurySeverity = 2

character.isLocal = false
v = { BurnTime = 50 }
check("other player, first look", draw(), "- Burned 50%")
now = now + 1 / 60
v.BurnTime = 49
draw()
for _ = 1, 30 do now = now + 1 / 60 draw() end
check("other player keeps last trend", draw(), "- Burned 49% [Down better]")

character.isLocal = true
v = { health = 72.5 }
lines, arrows = {}, {}
panel:drawText("Minor damage", 0, 0, 1, 1, 1, 1, UIFont.Small)
panel:drawText("Overall Body Status", 0, 0, 1, 1, 1, 1, UIFont.Small)
check("overall status", table.concat(lines, "\n"), "Minor damage 72%\nOverall Body Status")
