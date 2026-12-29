-- ==========================================================
--  StorageChargingStation
--  The base game's charging station, supplied by the farm's storage or by the grid. The way to
--  charge electric vehicles from stored power. Also what the water pump (WaterPump.lua) fills tankers with.
--
--  XML: placeable.storageChargingStation
--    #fillType         what it hands out, ELECTRICCHARGE if nothing is said
--    #kWhPerLiter      power for one litre of it, 1 if nothing is said
--    #storageText #gridText   shown while it runs: where the power comes from
--
--  * Stored power first, from the farm's units at an inverter near it (PowerStorage.lua), free of charge.
--    PowerLedger attributes that share to the charging station or water pump, and what was lost on the way to it.
--  * What they can't give comes from the grid when an EM-100 or EM-150 of the farm hangs within
--    CONFIG.GRID_RANGE_M. ADS bills it like any other power, at its day or night price.
--    ADS itself has no range for the EM-100, it only displays, and its billing needs none.
--  * Neither of them: it does not charge, and says why.
--  * Trigger, prompt, sound and light are the game's (LoadTrigger, PlaceableChargingStation), so
--    whatever charges there charges here. Only this station's own BuyingStation gets other
--    functions, all other stations stay as they are. Litres of electric charge are kWh.
--  * The game asks every frame. What came together is handed over every TRANSFER_MS, at once to the
--    vehicle and from its source, so stopping, saving or a new source loses nothing.
-- ==========================================================

StorageChargingStation = {}
local M = StorageChargingStation

local SPEC = "spec_" .. g_currentModName .. ".storageChargingStation"
local KEY = "placeable.storageChargingStation"
local NEAR = 5                  -- m, where the game's charging station doesn't say how near is near
local TRANSFER_MS = 250
local PAUSE_MS = 1000           -- longer without a call: charging was stopped
local REFRESH_MS = 500          -- text on the screen
local EPSILON = 1e-6
local ALMOST_EMPTY = 0.5        -- clients know the charge a second late
local HOUR_MS = 3600000

M.SPEC = SPEC

local stations = {}

function M.prerequisitesPresent(specializations)
    return SpecializationUtil.hasSpecialization(PlaceableBuyingStation, specializations)
end

function M.registerXMLPaths(schema, basePath)
    local key = basePath .. ".storageChargingStation"
    schema:setXMLSpecializationType("StorageChargingStation")
    schema:register(XMLValueType.STRING, key .. "#fillType", "What it hands out", PowerStorage.FILL_TYPE_NAME)
    schema:register(XMLValueType.FLOAT, key .. "#kWhPerLiter", "Power for one litre of it", 1)
    schema:register(XMLValueType.L10N_STRING, key .. "#storageText", "Shown while the power comes from storage")
    schema:register(XMLValueType.L10N_STRING, key .. "#gridText", "Shown while the power comes from the grid")
    schema:setXMLSpecializationType()
end

function M.registerEventListeners(placeableType)
    for _, name in ipairs({"onLoad", "onFinalizePlacement", "onDelete", "onUpdate"}) do
        SpecializationUtil.registerEventListener(placeableType, name, M)
    end
end

-- ----------------------------------------------------------
--  Sources
-- ----------------------------------------------------------
--- With a list all of them are added to it, else the first is enough.
local function getHasMeter(meters, farmId, x, z, list)
    local hasMeter = false
    for meter in pairs(meters) do
        if PowerStorage.isLive(meter) and meter:getOwnerFarmId() == farmId and meter.rootNode ~= nil and meter.rootNode ~= 0 then
            local mx, _, mz = getWorldTranslation(meter.rootNode)
            if (mx - x) ^ 2 + (mz - z) ^ 2 <= PowerStorage.CONFIG.GRID_RANGE_M ^ 2 then
                if list == nil then
                    return true
                end
                list[meter], hasMeter = true, true
            end
        end
    end
    return hasMeter
end

--- An EM-100 or EM-150 of the farm near enough to connect the station to the grid. All that are go into the list, if there is one.
function M.getHasGrid(station, list)
    if not PowerGrid.getIsReady() then
        return false
    end
    local farmId, meters = station:getOwnerFarmId(), PowerStorage.getAds("ADS_ElectricityMeter")
    local x, _, z = getWorldTranslation(station.rootNode)
    local hasMeter = meters ~= nil and meters.instances ~= nil and getHasMeter(meters.instances, farmId, x, z, list)
    if hasMeter and list == nil then
        return true
    end
    return getHasMeter(PowerMonitor.getMonitors(), farmId, x, z, list) or hasMeter
end

--- What storage can deliver here.
function M.getStored(station)
    local x, _, z = getWorldTranslation(station.rootNode)
    return PowerStorage.getAvailable(station:getOwnerFarmId(), x, z)
end

function M.getHasPower(station, minimum)
    return M.getStored(station) > (minimum or EPSILON) or M.getHasGrid(station)
end

--- Hands it to the vehicle and takes the power for what went in from storage, then from the grid.
local function transfer(station, object, fillUnitIndex, fillType, liters, startMs, endMs, toolType, dischargeInfo)
    local farmId, kWhPerLiter = station:getOwnerFarmId(), station[SPEC].kWhPerLiter
    local stored, hasGrid = M.getStored(station), M.getHasGrid(station)
    if not hasGrid then
        liters = math.min(liters, stored / kWhPerLiter)
    end
    if liters * kWhPerLiter <= EPSILON then
        return 0
    end
    local added = object:addFillUnitFillLevel(object:getOwnerFarmId(), fillUnitIndex, liters, fillType, toolType, dischargeInfo)
    if not (added > 0) then
        return 0
    end
    local x, _, z = getWorldTranslation(station.rootNode)
    local kWh = added * kWhPerLiter
    local covered, lost = PowerStorage.draw(farmId, x, z, kWh)
    PowerLedger.recordUse(farmId, station[WaterPump.SPEC] ~= nil and "pump" or "charger", station, covered, lost)
    local rest = kWh - covered
    if rest > EPSILON then
        if covered > 0 and startMs ~= nil and endMs ~= nil then
            startMs = startMs + (endMs - startMs) * covered / kWh
        end
        PowerGrid.addGridEnergy(farmId, rest, startMs, endMs)
        station[SPEC].gridTime = g_time
    end
    return added
end

--- Takes the place of BuyingStation.addFillLevelToFillableObject. The trigger stops at 0.
local function addFillLevelToFillableObject(station, object, fillUnitIndex, fillType, delta, dischargeInfo, toolType)
    local spec = station[SPEC]
    if fillType ~= spec.fillType or not (delta > 0) then
        return 0
    end
    local work = spec.work
    if work == nil or work.object ~= object or work.fillUnitIndex ~= fillUnitIndex or g_time - work.lastTime > PAUSE_MS then
        -- What ran until now used what was stored until now.
        PowerGrid.settleAll()
        work = {object = object, fillUnitIndex = fillUnitIndex, liters = 0, time = g_time, since = PowerGrid.getTime()}
        spec.work = work
    end
    work.lastTime = g_time
    work.liters = work.liters + delta
    if g_time - work.time < TRANSFER_MS then
        return math.max(delta, 0.001)
    end
    local liters, since, now = work.liters, work.since, PowerGrid.getTime()
    work.liters, work.time, work.since = 0, g_time, now
    return transfer(station, object, fillUnitIndex, fillType, liters, since, now, toolType, dischargeInfo)
end

--- kWh in an hour of the game at the speed of now. A pump that fills in real time has less to do in it the faster time passes.
local function getPower(station)
    local spec = station[SPEC]
    local scale = spec.trigger.useTimeScale and 1 or math.max(g_currentMission:getEffectiveTimeScale(), 1)
    return spec.trigger.fillLitersPerMS * spec.kWhPerLiter * HOUR_MS / scale
end

--- kW that the farm's stations take now, from the grid or out of the batteries.
local function getKW(farmId, isFromGrid)
    local kw = 0
    for station in pairs(stations) do
        local spec = station[SPEC]
        local usesGrid = spec.gridTime ~= nil and g_time - spec.gridTime <= PAUSE_MS
        if usesGrid == isFromGrid and spec.trigger.isLoading and (usesGrid or spec.work ~= nil and g_time - spec.work.lastTime <= PAUSE_MS)
            and PowerStorage.isLive(station) and station:getOwnerFarmId() == farmId then
            local factor = 1
            if not usesGrid then
                local x, _, z = getWorldTranslation(station.rootNode)
                factor = PowerStorage.getSupplyFactor(PowerStorage.getPlaceAt(farmId, x, z)) or 1
            end
            kw = kw + getPower(station) * factor
        end
    end
    return kw
end

--- For the EM-100.
function M.getGridKW(farmId)
    return getKW(farmId, true)
end

--- For the power monitor, with what is lost on the way.
function M.getStorageKW(farmId)
    return getKW(farmId, false)
end

function M.getStations()
    return stations
end

-- ----------------------------------------------------------
--  Messages
-- ----------------------------------------------------------
local function warn(station)
    local x, _, z = getWorldTranslation(station.rootNode)
    local farmId, text = station:getOwnerFarmId(), "psa_station_noPower"
    if not PowerStorage.getHasInverter(farmId, x, z) then
        text = "psa_station_noInverter"
    end
    g_currentMission:showBlinkingWarning(string.format(g_i18n:getText(text), PowerStorage.CONFIG.GRID_RANGE_M), 4000)
end

--- The player here sits in the vehicle that charges, or stands next to the station.
local function getIsConcerned(station, object)
    local player = g_localPlayer
    if player == nil then
        return false
    end
    if player:getIsInVehicle() then
        local vehicle = player:getCurrentVehicle()
        return vehicle ~= nil and (vehicle == object or vehicle == object.rootVehicle)
    end
    local x, y, z = getWorldTranslation(player.rootNode)
    local sx, sy, sz = getWorldTranslation(station.rootNode)
    return MathUtil.vector3Length(x - sx, y - sy, z - sz) < (station.spec_chargingStation ~= nil and station.spec_chargingStation.interactionRadius or NEAR)
end

--- The prompt is there without power as well, and pressing it says what is missing.
local function wrapTrigger(station, trigger)
    local toggleLoading, stopLoading = trigger.toggleLoading, trigger.stopLoading
    function trigger.toggleLoading(self, ...)
        if not self.isLoading and not M.getHasPower(station) then
            if not self.automaticFilling then
                warn(station)
            end
            return
        end
        return toggleLoading(self, ...)
    end
    function trigger.stopLoading(self, ...)
        local object, index = self.currentFillableObject, self.fillUnitIndex
        local isStopped = self.isLoading
        local result = stopLoading(self, ...)
        station[SPEC].work = nil
        if isStopped and self.isClient and PowerStorage.isLive(object) and getIsConcerned(station, object)
            and object:getFillUnitFreeCapacity(index) > ALMOST_EMPTY and not M.getHasPower(station, ALMOST_EMPTY) then
            warn(station)
        end
        return result
    end
end

-- ----------------------------------------------------------
--  Placeable
-- ----------------------------------------------------------
--- The game logs an error when it reads a text that is not there.
local function getText(station, attribute, default)
    return station.xmlFile:hasProperty(KEY .. attribute) and station.xmlFile:getValue(KEY .. attribute, nil, station.customEnvironment) or g_i18n:getText(default)
end

function M:onLoad(savegame)
    local spec = self[SPEC]
    local buyingStation = self:getBuyingStation()
    spec.fillType = g_fillTypeManager:getFillTypeIndexByName(self.xmlFile:getValue(KEY .. "#fillType", PowerStorage.FILL_TYPE_NAME))
    spec.kWhPerLiter = self.xmlFile:getValue(KEY .. "#kWhPerLiter", 1)
    spec.storageText = getText(self, "#storageText", "psa_station_storage")
    spec.gridText = getText(self, "#gridText", "psa_station_grid")
    if buyingStation == nil or spec.fillType == nil or buyingStation.loadTriggers[1] == nil then
        return
    end
    spec.trigger = buyingStation.loadTriggers[1]
    buyingStation.addFillLevelToFillableObject = function(_, ...)
        return addFillLevelToFillableObject(self, ...)
    end
    buyingStation.getAllFillLevels = function()
        return {[spec.fillType] = M.getStored(self) / spec.kWhPerLiter}
    end
    buyingStation.getFillLevel = function(_, fillType)          -- helpers ask whether there is anything
        return fillType == spec.fillType and M.getHasPower(self) and 1 or 0
    end
    buyingStation.getIsFillAllowedToFarm = function(_, farmId)
        return g_currentMission.accessHandler:canFarmAccess(farmId, self)
    end
    wrapTrigger(self, spec.trigger)
end

function M:onFinalizePlacement()
    if self[SPEC].trigger ~= nil and self.propertyState ~= PlaceablePropertyState.CONSTRUCTION_PREVIEW then
        stations[self] = true
    end
end

function M:onDelete()
    stations[self] = nil
end

--- While it charges, below the game's own text: where the power comes from.
function M:onUpdate(dt)
    local spec = self[SPEC]
    if not self.isClient or spec.trigger == nil or not spec.trigger.isLoading or spec.trigger.currentFillableObject == nil then
        return
    end
    if spec.textTime == nil or g_time - spec.textTime > REFRESH_MS then
        spec.textTime = g_time
        spec.text = nil
        if getIsConcerned(self, spec.trigger.currentFillableObject) then
            spec.text = M.getStored(self) > EPSILON and spec.storageText or spec.gridText
        end
    end
    if spec.text ~= nil then
        g_currentMission:addExtraPrintText(spec.text)
    end
end

function M.reset()
    stations = {}
end
