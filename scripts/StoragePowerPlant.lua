-- ==========================================================
--  StoragePowerPlant
--  Productions that make electric charge out of fuel: Heizo-ePower, used oil generator. Everything
--  else about them is the game's own production point: menu, shared throughput, selling, distributing.
--  Set to "Distributing" they reach all storage of the farm (PowerStorage.deliverProductions).
--
--  What is worked out here:
--  * With matchPrices: the litres of every input, before the production point reads them. The
--    electricity is worth MARGIN times what the input would bring at its average price over the year.
--    The prices are those of the map. The server decides and tells clients that join.
--  * Room for electricity: what the production makes in one hour. Delivery is once an hour. It
--    comes earlier when the room is nearly used up, so that the production never has to wait for it.
--  The speed is the game's: on longer months it slows productions down, so that a month makes the same.
--  * A filler for fuel that is brought by hand: UsedOilTank.
--
--  XML: placeable.storagePowerPlant
--    #smokeNode        shown while it runs
--    #matchPrices      work out the inputs
--    .filler           #node opening, pointing up, #fillType, #capNode cap that comes off while oil is poured
--    #paintSlot        material that takes the colour chosen in the shop (colorConfigurations)
--    #pallet           vehicle XML it becomes when it is sent back to the shop, see PlantTransport.lua
--    .delivery.box(?)  #min #max   solid parts, have to be free when it is set up from its transport form
-- ==========================================================

StoragePowerPlant = {}
local M = StoragePowerPlant

local SPEC = "spec_" .. g_currentModName .. ".storagePowerPlant"
local KEY = "placeable.storagePowerPlant"
local PRODUCTIONS = "placeable.productionPoint.productions"
local CAPACITIES = "placeable.productionPoint.storage.capacity"

M.SPEC = SPEC
M.MARGIN = 1.1
-- Base game averages, for maps without a price for one of them
M.FALLBACK_PRICES = {WOODCHIPS = 0.319, STRAW = 0.041, ELECTRICCHARGE = 0.35}

M.EARLY_LEVEL = 0.9                 -- of the room for electricity, then it is delivered before the full hour

local INTERVAL_MS = 1000
local lastUpdate = 0
local plants = {}

function M.prerequisitesPresent(specializations)
    return SpecializationUtil.hasSpecialization(PlaceableProductionPoint, specializations)
end

function M.registerEventListeners(placeableType)
    for _, name in ipairs({"onPreLoad", "onLoad", "onFinalizePlacement", "onDelete", "onReadStream", "onWriteStream"}) do
        SpecializationUtil.registerEventListener(placeableType, name, M)
    end
end

function M.registerXMLPaths(schema, basePath)
    schema:setXMLSpecializationType("StoragePowerPlant")
    schema:register(XMLValueType.NODE_INDEX, basePath .. ".storagePowerPlant#smokeNode", "Shown while it runs")
    schema:register(XMLValueType.BOOL, basePath .. ".storagePowerPlant#matchPrices", "Work out the inputs from the prices", false)
    schema:register(XMLValueType.NODE_INDEX, basePath .. ".storagePowerPlant.filler#node", "Opening of the tank, filled by hand")
    schema:register(XMLValueType.STRING, basePath .. ".storagePowerPlant.filler#fillType", "Fuel")
    schema:register(XMLValueType.NODE_INDEX, basePath .. ".storagePowerPlant.filler#capNode", "Cap of the tank")
    schema:register(XMLValueType.STRING, basePath .. ".storagePowerPlant#paintSlot", "Material that takes the chosen colour")
    schema:register(XMLValueType.STRING, basePath .. ".storagePowerPlant#pallet", "Vehicle XML it is packed into")
    schema:register(XMLValueType.VECTOR_TRANS, basePath .. ".storagePowerPlant.delivery.box(?)#min", "Solid part, lowest corner")
    schema:register(XMLValueType.VECTOR_TRANS, basePath .. ".storagePowerPlant.delivery.box(?)#max", "Solid part, highest corner")
    schema:setXMLSpecializationType()
end

-- ----------------------------------------------------------
--  Recipe
-- ----------------------------------------------------------
--- Average price over the year for a litre or a kWh.
function M.getAveragePrice(name)
    local fillType = g_fillTypeManager:getFillTypeByIndex(g_fillTypeManager:getFillTypeIndexByName(name))
    local price = fillType ~= nil and fillType.pricePerLiter or 0
    local sum, count = 0, 0
    for _, factor in pairs(fillType ~= nil and fillType.economy ~= nil and fillType.economy.factors or {}) do
        sum, count = sum + factor, count + 1
    end
    price = count > 0 and price * sum / count or price
    if price > 0 and price < math.huge then
        return price, false
    end
    return M.FALLBACK_PRICES[name], true
end

--- Litres that are worth kWh / MARGIN, whole ones.
function M.getInputAmount(name, kWh)
    return math.max(math.floor(kWh * M.getAveragePrice(PowerStorage.FILL_TYPE_NAME) / (M.MARGIN * M.getAveragePrice(name)) + 0.5), 1)
end

--- The placeable's own XML file is only read, never saved.
function M:onPreLoad(savegame)
    local xmlFile = self.xmlFile
    local isMatching, missing = xmlFile:getValue(KEY .. "#matchPrices", false), nil
    local most, sum = 0, 0
    xmlFile:iterate(PRODUCTIONS .. ".production", function(_, key)
        local name = xmlFile:getValue(key .. ".inputs.input(0)#fillType")
        local kWh = xmlFile:getValue(key .. ".outputs.output(0)#amount")
        if g_fillTypeManager:getFillTypeIndexByName(name) == nil then
            missing = name
        elseif isMatching then
            xmlFile:setValue(key .. ".inputs.input(0)#amount", M.getInputAmount(name, kWh))
        end
        local perHour = kWh * xmlFile:getValue(key .. "#cyclesPerHour", 0)
        most, sum = math.max(most, perHour), sum + perHour
    end)
    if missing ~= nil then
        Logging.warning("PowerStorage: %s is not loaded, there is no fill type %s", tostring(self.configFileName), missing)
        self:setLoadingState(PlaceableLoadingState.ERROR)
        return
    end
    xmlFile:iterate(CAPACITIES, function(_, key)
        if xmlFile:getValue(key .. "#fillType") == PowerStorage.FILL_TYPE_NAME then
            xmlFile:setValue(key .. "#capacity", xmlFile:getValue(PRODUCTIONS .. "#sharedThroughputCapacity", true) and most or sum)
        end
    end)
end

--- Prices and what comes out of them, to compare with the money in the game.
local function writeLog(self)
    local economy, point = g_currentMission.economyManager, self.spec_productionPoint.productionPoint
    local function describe(name)
        local average, isMissing = M.getAveragePrice(name)
        local now = economy ~= nil and economy.getPricePerLiter ~= nil
            and economy:getPricePerLiter(g_fillTypeManager:getFillTypeIndexByName(name)) or nil
        return string.format("%s %.3f%s (now %s)", name, average, isMissing and " assumed" or "", now ~= nil and string.format("%.3f", now) or "?")
    end
    local power, parts = M.getAveragePrice(PowerStorage.FILL_TYPE_NAME), {describe(PowerStorage.FILL_TYPE_NAME)}
    for _, production in ipairs(point.productions) do
        local input, output = production.inputs[1], production.outputs[1]
        local name = g_fillTypeManager:getFillTypeNameByIndex(input.type)
        table.insert(parts, string.format("%s: %.0f l make %.0f kWh, worth %.2f times the input", describe(name), input.amount, output.amount,
            output.amount * power / (input.amount * M.getAveragePrice(name))))
    end
    Logging.info("PowerStorage: %s, average prices: %s", self:getName(), table.concat(parts, "; "))
end

--- A new hour: full batteries may have room again. The speed is the game's own, a month makes the
--- same amount however many days it has.
function M:onHourChanged()
    for plant in pairs(plants) do
        plant[SPEC].isDeliveredEarly = nil
    end
end

--- As ADS paints its wall heaters: only the colour, everything else stays as in the model. slotName: nil for no paint.
function M.applyPaint(self, slotName)
    local item = slotName ~= nil and self.configurations ~= nil
        and ConfigurationUtil.getConfigItemByConfigId(self.configFileName, "color", self.configurations.color) or nil
    if item == nil then
        return
    end
    local material = VehicleMaterial.new(self.baseDirectory)
    material:setColor((item:getColor(self)))
    material:apply(self.rootNode, slotName, true)
end

function M:onLoad(savegame)
    M.applyPaint(self, self.xmlFile:getValue(KEY .. "#paintSlot"))
    local pallet = self.xmlFile:getValue(KEY .. "#pallet")
    self[SPEC].pallet = pallet ~= nil and Utils.getFilename(pallet, self.baseDirectory) or nil
    self[SPEC].boxes = PowerStorage.loadBoxes(self.xmlFile, KEY)
    self[SPEC].isNew = savegame == nil
    self[SPEC].isMatching = self.xmlFile:getValue(KEY .. "#matchPrices", false)
    self[SPEC].smokeNode = self.xmlFile:getValue(KEY .. "#smokeNode", nil, self.components, self.i3dMappings)
    if self[SPEC].smokeNode ~= nil then
        setVisibility(self[SPEC].smokeNode, false)
    end
end

function M:onFinalizePlacement()
    local point = self.spec_productionPoint.productionPoint
    if self.propertyState == PlaceablePropertyState.CONSTRUCTION_PREVIEW or point == nil then
        return
    end
    plants[self] = true
    if self.isServer then
        if self[SPEC].isNew then        -- like every production that makes electricity it starts with selling
            point:setOutputDistributionMode(g_fillTypeManager:getFillTypeIndexByName(PowerStorage.FILL_TYPE_NAME), ProductionPoint.OUTPUT_MODE.DIRECT_SELL)
        end
        if self[SPEC].isMatching then
            writeLog(self)
        end
    end
    local filler = self.xmlFile:getValue(KEY .. ".filler#node", nil, self.components, self.i3dMappings)
    if filler ~= nil then
        UsedOilTank.add(self, filler, g_fillTypeManager:getFillTypeIndexByName(self.xmlFile:getValue(KEY .. ".filler#fillType")),
            self.xmlFile:getValue(KEY .. ".filler#capNode", nil, self.components, self.i3dMappings))
    end
end

-- ----------------------------------------------------------
--  Plants that can be moved (used oil generator)
-- ----------------------------------------------------------
function M.getPlants()
    return plants
end

--- One that goes back to the shop as a vehicle.
function M.isMovable(object)
    return object ~= nil and object[SPEC] ~= nil and object[SPEC].pallet ~= nil
end

local function getFuel(self)
    return g_fillTypeManager:getFillTypeIndexByName(self.xmlFile:getValue(KEY .. ".filler#fillType"))
end

--- What moves along, see PlantTransport.lua.
function M.getState(self)
    local point, power = self.spec_productionPoint.productionPoint, g_fillTypeManager:getFillTypeIndexByName(PowerStorage.FILL_TYPE_NAME)
    local modes, mode = ProductionPoint.OUTPUT_MODE, ProductionPoint.OUTPUT_MODE.KEEP
    if point.outputFillTypeIdsDirectSell[power] then
        mode = modes.DIRECT_SELL
    elseif point.outputFillTypeIdsAutoDeliver[power] then
        mode = modes.AUTO_DELIVER
    end
    local fuel = getFuel(self)
    return {fuel = point.storage:getFillLevel(fuel), charge = point.storage:getFillLevel(power), mode = mode, isOn = #point.activeProductions > 0},
        point.storage:getCapacity(fuel)
end

--- Server, right after it was set up. Clients get it with the plant itself.
function M.setState(self, state)
    local point, power = self.spec_productionPoint.productionPoint, g_fillTypeManager:getFillTypeIndexByName(PowerStorage.FILL_TYPE_NAME)
    point.storage:setFillLevel(state.fuel, getFuel(self))
    point.storage:setFillLevel(state.charge, power)
    if state.mode ~= nil then
        point:setOutputDistributionMode(power, state.mode, true)
    end
    if state.isOn then
        for _, production in ipairs(point.productions) do
            point:setProductionState(production.id, true, true)
        end
    end
end

--- Server: its contents have moved on. It is deleted a moment later and must not use, sell or deliver them until then.
function M.retire(self)
    UsedOilTank.remove(self)
    plants[self] = nil
    local point = self.spec_productionPoint.productionPoint
    for _, production in ipairs(point.productions) do
        point:setProductionState(production.id, false)
    end
    for _, fillType in ipairs({getFuel(self), g_fillTypeManager:getFillTypeIndexByName(PowerStorage.FILL_TYPE_NAME)}) do
        point.storage:setFillLevel(0, fillType)
    end
end

function M:onDelete()
    UsedOilTank.remove(self)
    plants[self] = nil
end

function M:onWriteStream(streamId, connection)
    if not connection:getIsServer() then
        for _, production in ipairs(self.spec_productionPoint.productionPoint.productions) do
            streamWriteFloat32(streamId, production.inputs[1].amount)
        end
        streamWriteBool(streamId, UsedOilTank.getIsPumping(self))
    end
end

function M:onReadStream(streamId, connection)
    if connection:getIsServer() then
        for _, production in ipairs(self.spec_productionPoint.productionPoint.productions) do
            production.inputs[1].amount = streamReadFloat32(streamId)
        end
        UsedOilTank.setIsPumping(self, streamReadBool(streamId))
    end
end

-- ----------------------------------------------------------
--  Once a second
-- ----------------------------------------------------------
local function getIsRunning(point)
    local running = ProductionPoint.PROD_STATUS ~= nil and ProductionPoint.PROD_STATUS.RUNNING or nil
    for _, production in ipairs(point.activeProductions or {}) do
        if running ~= nil and production.status == running then
            return true
        end
    end
    return false
end

--- Once an hour at most: with full batteries it is of no use to try again.
local function getNeedsDelivery(plant)
    local point, fillType = plant.spec_productionPoint.productionPoint, g_fillTypeManager:getFillTypeIndexByName(PowerStorage.FILL_TYPE_NAME)
    if plant[SPEC].isDeliveredEarly or point.outputFillTypeIdsAutoDeliver == nil or not point.outputFillTypeIdsAutoDeliver[fillType] then
        return false
    end
    return point.storage:getFillLevel(fillType) >= M.EARLY_LEVEL * point.storage:getCapacity(fillType)
end

function M.update()
    if next(plants) == nil or g_time < lastUpdate + INTERVAL_MS then
        return
    end
    lastUpdate = g_time
    local needsDelivery = false
    for plant in pairs(plants) do
        local spec = plant[SPEC]
        if spec.smokeNode ~= nil and g_dedicatedServer == nil then
            local isRunning = getIsRunning(plant.spec_productionPoint.productionPoint)
            if spec.isSmoking ~= isRunning then
                spec.isSmoking = isRunning
                setVisibility(spec.smokeNode, isRunning)
            end
        end
        if plant.isServer then
            if getNeedsDelivery(plant) then
                spec.isDeliveredEarly, needsDelivery = true, true
            end
        end
    end
    if needsDelivery then
        PowerStorage.deliverProductions()
    end
end

function M.reset()
    plants, lastUpdate = {}, 0
end
