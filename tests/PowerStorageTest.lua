local P = PowerStorage
-- Rated cycles follow the ADS lifespan
for hours, cycles in pairs({[200] = 120, [100] = 60, [50] = 30}) do
    ADS.ADS_Config.COMPONENTS.VEHICLE_LIFESPAN = hours
    near(P.getRatedCycles(), cycles)
end
ADS.ADS_Config.COMPONENTS.VEHICLE_LIFESPAN = 100
-- Capacity and price over the life
local function at(cycles, charge) return P.newPack(charge or 0, cycles * 50) end
near(P.getCapacity(at(0)), 50) near(P.getCapacity(at(30)), 45) near(P.getCapacity(at(60)), 40)
near(P.getCapacity(at(120)), 30) near(P.getCapacity(at(500)), 30)
near(P.getPackValue(at(0)), 1500) near(P.getPackValue(at(30)), 1050) near(P.getPackValue(at(60)), 600) near(P.getPackValue(at(500)), 600)
near(P.getPackValue(at(30, 0)), P.getPackValue(at(30, 45)))

-- Pooling: range, farm, energy balance
newInverter() newInverter(500, 500) local a, b, far, other = newUnit(6, 0, 0), newUnit(40, 30, 40), newUnit(6, 101, 0), newUnit(6, 1, 0, 2)
local function total(unit) return P.getTotals(unit.powerStorage.slots, unit.powerStorage.numSlots) end
near(total(a).capacity, 300) near(total(b).capacity, 2000)
fill(a, 40, 0) fill(b, 10, 0) fill(far, 50, 0) fill(other, 50, 0)
near(P.getAvailable(1, 0, 0), 640)
near(P.draw(1, 0, 0, 64), 64)
near(total(a).charge, 216) near(total(b).charge, 360) near(total(far).charge, 300) near(total(other).charge, 300)
near(a.powerStorage.slots[3].throughput, 4 * 0.875)
near(P.draw(1, 0, 0, 10000), 576)
near(P.getAvailable(1, 0, 0), 0, 0)
near(P.draw(1, 0, 0, 5), 0) near(P.draw(1, 0, 0, -5), 0) near(P.draw(1, 0, 0, 0 / 0), 0) near(P.draw(0, 0, 0, 5), 0)

-- Storing never overfills, and wear counts only what is drawn
local before = a.powerStorage.slots[1].throughput
local stored = P.store(1, 100)
near(stored, 100) near(a.powerStorage.slots[1].throughput, before)
P.store(1, 1e6)
for _, unit in ipairs({a, b, far}) do near(total(unit).charge, total(unit).capacity) end
near(total(other).charge, 300) near(P.store(1, 10), 0)

-- Nothing is lost over a long life except capacity that wore away under a full pack
local unit = newUnit(6, 500, 500)
local put, taken = 0, 0
for _ = 1, 300 do put = put + P.draw(1, 500, 500, 0) + P.store(1, 37) taken = taken + P.draw(1, 500, 500, 37) end
assert(taken <= put + 6 * 50 + 1e-6)

-- Production points set to distributing, only then and only what fits
local storage = {level = 500, getFillLevel = function(self) return self.level end, setFillLevel = function(self, v) self.level = v end}
local point = {getOwnerFarmId = function() return 2 end, storage = storage, outputFillTypeIdsAutoDeliver = {}, owningPlaceable = {configFileName = ROOT .. "productions/heizoEPower.xml"}}
g_currentMission.productionChainManager = {getProductionPointsForFarmId = function(_, id) return id == 2 and {point} or {} end}
fill(other, 10, 0)
near(P.deliverProductions(), 0) near(storage.level, 500)
point.outputFillTypeIdsAutoDeliver[7] = true
near(P.deliverProductions(), 240) near(storage.level, 260) near(total(other).charge, 300)
near(P.deliverProductions(), 0) near(storage.level, 260)

-- Savegame and network keep every slot, empty ones too
local slots = {[1] = P.newPack(12.345, 678.9), [3] = P.newPack(40, 3000), [6] = P.newPack(0, 0)}
local xml = Xml.new()
P.saveSlots(xml, "k", slots, 6)
local loaded = P.loadSlots(xml, "k", 6)
assert(loaded[2] == nil and loaded[4] == nil and loaded[5] == nil)
near(loaded[1].charge, 12.345) near(loaded[1].throughput, 678.9) near(loaded[3].charge, 40)
assert(P.loadSlots(Xml.new(), "k", 6) == nil)
xml = Xml.new() P.saveSlots(xml, "k", {}, 6) assert(next(P.loadSlots(xml, "k", 6)) == nil, "an emptied cabinet stays empty")
local s = Stream.new()
P.writeSlots(s, slots, 6)
local read = P.readSlots(s, 6)
assert(s.first == s.last + 1 and read[2] == nil) near(read[1].charge, 12.345, 0.026) near(read[1].throughput, 679)
P.writeSlots(Stream.new(), {P.newPack(50, 1e9)}, 1)
