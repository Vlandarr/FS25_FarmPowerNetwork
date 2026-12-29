-- ==========================================================
--  MobileBatteryStorage
--  The skid in its transport form, locked onto a trailer (StorageTrailerLock.lua): a storage unit
--  like a placed one. On the ground or on forks it is only cargo.
--
--  XML: vehicle.mobileStorage
--    .door(?)          #node #openRotation #markerOffset, as on the placeable
--    .panel            #switchNode #node #door #offset #scale, as on the placeable
--    .screen           #node, readout. It works in the transport form as well.
--  Packs, cables and the door of every slot are in vehicle.batteryPackHolder.
--
--  * Standing: supplies, doors and packs can be used.
--  * Driving: the doors close and the consumers go to the other storage or to the grid. What they
--    used until then is settled first, so every kWh counts once. Power from productions still goes in.
--  * The server decides, clients get lock, driving and doors.
--
--  Switched off. To turn it on, together with everything else for the trailer: python tools/sections.py vario on
-- ==========================================================

--[[ VARIO V2: SKID WORKS ON THE TRAILER
MobileBatteryStorage = {}
local M = MobileBatteryStorage

local MOD_NAME = g_currentModName
local SPEC = "spec_" .. MOD_NAME .. ".mobileStorage"
local KEY = "vehicle.mobileStorage"

local SYNC_MS = 1000            -- clients see charge changes at most this often
local RESTORE_MS = 30000        -- after loading, the trailer has this long to lock it again

M.SPEC = SPEC

function M.prerequisitesPresent(specializations)
    return true
end

function M.initSpecialization()
    local schema = Vehicle.xmlSchema
    schema:setXMLSpecializationType("MobileBatteryStorage")
    schema:register(XMLValueType.NODE_INDEX, KEY .. ".door(?)#node", "Door pivot")
    schema:register(XMLValueType.VECTOR_ROT, KEY .. ".door(?)#openRotation", "Rotation when open")
    schema:register(XMLValueType.VECTOR_TRANS, KEY .. ".door(?)#markerOffset", "Marker, from the pivot when closed")
    schema:register(XMLValueType.NODE_INDEX, KEY .. ".screen#node", "Middle of the screen, facing the reader")
    StorageSettings.registerPanelPaths(schema, KEY)
    schema:setXMLSpecializationType()
    Vehicle.xmlSchemaSavegame:register(XMLValueType.INT, "vehicles.vehicle(?)." .. MOD_NAME .. ".mobileStorage#openDoors", "Open doors, one bit each")
end

function M.registerOverwrittenFunctions(vehicleType)
    SpecializationUtil.registerOverwrittenFunction(vehicleType, "showInfo", M.showInfo)
end

function M.registerEventListeners(vehicleType)
    for _, name in ipairs({"onLoad", "onDelete", "onUpdate", "onUpdateTick", "onReadStream", "onWriteStream",
        "onReadUpdateStream", "onWriteUpdateStream"}) do
        SpecializationUtil.registerEventListener(vehicleType, name, M)
    end
end

-- ----------------------------------------------------------
--  State
-- ----------------------------------------------------------
local function setDirty(self)
    if self.isServer and self.isRegistered then
        self:raiseDirtyFlags(self[SPEC].dirtyFlag)
        self:raiseActive()
    end
end

--- Charge changed: sent with the next interval.
local function onChargeChanged(self)
    self[SPEC].isChargeDirty = true
end

local function setDoor(self, index, isOpen)
    local door = self.powerStorage.doors[index]
    if door ~= nil and door.isOpen ~= isOpen then
        door.isOpen = isOpen
        self:raiseActive()
        setDirty(self)
    end
end

local function closeDoors(self)
    for i = 1, #self.powerStorage.doors do
        setDoor(self, i, false)
    end
end

--- Both change who supplies whom. What was used before is settled as things stood.
local function setLocked(self, isLocked)
    local spec = self[SPEC]
    PowerGrid.settleAll()
    spec.isLocked = isLocked
    self.powerStorage.isDriving = false
    spec.standingMs = 0
    if isLocked then
        PowerStorage.addUnit(self)
        if spec.savedDoors ~= nil then
            PowerStorage.setDoorBits(self.powerStorage.doors, spec.savedDoors, true)
            spec.savedDoors = nil
        end
    else
        PowerStorage.removeUnit(self)
        closeDoors(self)
    end
    setDirty(self)
end

local function setDriving(self, isDriving)
    PowerGrid.settleAll()
    self.powerStorage.isDriving = isDriving
    PowerStorage.invalidate(self:getOwnerFarmId())
    if isDriving and not PowerStorage.CONFIG.ACCESS_WHILE_DRIVING then
        closeDoors(self)
    end
    setDirty(self)
end

-- ----------------------------------------------------------
--  Vehicle
-- ----------------------------------------------------------
function M:onLoad(savegame)
    local spec = self[SPEC]
    local xmlFile = self.xmlFile
    spec.isMobile = xmlFile:hasProperty(KEY)
    if not spec.isMobile then
        return
    end
    spec.dirtyFlag = self:getNextDirtyFlag()
    spec.isLocked, spec.standingMs, spec.syncTimer = false, 0, 0

    local holder = self[BatteryPackHolder.SPEC]
    local packs = {}
    for i, entry in ipairs(holder.slotNodes) do
        packs[i] = {node = entry.node, markerNode = entry.node, door = entry.door, markerOffset = {0, 0.11, 0.55}}
    end
    self.powerStorage = {numSlots = holder.numSlots, slots = holder.slots, packKind = holder.packKind, packs = packs, isDriving = false, setDoor = setDoor,
        doors = PowerStorage.loadDoors(xmlFile, KEY, self.components, self.i3dMappings), onChanged = onChargeChanged,
        settings = holder.settings, care = holder.care, panel = StorageSettings.loadPanel(xmlFile, KEY, self.components, self.i3dMappings), onSettings = BatteryPackHolder.sync}
    StorageSettings.showSwitch(self)

    StorageScreen.add(self, xmlFile:getValue(KEY .. ".screen#node", nil, self.components, self.i3dMappings))
    if savegame ~= nil and not savegame.resetVehicles then
        local bits = savegame.xmlFile:getValue(savegame.key .. "." .. SPEC:sub(6) .. "#openDoors", 0)
        if bits > 0 then
            spec.savedDoors, spec.savedUntil = bits, g_time + RESTORE_MS
        end
    end
end

function M:onDelete()
    PowerStorage.removeUnit(self)
    StorageScreen.remove(self)
end

function M:saveToXMLFile(xmlFile, key, usedModNames)
    local spec = self[SPEC]
    if spec.isMobile then
        xmlFile:setValue(key .. "#openDoors", spec.savedDoors or PowerStorage.getDoorBits(self.powerStorage.doors))
    end
end

function M:onUpdate(dt)
    if self[SPEC].isMobile and PowerStorage.moveDoors(self.powerStorage.doors, dt) then
        self:raiseActive()
    end
end

function M:onUpdateTick(dt)
    local spec = self[SPEC]
    if not self.isServer or not spec.isMobile then
        return
    end
    if spec.savedDoors ~= nil and g_time > spec.savedUntil then
        spec.savedDoors = nil
    end
    local trailer = StorageTrailerLock.getTrailerOf(self)
    if (trailer ~= nil) ~= spec.isLocked then
        setLocked(self, trailer ~= nil)
    end
    if trailer ~= nil then
        self:raiseActive()      -- also while the physics sleeps, or driving off would be noticed late
        local config, speed = PowerStorage.CONFIG, math.abs(trailer:getLastSpeed())
        if not self.powerStorage.isDriving then
            if speed > config.DRIVING_KMH then
                spec.standingMs = 0
                setDriving(self, true)
            else
                PowerStorage.checkMoved(self)
            end
        else
            spec.standingMs = speed < config.STANDING_KMH and spec.standingMs + dt or 0
            if spec.standingMs >= config.STANDING_MS then
                setDriving(self, false)
            end
        end
    end
    spec.syncTimer = math.max(spec.syncTimer - dt, 0)
    if spec.isChargeDirty then
        if spec.syncTimer == 0 then
            spec.isChargeDirty, spec.syncTimer = false, SYNC_MS
            BatteryPackHolder.sync(self)
        else
            self:raiseActive()
        end
    end
end

-- ----------------------------------------------------------
--  Network
-- ----------------------------------------------------------
local function writeState(self, streamId)
    streamWriteBool(streamId, self[SPEC].isLocked)
    streamWriteBool(streamId, self.powerStorage.isDriving)
    streamWriteUIntN(streamId, PowerStorage.getDoorBits(self.powerStorage.doors), #self.powerStorage.doors)
end

local function readState(self, streamId, isInstant)
    self[SPEC].isLocked = streamReadBool(streamId)
    self.powerStorage.isDriving = streamReadBool(streamId)
    PowerStorage.setDoorBits(self.powerStorage.doors, streamReadUIntN(streamId, #self.powerStorage.doors), isInstant)
    if self[SPEC].isLocked then
        PowerStorage.addUnit(self)
    else
        PowerStorage.removeUnit(self)
    end
    self:raiseActive()
end

function M:onWriteStream(streamId, connection)
    if self[SPEC].isMobile and not connection:getIsServer() then
        writeState(self, streamId)
    end
end

function M:onReadStream(streamId, connection)
    if self[SPEC].isMobile and connection:getIsServer() then
        readState(self, streamId, true)
    end
end

function M:onWriteUpdateStream(streamId, connection, dirtyMask)
    if self[SPEC].isMobile and not connection:getIsServer()
        and streamWriteBool(streamId, bitAND(dirtyMask, self[SPEC].dirtyFlag) ~= 0) then
        writeState(self, streamId)
    end
end

function M:onReadUpdateStream(streamId, timestamp, connection)
    if self[SPEC].isMobile and connection:getIsServer() and streamReadBool(streamId) then
        readState(self, streamId, false)
    end
end

function M:showInfo(superFunc, box)
    superFunc(self, box)
    if self[SPEC].isMobile and self[SPEC].isLocked then
        box:addLine(g_i18n:getText("psa_info_operation"),
            g_i18n:getText(self.powerStorage.settings.isOff and "psa_info_off" or self.powerStorage.isDriving and "psa_operation_driving" or "psa_operation_on"))
        StorageSettings.addInfoLines(function(title, text)
            box:addLine(title, text)
        end, self.powerStorage.settings)
        if PowerStorage.getIsSupplying(self) then
            PlaceableBatteryStorage.addNetworkLine(function(title, text)
                box:addLine(title, text)
            end, self)
        end
    end
end
--]]
