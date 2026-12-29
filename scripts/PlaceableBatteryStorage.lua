-- ==========================================================
--  PlaceableBatteryStorage
--  Cabinet or skid: slots for battery packs, and doors in front of them. Vehicles charge at
--  StorageChargingStation.lua.
--
--  XML: placeable.batteryStorage
--    #enclosurePrice   price without packs, loses value with age
--    #packKind         PowerStorage.PACK_KINDS, without it BP50
--    #pallet           vehicle XML it is packed into when it is reset to the shop
--    .door(?)          #node #closedRotation #openRotation #markerNode or #markerOffset
--    .pack(?)          #node (shown when the slot is filled) #door (index) #markerOffset
--    .cables(?)        #node, one link: shown while the slots #first to #last, the two packs it connects, are filled
--    .delivery.box(?)  #min #max   solid parts, have to be free when it is set up from a pallet
--
--    .panel            #switchNode, #node (front of the climate control), #door. The markers on that front fit the LFP
--                      cabinet and the skid. For another: #offset (from #node to its middle), #scale (its height by theirs)
--    .screen           #node, readout of charge and discharge (StorageScreen.lua)
--
--  Packs are described in PowerStorage.lua. Server decides, clients get every slot.
-- ==========================================================

PlaceableBatteryStorage = {}
local M = PlaceableBatteryStorage

local SPEC = "spec_" .. g_currentModName .. ".batteryStorage"
local KEY = "placeable.batteryStorage"

local SYNC_MS = 1000        -- clients see charge changes at most this often

M.SPEC = SPEC

function M.prerequisitesPresent(specializations)
    return true
end

function M.registerOverwrittenFunctions(placeableType)
    SpecializationUtil.registerOverwrittenFunction(placeableType, "getSellPrice", M.getSellPrice)
    SpecializationUtil.registerOverwrittenFunction(placeableType, "updateInfo", M.updateInfo)
end

function M.registerEventListeners(placeableType)
    for _, name in ipairs({"onLoad", "onDelete", "onFinalizePlacement", "onReadStream", "onWriteStream",
        "onReadUpdateStream", "onWriteUpdateStream", "onUpdate", "onOwnerChanged"}) do
        SpecializationUtil.registerEventListener(placeableType, name, M)
    end
end

function M.registerXMLPaths(schema, basePath)
    local key = basePath .. ".batteryStorage"
    schema:setXMLSpecializationType("BatteryStorage")
    schema:register(XMLValueType.FLOAT, key .. "#enclosurePrice", "Price without packs")
    schema:register(XMLValueType.STRING, key .. "#packKind", "Kind of packs it holds")
    schema:register(XMLValueType.STRING, key .. "#pallet", "Vehicle XML it is packed into")
    schema:register(XMLValueType.NODE_INDEX, key .. ".door(?)#node", "Door pivot")
    schema:register(XMLValueType.VECTOR_ROT, key .. ".door(?)#openRotation", "Rotation when open")
    schema:register(XMLValueType.VECTOR_TRANS, key .. ".door(?)#markerOffset", "Marker, from the pivot when closed")
    schema:register(XMLValueType.NODE_INDEX, key .. ".pack(?)#node", "Pack in this slot")
    schema:register(XMLValueType.INT, key .. ".pack(?)#door", "Door that has to be open")
    schema:register(XMLValueType.VECTOR_TRANS, key .. ".pack(?)#markerOffset", "Marker, from the pack")
    schema:register(XMLValueType.VECTOR_TRANS, key .. ".delivery.box(?)#min", "Solid part, lowest corner")
    schema:register(XMLValueType.VECTOR_TRANS, key .. ".delivery.box(?)#max", "Solid part, highest corner")
    schema:register(XMLValueType.NODE_INDEX, key .. ".cables(?)#node", "Cables between packs")
    schema:register(XMLValueType.INT, key .. ".cables(?)#first", "First slot they connect")
    schema:register(XMLValueType.INT, key .. ".cables(?)#last", "Last slot they connect")
    schema:register(XMLValueType.NODE_INDEX, key .. ".screen#node", "Middle of the screen, facing the reader")
    StorageSettings.registerPanelPaths(schema, key)
    schema:setXMLSpecializationType()
end

function M.registerSavegameXMLPaths(schema, basePath)
    schema:setXMLSpecializationType("BatteryStorage")
    PowerStorage.registerSavegamePaths(schema, basePath)
    StorageSettings.registerSavegamePaths(schema, basePath)
    StorageCare.registerSavegamePaths(schema, basePath)
    schema:register(XMLValueType.INT, basePath .. "#openDoors", "Open doors, one bit each")
    schema:setXMLSpecializationType()
end

-- ----------------------------------------------------------
--  Slots
-- ----------------------------------------------------------
function M.isStorage(object)
    return object ~= nil and object[SPEC] ~= nil
end

local function updatePackNodes(self)
    local spec = self[SPEC]
    for i, entry in ipairs(spec.packs) do
        setVisibility(entry.node, self.powerStorage.slots[i] ~= nil)
    end
    for _, cables in ipairs(spec.cables) do
        PowerStorage.showCables(cables, self.powerStorage.slots)
    end
end

--- Slots or doors changed: every client has to know at once.
local function setDirty(self)
    local spec = self[SPEC]
    if self.isServer and self.isRegistered then
        spec.isChargeDirty = false
        self:raiseDirtyFlags(spec.dirtyFlag)
        self:raiseActive()
    end
end

--- Charge changed: sent with the next interval.
local function onChargeChanged(self)
    if not self[SPEC].isChargeDirty and self.isRegistered then
        self[SPEC].isChargeDirty = true
        self:raiseActive()
    end
end

function M.setSlots(self, slots)
    self.powerStorage.slots = slots
    StorageCare.apply(self)
    updatePackNodes(self)
    setDirty(self)
end

function M.getPack(self, index)
    return self.powerStorage.slots[index]
end

function M.setPack(self, index, pack)
    self.powerStorage.slots[index] = pack
    StorageCare.apply(self)
    updatePackNodes(self)
    setDirty(self)
end

function M.getMarkerPosition(entry)
    return localToWorld(entry.markerNode, entry.markerOffset[1], entry.markerOffset[2], entry.markerOffset[3])
end

function M.setDoor(self, index, isOpen)
    local door = self.powerStorage.doors[index]
    if door ~= nil and door.isOpen ~= isOpen then
        door.isOpen = isOpen
        self:raiseActive()
        setDirty(self)
    end
end

-- ----------------------------------------------------------
--  Placeable
-- ----------------------------------------------------------
function M:onLoad(savegame)
    local spec = self[SPEC]
    local xmlFile = self.xmlFile
    spec.enclosurePrice = xmlFile:getValue(KEY .. "#enclosurePrice", 0)
    local pallet = xmlFile:getValue(KEY .. "#pallet")
    spec.pallet = pallet ~= nil and Utils.getFilename(pallet, self.baseDirectory) or nil
    spec.dirtyFlag = self:getNextDirtyFlag()
    spec.syncTimer = 0

    spec.doors, spec.packs = PowerStorage.loadDoors(xmlFile, KEY, self.components, self.i3dMappings), {}
    spec.cables = PowerStorage.loadCables(xmlFile, KEY, self.components, self.i3dMappings)
    xmlFile:iterate(KEY .. ".pack", function(_, key)
        local node = xmlFile:getValue(key .. "#node", nil, self.components, self.i3dMappings)
        if node ~= nil then
            table.insert(spec.packs, {node = node, markerNode = node, door = xmlFile:getValue(key .. "#door"),
                markerOffset = xmlFile:getValue(key .. "#markerOffset", "0 0.11 0.55", true)})
        end
    end)
    spec.boxes = PowerStorage.loadBoxes(xmlFile, KEY)

    -- A new unit comes with uncharged packs.
    self.powerStorage = {numSlots = #spec.packs, slots = {}, packKind = PowerStorage.getPackKind(xmlFile:getValue(KEY .. "#packKind")), doors = spec.doors, packs = spec.packs, setDoor = M.setDoor, onChanged = onChargeChanged,
        settings = StorageSettings.new(), care = StorageCare.new(), panel = StorageSettings.loadPanel(xmlFile, KEY, self.components, self.i3dMappings), onSettings = setDirty}
    for i = 1, #spec.packs do
        self.powerStorage.slots[i] = PowerStorage.newBoughtPack(self.powerStorage.packKind)
    end
end

function M:onFinalizePlacement()
    if self.propertyState == PlaceablePropertyState.CONSTRUCTION_PREVIEW then
        return
    end
    PowerStorage.addUnit(self)
    StorageSettings.showSwitch(self)
    StorageScreen.add(self, self.xmlFile:getValue(KEY .. ".screen#node", nil, self.components, self.i3dMappings))
    updatePackNodes(self)
end

function M:onOwnerChanged()
    PowerStorage.invalidate()
end

function M:onDelete()
    PowerStorage.removeUnit(self)
    StorageScreen.remove(self)
end

function M:loadFromXMLFile(xmlFile, key)
    local slots = PowerStorage.loadSlots(xmlFile, key, self.powerStorage.numSlots, self.powerStorage.packKind)
    if slots ~= nil then
        self.powerStorage.slots = slots
    end
    PowerStorage.setDoorBits(self[SPEC].doors, xmlFile:getValue(key .. "#openDoors", 0), true)
    StorageSettings.load(self.powerStorage.settings, xmlFile, key)
    StorageCare.load(self.powerStorage.care, xmlFile, key)
    StorageCare.apply(self)
    StorageSettings.showSwitch(self)
end

function M:saveToXMLFile(xmlFile, key, usedModNames)
    PowerStorage.saveSlots(xmlFile, key, self.powerStorage.slots, self.powerStorage.numSlots)
    xmlFile:setValue(key .. "#openDoors", PowerStorage.getDoorBits(self[SPEC].doors))
    StorageSettings.save(self.powerStorage.settings, xmlFile, key)
    StorageCare.save(self.powerStorage.care, xmlFile, key)
end

local function writeState(self, streamId)
    local spec = self[SPEC]
    if #spec.doors > 0 then
        streamWriteUIntN(streamId, PowerStorage.getDoorBits(spec.doors), #spec.doors)
    end
    PowerStorage.writeSlots(streamId, self.powerStorage.slots, self.powerStorage.numSlots)
    StorageSettings.write(self.powerStorage.settings, streamId)
    StorageCare.write(self.powerStorage.care, streamId)
end

local function readState(self, streamId, isInstant)
    local spec = self[SPEC]
    if #spec.doors > 0 then
        PowerStorage.setDoorBits(spec.doors, streamReadUIntN(streamId, #spec.doors), isInstant)
    end
    self.powerStorage.slots = PowerStorage.readSlots(streamId, self.powerStorage.numSlots, self.powerStorage.packKind)
    StorageSettings.read(self.powerStorage.settings, streamId)
    StorageSettings.showSwitch(self)
    StorageCare.read(self.powerStorage.care, streamId, self, isInstant)
    updatePackNodes(self)
    self:raiseActive()
end

function M:onWriteStream(streamId, connection)
    if connection:getIsServer() then
        return
    end
    writeState(self, streamId)
end

function M:onReadStream(streamId, connection)
    if not connection:getIsServer() then
        return
    end
    readState(self, streamId, true)
end

function M:onWriteUpdateStream(streamId, connection, dirtyMask)
    if connection:getIsServer() then
        return
    end
    if streamWriteBool(streamId, bitAND(dirtyMask, self[SPEC].dirtyFlag) ~= 0) then
        writeState(self, streamId)
    end
end

function M:onReadUpdateStream(streamId, timestamp, connection)
    if connection:getIsServer() and streamReadBool(streamId) then
        readState(self, streamId, false)
    end
end

function M:onUpdate(dt)
    local spec = self[SPEC]
    local isBusy = PowerStorage.moveDoors(spec.doors, dt)
    if self.isServer and spec.isChargeDirty then
        spec.syncTimer = spec.syncTimer - dt
        if spec.syncTimer <= 0 then
            spec.syncTimer = SYNC_MS
            spec.isChargeDirty = false
            self:raiseDirtyFlags(spec.dirtyFlag)
        else
            isBusy = true
        end
    end
    if isBusy then
        self:raiseActive()
    end
end

-- ----------------------------------------------------------
--  Value and display
-- ----------------------------------------------------------
--- Enclosure by age, packs by wear. Together it is always worth the sum of its parts, so
--- taking packs out and selling both brings nothing.
function M.getValue(enclosurePrice, age, lifetime, slots, numSlots)
    local left = lifetime ~= nil and lifetime > 0 and math.max(1 - (age or 0) / lifetime, 0.2) or 1
    return math.floor(enclosurePrice * left + PowerStorage.getTotals(slots, numSlots).value)
end

function M:getSellPrice(superFunc)
    local lifetime = self.storeItem ~= nil and self.storeItem.lifetime or nil
    return M.getValue(self[SPEC].enclosurePrice, self.age, lifetime, self.powerStorage.slots, self.powerStorage.numSlots), false
end

--- entries: door of every slot
function M.addInfoLines(add, slots, numSlots, entries)
    local totals = PowerStorage.getTotals(slots, numSlots)
    add(g_i18n:getText("psa_info_packs"), string.format("%d / %d", totals.packs, numSlots))
    add(g_i18n:getText("psa_info_stored"), string.format("%.0f / %.0f kWh", totals.charge, totals.capacity))
    if totals.packs > 0 then
        add(g_i18n:getText("psa_info_capacity"), string.format("%.0f / %.0f kWh", totals.capacity, totals.rated))
        add(g_i18n:getText("psa_info_health"), string.format("%.0f %% - %s", totals.health * 100, g_i18n:getText(PowerStorage.getAdvice(totals.health))))
        if numSlots > 1 and totals.numReplace > 0 then
            add(g_i18n:getText("psa_info_replace"), string.format("%d", totals.numReplace))
        end
        for _, entry in ipairs(PowerStorage.getWeakest(slots, numSlots, entries)) do
            local health = PowerStorage.getHealth(entry.pack) * 100
            add(g_i18n:getText("psa_info_weakest"), entry.door ~= nil and string.format(g_i18n:getText("psa_info_weakestDoor"), entry.door, entry.position, health)
                or string.format(g_i18n:getText("psa_info_weakestPack"), entry.position, health))
        end
    end
end

function M:updateInfo(superFunc, info)
    superFunc(self, info)
    local function add(title, text)
        table.insert(info, {title = title, text = text})
    end
    M.addInfoLines(add, self.powerStorage.slots, self.powerStorage.numSlots, self.powerStorage.packs)
    StorageSettings.addInfoLines(add, self.powerStorage.settings, self)
    StorageCare.addInfoLines(add, self.powerStorage.care)
    M.addNetworkLine(add, self)
end

--- What the units at the same inverters hold together, or that there is no inverter. Too large to charge there is a line of its own.
function M.addNetworkLine(add, unit)
    local received = PowerGenerators.getLastHour(unit)
    if received > 0 then
        add(g_i18n:getText("psa_info_generators"), string.format("%.1f kWh", received))
    end
    local x, _, z = getWorldTranslation(unit.rootNode)
    local farmId = unit:getOwnerFarmId()
    if not PowerStorage.getHasInverter(farmId, x, z, unit.powerStorage.numSlots) then
        local isTooLarge = PowerStorage.getHasInverter(farmId, x, z)
        add(g_i18n:getText("psa_info_inverter"), g_i18n:getText(isTooLarge and "psa_info_smallInverter" or "psa_info_noInverter"))
        if not isTooLarge then
            return
        end
    end
    local list = PowerStorage.getPlaceAt(farmId, x, z).near
    if #list > 1 then
        local charge, capacity = PowerStorage.getListTotals(list)
        add(g_i18n:getText("psa_info_network"), string.format("%.0f / %.0f kWh", charge, capacity))
    end
end
