-- ==========================================================
--  PowerLedger
--  How many kWh went into the farm's storage, out of it and were sold: in the last full hour, today, yesterday
--  and this month. Totals for the power monitor and per-site readings for the shop.
--
--  * In: what charged storage, from wind, sun and productions and from the grid. Out: what storage gave to ADS
--    equipment, charging stations, water pumps and productions. Sold: everything that was sold, out of storage
--    or straight from where it was made. The shop also shows generated energy lost for lack of a selling inverter.
--  * Out is what left the batteries. Each consumer's row has what arrived there. What was lost on the way from storage at
--    another inverter is a row of its own for that consumer, of the kind "transmission". Together they are the total.
--  * The game books most of it at the full hour, for the hour that has just ended. So an hour is only closed
--    in the frame after it, and what comes at midnight still belongs to the day before.
--  * Only the server counts, with or without a monitor. The monitor event still carries only the totals.
--    The shop reads the details separately. Both are kept in FS25_FarmPowerNetwork.xml in the savegame.
-- ==========================================================

PowerLedger = {}
local M = PowerLedger

local HOURS_PER_DAY, PERIODS_PER_YEAR = 24, 12
-- sources: the part of stored that did not come from the grid
local FIELDS = {"stored", "sources", "used", "sold"}
local SPANS = {"hour", "last", "today", "yesterday", "month"}
local ACTIVE_SPANS = {"hour", "today", "month"}
local FLOW_FIELDS = {"stored", "sold", "lost", "used"}
local KINDS = {solar = true, wind = true, plant = true, grid = true, sale = true, ads = true, charger = true,
    pump = true, irrigation = true, production = true, transmission = true}
-- What a reading holds, in the order in which it is sent
local VALUES = {"charge", "level", "inKW", "outKW", "soldKW"}
M.PERIODS = {"today", "yesterday", "month"}
M.SUMS = {"stored", "used", "sold"}

local books = {}                -- by farm, then by span
local clock = nil               -- the hour, day and month the books are at
local readings = {}             -- by farm, on clients from the server
local sites = setmetatable({}, {__mode = "k"})     -- no object references retained by historical rows

local function newSpan()
    local sums = {}
    for _, field in ipairs(FIELDS) do
        sums[field] = 0
    end
    return {sums = sums, flows = {}, partial = false}
end

local EMPTY_SPAN = newSpan()

local function getBook(farmId)
    local book = books[farmId]
    if book == nil then
        book = {}
        for _, span in ipairs(SPANS) do
            book[span] = newSpan()
        end
        books[farmId] = book
    end
    return book
end

local function canRecord(farmId)
    return g_server ~= nil and farmId ~= nil and farmId > 0 and farmId ~= FarmManager.SPECTATOR_FARM_ID
end

local function add(farmId, field, kWh)
    if not canRecord(farmId) or not (kWh > 0 and kWh < math.huge) then
        return
    end
    local book = getBook(farmId)
    for _, span in ipairs(ACTIVE_SPANS) do
        local sums = book[span].sums
        sums[field] = sums[field] + kWh
    end
end

function M.addStored(farmId, kWh, isFromGrid)
    add(farmId, "stored", kWh)
    if not isFromGrid then
        add(farmId, "sources", kWh)
    end
end

function M.addUsed(farmId, kWh)
    add(farmId, "used", kWh)
end

function M.addSold(farmId, kWh)
    add(farmId, "sold", kWh)
end

-- ----------------------------------------------------------
--  Sources and destinations
-- ----------------------------------------------------------
--- Use the same identity for live sites and saved readings. Some ADS accessories are attached to
--- another object and have no savegame ID of their own. Keep their first position for this session.
function M.getSiteKey(kind, object)
    if object == nil then
        return kind
    end
    local site = sites[object]
    if site == nil or site.uniqueId ~= object.uniqueId then
        local id = object.uniqueId
        if id == nil and object.rootNode ~= nil and object.rootNode ~= 0 then
            local x, y, z = getWorldTranslation(object.rootNode)
            id = string.format("@%.2f,%.2f,%.2f", x, y, z)
        end
        site = {uniqueId = object.uniqueId, id = tostring(id or "")}
        sites[object] = site
    end
    if site[kind] == nil then
        site[kind] = kind .. ":" .. site.id
    end
    return site[kind]
end

local function amount(kWh)
    return kWh ~= nil and kWh > 0 and kWh < math.huge and kWh or 0
end

--- Attribute a transfer already counted in the totals. At a shared battery the storage code
--- counts one transfer while its callers know the share of each source or destination.
function M.recordFlow(farmId, kind, object, stored, sold, lost, used)
    if not canRecord(farmId) or not KINDS[kind] then
        return
    end
    stored, sold, lost, used = amount(stored), amount(sold), amount(lost), amount(used)
    if stored + sold + lost + used == 0 then
        return
    end
    local book, key = getBook(farmId), M.getSiteKey(kind, object)
    local name
    for _, span in ipairs(ACTIVE_SPANS) do
        local flows = book[span].flows
        local row = flows[key]
        if row == nil then
            if name == nil then
                local label = object ~= nil and (object.getName ~= nil and object:getName() or object.name)
                name = type(label) == "string" and label or ""
            end
            row = {key = key, kind = kind, name = name, stored = 0, sold = 0, lost = 0, used = 0}
            flows[key] = row
        end
        row.stored, row.sold = row.stored + stored, row.sold + sold
        row.lost, row.used = row.lost + lost, row.used + used
    end
end

--- What a consumer got from storage, and what was lost on the way to it.
function M.recordUse(farmId, kind, object, delivered, lost)
    M.recordFlow(farmId, kind, object, 0, 0, 0, delivered)
    M.recordFlow(farmId, "transmission", object, 0, 0, 0, lost)
end

--- Read-only. Older saves can have totals from before detailed readings were available.
function M.getDetails(farmId, span)
    PowerUsage.drawOpen()
    local book = books[farmId]
    local period = book ~= nil and book[span] or EMPTY_SPAN
    return period.flows, period.partial, period.sums
end

-- ----------------------------------------------------------
--  Hours, days, months
-- ----------------------------------------------------------
local function getClock()
    local environment = g_currentMission ~= nil and g_currentMission.environment or nil
    if environment == nil then
        return nil
    end
    local day = environment.currentMonotonicDay or environment.currentDay or 0
    return {hour = day * HOURS_PER_DAY + (environment.currentHour or 0), day = day,
        period = (environment.currentYear or 0) * PERIODS_PER_YEAR + (environment.currentPeriod or 0)}
end

--- Every frame, on the server: closes the hour, the day and the month when a new one has begun.
function M.update()
    local now = g_server ~= nil and getClock() or nil
    if now == nil or clock ~= nil and now.hour == clock.hour and now.period == clock.period then
        return
    end
    -- What ran until now ran in the hour that has ended.
    PowerUsage.drawOpen()
    local before = clock
    clock = now
    if before == nil or next(books) == nil then
        return
    end
    PowerStorage.flush()
    PowerGrid.settleAll()
    local hours = math.max(now.hour - before.hour, 1)       -- more than one only when time jumps
    for _, book in pairs(books) do
        book.last = book.hour
        if hours > 1 then
            for field, kWh in pairs(book.last.sums) do
                book.last.sums[field] = kWh / hours
            end
            for _, row in pairs(book.last.flows) do
                for _, field in ipairs(FLOW_FIELDS) do
                    row[field] = row[field] / hours
                end
            end
        end
        book.hour = newSpan()
        if now.day ~= before.day then
            book.yesterday = now.day == before.day + 1 and book.today or newSpan()
            book.today = newSpan()
        end
        if now.period ~= before.period then
            book.month = newSpan()
        end
    end
end

-- ----------------------------------------------------------
--  Readings
-- ----------------------------------------------------------
--- Tenths, as on the screen. More does not have to be sent.
local function getIsSame(a, b)
    if a == nil or b == nil then
        return false
    end
    local function isSame(x, y)
        return math.floor(x * 10 + 0.5) == math.floor(y * 10 + 0.5)
    end
    for _, name in ipairs(VALUES) do
        if not isSame(a[name], b[name]) then
            return false
        end
    end
    for _, period in ipairs(M.PERIODS) do
        for _, sum in ipairs(M.SUMS) do
            if not isSame(a[period][sum], b[period][sum]) then
                return false
            end
        end
    end
    return true
end

--- Wind, sun and productions deliver once an hour: their power is that of the last full hour. The same goes for sales, and for
--- what productions and greenhouses take.
--- The grid, ADS equipment and charging stations are shown as they run now. Out is what the batteries give, losses included.
local function read(farmId, gridKW, usedKW)
    local book = getBook(farmId)
    local charge, capacity = PowerStorage.getListTotals(PowerStorage.getFarmUnits(farmId))
    local reading = {charge = charge, level = capacity > 0 and charge / capacity * 100 or 0,
        inKW = book.last.sums.sources + (gridKW[farmId] or 0),
        outKW = (usedKW[farmId] or 0) + StorageChargingStation.getStorageKW(farmId) + PowerUsage.getKW(farmId),
        soldKW = book.last.sums.sold}
    for _, period in ipairs(M.PERIODS) do
        reading[period] = {}
        for _, sum in ipairs(M.SUMS) do
            reading[period][sum] = book[period].sums[sum]
        end
    end
    return reading
end

--- Server: works out the readings of these farms ({[farmId] = true}) and sends what has changed.
function M.refresh(farms)
    if g_server == nil or next(farms) == nil then
        return
    end
    PowerGrid.settleAll()
    local gridKW = PowerGrid.getChargingKW()
    local _, usedKW = PowerGrid.getStorageKW()
    for farmId in pairs(farms) do
        local reading = read(farmId, gridKW, usedKW)
        local isSame = getIsSame(reading, readings[farmId])
        readings[farmId] = reading
        if not isSame then
            g_server:broadcastEvent(PowerLedgerEvent.new(farmId, reading))
        end
    end
end

--- Nil until there is one.
function M.getReading(farmId)
    return readings[farmId]
end

--- For whoever joins.
function M.synchronize(connection)
    for farmId, reading in pairs(readings) do
        connection:sendEvent(PowerLedgerEvent.new(farmId, reading))
    end
end

function M.reset()
    books, clock, readings = {}, nil, {}
    sites = setmetatable({}, {__mode = "k"})
end

-- ----------------------------------------------------------
--  Savegame, with the file of PowerWaste.lua
-- ----------------------------------------------------------
local KEY = "powerStorage.ledger"

local function saveSpan(file, key, period)
    for _, field in ipairs(FIELDS) do
        setXMLFloat(file, key .. "#" .. field, period.sums[field])
    end
    setXMLInt(file, key .. "#complete", period.partial and 0 or 1)
    local i = 0
    for _, row in pairs(period.flows) do
        local path = string.format("%s.flow(%d)", key, i)
        setXMLString(file, path .. "#key", row.key)
        setXMLString(file, path .. "#kind", row.kind)
        setXMLString(file, path .. "#name", row.name)
        for _, field in ipairs(FLOW_FIELDS) do
            setXMLFloat(file, path .. "#" .. field, row[field])
        end
        i = i + 1
    end
end

local function loadSpan(file, key, period)
    for _, field in ipairs(FIELDS) do
        period.sums[field] = amount(getXMLFloat(file, key .. "#" .. field))
    end
    period.partial = getXMLInt(file, key .. "#complete") ~= 1
    local i = 0
    while hasXMLProperty(file, string.format("%s.flow(%d)", key, i)) do
        local path = string.format("%s.flow(%d)", key, i)
        local id, kind = getXMLString(file, path .. "#key"), getXMLString(file, path .. "#kind")
        if id ~= nil and KINDS[kind] and period.flows[id] == nil then
            local row = {key = id, kind = kind, name = getXMLString(file, path .. "#name") or ""}
            for _, field in ipairs(FLOW_FIELDS) do
                row[field] = amount(getXMLFloat(file, path .. "#" .. field))
            end
            period.flows[id] = row
        else
            period.partial = true
        end
        i = i + 1
    end
end

function M.save(file)
    if clock == nil then
        return
    end
    for name, value in pairs(clock) do
        setXMLInt(file, KEY .. "#" .. name, value)
    end
    local i = 0
    for farmId, book in pairs(books) do
        local key = string.format("%s.farm(%d)", KEY, i)
        setXMLInt(file, key .. "#farmId", farmId)
        for _, span in ipairs(SPANS) do
            saveSpan(file, key .. "." .. span, book[span])
        end
        i = i + 1
    end
end

--- Time that has passed since is made up for by the next update.
function M.load(file)
    local saved = {hour = getXMLInt(file, KEY .. "#hour"), day = getXMLInt(file, KEY .. "#day"), period = getXMLInt(file, KEY .. "#period")}
    if saved.hour == nil or saved.day == nil or saved.period == nil then
        return
    end
    clock = saved
    local i = 0
    while hasXMLProperty(file, string.format("%s.farm(%d)", KEY, i)) do
        local key = string.format("%s.farm(%d)", KEY, i)
        local farmId = getXMLInt(file, key .. "#farmId")
        if farmId ~= nil and farmId > 0 then
            local book = getBook(farmId)
            for _, span in ipairs(SPANS) do
                loadSpan(file, key .. "." .. span, book[span])
            end
        end
        i = i + 1
    end
end

-- ----------------------------------------------------------
--  Network event: the reading of a farm
-- ----------------------------------------------------------
PowerLedgerEvent = {}
local PowerLedgerEvent_mt = Class(PowerLedgerEvent, Event)
InitEventClass(PowerLedgerEvent, "PowerLedgerEvent")

function PowerLedgerEvent.emptyNew()
    return Event.new(PowerLedgerEvent_mt)
end

function PowerLedgerEvent.new(farmId, reading)
    local self = PowerLedgerEvent.emptyNew()
    self.farmId, self.reading = farmId, reading
    return self
end

function PowerLedgerEvent:writeStream(streamId, connection)
    streamWriteUIntN(streamId, self.farmId, FarmManager.FARM_ID_SEND_NUM_BITS)
    for _, name in ipairs(VALUES) do
        streamWriteFloat32(streamId, self.reading[name])
    end
    for _, period in ipairs(M.PERIODS) do
        for _, sum in ipairs(M.SUMS) do
            streamWriteFloat32(streamId, self.reading[period][sum])
        end
    end
end

function PowerLedgerEvent:readStream(streamId, connection)
    self.farmId = streamReadUIntN(streamId, FarmManager.FARM_ID_SEND_NUM_BITS)
    self.reading = {}
    for _, name in ipairs(VALUES) do
        self.reading[name] = streamReadFloat32(streamId)
    end
    for _, period in ipairs(M.PERIODS) do
        self.reading[period] = {}
        for _, sum in ipairs(M.SUMS) do
            self.reading[period][sum] = streamReadFloat32(streamId)
        end
    end
    self:run(connection)
end

function PowerLedgerEvent:run(connection)
    if connection:getIsServer() then
        readings[self.farmId] = self.reading
    end
end
