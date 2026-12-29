-- What is lost on the way from storage in another network: whose power it is, who pays for it and where it shows up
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
local function same(place, delivered, lost)
    local a, b = P.supply(place, 8)
    near(a, delivered) near(b, lost)
end

-- In range of the same inverter: 8 for 8
local one, unit = newInverter(0), newUnit(8, 90) fill(unit, 40)
same(P.getPlaceAt(1, -50, 0), 8, 0) near(charge(unit), 312)
-- One link and five links, the unit at the far end: still 8 for 8
moveTo(unit, 190) fill(unit, 40) assert(#P.getFarmUnits(1, -50, 0) == 0)
local two = newInverter(100) assert(#P.getFarmUnits(1, -50, 0) == 1) near(P.getAvailable(1, -50, 0), 320) near(P.getAvailable(1, 150, 0), 320)
same(P.getPlaceAt(1, -50, 0), 8, 0) near(charge(unit), 312)
local three = newInverter(200) for i = 3, 5 do newInverter(i * 100) end moveTo(unit, 590) fill(unit, 40)
same(P.getPlaceAt(1, -50, 0), 8, 0) near(charge(unit), 312)
-- A link in the middle breaks: 10 for 8 from there on, and what can arrive is less by as much. Back again, and it is 8 for 8
moveTo(three, 200, 500) fill(unit, 40) near(P.getAvailable(1, -50, 0), 256) near(P.getAvailable(1, 550, 0), 320) same(P.getPlaceAt(1, -50, 0), 8, 2) near(charge(unit), 310)
moveTo(three, 200, 0) fill(unit, 40) same(P.getPlaceAt(1, -50, 0), 8, 0) near(charge(unit), 312)
-- In range of two inverters
moveTo(unit, 190) fill(unit, 40) same(P.getPlaceAt(1, 50, 0), 8, 0)
near(P.supply(P.getPlaceAt(1, 50, 0), 0), 0) near(P.supply(P.getPlaceAt(1, 50, 0), math.huge), 0) near(P.supply(P.getPlaceAt(1, 9000, 0), 8), 0)

-- However small it is, storage supplies it
P.reset() newInverter(0) newInverter(900) unit = newUnit(8, 990) fill(unit, 40)
got, lost = P.supply(P.getPlaceAt(1, -50, 0), 4e-8) near(got, 4e-8, 1e-15) near(lost, 1e-8, 1e-15) near(P.supply(P.getPlaceAt(1, 950, 0), 4e-8), 4e-8, 1e-15)
-- On site first, then the rest. The reserve stays in both groups
reset() newInverter(0) newInverter(900) local close, far = newUnit(8, -90), newUnit(8, 990) fill(close, 1) fill(far, 40)
local place = P.getPlaceAt(1, -50, 0) assert(#place.units == 2 and place.near[1] == close and #place.near == 1 and place.onSite[close] and not place.onSite[far])
got, lost = P.supply(place, 16) near(got, 16) near(lost, 2) near(charge(close), 0) near(charge(far), 310)
close.powerStorage.settings.reserve, far.powerStorage.settings.reserve = 50, 50 fill(close, 26) fill(far, 26)
near(P.getSupply(place), 8 + 6.4) near(P.getSupply(place, true), 200 + 160)
got, lost = P.supply(place, 100) near(got, 14.4) near(lost, 1.6) near(charge(close), 200, 0.01) near(charge(far), 200, 0.01)
-- Several packs and units in a group wear alike
local also = newUnit(8, 980) fill(far, 40) fill(also, 30) close.powerStorage.settings.isOff = true P.invalidate() far.powerStorage.settings.reserve = 0
P.supply(P.getPlaceAt(1, -50, 0), 56) near(charge(far), 280) near(charge(also), 210)

-- A skid next to a 12 kW inverter is on site there, whatever its size. In another network, it isn't
reset() newInverter(0, 0, 1, 6, 50) local skid = newUnit(40, 10) fill(skid, 40) same(P.getPlaceAt(1, -45, 0), 8, 0) moveTo(skid, 260) assert(#P.getFarmUnits(1, -45, 0) == 0)
local large = newInverter(200, 0, 1, 40, 150)
same(P.getPlaceAt(1, -45, 0), 8, 2) same(P.getPlaceAt(1, 100, 0), 8, 0)
-- Added, removed, moved or switched off: the next draw already knows
moveTo(large, 140) same(P.getPlaceAt(1, -45, 0), 8, 0) moveTo(large, 200) same(P.getPlaceAt(1, -45, 0), 8, 2)
local third = newInverter(130, 0, 1, 40, 150) same(P.getPlaceAt(1, -45, 0), 8, 0)
P.removeInverter(third) same(P.getPlaceAt(1, -45, 0), 8, 2) P.removeInverter(large) same(P.getPlaceAt(1, -45, 0), 0, 0)

-- ADS equipment, for an hour each: storage, then the grid. The grid never pays for what is lost
local function grid() return (ADS_Electricity.getReadings()[1] or {kWh = 0}).kWh end
local function connect(x, kw) local heater = newObject(x) heater.kw, heater.adsWallHeater = kw, {} assert(ADS_Electricity.connect(heater, nil)) ADS_Electricity.setLoad(heater, kw) return heater end
local function disconnect(heater) ADS_Electricity.setLoad(heater, 0) ADS_Electricity.disconnect(heater) end
reset() newInverter(0) newInverter(900) unit = newUnit(8, 990) fill(unit, 40)
local heater, before = connect(-50, 8), grid()
L.refresh({[1] = true}) near(L.getReading(1).outKW, 10) near(ADS_Electricity.getReadings()[1].kw, 0)       -- EM-150: out of the batteries. EM-100: from the grid
now = now + HOUR near(grid(), before) near(charge(unit), 310)
local used, wasted, total = flows("ads", heater) near(used, 8) near(wasted, 2) near(total, 10)
fill(unit, 0.625) now = now + HOUR near(grid() - before, 4) near(charge(unit), 0)
used, wasted, total = flows("ads", heater) near(used, 12) near(wasted, 3) near(total, 15)
-- Two at one place share what there is. One next to the battery comes before one further away
local second = connect(-60, 24) assert(P.getPlaceAt(1, -50, 0) == P.getPlaceAt(1, -60, 0)) PowerGrid.settleAll() before = grid()
fill(unit, 2.5) now = now + HOUR near(grid() - before, 32 - 16) near(flows("ads", heater), 16) near(flows("ads", second), 12)
near(select(2, flows("ads", second)), 3) disconnect(second)
local neighbour = connect(950, 12) PowerGrid.settleAll() before = grid() fill(unit, 2) now = now + HOUR PowerGrid.settleAll()
near(flows("ads", neighbour), 12) near(select(2, flows("ads", neighbour)), 0) near(flows("ads", heater), 16 + 3.2) near(grid() - before, 8 - 3.2)
disconnect(neighbour) disconnect(heater)

-- Charging station: what the car gets is delivered, and without a grid it stops at what can arrive
local function newStation(x) local station, vehicle, buying = newObject(x), newObject(x), {loadTriggers = {{fillLitersPerMS = 0.001, isLoading = true}}}
    station.getBuyingStation = function() return buying end station.xmlFile = Xml.new({["placeable.storageChargingStation#kWhPerLiter"] = 1}) station[C.SPEC] = {} C.onLoad(station) C.onFinalizePlacement(station)
    vehicle.addFillUnitFillLevel = function(_, _, _, liters) return liters end
    return station, function(liters) buying:addFillLevelToFillableObject(vehicle, 1, 7, liters) g_time = g_time + 250 return buying:addFillLevelToFillableObject(vehicle, 1, 7, 0.0000001) end end
fill(unit, 40) local station, give = newStation(-50) near(C.getStored(station), 256) near(give(8), 8, 1e-5) near(charge(unit), 310, 1e-5)
used, wasted = flows("charger", station) near(used, 8, 1e-5) near(wasted, 2, 1e-5)
g_currentMission.getEffectiveTimeScale = function() return 1 end near(C.getStorageKW(1), 0.001 * HOUR / 0.8)
fill(unit, 1) near(give(20), 6.4) near(charge(unit), 0)

-- Charging and selling lose nothing
fill(unit, 0) near(P.store(1, 100), 100) near(charge(unit), 100) local sold = 0 g_currentMission.addMoney = function(_, amount) sold = sold + amount end
unit.powerStorage.settings.sellLevel = 10 P.sellStored() local _, _, sums = L.getDetails(1, "today") near(sums.sold, 100 - charge(unit)) assert(sums.sold > 0 and sold > 0) unit.powerStorage.settings.sellLevel = 0

-- Productions: 90 % of the costs in power. Money for what did not arrive, never for what was lost
ProductionPoint = {PROD_STATUS = {RUNNING = 1}, delete = function() end}
function ProductionPoint:updateProduction(hours)
    if self.onUpdate ~= nil then self.onUpdate() end
    for _, line in ipairs(self.activeProductions) do
        self.productionCostsToClaim = self.productionCostsToClaim + line.costsPerActiveMonth * hours / 24
        self.output = self.output + line.cyclesPerHour * hours
    end
end
U.installHooks() P.CONFIG.ENHANCED_POWER, P.CONFIG.LOG_PRODUCTIONS = true, false
local function newMill(x) local object, line = newObject(x), {outputs = {{type = 13}}, status = 1, costsPerActiveMonth = 240, cyclesPerMonth = 240, cyclesPerHour = 10, cyclesPerMinute = 1 / 6}
    return {isServer = true, owningPlaceable = object, productions = {line}, activeProductions = {line}, productionCostsToClaim = 0, output = 0, getOwnerFarmId = function() return object.farmId end} end
local function run(mill, hours) env.dayTime, now = env.dayTime + hours * HOUR, now + hours * HOUR local old = mill.output ProductionPoint.updateProduction(mill, hours) return mill.output - old end
local mill = newMill(-50) fill(unit, 40) run(mill, 1) U.passHour() near(charge(unit), 320 - 9 / 0.8) near(U.getKW(1), 9 / 0.8) near(mill.productionCostsToClaim, 1)
used, wasted = flows("production", mill.owningPlaceable) near(used, 9) near(wasted, 2.25)
fill(unit, 1) run(mill, 1) U.passHour() near(charge(unit), 0) near(mill.productionCostsToClaim, 2 + 9 - 6.4)
-- Boost: 18 kWh an hour have to arrive, so 22.5 have to be there
fill(unit, 40) assert(U.setBoost(mill, true)) near(U.getShopState(mill).rate, 18) near(run(mill, 1), 12) near(charge(unit), 297.5)
fill(unit, 22 / 8) assert(U.getShopState(mill).status == "paused") near(run(mill, 1), 10) U.passHour() near(charge(unit), 22 - 11.25)
fill(unit, 23 / 8) near(run(mill, 1), 12) near(charge(unit), 0.5) assert(U.getShopState(mill).enabled)
-- A competing consumer during the update: the normal share that did not arrive is money, the premium and the loss are not
fill(unit, 40) run(mill, 1) local cash = mill.productionCostsToClaim mill.onUpdate = function() fill(unit, 0.625) end near(run(mill, 1), 12) mill.onUpdate = nil
U.drawOpen() near(mill.productionCostsToClaim - cash, 1 + 9 - 4) assert(U.getShopState(mill).status == "paused") U.setBoost(mill, false)

-- One 15 kWh pack can't hold an hour of Boost. A paused site goes on at a quarter of what it could deliver, here 3.75 or 3
for _, x in ipairs({950, -50}) do
    reset() U.reset() newInverter(0) newInverter(900) unit = newUnit(6, 990, 0, 1, 1500, "BP15") for i = 2, 6 do unit.powerStorage.slots[i] = nil end unit.powerStorage.slots[1] = P.newPack(0, 0, 0, 0, 1, P.PACK_KINDS.BP15) P.invalidate()
    local pack, small = unit.powerStorage.slots[1], newMill(x) local full = P.getSupply(P.getPlaceAt(1, x, 0), true) near(full, x > 0 and 15 or 12)
    pack.charge = 15 near(run(small, 1 / 60), 10 / 60) U.passHour() assert(U.setBoost(small, true)) near(run(small, 1 / 60), 12 / 60)
    pack.charge = 0.1 near(run(small, 1 / 60), 10 / 60) assert(U.getShopState(small).status == "paused") U.passHour()
    pack.charge = 3.6 near(run(small, 1 / 60), 10 / 60) assert(U.getShopState(small).status == "paused") U.passHour()
    pack.charge = 3.76 near(run(small, 1 / 60), 12 / 60) assert(U.getShopState(small).status == "active")
    -- An update that takes longer than that counts instead
    pack.charge = 0 run(small, 1 / 60) U.passHour() pack.charge = 6 near(run(small, 0.5), 5) assert(U.getShopState(small).status == "paused") U.passHour()
end

-- Greenhouse: the water that arrived
reset() newInverter(0) newInverter(900) unit = newUnit(8, 990) fill(unit, 40) local level = 0 local house = newMill(-50) house.owningPlaceable.spec_greenhouse = {}
house.storage = {getIsFillTypeSupported = function() return true end, getCapacity = function() return 40000 end, getFreeCapacity = function() return 40000 - level end, getFillLevel = function() return level end, setFillLevel = function(_, v) level = v end}
g_fillTypeManager.getFillTypeIndexByName = function(_, name) return ({WATER = 9, ELECTRICCHARGE = 7})[name] end
g_currentMission.productionChainManager = {getProductionPointsForFarmId = function() return {house} end} WaterPump.onFinalizePlacement(newObject(0))
U.passHour() near(level, 1000) near(charge(unit), 295) used, wasted = flows("irrigation", house.owningPlaceable) near(used, 20) near(wasted, 5)

-- Saved and loaded. A save without such rows loads as it is
setXMLInt, setXMLString, setXMLFloat = Xml.setValue, Xml.setValue, Xml.setValue getXMLInt, getXMLString, getXMLFloat, hasXMLProperty = Xml.getValue, Xml.getValue, Xml.getValue, Xml.hasProperty
local file = Xml.new() L.save(file) L.reset() L.load(file) used, wasted, total = flows("irrigation", house.owningPlaceable) near(used, 20) near(wasted, 5) near(total, 25) local _, partial = L.getDetails(1, "today") assert(not partial)
L.reset() L.update() L.addUsed(1, 7) L.recordUse(1, "irrigation", house.owningPlaceable, 7, 0) file = Xml.new() L.save(file) for key, value in pairs(file.values) do assert(value ~= "transmission", key) end
L.reset() L.load(file) used, wasted = flows("irrigation", house.owningPlaceable) near(used, 7) near(wasted, 0) _, partial = L.getDetails(1, "today") assert(not partial)
assert(#errors == 0, errors[1])
