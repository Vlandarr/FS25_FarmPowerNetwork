-- ==========================================================
--  StorageSettings
--  What the player sets on a cabinet or skid: on or off, charging from the grid, how far the grid
--  and everything else may charge it, the reserve and selling. A unit keeps its settings on the way back to the shop, on a trailer and in savegames.
--
--    isOff      no supply, no charging of any kind. Doors, packs and ageing go on.
--    gridMode   charging from the grid: OFF, NIGHT (hours of the ADS night rate) or ALWAYS
--    gridLimit  the grid charges up to this share, in %
--    sourceLimit  wind, sun and productions charge up to this share, in %. Both: PowerStorage.getFree
--    sellLevel  above this share, in %, what was not bought from the grid is sold. 0 is off.
--               Only at a 350 kW inverter (PowerStorage.sellStored)
--    reserve    below this share, in %, equipment and vehicles get nothing
-- ==========================================================

StorageSettings = {}
local M = StorageSettings

M.POWER, M.GRID_MODE, M.GRID_LIMIT, M.RESERVE, M.SELL, M.SOURCE_LIMIT = 1, 2, 3, 4, 5, 6
M.OFF, M.NIGHT, M.ALWAYS = 0, 1, 2
M.NUM_SETTINGS = 6
M.LOWEST_LIMIT = 10          -- of both limits, in %

local MODE_TEXTS = {[0] = "psa_grid_off", "psa_grid_night", "psa_grid_always"}

function M.new()
    return {isOff = false, gridMode = M.OFF, gridLimit = 50, sourceLimit = 100, reserve = 0, sellLevel = 0}
end

local function toStep(value, low, high, default)
    if value == nil then
        return default
    end
    return math.min(math.max(math.floor(value / 10 + 0.5) * 10, low), high)
end

--- Takes over all values. The table stays, a transport form and its storage unit share it.
function M.copy(from, to)
    if from ~= nil and to ~= nil then
        to.isOff, to.gridMode, to.gridLimit, to.reserve = from.isOff, from.gridMode, from.gridLimit, from.reserve
        to.sellLevel, to.sourceLimit = from.sellLevel, from.sourceLimit
        PowerStorage.invalidate()
    end
end

--- The next choice, back to the first after the last, or the one before.
function M.change(settings, index, isReverse)
    local function step(value, low, high, size)
        value = value + (isReverse and -size or size)
        return value > high and low or value < low and high or value
    end
    if index == M.POWER then
        settings.isOff = not settings.isOff
        PowerStorage.invalidate()
    elseif index == M.GRID_MODE then
        settings.gridMode = step(settings.gridMode, M.OFF, M.ALWAYS, 1)
    elseif index == M.GRID_LIMIT then
        settings.gridLimit = step(settings.gridLimit, M.LOWEST_LIMIT, 100, 10)
    elseif index == M.SOURCE_LIMIT then
        settings.sourceLimit = step(settings.sourceLimit, M.LOWEST_LIMIT, 100, 10)
    elseif index == M.RESERVE then
        settings.reserve = step(settings.reserve, 0, 50, 10)
    elseif index == M.SELL then         -- off, 50 to 90 %
        local level = step(settings.sellLevel == 0 and 40 or settings.sellLevel, 40, 90, 10)
        settings.sellLevel = level == 40 and 0 or level
    else
        return false
    end
    return true
end

function M.getText(settings, index)
    if index == M.POWER then
        return g_i18n:getText(settings.isOff and "psa_switch_on" or "psa_switch_off")
    elseif index == M.GRID_MODE then
        return string.format(g_i18n:getText("psa_set_gridMode"), g_i18n:getText(MODE_TEXTS[settings.gridMode]))
    elseif index == M.GRID_LIMIT then
        return string.format(g_i18n:getText("psa_set_gridLimit"), settings.gridLimit)
    elseif index == M.SOURCE_LIMIT then
        return string.format(g_i18n:getText("psa_set_sourceLimit"), settings.sourceLimit)
    elseif index == M.SELL then
        return settings.sellLevel == 0 and g_i18n:getText("psa_set_sellOff") or string.format(g_i18n:getText("psa_set_sell"), settings.sellLevel)
    end
    return string.format(g_i18n:getText("psa_set_reserve"), settings.reserve)
end

--- The value alone, for the wheel, and whether it does anything.
function M.getValue(settings, index)
    if index == M.GRID_MODE then
        return g_i18n:getText(MODE_TEXTS[settings.gridMode]), settings.gridMode ~= M.OFF
    elseif index == M.GRID_LIMIT then
        return string.format("%d %%", settings.gridLimit), settings.gridMode ~= M.OFF
    elseif index == M.SOURCE_LIMIT then
        return string.format("%d %%", settings.sourceLimit), settings.sourceLimit < 100
    elseif index == M.RESERVE then
        return string.format("%d %%", settings.reserve), settings.reserve > 0
    end
    return settings.sellLevel == 0 and g_i18n:getText("psa_grid_off") or string.format("> %d %%", settings.sellLevel), settings.sellLevel > 0
end

--- Lines for the info box: only what differs from a unit that just stores and supplies.
function M.addInfoLines(add, settings, unit)
    if settings.isOff then
        add(g_i18n:getText("psa_info_switch"), g_i18n:getText("psa_info_off"))
    end
    if settings.gridMode ~= M.OFF then
        add(g_i18n:getText("psa_info_grid"), string.format("%s, %d %%", g_i18n:getText(MODE_TEXTS[settings.gridMode]), settings.gridLimit))
    end
    if settings.sourceLimit < 100 then
        add(g_i18n:getText("psa_info_sourceLimit"), string.format("%d %%", settings.sourceLimit))
    end
    if settings.reserve > 0 then
        add(g_i18n:getText("psa_info_reserve"), string.format("%d %%", settings.reserve))
    end
    if settings.sellLevel > 0 then
        local isPossible = unit == nil or PowerStorage.getIsAtSellingInverter(unit)
        add(g_i18n:getText("psa_info_sell"), string.format(g_i18n:getText(isPossible and "psa_info_sellAbove" or "psa_info_sellNoInverter"), settings.sellLevel))
    end
end

-- ----------------------------------------------------------
--  Savegame and network
-- ----------------------------------------------------------
function M.registerSavegamePaths(schema, basePath)
    schema:register(XMLValueType.BOOL, basePath .. "#isOff", "Switched off")
    schema:register(XMLValueType.INT, basePath .. "#gridMode", "Charging from the grid: 0 off, 1 at night, 2 always")
    schema:register(XMLValueType.INT, basePath .. "#gridLimit", "The grid charges up to this level in percent")
    schema:register(XMLValueType.INT, basePath .. "#sourceLimit", "Wind, sun and productions charge up to this level in percent")
    schema:register(XMLValueType.INT, basePath .. "#reserve", "Level in percent that is kept")
    schema:register(XMLValueType.INT, basePath .. "#sellLevel", "Sells above this level in percent, 0 off")
end

function M.save(settings, xmlFile, key)
    xmlFile:setValue(key .. "#isOff", settings.isOff)
    xmlFile:setValue(key .. "#gridMode", settings.gridMode)
    xmlFile:setValue(key .. "#gridLimit", settings.gridLimit)
    xmlFile:setValue(key .. "#sourceLimit", settings.sourceLimit)
    xmlFile:setValue(key .. "#reserve", settings.reserve)
    xmlFile:setValue(key .. "#sellLevel", settings.sellLevel)
end

function M.load(settings, xmlFile, key)
    local mode = xmlFile:getValue(key .. "#gridMode")
    settings.isOff = xmlFile:getValue(key .. "#isOff", settings.isOff)
    PowerStorage.invalidate()
    settings.gridMode = MODE_TEXTS[mode] ~= nil and mode or settings.gridMode
    settings.gridLimit = toStep(xmlFile:getValue(key .. "#gridLimit"), M.LOWEST_LIMIT, 100, settings.gridLimit)
    settings.sourceLimit = toStep(xmlFile:getValue(key .. "#sourceLimit"), M.LOWEST_LIMIT, 100, settings.sourceLimit)
    settings.reserve = toStep(xmlFile:getValue(key .. "#reserve"), 0, 50, settings.reserve)
    local sellLevel = xmlFile:getValue(key .. "#sellLevel", 0)
    settings.sellLevel = sellLevel > 0 and toStep(sellLevel, 50, 90) or 0
end

function M.write(settings, streamId)
    streamWriteBool(streamId, settings.isOff)
    streamWriteUIntN(streamId, settings.gridMode, 2)
    streamWriteUIntN(streamId, settings.gridLimit / 10, 4)
    streamWriteUIntN(streamId, settings.sourceLimit / 10, 4)
    streamWriteUIntN(streamId, settings.reserve / 10, 4)
    streamWriteUIntN(streamId, settings.sellLevel / 10, 4)
end

function M.read(settings, streamId)
    local isOff = streamReadBool(streamId)
    if isOff ~= settings.isOff then
        settings.isOff = isOff
        PowerStorage.invalidate()
    end
    settings.gridMode = streamReadUIntN(streamId, 2)
    settings.gridLimit = streamReadUIntN(streamId, 4) * 10
    settings.sourceLimit = streamReadUIntN(streamId, 4) * 10
    settings.reserve = streamReadUIntN(streamId, 4) * 10
    settings.sellLevel = streamReadUIntN(streamId, 4) * 10
end

-- ----------------------------------------------------------
--  The panel behind the left door: the rotary switch, and the front of the climate control. On that from
--  top to bottom: one marker for the other settings (StorageWheel.lua), and the points of StorageService.lua
-- ----------------------------------------------------------
-- x to the right, y up from the middle of the front, z out of it, in metres on the front of the LFP cabinet and the skid.
-- For one of another size the XML has #offset, from #node to the middle of the front, and #scale, its height by theirs
local MENU_PLACE = {0, 0.455, 0.03}
local CARE_PLACES = {fill = {0, 0.15, 0.03}, service = {0, -0.1, 0.03}, filter = {0, -0.325, 0.03}, drain = {0, -0.485, 0.03}}

function M.registerPanelPaths(schema, key)
    schema:register(XMLValueType.NODE_INDEX, key .. ".panel#switchNode", "Rotary switch, turns around Z")
    schema:register(XMLValueType.NODE_INDEX, key .. ".panel#node", "Front of the climate control")
    schema:register(XMLValueType.INT, key .. ".panel#door", "Door that has to be open")
    schema:register(XMLValueType.VECTOR_TRANS, key .. ".panel#offset", "Middle of the front, from the node", "0 0 0")
    schema:register(XMLValueType.FLOAT, key .. ".panel#scale", "Height of the front, by that of the LFP cabinet", 1)
end

function M.loadPanel(xmlFile, key, components, mappings)
    local switch = xmlFile:getValue(key .. ".panel#switchNode", nil, components, mappings)
    local node = xmlFile:getValue(key .. ".panel#node", nil, components, mappings)
    if switch == nil or node == nil then
        return nil
    end
    local offset, scale = xmlFile:getValue(key .. ".panel#offset", "0 0 0", true), xmlFile:getValue(key .. ".panel#scale", 1)
    local function getOffset(place)
        return {offset[1] + place[1] * scale, offset[2] + place[2] * scale, offset[3] + place[3]}
    end
    local menu = getOffset(MENU_PLACE)
    local panel = {switch = switch, door = xmlFile:getValue(key .. ".panel#door"), entries = {{markerNode = switch, markerOffset = {0, 0, 0.03}}}}
    for index = M.GRID_MODE, M.NUM_SETTINGS do
        panel.entries[index] = {markerNode = node, markerOffset = menu}
    end
    panel.menu = {markerNode = node, markerOffset = menu}
    panel.care = {}
    for name, place in pairs(CARE_PLACES) do
        panel.care[name] = {markerNode = node, markerOffset = getOffset(place)}
    end
    return panel
end

function M.getIsPanelOpen(unit)
    local panel = unit.powerStorage.panel
    if panel == nil then
        return false
    end
    local door = unit.powerStorage.doors[panel.door]
    return door == nil or door.isOpen
end

--- Upright is on, across is off.
function M.showSwitch(unit)
    local storage = unit.powerStorage
    if storage ~= nil and storage.panel ~= nil then
        setRotation(storage.panel.switch, 0, 0, storage.settings.isOff and 0 or math.pi / 2)
    end
end
