-- ==========================================================
--  StorageScreen
--  The screen on the end of the skid: charge / capacity of the packs in it, and how far they are
--  discharged. Written with the game's own 3D letters, only on clients, only near the camera and
--  only when the text has changed.
-- ==========================================================

StorageScreen = {}
local M = StorageScreen

local DISTANCE = 20
local INTERVAL = 500                    -- ms
local WIDTH = 0.33                      -- m
local LINES = {
    {y = 0.02, size = 0.04, color = {0.95, 0.97, 0.97, 1}},
    {y = -0.03, size = 0.03, color = {0.25, 0.85, 0.65, 1}},
    {y = -0.07, size = 0.024, color = {1, 0.6, 0.1, 1}}         -- upkeep, only when something is due
}
local EMISSION = 0.6
local SLASH_ANGLE, SLASH_LENGTH = math.rad(68), 1.8

local screens = {}
local nextUpdate = 0

function M.add(object, node)
    if node ~= nil and node ~= 0 and object.isClient and g_dedicatedServer == nil then
        screens[object] = {node = node}
    end
end

function M.remove(object)
    screens[object] = nil           -- the letters go with the model
end

function M.reset()
    screens, nextUpdate = {}, 0
end

function M.getTexts(slots, numSlots, isOff)
    local totals = PowerStorage.getTotals(slots, numSlots)
    if not (totals.capacity > 0) then
        return "- / - kWh", string.format(g_i18n:getText("psa_screen_discharged"), "-")
    end
    local discharged = math.min(math.max(1 - totals.charge / totals.capacity, 0), 1) * 100
    return string.format("%.0f / %.0f kWh", totals.charge, totals.capacity), isOff and g_i18n:getText("psa_screen_off") or
        string.format(g_i18n:getText("psa_screen_discharged"), string.format("%.0f %%", discharged))
end

--- Width of a text of size 1, counted as CharacterLine does.
local function getWidth(font, text)
    local width = 0
    for i = 1, #text do
        local char = text:sub(i, i)
        local data = font.characterToCharacterData[char] or font.characterToCharacterData[char:lower()] or {}
        local spacingX, spacingY = data.spacingX or font.spacingX, data.spacingY or font.spacingY
        width = width + (1 - spacingX * 2) / (1 - spacingY * 2) + font.charToCharSpace * spacingX / (data.realSpacingX or spacingY)
    end
    return math.max(width, 0.001)
end

local function setText(screen, index, text)
    local line = screen[index]
    if line == nil then
        local font = g_materialManager:getFontMaterial("GENERIC")
        if font == nil or font.characterShape == nil then
            return
        end
        local group = createTransformGroup("screenLine" .. index)
        link(screen.node, group)
        setTranslation(group, 0, LINES[index].y, 0)
        line = {font = font, characters = CharacterLine.new(group, font, 24)}
        line.characters:setUseNormalMap(false)
        line.characters:setColor(LINES[index].color, nil, EMISSION)
        line.characters:setTextAlignment(RenderText.ALIGN_CENTER)
        line.characters:setTextVerticalAlignment(RenderText.VERTICAL_ALIGN_MIDDLE)
        for _, shape in ipairs(line.characters.characters) do
            setShapeDecalLayer(shape, 2)
            setClipDistance(shape, DISTANCE + 5)
        end
        screen[index] = line
    end
    if line.text ~= text then
        line.text = text
        line.characters:setSizeAndScale(math.min(LINES[index].size, WIDTH / getWidth(line.font, text)), 1, 1)
        -- The font has no slash: a dash, longer and turned up
        line.characters:setText((text:gsub("/", "-")))
        for i, shape in ipairs(line.characters.characters) do
            local isSlash = text:sub(#text - i + 1, #text - i + 1) == "/"
            setRotation(shape, 0, 0, isSlash and SLASH_ANGLE or 0)
            if isSlash then
                local scaleX, scaleY, scaleZ = getScale(shape)
                setScale(shape, scaleX * SLASH_LENGTH, scaleY, scaleZ)
            end
        end
    end
end

function M.update()
    if g_time < nextUpdate or next(screens) == nil then
        return
    end
    nextUpdate = g_time + INTERVAL
    local camera = g_cameraManager:getActiveCamera()
    if camera == nil or camera == 0 then
        return
    end
    local cx, cy, cz = getWorldTranslation(camera)
    for object, screen in pairs(screens) do
        if PowerStorage.isLive(object) then
            local x, y, z = getWorldTranslation(screen.node)
            if (x - cx) ^ 2 + (y - cy) ^ 2 + (z - cz) ^ 2 < DISTANCE ^ 2 then
                local first, second = M.getTexts(object.powerStorage.slots, object.powerStorage.numSlots,
                    object.powerStorage.settings.isOff)
                setText(screen, 1, first)
                setText(screen, 2, second)
                local care = StorageCare.getScreenText(object.powerStorage.care)
                if care ~= nil or screen[3] ~= nil then
                    setText(screen, 3, care or "")
                end
            end
        end
    end
end
