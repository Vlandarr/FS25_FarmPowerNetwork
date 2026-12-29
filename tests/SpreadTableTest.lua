-- Cost per kWh of one door over many years, with the real wear: packs replaced one by one, or all when the first is due.
-- And how much neglect costs when packs differ
local P, C = PowerStorage, StorageCare
P.CONFIG.UPKEEP, P.CONFIG.LIFE_SPREAD = true, 0.1 newInverter() local unit = newUnit(8) local net = P.PACK_KINDS.BP50.priceNew - P.PACK_KINDS.BP50.priceWorn
local function run(mode, spread, share, cycles)
    math.randomseed(11) P.CONFIG.LIFE_SPREAD, P.CONFIG.WEAKEST_SHARE = spread, share local slots, moved, bought, held = unit.powerStorage.slots, 0, 0, 0
    for i = 1, 8 do slots[i] = P.newBoughtPack() end C.apply(unit)
    local visits = 0
    for _ = 1, cycles do
        P.store(1, 1e6) moved = moved + P.draw(1, 0, 0, 200) -- half of the nominal 400 a time
        C.copy(C.new(), unit.powerStorage.care) local due = 0
        for i = 1, 8 do due = due + (P.getHealth(slots[i]) <= 0.8 and 1 or 0) end
        if due > 0 then visits = visits + 1 for i = 1, 8 do if mode == "all" or P.getHealth(slots[i]) <= 0.8 then slots[i] = P.newBoughtPack() bought = bought + 1 end end end
        C.apply(unit) local _, capacity = P.getListTotals({unit}) held = held + capacity
    end
    return bought * net / moved, held / cycles, bought / visits, moved / 400 / visits
end
for _, case in ipairs({{"no spread", 0, 1}, {"spread, strict", 0.1, 1}, {"spread, halfway", 0.1, 0.5}}) do for _, mode in ipairs({"single", "all"}) do
    local cost, capacity, packs, every = run(mode, case[2], case[3], 24000)
    print(string.format("  %-16s %-6s: %.3f $/kWh, %.0f kWh on average, %.1f packs a visit, a visit every %.0f cycles", case[1], mode, cost, capacity, packs, every)) assert(cost > 0.11 and cost < 0.2, cost)
end end
