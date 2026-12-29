-- "Remove and pack" with the impact wrench, with the real list and rules of ADS_WallMount: what is offered, the work, what comes out of it
local D, I, P, H, T = StorageDismantle, StorageInventory, PowerStorage, BatteryPackHolder, PlantTransport
_G["FS25_AdvancedDamageSystem"] = _G ADS = _G
local function load(name) return assert(loadfile(ADS_DIR .. name))() end
local warnings, sounds, denied, asked = {}, {}, 0, nil SpecializationUtil = {registerOverwrittenFunction = function() end, registerEventListener = function() end}
CollisionFlag = {TERRAIN = 1, STATIC_OBJECT = 2, BUILDING = 4, VEHICLE = 8, DYNAMIC_OBJECT = 16, TREE = 32, ROAD = 64, PLAYER = 128} Farm = {PERMISSION = {}} Placeable = {SELL_AND_DELETE = 1} g_terrainNode = {}
MathUtil.getYRotationFromDirection = function(x, z) return math.atan2(x, z) end function getHasTrigger(n) return n.isTrigger == true end function getParent(n) return n.parent end function getTerrainHeightAtWorldPos() return 0 end
local walls, floorY = {}, {} function setTranslation(n, x, y, z) local p = n.parent or {x = 0, y = 0, z = 0} n.x, n.y, n.z = p.x + x, p.y + y, p.z + z end
function raycastAll(x, y, z, dx, dy, dz, d, name, target) if dy == -1 then local h = floorY[1] and floorY[1](x, z) if h then target[name](target, {}, x, h, z, 1, 0, 1, 0) end return end for _, w in ipairs(walls) do if w.sight then target[name](target, w) end end end
function overlapBox(x, y, z, _, _, _, ex, ey, ez, name, target) for _, w in ipairs(walls) do if math.abs(w.x - x) < ex and math.abs(w.y - y) < ey and math.abs(w.z - z) < ez and not target[name](target, w) then return end end end
load("scripts/ADS_Config.lua") load("scripts/items/ADS_WallMount.lua") if ADS_WallMount.requestDismantle == nil then assert(not D.installHooks()) return end load("scripts/events/ADS_DismantleEvent.lua")
local W, EV = ADS_WallMount, ADS_DismantleEvent
ADS_Utils, ADS_Hud = {isHeadlessServer = function() return false end}, {setHandActivity = function() end, clearHandActivity = function() end} ADS_ServicePointHud = {playDenied = function() denied = denied + 1 end}
ADS_PlayerWorkshop = {isImpactWrench = function(t) return t ~= nil and t.isWrench == true end, startMountWork = function() sounds[#sounds + 1] = "start" return true end, stopMountWork = function() end, playMountCompleted = function(i) sounds[#sounds + 1] = i and "in" or "out" end}
ADS_PowerOutlet = {getHeldOutlet = function() end, isInReach = function(_, player, node, reach) local a, b = player.rootNode, node return (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 + (a.z - b.z) ^ 2 <= reach ^ 2 end} ADS_MainsCord = {getHeld = function() end}
g_currentMission.getHasPlayerPermission = function() return mayNot ~= true end g_currentMission.showBlinkingWarning = function(_, text) warnings[#warnings + 1] = text end
StoreItemUtil = {getSizeValues = function(name) return name == "plant" and {width = 3.08, length = 0.92, height = 3.33} or name == "wall" and {width = 1.2, length = 0.8, height = 1} or {width = 1.46, length = 1.46, height = 2.58} end}
g_storeManager = {getItemByXMLFilename = function(_, name) return {xmlFilename = name, configurations = {}} end}
local made, order, hold = nil, nil, nil VehicleLoadingData = {new = function() return setmetatable({setPosition = function(s, x, y, z) s.x, s.y, s.z = x, y, z end, setRotation = function(s, _, yaw) s.yaw = yaw end, setStoreItem = function(s, i) s.item = i end, setIsRegistered = function(s, v) assert(v == false) s.unregistered = true end, setIsSaved = function(s, v) assert(v == false) s.unsaved = true end,
    load = function(s, callback, target, args) order = s made = newHolder("transport", 8, s.x, s.z) made.isRegistered, made.isVehicleSaved, made.isAddedToPhysics = false, false, true made.removeFromPhysics = function(v) v.isAddedToPhysics = false end
        made.addToPhysics = function(v) assert(args.unit.isDeleted, "both solid in one place") v.isAddedToPhysics = true end if s.item.xmlFilename == "wall" then made[H.SPEC] = nil end
        if s.item.xmlFilename == "plant" then made[H.SPEC] = nil made[T.SPEC] = {capacity = 946} T.setState(made, {fuel = 0, charge = 0, isOn = false}) end
        local function go() callback(target, {made}, 1, args) end if hold then hold = go else go() end end}, {__index = function() return function() end end}) end}
local player = newObject(0, 2) player.isControlled = true g_localPlayer = player local wrench = {isWrench = true} player.getHeldHandTool = function(s) return s.held end player.getAreHandsHoldingObject = function() return false end
local function ready(unit, pallet, box) local data = unit[PlaceableBatteryStorage.SPEC] or unit[PowerInverter.SPEC] or unit[StoragePowerPlant.SPEC] or unit[PowerMonitor.SPEC] data.pallet, data.boxes = pallet, {box} unit.getIsSynchronized, unit.getSellAction, unit.onSell = function() return true end, function() return 1 end, function(u) u.sold = true end
    unit.propertyState, unit.isServer = 1, true unit.delete = function(u, now) assert(now == true) u.isDeleted = true end return unit end
local function cabinet(x) local u = ready(newUnit(8, x or 0, 0), "cabinet", {min = {-0.65, 0, -0.65}, max = {0.65, 2.3, 0.65}}) fill(u, 31, 700) return u end
local function run(ms) for _ = 1, ms / 50 do g_time = g_time + 50 D.update(50) W.update(50) end end
assert(D.installHooks())

-- Offered only with the wrench, in front, in reach, on the own farm
local unit = cabinet() unit.price, unit.age = 15000, 9 run(1000) assert(W.instances[unit], "not in ADS's list")
local function offered(u) return W.getDismantleNode(u or unit, player) ~= nil end
assert(not offered()) player.held = {} assert(not offered(), "with another tool") player.held = wrench assert(offered()) player.rootNode.z = -2 assert(not offered(), "through the back") player.rootNode.z = 9 assert(not offered()) player.rootNode.z = 2 player.farmId = 2 assert(not offered()) player.farmId = 1
-- Nothing without a click; put away or walked off: stops, nothing is lost
assert(W.requestDismantle(unit, player)) assert(sounds[1] == "start" and unit.psaIsBeingPacked) assert(not W.requestDismantle(unit, player), "already at it") run(500) player.held = nil run(3000) assert(made == nil and not unit.isDeleted and not unit.psaIsBeingPacked and #warnings == 0) player.held = wrench
W.requestDismantle(unit, player) run(500) player.rootNode.z = 20 run(3000) assert(made == nil and not unit.isDeleted and W.getActiveDismantle() == nil) player.rootNode.z = 2
-- Done: in the same place, everything in it
local set = unit.powerStorage.settings set.gridMode, set.reserve, set.isOff = 2, 30, true unit.powerStorage.care.level, unit.powerStorage.care.clogging, unit.powerStorage.slots[3] = 0.6, 0.3, nil
assert(W.requestDismantle(unit, player)) run(2400) assert(made == nil) run(300) assert(made and unit.isDeleted and unit.sold and sounds[#sounds] == "out" and #warnings == 0)
near(order.x, 0) near(order.z, 0) near(order.y, 0.03) assert(order.unregistered and order.unsaved and made.isRegistered and made.isVehicleSaved and made.isAddedToPhysics and made.price == 15000 and made.age == 9)
local spec = made[H.SPEC] assert(spec.slots[1].charge == 31 and spec.slots[1].throughput == 700 and spec.slots[3] == nil and spec.slots[8] and spec.settings.gridMode == 2 and spec.settings.reserve == 30 and spec.settings.isOff) near(spec.care.level, 0.6) near(spec.care.clogging, 0.3)
assert(not P.getUnits()[unit] and W.instances[unit] == nil) run(600) assert(W.instances[unit] == nil)
-- The pallet is wider than the cabinet. A wall close by: in front of it; no room there either: refused, with ADS's message
unit, made = cabinet(10) player.rootNode.x = 10 run(600) walls = {{x = 10.7, y = 1, z = 0}} W.requestDismantle(unit, player) run(2700) assert(made and unit.isDeleted) near(order.z, 0.65 + 0.18 + 0.73)
unit, made = cabinet(20) player.rootNode.x = 20 run(600) walls = {{x = 20.7, y = 1, z = 0}, {x = 20, y = 1, z = 1.5}, {x = 21.5, y = 1, z = 1.5}, {x = 18.5, y = 1, z = 1.5}} assert(not W.requestDismantle(unit, player) and warnings[1] == "ads_wallMount_packBlocked" and denied == 1 and not unit.isDeleted and not unit.psaIsBeingPacked)
-- Something is in the way once it is loaded; a pack is being taken; no right to sell; something in between
walls = {} hold = true W.requestDismantle(unit, player) run(2700) walls = {{x = 20.7, y = 1, z = 0}} hold() hold = nil assert(made.isDeleted and not unit.isDeleted and #warnings == 2 and not unit.psaIsBeingPacked and unit.powerStorage.slots[1].charge == 31) walls = {}
unit.psaTakePending = true assert(not W.requestDismantle(unit, player)) unit.psaTakePending = nil mayNot = true assert(not W.requestDismantle(unit, player)) mayNot = nil walls = {{x = 99, y = 0, z = 0, sight = true}} assert(not W.requestDismantle(unit, player)) walls = {}
-- Sold elsewhere while it runs
W.requestDismantle(unit, player) run(500) unit.isDeleted = true made = nil run(3000) assert(made == nil and W.instances[unit] == nil)
-- An inverter on the wall: down on the floor in front
local wall = ready(newInverter(30, 0), "wall", {min = {-0.5, -0.3, 0}, max = {0.5, 0.3, 0.3}}) wall.adsWallMount, wall.rootNode.y = {}, 1.4 player.rootNode.x = 30 floorY[1] = function() return 0.1 end P.addInverter(wall) run(600) assert(offered(wall)) assert(W.requestDismantle(wall, player)) run(2700) assert(wall.isDeleted) near(order.y, 0.13) near(order.z, 0.3 + 0.18 + 0.4)
wall = ready(newInverter(40, 0), "wall", {min = {-0.5, -0.3, 0}, max = {0.5, 0.3, 0.3}}) wall.adsWallMount, wall.rootNode.y = {}, 1.4 player.rootNode.x = 40 P.addInverter(wall) run(600) floorY[1] = function(x, z) return z > 0.9 and 0.35 or 0 end assert(not W.requestDismantle(wall, player), "on a step") floorY[1] = nil
-- So does a power monitor
local screen = newObject(45, 0) screen[PowerMonitor.SPEC] = {} ready(screen, "wall", {min = {-0.2, -0.3, 0}, max = {0.2, 0.3, 0.1}}) screen.adsWallMount, screen.rootNode.y, screen.price = {}, 1.6, 300 PowerMonitor.getMonitors()[screen] = true player.rootNode.x, made = 45, nil run(600) assert(offered(screen))
assert(W.requestDismantle(screen, player)) run(2700) assert(made and screen.isDeleted and made.price == 300 and PowerMonitor.getMonitors()[screen] == nil) near(order.z, 0.1 + 0.18 + 0.4)
-- The generator: asked first when something is in it
local state, plant = {fuel = 200, charge = 40, isOn = true, mode = 1}, newObject(50, 0) plant[StoragePowerPlant.SPEC] = {} ready(plant, "plant", {min = {-1.5, 0, -0.5}, max = {1.5, 3.3, 0.5}}) StoragePowerPlant.getState = function() return state, 946 end StoragePowerPlant.getPlants = function() return plant.isDeleted and {} or {[plant] = true} end StoragePowerPlant.retire = function() end
player.rootNode.x = 50 made = nil YesNoDialog = {show = function(callback, target, text) asked = function(yes) callback(target, yes) end assert(text:find("psa_reset_loses")) end} run(600) W.requestDismantle(plant, player) assert(asked and not plant.psaIsBeingPacked) asked(false) run(3000) assert(made == nil and not plant.isDeleted)
W.requestDismantle(plant, player) asked(true) run(2700) assert(plant.isDeleted) local s = T.getState(made) assert(s.fuel == 0 and s.charge == 0 and s.mode == 1 and s.isOn)
plant.isDeleted, state, asked = false, {fuel = 0, charge = 0, isOn = false}, nil run(600) W.requestDismantle(plant, player) assert(asked == nil and plant.psaIsBeingPacked)
D.reset() W.reset()
-- A client only asks; the server works for the player behind the connection
unit = cabinet(60) player.rootNode.x, made = 60, nil run(600) local wire, server = nil, g_server EV.sendRequest = function(item) wire = item end g_server = nil assert(W.requestDismantle(unit, player) and wire == unit and not unit.psaIsBeingPacked) g_server = server
local connection, sent = {}, {} g_currentMission.playerSystem = {getPlayerByConnection = function(_, c) return c == connection and player or nil end} connection.sendEvent = function(_, e) sent[#sent + 1] = e.status end
assert(W.requestDismantle(unit, player, connection)) run(2700) assert(unit.isDeleted and made.isRegistered and sent[1] == EV.STARTED and sent[2] == EV.DONE)
-- Both categories exist before the game's items are read, once
local list, tabs = {PALLETS = {type = "OBJECT"}, ADSVEHICLEMAINTENANCE = {}}, {} StoreManager = {loadItemsFromXML = function() assert(list.PSAPOWER and tabs.PSAPOWER) end} Utils.prependedFunction = function(old, new) return function(...) new(...) return old(...) end end Platform = {hasContruction = true} local num = 0
local manager = {getCategoryByName = function(_, n) return list[n:upper()] end, addCategory = function(_, n, title, image, kind, dir, after) num = num + 1 list[n:upper()] = {} local f = io.open(ROOT .. image) assert(f and title == "psa_category" and kind == "OBJECT" and after == "adsVehicleMaintenance") f:close() return true end,
    getConstructionCategoryByName = function(_, n) return tabs[n:upper()] end, addConstructionCategory = function(_, n) num = num + 1 tabs[n:upper()] = {} end, addConstructionTab = function(_, c, n) assert(tabs[c:upper()] and n == "psaPower") end}
PowerCategory.installHooks() StoreManager.loadItemsFromXML(manager) StoreManager.loadItemsFromXML(manager) assert(num == 2)
