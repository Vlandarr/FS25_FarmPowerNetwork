-- The charging station with the game's own LoadTrigger, the billing of ADS and real storage
PowerStorage.CONFIG.MATCH_GAME_PRICE = false
local P, S, C, HOUR, now, KWH_PER_S = PowerStorage, StorageSettings, StorageChargingStation, 3600000, 0, 0.015
Object = {new = function(_, _, mt) return setmetatable({isServer = true, isClient = true}, mt) end, raiseActive = function() end, delete = function() end}
function Class(class, parent) class.superClass = function() return parent end return {__index = setmetatable(class, {__index = parent})} end
g_effectManager = {setEffectTypeInfo = function() end, startEffects = function() end, stopEffects = function() end}
g_soundManager = {playSample = function() end, stopSample = function() end}
LoadTriggerSetIsLoadingEvent = {sendEvent = function() end} ToolType, FillType = {TRIGGER = 1}, {UNKNOWN = 0, ELECTRICCHARGE = 7}
FillTrigger = {setFillSoundIsPlaying = function() end} function setWorldTranslation() end
assert(loadstring(gameSource("LoadTrigger.lua")))()
ADS_Config = {ELECTRICITY = {ENABLED = true, DUAL_RATE = true, DAY_PRICE = 0.2, NIGHT_PRICE = 0.1, DAY_START_HOUR = 7, NIGHT_START_HOUR = 21, DISPLAY_UPDATE_MS = 0}, COMPONENTS = {VEHICLE_LIFESPAN = 100}}
ADS_RoomProbe = {gameTimeMs = function() return now end} ADS_PowerOutlet = {getSocketOwner = function(o) return o end, getLoadKW = function() return 0 end}
ADS_WallHeater = {flushElectricity = function() end, getLoadKW = function() return 0 end, restoring = {}} ADS_MainsCord = {flushCharge = function() end}
ADS_ElectricityMeter = {instances = {}}
MoneyType = {register = function() return 1 end} g_farmManager = {getFarms = function() return {{farmId = 1}, {farmId = 2}} end, getFarmById = function() return {} end}
g_currentMission.addMoney = function() error("no money may move while charging") end
g_currentMission.environment = {currentYear = 1, daysPerPeriod = 4, currentMonotonicDay = 1, currentDay = 1, currentPeriod = 1, currentDayInPeriod = 1}
g_currentMission.getFarmId = function() return 1 end
local scale = 60 g_currentMission.getEffectiveTimeScale = function() return scale end
local warnings, texts = {}, {} g_currentMission.showBlinkingWarning = function(_, text) table.insert(warnings, text) end g_currentMission.addExtraPrintText = function(_, text) texts[text] = true end
now = HOUR * 36 g_currentMission.environment.currentMonotonicDay = 1
assert(loadfile(ADS_DIR .. "scripts/core/ADS_Electricity.lua"))()
for _, name in ipairs({"ADS_Config", "ADS_RoomProbe", "ADS_PowerOutlet", "ADS_WallHeater", "ADS_MainsCord", "ADS_Electricity", "ADS_ElectricityMeter"}) do ADS[name] = _G[name] end
ADS_Electricity.loadMap() ADS_Electricity.startMission() assert(PowerGrid.installHooks()) PowerGrid.settleAll()
local function bill(farm) return ADS_Electricity.getReadings()[farm or 1] or {kWh = 0, cost = 0, dayKWh = 0, nightKWh = 0, kw = 0} end
local function newTrigger() local t = LoadTrigger.new(true, true)
    t.fillLitersPerMS, t.useTimeScale, t.fillTypes, t.autoStart, t.samples, t.effects = KWH_PER_S / 1000, true, {[7] = true}, true, {}, {}
    t.requiresActiveVehicle, t.activatable, t.startFillText, t.stopFillText, t.soundNode = true, {setText = function() end}, "", "", {} return t end
local function newStation(x, farmId, values) local s = newObject(x, 0, farmId) s.isClient = true
    local trigger = newTrigger() local buying = {loadTriggers = {trigger}, getSupportedFillTypes = function() return {[7] = true} end, addFillLevelToFillableObject = function() error("the game's own sale") end}
    trigger.source = buying s.getBuyingStation = function() return buying end s.spec_chargingStation = {interactionRadius = 5} s[C.SPEC] = {} s.xmlFile = {hasProperty = function(_, key) return values ~= nil and values[key] ~= nil end, getValue = function(_, key, default)
        assert(not key:find("Text") or values ~= nil and values[key] ~= nil, "the game logs an error for a text that is missing") return values ~= nil and values[key] or default end}
    C.onLoad(s) C.onFinalizePlacement(s) return s, trigger end
local function newCar(level, capacity, farmId) local car = newObject(0, 0, farmId) car.level, car.capacity = level, capacity
    car.getAllowLoadTriggerActivation = function() return true end car.getFillUnitAllowsFillType = function(_, _, t) return t == 7 end car.getFillUnitSupportsToolType = function() return true end
    car.getFillUnitFreeCapacity = function(self) return self.capacity - self.level end car.getFillUnitRootNode = function() return nil end
    car.addFillUnitFillLevel = function(self, _, _, delta) local d = math.min(delta, self.capacity - self.level) self.level = self.level + d return d end return car end
local station, trigger = newStation(0) local unit, inverter = newUnit(6, 30), newInverter(60) fill(unit, 0)
local car local function park(c) car = c trigger.fillableObjects = {[1] = {object = c, fillUnitIndex = 1}} end
local function press() if trigger:getIsFillableObjectAvailable() then trigger:toggleLoading() end return trigger.isLoading end
local function run(seconds) for _ = 1, seconds * 50 do g_time = g_time + 20 now = now + 20 * scale trigger:update(20) C.onUpdate(station, 20) end end
local function stored() return (P.getListTotals({unit})) end
g_localPlayer = {rootNode = {x = 2, y = 0, z = 0}, getIsInVehicle = function() return false end}
local meter = newObject(20, 0) local function mount(isOn) ADS_ElectricityMeter.instances = isOn and {[meter] = true} or {} end
-- Neither: the prompt is there, pressing it says why, nothing flows
park(newCar(10, 500)) assert(trigger:getIsFillableObjectAvailable() and not press() and #warnings == 1) run(1) near(car.level, 10)
-- Storage only: free, bought power first, every kWh once
fill(unit, 40) unit.powerStorage.slots[1].bought = 10 assert(press()) run(10) near(car.level - 10, 9, 0.5) near(car.level - 10, 240 - stored()) near(bill().kWh, 0) assert(texts.psa_station_storage and not texts.psa_station_grid and unit.powerStorage.slots[1].bought < 10)
-- Stopping by hand: no message, nothing lost
trigger:toggleLoading() assert(not trigger.isLoading and #warnings == 1) near(car.level - 10, 240 - stored())
-- Empty without a meter: stops and says so
fill(unit, 0.5) assert(press()) local before = car.level run(10) assert(not trigger.isLoading and #warnings == 2) near(car.level - before, 3) near(stored(), 0)
-- Grid only, by day, shown on the EM-100
mount(true) before = car.level assert(press()) run(10) near(car.level - before, 9, 0.5) near(bill().kWh, car.level - before) near(bill().cost, 0.2 * bill().kWh) near(bill().kw, 54) near(bill().nightKWh, 0) assert(texts.psa_station_grid)
-- Changes while charging: grid, storage, grid
local kWh, level = bill().kWh, car.level fill(unit, 1) run(5) assert(trigger.isLoading) near(bill().kWh, kWh) near(car.level - level, 6 - stored())
run(10) near(stored(), 0) near(bill().kWh - kWh, car.level - level - 6) assert(trigger.isLoading and bill().kWh > kWh)
P.store(1, 100, {unit}) kWh, level = bill().kWh, car.level run(2) near(bill().kWh, kWh) near(car.level - level, 100 - stored())
-- Switched off, reserve reached, taken out of range: grid; without a meter it stops
unit.powerStorage.settings.isOff = true P.invalidate() local kept = stored() run(2) near(stored(), kept) assert(bill().kWh > kWh) unit.powerStorage.settings.isOff = false P.invalidate()
unit.powerStorage.settings.reserve = 50 fill(unit, 25.1) run(5) near(stored(), 150, 0.01) assert(trigger.isLoading)
mount(false) run(1) assert(not trigger.isLoading and #warnings == 3) near(stored(), 150, 0.01) unit.powerStorage.settings.reserve = 0
moveTo(unit, 161) assert(not press() and warnings[#warnings] == "psa_station_noPower") moveTo(unit, 159) assert(press()) trigger:toggleLoading() moveTo(inverter, 101) assert(not press() and warnings[#warnings] == "psa_station_noInverter") moveTo(inverter, 60) moveTo(unit, 30)
-- EM-100 out of range or of another farm, storage of another farm
fill(unit, 0) mount(true) meter.rootNode.x = 101 assert(not press()) meter.rootNode.x = 100 assert(C.getHasGrid(station)) meter.farmId = 2 assert(not C.getHasGrid(station)) meter.farmId = 1
mount(false) local other = newUnit(1, 5, 0, 2) fill(other, 50) assert(not press()) near(P.getListTotals({other}), 50)
-- An EM-150 connects to the grid like an EM-100, also when the farm has none of those: up to 100 m, of the same farm, until it is gone
fill(unit, 0) do
    local em, M = newObject(100), PowerMonitor em[M.SPEC] = {} assert(not C.getHasGrid(station) and not press()) M.onFinalizePlacement(em) assert(C.getHasGrid(station))
    local before, kWh = car.level, bill().kWh assert(press()) run(5) assert(trigger.isLoading and car.level > before) near(bill().kWh - kWh, car.level - before)
    M.remove(em) run(1) assert(not trigger.isLoading and not press() and warnings[#warnings] == "psa_station_noPower") M.onFinalizePlacement(em)
    em.rootNode.x = 101 assert(not C.getHasGrid(station) and not press()) em.rootNode.x = 100 em.farmId = 2 assert(not C.getHasGrid(station)) em.farmId = 1 assert(C.getHasGrid(station))
    em.isDeleted = true assert(not C.getHasGrid(station)) em.isDeleted = nil local meters = ADS.ADS_ElectricityMeter ADS.ADS_ElectricityMeter = nil assert(C.getHasGrid(station)) ADS.ADS_ElectricityMeter = meters
    local preview = newObject(5) preview[M.SPEC], preview.propertyState = {}, PlaceablePropertyState.CONSTRUCTION_PREVIEW M.remove(em) M.onFinalizePlacement(preview) assert(not C.getHasGrid(station))
end
-- A vehicle of another farm gets nothing
fill(unit, 40) car.farmId = 2 assert(not trigger:getIsFillableObjectAvailable()) car.farmId = 1
-- Full vehicle: stops by itself, no message, only what went in was taken
local n = #warnings park(newCar(9, 10)) assert(press()) run(5) assert(not trigger.isLoading and #warnings == n) near(car.level, 10) near(stored(), 239)
-- Saved while charging: packs and vehicle fit together
park(newCar(0, 500)) assert(press()) run(3.1) local xml = Xml.new() PlaceableBatteryStorage.saveToXMLFile(unit, xml, "u") local copy = newUnit(6, 900) PlaceableBatteryStorage.loadFromXMLFile(copy, xml, "u")
near(P.getListTotals({copy}) + car.level, 239) trigger:toggleLoading()
-- Night rate, and asleep across 21:00 in one step: both rates, by time
fill(unit, 0) mount(true) now = HOUR * 46 local b = bill() local cost, kwh = b.cost, b.kWh assert(press()) run(2) near(bill().cost - cost, 0.1 * (bill().kWh - kwh)) trigger:toggleLoading()
now, scale = HOUR * 44.9, 6000 park(newCar(0, 500)) b = bill() assert(press()) run(0.3) trigger:toggleLoading() local a = bill() assert(a.dayKWh > b.dayKWh and a.nightKWh > b.nightKWh) near(a.kWh - b.kWh, car.level) near(a.cost - b.cost, 0.2 * (a.dayKWh - b.dayKWh) + 0.1 * (a.nightKWh - b.nightKWh))
-- Everything the vehicle takes counts, also with a slow game clock and many frames
scale = 1 fill(unit, 40) park(newCar(0, 500)) assert(press()) for _ = 1, 2000 do g_time = g_time + 2 now = now + 2 trigger:update(2) end assert(trigger.isLoading) near(car.level, 0.06, 0.004) near(car.level, 240 - stored())
-- The two faster ones as they are in the store: 5 and 20 times the speed of the first, 5 and 10 % more out of storage or the grid than goes in
trigger:toggleLoading() local function read(name) local text = assert(io.open(ROOT .. "storage/" .. name .. ".xml")):read("*a") return tonumber(text:match('fillLitersPerSecond="([%d.]+)"')), tonumber(text:match('kWhPerLiter="([%d.]+)"')) or 1, text end
local slow, plain = read("chargingStation") assert(slow == KWH_PER_S and plain == 1) scale = 60 local first, firstTrigger = station, trigger
for name, wanted in pairs({chargerFast = {5, 0.05}, chargerUltra = {20, 0.1}}) do
    local speed, perLiter, text = read(name) near(speed, wanted[1] * slow, 1e-9) near(1 - 1 / perLiter, wanted[2], 1e-4) assert(text:find('useTimeScale="true"', 1, true) and text:find('type="storageChargingStation"', 1, true))
    local fast, quick = newStation(0, 1, {["placeable.storageChargingStation#kWhPerLiter"] = perLiter}) quick.fillLitersPerMS = speed / 1000 trigger, station = quick, fast
    -- From storage: it loses more than the vehicle gets
    mount(false) fill(unit, 40) local from = stored() park(newCar(0, 5000)) assert(press()) run(5) near(car.level, wanted[1] * 0.9 * 5, 0.05 * wanted[1]) near((from - stored()) * (1 - wanted[2]), car.level, 0.01) near(C.getStorageKW(1), speed * 3600 * perLiter, 0.1)
    -- The last of it goes in, then it stops
    run(20 * 20 / wanted[1]) if wanted[1] == 20 then near(stored(), 0) near(car.level, from * (1 - wanted[2]), 0.01) assert(not trigger.isLoading) else trigger:toggleLoading() end
    -- From the grid: the loss is on the bill as well
    fill(unit, 0) mount(true) b = bill() park(newCar(0, 5000)) assert(press()) run(5) trigger:toggleLoading() near((bill().kWh - b.kWh) * (1 - wanted[2]), car.level, 0.01) near(bill().cost - b.cost, 0.2 * (bill().dayKWh - b.dayKWh) + 0.1 * (bill().nightKWh - b.nightKWh))
    C.onDelete(fast)
end
fill(unit, 40) station, trigger = first, firstTrigger park(newCar(0, 500)) assert(press())
-- Without ADS's meters: storage only. Removed stations are gone.
trigger:toggleLoading() ADS.ADS_ElectricityMeter = nil assert(not C.getHasGrid(station) and C.getHasPower(station)) C.onDelete(station) assert(next(C.getStations()) == nil) near(C.getGridKW(1), 0)
assert(#errors == 0, errors[1])
