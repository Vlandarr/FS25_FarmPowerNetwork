-- Land that no farm owns: the units with #onUnownedLand go there by hand, on flat ground that is not leveled, and on a wall. Nothing
-- else does, and none of them goes on another farm's land. With the real wall functions of ADS, which may refuse such land.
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
function overlapBox() end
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
local boxes, leveled, built, loads, hold = {{min = {-0.45, 0, -0.43}, max = {0.45, 1.45, 0.43}}}, 0, nil, 0, false PlaceableLoadingData = {new = function() return setmetatable({load = function(self, callback, target, args)
    local unit = newUnit(8, 0, -50) unit.isRegistered = false unit[PlaceableBatteryStorage.SPEC].boxes = boxes unit.spec_placement = {testAreas = {}} unit.getPlacementOverlapMask = function() return 1 end
    unit.setPose = function(s, x, y, z) s.rootNode.x, s.rootNode.y, s.rootNode.z = x, y, z end unit.setPreviewPosition = unit.setPose unit.finalizePlacement = function() end unit.applyDeformation = function(_, isTest, cb) leveled = leveled + 1 cb(0) end
    if args.box ~= nil then built, loads = unit, loads + 1 end if hold then hold = function() callback(target, unit, 1, args) end return end callback(target, unit, 1, args) end},
    {__index = function() return function() end end}) end}
C.installHooks() assert(D.installHooks()) FarmlandManager = {NO_OWNER_FARM_ID = 0}
-- Farmland 1 belongs to the farm, 2 to another one, 3 to nobody, 255 is not for sale, 0 is no farmland. hill makes the ground slope, wall is where one stands
local land, asked, hill, wall, owner, prompt = 1, 0, 0, nil, nil, nil ADS_Hud.showHandActionContext = function(text) prompt = text end
-- With the game's own answers: 255 can't be bought, like the land under many productions, and has the owner 0 as well
local source = gameSource("FarmlandManager.lua") for _, name in ipairs({"getFarmlandOwner", "getIsOwnedByFarmAtWorldPosition"}) do
    assert(loadstring(assert(source:match("(function FarmlandManager:" .. name .. "%(.-\nend)")), name))() end
g_farmlandManager = {farmlandMapping = {1, 2, 0, [255] = 0}, getFarmlandIdAtWorldPosition = function(_, x, z) asked = asked + 1 return type(land) == "function" and land(x, z) or land end,
    getFarmlandOwner = FarmlandManager.getFarmlandOwner, getIsOwnedByFarmAtWorldPosition = FarmlandManager.getIsOwnedByFarmAtWorldPosition}
g_currentMission.accessHandler.canFarmAccessLand = function(_, farmId, x, z) return g_farmlandManager:getIsOwnedByFarmAtWorldPosition(farmId, x, z) end
g_currentMission.accessHandler.canFarmAccess = function(_, farmId, object) return object:getOwnerFarmId() == farmId end
g_currentMission.accessHandler.canPlayerAccess = function(_, object, p) return object:getOwnerFarmId() == p.farmId end
getRigidBodyType = function() return RigidBodyType.STATIC end getCollisionFilterGroup = function() return CollisionFlag.BUILDING end
function raycastAll(x, y, z, dx, dy, dz, reach, name, target)
    if wall ~= nil and dz < 0 then local t = (wall.z - z) / dz if t >= 0 and t <= reach then target[name](target, wall, x + dx * t, y + dy * t, wall.z, t, 0, 0, 1) end end
    if dy < 0 then local t = -y / dy if t <= reach then target[name](target, g_terrainNode, x + dx * t, hill * (x + dx * t), z + dz * t, t, 0, 1, 0) end end
end
player.held = isNew and {isWrench = true, getCarryingPlayer = function() return player end} or nil
--- Why it does not go there is in the prompt, and in the warning when the player tries.
local function why(reason) return prompt:find(reason, 1, true) == 1 and warnings[1] == (reason == "psa_delivery_noRoom" and "psa_delivery_blocked" or reason) end
local function place(isAllowed, onWall)
    local v = deliver() v[SPEC].onUnownedLand, v[SPEC].isOnWall = isAllowed, onWall or false v.getOwnerFarmId = function() return 1 end
    loads, leveled, built, warnings = 0, 0, nil, {} g_time = g_time + 1000
    assert(D.start(v)) D.update() local isDone = D.confirm()
    if isDone and isNew then for _ = 1, 60 do g_time = g_time + 50 ADS_WallMount.update(50) end end
    local isBuilt = isDone and v.isDeleted == true and built ~= nil and built.isRegistered == true
    assert(isBuilt or not v.isDeleted, "lost") D.cancel() if not isBuilt then assert(#warnings == 1 and leveled == 0) end D.onDelete(v) return isBuilt
end
-- On the ground
for _, isAllowed in ipairs({false, true}) do
    land, hill = 1, 0 assert(place(isAllowed) and leveled > 0, "own land") hill = 0.2 assert(place(isAllowed) and leveled > 0, "own land is leveled")
    land, hill = 2, 0 assert(not place(isAllowed) and why("psa_delivery_otherFarm"), "another farm's land")
    for _, id in ipairs({3, 255, 0}) do land, hill = id, 0 assert(place(isAllowed) == isAllowed and leveled == 0, "nobody's land") assert(isAllowed or why("psa_delivery_notYourLand"))
        hill = 0.2 assert(not place(isAllowed) and why(isAllowed and "psa_delivery_notFlat" or "psa_delivery_notYourLand"), "never leveled there") end
    -- Across a border: own and nobody's as nobody's, and not a corner on another farm's
    hill = 0 land = function(x) return x > 0 and 3 or 1 end assert(place(isAllowed) == isAllowed and leveled == 0) land = function(x) return x > 0.4 and 2 or 1 end assert(not place(isAllowed) and why("psa_delivery_otherFarm"))
    land = 1 local free = overlapBox overlapBox = function(_, _, _, _, _, _, _, _, _, name, target) target[name](target, {}) end assert(not place(isAllowed) and why("psa_delivery_noRoom"), "in the way") overlapBox = free
end
-- On a wall, also where ADS says no to the land
boxes = {{min = {-0.175, -0.304, 0}, max = {0.175, 0.304, 0.235}}} wall = {z = 0} hill = 0 ADS_WallMount.isSpaceFree = function() return true end
player.rootNode.z = 2 player.targeter.getLastLookRay = function() return 0, 1.5, 2, 0, 0, -1 end
for _, isAllowed in ipairs({false, true}) do
    land = 1 assert(place(isAllowed, true), "own wall") land = 2 assert(not place(isAllowed, true) and why("psa_delivery_otherFarm"), "a wall on another farm's land")
    for _, id in ipairs({3, 255}) do land = id assert(place(isAllowed, true) == isAllowed, "a wall on nobody's land") assert(isAllowed or why("psa_delivery_notYourLand")) end
    owner = 2 wall.object = {getOwnerFarmId = function() return owner end} assert(not place(isAllowed, true) and why("psa_delivery_otherFarm"), "another farm's building")
    owner = 0 assert(not place(isAllowed, true) and (not isAllowed or why("psa_delivery_noRoom")), "a building not bought yet") owner = 1 assert(place(isAllowed, true) == isAllowed) wall.object = nil
end
-- The server looks again: what a client asks for is refused there as well
boxes, wall = {{min = {-0.45, 0, -0.43}, max = {0.45, 1.45, 0.43}}}, nil player.rootNode.z = 3
for _, case in ipairs({{3, 0, true, true}, {3, 0, false, false}, {3, 0.2, true, false}, {2, 0, true, false}}) do
    land, hill = case[1], case[2] local v = deliver() v[SPEC].onUnownedLand, v[SPEC].isOnWall = case[3], false v.getOwnerFarmId = function() return 1 end built, leveled = nil, 0
    D.installServer(v, player, 0, 0, 0, 0) for _ = 1, 60 do g_time = g_time + 50 if isNew then ADS_WallMount.update(50) end end
    assert((v.isDeleted == true and built.isRegistered == true) == case[4] and leveled == 0) D.onDelete(v) end
hill = 0
-- What the look at the land costs, for one check of the spot: nothing more on own land, at most twice as many questions elsewhere
boxes, wall = {{min = {-0.45, 0, -0.43}, max = {0.45, 1.45, 0.43}}}, nil player.rootNode.z = 3 player.targeter.getLastLookRay = function() return 0, 1.6, 3, 0, -0.6, -0.8 end
local function count(id) land = id local v = deliver() v[SPEC].onUnownedLand = true assert(D.start(v)) D.update() g_time = g_time + 1000 asked = 0 local steps = 0 debug.sethook(function() steps = steps + 1 end, "", 1) D.update() debug.sethook() D.cancel() D.onDelete(v) return asked, steps end
local own, ownSteps = count(1) local free, freeSteps = count(3) assert(own == 9 and free == 18, own .. " " .. free) assert(ownSteps < 3500 and freeSteps < 3800, ownSteps .. " " .. freeSteps) if REPORT then print("LAND", own, free, ownSteps, freeSteps) end
-- Which units these are
local listed = {} for _, name in ipairs({"hybridInverterTransport", "batteryCabinetSmallTransport", "batteryCabinetTransport", "batterySkidTransport", "inverterTransport", "inverterLargeTransport", "em150Transport"}) do
    local file = assert(io.open(ROOT .. "storage/" .. name .. ".xml")) if file:read("*a"):find('<storageDelivery [^>]*onUnownedLand="true"') then listed[#listed + 1] = name end file:close() end
assert(table.concat(listed, " ") == "hybridInverterTransport batteryCabinetSmallTransport") assert(#errors == 0, errors[1])
