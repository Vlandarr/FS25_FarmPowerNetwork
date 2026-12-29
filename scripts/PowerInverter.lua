-- ==========================================================
--  PowerInverter
--  The inverter: 12 kW on a wall or a stand, 100 kW on a wall, 350 kW on the ground (on a wall when set up before 0.1.0.19).
--  It connects storage with whatever uses or makes power within its range, gives greenhouses water and productions power
--  (PowerUsage.lua). Inverters in range of each other work as one, and stored power also gets from there to all others of the
--  farm, with a loss (PowerStorage.lua, "Network"). With empty hands its range
--  can be shown as a ring (RangeRing.lua).
--
--  XML: placeable.powerInverter
--    #maxPacks         slots of the largest unit that can be charged and sold from through it: the small cabinet has 6, a cabinet 8, a skid 40
--    #range            how far it reaches, in metres
--    #sellsPower       electricity can be sold through it
--    #isStanding       stands on the ground instead of hanging on a wall
--    #pallet           vehicle XML it is packed into when it is reset to the shop
--    #palletOption     the design option of the pallet that becomes this one
--    #lampPower        light that is always on
--    #lampRun          stored power is there for ADS equipment, charging stations
--    #lampGrid         the storage has nothing left to give, the grid supplies
--    #lampFault        no storage at any inverter of the farm, or all of it is switched off
--    .delivery.box(?)  #min #max   solid parts, see StorageDelivery.lua
--
--  On its pallet it is an ordinary vehicle with StorageDelivery.lua and connects nothing.
-- ==========================================================

PowerInverter = {}
local M = PowerInverter

local SPEC = "spec_" .. g_currentModName .. ".powerInverter"
local KEY = "placeable.powerInverter"

M.SPEC = SPEC

local DEFAULT_RANGE_M = 100
local LAMP_DISTANCE = 25
local LAMP_INTERVAL = 1000              -- ms
local nextLamps = 0

function M.prerequisitesPresent(specializations)
    return SpecializationUtil.hasSpecialization(PlaceableInfoTrigger, specializations)
end

function M.registerOverwrittenFunctions(placeableType)
    SpecializationUtil.registerOverwrittenFunction(placeableType, "updateInfo", M.updateInfo)
end

function M.registerEventListeners(placeableType)
    for _, name in ipairs({"onLoad", "onFinalizePlacement", "onDelete", "onOwnerChanged"}) do
        SpecializationUtil.registerEventListener(placeableType, name, M)
    end
end

function M.registerXMLPaths(schema, basePath)
    local key = basePath .. ".powerInverter"
    schema:setXMLSpecializationType("PowerInverter")
    schema:register(XMLValueType.INT, key .. "#maxPacks", "Slots of the largest storage unit that can be charged through it")
    schema:register(XMLValueType.BOOL, key .. "#sellsPower", "Electricity can be sold through it", false)
    schema:register(XMLValueType.FLOAT, key .. "#range", "How far it reaches in metres", DEFAULT_RANGE_M)
    schema:register(XMLValueType.BOOL, key .. "#isStanding", "Stands on the ground", false)
    schema:register(XMLValueType.STRING, key .. "#pallet", "Vehicle XML it is packed into")
    schema:register(XMLValueType.INT, key .. "#palletOption", "Design option of the pallet")
    for _, name in ipairs({"lampPower", "lampRun", "lampGrid", "lampFault"}) do
        schema:register(XMLValueType.NODE_INDEX, key .. "#" .. name, "Lit lens")
    end
    schema:register(XMLValueType.VECTOR_TRANS, key .. ".delivery.box(?)#min", "Solid part, lowest corner")
    schema:register(XMLValueType.VECTOR_TRANS, key .. ".delivery.box(?)#max", "Solid part, highest corner")
    schema:setXMLSpecializationType()
end

function M.getMaxPacks(inverter)
    return inverter[SPEC].maxPacks
end

function M.getCanSell(inverter)
    return inverter[SPEC].canSell == true
end

--- In metres, from its middle.
function M.getRange(inverter)
    return inverter[SPEC].range
end

--- Design of its transport form, nil for all that have only one.
function M.getPalletOption(object)
    return object[SPEC] ~= nil and object[SPEC].palletOption or nil
end

function M.isInverter(object)
    return object ~= nil and object[SPEC] ~= nil
end

--- What ran until now ran with the inverters until now.
local function settle(self)
    if self.isServer and not g_currentMission.isExitingGame then
        PowerGrid.settleAll()
    end
end

--- Takes it out of the network. Also before it is sold or packed up, delete() comes later.
function M.remove(self)
    if PowerStorage.getInverters()[self] then
        settle(self)
        PowerStorage.removeInverter(self)
    end
end

function M:onLoad(savegame)
    local spec, xmlFile = self[SPEC], self.xmlFile
    local pallet = xmlFile:getValue(KEY .. "#pallet")
    spec.pallet = pallet ~= nil and Utils.getFilename(pallet, self.baseDirectory) or nil
    spec.palletOption = xmlFile:getValue(KEY .. "#palletOption")
    spec.range = xmlFile:getValue(KEY .. "#range", DEFAULT_RANGE_M)
    spec.maxPacks = xmlFile:getValue(KEY .. "#maxPacks", math.huge)
    spec.canSell = xmlFile:getValue(KEY .. "#sellsPower", false)
    spec.boxes = PowerStorage.loadBoxes(xmlFile, KEY)
    spec.lamps = {}
    for _, name in ipairs({"lampRun", "lampGrid", "lampFault"}) do
        spec.lamps[name] = xmlFile:getValue(KEY .. "#" .. name, nil, self.components, self.i3dMappings)
    end
    M.showLamp(self, nil)
    -- Known to ADS as something on a wall, so that it puts nothing onto it.
    local wall = PowerStorage.getAds("ADS_WallMount")
    if not xmlFile:getValue(KEY .. "#isStanding", false) and wall ~= nil and wall.initialize ~= nil then
        wall.initialize(self, {clearance = 0.001})
    end
end

--- One of the three, the first light is always on.
function M.showLamp(self, shown)
    for name, node in pairs(self[SPEC].lamps) do
        setVisibility(node, name == shown)
    end
    self[SPEC].shownLamp = shown
end

--- known: by list, whether it has something to give. Inverters at the same storage share it.
function M.getLamp(self, known)
    local _, _, _, list = PowerStorage.getInverterUnits(self)
    if #list == 0 then
        return "lampFault"
    end
    if known[list] == nil then
        known[list] = PowerStorage.getHasUsable(list)
    end
    return known[list] and "lampRun" or "lampGrid"
end

--- Once a second, and only what is near the camera.
function M.update()
    if g_time < nextLamps or next(PowerStorage.getInverters()) == nil or g_dedicatedServer ~= nil then
        return
    end
    nextLamps = g_time + LAMP_INTERVAL
    local camera = g_cameraManager:getActiveCamera()
    if camera == nil or camera == 0 then
        return
    end
    local cx, cy, cz = getWorldTranslation(camera)
    local known = {}
    for inverter in pairs(PowerStorage.getInverters()) do
        if PowerStorage.isLive(inverter) then
            local x, y, z = getWorldTranslation(inverter.rootNode)
            if (x - cx) ^ 2 + (y - cy) ^ 2 + (z - cz) ^ 2 < LAMP_DISTANCE ^ 2 then
                local lamp = M.getLamp(inverter, known)
                if lamp ~= inverter[SPEC].shownLamp then
                    M.showLamp(inverter, lamp)
                end
            end
        end
    end
end

function M.reset()
    nextLamps = 0
end

function M:onFinalizePlacement()
    if self.propertyState ~= PlaceablePropertyState.CONSTRUCTION_PREVIEW then
        settle(self)
        PowerStorage.addInverter(self)
    end
end

function M:onDelete()
    M.remove(self)
end

function M:onOwnerChanged()
    PowerStorage.invalidate()
end

function M:updateInfo(superFunc, info)
    superFunc(self, info)
    local list, numTooLarge, hasPump, supplying, pumps = PowerStorage.getInverterUnits(self)
    local charge, capacity = PowerStorage.getListTotals(list)
    table.insert(info, {title = g_i18n:getText("psa_inverter_range"), text = string.format("%.0f m", M.getRange(self))})
    table.insert(info, {title = g_i18n:getText("psa_inverter_storage"),
        text = #list > 0 and string.format("%d, %.0f / %.0f kWh", #list, charge, capacity) or g_i18n:getText("psa_inverter_none")})
    if #supplying > #list then
        local arriving, count = PowerStorage.getArriving(supplying, list)
        table.insert(info, {title = g_i18n:getText("psa_inverter_others"), text = string.format("%d, %.0f kWh", count, arriving)})
    end
    if numTooLarge > 0 then
        table.insert(info, {title = g_i18n:getText("psa_inverter_tooLarge"), text = string.format("%d", numTooLarge)})
    end
    if hasPump then
        -- LEAST_KWH is enough for 50 l
        local text = PowerStorage.getHasUsable(supplying, PowerStorage.LEAST_KWH) and "psa_box_hasPump" or "psa_box_noPower"
        for i = 1, text == "psa_box_noPower" and #pumps or 0 do
            text = StorageChargingStation.getHasGrid(pumps[i]) and "psa_box_grid" or text
        end
        table.insert(info, {title = g_i18n:getText("psa_box_water"), text = g_i18n:getText(text)})
    end
    if PowerStorage.CONFIG.ENHANCED_POWER then
        table.insert(info, {title = g_i18n:getText("psa_menu_enhanced"), text = g_i18n:getText("ui_on")})
    end
end
