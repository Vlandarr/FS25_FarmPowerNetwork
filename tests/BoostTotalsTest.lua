-- Boosted sites draw together, about once in a minute of the game (PowerUsage.lua). Every scenario runs twice, as it is and
-- with a look and a draw at every single update. What is left, used, lost, paid and produced has to be the same.
local isEvery = false
local P, G, U, L, HOUR = PowerStorage, PowerGenerators, PowerUsage, PowerLedger, 3600000
local env = {currentPeriod = 1, currentYear = 1, currentMonotonicDay = 1, currentDay = 1, daysPerPeriod = 1, currentDayInPeriod = 1, currentHour = 7, timeAdjustment = 1, dayTime = 7 * HOUR,
    isSunOn = true, currentSeason = 1, weather = {getIsRaining = function() return false end}}
local function getNow() return env.currentMonotonicDay * 24 * HOUR + env.dayTime end
Season = {WINTER = 3} FarmlandManager = {NO_OWNER_FARM_ID = 0} MoneyType = {PROPERTY_INCOME = "property"} math.clamp = math.clamp or function(v, a, b) return math.max(a, math.min(b, v)) end
g_currentMission.environment = env g_currentMission.addMoney = function() end g_currentMission.getHasPlayerPermission = function() return true end
ADS_Config = {ELECTRICITY = {ENABLED = true, DUAL_RATE = false, DAY_PRICE = 1, NIGHT_PRICE = 1, DAY_START_HOUR = 6, NIGHT_START_HOUR = 22, DISPLAY_UPDATE_MS = 0}, COMPONENTS = {VEHICLE_LIFESPAN = 100}}
ADS_RoomProbe = {gameTimeMs = getNow} ADS_PowerOutlet = {getSocketOwner = function(o) return o end, getLoadKW = function(o) return o.kw or 0 end}
ADS_WallHeater = {flushElectricity = function() end, getLoadKW = function(c) return c.kw or 0 end, restoring = {}} ADS_Thermal = {flushParked = function() end, getEngineBlockHeaterSource = function(c) return c.source end} ADS_MainsCord = {flushCharge = function() end}
assert(loadfile(ADS_DIR .. "scripts/core/ADS_Electricity.lua"))()
for _, name in ipairs({"ADS_Config", "ADS_RoomProbe", "ADS_PowerOutlet", "ADS_WallHeater", "ADS_Thermal", "ADS_MainsCord", "ADS_Electricity"}) do ADS[name] = _G[name] end
P.CONFIG.MATCH_GAME_PRICE, P.CONFIG.LOG_PRODUCTIONS = false, false ADS_Electricity.startMission() assert(PowerGrid.installHooks())
PowerTariff.getPrices = function() return 1, 1 end
PlaceableIncomePerHour = {onHourChanged = function() end} G.installHooks()
-- The game's part of a production, as little of it as possible: whatever else it does makes ours a smaller share
ProductionPoint = {PROD_STATUS = {RUNNING = 1}, delete = function() end}
local plain = function(self)
    local hours = self.hours
    for _, line in ipairs(self.activeProductions) do
        self.productionCostsToClaim = self.productionCostsToClaim + line.costsPerActiveMonth * hours / 24
        self.output = self.output + line.cyclesPerHour * hours
    end
end
ProductionPoint.updateProduction = plain U.installHooks()
g_server.broadcastEvent = function() end


local function play(name, o)
    math.randomseed(o.seed or 1)
    P.reset() L.reset() U.reset() env.dayTime, env.currentMonotonicDay = 7.13 * HOUR, 1 PowerGrid.settleAll() L.update()
    P.CONFIG.ENHANCED_POWER = true
    local cost = {} g_currentMission.addMoney = function(_, m, f) cost[f] = (cost[f] or 0) + m end
    for i = 0, 2 do newInverter(i * 90) end newInverter(300)       -- the last one is a network of its own, with the far unit
    local near, far = newUnit(6, -60), newUnit(8, 330) local both = newUnit(4, 45)
    fill(near, o.near) fill(far, o.far) fill(both, o.both or o.near)
    if o.reserve then for _, u in ipairs({near, both}) do u.powerStorage.settings.reserve = 50 for i = 1, u.powerStorage.numSlots do local p = u.powerStorage.slots[i] p.charge = P.getCapacity(p) / 2 + 2e-6 end end end
    if o.grid then far.powerStorage.settings.gridMode = StorageSettings.ALWAYS end
    local loads = {}
    for i = 1, o.loads or 0 do local a, c = newObject(i * 60 - 60), newObject(0) a.adsPowerOutlet = {} assert(ADS_Electricity.connect(c, a)) ADS_Electricity.setLoad(c, 3) loads[i] = c end
    local first = (ADS_Electricity.getReadings()[1] or {kWh = 0}).kWh
    local points = {}
    for i = 1, 6 do
        local place = newObject(({-50, -40, -45, 60, 195, 340})[i])
        local line = {name = "Flour", outputs = {{type = 13}}, status = 1, costsPerActiveMonth = 24 * i * (o.cost or 1), cyclesPerMonth = 240, cyclesPerHour = 10, cyclesPerMinute = 1 / 6}
        points[i] = {isServer = true, owningPlaceable = place, productions = {line}, activeProductions = {line}, productionCostsToClaim = 0, output = 0, hours = 0, getOwnerFarmId = function() return 1 end}
    end
    local function tick(ms)
        env.dayTime = env.dayTime + ms if env.dayTime >= 24 * HOUR then env.dayTime, env.currentMonotonicDay = env.dayTime - 24 * HOUR, env.currentMonotonicDay + 1 end
        for _, p in ipairs(points) do p.hours = ms / HOUR if isEvery then U.drawOpen(true) end ProductionPoint.updateProduction(p) if isEvery then U.drawOpen(true) end end
    end
    tick(80) tick(80)
    for i = 1, 5 do U.setBoost(points[i], true) end
    local paused = 0
    for step = 1, o.steps do
        local r = math.random()
        local ms = o.jumps and r < 0.01 and math.random(1, 90) * 60000 or o.dt or 80 + 200 * math.random()
        tick(ms)
        if o.switch and step % 370 == 0 then ADS_Electricity.setLoad(loads[1], step % 740 == 0 and 3 or 25) end
        for i = 1, 5 do local s = U.getShopState and o.watch and U.getShopState(points[i]).status == "paused" and 1 or 0 paused = paused + s end
        
        if step % 2000 == 0 then U.passHour() P.flush() end
    end
    PowerGrid.settleAll() U.settle()
    local out = {}
    for i, u in ipairs({near, both, far}) do out["charge" .. i] = P.getListTotals({u}) end
    for i, p in ipairs(points) do out["cash" .. i], out["made" .. i] = p.productionCostsToClaim, p.output end
    local rows, _, sums = L.getDetails(1, "today")
    local n = {used = 0, trans = 0}
    for key, row in pairs(rows) do local name = "row " .. tostring(row.kind) .. " " .. tostring(row.name) .. (key:gsub("o%d+", function(id) for i, p in ipairs(points) do if p.owningPlaceable.uniqueId == id then return "P" .. i end end return "x" end)) out[name] = (out[name] or 0) + (row.used or 0) end
    out.used = sums.used out.bought = (ADS_Electricity.getReadings()[1] or {kWh = 0}).kWh - first out.paused = paused
    for _, c in ipairs(loads) do ADS_Electricity.setLoad(c, 0) ADS_Electricity.disconnect(c) end
    return out
end
local names = {charge1 = 1, charge2 = 1, charge3 = 1}
--- slack: with other consumers and overlapping ranges, which of the batteries gives how much depends a little on the order.
local function run(name, o, slack)
    isEvery = false local a = play(name, o)
    isEvery = true local b = play(name, o)
    local stored, left = 0, 0
    for key, value in pairs(b) do
        if names[key] then stored, left = stored + value, left + (a[key] or 0) end
        assert(math.abs((a[key] or 0) - value) <= (slack or 1e-6), string.format("%s: %s is %.9g, with a draw at every update %.9g", name, key, a[key] or 0, value))
    end
    for key in pairs(a) do assert(b[key] ~= nil, name .. ": " .. key) end
    near(left, stored) near(a.used, b.used) assert(b.used > 0)
end
run("plenty on site", {near = 40, far = 40, steps = 3000})
run("off site", {near = 0, far = 40, both = 0, steps = 3000})
run("mixed, runs out on site", {near = 0.05, far = 40, both = 0.05, steps = 3000, cost = 6})
-- What is on site is at its reserve, all comes from the other network: one look in a minute of the game is enough
local looks, getSupplies = 0, P.getSupplies P.getSupplies = function(...) if not isEvery then looks = looks + 1 end return getSupplies(...) end
run("at the reserve", {near = 40, far = 40, steps = 3000, reserve = true}, 1e-3) P.getSupplies = getSupplies
assert(looks > 0 and looks <= 5 * (3000 * 0.18 / 60 + 4), looks)
run("jumps", {near = 2, far = 40, both = 2, steps = 2500, jumps = true, cost = 1})
run("runs out", {near = 0.1, far = 0.1, steps = 3000, cost = 10})
run("plenty, loads", {near = 40, far = 40, steps = 3000, loads = 4}, 2e-3)
run("runs out, loads", {near = 0.3, far = 0.3, steps = 3000, loads = 4, cost = 5}, 2e-3)
run("switching loads", {near = 0.3, far = 0.3, steps = 3000, loads = 3, cost = 3, switch = true}, 2e-3)
run("jumps, loads", {near = 6, far = 9, steps = 3000, loads = 3, cost = 1, jumps = true}, 2e-3)
run("nearly full, grid", {near = 49, far = 49, steps = 3000, loads = 2, grid = true}, 2e-3)
run("grid charging", {near = 3, far = 3, steps = 3000, loads = 2, grid = true}, 2e-3)

-- What is open is out of the packs as soon as anything needs to know, or changes something
dofile(ROOT .. "scripts/PowerShop.lua") PowerShopFrame = {receive = function() end}
g_currentMission.playerSystem = {getPlayerByConnection = function() return {farmId = 1} end} g_currentMission.getHasPlayerPermission = function() return true end
g_server.broadcastEvent = function() end PowerStorage.saveSetting = function() end
local unit, mill, inverter
local function getCharge() local sum = 0 for _, pack in pairs(unit.powerStorage.slots) do sum = sum + pack.charge end return sum end
local function update(ms) env.dayTime = env.dayTime + ms mill.hours = ms / HOUR ProductionPoint.updateProduction(mill) end
--- isBilled: the two updates at normal speed before it are billed as well.
local function moment(name, callback, isBilled)
    P.reset() L.reset() U.reset() env.dayTime, env.currentMonotonicDay = 7.1 * HOUR, 1 PowerGrid.settleAll() L.update() P.CONFIG.ENHANCED_POWER = true
    inverter, unit = newInverter(0), newUnit(8, 10) fill(unit, 40)
    local place, line = newObject(5), {name = "Flour", outputs = {{type = 13}}, status = 1, costsPerActiveMonth = 240, cyclesPerMonth = 240, cyclesPerHour = 10}
    mill = {isServer = true, owningPlaceable = place, productions = {line}, activeProductions = {line}, productionCostsToClaim = 0, output = 0, hours = 0, getOwnerFarmId = function() return place.farmId end}
    g_currentMission.productionChainManager = {getProductionPointsForFarmId = function() return {mill} end} g_currentMission.placeableSystem = {placeables = {}}
    update(80) update(80) assert(U.setBoost(mill, true), name)
    update(80) near(getCharge(), 320, 1e-9)                                     -- looked up, nothing drawn yet
    for _ = 1, 10 do update(80) end near(getCharge(), 320, 1e-9)
    callback()
    local used = (isBilled and 12 or 11) * 80 / HOUR * 10 * 0.9 * 2
    near(getCharge(), 320 - used, used * 0.01)
end
moment("next minute", function() env.dayTime = env.dayTime + 59000 update(80) near(getCharge(), 320 - 11 * 80 / HOUR * 18, 1e-6) end)
moment("hour of the storage", function() P:onHourChanged() end, true)
moment("hour of the records", function() env.currentHour = env.currentHour + 1 L.update() local rows = L.getDetails(1, "last") assert(next(rows) ~= nil) env.currentHour = env.currentHour - 1 end)
moment("saving", function() P.deliverProductions(true) U.settle() end, true)
moment("shop", function() PowerShop.reset() PowerShop.request(1, 0) end)
moment("records", function() L.getDetails(1, "today") end)
moment("screens", function() L.refresh({[1] = true}) end)
moment("normal speed", function() U.setBoost(mill, false) end)
moment("option off", function() U.setEnhanced(false) end, true)
moment("new inverter", function() newInverter(20) end)
moment("inverter removed", function() P.removeInverter(inverter) end)
moment("storage removed", function() P.removeUnit(unit) end)
moment("storage off", function() StorageSettings.change(unit.powerStorage.settings, StorageSettings.POWER) end)
moment("production removed", function() ProductionPoint.delete(mill) end)
moment("another consumer", function() local before = getCharge() P.supply(P.getPlaceAt(1, 5, 0), 0) end)
moment("totals", function() P.getListTotals({unit}) end)
assert(#errors == 0, errors[1])
