-- The size of an inverter limits charging and selling only. Power is supplied from storage of any size through any of them.
PowerStorage.CONFIG.MATCH_GAME_PRICE, PowerStorage.CONFIG.GENERATORS_CHARGE = false, true
local P, L, G, W, HOUR = PowerStorage, PowerLedger, PowerGenerators, PowerWaste, 3600000
local env = {currentYear = 1, currentPeriod = 3, currentMonotonicDay = 10, currentDay = 10, currentHour = 8, daysPerPeriod = 1, currentDayInPeriod = 1, timeAdjustment = 1, dayTime = 8 * HOUR}
g_currentMission.environment = env
g_server.broadcastEvent = function() end PowerTariff.getPrices = function() return 1, 1 end
local paid = 0
g_currentMission.addMoney = function(_, amount) paid = paid + amount end
MoneyType = MoneyType or {} MoneyType.PROPERTY_INCOME = MoneyType.PROPERTY_INCOME or "property"
local function charge(...) return (P.getListTotals({...})) end
local function reset() P.reset() L.reset() L.update() paid = 0 end
--- Wind turbine there: what it can fill, and what it says about that.
local function windAt(x) local wind = newObject(x) wind.spec_windTurbine = {} return wind end
local function store(wind, kWh) local stored = P.storeLater(kWh, P.getUnitsAround(wind)) P.flush() return stored end
local function info(unit) local lines = {} PlaceableBatteryStorage.addNetworkLine(function(k, v) lines[k] = v end, unit) return lines end

-- A skid at a 12 kW inverter alone: supplies one to one, isn't charged by wind and sun and isn't sold
reset()
local small, skid = newInverter(0, 0, 1, 6, 50), newUnit(40, 10) fill(skid, 25)
local wind, place = windAt(5), P.getPlaceAt(1, -45, 0)
local got, lost = P.supply(place, 8) near(got, 8) near(lost, 0) near(charge(skid), 992)
near(store(wind, 50), 0) near(charge(skid), 992) assert(W.getState(wind) == "psa_power_tooLarge")
skid.powerStorage.settings.sellLevel = 50 fill(skid, 40) near(P.sellStored(), 0) assert(paid == 0 and not P.getIsAtSellingInverter(skid))
assert(info(skid).psa_info_inverter == "psa_info_smallInverter")
local units, tooLarge = P.getInverterUnits(small) assert(#units == 1 and tooLarge == 1 and PowerInverter.getLamp(small, {}) == "lampRun")
-- A small cabinet beside it is charged, and only that. Its line about the network counts both
local box = newUnit(6, -10, 0, 1, 1500, "BP15") fill(box, 0)
near(store(wind, 50), 50) near(charge(box), 50) near(charge(skid), 1600) assert(W.getState(wind) == "psa_power_storedLost")
assert(info(box).psa_info_inverter == nil and info(box).psa_info_network ~= nil and info(skid).psa_info_network == info(box).psa_info_network)

-- Linked to a 350 kW one it is charged and sold there as well
local large = newInverter(140, 0, 1, 40, 150)
fill(skid, 20) fill(box, 50) near(store(wind, 50), 50) near(charge(skid), 850) assert(info(skid).psa_info_inverter == nil)
fill(skid, 40) near(P.sellStored(), 600) near(charge(skid), 1000, 1)
-- That the link is gone counts at once
PowerInverter.remove(large) near(store(wind, 50), 0) assert(P.getPlaceAt(1, -45, 0).charging[1] == box and #P.getPlaceAt(1, -45, 0).charging == 1)

-- A 400 kWh cabinet: the same at 12 kW, and charged at 100 kW
reset() small = newInverter(0, 0, 1, 6, 50) local cabinet = newUnit(8, 10) fill(cabinet, 25) wind = windAt(5)
got, lost = P.supply(P.getPlaceAt(1, -45, 0), 8) near(got, 8) near(lost, 0) near(store(wind, 50), 0)
local middle = newInverter(20, 0, 1, 8, 100) near(store(wind, 50), 50) PowerInverter.remove(middle) near(store(wind, 50), 0)

-- A skid at one inverter, who needs it at a linked 12 kW one: nothing is lost, however small either of them is
for _, size in ipairs({6, 8, 40}) do
    reset() newInverter(0, 0, 1, 6, 50) newInverter(45, 0, 1, size, 50) skid = newUnit(40, 80) fill(skid, 25)
    place = P.getPlaceAt(1, -40, 0) assert(#place.near == 1 and #place.units == 1 and #place.charging == (size == 40 and 1 or 0))
    got, lost = P.supply(place, 8) near(got, 8) near(lost, 0) near(charge(skid), 992)
end
-- On site first: a skid there before the one in another network
P.reset() newInverter(0, 0, 1, 6, 50) newInverter(900, 0, 1, 6, 50) skid = newUnit(40, 900) fill(skid, 25) local beside = newUnit(40, 10) fill(beside, 1) got, lost = P.supply(P.getPlaceAt(1, -40, 0), 48) near(got, 48) near(lost, 2) near(charge(beside), 0) near(charge(skid), 990)

-- A month of wind and consumers at 12 and 100 kW: what came in and what went out is the difference, hour by hour
reset() newInverter(0, 0, 1, 6, 50) newInverter(110, 0, 1, 8, 100)
local list = {newUnit(40, 120), newUnit(8, -20), newUnit(6, 150)} for _, unit in ipairs(list) do fill(unit, 20) end
local winds, before, skidIn = {windAt(5), windAt(170)}, charge(unpack(list)), 0
local came, went, arrived, wasted, dropped = 0, 0, 0, 0, P.getLost()
for hour = 1, 24 * 28 do
    local atSkid = charge(list[1])
    for i, turbine in ipairs(winds) do came = came + store(turbine, (hour * 7 + i * 3) % 23) end
    skidIn = skidIn + charge(list[1]) - atSkid
    local demands, taken = {[P.getPlaceAt(1, -40, 0)] = hour % 11, [P.getPlaceAt(1, 180, 0)] = hour % 6}, P.getTaken()
    local delivered, away = P.supplyAll(demands)
    for at in pairs(demands) do arrived, wasted = arrived + delivered[at], wasted + away[at] end
    went = went + P.getTaken() - taken
    near(charge(unpack(list)), before + came - went - (P.getLost() - dropped), 1e-4)
end
near(went, arrived + wasted, 1e-4) assert(came > 1000 and arrived > 1000 and wasted > 0) near(skidIn, 0)
assert(#errors == 0, errors[1])

-- The shop page: a 12 kW and a 100 kW inverter that are not linked, the skid at the 100 kW one, no 350 kW one. The skid counts as
-- storage there and can be used, it only isn't charged. The other network gets what arrives of it
do
    reset() newInverter(0, 0, 1, 6, 50) local middle, skid = newInverter(900, 0, 1, 8, 100), newUnit(40, 910) fill(skid, 25) skid.powerStorage.settings.reserve = 40
    ProductionPoint = ProductionPoint or {PROD_STATUS = {RUNNING = 1}} g_currentMission.getFarmId = function() return 1 end
    g_currentMission.productionChainManager = {getProductionPointsForFarmId = function() return {} end}
    local page PowerShopFrame = {receive = function(data) page = data end} dofile(ROOT .. "scripts/PowerShop.lua") PowerShop.request(1, 0)
    assert(#page.inverters == 2 and page.networks == 2)
    for _, row in ipairs(page.inverters) do
        local isMiddle = row.x == 900
        assert(row.units == (isMiddle and 1 or 0) and row.tooLarge == (isMiddle and 1 or 0) and row.others == (isMiddle and 0 or 1))
        near(row.charge, isMiddle and 1000 or 0) near(row.capacity, isMiddle and 2000 or 0) near(row.usable, isMiddle and 200 or 0) near(row.arriving, isMiddle and 0 or 160)
    end
    local got, lost = P.supply(P.getPlaceAt(1, 900, 0), 8) near(got, 8) near(lost, 0) got, lost = P.supply(P.getPlaceAt(1, 0, 0), 8) near(got, 8) near(lost, 2) assert(PowerInverter.getLamp(middle, {}) == "lampRun")
end
