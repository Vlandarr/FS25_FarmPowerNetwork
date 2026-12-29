PowerStorage.CONFIG.MATCH_GAME_PRICE = false     -- TariffTest.lua has the prices
local P, HOUR, now = PowerStorage, 3600000, nil
local S = StorageSettings
local f = assert(io.open(ROOT .. "scripts/PowerGrid.lua", "rb")) local text = f:read("*a") f:close()
ADS_Config = {ELECTRICITY = {ENABLED = true, DUAL_RATE = true, DAY_PRICE = 0.2, NIGHT_PRICE = 0.1, DAY_START_HOUR = 7, NIGHT_START_HOUR = 21, DISPLAY_UPDATE_MS = 0}, COMPONENTS = {VEHICLE_LIFESPAN = 100}}
ADS_RoomProbe = {gameTimeMs = function() return now end}
ADS_PowerOutlet = {getSocketOwner = function(o) return o end, getLoadKW = function() return 0 end}
ADS_WallHeater = {flushElectricity = function() end, getLoadKW = function() return 0 end, restoring = {}}
ADS_MainsCord = {flushCharge = function() end}
MoneyType = {register = function() return 1 end}
local paid = 0
g_currentMission.addMoney = function(_, amount) paid = paid - amount end
g_farmManager = {getFarms = function() return {{farmId = FarmManager.SPECTATOR_FARM_ID}, {farmId = 1}, {farmId = 2}} end, getFarmById = function() return {} end}
local a, full, other
local function set(h) now = h * HOUR local e, day = g_currentMission.environment, math.floor(h / 24)
    e.currentMonotonicDay, e.currentDay, e.currentPeriod, e.currentDayInPeriod = day, day, math.floor((day - 1) / 4) + 1, (day - 1) % 4 + 1 end
local function start(isOn, h)
    ADS_Electricity = nil assert(loadfile(ADS_DIR .. "scripts/core/ADS_Electricity.lua"))()
    for _, name in ipairs({"ADS_Config", "ADS_RoomProbe", "ADS_PowerOutlet", "ADS_WallHeater", "ADS_MainsCord", "ADS_Electricity"}) do ADS[name] = _G[name] end
    paid = 0
    assert(loadstring(text))()
    g_currentMission.environment = {currentYear = 1, daysPerPeriod = 4} set(h)
    ADS_Electricity.loadMap() ADS_Electricity.startMission() assert(PowerGrid.installHooks()) PowerGrid.settleAll()
    P.reset() newInverter() a, full, other = newUnit(6), newUnit(1, 900), newUnit(1, 0, 0, 2)
    for _, u in ipairs({a, full, other}) do assert(u.powerStorage.settings.gridMode == S.OFF and u.powerStorage.settings.gridLimit == 50) u.powerStorage.settings.gridLimit = 80 end
    if isOn then for _, u in ipairs({a, full, other}) do S.change(u.powerStorage.settings, S.GRID_MODE) end end
    fill(a, 0) fill(full, 45) fill(other, 0)
    a.powerStorage.slots[2] = P.newPack(0, 3000) a.powerStorage.slots[3] = nil
end
local function go(h) set(h) PowerGrid.settleAll() end
local function meter(farm) return ADS_Electricity.getReadings()[farm] or {kWh = 0, cost = 0, dayKWh = 0} end
-- As bought: nothing happens
start(false, 31) for h = 32, 60 do go(h) end
near(P.getListTotals({a, other}), 0) near(meter(1).kWh, 0)
-- One sleep, hour by hour, odd steps: the same, only 21:00 to 07:00
for _, step in ipairs({30, 1, 0.37}) do
    start(true, 31) local h = 31 while h < 44.9 do h = math.min(h + step, 44.9) go(h) end near(P.getListTotals({a}), 0)
    go(46.5) near(a.powerStorage.slots[1].charge, 6) near(meter(1).kWh, 30) near(meter(2).kWh, 6)
    while h < 61 do h = math.min(h + step, 61) if h > 46.5 then go(h) end end
    near(a.powerStorage.slots[1].charge, 40) near(a.powerStorage.slots[2].charge, 32) assert(a.powerStorage.slots[3] == nil)
    near(full.powerStorage.slots[1].charge, 45)
    near(meter(1).kWh, 192) near(meter(1).cost, 19.2) near(meter(1).dayKWh, 0) near(meter(2).kWh, 40) near(a.powerStorage.slots[1].throughput, 0)
end
-- Asleep across the end of the month (day 5 begins at hour 120): billed once, on both sides
for _, step in ipairs({12, 1}) do
    start(true, 116) local h = 116
    while h < 128 do h = h + step set(h) ADS_Electricity.onCalendarChanged() PowerGrid.settleAll() end
    near(P.getListTotals({a, other}), 232) near(paid + meter(1).cost + meter(2).cost, 23.2) assert(paid > 0 and (step > 1 or meter(1).cost > 0))
end
-- A load runs on stored power, the grid refills it: every kWh is drawn once and billed once
start(true, 45) fill(a, 40)
local pump, socket = newObject(), newObject() socket.adsPowerOutlet = {}
assert(ADS_Electricity.connect(pump, socket)) ADS_Electricity.setLoad(pump, 6) go(47)
-- The packs wear a little by that, so 80 % is a little less than before
local charge, capacity = P.getListTotals({a}) near(charge, 0.8 * capacity) near(meter(1).kWh, 12 - (240 - charge)) ADS_Electricity.disconnect(pump)
-- Driving off: charged up to that moment
fill(a, 0) go(48) near(P.getListTotals({a}), 24) a.powerStorage.isDriving = true go(50) near(P.getListTotals({a}), 24)
a.powerStorage.isDriving = false go(51) near(P.getListTotals({a}), 48)
-- Clients see what the server says
local s = Stream.new() P.writeSlots(s, a.powerStorage.slots, 6) near(P.readSlots(s, 6)[1].charge, 8, 0.03)
local server = g_server g_server = nil go(52) near(P.getListTotals({a}), 48) g_server = server
-- Left at 80 % a pack does not count as nearly full
fill(a, 40) for _ = 1, 48 do P.agePacks(a.powerStorage.slots, 6, 4) end near(a.powerStorage.slots[1].calendar, 0.02)
-- Bought power is counted, used first, and never more than there is
start(true, 45) fill(a, 5) go(46) local pack = a.powerStorage.slots[1] near(pack.charge, 9) near(pack.bought, 4)
near(P.draw(1, 0, 0, 18), 18) near(pack.bought, 1) near(P.draw(1, 0, 0, 18), 18) near(pack.bought, 0) near(pack.charge, 3)
go(47) near(pack.bought, 4) near(P.copyPack(pack).bought, 4) near(P.store(1, 30, {a}), 30) near(pack.bought, 4)
local xml = Xml.new() P.saveSlots(xml, "k", a.powerStorage.slots, 6) near(P.loadSlots(xml, "k", 6)[1].bought, 4)
xml.values["k.pack(0)#bought"] = 99 near(P.loadSlots(xml, "k", 6)[1].bought, pack.charge) xml.values["k.pack(0)#bought"] = nil near(P.loadSlots(xml, "k", 6)[1].bought, 0)
s = Stream.new() P.writeSlots(s, a.powerStorage.slots, 6) near(P.readSlots(s, 6)[1].bought, 4, 0.03)
math.randomseed(1) for i = 1, 400 do if i % 3 == 0 then go(47 + i * 0.4) elseif i % 3 == 1 then P.draw(1, 0, 0, math.random() * 60) else P.store(1, math.random() * 20) end
    for _, p in pairs(a.powerStorage.slots) do assert(p.bought >= 0 and p.bought <= p.charge and p.charge <= P.getCapacity(p) + 1e-9) end end
-- Any time, a higher limit, by day at the day price. Off: nothing at all
start(true, 33) fill(a, 0) local set1 = a.powerStorage.settings S.change(set1, S.GRID_MODE) assert(set1.gridMode == S.ALWAYS) S.change(set1, S.GRID_LIMIT) S.change(set1, S.GRID_LIMIT) assert(set1.gridLimit == 100)
go(35) near(P.getListTotals({a}), 48) near(meter(1).cost, 48 * 0.2) near(P.getListTotals({other}), 0) go(60) near(P.getListTotals({a}), 300)
S.change(set1, S.GRID_LIMIT) assert(set1.gridLimit == 10) S.change(set1, S.GRID_MODE) assert(set1.gridMode == S.OFF)
-- The EM-100 shows the power that charging takes: 4 kW a pack while there is room, nothing when full, off, or by day in night mode
do local function kw() return ADS_Electricity.getReadings()[1].kw end
    start(true, 12) fill(a, 0) local set = a.powerStorage.settings local packs = P.getListTotals({a}) and P.getTotals(a.powerStorage.slots, a.powerStorage.numSlots).packs
    set.gridMode = S.ALWAYS go(13) near(kw(), 4 * packs) local before = meter(1).kWh go(14) near(meter(1).kWh - before, kw()) assert((ADS_Electricity.getReadings()[2] or {kw = 0}).kw == 0)
    set.isOff = true P.invalidate() near(kw(), 0) set.isOff = false P.invalidate() near(kw(), 4 * packs) set.gridMode = S.NIGHT near(kw(), 0) go(22) near(kw(), 4 * packs)
    set.gridMode = S.ALWAYS go(60) near(kw(), 0) set.gridMode = S.OFF near(kw(), 0) end
-- The limit for sun, wind and productions does not hold the grid back, and the grid stops at its own
start(true, 21) fill(a, 0) a.powerStorage.settings.gridLimit, a.powerStorage.settings.sourceLimit = 50, 20 go(47) near(P.getListTotals({a}), 150) near(P.store(1, 10, {a}), 0)
a.powerStorage.settings.sourceLimit = 100 near(P.store(1, 1000, {a}), 150) go(71) near(P.getListTotals({a}), 300)
