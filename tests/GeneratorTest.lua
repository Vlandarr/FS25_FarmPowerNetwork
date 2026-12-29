-- Wind and sun without the inverter rule: exactly as in 0.1.0.17. The rule: InverterRuleTest.lua.
-- With the game's own PlaceableIncomePerHour, PlaceableSolarPanels and PlaceableWindTurbine
local P, G, C = PowerStorage, PowerGenerators, PowerStorage.CONFIG C.INVERTER_RULE = false
Season = {WINTER = 3} FarmlandManager = {NO_OWNER_FARM_ID = 0} MoneyType = {PROPERTY_INCOME = "property"} math.clamp = math.clamp or function(v, a, b) return math.max(a, math.min(b, v)) end
for _, name in ipairs({"PlaceableIncomePerHour", "PlaceableSolarPanels", "PlaceableWindTurbine"}) do assert(loadstring(gameSource(name .. ".lua")))() end
local plain = PlaceableIncomePerHour.onHourChanged
G.installHooks() G.installHooks() assert(PlaceableIncomePerHour.onHourChanged ~= plain)
local raining = false
local env = {timeAdjustment = 1, isSunOn = true, currentSeason = 1, currentMonotonicDay = 5, currentHour = 12, weather = {getIsRaining = function() return raining end}}
g_currentMission.environment = env
local paid, events = {}, {}
g_currentMission.addMoney = function(_, amount, farmId, kind) assert(kind == "property" and amount > 0) paid[farmId] = (paid[farmId] or 0) + amount end
g_server.broadcastEvent = function(_, event) table.insert(events, event) end
local settled = 0 PowerGrid.settleAll = function() settled = settled + 1 end
local function newGenerator(wind, solar, fixed, x, farmId, area)
    local g = newObject(x or 0, 0, farmId)
    g.spec_incomePerHour = {incomePerHour = fixed or 0, isFinished = true} g.getIncomePerHour = PlaceableIncomePerHour.getIncomePerHour
    if wind then local super = g.getIncomePerHour g.spec_windTurbine = {incomePerHour = wind, rotSpeedFactor = 1} g.getIncomePerHour = function(s) return PlaceableWindTurbine.getIncomePerHour(s, super) end end
    if solar then local super = g.getIncomePerHour g.spec_solarPanels = {incomePerHour = solar, hasSolarPanels = true} g.getIncomePerHour = function(s) return PlaceableSolarPanels.getIncomePerHour(s, super) end end
    g.spec_placement = {testAreas = {area}}
    return g
end
local function hour(...) paid, events = {}, {} for _, g in ipairs({...}) do local f = g.getIncomePerHour PlaceableIncomePerHour.onHourChanged(g) assert(g.getIncomePerHour == f) end end
local function charge(u) return (P.getListTotals({u})) end
-- No storage: paid as by the game, in every weather
local wind, solar = newGenerator(41), newGenerator(nil, 372)
hour(wind, solar) near(paid[1], 413) assert(settled == 0)
-- Storage near: kWh at 0.35, nothing paid
newInverter() newInverter(0, 0, 2) settled = 0 local unit = newUnit(6, 30)
hour(wind) near(charge(unit), 41 / 0.35) assert(paid[1] == nil and settled == 1)
near(G.getLastHour(unit), 41 / 0.35) assert(#events == 0) G.sendReceived() G.sendReceived() assert(#events == 1)
fill(unit, 0) wind.spec_windTurbine.rotSpeedFactor = 0.4 env.timeAdjustment = 0.5 env.currentHour = 13 near(G.getLastHour(unit), 0)
hour(wind) near(charge(unit), 41 * 0.4 * 0.5 / 0.35) env.timeAdjustment = 1 wind.spec_windTurbine.rotSpeedFactor = 1
-- Sun: night, winter, rain
fill(unit, 0) env.isSunOn = false hour(solar) near(charge(unit), 0) assert(paid[1] == nil)
env.isSunOn, env.currentSeason, raining = true, 3, true hour(solar) near(charge(unit), 372 * 0.75 * 0.1 / 0.35) env.currentSeason, raining = 1, false
-- Full: only the rest is paid. kWh x price + money is always the whole income
fill(unit, 45) hour(solar) near(charge(unit), 300) near(paid[1], 372 - 30 * 0.35) G.sendReceived()
hour(solar) near(charge(unit), 300) near(paid[1], 372) G.sendReceived() assert(#events == 0)
-- Two in the same hour, two units sharing
local second = newUnit(1, -30) fill(unit, 0) fill(second, 0) env.currentHour = 14
hour(wind, newGenerator(20)) near(charge(unit) + charge(second), 61 / 0.35) near(charge(unit), 6 * charge(second)) near(G.getLastHour(unit) + G.getLastHour(second), 61 / 0.35)
P.removeUnit(second)
-- A fixed income is not electricity, neither is a house without panels
fill(unit, 0) hour(newGenerator(nil, nil, 100)) near(charge(unit), 0) near(paid[1], 100)
local house = newGenerator(nil, 50, 100) house.spec_solarPanels.hasSolarPanels = false hour(house) near(charge(unit), 0) near(paid[1], 100)
house.spec_solarPanels.hasSolarPanels = true hour(house) near(charge(unit), 50 / 0.35) near(paid[1], 100)
-- Other farm, nobody's, under construction
fill(unit, 0) hour(newGenerator(41, nil, 0, 0, 2)) near(paid[2], 41) near(charge(unit), 0)
hour(newGenerator(41, nil, 0, 0, 0)) assert(next(paid) == nil)
local site = newGenerator(41) site.spec_incomePerHour.isFinished = false hour(site) assert(next(paid) == nil) near(charge(unit), 0)
-- Two farms' storage near: only the own one
local theirs = newUnit(6, 10, 0, 2) fill(theirs, 0) hour(wind) near(charge(theirs), 0) assert(charge(unit) > 0) P.removeUnit(theirs)
-- Range from the edge to the inverter: 100 m, and the rotor of the large turbine counts
local rotor = {size = {x = 41, z = 1.5}, center = {x = 0, z = 3.75}, rotYOffset = 0}
local large = newGenerator(2820, nil, 0, -40, 1, rotor) near(G.getDistance(large, 30, 3.75), 49.5) near(G.getDistance(large, -40, 60), 60 - 4.5)
moveTo(large, -120.4) assert(#P.getUnitsAround(large) == 1) moveTo(large, -120.6) assert(#P.getUnitsAround(large) == 0) hour(large) near(paid[1], 2820)
rotor.rotYOffset = math.pi / 2 large.rootNode.x = -21 near(G.getDistance(large, -21, 3.75 + 60), 39.5)
-- Without an inverter wind and sun only pay
for inverter in pairs(P.getInverters()) do PowerInverter.remove(inverter) end fill(unit, 0) hour(wind) near(paid[1], 41) near(charge(unit), 0) newInverter()
-- Skid on the trailer only while it stands
unit.powerStorage.isDriving = true P.invalidate() fill(unit, 0) hour(wind) near(paid[1], 41) near(charge(unit), 0) unit.powerStorage.isDriving = nil P.invalidate()
-- Switched off, client, no price
C.GENERATORS_CHARGE = false hour(wind) near(paid[1], 41) C.GENERATORS_CHARGE = true
wind.isServer = false hour(wind) assert(next(paid) == nil) wind.isServer = true
local get = g_fillTypeManager.getFillTypeByIndex g_fillTypeManager.getFillTypeByIndex = function() return {pricePerLiter = 0} end hour(wind) near(paid[1], 41) g_fillTypeManager.getFillTypeByIndex = get
-- Client's info box
local s = Stream.new() NetworkUtil.writeNodeObject = function(_, o) s.object = o end NetworkUtil.readNodeObject = function() return s.object end
streamWriteInt32 = streamWriteInt32 or function(st, v) st.i = v end streamReadInt32 = streamReadInt32 or function(st) return st.i end
streamWriteFloat32 = streamWriteFloat32 or function(st, v) st.f = v end streamReadFloat32 = streamReadFloat32 or function(st) return st.f end
Event = Event or {} Event.new = Event.new or function(mt) return setmetatable({}, mt) end
hour(wind) G.sendReceived() local client = {powerStorage = {}} events[1]:writeStream(s) s.object = client StorageReceivedEvent.emptyNew():readStream(s, {getIsServer = function() return true end})
near(client.powerStorage.received.kWh, G.getLastHour(unit), 1e-3) assert(G.getLastHour(client) > 0)
local lines = {} PlaceableBatteryStorage.addNetworkLine(function(a, b) lines[a] = b end, unit) assert(lines.psa_info_generators)
-- Settings: old file keeps its value and gets the new line
local xml, saved = {["powerStorage.calendarAgeing#factor"] = 0.5}, 0
getUserProfileAppPath = function() return "" end fileExists = function() return true end loadXMLFile = function() return 1 end delete = function() end createFolder = function() end createXMLFile = function() return 1 end
getXMLFloat = function(_, k) return xml[k] end setXMLFloat = function(_, k, v) xml[k] = v end getXMLBool = getXMLFloat setXMLBool = setXMLFloat saveXMLFile = function() saved = saved + 1 end
P.loadSettings() assert(xml["powerStorage.gridPrice#matchBaseGame"] == true and xml["powerStorage.gridPrice#nightShare"] == 0.5 and C.CALENDAR_FACTOR == 0.5 and C.GENERATORS_CHARGE and xml["powerStorage.windAndSolar#chargeStorage"] == true and saved == 1)
xml["powerStorage.windAndSolar#chargeStorage"] = false P.loadSettings() assert(not C.GENERATORS_CHARGE and saved == 1)
-- Generators at different sets of storage in one hour, small and large inverter: every kWh is stored or paid, once
P.reset() C.GENERATORS_CHARGE = true local cabinet, skid, far = newUnit(6, 0), newUnit(40, 150), newUnit(6, 900) for _, u in ipairs({cabinet, skid, far}) do fill(u, 0) end fill(cabinet, 40)
newInverter(0, 0, 1, 6) newInverter(150, 0, 1, 40) newInverter(900, 0, 1, 6)
local all = {newGenerator(100, nil, 0, -80), newGenerator(200, nil, 0, 75), newGenerator(300, nil, 0, 200), newGenerator(35, nil, 0, 900), newGenerator(70, nil, 0, 5000)} local before = charge(cabinet)
hour(unpack(all)) G.sendReceived() near((charge(cabinet) - before + charge(skid) + charge(far)) * 0.35 + (paid[1] or 0), 705, 1e-3) near(charge(far), 100, 1e-6) assert(paid[1] >= 70 and charge(skid) > 0 and charge(cabinet) <= 300.000001)
