-- ==========================================================
--  PowerTariff
--  ADS bills electricity by day at the price the base game charges for it, with the difficulty in
--  it, and at night at a share of that.
--
--  ADS's own prices are only exchanged for the moment in which it books energy. So its settings
--  page, its files and what it sends to clients keep the player's values, its limits for prices
--  don't matter, and without this mod everything is as before. Billing that is switched off in ADS
--  stays off. A single rate in ADS becomes day and night, by the hours ADS has for them.
--
--  Energy is booked at the price in force while it was used: before a new price applies,
--  everything that runs is settled.
-- ==========================================================

PowerTariff = {}
local M = PowerTariff

local FALLBACK_MULTIPLIER = {3, 1.8, 1}     -- easy, normal, hard

local dayPrice = nil
local difficulty = nil
local isActiveOnServer = false              -- on a client: what the server told

local function call(func, ...)
    local isDone, value = pcall(func, ...)
    return isDone and type(value) == "number" and value > 0 and value < math.huge and value or nil
end

--- What a station sells the charge for. The cheapest, should there be some with a surcharge.
local function getStationPrice(fillTypeIndex)
    local system, price = g_currentMission.storageSystem, nil
    if system == nil or system.getLoadingStations == nil or BuyingStation == nil then
        return nil
    end
    for _, station in pairs(system:getLoadingStations()) do
        if station.isa ~= nil and station:isa(BuyingStation) and station.getEffectiveFillTypePrice ~= nil
            and station:getIsFillTypeSupported(fillTypeIndex) then
            local value = call(station.getEffectiveFillTypePrice, station, fillTypeIndex)
            price = value ~= nil and math.min(value, price or value) or price
        end
    end
    return price
end

--- The base game's price per kWh on this difficulty, and all that is known about it for the log.
function M.readGamePrice()
    local index = g_fillTypeManager:getFillTypeIndexByName(PowerStorage.FILL_TYPE_NAME)
    local fillType = index ~= nil and g_fillTypeManager:getFillTypeByIndex(index) or nil
    if fillType == nil or not ((fillType.pricePerLiter or 0) > 0) then
        return nil, {}
    end
    local info = {map = fillType.pricePerLiter, station = getStationPrice(index)}
    local economy = g_currentMission.economyManager
    if economy ~= nil and economy.getPricePerLiter ~= nil then
        info.game = call(economy.getPricePerLiter, economy, index)
    end
    if EconomyManager ~= nil and EconomyManager.getPriceMultiplier ~= nil then
        info.multiplier = call(EconomyManager.getPriceMultiplier, index)
    end
    local multiplier = info.multiplier or FALLBACK_MULTIPLIER[g_currentMission.missionInfo.economicDifficulty] or 1
    return info.station or info.game or info.map * multiplier, info
end

function M.getPrices()
    return dayPrice, dayPrice ~= nil and dayPrice * PowerStorage.CONFIG.NIGHT_PRICE_SHARE or nil
end

local function format(value)
    return value ~= nil and string.format("%.3f", value) or "-"
end

--- Reads the price again. Server only.
function M.refresh()
    if g_server == nil or not PowerStorage.CONFIG.MATCH_GAME_PRICE then
        return
    end
    difficulty = g_currentMission.missionInfo.economicDifficulty
    local price, info = M.readGamePrice()
    if price == dayPrice then
        return
    end
    local grid = PowerStorage.getAds("ADS_Electricity")
    if dayPrice ~= nil and grid ~= nil then
        grid.flushAll()
    end
    dayPrice = price
    local day, night = M.getPrices()
    Logging.info("PowerStorage: electricity day %s, night %s per kWh (map %s, difficulty %s, game multiplier %s, game price %s, charging station %s)",
        format(day), format(night), format(info.map), tostring(difficulty), format(info.multiplier), format(info.game), format(info.station))
    if g_server.broadcastEvent ~= nil then
        g_server:broadcastEvent(PowerTariffEvent.new(dayPrice ~= nil))
    end
end

--- Every frame: one comparison, so that a new difficulty applies at once.
function M.update()
    if g_server ~= nil and (dayPrice == nil and difficulty == nil or difficulty ~= g_currentMission.missionInfo.economicDifficulty) then
        M.refresh()
    end
end

function M:onHourChanged()
    M.refresh()
end

--- Calls func while ADS has the prices of the game.
local function withPrices(day, night, func, ...)
    local tariff = PowerStorage.getAds("ADS_Config").ELECTRICITY
    local ownDay, ownNight, ownDual = tariff.DAY_PRICE, tariff.NIGHT_PRICE, tariff.DUAL_RATE
    tariff.DAY_PRICE, tariff.NIGHT_PRICE, tariff.DUAL_RATE = day or ownDay, night or ownNight, true
    local isDone, result = pcall(func, ...)
    tariff.DAY_PRICE, tariff.NIGHT_PRICE, tariff.DUAL_RATE = ownDay, ownNight, ownDual
    if not isDone then
        error(result, 0)
    end
    return result
end

--- PowerGrid books everything through this.
function M.wrapAddEnergy(addEnergy)
    return function(...)
        if dayPrice == nil then
            M.refresh()
        end
        if dayPrice == nil or not PowerStorage.CONFIG.MATCH_GAME_PRICE then
            return addEnergy(...)
        end
        local day, night = M.getPrices()
        return withPrices(day, night, addEnergy, ...)
    end
end

--- Which rate the EM-100 shows.
function M.wrapActiveTariff(getActiveTariff)
    return function(...)
        if dayPrice ~= nil or isActiveOnServer then
            return withPrices(nil, nil, getActiveTariff, ...)
        end
        return getActiveTariff(...)
    end
end

function M.synchronize(connection)
    connection:sendEvent(PowerTariffEvent.new(dayPrice ~= nil))
end

function M.reset()
    dayPrice, difficulty, isActiveOnServer = nil, nil, false
end

-- ----------------------------------------------------------
--  Network event: day and night rate are in force, for the display of the EM-100. The costs
--  reach clients through ADS.
-- ----------------------------------------------------------
PowerTariffEvent = {}
local PowerTariffEvent_mt = Class(PowerTariffEvent, Event)
InitEventClass(PowerTariffEvent, "PowerTariffEvent")

function PowerTariffEvent.emptyNew()
    return Event.new(PowerTariffEvent_mt)
end

function PowerTariffEvent.new(isActive)
    local self = PowerTariffEvent.emptyNew()
    self.isActive = isActive
    return self
end

function PowerTariffEvent:writeStream(streamId, connection)
    streamWriteBool(streamId, self.isActive)
end

function PowerTariffEvent:readStream(streamId, connection)
    self.isActive = streamReadBool(streamId)
    self:run(connection)
end

function PowerTariffEvent:run(connection)
    if connection:getIsServer() then
        isActiveOnServer = self.isActive
    end
end
