-- ==========================================================
--  StorageControls
--  Taking packs out and putting them in, with the markers, keys and firm grip of ADS.
--
--  * Pack pallet: ADS finds it by itself, as its grease cartons. Its functions are wrapped,
--    so that they know our packs. One take is one pack, from the top.
--  * Cabinet and skid, also a skid on a trailer: ADS does not look for these. Their doors and slots are offered as
--    ADS world controls, so the same button works them.
--  * The pack in the hands is a vehicle of its own, hidden by ADS while it is carried.
--    It leaves the slot at the moment the hands have it, never before.
--  * The client sends what it wants, the server checks reach, access, door and slot.
-- ==========================================================

StorageControls = {}
local M = StorageControls

local engineProject = project

local MOD_DIR = g_currentModDirectory
local ICON = "images/icons/service/consumables/battery.dds"

local HINT_ICON = "images/icons/workshop/workshop_repair.dds"
local POWER_ICON = "images/icons/service/portableEquipment/generatorSwitch.dds"
local DOOR_ICON = "icons/door.dds"           -- of this mod

local REACH = 2.6               -- eye to the marker
local SERVER_REACH = 4          -- the player moves on while the request is under way
local EYE_HEIGHT = 1.6
local SCAN_INTERVAL = 250       -- ms, nearby units
local AIM_RADIUS = 0.03         -- of the screen height
local MAX_SLOT_MARKERS = 3      -- slots shown at once, nearest to the crosshair
local CARRY_OFFSET = {0, -0.22, 0.35}

M.DOOR, M.TAKE, M.INSERT, M.SETTING, M.PUMP = 0, 1, 2, 3, 4
M.FILTER, M.HOSE, M.BALANCE, M.SERVICE = 5, 6, 7, 8       -- StorageService.lua. The hose has the event of ADS
M.MONITOR = 9                                             -- PowerMonitor.lua
M.RING = 10                                               -- RangeRing.lua, never sent to the server

local hooksInstalled = false
local nearby, nextScan = {}, 0
local shown, focus = {}, nil
local hint = nil                -- marker without a button: the impact wrench is missing, or the pack doesn't fit here

local function getAds(name)
    return PowerStorage.getAds(name)
end

--- Placed cabinet or skid, or a skid that is locked onto a trailer.
local function isUnit(object)
    return PowerStorage.getIsUnit(object)
end

--- Slot functions: a placed unit has its own, everything else is a vehicle.
local function getSlots(object)
    return PlaceableBatteryStorage.isStorage(object) and PlaceableBatteryStorage or BatteryPackHolder
end

local function getHasAccess(player, object)
    return player ~= nil and not player.isDeleted and player.farmId ~= nil and player.farmId ~= FarmManager.SPECTATOR_FARM_ID
        and g_currentMission.accessHandler:canPlayerAccess(object, player)
end

local function getHeldPack(player)
    local tool = player:getHeldHandTool()
    local canisters = getAds("ADS_Canisters")
    if tool == nil or not canisters.isCanisterHandTool(tool) then
        return nil
    end
    local pack = tool:getCanisterVehicle()
    if PowerStorage.isLive(pack) and BatteryPackHolder.getKind(pack) == "loose" then
        return pack, tool
    end
    return nil
end

local function getIsMounted(vehicle)
    return vehicle.dynamicMountObject ~= nil or vehicle.tensionMountObject ~= nil
end

local function getDistance(player, x, y, z)
    local px, py, pz = localToWorld(player.rootNode, 0, EYE_HEIGHT, 0)
    return MathUtil.vector3Length(x - px, y - py, z - pz)
end

-- ----------------------------------------------------------
--  Server
-- ----------------------------------------------------------
--- Cabinet and skid take one kind of pack.
local function getFits(pack, unit)
    return BatteryPackHolder.getPackKind(pack) == unit.powerStorage.packKind
end

local function refuse(player, connection)
    local canisters = getAds("ADS_Canisters")
    canisters.sendFeedback(player, connection, canisters.FEEDBACK.PART_UNAVAILABLE)
    return false
end

local function getCanTakeFrom(player, source, slot)
    if not PowerStorage.isLive(source) or not getHasAccess(player, source) or getSlots(source).getPack(source, slot) == nil
        or not getAds("ADS_Canisters").canTakeIntoHands(player) then
        return false
    end
    if isUnit(source) then
        return PowerStorage.getIsReachable(source, slot)
            and getDistance(player, PlaceableBatteryStorage.getMarkerPosition(source.powerStorage.packs[slot])) <= SERVER_REACH
    end
    return BatteryPackHolder.getKind(source) == "pallet" and source.propertyState == VehiclePropertyState.OWNED and not getIsMounted(source)
        and getDistance(player, getWorldTranslation(source.rootNode)) <= SERVER_REACH
end

local function onPackLoaded(_, vehicles, loadingState, args)
    local source, slot, player, connection = args.source, args.slot, args.player, args.connection
    local function discard(item)
        source.psaTakePending = nil
        if PowerStorage.isLive(item) then
            item:delete()
        end
    end
    local item = vehicles ~= nil and vehicles[1] or nil
    if loadingState ~= VehicleLoadingState.OK or not PowerStorage.isLive(item) then
        discard(item)
        return refuse(player, connection)
    end
    -- Not in the world and not in the savegame until the hands have it.
    item:removeFromPhysics()
    item:setVisibility(false)

    local function commit()
        if not PowerStorage.isLive(source) or getSlots(source).getPack(source, slot) ~= args.pack then
            return false
        end
        PowerGrid.settleAll()
        BatteryPackHolder.setSlots(item, {PowerStorage.copyPack(args.pack)})
        getSlots(source).setPack(source, slot, nil)
        item.isVehicleSaved = true
        item:register()
        source.psaTakePending = nil
        return true
    end
    if not getCanTakeFrom(player, source, slot)
        or not getAds("ADS_Canisters").gripServer(player, item, connection, {beforeGrip = commit, onFailed = discard}) then
        discard(item)
    end
end

--- Takes the pack in this slot into the player's hands.
function M.takeServer(player, source, slot, connection)
    if g_server == nil or slot == nil or source.psaTakePending or not getCanTakeFrom(player, source, slot) then
        return refuse(player, connection)
    end
    local x, y, z
    if isUnit(source) then
        x, y, z = PlaceableBatteryStorage.getMarkerPosition(source.powerStorage.packs[slot])
    else
        x, y, z = getWorldTranslation(source.rootNode)
    end
    local data = VehicleLoadingData.new()
    data:setFilename(MOD_DIR .. getSlots(source).getPack(source, slot).kind.xml)
    data:setPosition(x, y, z)
    data:setPropertyState(VehiclePropertyState.OWNED)
    data:setOwnerFarmId(source:getOwnerFarmId())
    data:setIsRegistered(false)
    data:setIsSaved(false)
    source.psaTakePending = true
    data:load(onPackLoaded, M, {source = source, slot = slot, player = player, connection = connection,
        pack = getSlots(source).getPack(source, slot)})
    return true
end

--- Puts the pack the player holds into this slot.
function M.insertServer(player, unit, slot, connection)
    local pack, tool = getHeldPack(player)
    if g_server == nil or pack == nil or not PowerStorage.isLive(unit) or not isUnit(unit) or not getHasAccess(player, unit)
        or not getFits(pack, unit) or pack:getOwnerFarmId() ~= unit:getOwnerFarmId() or unit.psaTakePending
        or not PowerStorage.getIsReachable(unit, slot) or getSlots(unit).getPack(unit, slot) ~= nil
        or getDistance(player, PlaceableBatteryStorage.getMarkerPosition(unit.powerStorage.packs[slot])) > SERVER_REACH then
        return refuse(player, connection)
    end
    local canisters = getAds("ADS_Canisters")
    if not canisters.storeHeldServer(player, tool, pack) then
        return refuse(player, connection)
    end
    PowerGrid.settleAll()
    getSlots(unit).setPack(unit, slot, PowerStorage.copyPack(BatteryPackHolder.getPack(pack, 1)))
    canisters.clearStoredServer(pack)
    -- delete() is carried out later. A save until then must not hold both.
    pack.isVehicleSaved = false
    pack:delete()
    return true
end

function M.setDoorServer(player, unit, index, isOpen)
    if g_server == nil or not PowerStorage.isLive(unit) or not PowerStorage.getIsAccessible(unit) or not getHasAccess(player, unit) then
        return false
    end
    local door = unit.powerStorage.doors[index]
    if door == nil or getDistance(player, getWorldTranslation(door.node)) > SERVER_REACH + 1 then
        return false
    end
    unit.powerStorage.setDoor(unit, index, isOpen)
    return true
end

--- Switch and settings on the panel. Every press is the next choice, or the one before.
function M.setSettingServer(player, unit, index, isReverse)
    if g_server == nil or not PowerStorage.isLive(unit) or not PowerStorage.getIsAccessible(unit) or not getHasAccess(player, unit)
        or not StorageSettings.getIsPanelOpen(unit) then
        return false
    end
    local entry = unit.powerStorage.panel.entries[index]
    if entry == nil or getDistance(player, PlaceableBatteryStorage.getMarkerPosition(entry)) > SERVER_REACH then
        return false
    end
    -- What ran until now ran with the settings until now.
    PowerGrid.settleAll()
    StorageSettings.change(unit.powerStorage.settings, index, isReverse)
    StorageSettings.showSwitch(unit)
    unit.powerStorage.onSettings(unit)
    return true
end

function M.requestServer(player, action, unit, index, isOpen, connection)
    if action == M.DOOR then
        return M.setDoorServer(player, unit, index, isOpen)
    elseif action == M.TAKE then
        return M.takeServer(player, unit, index, connection)
    elseif action == M.INSERT then
        return M.insertServer(player, unit, index, connection)
    elseif action == M.SETTING then
        return M.setSettingServer(player, unit, index, isOpen)
    elseif action == M.PUMP then
        return UsedOilTank.toggleServer(player, unit)
    elseif action == M.MONITOR then
        return PowerMonitor.pressServer(player, unit, index, isOpen)
    elseif action >= M.FILTER and action < M.MONITOR then
        return StorageService.requestServer(player, action, unit, connection)
    end
    return false
end

-- ----------------------------------------------------------
--  Client: doors and slots of units nearby
-- ----------------------------------------------------------
local function scan(player)
    nearby = {}
    local px, _, pz = getWorldTranslation(player.rootNode)
    for unit in pairs(PowerStorage.getUnits()) do
        if PowerStorage.isLive(unit) and getHasAccess(player, unit) then
            local x, _, z = getWorldTranslation(unit.rootNode)
            if (x - px) ^ 2 + (z - pz) ^ 2 < 7 ^ 2 then
                table.insert(nearby, unit)
            end
        end
    end
end

--- One point per door or slot, always the same table, as ADS compares them.
local function getPoint(unit, entry, action, index)
    local point = entry.psaPoint
    if point == nil then
        point = {item = unit, control = entry, index = index, icon = ICON, isPowerStorage = true, kind = "powerStorage"}
        entry.psaPoint = point
    end
    point.action = action
    return point
end

--- Distance to the crosshair, or nil when it can't be seen on the screen.
local function projectAt(point, camera, x, y, z)
    local _, _, depth = worldToLocal(camera, x, y, z)
    if depth >= 0 then
        return nil
    end
    local sx, sy = engineProject(x, y, z)
    if sx <= 0 or sx >= 1 or sy <= 0 or sy >= 1 then
        return nil
    end
    point.x, point.y = sx, sy
    point.aim = math.sqrt(((0.5 - sx) * g_screenAspectRatio) ^ 2 + (0.5 - sy) ^ 2)
    return point.aim
end

--- As projectAt, also nil when the marker is out of reach or behind the unit.
local function projectPoint(point, player, camera)
    local x, y, z = PlaceableBatteryStorage.getMarkerPosition(point.control)
    if getDistance(player, x, y, z) > REACH then
        return nil
    end
    local _, _, markerZ = worldToLocal(point.item.rootNode, x, y, z)
    local _, _, playerZ = worldToLocal(point.item.rootNode, getWorldTranslation(player.rootNode))
    if playerZ < markerZ - 0.1 then
        return nil
    end
    return projectAt(point, camera, x, y, z)
end

local function updateFocus()
    for _, point in ipairs(shown) do
        if point.aim <= AIM_RADIUS and (focus == nil or point.aim < focus.aim) then
            focus = point
        end
    end
end

--- Units that wait to be installed, when ADS wants the impact wrench for it and the player has something else or nothing.
local function updateHint(player, camera)
    StorageDelivery.collectWrenchHints(player, function(pallet, node)
        local point = {icon = HINT_ICON, text = g_i18n:getText("psa_delivery_needsWrench")}
        if projectAt(point, camera, getWorldTranslation(node)) ~= nil and (hint == nil or point.aim < hint.aim) then
            hint = point
        end
    end)
end

local function updatePoints(player)
    shown, focus, hint = {}, nil, nil
    local camera = g_cameraManager:getActiveCamera()
    if player == nil or camera == nil or camera == 0 or player.rootNode == nil or player.rootNode == 0 or player:getIsInVehicle()
        or g_gui:getIsGuiVisible() or player:getAreHandsHoldingObject() then
        StorageWheel.close()
        return
    end
    updateHint(player, camera)
    local held = player:getHeldHandTool()
    local heldPack = held ~= nil and getHeldPack(player) or nil
    local function collect(point, x, y, z)
        if projectAt(point, camera, x, y, z) ~= nil then
            point.label = "psa_" .. (point.action or "pour")
            table.insert(shown, point)
        end
    end
    if heldPack == nil then
        UsedOilTank.collectPoints(player, held, collect)
    end
    if held == nil then
        PowerMonitor.collectPoints(player, collect)
        RangeRing.collectPoints(player, collect)
    end
    local careKind = heldPack == nil and StorageService.getHeldKind(held) or nil
    if held ~= nil and heldPack == nil and careKind == nil then
        updateFocus()
        StorageWheel.close()
        return
    end
    local numDone = #shown
    if g_time >= nextScan then
        nextScan = g_time + SCAN_INTERVAL
        scan(player)
    end
    local slots = {}
    for _, unit in ipairs(nearby) do
        if PowerStorage.isLive(unit) then
            for i, door in ipairs(PowerStorage.getIsAccessible(unit) and unit.powerStorage.doors or {}) do
                local point = getPoint(unit, door, M.DOOR, i)
                if projectPoint(point, player, camera) ~= nil then
                    point.text = g_i18n:getText(door.isOpen and "psa_door_close" or "psa_door_open")
                    point.icon = StorageWheel.getOwnIcon(DOOR_ICON)
                    table.insert(shown, point)
                end
            end
            local hasPanel = heldPack == nil and PowerStorage.getIsAccessible(unit) and StorageSettings.getIsPanelOpen(unit)
            if hasPanel then
                StorageService.collectPoints(unit, held, careKind, function(entry, action, text, icon)
                    local point = getPoint(unit, entry, action, 1)
                    if projectPoint(point, player, camera) ~= nil then
                        point.text, point.icon = text, icon
                        table.insert(shown, point)
                    end
                end)
            end
            if hasPanel and held == nil then
                local panel = unit.powerStorage.panel
                local power, menu = getPoint(unit, panel.entries[StorageSettings.POWER], M.SETTING, StorageSettings.POWER), getPoint(unit, panel.menu, M.SETTING, 0)
                power.icon, power.text = POWER_ICON, StorageSettings.getText(unit.powerStorage.settings, StorageSettings.POWER)
                menu.icon, menu.isMenu = StorageWheel.getOwnIcon(StorageWheel.ICON), true
                for _, point in ipairs({power, menu}) do
                    if projectPoint(point, player, camera) ~= nil then
                        table.insert(shown, point)
                    end
                end
            end
            for i, entry in ipairs(careKind == nil and unit.powerStorage.packs or {}) do
                local pack = unit.powerStorage.slots[i]
                if (pack == nil) == (heldPack ~= nil) and PowerStorage.getIsReachable(unit, i) then
                    local point = getPoint(unit, entry, heldPack ~= nil and M.INSERT or M.TAKE, i)
                    local aim = projectPoint(point, player, camera)
                    if aim ~= nil and heldPack ~= nil and not getFits(heldPack, unit) then
                        if hint == nil or aim < hint.aim then
                            hint = {x = point.x, y = point.y, aim = aim, icon = ICON,
                                text = string.format(g_i18n:getText("psa_pack_wrongKind"), unit.powerStorage.packKind.kWh)}
                        end
                    elseif aim ~= nil then
                        point.text = heldPack ~= nil and g_i18n:getText("psa_pack_insert")
                            or string.format(g_i18n:getText(pack.isWeakest and "psa_pack_takeWeakest" or "psa_pack_take"), pack.charge, PowerStorage.getHealth(pack) * 100)
                        table.insert(slots, point)
                    end
                end
            end
        end
    end
    table.sort(slots, function(a, b) return a.aim < b.aim end)
    for i = 1, math.min(#slots, MAX_SLOT_MARKERS) do
        table.insert(shown, slots[i])
    end
    for i = numDone + 1, #shown do
        local point = shown[i]
        point.label = "psa_" .. point.action
        point.tool, point.returning = held, held ~= nil or nil
    end
    updateFocus()
    -- An open wheel has the crosshair to itself
    focus = StorageWheel.aim(shown) or focus
    if focus ~= nil and focus.isMenu then
        focus.text = StorageWheel.getTitle(focus.item.powerStorage.settings)
    end
end

--- What the player aims at, nil for nothing. With point.tool, the tool in the hands then.
function M.getFocus()
    return focus
end

local function drawPoints(hud)
    if focus ~= nil and StorageWheel.getIsOpen(focus) then
        StorageWheel.draw(focus.item.powerStorage.settings)
        return
    end
    if hint ~= nil then
        local isAimed = focus == nil and hint.aim <= AIM_RADIUS
        hud.drawStationMarker(hint.x, hint.y, isAimed, hint.icon, isAimed and hint.text or nil)
    end
    for _, point in ipairs(shown) do
        if point ~= focus then
            hud.drawStationMarker(point.x, point.y, false, point.icon)
        end
    end
    if focus ~= nil then
        hud.drawStationMarker(focus.x, focus.y, true, focus.icon, focus.text)
    end
end

--- isOpen: a door is to be open, or a setting goes to the choice before.
local function sendRequest(player, unit, action, index, isOpen)
    if g_server ~= nil then
        M.requestServer(player, action, unit, index, isOpen, nil)
    else
        g_client:getServerConnection():sendEvent(StorageControlEvent.new(unit, action, index, isOpen))
    end
end

local function send(player, point)
    sendRequest(player, point.item, point.action, point.index, (point.action == M.DOOR or point.action == M.MONITOR) and not point.control.isOpen)
end

function M.request(player, point)
    if point.isMenu then
        StorageWheel.press(point, function(index, isReverse)
            sendRequest(player, point.item, M.SETTING, index, isReverse)
        end)
    elseif point.action == M.RING then
        RangeRing.onPressed(point.item)
    elseif point.action >= M.FILTER and point.action ~= M.MONITOR then
        StorageService.onPressed(player, point, function() send(player, point) end)
    else
        send(player, point)
    end
end

-- ----------------------------------------------------------
--  ADS
-- ----------------------------------------------------------
local function getIsStockedPallet(object)
    return BatteryPackHolder.getKind(object) == "pallet" and BatteryPackHolder.getTopSlot(object) ~= nil
end

local function hookCanisters(canisters)
    local isGrippable = canisters.isGrippable
    canisters.isGrippable = function(vehicle)
        return BatteryPackHolder.getKind(vehicle) == "loose" or getIsStockedPallet(vehicle) or isGrippable(vehicle)
    end

    local canUsePickupPoint = canisters.canUsePickupPoint
    canisters.canUsePickupPoint = function(player, vehicle)
        if BatteryPackHolder.getKind(vehicle) == nil then
            return canUsePickupPoint(player, vehicle)
        end
        return player ~= nil and not player.isDeleted and getIsStockedPallet(vehicle) and player:getHeldHandTool() == nil
            and not player:getAreHandsHoldingObject() and getCanTakeFrom(player, vehicle, BatteryPackHolder.getTopSlot(vehicle))
    end

    local getText = canisters.getTakeInHandText
    canisters.getTakeInHandText = function(vehicle)
        if BatteryPackHolder.getKind(vehicle) ~= nil then
            local slot = BatteryPackHolder.getTopSlot(vehicle)
            local pack = slot ~= nil and BatteryPackHolder.getPack(vehicle, slot) or nil
            if pack ~= nil then
                return string.format(g_i18n:getText("psa_pack_take"), pack.charge, PowerStorage.getHealth(pack) * 100)
            end
        end
        return getText(vehicle)
    end

    -- The hand proxy of ADS without a model of its own. The pack is copied into it.
    local getFilename = canisters.getHandToolFilenameFor
    canisters.getHandToolFilenameFor = function(vehicle)
        if BatteryPackHolder.getKind(vehicle) == "loose" then
            return canisters.CARTRIDGE_HAND_FILENAME
        end
        return getFilename(vehicle)
    end

    local applyVisuals = canisters.applyCarryVisuals
    canisters.applyCarryVisuals = function(item, handTool, gripNode)
        if BatteryPackHolder.getKind(item) ~= "loose" then
            return applyVisuals(item, handTool, gripNode)
        end
        if handTool == nil or not handTool.isClient or handTool.adsCarryVisual ~= nil or item.isDeleted
            or g_dedicatedServer ~= nil then
            return
        end
        local visual = I3DUtil.indexToObject(item.components, "visual", item.i3dMappings)
        if visual == nil or visual == 0 then
            return
        end
        local root = createTransformGroup("heldPack")
        link(gripNode, root)
        setTranslation(root, CARRY_OFFSET[1], CARRY_OFFSET[2], CARRY_OFFSET[3])
        local copy = clone(visual, false, false, false)
        link(root, copy)
        setTranslation(copy, 0, 0, 0)
        setVisibility(copy, true)
        handTool.adsCarryVisual = root
    end

    local gripServer = canisters.gripServer
    canisters.gripServer = function(player, vehicle, connection, options)
        if BatteryPackHolder.getKind(vehicle) == "pallet" then
            return M.takeServer(player, vehicle, BatteryPackHolder.getTopSlot(vehicle), connection)
        end
        return gripServer(player, vehicle, connection, options)
    end
end

local function hookHud(hud)
    local getFocus = hud.getWorldControlFocus
    hud.getWorldControlFocus = function(player, recheck)
        local point = getFocus(player, recheck)
        if point == nil and focus ~= nil and player == g_localPlayer and focus.tool == player:getHeldHandTool()
            and PowerStorage.isLive(focus.item) then
            return focus
        end
        return point
    end

    local activate = hud.activateWorldControl
    hud.activateWorldControl = function(player, pressed, label, ...)
        if pressed == nil or not pressed.isPowerStorage then
            return activate(player, pressed, label, ...)
        end
        if focus == pressed and focus.label == label then
            M.request(player, pressed)
        end
    end

    -- ADS passes right clicks on to the wheel of its wall heater
    if hud.onHeaterRightClick ~= nil then
        local onRightClick = hud.onHeaterRightClick
        hud.onHeaterRightClick = function(isDown, isUp, ...)
            local point = focus
            if point ~= nil and point.isMenu and StorageWheel.getIsOpen(point) and PowerStorage.isLive(point.item) then
                StorageWheel.onRightClick(isDown, isUp, function(index, isReverse)
                    sendRequest(g_localPlayer, point.item, M.SETTING, index, isReverse)
                end)
                return
            end
            return onRightClick(isDown, isUp, ...)
        end
    end

    local draw = hud.draw
    hud.draw = function(...)
        draw(...)
        updatePoints(g_localPlayer)
        drawPoints(hud)
    end
end

--- A carried pack needs the primary action, or ADS never hears of the button.
local function hookHandTool(handTool)
    handTool.onRegisterActionEvents = Utils.appendedFunction(handTool.onRegisterActionEvents, function(self)
        if not self:getIsActiveForInput(true) or BatteryPackHolder.getKind(self:getCanisterVehicle()) ~= "loose" then
            return
        end
        local _, eventId = self:addActionEvent(InputAction.ACTIVATE_HANDTOOL, self, function() end, true, true, false, true, nil)
        if eventId ~= nil then
            g_inputBinding:setActionEventText(eventId, g_i18n:getText("psa_pack_insertAction"))
        end
    end)
end

function M.installHooks()
    if hooksInstalled then
        return true
    end
    local canisters, hud, handTool = getAds("ADS_Canisters"), getAds("ADS_ServicePointHud"), getAds("adsCanisterHandTool")
    if canisters == nil or hud == nil then
        return false
    end
    for _, name in ipairs({"isGrippable", "canUsePickupPoint", "getTakeInHandText", "getHandToolFilenameFor", "applyCarryVisuals",
        "gripServer", "storeHeldServer", "clearStoredServer", "canTakeIntoHands"}) do
        if canisters[name] == nil then
            Logging.error("PowerStorage: this version of Advanced Damage System has no ADS_Canisters.%s. Battery packs can't be carried.", name)
            return false
        end
    end
    hooksInstalled = true
    hookCanisters(canisters)
    if hud.getWorldControlFocus ~= nil and hud.activateWorldControl ~= nil and hud.drawStationMarker ~= nil and hud.draw ~= nil then
        hookHud(hud)
    end
    if handTool ~= nil then
        hookHandTool(handTool)
    end
    return true
end

function M.reset()
    nearby, nextScan, shown, focus, hint = {}, 0, {}, nil, nil
    StorageWheel.reset()
end

-- ----------------------------------------------------------
--  Network event: what the player wants, to the server
-- ----------------------------------------------------------
StorageControlEvent = {}
local StorageControlEvent_mt = Class(StorageControlEvent, Event)
InitEventClass(StorageControlEvent, "StorageControlEvent")

function StorageControlEvent.emptyNew()
    return Event.new(StorageControlEvent_mt)
end

function StorageControlEvent.new(unit, action, index, isOpen)
    local self = StorageControlEvent.emptyNew()
    self.unit, self.action, self.index, self.isOpen = unit, action, index, isOpen
    return self
end

function StorageControlEvent:writeStream(streamId, connection)
    NetworkUtil.writeNodeObject(streamId, self.unit)
    streamWriteUIntN(streamId, self.action, 4)
    streamWriteUInt8(streamId, self.index)
    streamWriteBool(streamId, self.isOpen == true)
end

function StorageControlEvent:readStream(streamId, connection)
    self.unit = NetworkUtil.readNodeObject(streamId)
    self.action = streamReadUIntN(streamId, 4)
    self.index = streamReadUInt8(streamId)
    self.isOpen = streamReadBool(streamId)
    self:run(connection)
end

function StorageControlEvent:run(connection)
    if self.unit == nil or g_currentMission == nil then
        return
    end
    if connection:getIsServer() then
        if self.action == M.PUMP then           -- from the server: the hand pump runs or not
            UsedOilTank.setIsPumping(self.unit, self.isOpen)
        end
        return
    end
    local player = g_currentMission.playerSystem:getPlayerByConnection(connection)
    if player ~= nil then
        M.requestServer(player, self.action, self.unit, self.index, self.isOpen, connection)
    end
end
