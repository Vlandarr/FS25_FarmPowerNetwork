-- ==========================================================
--  PowerUsage
--  What an inverter does for the buildings in its range:
--
--  * Greenhouses get water by themselves when a water pump of the farm is in range of the same inverter, or of one it is joined with. Once an hour each
--    is filled up to GREENHOUSE_LEVEL of its tank, with no more than GREENHOUSE_LITERS, for KWH_PER_LITER.
--    What storage can't cover comes from the grid when such a pump has an EM-100 or EM-150 (StorageChargingStation.getHasGrid).
--    ADS bills it at the price of that hour. A greenhouse as near to the same meter needs no inverter for that.
--  * "Enhanced power usage", an option in the game's settings (PowerMenu.lua), off by default: productions pay POWER_SHARE
--    of their running costs in electricity, at the day price of the grid. The rest stays money, it is their upkeep.
--
--  * Stored power is what the place can reach, down to the reserve. From storage in another network some is lost
--    on the way (PowerStorage.supply). The batteries give that on top, it never costs money. What storage can't cover of the
--    running costs is paid in money as always. A greenhouse with neither waits for the next hour.
--  * The game adds the running costs up in ProductionPoint.productionCostsToClaim while a production runs, and takes the
--    money from the farm later. So the share is taken out there right after it was added. Once an hour and before saving it
--    is turned into electricity, and what is not covered goes back to where it was.
--  * A farm can boost a running, non-electricity producing facility in the shop. The game still processes recipes
--    and bills the same upkeep. Boost draws the normal cost and premium together, outside the hourly batch.
--    Stalled recipes pay no premium.
--  * Boosted sites are updated often, looking at every pack is slow. So what storage can deliver to a place is looked up once in
--    a minute of the game (check). Until then a site runs boosted as long as that surely covers all that is taken by anyone.
--    What the sites use is kept open and drawn together (drawOpen): with the next check, and before
--    anything reads, takes or changes what is in the packs, the network, the choice or the savegame.
--    With less than a minute left, on site or at all, it matters who takes first. Then every update looks and draws for itself,
--    and so does one that is longer than a minute, after sleeping.
--  * The choice stays until the player picks Normal, the facility changes hands or is removed, or the option is turned off.
--    With too little power Boost only pauses: normal speed and the normal hourly bill, until storage can deliver enough
--    for BOOST_RESUME_HOURS, or BOOST_RESUME_SHARE of what it could with full batteries if that is less.
--    Out of range of an inverter, also while a savegame loads, it waits as well.
--  * Only the server does anything here.
-- ==========================================================

PowerUsage = {}
local M = PowerUsage

M.POWER_SHARE = 0.9
M.BOOST_SPEED = 1.20
M.BOOST_POWER = 2
M.BOOST_RESUME_HOURS = 1        -- of boosted demand, so that a paused site doesn't go on and off
M.BOOST_RESUME_SHARE = 0.25     -- of full batteries, for storage too small for that
M.GREENHOUSE_LEVEL = 0.25
M.GREENHOUSE_LITERS = 1000
M.KWH_PER_LITER = 0.02

local MINUTE_MS = 60000
local FIELD = "productionCostsToClaim"
local EPSILON = 1e-6

local isInstalled = false
local requests, lastSettled = {}, nil   -- by placeable uniqueId, plus the last ADS settlement time
local open, openKWh = {}, 0             -- requests of sites with power that is used but not drawn, and all of it
local seen = nil                        -- what the units had at the last look: {time, taken, units}, shared by all checks at that time
local checks = {}                       -- by place: {minute, price, near, far, taken, load, raised}, see check
local intervals = {}                    -- native update clock by point, discarded on delete, disable and reload
local costs = {}                -- by production: money that is to become electricity
local used, usedLast = {}, {}   -- by farm: kWh out of the batteries in this hour, and in the last full one

--- The power monitor uses the average over the last full hour.
function M.getKW(farmId)
    return usedLast[farmId] or 0
end

--- What arrived and what was lost on the way.
local function count(farmId, delivered, lost)
    used[farmId] = (used[farmId] or 0) + delivered + lost
    return delivered, lost
end

-- ----------------------------------------------------------
--  Running costs
-- ----------------------------------------------------------
local function getPrice()
    return PowerTariff.getPrices() or PowerTariff.readGamePrice()
end

-- ----------------------------------------------------------
--  Production speed
-- ----------------------------------------------------------
-- Only the farm owning this particular placement may keep its choice. No production objects
-- are needed at loadMap time. The first update after loading resolves the choice by uniqueId.
local function getId(point)
    local place = point.owningPlaceable
    return place ~= nil and place.uniqueId or nil
end

local function getRequest(point)
    local id = getId(point)
    local request = requests[id]
    if request ~= nil and (request.farmId ~= point:getOwnerFarmId() or request.farmId ~= point.owningPlaceable:getOwnerFarmId()) then
        requests[id] = nil
        intervals[point] = nil
        return nil
    end
    return request
end

local function isGenerator(point)
    return PowerProductions.getIsSupported(point) or PowerProductions.getStoresPower(point)
end

local function getAdjustment()
    local environment = g_currentMission.environment
    return environment ~= nil and (environment.timeAdjustment or 1 / math.max(1, environment.daysPerPeriod or 1)) or 1
end

local function getHourlyCost(line)
    if line.costsPerActiveMonth ~= nil then
        return line.costsPerActiveMonth / 24
    end
    return line.costsPerActiveHour or (line.costsPerActiveMinute or 0) * 60
end

-- A blocked recipe may still pay its ordinary upkeep. Only productive, priced recipes
-- can incur a boost premium. The game retains control of shared throughput and outputs.
local function getLineStatus(line)
    local status = ProductionPoint.PROD_STATUS
    if status ~= nil and line.status ~= nil then
        if line.status == status.MISSING_INPUTS then return "inputs" end
        if line.status == status.NO_OUTPUT_SPACE then return "outputs" end
        if line.status ~= status.RUNNING then return "idle" end
    end
    local cycles = line.cyclesPerMonth or line.cyclesPerHour or line.cyclesPerMinute
    if cycles == nil or cycles <= 0 or getHourlyCost(line) <= 0 then
        return "idle"
    end
    return "ready"
end

local function getRates(point)
    local base, productive, status = 0, 0, "idle"
    if point.activeProductions ~= nil then
        for _, line in ipairs(point.activeProductions) do
            local cost = getHourlyCost(line)
            base = base + cost
            local state = getLineStatus(line)
            if state == "ready" then
                productive = productive + cost
            elseif state ~= "idle" then
                status = state
            end
        end
    end
    return base, productive, productive > 0 and "ready" or status
end

-- Power for one unit of hourly costs. The normal bill includes all active lines. Only the ones running faster add to it.
local function getFactor(price)
    return price ~= nil and price > 0 and getAdjustment() * M.POWER_SHARE / price or 0
end

local function getBoostedCost(base, productive)
    return base + productive * (M.BOOST_POWER - 1)
end

local function getPowerRates(base, productive, price)
    local factor = getFactor(price)
    return base * factor, getBoostedCost(base, productive) * factor
end

local function getTime()
    local env = g_currentMission.environment
    if env ~= nil and env.dayTime ~= nil then
        return (env.currentMonotonicDay or env.currentDay or 0) * 86400000 + env.dayTime
    end
    return PowerGrid.getTime()
end

-- The production callback has no dt. Measure its cadence separately from the hourly
-- billing timer, including ordinary updates before the player selects Boost.
local function observeInterval(point, request)
    local interval = intervals[point]
    if interval == nil then
        interval = {}
        intervals[point] = interval
    end
    local now = getTime()
    local previous = interval.time or (request ~= nil and request.time)
    if now ~= nil and previous and now > previous then
        interval.hours = (now - previous) / 3600000
    end
    interval.time = now
    return interval
end

--- Called for a shop snapshot on the server. "enabled" is the player's choice, whatever keeps it
--- waiting, while "boosted" tells whether the next update really runs faster. "reason" tells why there is no power: noBilling,
--- switchedOff, noBattery, or power for storage that counts but has too little above its reserve. It is the status
--- as well, except for a waiting boost: that is paused, and has no reason while there is enough for an update.
function M.getShopState(point)
    local state = {enabled = false, boosted = false, status = "off", reason = "", rate = 0, normalRate = 0, boostRate = 0}
    if isGenerator(point) then
        state.status = "generator"
        return state
    end
    if not PowerStorage.CONFIG.ENHANCED_POWER or point.owningPlaceable == nil then
        return state
    end
    local id = getId(point)
    local request = getRequest(point)
    state.enabled = request ~= nil
    local place = PowerStorage.getPlaceOf(point.owningPlaceable)
    if not place.hasInverter then
        state.status = "range"
        return state
    end
    local base, productive, status = getRates(point)
    state.status = status
    if base <= 0 then return state end
    local price = getPrice()
    state.normalRate, state.boostRate = getPowerRates(base, productive, price)
    local available = PowerStorage.getSupply(place)
    if available > EPSILON then state.rate = state.normalRate end
    if productive <= 0 then return state end
    local interval = intervals[point]
    local hours = interval ~= nil and interval.hours or 0
    if price == nil or price <= 0 or type(point[FIELD]) ~= "number" or id == nil then
        state.reason = "noBilling"
    elseif available <= EPSILON or available + EPSILON < state.boostRate * hours then
        state.reason = PowerStorage.getShopReason(point.owningPlaceable) or "power"
    end
    if state.reason ~= "" or (request ~= nil and request.paused) then
        state.status = request ~= nil and "paused" or state.reason
        return state
    end
    -- After loading, one normal update has to show how long an update is.
    state.boosted = request ~= nil and (hours > 0 or request.time ~= nil)
    if state.boosted then
        state.status = "active"
        state.rate = state.boostRate
    end
    return state
end

--- The shop validates the requesting player and farm. Recheck the live site's own
--- eligibility here, as the shop snapshot may be out of date by the time a request arrives.
function M.setBoost(point, enabled)
    if g_server == nil or not PowerStorage.isLive(point) or not point.isServer or not PowerStorage.isLive(point.owningPlaceable)
        or getId(point) == nil or type(enabled) ~= "boolean" then
        return false
    end
    M.drawOpen(true)
    local id = getId(point)
    if not enabled then
        requests[id] = nil
        return true
    end
    local farmId = point:getOwnerFarmId()
    if farmId == nil or farmId <= 0 or farmId == FarmManager.SPECTATOR_FARM_ID or farmId ~= point.owningPlaceable:getOwnerFarmId() then return false end
    if getRequest(point) ~= nil then return true end
    if M.getShopState(point).status ~= "ready" then return false end
    requests[id] = {farmId = farmId, time = getTime()}
    return true
end

local BOOST_KEY = "powerStorage.boosts.site(%d)"

function M.saveShop(file)
    if not PowerStorage.CONFIG.ENHANCED_POWER then return end
    local index = 0
    for id, request in pairs(requests) do
        local key = string.format(BOOST_KEY, index)
        setXMLString(file, key .. "#uniqueId", id)
        setXMLInt(file, key .. "#farmId", request.farmId)
        index = index + 1
    end
end

function M.loadShop(file)
    requests, intervals, lastSettled, seen = {}, {}, nil, nil
    open, openKWh, checks = {}, 0, {}
    if not PowerStorage.CONFIG.ENHANCED_POWER then return end
    local index = 0
    while hasXMLProperty(file, string.format(BOOST_KEY, index)) do
        local key = string.format(BOOST_KEY, index)
        local id, farmId = getXMLString(file, key .. "#uniqueId"), getXMLInt(file, key .. "#farmId")
        if id ~= nil and id ~= "" and farmId ~= nil and farmId > 0 then
            requests[id] = {farmId = farmId}
        end
        index = index + 1
    end
end

-- ----------------------------------------------------------
--  Native production update
-- ----------------------------------------------------------
local function record(farmId, kind, point, kWh, lost)
    if kWh > 0 then
        PowerLedger.recordUse(farmId, kind, point.owningPlaceable, kWh, lost)
    end
end

-- Native production owns the clock, recipe shares, inventory, pallets and status.
-- Temporarily change the cycle rate only. Keep the exact original values for restoration,
-- including when another mod's production callback throws. Scratch space is per boosted site.
-- Returns the hourly costs of all active recipes and of those that would run faster.
local function scan(point, request)
    local base, productive, count = 0, 0, 0
    for _, line in ipairs(point.activeProductions) do
        local cost = getHourlyCost(line)
        base = base + cost
        if getLineStatus(line) == "ready" then
            productive = productive + cost
            count = count + 1
            local saved = request[count]
            if saved == nil then
                saved = {}
                request[count] = saved
            end
            saved.line, saved.cost = line, cost
        end
    end
    request.count = count
    return base, productive
end

local function accelerate(request)
    for i = 1, request.count do
        local saved = request[i]
        local line, month, hour, minute = saved.line, saved.line.cyclesPerMonth, saved.line.cyclesPerHour, saved.line.cyclesPerMinute
        saved.month, saved.hour, saved.minute = month, hour, minute
        if month ~= nil then line.cyclesPerMonth = month * M.BOOST_SPEED end
        if hour ~= nil then line.cyclesPerHour = hour * M.BOOST_SPEED end
        if minute ~= nil then line.cyclesPerMinute = minute * M.BOOST_SPEED end
    end
end

local function restore(request)
    local productive = 0
    for i = 1, request.count do
        local saved = request[i]
        local line = saved.line
        line.cyclesPerMonth, line.cyclesPerHour, line.cyclesPerMinute = saved.month, saved.hour, saved.minute
        saved.line = nil
        if getLineStatus(line) == "ready" then
            productive = productive + saved.cost
        end
    end
    request.count = 0
    return productive
end

--- Draws what boosted sites have used, for all at once. isChanged: something may be different now, look again.
function M.drawOpen(isChanged)
    if isChanged then
        seen = nil
        if next(checks) ~= nil then checks = {} end
    end
    if openKWh == 0 then return end
    local sites, demands = open, {}
    open, openKWh = {}, 0
    for _, request in ipairs(sites) do
        demands[request.place] = (demands[request.place] or 0) + request.kWh
    end
    local delivered, wasted = PowerStorage.supplyAll(demands)
    for _, request in ipairs(sites) do
        local place, kWh = request.place, request.kWh
        local supplied, lost = count(request.farmId, delivered[place] * kWh / demands[place], wasted[place] * kWh / demands[place])
        record(request.farmId, "production", request.point, supplied, lost)
        if supplied + EPSILON < kWh then
            -- A competing callback consumed power or changed the price basis. Never
            -- bill the boost premium in cash and pause it before the next interval.
            request.paused = true
            request.point[FIELD] = request.point[FIELD] + math.max(0, request.baseKWh - supplied) * request.price
        end
        request.kWh, request.baseKWh, request.place, request.point = 0, 0, nil, nil
    end
end

local function addOpen(point, request, place, kWh, baseKWh)
    if request.place ~= nil and request.place ~= place then
        M.drawOpen(true)
    end
    if request.place == nil then
        table.insert(open, request)
        request.place, request.point, request.kWh, request.baseKWh = place, point, 0, 0
    end
    request.kWh, request.baseKWh = request.kWh + kWh, request.baseKWh + baseKWh
    openKWh = openKWh + kWh
end

--- Looks at what a place can reach. What is open stays open for other sites at this time. isExact: it is out of the packs first.
local function check(place, now, minute, price, isExact)
    -- Settle earlier ADS demand once for all sites updated at the same game time.
    if now == nil or now ~= lastSettled then
        local others = checks       -- what is taken now counts there as well
        PowerGrid.settleAll()
        checks, lastSettled, seen = others, now, nil
    end
    if isExact then
        PowerStorage.flush()
        seen = nil
    end
    if seen == nil or seen.time ~= now or now == nil then
        seen = {time = now, taken = PowerStorage.getTaken(), units = {}}
    end
    local state = {minute = minute, price = price, taken = seen.taken}
    state.near, state.far = PowerStorage.getSupplies(place, false, seen.units)
    state.load, state.raised = PowerGrid.getLoads()
    checks[place] = state
    return state
end

--- What storage has to be able to deliver for the next update. A paused site waits for more than that.
local function getDemand(request, place, interval, rate)
    local demand = rate * interval.hours
    if not request.paused then return demand end
    return math.max(demand, math.min(rate * M.BOOST_RESUME_HOURS, PowerStorage.getSupply(place, true) * M.BOOST_RESUME_SHARE))
end

--- Is there enough for this update and for all others until the next check, on site if there is anything on site? Whatever
--- is taken anywhere counts, and what ADS equipment will have used by then. So there can only be more. A crumb
--- on site, as at the reserve, only takes a look more: the next draw takes it.
local function getIsPlenty(state, demand)
    local supply = state.near > EPSILON and state.near or state.far
    local _, raised = PowerGrid.getLoads(true)
    local taken = PowerStorage.getTaken() - state.taken + (state.load + raised - state.raised) * MINUTE_MS / 3600000
    return supply - taken - openKWh > demand + EPSILON
end

local function prepare(point, request, place, interval)
    -- Without a previous timestamp, let a normal callback establish its actual duration.
    if interval.hours == nil then return false end
    local now = interval.time
    local minute = now ~= nil and math.floor(now / MINUTE_MS) or nil
    local isKnown = minute ~= nil and request.minute == minute
    if isKnown and request.paused then return false end
    if not isKnown then
        if isGenerator(point) then
            M.drawOpen()
            requests[getId(point)] = nil
            return false
        end
        request.minute = minute
    end
    local base, productive = scan(point, request)
    if productive <= 0 then return false end
    local price, state = getPrice(), checks[place]
    local isNew = state == nil or minute == nil or state.minute ~= minute or state.price ~= price
    if isNew then state = check(place, now, minute, price) end
    local rate = getBoostedCost(base, productive) * getFactor(price)
    local demand = getDemand(request, place, interval, rate)
    request.isDirect = interval.hours * 3600000 >= MINUTE_MS
    if request.isDirect or not getIsPlenty(state, demand) then
        state = check(place, now, minute, price, true)
        local available = state.near + state.far
        if rate <= 0 or available <= EPSILON or available + EPSILON < demand then
            request.paused = true
            return false
        end
        request.isDirect = request.isDirect or not getIsPlenty(state, rate * interval.hours)
    end
    request.paused = nil
    request.base, request.price = base, price
    accelerate(request)
    return true
end

local function finish(point, before, place, request, ok, ...)
    local productive = request ~= nil and restore(request) or 0
    if not ok then error((...), 0) end
    local after = point[FIELD]
    -- Less than before: the engine paid the previous balance during this update.
    local share = (after >= before and after - before or math.max(after, 0)) * M.POWER_SHARE
    if share > 0 then
        point[FIELD] = after - share
        if productive > 0 then
            -- Charge against the actual native cost. Normal and boosted recipes can run
            -- together at the same site. Their base costs are already in the one invoice.
            local base = share / request.price
            local kWh = base * (1 + (M.BOOST_POWER - 1) * productive / request.base)
            addOpen(point, request, place, kWh, base)
            if request.isDirect then M.drawOpen() end
        else
            local interval = intervals[point]
            if interval ~= nil and interval.hours == nil then
                local hourly = getRates(point) * getAdjustment() * M.POWER_SHARE
                if hourly > 0 then interval.hours = share / hourly end
            end
            costs[point] = (costs[point] or 0) + share
        end
    end
    return ...
end

local function updateProduction(self, superFunc, ...)
    if not PowerStorage.CONFIG.ENHANCED_POWER or not self.isServer or type(self[FIELD]) ~= "number" or self.owningPlaceable == nil then
        return superFunc(self, ...)
    end
    local place = PowerStorage.getPlaceOf(self.owningPlaceable)
    if not place.hasInverter then
        -- Placed later when loading, or moved away. The time until it is back is no update interval.
        local request = getRequest(self)
        if request ~= nil then request.time = nil end
        intervals[self] = nil
        return superFunc(self, ...)
    end
    local before = self[FIELD]
    local request = getRequest(self)
    local interval = observeInterval(self, request)
    if request ~= nil and prepare(self, request, place, interval) then
        return finish(self, before, place, request, pcall(superFunc, self, ...))
    end
    return finish(self, before, nil, nil, true, superFunc(self, ...))
end

--- Turns what came together into electricity. All at the same place share it.
function M.settle()
    M.drawOpen(true)
    if next(costs) == nil then
        return
    end
    local taken, price, batches, order = costs, getPrice(), {}, {}
    costs = {}
    for point, money in pairs(taken) do
        if PowerStorage.isLive(point) and PowerStorage.isLive(point.owningPlaceable) then
            local place = PowerStorage.getPlaceOf(point.owningPlaceable)
            local batch = batches[place]
            if batch == nil then
                batch = {place = place, money = 0, points = {}, farmId = point:getOwnerFarmId()}
                batches[place] = batch
                table.insert(order, batch)
            end
            batch.money = batch.money + money
            batch.points[point] = money
        end
    end
    PowerGrid.settleAll()
    local demands = {}
    for _, batch in ipairs(order) do
        demands[batch.place] = price ~= nil and price > 0 and batch.money / price or 0
    end
    local delivered, wasted = PowerStorage.supplyAll(demands)
    for _, batch in ipairs(order) do
        local kWh, lost = count(batch.farmId, delivered[batch.place], wasted[batch.place])
        local left = price ~= nil and math.max(1 - kWh * price / batch.money, 0) or 1
        for point, money in pairs(batch.points) do
            record(batch.farmId, "production", point, kWh * money / batch.money, lost * money / batch.money)
            point[FIELD] = point[FIELD] + (left > EPSILON and money * left or 0)
        end
        if PowerStorage.CONFIG.LOG_PRODUCTIONS then
            Logging.info("PowerStorage: farm %d, enhanced power usage: %.2f of running costs, %.1f kWh from storage, %.0f %% stays money",
                batch.farmId, batch.money, kWh, left * 100)
        end
    end
end

-- ----------------------------------------------------------
--  Greenhouses
-- ----------------------------------------------------------
--- Litres it would take now.
local function getThirst(storage, water)
    if storage == nil or not storage:getIsFillTypeSupported(water) then
        return 0
    end
    local liters = storage:getCapacity(water) * M.GREENHOUSE_LEVEL - storage:getFillLevel(water)
    return math.min(liters, storage:getFreeCapacity(water), M.GREENHOUSE_LITERS)
end

--- The farms with a pump, each with its pumps on the grid and the meters that connect those.
local function getWaterSupplies()
    local farms = {}
    for pump in pairs(WaterPump.getPumps()) do
        if PowerStorage.isLive(pump) then
            local farmId = pump:getOwnerFarmId()
            local supply = farms[farmId] or {onGrid = {}, meters = {}}
            farms[farmId] = supply
            supply.onGrid[pump] = StorageChargingStation.getHasGrid(pump, supply.meters)
        end
    end
    return farms
end

--- From a pump in the same network, or from one at a meter that is near the greenhouse as well.
local function getHasGridWater(supply, place, greenhouse)
    for _, chain in ipairs(place.chains) do
        for _, pump in ipairs(chain.pumps) do
            if supply.onGrid[pump] then
                return true
            end
        end
    end
    for meter in pairs(supply.meters) do
        local x, _, z = getWorldTranslation(meter.rootNode)
        if PowerGenerators.getDistance(greenhouse, x, z) <= PowerStorage.CONFIG.GRID_RANGE_M then
            return true
        end
    end
    return false
end

local function waterGreenhouses()
    local chain, water = g_currentMission.productionChainManager, g_fillTypeManager:getFillTypeIndexByName("WATER")
    if chain == nil or water == nil then
        return
    end
    local isSettled = false
    for farmId, supply in pairs(getWaterSupplies()) do
        for _, point in ipairs(chain:getProductionPointsForFarmId(farmId) or {}) do
            local placeable = point.owningPlaceable
            local liters = placeable ~= nil and placeable.spec_greenhouse ~= nil and getThirst(point.storage, water) or 0
            local place = liters > EPSILON and PowerStorage.getPlaceOf(placeable) or nil
            local hasGrid = place ~= nil and getHasGridWater(supply, place, placeable)
            if place ~= nil and (place.hasPump or hasGrid) then
                if not isSettled then
                    isSettled = true
                    PowerGrid.settleAll()
                end
                local needed = liters * M.KWH_PER_LITER
                local kWh, lost = count(farmId, PowerStorage.supply(place, needed))
                record(farmId, "irrigation", point, kWh, lost)
                if hasGrid and needed - kWh > EPSILON then
                    PowerGrid.addGridEnergy(farmId, needed - kWh)
                    kWh = needed
                end
                local pumped = kWh / M.KWH_PER_LITER
                if pumped > EPSILON then
                    point.storage:setFillLevel(point.storage:getFillLevel(water) + pumped, water)
                end
            end
        end
    end
end

--- At the full hour.
function M.passHour()
    if g_server == nil then
        return
    end
    M.settle()
    waterGreenhouses()
    used, usedLast = {}, used
end

-- ----------------------------------------------------------
--  The option
-- ----------------------------------------------------------
--- Whoever hosts the game or is logged in as its admin.
function M.getMayChange(connection)
    if connection == nil then
        return g_server ~= nil or g_currentMission.isMasterUser == true
    end
    local user = g_currentMission.userManager:getUserByConnection(connection)
    return user ~= nil and user:getIsMasterUser()
end

--- On the server for everyone, on a client as a request.
function M.setEnhanced(isOn)
    if g_server == nil then
        g_client:getServerConnection():sendEvent(PowerUsageEvent.new(isOn))
    elseif PowerStorage.CONFIG.ENHANCED_POWER ~= isOn then
        -- What ran until now is billed by what applied until now.
        M.settle()
        if not isOn then requests, intervals = {}, {} end
        PowerStorage.CONFIG.ENHANCED_POWER = isOn
        PowerStorage.saveSetting("ENHANCED_POWER")
        g_server:broadcastEvent(PowerUsageEvent.new(isOn))
    end
end

--- For whoever joins.
function M.synchronize(connection)
    connection:sendEvent(PowerUsageEvent.new(PowerStorage.CONFIG.ENHANCED_POWER))
end

--- With the mod, as PowerProductions.lua does.
function M.installHooks()
    if isInstalled then
        return
    end
    if ProductionPoint == nil or ProductionPoint.updateProduction == nil then
        Logging.warning("PowerStorage: productions can't pay their running costs in electricity in this version of the game")
        return
    end
    isInstalled = true
    ProductionPoint.updateProduction = Utils.overwrittenFunction(ProductionPoint.updateProduction, updateProduction)
    if ProductionPoint.delete ~= nil then
        ProductionPoint.delete = Utils.overwrittenFunction(ProductionPoint.delete, function(point, superFunc, ...)
            M.drawOpen(true)
            local id = getId(point)
            if id ~= nil then requests[id] = nil end
            costs[point], intervals[point] = nil, nil
            return superFunc(point, ...)
        end)
    end
end

function M.reset()
    requests, intervals, lastSettled, seen = {}, {}, nil, nil
    costs, used, usedLast = {}, {}, {}
    open, openKWh, checks = {}, 0, {}
end

PowerUsageEvent = {}
local PowerUsageEvent_mt = Class(PowerUsageEvent, Event)
InitEventClass(PowerUsageEvent, "PowerUsageEvent")

function PowerUsageEvent.emptyNew()
    return Event.new(PowerUsageEvent_mt)
end

function PowerUsageEvent.new(isOn)
    local self = PowerUsageEvent.emptyNew()
    self.isOn = isOn
    return self
end

function PowerUsageEvent:writeStream(streamId, connection)
    streamWriteBool(streamId, self.isOn)
end

function PowerUsageEvent:readStream(streamId, connection)
    self.isOn = streamReadBool(streamId)
    self:run(connection)
end

function PowerUsageEvent:run(connection)
    if connection:getIsServer() then
        PowerStorage.CONFIG.ENHANCED_POWER = self.isOn
        PowerMenu.refresh()
    elseif M.getMayChange(connection) then
        M.setEnhanced(self.isOn)
    end
end
