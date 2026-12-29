-- ==========================================================
--  PlantTransport
--  The used oil generator while it is not installed: bought at the shop or sent back there. It is a
--  load for forks and trailers and does nothing (StorageDelivery.lua installs it). It only remembers
--  what the plant had: oil, electricity, output mode, whether it ran. The paint is an ordinary configuration.
--  Reset to the shop, in ADS's inventory or by the game, it loses oil and electricity. Saving keeps them.
--
--  XML: vehicle.plantTransport   #fillType fuel, #capacity of its tank
-- ==========================================================

PlantTransport = {}
local M = PlantTransport

-- g_currentModName is only set while the mod is loaded
local MOD_NAME = g_currentModName
local SPEC = "spec_" .. MOD_NAME .. ".plantTransport"
local KEY = "vehicle.plantTransport"
local MODE_BITS = 2

M.SPEC = SPEC

function M.prerequisitesPresent()
    return true
end

function M.initSpecialization()
    local schema = Vehicle.xmlSchema
    schema:setXMLSpecializationType("PlantTransport")
    schema:register(XMLValueType.STRING, KEY .. "#fillType", "Fuel in the tank")
    schema:register(XMLValueType.FLOAT, KEY .. "#capacity", "Size of the tank", 0)
    schema:setXMLSpecializationType()

    local savegame, key = Vehicle.xmlSchemaSavegame, "vehicles.vehicle(?)." .. MOD_NAME .. ".plantTransport"
    savegame:register(XMLValueType.FLOAT, key .. "#fuel", "Litres in the tank")
    savegame:register(XMLValueType.FLOAT, key .. "#charge", "Electricity not yet delivered, kWh")
    savegame:register(XMLValueType.INT, key .. "#mode", "Output mode of the electricity")
    savegame:register(XMLValueType.BOOL, key .. "#isOn", "The production was switched on")
end

function M.registerOverwrittenFunctions(vehicleType)
    for _, name in ipairs({"getAdditionalComponentMass", "showInfo"}) do
        SpecializationUtil.registerOverwrittenFunction(vehicleType, name, M[name])
    end
end

function M.registerEventListeners(vehicleType)
    for _, name in ipairs({"onLoad", "onReadStream", "onWriteStream", "onReadUpdateStream", "onWriteUpdateStream"}) do
        SpecializationUtil.registerEventListener(vehicleType, name, M)
    end
end

--- Nil for anything else. New from the shop: empty, and no output mode, the plant starts with its own.
function M.getState(vehicle)
    return vehicle ~= nil and vehicle[SPEC] ~= nil and vehicle[SPEC].state or nil
end

function M.setState(self, state)
    self[SPEC].state = {fuel = state.fuel, charge = state.charge, mode = state.mode, isOn = state.isOn}
    if self.isServer then
        self:setMassDirty()
        if self.isRegistered then
            self:raiseDirtyFlags(self[SPEC].dirtyFlag)
            self:raiseActive()
        end
    end
end

--- Oil and electricity are gone, output mode and whether it runs stay.
function M.empty(self)
    local state = self[SPEC].state
    M.setState(self, {fuel = 0, charge = 0, mode = state.mode, isOn = state.isOn})
end

function M:onLoad(savegame)
    local spec = self[SPEC]
    spec.fillType = g_fillTypeManager:getFillTypeIndexByName(self.xmlFile:getValue(KEY .. "#fillType"))
    spec.capacity = self.xmlFile:getValue(KEY .. "#capacity", 0)
    spec.dirtyFlag = self:getNextDirtyFlag()
    local state = {fuel = 0, charge = 0, isOn = false}
    if savegame ~= nil then
        local key = savegame.key .. "." .. SPEC:sub(6)
        if not savegame.resetVehicles then
            state.fuel = savegame.xmlFile:getValue(key .. "#fuel", 0)
            state.charge = savegame.xmlFile:getValue(key .. "#charge", 0)
        end
        state.mode = savegame.xmlFile:getValue(key .. "#mode")
        state.isOn = savegame.xmlFile:getValue(key .. "#isOn", false)
    end
    M.setState(self, state)
end

function M:saveToXMLFile(xmlFile, key, usedModNames)
    local state = self[SPEC].state
    xmlFile:setValue(key .. "#fuel", state.fuel)
    xmlFile:setValue(key .. "#charge", state.charge)
    if state.mode ~= nil then
        xmlFile:setValue(key .. "#mode", state.mode)
    end
    xmlFile:setValue(key .. "#isOn", state.isOn)
end

local function writeState(self, streamId)
    local state = self[SPEC].state
    streamWriteFloat32(streamId, state.fuel)
    streamWriteFloat32(streamId, state.charge)
    if streamWriteBool(streamId, state.mode ~= nil) then
        streamWriteUIntN(streamId, state.mode, MODE_BITS)
    end
    streamWriteBool(streamId, state.isOn)
end

local function readState(self, streamId)
    local state = {fuel = streamReadFloat32(streamId), charge = streamReadFloat32(streamId)}
    if streamReadBool(streamId) then
        state.mode = streamReadUIntN(streamId, MODE_BITS)
    end
    state.isOn = streamReadBool(streamId)
    M.setState(self, state)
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

--- The oil weighs as much as in any other container.
function M:getAdditionalComponentMass(superFunc, component)
    local mass, spec = superFunc(self, component), self[SPEC]
    if component == self.components[1] and spec.state ~= nil then
        local fillType = g_fillTypeManager:getFillTypeByIndex(spec.fillType)
        mass = mass + spec.state.fuel * (fillType ~= nil and fillType.massPerLiter or 0)
    end
    return mass
end

--- Both contents as text.
function M.describe(state, capacity)
    return string.format(g_i18n:getText("psa_usedOil_level"), state.fuel, capacity) .. ", "
        .. string.format("%.0f kWh", state.charge)
end

function M:showInfo(superFunc, box)
    superFunc(self, box)
    local spec = self[SPEC]
    box:addLine(g_i18n:getText("psa_usedOil_line"), string.format("%.0f / %.0f l", spec.state.fuel, spec.capacity))
    box:addLine(g_i18n:getText("psa_info_stored"), string.format("%.0f kWh", spec.state.charge))
end
