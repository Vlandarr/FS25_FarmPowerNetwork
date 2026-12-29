-- What the mod costs, counted in Lua instructions like ScaleTest.lua, so with the same result on every PC. Every step has a
-- fixed limit, somewhat above what it took when it was written: whatever makes it slower later fails here. If a limit has to
-- go up, say why. 40 units, 100 consumers, 20 generators, 50 productions at 1, 10 and 50 inverters, all in one place and
-- as a chain of linked inverters. REPORT is set by a script outside to see the numbers, BENCH to measure time.
local P, G, U, L, HOUR = PowerStorage, PowerGenerators, PowerUsage, PowerLedger, 3600000
local FRAME = 5 * 1000 / 60                     -- ms of the game in one frame at 60 frames a second and time speed 5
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

local units, consumers, generators, productions, inverters = {}, {}, {}, {}, {}
for i = 1, 40 do units[i] = newUnit(i % 2 == 0 and 40 or 6, 0) end
for i = 1, 100 do local o, c = newObject(0), newObject(0) o.adsPowerOutlet = {} assert(ADS_Electricity.connect(c, o)) ADS_Electricity.setLoad(c, 0.5) o.adsLoad = c consumers[i] = o end
for i = 1, 20 do local g = newObject(0) g.spec_incomePerHour = {incomePerHour = 0, isFinished = true} g.getIncomePerHour = function() return 41 end g.spec_windTurbine = {} generators[i] = g end
for i = 1, 50 do
    local place, line = newObject(0), {name = "Flour", outputs = {{type = 13}}, status = 1, costsPerActiveMonth = 24, cyclesPerMonth = 240, cyclesPerHour = 10, cyclesPerMinute = 1 / 6}
    productions[i] = {isServer = true, owningPlaceable = place, productions = {line}, activeProductions = {line}, productionCostsToClaim = 0, output = 0, hours = FRAME / HOUR, getOwnerFarmId = function() return place.farmId end}
end
g_currentMission.productionChainManager = {getProductionPointsForFarmId = function(_, farmId) return farmId == 1 and productions or {} end}
g_currentMission.placeableSystem = {placeables = generators}

local function refill(level) for _, unit in ipairs(units) do for _, pack in pairs(unit.powerStorage.slots) do pack.charge, pack.throughput = level or 25, 0 end end end
for _, unit in ipairs(units) do fill(unit, 25) end
--- In a chain everything is spread evenly along it, at the inverters in turn. With 900 instead of 90 m between them each is a network.
local function build(count, isChain, distance)
    local spacing = distance or 90
    for _, inverter in ipairs(inverters) do PowerInverter.remove(inverter) end
    inverters = {}
    local function put(list, distance, get)
        for i, object in ipairs(list) do
            object = get ~= nil and get(object) or object
            moveTo(object, (isChain and (i - 1) % count * spacing or 0) + i % 7 * 3, distance + i % 5)
        end
    end
    for i = 1, count do inverters[i] = newInverter(isChain and (i - 1) * spacing or i % 7, isChain and 0 or i % 5, 1) end
    put(units, 5) put(consumers, 10) put(generators, 15) put(productions, 20, function(point) return point.owningPlaceable end)
    P.invalidate() refill()
end

local function pass(ms) env.dayTime = env.dayTime + ms if env.dayTime >= 24 * HOUR then env.dayTime, env.currentMonotonicDay = env.dayTime - 24 * HOUR, env.currentMonotonicDay + 1 end g_time = g_time + 16 end
--- In steps of 10 instructions, or more for what takes long.
local function getWork(callback, step)
    P.flush()                                   -- not what is still open from before
    local count = 0
    step = step or 10
    debug.sethook(function() count = count + step end, "", step) callback() debug.sethook()
    return count
end
-- About a tenth above what it took in 0.1.0.39
local LIMITS = {
    -- one update of one production. 39 is the test's own part, a normal update with the option on took 1,314
    off = 60, on = 1450, boosted1 = 3100, boosted10 = 2150, boosted50 = 2020, paused = 1750, range = 270,
    -- a place: 40 units with 920 packs, and one draw from them
    supply = 54000, totals = 256000, water = 150, dry = 42000, draw = 705000, mixed = 706000,
    -- after a change, and for each inverter
    network = 28000, networkInverter = 5500, places = 138000, placesInverter = 9500, known = 124000,
    -- billing, the same however many places. empty: nothing is left on site, so there is less to draw
    bill = 550000, hour = 1510000, empty = 262000,
    -- the shop, only while its page is open
    shop = 2170000, shopInverter = 2500, packets = 10, fields = 3500, cached = 710, unchanged = 2090000,
    -- the full hour of 50 greenhouses, with 10 pumps and 20 meters, and without a pump
    water50 = 2240000, noPump = 140,
    map = 1200, mapPair = 55, mapSame = 50}
local function limit(name, value, most)
    if REPORT ~= nil then REPORT(name, value, most) return end
    assert(value <= most, string.format("%s: %.0f, limit %.0f", name, value, most))
end
local function frames(n) for _ = 1, n do pass(FRAME) for _, point in ipairs(productions) do ProductionPoint.updateProduction(point) end end end
--- How many are boosted. Two updates tell how long one is.
local function setBoosted(count)
    refill() for _, point in ipairs(productions) do U.setBoost(point, false) end
    if P.CONFIG.ENHANCED_POWER then frames(2) for i = 1, count do assert(U.setBoost(productions[i], true)) end frames(2) end
end
local MINUTE = math.ceil(60000 / FRAME)

-- The shop, asked by a guest
dofile(ROOT .. "scripts/PowerShop.lua") dofile(ROOT .. "scripts/PowerShopMap.lua")
local received = 0 PowerShopFrame = {receive = function() received = received + 1 end}
local packets, fields = 0, 0
local guest = {getIsServer = function() return false end, sendEvent = function(self, event)
    packets = packets + 1
    local stream = Stream.new() event:writeStream(stream, self) fields = fields + stream.last
end}
g_currentMission.playerSystem = {getPlayerByConnection = function() return {farmId = 1} end}
local function ask(known) local stream = Stream.new() streamWriteUIntN(stream, 0, 2) streamWriteInt32(stream, known) streamWriteBool(stream, false) PowerShopRequestEvent.emptyNew():readStream(stream, guest) end
local function noop() end
local function control() return {absPosition = {0, 0}, absSize = {1, 1}, setText = noop, setVisible = noop, setSize = noop, setPosition = noop, mouseEvent = noop} end
local frame = setmetatable({}, {__index = function(self, key) if key == "fpnMap" then return nil end local c = control() rawset(self, key, c) return c end})
Overlay = {new = function() return {setColor = noop, delete = noop} end} PowerShopMap.bind(frame)

local results = {}
local function run(layout, count, isChain, distance)
    build(count, isChain, distance) L.reset() U.reset() L.update() PowerShop.reset()
    local work = {} results[layout .. count] = work
    local function at(name) return string.format("%s, %d inverters: %s", layout, count, name) end
    local function measure(name, most, callback, step)
        work[name] = getWork(callback, step)
        limit(at(name), work[name], most)
    end

    -- One production update on average, over a minute of the game: 720 frames with 50 productions
    local function updates(name, most, boosted)
        setBoosted(boosted) frames(5)
        local all = getWork(function() frames(MINUTE) end, 100) / MINUTE
        for i = 1, boosted do assert(U.getShopState(productions[i]).boosted, name) end
        work[name] = boosted > 0 and (all - (#productions - boosted) * work.on) / boosted or all / #productions
        limit(at("production update, " .. name), work[name], most)
        if boosted == 0 and name ~= "off" then U.passHour() end
    end
    P.CONFIG.ENHANCED_POWER = false updates("off", LIMITS.off, 0)
    P.CONFIG.ENHANCED_POWER = true updates("on", LIMITS.on, 0)
    updates("one boosted", LIMITS.boosted1, 1) updates("ten boosted", LIMITS.boosted10, 10) updates("fifty boosted", LIMITS.boosted50, 50)
    for _, name in ipairs({"one boosted", "ten boosted", "fifty boosted"}) do assert(REPORT or work[name] <= 3 * work.on, at(name) .. ": more than three times a normal update") end
    if distance ~= nil and count > 1 then
        -- Batteries on site at their reserve, with a crumb left, except in every tenth network: the rest comes from there
        setBoosted(10) for i, unit in ipairs(units) do if i % 10 ~= 0 then unit.powerStorage.settings.reserve = 50 for _, pack in pairs(unit.powerStorage.slots) do pack.charge = P.getCapacity(pack) / 2 + 2e-6 end end end
        P.flush() U.drawOpen(true) frames(5)
        work.crumb = (getWork(function() frames(MINUTE) end, 100) / MINUTE - 40 * work.on) / 10
        for i = 1, 10 do assert(U.getShopState(productions[i]).boosted) end
        for _, unit in ipairs(units) do unit.powerStorage.settings.reserve = 0 end refill() setBoosted(50)
        limit(at("production update, ten boosted, own at reserve"), work.crumb, LIMITS.boosted10)
    end
    refill(0) frames(2) work.paused = getWork(function() frames(MINUTE) end, 100) / MINUTE / #productions
    for _, point in ipairs(productions) do assert(U.getShopState(point).status == "paused") end
    limit(at("production update, fifty paused"), work.paused, LIMITS.paused) U.passHour()
    for _, point in ipairs(productions) do point.owningPlaceable.rootNode.z = 5000 end P.invalidate() frames(2)
    work.range = getWork(function() frames(10) end, 10) / 10 / #productions limit(at("production update, fifty out of range"), work.range, LIMITS.range)
    for i, point in ipairs(productions) do point.owningPlaceable.rootNode.z = 20 + i % 5 end P.invalidate() setBoosted(10)

    -- What a place can deliver, and one draw. Against the same units without looking at where they are
    local place = P.getPlaceOf(productions[1].owningPlaceable)
    assert(#place.units == 40 and (#place.near < 40) == (distance ~= nil and count > 1))
    measure("supply of a place", LIMITS.supply, function() P.getSupply(place) end)
    measure("the same units as a list", LIMITS.supply, function() P.getListUsable(place.units) end)
    measure("one draw", LIMITS.draw, function() P.supply(place, 1) end)
    local near = P.getListUsable(place.near)
    if #place.near < 40 then measure("one draw, on and off site", LIMITS.mixed, function() P.supply(place, near + 1) end) end
    measure("the same draw from a list", LIMITS.draw, function() P.drawFrom(place.units, 1) end)
    refill()
    -- The info box of an inverter with a pump, each time it is shown. Most work: nothing is left anywhere
    local _, _, _, list = P.getInverterUnits(inverters[1]) assert(#list == 40)
    measure("info box, storage", LIMITS.totals, function() P.getListTotals(list) end)
    measure("info box, water with power", LIMITS.water, function() assert(P.getHasUsable(list, 1)) end)
    refill(0) measure("info box, water without power", LIMITS.dry, function() assert(not P.getHasUsable(list, 1)) end) refill()

    -- After a change: the network and the first place, then all places
    P.getPlaceOf(productions[1].owningPlaceable)
    measure("new network and first place", LIMITS.network + count * LIMITS.networkInverter, function() P.invalidate() P.getPlaceOf(productions[1].owningPlaceable) end)
    measure("first look from all productions", LIMITS.places + count * LIMITS.placesInverter, function() for _, point in ipairs(productions) do P.getPlaceOf(point.owningPlaceable) end end)
    measure("another look from all productions", LIMITS.known, function() for _, point in ipairs(productions) do P.getPlaceOf(point.owningPlaceable) end end)

    -- Billing and the full hour, and what of it is the record of who used it
    local function bill() pass(60000) PowerGrid.settleAll() end
    local function hour() for _, generator in ipairs(generators) do PlaceableIncomePerHour.onHourChanged(generator) end P.deliverProductions() U.passHour() P.sellStored() end
    setBoosted(10) bill() frames(10) hour() refill()
    measure("billing step", LIMITS.bill, bill, 100) frames(10) refill()
    measure("full hour", LIMITS.hour, hour, 100)
    local recordFlow = L.recordFlow L.recordFlow = noop refill() measure("billing step without records", math.huge, bill, 100) frames(10) refill() measure("full hour without records", math.huge, hour, 100) L.recordFlow = recordFlow
    assert(REPORT or work["billing step"] <= work["billing step without records"] * 1.35 + 5000, "records of the billing step")
    -- Everything on site is empty: no draw for each place
    for _, unit in ipairs(units) do for _, pack in pairs(unit.powerStorage.slots) do pack.charge = unit == units[2] and 25 or 0 end end
    measure("billing step, most units empty", LIMITS.empty, bill, 100) refill()

    -- Nothing of the shop runs while nobody has its page open
    local calls = 0
    debug.sethook(function() if debug.getinfo(2, "S").source:find("PowerShop", 1, true) then calls = calls + 1 end end, "c")
    frames(50) bill() hour() L.update() L.refresh({[1] = true}) P.update() debug.sethook()
    assert(calls == 0, "the shop runs without being open")
    -- One snapshot for a guest, the same again, and what is sent
    g_time, packets, fields = g_time + 5000, 0, 0
    measure("shop snapshot with packets", LIMITS.shop + count * LIMITS.shopInverter, function() ask(0) end, 100)
    limit(at("packets"), packets, LIMITS.packets) limit(at("fields in them"), fields, LIMITS.fields + count * 20) assert(packets > 0)
    packets = 0 g_time = g_time + 100 measure("snapshot from the cache", LIMITS.cached, function() ask(1) end) assert(packets == 0)
    g_time = g_time + 5000 measure("unchanged snapshot", LIMITS.unchanged + count * LIMITS.shopInverter, function() ask(1) end, 100) assert(packets == 0, "sent again")

    -- The most the shop looks for a reason: all units are off
    setBoosted(0) for _, unit in ipairs(units) do unit.powerStorage.settings.isOff = true end
    measure("shop snapshot, all units off", LIMITS.shop + count * LIMITS.shopInverter, function() g_time = g_time + 5000 P.invalidate() ask(0) end, 100)
    assert(U.getShopState(productions[1]).status == "switchedOff")
    for _, unit in ipairs(units) do unit.powerStorage.settings.isOff = false end P.invalidate()

    -- The map: which inverters are linked, only when one of them is new
    local rows = {} for i, inverter in ipairs(inverters) do rows[i] = {key = "i" .. i, name = "", kw = 350, x = inverter.rootNode.x, z = inverter.rootNode.z, range = 100, network = "#1"} end
    rawset(frame, "fpnMap", nil)
    measure("map, new layout", LIMITS.map + count * count * LIMITS.mapPair, function() PowerShopMap.show(frame, rows, 1) end)
    measure("map, same layout", LIMITS.map + count * LIMITS.mapSame, function() PowerShopMap.show(frame, rows, 1) end) rawset(frame, "fpnMap", nil)
end
if BENCH ~= nil then return BENCH() end
for _, count in ipairs({1, 10, 50}) do run("one place", count, false) if count > 1 then run("chain", count, true) run("networks", count, true, 900) end end
-- However many inverters there are in one place, only what lists them takes longer
for _, name in ipairs({"off", "on", "one boosted", "ten boosted", "fifty boosted", "paused", "supply of a place", "one draw", "another look from all productions", "billing step", "full hour"}) do
    for _, count in ipairs({10, 50}) do
        local one, many = results["one place1"][name], results["one place" .. count][name]
        assert(many <= one * 1.03 + 20, string.format("%s: %.0f at one inverter, %.0f at %d", name, one, many, count))
    end
end

-- A charging station or pump looks for the grid in every frame while it runs. Most work: ten EM-100 and ten EM-150, all too far away
do
    local station, meters = newObject(0), {} ADS.ADS_ElectricityMeter = {instances = meters}
    for i = 1, 10 do meters[newObject(200 * i)] = true PowerMonitor.getMonitors()[newObject(-200 * i)] = true end
    limit("grid connection, none of 20 meters in range", getWork(function() assert(not StorageChargingStation.getHasGrid(station)) end), 2050)
    ADS.ADS_ElectricityMeter = nil PowerMonitor.reset()
end

-- The full hour of 50 greenhouses with 10 pumps and 20 meters. Nothing is stored, so all of them look for the grid
do
    local pumps, filled = {}, 0
    build(10, true, 900) refill(0) ADS.ADS_ElectricityMeter = {instances = {}}
    g_fillTypeManager.getFillTypeIndexByName = function(_, name) return ({WATER = 9, ELECTRICCHARGE = 7})[name] end
    for i = 1, 10 do
        pumps[i] = newObject(i * 900 - 900, 30) WaterPump.onFinalizePlacement(pumps[i])
        PowerMonitor.getMonitors()[newObject(i * 900 - 870, 30)] = true ADS.ADS_ElectricityMeter.instances[newObject(i * 900 - 500, 30)] = true
    end
    for _, point in ipairs(productions) do
        point.owningPlaceable.spec_greenhouse = {}
        point.storage = {getIsFillTypeSupported = function() return true end, getCapacity = function() return 40000 end, getFreeCapacity = function() return 40000 end, getFillLevel = function() return 0 end, setFillLevel = function() filled = filled + 1 end}
    end
    U.passHour() assert(filled == 50, filled)
    limit("full hour, 50 greenhouses on the grid", getWork(U.passHour), LIMITS.water50)
    for _, pump in ipairs(pumps) do WaterPump.onDelete(pump) end
    limit("full hour, 50 greenhouses without a pump", getWork(U.passHour), LIMITS.noPump)
    ADS.ADS_ElectricityMeter = nil PowerMonitor.reset() for _, point in ipairs(productions) do point.owningPlaceable.spec_greenhouse, point.storage = nil, nil end
end

-- Memory: a thousand updates and snapshots leave nothing behind. A small farm shows that as well: 3 units, 4 inverters, 5 sites
for _, consumer in ipairs(consumers) do ADS_Electricity.setLoad(consumer.adsLoad, 0) ADS_Electricity.disconnect(consumer.adsLoad) end
P.reset() L.reset() U.reset() PowerShop.reset() L.update() g_currentMission.placeableSystem.placeables = {}
while #productions > 5 do table.remove(productions) end
for i = 1, 4 do newInverter(i * 90 - 90) end units = {newUnit(6, 10), newUnit(8, 200), newUnit(4, 100)} for _, unit in ipairs(units) do fill(unit, 25) end
for i, point in ipairs(productions) do moveTo(point.owningPlaceable, i * 50, 5) end setBoosted(5)
local function repeated()
    for i = 1, 1000 do
        pass(FRAME * 60) for _, point in ipairs(productions) do ProductionPoint.updateProduction(point) end
        g_time = g_time + 600 ask(0) if i % 500 == 0 then refill() U.passHour() end
    end
end
repeated() collectgarbage() collectgarbage() local before = collectgarbage("count")
repeated() collectgarbage() collectgarbage()
limit("kB more after 1,000 updates and snapshots", collectgarbage("count") - before, 5)
for _, point in ipairs(productions) do assert(U.getShopState(point).boosted) end
assert(#errors == 0, errors[1])
