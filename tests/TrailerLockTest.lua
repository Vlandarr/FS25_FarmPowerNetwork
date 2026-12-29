-- The skid on the Fliegl Vario V2, with the game's own mount code
if StorageTrailerLock == nil then return 'SKIP' end     -- tools/sections.py vario off
string.endsWith = function(text, ending) return text:sub(-#ending) == ending end
string.contains = function(text, part) return text:find(part, 1, true) ~= nil end
SpecializationUtil, CollisionFlag, RigidBodyType = {}, {VEHICLE = 1, DYNAMIC_OBJECT = 2}, {DYNAMIC = 1}
Utils.overwrittenFunction = function(old, new) return function(self, ...) return new(self, old, ...) end end
Utils.getNoNil = function(value, default) if value == nil then return default end return value end
MountableObject = {MOUNT_TYPE_NONE = 0, MOUNT_TYPE_DYNAMIC = 3}
DynamicMountUtil = {unmountDynamic = function() end}
DynamicMountAttacher = {}
-- Only the functions at hand: the rest of the file is not plain Lua 5.1
local source = "\n" .. gameSource("DynamicMountAttacher.lua"):gsub("\r", "")
for _, name in ipairs({"lockDynamicMountedObject", "addDynamicMountedObject", "removeDynamicMountedObject", "setDynamicMountAnimationState", "getIsDynamicLockPositionActive"}) do
    assert(loadstring(source:match("\nfunction DynamicMountAttacher:" .. name .. "%(.-\nend\n")))()
end
local loaded = 0
DynamicMountAttacher.onLoad = function() loaded = loaded + 1 end
g_currentModName = "FS25_FarmPowerNetwork"
assert(loadstring(io.open(ROOT .. "scripts/StorageTrailerLock.lua"):read("*a")))()

-- Nodes with a parent and a turn around Y
local function node(parent, x, y, z, yaw) return {parent = parent, lx = x, ly = y, lz = z, yaw = yaw or 0} end
local function world(n)
    if n.parent == nil then return n.lx, n.ly, n.lz, n.yaw end
    local x, y, z, yaw = world(n.parent)
    return x + n.lx * math.cos(yaw) + n.lz * math.sin(yaw), y + n.ly, z - n.lx * math.sin(yaw) + n.lz * math.cos(yaw), yaw + n.yaw
end
createTransformGroup = function() return node(nil, 0, 0, 0) end
link = function(parent, child) child.parent = parent end
setRotation = function(n, _, y) n.yaw = y end
getWorldTranslation = function(n) local x, y, z = world(n) return x, y, z end
getWorldRotation = function(n) local _, _, _, yaw = world(n) return 0, yaw, 0 end
localToWorld = function(n, x, y, z) local a, b, c = world(node(n, x, y, z)) return a, b, c end
localDirectionToLocal = function(from, to, x, y, z)
    local _, _, _, a = world(from) local _, _, _, b = world(to) local yaw = a - b
    return x * math.cos(yaw) + z * math.sin(yaw), y, -x * math.sin(yaw) + z * math.cos(yaw)
end
calcDistanceFrom = function(a, b) local x, y, z = getWorldTranslation(a) local u, v, w = getWorldTranslation(b) return MathUtil.vector3Length(x - u, y - v, z - w) end
overlapBox, setPairCollision = function() end, function() end
local moved = {}
ObjectChangeUtil = {setObjectChanges = function(changes, isActive) moved[changes] = isActive end}

local BOX = "objects/shippingContainer/shippingContainer.xml"
local SKID = "C:/mods/FS25_FarmPowerNetwork/storage/batterySkidTransport.xml"
local function newTrailer(file)
    local root = node(nil, 100, 0, 50, 0.4)
    local trailer = {isServer = true, configFileName = file or "data/vehicles/fliegl/varioV2/varioV2.xml", stateIndex = 1, setMassDirty = function() end,
        raiseDirtyFlags = function() end, playAnimation = function() end, getAnimationTime = function() return 0 end}
    local positions = {}
    for i, p in ipairs({{1, 1.232, -0.712, 3}, {2, 1.232, 0.823, 2}, {3, 1.101, -0.712, 1}, {3, 1.232, 2.354, 4}, {3, 1.111, -3.782, 4}}) do
        positions[i] = {xmlFilename = BOX, configurations = {design = p[1]}, jointNode = node(root, 0, p[2], p[3], math.pi), width = 2.5, length = 6.1,
            height = 2.6, objectChanges = {i}, state = false, foldableStepStates = {[p[4]] = true}}
    end
    trailer.spec_dynamicMountAttacher = {lockPositions = positions, dynamicMountedObjects = {}, pendingDynamicMountObjects = {}, limitToKnownObjects = true,
        transferMass = true, animationSpeed = 1, dynamicMountAttacherTrigger = {}, dynamicMountedObjectsDirtyFlag = 1}
    for _, name in ipairs({"addDynamicMountedObject", "removeDynamicMountedObject", "lockDynamicMountedObject", "setDynamicMountAnimationState"}) do
        trailer[name] = DynamicMountAttacher[name]
    end
    trailer.getIsDynamicLockPositionActive = function(self, p)
        return p.foldableStepStates[self.stateIndex] == true and DynamicMountAttacher.getIsDynamicLockPositionActive(self, p)
    end
    DynamicMountAttacher.onLoad(trailer)
    return trailer, positions
end
local function newLoad(file, design, x, z, yaw)
    return {configFileName = file, configurations = {design = design}, rootNode = node(nil, x, 1.2, z, yaw), isa = function() return true end,
        removeFromPhysics = function() end, addToPhysics = function() end, mountDynamic = function() return true end,
        setAbsolutePosition = function(self, x1, y1, z1, _, ry) self.pose = {x1, y1, z1, ry} end}
end
Vehicle = Vehicle or {}

local trailer, positions = newTrailer()
assert(loaded == 1 and #positions == 8, "a twin for each of the three 20 ft positions")
-- Skid in the 20 ft setting: same place as the container, turned across, towards the side it faces
for _, side in ipairs({1, -1}) do
    local yaw = 0.4 + math.pi + side * (math.pi / 2 - 0.1)
    local skid = newLoad(SKID, nil, 100, 49, yaw)
    trailer:addDynamicMountedObject(skid)
    local x, y, z = getWorldTranslation(positions[3].jointNode)
    near(skid.pose[1], x) near(skid.pose[2], y) near(skid.pose[3], z)
    near(math.cos(skid.pose[4] - yaw), math.cos(0.1))
    assert(positions[3].state and positions[3].object == skid and moved[positions[3].objectChanges] == true, "the container's place is taken")
    -- A container does not get in now
    local box = newLoad(BOX, 3, 100, 49, 0.4)
    trailer:addDynamicMountedObject(box) assert(box.pose == nil) trailer:removeDynamicMountedObject(box)
    assert(positions[3].object == skid)
    trailer:removeDynamicMountedObject(skid)
    for _, p in ipairs(positions) do assert(not p.state and p.object == nil) end
    assert(moved[positions[3].objectChanges] == false)
end
-- The container as before, and the skid has to wait
local box, skid = newLoad(BOX, 3, 100, 49, 0.4), newLoad(SKID, nil, 100, 49, 0.4)
trailer:addDynamicMountedObject(box) near(box.pose[4], 0.4 + math.pi)
trailer:addDynamicMountedObject(skid) assert(skid.pose == nil)
trailer:removeDynamicMountedObject(skid) trailer:removeDynamicMountedObject(box)
for _, p in ipairs(positions) do assert(not p.state) end
-- Two 20 ft: a skid and a container, or two skids. Not in the 30 and 40 ft settings.
trailer.stateIndex = 4
local first, second = newLoad(SKID, nil, 100, 52, 2), newLoad(SKID, nil, 98, 46, 2)
trailer:addDynamicMountedObject(first) trailer:addDynamicMountedObject(second)
near(first.pose[2], 1.232) near(second.pose[2], 1.111)
trailer:removeDynamicMountedObject(first)
local other = newLoad(BOX, 3, 100, 52, 0.4) trailer:addDynamicMountedObject(other) near(other.pose[2], 1.232)
trailer:removeDynamicMountedObject(other) trailer:removeDynamicMountedObject(second)
for _, state in ipairs({2, 3}) do
    trailer.stateIndex = state
    local late = newLoad(SKID, nil, 100, 50, 2) trailer:addDynamicMountedObject(late) assert(late.pose == nil) trailer:removeDynamicMountedObject(late)
end
-- Any other trailer is left alone
local _, untouched = newTrailer("data/vehicles/other/other.xml") assert(#untouched == 5)
-- Weight: the whole unit is fixed, loose packs and pallets count their packs
local function xmlOf(name) return io.open(ROOT .. name):read("*a") end
assert(xmlOf("storage/batterySkidTransport.xml"):find('mass="2000"') and not xmlOf("storage/batterySkidTransport.xml"):find("sharePackMass"))
assert(xmlOf("storage/batteryCabinetTransport.xml"):find('mass="600"') and not xmlOf("storage/batteryCabinetTransport.xml"):find("sharePackMass"))
assert(xmlOf("packs/batteryPackPallet.xml"):find('sharePackMass="true"'))
-- Shop return is blocked while forks or a trailer hold it
assert(StorageInventory.getIsMounted({dynamicMountType = 3}) and not StorageInventory.getIsMounted({dynamicMountType = 0}) and not StorageInventory.getIsMounted({}))
