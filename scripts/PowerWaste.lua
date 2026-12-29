-- ==========================================================
--  PowerWaste
--  Shows where the electricity of wind, sun and productions goes, and tells a farm the first time one of
--  them loses some for want of an inverter (PowerStorage.lua, "Electricity of wind, sun and productions").
--
--  * One line in the info box of the production or building. Wind turbines and solar panels without
--    an info box get one while the player stands at them.
--  * One message for each of them, to everyone of that farm. FS25_FarmPowerNetwork.xml in the savegame
--    keeps which have been named, so loading the game doesn't bring them back.
--  * While a wind turbine or solar panel is being placed: the red text at the cursor, as the game shows it
--    for a manure heap without a barn, when no inverter is in range. It can be placed all the same.
--  The line is worked out from what stands where, so clients show the same as the server.
-- ==========================================================

PowerWaste = {}
local M = PowerWaste

local INTERVAL_MS = 500
local REACH = 4                 -- m from the edge of a wind turbine or solar panel

local isInstalled = false
local told = {}                 -- unique id of the placeable = true, on the server
local FILE_NAME = "/FS25_FarmPowerNetwork.xml"
local box, shown, nextSearch = nil, nil, 0

--- Lost for want of an inverter that can sell it.
function M.add(farmId, placeable, kWh)
    local id = placeable.uniqueId or placeable
    if not (kWh > 0) or told[id] then
        return
    end
    told[id] = true
    local hasInverter = PowerStorage.getPlaceOf(placeable).hasInverter
    local event = PowerWasteEvent.new(farmId, placeable:getName() or "", hasInverter)
    event:run()
    g_server:broadcastEvent(event)
end

--- Reads which have been named, with the map.
function M.load()
    local info = g_currentMission ~= nil and g_currentMission.missionInfo or nil
    local path = info ~= nil and info.savegameDirectory ~= nil and info.savegameDirectory .. FILE_NAME or nil
    if g_server == nil or path == nil or not fileExists(path) then
        return
    end
    local file = loadXMLFile("powerStorageSavegame", path)
    if file == nil or file == 0 then
        return
    end
    local i = 0
    while hasXMLProperty(file, string.format("powerStorage.toldWaste.placeable(%d)", i)) do
        local id = getXMLString(file, string.format("powerStorage.toldWaste.placeable(%d)#uniqueId", i))
        if id ~= nil then
            told[id] = true
        end
        i = i + 1
    end
    PowerLedger.load(file)
    PowerUsage.loadShop(file)
    delete(file)
end

--- Those that still stand.
function M.save(missionInfo)
    local directory = missionInfo ~= nil and missionInfo.savegameDirectory or nil
    local system = g_currentMission ~= nil and g_currentMission.placeableSystem or nil
    if g_server == nil or directory == nil or system == nil then
        return
    end
    local file = createXMLFile("powerStorageSavegame", directory .. FILE_NAME, "powerStorage")
    if file == nil or file == 0 then
        return
    end
    local i = 0
    for _, placeable in ipairs(system.placeables or {}) do
        if placeable.uniqueId ~= nil and told[placeable.uniqueId] then
            setXMLString(file, string.format("powerStorage.toldWaste.placeable(%d)#uniqueId", i), placeable.uniqueId)
            i = i + 1
        end
    end
    PowerLedger.save(file)
    PowerUsage.saveShop(file)
    saveXMLFile(file)
    delete(file)
end

--- Key of the text, nil when there is nothing to say. choice: what the production is set to,
--- "sell", "store", "deliver" or "keep", nil for wind and sun.
function M.getState(placeable, point, choice)
    local farmId = placeable:getOwnerFarmId()
    if farmId == nil or farmId <= 0 or farmId == FarmManager.SPECTATOR_FARM_ID then
        return nil
    end
    local place = PowerStorage.getPlaceOf(placeable)
    local hasUnits
    if point ~= nil then
        hasUnits = #PowerStorage.getUnitsOf(point) > 0
    else
        hasUnits = PowerStorage.CONFIG.GENERATORS_CHARGE and #place.charging > 0
    end
    if choice == "keep" then
        return nil
    elseif choice == "deliver" then
        return hasUnits and "psa_power_stored" or nil
    elseif PowerStorage.getMaySell(placeable, point) then
        local _, needsToSell = PowerStorage.getNeedsInverter(point)
        if hasUnits and choice ~= "sell" then
            return "psa_power_storedSold"
        end
        return needsToSell and "psa_power_sold" or nil      -- otherwise it is as in the game
    elseif not place.hasInverter and not hasUnits then
        return "psa_power_noInverter"
    end
    if not hasUnits and point == nil and PowerStorage.CONFIG.GENERATORS_CHARGE and #place.near > 0 then
        return "psa_power_tooLarge"
    end
    return hasUnits and "psa_power_storedLost" or "psa_power_noStorage"
end

local function getHasGenerator(placeable)
    local solar = placeable.spec_solarPanels
    return placeable.spec_windTurbine ~= nil or solar ~= nil and solar.hasSolarPanels == true
end

-- ----------------------------------------------------------
--  Warning in the construction menu
-- ----------------------------------------------------------
--- The text for this place, nil when nothing would be lost there.
function M.getPlacementWarning(placeable, x, z, yaw)
    if not PowerStorage.CONFIG.INVERTER_RULE or placeable == nil or not getHasGenerator(placeable) or PowerStorage.getIsSmallSolar(placeable) then
        return nil
    end
    local solar, wind = placeable.spec_solarPanels, placeable.spec_windTurbine
    local income = (solar ~= nil and solar.hasSolarPanels and solar.incomePerHour or 0) + (wind ~= nil and wind.incomePerHour or 0)
    if income <= 0 or PowerStorage.getHasInverterAt(g_currentMission:getFarmId(), placeable, x, z, yaw) then
        return nil
    end
    return g_i18n:getText("psa_place_noInverter")
end

local placing = {brush = nil}           -- what was last found out, for one brush: there is only one at a time

--- The game asks here whether it can be placed: nil, or an error and its text. That stays as it is.
local function verifyPlacement(brush, superFunc, x, y, z, yaw, ...)
    local problem, message = superFunc(brush, x, y, z, yaw, ...)
    local placeable = brush.placeable
    if problem ~= nil or x == nil or z == nil then
        placing.brush = nil
        return problem, message
    end
    yaw = yaw or 0
    if placing.brush ~= brush or placing.placeable ~= placeable or placing.x ~= x or placing.z ~= z or placing.yaw ~= yaw
        or g_time >= placing.nextCheck then
        placing.brush, placing.placeable, placing.x, placing.z, placing.yaw = brush, placeable, x, z, yaw
        placing.nextCheck = g_time + INTERVAL_MS
        placing.warning = M.getPlacementWarning(placeable, x, z, yaw)
    end
    placing.isAsked = true
    return problem, message
end

--- The game writes the price or an error at the cursor in here, anew every frame. The warning takes the
--- place of the price and names it, an error of the game stays.
local function updateBrush(brush, superFunc, ...)
    local cursor = brush.cursor
    if cursor == nil or cursor.setMessage == nil or cursor.setErrorMessage == nil then
        return superFunc(brush, ...)
    end
    local price, hasError
    local ownMessage, ownError = rawget(cursor, "setMessage"), rawget(cursor, "setErrorMessage")
    local setMessage, setErrorMessage = cursor.setMessage, cursor.setErrorMessage
    cursor.setMessage = function(target, text, ...)
        price = text
        return setMessage(target, text, ...)
    end
    cursor.setErrorMessage = function(target, text, ...)
        hasError = hasError or text ~= nil
        return setErrorMessage(target, text, ...)
    end
    placing.isAsked = false
    superFunc(brush, ...)
    cursor.setMessage, cursor.setErrorMessage = ownMessage, ownError
    if placing.brush == brush and placing.placeable == brush.placeable and placing.warning ~= nil and not hasError
        and (placing.isAsked or price ~= nil) then
        cursor:setErrorMessage(type(price) == "string" and price ~= "" and string.format("%s (%s)", placing.warning, price) or placing.warning)
    end
end

local function addLine(info, state)
    if state ~= nil then
        table.insert(info, {title = g_i18n:getText("psa_power_title"), text = g_i18n:getText(state),
            accentuate = state == "psa_power_noInverter" or state == "psa_power_noStorage" or state == "psa_power_tooLarge"})
    end
end

local function addPlaceableInfo(self, info)
    if info ~= nil and getHasGenerator(self) then
        addLine(info, M.getState(self))
    end
end

local function addProductionInfo(self, info)
    local fillType = g_fillTypeManager:getFillTypeIndexByName(PowerStorage.FILL_TYPE_NAME)
    if info == nil or fillType == nil or self.owningPlaceable == nil then
        return
    end
    local isDirect, isStored = PowerProductions.getIsSupported(self), PowerProductions.getStoresPower(self)
    if isDirect then
        addLine(info, M.getState(self.owningPlaceable, self, PowerProductions.getIsDistributing(self) and "store" or "sell"))
    elseif isStored then
        local choice = (self.outputFillTypeIdsDirectSell or {})[fillType] and "sell" or (self.outputFillTypeIdsAutoDeliver or {})[fillType] and "deliver" or "keep"
        addLine(info, M.getState(self.owningPlaceable, self, choice))
    end
end

-- ----------------------------------------------------------
--  Info box for wind turbines and solar panels that have none
-- ----------------------------------------------------------
local function findGenerator(player)
    local system = g_currentMission.placeableSystem
    if player == nil or player.rootNode == nil or system == nil or player.getIsInVehicle ~= nil and player:getIsInVehicle() then
        return nil
    end
    local x, _, z = getWorldTranslation(player.rootNode)
    local farmId, best, bestDistance = g_currentMission:getFarmId(), nil, REACH
    for _, placeable in ipairs(system.placeables or {}) do
        if getHasGenerator(placeable) and placeable.rootNode ~= nil and placeable:getOwnerFarmId() == farmId
            and (placeable.spec_infoTrigger == nil or placeable.spec_infoTrigger.infoTriggerNode == nil) then
            local distance = PowerGenerators.getDistance(placeable, x, z)
            if distance < bestDistance then
                best, bestDistance = placeable, distance
            end
        end
    end
    return best
end

function M.update()
    if g_dedicatedServer ~= nil or g_currentMission.hud == nil or g_currentMission.hud.infoDisplay == nil or InfoDisplayKeyValueBox == nil then
        return
    end
    if g_time >= nextSearch then
        nextSearch = g_time + INTERVAL_MS
        shown = findGenerator(g_localPlayer)
    end
    if shown == nil or not PowerStorage.isLive(shown) then
        return
    end
    local info = {}
    addPlaceableInfo(shown, info)
    if #info == 0 then
        return
    end
    box = box or g_currentMission.hud.infoDisplay:createBox(InfoDisplayKeyValueBox)
    box:clear()
    box:setTitle(shown:getName())
    for _, line in ipairs(info) do
        box:addLine(line.title, line.text, line.accentuate)
    end
    box:showNextFrame()
end

function M.reset()
    if box ~= nil and g_currentMission ~= nil and g_currentMission.hud ~= nil and g_currentMission.hud.infoDisplay ~= nil then
        g_currentMission.hud.infoDisplay:destroyBox(box)
    end
    told, box, shown, nextSearch, placing = {}, nil, nil, 0, {brush = nil}
end

--- Has to run while the mod is loaded, before the types of placeables take over the functions.
function M.installHooks()
    if isInstalled then
        return
    end
    isInstalled = true
    if PlaceableInfoTrigger ~= nil and PlaceableInfoTrigger.updateInfo ~= nil then
        PlaceableInfoTrigger.updateInfo = Utils.appendedFunction(PlaceableInfoTrigger.updateInfo, addPlaceableInfo)
    end
    if ProductionPoint ~= nil and ProductionPoint.updateInfo ~= nil then
        ProductionPoint.updateInfo = Utils.appendedFunction(ProductionPoint.updateInfo, addProductionInfo)
    end
    if ConstructionBrushPlaceable ~= nil and ConstructionBrushPlaceable.verifyPlacement ~= nil and ConstructionBrushPlaceable.update ~= nil then
        ConstructionBrushPlaceable.verifyPlacement = Utils.overwrittenFunction(ConstructionBrushPlaceable.verifyPlacement, verifyPlacement)
        ConstructionBrushPlaceable.update = Utils.overwrittenFunction(ConstructionBrushPlaceable.update, updateBrush)
    else
        Logging.warning("PowerStorage: no warning for wind turbines and solar panels placed without an inverter in this version of the game")
    end
    if FSCareerMissionInfo ~= nil and FSCareerMissionInfo.saveToXMLFile ~= nil then
        FSCareerMissionInfo.saveToXMLFile = Utils.appendedFunction(FSCareerMissionInfo.saveToXMLFile, M.save)
    end
end

-- ----------------------------------------------------------
--  Network event: a wind turbine, solar panel or production loses electricity for the first time
-- ----------------------------------------------------------
PowerWasteEvent = {}
local PowerWasteEvent_mt = Class(PowerWasteEvent, Event)
InitEventClass(PowerWasteEvent, "PowerWasteEvent")

function PowerWasteEvent.emptyNew()
    return Event.new(PowerWasteEvent_mt)
end

function PowerWasteEvent.new(farmId, name, hasInverter)
    local self = PowerWasteEvent.emptyNew()
    self.farmId, self.name, self.hasInverter = farmId, name, hasInverter
    return self
end

function PowerWasteEvent:writeStream(streamId, connection)
    streamWriteUIntN(streamId, self.farmId, FarmManager.FARM_ID_SEND_NUM_BITS)
    streamWriteString(streamId, self.name)
    streamWriteBool(streamId, self.hasInverter)
end

function PowerWasteEvent:readStream(streamId, connection)
    self.farmId = streamReadUIntN(streamId, FarmManager.FARM_ID_SEND_NUM_BITS)
    self.name = streamReadString(streamId)
    self.hasInverter = streamReadBool(streamId)
    if connection:getIsServer() then
        self:run()
    end
end

function PowerWasteEvent:run()
    if g_dedicatedServer == nil and g_currentMission ~= nil and g_currentMission:getFarmId() == self.farmId then
        local text = g_i18n:getText(self.hasInverter and "psa_waste_noSale" or "psa_waste_noInverter")
        g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_CRITICAL, string.format(text, self.name))
    end
end

-- ----------------------------------------------------------
--  Network event: the server's settings of the rule, for what clients show
-- ----------------------------------------------------------
PowerRuleEvent = {}
local PowerRuleEvent_mt = Class(PowerRuleEvent, Event)
InitEventClass(PowerRuleEvent, "PowerRuleEvent")

function PowerRuleEvent.emptyNew()
    return Event.new(PowerRuleEvent_mt)
end

function PowerRuleEvent.new(isOn, solarLimit)
    local self = PowerRuleEvent.emptyNew()
    self.isOn, self.solarLimit = isOn, solarLimit
    return self
end

function PowerRuleEvent:writeStream(streamId, connection)
    streamWriteBool(streamId, self.isOn)
    streamWriteFloat32(streamId, self.solarLimit)
end

function PowerRuleEvent:readStream(streamId, connection)
    local isOn, solarLimit = streamReadBool(streamId), streamReadFloat32(streamId)
    if connection:getIsServer() then
        PowerStorage.CONFIG.INVERTER_RULE, PowerStorage.CONFIG.SOLAR_LIMIT = isOn, solarLimit
    end
end

function M.synchronize(connection)
    connection:sendEvent(PowerRuleEvent.new(PowerStorage.CONFIG.INVERTER_RULE, PowerStorage.CONFIG.SOLAR_LIMIT))
end
