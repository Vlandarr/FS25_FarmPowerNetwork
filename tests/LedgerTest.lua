-- What the power monitor counts: into storage, out of it, sold. Hours, days and months, savegame, network
PowerStorage.CONFIG.MATCH_GAME_PRICE = false
local P, L, S, HOUR, now = PowerStorage, PowerLedger, StorageSettings, 3600000, 0
local env = {currentYear = 1, currentPeriod = 3, currentMonotonicDay = 10, currentDay = 10, currentHour = 8, daysPerPeriod = 2, currentDayInPeriod = 1, timeAdjustment = 0.5}
g_currentMission.environment = env now = HOUR * (10 * 24 + 8)
ADS_Config = {ELECTRICITY = {ENABLED = true, DUAL_RATE = true, DAY_PRICE = 1, NIGHT_PRICE = 0.5, DAY_START_HOUR = 6, NIGHT_START_HOUR = 22, DISPLAY_UPDATE_MS = 0}, COMPONENTS = {VEHICLE_LIFESPAN = 100}}
ADS_RoomProbe = {gameTimeMs = function() return now end} ADS_PowerOutlet = {getSocketOwner = function(o) return o end, getLoadKW = function(o) return o.kw or 0 end}
ADS_WallHeater = {flushElectricity = function() end, getLoadKW = function(c) return c.kw or 0 end, restoring = {}} ADS_Thermal = {flushParked = function() end} ADS_MainsCord = {flushCharge = function() end}
assert(loadfile(ADS_DIR .. "scripts/core/ADS_Electricity.lua"))()
for _, name in ipairs({"ADS_Config", "ADS_RoomProbe", "ADS_PowerOutlet", "ADS_WallHeater", "ADS_Thermal", "ADS_MainsCord", "ADS_Electricity"}) do ADS[name] = _G[name] end
ADS_Electricity.startMission() assert(PowerGrid.installHooks()) PowerGrid.settleAll()
local sent = {} g_server.broadcastEvent = function(_, event) if event.reading then sent[#sent + 1] = event end end
local paid = 0 g_currentMission.addMoney = function(_, amount) paid = paid + amount end
--- The clock goes on by hours, then the game tells everyone, then the next frame
local function pass(hours, atFullHour)
    for _ = 1, hours do now = now + HOUR env.currentHour = env.currentHour + 1
        if env.currentHour == 24 then env.currentHour, env.currentMonotonicDay = 0, env.currentMonotonicDay + 1 if env.currentMonotonicDay % 2 == 0 then env.currentPeriod = env.currentPeriod % 12 + 1 if env.currentPeriod == 1 then env.currentYear = env.currentYear + 1 end end end
        if atFullHour then atFullHour() end L.update() end end
local function read(farm) farm = farm or 1 L.refresh({[farm] = true}) return L.getReading(farm) end
L.update()

local unit = newUnit(8, 0) fill(unit, 0) newInverter(0) newUnit(8, 500, 0, 2)
local r = read() near(r.charge, 0) near(r.level, 0) near(r.inKW, 0) assert(#sent == 1 and sent[1].farmId == 1) read() assert(#sent == 1, "nothing new, nothing sent")
-- From sun and wind at the full hour: power of the hour that has ended, also in the sums
pass(1, function() P.storeLater(60, {unit}) end) r = read() near(r.charge, 60) near(r.level, 15) near(r.inKW, 60) near(r.today.stored, 60) near(r.month.stored, 60) near(r.yesterday.stored, 0) assert(#sent == 2)
pass(1) r = read() near(r.inKW, 0) near(r.today.stored, 60)
-- Out: a load runs on storage. Its power is there at once, its kWh as time passes, and nothing on the bill
local heater = newObject(0, 0) heater.kw, heater.adsWallHeater = 6, {} assert(ADS_Electricity.connect(heater, nil)) ADS_Electricity.setLoad(heater, 6) r = read() near(r.outKW, 6) near(ADS_Electricity.getReadings()[1] and ADS_Electricity.getReadings()[1].kw or 0, 0)
now = now + HOUR / 2 r = read() near(r.today.used, 3) near(r.charge, 57) assert(read(2).outKW == 0 and read(2).today.used == 0, "another farm") now = now + HOUR / 2 env.currentHour = env.currentHour + 1 L.update() r = read() near(r.today.used, 6) near(r.today.stored, 60)
ADS_Electricity.setLoad(heater, 0) heater.kw = 0 near(read().outKW, 0)
-- From the grid: power as it runs, but not among the sources
unit.powerStorage.settings.gridMode = S.ALWAYS r = read() near(r.inKW, 32) now = now + HOUR / 4 r = read() near(r.today.stored, 68) near(r.inKW, 32) unit.powerStorage.settings.gridMode = S.OFF r = read() near(r.inKW, 0)
-- Sold out of storage, never what the grid gave
unit.powerStorage.settings.sellLevel = 10 local before = P.getListTotals({unit}) pass(1, function() P.sellStored() end) r = read() near(r.soldKW, before - r.charge) assert(r.soldKW > 0) near(r.today.sold, r.soldKW) near(paid, r.soldKW * 0.35) near(r.today.used, 6) near(r.today.stored, 68)
unit.powerStorage.settings.sellLevel = 0 pass(1) near(read().soldKW, 0) near(read().charge, 60 + 8 - 6 - r.today.sold, 0.001)
local flows = L.getDetails(1, "today")
near(flows[L.getSiteKey("ads", heater)].used, 6)
near(flows[L.getSiteKey("grid")].stored, 8)
near(flows[L.getSiteKey("sale", unit)].sold, r.today.sold)
-- Midnight: what comes then belongs to the day that ends. The month goes on, and after its second day starts again
while env.currentHour < 23 do pass(1) end pass(1, function() P.storeLater(10, {unit}) end) assert(env.currentHour == 0 and env.currentPeriod == 3)
r = read() near(r.yesterday.stored, 78) near(r.today.stored, 0) near(r.month.stored, 78) near(r.inKW, 10) near(r.yesterday.used, 6)
pass(3) P.store(1, 5) r = read() near(r.today.stored, 5) near(r.month.stored, 83)

-- Savegame: goes on where it was. Time that passed without it is no longer today
local xml = {} setXMLInt = function(_, k, v) assert(v == math.floor(v)) xml[k] = v end setXMLFloat = function(_, k, v) xml[k] = v end getXMLInt = function(_, k) return xml[k] end getXMLFloat = getXMLInt
setXMLString, getXMLString = setXMLFloat, getXMLFloat
hasXMLProperty = function(_, k) for key in pairs(xml) do if key:sub(1, #k) == k then return true end end return false end
L.save(1) L.reset() assert(L.getReading(1) == nil) L.load(1) L.update() r = read() near(r.today.stored, 5) near(r.yesterday.stored, 78) near(r.month.stored, 83) near(r.month.used, 6)
L.reset() L.load(1) env.currentMonotonicDay = 13 env.currentPeriod = 4 L.update() r = read() near(r.today.stored, 0) near(r.yesterday.stored, 0) near(r.month.stored, 0)
xml = {} L.reset() L.load(1) L.save(1) assert(next(xml) == nil) L.update() near(read().today.stored, 0)
-- More than one hour in one step: the power is the average
P.store(1, 30) env.currentHour = env.currentHour + 3 L.update() near(read().inKW, 10)

-- Over the network, and for whoever joins
local stream, joined = Stream.new(), {} P.store(1, 7) read() local mine = L.getReading(1) L.synchronize({sendEvent = function(_, event) joined[event.farmId] = event end}) assert(joined[1])
joined[1]:writeStream(stream) L.reset() PowerLedgerEvent.emptyNew():readStream(stream, {getIsServer = function() return true end}) assert(stream.first == stream.last + 1)
local got = L.getReading(1) for k, v in pairs(mine) do if type(v) == "table" then for f, n in pairs(v) do near(got[k][f], n, 1e-4) end else near(got[k], v, 1e-4) end end
-- A client counts nothing, and nobody can send one to the server
L.reset() g_server = nil P.store(1, 5) L.refresh({[1] = true}) assert(L.getReading(1) == nil) g_server = {broadcastEvent = function() end} PowerLedgerEvent.run({farmId = 1, reading = mine}, {getIsServer = function() return false end}) assert(L.getReading(1) == nil)

-- Wind and sun that are not stored: sold by the game, or lost
FarmlandManager = {NO_OWNER_FARM_ID = 0} PlaceableIncomePerHour = {onHourChanged = function(s) paid = paid + s:getIncomePerHour() * env.timeAdjustment end} PowerGenerators.installHooks()
local function wind(x, income) local w = newObject(x, 0) w.spec_windTurbine, w.spec_incomePerHour, w.getIncomePerHour = {}, {isFinished = true, incomePerHour = 0}, function() return income end return w end
L.reset() P.reset() L.update() local turbine = wind(0, 70) paid = 0
near(P.getMaySell(turbine) and 1 or 0, 0) pass(1, function() PlaceableIncomePerHour.onHourChanged(turbine) end) near(read().today.sold, 0) near(paid, 0)
newInverter(0) pass(1, function() PlaceableIncomePerHour.onHourChanged(turbine) end) near(read().today.sold, 100) near(read().soldKW, 100) near(paid, 35)
unit = newUnit(1, 0) fill(unit, 0) pass(1, function() PlaceableIncomePerHour.onHourChanged(turbine) end) r = read() near(r.today.sold, 150) near(r.soldKW, 50) near(r.today.stored, 50) near(r.inKW, 50) near(paid, 52.5)
P.CONFIG.GENERATORS_CHARGE, P.CONFIG.INVERTER_RULE = false, false P.reset() pass(1, function() PlaceableIncomePerHour.onHourChanged(turbine) end) near(read().today.sold, 250) near(paid, 87.5) P.CONFIG.GENERATORS_CHARGE, P.CONFIG.INVERTER_RULE = true, true

-- Productions that the game sells: directly, and out of their own storage
ProductionPoint = {updateProduction = function(point) point.work(point) end, loadFromXMLFile = function() end, saveToXMLFile = function() end, registerSavegameXMLPaths = function() end, readStream = function() end, writeStream = function() end, delete = function() end}
PowerProductions.installHooks() P.reset() L.reset() L.update() newInverter(0)
local function point(sellDirectly) local plant = newObject(0, 0) local levels = {[7] = 0} local p = {isServer = true, owningPlaceable = plant, soldFillTypesToPayOut = {}, outputFillTypeIdsDirectSell = {[7] = true}, outputFillTypeIdsAutoDeliver = {}, productions = {{outputs = {{type = 7, sellDirectly = sellDirectly}}}},
    storage = {getFillLevel = function(_, t) return levels[t] end, setFillLevel = function(_, v, t) levels[t] = v end}, getOwnerFarmId = function() return 1 end} return p, levels end
local direct = point(true) direct.work = function(p) p.soldFillTypesToPayOut[7] = (p.soldFillTypesToPayOut[7] or 0) + 2 end for _ = 1, 5 do ProductionPoint.updateProduction(direct) end near(read().today.sold, 10)
direct.soldFillTypesToPayOut[7] = 0 ProductionPoint.updateProduction(direct) near(read().today.sold, 12) direct.work = function(p) p.soldFillTypesToPayOut[7] = 2 end direct.soldFillTypesToPayOut[7] = 40 ProductionPoint.updateProduction(direct) near(read().today.sold, 14)
local own, levels = point(false) own.work = function(p) levels[7] = levels[7] + 3 end ProductionPoint.updateProduction(own) ProductionPoint.updateProduction(own) near(read().today.sold, 20) levels[7] = 0 ProductionPoint.updateProduction(own) near(read().today.sold, 23)
own.outputFillTypeIdsDirectSell[7] = nil ProductionPoint.updateProduction(own) near(read().today.sold, 23) assert(#errors == 0, errors[1])
flows = L.getDetails(1, "today")
near(flows[L.getSiteKey("plant", direct.owningPlaceable)].sold, 14)
near(flows[L.getSiteKey("plant", own.owningPlaceable)].sold, 9)

-- Competing loads split the available charge. The uncovered share stays on the ADS bill.
local small, large = newObject(1), newObject(2)
local function runHeater(object, kw)
    object.kw, object.adsWallHeater = kw, {}
    assert(ADS_Electricity.connect(object, nil))
    ADS_Electricity.setLoad(object, kw)
end
unit = newUnit(1, 0)
fill(unit, 4)
runHeater(small, 2)
runHeater(large, 6)
now = now + HOUR
PowerGrid.settleAll()
flows = L.getDetails(1, "today")
near(flows[L.getSiteKey("ads", small)].used, 1)
near(flows[L.getSiteKey("ads", large)].used, 3)
near(read().today.used, 4)
