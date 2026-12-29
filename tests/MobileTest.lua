-- The skid on the trailer as a storage unit
if MobileBatteryStorage == nil then return 'SKIP' end     -- tools/sections.py vario off
local P, H, M, L, K = PowerStorage, BatteryPackHolder, MobileBatteryStorage, StorageTrailerLock, StorageControls
local settled = {}
PowerGrid.settleAll = function() table.insert(settled, P.getAvailable(1, 0, 0)) end
newInverter() newInverter(0, 0, 2)
local function newSkid(x, savegame)
    local skid = newHolder("transport", 40, x, 0, 1, 10000)
    skid.rootNode.y = 1.232
    local v = skid.xmlFile.values
    for i = 1, 6 do v[("vehicle.mobileStorage.door(%d)#node"):format(i - 1)] = {x = 0, y = 2.6, z = 1.2} end
    for i = 1, 40 do skid[H.SPEC].slotNodes[i].door = math.floor((i - 1) / 8) + 2
        local n = skid[H.SPEC].slotNodes[i].node n.x, n.y, n.z = x or 0, 1.232 + 0.553 + 0.26 * ((i - 1) % 8), 0.503 end
    skid[M.SPEC] = {} M.onLoad(skid, savegame)
    return skid
end
local trailer = {speed = 0, getLastSpeed = function(self) return self.speed end, spec_dynamicMountAttacher = {psaHasSkidPositions = true, lockPositions = {}}}
local function lock(skid, i) trailer.spec_dynamicMountAttacher.lockPositions[i or 1] = {psaContainer = {}, state = true, object = skid} skid.psaTrailer = trailer end
local function tick(skid, ms) for _ = 1, (ms or 30) / 30 do g_time = g_time + 30 M.onUpdateTick(skid, 30) M.onUpdate(skid, 30) end end
local skid = newSkid()
local storage = skid.powerStorage
for i = 1, 40 do storage.slots[i].charge = 40 end
-- Cargo until it is locked: no supply, no storing, no doors
tick(skid) near(P.getAvailable(1, 0, 0), 0) near(P.store(1, 100), 0)
local player = {farmId = 1, rootNode = {x = 0, y = 0, z = 1.8}, getHeldHandTool = function(self) return self.tool end}
assert(not K.setDoorServer(player, skid, 2, true))
lock(skid) tick(skid)
near(P.getAvailable(1, 0, 0), 1600) near(P.getAvailable(1, 101, 0), 0) near(P.getAvailable(2, 0, 0), 0)
-- Pooled with a placed cabinet, both give the same share
local cabinet = newUnit(6, 10) fill(cabinet, 40) near(P.draw(1, 0, 0, 184), 184) near(storage.slots[1].charge, 36) near(cabinet.powerStorage.slots[1].charge, 36)
near(P.store(1, 184), 184) P.removeUnit(cabinet)
-- Doors and packs, from the ground, up to the top slot
assert(K.setDoorServer(player, skid, 3, true)) assert(storage.doors[3].isOpen and P.getIsReachable(skid, 16) and not P.getIsReachable(skid, 1))
for i = 1, 40 do
    local x, y, z = PlaceableBatteryStorage.getMarkerPosition(storage.packs[i])
    assert(MathUtil.vector3Length(x - 0, y - 1.6, z - 1.8) < 2.6, "slot " .. i .. " out of reach")
end
local taken = storage.slots[16]
ADS.ADS_Canisters = {canTakeIntoHands = function() return true end, FEEDBACK = {}, sendFeedback = function() end, isCanisterHandTool = function() return true end,
    gripServer = function(_, item, _, options) if not options.beforeGrip() then return false end player.tool = {getCanisterVehicle = function() return item end} return true end,
    storeHeldServer = function(p) p.tool = nil return true end, clearStoredServer = function() end}
VehicleLoadingData = {new = function() return setmetatable({load = function(self, callback, target, args) callback(target, {newHolder("loose", 1)}, 1, args) end},
    {__index = function() return function() end end}) end}
assert(K.takeServer(player, skid, 16)) assert(storage.slots[16] == nil and skid[H.SPEC].slots[16] == nil)
near(H.getPack(player.tool:getCanisterVehicle(), 1).charge, taken.charge)
assert(K.insertServer(player, skid, 16)) near(storage.slots[16].charge, taken.charge) assert(player.tool == nil)
assert(not K.takeServer(player, skid, 1), "door closed")
-- Driving off: what ran until then is settled with the skid, then it is out. Doors close.
settled = {} trailer.speed = 5 tick(skid)
assert(#settled == 1 and settled[1] > 1590) near(P.getAvailable(1, 0, 0), 0) near(P.draw(1, 0, 0, 5), 0) assert(not storage.doors[3].isOpen)
assert(not K.setDoorServer(player, skid, 3, true) and not K.takeServer(player, skid, 16))
near(P.store(1, 50), 50)
-- A short stop is none. Standing: settled first without it, then it supplies again.
settled = {} trailer.speed = 0 tick(skid, 600) assert(#settled == 0) near(P.getAvailable(1, 0, 0), 0)
tick(skid, 600) assert(#settled == 1 and settled[1] == 0) near(P.getAvailable(1, 0, 0), 1650, 0.01)
trailer.speed = 0.7 tick(skid, 3000) near(P.getAvailable(1, 0, 0), 1650, 0.01)
-- Network: all of it, then lock, driving and doors
K.setDoorServer(player, skid, 2, true)
local toClient, toServer = {getIsServer = function() return false end}, {getIsServer = function() return true end}
local copy = newSkid(500) copy.isServer = false
local s = Stream.new() M.onWriteStream(skid, s, toClient) M.onReadStream(copy, s, toServer) assert(s.first == s.last + 1)
s = Stream.new() H.onWriteStream(skid, s, toClient) H.onReadStream(copy, s, toServer) assert(s.first == s.last + 1)
assert(P.getIsSupplying(copy) and copy.powerStorage.doors[2].isOpen and copy.powerStorage.slots == copy[H.SPEC].slots)
storage.isDriving = true s = Stream.new() M.onWriteUpdateStream(skid, s, toClient, 1) M.onReadUpdateStream(copy, s, 0, toServer) assert(s.first == s.last + 1 and not P.getIsSupplying(copy))
storage.isDriving = false P.removeUnit(copy)
-- Charge goes out at most once a second
skid.dirty = 0 for _ = 1, 100 do P.draw(1, 0, 0, 0.1) tick(skid) end assert(skid.dirty >= 2 and skid.dirty <= 5, skid.dirty)
-- Saved with open doors, which come back once it is locked again
local xml = Xml.new() H.saveToXMLFile(skid, xml, "vehicles.vehicle(0).PSA.batteryPackHolder") M.saveToXMLFile(skid, xml, "vehicles.vehicle(0).PSA.mobileStorage")
local again = newSkid(0, {xmlFile = xml, key = "vehicles.vehicle(0)"}) assert(not again.powerStorage.doors[2].isOpen and again[M.SPEC].savedDoors == 2)
lock(again, 2) tick(again) assert(again.powerStorage.doors[2].isOpen)
-- Two on one trailer both count
near(P.getAvailable(1, 0, 0), P.getListTotals({skid, again}))
-- Lifted off, trailer gone, sold to another farm, deleted
trailer.spec_dynamicMountAttacher.lockPositions[2].state = false settled = {} tick(again) assert(#settled == 1 and not P.getIsUnit(again) and not again.powerStorage.doors[2].isOpen)
skid.farmId = 2 near(P.getAvailable(1, 0, 0), 0) assert(P.getAvailable(2, 0, 0) > 0) skid.farmId = 1
trailer.isDeleted = true tick(skid) assert(not P.getIsUnit(skid)) trailer.isDeleted = nil
lock(skid) tick(skid) assert(P.getIsUnit(skid)) M.onDelete(skid) assert(not P.getIsUnit(skid))
-- The cabinet on its pallet has none of this
local other = newHolder("transport", 6) other[M.SPEC] = {} M.onLoad(other) tick(other) M.saveToXMLFile(other, xml, "c") assert(other.powerStorage == nil) M.onDelete(other)
assert(#errors == 0, errors[1])
