PowerStorage.CONFIG.MATCH_GAME_PRICE = false     -- TariffTest.lua has the prices
-- Uses the real ADS_Electricity.lua. The same day is run without storage, with storage, and with ADS alone.
local HOUR = 3600000
local now
local function load()
    g_currentMission.environment = {currentPeriod = 1, currentYear = 1, currentMonotonicDay = 1, currentDay = 1, daysPerPeriod = 4, currentDayInPeriod = 1}
    ADS_Config = {ELECTRICITY = {ENABLED = true, DUAL_RATE = true, DAY_PRICE = 1, NIGHT_PRICE = 0.5, DAY_START_HOUR = 6, NIGHT_START_HOUR = 22, DISPLAY_UPDATE_MS = 0},
        COMPONENTS = {VEHICLE_LIFESPAN = 100}}
    ADS_RoomProbe = {gameTimeMs = function() return now end}
    ADS_PowerOutlet = {getSocketOwner = function(outlet) return outlet end, getLoadKW = function(outlet) return outlet.kw or 0 end}
    ADS_WallHeater = {flushElectricity = function() end, getLoadKW = function(c) return c.kw or 0 end, restoring = {}}
    ADS_Thermal = {flushParked = function(c) if c.onFlush then c.onFlush() end end, getEngineBlockHeaterSource = function(c) return c.source end}
    ADS_MainsCord = {flushCharge = function(c) if c.onFlush then c.onFlush() end end}
    ADS_Electricity = nil
    assert(loadfile(ADS_DIR .. "scripts/core/ADS_Electricity.lua"))()
    for _, name in ipairs({"ADS_Config", "ADS_RoomProbe", "ADS_PowerOutlet", "ADS_WallHeater", "ADS_Thermal", "ADS_MainsCord", "ADS_Electricity"}) do ADS[name] = _G[name] end
    now = 24 * HOUR + 7 * HOUR
    ADS_Electricity.startMission()
end
local function outlet(x, farmId) local o = newObject(x or 0, 0, farmId) o.adsPowerOutlet = {} return o end
local function reading(farmId) return ADS_Electricity.getReadings()[farmId or 1] or {kWh = 0, cost = 0, dayKWh = 0, nightKWh = 0, kw = 0, lifetimeKWh = 0} end
local function charge(unit) return PowerStorage.getTotals(unit.powerStorage.slots, unit.powerStorage.numSlots).charge end

--- A day with a compressor, a charger, a heater and a deadline. Returns what the meter says.
local function run()
    local compressor, charger, heater, pump = newObject(), newObject(), newObject(), newObject()
    heater.adsWallHeater = {}
    local o1, o2, o3 = outlet(), outlet(), outlet()
    assert(ADS_Electricity.connect(compressor, o1) and ADS_Electricity.connect(charger, o2) and ADS_Electricity.connect(heater, nil) and ADS_Electricity.connect(pump, o3))
    ADS_Electricity.setLoad(compressor, 3)
    ADS_Electricity.setLoad(heater, 1.5)
    ADS_Electricity.setLoad(pump, 2, g_time + 1000)
    now = now + HOUR g_time = g_time + 4000
    ADS_Electricity.checkDeadline(pump, now)
    for _ = 1, 10 do ADS_Electricity.addEnergy(charger, 0.7, now, now + HOUR / 2) now = now + HOUR / 2 end
    ADS_Electricity.setLoad(compressor, 0)
    now = now + 14 * HOUR
    ADS_Electricity.flushAll()
    ADS_Electricity.disconnect(heater)
    now = now + HOUR
    local r = reading()
    return r.kWh, r.cost, r
end

load() local plainKWh, plainCost = run()
near(plainKWh, 3 * 6 + 1.5 * 20 + 2 * 0.25 + 7)
load() assert(PowerGrid.installHooks() and PowerGrid.installHooks())
local kWh, cost = run()
near(kWh, plainKWh) near(cost, plainCost)

-- installHooks keeps the first wrapped table, so the tests below go on with it
local E = ADS_Electricity
for _, stored in ipairs({12, 40, 300}) do
    E.reset() E.startMission() g_time, now = 0, 24 * HOUR + 7 * HOUR
    PowerStorage.reset() newInverter()
    local unit = newUnit(6, 10) fill(unit, stored / 6, 0)
    local k, c = run()
    local drawn = stored - charge(unit)
    near(k + drawn, plainKWh, 1e-6)
    near(drawn, math.min(stored, plainKWh), 1e-6)
    assert(c <= plainCost and (stored < 300 or c == 0))
end

-- Out of range or another farm's: the grid pays
E.reset() E.startMission() g_time, now = 0, 24 * HOUR + 7 * HOUR
PowerStorage.reset() newInverter()
local far, other = newUnit(6, 101), newUnit(6, 5, 0, 2) fill(far, 50, 0) fill(other, 50, 0)
near((run()), plainKWh) near(charge(far), 300) near(charge(other), 300)

-- Storage runs empty: the rest is billed at the time it was used (21:00 to 23:00, empty at 22:00)
E.reset() E.startMission() now = 24 * HOUR + 21 * HOUR
PowerStorage.reset() newInverter()
local unit = newUnit(6) fill(unit, 0.5, 0)
local tool, socket = newObject(), outlet()
E.connect(tool, socket) E.setLoad(tool, 3) now = now + 2 * HOUR
local r = reading() near(r.nightKWh, 3) near(r.dayKWh, 0) near(r.cost, 1.5)

-- Owner change: used before counts for the old farm, after for the new one
fill(unit, 0, 0) now = now + HOUR
socket.farmId = 2 E.ownerChanged(socket)
near(reading(1).kWh, 6) now = now + HOUR near(reading(2).kWh, 3) near(reading(1).kWh, 6)
near(E.getReadings()[2].kw, 0) socket.kw = 3 near(E.getReadings()[2].kw, 3)

-- Month end closes with what was used until then, and nothing twice
local paid = 0
g_farmManager = {getFarmById = function() return {} end} MoneyType = {register = function() return 1 end} FinanceStats = nil
g_currentMission.addMoney = function(_, amount, farmId) paid = paid + amount end
E.loadMap()
now = 5 * 24 * HOUR + 7 * HOUR
g_currentMission.environment = {currentPeriod = 2, currentYear = 1, currentMonotonicDay = 5, currentDay = 5, daysPerPeriod = 4, currentDayInPeriod = 1}
E.onCalendarChanged()
local life = reading(2).lifetimeKWh
near(life, 3 + 3 * (5 * 24 + 7 - (2 * 24 + 1))) -- from 01:00 of day 2, after the 3 kWh above
E.onCalendarChanged() near(reading(2).lifetimeKWh, life) assert(paid < 0)

-- The meter shows no grid power while the storage covers it
fill(unit, 50, 0) unit.farmId = 2 newInverter(0, 0, 2) near(E.getReadings()[2].kw, 0)

-- Block heater whose lead is already off: neither billed nor drawn
local tractor, heaterOutlet = newObject(0, 0, 2), outlet(0, 2)
tractor.spec_AdvancedDamageSystem = {} heaterOutlet.adsPowerOutlet.vehicle = tractor tractor.source = heaterOutlet
E.connect(tractor, heaterOutlet)
PowerGrid.settleAll()
local c0 = charge(unit) E.addEnergy(tractor, 2, now, now + HOUR) near(charge(unit), c0 - 2)
tractor.source = nil E.addEnergy(tractor, 2, now, now + HOUR) near(charge(unit), c0 - 2)
assert(#errors == 0, errors[1])

-- A change that lies in the past counts from then, but never before what is already booked
do local farm, fan = 3, newObject(0, 0, 3) local function used() return PowerStorage.getAds("ADS_Electricity").getReadings()[farm].kWh end
    fan.adsWallHeater = {} assert(E.connect(fan, nil)) E.setLoad(fan, 2) now = now + HOUR E.setLoad(fan, 0, nil, now - HOUR / 2) near(used(), 1, 1e-6) now = now + HOUR near(used(), 1, 1e-6)
    E.setLoad(fan, 2, nil, now - HOUR / 4) near(used(), 1.5, 1e-6) now = now + HOUR PowerGrid.settleAll() near(used(), 3.5, 1e-6) E.setLoad(fan, 1, nil, now - HOUR / 2) near(used(), 3.5, 1e-6) now = now + HOUR near(used(), 4.5, 1e-6) E.disconnect(fan) end
assert(#errors == 0, errors[1])
