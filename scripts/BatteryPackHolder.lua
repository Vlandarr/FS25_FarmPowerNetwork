-- ==========================================================
--  BatteryPackHolder
--  Vehicles that carry battery packs: the loose pack, the pallet with one to three packs,
--  and the transport form of cabinet and skid.
--
--  XML: vehicle.batteryPackHolder
--    #kind             "loose", "pallet" or "transport"
--    #packKind         PowerStorage.PACK_KINDS, without it BP50
--    #numSlots         packs it holds (pallet: the largest quantity)
--    #enclosurePrice   price without packs (transport)
--    #sharePackMass    true: the weight in the XML is without packs, each pack adds its own
--    .slot(?)#node     pack that is shown while the slot is filled
--        #collision    its collision shape (pallet), solid while the slot is filled
--    .cables(?)        #node, one link: shown while the slots #first to #last, the two packs it connects, are filled
--    .amount(?)        pallet: the design option with this number of packs
--        #packs        number of packs
--        #wrap         packaging, hidden once a pack has been taken
--        #spacers      stays between the packs
--        #beltMesh     mesh for tension belts
--
--  Type names of these vehicles start with "portable": ADS then leaves them alone as machines.
-- ==========================================================

BatteryPackHolder = {}
local M = BatteryPackHolder

-- g_currentModName is only set while the mod is loaded, not when the specializations are set up
local MOD_NAME = g_currentModName
local SPEC = "spec_" .. MOD_NAME .. ".batteryPackHolder"
local KEY = "vehicle.batteryPackHolder"

M.SPEC = SPEC

function M.prerequisitesPresent(specializations)
    return true
end

function M.initSpecialization()
    local schema = Vehicle.xmlSchema
    schema:setXMLSpecializationType("BatteryPackHolder")
    schema:register(XMLValueType.STRING, KEY .. "#kind", "loose, pallet or transport", "loose")
    schema:register(XMLValueType.STRING, KEY .. "#packKind", "Kind of packs it holds", "BP50")
    schema:register(XMLValueType.INT, KEY .. "#numSlots", "Packs it holds", 1)
    schema:register(XMLValueType.FLOAT, KEY .. "#enclosurePrice", "Price without packs", 0)
    schema:register(XMLValueType.BOOL, KEY .. "#sharePackMass", "Every pack adds its own weight", false)
    schema:register(XMLValueType.NODE_INDEX, KEY .. ".slot(?)#node", "Pack")
    schema:register(XMLValueType.INT, KEY .. ".slot(?)#door", "Door that has to be open (skid on a trailer)")
    schema:register(XMLValueType.NODE_INDEX, KEY .. ".slot(?)#collision", "Collision shape of the pack")
    schema:register(XMLValueType.NODE_INDEX, KEY .. ".cables(?)#node", "Cables between packs")
    schema:register(XMLValueType.INT, KEY .. ".cables(?)#first", "First slot they connect")
    schema:register(XMLValueType.INT, KEY .. ".cables(?)#last", "Last slot they connect")
    schema:register(XMLValueType.INT, KEY .. ".amount(?)#packs", "Number of packs")
    schema:register(XMLValueType.NODE_INDEX, KEY .. ".amount(?)#wrap", "Packaging")
    schema:register(XMLValueType.NODE_INDEX, KEY .. ".amount(?)#spacers", "Spacers")
    schema:register(XMLValueType.NODE_INDEX, KEY .. ".amount(?)#beltMesh", "Mesh for tension belts")
    schema:setXMLSpecializationType()

    local savegame = Vehicle.xmlSchemaSavegame
    local key = "vehicles.vehicle(?)." .. MOD_NAME .. ".batteryPackHolder"
    PowerStorage.registerSavegamePaths(savegame, key)
    StorageSettings.registerSavegamePaths(savegame, key)
    StorageCare.registerSavegamePaths(savegame, key)
    savegame:register(XMLValueType.BOOL, key .. "#isOpened", "A pack has been taken off the pallet")
end

function M.registerOverwrittenFunctions(vehicleType)
    SpecializationUtil.registerOverwrittenFunction(vehicleType, "getSellPrice", M.getSellPrice)
    SpecializationUtil.registerOverwrittenFunction(vehicleType, "getAdditionalComponentMass", M.getAdditionalComponentMass)
    SpecializationUtil.registerOverwrittenFunction(vehicleType, "showInfo", M.showInfo)
end

function M.registerEventListeners(vehicleType)
    for _, name in ipairs({"onLoad", "onPostLoad", "onReadStream", "onWriteStream", "onReadUpdateStream", "onWriteUpdateStream"}) do
        SpecializationUtil.registerEventListener(vehicleType, name, M)
    end
end

-- ----------------------------------------------------------
--  Slots
-- ----------------------------------------------------------
function M.getKind(vehicle)
    local spec = vehicle ~= nil and vehicle[SPEC] or nil
    return spec ~= nil and spec.kind or nil
end

function M.getPackKind(vehicle)
    return vehicle[SPEC].packKind
end

function M.getNumPacks(vehicle)
    local num = 0
    for i = 1, vehicle[SPEC].numSlots do
        num = num + (vehicle[SPEC].slots[i] ~= nil and 1 or 0)
    end
    return num
end

--- The pack that comes off next: the one on top.
function M.getTopSlot(vehicle)
    for i = vehicle[SPEC].numSlots, 1, -1 do
        if vehicle[SPEC].slots[i] ~= nil then
            return i
        end
    end
    return nil
end

--- Only in a cabinet or skid the packs are wired together.
local function applyLimits(self)
    local spec = self[SPEC]
    if spec.kind == "transport" then
        PowerStorage.applyLimits(spec.slots, spec.numSlots, spec.slotNodes)
    end
end

local function updateVisuals(self)
    local spec = self[SPEC]
    applyLimits(self)
    if self.powerStorage ~= nil then
        self.powerStorage.slots = spec.slots
    end
    for i, entry in ipairs(spec.slotNodes) do
        local isFilled = spec.slots[i] ~= nil
        setVisibility(entry.node, isFilled)
        -- A shape can't leave the compound once it is in the physics, so it only stops colliding.
        if entry.collision ~= nil and entry.isSolid ~= isFilled then
            entry.isSolid = isFilled
            setCollisionFilter(entry.collision, isFilled and entry.group or 0, isFilled and entry.mask or 0)
        end
    end
    for _, cables in ipairs(spec.cables) do
        PowerStorage.showCables(cables, spec.slots)
    end
    if #spec.amounts > 0 then
        local numPacks = M.getNumPacks(self)
        for _, amount in ipairs(spec.amounts) do
            local isShown = amount.packs == numPacks
            if amount.wrap ~= nil then
                setVisibility(amount.wrap, isShown and not spec.isOpened)
            end
            if amount.spacers ~= nil then
                setVisibility(amount.spacers, isShown)
            end
            if isShown and amount.beltMesh ~= nil and self.spec_tensionBeltObject ~= nil then
                self.spec_tensionBeltObject.meshNodes = {amount.beltMesh}
            end
        end
    end
    if self.isServer and spec.sharePackMass and self.setMassDirty ~= nil then
        self:setMassDirty()
    end
end

--- Every client gets the packs again.
local function setDirty(self)
    if self.isServer and self.isRegistered then
        self:raiseDirtyFlags(self[SPEC].dirtyFlag)
        self:raiseActive()
    end
end

M.sync = setDirty

--- A day has passed.
function M.age(self, daysPerPeriod)
    if PowerStorage.agePacks(self[SPEC].slots, self[SPEC].numSlots, daysPerPeriod) then
        applyLimits(self)
        setDirty(self)
    end
end

function M.setSlots(self, slots)
    self[SPEC].slots = slots
    updateVisuals(self)
    setDirty(self)
end

function M.getPack(self, index)
    return self[SPEC].slots[index]
end

function M.setPack(self, index, pack)
    local spec = self[SPEC]
    spec.isOpened = spec.isOpened or (pack == nil and spec.kind == "pallet")
    spec.slots[index] = pack
    updateVisuals(self)
    setDirty(self)
end

-- ----------------------------------------------------------
--  Vehicle
-- ----------------------------------------------------------
function M:onLoad(savegame)
    local spec = self[SPEC]
    local xmlFile = self.xmlFile
    spec.kind = xmlFile:getValue(KEY .. "#kind", "loose")
    spec.packKind = PowerStorage.getPackKind(xmlFile:getValue(KEY .. "#packKind"))
    spec.numSlots = xmlFile:getValue(KEY .. "#numSlots", 1)
    spec.enclosurePrice = xmlFile:getValue(KEY .. "#enclosurePrice", 0)
    spec.sharePackMass = xmlFile:getValue(KEY .. "#sharePackMass", false)
    spec.dirtyFlag = self:getNextDirtyFlag()
    spec.isOpened = false
    spec.settings = spec.kind == "transport" and StorageSettings.new() or nil     -- of the cabinet or skid inside
    spec.care = spec.kind == "transport" and StorageCare.new() or nil
    spec.slots, spec.slotNodes, spec.amounts = {}, {}, {}
    xmlFile:iterate(KEY .. ".slot", function(_, key)
        local entry = {node = xmlFile:getValue(key .. "#node", nil, self.components, self.i3dMappings), door = xmlFile:getValue(key .. "#door"),
            collision = xmlFile:getValue(key .. "#collision", nil, self.components, self.i3dMappings), isSolid = true}
        if entry.collision ~= nil then
            entry.group, entry.mask = getCollisionFilterGroup(entry.collision), getCollisionFilterMask(entry.collision)
        end
        table.insert(spec.slotNodes, entry)
    end)
    spec.cables = PowerStorage.loadCables(xmlFile, KEY, self.components, self.i3dMappings)
    xmlFile:iterate(KEY .. ".amount", function(_, key)
        table.insert(spec.amounts, {
            packs = xmlFile:getValue(key .. "#packs"),
            wrap = xmlFile:getValue(key .. "#wrap", nil, self.components, self.i3dMappings),
            spacers = xmlFile:getValue(key .. "#spacers", nil, self.components, self.i3dMappings),
            beltMesh = xmlFile:getValue(key .. "#beltMesh", nil, self.components, self.i3dMappings)
        })
    end)

    -- Bought: full of new, uncharged packs. The pallet's option says how many.
    local numPacks = spec.numSlots
    local option = self.configurations ~= nil and self.configurations.design or nil
    if #spec.amounts > 0 and option ~= nil and spec.amounts[option] ~= nil then
        numPacks = spec.amounts[option].packs
    end
    for i = 1, numPacks do
        spec.slots[i] = PowerStorage.newBoughtPack(spec.packKind)
    end
    -- Also when the game resets the vehicle: the packs stay what they are.
    if savegame ~= nil then
        local key = savegame.key .. "." .. SPEC:sub(6)
        spec.slots = PowerStorage.loadSlots(savegame.xmlFile, key, spec.numSlots, spec.packKind) or spec.slots
        spec.isOpened = savegame.xmlFile:getValue(key .. "#isOpened", false)
        if spec.settings ~= nil then
            StorageSettings.load(spec.settings, savegame.xmlFile, key)
            StorageCare.load(spec.care, savegame.xmlFile, key)
        end
    end
end

function M:onPostLoad(savegame)
    updateVisuals(self)
end

function M:saveToXMLFile(xmlFile, key, usedModNames)
    local spec = self[SPEC]
    PowerStorage.saveSlots(xmlFile, key, spec.slots, spec.numSlots)
    xmlFile:setValue(key .. "#isOpened", spec.isOpened)
    if spec.settings ~= nil then
        StorageSettings.save(spec.settings, xmlFile, key)
        StorageCare.save(spec.care, xmlFile, key)
    end
end

local function writeState(self, streamId)
    streamWriteBool(streamId, self[SPEC].isOpened)
    PowerStorage.writeSlots(streamId, self[SPEC].slots, self[SPEC].numSlots)
    if self[SPEC].settings ~= nil then
        StorageSettings.write(self[SPEC].settings, streamId)
        StorageCare.write(self[SPEC].care, streamId)
    end
end

local function readState(self, streamId)
    self[SPEC].isOpened = streamReadBool(streamId)
    self[SPEC].slots = PowerStorage.readSlots(streamId, self[SPEC].numSlots, self[SPEC].packKind)
    if self[SPEC].settings ~= nil then
        StorageSettings.read(self[SPEC].settings, streamId)
        StorageSettings.showSwitch(self)
        StorageCare.read(self[SPEC].care, streamId)
    end
    updateVisuals(self)
end

function M:onWriteStream(streamId, connection)
    if not connection:getIsServer() then
        writeState(self, streamId)
    end
end

function M:onReadStream(streamId, connection)
    if connection:getIsServer() then
        readState(self, streamId)
    end
end

function M:onWriteUpdateStream(streamId, connection, dirtyMask)
    if not connection:getIsServer() and streamWriteBool(streamId, bitAND(dirtyMask, self[SPEC].dirtyFlag) ~= 0) then
        writeState(self, streamId)
    end
end

function M:onReadUpdateStream(streamId, timestamp, connection)
    if connection:getIsServer() and streamReadBool(streamId) then
        readState(self, streamId)
    end
end

function M:getAdditionalComponentMass(superFunc, component)
    local mass = superFunc(self, component)
    if self[SPEC].sharePackMass and component == self.components[1] then
        mass = mass + M.getNumPacks(self) * self[SPEC].packKind.mass
    end
    return mass
end

function M:getSellPrice(superFunc)
    local spec = self[SPEC]
    local storeItem = g_storeManager:getItemByXMLFilename(self.configFileName)
    return PlaceableBatteryStorage.getValue(spec.enclosurePrice, self.age, storeItem ~= nil and storeItem.lifetime or nil,
        spec.slots, spec.numSlots)
end

function M:showInfo(superFunc, box)
    superFunc(self, box)
    local spec = self[SPEC]
    PlaceableBatteryStorage.addInfoLines(function(title, text)
        box:addLine(title, text)
    end, spec.slots, spec.numSlots, spec.slotNodes)
    StorageCare.addInfoLines(function(title, text)
        box:addLine(title, text)
    end, spec.care)
end
