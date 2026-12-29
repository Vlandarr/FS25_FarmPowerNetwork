-- Many inverters in one place cost the same as one. This counts what Lua does (instructions), not time.
-- 40 units, 100 consumers, 20 generators, 50 productions. BENCH is set by a script outside to measure time.
local P, G, Q, I = PowerStorage, PowerGenerators, PowerProductions, PowerInverter
local HOUR = 3600000
local now = 24 * HOUR + 7 * HOUR
Season = {WINTER = 3} FarmlandManager = {NO_OWNER_FARM_ID = 0} MoneyType = {PROPERTY_INCOME = "property"} math.clamp = math.clamp or function(v, a, b) return math.max(a, math.min(b, v)) end
g_currentMission.environment = {currentPeriod = 1, currentYear = 1, currentMonotonicDay = 1, currentDay = 1, daysPerPeriod = 4, currentDayInPeriod = 1, currentHour = 7, timeAdjustment = 1, isSunOn = true, currentSeason = 1, weather = {getIsRaining = function() return false end}}
g_currentMission.addMoney = function() end
ADS_Config = {ELECTRICITY = {ENABLED = true, DUAL_RATE = true, DAY_PRICE = 1, NIGHT_PRICE = 0.5, DAY_START_HOUR = 6, NIGHT_START_HOUR = 22, DISPLAY_UPDATE_MS = 0}, COMPONENTS = {VEHICLE_LIFESPAN = 100}}
ADS_RoomProbe = {gameTimeMs = function() return now end} ADS_PowerOutlet = {getSocketOwner = function(o) return o end, getLoadKW = function(o) return o.kw or 0 end}
ADS_WallHeater = {flushElectricity = function() end, getLoadKW = function(c) return c.kw or 0 end, restoring = {}} ADS_Thermal = {flushParked = function() end, getEngineBlockHeaterSource = function(c) return c.source end} ADS_MainsCord = {flushCharge = function() end}
assert(loadfile(ADS_DIR .. "scripts/core/ADS_Electricity.lua"))()
for _, name in ipairs({"ADS_Config", "ADS_RoomProbe", "ADS_PowerOutlet", "ADS_WallHeater", "ADS_Thermal", "ADS_MainsCord", "ADS_Electricity"}) do ADS[name] = _G[name] end
PowerStorage.CONFIG.MATCH_GAME_PRICE = false ADS_Electricity.startMission() assert(PowerGrid.installHooks())
for _, name in ipairs({"PlaceableIncomePerHour", "PlaceableSolarPanels", "PlaceableWindTurbine"}) do assert(loadstring(gameSource(name .. ".lua")))() end
G.installHooks()
ProductionPoint = {} local mt = {__index = ProductionPoint}
function ProductionPoint:updateProduction() self.soldFillTypesToPayOut[7] = (self.soldFillTypesToPayOut[7] or 0) + 0.02 end
for _, name in ipairs({"saveToXMLFile", "loadFromXMLFile", "writeStream", "readStream", "registerSavegameXMLPaths"}) do ProductionPoint[name] = function() end end
InGameMenuProductionFrame = {updateMenuButtons = function() end} if Q ~= nil then Q.installHooks() end
g_currentMission.productionChainManager = {getProductionPointsForFarmId = function() return {} end}
g_cameraManager = {getActiveCamera = function() return {x = 0, y = 0, z = 0} end}
local events = 0 g_server.broadcastEvent = function() events = events + 1 end
local lamps = 0 local show = setVisibility setVisibility = function(...) lamps = lamps + 1 show(...) end

math.randomseed(1)
local function at(range) return math.random(-range, range), math.random(-range, range) end
local units, consumers, generators, productions = {}, {}, {}, {}
for i = 1, 40 do local x, z = at(40) units[i] = newUnit(i % 2 == 0 and 40 or 6, x, z) fill(units[i], 25) end
for i = 1, 100 do local x, z = at(40) local o, c = newObject(x, z), newObject(x, z) o.adsPowerOutlet = {} assert(ADS_Electricity.connect(c, o)) ADS_Electricity.setLoad(c, 0.5) consumers[i] = o end
for i = 1, 20 do local x, z = at(40) local g = newObject(x, z) g.spec_placement = {testAreas = {}} g.spec_incomePerHour = {incomePerHour = 0, isFinished = true} g.getIncomePerHour = function() return 41 end g.spec_windTurbine = {incomePerHour = 41, rotSpeedFactor = 1} generators[i] = g end
for i = 1, 50 do local place = newObject(at(40)) productions[i] = setmetatable({isServer = true, owningPlaceable = place, psaDistributesPower = true, productions = {{outputs = {{type = 7, amount = 1, sellDirectly = true}}}}, soldFillTypesToPayOut = {}, getOwnerFarmId = function() return 1 end, getName = function() return "p" end}, mt) end

local steps = {
    {"billing step, 100 consumers", function() now = now + HOUR / 60 PowerGrid.settleAll() end},
    {"meter reading, 100 consumers", function() ADS_Electricity.getReadings() end},
    {"production updates, 50", function() for _, p in ipairs(productions) do p:updateProduction() end end},
    {"full hour", function() now = now + 60000 for _, g in ipairs(generators) do PlaceableIncomePerHour.onHourChanged(g) end P.deliverProductions() if Q ~= nil then Q.writeLog() end G.sendReceived() end},
    {"lights, all in sight", function() g_time = g_time + 1000 I.update() end}
}
local inverters = {}
local function setInverters(count, maxOfSmall)
    for _, inverter in ipairs(inverters) do I.remove(inverter) end inverters = {}
    -- Every second one small, if there is a limit; the first is large, so that one alone reaches all.
    for i = 1, count do inverters[i] = newInverter(math.random(-10, 10), math.random(-10, 10), 1, i % 2 == 0 and maxOfSmall or nil) end
    for _, unit in ipairs(units) do fill(unit, 25) end
end
if BENCH ~= nil then BENCH(steps, setInverters, function() P.invalidate() end, function() return events end, P, consumers, generators, I, inverters) return end

local function getWork(callback)
    local count = 0
    debug.sethook(function() count = count + 1 end, "", 1) callback() debug.sethook()
    return count
end
local work = {}
for _, count in ipairs({1, 10, 50}) do
    setInverters(count, 6)
    assert(#P.getFarmUnits(1, 0, 0) == 40)
    for _, step in ipairs(steps) do step[2]() end       -- what is remembered is there now
    events, lamps = 0, 0
    for i, step in ipairs(steps) do
        for _, unit in ipairs(units) do fill(unit, 25) end
        work[i] = work[i] or {}
        work[i][count] = getWork(step[2])
    end
    assert(events == 40 and lamps == 0, events)         -- one message per unit, lights only when they change
end
for i, step in ipairs(steps) do
    local one, ten, fifty = work[i][1], work[i][10], work[i][50]
    if i < #steps then
        assert(ten <= one * 1.03 and fifty <= one * 1.03, string.format("%s: %d, %d, %d", step[1], one, ten, fifty))
    else        -- every light is looked at, but not the storage behind it
        assert((fifty - one) / 49 < 400, string.format("%s: %d, %d, %d", step[1], one, ten, fifty))
    end
end
-- Places with the same units share the list, and many changes at once lead to one new network
assert(P.getFarmUnits(1, 0, 0) == P.getFarmUnits(1, 5, 5) and P.getFarmUnits(1, 0, 0) == P.getUnitsAround(generators[1]))
local builds, translate = 0, getWorldTranslation
getWorldTranslation = function(node) if node == units[1].rootNode then builds = builds + 1 end return translate(node) end
setInverters(50, 6) P.addUnit(units[1]) P.getAvailable(1, 0, 0) P.getAvailable(1, 5, 0) P.getUnitsAround(generators[1]) assert(builds == 1, builds)
-- Another farm's change leaves this one alone
builds = 0 newInverter(0, 0, 2) P.getAvailable(1, 0, 0) assert(builds == 0) getWorldTranslation = translate
