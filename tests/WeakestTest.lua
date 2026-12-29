-- No two packs last the same, and the weakest one behind a door sets what the others there can hold
local P, C, B, H = PowerStorage, StorageCare, PlaceableBatteryStorage, BatteryPackHolder
P.CONFIG.LIFE_SPREAD = 0.1 math.randomseed(7)
local sum, low, high = 0, 9, 0 for _ = 1, 20000 do local life = P.newBoughtPack().life sum, low, high = sum + life, math.min(low, life), math.max(high, life) end
near(sum / 20000, 1, 0.002) near(low, 0.9) near(high, 1.1)
-- Rated cycles are 60 here: a pack of life 0.9 is at 80 % after 54, whatever moves it around
local short = P.newPack(20, 54 * 50, 0, 5, 0.9) near(P.getHealth(short), 0.8) near(P.getHealth(P.newPack(0, 66 * 50, 0, 0, 1.1)), 0.8)
near(P.copyPack(short).life, 0.9) near(P.getHealth(P.copyPack(short)), 0.8)
local xml = Xml.new() P.saveSlots(xml, "k", {short}, 1) near(P.loadSlots(xml, "k", 1)[1].life, 0.9)
local s = Stream.new() P.writeSlots(s, {short, P.newPack(0, 0, 0, 0, 1.1)}, 2) local got = P.readSlots(s, 2) near(got[1].life, 0.9) near(got[2].life, 1.1) near(got[1].bought, 5) assert(s.first == s.last + 1)
local old, new = {P.newPack(0, 0, 0.02, 0, 0.9)}, {P.newPack(0, 0, 0.02, 0, 1.1)} P.agePacks(old, 1, 1) P.agePacks(new, 1, 1) near((old[1].calendar - 0.02) * 0.9, (new[1].calendar - 0.02) * 1.1)

-- A cabinet from before, with six packs: they stay in their slots with health and charge, the two new slots are empty
local key, values = "placeables.placeable(0).PSA.batteryStorage", {} values[key .. "#hasPacks"] = true
for i = 1, 6 do local p = key .. (".pack(%d)"):format(i - 1) values[p .. "#slot"], values[p .. "#charge"], values[p .. "#throughput"], values[p .. "#calendar"], values[p .. "#bought"] = i, i, i * 100, 0.01, 1 end
newInverter() local cabinet = newUnit(8) assert(P.getTotals(cabinet.powerStorage.slots, 8).packs == 8 and cabinet.powerStorage.slots[1].life ~= nil)
B.loadFromXMLFile(cabinet, Xml.new(values), key) local slots = cabinet.powerStorage.slots
for i = 1, 6 do near(slots[i].charge, i) near(P.getHealth(slots[i]), 1 - 0.01 - 0.2 * i * 2 / 60) assert(slots[i].life ~= 1 or i > 1) end assert(slots[7] == nil and slots[8] == nil)
B.setPack(cabinet, 7, P.newBoughtPack()) assert(P.getTotals(cabinet.powerStorage.slots, 8).packs == 7)
-- Saved and loaded again nothing changes any more
xml = Xml.new() B.saveToXMLFile(cabinet, xml, key, {}) local again = newUnit(8, 900) B.loadFromXMLFile(again, xml, key)
for i = 1, 7 do near(again.powerStorage.slots[i].life, slots[i].life) near(again.powerStorage.slots[i].throughput, slots[i].throughput) near(P.getHealth(again.powerStorage.slots[i]), P.getHealth(slots[i])) end assert(again.powerStorage.slots[8] == nil)
-- Transport form, joining player: all eight
local box = newHolder("transport", 8, 0, 0, 1, 3000) assert(H.getNumPacks(box) == 8) H.setSlots(box, P.copySlots(slots, 8)) near(H.getPack(box, 7).life, slots[7].life) near(H.getPack(box, 6).limit, slots[6].limit)
s = Stream.new() H.onWriteStream(box, s, {getIsServer = function() return false end}) local seen = newHolder("transport", 8, 0, 0, 1, 3000) H.onReadStream(seen, s, {getIsServer = function() return true end})
assert(H.getNumPacks(seen) == 7) near(H.getPack(seen, 6).limit, slots[6].limit, 0.02)

-- One at 70 % holds seven good ones at 35 kWh. Charge that is in stays usable, an empty slot changes nothing
P.reset() P.CONFIG.LIFE_SPREAD = 0 newInverter() cabinet = newUnit(8) local worn = 75 * 50 near(P.getHealth(P.newPack(0, worn)), 0.7)
fill(cabinet, 0) cabinet.powerStorage.slots[4] = P.newPack(0, worn) C.apply(cabinet) near(P.getListTotals({cabinet}), 0) near(P.store(1, 1000), 280) near(P.getAvailable(1, 0, 0), 280)
fill(cabinet, 50) cabinet.powerStorage.slots[4] = P.newPack(35, worn) C.apply(cabinet) near(P.getAvailable(1, 0, 0), 385) near(P.store(1, 100), 0) near(P.draw(1, 0, 0, 385), 385)
B.setPack(cabinet, 8, nil) near(P.store(1, 1000), 7 * 50 * P.getHealth(cabinet.powerStorage.slots[4])) near(P.getAvailable(1, 0, 0), 243.4, 0.1) assert(cabinet.powerStorage.slots[4].isWeakest and not cabinet.powerStorage.slots[5].isWeakest)
local lines = {} local function info(unit) lines = {} B.addInfoLines(function(title, text) lines[title] = text end, unit.powerStorage.slots, unit.powerStorage.numSlots, unit.powerStorage.packs) return lines.psa_info_weakest end
g_i18n.getText = function(_, k) return k == "psa_info_weakestPack" and "%d %.0f" or k == "psa_info_weakestDoor" and "DC %02d %d %.0f" or k end assert(info(cabinet) == "4 70", info(cabinet))
-- Out it goes: the others are free again, and it is itself again in the hands
local out = P.copyPack(cabinet.powerStorage.slots[4]) B.setPack(cabinet, 4, nil) assert(out.limit == nil and out.isWeakest == nil and info(cabinet) == nil) near(P.store(1, 1000), 6 * 15, 1)
B.setPack(cabinet, 4, P.newPack(0, 0)) assert(info(cabinet) == nil) near(P.store(1, 1000), 50, 0.3)
-- Packs on a pallet have nothing to do with each other
local pallet = newHolder("pallet", 3) H.setSlots(pallet, {P.newPack(), P.newPack(0, worn), P.newPack()}) H.age(pallet, 1) near(P.getTotals(H.getPack(pallet, 1) and pallet[H.SPEC].slots, 3).capacity, 135, 0.5)

-- Skid: doors 2 to 6 with eight each. Only the door with the worn pack is held back, the others do more of the work
P.reset() newInverter() local skid = newUnit(40) for i, entry in ipairs(skid.powerStorage.packs) do entry.door = math.floor((i - 1) / 8) + 2 end
fill(skid, 0) skid.powerStorage.slots[21] = P.newPack(0, worn) C.apply(skid) near(P.store(1, 5000), 4 * 400 + 280) assert(info(skid) == "DC 03 5 70", info(skid))
local before = P.getAvailable(1, 0, 0) near(P.draw(1, 0, 0, before / 2), before / 2) local function used(i) return skid.powerStorage.slots[i].throughput end
near(used(1), 25 * 0.875) near(used(17), 17.5 * 0.875) near(used(21) - worn, used(17)) near(used(40), used(1))
-- The hour and the day find a new weakest one, with and without upkeep
g_currentMission.environment = {daysPerPeriod = 1, weather = {getCurrentTemperature = function() return 12 end}} g_currentMission.vehicleSystem = {vehicles = {}}
for _, upkeep in ipairs({false, true}) do P.CONFIG.UPKEEP = upkeep skid.powerStorage.slots[2].throughput = worn * (upkeep and 2 or 1) P:onHourChanged() near(skid.powerStorage.slots[1].limit, 35, 0.3) skid.powerStorage.slots[2].throughput = 0 P:onDayChanged() assert(skid.powerStorage.slots[1].limit > 49) end
-- A swap for the softer rule is one number
P.CONFIG.UPKEEP = false P.CONFIG.WEAKEST_SHARE = 0.5 C.apply(skid) near(P.getCapacity(skid.powerStorage.slots[17]), (50 * P.getHealth(skid.powerStorage.slots[17]) + 50 * P.getHealth(skid.powerStorage.slots[21])) / 2, 0.02)
