-- The water pump with the game's own LoadTrigger, the billing of ADS and real storage
PowerStorage.CONFIG.MATCH_GAME_PRICE = false
local P, C, W, HOUR, now, WATER = PowerStorage, StorageChargingStation, WaterPump, 3600000, 0, 9
Object = {new = function(_, _, mt) return setmetatable({isServer = true, isClient = true}, mt) end, raiseActive = function() end, delete = function() end}
function Class(class, parent) class.superClass = function() return parent end return {__index = setmetatable(class, {__index = parent})} end
g_effectManager = {setEffectTypeInfo = function() end, startEffects = function() end, stopEffects = function() end}
g_soundManager = {playSample = function() end, stopSample = function() end}
LoadTriggerSetIsLoadingEvent = {sendEvent = function() end} ToolType, FillType = {TRIGGER = 1}, {UNKNOWN = 0, ELECTRICCHARGE = 7, WATER = 9}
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
local rotations = {} function setRotation(node, x, y, z) assert(x == 0 and y == 0) rotations[node] = z end
g_fillTypeManager.getFillTypeIndexByName = function(_, name) return ({ELECTRICCHARGE = 7, WATER = WATER})[name] end
local VALUES = {["placeable.storageChargingStation#fillType"] = "WATER", ["placeable.storageChargingStation#kWhPerLiter"] = 0.01, ["placeable.storageChargingStation#storageText"] = "stored",
    ["placeable.storageChargingStation#gridText"] = "grid", ["placeable.waterPump#handwheel"] = "wheel", ["placeable.waterPump#needle"] = "needle"}
local function newPump(x, isClient) local s = newObject(x, 0, 1) s.isClient, s.active = isClient, 0
    local t = LoadTrigger.new(true, isClient) t.fillLitersPerMS, t.useTimeScale, t.fillTypes, t.autoStart, t.samples, t.effects = 0.8, false, {[WATER] = true}, true, {}, {}
    t.requiresActiveVehicle, t.activatable, t.startFillText, t.stopFillText, t.soundNode = true, {setText = function() end}, "", "", {}
    local buying = {loadTriggers = {t}, getSupportedFillTypes = function() return {[WATER] = true} end, addFillLevelToFillableObject = function() error("the game's own sale") end} t.source = buying
    s.getBuyingStation = function() return buying end s.raiseActive = function() s.active = s.active + 1 end
    s.xmlFile = {hasProperty = function(_, key) return VALUES[key] ~= nil end, getValue = function(_, key, default) if VALUES[key] ~= nil then return VALUES[key] end return default end}
    s[C.SPEC], s[W.SPEC] = {}, {} C.onLoad(s) W.onLoad(s) C.onFinalizePlacement(s) return s, t, buying end
local pump, trigger, buying = newPump(0, true) local unit, inverter = newUnit(6, 30), newInverter(60) fill(unit, 0)
local function newTanker(level, capacity) local v = newObject(0, 0, 1) v.level, v.capacity = level, capacity
    v.getAllowLoadTriggerActivation = function() return true end v.getFillUnitAllowsFillType = function(_, _, t) return t == WATER end v.getFillUnitSupportsToolType = function() return true end
    v.getFillUnitFreeCapacity = function(self) return self.capacity - self.level end v.getFillUnitRootNode = function() return nil end
    v.addFillUnitFillLevel = function(self, _, _, delta, fillType) assert(fillType == WATER) local d = math.min(delta, self.capacity - self.level) self.level = self.level + d return d end return v end
local tanker local function park(v) tanker = v trigger.fillableObjects = {[1] = {object = v, fillUnitIndex = 1}} end
local function press() if trigger:getIsFillableObjectAvailable() then trigger:toggleLoading() end return trigger.isLoading end
local function run(seconds) for _ = 1, seconds * 50 do g_time = g_time + 20 now = now + 20 * scale trigger:update(20) C.onUpdate(pump, 20) W.onUpdate(pump, 20) end end
local function stored() return (P.getListTotals({unit})) end
local function psi() return 50 - math.deg(rotations.needle) / 2.7 end
g_localPlayer = {rootNode = {x = 2, y = 0, z = 0}, getIsInVehicle = function() return false end}
local meter = newObject(20, 0) local function mount(isOn) ADS_ElectricityMeter.instances = isOn and {[meter] = true} or {} end
-- At rest: valve closed, pressure on the gauge, nothing to update
near(psi(), 41) near(rotations.wheel, 0) run(1) assert(pump.active == 0)
-- No power: the prompt is there, pressing it says why, helpers see an empty source, nothing moves
park(newTanker(0, 100000)) assert(trigger:getIsFillableObjectAvailable() and not press() and #warnings == 1 and buying:getFillLevel(WATER, 1) == 0) run(1) near(tanker.level, 0) near(rotations.wheel, 0)
-- Stored power: 800 l a second in real time, 10 kWh for 1,000 l, no bill
fill(unit, 40) assert(buying:getFillLevel(WATER, 1) == 1 and buying:getFillLevel(7, 1) == 0) near(buying:getAllFillLevels()[WATER], 24000)
assert(press()) run(2.5) near(tanker.level, 2000, 220) near((240 - stored()) * 100, tanker.level, 0.01) near(bill().kWh, 0) assert(texts.stored and not texts.grid)
-- What it takes at 60 times the speed: 48,000 l in an hour of the game
near(C.getStorageKW(1), 480) near(C.getGridKW(1), 0) scale = 0.5 near(C.getStorageKW(1), 28800) scale = 60
-- Meanwhile: valve open, pressure down, the needle trembles
near(rotations.wheel, 3 * math.pi, 0.001) local low, high = 99, 0 for _ = 1, 200 do run(0.02) low, high = math.min(low, psi()), math.max(high, psi()) end assert(low > 25.9 and high < 28.2 and high - low > 1, low .. " " .. high)
-- Stopped: the valve closes, the pressure comes back, then nothing is updated any more
trigger:toggleLoading() local level = tanker.level run(0.5) assert(rotations.wheel > 0 and rotations.wheel < 3 * math.pi and psi() < 35) run(30) near(rotations.wheel, 0) near(psi(), 41) local active = pump.active run(1) assert(pump.active == active) near(tanker.level, level) near((240 - stored()) * 100, tanker.level, 0.01)
-- Storage runs out: the grid goes on, billed by ADS, every litre once
fill(unit, 1) mount(true) level = tanker.level assert(press()) run(10) near(stored(), 0) near(bill().kWh, (tanker.level - level) / 100 - 6, 0.01) near(bill().cost, 0.2 * bill().kWh) near(bill().kw, 480) assert(texts.grid and trigger.isLoading and #warnings == 1)
-- Meter gone: stops with a message. No inverter: says so
mount(false) run(1) assert(not trigger.isLoading and #warnings == 2) fill(unit, 40) moveTo(inverter, 101) assert(not press() and warnings[3] == "psa_station_noInverter") moveTo(inverter, 60)
-- Full: stops by itself, only what went in was paid
park(newTanker(9900, 10000)) assert(press()) run(3) assert(not trigger.isLoading and #warnings == 3) near(tanker.level, 10000) near(stored(), 239)
-- A dedicated server pumps, but moves nothing
g_dedicatedServer = {} rotations = {} pump, trigger = newPump(1, false) park(newTanker(0, 1000)) assert(press()) run(6) near(tanker.level, 1000) near(stored(), 229) assert(next(rotations) == nil)
assert(#errors == 0, errors[1])
