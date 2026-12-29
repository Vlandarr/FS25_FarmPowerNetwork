-- ==========================================================
--  StorageTrailerLock
--  The skid locks onto the Fliegl Vario V2 like the game's own 20 ft container.
--
--  The trailer has a list of lock positions, each for one container length and one setting of
--  the frame. It only takes what is in that list. Every position for the 20 ft container gets
--  a twin for the skid: same place, same frame setting, same moving locks. The skid is long in X,
--  the container in Z, so the twin is turned by 90 degrees, to the side the skid already faces.
--
--  A place that is taken by one is taken for the other. The positions of the container, the
--  container itself and all other trailers stay as they are. Runs on the server, as in the game.
--
--  Switched off. To turn it on, together with everything else for the trailer: python tools/sections.py vario on
-- ==========================================================

--[[ VARIO V2: SKID LOCKS ONTO THE TRAILER
StorageTrailerLock = {}
local M = StorageTrailerLock

local TRAILER = "data/vehicles/fliegl/varioV2/varioV2.xml"
local CONTAINER = "objects/shippingContainer/shippingContainer.xml"
local CONTAINER_20FT = 3            -- design configuration of the container
local SKID = g_currentModName .. "/storage/batterySkidTransport.xml"
local SKID_HEIGHT = 2.9

local function getSpec(trailer)
    local spec = trailer.spec_dynamicMountAttacher
    return spec ~= nil and spec.psaHasSkidPositions and spec or nil
end

function M.addPositions(trailer)
    local spec = trailer.spec_dynamicMountAttacher
    if not trailer.isServer or spec == nil or spec.lockPositions == nil or not string.endsWith(trailer.configFileName, TRAILER) then
        return
    end
    for i = 1, #spec.lockPositions do
        local position = spec.lockPositions[i]
        if position.xmlFilename == CONTAINER and position.configurations.design == CONTAINER_20FT then
            local twin = {}
            for key, value in pairs(position) do
                twin[key] = value
            end
            twin.xmlFilename, twin.configurations = SKID, {}
            twin.height = SKID_HEIGHT
            twin.jointNode = createTransformGroup("psaSkidJointNode")
            link(position.jointNode, twin.jointNode)
            setRotation(twin.jointNode, 0, math.pi * 0.5, 0)
            twin.psaContainer = position
            table.insert(spec.lockPositions, twin)
            spec.psaHasSkidPositions = true
        end
    end
end

--- Turns the free positions the way the skid stands, so that it is not swung round.
local function alignPositions(spec, object)
    for _, position in ipairs(spec.lockPositions) do
        if position.psaContainer ~= nil and not position.state then
            local dx = localDirectionToLocal(object.rootNode, position.psaContainer.jointNode, 0, 0, 1)
            setRotation(position.jointNode, 0, dx >= 0 and math.pi * 0.5 or -math.pi * 0.5, 0)
        end
    end
end

--- The game clears both again: it goes by the object when it is unloaded.
local function shareState(spec)
    for _, position in ipairs(spec.lockPositions) do
        local container = position.psaContainer
        if container ~= nil then
            if position.state and not container.state then
                container.state, container.object = true, position.object
            elseif container.state and not position.state then
                position.state, position.object = true, container.object
            end
        end
    end
end

function M.addDynamicMountedObject(trailer, superFunc, object, ...)
    local spec = getSpec(trailer)
    if spec == nil then
        return superFunc(trailer, object, ...)
    end
    if object.configFileName ~= nil and string.endsWith(object.configFileName, SKID) then
        alignPositions(spec, object)
    end
    superFunc(trailer, object, ...)
    shareState(spec)
    if BatteryPackHolder.getKind(object) ~= nil then
        object.psaTrailer = trailer
        object:raiseActive()        -- MobileBatteryStorage looks after it from here
    end
end

--- Server: the trailer this skid is locked onto.
function M.getTrailerOf(vehicle)
    local trailer = vehicle.psaTrailer
    local spec = PowerStorage.isLive(trailer) and getSpec(trailer) or nil
    if spec ~= nil then
        for _, position in ipairs(spec.lockPositions) do
            if position.psaContainer ~= nil and position.state and position.object == vehicle then
                return trailer
            end
        end
    end
    vehicle.psaTrailer = nil
    return nil
end

-- Vehicle types take these over once all mods are loaded.
if DynamicMountAttacher ~= nil and DynamicMountAttacher.addDynamicMountedObject ~= nil then
    DynamicMountAttacher.onLoad = Utils.appendedFunction(DynamicMountAttacher.onLoad, M.addPositions)
    DynamicMountAttacher.addDynamicMountedObject = Utils.overwrittenFunction(DynamicMountAttacher.addDynamicMountedObject, M.addDynamicMountedObject)
else
    Logging.error("PowerStorage: the game has no DynamicMountAttacher.addDynamicMountedObject. The skid can't be locked onto the Vario V2.")
end
--]]
