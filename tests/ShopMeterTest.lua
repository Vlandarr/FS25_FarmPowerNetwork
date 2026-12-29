-- Shop readings reconcile with the monitor even when several sites use the same storage.
local P, L, C = PowerStorage, PowerLedger, StorageChargingStation
local env = {currentYear = 1, currentPeriod = 12, currentMonotonicDay = 11, currentHour = 19, timeAdjustment = 1}
g_currentMission.environment = env
g_server.broadcastEvent = function() end
FarmlandManager = {NO_OWNER_FARM_ID = 0}
PlaceableIncomePerHour = {onHourChanged = function() end}
PowerGenerators.installHooks()
L.update()

local function detail(span, kind, object)
    local flows = L.getDetails(1, span)
    local key = L.getSiteKey(kind, object)
    local row = assert(flows[key], "missing " .. key)
    assert(row.key == key and row.kind == kind and type(row.name) == "string")
    return row
end

local function reconcile(span)
    local flows, partial, sums = L.getDetails(1, span)
    assert(not partial)
    local stored, used, sold, sources = 0, 0, 0, 0
    for _, row in pairs(flows) do
        stored, used, sold = stored + row.stored, used + row.used, sold + row.sold
        if row.kind ~= "grid" then
            sources = sources + row.stored
        end
    end
    near(sums.stored, stored)
    near(sums.used, used)
    near(sums.sold, sold)
    near(sums.sources, sources)
end

local function generate(x, kWh, isSolar)
    local site = newObject(x)
    site.spec_incomePerHour = {isFinished = true, incomePerHour = 0}
    site.getIncomePerHour = function() return kWh * 0.35 end
    if isSolar then
        site.spec_solarPanels = {hasSolarPanels = true, incomePerHour = 500}
    else
        site.spec_windTurbine = {}
    end
    PlaceableIncomePerHour.onHourChanged(site)
    return site
end

-- Two turbines with the same display name. Only 50 kWh fit, and remote solar has no inverter.
local unit, inverter = newUnit(1, 0), newInverter(0)
fill(unit, 0)
local a, b, sun = generate(1, 20), generate(2, 40), generate(500, 7, true)
P.flush()
near(detail("today", "wind", a).stored, 20)
near(detail("today", "wind", b).stored, 30)
near(detail("today", "wind", b).sold, 10)
near(detail("today", "solar", sun).lost, 7)
assert(next((L.getDetails(2, "today"))) == nil)
local network, place = P.getShopNetwork(1), P.getPlaceOf(a)
assert(#place.chains == 1 and place.chains[1] == network.inverters[inverter].chain)
assert(#P.getPlaceOf(sun).chains == 0)
unit.powerStorage.settings.reserve = 20
near(P.getListUsable(place.units), 40)
unit.powerStorage.settings.reserve = 0
reconcile("today")

-- Closing more than one hour averages the power of each site, preserving the daily kWh.
env.currentHour = 23
L.update()
near(detail("last", "wind", a).stored, 5)
near(detail("last", "wind", b).sold, 2.5)
near(detail("last", "solar", sun).lost, 1.75)
near(detail("month", "wind", b).stored, 30)
reconcile("last")

-- Classify the power actually drawn at a station, including litre-to-kWh conversion at the pump.
local function loadStation(isPump)
    local station, vehicle, buying = newObject(0), newObject(0), {loadTriggers = {{}}}
    station.getBuyingStation = function() return buying end
    station.xmlFile = Xml.new({["placeable.storageChargingStation#kWhPerLiter"] = isPump and 0.5 or 1})
    station[C.SPEC] = {}
    if isPump then station[WaterPump.SPEC] = {} end
    C.onLoad(station)
    vehicle.addFillUnitFillLevel = function(_, _, _, liters) return math.min(8, liters) end
    buying:addFillLevelToFillableObject(vehicle, 1, 7, 5)
    g_time = g_time + 250
    near(buying:addFillLevelToFillableObject(vehicle, 1, 7, 5), 8)
    return station
end
local station, pump = loadStation(false), loadStation(true)
near(detail("today", "charger", station).used, 8)
near(detail("today", "pump", pump).used, 4)

-- Distributing leaves the excess in the plant. A second pass must not count it as new generation.
P.CONFIG.PRODUCTIONS_CHARGE = true
local plant, level = newObject(0), 25
local point = {owningPlaceable = plant, getOwnerFarmId = function() return 1 end,
    outputFillTypeIdsAutoDeliver = {[7] = true}, storage = {getFillLevel = function() return level end,
        setFillLevel = function(_, value) level = value end}}
g_currentMission.productionChainManager = {getProductionPointsForFarmId = function() return {point} end}
local delivered = P.deliverProductions()
assert(delivered > 0 and delivered < 25)
near(25 - level, delivered)
near(P.deliverProductions(), 0)
near(detail("today", "plant", plant).stored, delivered)
near(detail("today", "plant", plant).lost, 0)
point.soldFillTypesToPayOut = {}
PowerProductions.finish(point, 6, 0)
near(detail("today", "plant", plant).sold, 6)
local remote = newObject(550)
point.owningPlaceable = remote
PowerProductions.finish(point, 7, 0)
near(detail("today", "plant", remote).lost, 7)
reconcile("today")

-- Persist a running hour. Recreated objects use the same key after loading.
setXMLInt, setXMLString, setXMLFloat = Xml.setValue, Xml.setValue, Xml.setValue
getXMLInt, getXMLString, getXMLFloat, hasXMLProperty = Xml.getValue, Xml.getValue, Xml.getValue, Xml.hasProperty
local file = Xml.new()
L.save(file)
L.reset()
L.load(file)
local replacement = newObject(0)
replacement.uniqueId = station.uniqueId
near(detail("month", "charger", replacement).used, 8)
near(detail("last", "solar", sun).lost, 1.75)
reconcile("today")
env.currentYear, env.currentPeriod, env.currentMonotonicDay, env.currentHour = 2, 1, 12, 0
L.update()
near(detail("last", "charger", replacement).used, 8)
near(detail("yesterday", "plant", plant).stored, delivered)
near(detail("yesterday", "wind", b).stored, 30)
assert(next((L.getDetails(1, "today"))) == nil and next((L.getDetails(1, "month"))) == nil)
reconcile("last")
reconcile("yesterday")

-- Legacy totals remain available. Only the affected periods are marked partial after rollover.
for key in pairs(file.values) do
    if key:find("#complete") or key:find(".flow(", 1, true) then file.values[key] = nil end
end
L.reset()
L.load(file)
local old, partial, totals = L.getDetails(1, "today")
assert(partial and next(old) == nil)
near(totals.used, 12)
L.update()
local _, yesterdayPartial = L.getDetails(1, "yesterday")
assert(yesterdayPartial)
reconcile("today")
reconcile("month")

-- Neither remote clients, empty events nor invalid meter values create site rows.
g_server = nil
L.recordFlow(1, "production", plant, 0, 0, 0, 7)
g_server = {}
L.recordFlow(1, "production", plant, 0 / 0, math.huge, -1, 0)
assert(next((L.getDetails(1, "today"))) == nil)
assert(#errors == 0, errors[1])
