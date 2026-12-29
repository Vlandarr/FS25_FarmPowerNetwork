-- Rules of the upkeep: wear, coolant, filter, balancing, whole lives, saving, sending, workshop
local P, C, H, Config = PowerStorage, StorageCare, BatteryPackHolder, PowerStorage.CONFIG
Config.UPKEEP = true
local air, days = 12, 1
g_currentMission.environment = {daysPerPeriod = 1, weather = {getCurrentTemperature = function() return air end}}
g_currentMission.vehicleSystem = {vehicles = {}}
local function set(care, values) for k, v in pairs(values) do care[k] = v end return care end
local function wear(values) return C.getWearFactor(set(C.new(), values)) end
-- 1. Each cause alone and together, gradual, after the warning
near(wear({}), 1) near(wear({clogging = 1}), 2) near(wear({hasFilter = false}), 2) near(wear({clogging = 0.8}), 1.5) near(wear({clogging = 0.6}), 1)
near(wear({level = 0.4}), 2.5) near(wear({level = 0.2}), 3.25) near(wear({level = 0}), 4) near(wear({level = 0.6}), 1.75) near(wear({level = 0.8}), 1)
near(wear({age = 1.25}), 2.5) near(wear({age = 1}), 1) near(wear({age = 2, level = 0.2}), 3.25) near(wear({age = 2, level = 0.4, clogging = 1}), 3) near(wear({age = 2, level = 0.2, clogging = 1}), 3.5)
near(wear({months = 12}), 1) near(wear({months = 15}), 1.5) near(wear({cycles = 45}), 2) near(wear({months = 99, clogging = 1}), 3) near(wear({months = 99, clogging = 1, age = 2}), 3)
for _, case in ipairs({{"clogging", 0.55, 1}, {"level", 0.83, 2}, {"age", 0.95, 2}, {"months", 11, 3}, {"cycles", 28, 3}}) do
    local care = set(C.new(), {[case[1]] = case[2]}) local status = {C.getStatus(care)}
    assert(status[case[3]] == C.DUE and #status[4] == 1 and C.getWearFactor(care) == 1 and C.getImbalance(care) == 0, case[1])
end
near(C.getImbalance(set(C.new(), {months = 18})), 0.05) near(C.getImbalance(set(C.new(), {months = 99})), 0.1) near(C.getImbalance(set(C.new(), {cycles = 60})), 0.1)
Config.UPKEEP = false near(wear({clogging = 1, level = 0}), 1) assert( C.getScreenText({}) == nil and C.getImbalance({}) == 0) near(P.getRatedCycles(), 60) Config.UPKEEP = true near(P.getRatedCycles(), 120)
-- 2. Heat: three times at most, nothing extra in the cold
near(C.getLossFactor(-30), 1) near(C.getLossFactor(30), 1) near(C.getLossFactor(99), 3)
local function pass(care, months, perMonth, dayCount, temperature, cycles)
    for _ = 1, months * dayCount * 24 do
        care.moved = cycles * 2 * 300 / (12 * dayCount * 24) C.pass(care, 1 / (24 * dayCount), 300, temperature)
    end
    return care
end
local results = {}
for _, dayCount in ipairs({1, 2, 5}) do
    local normal, hot = pass(C.new(), 12, nil, dayCount, 12, 30), pass(C.new(), 12, nil, dayCount, 33, 30)
    near(normal.level, 0.95, 0.002) assert(hot.level < 0.93 and hot.level >= 0.85, hot.level) assert(normal.age > 0.5 and normal.age < 0.55, normal.age) near(normal.clogging, 0.75, 0.001) near(normal.fixed, 0.375, 0.001) near(normal.months, 12, 1e-6) near(normal.cycles, 30, 1e-6)
    results[dayCount] = {normal.level, hot.level}
end
near(results[1][1], results[5][1], 0.002) near(results[1][2], results[5][2], 0.05)     -- more load in each hour is warmer
-- Neglected for three years, also in a heat that never ends: never empty, never sudden, warned before wear rises
for _, temperature in ipairs({12, 45}) do
    local care, warned, lastWear, last = C.new(), nil, 1, 1
    for month = 1, 36 do
        pass(care, 1, nil, 1, temperature, 30)
        local factor = C.getWearFactor(care) local _, _, _, causes = C.getStatus(care)
        if #causes > 0 then warned = warned or month end
        if factor > 1 then assert(warned ~= nil and warned < month, month) end
        assert(factor - lastWear < 0.4 and last - care.level < 0.02, factor - lastWear) lastWear, last = factor, care.level
    end
    print("  three years neglected at", temperature, string.format("coolant %.2f wear %.2f first warning month %d", care.level, lastWear, warned))
    assert(care.level >= 0.2)
end
-- Resting: dust stays out, coolant still ages
local resting = C.new() resting.isResting = true C.pass(resting, 1, 300, 12) assert(resting.clogging == 0 and resting.age > 0 and resting.level < 1)
-- 3. Whole lives in the three settings of ADS: cycles until 80 %, calendar once
g_i18n.formatMoney = function(_, v) return "$" .. v end
MoneyType.PROPERTY_MAINTENANCE = "maintenance"
newInverter()
local unit = newUnit(6) local care = unit.powerStorage.care
local function live(neglect, perHour)
    fill(unit, 50, 0) C.copy(C.new(), care) C.apply(unit)
    local hours, moved = 0, 0
    repeat
        moved = moved + P.draw(1, 0, 0, perHour) P.store(1, perHour) P:onHourChanged() hours = hours + 1
        if hours % 24 == 0 then P:onDayChanged() end
        if not neglect then
            if care.clogging > 0.5 then C.setFilter(unit, {quality = "ORIGINAL", clogging = 0, permanentClogging = 0}) end
            if care.age > 0.95 then C.drainCoolant(unit) end
            if care.level < 0.9 then C.addCoolant(unit, 99, 1) end
            if care.months > 11 or care.cycles > 28 then C.balance(unit) end
        end
    until P.getHealth(unit.powerStorage.slots[1]) <= 0.8 or hours > 20000
    return moved / 300, unit.powerStorage.slots[1], hours
end
for lifespan, rated in pairs({[200] = 120, [100] = 60, [50] = 30}) do
    ADS.ADS_Config.COMPONENTS.VEHICLE_LIFESPAN = lifespan
    local cared, pack, hours = live(false, 30) local bad, badPack, badHours = live(true, 30)
    print(string.format("  lifespan %d: cared %.0f cycles in %.0f months, neglected %.0f in %.0f", lifespan, cared, hours / 24, bad, badHours / 24))
    near(pack.calendar, 0.02 / 12 * 1.5 * hours / 24, 0.02 / 12 * 3)      -- time counts once, whatever the upkeep
    local plain = 0.02 / 12 * 1.5 * badHours / 24 assert(badPack.calendar >= plain - 0.005 and badPack.calendar <= plain * 3)
    assert(bad < cared * (lifespan == 50 and 0.8 or 0.65) and bad > cared * 0.4, bad / cared)      -- on Fast the packs are used up before much comes due
end
ADS.ADS_Config.COMPONENTS.VEHICLE_LIFESPAN = 100
-- Each cause held for the whole life: 2, 2.5 and at most 3 times as fast
local function heldWear(values)
    fill(unit, 50, 0) C.copy(C.new(), care) set(care, values) local moved = 0
    while unit.powerStorage.slots[1].throughput < 6000 do P.flush() moved = moved + P.draw(1, 0, 0, 30) P.store(1, 30) P.flush() end
    return moved
end
local good = heldWear({}) near(good / heldWear({clogging = 1}), 2, 0.03) near(good / heldWear({level = 0.5}), 2.125, 0.03) near(good / heldWear({age = 1.8}), 2.5, 0.04) near(good / heldWear({months = 20}), 2, 0.03) near(good / heldWear({age = 1.8, clogging = 1}), 3, 0.05)
-- Heat counts once for each: a unit that is off ages as usual, a hot one up to three times as fast, from use the same
C.copy(C.new(), care) set(care, {clogging = 1, age = 2}) local settings = unit.powerStorage.settings
local function aDay() fill(unit, 20, 0) P:onDayChanged() return unit.powerStorage.slots[1].calendar end
settings.isOff = true near(aDay(), 0.02 / 12, 1e-6) settings.isOff = false near(aDay(), 3 * 0.02 / 12, 1e-6) C.copy(C.new(), care) near(aDay(), 0.02 / 12, 1e-6)
-- 4. Fixing it stops the extra wear at once, what is worn stays
care.age, care.clogging, care.level = 1.8, 1, 1 local worn = unit.powerStorage.slots[1].throughput
near(C.drainCoolant(unit), 30) assert(P.getIsOn(unit))
-- Empty it works as before: supplies, charges at full speed, wears 4 times as fast, never less with more coolant missing
fill(unit, 20, 100) near(P.draw(1, 0, 0, 10), 10) near(P.store(1, 100), 100) P.flush() near(P.getTotals(unit.powerStorage.slots, 6).charge, 210)
set(care, {clogging = 0, age = 0, level = 0}) near(C.getWearFactor(care), 4) care.level = 0.4 near(C.getWearFactor(care), 2.5) care.level = 0.2 near(C.getWearFactor(care), 3.25)
local lastWear = 1 for level = 100, 0, -1 do for _, dirt in ipairs({0, 1}) do local f = C.getWearFactor(set(C.new(), {level = level / 100, clogging = dirt})) assert(f <= 4) if dirt == 1 then assert(f >= lastWear) lastWear = f end end end near(lastWear, 4)
care.level, care.clogging, care.age = 0, 1, 1.8
near(C.addCoolant(unit, 40, 0.9), 30) C.setFilter(unit, {quality = "PREMIUM", clogging = 0.2, permanentClogging = 0.1}) near(C.getWearFactor(care), 1) near(care.age, 0) near(care.grade, 0.9)
near(P.draw(1, 0, 0, 10), 10) near(unit.powerStorage.slots[1].throughput >= 100 and 1 or 0, 1)
near(C.addCoolant(unit, 1, 1), 0) C.drainCoolant(unit, 15) near(care.level, 0.5) care.age = 1 near(C.addCoolant(unit, 5, 1), 5) near(care.age, 0.75)
-- 5. Out of balance: capacity falls slowly, no charge is lost, and it all comes back
fill(unit, 50, 0) C.copy(C.new(), care) care.months = 24 C.apply(unit) near(P.getCapacity(unit.powerStorage.slots[1]), 45) near(P.getTotals(unit.powerStorage.slots, 6).charge, 300)
local lost = P.getLost() near(P.store(1, 10), 0) near(P.draw(1, 0, 0, 60), 60) near(P.store(1, 100), 30, 0.2) P.flush() near(P.getTotals(unit.powerStorage.slots, 6).charge, 270, 0.2) near(P.getLost(), lost)
C.balance(unit) near(P.getCapacity(unit.powerStorage.slots[1]), 50, 0.1) near(P.store(1, 100), 30, 0.2) P.flush()
near(P.copyPack(set(P.newPack(10), {imbalance = 0.1})).imbalance or 0, 0)
-- 7. Paid service: off, and as it was when it is on
assert(not C.PAID_SERVICE) care.clogging = 1 assert(not C.serviceServer(unit) and care.clogging == 1) C.PAID_SERVICE = true
local paid, balance = 0, 1000
g_currentMission.getMoney = function() return balance end g_currentMission.addMoney = function(_, v, farm, kind) paid = paid - v balance = balance + v assert(farm == 1 and kind == "maintenance") end
ADS.ADS_Maintenance = {getGradedConsumablePrice = function(kind, size, tier) assert(kind == "airFilter" and tier == "ORIGINAL") return size == "S" and 50 or 90 end, getFluidPricePerLiter = function() return 6.5 end}
fill(unit, 30, 0) C.copy(C.new(), care) assert(not C.getService(unit).isNeeded and not C.serviceServer(unit) and paid == 0)
set(care, {clogging = 0.7, age = 1.1, level = 0.7, months = 13}) assert(C.getService(unit).price == 50 + 195 + 150) balance = 390 assert(not C.serviceServer(unit) and care.age == 1.1) balance = 1000
assert(C.serviceServer(unit) and paid == 395 and care.age == 0 and care.level == 1 and care.clogging == 0 and care.months == 0 and C.getWearFactor(care) == 1)
care.level = 0.9 near(C.getService(unit).price, 20, 1.01) assert(not C.getService(unit).isChange)
local skid = newUnit(40, 30) set(skid.powerStorage.care, {clogging = 1, age = 1, months = 12}) assert(C.getService(skid).price == 90 + 975 + 1000)
C.PAID_SERVICE = false
-- 8. Saved, sent, shop and back. A save from before has a new one
set(care, {clogging = 0.4, fixed = 0.2, quality = 3, hasFilter = false, level = 0.66, age = 0.5, grade = 0.95, months = 7, cycles = 12})
local function same(a, eps, all) for k, v in pairs({clogging = 0.4, fixed = 0.2, level = 0.66, age = 0.5, months = 7, cycles = 12}) do near(a[k], v, eps[k] or 0.005) end assert(a.quality == 3 and a.hasFilter == false) if all then near(a.grade, 0.95) end end
local xml = Xml.new() C.save(care, xml, "k") local back = C.new() C.load(back, xml, "k") same(back, {months = 1e-6, cycles = 1e-6}, true)
local old = C.new() C.load(old, Xml.new(), "k") assert(old.level == 1 and old.hasFilter and old.clogging == 0 and old.quality == 2 and C.getWearFactor(old) == 1)
local bad = Xml.new({["k.upkeep#level"] = 0 / 0, ["k.upkeep#age"] = -5, ["k.upkeep#clogging"] = 7}) C.load(old, bad, "k") assert(old.level == 1 and old.age == 0 and old.clogging == 1)
local s = Stream.new() C.write(care, s) back = C.new() C.read(back, s) same(back, {months = 0.1, cycles = 0.25}) assert(s.first == s.last + 1 and Config.UPKEEP)
local transport = newHolder("transport", 6) C.copy(care, transport[H.SPEC].care) same(transport[H.SPEC].care, {}, true)
-- 9. A note once when it becomes due, none on loading
C.copy(C.new(), care) C.reset() C.tell(unit, true) local count = #notices C.tell(unit) care.clogging = 0.55 C.tell(unit) C.tell(unit) assert(#notices == count + 1 and notices[#notices]:find("filterClogged")) care.clogging = 0.65 C.tell(unit) assert(#notices == count + 2)
local lines = {} C.addInfoLines(function(a, b) lines[a] = b end, set(C.new(), {clogging = 1, level = 0.7})) assert(lines.psa_care_filter == "psa_care_overdue" and lines.psa_care_balancing == "psa_care_fine" and lines.psa_care_wearHigher == "psa_care_coolantLow")
-- Up to 36 letters, however many bytes: all causes. With one more only the first
do
    local getText, words = g_i18n.getText, {psa_care_wearHigher = "Износ", psa_care_coolantLow = "Мало", psa_care_filterClogged = "фильтр забитый, сменить!!"} g_i18n.getText = function(_, name) return words[name] or name end
    local function last() local value C.addInfoLines(function(_, b) value = b end, set(C.new(), {clogging = 1, level = 0.7})) return value end
    assert(last() == "Мало, фильтр забитый, сменить!!") words.psa_care_wearHigher = "Износ." assert(last() == "Мало") g_i18n.getText = getText
end
assert(C.getScreenText(C.new()) == nil and C.getScreenText({level = 0.7, clogging = 0, age = 0, months = 0, cycles = 0, hasFilter = true}) == "psa_screen_coolantLow")
