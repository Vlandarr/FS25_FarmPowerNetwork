-- Stored power reaches every inverter of the farm: without loss in its own network, with 20 % lost from any other, however far it is.
-- Storing, selling and the water pump stay within a network
PowerStorage.CONFIG.MATCH_GAME_PRICE, PowerStorage.CONFIG.GENERATORS_CHARGE = false, true
local P, L, U, I, W, HOUR = PowerStorage, PowerLedger, PowerUsage, PowerInverter, PowerWaste, 3600000
local env = {currentYear = 1, currentPeriod = 3, currentMonotonicDay = 10, currentDay = 10, currentHour = 8, daysPerPeriod = 1, currentDayInPeriod = 1, timeAdjustment = 1, dayTime = 8 * HOUR}
g_currentMission.environment = env g_server.broadcastEvent = function() end PowerTariff.getPrices = function() return 1, 1 end
local function charge(...) return (P.getListTotals({...})) end
local function reset() P.reset() L.reset() L.update() end
local function at(x, farm) return P.getPlaceAt(farm or 1, x, 0) end
local function same(x, kWh, delivered, wasted, farm) local a, b = P.supply(at(x, farm), kWh) near(a, delivered) near(b, wasted) end
local function windAt(x) local wind = newObject(x) wind.spec_windTurbine = {} return wind end
local function store(wind, kWh) local stored = P.storeLater(kWh, P.getUnitsAround(wind)) P.flush() return stored end
local function info(inverter) local list, lines = {}, {} I.updateInfo(inverter, function() end, list) for _, line in ipairs(list) do lines[line.title] = line.text end return lines end

-- Vlandarr's farm: greenhouse and pump at a 12 kW and a 350 kW inverter, the cabinet and the skid 860 m away at a 100 kW one
local WATER, level, house = 9, 0, newObject(-20) house.spec_greenhouse = {}
g_fillTypeManager.getFillTypeIndexByName = function(_, name) return ({ELECTRICCHARGE = 7, WATER = WATER})[name] end
local tank = {getIsFillTypeSupported = function() return true end, getCapacity = function() return 40000 end, getFillLevel = function() return level end, getFreeCapacity = function() return 40000 - level end, setFillLevel = function(_, v) level = v end}
g_currentMission.productionChainManager = {getProductionPointsForFarmId = function(_, farmId) return farmId == 1 and {{owningPlaceable = house, storage = tank}} or {} end}
reset() local small, large = newInverter(0, 0, 1, 6, 50), newInverter(35, 65, 1, 40, 150) local pump = newObject(-30, 0) WaterPump.onFinalizePlacement(pump)
U.passHour() near(level, 0) assert(info(small).psa_box_water == "psa_box_noPower" and I.getLamp(small, {}) == "lampFault" and info(small).psa_inverter_others == nil)
local river = newInverter(890, 0, 1, 8, 100) local cabinet = newUnit(8, 900) fill(cabinet, 46.6)
assert(info(small).psa_box_water == "psa_box_hasPump" and I.getLamp(small, {}) == "lampRun" and info(small).psa_inverter_others == "1, 298 kWh" and info(small).psa_inverter_storage == "psa_inverter_none" and info(river).psa_inverter_others == nil)
U.passHour() near(level, 1000) near(charge(cabinet), 372.8 - 25)
local rows = L.getDetails(1, "today") near(rows[L.getSiteKey("irrigation", house)].used, 20) near(rows[L.getSiteKey("transmission", house)].used, 5)
-- The cabinet there isn't charged from here, and nothing here sells what it holds
local wind = windAt(5) near(store(wind, 50), 0) assert(W.getState(wind) == "psa_power_sold" and not P.getIsAtSellingInverter(cabinet) and #P.getPlaceOf(wind).units == 1)
-- A pump that is only in the other network doesn't help
WaterPump.onDelete(pump) moveTo(pump, 900) WaterPump.onFinalizePlacement(pump) U.passHour() near(level, 1000) WaterPump.onDelete(pump) moveTo(pump, -30) WaterPump.onFinalizePlacement(pump)
-- Off, at the reserve, its inverter gone, its inverter moved away: nothing. Back again, and there is water
local function hour() local before = level P.invalidate() U.passHour() return level - before end
cabinet.powerStorage.settings.isOff = true near(hour(), 0) cabinet.powerStorage.settings.isOff = false near(hour(), 1000)
cabinet.powerStorage.settings.reserve = 100 near(hour(), 0) cabinet.powerStorage.settings.reserve = 0
I.remove(river) near(hour(), 0) assert(info(small).psa_box_water == "psa_box_noPower") river = newInverter(890, 0, 1, 8, 100) near(hour(), 1000) moveTo(river, 1100) near(hour(), 0) moveTo(river, 890) near(hour(), 1000)
-- A cabinet here comes first and loses nothing, the other one gives the rest
local beside = newUnit(8, 20) fill(beside, 1) fill(cabinet, 40) near(hour(), 1000) near(charge(beside), 0) near(charge(cabinet), 320 - 12 / 0.8)
WaterPump.onDelete(pump)

-- Two networks draw from one battery that is nearly empty, and neither is preferred, also when one of them has something of its own
reset() newInverter(0) newInverter(1000) newInverter(2000) local far, own = newUnit(8, 2010), newUnit(8, 1010) fill(far, 1) fill(own, 0)
local demands = {[at(0)] = 10, [at(1000)] = 30} local got, lost = P.supplyAll(demands)
near(got[at(0)], 1.6) near(got[at(1000)], 4.8) near(lost[at(0)], 0.4) near(lost[at(1000)], 1.2) near(charge(far), 0)
fill(far, 1) fill(own, 2) got, lost = P.supplyAll({[at(0)] = 10, [at(1000)] = 26}) near(got[at(0)], 3.2) near(got[at(1000)], 16 + 3.2) near(charge(far, own), 0)
-- One next to the battery takes first
fill(far, 1) fill(own, 0) got, lost = P.supplyAll({[at(0)] = 10, [at(2000)] = 6}) near(got[at(2000)], 6) near(lost[at(2000)], 0) near(got[at(0)], 1.6)
-- What can arrive, with full batteries, and with units looked at once for many places
fill(far, 10) fill(own, 5) near(P.getSupply(at(1000)), 40 + 64) near(P.getSupply(at(0)), 96) near(P.getSupply(at(0), true), 640) local near1, far1 = P.getSupplies(at(1000), false, {}) near(near1, 40) near(far1, 64)
-- For the EM-150: a crumb on site doesn't count as long as there is something elsewhere. With 1 kWh there, or nothing else, it does
fill(own, 0) fill(far, 10) near(P.getSupplyFactor(at(1000)), 1.25) own.powerStorage.slots[1].charge = 2e-5 near(P.getSupplyFactor(at(1000)), 1.25)
own.powerStorage.slots[1].charge = 1.1 near(P.getSupplyFactor(at(1000)), 1) own.powerStorage.slots[1].charge = 2e-5 fill(far, 0) near(P.getSupplyFactor(at(1000)), 1) fill(own, 0) assert(P.getSupplyFactor(at(1000)) == nil) fill(far, 10) fill(own, 5)
-- Without an inverter in range nothing arrives, and a battery without one gives nothing
same(500, 8, 0, 0) moveTo(far, 2500) same(0, 8, 8, 2) fill(own, 0) same(0, 8, 0, 0) moveTo(far, 2010)

-- Another farm has its own, even at the same spot
local theirs = newUnit(8, 5, 0, 2) fill(theirs, 40) fill(far, 0) fill(own, 0) same(0, 8, 0, 0) same(0, 8, 0, 0, 2) newInverter(3000, 0, 2) newInverter(5, 0, 2) same(3000, 8, 8, 2, 2) same(0, 8, 0, 0) near(charge(theirs), 310)
theirs.farmId = 1 P.invalidate() same(0, 8, 8, 0) same(3000, 8, 0, 0, 2)

-- Boost: 18 kWh an hour from far away, so 22.5. It waits and goes on by itself
ProductionPoint = {PROD_STATUS = {RUNNING = 1}, delete = function() end}
function ProductionPoint:updateProduction(hours) for _, line in ipairs(self.activeProductions) do self.productionCostsToClaim = self.productionCostsToClaim + line.costsPerActiveMonth * hours / 24 self.output = self.output + line.cyclesPerHour * hours end end
U.installHooks() P.CONFIG.ENHANCED_POWER, P.CONFIG.LOG_PRODUCTIONS = true, false g_currentMission.getHasPlayerPermission = function() return true end
reset() U.reset() local here = newInverter(0) newInverter(3000) far = newUnit(8, 3010) fill(far, 40)
local line = {outputs = {{type = 13}}, status = 1, costsPerActiveMonth = 240, cyclesPerMonth = 240, cyclesPerHour = 10, cyclesPerMinute = 1 / 6}
local mill = {isServer = true, owningPlaceable = newObject(-50), productions = {line}, activeProductions = {line}, productionCostsToClaim = 0, output = 0, getOwnerFarmId = function() return 1 end}
local function run(hours) env.dayTime = env.dayTime + hours * HOUR local old = mill.output ProductionPoint.updateProduction(mill, hours) return mill.output - old end
near(run(1), 10) U.passHour() fill(far, 40) assert(U.setBoost(mill, true)) near(run(1), 12) near(charge(far), 297.5)
fill(far, 1) near(run(1), 10) assert(U.getShopState(mill).status == "paused") U.passHour() fill(far, 40) near(run(1), 12) assert(U.getShopState(mill).status == "active")
far.powerStorage.settings.isOff = true P.invalidate() near(run(1), 10) assert(U.getShopState(mill).reason == "switchedOff") far.powerStorage.settings.isOff = false P.invalidate() near(run(1), 12) U.setBoost(mill, false) P.CONFIG.ENHANCED_POWER = false

-- 28 days, five networks, an inverter that is moved, switched units: what came in and what went out is the difference, hour by hour
reset() local inverters, units, winds = {}, {}, {}
for i = 1, 5 do inverters[i] = newInverter(i * 1000, 0, 1, ({6, 8, 40, 8, 6})[i], 100) units[i] = newUnit(({6, 8, 40, 8, 6})[i], i * 1000 + 20) fill(units[i], 10) winds[i] = windAt(i * 1000 - 20) end
local before, came, arrived, wasted, went, dropped = charge(unpack(units)), 0, 0, 0, 0, P.getLost()
for hour = 1, 24 * 28 do
    if hour % 50 == 0 then moveTo(inverters[2], hour % 100 == 0 and 2000 or 1100) end                  -- linked to the first one, and not
    if hour % 70 == 0 then units[4].powerStorage.settings.isOff = hour % 140 == 0 P.invalidate() end
    for i, turbine in ipairs(winds) do came = came + store(turbine, (hour * 7 + i * 3) % 11) end
    local wanted, taken = {}, P.getTaken()
    for i = 1, 5 do local place = at(i * 1000 - 50) wanted[place] = (wanted[place] or 0) + (hour * i) % 13 end
    local delivered, away = P.supplyAll(wanted)
    for place, kWh in pairs(wanted) do assert(delivered[place] <= kWh + 1e-6 and delivered[place] >= 0) arrived, wasted = arrived + delivered[place], wasted + away[place] end
    went = went + P.getTaken() - taken near(charge(unpack(units)), before + came - went - (P.getLost() - dropped), 1e-4)
end
near(went, arrived + wasted, 1e-4) assert(came > 1000 and arrived > 1000 and wasted > 50)
assert(#errors == 0, errors[1])
