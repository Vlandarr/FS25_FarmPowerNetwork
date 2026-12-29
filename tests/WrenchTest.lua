-- Installing with the impact wrench (ADS builds since 2026-12-28 13:43) or empty hands (older ones), with the
-- real marker, wall and work functions of ADS. Which it is comes from the ADS in ADS_DIR.
local D, C, P = StorageDelivery, StorageControls, PowerStorage
_G["FS25_AdvancedDamageSystem"] = _G ADS = _G
local function load(name) return assert(loadfile(ADS_DIR .. name))() end
local function any() return setmetatable({}, {__index = function() return function() end end}) end
local warnings, denied, sounds = {}, 0, {}
CollisionFlag = {TERRAIN = 1, STATIC_OBJECT = 2, BUILDING = 4, VEHICLE = 8, DYNAMIC_OBJECT = 16, TREE = 32, ROAD = 64, PLAYER = 128} RigidBodyType = {STATIC = 1, DYNAMIC = 2}
MountableObject, Farm = {MOUNT_TYPE_NONE = 0}, {PERMISSION = {}} PlaceablePlacement, PlaceableInfoTrigger, SpecializationUtil = {}, {}, any()
MathUtil.getYRotationFromDirection = function(x, z) return math.atan2(x, z) end math.clamp = function(v, a, b) return math.max(a, math.min(v, b)) end
MathUtil.normalizeRotationForShortestPath = function(v) return v end MathUtil.round = function(v) return math.floor(v + 0.5) end
GuiUtils, Overlay, I3DUtil, StoreItemUtil, TerrainDeformation = any(), any(), any(), any(), {STATE_SUCCESS = 0} g_inputBinding, g_i3DManager = any(), any()
bit32 = {btest = function(a, b) return bitAND(a, b) ~= 0 end} g_terrainNode = {} HandToolHands = {onDraw = function() end}
g_i3DManager = {loadSharedI3DFile = function() return {children = {{}, {}}}, 1 end, releaseSharedI3DFile = function() end}
function delete() end ClassIds = {SHAPE = 1} function getHasClassId() return false end function getNumOfChildren() return 0 end function getChildAt(n, i) return n.children[i + 1] end function getMaterial() return 1 end
function getHasTrigger() return false end function getParent(node) return node.parent end function getTerrainHeightAtWorldPos() return 0 end
function raycastAll(x, y, z, dx, dy, dz, reach, name, target) local t = dy < 0 and -y / dy or 1e9 if t <= reach then target[name](target, g_terrainNode, x + dx * t, 0, z + dz * t, t, 0, 1, 0) end end
function overlapBox() end g_farmlandManager = {getIsOwnedByFarmAtWorldPosition = function() return true end}
load("scripts/ADS_Config.lua") load("scripts/items/ADS_WallMount.lua") load("scripts/items/ADS_HeaterDelivery.lua")
local isNew = ADS_WallMount.startInstallation ~= nil
ADS_Config.HUD = ADS_Config.HUD or {} ADS_Config.HUD.SHOW_SERVICE_POINTS = true
if isNew then load("scripts/events/ADS_DismantleEvent.lua") end
ADS_Utils = {isHeadlessServer = function() return false end} ADS_Hud = any() ADS_Canisters = any() ADS_Canisters.HAND_TOOL_SPEC_NAME = "spec_canister"
ADS_PlayerWorkshop = {isImpactWrench = function(tool) return tool ~= nil and tool.isWrench == true end, startMountWork = function() sounds[#sounds + 1] = "start" return true end,
    stopMountWork = function() sounds[#sounds + 1] = "stop" end, playMountCompleted = function(isInstalled) sounds[#sounds + 1] = isInstalled and "done" or "removed" end}
load("gui/hud/ADS_ServicePointHud.lua") local hud = ADS_ServicePointHud hud.playDenied = function() denied = denied + 1 end
local marks = {} hud.draw = function() end hud.drawStationMarker = function(_, _, isAimed, icon, text) marks[#marks + 1] = {isAimed = isAimed, icon = icon, text = text} end

local player, packages = newObject(0, 3), {} g_localPlayer = player player.isControlled, player.held = true, nil
player.getIsInVehicle, player.getAreHandsHoldingObject = function() return false end, function() return false end player.getHeldHandTool = function(self) return self.held end
player.targeter = {getLastLookRay = function() return 0, 1.6, 3, 0, -0.6, -0.8 end}
g_currentMission.getHasPlayerPermission, g_currentMission.showBlinkingWarning = function() return true end, function(_, text) warnings[#warnings + 1] = text end
g_currentMission.getNodeObject = function(_, node) return node.object end g_gui = {getIsGuiVisible = function() return false end}
g_cameraManager = {getActiveCamera = function() return {x = 0, y = 1.6, z = 6} end}
overlapSphere = function(_, _, _, _, name, target) for _, p in ipairs(packages) do if not p.isDeleted then target[name](target, p.node) end end end
function project() return 0.5, 0.5 - 0.039 * 1.25, 0.5 end      -- ADS draws the marker of a box a bit above its point
SPEC = "spec_PSA.storageDelivery" local PlaceableSpec = {}
local function deliver() local v = newObject(0, 1.5) v.size, v.price, v.age, v.isAddedToPhysics = {width = 1, length = 1, height = 2}, 15000, 7, true v.i3dMappings, v.baseDirectory = {}, ""
    v.getIsSynchronized, v.getLastSpeed, v.getFullName = function() return true end, function() return 0 end, function() return "Cabinet" end v.node = {x = 0, y = 1, z = 1.5, object = v} v.rootNode.object = v
    v.xmlFile = Xml.new({["vehicle.storageDelivery#mountPoint"] = v.node, ["vehicle.storageDelivery#placeable"] = "cabinet.xml"}) v[SPEC] = {} D.onLoad(v) packages = {v} return v end
local built, loads, hold = nil, 0, false PlaceableLoadingData = {new = function() return setmetatable({load = function(self, callback, target, args)
    local unit = newUnit(8, 0, -50) unit.isRegistered = false unit[PlaceableBatteryStorage.SPEC].boxes = {{min = {-0.5, 0, -0.5}, max = {0.5, 2, 0.5}}} unit.spec_placement = {testAreas = {}} unit.getPlacementOverlapMask = function() return 1 end
    unit.setPose = function(s, x, y, z) s.rootNode.x, s.rootNode.y, s.rootNode.z = x, y, z end unit.setPreviewPosition = unit.setPose unit.finalizePlacement = function() end unit.applyDeformation = function(_, _, cb) cb(0) end
    if args.box ~= nil then built, loads = unit, loads + 1 end if hold then hold = function() callback(target, unit, 1, args) end return end callback(target, unit, 1, args) end},
    {__index = function() return function() end end}) end}
C.installHooks() assert(D.installHooks()) for _, name in ipairs({"getWorldControlFocus", "activateWorldControl"}) do assert(hud[name]) end
local function look(held) player.held = held g_time = g_time + 1000 hud.updatePickupPoints(player) local point = hud.getWorldControlFocus(player, true) marks = {} hud.draw() return point end
local wrench, other = {isWrench = true, getCarryingPlayer = function() return player end}, {} local right, wrong = isNew and wrench or nil, not isNew and wrench or nil

-- The marker: there with what this ADS works with, not with anything else. Without the wrench it says what is needed.
local pallet = deliver() local point = assert(look(right), "no marker") assert(point.placement == ADS_HeaterDelivery and point.label == "psa_delivery_install" and point.item == pallet and #marks == 0)
for _, held in ipairs({wrong or false, other}) do assert(look(held or nil) == nil, "marker with the wrong thing in the hands")
    assert(#marks == (isNew and 1 or 0)) if isNew then assert(marks[1].isAimed and marks[1].text == "psa_delivery_needsWrench") end end
if isNew then local file = io.open(ADS_DIR .. "images/icons/workshop/workshop_repair.dds") assert(file) file:close() end
player.farmId = 2 assert(look(right) == nil and look(wrong) == nil and #marks == 0) player.farmId = 1
player.rootNode.z = 20 assert(look(wrong) == nil and #marks == 0) player.rootNode.z = 3
if isNew then player.held = nil assert(ADS_HeaterDelivery.getTutorialControlNode(pallet, player) == pallet.node) end

-- Pressing it: the spot, then the work
local function choose() point = assert(look(right)) hud.activateWorldControl(player, point, point.label, right) assert(D.isActive() and ADS_HeaterDelivery.isActive() and ADS_HeaterDelivery.ACTION == "psa_delivery_confirm") g_time = g_time + 1000 ADS_HeaterDelivery.update() end
local function run(ms) for _ = 1, ms / 50 do g_time = g_time + 50 if isNew then ADS_WallMount.update(50) end end end
choose() assert(ADS_HeaterDelivery.confirm(), warnings[#warnings]) assert(not D.isActive() and not ADS_HeaterDelivery.isActive() and ADS_HeaterDelivery.ACTION ~= "psa_delivery_confirm")
if isNew then
    assert(not pallet.isDeleted and D.getIsInUse(pallet, function() return false end) and loads == 0 and sounds[1] == "start") assert(look(wrench) == nil)
    run(1200) local item, progress = ADS_WallMount.getActiveInstallation() assert(item == pallet and progress > 0.4 and progress < 0.6 and loads == 0) run(1400)
    assert(sounds[#sounds] == "done")
end
assert(pallet.isDeleted and loads == 1 and built.isRegistered and built.price == 15000 and built.age == 7 and #warnings == 0) assert(not isNew or ADS_WallMount.getActiveInstallation() == nil)
D.onDelete(pallet) assert(not isNew or next(ADS_WallMount.packages) == nil) assert(look(wrong) == nil and #marks == 0)

if isNew then
    -- Put away, walked off, box pushed: it stops, nothing is built, nothing is lost, and it can start again
    for _, stop in ipairs({function() player.held = nil end, function() player.rootNode.z = 40 end, function() pallet.rootNode.x = 0.4 end}) do
        pallet = deliver() loads = 0 choose() assert(ADS_HeaterDelivery.confirm()) run(500) stop() run(3000) assert(loads == 0 and not pallet.isDeleted and ADS_WallMount.getActiveInstallation() == nil and #warnings == 0)
        assert(not D.getIsInUse(pallet, function() return false end)) player.held, player.rootNode.z, pallet.rootNode.x = wrench, 3, 0 assert(look(wrench)) ADS_HeaterDelivery.cancel() D.onDelete(pallet) end
    -- Put away while the unit still loads: silent, and the loaded one is gone
    pallet = deliver() choose() ADS_HeaterDelivery.confirm() hold = true run(2600) player.held = nil local go = hold hold = false go() assert(built.isDeleted and not pallet.isDeleted and not pallet.adsHeaterDelivery.pending and #warnings == 0) player.held = wrench
    -- Sold while it loads
    choose() ADS_HeaterDelivery.confirm() hold = true run(2600) D.onDelete(pallet) pallet.isDeleted = true go = hold hold = false go() assert(built.isDeleted and #warnings == 0 and ADS_WallMount.getActiveInstallation() == nil)
    -- No room any more once it is loaded: ADS's work ends and the player hears why
    pallet = deliver() choose() ADS_HeaterDelivery.confirm() local free = overlapBox overlapBox = function(_, _, _, _, _, _, _, _, _, name, target) target[name](target, {}) end run(2600) overlapBox = free assert(#warnings == 1 and warnings[1] == "psa_delivery_blocked" and not pallet.isDeleted and ADS_WallMount.getActiveInstallation() == nil and not pallet.adsHeaterDelivery.pending) D.onDelete(pallet)

    -- A client: its own marker and preview, the pose to the server, the work there, the answers back
    pallet, warnings, sounds, loads = deliver(), {}, {}, 0 local connection, server = {sent = {}}, g_server local toClient, toServer = {getIsServer = function() return false end}, {getIsServer = function() return true end}
    NetworkUtil.readNodeObjectId = NetworkUtil.readNodeObject
    local mirror = newObject(0, 3) for k, v in pairs(player) do if k ~= "uniqueId" then mirror[k] = v end end
    g_currentMission.playerSystem = {getPlayerByConnection = function(_, c) return c == connection and mirror or nil end}
    connection.getIsServer = toClient.getIsServer connection.sendEvent = function(_, event) connection.sent[#connection.sent + 1] = event end
    local function asClient(call) g_server = nil local result = call() g_server = server return result end local function asServer(call) g_localPlayer = nil call() g_localPlayer = player end
    local function back() local list = connection.sent connection.sent = {} for _, e in ipairs(list) do local s = Stream.new() e:writeStream(s, toClient) e.readStream(getmetatable(e).__index.emptyNew(), s, toServer) assert(s.first == s.last + 1) end return #list end
    local wire g_client = {getServerConnection = function() return {sendEvent = function(_, event) wire = Stream.new() event:writeStream(wire, toServer) end} end}
    local function request() asClient(function() choose() assert(ADS_HeaterDelivery.confirm()) end) mirror.held = player.held asServer(function() StorageDeliveryEvent.emptyNew():readStream(wire, connection) end) end
    request() assert(#connection.sent == 1 and #sounds == 0) asClient(back) assert(sounds[1] == "start") asServer(function() run(2600) end) assert(loads == 1 and pallet.isDeleted) assert(asClient(back) == 1 and sounds[#sounds] == "done" and #warnings == 0 and ADS_WallMount.getActiveInstallation() == nil) D.onDelete(pallet)
    -- Refused by the server: it holds no wrench there
    pallet = deliver() asClient(function() choose() ADS_HeaterDelivery.confirm() end) mirror.held = nil asServer(function() StorageDeliveryEvent.emptyNew():readStream(wire, connection) end) assert(asClient(back) == 1 and #warnings == 1 and ADS_WallMount.getActiveInstallation() == nil and not D.isActive() and not pallet.isDeleted)
end

-- The other markers of ours, through the same HUD: doors, packs and settings with empty hands, nothing of it with the wrench
packages, g_time = {}, g_time + 5000 player.held, player.farmId, player.rootNode.z = nil, 1, 1.5 g_currentMission.playerSystem = nil
local unit = newUnit(8, 0, 0) fill(unit, 25) g_cameraManager.getActiveCamera = function() return {x = 0, y = 1.6, z = 3} end
local aimed projectTest = function(_, y) return 0.5, math.abs(y - aimed) < 0.05 and 0.5 or 0.9, 0.5 end
local function see(held, y) aimed, player.held = y, held g_time = g_time + 1000 hud.updatePickupPoints(player) hud.draw() return hud.getWorldControlFocus(player, true) end
unit.powerStorage.doors[1].node.y = 2 local door = assert(see(nil, 2), "no door marker") assert(door.action == C.DOOR and door.item == unit and see(wrench, 2) == nil)
see(nil, 2) hud.activateWorldControl(player, door, door.label) assert(unit.powerStorage.doors[1].isOpen)
ADS_Canisters.canTakeIntoHands = function() return true end local pack = assert(see(nil, 0.91), "no pack marker") assert(pack.action == C.TAKE and pack.index == 4 and see(wrench, 0.91) == nil and see(other, 0.91) == nil)
local loose = newHolder("loose", 1, 0, 1) BatteryPackHolder.setSlots(loose, {P.newPack(50, 0)}) local grip = {spec_canister = {}, getCanisterVehicle = function() return loose end, getCarryingPlayer = function() return player end}
ADS_Canisters.isCanisterHandTool = function(tool) return tool == grip end assert(see(grip, 0.91) == nil, "slot is taken") unit.powerStorage.slots[4] = nil
local slot = assert(see(grip, 0.91), "no marker for the empty slot") assert(slot.action == C.INSERT and slot.index == 4)
assert(#errors == 0, errors[1])
