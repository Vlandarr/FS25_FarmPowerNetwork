-- Greenhouses with grid power: when storage can't cover it and the pump has an EM-100 or EM-150, who pays and where it shows up
PowerStorage.CONFIG.MATCH_GAME_PRICE = false
local P, L, U, C, HOUR, now = PowerStorage, PowerLedger, PowerUsage, StorageChargingStation, 3600000, 0
local env = {currentYear = 1, currentPeriod = 3, currentMonotonicDay = 10, currentDay = 10, currentHour = 8, daysPerPeriod = 1, currentDayInPeriod = 1, timeAdjustment = 1, dayTime = 0}
g_currentMission.environment = env now = HOUR * (10 * 24 + 8)
ADS_Config = {ELECTRICITY = {ENABLED = true, DUAL_RATE = false, DAY_PRICE = 1, NIGHT_PRICE = 1, DAY_START_HOUR = 6, NIGHT_START_HOUR = 22, DISPLAY_UPDATE_MS = 0}, COMPONENTS = {VEHICLE_LIFESPAN = 100}}
ADS_RoomProbe = {gameTimeMs = function() return now end} ADS_PowerOutlet = {getSocketOwner = function(o) return o end, getLoadKW = function(o) return o.kw or 0 end}
ADS_WallHeater = {flushElectricity = function() end, getLoadKW = function(c) return c.kw or 0 end, restoring = {}} ADS_Thermal = {flushParked = function() end} ADS_MainsCord = {flushCharge = function() end}
assert(loadfile(ADS_DIR .. "scripts/core/ADS_Electricity.lua"))()
for _, name in ipairs({"ADS_Config", "ADS_RoomProbe", "ADS_PowerOutlet", "ADS_WallHeater", "ADS_Thermal", "ADS_MainsCord", "ADS_Electricity"}) do ADS[name] = _G[name] end
ADS_Electricity.startMission() assert(PowerGrid.installHooks()) PowerGrid.settleAll()
g_server.broadcastEvent = function() end PowerTariff.getPrices = function() return 1, 1 end
L.update()

local function charge(...) return (P.getListTotals({...})) end
local function reset() P.reset() L.reset() L.update() end
--- What a consumer got, what was lost for it, and that the rows make up what left the batteries.
local function flows(kind, object)
    local rows, _, sums = L.getDetails(1, "today")
    local sum = 0
    for _, row in pairs(rows) do sum = sum + row.used end
    near(sum, sums.used)
    local own, lost = rows[L.getSiteKey(kind, object)], rows[L.getSiteKey("transmission", object)]
    return own and own.used or 0, lost and lost.used or 0, sums.used
end
local got, lost
ADS_Config.ELECTRICITY.DUAL_RATE, ADS_Config.ELECTRICITY.DAY_PRICE, ADS_Config.ELECTRICITY.NIGHT_PRICE = true, 1.05, 0.525 PowerTariff.getPrices = function() return 1.05, 0.525 end
g_fillTypeManager.getFillTypeIndexByName = function(_, name) return ({WATER = 9, ELECTRICCHARGE = 7})[name] end
g_currentMission.addMoney = function() error("ADS bills it at the end of the month") end
local houses = {} g_currentMission.productionChainManager = {getProductionPointsForFarmId = function(_, farmId) local list = {} for _, h in ipairs(houses) do if h.owningPlaceable.farmId == farmId then list[#list + 1] = h end end return list end}
local function newHouse(x, z, farmId) local h = {owningPlaceable = newObject(x, z, farmId), level = 0, fills = 0} h.owningPlaceable.spec_greenhouse = {}
    h.storage = {getIsFillTypeSupported = function() return true end, getCapacity = function() return 40000 end, getFreeCapacity = function() return 40000 - h.level end, getFillLevel = function() return h.level end,
        setFillLevel = function(_, v) h.level, h.fills = v, h.fills + 1 end}
    houses[#houses + 1] = h return h end
local em100 = {} ADS.ADS_ElectricityMeter = {instances = em100}
local function newPump(x, farmId) local pump = newObject(x, 0, farmId) WaterPump.onFinalizePlacement(pump) return pump end
local function newEm150(x, farmId) local em = newObject(x, 0, farmId) em[PowerMonitor.SPEC] = {} PowerMonitor.onFinalizePlacement(em) return em end
local function clear() reset() U.reset() WaterPump.reset() PowerMonitor.reset() PowerInverter.reset() houses = {} for meter in pairs(em100) do em100[meter] = nil end end
local function bill(farmId) local r = ADS_Electricity.getReadings()[farmId or 1] or {} return {kWh = r.kWh or 0, day = r.dayKWh or 0, night = r.nightKWh or 0, cost = r.cost or 0} end
--- One hour: litres that arrived, kWh and money from the grid, kWh out of the batteries and lost on the way.
local function hour(house, liters, grid, own, lost)
    local before, level, a, b = bill(house.owningPlaceable.farmId), house.level, flows("irrigation", house.owningPlaceable)
    U.passHour()
    local after, c, d = bill(house.owningPlaceable.farmId), flows("irrigation", house.owningPlaceable)
    near(house.level - level, liters) near(after.kWh - before.kWh, grid) near(c - a, own or 0) near(d - b, lost or 0)
    near(U.getKW(house.owningPlaceable.farmId), (own or 0) + (lost or 0))
    return after.cost - before.cost, after.day - before.day, after.night - before.night
end
local function at(clock) now = HOUR * (10 * 24 + clock) end

-- No inverter anywhere: greenhouse and pump at the same meter, 100 m and no further, either kind
for _, kind in ipairs({"EM-100", "EM-150"}) do
    clear() local house, pump = newHouse(100), newPump(-100) hour(house, 0, 0)
    local meter = kind == "EM-150" and newEm150(0) or newObject(0) if kind == "EM-100" then em100[meter] = true end
    at(12) local cost, day, night = hour(house, 1000, 20) near(cost, 21) near(day, 20) near(night, 0)
    at(23) cost, day, night = hour(house, 1000, 20) near(cost, 10.5) near(day, 0) near(night, 20)
    at(6) near(hour(house, 1000, 20), 21) at(5.99) near(hour(house, 1000, 20), 10.5) at(22) near(hour(house, 1000, 20), 10.5) at(12)
    pump.rootNode.x = -101 hour(house, 0, 0) pump.rootNode.x = -100 house.owningPlaceable.rootNode.x = 101 hour(house, 0, 0) house.owningPlaceable.rootNode.x = 100
    -- Another farm's meter, its greenhouse, a meter that is gone, no billing
    meter.farmId = 2 hour(house, 0, 0) meter.farmId = 1 house.owningPlaceable.farmId = 2 hour(house, 0, 0) house.owningPlaceable.farmId = 1
    meter.isDeleted = true hour(house, 0, 0) meter.isDeleted = nil
    local isReady = PowerGrid.getIsReady PowerGrid.getIsReady = function() return false end hour(house, 0, 0) PowerGrid.getIsReady = isReady
    -- Up to a quarter of the tank
    house.level = 9600 hour(house, 400, 8) hour(house, 0, 0)
    -- A pump that is gone
    house.level = 0 WaterPump.onDelete(pump) hour(house, 0, 0)
end
-- One meter near the pump and another near the greenhouse don't join them
clear() local house = newHouse(300) newPump(0) newEm150(50) newEm150(250) hour(house, 0, 0)

-- In the network of an inverter: stored power first, the grid gives the rest
clear() house = newHouse(-40) local pump, unit, inverter = newPump(40), newUnit(8, 10), newInverter(0) fill(unit, 40)
hour(house, 1000, 0, 20) near(charge(unit), 300) fill(unit, 0) hour(house, 0, 0)
local em = newEm150(140) fill(unit, 1) hour(house, 1000, 12, 8) near(charge(unit), 0) hour(house, 1000, 20) assert(house.fills == 3)
fill(unit, 40) hour(house, 1000, 0, 20) em.rootNode.x = 141 fill(unit, 0) hour(house, 0, 0) em.rootNode.x = 140
-- Down to the reserve, no further
unit.powerStorage.settings.reserve = 50 fill(unit, 26) hour(house, 1000, 12, 8) near(charge(unit), 200) unit.powerStorage.settings.reserve = 0
-- What the inverter says about it
local function line() local info = {} PowerInverter.updateInfo(inverter, function() end, info) for _, row in ipairs(info) do if row.title == "psa_box_water" then return row.text end end end
assert(line() == "psa_box_hasPump") fill(unit, 0) assert(line() == "psa_box_grid") em.farmId = 2 assert(line() == "psa_box_noPower") em.farmId = 1
-- Both ways at once, two pumps and two meters: filled once
newPump(30) newEm150(0) em100[newObject(10)] = true local fills = house.fills hour(house, 1000, 20) assert(house.fills == fills + 1)

-- From another network with 20 % lost, and the grid for the rest without a loss
clear() house = newHouse(-40) newPump(40) newInverter(0) newInverter(900) unit = newUnit(8, 910) newEm150(100) fill(unit, 40) hour(house, 1000, 0, 20, 5) near(charge(unit), 295)
fill(unit, 1.25) hour(house, 1000, 12, 8, 2) near(charge(unit), 0)
-- Joined only by a meter, with an inverter near the greenhouse: stored power as well. Without one only the grid
clear() house = newHouse(-90) newPump(90) newEm150(0) newInverter(-100) unit = newUnit(8, -100) fill(unit, 1) hour(house, 1000, 12, 8)
local far = newHouse(0, 80) fill(unit, 40) house.level = 10000 hour(far, 1000, 20) near(charge(unit), 320)
