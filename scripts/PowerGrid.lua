-- ==========================================================
--  PowerGrid
--  Consumers that ADS bills run on stored power first. ADS itself is not changed: the public
--  functions of ADS_Electricity are wrapped while the game runs.
--
--  * Variable loads (battery chargers, thermostats, block heaters) reach ADS through
--    addEnergy. What the storage covers is taken off before ADS sees it.
--  * Constant loads (tools, pumps, heaters without thermostat) are settled inside ADS by a
--    local function. So ADS keeps them at 0 kW and they are settled here, by the same rules,
--    and only what the storage could not cover is passed on through addEnergy.
--  * Storage empty: the rest of the interval is billed at the time it was used.
--  * What is lost on the way from storage in another network (PowerStorage.supply) is never billed.
--  * PowerLedger records each ADS consumer's share from storage, and the farm's purchases to charge storage.
--  * getReadings: the power shown on the EM-100 is what comes from the grid, for charging storage too.
-- ==========================================================

PowerGrid = {}
local M = PowerGrid

local HOUR_MS = 3600000
local EPSILON = 1e-9
local WRAPPED = {"connect", "disconnect", "setLoad", "addEnergy", "checkDeadline", "flushAll", "ownerChanged",
    "getReadings", "reset"}

local loads = {}
local raisedKW = 0                -- all that setLoad ever added, see getLoads
local orig = nil

local function getFarmOf(owner)
    local farmId = owner:getOwnerFarmId()
    return farmId ~= nil and farmId > 0 and farmId ~= FarmManager.SPECTATOR_FARM_ID and farmId or nil
end

local function getPosition(entry)
    local node = entry.owner.rootNode
    if node == nil or node == 0 then
        return nil
    end
    local x, _, z = getWorldTranslation(node)
    return x, z
end

--- Storage first, then ADS for what is left, from the moment the storage was empty.
--- What storage did not cover is billed by ADS, as the last part of the time.
local function bill(consumer, farmId, kWh, covered, lost, startMs, endMs)
    if covered > 0 then
        PowerLedger.recordUse(farmId, "ads", consumer, covered, lost)
    end
    local rest = kWh - covered
    if rest <= EPSILON then
        return
    end
    if covered > 0 and startMs ~= nil and endMs ~= nil then
        startMs = startMs + (endMs - startMs) * covered / kWh
    end
    orig.addEnergy(consumer, rest, startMs, endMs)
end

--- Storage first, then ADS for what is left, from the moment the storage was empty.
--- With batch: it only goes on the list there, for useAll.
local function use(consumer, entry, kWh, startMs, endMs, batch)
    if entry.farmId == nil or not (kWh > 0 and kWh < math.huge) then
        return
    end
    local x, z = getPosition(entry)
    local place = x ~= nil and PowerStorage.getPlaceAt(entry.farmId, x, z) or nil
    if batch ~= nil and place ~= nil and #place.units > 0 then
        local group = batch[place] or {kWh = 0}
        batch[place] = group
        group.kWh = group.kWh + kWh
        table.insert(group, {consumer = consumer, farmId = entry.farmId, kWh = kWh, startMs = startMs, endMs = endMs})
        return
    end
    local covered, lost = 0, 0
    if place ~= nil then
        covered, lost = PowerStorage.supply(place, kWh)
    end
    bill(consumer, entry.farmId, kWh, covered, lost, startMs, endMs)
end

--- All draw once, together. If it is not enough, those at the same place get the same share.
local function useAll(batch)
    local demands = {}
    for place, group in pairs(batch) do
        demands[place] = group.kWh
    end
    local covered, lost = PowerStorage.supplyAll(demands)
    for place, group in pairs(batch) do
        for _, part in ipairs(group) do
            local share = part.kWh / group.kWh
            bill(part.consumer, part.farmId, part.kWh, covered[place] * share, lost[place] * share, part.startMs, part.endMs)
        end
    end
end

local function getNow()
    return PowerStorage.getAds("ADS_RoomProbe").gameTimeMs()
end

--- Same interval as ADS would bill, including the cut at a real-time deadline.
local function settle(consumer, entry, now, batch)
    local previous, deadline = entry.since, entry.deadline
    if entry.kw > 0 and previous ~= nil and now ~= nil and now > previous then
        local elapsed = now - previous
        if deadline ~= nil and g_time > deadline and g_time > entry.realTime then
            elapsed = elapsed * math.max(0, deadline - entry.realTime) / (g_time - entry.realTime)
        end
        use(consumer, entry, entry.kw * elapsed / HOUR_MS, previous, previous + elapsed, batch)
    end
    entry.since, entry.realTime = now, g_time
    if deadline ~= nil and g_time >= deadline then
        entry.kw, entry.deadline = 0, nil
    end
end

local function settleLoads()
    if next(loads) == nil then
        return
    end
    local now, batch = getNow(), {}
    for consumer, entry in pairs(loads) do
        if entry.kw > 0 and PowerStorage.isLive(consumer) then
            settle(consumer, entry, now, batch)
        end
    end
    useAll(batch)
end

local function connect(consumer, outlet)
    local result = orig.connect(consumer, outlet)
    if result then
        local outlets = PowerStorage.getAds("ADS_PowerOutlet")
        local state = outlet ~= nil and outlet.adsPowerOutlet or nil
        local owner = outlet ~= nil and outlets.getSocketOwner(outlet) or consumer
        loads[consumer] = {owner = owner, farmId = getFarmOf(owner), outlet = outlet, kw = 0,
            isBlockHeater = state ~= nil and state.vehicle == consumer}
    end
    return result
end

local function disconnect(consumer)
    local entry = loads[consumer]
    if entry ~= nil and entry.kw > 0 then
        settle(consumer, entry, getNow())
    end
    loads[consumer] = nil
    return orig.disconnect(consumer)
end

--- at: the moment of the change, if it lies in the past (heaters, newer builds of ADS). Without it, now.
local function setLoad(consumer, kw, deadline, at)
    local entry = loads[consumer]
    if entry == nil then
        return orig.setLoad(consumer, kw, deadline, at)
    end
    if entry.kw == kw and entry.deadline == deadline then
        return
    end
    -- Never before what is already booked, or that time would count twice.
    local now = at ~= nil and math.max(at, entry.since or at) or getNow()
    if entry.kw > 0 then
        settle(consumer, entry, now)
    end
    raisedKW = raisedKW + math.max(kw - entry.kw, 0)
    entry.kw, entry.deadline, entry.since, entry.realTime = kw, deadline, now, g_time
end

--- kW of all ADS equipment (not if isShort), and all that was ever added to it: how much more it can have become since.
function M.getLoads(isShort)
    local kw = 0
    if not isShort then
        for _, entry in pairs(loads) do
            kw = kw + entry.kw
        end
    end
    return kw, raisedKW
end

local function addEnergy(consumer, kWh, startMs, endMs)
    local entry = loads[consumer]
    if entry == nil then
        return orig.addEnergy(consumer, kWh, startMs, endMs)
    end
    -- ADS drops this one as well: the lead has already been taken off the machine.
    if entry.isBlockHeater and PowerStorage.getAds("ADS_Thermal").getEngineBlockHeaterSource(consumer) ~= entry.outlet then
        return
    end
    use(consumer, entry, kWh, startMs, endMs)
end

local function checkDeadline(consumer, now)
    local entry = loads[consumer]
    if entry == nil then
        return orig.checkDeadline(consumer, now)
    end
    if entry.deadline ~= nil then
        settle(consumer, entry, now)
    end
end

local function flushAll(...)
    local result = orig.flushAll(...)
    M.settleAll()
    return result
end

local function ownerChanged(owner)
    local now
    for consumer, entry in pairs(loads) do
        if entry.owner == owner and entry.kw > 0 then
            now = now or getNow()
            settle(consumer, entry, now)
        end
    end
    -- ADS finishes the variable loads now, still for the previous farm.
    local result = orig.ownerChanged(owner)
    for _, entry in pairs(loads) do
        if entry.owner == owner then
            entry.farmId = getFarmOf(owner)
        end
    end
    return result
end

local function getLoadKW(consumer, entry)
    if entry.isBlockHeater and consumer.spec_AdvancedDamageSystem.pendingRoomLoad then
        return 0
    elseif entry.outlet ~= nil then
        return PowerStorage.getAds("ADS_PowerOutlet").getLoadKW(entry.outlet)
    end
    return PowerStorage.getAds("ADS_WallHeater").getLoadKW(consumer)
end

--- By farm: what ADS equipment gets from storage right now, and what the batteries give for it.
function M.getStorageKW()
    local farms, given, factors = {}, {}, {}        -- factors by place: consumers at the same one share it
    for consumer, entry in pairs(loads) do
        if entry.farmId ~= nil and PowerStorage.isLive(consumer) then
            local x, z = getPosition(entry)
            if x ~= nil then
                local place = PowerStorage.getPlaceAt(entry.farmId, x, z)
                if factors[place] == nil then
                    factors[place] = PowerStorage.getSupplyFactor(place) or 0
                end
                if factors[place] > 0 then
                    local kw = getLoadKW(consumer, entry) or 0
                    farms[entry.farmId] = (farms[entry.farmId] or 0) + kw
                    given[entry.farmId] = (given[entry.farmId] or 0) + kw * factors[place]
                end
            end
        end
    end
    return farms, given
end

local function getReadings(...)
    local readings, stored, charging = orig.getReadings(...), (M.getStorageKW()), M.getChargingKW()
    for farmId, row in pairs(readings) do
        row.kw = math.max(row.kw - (stored[farmId] or 0), 0) + StorageChargingStation.getGridKW(farmId) + (charging[farmId] or 0)
    end
    return readings
end

local function reset(...)
    loads = {}
    return orig.reset(...)
end

--- True once ADS is there and its functions are wrapped.
function M.installHooks()
    if orig ~= nil then
        return true
    end
    local grid = PowerStorage.getAds("ADS_Electricity")
    if grid == nil then
        return false
    end
    for _, name in ipairs(WRAPPED) do
        if type(grid[name]) ~= "function" then
            Logging.error("PowerStorage: this version of Advanced Damage System has no ADS_Electricity.%s. Stored power does not supply ADS equipment.", name)
            return false
        end
    end
    orig = {}
    for _, name in ipairs(WRAPPED) do
        orig[name] = grid[name]
    end
    orig.addEnergy = PowerTariff.wrapAddEnergy(orig.addEnergy)
    if type(grid.getActiveTariff) == "function" then
        grid.getActiveTariff = PowerTariff.wrapActiveTariff(grid.getActiveTariff)
    end
    grid.connect, grid.disconnect, grid.setLoad, grid.addEnergy = connect, disconnect, setLoad, addEnergy
    grid.checkDeadline, grid.flushAll, grid.ownerChanged = checkDeadline, flushAll, ownerChanged
    grid.getReadings, grid.reset = getReadings, reset
    return true
end

-- ----------------------------------------------------------
--  Charging from the grid
--  Every unit that is set to it (StorageSettings.lua) takes in power up to its limit, a share of
--  what the packs can hold today. Fuller packs are left alone. ADS bills the farm: EM-100 and
--  monthly bill. Settled together with the loads, for exactly the time that has passed, so that
--  sleeping makes no difference. A skid on a trailer only while it stands.
-- ----------------------------------------------------------
local chargedUntil = nil

local function isNight(ms)
    local tariff = PowerStorage.getAds("ADS_Config").ELECTRICITY
    local hour = ms / HOUR_MS % 24
    return hour >= tariff.NIGHT_START_HOUR or hour < tariff.DAY_START_HOUR
end

--- ADS bills what is connected. A fixed heater needs no socket, so our own consumers sign in as one.
local function connectMeter(farmId)
    local meter = {isServer = true, adsWallHeater = {}, getOwnerFarmId = function() return farmId end}
    return orig.connect(meter, nil) and meter or nil
end

--- Bills the farm for power that did not come from storage.
function M.addGridEnergy(farmId, kWh, startMs, endMs)
    local meter = orig ~= nil and connectMeter(farmId) or nil
    if meter ~= nil then
        orig.addEnergy(meter, kWh, startMs, endMs)
        orig.disconnect(meter)
    end
end

--- ADS is there and bills.
function M.getIsReady()
    return orig ~= nil
end

function M.getTime()
    return orig ~= nil and getNow() or nil
end

local function chargeUnits(farmId, list, startMs, endMs)
    local meter = connectMeter(farmId)
    if meter == nil then
        return
    end
    local hours, taken = (endMs - startMs) / HOUR_MS, 0
    for _, unit in ipairs(list) do
        local storage, before = unit.powerStorage, taken
        for i = 1, storage.numSlots do
            local pack = storage.slots[i]
            local room = pack ~= nil and PowerStorage.getFree(pack, unit, true) or 0
            if room > EPSILON then
                local kWh = math.min(room, pack.kind.gridKW * hours)
                pack.charge = pack.charge + kWh
                pack.bought = pack.bought + kWh
                taken = taken + kWh
            end
        end
        if taken > before then
            StorageCare.addMoved(unit, taken - before)
            storage.onChanged(unit)
        end
    end
    PowerLedger.addStored(farmId, taken, true)
    PowerLedger.recordFlow(farmId, "grid", nil, taken)
    orig.addEnergy(meter, taken, startMs, endMs)
    orig.disconnect(meter)
end

--- Units that charge from the grid, by farm.
local function getGridUnits()
    local farms = {}
    for unit in pairs(PowerStorage.getUnits()) do
        local settings = unit.powerStorage.settings
        if settings ~= nil and settings.gridMode ~= StorageSettings.OFF and PowerStorage.isLive(unit)
            and not unit.powerStorage.isDriving and PowerStorage.getIsOn(unit) then
            local farmId = getFarmOf(unit)
            if farmId ~= nil then
                farms[farmId] = farms[farmId] or {}
                table.insert(farms[farmId], unit)
            end
        end
    end
    return farms
end

--- By farm: what storage takes from the grid right now, by the same rules as in chargeUnits.
function M.getChargingKW()
    local farms = {}
    local now = g_server ~= nil and orig ~= nil and getNow() or nil      -- without the hooks nothing charges from the grid
    if now == nil then
        return farms
    end
    local isNightRate = isNight(now)
    for farmId, units in pairs(getGridUnits()) do
        for _, unit in ipairs(units) do
            local storage, kw = unit.powerStorage, 0
            if isNightRate or storage.settings.gridMode == StorageSettings.ALWAYS then
                for i = 1, storage.numSlots do
                    local pack = storage.slots[i]
                    if pack ~= nil and PowerStorage.getFree(pack, unit, true) > EPSILON then
                        kw = kw + pack.kind.gridKW
                    end
                end
                farms[farmId] = (farms[farmId] or 0) + kw
            end
        end
    end
    return farms
end

local function chargeFromGrid()
    if g_server == nil or orig == nil then
        return
    end
    local now = getNow()
    if now == nil then
        return
    end
    local time = chargedUntil or now
    chargedUntil = now
    local farms = time < now and getGridUnits() or {}
    if next(farms) == nil then
        return
    end
    while time < now do
        -- Cut where the rate or the month changes
        local untilMs = math.min(PowerStorage.getAds("ADS_Electricity").nextBoundary(time), now)
        if untilMs <= time then
            return
        end
        local isNightRate = isNight(time)
        for farmId, units in pairs(farms) do
            local list = {}
            for _, unit in ipairs(units) do
                if isNightRate or unit.powerStorage.settings.gridMode == StorageSettings.ALWAYS then
                    table.insert(list, unit)
                end
            end
            if #list > 0 then
                chargeUnits(farmId, list, time, untilMs)
            end
        end
        time = untilMs
    end
end

--- Before anything changes who gives or takes power, and before every reading.
function M.settleAll()
    PowerUsage.drawOpen(true)
    settleLoads()
    chargeFromGrid()
end

function M.resetGridCharging()
    chargedUntil = nil
end
