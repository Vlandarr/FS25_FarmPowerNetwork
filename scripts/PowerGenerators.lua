-- ==========================================================
--  PowerGenerators
--  Wind turbines and solar panels charge the farm's storage nearby instead of being paid.
--
--  The game pays them once an hour: income x weather x days per month (PlaceableIncomePerHour).
--  That money is turned back into electricity at the base game's price for electric charge. What
--  fits into the storage is not paid. The rest is paid by the game when a 350 kW inverter is near, and
--  lost otherwise (PowerStorage.CONFIG.INVERTER_RULE; without the rule the game always pays it).
--
--  * Only what wind and sun earn. A fixed income (rent, a restaurant) stays money.
--  * PowerLedger attributes each generator's share before nearby units receive the combined charge.
--  * The payout does not depend on the difficulty, so the plain price is used here.
--  * Near: in range of an inverter from the edge of the area the generator takes up. For a
--    large turbine that includes the width of its rotor.
--  * Off: modSettings/FS25_FarmPowerNetwork.xml, windAndSolar#chargeStorage="false".
-- ==========================================================

PowerGenerators = {}
local M = PowerGenerators

local EPSILON = 1e-9
local isInstalled = false

--- Income per hour from wind and sun, and all of it.
local function getIncome(placeable)
    local wind, solar = placeable.spec_windTurbine, placeable.spec_solarPanels
    if wind == nil and (solar == nil or not solar.hasSolarPanels) then
        return 0, 0
    end
    local total = placeable:getIncomePerHour()
    return math.max(total - (placeable.spec_incomePerHour.incomePerHour or 0), 0), total
end

--- Distance on the ground from the generator's edge to a point in its own axes.
local function getEdgeDistance(placeable, px, pz)
    local distance = math.sqrt(px * px + pz * pz)
    local placement = placeable.spec_placement
    for _, area in ipairs(placement ~= nil and placement.testAreas or {}) do
        local dx, dz, angle = px - area.center.x, pz - area.center.z, area.rotYOffset or 0
        local side = math.abs(dx * math.cos(angle) - dz * math.sin(angle)) - area.size.x / 2
        local ahead = math.abs(dx * math.sin(angle) + dz * math.cos(angle)) - area.size.z / 2
        side, ahead = math.max(side, 0), math.max(ahead, 0)
        distance = math.min(distance, math.sqrt(side * side + ahead * ahead))
    end
    return distance
end

--- The same to a point on the map.
function M.getDistance(placeable, x, z)
    local _, y, _ = getWorldTranslation(placeable.rootNode)
    local px, _, pz = worldToLocal(placeable.rootNode, x, y, z)
    return getEdgeDistance(placeable, px, pz)
end

--- As it would be with the generator at another place, turned by yaw.
function M.getDistanceAt(placeable, atX, atZ, yaw, x, z)
    local dx, dz = x - atX, z - atZ
    return getEdgeDistance(placeable, dx * math.cos(yaw) - dz * math.sin(yaw), dx * math.sin(yaw) + dz * math.cos(yaw))
end

local function getHour()
    local environment = g_currentMission.environment
    return (environment.currentMonotonicDay or environment.currentDay or 0) * 24 + (environment.currentHour or 0)
end

--- kWh this unit got from wind and sun at the last full hour.
function M.getLastHour(unit)
    PowerStorage.flush()
    local received = unit.powerStorage.received
    return received ~= nil and getHour() <= received.hour and received.kWh or 0
end

local function setReceived(unit, hour, kWh)
    if unit.powerStorage ~= nil then
        unit.powerStorage.received = {hour = hour, kWh = kWh}
    end
end

local received = {}         -- units whose clients don't know yet

--- Called by PowerStorage.flush.
function M.onStored(unit, kWh)
    setReceived(unit, getHour(), M.getLastHour(unit) + kWh)
    received[unit] = true
end

local function store(placeable, kWh)
    local list = PowerStorage.getUnitsAround(placeable)
    -- All that reach the same storage fill it together, once.
    return PowerStorage.storeLater(kWh, list)
end

--- After the full hour, once for each unit, however many generators charged it.
function M.sendReceived()
    PowerStorage.flush()
    if next(received) == nil then
        return
    end
    for unit in pairs(received) do
        if PowerStorage.isLive(unit) then
            g_server:broadcastEvent(StorageReceivedEvent.new(unit, unit.powerStorage.received.hour, unit.powerStorage.received.kWh))
        end
    end
    received = {}
end

function M.reset()
    received = {}
end

--- Takes the place of PlaceableIncomePerHour.onHourChanged.
local function onHourChanged(self, superFunc)
    local spec = self.spec_incomePerHour
    if not self.isServer or not spec.isFinished or self:getOwnerFarmId() == FarmlandManager.NO_OWNER_FARM_ID then
        return superFunc(self)
    end
    local income, total = getIncome(self)
    local adjustment = g_currentMission.environment.timeAdjustment
    local fillType = g_fillTypeManager:getFillTypeByIndex(g_fillTypeManager:getFillTypeIndexByName(PowerStorage.FILL_TYPE_NAME))
    local price = fillType ~= nil and fillType.pricePerLiter or 0
    if not (income > 0 and adjustment > 0 and price > 0) then
        return superFunc(self)
    end
    local kWh = income * adjustment / price
    local stored = PowerStorage.CONFIG.GENERATORS_CHARGE and store(self, kWh) or 0
    local maySell = PowerStorage.getMaySell(self)
    local left = stored >= kWh - EPSILON and 0 or 1 - stored / kWh
    local kind = self.spec_windTurbine ~= nil and "wind" or "solar"
    PowerLedger.recordFlow(self:getOwnerFarmId(), kind, self, stored, maySell and kWh * left or 0, maySell and 0 or kWh * left)
    if stored <= 0 and maySell then
        PowerLedger.addSold(self:getOwnerFarmId(), kWh)
        return superFunc(self)
    end
    if maySell then
        PowerLedger.addSold(self:getOwnerFarmId(), kWh * left)
    else
        PowerWaste.add(self:getOwnerFarmId(), self, kWh * left)
        left = 0
    end
    -- The game pays the rest itself, so that it is booked as always.
    local rest = total - income + income * left
    local getIncomePerHour = self.getIncomePerHour
    self.getIncomePerHour = function()
        return rest
    end
    local isDone, message = pcall(superFunc, self)
    self.getIncomePerHour = getIncomePerHour
    if not isDone then
        Logging.error("PowerStorage: paying the rest of the income failed: %s", tostring(message))
    end
end

function M.installHooks()
    if isInstalled then
        return
    end
    if PlaceableIncomePerHour == nil or PlaceableIncomePerHour.onHourChanged == nil then
        Logging.warning("PowerStorage: wind turbines and solar panels can't charge storage in this version of the game")
        return
    end
    isInstalled = true
    PlaceableIncomePerHour.onHourChanged = Utils.overwrittenFunction(PlaceableIncomePerHour.onHourChanged, onHourChanged)
end

-- ----------------------------------------------------------
--  Network event: what a unit got, for its info box. Whoever joins sees it from the next hour.
-- ----------------------------------------------------------
StorageReceivedEvent = {}
local StorageReceivedEvent_mt = Class(StorageReceivedEvent, Event)
InitEventClass(StorageReceivedEvent, "StorageReceivedEvent")

function StorageReceivedEvent.emptyNew()
    return Event.new(StorageReceivedEvent_mt)
end

function StorageReceivedEvent.new(unit, hour, kWh)
    local self = StorageReceivedEvent.emptyNew()
    self.unit, self.hour, self.kWh = unit, hour, kWh
    return self
end

function StorageReceivedEvent:writeStream(streamId, connection)
    NetworkUtil.writeNodeObject(streamId, self.unit)
    streamWriteInt32(streamId, self.hour)
    streamWriteFloat32(streamId, self.kWh)
end

function StorageReceivedEvent:readStream(streamId, connection)
    self.unit = NetworkUtil.readNodeObject(streamId)
    self.hour = streamReadInt32(streamId)
    self.kWh = streamReadFloat32(streamId)
    self:run(connection)
end

function StorageReceivedEvent:run(connection)
    if connection:getIsServer() and self.unit ~= nil then
        setReceived(self.unit, self.hour, self.kWh)
    end
end
