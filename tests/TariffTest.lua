-- Prices of the base game in the real ADS_Electricity.lua
local HOUR, C, T = 3600000, PowerStorage.CONFIG, PowerTariff
local now, multipliers = 0, {3, 1.8, 1}
g_currentMission.environment = {currentPeriod = 1, currentYear = 1, currentMonotonicDay = 1, currentDay = 1, daysPerPeriod = 2, currentDayInPeriod = 1}
g_currentMission.missionInfo = {economicDifficulty = 1}
local events = {} g_server = {broadcastEvent = function(_, e) table.insert(events, e) end}
EconomyManager = {getPriceMultiplier = function(index) assert(index == 7) return multipliers[g_currentMission.missionInfo.economicDifficulty] end}
ADS_Config = {ELECTRICITY = {ENABLED = true, DUAL_RATE = true, DAY_PRICE = 0.2, NIGHT_PRICE = 0.1, DAY_START_HOUR = 6, NIGHT_START_HOUR = 22, DISPLAY_UPDATE_MS = 0}, COMPONENTS = {VEHICLE_LIFESPAN = 100}}
ADS_RoomProbe = {gameTimeMs = function() return now end}
ADS_PowerOutlet = {getSocketOwner = function(o) return o end, getLoadKW = function() return 0 end}
ADS_WallHeater = {flushElectricity = function() end, getLoadKW = function() return 0 end, restoring = {}}
ADS_Thermal, ADS_MainsCord = {}, {flushCharge = function() end}
local paid = 0 g_currentMission.addMoney = function(_, amount) paid = paid - amount end
MoneyType = {register = function() return 1 end} g_farmManager = {getFarmById = function() return {} end}
assert(loadfile(ADS_DIR .. "scripts/core/ADS_Electricity.lua"))()
for _, name in ipairs({"ADS_Config", "ADS_RoomProbe", "ADS_PowerOutlet", "ADS_WallHeater", "ADS_Thermal", "ADS_MainsCord", "ADS_Electricity"}) do ADS[name] = _G[name] end
local E, tariff = ADS_Electricity, ADS_Config.ELECTRICITY
assert(PowerGrid.installHooks())
local tool
local function start(hour) E.reset() T.reset() now = 24 * HOUR + hour * HOUR E.loadMap() E.startMission()
    tool = newObject() local outlet = newObject() outlet.adsPowerOutlet = {} assert(E.connect(tool, outlet)) T.update() E.setLoad(tool, 2) end
local function cost() local r = E.getReadings()[1] return r and r.cost or 0, r end
local function untouched(dual) assert(tariff.DAY_PRICE == 0.2 and tariff.NIGHT_PRICE == 0.1 and tariff.DUAL_RATE == (dual ~= false)) end
-- Three difficulties, day and night, over the change of rate
for level, price in ipairs({1.05, 0.63, 0.35}) do
    g_currentMission.missionInfo.economicDifficulty = level start(20) now = now + 5 * HOUR
    local c, r = cost() near(c, 2 * 2 * price + 2 * 3 * price / 2) near(r.dayKWh, 4) near(r.nightKWh, 6) untouched()
end
-- Difficulty changed while a tool runs: what was used before keeps its price
g_currentMission.missionInfo.economicDifficulty = 1 start(8) now = now + HOUR
g_currentMission.missionInfo.economicDifficulty = 3 T.update() now = now + HOUR near((cost()), 2 * 1.05 + 2 * 0.35) untouched()
-- The price of a map can change by the hour, and be above ADS's limit
local get = g_fillTypeManager.getFillTypeByIndex g_fillTypeManager.getFillTypeByIndex = function() return {pricePerLiter = 5} end
T:onHourChanged() now = now + HOUR near((cost()), 2 * 1.05 + 2 * 0.35 + 10) g_fillTypeManager.getFillTypeByIndex = get
-- Month end pays what was booked
start(8) now = now + HOUR local env = g_currentMission.environment
env.currentPeriod, env.currentMonotonicDay, env.currentDay, now = 2, 3, 3, 3 * 24 * HOUR
E.setLoad(tool, 0) paid = 0 E.onCalendarChanged() near(paid, 0.35 * 2 * (14 + 16) + 0.175 * 2 * (8 + 2)) env.currentPeriod, env.currentMonotonicDay, env.currentDay = 1, 1, 1
-- One rate in ADS becomes two, also on the meter
tariff.DUAL_RATE = false start(23) assert(E.getActiveTariff() == 2) now = now + HOUR near((cost()), 0.35) untouched(false)
T.reset() C.MATCH_GAME_PRICE = false assert(E.getActiveTariff() == 1)
-- A client shows the rate the server uses
local s = Stream.new() PowerTariffEvent.new(true):writeStream(s) PowerTariffEvent.emptyNew():readStream(s, {getIsServer = function() return true end}) assert(E.getActiveTariff() == 2)
C.MATCH_GAME_PRICE = true tariff.DUAL_RATE = true assert(#events > 0)
-- Billing off stays off; own prices when switched off
tariff.ENABLED = false start(8) now = now + HOUR local c, r = cost() assert(c == 0 and E.getActiveTariff() == 0) near(r.kWh, 2) tariff.ENABLED = true
C.MATCH_GAME_PRICE = false start(8) now = now + HOUR near((cost()), 0.4) C.MATCH_GAME_PRICE = true
-- Night share
C.NIGHT_PRICE_SHARE = 0.2 start(23) now = now + HOUR near((cost()), 2 * 0.35 * 0.2) C.NIGHT_PRICE_SHARE = 0.5
-- Where the price comes from: station, then the game's own price, then the multiplier, then ours
g_currentMission.missionInfo.economicDifficulty = 1
g_currentMission.economyManager = {getPricePerLiter = function(self, index) assert(self == g_currentMission.economyManager and index == 7) return 0.9 end} near((T.readGamePrice()), 0.9)
BuyingStation = {} local function station(price, class, supported) return {isa = function(_, k) return k == class end, getIsFillTypeSupported = function() return supported end, getEffectiveFillTypePrice = function() return price end} end
g_currentMission.storageSystem = {getLoadingStations = function() return {station(0.1, {}, true), station(0.2, BuyingStation, false), station(0.8, BuyingStation, true), station(0.7, BuyingStation, true)} end}
near((T.readGamePrice()), 0.7) g_currentMission.storageSystem, g_currentMission.economyManager = nil, nil
EconomyManager.getPriceMultiplier = function() error("gone") end near((T.readGamePrice()), 1.05)
-- An error in ADS leaves its prices as they were
start(8) local failing = T.wrapAddEnergy(function() assert(tariff.DAY_PRICE > 1) error("x") end) assert(not pcall(failing, tool, 1)) untouched()
-- What storage covers costs nothing
newInverter() local unit = newUnit(6, 10) fill(unit, 50, 0) start(8) now = now + HOUR near((cost()), 0)
