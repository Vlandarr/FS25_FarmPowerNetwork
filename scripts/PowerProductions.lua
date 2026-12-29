-- ==========================================================
--  PowerProductions
--  Electricity from productions: biogas plants, generators, heating plants, of the game, the map or
--  other mods. By the inverter rule (PowerStorage.lua, "Electricity of wind, sun and productions")
--    * without an inverter within range it is lost,
--    * at a 350 kW inverter it is sold, or charges storage first when the player sets that for this
--      production in the production menu,
--    * at a 100 kW inverter it charges storage, and the rest is lost: that one can't sell.
--  Productions that can store their electricity have the game's own choice for it: "Distributing"
--  charges storage (PowerStorage.deliverProductions), "Selling" is treated as above, "Storing" keeps it.
--  What the game passes on between productions is left alone.
--
--  The game collects what is sold directly in ProductionPoint.soldFillTypesToPayOut and pays for
--  it later. Electricity that may not simply be sold is taken off there right after it was added, or out of
--  the production's own storage before the game sells it, and kept. Once an hour, before saving and
--  before the production is removed it goes into storage, back to be paid, or is lost. A production
--  that may sell and is set to sell is not touched at all.
--  PowerLedger counts each plant's sales and losses here. PowerStorage counts automatic deliveries
--  when they actually leave the plant's own storage.
--
--  * The game's code for this can't be read, only its names. If the field is not there, the
--    production goes on selling and the log says so.
--  * Off: modSettings/FS25_FarmPowerNetwork.xml, inverterRule#isOn="false" gives back the game's sales,
--    productions#chargeStorage="false" keeps productions from charging storage.
-- ==========================================================

PowerProductions = {}
local M = PowerProductions

local FIELD = "soldFillTypesToPayOut"
local PERMISSION = "manageProductions"

local isInstalled, isMissingLogged = false, false
local pending = {}              -- by production: kWh made since the last delivery
local books = {}                -- by production: what happened since the last full hour, for the log

local function getFillType()
    return g_fillTypeManager:getFillTypeIndexByName(PowerStorage.FILL_TYPE_NAME)
end

local kinds = setmetatable({}, {__mode = "k"})      -- by production: how it puts out electricity

--- {direct = it can only sell it, stored = it keeps it in its own storage}, nil without electricity.
local function getKind(point)
    local fillType = getFillType()
    if point == nil or fillType == nil or point.productions == nil then
        return nil
    end
    local kind = kinds[point]
    if kind == nil or kind.productions ~= point.productions then
        kind = {productions = point.productions, direct = false, stored = false}
        for _, production in pairs(point.productions) do
            for _, output in pairs(production.outputs or {}) do
                if output.type == fillType then
                    kind[output.sellDirectly and "direct" or "stored"] = true
                end
            end
        end
        kinds[point] = kind
    end
    return (kind.direct or kind.stored) and kind or nil
end

--- True when the production makes electricity that it can only sell directly.
function M.getIsSupported(point)
    local kind = getKind(point)
    return kind ~= nil and kind.direct
end

--- True when it keeps electricity in its own storage.
function M.getStoresPower(point)
    local kind = getKind(point)
    return kind ~= nil and kind.stored
end

--- Never while CONFIG.PRODUCTIONS_CHARGE is off: then it isn't offered, and what a savegame says is dropped.
function M.getIsDistributing(point)
    return PowerStorage.CONFIG.PRODUCTIONS_CHARGE and point.psaDistributesPower == true
end

local function logMissing(point, fillType)
    if isMissingLogged then
        return
    end
    isMissingLogged = true
    local names = {}
    for name, value in pairs(point) do
        if type(value) == "table" and type(value[fillType]) == "number" then
            table.insert(names, tostring(name))
        end
    end
    Logging.error("PowerStorage: this version of the game has no ProductionPoint.%s (similar: %s). Productions go on selling their electricity.",
        FIELD, table.concat(names, ", "))
end

local function addToBook(point, made, stored, lost)
    local book = books[point] or {made = 0, stored = 0, lost = 0}
    book.made, book.stored, book.lost = book.made + made, book.stored + stored, book.lost + lost
    books[point] = book
end

--- What was made since the last delivery, by production. It is up to the caller now.
function M.takePending()
    local taken = pending
    if next(taken) ~= nil then
        pending = {}
    end
    return taken
end

--- Of kWh from takePending, stored went into storage. The game sells the rest, or it is lost.
function M.finish(point, kWh, stored)
    local farmId = point:getOwnerFarmId()
    local maySell = PowerStorage.getMaySell(point.owningPlaceable, point)
    local remainder = kWh - stored
    local sold = maySell and type(point[FIELD]) == "table" and remainder or 0
    local lost = remainder - sold
    PowerLedger.recordFlow(farmId, "plant", point.owningPlaceable, stored, sold, lost)
    addToBook(point, kWh, stored, lost)
    if not maySell then
        PowerWaste.add(farmId, point.owningPlaceable, lost)
    elseif sold > 0 then
        local payout, fillType = point[FIELD], getFillType()
        payout[fillType] = (payout[fillType] or 0) + sold
        PowerLedger.addSold(farmId, sold)
    end
end

--- The game sells it all, at once or out of the production's own storage at the next full hour. Only counted, for the
--- power monitor. What was paid in between is no longer there, so then all that is there is new.
local function sellByGame(self, superFunc, farmId, kind, ...)
    local fillType = getFillType()
    local function getLevels()
        local isStoredSold = kind.stored and self.storage ~= nil and self.outputFillTypeIdsDirectSell ~= nil and self.outputFillTypeIdsDirectSell[fillType]
        return type(self[FIELD]) == "table" and self[FIELD][fillType] or 0, isStoredSold and self.storage:getFillLevel(fillType) or 0
    end
    local soldBefore, storedBefore = getLevels()
    local result = superFunc(self, ...)
    local sold, stored = getLevels()
    local direct = sold >= soldBefore and sold - soldBefore or sold
    local total = direct + math.max(stored - storedBefore, 0)
    if total > 0 then
        PowerLedger.addSold(farmId, total)
        PowerLedger.recordFlow(farmId, "plant", self.owningPlaceable, 0, total)
    end
    return result
end

--- Takes the place of ProductionPoint.updateProduction.
local function updateProduction(self, superFunc, ...)
    local kind = self.isServer and self.owningPlaceable ~= nil and getKind(self) or nil
    local farmId = kind ~= nil and self:getOwnerFarmId() or nil
    if farmId == nil or farmId <= 0 or farmId == FarmManager.SPECTATOR_FARM_ID then
        return superFunc(self, ...)
    end
    local maySell = PowerStorage.getMaySell(self.owningPlaceable, self)
    if maySell and not (kind.direct and M.getIsDistributing(self) and #PowerStorage.getUnitsOf(self) > 0) then
        return sellByGame(self, superFunc, farmId, kind, ...)
    end
    local fillType = getFillType()
    local sold = self[FIELD]
    local before = type(sold) == "table" and sold[fillType] or 0
    local result = superFunc(self, ...)
    sold = self[FIELD]
    if type(sold) ~= "table" then
        logMissing(self, fillType)
        return result
    end
    local after = sold[fillType] or 0
    -- Less than before: it was paid in between, and all of it is new.
    local made = after >= before and after - before or after
    if made > 0 then
        sold[fillType] = math.max(after - made, 0)
    end
    -- Set to "Selling": out of its own storage before the game sells it
    if kind.stored and not maySell and self.storage ~= nil and self.outputFillTypeIdsDirectSell ~= nil and self.outputFillTypeIdsDirectSell[fillType] then
        local level = self.storage:getFillLevel(fillType) or 0
        if level > 0 then
            self.storage:setFillLevel(0, fillType)
            made = made + level
        end
    end
    if made > 0 then
        pending[self] = (pending[self] or 0) + made
    end
    return result
end

--- One line for every production that stored or lost some, to compare with the money in the game.
function M.writeLog()
    if next(books) == nil then
        return
    end
    for point, book in pairs(books) do
        if PowerStorage.CONFIG.LOG_PRODUCTIONS then
            Logging.info("PowerStorage: %s made %.1f kWh in the last hour, %.1f stored, %.1f left to the game to sell, %.1f lost",
                point.getName ~= nil and point:getName() or "production", book.made, book.stored, book.made - book.stored - book.lost, book.lost)
        end
    end
    books = {}
end

function M.reset()
    books, pending, isMissingLogged = {}, {}, false
end

-- ----------------------------------------------------------
--  The player's choice
-- ----------------------------------------------------------
local function getMayChange(point, connection)
    local farmId = point:getOwnerFarmId()
    if farmId == nil or farmId <= 0 or farmId == FarmManager.SPECTATOR_FARM_ID then
        return false
    end
    if connection == nil then
        return g_currentMission:getHasPlayerPermission(PERMISSION)
    end
    local player = g_currentMission.playerSystem:getPlayerByConnection(connection)
    return player ~= nil and player.farmId == farmId and g_currentMission:getHasPlayerPermission(PERMISSION, connection, farmId)
end

--- On the server for everyone, on a client as a request.
function M.setDistributing(point, isOn)
    if g_server ~= nil then
        point.psaDistributesPower = isOn
        g_server:broadcastEvent(PowerProductionEvent.new(point, isOn))
    else
        g_client:getServerConnection():sendEvent(PowerProductionEvent.new(point, isOn))
    end
end

--- A key of the menu that no other button there uses.
local function getFreeAction(buttons)
    for _, name in ipairs({"MENU_EXTRA_2", "MENU_EXTRA_1", "MENU_ACTIVATE", "MENU_CANCEL", "ACTIVATE_OBJECT"}) do
        local action, isFree = InputAction[name], true
        for _, button in pairs(buttons) do
            isFree = isFree and button.inputAction ~= action
        end
        if action ~= nil and isFree then
            return action
        end
    end
    return nil
end

--- Added to InGameMenuProductionFrame.updateMenuButtons.
local function updateMenuButtons(self)
    if not PowerStorage.CONFIG.PRODUCTIONS_CHARGE or self.menuButtonInfo == nil or self.pointsSelector == nil
        or self.pointsSelector:getState() ~= InGameMenuProductionFrame.POINTS_OWNED then
        return
    end
    local _, point = self:getSelectedProduction()
    if not M.getIsSupported(point) or not getMayChange(point) then
        return
    end
    local action = getFreeAction(self.menuButtonInfo)
    if action == nil then
        Logging.warning("PowerStorage: no free key in the production menu for sending power to the storage")
        return
    end
    table.insert(self.menuButtonInfo, {
        profile = "buttonOk",
        inputAction = action,
        text = g_i18n:getText(M.getIsDistributing(point) and "psa_production_sell" or "psa_production_store"),
        callback = function()
            M.setDistributing(point, not M.getIsDistributing(point))
            self:updateMenuButtons()
        end
    })
    if self.setMenuButtonInfoDirty ~= nil then
        self:setMenuButtonInfoDirty()
    end
end

-- ----------------------------------------------------------
--  Savegame, network, hooks
-- ----------------------------------------------------------
--- Has to run while the mod is loaded: the game registers the savegame paths before the map.
function M.installHooks()
    if isInstalled then
        return
    end
    if ProductionPoint == nil or ProductionPoint.updateProduction == nil or ProductionPoint.loadFromXMLFile == nil then
        Logging.warning("PowerStorage: productions can't send their electricity to the storage in this version of the game")
        return
    end
    isInstalled = true
    ProductionPoint.updateProduction = Utils.overwrittenFunction(ProductionPoint.updateProduction, updateProduction)
    if ProductionPoint.delete ~= nil then
        ProductionPoint.delete = Utils.overwrittenFunction(ProductionPoint.delete, function(self, superFunc, ...)
            if pending[self] ~= nil then
                PowerStorage.deliverProductions(true)
            end
            books[self] = nil
            return superFunc(self, ...)
        end)
    end
    ProductionPoint.registerSavegameXMLPaths = Utils.appendedFunction(ProductionPoint.registerSavegameXMLPaths, function(schema, basePath)
        schema:register(XMLValueType.BOOL, basePath .. "#psaDistributesPower", "Its electricity charges storage first")
    end)
    ProductionPoint.saveToXMLFile = Utils.appendedFunction(ProductionPoint.saveToXMLFile, function(self, xmlFile, key)
        if M.getIsDistributing(self) then
            xmlFile:setValue(key .. "#psaDistributesPower", true)
        end
    end)
    ProductionPoint.loadFromXMLFile = Utils.overwrittenFunction(ProductionPoint.loadFromXMLFile, function(self, superFunc, xmlFile, key, ...)
        self.psaDistributesPower = xmlFile:getValue(key .. "#psaDistributesPower", false)
        return superFunc(self, xmlFile, key, ...)
    end)
    ProductionPoint.writeStream = Utils.appendedFunction(ProductionPoint.writeStream, function(self, streamId, connection)
        if not connection:getIsServer() then
            streamWriteBool(streamId, M.getIsDistributing(self))
        end
    end)
    ProductionPoint.readStream = Utils.appendedFunction(ProductionPoint.readStream, function(self, streamId, connection)
        if connection:getIsServer() then
            self.psaDistributesPower = streamReadBool(streamId)
        end
    end)
    if InGameMenuProductionFrame ~= nil and InGameMenuProductionFrame.updateMenuButtons ~= nil then
        InGameMenuProductionFrame.updateMenuButtons = Utils.appendedFunction(InGameMenuProductionFrame.updateMenuButtons, updateMenuButtons)
    else
        Logging.warning("PowerStorage: no production menu to add the choice for electricity to")
    end
end

PowerProductionEvent = {}
local PowerProductionEvent_mt = Class(PowerProductionEvent, Event)
InitEventClass(PowerProductionEvent, "PowerProductionEvent")

function PowerProductionEvent.emptyNew()
    return Event.new(PowerProductionEvent_mt)
end

function PowerProductionEvent.new(point, isOn)
    local self = PowerProductionEvent.emptyNew()
    self.point, self.isOn = point, isOn
    return self
end

function PowerProductionEvent:writeStream(streamId, connection)
    NetworkUtil.writeNodeObject(streamId, self.point)
    streamWriteBool(streamId, self.isOn)
end

function PowerProductionEvent:readStream(streamId, connection)
    self.point = NetworkUtil.readNodeObject(streamId)
    self.isOn = streamReadBool(streamId)
    self:run(connection)
end

function PowerProductionEvent:run(connection)
    if self.point == nil then
        return
    end
    if connection:getIsServer() then
        self.point.psaDistributesPower = self.isOn
    elseif PowerStorage.CONFIG.PRODUCTIONS_CHARGE and M.getIsSupported(self.point) and getMayChange(self.point, connection) then
        M.setDistributing(self.point, self.isOn)
    end
end
