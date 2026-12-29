-- ==========================================================
--  StorageCare
--  Upkeep of a cabinet or skid: air filter, coolant and balancing of the packs. A unit takes its state
--  along like its settings: back to the shop, on a trailer and in savegames.
--
--    clogging, fixed   air filter, 0 to 1. fixed is what blowing it out leaves, half of the dust, as in ADS
--    quality           of the filter: 1 to 3, LIZARD, ORIGINAL, PREMIUM
--    hasFilter         false while it is taken out: as bad as a clogged one
--    level             coolant, 0 to 1. The unit works without it, but its packs wear much faster
--    age               of the coolant: 1 is the time to change it. Topping up makes it a little younger
--    grade             how fast it ages, by its quality
--    months, cycles    since the packs were balanced
--
--  * Everything moves once an hour, nothing in between. Months are those of the game, so it takes the same
--    number of months however many days they have.
--  * Heat makes the packs wear faster (getWearFactor), from use and with time, each once: clogged filter 2,
--    coolant low or old or both 2.5, long out of balance 2, all together never more than 3. Below LEVEL_WORST
--    it goes on: 4 without any coolant, whatever else is due. It starts gradually and always after the warning. A unit that is off only ages as usual. A clogged filter also
--    makes the coolant age up to 1.5 times as fast. With CONFIG.UPKEEP cared-for packs last twice the cycles.
--  * Unbalanced packs also hold up to 10 % less until they are balanced. No charge is lost for that.
--  * Heat (getTemperature) only decides how much coolant is lost: 5 % a year, up to three times that.
--    By itself it never falls below LOSS_FLOOR.
-- ==========================================================

StorageCare = {}
local M = StorageCare

M.MONTHS_FILTER, M.CYCLES_FILTER = 0.025, 0.015     -- dust per month, and per full cycle
M.FILTER_DUE, M.FILTER_WEAR = 0.5, 0.6              -- warning, and where wear starts to rise
M.FILTER_TIERS = {1 / 0.7, 1, 0.5 / 0.7}            -- LIZARD, ORIGINAL, PREMIUM as in ADS
M.TIER_NAMES = {"LIZARD", "ORIGINAL", "PREMIUM"}
M.COOLANT_TYPES = {ADS_COOLANT_LIZARD = 1.05, ADS_COOLANT_ORIGINAL = 1, ADS_COOLANT_PREMIUM = 0.9}
M.COOLANT_MONTHS = 24
M.COOLANT_HEAT = 0.5                                -- a clogged filter makes it age this much faster
M.COOLANT_LOSS = 0.05                               -- a year
M.LEVEL_DUE, M.LEVEL_WEAR, M.LEVEL_WORST = 0.85, 0.8, 0.4
M.LOSS_FLOOR, M.MIN_LEVEL = 0.2, 0.05
M.AGE_DUE, M.AGE_WEAR, M.AGE_WORST = 21 / 24, 1, 30 / 24
M.WEAR_FILTER, M.WEAR_COOLANT, M.WEAR_BALANCE, M.WEAR_MAX = 1, 1.5, 1, 3
M.WEAR_DRY, M.WEAR_MAX_DRY = 1.5, 4                 -- on top without any coolant, and the most then
M.BALANCE_MONTHS, M.BALANCE_CYCLES, M.BALANCE_DUE, M.BALANCE_LOSS = 12, 30, 0.9, 0.1
M.PAID_SERVICE = false                              -- see getService
M.BALANCE_PRICE = 25                                -- for each pack, paid service
M.LITERS_SKID = 150
M.LITERS_CABINET = 30                               -- one large canister
M.LITERS_SMALL = 10                                 -- the cabinet with BP-15 packs
M.CABINET_SLOTS = 8                                 -- up to this it is a cabinet: small filter, LITERS_CABINET
M.FINE, M.DUE, M.OVERDUE = 0, 1, 2

local STATUS_TEXTS = {[0] = "psa_care_fine", "psa_care_due", "psa_care_overdue"}
local HOURS_A_DAY = 24
local LINE_LENGTH = 36      -- letters of label and value that fit into a line of the info box, also in tests/check_mod.py

local told = {}         -- unit = status that was already told

function M.isOn()
    return PowerStorage.CONFIG.UPKEEP
end

function M.new()
    return {clogging = 0, fixed = 0, quality = 2, hasFilter = true, level = 1, age = 0, grade = 1, months = 0, cycles = 0,
        moved = 0, load = 0}
end

local FIELDS = {"clogging", "fixed", "quality", "hasFilter", "level", "age", "grade", "months", "cycles"}

function M.copy(from, to)
    if from ~= nil and to ~= nil then
        for _, name in ipairs(FIELDS) do
            to[name] = from[name]
        end
        to.moved, to.load = 0, 0
    end
end

local function clamp01(value)
    return math.min(math.max(value, 0), 1)
end

-- ----------------------------------------------------------
--  Rules
-- ----------------------------------------------------------
--- storage: .powerStorage of the unit.
function M.getLiters(storage)
    if storage.numSlots > M.CABINET_SLOTS then
        return M.LITERS_SKID
    end
    return storage.packKind == PowerStorage.PACK_KINDS.BP15 and M.LITERS_SMALL or M.LITERS_CABINET
end

--- Size of the filter as ADS sells it.
function M.getFilterSize(numSlots)
    return numSlots <= M.CABINET_SLOTS and "S" or "M"
end

--- 0 clean enough, 1 clogged.
local function getFilterEffect(care)
    return care.hasFilter and clamp01((care.clogging - M.FILTER_WEAR) / (1 - M.FILTER_WEAR)) or 1
end

local function getLevelEffect(care)
    return clamp01((M.LEVEL_WEAR - care.level) / (M.LEVEL_WEAR - M.LEVEL_WORST))
end

--- From LEVEL_WORST down to nothing.
local function getDryEffect(care)
    return clamp01((M.LEVEL_WORST - care.level) / M.LEVEL_WORST)
end

local function getAgeEffect(care)
    return clamp01((care.age - M.AGE_WEAR) / (M.AGE_WORST - M.AGE_WEAR))
end

local function getBalanceProgress(care)
    return math.max(care.months / M.BALANCE_MONTHS, care.cycles / M.BALANCE_CYCLES)
end

--- Full at one and a half times the interval.
local function getBalanceEffect(care)
    return clamp01((getBalanceProgress(care) - 1) / 0.5)
end

--- Times as much wear per kWh, and per month, as with everything in order.
function M.getWearFactor(care)
    if care == nil or not M.isOn() then
        return 1
    end
    local dry = getDryEffect(care)
    return math.min(1 + M.WEAR_FILTER * getFilterEffect(care) + M.WEAR_BALANCE * getBalanceEffect(care)
        + M.WEAR_COOLANT * math.min(getLevelEffect(care) + getAgeEffect(care), 1) + M.WEAR_DRY * dry,
        M.WEAR_MAX + (M.WEAR_MAX_DRY - M.WEAR_MAX) * dry)
end

--- Of the packs. load: share of the capacity that was moved in the last hour.
function M.getTemperature(care, air, load)
    return air + 6 + 14 * clamp01(load / 0.25) + 8 * getFilterEffect(care) + 12 * getLevelEffect(care)
end

--- 1 to 3, cold makes no difference.
function M.getLossFactor(temperature)
    return 1 + 2 * clamp01((temperature - 30) / 25)
end

--- For the ageing with time: nothing gets hot in a unit that is off.
function M.getHeat(unit)
    local settings = unit.powerStorage.settings
    return settings ~= nil and settings.isOff and 1 or M.getWearFactor(unit.powerStorage.care)
end

--- Share of the capacity that is not usable until the packs are balanced.
function M.getImbalance(care)
    return care ~= nil and M.isOn() and M.BALANCE_LOSS * clamp01(getBalanceProgress(care) - 1) or 0
end

--- Status of filter, coolant and balancing, and what is wrong (names of texts).
function M.getStatus(care)
    local function rate(value, due, overdue)
        return value >= overdue and M.OVERDUE or value >= due and M.DUE or M.FINE
    end
    local filter = care.hasFilter and rate(care.clogging, M.FILTER_DUE, M.FILTER_WEAR) or M.OVERDUE
    local level, age = rate(-care.level, -M.LEVEL_DUE, -M.LEVEL_WEAR), rate(care.age, M.AGE_DUE, M.AGE_WEAR)
    local balance = rate(getBalanceProgress(care), M.BALANCE_DUE, 1)
    local causes = {}
    if level > M.FINE then
        table.insert(causes, care.level <= M.MIN_LEVEL and "psa_care_noCoolant" or "psa_care_coolantLow")
    end
    if age > M.FINE and care.level > M.MIN_LEVEL then
        table.insert(causes, "psa_care_coolantOld")
    end
    if filter > M.FINE then
        table.insert(causes, care.hasFilter and "psa_care_filterClogged" or "psa_care_filterMissing")
    end
    if balance > M.FINE then
        table.insert(causes, "psa_care_unbalanced")
    end
    return filter, math.max(level, age), balance, causes
end

--- An hour for one unit. months: part of a month that has passed. capacity: of its packs when new. air: outdoors, in degrees.
function M.pass(care, months, capacity, air)
    local speed = PowerStorage.CONFIG.UPKEEP_SPEED
    care.load = capacity > 0 and care.moved / capacity or 0
    local cycles = care.load / 2 * speed
    care.moved = 0
    if months <= 0 then
        return
    end
    if care.hasFilter then
        local hours = months * speed
        local isRunning = not care.isResting
        local dust = ((isRunning and hours or 0) * M.MONTHS_FILTER + cycles * M.CYCLES_FILTER) * (M.FILTER_TIERS[care.quality] or 1)
        care.clogging = math.min(care.clogging + dust, 1)
        care.fixed = math.min(care.fixed + dust / 2, care.clogging)
    end
    care.months, care.cycles = math.min(care.months + months * speed, 1000), math.min(care.cycles + cycles, 10000)
    if care.level > 0 then
        local heat = care.isResting and 1 or 1 + M.COOLANT_HEAT * getFilterEffect(care)
        care.age = math.min(care.age + months * speed * care.grade * heat / M.COOLANT_MONTHS, 2)
        if care.level > M.LOSS_FLOOR then
            local loss = M.COOLANT_LOSS / 12 * months * speed * M.getLossFactor(M.getTemperature(care, air, care.load))
            care.level = math.max(care.level - loss, M.LOSS_FLOOR)
        end
    end
end

-- ----------------------------------------------------------
--  Units
-- ----------------------------------------------------------
function M.get(unit)
    return unit ~= nil and unit.powerStorage ~= nil and unit.powerStorage.care or nil
end

local function countPacks(unit)
    local num = 0
    for i = 1, unit.powerStorage.numSlots do
        num = num + (unit.powerStorage.slots[i] ~= nil and 1 or 0)
    end
    return num
end

--- Packs in the unit hold less while they are out of balance, and as much as the weakest behind the same door.
--- Loose ones never have this.
function M.apply(unit)
    local care = M.get(unit)
    local imbalance = M.getImbalance(care)
    for i = 1, unit.powerStorage.numSlots do
        local pack = unit.powerStorage.slots[i]
        if pack ~= nil then
            pack.imbalance = imbalance
        end
    end
    PowerStorage.applyLimits(unit.powerStorage.slots, unit.powerStorage.numSlots, unit.powerStorage.packs)
end

--- After any change that was not made by time. isInstant: all clients have to know now.
local function changed(unit)
    M.apply(unit)
    if unit.powerStorage.onSettings ~= nil then
        unit.powerStorage.onSettings(unit)
    end
    M.tell(unit)
end

--- What went in or out, for dust and heat.
function M.addMoved(unit, kWh)
    local care = M.get(unit)
    if care ~= nil then
        care.moved = care.moved + kWh
    end
end

local function getAir()
    local environment = g_currentMission.environment
    local weather = environment ~= nil and environment.weather or nil
    local air = weather ~= nil and weather.getCurrentTemperature ~= nil and weather:getCurrentTemperature() or nil
    return tonumber(air) or 15
end

--- Server, once an hour, after what ran until now is settled.
function M.passHour()
    if g_server == nil or not M.isOn() or next(PowerStorage.getUnits()) == nil then
        return
    end
    local environment = g_currentMission.environment
    local months = 1 / (HOURS_A_DAY * math.max(environment ~= nil and environment.daysPerPeriod or 1, 1))
    local air = getAir()
    for unit in pairs(PowerStorage.getUnits()) do
        local care = M.get(unit)
        if care ~= nil and PowerStorage.isLive(unit) then
            care.isResting = unit.powerStorage.settings ~= nil and unit.powerStorage.settings.isOff
            M.pass(care, months, countPacks(unit) * unit.powerStorage.packKind.kWh, air)
            M.apply(unit)
            unit.powerStorage.onChanged(unit)
            M.tell(unit)
        end
    end
end

--- A note to the farm when something becomes due. On the computer of each player, from the state it has.
function M.tell(unit, isSilent)
    local care = M.get(unit)
    if g_dedicatedServer ~= nil or care == nil or not M.isOn() then
        return
    end
    local filter, coolant, balance, causes = M.getStatus(care)
    local status, before = {filter, coolant, balance}, told[unit]
    told[unit] = status
    if before == nil or isSilent or g_currentMission == nil or g_currentMission.addIngameNotification == nil
        or g_currentMission:getFarmId() ~= unit:getOwnerFarmId() then
        return
    end
    for i = 1, 3 do
        if status[i] > before[i] then
            g_currentMission:addIngameNotification(status[i] == M.OVERDUE and FSBaseMission.INGAME_NOTIFICATION_CRITICAL or FSBaseMission.INGAME_NOTIFICATION_INFO,
                string.format("%s: %s", unit:getName(), M.getCauseText(causes)))
            return
        end
    end
end

function M.forget(unit)
    told[unit] = nil
end

function M.reset()
    told = {}
end

-- ----------------------------------------------------------
--  What is done to a unit, server
-- ----------------------------------------------------------
--- Coolant in. Returns the litres that fitted.
function M.addCoolant(unit, liters, grade)
    local care, capacity = M.get(unit), M.getLiters(unit.powerStorage)
    local added = math.min(liters, (1 - care.level) * capacity)
    if not (added > 0) then
        return 0
    end
    local old, new = care.level * capacity, care.level * capacity + added
    care.age, care.grade = care.age * old / new, (care.grade * old + grade * added) / new
    care.level = math.min(new / capacity, 1)
    if care.level > 1 - 1e-6 then
        care.level = 1
    end
    changed(unit)
    return added
end

--- liters nil: all of it. Returns what came out.
function M.drainCoolant(unit, liters)
    local care, capacity = M.get(unit), M.getLiters(unit.powerStorage)
    local out = math.min(liters or math.huge, care.level * capacity)
    if not (out > 0) then
        return 0
    end
    care.level = liters == nil and 0 or math.max(care.level - out / capacity, 0)
    changed(unit)
    return out
end

--- As ADS keeps a loose filter. Nil when there is none.
function M.getFilter(unit)
    local care = M.get(unit)
    if care == nil or not care.hasFilter then
        return nil
    end
    return {targetId = "airFilter", grade = M.getFilterSize(unit.powerStorage.numSlots), quality = M.TIER_NAMES[care.quality],
        clogging = care.clogging, permanentClogging = care.fixed}
end

--- state: nil takes it out.
function M.setFilter(unit, state)
    local care = M.get(unit)
    care.hasFilter = state ~= nil
    care.clogging, care.fixed = 0, 0
    if state ~= nil then
        care.quality = 2
        for i, name in ipairs(M.TIER_NAMES) do
            care.quality = state.quality == name and i or care.quality
        end
        care.clogging = clamp01(tonumber(state.clogging) or 0)
        care.fixed = math.min(clamp01(tonumber(state.permanentClogging) or care.clogging), care.clogging)
    end
    changed(unit)
end

function M.balance(unit)
    local care = M.get(unit)
    care.months, care.cycles = 0, 0
    changed(unit)
end

--- Is there anything to balance?
function M.getCanBalance(unit)
    local care = M.get(unit)
    return care ~= nil and getBalanceProgress(care) > 0.02 and countPacks(unit) > 0
end

-- The paid service, off since 0.1.0.28 (M.PAID_SERVICE): players do it themselves. It may come back for units with a
-- mobile workbench nearby.
--- What the workshop would do at the unit and its price: only what has been used up noticeably.
function M.getService(unit)
    local care, maintenance = M.get(unit), PowerStorage.getAds("ADS_Maintenance")
    local result = {price = 0}
    if care == nil or maintenance == nil then
        return result
    end
    local liters = M.getLiters(unit.powerStorage)
    if not care.hasFilter or care.clogging > 0.1 then
        result.filter = maintenance.getGradedConsumablePrice("airFilter", M.getFilterSize(unit.powerStorage.numSlots), "ORIGINAL") or 0
    end
    local perLiter = maintenance.getFluidPricePerLiter("coolant", "ORIGINAL") or 0
    if care.age >= M.AGE_DUE then
        result.coolant, result.isChange = liters * perLiter, true
    elseif care.level < 0.98 then
        result.coolant = liters * (1 - care.level) * perLiter
    end
    if M.getCanBalance(unit) then
        result.balance = countPacks(unit) * M.BALANCE_PRICE
    end
    result.price = math.floor((result.filter or 0) + (result.coolant or 0) + (result.balance or 0) + 0.5)
    result.isNeeded = (result.filter or result.coolant or result.balance) ~= nil
    return result
end

--- Everything at once, paid by the farm of the unit.
function M.serviceServer(unit)
    local service = M.getService(unit)
    if g_server == nil or not M.PAID_SERVICE or not service.isNeeded then
        return false
    end
    local farmId = unit:getOwnerFarmId()
    if g_currentMission:getMoney(farmId) < service.price then
        return false
    end
    if service.filter ~= nil then
        M.setFilter(unit, {quality = "ORIGINAL", clogging = 0, permanentClogging = 0})
    end
    if service.isChange then
        M.drainCoolant(unit)
    end
    if service.coolant ~= nil then
        M.addCoolant(unit, math.huge, M.COOLANT_TYPES.ADS_COOLANT_ORIGINAL)
    end
    if service.balance ~= nil then
        M.balance(unit)
    end
    g_currentMission:addMoney(-service.price, farmId, MoneyType.PROPERTY_MAINTENANCE, true, true)
    return true
end

-- ----------------------------------------------------------
--  Texts
-- ----------------------------------------------------------
function M.getCauseText(causes)
    local parts = {}
    for _, name in ipairs(causes) do
        table.insert(parts, g_i18n:getText(name))
    end
    return table.concat(parts, ", ")
end

--- In letters, not in bytes.
local function getLength(text)
    return select(2, text:gsub("[^\128-\191]", ""))
end

--- Without numbers. Those are at the open unit (StorageService.lua).
function M.addInfoLines(add, care)
    if care == nil or not M.isOn() then
        return
    end
    local filter, coolant, balance, causes = M.getStatus(care)
    add(g_i18n:getText("psa_care_filter"), g_i18n:getText(STATUS_TEXTS[filter]))
    add(g_i18n:getText("psa_care_coolant"), g_i18n:getText(STATUS_TEXTS[coolant]))
    add(g_i18n:getText("psa_care_balancing"), g_i18n:getText(STATUS_TEXTS[balance]))
    if #causes > 0 then
        local label, text = g_i18n:getText(M.getWearFactor(care) > 1.005 and "psa_care_wearHigher" or "psa_care_attention"), M.getCauseText(causes)
        if getLength(label .. text) > LINE_LENGTH then      -- the lines above say what else is due
            text = g_i18n:getText(causes[1])
        end
        add(label, text)
    end
end

--- One line for the screen of the skid, nil when all is fine. Its letters are the game's 3D font, which has only A to Z:
--  no accents, Cyrillic or Korean. That is why it has texts of its own (psa_screen_), in plain letters.
function M.getScreenText(care)
    if care == nil or not M.isOn() then
        return nil
    end
    local _, _, _, causes = M.getStatus(care)
    return causes[1] ~= nil and g_i18n:getText((causes[1]:gsub("^psa_care_", "psa_screen_"))) or nil
end

-- ----------------------------------------------------------
--  Savegame and network
-- ----------------------------------------------------------
function M.registerSavegamePaths(schema, basePath)
    local key = basePath .. ".upkeep"
    schema:register(XMLValueType.FLOAT, key .. "#clogging", "Air filter, 0 to 1")
    schema:register(XMLValueType.FLOAT, key .. "#fixed", "What stays in it after cleaning")
    schema:register(XMLValueType.INT, key .. "#quality", "Of the air filter, 1 to 3")
    schema:register(XMLValueType.BOOL, key .. "#hasFilter", "Air filter is in")
    schema:register(XMLValueType.FLOAT, key .. "#level", "Coolant, 0 to 1")
    schema:register(XMLValueType.FLOAT, key .. "#age", "Of the coolant, 1 is due")
    schema:register(XMLValueType.FLOAT, key .. "#grade", "How fast the coolant ages")
    schema:register(XMLValueType.FLOAT, key .. "#months", "Since the packs were balanced")
    schema:register(XMLValueType.FLOAT, key .. "#cycles", "Since the packs were balanced")
end

function M.save(care, xmlFile, key)
    for _, name in ipairs(FIELDS) do
        xmlFile:setValue(key .. ".upkeep#" .. name, care[name])
    end
end

--- What is missing stays as in a new unit: savegames from before the upkeep.
function M.load(care, xmlFile, key)
    local function number(name, low, high)
        local value = xmlFile:getValue(key .. ".upkeep#" .. name)
        if type(value) == "number" and value == value then
            care[name] = math.min(math.max(value, low), high)
        end
    end
    number("clogging", 0, 1)
    number("fixed", 0, care.clogging)
    number("quality", 1, 3)
    number("level", 0, 1)
    number("age", 0, 2)
    number("grade", 0.5, 2)
    number("months", 0, 1000)
    number("cycles", 0, 10000)
    care.hasFilter = xmlFile:getValue(key .. ".upkeep#hasFilter", true)
end

local STEPS = {     -- name, bits, largest value
    {"clogging", 8, 1}, {"fixed", 8, 1}, {"level", 12, 1}, {"age", 9, 2}, {"months", 9, 48}, {"cycles", 9, 120}
}

function M.write(care, streamId)
    streamWriteBool(streamId, PowerStorage.CONFIG.UPKEEP)
    streamWriteBool(streamId, care.hasFilter)
    streamWriteUIntN(streamId, care.quality, 2)
    for _, step in ipairs(STEPS) do
        local most = 2 ^ step[2] - 1
        streamWriteUIntN(streamId, math.floor(math.min(care[step[1]] / step[3], 1) * most + 0.5), step[2])
    end
end

--- unit: nil for a transport form.
function M.read(care, streamId, unit, isSilent)
    PowerStorage.CONFIG.UPKEEP = streamReadBool(streamId)       -- the server's
    care.hasFilter = streamReadBool(streamId)
    care.quality = streamReadUIntN(streamId, 2)
    for _, step in ipairs(STEPS) do
        care[step[1]] = streamReadUIntN(streamId, step[2]) / (2 ^ step[2] - 1) * step[3]
    end
    if unit ~= nil then
        M.apply(unit)
        M.tell(unit, isSilent)
    end
end
