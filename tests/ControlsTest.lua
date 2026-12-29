UsedOilTank = {collectPoints = function() end, addFluid = function() end, remove = function() end}
local P, B, H, C = PowerStorage, PlaceableBatteryStorage, BatteryPackHolder, StorageControls
local refused, focusOfAds, canGrip, loadState = 0, nil, true, VehicleLoadingState.OK
local loadedItems, delayed = {}, nil
VehicleLoadingData = {new = function()
    local data = {}
    for _, name in ipairs({"setFilename", "setStoreItem", "setPosition", "setPropertyState", "setIsRegistered", "setIsSaved", "setConfigurations"}) do data[name] = function() end end
    data.setOwnerFarmId = function(self, id) self.farmId = id end
    data.setLoadingPlace = function() return shopHasRoom ~= false end
    data.setStoreItem = function(self, item) self.item = item end
    data.load = function(self, callback, target, args)
        local item = self.item ~= nil and newHolder("transport", 6, 0, 0, self.farmId, 3000) or newHolder("loose", 1, 0, 0, self.farmId)
        item.isVehicleSaved = false item.isRegistered = false
        table.insert(loadedItems, item)
        local function finish() callback(target, {item}, loadState, args) end
        if delayed ~= nil then table.insert(delayed, finish) else finish() end
    end
    return data
end}
-- As ADS: grip checks, runs beforeGrip, then the hands have the item. storeHeld takes it out of them.
local held = {}
ADS.ADS_Canisters = {
    FEEDBACK = {PART_UNAVAILABLE = 1}, CARTRIDGE_HAND_FILENAME = "hand.xml",
    isGrippable = function() return false end, canUsePickupPoint = function() return false end, getTakeInHandText = function() return "ads" end,
    getHandToolFilenameFor = function() return "ads.xml" end, applyCarryVisuals = function() end,
    isCanisterHandTool = function(tool) return tool.isAdsTool end,
    canTakeIntoHands = function(player) return player.tool == nil end,
    sendFeedback = function() refused = refused + 1 end,
    gripServer = function(player, item, _, options)
        if not ADS.ADS_Canisters.isGrippable(item) then return false end
        if not canGrip or not options.beforeGrip(item) then options.onFailed(item) return true end
        player.tool = {isAdsTool = true, getCanisterVehicle = function() return item end}
        return true
    end,
    storeHeldServer = function(player, tool) if player.tool ~= tool then return false end player.tool = nil return true end,
    clearStoredServer = function() return true end
}
local activated = 0
ADS.ADS_ServicePointHud = {getWorldControlFocus = function() return focusOfAds end, activateWorldControl = function() activated = activated + 1 end,
    drawStationMarker = function() end, draw = function() end}
assert(C.installHooks())
local function newPlayer(farmId)
    return {farmId = farmId, rootNode = {x = 0, y = 0, z = 1}, getHeldHandTool = function(self) return self.tool end,
        getAreHandsHoldingObject = function() return false end, getIsInVehicle = function() return false end}
end
local player, stranger = newPlayer(1), newPlayer(2)
local canisters, hud = ADS.ADS_Canisters, ADS.ADS_ServicePointHud

-- Pallet of three: one at a time from the top, the rest stays
local pallet = newHolder("pallet", 3)
for i = 1, 3 do H.setPack(pallet, i, P.newPack(i, i * 100)) end
assert(canisters.canUsePickupPoint(player, pallet) and not canisters.canUsePickupPoint(stranger, pallet))
assert(canisters.gripServer(player, pallet, nil))
local pack = player.tool:getCanisterVehicle()
assert(H.getNumPacks(pallet) == 2 and H.getPack(pack, 1).charge == 3 and H.getPack(pack, 1).throughput == 300 and pack.isRegistered and pack.isVehicleSaved)
assert(not canisters.canUsePickupPoint(player, pallet), "hands are full")
assert(not canisters.gripServer(player, pallet, nil) and H.getNumPacks(pallet) == 2)

-- Into a cabinet: door open, slot empty, own farm
local unit = newUnit(6) fill(unit, 20, 50)
assert(not C.insertServer(player, unit, 2)) C.setDoorServer(player, unit, 1, true)
assert(not C.insertServer(player, unit, 2), "slot is taken")
B.setPack(unit, 2, nil)
assert(not C.insertServer(stranger, unit, 2))
assert(C.insertServer(player, unit, 2) and pack.isDeleted and player.tool == nil)
assert(unit.powerStorage.slots[2].charge == 3 and unit.powerStorage.slots[2].throughput == 300)
assert(not C.insertServer(player, unit, 2))

-- Out again: failed grips and failed loading leave everything as it was
canGrip = false C.takeServer(player, unit, 2) assert(unit.powerStorage.slots[2] ~= nil and not unit.psaTakePending and loadedItems[#loadedItems].isDeleted)
canGrip = true loadState = 2 C.takeServer(player, unit, 2) assert(unit.powerStorage.slots[2] ~= nil and not unit.psaTakePending)
loadState = 1
assert(not C.takeServer(stranger, unit, 2))
C.setDoorServer(player, unit, 1, false) assert(not C.takeServer(player, unit, 2)) C.setDoorServer(player, unit, 1, true)
-- Two quick requests take one pack. What is drawn while it loads is not lost or doubled.
delayed = {}
assert(C.takeServer(player, unit, 2) and not C.takeServer(player, unit, 3))
P.draw(1, 0, 0, 10)
local expected = unit.powerStorage.slots[2].charge
for _, finish in ipairs(delayed) do finish() end delayed = nil
near(H.getPack(player.tool:getCanisterVehicle(), 1).charge, expected) assert(unit.powerStorage.slots[2] == nil and unit.powerStorage.slots[3] ~= nil)
player.tool = nil
-- Out of reach
player.rootNode.z = 9 assert(not C.takeServer(player, unit, 3)) player.rootNode.z = 1

-- Marker, focus and button as ADS uses them
g_localPlayer = player g_cameraManager = {getActiveCamera = function() return {x = 0, y = 1.6, z = 5} end}
g_gui = {getIsGuiVisible = function() return false end}
function worldToLocal(node, x, y, z) return x - node.x, y - node.y, z - node.z end
g_time = 1000 unit.age = 0
hud.draw()
local point = hud.getWorldControlFocus(player, true)
assert(point ~= nil and point.item == unit and point.text ~= nil and not point.returning)
local isOpen = unit.powerStorage.doors[1].isOpen
hud.activateWorldControl(player, point, point.label, point.tool, point.returning)
assert(unit.powerStorage.doors[1].isOpen ~= isOpen or player.tool ~= nil) assert(activated == 0)
focusOfAds = {} assert(hud.getWorldControlFocus(player) == focusOfAds, "ADS comes first")
hud.activateWorldControl(player, focusOfAds, "x") assert(activated == 1)
player.tool = nil

-- Request event
local event, stream = StorageControlEvent.new(unit, C.TAKE, 5, false), Stream.new()
event:writeStream(stream) local got = setmetatable({}, {__index = StorageControlEvent})
g_currentMission.playerSystem = {getPlayerByConnection = function() return player end}
B.setDoor(unit, 1, true)
got:readStream(stream, {getIsServer = function() return false end})
assert(stream.first == stream.last + 1 and unit.powerStorage.slots[5] == nil and player.tool ~= nil)

-- Back to the shop: same packs in the same slots, same price and age
FSBaseMission = {INGAME_NOTIFICATION_INFO = 1} g_currentMission.addIngameNotification = function() end
newInverter() local cabinet = newUnit(6) cabinet.price, cabinet.age = 12000, 24
for i = 1, 6 do cabinet.powerStorage.slots[i] = i ~= 3 and P.newPack(i * 5, i * 300) or nil end
local value, charge = cabinet:getSellPrice(), P.getTotals(cabinet.powerStorage.slots, 6).charge
shopHasRoom = false assert(not StorageInventory.packServer(cabinet) and not cabinet.isDeleted and not cabinet.psaIsBeingPacked)
shopHasRoom = true assert(StorageInventory.packServer(cabinet) and cabinet.isDeleted)
local transport = loadedItems[#loadedItems]
for i = 1, 6 do
    local p = H.getPack(transport, i)
    if i == 3 then assert(p == nil) else assert(p.charge == i * 5 and p.throughput == i * 300) end
end
assert(transport.price == 12000 and transport.age == 24 and transport:getSellPrice() == value)
near(P.getAvailable(1, 0, 0), P.getTotals(unit.powerStorage.slots, 6).charge)
-- A failed load changes nothing
local second = newUnit(6) loadState = 2 StorageInventory.packServer(second) assert(not second.isDeleted and not second.psaIsBeingPacked)

-- ADS inventory: price without charge, never the half of the price ADS pays at least
ADS.ADS_Inventory = {CATEGORY = {TOOLS = "tools"}, LOCATION = {GROUND = "ground"}, classifyVehicle = function() end, getLocationInfo = function() end,
    formatLocationText = function() return "" end, canTeleport = function() end, canSell = function() end, getSellQuote = function() return "ads" end,
    getItemIcon = function() end, collectItems = function() return {tools = {{object = {}, name = "z"}}, consumables = {}, parts = {}} end,
    resetToolToStoreServer = function() return "ads" end, sellItemServer = function(object) object:delete() return true end}
g_modManager = {getModByName = function() return {modDir = ""} end}
assert(StorageInventory.installHooks())
local inventory = ADS.ADS_Inventory
fill(second, 50, 6000) second.price = 12000
assert(inventory.getSellQuote(second).payout == 3000 + 6 * 600 and inventory.getSellQuote({}) == "ads")
fill(second, 0, 6000) assert(inventory.getSellQuote(second).payout == 6600)
local items = inventory.collectItems(1, player)
assert(#items.tools == 4 and items.tools[1].canSell)
assert(#inventory.collectItems(2, stranger).tools == 1)
assert(inventory.sellItemServer(second) and second.isDeleted and second.sold and P.getUnits()[second] == nil)
loadState = 1 assert(inventory.resetToolToStoreServer(unit, 1) and unit.isDeleted and inventory.resetToolToStoreServer({}, 1) == "ads")
assert(not inventory.resetToolToStoreServer(newUnit(6), 2))
assert(#errors == 0, errors[1])
