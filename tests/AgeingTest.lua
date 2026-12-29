local P, H, C = PowerStorage, BatteryPackHolder, PowerStorage.CONFIG
local function at(cycles, calendar) return P.getHealth(P.newPack(0, cycles * 50, calendar)) end
-- 1. and 2.: 80 % at the rated cycles for every preset, then twice as fast, floor at 60 %
for hours, rated in pairs({[200] = 120, [100] = 60, [50] = 30}) do
    ADS.ADS_Config.COMPONENTS.VEHICLE_LIFESPAN = hours
    near(at(0), 1) near(at(rated / 2), 0.9) near(at(rated), 0.8) near(at(rated * 1.25), 0.7) near(at(rated * 1.5), 0.6) near(at(rated * 9), 0.6)
end
ADS.ADS_Config.COMPONENTS.VEHICLE_LIFESPAN = 100
near(at(0, 0.1), 0.9) near(at(30, 0.1), 0.8) near(at(36, 0.1), 0.76) near(at(0, 0.4), 0.6)
-- 3. One full cycle is one, staying above 20 % costs 0.875
newInverter() local unit = newUnit(1) fill(unit, 50, 0)
P.draw(1, 0, 0, 40) near(unit.powerStorage.slots[1].throughput, 35)
P.draw(1, 0, 0, 100) near(unit.powerStorage.slots[1].throughput, 50, 0.05)
fill(unit, 50, 0) P.draw(1, 0, 0, 50) near(unit.powerStorage.slots[1].throughput, 50, 0.05)
-- 4. A year is 2 %, whatever its number of days, 3 % when full
for _, days in ipairs({1, 3, 28}) do
    local slots = {P.newPack(10), P.newPack(50)}
    for _ = 1, 12 * days do P.agePacks(slots, 2, days) end
    near(slots[1].calendar, 0.02) assert(slots[2].calendar > 0.0299 and slots[2].calendar <= 0.0301) near(P.getHealth(slots[1]), 0.98)
end
C.CALENDAR_FACTOR = 0 local still = {P.newPack(50)} assert(not P.agePacks(still, 1, 1)) near(still[1].calendar, 0) C.CALENDAR_FACTOR = 1
-- Every pack of a farm once: placed, loose, on pallets. Not what is for sale.
P.reset()
local placed, loose, sale = newUnit(6), newHolder("loose", 1), newHolder("pallet", 3)
fill(placed, 50) sale.propertyState = 5
g_currentMission.environment = {daysPerPeriod = 1} g_currentMission.vehicleSystem = {vehicles = {loose, sale}}
PowerGrid.settleAll = function() end
P:onDayChanged()
near(placed.powerStorage.slots[6].calendar, 0.02 / 12 * 1.5) near(loose[H.SPEC].slots[1].calendar, 0.02 / 12) near(sale[H.SPEC].slots[1].calendar, 0)
-- What no longer fits is lost, and the balance is right
near(P.getLost(), 6 * 50 * 0.02 / 12 * 1.5) near(P.getListTotals({placed}) + P.getLost(), 300)
fill(placed, 50) local before, used, lost = 300, 0, P.getLost()
for _ = 1, 50 do used = used + P.draw(1, 0, 0, 7) before = before + P.store(1, 5) end
near(before - used - (P.getLost() - lost), (P.getListTotals({placed})), 1e-6)
-- 5. Advice and value
for health, text in pairs({[1] = "good", [0.851] = "good", [0.85] = "plan", [0.8] = "plan", [0.79] = "replace", [0.6] = "worn"}) do assert(P.getAdvice(health) == "psa_advice_" .. text, health) end
near(P.getPackValue(P.newPack(0, 0, 0.1)), 1050) near(P.getPackValue(P.newPack(0, 0, 0.3)), 600) near(P.getPackValue(P.newPack(0, 3000)), 600)
local lines = {} PlaceableBatteryStorage.addInfoLines(function(a, b) lines[a] = b end, {P.newPack(10), P.newPack(10, 60 * 50 * 1.25)}, 6)
assert(lines.psa_info_capacity == "85 / 100 kWh" and lines.psa_info_replace == "1" and lines.psa_info_health == "85 % - psa_advice_plan", lines.psa_info_health)
-- Saved, sent and copied. A save from before has no calendar: it starts at 0, the wear stays.
local xml, slots = Xml.new(), {P.newPack(20, 700, 0.0123)}
P.saveSlots(xml, "k", slots, 1) local back = P.loadSlots(xml, "k", 1)[1] near(back.calendar, 0.0123) near(back.throughput, 700)
xml.values["k.pack(0)#calendar"] = nil back = P.loadSlots(xml, "k", 1)[1] near(back.calendar, 0) near(back.throughput, 700)
local s = Stream.new() P.writeSlots(s, slots, 1) back = P.readSlots(s, 1)[1] near(back.calendar, 0.0123, 1e-4) near(P.copyPack(slots[1]).calendar, 0.0123)
-- Screen
g_i18n = {getText = function() return "Discharged %s" end}
local function texts(...) local a, b = StorageScreen.getTexts(...) return a .. "|" .. b end
assert(texts({}, 40) == "- / - kWh|Discharged -")
local full = {} for i = 1, 40 do full[i] = P.newPack(50) end
assert(texts(full, 40) == "2000 / 2000 kWh|Discharged 0 %")
for i = 1, 40 do full[i] = i > 10 and P.newPack(20, 3000) or nil end
assert(texts(full, 40) == "600 / 1200 kWh|Discharged 50 %", texts(full, 40))
