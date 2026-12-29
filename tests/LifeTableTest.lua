-- Cycles and months until packs need replacing, with every kind of neglect, and what upkeep costs against the life it saves
local P, C = PowerStorage, StorageCare C.PAID_SERVICE = true
P.CONFIG.UPKEEP = true g_i18n.formatMoney = function(_, v) return "$" .. v end MoneyType.PROPERTY_MAINTENANCE = "maintenance"
local environment = {daysPerPeriod = 1, weather = {getCurrentTemperature = function() return 12 end}} g_currentMission.environment = environment g_currentMission.vehicleSystem = {vehicles = {}}
g_currentMission.getMoney = function() return 1e9 end local paid = 0 g_currentMission.addMoney = function(_, v) paid = paid - v end
ADS.ADS_Maintenance = {getGradedConsumablePrice = function(_, size) return size == "S" and 50 or 90 end, getFluidPricePerLiter = function() return 6.5 end}
newInverter()
-- skip: filter, coolant, balance. sets: how many sets of packs one after the other
local function live(unit, use, dayCount, skip, isWorkshop, sets)
    environment.daysPerPeriod = dayCount local slots, care, num = unit.powerStorage.slots, unit.powerStorage.care, unit.powerStorage.numSlots
    fill(unit, 50, 0) C.copy(C.new(), care) C.apply(unit) paid = 0
    local perHour, hours, moved, result = use * num * 50 / (24 * dayCount), 0, 0, {}
    local size = num == 8 and 50 or 90
    repeat
        moved = moved + P.draw(1, 0, 0, perHour) P.store(1, perHour) P:onHourChanged() hours = hours + 1 if hours % 24 == 0 then P:onDayChanged() end
        local filter, coolant, balance = C.getStatus(care)
        if isWorkshop then if filter + coolant + balance > 0 then assert(C.serviceServer(unit)) end
        else
            if filter > 0 and not skip.filter then
                if care.fixed > 0.35 then C.setFilter(unit, {quality = "ORIGINAL", clogging = 0, permanentClogging = 0}) paid = paid + size
                else C.setFilter(unit, {quality = "ORIGINAL", clogging = care.fixed, permanentClogging = care.fixed}) end end
            if coolant > 0 and not skip.coolant then if care.age >= C.AGE_DUE then C.drainCoolant(unit) end
                paid = paid + (1 - care.level) * C.getLiters({numSlots = num}) * 6.5 C.addCoolant(unit, 999, 1) end
            if balance > 0 and not skip.balance then C.balance(unit) end
        end
        if P.getHealth(slots[1]) <= 0.8 then
            table.insert(result, {cycles = moved / num / 50, months = hours / 24 / dayCount}) moved = 0
            fill(unit, 50, 0) C.apply(unit)
        end
    until #result == sets or hours > 200000
    return result, hours / 24 / dayCount, paid
end
local cabinet = newUnit(8)
local cases = {{"cared for", {}}, {"no filter", {filter = true}}, {"no coolant", {coolant = true}}, {"no balancing", {balance = true}}, {"nothing", {filter = true, coolant = true, balance = true}}}
for _, use in ipairs({{"light 1", 1, 1}, {"typical 2.4", 2.4, 1}, {"daily, 5-day months 5", 5, 5}, {"daily, 28-day months 28", 28, 28}}) do
    local line, base = "", nil
    for _, case in ipairs(cases) do
        local r = live(cabinet, use[2], use[3], case[2], false, case[1] == "nothing" and 3 or 1) base = base or r[1].cycles
        line = line .. string.format(" | %s %.0f cyc %.1f mo %.0f%%", case[1], r[1].cycles, r[1].months, 100 * r[1].cycles / base)
        if r[3] ~= nil then line = line .. string.format(" (3rd set %.0f cyc)", r[3].cycles) assert(r[1].cycles / base < 0.65 and r[1].cycles / base > 0.45, r[1].cycles / base) end
        if use[2] == 2.4 then assert(case[1] == "cared for" and math.abs(r[1].months - 34) < 1.5 or r[1].cycles < base * 0.93, case[1] .. r[1].cycles / base) end
    end
    print("  " .. use[1] .. line)
end
-- Money a year at typical use. A pack is 1500 new and 600 worn
P.reset() newInverter() for _, num in ipairs({8, 40}) do
    P.reset() newInverter() local unit = newUnit(num) local net = num * (P.PACK_KINDS.BP50.priceNew - P.PACK_KINDS.BP50.priceWorn)
    local function year(skip, isWorkshop) local _, months, cost = live(unit, 2.4, 1, skip, isWorkshop, 3) return cost * 12 / months, 3 * net * 12 / months, months / 3 end
    local hand, handPacks, handLife = year({}) local shop, shopPacks, shopLife = year({}, true) local _, badPacks, badLife = year({filter = true, coolant = true, balance = true}) local first = live(unit, 2.4, 1, {filter = true, coolant = true, balance = true}, false, 1)[1].months
    print(string.format("  %d packs, a year: hand $%.0f, workshop $%.0f; packs $%.0f by hand, $%.0f by workshop, $%.0f neglected (first set $%.0f). Saved: first set $%.0f, later $%.0f", num, hand, shop, handPacks, shopPacks, badPacks, net * 12 / first, net * 12 / first - shopPacks, badPacks - shopPacks))
    assert(hand < shop and shop < 0.6 * (net * 12 / first - shopPacks), shop)
end
