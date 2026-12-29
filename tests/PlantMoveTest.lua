UsedOilTank = assert(loadfile(ROOT .. "scripts/UsedOilTank.lua"))() or UsedOilTank
-- The used oil generator as one piece: paint, oil, electricity and output mode through store, forks, installing, saving, joining, going back
local P, H, T, D, I, U = PowerStorage, StoragePowerPlant, PlantTransport, StorageDelivery, StorageInventory, UsedOilTank
local MODE = {KEEP = 0, DIRECT_SELL = 1, AUTO_DELIVER = 2} ProductionPoint = {OUTPUT_MODE = MODE, PROD_STATUS = {INACTIVE = 0, RUNNING = 1}}
local function read(file) local f = assert(io.open(ROOT .. file)) local text = f:read("*a") f:close() return text end
local plantText, transportText = read("productions/usedOilGenerator.xml"), read("productions/usedOilGeneratorTransport.xml")
local PLANT, TRANSPORT = "productions/usedOilGenerator.xml", "productions/usedOilGeneratorTransport.xml"
-- Paints out of both files. One list is turned round: the paint has to go by its name, not by its place.
local function paints(text, tag) local list = {} for attributes in text:gmatch("<" .. tag .. " (.-)/>") do
    local color = {} for number in attributes:match('color="([^"]+)"'):gmatch("%S+") do color[#color + 1] = tonumber(number) end
    list[#list + 1] = {saveId = attributes:match('saveId="([^"]+)"'), color = color, getColor = function(self) return self.color end} end return list end
local items = {[PLANT] = {lifetime = 1000, xmlFilename = PLANT, configurations = {color = paints(plantText, "colorConfiguration")}},
    [TRANSPORT] = {lifetime = 1000, xmlFilename = TRANSPORT, configurations = {baseColor = paints(transportText, "baseColorConfiguration")}}}
local colors, baseColors = items[PLANT].configurations.color, items[TRANSPORT].configurations.baseColor assert(#colors == 14 and #baseColors == 14 and colors[1].saveId == "GRAPHITE")
for i = 1, 7 do baseColors[i], baseColors[15 - i] = baseColors[15 - i], baseColors[i] end
Utils.getFilename = function(name) return name end g_storeManager = {getItemByXMLFilename = function(_, name) return items[name] end}
function table.clone(t) local copy = {} for k, v in pairs(t) do copy[k] = type(v) == "table" and table.clone(v) or v end return copy end
function math.clamp(v, a, b) return math.min(math.max(v, a), b) end
function streamWriteFloat32(s, v) s.last = s.last + 1 s.items[s.last] = v end function streamReadFloat32(s) s.first = s.first + 1 return s.items[s.first - 1] end
function getTranslation(n) return n.x, n.y, n.z end function setTranslation(n, x, y, z) n.x, n.y, n.z = x, y, z end
g_fillTypeManager = {getFillTypeIndexByName = function(_, n) return ({ELECTRICCHARGE = 7, ADS_USED_OIL = 9})[n] end, getFillTypeByIndex = function(_, i) return i == 9 and {massPerLiter = 0.00089} or {pricePerLiter = 0.35} end}
g_currentMission.environment = {timeAdjustment = 1}
local painted VehicleMaterial = {new = function() local color return {setColor = function(_, c) color = c end, apply = function(_, node, slot, only) assert(slot == "psaPaint" and only) painted = color end} end}

local function newPlant(id) local plant = newObject(0, 0) plant.configFileName, plant.baseDirectory, plant.configurations = PLANT, "", {color = id or 1}
    local values = {["placeable.storagePowerPlant#paintSlot"] = plantText:match('paintSlot="([^"]+)"'), ["placeable.storagePowerPlant#pallet"] = plantText:match('pallet="([^"]+)"'),
        ["placeable.storagePowerPlant.filler#node"] = {x = 1.124, y = 1.102, z = 0.13}, ["placeable.storagePowerPlant.filler#fillType"] = "ADS_USED_OIL", ["placeable.storagePowerPlant.filler#capNode"] = {x = 1.124, y = 1.102, z = 0.13}} local n = 0
    for low, high in plantText:gmatch('<box min="([^"]+)" max="([^"]+)"') do local k = "placeable.storagePowerPlant.delivery.box(" .. n .. ")" values[k .. "#min"], values[k .. "#max"] = low, high n = n + 1 end assert(n == 2)
    plant.xmlFile, plant[H.SPEC], plant.values = Xml.new(values), {}, values H.onLoad(plant)
    local point = {productions = {{id = "usedOil", status = 0, cyclesPerHour = 1}}, activeProductions = {}, outputFillTypeIdsDirectSell = {}, outputFillTypeIdsAutoDeliver = {}} local levels, capacity = {[7] = 0, [9] = 0}, {[7] = 95, [9] = 946}
    point.storage = {getFillLevel = function(_, t) return levels[t] end, getCapacity = function(_, t) return capacity[t] end, setFillLevel = function(_, l, t) levels[t] = math.clamp(l, 0, capacity[t]) end}
    point.setOutputDistributionMode = function(self, t, mode) self.outputFillTypeIdsDirectSell[t] = mode == MODE.DIRECT_SELL or nil self.outputFillTypeIdsAutoDeliver[t] = mode == MODE.AUTO_DELIVER or nil end
    point.setProductionState = function(self, id, isOn) assert(id == "usedOil") self.activeProductions = isOn and {self.productions[1]} or {} end
    plant.spec_productionPoint = {productionPoint = point} plant.getSellPrice = function(self) return self.price * 0.5 end plant.spec_placement = {testAreas = {}}
    plant.getPlacementOverlapMask = function() return 1 end plant.setPose = function(self, x, y, z, _, yaw) self.rootNode.x, self.rootNode.y, self.rootNode.z, self.yaw = x, y, z, yaw end
    plant.finalizePlacement = function(self) H.onFinalizePlacement(self) end return plant, point end
local function newTransport(id, savegame) local vehicle = newObject(0, 0) vehicle.configFileName, vehicle.baseDirectory, vehicle.configurations = TRANSPORT, "", {baseColor = id or 14}
    vehicle.xmlFile = Xml.new({["vehicle.plantTransport#fillType"] = "ADS_USED_OIL", ["vehicle.plantTransport#capacity"] = 946}) vehicle[T.SPEC] = {} T.onLoad(vehicle, savegame)
    vehicle["spec_PSA.storageDelivery"] = {node = {}, placeable = transportText:match('placeable="([^"]+)"')} vehicle.adsHeaterDelivery = {} vehicle.size, vehicle.price, vehicle.isAddedToPhysics = {width = 3.08, length = 0.92, height = 3.33}, 30000, true
    vehicle.getIsSynchronized, vehicle.getLastSpeed, vehicle.getSellPrice = function() return true end, function() return 0 end, function(self) return self.price * 0.5 end return vehicle end
local function massOf(v) return T.getAdditionalComponentMass(v, function() return 0 end, v.components[1]) end
local function same(v, fuel, charge, mode, isOn) local s = T.getState(v) near(s.fuel, fuel, 1e-4) near(s.charge, charge, 1e-4) assert(s.mode == mode and s.isOn == isOn) end

-- From the store: empty, no weight but its own. Full: 842 kg more, 1.69 t altogether
local bought = newTransport() same(bought, 0, 0, nil, false) near(massOf(bought), 0) T.setState(bought, {fuel = 946, charge = 95, mode = 2, isOn = true}) near(massOf(bought), 0.84194, 1e-5) near(T.getAdditionalComponentMass(bought, function() return 0 end, {}), 0)
assert(transportText:match('mass="850"') and not newObject()[T.SPEC] and T.getState(newObject()) == nil)
-- Saving and loading, joining and later changes
local file = Xml.new() T.saveToXMLFile(bought, file, "vehicles.vehicle(0).PSA.plantTransport") local loaded = newTransport(14, {xmlFile = file, key = "vehicles.vehicle(0)"}) same(loaded, 946, 95, 2, true)
file = Xml.new() T.saveToXMLFile(newTransport(), file, "vehicles.vehicle(0).PSA.plantTransport") same(newTransport(14, {xmlFile = file, key = "vehicles.vehicle(0)"}), 0, 0, nil, false) same(newTransport(14, {xmlFile = Xml.new(), key = "vehicles.vehicle(9)"}), 0, 0, nil, false)
local toServer, toClient = {getIsServer = function() return true end}, {getIsServer = function() return false end}
for _, v in ipairs({bought, newTransport()}) do local s, client = Stream.new(), newTransport() client.isServer = false local state = T.getState(v) T.onWriteStream(v, s, toClient) T.onReadStream(client, s, toServer) same(client, state.fuel, state.charge, state.mode, state.isOn) assert(s.first == s.last + 1)
    s = Stream.new() T.onWriteUpdateStream(v, s, toClient, 1) T.onReadUpdateStream(client, s, 0, toServer) same(client, state.fuel, state.charge, state.mode, state.isOn) assert(s.first == s.last + 1) s = Stream.new() T.onWriteUpdateStream(v, s, toClient, 0) T.onReadUpdateStream(client, s, 0, toServer) assert(s.first == s.last + 1) end
local lines = {} T.showInfo(bought, function() end, {addLine = function(_, k, v) lines[k] = v end}) assert(lines.psa_usedOil_line == "946 / 946 l" and lines.psa_info_stored == "95 kWh")

-- Installing: on a floor, with nothing in the way
CollisionFlag = {TERRAIN = 1, STATIC_OBJECT = 2, BUILDING = 4, ROAD = 64} MountableObject, Farm = {MOUNT_TYPE_NONE = 0}, {PERMISSION = {}} g_terrainNode = {} local floor, blocked = {}, nil function getHasTrigger() return false end function getParent() end
function raycastAll(x, y, z, _, _, _, _, name, target) target[name](target, floor, x, 0, z, y) end function overlapBox(x, y, z, _, _, _, ex, ey, ez, name, target) if blocked and math.abs(y - blocked) < ey then target[name](target, {}) end end
g_farmlandManager = {getIsOwnedByFarmAtWorldPosition = function() return true end} g_currentMission.getNodeObject = function() end g_currentMission.getHasPlayerPermission = function() return true end
local player = newObject(0, 2) player.getIsInVehicle, player.getHeldHandTool, player.getAreHandsHoldingObject = function() return false end, function() end, function() return false end
ADS_Config = ADS.ADS_Config local work = useWrench(player) local placed, order PlaceableLoadingData = {new = function() return setmetatable({setConfigurations = function(self, c) self.configurations = c end, setConfigurationData = function(self, c) self.data = c end,
    load = function(self, callback, target, args) order = self local plant = newPlant(self.configurations.color) plant.isRegistered = false placed = plant callback(target, plant, 1, args) end}, {__index = function() return function() end end}) end}
local function install(vehicle) placed = nil player.rootNode.x, player.rootNode.z = vehicle.rootNode.x, vehicle.rootNode.z + 2 local ok = D.installServer(vehicle, player, 0, 0, -4, 0, nil) work() return ok and vehicle.isDeleted and placed or nil end
local function indexOf(list, saveId) for i, item in ipairs(list) do if item.saveId == saveId then return i end end end
blocked = 0.8 assert(install(bought) == nil) blocked = 3 assert(install(bought) == nil) blocked = 1.7 local ochre = newTransport(indexOf(baseColors, "OCHRE")) T.setState(ochre, {fuel = 412.5, charge = 60, mode = 2, isOn = true}) ochre.price, ochre.age = 30000, 9
local plant = assert(install(ochre), "between tank and furnace is air") blocked = nil local point = plant.spec_productionPoint.productionPoint
assert(colors[plant.configurations.color].saveId == "OCHRE" and painted[1] == 0.36 and plant.price == 30000 and plant.age == 9 and plant.isRegistered and ochre.isVehicleSaved == false)
near(point.storage:getFillLevel(9), 412.5) near(point.storage:getFillLevel(7), 60) assert(point.outputFillTypeIdsAutoDeliver[7] and not point.outputFillTypeIdsDirectSell[7] and #point.activeProductions == 1 and (U.getLevel(plant)) == 412.5)
-- A new one starts like one from the construction menu: selling, empty, off
local fresh = install(newTransport(indexOf(baseColors, "GRAPHITE"))) assert(fresh.spec_productionPoint.productionPoint.outputFillTypeIdsDirectSell[7] and #fresh.spec_productionPoint.productionPoint.activeProductions == 0 and colors[fresh.configurations.color].saveId == "GRAPHITE")
-- A paint of its own from another mod
local custom = newTransport(3) custom.configurationData = {baseColor = {[3] = {color = {1, 2, 3}}}} install(custom) local id = order.configurations.color assert(colors[id].saveId == baseColors[3].saveId and order.data.color[id].color[3] == 3)

-- Back to the shop
g_modManager = {getModByName = function() return {modDir = ""} end} ADS.ADS_Inventory = {CATEGORY = {TOOLS = "tools"}, LOCATION = {GROUND = "ground"}, classifyVehicle = function() end, getLocationInfo = function() end, formatLocationText = function() return "" end, canTeleport = function() return true end, canSell = function() end,
    getSellQuote = function() return "ads" end, getItemIcon = function() end, collectItems = function() return {tools = {}} end, resetToolToStoreServer = function(o) return o.canMove ~= false end, sellItemServer = function(o) o:delete() return true end} YesNoDialog = {show = function(_, _, text) asked = text end} ADS.ADS_InventoryPage = {onClickTeleport = function(_, element) if pageFails then error("page") end if element ~= nil then YesNoDialog.show(nil, nil, "Reset " .. element.adsInvRow.name .. "?", "title") end end} assert(I.installHooks()) local inventory = ADS.ADS_Inventory
P.deliverProductions = function() error("nothing left to deliver") end local packed, hasRoom = nil, true VehicleLoadingData = {new = function() return setmetatable({setLoadingPlace = function() return hasRoom end, setConfigurations = function(self, c) self.configurations = c end,
    load = function(self, callback, target, args) packed = newTransport(self.configurations.baseColor) callback(target, {packed}, 1, args) end}, {__index = function() return function() end end}) end}
g_currentMission.addIngameNotification = function() end FSBaseMission = {}
local listed = {} for _, e in ipairs(inventory.collectItems(1, player).tools) do listed[e.object] = e end assert(listed[plant] and listed[plant].contents.used == 412.5 and listed[plant].contents.capacity == 946 and listed[plant].purposeText == "psa_inventory_plant" and listed[plant].sellPrice == 15000)
assert(inventory.classifyVehicle(bought) == "tools" and inventory.classifyVehicle(newObject()) == nil)
hasRoom = false assert(not inventory.resetToolToStoreServer(plant, 1) and not plant.isDeleted and H.getPlants()[plant]) hasRoom = true
assert(inventory.resetToolToStoreServer(plant, 1) and plant.isDeleted and plant.sold) same(packed, 0, 0, 2, true) near(massOf(packed), 0) assert(baseColors[packed.configurations.baseColor].saveId == "OCHRE" and packed.price == 30000 and packed.age == 9)
-- Nothing stays behind, so nothing can be sold, delivered or used twice
near(point.storage:getFillLevel(9), 0) near(point.storage:getFillLevel(7), 0) assert(#point.activeProductions == 0 and H.getPlants()[plant] == nil and not U.getIsPumping(plant)) g_time = 5000 H.update() H.onDelete(plant)
-- Empty and switched off, and set to keep: nothing else changes
local fromShop = packed local idle, idlePoint = newPlant(2) idle.price = 30000 H.onFinalizePlacement(idle) idlePoint:setOutputDistributionMode(7, MODE.KEEP) assert(inventory.resetToolToStoreServer(idle, 1) and idle.isDeleted) same(packed, 0, 0, 0, false) packed = fromShop
-- Not installed yet, with oil in it: emptied when ADS moved it, also for clients, not when there is no room
local waiting = newTransport(4) T.setState(waiting, {fuel = 300, charge = 20, mode = 1, isOn = true}) waiting.canMove = false assert(not inventory.resetToolToStoreServer(waiting, 1)) same(waiting, 300, 20, 1, true)
waiting.canMove, waiting.dirty = nil, 0 assert(inventory.resetToolToStoreServer(waiting, 1)) same(waiting, 0, 0, 1, true) near(massOf(waiting), 0) assert(waiting.dirty > 0 and waiting.configurations.baseColor == 4 and not waiting.isDeleted)
do local s, client = Stream.new(), newTransport(4) client.isServer = false T.setState(client, {fuel = 300, charge = 20, mode = 1, isOn = true}) T.onWriteUpdateStream(waiting, s, toClient, 1) T.onReadUpdateStream(client, s, 0, toServer) same(client, 0, 0, 1, true) end
-- The game's own reset loads the vehicle again; saving and loading keeps everything
T.setState(waiting, {fuel = 300, charge = 20, mode = 1, isOn = true}) file = Xml.new() T.saveToXMLFile(waiting, file, "vehicles.vehicle(0).PSA.plantTransport") same(newTransport(4, {xmlFile = file, key = "vehicles.vehicle(0)", resetVehicles = true}), 0, 0, 1, true) same(newTransport(4, {xmlFile = file, key = "vehicles.vehicle(0)", resetVehicles = false}), 300, 20, 1, true)
-- The question before it says so, only for a generator with something in it, and only that one question
do local page = ADS.ADS_InventoryPage local show = YesNoDialog.show local function ask(object) asked = nil page.onClickTeleport({}, {adsInvRow = {object = object, name = "x"}}) assert(YesNoDialog.show == show) return asked end
    assert(ask(waiting) == "Reset x?\npsa_reset_loses") T.empty(waiting) assert(ask(waiting) == "Reset x?" and ask(newObject()) == "Reset x?") local full, fullPoint = newPlant() H.onFinalizePlacement(full) assert(ask(full) == "Reset x?") fullPoint.storage:setFillLevel(1, 7) assert(ask(full) == "Reset x?\npsa_reset_loses")
    pageFails = true assert(not pcall(ask, full) and YesNoDialog.show == show) pageFails = false page.onClickTeleport({}, nil) H.onDelete(full) end
-- And out again, and sold while full: only the machine is paid
local again = assert(install(packed)) near(U.getLevel(again), 0) near(again.spec_productionPoint.productionPoint.storage:getFillLevel(7), 0) assert(again.spec_productionPoint.productionPoint.outputFillTypeIdsAutoDeliver[7]) again.spec_productionPoint.productionPoint.storage:setFillLevel(946, 9) assert(inventory.getSellQuote(again).payout == 15000 and inventory.sellItemServer(again) and again.isDeleted and again.sold and H.getPlants()[again] == nil)
-- The Heizo has no transport form and stays out of all of it
local heizo = newPlant() heizo[H.SPEC].pallet = nil assert(not H.isMovable(heizo) and inventory.classifyVehicle(heizo) == nil)

-- The cap: off while a tool or the pump is at it, back afterwards; every tool from the side without a post
local held, pose = 0, nil ADS.ADS_Config.HAND_TOOLS = {DRUM_BUNG = {HOLD_MS = 120}} ADS.ADS_DrumBung = {writeTarget = function() end, hold = function() held = held + 1 end, blendPose = function(_, _, _, _, p) pose = p end}
for name, names in pairs({ADS_Canisters = {"canReachPourTarget", "getPourRoom", "getDrumPourTextKey", "getDrumPourBlockKey", "pourIntoDrum", "getDrumPourFeedback", "getPourFullFeedback", "refreshDrumPourDisplay", "getHeldContentKey", "getHeldPourFluid", "isCanisterHandTool", "isDrumPump"}, ADS_OilBarrels = {"isGun"}, ADS_BarrelPallet = {"getPumpSockets", "hasPump", "isDrumPresent", "getWasteDrumCollider"},
    ADS_DrumPump = {"setOperator"}, ADS_OilDrainCart = {"findWasteDrumTarget", "startPumpServer", "requestPumpStart", "updatePumpClient"}, ADS_OilDrainCartPumpEvent = {"sendRequest"}, ADS_UsedFluids = {"isPurchasedPallet", "addWasteToFillUnitServer"}}) do ADS[name] = {} for _, n in ipairs(names) do ADS[name][n] = function() end end end
local drum = {node = {}} ADS.ADS_Canisters.getPourSocket = function() return drum end ADS.ADS_OilBarrels.PALLET_SPEC = "x" assert(U.installHooks(), errors[1]) local bung, last = ADS.ADS_DrumBung, newPlant() H.onFinalizePlacement(last)
local cap, socket = last.values["placeable.storagePowerPlant.filler#capNode"], ADS.ADS_Canisters.getPourSocket(last, 1) assert(socket ~= drum and socket.pose == "NECK")
U.update(16) near(cap.y, 1.102) for _ = 1, 40 do g_time = g_time + 16 bung.hold(last, socket) U.update(16) end near(cap.y, 1.066) near(cap.z, -0.07) near(cap.x, 1.124) assert(held == 40) for _ = 1, 50 do g_time = g_time + 16 U.update(16) end near(cap.y, 1.102) near(cap.z, 0.13)
U.setIsPumping(last, true) for _ = 1, 40 do g_time = g_time + 16 U.update(16) end near(cap.z, -0.07) U.setIsPumping(last, false) for _ = 1, 50 do g_time = g_time + 16 U.update(16) end near(cap.z, 0.13) bung.hold(last, drum) U.update(16) near(cap.y, 1.102)
local gun = {SPOUT_PITCH = -65, HEIGHT = -0.02, SIDE = 50} bung.blendPose({}, socket, {}, {}, gun, 1) assert(pose.SIDE == -50 and pose.SPOUT_PITCH == -65 and pose.HEIGHT == -0.02 and pose.PIVOT_PITCH == nil and gun.SIDE == 50) bung.blendPose({}, drum, {}, {}, gun, 1) assert(pose == gun)
assert(#errors == 0, errors[1])
