-- BP-15 packs: 15 kWh each, in the 90 kWh cabinet and on its pallets. Everything else about them is as for the BP-50.
local P, B, H, C, U = PowerStorage, PlaceableBatteryStorage, BatteryPackHolder, StorageControls, StorageCare
local BIG, SMALL = P.PACK_KINDS.BP50, P.PACK_KINDS.BP15 assert(P.getPackKind() == BIG and P.getPackKind("BP15") == SMALL)
local logged = 0 Logging.error = function() logged = logged + 1 end assert(P.getPackKind("BP9") == BIG and logged == 1)
newInverter(0) local unit = newUnit(6, 0, 0, 1, 1500, "BP15") local slots = unit.powerStorage.slots
-- New: 90 kWh, worth what it costs
assert(#slots == 6 and slots[1].kind == SMALL) near(P.getTotals(slots, 6).rated, 90) near(unit:getSellPrice(), 4500)
near(P.store(1, 1000), 90) near(P.getAvailable(1, 0, 0), 90) near(P.draw(1, 0, 0, 90), 90) near(P.getCycles(slots[1]), 1)
-- Worn as fast as a large one with the same share of its capacity, and worth 200 then
local cycles = P.getRatedCycles() near(P.getHealth(P.newPack(0, cycles * 15, 0, 0, 1, SMALL)), P.getHealth(P.newPack(0, cycles * 50))) near(P.getPackValue(P.newPack(0, cycles * 15, 0, 0, 1, SMALL)), 200)
-- The weakest holds back its door by its own size
slots[3].throughput = cycles * 15 U.apply(unit) near(P.getCapacity(slots[1]), 12) slots[3].throughput = 0 U.apply(unit) near(P.getCapacity(slots[1]), 15, 0.1)
-- The cabinet says what it holds, not the savegame or the network
near(P.store(1, 60), 60) local file = Xml.new() B.saveToXMLFile(unit, file, "p") local again = newUnit(6, 500, 0, 1, 1500, "BP15") B.loadFromXMLFile(again, file, "p")
near(P.getListTotals({again}), 60) assert(again.powerStorage.slots[6].kind == SMALL) near(P.getTotals(again.powerStorage.slots, 6).rated, 90)
local stream = Stream.new() P.writeSlots(stream, slots, 6) local got = P.readSlots(stream, 6, SMALL) near(got[2].charge, 10) assert(got[2].kind == SMALL and P.copyPack(got[2]).kind == SMALL)
-- Pallet and transport form: kind, weight and price
local pallet = newHolder("pallet", 3, 0, 0, 1, 0, "BP15") near(pallet:getSellPrice(), 1500) pallet[H.SPEC].sharePackMass = true near(H.getAdditionalComponentMass(pallet, function() return 0.02 end, pallet.components[1]), 0.35)
H.saveToXMLFile(pallet, file, "v.PSA.batteryPackHolder") local loaded = newHolder("pallet", 3, 0, 0, 1, 0, "BP15") assert(H.getPack(loaded, 1).kind == SMALL)
local transport = newHolder("transport", 6, 0, 0, 1, 1500, "BP15") H.setSlots(transport, P.copySlots(slots, 6)) near(transport:getSellPrice(), unit:getSellPrice()) assert(H.getPack(transport, 6).kind == SMALL)
-- Upkeep: small filter, 10 l of coolant, and dust by its own cycles
assert(U.getLiters(unit.powerStorage) == 10 and U.getFilterSize(6) == "S" and U.getLiters(newUnit(8, 900).powerStorage) == 30 and U.getLiters(newUnit(40, 900).powerStorage) == 150)

-- By hand: the right pack comes out, and only that kind goes in
local filename, player = nil, {farmId = 1, rootNode = {x = 0, y = 0, z = 1}, getHeldHandTool = function(self) return self.tool end, getAreHandsHoldingObject = function() return false end, getIsInVehicle = function() return false end}
VehicleLoadingData = {new = function() local data = {} for _, name in ipairs({"setPosition", "setPropertyState", "setIsRegistered", "setIsSaved", "setOwnerFarmId"}) do data[name] = function() end end
    data.setFilename = function(_, name) filename = name end
    data.load = function(_, callback, target, args) callback(target, {newHolder("loose", 1, 0, 0, 1, 0, filename:find("Small") and "BP15" or nil)}, VehicleLoadingState.OK, args) end return data end}
ADS.ADS_Canisters = {FEEDBACK = {PART_UNAVAILABLE = 1}, sendFeedback = function() end, canTakeIntoHands = function(p) return p.tool == nil end, isCanisterHandTool = function() return true end,
    gripServer = function(p, item, _, options) assert(options.beforeGrip(item)) p.tool = {getCanisterVehicle = function() return item end} return true end,
    storeHeldServer = function(p) p.tool = nil return true end, clearStoredServer = function() end}
local large = newUnit(8, 0) fill(large, 20) for _, u in ipairs({unit, large}) do C.setDoorServer(player, u, 1, true) end
assert(C.takeServer(player, unit, 2)) assert(filename:find("packs/batteryPackSmall.xml", 1, true)) assert(unit.powerStorage.slots[2] == nil) near(H.getPack(player.tool:getCanisterVehicle(), 1).charge, 10)
B.setPack(large, 4, nil) assert(not C.insertServer(player, large, 4) and player.tool ~= nil and large.powerStorage.slots[4] == nil)
-- The marker says so instead of offering it
g_localPlayer, g_gui = player, {getIsGuiVisible = function() return false end} g_cameraManager = {getActiveCamera = function() return {x = 0, y = 0.8, z = 5} end} function worldToLocal(node, x, y, z) return x - node.x, y - node.y, z - node.z end
local drawn = {} ADS.ADS_ServicePointHud = {getWorldControlFocus = function() end, activateWorldControl = function() end, draw = function() end, drawStationMarker = function(_, _, isAimed, _, text) if text then drawn[text] = isAimed end end}
for _, name in ipairs({"isGrippable", "canUsePickupPoint", "getTakeInHandText", "getHandToolFilenameFor", "applyCarryVisuals"}) do ADS.ADS_Canisters[name] = function() end end
local getText = g_i18n.getText g_i18n.getText = function(self, name) return name == "psa_pack_wrongKind" and "only %d kWh packs" or getText(self, name) end
projectTest = function(_, y) return 0.5, y - 0.41 end assert(C.installHooks()) StorageDelivery.collectWrenchHints = function() end unit.isDeleted = true g_time = g_time + 1000 ADS.ADS_ServicePointHud.draw() assert(C.getFocus() == nil or C.getFocus().action ~= C.INSERT)
assert(drawn["only 50 kWh packs"] == true) unit.isDeleted = nil
assert(C.insertServer(player, unit, 2) and player.tool == nil) near(unit.powerStorage.slots[2].charge, 10)
assert(C.takeServer(player, large, 1) and filename:find("packs/batteryPack.xml", 1, true)) B.setPack(unit, 2, nil) assert(not C.insertServer(player, unit, 2) and C.insertServer(player, large, 4))
