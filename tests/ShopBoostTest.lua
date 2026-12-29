-- Simulated native production callback with the real inverter, packs, settlement and shop hooks.
local U, P = PowerUsage, PowerStorage
local status = {RUNNING = 1, INACTIVE = 2, MISSING_INPUTS = 3, NO_OUTPUT_SPACE = 4}
local env = {dayTime = 0, timeAdjustment = 1}
g_currentMission.environment = env
PowerTariff.getPrices = function() return 1 end
local settlementCount = 0
PowerGrid.settleAll = function() settlementCount = settlementCount + 1 end
local function measured(object, kind)
    local flows = PowerLedger.getDetails(1, "today")
    return flows[PowerLedger.getSiteKey(kind or "production", object)].used
end

local function recipe(output, direct)
    return {outputs = {{type = output or 13, sellDirectly = direct}}, status = status.RUNNING,
        costsPerActiveMonth = 240, cyclesPerMonth = 240, cyclesPerHour = 10, cyclesPerMinute = 1 / 6}
end

local function newPoint(line, x)
    local place = newObject(x or 10, 0)
    return {isServer = true, owningPlaceable = place, productions = {line}, activeProductions = {line},
        productionCostsToClaim = 0, getOwnerFarmId = function() return place.farmId end,
        input = 1000, output = 0}
end

ProductionPoint = {PROD_STATUS = status, delete = function(self) return self end}
function ProductionPoint:updateProduction(hours)
    local duration = env.timeAdjustment * hours
    for _, line in ipairs(self.activeProductions) do
        near(line.cyclesPerMonth, line.cyclesPerHour * 24)
        near(line.cyclesPerMinute, line.cyclesPerHour / 60)
        if self.throw then error("callback error") end
        if self.steal then PowerLedger.recordFlow(1, "ads", nil, 0, 0, 0, P.drawFrom(P.getFarmUnits(1), 1000)) end
        if self.block then line.status = status.NO_OUTPUT_SPACE end
        self.productionCostsToClaim = self.productionCostsToClaim + line.costsPerActiveMonth * duration / 24
        if line.status == status.RUNNING then
            local cycles = line.cyclesPerHour * duration / #self.activeProductions
            self.input, self.output = self.input - 2 * cycles, self.output + cycles
        end
    end
    return 1, nil, 3
end
U.installHooks()
U.installHooks()
local function run(point, hours)
    env.dayTime = env.dayTime + hours * 3600000
    local a, b, c = ProductionPoint.updateProduction(point, hours)
    assert(a == 1 and b == nil and c == 3)
    for _, line in ipairs(point.activeProductions) do
        assert(line.cyclesPerMonth == 240 and line.cyclesPerHour == 10 and line.cyclesPerMinute == 1 / 6)
    end
end

local inverter = newInverter(0, 0)
local unit = newUnit(8, 1, 0)
fill(unit, 40)
local function stored() return (P.getListTotals({unit})) end
local mill = newPoint(recipe())
local place, line = mill.owningPlaceable, mill.productions[1]
assert(U.getShopState(mill).status == "off" and not U.setBoost(mill, true))
P.CONFIG.ENHANCED_POWER = true
assert(U.getShopState(mill).status == "ready")
near(U.getShopState(mill).rate, 9)
local server = g_server
g_server = nil
assert(not U.setBoost(mill, true))
g_server = server
mill.isServer = false
assert(not U.setBoost(mill, true))
mill.isServer = true
local distant = newPoint(recipe(), 101)
assert(U.getShopState(distant).status == "range" and not U.setBoost(distant, true))
for _, direct in ipairs({true, false}) do
    local plant = newPoint(recipe())
    -- A single electricity recipe excludes the whole site, even while inactive.
    plant.productions[2] = recipe(7, direct)
    assert(U.getShopState(plant).status == "generator" and not U.setBoost(plant, true))
end

-- Same native upkeep, 20% more cycles and input, twice the electric charge, no second hourly charge.
settlementCount = 0
run(mill, 1)
near(mill.input, 980) near(mill.output, 10) near(mill.productionCostsToClaim, 1)
near(stored(), 320)
U.passHour()
near(stored(), 311) near(measured(place), 9)
assert(U.setBoost(mill, true) and U.getShopState(mill).boosted)
near(U.getShopState(mill).rate, 18)
run(mill, 1)
near(mill.input, 956) near(mill.output, 22) near(mill.productionCostsToClaim, 2)
near(stored(), 293) near(measured(place), 27)
U.passHour()
near(stored(), 293) near(U.getKW(1), 18)
assert(settlementCount == 2)
env.timeAdjustment = 0.5
near(U.getShopState(mill).rate, 9)
run(mill, 0.5)
near(stored(), 288.5) near(mill.output, 25)
env.timeAdjustment = 1

-- Existing and newly blocked lines pay only their regular share, no boost premium.
for state, label in pairs({[status.MISSING_INPUTS] = "inputs", [status.NO_OUTPUT_SPACE] = "outputs", [status.INACTIVE] = "idle"}) do
    line.status = state
    local snapshot = U.getShopState(mill)
    assert(snapshot.enabled and not snapshot.boosted and snapshot.status == label)
    local before = stored()
    run(mill, 1)
    U.passHour()
    near(before - stored(), 9) near(mill.output, 25)
end
line.status, mill.block = status.RUNNING, true
local before = stored()
run(mill, 1)
U.passHour()
near(before - stored(), 9) near(mill.output, 25)
mill.block, line.status = nil, status.RUNNING
local blocked = recipe()
blocked.status = status.MISSING_INPUTS
mill.activeProductions[2] = blocked
local mixed = U.getShopState(mill)
near(mixed.normalRate, 18) near(mixed.boostRate, 27) near(mixed.rate, 27)
before = stored()
run(mill, 1)
near(mill.output, 31) near(before - stored(), 27)
mill.activeProductions[2] = nil
mill.throw = true
local ok, err = pcall(run, mill, 1)
assert(not ok and err:find("callback error") and line.cyclesPerMonth == 240 and line.cyclesPerHour == 10)
mill.throw = false

-- Eight usable kWh cannot cover the next boosted hour. Pause before processing: normal speed and bill, the choice stays.
unit.powerStorage.settings.reserve = 50
fill(unit, 26)
local low = U.getShopState(mill)
assert(low.status == "paused" and low.enabled and not low.boosted)
near(low.normalRate, 9) near(low.boostRate, 18)
local cash = mill.productionCostsToClaim
run(mill, 1)
near(mill.output, 41)
assert(U.getShopState(mill).enabled and U.getShopState(mill).status == "paused")
U.passHour()
near(stored(), 200, 0.01) near(mill.productionCostsToClaim - cash, 2, 0.01)
-- Saved while paused, it is the plain choice. Normal can be chosen while paused, and then nothing resumes.
setXMLString, setXMLInt = Xml.setValue, Xml.setValue
getXMLString, getXMLInt, hasXMLProperty = Xml.getValue, Xml.getValue, Xml.hasProperty
local pausedSave = Xml.new()
U.saveShop(pausedSave)
assert(pausedSave:getValue("powerStorage.boosts.site(0)#uniqueId") == place.uniqueId)
assert(U.setBoost(mill, false) and not U.getShopState(mill).enabled)
fill(unit, 40)
run(mill, 1)
near(mill.output, 51)
U.passHour()

-- A site updated every minute needs 0.3 kWh, not 18. A first ordinary native invoice
-- establishes that cadence. On depletion it pauses until a full boosted hour, 18 kWh, is there again.
local fast = newPoint(recipe())
fill(unit, 25.1)
run(fast, 1 / 60)
U.passHour()
near(stored(), 200.65)
assert(U.getShopState(fast).status == "ready" and U.setBoost(fast, true))
run(fast, 1 / 60)
run(fast, 1 / 60)
near(stored(), 200.05)
assert(U.getShopState(fast).status == "paused")
local claimed = fast.productionCostsToClaim
run(fast, 1 / 60)
near(fast.output, 10 / 60 * 2 + 12 / 60 * 2)
near(fast.productionCostsToClaim - claimed, 1 / 60)
assert(U.getShopState(fast).enabled and U.getShopState(fast).status == "paused")
U.passHour()
local function gain(hours) local old = fast.output run(fast, hours) return fast.output - old end
-- More than one update needs, but less than an hour: no going on and off around the limit.
for _, charge in ipairs({25.05, 26, 25.1, 27.2}) do
    fill(unit, charge)
    near(gain(1 / 60), 10 / 60)
    assert(U.getShopState(fast).status == "paused" and not U.getShopState(fast).boosted)
    U.passHour()
end
fill(unit, 27.25)
near(gain(1 / 60), 12 / 60) near(stored(), 217.7)
assert(U.getShopState(fast).status == "active" and U.getShopState(fast).boosted)
-- Once it runs, it goes on below the hour down to the reserve.
for _ = 1, 50 do near(gain(1 / 60), 12 / 60) end
near(stored(), 202.7)
-- A skip can be longer than the cadence used for the estimate. Recheck before running.
near(gain(1), 10)
assert(U.getShopState(fast).enabled and U.getShopState(fast).status == "paused")
U.passHour()
assert(U.setBoost(fast, false))

-- Another consumer empties the storage during the update: the premium is not paid in money, and it pauses.
fill(unit, 40)
run(mill, 1) U.passHour()
fill(unit, 40)
assert(U.setBoost(mill, true))
mill.steal = true
cash = mill.productionCostsToClaim
run(mill, 1)
mill.steal = nil
U.drawOpen()
near(mill.productionCostsToClaim - cash, 10, 0.2)     -- drawing that much wears the packs, and frees a little of the reserve
assert(U.getShopState(mill).enabled and U.getShopState(mill).status == "paused")
assert(U.setBoost(mill, false))
unit.powerStorage.settings.reserve = 0
fill(unit, 40)
assert(U.getShopState(mill).status == "ready" and U.setBoost(mill, true))
assert(U.setBoost(mill, false) and not U.getShopState(mill).enabled)

-- Shared shortage is attributed by actual eligible costs, never by a site count.
local bakery = newPoint(recipe())
fill(unit, 1)
before = measured(place)
run(mill, 1) run(bakery, 3)
U.passHour()
near(measured(place) - before, 2) near(measured(bakery.owningPlaceable), 6)
fill(unit, 40)

-- Choices survive reload by placeable and farm, with no boost inherited on sale or deletion.
local save = Xml.new()
assert(U.setBoost(mill, true))
U.saveShop(save)
U.reset()
U.loadShop(Xml.new())
assert(not U.getShopState(mill).enabled)
U.loadShop(save)
-- How long an update is, is not saved. The first one runs at normal speed.
assert(U.getShopState(mill).enabled and not U.getShopState(mill).boosted and U.getShopState(mill).status == "ready")
local function made(hours) local old = mill.output run(mill, hours) return mill.output - old end
near(made(1 / 60), 10 / 60)
assert(U.getShopState(mill).boosted)
near(made(1 / 60), 12 / 60)
-- What was saved while paused comes back as the choice as well.
U.reset()
U.loadShop(pausedSave)
near(made(1 / 60), 10 / 60) near(made(1 / 60), 12 / 60)
-- When loading, a production can be updated before the inverter is there. An inverter can also be moved away and come back.
U.reset()
U.loadShop(save)
for _ = 1, 2 do
    moveTo(inverter, 5000)
    near(made(1 / 60), 10 / 60)
    local away = U.getShopState(mill)
    assert(away.enabled and not away.boosted and away.status == "range")
    env.dayTime = env.dayTime + 10 * 3600000
    moveTo(inverter, 0)
    near(made(1 / 60), 10 / 60)
    assert(U.getShopState(mill).status == "active")
    near(made(1 / 60), 12 / 60)
end
moveTo(inverter, 5000)
assert(U.setBoost(mill, false) and not U.getShopState(mill).enabled and not U.setBoost(mill, true))
moveTo(inverter, 0)
U.loadShop(save)
place.farmId = 2
run(mill, 1)
place.farmId = 1
assert(not U.getShopState(mill).enabled)
U.loadShop(save)
assert(ProductionPoint.delete(mill) == mill and not U.getShopState(mill).enabled)
P.saveSetting, g_server.broadcastEvent = function() end, function() end
U.loadShop(save)
U.setEnhanced(false)
U.setEnhanced(true)
assert(not U.getShopState(mill).enabled)

-- Thirty sites update in the same game minute. One ADS settlement and no shared or duplicate draws.
U.passHour()
fill(unit, 40)
local sites = {}
for i = 1, 30 do
    sites[i] = newPoint(recipe(), i)
    assert(U.setBoost(sites[i], true))
end
settlementCount = 0
env.dayTime = env.dayTime + 60000
for _, point in ipairs(sites) do
    ProductionPoint.updateProduction(point, 1 / 60)
    near(measured(point.owningPlaceable), 0.3)
end
assert(settlementCount == 1)
near(stored(), 311)

-- A greenhouse can be boosted, but its automatic pump remains a separate, ordinary withdrawal.
local greenhouse, level = sites[1], 0
g_fillTypeManager.getFillTypeIndexByName = function(_, name) return ({WATER = 9, ELECTRICCHARGE = 7})[name] end
WaterPump.onFinalizePlacement(newObject(0, 0))
greenhouse.owningPlaceable.spec_greenhouse = {}
greenhouse.storage = {
    getIsFillTypeSupported = function(_, id) return id == 9 end,
    getCapacity = function() return 4000 end, getFreeCapacity = function() return 4000 - level end,
    getFillLevel = function() return level end, setFillLevel = function(_, value) level = value end
}
g_currentMission.productionChainManager = {getProductionPointsForFarmId = function() return sites end}
U.passHour()
near(level, 1000)
near(measured(greenhouse.owningPlaceable, "irrigation"), 20)
near(measured(greenhouse.owningPlaceable), 0.3)
near(stored(), 291)
local flows, _, totals = PowerLedger.getDetails(1, "today")
local sum = 0
for _, row in pairs(flows) do sum = sum + row.used end
near(totals.used, sum)
