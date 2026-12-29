-- ==========================================================
--  UsedOilTank
--  Filling the tank of the used oil generator by hand, with the tools of ADS. Nothing empties by itself.
--
--  * Gun of the oil trolley and canister: the filler of the tank is one more target for them, next to
--    drums, standing canisters and the diesel generator. Rates, power, sounds, poses and messages are
--    those of ADS. Its functions are wrapped, any other target goes to ADS unchanged.
--  * Hand pump LP-200: pumps out of a drum beside the filler. One press at the filler starts it, the
--    next one stops it. A separate drum has the pump mounted. The pallets ADS makes when oil is
--    drained have no place for a pump, there the player holds it.
--  * Drain cart, drain pan and the waste hose of the service truck or skid: ADS moves their oil on a path of
--    its own that knows drums only. There the tank stands in as a drum (target), an object of ours with what
--    ADS asks a drum. The plant itself gets none of that, and the network sees the plant.
--  * Used oil only. The server moves it: out of the drum first, then into the tank, in one step.
--  * Cabinets and skids use the same way for their coolant (addFluid, StorageService.lua): gun, canister and
--    hand pump, no waste tools, no cap. Their marker is only there for who holds coolant.
--
--  * While any of them pours, and while the hand pump runs, the cap is off and lies behind the neck. All tools come
--    from the player's left there, on the right is a post of the frame.
--
--  XML: placeable.storagePowerPlant.filler#node, #fillType, #capNode. The opening is the origin of the node.
-- ==========================================================

UsedOilTank = {}
local M = UsedOilTank

M.INDEX = 1                     -- ADS counts drums, the tank is one
M.DRUM_RANGE = 3                -- filler to drum
M.RANGE_MARGIN = 0.5            -- once it runs
M.AIM_RADIUS = 0.25              -- crosshair to filler, waste tools

-- The cap: raised share of the motion, height, turn while it is unscrewed, place on the tank behind the neck
local CAP_MS, CAP_LIFT_SHARE, CAP_LIFT, CAP_TURN = 450, 0.45, 0.06, 1.5 * math.pi
local CAP_OFFSET = {0, -0.036, -0.2}

local SCAN_MS = 250
local EPSILON = 0.0001
local ICON = "images/icons/workshop/workshop_fluid_top_up.dds"

local hooksInstalled = false
local tanks, sessions = {}, {}
local targets = {}              -- stand-in drum -> plant
local aimed                     -- stand-in the local player's waste tool points at

local function getAds(name)
    return PowerStorage.getAds(name)
end

-- ----------------------------------------------------------
--  Tank
-- ----------------------------------------------------------
local addTarget
local getStorage

--- tank: accepts(fillType), getLevel() -> litres, capacity, add(litres, fillType), textLevel. Optional:
--- getBlock() -> name of a text while nothing may be filled in, getIsOpen(), isHidden: marker only when it is of use,
--- poses: of the tools at the opening, as ADS_Config.HAND_TOOLS.DRUM_BUNG, poseNode: what they are held to if not the node,
--- pour = {speed, seconds}: a canister pours forward in an arc and not straight down.
local function addTank(plant, node, tank)
    local control = {index = M.INDEX}
    tank.node, tank.control, tank.elapsed, tank.nextScan = node, control, 0, 0
    tank.socket = {index = M.INDEX, node = tank.poseNode or node, pose = tank.pose}
    tank.point = {item = plant, control = control, index = M.INDEX, icon = ICON}
    tanks[plant] = tank
    -- What ADS asks its targets
    plant.getFillUnitSupportsFillType = plant.getFillUnitSupportsFillType or function(_, _, type) return tank.accepts(type) end
    plant.getFullName = plant.getFullName or plant.getName
end

--- Coolant of a cabinet or skid.
function M.addFluid(unit, node, tank)
    tank.pose = "FILLER"        -- ADS: into an upright panel
    addTank(unit, node, tank)
end

function M.add(plant, node, fillType, cap)
    addTank(plant, node, {fillType = fillType, pose = "NECK", isFromLeft = true, textLevel = "psa_usedOil_level",
        cap = cap ~= nil and {node = cap, closed = {getTranslation(cap)}, turned = {getRotation(cap)}, progress = 0, heldUntil = 0} or nil,
        accepts = function(type) return type == fillType end,
        getLevel = function()
            local storage = getStorage(plant)
            return storage:getFillLevel(fillType), storage:getCapacity(fillType)
        end,
        add = function(liters)
            local storage = getStorage(plant)
            storage:setFillLevel(storage:getFillLevel(fillType) + liters, fillType)
        end})
    addTarget(plant)
end

function M.remove(plant)
    if tanks[plant] ~= nil then
        M.stop(plant, true)
        if tanks[plant].target ~= nil then
            tanks[plant].target.isDeleted = true
            targets[tanks[plant].target] = nil
        end
        tanks[plant] = nil
    end
end

local function getTank(plant)
    return plant ~= nil and tanks[plant] or nil
end

function getStorage(plant)
    return plant.spec_productionPoint.productionPoint.storage
end

function M.getLevel(plant)
    return tanks[plant].getLevel()
end

--- Litres that fit, and whether this fluid is a wrong one. fillType nil: any that is right.
local function getRoom(plant, fillType)
    if fillType ~= nil and not tanks[plant].accepts(fillType) then
        return 0, true
    end
    local level, capacity = M.getLevel(plant)
    return math.max(capacity - level, 0), false
end

--- Name of our text for why nothing can be filled in now, or nil.
local function getBlock(plant)
    return tanks[plant].getBlock ~= nil and tanks[plant].getBlock() or nil
end

--- As ADS has it for its own fillers.
local function getCanReach(plant, player, tolerance)
    if not PowerStorage.isLive(plant) or player == nil or player.isDeleted or player.rootNode == nil or player.rootNode == 0
        or player:getIsInVehicle() or player.farmId == nil or player.farmId == FarmManager.SPECTATOR_FARM_ID
        or player.farmId ~= plant:getOwnerFarmId() or tanks[plant].getIsOpen ~= nil and not tanks[plant].getIsOpen() then
        return false
    end
    local x, y, z = localToWorld(player.rootNode, 0, 1, 0)
    local nx, ny, nz = getWorldTranslation(tanks[plant].node)
    return MathUtil.vector3Length(x - nx, y - ny, z - nz) <= getAds("ADS_Config").HAND_TOOLS.GRIP_MARKER_DISTANCE + (tolerance or 0)
end

--- Only what the source gave arrives in the tank.
local function transfer(plant, source, unit, liters, sourceLiters)
    local fillType = source:getFillUnitFillType(unit)
    local amount = math.min(liters, source:getFillUnitFillLevel(unit) or 0, (getRoom(plant, fillType or false)))
    if amount <= 0 or getBlock(plant) ~= nil then
        return 0
    end
    local moved = -(source:addFillUnitFillLevel(source:getOwnerFarmId(), unit, -amount, fillType, ToolType.UNDEFINED, nil) or 0)
    if moved <= 0 then
        return 0
    end
    tanks[plant].add(moved, fillType)
    local material = getAds("ADS_ServiceMaterial")
    if material ~= nil and material.consumeCost ~= nil then
        material.consumeCost(source, moved, sourceLiters, unit)
    end
    return moved
end

--- The tank as ADS's waste tools see it: one drum that takes used oil.
function addTarget(plant)
    local tank = tanks[plant]
    local target = {isAddedToPhysics = true, isServer = plant.isServer, rootNode = tank.node}
    function target:getOwnerFarmId() return plant:getOwnerFarmId() end
    function target:getFillUnitFillType() return tank.fillType end
    function target:getFillUnitFillLevel() return (M.getLevel(plant)) end
    function target:getFillUnitCapacity() return select(2, M.getLevel(plant)) end
    function target:getFillUnitFreeCapacity(_, fillType)
        local room, isOther = getRoom(plant, fillType)
        self.isOther = isOther
        return room > EPSILON and room or 0
    end
    tank.target, targets[target] = target, plant
end

local ray = {}
function ray:hit(actor, _, _, _, distance)
    if distance < self.distance and g_currentMission:getNodeObject(actor) ~= self.plant then
        self.distance = distance
    end
    return true
end

--- Client: the tank whose filler the player looks at, with nothing in between.
local function findAimedTarget(player)
    if next(tanks) == nil or player == nil or player.targeter == nil then
        return nil
    end
    local x, y, z, dx, dy, dz = player.targeter:getLastLookRay()
    if x == nil then
        return nil
    end
    local reach = getAds("ADS_Config").OIL_DRAIN_CART.PUMP_AIM_DISTANCE
    for plant, tank in pairs(tanks) do
        local nx, ny, nz = 0, 0, 0
        if tank.target ~= nil then
            nx, ny, nz = getWorldTranslation(tank.node)
        end
        local along = (nx - x) * dx + (ny - y) * dy + (nz - z) * dz
        if tank.target ~= nil and along > 0 and along <= reach
            and MathUtil.vector3Length(x + dx * along - nx, y + dy * along - ny, z + dz * along - nz) <= M.AIM_RADIUS then
            ray.plant, ray.distance = plant, math.huge
            raycastAll(x, y, z, dx, dy, dz, along, "hit", ray, CollisionFlag.STATIC_OBJECT + CollisionFlag.BUILDING + CollisionFlag.TREE
                + CollisionFlag.VEHICLE + CollisionFlag.VEHICLE_FORK + CollisionFlag.DYNAMIC_OBJECT + CollisionFlag.TERRAIN + CollisionFlag.ROAD, false, true)
            ray.plant = nil
            if ray.distance >= along - M.AIM_RADIUS then
                return tank.target
            end
        end
    end
    return nil
end

-- ----------------------------------------------------------
--  Hand pump
-- ----------------------------------------------------------
--- The LP-200 in the player's hands.
local function getHeldPump(player)
    local canisters, tool = getAds("ADS_Canisters"), player:getHeldHandTool()
    if tool == nil or not canisters.isCanisterHandTool(tool) then
        return nil
    end
    local item = tool:getCanisterVehicle()
    return PowerStorage.isLive(item) and canisters.isDrumPump(item) and tool or nil
end

local function getIsNear(plant, node, margin)
    local x, y, z = getWorldTranslation(node)
    local tx, ty, tz = getWorldTranslation(tanks[plant].node)
    return MathUtil.vector3Length(x - tx, y - ty, z - tz) <= M.DRUM_RANGE + (margin or 0)
end

--- Can the pump work here? Separate drums have sockets, the pallets of drained oil have none.
local function getIsSource(plant, vehicle, unit, hasHeldPump, margin)
    local barrels = getAds("ADS_BarrelPallet")
    if not PowerStorage.isLive(vehicle) or vehicle[getAds("ADS_OilBarrels").PALLET_SPEC] == nil
        or vehicle.propertyState == VehiclePropertyState.SHOP_CONFIG or vehicle:getOwnerFarmId() ~= plant:getOwnerFarmId()
        or math.abs(vehicle:getLastSpeed()) >= 1 or not tanks[plant].accepts(vehicle:getFillUnitFillType(unit))
        or (vehicle:getFillUnitFillLevel(unit) or 0) <= EPSILON then
        return false
    end
    local sockets = barrels.getPumpSockets(vehicle)
    if sockets == nil then
        return hasHeldPump and getIsNear(plant, vehicle.rootNode, margin)
    end
    return sockets[unit] ~= nil and barrels.isDrumPresent(vehicle, unit) and barrels.hasPump(vehicle, unit)
        and getIsNear(plant, sockets[unit].node, margin)
end

--- Drum beside the filler this player can pump from now.
function M.findSource(plant, player)
    local hasHeldPump = getHeldPump(player) ~= nil
    if player:getHeldHandTool() ~= nil and not hasHeldPump then
        return nil
    end
    local spec = getAds("ADS_OilBarrels").PALLET_SPEC
    for _, vehicle in ipairs(g_currentMission.vehicleSystem.vehicles) do
        if vehicle[spec] ~= nil then
            local sockets = getAds("ADS_BarrelPallet").getPumpSockets(vehicle)
            for unit = 1, sockets ~= nil and #sockets or 1 do
                if (sockets == nil or sockets[unit].operatorId == nil) and getIsSource(plant, vehicle, unit, hasHeldPump) then
                    return vehicle, unit
                end
            end
        end
    end
    return nil
end

--- The lever of a mounted pump moves on all computers, and nobody else can use it meanwhile.
local function setOperator(session, id)
    local sockets = getAds("ADS_BarrelPallet").getPumpSockets(session.source)
    if sockets ~= nil and sockets[session.unit] ~= nil and PowerStorage.isLive(session.source) then
        getAds("ADS_DrumPump").setOperator(session.source, sockets[session.unit], id)
    end
end

local function setIsPumping(plant, isPumping)
    tanks[plant].isPumping = isPumping
    if g_server ~= nil and g_server.broadcastEvent ~= nil then
        g_server:broadcastEvent(StorageControlEvent.new(plant, StorageControls.PUMP, M.INDEX, isPumping))
    end
end

function M.stop(plant, isRemoved)
    local session = sessions[plant]
    if session ~= nil then
        sessions[plant] = nil
        setOperator(session, nil)
        if not isRemoved then
            setIsPumping(plant, false)
        end
    end
end

--- Server: starts the pump, or stops it when it runs.
function M.toggleServer(player, plant)
    local tank = getTank(plant)
    if g_server == nil or tank == nil or not getCanReach(plant, player, 1) then
        return false
    end
    if sessions[plant] ~= nil then
        M.stop(plant)
        return true
    end
    if getRoom(plant) <= EPSILON or getBlock(plant) ~= nil then
        return false
    end
    local source, unit = M.findSource(plant, player)
    if source == nil then
        return false
    end
    sessions[plant] = {player = player, source = source, unit = unit}
    tank.elapsed = 0
    setOperator(sessions[plant], NetworkUtil.getObjectId(plant))
    setIsPumping(plant, true)
    return true
end

--- Client: the server says so.
function M.setIsPumping(plant, isPumping)
    if getTank(plant) ~= nil then
        tanks[plant].isPumping = isPumping
    end
end

function M.getIsPumping(plant)
    return getTank(plant) ~= nil and tanks[plant].isPumping == true
end

local function smooth(t)
    return t * t * (3 - 2 * t)
end

--- Client: every frame, only while a cap is off.
local function updateCap(tank, dt)
    local cap = tank.cap
    local isHeld = tank.isPumping or g_time <= cap.heldUntil
    local progress = math.clamp(cap.progress + (isHeld and dt or -dt) / CAP_MS, 0, 1)
    if progress == cap.progress then
        return
    end
    cap.progress = progress
    local lift = smooth(math.min(progress / CAP_LIFT_SHARE, 1))
    local side = smooth(math.max((progress - CAP_LIFT_SHARE) / (1 - CAP_LIFT_SHARE), 0))
    setTranslation(cap.node, cap.closed[1] + CAP_OFFSET[1] * side, cap.closed[2] + CAP_LIFT * lift + (CAP_OFFSET[2] - CAP_LIFT) * side,
        cap.closed[3] + CAP_OFFSET[3] * side)
    setRotation(cap.node, cap.turned[1], cap.turned[2] + CAP_TURN * lift, cap.turned[3])
end

function M.update(dt)
    if g_dedicatedServer == nil then
        for _, tank in pairs(tanks) do
            if tank.cap ~= nil then
                updateCap(tank, dt)
            end
        end
    end
    for plant, session in pairs(sessions) do
        local tank, config = tanks[plant], getAds("ADS_Config").HAND_TOOLS.DRUM_PUMP
        tank.elapsed = tank.elapsed + dt
        if tank.elapsed >= config.TRANSFER_INTERVAL_MS then
            local liters = tank.elapsed * config.LITERS_PER_CYCLE / config.CYCLE_MS
            tank.elapsed = 0
            if not getCanReach(plant, session.player, 1)
                or not getIsSource(plant, session.source, session.unit, getHeldPump(session.player) ~= nil, M.RANGE_MARGIN)
                or transfer(plant, session.source, session.unit, liters, session.source:getFillUnitFillLevel(session.unit)) <= 0
                or getRoom(plant) <= EPSILON or not PowerStorage.isLive(session.source) or session.source:getFillUnitFillLevel(session.unit) <= EPSILON then
                M.stop(plant)
            end
        end
    end
end

-- ----------------------------------------------------------
--  Client: marker at the filler
-- ----------------------------------------------------------
--- Points for StorageControls. With something to pour in the hands it is a target of ADS, otherwise the hand pump.
function M.collectPoints(player, held, collect)
    if next(tanks) == nil then
        return
    end
    local canisters, pumpTool = getAds("ADS_Canisters"), getHeldPump(player)
    local isPouring = held ~= nil and pumpTool == nil and canisters.getHeldContentKey(held) ~= nil
        and (canisters.isCanisterHandTool(held) or getAds("ADS_OilBarrels").isGun(held))
    local pan = getAds("ADS_DrainPanHandTool")
    if held ~= nil and pumpTool == nil and (not isPouring or pan ~= nil and pan.getSpec(held) ~= nil) then
        return
    end
    local heldType = isPouring and canisters.getHeldPourFluid(held) or nil
    for plant, tank in pairs(tanks) do
        if getCanReach(plant, player) and not (tank.isHidden and isPouring and not tank.accepts(heldType)) then
            local point, text = tank.point, nil
            local blockText = getBlock(plant)
            local level, capacity = M.getLevel(plant)
            if isPouring then
                local block = canisters.getDrumPourBlockKey(heldType, plant, M.INDEX, player)
                point.kind, point.isPowerStorage, point.action, point.returning = "drumFill", false, nil, nil
                text = blockText ~= nil and g_i18n:getText(blockText) or block ~= nil and getAds("g_i18n"):getText(block) or nil
            else
                if g_time >= tank.nextScan or tank.scanTool ~= held then
                    tank.nextScan, tank.scanTool = g_time + SCAN_MS, held
                    tank.hasSource = M.findSource(plant, player) ~= nil
                end
                point.kind, point.isPowerStorage, point.action = "powerStorage", true, StorageControls.PUMP
                point.returning = held ~= nil or nil
                if tank.isPumping then
                    text = g_i18n:getText("psa_usedOil_stop")
                elseif blockText ~= nil then
                    text = g_i18n:getText(blockText)
                elseif tank.hasSource and capacity - level > EPSILON then
                    text = g_i18n:getText("psa_usedOil_pump")
                end
            end
            if isPouring or not tank.isHidden or tank.isPumping or tank.hasSource then
                local content = string.format(g_i18n:getText(tank.textLevel), level, capacity)
                point.text = text ~= nil and text .. " - " .. content or content
                point.tool = held
                collect(point, getWorldTranslation(tank.node))
            end
        end
    end
end

-- ----------------------------------------------------------
--  ADS
-- ----------------------------------------------------------
local NEEDED = {
    ADS_Canisters = {"getPourSocket", "canReachPourTarget", "getPourRoom", "getDrumPourTextKey", "getDrumPourBlockKey", "pourIntoDrum",
        "getDrumPourFeedback", "getPourFullFeedback", "refreshDrumPourDisplay", "getHeldContentKey", "getHeldPourFluid", "isCanisterHandTool", "isDrumPump"},
    ADS_OilBarrels = {"PALLET_SPEC", "isGun"},
    ADS_BarrelPallet = {"getPumpSockets", "hasPump", "isDrumPresent", "getWasteDrumCollider"},
    ADS_DrumPump = {"setOperator"},
    ADS_OilDrainCart = {"findWasteDrumTarget", "startPumpServer", "requestPumpStart", "updatePumpClient"},
    ADS_OilDrainCartPumpEvent = {"sendRequest"},
    ADS_UsedFluids = {"isPurchasedPallet", "addWasteToFillUnitServer"},
    ADS_DrumBung = {"writeTarget"}
}

--- ADS's hint speaks of drums. Only touched while a tool points at a tank.
local function setHint(tool)
    local pan = getAds("ADS_DrainPanHandTool")
    local spec = tool[getAds("ADS_OilBarrels").GUN_SPEC] or pan ~= nil and pan.getSpec(tool) or nil
    if aimed == nil or spec == nil then
        return
    end
    if spec.actionHintText ~= nil and spec.actionHintText ~= aimed.hint then
        aimed.hint = string.format(g_i18n:getText("psa_usedOil_level"), M.getLevel(targets[aimed]))
        spec.actionHintText = aimed.hint
    end
    local texts = getAds("g_i18n")
    if spec.actionNoticeText ~= nil and spec.actionNoticeText == texts:getText("ads_waste_pump_full") then
        spec.actionNoticeText = texts:getText(aimed.isOther and "ads_drum_pump_mismatch" or "ads_canister_pour_already_max")
    end
end

--- Drain cart, drain pan and waste hose of the service truck or skid.
local function installWasteHooks()
    local cart, fluids, barrels = getAds("ADS_OilDrainCart"), getAds("ADS_UsedFluids"), getAds("ADS_BarrelPallet")
    local findTarget = cart.findWasteDrumTarget
    cart.findWasteDrumTarget = function(player, ...)
        aimed = nil
        local pallet, index = findTarget(player, ...)
        if pallet ~= nil then
            return pallet, index
        end
        aimed = findAimedTarget(player)
        return aimed, aimed ~= nil and M.INDEX or nil
    end
    -- The request names the plant, the transfer works with the stand-in
    local start = cart.startPumpServer
    cart.startPumpServer = function(tool, player, pallet, ...)
        local tank = getTank(pallet)
        return start(tool, player, tank ~= nil and tank.target or pallet, ...)
    end
    local event = getAds("ADS_OilDrainCartPumpEvent")
    local send = event.sendRequest
    event.sendRequest = function(tool, action, pallet, ...)
        return send(tool, action, targets[pallet or false] or pallet, ...)
    end
    local bung = getAds("ADS_DrumBung")
    local write = bung.writeTarget
    bung.writeTarget = function(streamId, spec)
        local pump = spec.wastePump
        local target = pump ~= nil and pump.pallet or nil
        local plant = targets[target or false]
        if plant == nil then
            return write(streamId, spec)
        end
        pump.pallet = plant
        write(streamId, spec)
        pump.pallet = target
    end
    for _, name in ipairs({"requestPumpStart", "updatePumpClient"}) do
        local original = cart[name]
        cart[name] = function(tool, ...)
            original(tool, ...)
            setHint(tool)
        end
    end
    local isPurchased = fluids.isPurchasedPallet
    fluids.isPurchasedPallet = function(vehicle)
        return targets[vehicle or false] ~= nil or isPurchased(vehicle)
    end
    local getCollider = barrels.getWasteDrumCollider
    barrels.getWasteDrumCollider = function(vehicle, index)
        local plant = targets[vehicle or false]
        if plant ~= nil then
            return index == M.INDEX and tanks[plant].node or nil
        end
        return getCollider(vehicle, index)
    end
    local addWaste = fluids.addWasteToFillUnitServer
    fluids.addWasteToFillUnitServer = function(container, index, fillType, liters)
        local plant = targets[container or false]
        if plant == nil then
            return addWaste(container, index, fillType, liters)
        end
        local added = math.min(liters, (getRoom(plant, fillType or false)))
        if added <= 0 then
            return 0
        end
        tanks[plant].add(added, fillType)
        return added
    end
end

--- ADS tells the socket every frame that a tool is at it, and moves the tool there.
local function installCapHooks()
    local bung = getAds("ADS_DrumBung")
    if bung.hold == nil or bung.blendPose == nil then
        return              -- only looks: the cap stays on
    end
    local function getTankOf(socket)
        for _, tank in pairs(tanks) do
            if tank.socket == socket then
                return tank
            end
        end
        return nil
    end
    if bung.getPose ~= nil then
        local getPose = bung.getPose
        bung.getPose = function(socket, kind)
            local tank = getTankOf(socket)
            return tank ~= nil and tank.poses ~= nil and tank.poses[kind] or getPose(socket, kind)
        end
    end
    local hold = bung.hold
    local pours = setmetatable({}, {__mode = "k"})      -- stream of a tool = pour
    bung.hold = function(pallet, socket, stream, ...)
        local tank = getTankOf(socket)
        if stream ~= nil then
            pours[stream] = tank ~= nil and tank.pour or nil
        end
        if tank ~= nil and tank.cap ~= nil then
            tank.cap.heldUntil = g_time + getAds("ADS_Config").HAND_TOOLS.DRUM_BUNG.HOLD_MS
        end
        return hold(pallet, socket, stream, ...)
    end
    local handTool = getAds("adsCanisterHandTool")
    if handTool ~= nil and handTool.updatePourStream ~= nil then
        local updateStream = handTool.updatePourStream
        handTool.updatePourStream = function(stream, isFlowing, key, radius, exitSpeed, dt, levelExit, floorDistance, ...)
            local pour = levelExit and floorDistance ~= nil and pours[stream or false] or nil
            if pour ~= nil then
                return updateStream(stream, isFlowing, key, radius, pour[1], dt, true, 0, pour[2])
            end
            return updateStream(stream, isFlowing, key, radius, exitSpeed, dt, levelExit, floorDistance, ...)
        end
    end
    local blend, fromLeft = bung.blendPose, setmetatable({}, {__mode = "k"})
    bung.blendPose = function(tool, socket, node, spout, pose, ...)
        local tank = getTankOf(socket)
        if tank ~= nil and tank.isFromLeft then
            fromLeft[pose] = fromLeft[pose] or setmetatable({SIDE = -pose.SIDE}, {__index = pose})
            pose = fromLeft[pose]
        end
        return blend(tool, socket, node, spout, pose, ...)
    end
end

function M.installHooks()
    if hooksInstalled then
        return true
    end
    for tableName, names in pairs(NEEDED) do
        for _, name in ipairs(names) do
            if getAds(tableName) == nil or getAds(tableName)[name] == nil then
                Logging.error("PowerStorage: this version of Advanced Damage System has no %s.%s. The used oil tank can't be filled.", tableName, name)
                return false
            end
        end
    end
    hooksInstalled = true
    local canisters = getAds("ADS_Canisters")
    --- Ours for the tank, ADS's own for everything else. The target is argument number position.
    local function wrap(name, position, ours)
        local original = canisters[name]
        canisters[name] = function(...)
            if getTank((select(position, ...))) ~= nil then
                return ours(...)
            end
            return original(...)
        end
    end
    local getSocket = canisters.getPourSocket
    canisters.getPourSocket = function(target, index)
        local tank = getTank(targets[target or false] or target)
        if tank ~= nil then
            return index == M.INDEX and tank.socket or nil
        end
        return getSocket(target, index)
    end
    wrap("canReachPourTarget", 1, function(plant, index, player, tolerance) return index == M.INDEX and getCanReach(plant, player, tolerance) end)
    wrap("getPourRoom", 1, function(plant, index, fillType) return getRoom(plant, fillType or false) end)
    wrap("getDrumPourTextKey", 1, function() return "ads_ws_detail_top_up" end)
    local getBlockKey = canisters.getDrumPourBlockKey
    canisters.getDrumPourBlockKey = function(fillType, target, ...)
        local key = getBlockKey(fillType, target, ...)
        -- ADS says "this drum is full" for a target it doesn't know
        return key == "ads_waste_pump_full" and getTank(target) ~= nil and "ads_canister_pour_already_max" or key
    end
    local getFeedback = canisters.getDrumPourFeedback
    canisters.getDrumPourFeedback = function(fillType, target, index, player, feedback)
        if getTank(target) ~= nil and getBlock(target) ~= nil then
            return feedback.POUR_ENGINE_RUNNING or feedback.ENGINE_RUNNING
        end
        return getFeedback(fillType, target, index, player, feedback)
    end
    if canisters.showDrumPourBlock ~= nil then
        local show = canisters.showDrumPourBlock
        canisters.showDrumPourBlock = function(fillType, target, ...)
            local text = getTank(target) ~= nil and tanks[target].accepts(fillType) and getBlock(target) or nil
            if text ~= nil then
                g_currentMission:showBlinkingWarning(g_i18n:getText(text), 2000)
                return true
            end
            return show(fillType, target, ...)
        end
    end
    wrap("getPourFullFeedback", 1, function(_, feedback) return feedback.POUR_REACHED_MAX or feedback.REACHED_MAX end)
    wrap("pourIntoDrum", 4, function(source, unit, fillType, plant, index, liters, sourceLiters)
        return tanks[plant].accepts(fillType) and transfer(plant, source, unit, liters, sourceLiters) or 0
    end)
    local refresh = canisters.refreshDrumPourDisplay
    canisters.refreshDrumPourDisplay = function(spec)
        if getTank(spec.pourVehicle) == nil then
            return refresh(spec)
        end
        local level, capacity = M.getLevel(spec.pourVehicle)
        spec.pourCapacity, spec.pourLevel = capacity, level / capacity
    end
    installWasteHooks()
    installCapHooks()
    return true
end

function M.reset()
    tanks, sessions, targets, aimed = {}, {}, {}, nil
end
