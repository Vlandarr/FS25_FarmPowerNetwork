-- ==========================================================
--  StorageDismantle
--  "Remove and pack" of ADS for cabinets, skids, inverters, power monitors and used oil generators that stand or hang somewhere: with the
--  impact wrench in the hands they turn back into their transport form on the spot, ready for forks.
--
--  * ADS_WallMount.instances is ADS's list of what can be packed. Ours are added to it, so marker, prompt,
--    progress and animation are ADS's own, and nothing is offered without the wrench.
--  * ADS packs its own things into a carton on the floor beside them. Ours are larger: what stands on the
--    ground is swapped where it stands. The work on the server is therefore done here, by ADS's times
--    and with its messages (ADS_DismantleEvent).
--  * Packs, charge, wear, settings, coolant and filter stay. The used oil generator loses oil and electricity,
--    the player is asked first.
-- ==========================================================

StorageDismantle = {}
local M = StorageDismantle

local SCAN_INTERVAL = 500           -- ms, units that are new or gone
local MARKER_HEIGHT = 1.25
local MARKER_AHEAD = 0.05
local FRONT_GAP = 0.18              -- between wall or unit and the pallet in front of it
local SIDE_GAP = 0.15
local MAX_FLOOR_DIFFERENCE = 0.4    -- between the feet of the player and the floor for the pallet
local MAX_FLOOR_STEP = 0.1
local FLOOR_GAP = 0.03
local FLOOR_CLEARANCE = 0.15        -- lower things are not in the way

local marks = {}                    -- [unit] = {node, front}, those in ADS's list
local jobs = {}                     -- server: [player] = running work
local nextScan = 0
local hooksInstalled = false

local function getAds(name)
    return PowerStorage.getAds(name)
end

local function getData(unit)
    return unit[PlaceableBatteryStorage.SPEC] or unit[PowerInverter.SPEC] or unit[StoragePowerPlant.SPEC] or unit[PowerMonitor.SPEC]
end

-- ----------------------------------------------------------
--  ADS's list
-- ----------------------------------------------------------
--- In the middle of the front, at the height of the hands. Nil without solid parts in its XML. Goes with the unit.
function M.getMarkNode(unit)
    local data = getData(unit)
    local box = data.boxes ~= nil and data.boxes[1] or nil
    if data.markNode == nil and box ~= nil then
        local y = unit.adsWallMount and (box.min[2] + box.max[2]) * 0.5 or math.min(MARKER_HEIGHT, box.max[2] * 0.6)
        data.markNode = createTransformGroup("psaMark")
        link(unit.rootNode, data.markNode)
        setTranslation(data.markNode, (box.min[1] + box.max[1]) * 0.5, y, box.max[3] + MARKER_AHEAD)
    end
    return data.markNode
end

local function addMark(unit)
    local data = getData(unit)
    local node = data.pallet ~= nil and M.getMarkNode(unit) or nil
    if node ~= nil then
        marks[unit] = {node = node, front = data.boxes[1].max[3], path = data.pallet}
    end
end

local function scan(wall)
    local found = {}
    local function add(unit)
        if PowerStorage.isLive(unit) and unit.propertyState == PlaceablePropertyState.OWNED then
            found[unit] = true
        end
    end
    for unit in pairs(PowerStorage.getUnits()) do
        if PlaceableBatteryStorage.isStorage(unit) then
            add(unit)
        end
    end
    for inverter in pairs(PowerStorage.getInverters()) do
        add(inverter)
    end
    for monitor in pairs(PowerMonitor.getMonitors()) do
        add(monitor)
    end
    for plant in pairs(StoragePowerPlant.getPlants()) do
        if StoragePowerPlant.isMovable(plant) then
            add(plant)
        end
    end
    for unit in pairs(marks) do
        if not found[unit] then
            marks[unit], wall.instances[unit] = nil, nil
        end
    end
    for unit in pairs(found) do
        if marks[unit] == nil then
            addMark(unit)
        end
        if marks[unit] ~= nil and wall.instances[unit] == nil then
            wall.instances[unit] = marks[unit]
        end
    end
end

-- ----------------------------------------------------------
--  Server: where the transport form goes
-- ----------------------------------------------------------
local function getIsBelow(node, root)
    while node ~= nil and node ~= 0 do
        if node == root then
            return true
        end
        node = getParent(node)
    end
    return false
end

local probe = {}
function probe:onFloor(node, _, y, _, _, _, ny)
    if node ~= 0 and not getHasTrigger(node) and (ny == nil or ny > 0.9) and not getIsBelow(node, self.root) then
        self.y = math.max(self.y, y)
    end
    return true
end

function probe:onOverlap(node)
    if node == 0 or node == g_terrainNode or getHasTrigger(node) or getIsBelow(node, self.root) then
        return true
    end
    self.isBlocked = true
    return false
end

local function getIsFree(unit, x, y, z, yaw, size)
    probe.root, probe.isBlocked = unit.rootNode, false
    local half = (size.height - FLOOR_CLEARANCE) * 0.5
    overlapBox(x, y + FLOOR_CLEARANCE + half, z, 0, yaw, 0, size.width * 0.5, half, size.length * 0.5, "onOverlap", probe,
        CollisionFlag.STATIC_OBJECT + CollisionFlag.BUILDING + CollisionFlag.VEHICLE + CollisionFlag.DYNAMIC_OBJECT
            + CollisionFlag.TREE + (CollisionFlag.PLAYER or 0), true, true, true, true)
    return not probe.isBlocked
end

--- Height of a floor that carries the whole pallet, or nil.
local function getFloor(unit, side, depth, size, feet)
    local low, high = math.huge, -math.huge
    for _, corner in ipairs({{0, 0}, {-0.5, -0.5}, {-0.5, 0.5}, {0.5, -0.5}, {0.5, 0.5}}) do
        local x, _, z = localToWorld(unit.rootNode, side + corner[1] * size.width, 0, depth + corner[2] * size.length)
        probe.root, probe.y = unit.rootNode, getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
        raycastAll(x, feet + MAX_FLOOR_DIFFERENCE, z, 0, -1, 0, 2 * MAX_FLOOR_DIFFERENCE, "onFloor", probe,
            CollisionFlag.STATIC_OBJECT + CollisionFlag.BUILDING + (CollisionFlag.ROAD or 0))
        low, high = math.min(low, probe.y), math.max(high, probe.y)
    end
    if math.abs(low - feet) > MAX_FLOOR_DIFFERENCE or math.abs(high - feet) > MAX_FLOOR_DIFFERENCE or high - low > MAX_FLOOR_STEP then
        return nil
    end
    return high
end

--- Where it stands, else in front of it, else beside that. What hangs on a wall comes down to the floor.
local function findSpot(unit, player, size, yaw)
    local x, y, z = getWorldTranslation(unit.rootNode)
    if not unit.adsWallMount and getIsFree(unit, x, y, z, yaw, size) then
        return x, y + FLOOR_GAP, z
    end
    local depth = marks[unit].front + FRONT_GAP + size.length * 0.5
    local _, feet = getWorldTranslation(player.rootNode)
    for _, side in ipairs({0, size.width + SIDE_GAP, -size.width - SIDE_GAP}) do
        local floor = getFloor(unit, side, depth, size, feet)
        if floor ~= nil then
            x, _, z = localToWorld(unit.rootNode, side, 0, depth)
            if getIsFree(unit, x, floor, z, yaw, size) then
                return x, floor + FLOOR_GAP, z
            end
        end
    end
    return nil
end

-- ----------------------------------------------------------
--  Server: the work
-- ----------------------------------------------------------
local function getMayPack(unit, player, connection, wall)
    local node = wall.getDismantleNode(unit, player)
    return node ~= nil and unit.isServer and unit.psaTakePending == nil and unit:canBeSold()
        and unit:getSellAction() == Placeable.SELL_AND_DELETE
        and g_currentMission:getHasPlayerPermission(Farm.PERMISSION.SELL_PLACEABLE or "sellPlaceable", connection, player.farmId)
        and wall.canSeeControl(unit, player, node)
end

local function finish(job, status)
    if jobs[job.player] == job then
        jobs[job.player] = nil
    end
    job.unit.psaIsBeingPacked = nil
    local event = getAds("ADS_DismantleEvent")
    event.notify(job.player, job.connection, status)
end

local function getHasOperator(job)
    local player = job.player
    return PowerStorage.isLive(player) and player.farmId == job.farmId and player:getHeldHandTool() == job.tool
        and (job.connection == nil or g_currentMission.playerSystem:getPlayerByConnection(job.connection) == player)
end

function M.onLoaded(_, vehicles, loadingState, job)
    local event, wall = getAds("ADS_DismantleEvent"), getAds("ADS_WallMount")
    local vehicle = vehicles ~= nil and vehicles[1] or nil
    local unit = job.unit
    local isRunning = g_currentMission ~= nil and not g_currentMission.isExitingGame and jobs[job.player] == job
    local hasOperator = isRunning and getHasOperator(job) and PowerStorage.isLive(unit)
    if not hasOperator or loadingState ~= VehicleLoadingState.OK or not PowerStorage.isLive(vehicle)
        or not getMayPack(unit, job.player, job.connection, wall) or not getIsFree(unit, job.x, job.y, job.z, job.yaw, job.size) then
        if PowerStorage.isLive(vehicle) then
            vehicle:delete()
        end
        if isRunning then
            finish(job, hasOperator and event.BLOCKED or event.CANCELLED)
        end
        return
    end
    -- Not in the way of the unit it replaces until that is gone, and neither saved nor sent
    if vehicle.isAddedToPhysics then
        vehicle:removeFromPhysics()
    end
    StorageInventory.moveInto(unit, vehicle)
    marks[unit], wall.instances[unit] = nil, nil
    unit:delete(true)
    vehicle.isVehicleSaved = true
    vehicle:addToPhysics()
    vehicle:register()
    finish(job, event.DONE)
end

local function load(job)
    local unit, storeItem = job.unit, job.storeItem
    local data = VehicleLoadingData.new()
    data:setStoreItem(storeItem)
    data:setPropertyState(VehiclePropertyState.OWNED)
    data:setOwnerFarmId(unit:getOwnerFarmId())
    StorageDelivery.copyToPallet(unit, data, storeItem)
    data:setPosition(job.x, job.y, job.z)
    data:setRotation(0, job.yaw, 0)
    data:setIgnoreShopOffset(true)
    data:setIsRegistered(false)
    data:setIsSaved(false)
    data:load(M.onLoaded, M, job)
end

--- Server: starts the work. Refused when nothing can be put down there.
function M.startServer(unit, player, connection)
    local event, wall = getAds("ADS_DismantleEvent"), getAds("ADS_WallMount")
    if jobs[player] ~= nil then
        return false
    end
    local storeItem = g_storeManager:getItemByXMLFilename(marks[unit].path)
    if storeItem ~= nil and unit.psaIsBeingPacked == nil and getMayPack(unit, player, connection, wall) then
        local dx, _, dz = localDirectionToWorld(unit.rootNode, 0, 0, 1)
        local job = {unit = unit, player = player, connection = connection, storeItem = storeItem, farmId = player.farmId, tool = player:getHeldHandTool(),
            yaw = MathUtil.getYRotationFromDirection(dx, dz), size = StoreItemUtil.getSizeValues(storeItem.xmlFilename, "vehicle", 0, {}), elapsed = 0, check = 0}
        job.x, job.y, job.z = findSpot(unit, player, job.size, job.yaw)
        if job.x ~= nil then
            jobs[player], unit.psaIsBeingPacked = job, true
            event.notify(player, connection, event.STARTED, unit)
            return true
        end
    end
    event.notify(player, connection, event.BLOCKED)
    return false
end

local function advance(job, dt, wall)
    local config, event = getAds("ADS_Config").INSTALLATION_BOX, getAds("ADS_DismantleEvent")
    job.elapsed, job.check = job.elapsed + dt, job.check + dt
    local isDone = job.elapsed >= config.DISMANTLE_MS
    if not isDone and job.check < config.WORK_CHECK_MS then
        return
    end
    job.check = 0
    if not PowerStorage.isLive(job.unit) or not getHasOperator(job) or wall.getDismantleNode(job.unit, job.player) == nil then
        finish(job, event.CANCELLED)
    elseif isDone then
        job.isLoading = true
        load(job)
    end
end

function M.update(dt)
    local wall = hooksInstalled and getAds("ADS_WallMount") or nil
    if wall == nil or g_currentMission == nil or g_currentMission.isExitingGame then
        return
    end
    if g_time >= nextScan then
        nextScan = g_time + SCAN_INTERVAL
        scan(wall)
    end
    for _, job in pairs(jobs) do
        if not job.isLoading then
            advance(job, dt, wall)
        end
    end
end

-- ----------------------------------------------------------
--  ADS
-- ----------------------------------------------------------
--- Oil and electricity in the used oil generator would be lost: only after a yes.
local function ask(unit, callback)
    local state = StoragePowerPlant.isMovable(unit) and StoragePowerPlant.getState(unit) or nil
    if state == nil or state.fuel <= 0 and state.charge <= 0 then
        return callback()
    end
    YesNoDialog.show(function(_, isYes)
        if isYes then
            callback()
        end
    end, M, g_i18n:getText("psa_reset_loses") .. "\n" .. g_i18n:getText("psa_dismantle_ask"), unit:getName())
    return true
end

function M.installHooks()
    local wall, event = getAds("ADS_WallMount"), getAds("ADS_DismantleEvent")
    if hooksInstalled or wall == nil or event == nil then
        return hooksInstalled
    end
    -- An older ADS has no such work: back to the shop through ADS's inventory, as before
    for _, name in ipairs({"instances", "getDismantleNode", "requestDismantle", "canSeeControl", "getActiveDismantle"}) do
        if wall[name] == nil then
            return false
        end
    end
    hooksInstalled = true

    local getNode = wall.getDismantleNode
    wall.getDismantleNode = function(item, player, ...)
        local node = getNode(item, player, ...)
        local mark = marks[item]
        if node ~= nil and mark ~= nil then
            -- The look goes through the unit itself, so the back has to be ruled out here
            local _, _, z = worldToLocal(item.rootNode, getWorldTranslation(player.rootNode))
            if z < mark.front - 0.1 then
                return nil
            end
        end
        return node
    end

    local request = wall.requestDismantle
    wall.requestDismantle = function(item, player, connection, ...)
        if marks[item] == nil then
            return request(item, player, connection, ...)
        end
        if g_currentMission == nil or g_currentMission.isExitingGame then
            return false
        end
        if connection ~= nil then               -- what a client asked for
            return g_server ~= nil and M.startServer(item, player, connection)
        end
        if wall.getActiveDismantle() ~= nil or wall.getDismantleNode(item, player) == nil then
            return false
        end
        return ask(item, function()
            if marks[item] == nil or wall.getDismantleNode(item, player) == nil then
                return false
            elseif g_server ~= nil then
                return M.startServer(item, player, nil)
            end
            event.sendRequest(item)
            return true
        end)
    end
    return true
end

function M.reset()
    marks, jobs, nextScan = {}, {}, 0
end
