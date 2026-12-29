-- ==========================================================
--  PowerStorage
--  Battery packs: charge, wear and value, and the storage units (cabinets and
--  skids) that hold them.
--
--  * One pack is {charge = kWh, throughput = kWh discharged so far, calendar = share of the
--    capacity lost to time}. It moves with its state: pallet, hands, cabinet, skid, transport
--    form and back.
--  * There are two kinds, BP-50 and BP-15 (PACK_KINDS). What holds packs takes one kind (#packKind in its XML), so
--    savegame and network don't name it.
--  * No two packs are the same: life is how long one lasts, 0.9 to 1.1 of the average, from the factory on.
--  * The packs behind a door are wired in series, so the weakest sets how much each of them can hold (applyLimits).
--    Doors work side by side. Empty slots are bridged. Charge that is in a pack stays usable.
--  * Use: discharged energy counts in full cycles. Energy from the lowest 20 % counts more, the
--    rest less, a cycle from full to empty is exactly 1. After the rated cycles (0.6 per hour of
--    the ADS vehicle lifespan) 80 % of the capacity is left. Below that it fades twice as fast.
--  * Time: 2 % a year, faster while nearly full. Counted at every change of day, for packs that a
--    farm owns, wherever they are.
--  * It never drops below 60 %. What no longer fits is lost (getLost).
--  * Storage is charged by wind and sun through an inverter: both have to be in range of the same one. How far one reaches is
--    in its XML. An inverter that stands in the range of another joins it, and so on from one to the next: all in such a
--    chain work as one. Storage supplies whatever has an inverter in range, anywhere on the farm, if it has one itself.
--    The productions in CONFIG.POWER_SOURCES reach all storage of the farm, wherever it is.
--    The shop reuses the cached chains, the direct-link rule and the available charge above reserve.
--  * On site, so with a unit and a consumer at the same chain, all that is taken arrives. From another chain it goes through
--    the grid, and TRANSMISSION_LOSS of it is lost, however far it is.
--    Only what is used loses anything, not what is charged or sold. All that use power draw it through supply.
--  * PowerLedger tracks both the totals at the battery and the sites responsible for each transfer.
--  * Charge has no price. What something sells for depends on equipment and wear.
--  * With CONFIG.UPKEEP a cared for unit gets twice the cycles out of its packs (StorageCare.lua).
--  * Only the server changes packs. 1 ELECTRICCHARGE is 1 kWh.
-- ==========================================================

PowerStorage = {}
local M = PowerStorage
local MOD_DIR = g_currentModDirectory

local ADS_MOD = "FS25_AdvancedDamageSystem"

M.TRANSMISSION_LOSS = 0.2             -- share of what the batteries give, from units that are not on site
M.LEAST_KWH = 1                       -- less on site doesn't count as a supply: at the reserve a crumb is always left, the packs age
local GROUPS = {"near", "units"}      -- the units of a place, in the order in which they supply it
local ROUNDING = 1e-9                  -- share of a demand. Small ones, many times an hour, add up as well

M.CONFIG = {
    GRID_RANGE_M = 100,                 -- charging station or water pump to an EM-100 or EM-150, for power from the grid
    CYCLES_PER_LIFESPAN_HOUR = 0.6,     -- ADS presets 200 / 100 / 50 h: 120 / 60 / 30 cycles
    UPKEEP = true,                      -- filter, coolant and balancing (StorageCare.lua), same file. Off: the cycles above
    UPKEEP_CYCLES = 2,                  -- times the rated cycles with it, for a unit in good order
    UPKEEP_SPEED = 1,                   -- how fast filter, coolant and balancing come due, same file
    WEAR_SPEED = 1,                     -- of the packs, from use, same file
    DEFAULT_LIFESPAN_H = 100,
    RATED_HEALTH = 0.8,
    MIN_HEALTH = 0.6,
    FADE_BELOW_RATED = 2,               -- times as fast per cycle below RATED_HEALTH
    DEEP_LEVEL = 0.2,                   -- share of the capacity below which discharging is deep
    DEEP_WEAR = 1.5,                    -- 0.2 x 1.5 + 0.8 x 0.875 = 1
    SHALLOW_WEAR = 0.875,
    CALENDAR_PER_YEAR = 0.02,           -- of the rated capacity, per year in the game
    CALENDAR_HIGH_LEVEL = 0.82,         -- above this charge it goes faster; a margin over the 80 % of grid charging, as capacity shrinks
    CALENDAR_HIGH = 1.5,
    CALENDAR_FACTOR = 1,                -- 0 turns it off, set in modSettings/FS25_FarmPowerNetwork.xml
    HEALTH_GOOD = 0.85,                 -- advice: good above, then plan replacement, below RATED_HEALTH replace
    GENERATORS_CHARGE = true,           -- wind and solar charge storage nearby, set in the same file
    INVERTER_RULE = true,               -- electricity of wind, sun and productions is lost without an inverter, same file
    SOLAR_LIMIT = 40,                   -- not of solar panels that make up to this in an hour of full sun, before the game splits it over the days of a month (20 with two days). 0: of all, same file
    -- The productions of this mod, by file. What they need an inverter for: "never" (they store and sell
    -- from anywhere on the map), "toSell" (a 350 kW one to sell), "always" (like all others).
    OWN_SOURCES_NEED_INVERTER = "never",
    POWER_SOURCES = {"productions/heizoEPower.xml", "productions/usedOilGenerator.xml"},
    PRODUCTIONS_CHARGE = false,         -- other productions may charge storage at an inverter near them. Off since 0.1.0.28: they only sell
    LOG_PRODUCTIONS = true,             -- a line in the log for every hour in which one stored or lost some, same file
    RING_MINUTES = 3,                   -- how long the ring at the range of an inverter stays (RangeRing.lua), of each player, same file and in the menu
    ENHANCED_POWER = false,             -- productions in range of an inverter pay most of their costs in power (PowerUsage.lua), same file and in the menu
    MATCH_GAME_PRICE = true,            -- ADS bills at the base game's price on this difficulty (PowerTariff.lua), same file
    NIGHT_PRICE_SHARE = 0.5,            -- night price as a share of the day price, same file
    LIFE_SPREAD = 0.1,                  -- a new pack lasts this much shorter to longer than the average
    WEAKEST_SHARE = 1,                  -- how far the weakest pack pulls down its door: 1 to its own level, 0 not at all
    WEAKEST_SHOWN = 0.02,               -- it is pointed out when it is this much below the others
    -- The skid on a trailer. It takes in power from productions at any time.
    SUPPLY_WHILE_DRIVING = false,       -- supply ADS equipment and charging stations
    ACCESS_WHILE_DRIVING = false,       -- doors and packs
    DRIVING_KMH = 1,
    STANDING_KMH = 0.5,
    STANDING_MS = 1000                  -- this long below STANDING_KMH
}

M.FILL_TYPE_NAME = "ELECTRICCHARGE"

--- priceWorn: at the rated cycles and beyond. gridKW: what it takes in from the grid, empty to 80 % in a night of ten hours.
M.PACK_KINDS = {
    BP50 = {kWh = 50, priceNew = 1500, priceWorn = 600, mass = 0.33, gridKW = 4, xml = "packs/batteryPack.xml"},
    BP15 = {kWh = 15, priceNew = 500, priceWorn = 200, mass = 0.11, gridKW = 1.2, xml = "packs/batteryPackSmall.xml"}
}

local EPSILON = 1e-9
local DOOR_MS = 900
-- Network: charge in 0.05 kWh, discharged energy in whole kWh
local CHARGE_STEP, CHARGE_BITS = 0.05, 11
local THROUGHPUT_BITS = 20
local CALENDAR_STEP, CALENDAR_BITS = 0.0001, 12
local LIFE_STEP, LIFE_BITS, LIFE_MIDDLE = 0.005, 6, 32

local units, inverters = {}, {}
local networks = {}             -- by farm, built when needed
local lost, takenOut = 0, 0
local filling = {}              -- by unit: kWh that fitted before and still fit, see storeLater

function M.getAds(name)
    local env = _G[ADS_MOD]
    return env ~= nil and env[name] or nil
end

function M.isLive(object)
    return object ~= nil and not object.isDeleted and not object.isDeleting and not object.markedForDeletion
end

-- ----------------------------------------------------------
--  Packs
-- ----------------------------------------------------------
--- By its name in an XML file, without one a BP-50.
function M.getPackKind(name)
    local kind = M.PACK_KINDS[name or "BP50"]
    if kind == nil then
        Logging.error("PowerStorage: there are no packs '%s'", tostring(name))
    end
    return kind or M.PACK_KINDS.BP50
end

--- bought: the part of the charge that came from the grid. It is used first, and is there so that
--- it can never be sold back.
function M.newPack(charge, throughput, calendar, bought, life, kind)
    return {charge = charge or 0, throughput = throughput or 0, calendar = calendar or 0, bought = bought or 0, life = life or 1,
        kind = kind or M.PACK_KINDS.BP50}
end

local function getRandomLife()
    local most = math.floor(M.CONFIG.LIFE_SPREAD / LIFE_STEP + 0.5)
    return 1 + math.random(-most, most) * LIFE_STEP
end

--- From the factory: uncharged. On a client only until the server's packs arrive.
function M.newBoughtPack(kind)
    return M.newPack(0, 0, 0, 0, getRandomLife(), kind)
end

function M.copyPack(pack)
    return pack ~= nil and M.newPack(pack.charge, pack.throughput, pack.calendar, pack.bought, pack.life, pack.kind) or nil
end

function M.getRatedCycles()
    local config = M.getAds("ADS_Config")
    local hours = config ~= nil and config.COMPONENTS ~= nil and tonumber(config.COMPONENTS.VEHICLE_LIFESPAN) or nil
    if hours == nil or hours <= 0 then
        hours = M.CONFIG.DEFAULT_LIFESPAN_H
    end
    return hours * M.CONFIG.CYCLES_PER_LIFESPAN_HOUR * (M.CONFIG.UPKEEP and M.CONFIG.UPKEEP_CYCLES or 1)
end

function M.getCycles(pack)
    return pack.throughput / pack.kind.kWh
end

--- Usable share of the capacity: 1 when new. rated: rated cycles, for many packs at once.
function M.getHealth(pack, rated)
    local config = M.CONFIG
    local worn = M.getCycles(pack) / ((rated or M.getRatedCycles()) * pack.life)
    local fade = 1 - config.RATED_HEALTH
    -- With what time has taken, this many rated lives lead down to RATED_HEALTH.
    local knee = math.max(1 - pack.calendar / fade, 0)
    local health = 1 - pack.calendar - fade * (math.min(worn, knee) + math.max(worn - knee, 0) * config.FADE_BELOW_RATED)
    return math.max(config.MIN_HEALTH, health)
end

--- Text name of what to do about it.
function M.getAdvice(health)
    local config = M.CONFIG
    if health > config.HEALTH_GOOD + EPSILON then
        return "psa_advice_good"
    elseif health >= config.RATED_HEALTH - EPSILON then
        return "psa_advice_plan"
    elseif health > config.MIN_HEALTH + EPSILON then
        return "psa_advice_replace"
    end
    return "psa_advice_worn"
end

--- What the pack can hold for good.
local function getFullCapacity(pack)
    return pack.kind.kWh * M.getHealth(pack)
end

--- What can be used now: in a unit no more than the weakest pack behind the door, and less while they are out of balance.
function M.getCapacity(pack)
    local capacity = getFullCapacity(pack)
    if pack.limit ~= nil and pack.limit < capacity then
        capacity = capacity - (capacity - pack.limit) * M.CONFIG.WEAKEST_SHARE
    end
    return capacity * (1 - (pack.imbalance or 0))
end

--- Finds the weakest pack behind every door. Once an hour, once a day and after every change of packs: in between
--- they wear next to nothing. entries: door of every slot, without it all are behind one.
function M.applyLimits(slots, numSlots, entries)
    local doors, rated = {}, M.getRatedCycles()
    for i = 1, numSlots do
        local pack = slots[i]
        if pack ~= nil then
            local index, health = entries ~= nil and entries[i] ~= nil and entries[i].door or 0, M.getHealth(pack, rated)
            local door = doors[index]
            if door == nil then
                door = {num = 0, sum = 0, health = math.huge}
                doors[index] = door
            end
            door.num, door.sum = door.num + 1, door.sum + health
            if health < door.health then
                door.health, door.weakest = health, pack
            end
            pack.isWeakest = nil
            pack.door = door
        end
    end
    for i = 1, numSlots do
        local pack = slots[i]
        if pack ~= nil then
            pack.limit = pack.kind.kWh * pack.door.health
            pack.door = nil
        end
    end
    for _, door in pairs(doors) do
        local others = door.num > 1 and (door.sum - door.health) / (door.num - 1) or door.health
        door.weakest.isWeakest = others - door.health >= M.CONFIG.WEAKEST_SHOWN or nil
    end
end

--- The packs that hold their door back noticeably: {door = number or nil when there is only one, position = from the bottom, pack}.
function M.getWeakest(slots, numSlots, entries)
    local result, position, number, last = {}, 0, 0, nil
    for i = 1, numSlots do
        local door = entries ~= nil and entries[i] ~= nil and entries[i].door or 0
        if door ~= last then
            last, position, number = door, 0, number + 1
        end
        position = position + 1
        if slots[i] ~= nil and slots[i].isWeakest then
            table.insert(result, {door = number, position = position, pack = slots[i]})
        end
    end
    for _, entry in ipairs(result) do
        entry.door = number > 1 and entry.door or nil
    end
    return result
end

function M.getPackValue(pack)
    local worn = math.min((1 - M.getHealth(pack)) / (1 - M.CONFIG.RATED_HEALTH), 1)
    return pack.kind.priceNew - (pack.kind.priceNew - pack.kind.priceWorn) * worn
end

--- Totals of a set of slots. Slots may be empty, so they are counted up to numSlots.
function M.getTotals(slots, numSlots)
    local totals = {packs = 0, charge = 0, capacity = 0, rated = 0, value = 0, health = 0, numReplace = 0}
    for i = 1, numSlots do
        local pack = slots[i]
        if pack ~= nil then
            totals.packs = totals.packs + 1
            totals.charge = totals.charge + pack.charge
            totals.capacity = totals.capacity + math.max(M.getCapacity(pack), pack.charge)
            totals.value = totals.value + M.getPackValue(pack)
            totals.rated = totals.rated + pack.kind.kWh
            totals.health = totals.health + M.getHealth(pack)
            totals.numReplace = totals.numReplace + (M.getHealth(pack) < M.CONFIG.RATED_HEALTH - EPSILON and 1 or 0)
        end
    end
    if totals.packs > 0 then
        totals.health = totals.health / totals.packs
    end
    return totals
end

function M.copySlots(slots, numSlots)
    local copy = {}
    for i = 1, numSlots do
        copy[i] = M.copyPack(slots[i])
    end
    return copy
end

-- ----------------------------------------------------------
--  Savegame and network
-- ----------------------------------------------------------
function M.registerSavegamePaths(schema, basePath)
    schema:register(XMLValueType.BOOL, basePath .. "#hasPacks", "Packs were saved, even if there are none left")
    schema:register(XMLValueType.INT, basePath .. ".pack(?)#slot", "Slot")
    schema:register(XMLValueType.FLOAT, basePath .. ".pack(?)#charge", "Stored energy in kWh")
    schema:register(XMLValueType.FLOAT, basePath .. ".pack(?)#throughput", "Discharged energy in kWh, weighted by depth")
    schema:register(XMLValueType.FLOAT, basePath .. ".pack(?)#calendar", "Share of the capacity lost to time")
    schema:register(XMLValueType.FLOAT, basePath .. ".pack(?)#life", "How long it lasts, 1 is the average")
    schema:register(XMLValueType.FLOAT, basePath .. ".pack(?)#bought", "Part of the charge that was bought from the grid, in kWh")
end

function M.saveSlots(xmlFile, key, slots, numSlots)
    xmlFile:setValue(key .. "#hasPacks", true)
    local index = 0
    for i = 1, numSlots do
        local pack = slots[i]
        if pack ~= nil then
            local packKey = string.format("%s.pack(%d)", key, index)
            xmlFile:setValue(packKey .. "#slot", i)
            xmlFile:setValue(packKey .. "#charge", pack.charge)
            xmlFile:setValue(packKey .. "#throughput", pack.throughput)
            xmlFile:setValue(packKey .. "#calendar", pack.calendar)
            xmlFile:setValue(packKey .. "#bought", pack.bought)
            xmlFile:setValue(packKey .. "#life", pack.life)
            index = index + 1
        end
    end
end

local function toFinite(value)
    return type(value) == "number" and value >= 0 and value < math.huge and value or 0
end

--- Slots from the savegame, or nil when nothing was saved (a new purchase).
function M.loadSlots(xmlFile, key, numSlots, kind)
    if not xmlFile:getValue(key .. "#hasPacks", false) then
        return nil
    end
    local slots = {}
    xmlFile:iterate(key .. ".pack", function(_, packKey)
        local slot = xmlFile:getValue(packKey .. "#slot")
        if slot ~= nil and slot >= 1 and slot <= numSlots then
            local pack = M.newPack(0, toFinite(xmlFile:getValue(packKey .. "#throughput", 0)),
                math.min(toFinite(xmlFile:getValue(packKey .. "#calendar", 0)), 1 - M.CONFIG.MIN_HEALTH), nil, nil, kind)
            local life = xmlFile:getValue(packKey .. "#life")
            if type(life) == "number" and life >= 0.5 and life <= 1.5 then
                pack.life = life
            else        -- from before 0.1.0.21. The health stays what it was
                pack.life = getRandomLife()
                pack.throughput = pack.throughput * pack.life
            end
            pack.charge = math.min(toFinite(xmlFile:getValue(packKey .. "#charge", 0)), M.getCapacity(pack))
            pack.bought = math.min(toFinite(xmlFile:getValue(packKey .. "#bought", 0)), pack.charge)
            slots[slot] = pack
        end
    end)
    return slots
end

function M.writeSlots(streamId, slots, numSlots)
    for i = 1, numSlots do
        local pack = slots[i]
        if streamWriteBool(streamId, pack ~= nil) then
            streamWriteUIntN(streamId, math.min(math.floor(pack.charge / CHARGE_STEP + 0.5), 2 ^ CHARGE_BITS - 1), CHARGE_BITS)
            streamWriteUIntN(streamId, math.min(math.floor(pack.throughput + 0.5), 2 ^ THROUGHPUT_BITS - 1), THROUGHPUT_BITS)
            streamWriteUIntN(streamId, math.min(math.floor(pack.calendar / CALENDAR_STEP + 0.5), 2 ^ CALENDAR_BITS - 1), CALENDAR_BITS)
            streamWriteUIntN(streamId, math.min(math.floor(pack.bought / CHARGE_STEP + 0.5), 2 ^ CHARGE_BITS - 1), CHARGE_BITS)
            streamWriteUIntN(streamId, math.min(math.max(math.floor((pack.life - 1) / LIFE_STEP + 0.5) + LIFE_MIDDLE, 0), 2 ^ LIFE_BITS - 1), LIFE_BITS)
        end
    end
end

function M.readSlots(streamId, numSlots, kind)
    local slots = {}
    for i = 1, numSlots do
        if streamReadBool(streamId) then
            local charge = streamReadUIntN(streamId, CHARGE_BITS) * CHARGE_STEP
            local throughput = streamReadUIntN(streamId, THROUGHPUT_BITS)
            local calendar = streamReadUIntN(streamId, CALENDAR_BITS) * CALENDAR_STEP
            local bought = math.min(streamReadUIntN(streamId, CHARGE_BITS) * CHARGE_STEP, charge)
            slots[i] = M.newPack(charge, throughput, calendar, bought, 1 + (streamReadUIntN(streamId, LIFE_BITS) - LIFE_MIDDLE) * LIFE_STEP, kind)
        end
    end
    return slots
end

-- ----------------------------------------------------------
--  Storage units
--  A unit is a placed cabinet or skid, or a skid on a trailer (MobileBatteryStorage.lua), with
--  .powerStorage = {slots, numSlots, packKind, doors, packs, setDoor, onChanged, isDriving, settings, care, panel}.
-- ----------------------------------------------------------
function M.addUnit(unit)
    units[unit] = true
    StorageCare.apply(unit)
    StorageService.add(unit)
    M.invalidate(unit:getOwnerFarmId())
end

function M.removeUnit(unit)
    M.flush()
    StorageService.remove(unit)
    units[unit] = nil
    M.invalidate()
end

function M.addInverter(inverter)
    inverters[inverter] = true
    M.invalidate(inverter:getOwnerFarmId())
end

function M.removeInverter(inverter)
    inverters[inverter] = nil
    M.invalidate()
end

function M.getInverters()
    return inverters
end

function M.getUnits()
    return units
end

function M.getIsUnit(object)
    return object ~= nil and units[object] == true
end

--- Not switched off. Off, a unit neither gives nor takes.
function M.getIsOn(unit)
    return M.getIsUnit(unit) and not (unit.powerStorage.settings ~= nil and unit.powerStorage.settings.isOff)
end

function M.getIsSupplying(unit)
    return M.getIsOn(unit) and (not unit.powerStorage.isDriving or M.CONFIG.SUPPLY_WHILE_DRIVING)
end

function M.getIsAccessible(unit)
    return M.getIsUnit(unit) and (not unit.powerStorage.isDriving or M.CONFIG.ACCESS_WHILE_DRIVING)
end

local function isUsable(unit, farmId)
    return M.isLive(unit) and unit:getOwnerFarmId() == farmId
end

-- ----------------------------------------------------------
--  Network
--  Who is connected to whom only changes when something is set up, moved, sold, switched or
--  changes its owner. Then the farm's network is dropped (invalidate) and built again when it is
--  next needed, so once for any number of changes at a time.
--  Using stored power: whatever is in range of an inverter reaches all storage of the farm that is in range of one, whatever
--  its size, however far away. Inverters of which one stands in the range of the other are a chain, and so on from one to the
--  next. A chain works as one: what is at any of them gets to any of them without loss. From another chain it goes through the
--  grid, sent there and taken out here, and loses TRANSMISSION_LOSS.
--  Storing and selling stay within a chain: wind, sun and productions charge what is in range of any inverter of their
--  chain, up to the size that the largest of them can take. A 350 kW one sells what the storage at its chain holds. A water
--  pump is there for its chain, too.
--  What a place can reach is worked out when something there asks for the first time, and kept:
--  {units, near, onSite, charging, hasInverter, canSell, maxPacks, hasPump}: units are all that supply it, near those of
--  them on site, so at its chain (onSite: the same by unit), charging those that can be charged from there.
--  The shop adds why there are none (getShopReason).
--  Only that looks at the inverters, all else costs the same however many there are. Places in range of the same
--  chains are one, and those with the same units share one list.
--  The lists belong to the network, nobody else changes them.
-- ----------------------------------------------------------
local EMPTY = {}
local NOWHERE = {units = EMPTY, near = EMPTY, onSite = EMPTY, charging = EMPTY, chains = EMPTY, hasInverter = false, canSell = false, maxPacks = 0, hasPump = false}
local MOVED_CHECK_MS, MOVED_M = 2000, 0.25
local nextMovedCheck = 0
local MAX_PLACES = 1000         -- vehicles plugged in here and there, then it starts over

--- Of one farm, or of all.
function M.invalidate(farmId)
    PowerUsage.drawOpen(true)
    if farmId ~= nil then
        networks[farmId] = nil
    elseif next(networks) ~= nil then
        networks = {}
    end
end

--- One list for the same units. isIncluded: by their number in network.supplying.
local function getList(network, isIncluded)
    local list, numbers = {}, {}
    for i, unit in ipairs(network.supplying) do
        if isIncluded[i] then
            table.insert(list, unit)
            table.insert(numbers, i)
        end
    end
    local key = table.concat(numbers, " ")
    network.lists[key] = network.lists[key] or list
    return network.lists[key]
end

local function getPose(object)
    local x, _, z = getWorldTranslation(object.rootNode)
    local dx, _, dz = localDirectionToWorld(object.rootNode, 0, 0, 1)
    return {x = x, z = z, dx = dx, dz = dz}
end

--- Mods can move what is already set up, and nobody is told. Every two seconds, only what a network was worked out for.
function M.update()
    if g_time < nextMovedCheck then
        return
    end
    nextMovedCheck = g_time + MOVED_CHECK_MS
    local moved = nil
    for farmId, network in pairs(networks) do
        for object, pose in pairs(network.poses) do
            if M.isLive(object) and object.rootNode ~= nil and object.rootNode ~= 0 then
                local now = getPose(object)
                if (now.x - pose.x) ^ 2 + (now.z - pose.z) ^ 2 > MOVED_M ^ 2 or now.dx * pose.dx + now.dz * pose.dz < 0.999 then
                    moved = moved or {}
                    moved[farmId] = true
                    break
                end
            end
        end
    end
    if moved ~= nil then
        -- What ran until now ran at the old place
        if g_server ~= nil then
            M.flush()
            PowerGrid.settleAll()
        end
        for farmId in pairs(moved) do
            M.invalidate(farmId)
        end
    end
end

--- Of an inverter, from its middle.
local function getIsInRange(entry, x, z)
    return (entry.x - x) ^ 2 + (entry.z - z) ^ 2 <= entry.range ^ 2
end

--- Two inverter positions are directly linked when the centre of either is in range of the other.
function M.getAreInvertersLinked(a, b)
    return (a.x - b.x) ^ 2 + (a.z - b.z) ^ 2 <= (a.range > b.range and a.range or b.range) ^ 2
end

--- Of any inverter in the chain. isNear for something larger than a point, with a and b for it.
local function getIsNearChain(chain, isNear, a, b)
    for i = 1, #chain do
        if isNear(chain[i], a, b) then
            return true
        end
    end
    return false
end

--- The farm's inverters, and which of them are a chain.
local function collectInverters(network, farmId)
    local entries = network.entries
    for inverter in pairs(inverters) do
        if isUsable(inverter, farmId) then
            local pose = getPose(inverter)
            local entry = {x = pose.x, z = pose.z, range = PowerInverter.getRange(inverter), maxPacks = PowerInverter.getMaxPacks(inverter),
                canSell = PowerInverter.getCanSell(inverter)}
            network.poses[inverter], network.inverters[inverter] = pose, entry
            table.insert(entries, entry)
        end
    end
    for _, first in ipairs(entries) do
        if first.chain == nil then
            local chain, i = {first}, 1
            first.chain = chain
            table.insert(network.chains, chain)
            while chain[i] ~= nil do
                local entry = chain[i]
                for _, other in ipairs(entries) do
                    if other.chain == nil and M.getAreInvertersLinked(entry, other) then
                        other.chain = chain
                        table.insert(chain, other)
                    end
                end
                i = i + 1
            end
        end
    end
end

--- What a chain is connected to, by the numbers of the units in network.supplying.
local function connect(network, chain)
    local sellPacks, isIncluded = 0, {}
    chain.maxPacks, chain.connected, chain.charging, chain.tooLarge = 0, {}, {}, {}
    for _, entry in ipairs(chain) do
        chain.maxPacks = math.max(chain.maxPacks, entry.maxPacks)
        sellPacks = entry.canSell and math.max(sellPacks, entry.maxPacks) or sellPacks
    end
    chain.canSell = sellPacks > 0
    for i, unit in ipairs(network.supplying) do
        local storage = unit.powerStorage
        if getIsNearChain(chain, getIsInRange, storage.netX, storage.netZ) then
            isIncluded[i] = true
            table.insert(chain.connected, i)
            if storage.numSlots <= chain.maxPacks then
                table.insert(chain.charging, i)
                network.selling[unit] = network.selling[unit] or storage.numSlots <= sellPacks
            else
                table.insert(chain.tooLarge, i)
            end
        end
    end
    chain.units = getList(network, isIncluded)
    chain.pumps = {}
    for pump, pose in pairs(network.pumps) do
        if getIsNearChain(chain, getIsInRange, pose.x, pose.z) then
            chain.hasPump = true
            table.insert(chain.pumps, pump)
        end
    end
end

local function buildNetwork(farmId)
    local network = {all = {}, on = {}, supplying = {}, lists = {},
        inverters = {},                         -- by inverter: {x, z, range, maxPacks, canSell, chain}
        entries = {},                           -- the same as a list
        chains = {},                            -- those that work as one, with {units, connected, charging, tooLarge, maxPacks, canSell, hasPump, pumps}, tooLarge: to charge
        connected = EMPTY,                      -- the units at any inverter: what supplies whoever has one in range
        selling = {},                           -- units at an inverter that can sell what they hold
        pumps = {},                             -- water pumps, where they stand
        places = {}, points = {}, placeables = {}, numPlaces = 0,
        poses = {}}                             -- where everything was that this was worked out for
    for unit in pairs(units) do
        if unit.powerStorage ~= nil and isUsable(unit, farmId) then
            local storage = unit.powerStorage
            local pose = getPose(unit)
            network.poses[unit], storage.netX, storage.netZ = pose, pose.x, pose.z
            table.insert(network.all, unit)
            if M.getIsOn(unit) then
                table.insert(network.on, unit)
                if M.getIsSupplying(unit) then
                    table.insert(network.supplying, unit)
                end
            end
        end
    end
    collectInverters(network, farmId)
    for pump in pairs(#network.chains > 0 and WaterPump.getPumps() or EMPTY) do
        if isUsable(pump, farmId) then
            local pose = getPose(pump)
            network.poses[pump], network.pumps[pump] = pose, pose
        end
    end
    local isConnected = {}
    for _, chain in ipairs(network.chains) do
        connect(network, chain)
        for _, i in ipairs(chain.connected) do
            isConnected[i] = true
        end
    end
    network.connected = getList(network, isConnected)
    networks[farmId] = network
    return network
end

--- Nil for no farm.
local function getNetwork(farmId)
    if farmId == nil or farmId <= 0 or farmId == FarmManager.SPECTATOR_FARM_ID then
        return nil
    end
    return networks[farmId] or buildNetwork(farmId)
end

--- Read-only for the shop. Reacquire with each snapshot since placing or moving equipment invalidates it.
M.getShopNetwork = getNetwork

--- isNear for a placeable, from its edge.
local function isPlaceableNear(entry, placeable)
    return PowerGenerators.getDistance(placeable, entry.x, entry.z) <= entry.range
end

--- Places at the same chains share the result.
local function getPlace(network, isNear, a, b)
    network.numPlaces = network.numPlaces + 1
    local numbers, isReached = {}, {}
    for _, entry in ipairs(network.entries) do
        if not isReached[entry.chain] and isNear(entry, a, b) then
            isReached[entry.chain] = true
        end
    end
    for number, chain in ipairs(network.chains) do
        if isReached[chain] then
            table.insert(numbers, number)
        end
    end
    local key = table.concat(numbers, " ")
    local place = network.places[key]
    if place == nil then
        place = {chains = {}, hasInverter = #numbers > 0, canSell = false, maxPacks = 0, hasPump = false}
        local isOnSite, isCharging, hasTooLarge = {}, {}, false
        for _, number in ipairs(numbers) do
            local chain = network.chains[number]
            table.insert(place.chains, chain)
            place.maxPacks = math.max(place.maxPacks, chain.maxPacks)
            place.canSell = place.canSell or chain.canSell
            place.hasPump = place.hasPump or chain.hasPump == true
            for _, i in ipairs(chain.connected) do
                isOnSite[i] = true
            end
            hasTooLarge = hasTooLarge or #chain.tooLarge > 0
        end
        if hasTooLarge then
            for _, chain in ipairs(place.chains) do
                for _, i in ipairs(chain.charging) do
                    isCharging[i] = true
                end
            end
        end
        place.units = place.hasInverter and network.connected or EMPTY
        place.near, place.onSite = getList(network, isOnSite), {}
        for _, unit in ipairs(place.near) do
            place.onSite[unit] = true
        end
        place.charging = hasTooLarge and getList(network, isCharging) or place.near
        network.places[key] = place
    end
    return place
end

--- Whatever was deleted or given away without a word leads to a new network.
local function getIsCurrent(list, farmId)
    for _, unit in ipairs(list) do
        if not isUsable(unit, farmId) then
            M.invalidate()      -- another farm may have it now
            return false
        end
    end
    return true
end

--- What can be reached from a point.
local function getPointPlace(farmId, x, z)
    local network = getNetwork(farmId)
    if network == nil then
        return NOWHERE
    end
    if network.numPlaces > MAX_PLACES then
        for placeable in pairs(network.placeables) do
            network.poses[placeable] = nil
        end
        network.points, network.placeables, network.numPlaces = {}, {}, 0
    end
    local column = network.points[x]
    if column == nil then
        column = {}
        network.points[x] = column
    end
    local place = column[z]
    if place == nil then
        place = getPlace(network, getIsInRange, x, z)
        column[z] = place
    end
    if not getIsCurrent(place.units, farmId) then
        return getPointPlace(farmId, x, z)
    end
    return place
end

M.getPlaceAt = getPointPlace

--- The farm's units. With a point: those that supply it through inverters.
function M.getFarmUnits(farmId, x, z)
    if x ~= nil then
        return getPointPlace(farmId, x, z).units
    end
    local network = getNetwork(farmId)
    if network ~= nil and not getIsCurrent(network.all, farmId) then
        network = getNetwork(farmId)
    end
    return network ~= nil and network.all or EMPTY
end

--- The farm's units that are not switched off, wherever they are.
function M.getUnitsOn(farmId)
    local network = getNetwork(farmId)
    if network ~= nil and not getIsCurrent(network.on, farmId) then
        network = getNetwork(farmId)
    end
    return network ~= nil and network.on or EMPTY
end

--- Is there such a unit? Costs the same for any number of them.
function M.getHasUnitsOn(farmId)
    local network = getNetwork(farmId)
    local unit = network ~= nil and network.on[1] or nil
    return unit ~= nil and (isUsable(unit, farmId) or #M.getUnitsOn(farmId) > 0)
end

--- What a wind turbine, a building with solar panels or a production can reach, from its edge.
function M.getPlaceOf(placeable)
    local farmId = placeable:getOwnerFarmId()
    local network = getNetwork(farmId)
    if network == nil then
        return NOWHERE
    end
    local place = network.placeables[placeable]
    if place == nil then
        place = getPlace(network, isPlaceableNear, placeable)
        network.placeables[placeable] = place
        network.poses[placeable] = getPose(placeable)
    end
    if not getIsCurrent(place.units, farmId) then
        return M.getPlaceOf(placeable)
    end
    return place
end

--- For the shop: why no storage counts for a place that has an inverter, nil if some does. The same for the whole farm, so it
--- is kept until the network changes.
function M.getShopReason(placeable)
    local network = #M.getPlaceOf(placeable).units == 0 and getNetwork(placeable:getOwnerFarmId()) or nil
    if network == nil then
        return nil
    end
    if network.reason == nil then
        network.reason = "noBattery"
        for _, unit in ipairs(network.all) do
            local storage = unit.powerStorage
            if storage ~= nil and not M.getIsOn(unit) and getIsNearChain(network.entries, getIsInRange, storage.netX, storage.netZ) then
                network.reason = "switchedOff"
                break
            end
        end
    end
    return network.reason
end

--- Would it have an inverter of the farm in range at this place? For what is still being placed.
function M.getHasInverterAt(farmId, placeable, x, z, yaw)
    local network = getNetwork(farmId)
    for _, entry in pairs(network ~= nil and network.inverters or EMPTY) do
        if PowerGenerators.getDistanceAt(placeable, x, z, yaw, entry.x, entry.z) <= entry.range then
            return true
        end
    end
    return false
end

--- What wind, sun and productions there can charge: not what is too large for the inverters.
function M.getUnitsAround(placeable)
    return M.getPlaceOf(placeable).charging
end

--- Is the unit at an inverter that can sell what it holds?
function M.getIsAtSellingInverter(unit)
    local network = getNetwork(unit:getOwnerFarmId())
    return network ~= nil and network.selling[unit] == true
end

--- What this inverter and those it is joined with connect: the units, how many of them are too large to charge here, and
--- whether there is a water pump. Then all units that supply whatever is in its range, and the pumps.
function M.getInverterUnits(inverter)
    local network = getNetwork(inverter:getOwnerFarmId())
    local entry = network ~= nil and network.inverters[inverter] or nil
    if entry == nil then
        return EMPTY, 0, false, EMPTY, EMPTY
    end
    return entry.chain.units, #entry.chain.tooLarge, entry.chain.hasPump == true, network.connected, entry.chain.pumps
end

--- With numSlots: one through which a unit of that size can be charged.
function M.getHasInverter(farmId, x, z, numSlots)
    local place = getPointPlace(farmId, x, z)
    return place.hasInverter and (numSlots or 0) <= place.maxPacks
end

--- A skid on a trailer can creep along without counting as driving.
function M.checkMoved(unit)
    local storage = unit.powerStorage
    if storage.netX ~= nil then
        local x, _, z = getWorldTranslation(unit.rootNode)
        if (x - storage.netX) ^ 2 + (z - storage.netZ) ^ 2 > 1 then
            PowerGrid.settleAll()
            M.invalidate(unit:getOwnerFarmId())
            storage.netX, storage.netZ = x, z
        end
    end
end

--- What fits into a pack up to the limit of its unit for the grid, or for sun, wind and productions.
--- A pack that is above the limit keeps what it has.
function M.getFree(pack, unit, isGrid)
    local settings = unit.powerStorage.settings
    local limit = settings ~= nil and (isGrid and settings.gridLimit or settings.sourceLimit) or 100
    return math.max(limit / 100 * M.getCapacity(pack) - pack.charge, 0)
end

local function getSpace(unit)
    local storage, space = unit.powerStorage, 0
    for slot = 1, storage.numSlots do
        local pack = storage.slots[slot]
        if pack ~= nil then
            space = space + M.getFree(pack, unit)
        end
    end
    return space
end

--- Every pack gets the same share of its free space.
local function fillUnit(unit, kWh)
    local storage, space = unit.powerStorage, getSpace(unit)
    local share = space > 0 and math.min(kWh / space, 1) or 0
    if share > 1 - 1e-12 then
        share = 1
    end
    for slot = 1, storage.numSlots do
        local pack = storage.slots[slot]
        if pack ~= nil then
            pack.charge = pack.charge + M.getFree(pack, unit) * share
        end
    end
    StorageCare.addMoved(unit, kWh)
    PowerLedger.addStored(unit:getOwnerFarmId(), kWh)
    if storage.onChanged ~= nil then
        storage.onChanged(unit)
    end
end

local function forEachPack(list, callback)
    M.flush()
    for _, unit in ipairs(list) do
        local storage = unit.powerStorage
        for i = 1, storage.numSlots do
            if storage.slots[i] ~= nil then
                callback(storage.slots[i], unit)
            end
        end
    end
end

local function notify(list)
    for _, unit in ipairs(list) do
        if unit.powerStorage.onChanged ~= nil then
            unit.powerStorage.onChanged(unit)
        end
    end
end

function M.getListTotals(list)
    local charge, capacity = 0, 0
    forEachPack(list, function(pack)
        charge = charge + pack.charge
        capacity = capacity + math.max(M.getCapacity(pack), pack.charge)
    end)
    return charge, capacity
end

--- What a pack may give: the reserve of its unit stays. isFull: if it were fully charged.
local function getUsable(pack, unit, isFull)
    local settings = unit.powerStorage.settings
    local charge = isFull and M.getCapacity(pack) or pack.charge
    if settings == nil or settings.reserve == 0 then
        return charge
    end
    local reserve = settings.reserve / 100
    return math.max(charge - reserve * M.getCapacity(pack), 0)
end

--- What these units can supply above their individual reserves.
function M.getListUsable(list, isFull)
    local usable = 0
    forEachPack(list, function(pack, unit)
        usable = usable + getUsable(pack, unit, isFull)
    end)
    return usable
end

--- The same without looking twice at a unit that is in known, by unit. What is still on its way in or out isn't counted.
--- skipped: by unit, those that are left out.
local function getKnownUsable(list, known, isFull, skipped)
    local sum = 0
    for _, unit in ipairs(list) do
        local usable = known[unit]
        if skipped ~= nil and skipped[unit] then
            usable = 0
        end
        if usable == nil then
            local storage = unit.powerStorage
            usable = 0
            for i = 1, storage.numSlots do
                local pack = storage.slots[i]
                if pack ~= nil then
                    usable = usable + getUsable(pack, unit, isFull)
                end
            end
            known[unit] = usable
        end
        sum = sum + usable
    end
    return sum
end

--- Is there anything to give, or at least so many kWh? Stops as soon as there is.
--- skipped: by unit, those that are left out.
function M.getHasUsable(list, least, skipped)
    local missing = least or EPSILON
    for _, unit in ipairs(list) do
        local storage = unit.powerStorage
        for i = 1, skipped ~= nil and skipped[unit] and 0 or storage.numSlots do
            if storage.slots[i] ~= nil then
                missing = missing - getUsable(storage.slots[i], unit)
                if missing < 0 then
                    return true
                end
            end
        end
    end
    return false
end

--- What can arrive at a place: what is on site, and what is left of the rest on its way. isFull: with full batteries.
function M.getSupply(place, isFull)
    local near, far = M.getSupplies(place, isFull)
    return near + far
end

--- The same, each for itself. known: see getKnownUsable, for the same isFull.
function M.getSupplies(place, isFull, known)
    if known == nil then
        M.flush()
        known = {}
    end
    local near = getKnownUsable(place.near, known, isFull)
    if #place.near == #place.units then
        return near, 0
    end
    return near, getKnownUsable(place.units, known, isFull, place.onSite) * (1 - M.TRANSMISSION_LOSS)
end

--- What arrives of these units somewhere else on the farm, and how many there are. list: what doesn't count, of the same farm.
function M.getArriving(units, list, known)
    local skipped = {}
    for _, unit in ipairs(list) do
        skipped[unit] = true
    end
    return getKnownUsable(units, known or {}, false, skipped) * (1 - M.TRANSMISSION_LOSS), #units - #list
end

--- What the batteries give now for each kWh that arrives at a place. Nil if they have nothing. Less than LEAST_KWH on site
--- only counts when there is nothing else.
function M.getSupplyFactor(place)
    if M.getHasUsable(place.near, M.LEAST_KWH) then
        return 1
    elseif M.getHasUsable(place.units, nil, place.onSite) then
        return 1 / (1 - M.TRANSMISSION_LOSS)
    end
    return M.getHasUsable(place.near) and 1 or nil
end

--- What can arrive at a point.
function M.getAvailable(farmId, x, z)
    return M.getSupply(getPointPlace(farmId, x, z))
end

--- Drops what a pack can no longer hold. Being out of balance costs no charge.
local function dropExcess(pack)
    local excess = pack.charge - getFullCapacity(pack)
    if excess > 0 then
        pack.charge = pack.charge - excess
        lost = lost + excess
        pack.bought = math.min(pack.bought, pack.charge)
    end
end

--- kWh taken out for use since the start.
function M.getTaken()
    return takenOut
end

--- kWh lost to shrinking packs since the start, for the energy balance.
function M.getLost()
    return lost
end

--- Wear of this discharge in kWh: the lowest part of the charge costs more, and all of it in a unit
--- with a clogged filter or bad coolant. factor: StorageCare.getWearFactor of the unit.
local function getWear(pack, amount, factor)
    local config = M.CONFIG
    local shallow = math.min(amount, math.max(pack.charge - config.DEEP_LEVEL * M.getCapacity(pack), 0))
    return (shallow * config.SHALLOW_WEAR + (amount - shallow) * config.DEEP_WEAR) * config.WEAR_SPEED * factor
end

--- Works out what every unit in the list gives of kWh, without touching a pack. before, left: usable kWh by unit. A unit that
--- isn't in there yet is looked at. Returns what they give.
local function share(list, kWh, before, left)
    M.flush()
    getKnownUsable(list, before)
    local charge = 0
    for _, unit in ipairs(list) do
        left[unit] = left[unit] or before[unit]
        charge = charge + left[unit]
    end
    if charge <= EPSILON then
        return 0
    end
    local taken = math.min(kWh, charge)
    local rest = 1 - taken / charge
    for _, unit in ipairs(list) do
        left[unit] = rest > 0 and left[unit] * rest or 0
    end
    return taken
end

--- Takes it out of the packs, once for each however many places it is for.
local function takeOut(before, left)
    for unit, usableBefore in pairs(before) do
        local taken = usableBefore - left[unit]
        if taken > 0 then
            local part = left[unit] <= 0 and 1 or taken / usableBefore
            local storage = unit.powerStorage
            local factor = StorageCare.getWearFactor(storage.care)
            for i = 1, storage.numSlots do
                local pack = storage.slots[i]
                if pack ~= nil then
                    local usable = getUsable(pack, unit)
                    local amount = usable * part
                    pack.throughput = pack.throughput + getWear(pack, amount, factor)
                    pack.charge = part >= 1 and usable == pack.charge and 0 or pack.charge - amount
                    pack.bought = math.min(math.max(pack.bought - amount, 0), pack.charge)
                    -- What the pack can hold has shrunk a little as well.
                    dropExcess(pack)
                end
            end
            StorageCare.addMoved(unit, taken)
            takenOut = takenOut + taken
            PowerLedger.addUsed(unit:getOwnerFarmId(), taken)
            notify({unit})
        end
    end
end

--- Supplies places that use power at the same time. demands: kWh by place. The units on site come first, for all of them.
--- What those can't give comes from the rest of the farm, where more has to be taken than arrives. Who still needs some then
--- has nothing left on site, so one list serves all places. If it is not enough, all that draw from the same units get the
--- same share. Returns by place what arrived and what was lost. Together that is what
--- the ledger counts as used, so the caller records both for whoever it was for.
function M.supplyAll(demands)
    PowerUsage.drawOpen()           -- used before
    local delivered, wasted, before, left = {}, {}, {}, {}
    for place in pairs(demands) do
        delivered[place], wasted[place] = 0, 0
    end
    for _, group in ipairs(GROUPS) do
        local arriving = group == "near" and 1 or 1 - M.TRANSMISSION_LOSS
        local wanted, given = {}, {}
        for place, kWh in pairs(demands) do
            local list, rest = place[group], kWh - delivered[place]
            if #list > 0 and rest > kWh * ROUNDING and rest < math.huge then
                wanted[list] = (wanted[list] or 0) + rest
            end
        end
        for list, kWh in pairs(wanted) do
            given[list] = share(list, kWh / arriving, before, left) / kWh
        end
        for place, kWh in pairs(demands) do
            local rest = kWh - delivered[place]
            if rest > kWh * ROUNDING and given[place[group]] ~= nil then
                local taken = rest * given[place[group]]
                delivered[place] = delivered[place] + taken * arriving
                wasted[place] = wasted[place] + taken * (1 - arriving)
            end
        end
    end
    takeOut(before, left)
    return delivered, wasted
end

--- The same for one place.
function M.supply(place, kWh)
    local delivered, wasted = M.supplyAll({[place] = kWh})
    return delivered[place], wasted[place]
end

--- The same at a point.
function M.draw(farmId, x, z, kWh)
    return M.supply(getPointPlace(farmId, x, z), kWh)
end

--- Takes up to kWh out of these units. Every pack gives the same share of its charge, so they wear alike.
--- Returns what was taken. Consumers go through supply.
function M.drawFrom(list, kWh)
    local before, left = {}, {}
    local taken = share(list, kWh, before, left)
    takeOut(before, left)
    return taken
end

--- Fills up to kWh into these units, or into all of the farm that are on. All packs get the same
--- share of their free space. Returns what fitted.
function M.store(farmId, kWh, list)
    if not (kWh > 0 and kWh < math.huge) then
        return 0
    end
    M.flush()
    list = list or M.getUnitsOn(farmId)
    local rooms, free = {}, 0
    for i, unit in ipairs(list) do
        rooms[i] = getSpace(unit)
        free = free + rooms[i]
    end
    if free <= EPSILON then
        return 0
    end
    local stored = math.min(kWh, free)
    local share = stored / free
    for i, unit in ipairs(list) do
        if rooms[i] > EPSILON then
            fillUnit(unit, rooms[i] * share)
        end
    end
    return stored
end

--- As store, for many that fill the same units at the same moment: what they bring is added up,
--- and the packs are filled once by flush, with the same result. Whoever needs to know what is in
--- the packs before that flushes first, as everything here does.
function M.storeLater(kWh, list)
    if not (kWh > 0 and kWh < math.huge) or #list == 0 then
        return 0
    end
    if next(filling) == nil then
        -- What ran until now used what was stored until now.
        PowerGrid.settleAll()
    end
    local free = 0
    for _, unit in ipairs(list) do
        if filling[unit] == nil then
            local room = getSpace(unit)
            filling[unit] = {before = room, room = room}
        end
        free = free + filling[unit].room
    end
    if free <= EPSILON then
        return 0
    end
    local stored = math.min(kWh, free)
    local share = stored / free
    for _, unit in ipairs(list) do
        local entry = filling[unit]
        entry.room = share >= 1 and 0 or entry.room * (1 - share)
    end
    return stored
end

--- Fills the packs with what storeLater has accepted, and takes out what boosted productions have used.
function M.flush()
    PowerUsage.drawOpen()
    if next(filling) == nil then
        return
    end
    local done = filling
    filling = {}
    for unit, entry in pairs(done) do
        local added = entry.before - entry.room
        if added > EPSILON then
            fillUnit(unit, added)
            PowerGenerators.onStored(unit, added)
        end
    end
end

-- ----------------------------------------------------------
--  Electricity of wind, sun and productions
--  With CONFIG.INVERTER_RULE it is lost unless an inverter is within range of whatever makes it. One in
--  range lets it charge the storage at the same inverter, a 350 kW one also sells what is not stored.
--  Without the rule only charging storage needs an inverter, and the game sells as always. The same goes
--  for small solar panels, up to CONFIG.SOLAR_LIMIT, on their own or on a roof.
--  The productions of this mod go by CONFIG.OWN_SOURCES_NEED_INVERTER instead.
-- ----------------------------------------------------------
local sourceFiles               -- full file name = true

--- Is it a production of this mod?
function M.isPowerSource(point)
    if sourceFiles == nil then
        sourceFiles = {}
        for _, name in ipairs(M.CONFIG.POWER_SOURCES) do
            sourceFiles[Utils.getFilename(name, MOD_DIR)] = true
        end
    end
    local placeable = point.owningPlaceable
    return placeable ~= nil and placeable.configFileName ~= nil and sourceFiles[placeable.configFileName] == true
end

--- What it takes to store and to sell. point: nil for wind and sun.
function M.getNeedsInverter(point)
    if point ~= nil and M.isPowerSource(point) then
        local needs = M.CONFIG.OWN_SOURCES_NEED_INVERTER
        return needs == "always", needs == "always" or needs == "toSell"
    end
    return true, M.CONFIG.INVERTER_RULE
end

--- Solar panels so small that they sell without an inverter. All panels of one building count together.
function M.getIsSmallSolar(placeable)
    local solar = placeable.spec_solarPanels
    return solar ~= nil and solar.hasSolarPanels == true and placeable.spec_windTurbine == nil
        and M.CONFIG.SOLAR_LIMIT > 0 and (solar.incomePerHour or 0) <= M.CONFIG.SOLAR_LIMIT
end

function M.getMaySell(placeable, point)
    local _, needsToSell = M.getNeedsInverter(point)
    return not needsToSell or point == nil and M.getIsSmallSolar(placeable) or M.getPlaceOf(placeable).canSell
end

--- The storage a production can charge.
function M.getUnitsOf(point)
    if point.owningPlaceable == nil then
        return EMPTY
    elseif not M.getNeedsInverter(point) then
        return M.getUnitsOn(point:getOwnerFarmId())
    end
    return M.CONFIG.PRODUCTIONS_CHARGE and M.getUnitsAround(point.owningPlaceable) or EMPTY
end

--- Once an hour. Productions set to "Distributing" keep their electricity in their own storage, the
--- batteries take what fits from there. Of what others made (PowerProductions.lua) the rest is sold or lost.
--- isPendingOnly: before saving, only what is kept in memory.
function M.deliverProductions(isPendingOnly)
    M.flush()
    local chain = g_currentMission ~= nil and g_currentMission.productionChainManager or nil
    local fillType = g_fillTypeManager:getFillTypeIndexByName(M.FILL_TYPE_NAME)
    if g_server == nil or fillType == nil then
        return 0
    end
    local batches, order = {}, {}       -- by list of units: all that charge the same ones do it together
    local function add(point, kWh, storage)
        local list = M.getUnitsOf(point)
        local batch = batches[list]
        if batch == nil then
            batch = {list = list, total = 0, entries = {}}
            batches[list] = batch
            table.insert(order, batch)
        end
        batch.total = batch.total + kWh
        table.insert(batch.entries, {point = point, kWh = kWh, storage = storage})
    end
    for point, kWh in pairs(PowerProductions.takePending()) do
        add(point, kWh)
    end
    if not isPendingOnly and chain ~= nil then
        local isDone = {}
        for unit in pairs(units) do
            local farmId = M.isLive(unit) and unit:getOwnerFarmId() or nil
            if farmId ~= nil and not isDone[farmId] then
                isDone[farmId] = true
                for _, point in ipairs(chain:getProductionPointsForFarmId(farmId) or EMPTY) do
                    local storage = point.storage
                    if storage ~= nil and point.outputFillTypeIdsAutoDeliver ~= nil and point.outputFillTypeIdsAutoDeliver[fillType] then
                        local level = storage:getFillLevel(fillType) or 0
                        if level > 0 and #M.getUnitsOf(point) > 0 then
                            add(point, level, storage)
                        end
                    end
                end
            end
        end
    end
    if #order == 0 then
        return 0
    end
    -- What ran until now used what was stored until now.
    PowerGrid.settleAll()
    local total = 0
    for _, batch in ipairs(order) do
        local stored = #batch.list > 0 and M.store(nil, batch.total, batch.list) or 0
        total = total + stored
        for _, entry in ipairs(batch.entries) do
            local part = math.min(entry.kWh, stored)
            stored = math.max(stored - part, 0)
            if entry.storage == nil then
                PowerProductions.finish(entry.point, entry.kWh, part)
            elseif part > 0 then
                entry.storage:setFillLevel(math.max(entry.kWh - part, 0), fillType)
                PowerLedger.recordFlow(entry.point:getOwnerFarmId(), "plant", entry.point.owningPlaceable, part)
            end
        end
    end
    return total
end

-- ----------------------------------------------------------
--  Selling what is stored
-- ----------------------------------------------------------
--- What may be sold of a pack: above both levels, and never what the grid charged.
local function getSellable(pack, settings)
    local kept = M.getCapacity(pack) * math.max(settings.sellLevel, settings.reserve) / 100
    return math.max(math.min(pack.charge - pack.bought, pack.charge - kept), 0)
end

--- Once an hour, for units at a 350 kW inverter that are set to it. At the map's price for electricity
--- without the difficulty, which is what the game pays for wind and sun. Returns the kWh.
function M.sellStored()
    local fillType = g_fillTypeManager:getFillTypeByIndex(g_fillTypeManager:getFillTypeIndexByName(M.FILL_TYPE_NAME))
    local price = fillType ~= nil and fillType.pricePerLiter or 0
    if g_server == nil or not (price > 0) then
        return 0
    end
    local isSettled, farms, total = false, {}, 0
    for unit in pairs(units) do
        local settings = unit.powerStorage.settings
        if settings ~= nil and settings.sellLevel > 0 and M.isLive(unit) and M.getIsSupplying(unit) and M.getIsAtSellingInverter(unit) then
            if not isSettled then
                isSettled = true
                M.flush()
                PowerGrid.settleAll()
            end
            local sold = 0
            forEachPack({unit}, function(pack)
                local amount = getSellable(pack, settings)
                if amount > EPSILON then
                    pack.throughput = pack.throughput + getWear(pack, amount, StorageCare.getWearFactor(unit.powerStorage.care))
                    StorageCare.addMoved(unit, amount)
                    pack.charge = pack.charge - amount
                    dropExcess(pack)
                    sold = sold + amount
                end
            end)
            if sold > 0 then
                local farmId = unit:getOwnerFarmId()
                PowerLedger.recordFlow(farmId, "sale", unit, 0, sold)
                farms[farmId], total = (farms[farmId] or 0) + sold, total + sold
                notify({unit})
            end
        end
    end
    for farmId, kWh in pairs(farms) do
        PowerLedger.addSold(farmId, kWh)
        g_currentMission:addMoney(kWh * price, farmId, MoneyType.PROPERTY_INCOME, true)
    end
    return total
end

function M:onHourChanged()
    M.invalidate()              -- should anything have moved unnoticed
    M.deliverProductions()
    PowerUsage.passHour()
    M.sellStored()
    if g_server ~= nil and StorageCare.isOn() and next(units) ~= nil then
        M.flush()
        PowerGrid.settleAll()
        StorageCare.passHour()
    elseif g_server ~= nil then
        for unit in pairs(units) do
            StorageCare.apply(unit)
        end
    end
    PowerProductions.writeLog()
end

-- ----------------------------------------------------------
--  Time
-- ----------------------------------------------------------
--- One day for these packs. A year always has twelve periods, however many days they have. heat: from missing upkeep.
function M.agePacks(slots, numSlots, daysPerPeriod, heat)
    local config = M.CONFIG
    local loss = config.CALENDAR_PER_YEAR * config.CALENDAR_FACTOR * (heat or 1) / (12 * math.max(daysPerPeriod or 1, 1))
    if not (loss > 0) then
        return false
    end
    for i = 1, numSlots do
        local pack = slots[i]
        if pack ~= nil then
            local isHigh = pack.charge > config.CALENDAR_HIGH_LEVEL * getFullCapacity(pack)
            pack.calendar = math.min(pack.calendar + loss / pack.life * (isHigh and config.CALENDAR_HIGH or 1), 1 - config.MIN_HEALTH)
            dropExcess(pack)
        end
    end
    return true
end

function M:onDayChanged()
    local mission = g_currentMission
    if g_server == nil or mission == nil then
        return
    end
    M.flush()
    PowerGrid.settleAll()
    local days = mission.environment ~= nil and mission.environment.daysPerPeriod or 1
    for unit in pairs(units) do
        if PlaceableBatteryStorage.isStorage(unit) and M.isLive(unit) and M.agePacks(unit.powerStorage.slots, unit.powerStorage.numSlots, days, StorageCare.getHeat(unit)) then
            StorageCare.apply(unit)
            unit.powerStorage.onChanged(unit)
        end
    end
    -- Loose, carried, on pallets and in transport forms, on a trailer or not
    for _, vehicle in ipairs(mission.vehicleSystem ~= nil and mission.vehicleSystem.vehicles or {}) do
        if BatteryPackHolder.getKind(vehicle) ~= nil and M.isLive(vehicle) and vehicle.propertyState == VehiclePropertyState.OWNED then
            BatteryPackHolder.age(vehicle, days)
        end
    end
end

local SETTINGS = {      -- with max: a number from min or 0, otherwise yes or no. isOwn: of each player, also on a client
    {key = "calendarAgeing#factor", name = "CALENDAR_FACTOR", max = 100},
    {key = "batteryWear#speed", name = "WEAR_SPEED", max = 10},
    {key = "upkeep#isOn", name = "UPKEEP"},
    {key = "upkeep#speed", name = "UPKEEP_SPEED", max = 10},
    {key = "windAndSolar#chargeStorage", name = "GENERATORS_CHARGE"},
    {key = "inverterRule#isOn", name = "INVERTER_RULE"},
    {key = "inverterRule#solarLimit", name = "SOLAR_LIMIT", max = 1e6},
    -- {key = "productions#chargeStorage", name = "PRODUCTIONS_CHARGE"},     -- with the choice in the production menu. In files from before it is ignored
    {key = "productions#log", name = "LOG_PRODUCTIONS"},
    {key = "enhancedPowerUsage#isOn", name = "ENHANCED_POWER"},
    {key = "rangeRing#minutes", name = "RING_MINUTES", min = 1, max = 60, isOwn = true},
    {key = "gridPrice#matchBaseGame", name = "MATCH_GAME_PRICE"},
    {key = "gridPrice#nightShare", name = "NIGHT_PRICE_SHARE", max = 1}
}

--- The settings file, new if there is none.
local function openSettings()
    if getUserProfileAppPath == nil then
        return nil
    end
    local folder = getUserProfileAppPath() .. "modSettings/"
    local path, file = folder .. "FS25_FarmPowerNetwork.xml", nil
    if fileExists(path) then
        file = loadXMLFile("powerStorageSettings", path)
    else
        createFolder(folder)
        file = createXMLFile("powerStorageSettings", path, "powerStorage")
    end
    return file ~= 0 and file or nil
end

--- In multiplayer those of the server count, a client only has its own. What is missing in the file is added with its default.
local function getIsRead(setting)
    return g_server ~= nil or setting.isOwn == true
end

function M.loadSettings()
    local file = openSettings()
    if file == nil then
        return
    end
    local isComplete = true
    for _, setting in ipairs(SETTINGS) do
        local key, name = "powerStorage." .. setting.key, setting.name
        if not getIsRead(setting) then
            -- comes from the server
        elseif setting.max == nil then
            local value = getXMLBool(file, key)
            if value == nil then
                setXMLBool(file, key, M.CONFIG[name])
                isComplete = false
            else
                M.CONFIG[name] = value
            end
        else
            local value = getXMLFloat(file, key)
            if value == nil then
                setXMLFloat(file, key, M.CONFIG[name])
                isComplete = false
            elseif value >= (setting.min or 0) and value <= setting.max then
                M.CONFIG[name] = value
            end
        end
    end
    if not isComplete then
        saveXMLFile(file)
    end
    delete(file)
end

--- One that was changed in the game, by its name in CONFIG.
function M.saveSetting(name)
    local file = openSettings()
    if file == nil then
        return
    end
    for _, setting in ipairs(SETTINGS) do
        if setting.name == name and getIsRead(setting) then
            local write = setting.max == nil and setXMLBool or setXMLFloat
            write(file, "powerStorage." .. setting.key, M.CONFIG[name])
        end
    end
    saveXMLFile(file)
    delete(file)
end

function M.reset()
    filling, nextMovedCheck = {}, 0
    units, inverters, networks, lost, takenOut = {}, {}, {}, 0, 0
end

--- Solid parts that need free space when it is set up from its pallet.
function M.loadBoxes(xmlFile, key)
    local boxes = {}
    xmlFile:iterate(key .. ".delivery.box", function(_, boxKey)
        table.insert(boxes, {min = xmlFile:getValue(boxKey .. "#min", nil, true), max = xmlFile:getValue(boxKey .. "#max", nil, true)})
    end)
    return boxes
end

-- ----------------------------------------------------------
--  Doors in front of the packs
-- ----------------------------------------------------------
function M.loadDoors(xmlFile, key, components, mappings)
    local doors = {}
    xmlFile:iterate(key .. ".door", function(_, doorKey)
        local node = xmlFile:getValue(doorKey .. "#node", nil, components, mappings)
        if node ~= nil then
            table.insert(doors, {node = node, closed = {getRotation(node)}, open = xmlFile:getValue(doorKey .. "#openRotation", "0 0 0", true),
                markerNode = node, markerOffset = xmlFile:getValue(doorKey .. "#markerOffset", "0 0 0", true), isOpen = false, time = 0})
        end
    end)
    return doors
end

local function showDoor(door)
    local t = door.time * door.time * (3 - 2 * door.time)
    setRotation(door.node, door.closed[1] + (door.open[1] - door.closed[1]) * t,
        door.closed[2] + (door.open[2] - door.closed[2]) * t, door.closed[3] + (door.open[3] - door.closed[3]) * t)
end

--- True while one of them is still on its way.
function M.moveDoors(doors, dt)
    local isBusy = false
    for _, door in ipairs(doors) do
        local target = door.isOpen and 1 or 0
        if door.time ~= target then
            local step = dt / DOOR_MS
            door.time = door.time < target and math.min(door.time + step, target) or math.max(door.time - step, target)
            showDoor(door)
            isBusy = isBusy or door.time ~= target
        end
    end
    return isBusy
end

function M.getDoorBits(doors)
    local bits = 0
    for i, door in ipairs(doors) do
        bits = bits + (door.isOpen and 2 ^ (i - 1) or 0)
    end
    return bits
end

function M.setDoorBits(doors, bits, isInstant)
    for i, door in ipairs(doors) do
        door.isOpen = math.floor(bits / 2 ^ (i - 1)) % 2 == 1
        if isInstant then
            door.time = door.isOpen and 1 or 0
            showDoor(door)
        end
    end
end

--- Can a hand get at this slot?
function M.getIsReachable(unit, slot)
    local entry = unit.powerStorage.packs[slot]
    local door = entry ~= nil and unit.powerStorage.doors[entry.door] or nil
    return entry ~= nil and (door == nil or door.isOpen) and M.getIsAccessible(unit)
end

-- ----------------------------------------------------------
--  Cables between packs, on cabinets, skids and their transport form
-- ----------------------------------------------------------
function M.loadCables(xmlFile, key, components, mappings)
    local list = {}
    xmlFile:iterate(key .. ".cables", function(_, cablesKey)
        local node = xmlFile:getValue(cablesKey .. "#node", nil, components, mappings)
        if node ~= nil then
            table.insert(list, {node = node, first = xmlFile:getValue(cablesKey .. "#first", 1), last = xmlFile:getValue(cablesKey .. "#last", 1)})
        end
    end)
    return list
end

--- They would hang in the air next to an empty slot.
function M.showCables(cables, slots)
    local isShown = true
    for i = cables.first, cables.last do
        isShown = isShown and slots[i] ~= nil
    end
    setVisibility(cables.node, isShown)
end
