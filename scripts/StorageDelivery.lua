-- ==========================================================
--  StorageDelivery
--  Cabinet, skid, inverter, power monitor and used oil generator arrive at the shop in their transport form: haul it to the spot, choose
--  where it goes, and it is swapped for the placeable. Works like ADS's wall heater pallet
--  (ADS_HeaterDelivery) and uses its marker, prompts and keys.
--
--  XML (vehicle):   vehicle.storageDelivery
--    #mountPoint       node of the ADS marker
--    #placeable        placeable XML, relative to this mod
--    #onWall           hangs on a wall instead of standing on the ground
--    #onUnownedLand    also goes on land that no farm owns. It needs flat ground there, nothing is leveled
--    .option(?)        instead of these two, for every design in the shop: #placeable #onWall
--  XML (placeable): .delivery.box(?), see PlaceableBatteryStorage.lua, PowerInverter.lua, StoragePowerPlant.lua and PowerMonitor.lua
--
--  * The packs move over with their charge and wear, the used oil generator with oil, electricity, output mode and paint.
--  * ADS only knows its own pallets. Its functions are wrapped, so that they pass ours on to
--    this file. The Fluid Service Stations mod does the same, both work side by side.
--  * On a floor (building, slab) nothing is changed. On open ground the placeable's own
--    leveling is applied, as from the construction menu.
--  * On a wall everything goes by ADS's own rules: ADS_WallMount decides what a wall is and
--    whether there is room, HEATER_DELIVERY in ADS_Config how far away it may be. The origin of
--    the placeable is on the wall, its first box is what needs wall behind all four corners.
--    ADS wants the wall flat to 6 mm. Outside there are boards, metal siding and old barns that
--    lean a little: aimUnevenWall takes those as well.
--  * The client only sends vehicle and pose. The server checks everything again.
--  * ADS builds since 2026-12-28 install their boxes with the impact wrench. Where they do, so do
--    we, and ADS_WallMount runs the work: time, animation, sound, progress and what stops it. With
--    an older ADS the hands have to be empty and the unit stands at once. What counts is what
--    ADS can do, not its version number.
-- ==========================================================

StorageDelivery = {}

local MOD_NAME = g_currentModName
local MOD_DIR = g_currentModDirectory
local SPEC = "spec_" .. MOD_NAME .. ".storageDelivery"
local GHOST_FILE = "materials/ghostMaterials.i3d"

local START_REACH = 3.5          -- player to the pallet's side, as for ADS packages
local PLACE_REACH = 15           -- player and pallet to the unit's middle
local EYE_HEIGHT = 1.55
local MAX_SPEED_KMH = 0.5
local MAX_PALLET_MOVE = 0.15     -- while the station is being loaded
local PREVIEW_INTERVAL = 50      -- ms
local ROTATE_SPEED = math.rad(60)   -- per second
local SNAP_ANGLE = math.rad(15)
local SNAP_REPEAT = 300          -- ms between two steps while the key is held
local SAMPLE_STEP = 0.75         -- distance between floor probes
local MAX_FLOOR_STEP = 0.04
local WALL_PROBE = 0.04          -- the server looks at the wall from this far away
local WALL_GAP = 0.02            -- the free space is checked from here on
local WALL_TOLERANCE = 0.08
local WALL_UNEVEN = 0.08         -- between the highest and the lowest point behind the unit
local WALL_AHEAD = 0.7           -- where the rays start that look at an uneven wall
local WALL_MAX_LEAN = 0.35       -- of the normal, about 20 degrees
local MIN_WALL_DISTANCE = 0.5    -- to another inverter or power monitor
local PROBE_ABOVE, PROBE_BELOW = 1, 2
local FLOOR_CLEARANCE = 0.1      -- things lower than this above the floor are not in the way
local WALL_STEP_BACK = 0.3

local active                     -- running preview: pallet, placeable, pose, state
local transports = {}            -- all of ours that are not installed yet
local hooksInstalled = false
local rotateEventId, snapEventId
local isSnapping = true          -- kept from one pallet to the next

-- Prompts drawn by ADS, which looks them up among its own texts.
local PROMPTS = {"psa_delivery_install", "psa_delivery_confirm", "psa_delivery_cancel"}

local function getAds(name)
    return PowerStorage.getAds(name)
end

local function isLive(object)
    return object ~= nil and not object.isDeleted and not object.isDeleting and not object.markedForDeletion
        and object.rootNode ~= nil and object.rootNode ~= 0
end

-- ----------------------------------------------------------
--  Pallet
-- ----------------------------------------------------------
local function getDistanceToPallet(pallet, x, y, z)
    local lx, ly, lz = worldToLocal(pallet.rootNode, x, y, z)
    local size = pallet.size
    local dx = math.max(math.abs(lx) - size.width * 0.5, 0)
    local dy = math.max(-ly, ly - size.height, 0)
    local dz = math.max(math.abs(lz) - size.length * 0.5, 0)
    return math.sqrt(dx * dx + dy * dy + dz * dz)
end

local function getIsHeldByMachine(pallet)
    return pallet.dynamicMountObject ~= nil or pallet.tensionMountObject ~= nil
        or (pallet.dynamicMountType ~= nil and pallet.dynamicMountType ~= MountableObject.MOUNT_TYPE_NONE)
        or (pallet.getDynamicMountObject ~= nil and pallet:getDynamicMountObject() ~= nil)
end

--- ADS_WallMount when this ADS installs with the impact wrench, else nil.
local WRENCH_WORK = {"packages", "awaitInstallation", "startInstallation", "canContinueInstallation", "finishInstallation",
    "stopInstallation", "unregisterPackage"}
local function getWrenchWork()
    local wall, workshop, event = getAds("ADS_WallMount"), getAds("ADS_PlayerWorkshop"), getAds("ADS_DismantleEvent")
    if wall == nil or workshop == nil or workshop.isImpactWrench == nil or event == nil then
        return nil
    end
    for _, name in ipairs(WRENCH_WORK) do
        if wall[name] == nil then
            return nil
        end
    end
    return wall
end

local function getHasRightTool(player)
    local tool = player:getHeldHandTool()
    if getWrenchWork() ~= nil then
        return tool ~= nil and getAds("ADS_PlayerWorkshop").isImpactWrench(tool) == true
    end
    return tool == nil
end

local function getHasFreeHands(player, isAnyTool)
    local outlets, cords = getAds("ADS_PowerOutlet"), getAds("ADS_MainsCord")
    return (isAnyTool or getHasRightTool(player)) and not player:getAreHandsHoldingObject()
        and (outlets == nil or outlets.getHeldOutlet == nil or outlets.getHeldOutlet(player) == nil)
        and (cords == nil or cords.getHeld == nil or cords.getHeld(player) == nil)
end

local function getCanUsePallet(pallet, player, reach, isAnyTool)
    if not isLive(pallet) or pallet[SPEC] == nil or pallet[SPEC].node == nil
        or not pallet.isAddedToPhysics or pallet.propertyState ~= VehiclePropertyState.OWNED
        or not pallet:getIsSynchronized() or getIsHeldByMachine(pallet)
        or math.abs(pallet:getLastSpeed()) > MAX_SPEED_KMH then
        return false
    end
    if not isLive(player) or player.farmId == nil or player.farmId == FarmManager.SPECTATOR_FARM_ID
        or player.farmId ~= pallet:getOwnerFarmId() or player:getIsInVehicle()
        or not getHasFreeHands(player, isAnyTool) then
        return false
    end
    local x, y, z = localToWorld(player.rootNode, 0, 0.75, 0)
    return getDistanceToPallet(pallet, x, y, z) <= reach
end

--- The installation that is under way. ADS keeps the ones it runs, and drops them by itself.
local function getOrder(pallet)
    return pallet[SPEC].order or pallet.adsHeaterDelivery ~= nil and pallet.adsHeaterDelivery.pending or nil
end

--- How far the player may go from the pallet while choosing the spot.
local function getLeash(pallet)
    return pallet[SPEC] ~= nil and pallet[SPEC].isOnWall and START_REACH or PLACE_REACH
end

local function getMayBuild(player, connection)
    return g_currentMission:getHasPlayerPermission(Farm.PERMISSION.BUY_PLACEABLE or "buyPlaceable", connection, player.farmId)
end

local function getProductData(pallet, propertyState, x, y, z, yaw)
    local filename = pallet[SPEC].placeable
    local storeItem = filename ~= nil and g_storeManager:getItemByXMLFilename(filename) or nil
    if storeItem == nil then
        Logging.error("StorageDelivery: no placeable for '%s'", tostring(pallet.configFileName))
        return nil
    end
    local data = PlaceableLoadingData.new()
    data:setStoreItem(storeItem)
    StorageDelivery.copyPaint(pallet, "baseColor", data, storeItem, "color")
    data:setPropertyState(propertyState)
    data:setOwnerFarmId(pallet:getOwnerFarmId())
    data:setPosition(x, y, z)
    data:setRotation(0, yaw, 0)
    -- Not sent to clients and not in the savegame until it is committed.
    data:setIsRegistered(false)
    return data
end

--- The colour moves along, also one of the player's own (from a mod that offers that). from and to are the
--- names of the configuration: vehicles call it baseColor, placeables color.
function StorageDelivery.copyPaint(object, from, data, storeItem, to)
    local id = object.configurations ~= nil and object.configurations[from] or nil
    local saveId = id ~= nil and ConfigurationUtil.getSaveIdByConfigId(object.configFileName, from, id) or nil
    for index, item in ipairs(saveId ~= nil and storeItem.configurations ~= nil and storeItem.configurations[to] or {}) do
        if item.saveId == saveId then
            data:setConfigurations({[to] = index})
            data:setBoughtConfigurations({[to] = {[index] = true}})
            local custom = object.configurationData ~= nil and object.configurationData[from] or nil
            if custom ~= nil and custom[id] ~= nil then
                data:setConfigurationData({[to] = {[index] = table.clone(custom[id], math.huge)}})
            end
            return
        end
    end
    data:setConfigurations({})
end

--- What a unit takes along into its transport form: its paint, or the design it was bought in.
function StorageDelivery.copyToPallet(unit, data, storeItem)
    local option = PowerInverter.getPalletOption(unit)
    if option == nil then
        return StorageDelivery.copyPaint(unit, "color", data, storeItem, "baseColor")
    end
    data:setConfigurations({design = option})
    data:setBoughtConfigurations({design = {[option] = true}})
end

--- An inverter and a power monitor have none.
local function copyPacks(pallet, placeable)
    if pallet[BatteryPackHolder.SPEC] == nil then
        return
    end
    PlaceableBatteryStorage.setSlots(placeable,
        PowerStorage.copySlots(pallet[BatteryPackHolder.SPEC].slots, pallet[BatteryPackHolder.SPEC].numSlots))
    StorageSettings.copy(pallet[BatteryPackHolder.SPEC].settings, placeable.powerStorage.settings)
    StorageSettings.showSwitch(placeable)
    StorageCare.copy(pallet[BatteryPackHolder.SPEC].care, placeable.powerStorage.care)
    StorageCare.apply(placeable)
end

-- ----------------------------------------------------------
--  Does the unit fit here?
-- ----------------------------------------------------------
local function toWorld(x, z, yaw, lx, lz)
    local sn, cs = math.sin(yaw), math.cos(yaw)
    return x + cs * lx + sn * lz, z - sn * lx + cs * lz
end

local floorProbe = {}
function floorProbe:onHit(node, x, y, z, distance)
    if node == 0 or getHasTrigger(node) then
        return true
    end
    if self.y == nil or y > self.y then
        self.y, self.isTerrain = y, node == g_terrainNode
    end
    return true
end

--- Height of the ground or floor below this point.
local function getFloor(x, y, z)
    floorProbe.y = nil
    raycastAll(x, y + PROBE_ABOVE, z, 0, -1, 0, PROBE_ABOVE + PROBE_BELOW, "onHit", floorProbe,
        CollisionFlag.TERRAIN + CollisionFlag.STATIC_OBJECT + CollisionFlag.BUILDING + CollisionFlag.ROAD)
    return floorProbe.y, floorProbe.isTerrain
end

--- True for the pallet's own collision shapes, which hang below its component.
local function getIsPartOf(node, object)
    while node ~= nil and node ~= 0 do
        if g_currentMission:getNodeObject(node) == object then
            return true
        end
        node = getParent(node)
    end
    return false
end

local overlapCheck = {}
function overlapCheck:onOverlap(node)
    if node == 0 or node == g_terrainNode or getHasTrigger(node) or getIsPartOf(node, self.pallet) then
        return true
    end
    self.node = node
    return false
end

--- Whether the unit may go here, whether the land is the farm's own, and the text for the player when it may not.
--- Another farm's land never will do.
local function getMayUseLand(pallet, farmId, x, z)
    if g_farmlandManager:getIsOwnedByFarmAtWorldPosition(farmId, x, z) then
        return true, true
    end
    -- Land that can't be bought has no owner either: many productions of the maps stand on some.
    local farmlandId = g_farmlandManager:getFarmlandIdAtWorldPosition(x, z)
    if g_farmlandManager:getFarmlandOwner(farmlandId) ~= FarmlandManager.NO_OWNER_FARM_ID then
        return false, false, "psa_delivery_otherFarm"
    end
    return pallet[SPEC].onUnownedLand == true, false, "psa_delivery_notYourLand"
end

local function getBoxes(placeable)
    return (placeable[PlaceableBatteryStorage.SPEC] or placeable[PowerInverter.SPEC] or placeable[StoragePowerPlant.SPEC] or placeable[PowerMonitor.SPEC]).boxes
end

--- True when something is where the unit's solid parts go.
local function getIsBlocked(placeable, pallet, x, y, z, yaw)
    local mask = placeable:getPlacementOverlapMask()
    for _, box in ipairs(getBoxes(placeable)) do
        local bottom, top = math.max(box.min[2], FLOOR_CLEARANCE), box.max[2]
        local wx, wz = toWorld(x, z, yaw, (box.min[1] + box.max[1]) * 0.5, (box.min[3] + box.max[3]) * 0.5)
        overlapCheck.pallet, overlapCheck.node = pallet, nil
        overlapBox(wx, y + (bottom + top) * 0.5, wz, 0, yaw, 0,
            (box.max[1] - box.min[1]) * 0.5, (top - bottom) * 0.5, (box.max[3] - box.min[3]) * 0.5,
            "onOverlap", overlapCheck, mask, true, true, true, true)
        overlapCheck.pallet = nil
        if overlapCheck.node ~= nil then
            return true
        end
    end
    return false
end

local function getIsInForbiddenPlace(placeable, x, y, z, yaw)
    local mission = g_currentMission
    return (mission.restrictedZones ~= nil and placeable:getHasOverlapWithZones(mission.restrictedZones, x, y, z, yaw))
        or (mission.storeSpawnPlaces ~= nil and placeable:getHasOverlapWithPlaces(mission.storeSpawnPlaces, x, y, z, yaw))
end

--- Checks everything but the leveling. Returns whether the station fits, its height, and
--- whether the ground has to be leveled ("must" when it is too uneven to stand on as it is), and the text that says why it
--- does not fit, if there is a special one.
local function getFit(placeable, pallet, farmId, x, y, z, yaw)
    local boxes = getBoxes(placeable)
    if #boxes == 0 then
        return false, y, nil
    end
    local centerY = getFloor(x, y, z)
    if centerY == nil then
        return false, y, nil
    end

    local lowest, highest, numTerrain, numPoints, isOwnLand = centerY, centerY, 0, 0, true
    for _, box in ipairs(boxes) do
        local sizeX, sizeZ = box.max[1] - box.min[1], box.max[3] - box.min[3]
        local stepsX, stepsZ = math.max(math.ceil(sizeX / SAMPLE_STEP), 1), math.max(math.ceil(sizeZ / SAMPLE_STEP), 1)
        for i = 0, stepsX do
            for j = 0, stepsZ do
                local wx, wz = toWorld(x, z, yaw, box.min[1] + sizeX * i / stepsX, box.min[3] + sizeZ * j / stepsZ)
                local floorY, isTerrain = getFloor(wx, centerY, wz)
                local isAllowed, isOwned, reason = getMayUseLand(pallet, farmId, wx, wz)
                if floorY == nil or not isAllowed then
                    return false, centerY, nil, not isAllowed and reason or nil
                end
                isOwnLand = isOwnLand and isOwned
                lowest, highest = math.min(lowest, floorY), math.max(highest, floorY)
                numPoints = numPoints + 1
                numTerrain = numTerrain + (isTerrain and 1 or 0)
            end
        end
    end

    local isFlat = highest - lowest <= MAX_FLOOR_STEP
    local leveling
    if numTerrain == numPoints and isOwnLand then
        leveling = isFlat and "may" or "must"
        y = centerY
    elseif isFlat then
        y = highest
    else
        return false, centerY, nil, not isOwnLand and "psa_delivery_notFlat" or nil
    end

    -- Uneven ground is cut or filled up to the unit's height, so it is not in the way.
    if getIsBlocked(placeable, pallet, x, y, z, yaw) or getIsInForbiddenPlace(placeable, x, y, z, yaw) then
        return false, y, leveling
    end
    for _, area in ipairs(placeable.spec_placement.testAreas) do
        if placeable:getHasOverlapWithDensityHeight(area, x, z, yaw) then
            return false, y, leveling
        end
    end
    return true, y, leveling
end

--- ADS's functions for walls and its distances, or nil when this version has none.
local function getWallRules()
    local wall, config = getAds("ADS_WallMount"), getAds("ADS_Config")
    if wall == nil or wall.aimHandMount == nil or wall.isSpaceFree == nil or wall.canSeePackage == nil
        or config == nil or config.HEATER_DELIVERY == nil then
        return nil
    end
    return wall, config.HEATER_DELIVERY
end

--- Nearest solid thing on a ray. hit.node only when a unit can hang on it.
local function onUnevenHit(hit, node, x, y, z, distance, nx, ny, nz)
    if node == 0 or getHasTrigger(node) or distance >= hit.distance then
        return true
    end
    local parent = node
    while hit.root ~= nil and parent ~= nil and parent ~= 0 do
        if parent == hit.root then
            return true
        end
        parent = getParent(parent)
    end
    hit.distance, hit.node = distance, nil
    if node == g_terrainNode or ny == nil or math.abs(ny) > WALL_MAX_LEAN or getRigidBodyType(node) ~= RigidBodyType.STATIC
        or not bit32.btest(getCollisionFilterGroup(node), CollisionFlag.STATIC_OBJECT + CollisionFlag.BUILDING) then
        return true
    end
    local target = g_currentMission:getNodeObject(node)
    if target ~= nil and (target.adsWallMount ~= nil or target.adsPowerOutlet ~= nil or target[PowerInverter.SPEC] ~= nil) then
        return true
    end
    local length = MathUtil.vector2Length(nx, nz)
    if length > 0 then
        hit.node, hit.x, hit.y, hit.z, hit.nx, hit.nz = node, x, y, z, nx / length, nz / length
    end
    return true
end

local function castAtWall(hit, x, y, z, dx, dy, dz, reach)
    hit.callback, hit.distance, hit.node = onUnevenHit, math.huge, nil
    raycastAll(x, y, z, dx, dy, dz, reach, "callback", hit, CollisionFlag.TERRAIN + CollisionFlag.STATIC_OBJECT + CollisionFlag.BUILDING
        + CollisionFlag.VEHICLE + CollisionFlag.DYNAMIC_OBJECT + CollisionFlag.TREE)
    return hit.node ~= nil
end

--- A wall that is not flat. Twenty-five rays behind the unit: all have to hit it, their depths give its direction, and the
--- unit goes on the part that sticks out most. Fills hit as ADS_WallMount.aimHandMount does.
--- Flat walls that ADS turns down for the land they are on come here too.
local WALL_SAMPLES = {-1, -0.5, 0, 0.5, 1}
local function aimUnevenWall(wall, hit, pallet, farmId, x, y, z, dx, dy, dz, reach, halfWidth, halfHeight)
    if not castAtWall(hit, x, y, z, dx, dy, dz, reach) or hit.nx * dx + hit.nz * dz >= -0.01 then
        return false
    end
    local cx, cy, cz, nx, nz, node = hit.x, hit.y, hit.z, hit.nx, hit.nz, hit.node
    local sample = {root = hit.root}
    local highest
    for step = 1, 3 do          -- the first direction is that of one board or groove
        local count, sumU, sumD, sumUU, sumUD, lowest = 0, 0, 0, 0, 0, math.huge
        highest = -math.huge
        for _, i in ipairs(WALL_SAMPLES) do
            for _, j in ipairs(WALL_SAMPLES) do
                local u = i * halfWidth
                if not castAtWall(sample, cx + nx * WALL_AHEAD + nz * u, cy + j * halfHeight, cz + nz * WALL_AHEAD - nx * u, -nx, 0, -nz, 2 * WALL_AHEAD) then
                    return false
                end
                local target = g_currentMission:getNodeObject(sample.node)
                if target ~= nil and target.getOwnerFarmId ~= nil and not g_currentMission.accessHandler:canFarmAccess(farmId, target) then
                    return false
                end
                local depth = WALL_AHEAD - sample.distance
                count, sumU, sumD, sumUU, sumUD = count + 1, sumU + u, sumD + depth, sumUU + u * u, sumUD + u * depth
                lowest, highest = math.min(lowest, depth), math.max(highest, depth)
            end
        end
        local slope = (sumUD - sumU * sumD / count) / (sumUU - sumU * sumU / count)
        -- Grooves never come out quite even, so the third time will do
        if math.abs(slope) < 0.01 or step == 3 then
            if highest - lowest > WALL_UNEVEN then
                return false
            end
            break
        elseif math.abs(slope) > 2 then
            return false
        end
        -- Depth grows along the wall: turn towards the side that lies further back
        local tx, tz = nx - slope * nz, nz + slope * nx
        local length = MathUtil.vector2Length(tx, tz)
        nx, nz = tx / length, tz / length
    end
    hit.node, hit.distance = node, 0
    hit.x, hit.y, hit.z, hit.nx, hit.nz = cx + nx * highest, cy, cz + nz * highest, nx, nz
    hit.clearance = 0.001
    hit.px, hit.py, hit.pz = hit.x + nx * hit.clearance, cy, hit.z + nz * hit.clearance
    hit.yaw = MathUtil.getYRotationFromDirection(nx, nz)
    return cy - halfHeight >= getTerrainHeightAtWorldPos(g_terrainNode, hit.x, cy, hit.z)
        and (wall.canUseWallPose(hit, farmId, hit.px, hit.py, hit.pz)
            or pallet[SPEC].onUnownedLand and getMayUseLand(pallet, farmId, hit.px, hit.pz) and getMayUseLand(pallet, farmId, hit.x, hit.z))
end

local function getCanSeePallet(pallet, player)
    local wall, config = getWallRules()
    return wall ~= nil and wall.canSeePackage(pallet, player, config.PLAYER_EYE_HEIGHT_M)
end

local function getIsWallInReach(pallet, player, x, y, z)
    local _, config = getWallRules()
    if config == nil then
        return false
    end
    local px, py, pz = localToWorld(pallet.rootNode, 0, pallet.size.height * 0.5, 0)
    local ex, ey, ez = localToWorld(player.rootNode, 0, config.PLAYER_EYE_HEIGHT_M, 0)
    return MathUtil.vector3Length(x - px, y - py, z - pz) <= config.WALL_REACH_FROM_PACKAGE_M
        and MathUtil.vector3Length(x - ex, y - ey, z - ez) <= config.PLAYER_REACH_M
end

--- From the player's body to the same side of the same wall, not through a wall or around it.
local wallSight = {}
local function getCanSeeWall(wall, config, player, hit)
    local ex, ey, ez = localToWorld(player.rootNode, 0, config.PLAYER_EYE_HEIGHT_M, 0)
    local dx, dy, dz = hit.x - ex, hit.y - ey, hit.z - ez
    local distance = MathUtil.vector3Length(dx, dy, dz)
    if distance <= WALL_TOLERANCE then
        return false
    end
    if hit.isUneven then
        return castAtWall(wallSight, ex, ey, ez, dx / distance, dy / distance, dz / distance, distance + WALL_UNEVEN + WALL_TOLERANCE)
            and MathUtil.vector3Length(wallSight.x - hit.x, wallSight.y - hit.y, wallSight.z - hit.z) <= WALL_UNEVEN + WALL_TOLERANCE
            and wallSight.nx * hit.nx + wallSight.nz * hit.nz > 0
    end
    wallSight.obstacleMask = hit.obstacleMask
    return wall.probeWall(wallSight, ex, ey, ez, dx / distance, dy / distance, dz / distance, distance + WALL_TOLERANCE)
        and MathUtil.vector3Length(wallSight.x - hit.x, wallSight.y - hit.y, wallSight.z - hit.z) <= WALL_TOLERANCE
        and wallSight.nx * hit.nx + wallSight.nz * hit.nz >= 0.98
end

--- The text for a wall that is refused for whose it is, or nil.
local function getWallReason(wall, pallet, farmId, hit)
    local target = g_currentMission:getNodeObject(hit.node)
    if target ~= nil and target.getOwnerFarmId ~= nil and target:getOwnerFarmId() ~= FarmManager.SPECTATOR_FARM_ID
        and not g_currentMission.accessHandler:canFarmAccess(farmId, target) then
        return "psa_delivery_otherFarm"
    end
    if wall.canUseWallPose(hit, farmId, hit.x, hit.y, hit.z) then
        return nil
    end
    local isAllowed, _, reason = getMayUseLand(pallet, farmId, hit.x, hit.z)
    return not isAllowed and reason or nil
end

--- Looks along a ray for a wall that will do. hit.px, py, pz and yaw are then where the unit goes. hit.reason is the text that
--- says why it won't do, if there is a special one.
local function getWallFit(placeable, pallet, player, hit, x, y, z, dx, dy, dz, reach)
    local wall, config = getWallRules()
    local boxes = getBoxes(placeable)
    if wall == nil or #boxes == 0 then
        return false
    end
    local support = boxes[1]
    hit.root, hit.node, hit.isUneven, hit.reason = placeable.rootNode, nil, false, nil
    local halfWidth, halfHeight, farmId = (support.max[1] - support.min[1]) * 0.5, (support.max[2] - support.min[2]) * 0.5, pallet:getOwnerFarmId()
    local isFlat = wall.aimHandMount(hit, farmId, x, y, z, dx, dy, dz, reach, halfWidth, halfHeight)
    if not isFlat then
        hit.isUneven = aimUnevenWall(wall, hit, pallet, farmId, x, y, z, dx, dy, dz, reach, halfWidth, halfHeight)
        if not hit.isUneven and hit.node ~= nil then
            hit.px, hit.py, hit.pz = hit.x + hit.nx * 0.001, hit.y, hit.z + hit.nz * 0.001
            hit.yaw = MathUtil.getYRotationFromDirection(hit.nx, hit.nz)
            hit.reason = getWallReason(wall, pallet, farmId, hit)
        end
    end
    if not (isFlat or hit.isUneven)
        or not getIsWallInReach(pallet, player, hit.px, hit.py, hit.pz) or not getCanSeeWall(wall, config, player, hit) then
        return false
    end
    for _, box in ipairs(boxes) do
        local min, max, near = box.min, box.max, math.max(box.min[3], WALL_GAP)
        if not wall.isSpaceFree(hit, (max[1] - min[1]) * 0.5, (max[2] - min[2]) * 0.5, (max[3] - near) * 0.5,
            (max[2] + min[2]) * 0.5, (max[3] + near) * 0.5, (max[1] + min[1]) * 0.5) then
            return false
        end
    end
    -- One that was installed in this frame may not be in the physics yet.
    for _, list in ipairs({PowerStorage.getInverters(), PowerMonitor.getMonitors()}) do
        for object in pairs(list) do
            if isLive(object) then
                local ox, oy, oz = getWorldTranslation(object.rootNode)
                if MathUtil.vector3Length(ox - hit.px, oy - hit.py, oz - hit.pz) < MIN_WALL_DISTANCE then
                    return false
                end
            end
        end
    end
    return true
end

local function getIsInReach(pallet, player, x, y, z)
    if pallet[SPEC].isOnWall then
        return getIsWallInReach(pallet, player, x, y, z) and getCanSeePallet(pallet, player)
    end
    local px, py, pz = localToWorld(player.rootNode, 0, EYE_HEIGHT, 0)
    return MathUtil.vector3Length(x - px, y - py, z - pz) <= PLACE_REACH
        and getDistanceToPallet(pallet, x, y, z) <= PLACE_REACH
end

-- ----------------------------------------------------------
--  Server: swap the vehicle for the placeable
-- ----------------------------------------------------------
local function isFinite(value)
    return type(value) == "number" and value > -math.huge and value < math.huge
end

local function getCanInstall(order)
    local pallet, player, connection = order.pallet, order.player, order.connection
    if g_currentMission == nil or g_currentMission.isExitingGame or not getCanUsePallet(pallet, player, getLeash(pallet))
        or player.farmId ~= order.farmId or not getMayBuild(player, connection)
        or not getIsInReach(pallet, player, order.x, order.y, order.z) then
        return false
    end
    if connection ~= nil and g_currentMission.playerSystem:getPlayerByConnection(connection) ~= player then
        return false
    end
    local canisters = getAds("ADS_Canisters")
    return canisters == nil or canisters.getHeldByPlayer == nil or canisters.getHeldByPlayer(pallet) == nil
end

local function getHasMoved(order)
    local px, py, pz = getWorldTranslation(order.pallet.rootNode)
    return MathUtil.vector3Length(px - order.px, py - order.py, pz - order.pz) > MAX_PALLET_MOVE
end

--- ADS asks this while the wrench is at work.
local function getCanContinueWork(order)
    return getCanInstall(order) and not getHasMoved(order)
end

local function finishOrder(order, isInstalled)
    local spec = isLive(order.pallet) and order.pallet[SPEC] or nil
    if spec ~= nil and spec.order == order then
        spec.order = nil
    end
    local wall, isSilent = order.usesWrench and getWrenchWork() or nil, false
    if wall ~= nil then
        local isCurrent = spec ~= nil and getOrder(order.pallet) == order
        -- Walked away, wrench put down: ADS says nothing then. Neither if it has dropped the work before.
        isSilent = not isCurrent or not isInstalled and not wall.canContinueInstallation(order)
        if isCurrent then
            local status = getAds("ADS_DismantleEvent")
            wall.finishInstallation(order, isInstalled and status.INSTALLED or isSilent and status.CANCELLED or nil)
        end
    end
    if isInstalled then
        return
    end
    if order.placeable ~= nil and isLive(order.placeable) then
        order.placeable:delete()
    end
    if isSilent or g_currentMission == nil or g_currentMission.isExitingGame then
        return
    end
    if order.connection == nil then
        StorageDelivery.showDenied()
    elseif g_currentMission.playerSystem:getPlayerByConnection(order.connection) == order.player then
        order.connection:sendEvent(StorageDeliveryEvent.emptyNew())
    end
end

local function commit(order)
    local pallet, placeable = order.pallet, order.placeable
    if not isLive(placeable) or not getCanInstall(order) or getHasMoved(order) then
        return finishOrder(order, false)
    end
    placeable:setPose(order.x, order.y, order.z, 0, order.yaw, 0)
    placeable.price = pallet:getPrice()
    placeable.age = pallet.age
    copyPacks(pallet, placeable)
    -- The pallet may stand where the station goes: out of the physics before the station is in.
    pallet:removeFromPhysics()
    placeable:finalizePlacement()
    placeable:register()
    if PlantTransport.getState(pallet) ~= nil then
        StoragePowerPlant.setState(placeable, PlantTransport.getState(pallet))
    end
    finishOrder(order, true)
    -- delete() is carried out later. A save until then must not hold both.
    pallet.isVehicleSaved = false
    pallet:delete()
end

function StorageDelivery:onPlaceableLoaded(placeable, loadingState, order)
    order.placeable = placeable
    if loadingState ~= PlaceableLoadingState.OK or not isLive(placeable) or not getCanInstall(order) then
        return finishOrder(order, false)
    end
    if order.pallet[SPEC].isOnWall then
        local dx, dz, hit = math.sin(order.yaw), math.cos(order.yaw), {}
        if not getWallFit(placeable, order.pallet, order.player, hit, order.x + dx * WALL_PROBE, order.y, order.z + dz * WALL_PROBE,
                -dx, 0, -dz, 2 * WALL_PROBE + WALL_UNEVEN) then
            return finishOrder(order, false)
        end
        order.x, order.y, order.z, order.yaw = hit.px, hit.py, hit.pz, hit.yaw
        return commit(order)
    end
    local fits, y, leveling = getFit(placeable, order.pallet, order.farmId, order.x, order.y, order.z, order.yaw)
    if not fits then
        return finishOrder(order, false)
    end
    order.y = y
    placeable:setPose(order.x, y, order.z, 0, order.yaw, 0)
    if leveling == nil then
        return commit(order)
    end
    placeable:applyDeformation(false, function(errorCode)
        -- Flat ground that may not be changed (under a roof without a floor) will do as it is.
        if errorCode ~= TerrainDeformation.STATE_SUCCESS and leveling == "must" then
            return finishOrder(order, false)
        end
        commit(order)
    end)
end

function StorageDelivery.installServer(pallet, player, x, y, z, yaw, connection)
    if g_server == nil or pallet == nil or not isLive(pallet) or pallet[SPEC] == nil or getOrder(pallet) ~= nil
        or not isFinite(x) or not isFinite(y) or not isFinite(z) or not isFinite(yaw) then
        return false
    end
    local order = {pallet = pallet, box = pallet, player = player, connection = connection, farmId = player.farmId,
        x = x, y = y, z = z, yaw = yaw}
    if not getCanInstall(order) then
        return false
    end
    order.px, order.py, order.pz = getWorldTranslation(pallet.rootNode)
    local data = getProductData(pallet, PlaceablePropertyState.OWNED, x, y, z, yaw)
    if data == nil then
        return false
    end
    local wall = getWrenchWork()
    if wall ~= nil then
        -- Loads the unit once the wrench is done.
        order.usesWrench = true
        return wall.startInstallation(order, data, getCanContinueWork, StorageDelivery.onPlaceableLoaded)
    end
    pallet[SPEC].order = order
    data:load(StorageDelivery.onPlaceableLoaded, StorageDelivery, order)
    return true
end

-- ----------------------------------------------------------
--  Preview
-- ----------------------------------------------------------
function StorageDelivery.showDenied(reason)
    if g_currentMission == nil or g_currentMission.isExitingGame or g_localPlayer == nil then
        return
    end
    local wall = getWrenchWork()
    if wall ~= nil then
        wall.stopInstallation(StorageDelivery)
    end
    g_currentMission:showBlinkingWarning(g_i18n:getText(reason or "psa_delivery_blocked"), 2500)
end

local function setGhostMaterial(node, material)
    local num = 0
    if getHasClassId(node, ClassIds.SHAPE) then
        for slot = 0, getNumOfMaterials(node) - 1 do
            setMaterial(node, material, slot)
        end
        num = 1
    end
    for i = 0, getNumOfChildren(node) - 1 do
        num = num + setGhostMaterial(getChildAt(node, i), material)
    end
    return num
end

local function countShapes(node)
    local num = getHasClassId(node, ClassIds.SHAPE) and 1 or 0
    for i = 0, getNumOfChildren(node) - 1 do
        num = num + countShapes(getChildAt(node, i))
    end
    return num
end

local function updateGhost()
    local root = active.placeable.rootNode
    if active.shownAllowed ~= active.isAllowed or active.numShapes ~= countShapes(root) then
        local shape = getChildAt(active.materialRoot, active.isAllowed and 0 or 1)
        active.numShapes = setGhostMaterial(root, getMaterial(shape, 0))
        active.shownAllowed = active.isAllowed
    end
end

--- Point of the ground or floor the player looks at. In front of a wall if they look at one.
local lookRay = {}
function lookRay:onHit(node, x, y, z, distance, nx, ny, nz)
    if node == 0 or getHasTrigger(node) then
        return true
    end
    if self.distance == nil or distance < self.distance then
        self.distance, self.node, self.ny = distance, node, ny
    end
    return true
end

--- Heading of the building (or other placed object) this shape belongs to.
local function getHeadingOf(node)
    local owner = node
    while owner ~= nil and owner ~= 0 do
        local object = g_currentMission:getNodeObject(owner)
        if object ~= nil and object.rootNode ~= nil then
            node = object.rootNode
            break
        end
        owner = getParent(owner)
    end
    local dx, _, dz = localDirectionToWorld(node, 0, 0, 1)
    if MathUtil.vector2Length(dx, dz) < 0.5 then
        dx, _, dz = localDirectionToWorld(node, 1, 0, 0)
    end
    return MathUtil.getYRotationFromDirection(dx, dz)
end

--- The heading to install with. When snapping, steps from the direction of the building or floor
--- last looked at, or from the map's axes.
local function getSnappedYaw()
    if not isSnapping then
        return active.yaw
    end
    local base = active.snapBase or 0
    return MathUtil.normalizeRotationForShortestPath(
        base + math.floor((active.yaw - base) / SNAP_ANGLE + 0.5) * SNAP_ANGLE, 0)
end

local function getLookPoint(player)
    local x, y, z, dx, dy, dz = player.targeter:getLastLookRay()
    if x == nil then
        return nil
    end
    local px, py, pz = localToWorld(player.rootNode, 0, EYE_HEIGHT, 0)
    local reach = PLACE_REACH + MathUtil.vector3Length(x - px, y - py, z - pz)
    lookRay.distance, lookRay.node = nil, nil
    raycastAll(x, y, z, dx, dy, dz, reach, "onHit", lookRay,
        CollisionFlag.TERRAIN + CollisionFlag.STATIC_OBJECT + CollisionFlag.BUILDING + CollisionFlag.ROAD)
    local distance = lookRay.distance or reach
    if lookRay.node ~= nil and lookRay.node ~= g_terrainNode then
        active.snapBase = getHeadingOf(lookRay.node)
    end
    local hx, hy, hz = x + dx * distance, y + dy * distance, z + dz * distance
    if lookRay.distance ~= nil and math.abs(lookRay.ny or 1) < 0.5 then
        local length = math.max(MathUtil.vector2Length(dx, dz), 0.001)
        hx, hz = hx - dx / length * WALL_STEP_BACK, hz - dz / length * WALL_STEP_BACK
    end
    local floorY = getFloor(hx, hy, hz)
    if floorY == nil then
        floorY = getFloor(hx, py - EYE_HEIGHT, hz) or getTerrainHeightAtWorldPos(g_terrainNode, hx, 0, hz)
    end
    return hx, floorY, hz
end

--- Uneven ground only counts as free once the game says that it can be leveled.
local function updateLeveling(leveling)
    if leveling ~= "must" then
        active.levelPose = nil
        return true
    end
    local pose = active.levelPose
    if pose ~= nil and pose.yaw == active.shownYaw and MathUtil.vector3Length(pose.x - active.x, pose.y - active.y, pose.z - active.z) < 0.02 then
        return pose.isAllowed == true
    end
    if not active.isLevelTestRunning then
        local preview = active
        pose = {x = active.x, y = active.y, z = active.z, yaw = active.shownYaw}
        preview.levelPose, preview.isLevelTestRunning = pose, true
        preview.placeable:applyDeformation(true, function(errorCode)
            preview.isLevelTestRunning = false
            pose.isAllowed = errorCode == TerrainDeformation.STATE_SUCCESS
            if preview.isCanceled then
                StorageDelivery.deletePreview(preview)
            end
        end)
    end
    return false
end

local function updateWallPose(player)
    local x, y, z, dx, dy, dz = player.targeter:getLastLookRay()
    local _, config = getWallRules()
    if x == nil or config == nil then
        return false
    end
    -- The camera can be behind the player, the reach is still the player's.
    local ex, ey, ez = localToWorld(player.rootNode, 0, config.PLAYER_EYE_HEIGHT_M, 0)
    local reach, hit = config.PLAYER_REACH_M + MathUtil.vector3Length(x - ex, y - ey, z - ez), active.wallHit
    active.isAllowed = getWallFit(active.placeable, active.pallet, player, hit, x, y, z, dx, dy, dz, reach)
    if hit.node ~= nil then
        active.x, active.y, active.z, active.shownYaw = hit.px, hit.py, hit.pz, hit.yaw
    else
        local distance = math.min(hit.distance or reach, reach)
        active.x, active.y, active.z = x + dx * distance, y + dy * distance, z + dz * distance
        active.shownYaw = MathUtil.getYRotationFromDirection(-dx, -dz)
    end
    active.hasWall, active.reason = hit.node ~= nil, hit.reason
    active.placeable:setPreviewPosition(active.x, active.y, active.z, 0, active.shownYaw, 0)
    updateGhost()
    return true
end

local function updatePose(player)
    if active.wallHit ~= nil then
        return updateWallPose(player)
    end
    local x, y, z = getLookPoint(player)
    if x == nil then
        return false
    end
    active.x, active.y, active.z = x, y, z
    active.shownYaw = getSnappedYaw()
    local fits, fitY, leveling, reason = getFit(active.placeable, active.pallet, player.farmId, x, y, z, active.shownYaw)
    active.y, active.reason = fitY, reason
    active.placeable:setPreviewPosition(x, fitY, z, 0, active.shownYaw, 0)
    fits = fits and getIsInReach(active.pallet, player, x, fitY, z)
    active.isAllowed = fits and updateLeveling(leveling)
    updateGhost()
    return true
end

local function getCanContinue(player)
    return getCanUsePallet(active.pallet, player, getLeash(active.pallet)) and not g_gui:getIsGuiVisible() and player.targeter ~= nil
end

--- Anything of this mod in its transport form.
function StorageDelivery.isTransport(vehicle)
    return vehicle ~= nil and vehicle[SPEC] ~= nil
end

--- Is a spot being chosen? Not any more while the wrench is at work.
function StorageDelivery.isActive()
    return active ~= nil and not active.isConfirmed
end

--- Hands every unit to add(pallet, node) that could be installed here if the player had the impact wrench.
function StorageDelivery.collectWrenchHints(player, add)
    if active ~= nil or getWrenchWork() == nil or getHasRightTool(player) then
        return
    end
    for pallet in pairs(transports) do
        if getCanUsePallet(pallet, player, START_REACH, true) and getOrder(pallet) == nil and getMayBuild(player) then
            add(pallet, pallet[SPEC].node)
        end
    end
end

function StorageDelivery.getControlKey(pallet, player)
    if active == nil and pallet[SPEC] ~= nil and getOrder(pallet) == nil and getCanUsePallet(pallet, player, START_REACH)
        and getMayBuild(player) then
        return "psa_delivery_install"
    end
    return nil
end

function StorageDelivery.deletePreview(preview)
    if preview.isLevelTestRunning then
        return
    end
    if isLive(preview.placeable) then
        preview.placeable:delete()
    end
    preview.placeable = nil
    if preview.materialRoot ~= nil and not preview.isLoading then
        delete(preview.materialRoot)
        g_i3DManager:releaseSharedI3DFile(preview.materialRequest)
        preview.materialRoot = nil
    end
end

local function setPromptKeys(isOurs)
    local delivery = getAds("ADS_HeaterDelivery")
    if delivery == nil then
        return
    end
    if isOurs then
        StorageDelivery.adsAction, StorageDelivery.adsCancel = delivery.ACTION, delivery.CANCEL
        delivery.ACTION, delivery.CANCEL = "psa_delivery_confirm", "psa_delivery_cancel"
    else
        delivery.ACTION, delivery.CANCEL = StorageDelivery.adsAction, StorageDelivery.adsCancel
    end
end

local function setTurnKeysActive(isActive)
    for _, eventId in pairs({rotateEventId, snapEventId}) do
        g_inputBinding:setActionEventActive(eventId, isActive)
    end
end

function StorageDelivery.cancel()
    if active == nil then
        return
    end
    local preview = active
    active = nil
    preview.isCanceled = true
    setPromptKeys(false)
    setTurnKeysActive(false)
    if isLive(preview.placeable) then
        setVisibility(preview.placeable.rootNode, false)
    end
    StorageDelivery.deletePreview(preview)
end

function StorageDelivery:onPreviewLoaded(placeable, loadingState, preview)
    preview.placeable = placeable
    preview.isLoading = false
    if preview.isCanceled then
        return StorageDelivery.deletePreview(preview)
    end
    if loadingState ~= PlaceableLoadingState.OK or not isLive(placeable) then
        StorageDelivery.cancel()
        StorageDelivery.showDenied()
        return
    end
    copyPacks(preview.pallet, placeable)
end

function StorageDelivery.start(pallet)
    local player = g_localPlayer
    if player == nil or StorageDelivery.getControlKey(pallet, player) == nil
        or pallet[SPEC].isOnWall and not getCanSeePallet(pallet, player) then
        return false
    end
    local root, request = g_i3DManager:loadSharedI3DFile(MOD_DIR .. GHOST_FILE, false, false)
    if root == nil or root == 0 then
        return false
    end
    -- Starts out with its front to the player.
    local _, _, _, lookX, _, lookZ = player.targeter:getLastLookRay()
    local x, y, z = getWorldTranslation(pallet.rootNode)
    active = {pallet = pallet, materialRoot = root, materialRequest = request, isAllowed = false, numShapes = 0,
        yaw = MathUtil.getYRotationFromDirection(-(lookX or 0), -(lookZ or 1)), x = x, y = y, z = z, nextProbe = 0, isLoading = true,
        wallHit = pallet[SPEC].isOnWall and {} or nil}
    setPromptKeys(true)
    setTurnKeysActive(active.wallHit == nil)
    local preview = active
    local data = getProductData(pallet, PlaceablePropertyState.CONSTRUCTION_PREVIEW, x, y - 100, z, active.yaw)
    if data == nil then
        preview.isLoading = false
        StorageDelivery.cancel()
        return false
    end
    data:load(StorageDelivery.onPreviewLoaded, StorageDelivery, preview)
    return true
end

function StorageDelivery.update()
    if not StorageDelivery.isActive() then
        return
    end
    local player = g_localPlayer
    if not getCanContinue(player) then
        StorageDelivery.cancel()
        return
    end
    if active.placeable == nil or active.isLoading then
        return
    end
    if g_time >= active.nextProbe then
        active.nextProbe = g_time + PREVIEW_INTERVAL
        if not updatePose(player) then
            StorageDelivery.cancel()
            return
        end
    end
    local hud, delivery = getAds("ADS_Hud"), getAds("ADS_HeaterDelivery")
    if hud ~= nil and hud.showHandActionContext ~= nil then
        local isOnWall = active.wallHit ~= nil
        local text = active.isAllowed and active.pallet:getFullName()
            or g_i18n:getText(isOnWall and not active.hasWall and "psa_delivery_noWall" or active.reason or "psa_delivery_noRoom")
        if isSnapping and not isOnWall then
            text = text .. " (" .. g_i18n:getText("psa_delivery_snap") .. ")"
        end
        hud.showHandActionContext(text, delivery ~= nil and delivery.ICON or nil, InputAction.ACTIVATE_HANDTOOL,
            g_i18n:getText("psa_delivery_confirm"))
    end
end

function StorageDelivery.confirm()
    if not StorageDelivery.isActive() or active.placeable == nil or active.isLoading then
        return false
    end
    local player = g_localPlayer
    if not getCanContinue(player) then
        StorageDelivery.cancel()
        return false
    end
    if not updatePose(player) or not active.isAllowed then
        StorageDelivery.showDenied(active.reason)
        return false
    end
    local pallet, x, y, z, yaw = active.pallet, active.x, active.y, active.z, active.shownYaw
    local wall = getWrenchWork()
    if wall == nil then
        StorageDelivery.cancel()
    elseif wall.awaitInstallation(pallet, StorageDelivery) then
        -- The preview stays until the work is done. ADS calls cancel() then, or when it is stopped.
        active.isConfirmed = true
        setPromptKeys(false)
        setTurnKeysActive(false)
    else
        return false
    end
    if g_server == nil then
        g_client:getServerConnection():sendEvent(StorageDeliveryEvent.new(pallet, x, y, z, yaw))
    elseif not StorageDelivery.installServer(pallet, player, x, y, z, yaw, nil) then
        StorageDelivery.showDenied()
        return false
    end
    return true
end

-- ----------------------------------------------------------
--  Turning
-- ----------------------------------------------------------
function StorageDelivery:onRotate(_, inputValue)
    if active == nil then
        return
    end
    if inputValue == 0 then
        active.nextSnapStep = nil
    elseif isSnapping then
        if active.nextSnapStep == nil or g_time >= active.nextSnapStep then
            active.yaw = MathUtil.normalizeRotationForShortestPath(getSnappedYaw() + (inputValue > 0 and SNAP_ANGLE or -SNAP_ANGLE), 0)
            active.nextSnapStep = g_time + SNAP_REPEAT
            active.nextProbe = 0
        end
    else
        active.yaw = MathUtil.normalizeRotationForShortestPath(active.yaw + inputValue * ROTATE_SPEED * g_currentDt * 0.001, 0)
        active.nextProbe = 0
    end
end

local function updateSnapText()
    if snapEventId ~= nil then
        g_inputBinding:setActionEventText(snapEventId, g_i18n:getText(isSnapping and "psa_snap_turnOff" or "psa_snap_turnOn"))
    end
end

function StorageDelivery:onToggleSnap()
    if active ~= nil then
        -- Turning goes on from the direction that is shown.
        active.yaw = getSnappedYaw()
        isSnapping = not isSnapping
        active.nextProbe = 0
        updateSnapText()
    end
end

local function registerRotateAction(inputComponent)
    if not inputComponent.player.isOwner or InputAction.PSA_ROTATE == nil then
        return
    end
    g_inputBinding:beginActionEventsModification(PlayerInputComponent.INPUT_CONTEXT_NAME)
    local _, eventId = g_inputBinding:registerActionEvent(InputAction.PSA_ROTATE, StorageDelivery,
        StorageDelivery.onRotate, false, false, true, active ~= nil and active.wallHit == nil, nil, true)
    rotateEventId = eventId
    if eventId ~= nil then
        g_inputBinding:setActionEventText(eventId, g_i18n:getText("input_PSA_ROTATE"))
        g_inputBinding:setActionEventTextPriority(eventId, GS_PRIO_HIGH)
    end
    snapEventId = nil
    if InputAction.PSA_SNAP ~= nil then
        local _, id = g_inputBinding:registerActionEvent(InputAction.PSA_SNAP, StorageDelivery,
            StorageDelivery.onToggleSnap, false, true, false, active ~= nil and active.wallHit == nil, nil, true)
        snapEventId = id
        if id ~= nil then
            g_inputBinding:setActionEventTextPriority(id, GS_PRIO_HIGH)
            updateSnapText()
        end
    end
    g_inputBinding:endActionEventsModification()
end
PlayerInputComponent.registerActionEvents = Utils.appendedFunction(PlayerInputComponent.registerActionEvents, registerRotateAction)

-- ----------------------------------------------------------
--  ADS
-- ----------------------------------------------------------
function StorageDelivery.installHooks()
    local delivery = getAds("ADS_HeaterDelivery")
    if hooksInstalled or delivery == nil then
        return hooksInstalled
    end
    hooksInstalled = true

    local texts = getAds("g_i18n")
    if texts ~= nil and texts.texts ~= nil then
        for _, key in ipairs(PROMPTS) do
            texts.texts[key] = g_i18n:getText(key)
        end
    end

    local orig = {}
    for _, name in ipairs({"getControlKey", "start", "isActive", "cancel", "update", "confirm"}) do
        orig[name] = delivery[name]
    end
    delivery.getControlKey = function(package, player)
        if package ~= nil and package[SPEC] ~= nil then
            return not orig.isActive() and StorageDelivery.getControlKey(package, player) or nil
        end
        return active == nil and orig.getControlKey(package, player) or nil
    end
    delivery.start = function(package)
        if package ~= nil and package[SPEC] ~= nil then
            return not orig.isActive() and StorageDelivery.start(package)
        end
        return active == nil and orig.start(package)
    end
    delivery.isActive = function()
        return StorageDelivery.isActive() or orig.isActive()
    end
    delivery.cancel = function()
        if active ~= nil then
            StorageDelivery.cancel()
        else
            orig.cancel()
        end
    end
    -- ADS's hint about the wrench. It only exists where the wrench is needed.
    local getTutorialNode = delivery.getTutorialControlNode
    if getTutorialNode ~= nil then
        delivery.getTutorialControlNode = function(package, player)
            if package == nil or package[SPEC] == nil then
                return getTutorialNode(package, player)
            end
            return active == nil and getOrder(package) == nil and getCanUsePallet(package, player, START_REACH, true) and getMayBuild(player)
                and getCanSeePallet(package, player) and package[SPEC].node or nil
        end
    end
    delivery.update = function()
        -- ADS asks isActive() above whether a preview of its own is running. During ours it must not go on.
        if active == nil then
            orig.update()
        else
            StorageDelivery.update()
        end
    end
    delivery.confirm = function()
        if active ~= nil then
            return StorageDelivery.confirm()
        end
        return orig.confirm()
    end
    return true
end

-- ----------------------------------------------------------
--  Vehicle specialization
-- ----------------------------------------------------------
function StorageDelivery.prerequisitesPresent(specializations)
    return true
end

function StorageDelivery.initSpecialization()
    local schema = Vehicle.xmlSchema
    schema:setXMLSpecializationType("StorageDelivery")
    schema:register(XMLValueType.NODE_INDEX, "vehicle.storageDelivery#mountPoint", "Node of the install marker")
    schema:register(XMLValueType.STRING, "vehicle.storageDelivery#placeable", "Placeable XML it becomes")
    schema:register(XMLValueType.BOOL, "vehicle.storageDelivery#onWall", "It hangs on a wall", false)
    schema:register(XMLValueType.BOOL, "vehicle.storageDelivery#onUnownedLand", "It also goes on land that no farm owns", false)
    schema:register(XMLValueType.STRING, "vehicle.storageDelivery.option(?)#placeable", "Placeable XML it becomes in this design")
    schema:register(XMLValueType.BOOL, "vehicle.storageDelivery.option(?)#onWall", "It hangs on a wall", false)
    schema:setXMLSpecializationType()
end

function StorageDelivery.registerOverwrittenFunctions(vehicleType)
    SpecializationUtil.registerOverwrittenFunction(vehicleType, "getIsInUse", StorageDelivery.getIsInUse)
end

function StorageDelivery.registerEventListeners(vehicleType)
    SpecializationUtil.registerEventListener(vehicleType, "onLoad", StorageDelivery)
    SpecializationUtil.registerEventListener(vehicleType, "onDelete", StorageDelivery)
end

function StorageDelivery:getIsInUse(superFunc, connection)
    return getOrder(self) ~= nil or superFunc(self, connection)
end

function StorageDelivery:onLoad(savegame)
    local spec = self[SPEC]
    local xmlFile, key = self.xmlFile, "vehicle.storageDelivery"
    spec.node = xmlFile:getValue(key .. "#mountPoint", nil, self.components, self.i3dMappings)
    spec.onUnownedLand = xmlFile:getValue(key .. "#onUnownedLand", false)
    if xmlFile:hasProperty(key .. ".option(0)") then
        key = string.format("%s.option(%d)", key, (self.configurations ~= nil and self.configurations.design or 1) - 1)
    end
    local filename = xmlFile:getValue(key .. "#placeable")
    spec.placeable = filename ~= nil and Utils.getFilename(filename, self.baseDirectory) or nil
    spec.isOnWall = xmlFile:getValue(key .. "#onWall", false)
    if spec.node == nil then
        Logging.xmlWarning(xmlFile, "vehicle.storageDelivery needs a #mountPoint")
    elseif StorageDelivery.installHooks() then
        -- Name and layout ADS looks for when it draws the marker.
        self.adsHeaterDelivery = {node = spec.node, model = "powerStorage"}
        transports[self] = true
        -- ADS only looks for boxes while it knows of at least one.
        local wall = getWrenchWork()
        if wall ~= nil then
            wall.packages[self] = true
        end
    end
end

function StorageDelivery:onDelete()
    transports[self] = nil
    local wall = getWrenchWork()
    if wall ~= nil and self.adsHeaterDelivery ~= nil then
        wall.unregisterPackage(self)
    end
    if active ~= nil and active.pallet == self then
        StorageDelivery.cancel()
    end
    self.adsHeaterDelivery = nil
end

-- ----------------------------------------------------------
--  Network event: pallet and pose to the server, a refusal back
-- ----------------------------------------------------------
StorageDeliveryEvent = {}
local StorageDeliveryEvent_mt = Class(StorageDeliveryEvent, Event)
InitEventClass(StorageDeliveryEvent, "StorageDeliveryEvent")

function StorageDeliveryEvent.emptyNew()
    return Event.new(StorageDeliveryEvent_mt)
end

function StorageDeliveryEvent.new(pallet, x, y, z, yaw)
    local self = StorageDeliveryEvent.emptyNew()
    self.pallet, self.x, self.y, self.z, self.yaw = pallet, x, y, z, yaw
    return self
end

function StorageDeliveryEvent:writeStream(streamId, connection)
    if not connection:getIsServer() then
        return
    end
    NetworkUtil.writeNodeObject(streamId, self.pallet)
    streamWriteFloat32(streamId, self.x)
    streamWriteFloat32(streamId, self.y)
    streamWriteFloat32(streamId, self.z)
    streamWriteFloat32(streamId, self.yaw)
end

function StorageDeliveryEvent:readStream(streamId, connection)
    if connection:getIsServer() then
        StorageDelivery.showDenied()
        return
    end
    local pallet = NetworkUtil.readNodeObject(streamId)
    local x, y, z = streamReadFloat32(streamId), streamReadFloat32(streamId), streamReadFloat32(streamId)
    local yaw = streamReadFloat32(streamId)
    local mission = g_currentMission
    if mission == nil or mission.isExitingGame then
        return
    end
    local player = mission.playerSystem:getPlayerByConnection(connection)
    if player ~= nil and not StorageDelivery.installServer(pallet, player, x, y, z, yaw, connection) then
        connection:sendEvent(StorageDeliveryEvent.emptyNew())
    end
end
