-- The inverter: who is connected, hanging it on a wall with ADS's own wall rules, and back to the shop
local P, I, D, C = PowerStorage, PowerInverter, StorageDelivery, PowerStorage.CONFIG
local settled = 0 PowerGrid.settleAll = function() settled = settled + 1 end
local function charge(u) return (P.getListTotals({u})) end
local function count(x, z, farm) return #P.getPlaceAt(farm or 1, x, z).near end
-- No inverter, no supply. The storage itself is still there.
local a = newUnit(6, 0) fill(a, 40) near(P.getAvailable(1, 0, 0), 0) near(P.draw(1, 0, 0, 5), 0) assert(not P.getHasInverter(1, 0, 0)) near(P.store(1, 6), 6) fill(a, 40)
-- Both sides of the edge, for the consumer and for the storage
local one = newInverter(100) assert(I.getRange(one) == 100 and settled == 1 and count(0, 0) == 1 and count(200, 0) == 1 and count(200.1, 0) == 0 and P.getHasInverter(1, 0, 0) and not P.getHasInverter(1, -0.1, 0))
moveTo(a, -0.1) assert(count(100, 0) == 0 and P.getHasInverter(1, 100, 0)) moveTo(a, 0)
-- Consumer and storage at different inverters: not on site, and nothing there can charge it, but it supplies
local two = newInverter(300) assert(count(390, 0) == 0 and count(200, 0) == 1 and #P.getPlaceAt(1, 390, 0).charging == 0 and P.getFarmUnits(1, 390, 0)[1] == a)
-- Overlapping inverters: no unit and no kWh twice
moveTo(two, 90) local b = newUnit(6, 190) fill(b, 40) assert(count(95, 0) == 2) near(P.getAvailable(1, 95, 0), 480) near(P.draw(1, 95, 0, 48), 48) near(charge(a) + charge(b), 432) near(charge(a), 216)
-- One list for the same combination of inverters, however many ask
assert(P.getFarmUnits(1, 95, 0) == P.getFarmUnits(1, 96, 1))
-- Switched off, other farm, deleted without a word, given away
a.powerStorage.settings.isOff = true P.invalidate() assert(count(95, 0) == 1 and #P.getUnitsOn(1) == 1) StorageSettings.change(a.powerStorage.settings, 1) assert(count(95, 0) == 2)
assert(count(95, 0, 2) == 0) local theirs = newUnit(6, 95, 0, 2) assert(count(95, 0, 2) == 0 and count(95, 0) == 2) newInverter(95, 0, 2) assert(count(95, 0, 2) == 1) P.removeUnit(theirs)
b.isDeleted = true assert(count(95, 0) == 1) b.isDeleted = nil P.invalidate() b.farmId = 2 assert(count(95, 0) == 1) b.farmId = 1 P.invalidate()
-- Lights
g_cameraManager = {getActiveCamera = function() return {x = 100, y = 0, z = 0} end}
local lamps = one[I.SPEC].lamps local function lit() g_time = g_time + 1000 I.update() local n for k, node in pairs(lamps) do if node.isVisible then assert(n == nil) n = k end end return n end
assert(lit() == "lampRun") fill(a, 0) fill(b, 0) assert(lit() == "lampGrid") a.powerStorage.settings.isOff, b.powerStorage.settings.isOff = true, true P.invalidate() assert(lit() == "lampFault")
a.powerStorage.settings.isOff, b.powerStorage.settings.isOff = false, false P.invalidate() fill(a, 40) assert(lit() == "lampRun")
local n = 0 local setVis = setVisibility setVisibility = function(...) n = n + 1 setVis(...) end lit() I.update() assert(n == 0) setVisibility = setVis
-- Info
local info = {} I.updateInfo(one, function() end, info) assert(#info == 2 and info[1].title == "psa_inverter_range" and info[1].text == "100 m" and info[2].text == "2, 240 / 600 kWh")
local lines = {} PlaceableBatteryStorage.addNetworkLine(function(k, v) lines[k] = v end, a) assert(lines.psa_info_network) lines = {} moveTo(a, -500) PlaceableBatteryStorage.addNetworkLine(function(k, v) lines[k] = v end, a) assert(lines.psa_info_inverter and not lines.psa_info_network) moveTo(a, 0)
-- Sold or packed while in use: what ran until then is settled first
settled = 0 I.remove(one) assert(settled == 1) I.remove(one) assert(settled == 1) I.remove(two) assert(count(95, 0) == 0)

-- A world of boxes: a wall along x at z = 0 with a door gap, seen from +z, and the floor
local solids = {} CollisionFlag = {TERRAIN = 1, STATIC_OBJECT = 2, BUILDING = 4, VEHICLE = 8, DYNAMIC_OBJECT = 16, TREE = 32, ROAD = 64} RigidBodyType = {STATIC = 1, DYNAMIC = 2}
local function solid(x1, y1, z1, x2, y2, z2, group, owner) local s = {low = {x1, y1, z1}, high = {x2, y2, z2}, group = group, owner = owner} table.insert(solids, s) return s end
function getHasTrigger() return false end function getParent(node) return node.owner and node.owner.rootNode or nil end function getRigidBodyType(node) return node.group < 8 and 1 or 2 end function getCollisionFilterGroup(node) return node.group end
bit32 = {btest = function(x, y) return bitAND(x, y) ~= 0 end} g_terrainNode = solid(-99, -9, -99, 99, 0, 99, 1) function getTerrainHeightAtWorldPos() return 0 end
function raycastAll(x, y, z, dx, dy, dz, reach, name, target, mask)
    local p, d = {x, y, z}, {dx, dy, dz}
    for _, s in ipairs(solids) do if bitAND(s.group, mask) ~= 0 then
        local t0, t1, axis = -math.huge, math.huge, 1
        for i = 1, 3 do if math.abs(d[i]) < 1e-9 then if p[i] < s.low[i] or p[i] > s.high[i] then t1 = -math.huge end
            else local m, k = (s.low[i] - p[i]) / d[i], (s.high[i] - p[i]) / d[i] if m > k then m, k = k, m end if m > t0 then t0, axis = m, i end t1 = math.min(t1, k) end end
        if t0 >= 0 and t0 <= t1 and t0 <= reach then local normal = {0, 0, 0} normal[axis] = d[axis] > 0 and -1 or 1
            if target[name](target, s, x + dx * t0, y + dy * t0, z + dz * t0, t0, unpack(normal)) == false then return end end end end end
function overlapBox(x, y, z, _, yaw, _, ex, ey, ez, name, target, mask) if math.abs(math.sin(yaw)) > 0.5 then ex, ez = ez, ex end
    for _, s in ipairs(solids) do if bitAND(s.group, mask) ~= 0 and x - ex < s.high[1] and x + ex > s.low[1] and y - ey < s.high[2] and y + ey > s.low[2] and z - ez < s.high[3] and z + ez > s.low[3] then
        if target[name](target, s) == false then return end end end end
MathUtil.getYRotationFromDirection = function(dx, dz) return math.atan2(dx, dz) end PlaceablePlacement, PlaceableInfoTrigger, MountableObject, Farm = {}, {}, {MOUNT_TYPE_NONE = 0}, {PERMISSION = {}}
ADS_Config = {HEATER_DELIVERY = {PACKAGE_REACH_M = 3.5, PLAYER_REACH_M = 5, WALL_REACH_FROM_PACKAGE_M = 6, PLAYER_EYE_HEIGHT_M = 1.55}} ADS.ADS_Config = ADS_Config
assert(loadfile(ADS_DIR .. "scripts/items/ADS_WallMount.lua"))() ADS.ADS_WallMount = ADS_WallMount
local land = true g_currentMission.accessHandler.canFarmAccessLand = function() return land end FarmlandManager = FarmlandManager or {NO_OWNER_FARM_ID = 0} g_farmlandManager = {getIsOwnedByFarmAtWorldPosition = function() return land end, getFarmlandIdAtWorldPosition = function() return 1 end, getFarmlandOwner = function() return land and 1 or 0 end} g_currentMission.getNodeObject = function(_, node) return node.owner end g_currentMission.getHasPlayerPermission = function() return true end
g_currentMission.showBlinkingWarning = function() end
local wall = solid(-5, 0, -0.2, 2, 4, 0, 4) local wallRight = solid(3, 0, -0.2, 9, 4, 0, 4)
local pallet, player
local function deliver() pallet = newObject(0, 2) pallet.size, pallet.price, pallet.isAddedToPhysics, pallet.age = {width = 1.3, length = 0.8, height = 0.84}, 5000, true, 7
    pallet.getIsSynchronized, pallet.getLastSpeed = function() return true end, function() return 0 end pallet["spec_PSA.storageDelivery"] = {node = {}, placeable = "inverter.xml", isOnWall = true} pallet.adsHeaterDelivery = {} end
player = newObject(0, 3.2) player.getIsInVehicle = function() return false end player.getHeldHandTool = function() end player.getAreHandsHoldingObject = function() return false end g_localPlayer = player local work = useWrench(player)
PlaceableLoadingData = {new = function() return setmetatable({load = function(self, callback, target, args)
    local inverter = newInverter(0, -500) I.remove(inverter) inverter.isRegistered = false inverter.setPose = function(s, x, y, z, _, yaw) s.rootNode.x, s.rootNode.y, s.rootNode.z, s.yaw = x, y, z, yaw end
    inverter.finalizePlacement = function(s) I.onFinalizePlacement(s) solid(s.rootNode.x - 0.575, s.rootNode.y - 0.3, 0, s.rootNode.x + 0.575, s.rootNode.y + 0.3, 0.3, 4, s) end
    D[1] = inverter callback(target, inverter, 1, args) end}, {__index = function() return function() end end}) end}
local function hang(x, y, yaw, from, z) if from then player.rootNode.x, player.rootNode.z = from[1], from[2] end D[1] = nil D.installServer(pallet, player, x, y, z or 0.001, yaw or 0, nil) work()
    local item = D[1] player.rootNode.x, player.rootNode.z = 0, 3.2 return item ~= nil and P.getInverters()[item] == true and item or nil end
deliver() assert(hang(10, 1.5) == nil and hang(0, 0.2) == nil and hang(1.8, 1.5) == nil and hang(2.5, 1.5) == nil, "too far, too low, over the edge, in the door")
land = false assert(hang(0, 1.5) == nil) land = true assert(hang(0, 1.5, math.pi) == nil and hang(0, 4.5) == nil, "from behind, above the wall")
assert(hang(0, 1.5, 0, {0, -3}) == nil, "through the wall") player.farmId = 2 assert(hang(0, 1.5) == nil) player.farmId = 1
local shelf = solid(-1, 1, 0, 1, 1.4, 0.4, 16) assert(hang(0, 1.5) == nil, "something in the way") table.remove(solids)
assert(not pallet.isDeleted and P.getHasInverter(1, 0, 0) == false)
local hung = hang(0, 1.5) assert(hung and pallet.isDeleted and pallet.isVehicleSaved == false and hung.price == 5000 and hung.age == 7 and hung.isRegistered)
near(hung.rootNode.z, 0.001) near(hung.rootNode.y, 1.5) near(hung.yaw, 0) assert(count(0, 0) == 1 and hung.adsWallMount ~= nil)
-- Outside: boards that stick out up to 4 cm, on the most prominent one. Not over a post that sticks out 20 cm, nor half in the air
local flat = #solids for i = 0, 13 do solid(4 + i * 0.23, 0, 0, 4.12 + i * 0.23, 4, i % 2 == 0 and 0.04 or 0.025, 2) end local boarded = #solids
for _, x in ipairs({5.2, 5.3, 5.4, 5.5}) do deliver() pallet.rootNode.x = 5 local boards = hang(x, 1.5, 0, {5, 3.2}, 0.041) assert(boards and pallet.isDeleted, x) local z = boards.rootNode.z assert(z > 0.02 and z < 0.043, z) near(boards.yaw, 0, 0.03) I.remove(boards) assert(#solids == boarded + 1) table.remove(solids) end
deliver() pallet.rootNode.x = 5 solid(5.3, 0, 0, 5.45, 4, 0.2, 2) assert(hang(5.4, 1.5, 0, {5, 3.2}, 0.041) == nil and hang(5.4, 1.5, 0, {5, 3.2}, 0.201) == nil, "post") while #solids > flat do table.remove(solids) end
deliver() assert(hang(2.5, 1.5) == nil and hang(1.8, 1.5) == nil, "door gap")
-- Not onto or into another one, beside it is fine
deliver() assert(hang(0.3, 1.5) == nil and hang(0, 1.5) == nil) local beside = hang(-1.3, 1.5) assert(beside and count(0, 0) == 1)
local screen = newObject(-1.2, 0) screen.rootNode.y = 1.9 I.remove(beside) table.remove(solids) deliver() PowerMonitor.getMonitors()[screen] = true assert(hang(-1.3, 1.5) == nil, "onto a power monitor") PowerMonitor.getMonitors()[screen] = nil beside = hang(-1.3, 1.5) assert(beside)
-- This version of ADS without the functions: nothing happens
deliver() ADS.ADS_WallMount = nil assert(hang(0, 3) == nil and #errors == 0) ADS.ADS_WallMount = ADS_WallMount
-- Still on its pallet it connects nothing, and it is listed; back to the shop it is a pallet again
I.remove(beside) I.remove(hung) assert(count(0, 0) == 0) P.addInverter(hung)
ADS.ADS_Inventory = {CATEGORY = {TOOLS = "tools"}, LOCATION = {GROUND = "ground"}, classifyVehicle = function() end, getLocationInfo = function() end, formatLocationText = function() return "" end, canTeleport = function() return true end, canSell = function() end,
    getSellQuote = function() return "ads" end, getItemIcon = function() end, collectItems = function() return {tools = {{object = pallet, name = "z"}}} end, resetToolToStoreServer = function() return "ads" end, sellItemServer = function(o) o:delete() return true end}
g_modManager = {getModByName = function() return {modDir = ""} end} assert(StorageInventory.installHooks()) local inventory = ADS.ADS_Inventory
assert(inventory.classifyVehicle(pallet) == "tools" and inventory.canTeleport(pallet, 1)) pallet.getSellPrice = function() return 4000 end assert(inventory.getSellQuote(pallet).payout == 4000)
local items = inventory.collectItems(1, player).tools local found for _, e in ipairs(items) do if e.object == hung then found = e end end assert(found and found.canSell and found.contents == nil and #items == 4)
local packed VehicleLoadingData = {new = function() return setmetatable({setLoadingPlace = function() return true end, load = function(_, callback, target, args) packed = newObject() callback(target, {packed}, 1, args) end}, {__index = function() return function() end end}) end}
assert(inventory.resetToolToStoreServer(hung, 1) and hung.isDeleted and hung.sold and packed.price == 5000 and packed.age == 7 and P.getInverters()[hung] == nil)
local again = newInverter(0) again.price = 5000 assert(count(0, 0) == 1 and inventory.sellItemServer(again) and again.isDeleted and count(0, 0) == 0)
-- Aiming: the preview follows the wall, says so when there is none, and confirms
g_time = 0 local poses = {} g_i3DManager = {loadSharedI3DFile = function() return {children = {{}, {}}}, 1 end, releaseSharedI3DFile = function() end} g_gui = {getIsGuiVisible = function() return false end}
function delete() end ClassIds = {SHAPE = 1} function getHasClassId() return false end function getNumOfChildren() return 0 end function getChildAt(n, i) return n.children[i + 1] end function getMaterial() return 1 end g_inputBinding = {setActionEventActive = function() end}
local look = {0, 1.55, 3.2, 0, 0, -1} player.targeter = {getLastLookRay = function() return unpack(look) end} pallet.getFullName = function() return "inverter" end
local load = PlaceableLoadingData.new PlaceableLoadingData.new = function() local data = load() local orig = rawget(data, "load") data.load = function(self, cb, target, args) orig(self, function(t, p, s, x) p.setPreviewPosition = function(_, x1, y1, z1, _, yaw) poses[#poses + 1] = {x1, y1, z1, yaw} end cb(t, p, s, x) end, target, args) end return data end
table.remove(solids) table.remove(solids) assert(D.start(pallet) and D.isActive()) D.update() near(poses[#poses][3], 0.001) near(poses[#poses][2], 1.55) near(poses[#poses][4], 0)
look = {0, 1.55, 3.2, 0, 1, 0} g_time = 100 D.update() assert(not D.confirm()) look = {0.4, 1.7, 3.2, 0, 0, -1} g_time = 200 D.update() assert(D.confirm()) work() assert(pallet.isDeleted and not D.isActive()) near(D[1].rootNode.x, 0.4) near(D[1].rootNode.y, 1.7)
assert(#errors == 0, errors[1])
-- Two sizes: both supply from cabinets and skids. The small one charges cabinets, the large one skids as well, also for a small one in its range
P.reset() local box, skid, S = newUnit(6, 0), newUnit(40, 10), StorageControls local function lists(x) return #P.getFarmUnits(1, x or 0, 0) end local function charging(x) return #P.getPlaceAt(1, x or 0, 0).charging end
local small = newInverter(0, 0, 1, 6) assert(lists() == 2 and charging() == 1 and P.getPlaceAt(1, 0, 0).charging[1] == box) local units, tooLarge = P.getInverterUnits(small) assert(#units == 2 and tooLarge == 1)
fill(box, 0) fill(skid, 50) near(P.getAvailable(1, 0, 0), 2000) near(P.draw(1, 0, 0, 5), 5) assert(lit == nil or P.getHasInverter(1, 0, 0, 6) and not P.getHasInverter(1, 0, 0, 40))
box.isDeleted = true P.invalidate() assert(lists() == 1 and charging() == 0) local out = {} I.updateInfo(small, function() end, out) assert(#out >= 1)
box.isDeleted = nil P.invalidate() local big = newInverter(0, 0, 1, 40) assert(lists() == 2 and charging() == 2 and #P.getInverterUnits(big) == 2 and #P.getInverterUnits(small) == 2)
fill(box, 50) fill(skid, 50) near(P.getAvailable(1, 0, 0), 2300) I.remove(small) assert(lists() == 2) I.remove(big) assert(lists() == 0 and charging() == 0)
-- Small one near the consumer, large one near the skid but too far away: the skid supplies, but can't be charged. Overlapping: it can
small = newInverter(0, 0, 1, 6) big = newInverter(-150, 0, 1, 40) moveTo(skid, -60) assert(lists() == 2 and charging() == 1 and lists(-90) == 2 and charging(-90) == 2) moveTo(big, -100) assert(lists() == 2 and charging() == 2)
-- Productions reach the skid with no inverter at all
I.remove(small) I.remove(big) fill(skid, 0) fill(box, 50) near(P.store(1, 100), 100) near(charge(skid), 100)
