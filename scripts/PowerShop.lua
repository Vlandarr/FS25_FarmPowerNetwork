-- ==========================================================
--  PowerShop
--  Farm-scoped shop readings. A client requests one period while the page is
--  open. The server resolves ownership again for every request and command.
--  The EM-150 uses its existing protocol independently of this page.
-- ==========================================================
PowerShop = {}
local M = PowerShop

M.INTERVAL_MS = 2000
M.SPANS = {"today", "yesterday", "month", "last"}

local CACHE_MS = 500
local CHUNK_ROWS = 32
local revision, cache, incoming = 0, {}, nil
local lastRequest = setmetatable({}, {__mode = "k"})

-- Both directions use the same schema. Keys identify objects, not row numbers.
local summary = {
    strings = {}, numbers = {"charge", "capacity", "reserve", "stored", "used", "sold", "sources", "networks"},
    flags = {"partial", "enhanced"}
}
local sections = {
    {name = "flows", strings = {"key", "kind", "name", "network"}, numbers = {"stored", "sold", "lost", "used"}},
    {name = "storage", strings = {"key", "name", "network"}, numbers = {"charge", "capacity", "reserve", "slots"}, flags = {"on"}},
    {name = "inverters", strings = {"key", "name", "network"}, numbers = {"kw", "range", "x", "z", "units", "charge",
        "capacity", "usable", "reserve", "members", "maxKW", "tooLarge", "arriving", "others"}, flags = {"canSell", "pump"}},
    {name = "sites", strings = {"key", "name", "network", "product", "status", "reason"}, numbers = {"rate", "normalRate", "boostRate", "used"}, flags = {"enabled", "boosted"}}
}
local EMPTY = {}
local function tenth(v)
    return math.floor((v or 0) * 10 + 0.5) / 10
end

local function owned(object, farmId)
    return PowerStorage.isLive(object) and object.getOwnerFarmId ~= nil and object:getOwnerFarmId() == farmId
end

local function nameOf(object)
    local name = object.getName ~= nil and object:getName() or object.name
    return type(name) == "string" and name or ""
end

local function getFarm(connection)
    if connection == nil then
        return g_currentMission:getFarmId()
    end
    local players = g_currentMission.playerSystem
    local player = players ~= nil and players:getPlayerByConnection(connection) or nil
    return player ~= nil and player.farmId or nil
end

function M.mayManage(farmId, connection)
    if farmId == nil or farmId <= 0 or farmId ~= getFarm(connection) then return false end
    if connection == nil then return g_currentMission:getHasPlayerPermission("manageProductions") == true end
    return g_currentMission:getHasPlayerPermission("manageProductions", connection, farmId) == true
end

local function points(farmId)
    local manager = g_currentMission.productionChainManager
    return manager ~= nil and manager:getProductionPointsForFarmId(farmId) or EMPTY
end

local function changeBoost(farmId, connection, key, enabled)
    if not M.mayManage(farmId, connection) then return false end
    for _, point in ipairs(points(farmId)) do
        local object = point.owningPlaceable
        if owned(object, farmId) and PowerStorage.isLive(point) and PowerLedger.getSiteKey("production", object) == key then
            if PowerUsage.getShopState(point).enabled == enabled then return false end
            return PowerUsage.setBoost(point, enabled)
        end
    end
    return false
end

local function byKey(a, b)
    return a.key < b.key
end

local function rating(entry)
    if entry.canSell then return 350 end
    return entry.maxPacks <= 6 and 12 or 100
end

-- The simulation already knows which inverters link. Number each connected
-- component by its first stable ID, and count its storage only once.
local function collectNetwork(farmId, data)
    local network = PowerStorage.getShopNetwork(farmId)
    local labels, unitsByChain, unitLabels, reserves, known = {}, {}, {}, {}, {}
    local function getReserve(unit)
        if reserves[unit] == nil then
            local _, capacity = PowerStorage.getListTotals({unit})
            local settings = unit.powerStorage.settings
            reserves[unit] = capacity * (settings and settings.reserve or 0) / 100
        end
        return reserves[unit]
    end
    for object, entry in pairs(network.inverters) do
        if owned(object, farmId) then
            local chain = entry.chain
            local record = unitsByChain[chain]
            if record == nil then
                local charge, capacity = PowerStorage.getListTotals(chain.units)
                local reserve = 0
                for _, unit in ipairs(chain.units) do reserve = reserve + getReserve(unit) end
                record = {reserve = tenth(reserve), charge = tenth(charge), capacity = tenth(capacity), usable = tenth(PowerStorage.getListUsable(chain.units)),
                    units = #chain.units, members = #chain, canSell = chain.canSell, pump = chain.hasPump == true,
                    tooLarge = #chain.tooLarge, maxKW = 0}
                record.arriving, record.others = PowerStorage.getArriving(network.connected, chain.units, known)
                record.arriving = tenth(record.arriving)
                unitsByChain[chain] = record
            end
            local kw = rating(entry)
            record.maxKW = math.max(kw, record.maxKW)
            table.insert(data.inverters, {key = PowerLedger.getSiteKey("inverter", object), name = nameOf(object),
                x = entry.x, z = entry.z, kw = kw, range = entry.range, chain = chain})
        end
    end
    table.sort(data.inverters, byKey)
    data.networks = 0
    for _, row in ipairs(data.inverters) do
        local chain = row.chain
        if labels[chain] == nil then
            data.networks = data.networks + 1
            labels[chain] = "#" .. data.networks
            for _, unit in ipairs(chain.units) do
                local old = unitLabels[unit]
                unitLabels[unit] = old ~= nil and (old .. ", " .. labels[chain]) or labels[chain]
            end
        end
        row.network, row.chain = labels[chain], nil
        for k, v in pairs(unitsByChain[chain]) do row[k] = v end
    end
    for _, unit in ipairs(network.all) do
        local storage = unit.powerStorage
        local charge, capacity = PowerStorage.getListTotals({unit})
        local reserve = getReserve(unit)
        data.charge, data.capacity, data.reserve = data.charge + charge, data.capacity + capacity, data.reserve + reserve
        table.insert(data.storage, {key = PowerLedger.getSiteKey("storage", unit), name = nameOf(unit),
            network = unitLabels[unit] or "", charge = tenth(charge), capacity = tenth(capacity), reserve = tenth(reserve),
            slots = storage.numSlots, on = PowerStorage.getIsOn(unit)})
    end
    data.charge, data.capacity, data.reserve = tenth(data.charge), tenth(data.capacity), tenth(data.reserve)
    table.sort(data.storage, byKey)
    return labels
end

local function networkOf(object, labels)
    local names = {}
    for _, chain in ipairs(PowerStorage.getPlaceOf(object).chains or EMPTY) do
        if labels[chain] ~= nil then table.insert(names, labels[chain]) end
    end
    table.sort(names)
    return table.concat(names, ", ")
end

local function productOf(point)
    local names = {}
    for _, production in pairs(point.activeProductions or EMPTY) do
        if type(production) == "table" and type(production.name) == "string" then
            table.insert(names, production.name)
        end
    end
    table.sort(names)
    return table.concat(names, ", ")
end

local function collect(farmId, period)
    PowerGrid.settleAll()
    PowerStorage.flush()
    local details, partial, totals = PowerLedger.getDetails(farmId, M.SPANS[period])
    local data = {farmId = farmId, period = period, partial = partial, charge = 0, capacity = 0, reserve = 0,
        stored = tenth(totals.stored), used = tenth(totals.used), sold = tenth(totals.sold), sources = tenth(totals.sources),
        enhanced = PowerStorage.CONFIG.ENHANCED_POWER == true, inverters = {}, storage = {}, flows = {}, sites = {}}
    local labels = collectNetwork(farmId, data)
    local flows = {}
    for key, row in pairs(details) do
        flows[key] = {key = key, name = row.name or "", kind = row.kind, network = "",
            stored = tenth(row.stored), sold = tenth(row.sold), lost = tenth(row.lost), used = tenth(row.used)}
    end
    -- Include idle sources. A removed source keeps its historical flows.
    local function source(object, kind, network)
        local key = PowerLedger.getSiteKey(kind, object)
        local row = flows[key] or {key = key, kind = kind, stored = 0, sold = 0, lost = 0, used = 0}
        row.name, row.network = nameOf(object), network
        flows[key] = row
    end
    local system = g_currentMission.placeableSystem
    for _, p in ipairs(system ~= nil and system.placeables or EMPTY) do
        local kind = p.spec_windTurbine ~= nil and "wind" or (p.spec_solarPanels ~= nil and p.spec_solarPanels.hasSolarPanels and "solar" or nil)
        if kind ~= nil and p.rootNode ~= nil and owned(p, farmId) then
            source(p, kind, networkOf(p, labels))
        end
    end
    for _, point in ipairs(points(farmId)) do
        local p = point.owningPlaceable
        if owned(p, farmId) and PowerStorage.isLive(point) and p.rootNode ~= nil then
            local key = PowerLedger.getSiteKey("production", p)
            local info, network = PowerUsage.getShopState(point), networkOf(p, labels)
            if info.status == "generator" then
                if not PowerStorage.getNeedsInverter(point) then network = "*" end
                source(p, "plant", network)
            end
            if flows[key] ~= nil then flows[key].network = network end
            table.insert(data.sites, {key = key, name = nameOf(p), network = network, product = productOf(point),
                status = info.status, reason = info.reason, rate = tenth(info.rate), normalRate = tenth(info.normalRate), boostRate = tenth(info.boostRate),
                enabled = info.enabled == true, boosted = info.boosted == true,
                used = flows[key] ~= nil and flows[key].used or 0})
        end
    end
    for _, row in pairs(flows) do table.insert(data.flows, row) end
    table.sort(data.flows, byKey)
    table.sort(data.sites, byKey)
    return data
end

local function sameRow(a, b, fields)
    for _, group in ipairs({"strings", "numbers", "flags"}) do
        for _, key in ipairs(fields[group] or EMPTY) do
            if a[key] ~= b[key] then return false end
        end
    end
    return true
end

local function unchanged(old, data)
    if old == nil or not sameRow(old, data, summary) then return false end
    for _, schema in ipairs(sections) do
        local a, b = old[schema.name], data[schema.name]
        if #a ~= #b then return false end
        for i, row in ipairs(a) do
            if not sameRow(row, b[i], schema) then return false end
        end
    end
    return true
end

-- One short-lived cache per farm and period, no references to world objects.
-- Rebuild on demand. A setting change invalidates every affected period.
local function snapshot(farmId, period, force)
    local now = g_time or 0
    local farm = cache[farmId]
    if farm == nil or force then
        farm = {}
        cache[farmId] = farm
    end
    local old = farm[period]
    if old ~= nil and now >= old.time and now - old.time < CACHE_MS and old.enhanced == PowerStorage.CONFIG.ENHANCED_POWER then
        return old
    end
    local data = collect(farmId, period)
    if unchanged(old, data) then
        old.time = now
        return old
    end
    revision = revision % 2147483646 + 1
    data.time, data.revision = now, revision
    farm[period] = data
    return data
end

function M.reset()
    cache, incoming, revision = {}, nil, 0
    lastRequest = setmetatable({}, {__mode = "k"})
end

-- ----------------------------------------------------------
--  Only the requesting farm member receives a reply. Large farms get
--  ordered, bounded packets. Publish only after the last chunk.
-- ----------------------------------------------------------
local function writeRow(streamId, row, schema)
    for _, k in ipairs(schema.strings) do streamWriteString(streamId, row[k]) end
    for _, k in ipairs(schema.numbers) do streamWriteFloat32(streamId, row[k]) end
    for _, k in ipairs(schema.flags or EMPTY) do streamWriteBool(streamId, row[k]) end
end

local function readRow(streamId, schema)
    local row = {}
    for _, k in ipairs(schema.strings) do row[k] = streamReadString(streamId) end
    for _, k in ipairs(schema.numbers) do row[k] = streamReadFloat32(streamId) end
    for _, k in ipairs(schema.flags or EMPTY) do row[k] = streamReadBool(streamId) end
    return row
end

PowerShopStateEvent = {}
local State = PowerShopStateEvent
local State_mt = Class(State, Event)
InitEventClass(State, "PowerShopStateEvent")

function State.emptyNew()
    return Event.new(State_mt)
end

function State:writeStream(streamId, connection)
    local data = self.data
    streamWriteUIntN(streamId, data.farmId, FarmManager.FARM_ID_SEND_NUM_BITS)
    streamWriteUIntN(streamId, data.period - 1, 2)
    streamWriteInt32(streamId, data.revision)
    streamWriteInt32(streamId, self.first)
    streamWriteBool(streamId, self.last)
    if self.first == 1 then writeRow(streamId, data, summary) end
    for _, schema in ipairs(sections) do
        local rows = data[schema.name]
        local count = math.max(0, math.min(CHUNK_ROWS, #rows - self.first + 1))
        streamWriteUInt8(streamId, count)
        for i = self.first, self.first + count - 1 do writeRow(streamId, rows[i], schema) end
    end
end

function State:readStream(streamId, connection)
    local farmId = streamReadUIntN(streamId, FarmManager.FARM_ID_SEND_NUM_BITS)
    local period = streamReadUIntN(streamId, 2) + 1
    local id = streamReadInt32(streamId)
    local first = streamReadInt32(streamId)
    local last = streamReadBool(streamId)
    local packet = first == 1 and readRow(streamId, summary) or {}
    for _, schema in ipairs(sections) do
        local rows = {}
        for i = 1, streamReadUInt8(streamId) do rows[i] = readRow(streamId, schema) end
        packet[schema.name] = rows
    end
    if not connection:getIsServer() or g_server ~= nil or farmId ~= getFarm(nil) then return end
    if first == 1 then
        incoming = packet
        packet.farmId, packet.period, packet.revision = farmId, period, id
    elseif incoming ~= nil and incoming.nextIndex == first and incoming.farmId == farmId
        and incoming.revision == id and incoming.period == period then
        for _, schema in ipairs(sections) do
            local rows = incoming[schema.name]
            for _, row in ipairs(packet[schema.name]) do table.insert(rows, row) end
        end
    else
        incoming = nil
        return
    end
    incoming.nextIndex = first + CHUNK_ROWS
    if last then
        local data = incoming
        incoming = nil
        PowerShopFrame.receive(data)
    end
end

local function serve(connection, period, known, key, enabled)
    if g_server == nil or g_currentMission == nil or M.SPANS[period] == nil then return end
    local farmId = getFarm(connection)
    if farmId == nil or farmId <= 0 or farmId == FarmManager.SPECTATOR_FARM_ID then return end
    if connection ~= nil and key == nil and known ~= 0 then
        local time = g_time or 0
        local last = lastRequest[connection]
        if last ~= nil and time >= last and time - last < CACHE_MS then return end
        lastRequest[connection] = time
    end
    if key ~= nil then
        if not changeBoost(farmId, connection, key, enabled) then return end
    end
    local data = snapshot(farmId, period, key ~= nil)
    if known == data.revision then return end
    if connection == nil then
        PowerShopFrame.receive(data)
        return
    end
    local count = 1
    for _, schema in ipairs(sections) do count = math.max(count, #data[schema.name]) end
    for first = 1, count, CHUNK_ROWS do
        local event = State.emptyNew()
        event.first, event.last, event.data = first, first + CHUNK_ROWS > count, data
        connection:sendEvent(event)
    end
end

PowerShopRequestEvent = {}
local Request = PowerShopRequestEvent
local Request_mt = Class(Request, Event)
InitEventClass(Request, "PowerShopRequestEvent")

function Request.emptyNew()
    return Event.new(Request_mt)
end

function Request:writeStream(streamId, connection)
    streamWriteUIntN(streamId, self.period - 1, 2)
    streamWriteInt32(streamId, self.known)
    streamWriteBool(streamId, self.key ~= nil)
    if self.key ~= nil then
        streamWriteString(streamId, self.key)
        streamWriteBool(streamId, self.enabled)
    end
end

function Request:readStream(streamId, connection)
    local period, known = streamReadUIntN(streamId, 2) + 1, streamReadInt32(streamId)
    local key, enabled
    if streamReadBool(streamId) then
        key, enabled = streamReadString(streamId), streamReadBool(streamId)
    end
    if not connection:getIsServer() then serve(connection, period, known, key, enabled) end
end

function M.request(period, known, key, enabled)
    if g_server ~= nil then
        serve(nil, period, known, key, enabled)
    elseif g_client ~= nil then
        local event = Request.emptyNew()
        event.period, event.known, event.key, event.enabled = period, known, key, enabled
        g_client:getServerConnection():sendEvent(event)
    end
end

