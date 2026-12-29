-- ==========================================================
--  WaterPump
--  A well with an electric pump and its pressure tank: fills tankers with water, for power instead of money. Power, prompt
--  and messages are those of StorageChargingStation.lua. Here is what moves while it runs: the wheel of the valve opens,
--  the pressure falls and the needle trembles, and afterwards the pump brings the pressure back.
--  Greenhouses in range of an inverter that also has a pump in range get their water by themselves, and so do those near
--  the EM-100 or EM-150 that connects a pump to the grid (PowerUsage.lua).
--
--  XML: placeable.waterPump
--    #handwheel #needle            both turn around their local z axis
--    #restPressure #flowPressure   psi on the gauge
-- ==========================================================

WaterPump = {}
local M = WaterPump

local SPEC = "spec_" .. g_currentModName .. ".waterPump"
local KEY = "placeable.waterPump"
M.SPEC = SPEC

local TURNS = 1.5                       -- of the wheel, until the valve is open
local VALVE_MS = 1100
local FALL_MS, RISE_MS = 500, 2600      -- of the pressure, for about two thirds of the way
local TREMBLE = 0.9                     -- psi
local DEGREES_PER_PSI, MIDDLE_PSI = 2.7, 50     -- the dial: 50 is at the top, more is to the right

local pumps = {}

function M.prerequisitesPresent(specializations)
    return SpecializationUtil.hasSpecialization(PlaceableBuyingStation, specializations)
end

function M.registerEventListeners(placeableType)
    for _, name in ipairs({"onLoad", "onUpdate", "onFinalizePlacement", "onDelete", "onOwnerChanged"}) do
        SpecializationUtil.registerEventListener(placeableType, name, M)
    end
end

function M.registerXMLPaths(schema, basePath)
    local key = basePath .. ".waterPump"
    schema:setXMLSpecializationType("WaterPump")
    schema:register(XMLValueType.NODE_INDEX, key .. "#handwheel", "Wheel of the valve")
    schema:register(XMLValueType.NODE_INDEX, key .. "#needle", "Needle of the gauge")
    schema:register(XMLValueType.FLOAT, key .. "#restPressure", "psi while nothing flows", 41)
    schema:register(XMLValueType.FLOAT, key .. "#flowPressure", "psi while it fills", 27)
    schema:setXMLSpecializationType()
end

--- Those that stand, for greenhouses at an inverter (PowerStorage.lua, "Network").
function M.getPumps()
    return pumps
end

function M:onFinalizePlacement()
    if self.propertyState ~= PlaceablePropertyState.CONSTRUCTION_PREVIEW then
        pumps[self] = true
        PowerStorage.invalidate()
    end
end

function M:onDelete()
    pumps[self] = nil
    PowerStorage.invalidate()
end

function M:onOwnerChanged()
    PowerStorage.invalidate()
end

function M.reset()
    pumps = {}
end

local function show(spec, tremble)
    local t = spec.opening * spec.opening * (3 - 2 * spec.opening)
    setRotation(spec.handwheel, 0, 0, t * TURNS * 2 * math.pi)
    setRotation(spec.needle, 0, 0, math.rad((MIDDLE_PSI - spec.pressure - (tremble or 0)) * DEGREES_PER_PSI))
end

function M:onLoad(savegame)
    local spec, station = self[SPEC], self:getBuyingStation()
    spec.handwheel = self.xmlFile:getValue(KEY .. "#handwheel", nil, self.components, self.i3dMappings)
    spec.needle = self.xmlFile:getValue(KEY .. "#needle", nil, self.components, self.i3dMappings)
    spec.restPressure = self.xmlFile:getValue(KEY .. "#restPressure", 41)
    spec.flowPressure = self.xmlFile:getValue(KEY .. "#flowPressure", 27)
    spec.opening, spec.pressure = 0, spec.restPressure
    spec.trigger = station ~= nil and station.loadTriggers[1] or nil
    if spec.trigger == nil or spec.handwheel == nil or spec.needle == nil or not self.isClient or g_dedicatedServer ~= nil then
        spec.trigger = nil
        return
    end
    show(spec)
    local startLoading = spec.trigger.startLoading
    spec.trigger.startLoading = function(trigger, ...)
        self:raiseActive()
        return startLoading(trigger, ...)
    end
end

--- Runs from the start of the filling until everything is at rest again.
function M:onUpdate(dt)
    local spec = self[SPEC]
    if spec.trigger == nil then
        return
    end
    local isRunning = spec.trigger.isLoading
    if not isRunning and spec.opening == 0 and spec.pressure == spec.restPressure then
        return
    end
    self:raiseActive()
    spec.opening = math.max(0, math.min(1, spec.opening + (isRunning and dt or -dt) / VALVE_MS))
    local target = isRunning and spec.flowPressure or spec.restPressure
    spec.pressure = spec.pressure + (target - spec.pressure) * (1 - math.exp(-dt / (isRunning and FALL_MS or RISE_MS)))
    if not isRunning and math.abs(target - spec.pressure) < 0.05 then
        spec.pressure = target
    end
    show(spec, isRunning and TREMBLE * spec.opening * math.sin(g_time * 0.013) * math.sin(g_time * 0.0047) or 0)
end
