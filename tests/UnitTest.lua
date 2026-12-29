newInverter()
local P, B, H = PowerStorage, PlaceableBatteryStorage, BatteryPackHolder
-- State goes over the network the way it is written, with and without a charging spot
local unit = newUnit(6)
fill(unit, 25, 100) B.setPack(unit, 4, nil) B.setDoor(unit, 1, true)
local toClient, toServer = {getIsServer = function() return false end}, {getIsServer = function() return true end}
local copy = newUnit(6) copy.isServer = false
local s = Stream.new()
B.onWriteStream(unit, s, toClient) B.onReadStream(copy, s, toServer)
assert(s.first == s.last + 1 and copy.powerStorage.slots[4] == nil and copy.powerStorage.doors[1].isOpen)
s = Stream.new() B.onWriteUpdateStream(unit, s, toClient, 1) B.onReadUpdateStream(copy, s, 0, toServer) assert(s.first == s.last + 1)
s = Stream.new() B.onWriteUpdateStream(unit, s, toClient, 0) B.onReadUpdateStream(copy, s, 0, toServer) assert(s.first == s.last + 1)
-- Savegame
local xml = Xml.new()
B.saveToXMLFile(unit, xml, "u") B.loadFromXMLFile(copy, xml, "u")
assert(copy.powerStorage.slots[4] == nil and copy.powerStorage.slots[5].throughput == 100)
-- Charge changes are sent at most once a second, and always sent in the end
unit.dirty = 0
B.onUpdate(unit, 5000)
for _ = 1, 100 do P.draw(1, 0, 0, 0.1) B.onUpdate(unit, 16) end
assert(unit.dirty >= 1 and unit.dirty <= 3, unit.dirty)
local n = unit.dirty P.draw(1, 0, 0, 0.1) B.onUpdate(unit, 2000) assert(unit.dirty == n + 1)

-- Value: only equipment, age and wear
fill(unit, 0, 0) near(unit:getSellPrice(), 12000)
fill(unit, 50, 0) near(unit:getSellPrice(), 12000)
fill(unit, 0, 3000) near(unit:getSellPrice(), 3000 + 6 * 600)
-- The skid as in its files: never worth more than it costs, in both forms, also one that was bought at 75,000 before 0.1.0.32
do
    local function read(file, pattern) local f = io.open(ROOT .. "storage/" .. file .. ".xml") local text = f:read("*a") f:close() return tonumber(text:match(pattern)) end
    for name, num in pairs({batterySkid = 40, batteryCabinet = 8}) do
        local shop, housing = read(name .. "Transport", "<price>(%d+)</price>"), read(name, 'enclosurePrice="(%d+)"')
        assert(shop == read(name, "<price>(%d+)</price>") and housing == read(name .. "Transport", 'enclosurePrice="(%d+)"'), name)
        local placed, packed = newUnit(num, 0, 0, 1, housing), newHolder("transport", num, 0, 0, 1, housing) fill(placed, 50, 0)
        for _, paid in ipairs({shop, shop + 5000}) do
            placed.price, packed.price = paid, paid
            H.setSlots(packed, P.copySlots(placed.powerStorage.slots, num)) near(placed:getSellPrice(), shop) near(packed:getSellPrice(), shop)
        end
        assert(name ~= "batterySkid" or shop == 70000)
    end
end
-- Sum of the parts, whatever the wear and age, whichever packs are out
for age = 0, 300, 50 do for out = 0, 6 do
    local u, loose = newUnit(6), 0
    u.age = age
    for i = 1, 6 do u.powerStorage.slots[i] = P.newPack(i, i * 400) end
    local whole = u:getSellPrice()
    for i = 1, out do
        local pack = newHolder("loose", 1) H.setSlots(pack, {u.powerStorage.slots[i]}) B.setPack(u, i, nil)
        loose = loose + pack:getSellPrice()
    end
    assert(u:getSellPrice() + loose <= whole + 1e-6 and u:getSellPrice() + loose >= whole - 8, "taking packs out must not pay")
end end
-- Pallets of 1 to 3 packs, empty pallet
for count = 1, 3 do near(newHolder("pallet", count):getSellPrice(), 1500 * count) end
local pallet = newHolder("pallet", 3)
H.setPack(pallet, H.getTopSlot(pallet), nil) assert(H.getTopSlot(pallet) == 2 and pallet[H.SPEC].isOpened)
H.setPack(pallet, 2, nil) H.setPack(pallet, 1, nil) assert(H.getTopSlot(pallet) == nil) near(pallet:getSellPrice(), 0)
s = Stream.new() local other = newHolder("pallet", 3)
H.onWriteStream(pallet, s, toClient) H.onReadStream(other, s, toServer) assert(s.first == s.last + 1 and H.getTopSlot(other) == nil)
xml = Xml.new() H.saveToXMLFile(pallet, xml, "vehicles.vehicle(0).PSA.batteryPackHolder")
other = newHolder("pallet", 3) H.onLoad(other, {xmlFile = xml, key = "vehicles.vehicle(0)", resetVehicles = true})
assert(H.getTopSlot(other) == nil, "a reset by the game does not refill the pallet")
assert(#errors == 0, errors[1])
