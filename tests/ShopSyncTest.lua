-- Exercise both directions of the shop events and the listen host's local path against
-- the same ledger, inverter chains, storage and boost rules. No GUI or game is needed.
dofile(ROOT .. "scripts/PowerShop.lua")
local M, P, L, U = PowerShop, PowerStorage, PowerLedger, PowerUsage
local server, localFarm, localManager = g_server, 1, true
local received, collections = {}, 0
PowerShopFrame = {receive = function(data) table.insert(received, data) end}
server.broadcastEvent = function() error("shop snapshots are private replies") end
g_currentMission.getFarmId = function() return localFarm end
g_currentMission.playerSystem = {getPlayerByConnection = function(_, connection) return connection.player end}
g_currentMission.getHasPlayerPermission = function(_, permission, connection, farmId)
    assert(permission == "manageProductions")
    if connection == nil then
        assert(farmId == nil)  -- host checks the local player without a connection or farm override
        return localManager
    end
    assert(connection.player.farmId == farmId)
    return connection.player.manages
end
local getDetails = L.getDetails
L.getDetails = function(...)
    collections = collections + 1
    return getDetails(...)
end

local function client(farmId, manages)
    return {player = farmId ~= nil and {farmId = farmId, manages = manages} or nil,
        getIsServer = function() return false end}
end
local manager, observer, other = client(1, true), client(1, false), client(2, true)
local host = {getIsServer = function() return true end}
g_client = {getServerConnection = function() return host end}

-- Write the actual client request, receive it on the dedicated server and capture
-- only events addressed to that client. The fake stream checks each field's type.
local function request(connection, period, known, key, enabled)
    local stream, packets = Stream.new(), {}
    function host:sendEvent(event) event:writeStream(stream, self) end
    function connection:sendEvent(event)
        local packet = Stream.new()
        event:writeStream(packet, self)
        table.insert(packets, packet)
    end
    g_server = nil
    M.request(period, known, key, enabled)
    g_server, g_dedicatedServer = server, {}
    local before = #received
    PowerShopRequestEvent.emptyNew():readStream(stream, connection)
    assert(stream.first == stream.last + 1 and #received == before)
    g_dedicatedServer = nil
    return packets
end

local function deliver(packets, farmId, sender)
    local before = #received
    localFarm, g_server = farmId, nil
    for i, packet in ipairs(packets) do
        assert(#received == before, "published an incomplete snapshot")
        packet.first = 1
        PowerShopStateEvent.emptyNew():readStream(packet, sender or host)
        assert(packet.first == packet.last + 1, "unread fields in packet " .. i)
    end
    localFarm, g_server = 1, server
    assert(#received <= before + 1)
    return received[before + 1]
end

local function compare(expected, actual)
    for key, value in pairs(expected) do
        if type(value) == "table" then
            assert(#value == #actual[key], "row count for " .. key)
            compare(value, actual[key])
        elseif key ~= "time" then
            assert(value == actual[key], "round trip changed " .. tostring(key))
        end
    end
end

local function row(rows, key)
    for _, item in ipairs(rows) do
        if item.key == key then return item end
    end
    error("missing " .. key)
end

-- Two linked inverters share one cabinet. The third is isolated. Neither the other
-- farm's assets nor a stale production membership should enter this farm's snapshot.
local cabinet, theirs = newUnit(2, 10), newUnit(1, 10, 0, 2)
fill(cabinet, 0)
fill(theirs, 7)
cabinet.powerStorage.settings.reserve = 20
local inverter = newInverter(0)
newInverter(25, 0, 1, 6)
newInverter(600)
newInverter(0, 0, 2)
P.CONFIG.ENHANCED_POWER = true
ProductionPoint = {PROD_STATUS = {RUNNING = 1}}
PowerTariff.getPrices = function() return 1 end
local function point(farmId, output, product)
    local place = newObject(12, 0, farmId)
    local line = {name = product, status = 1, outputs = {{type = output}}, cyclesPerMonth = 240, costsPerActiveMonth = 240}
    return {owningPlaceable = place, productions = {line}, activeProductions = {line}, isServer = true,
        productionCostsToClaim = 0, getOwnerFarmId = function() return place.farmId end}
end
local mill, plant, foreign = point(1, 13, "Flour"), point(1, 7, "Electricity"), point(2, 13, "Bread")
local millKey = L.getSiteKey("production", mill.owningPlaceable)
local plantKey = L.getSiteKey("production", plant.owningPlaceable)
local foreignKey = L.getSiteKey("production", foreign.owningPlaceable)
local points = {[1] = {mill, plant, foreign}, [2] = {foreign}}
g_currentMission.productionChainManager = {getProductionPointsForFarmId = function(_, farmId) return points[farmId] end}
local solar, remote = newObject(12), newObject(12, 0, 2)
solar.spec_solarPanels, remote.spec_windTurbine = {hasSolarPanels = true}, {}
local placeables = {solar, remote}
for i = 1, 64 do
    local wind = newObject(i)
    wind.spec_windTurbine = {}
    table.insert(placeables, wind)
end
g_currentMission.placeableSystem = {placeables = placeables}

local env = {currentMonotonicDay = 2, currentHour = 23, currentPeriod = 1, dayTime = 23 * 3600000, timeAdjustment = 1}
g_currentMission.environment = env
L.update()
L.recordFlow(1, "grid", nil, P.store(1, 10))
env.currentMonotonicDay, env.currentHour, env.dayTime = 3, 0, 0
L.update()
L.recordFlow(1, "solar", solar, P.store(1, 50), 4)
L.addSold(1, 4)
L.recordFlow(1, "production", mill.owningPlaceable, 0, 0, 0, P.drawFrom({cabinet}, 8))

-- Same data on a listen host and a joining client. Large farms use several packets,
-- and a truncated, reordered, misdirected or client-originated set is never published.
M.request(1, 0)
local initial = assert(received[1])
assert(initial.farmId == 1 and initial.period == 1 and initial.enhanced and not initial.partial)
assert(initial.networks == 2 and #initial.inverters == 3 and #initial.storage == 1)
assert(#initial.flows == 67 and #initial.sites == 2)
near(initial.stored, 50)
near(initial.sources, 50)
near(initial.sold, 4)
near(initial.used, 8)
near(initial.charge, 52)
near(initial.reserve, 20)
local linked = row(initial.inverters, L.getSiteKey("inverter", inverter))
assert(linked.canSell and linked.members == 2 and linked.units == 1 and linked.network == initial.storage[1].network)
near(linked.usable, 32)
local site = row(initial.sites, millKey)
assert(site.status == "ready" and site.reason == "" and site.product == "Flour" and site.network == linked.network)
near(site.used, 8)
near(site.rate, 9)
assert(row(initial.sites, plantKey).status == "generator")
near(row(initial.flows, L.getSiteKey("solar", solar)).stored, 50)

local first = request(manager, 1, 0)
assert(#first >= 3 and collections == 1)
assert(deliver({first[1], first[#first]}, 1) == nil)
assert(deliver({first[2], first[1], first[3]}, 1) == nil)
assert(deliver(first, 2) == nil)
assert(deliver(first, 1, other) == nil)
compare(initial, assert(deliver(first, 1)))
local join = request(observer, 1, 0)
compare(initial, assert(deliver(join, 1)))
assert(collections == 1, "late joiner should reuse the cached snapshot")
assert(#request(manager, 1, initial.revision) == 0)
g_time = g_time + M.INTERVAL_MS
assert(#request(manager, 1, initial.revision) == 0 and collections == 2, "no resend after an unchanged rebuild")

local second = assert(deliver(request(other, 1, 0), 2))
assert(second.farmId == 2 and #second.storage == 1 and #second.sites == 1 and second.sites[1].key == foreignKey)
assert(#second.flows == 1 and second.flows[1].key == L.getSiteKey("wind", remote))
near(second.stored, 0)
near(second.charge, 7)
assert(#request(client(0, true), 1, 0) == 0 and #request(client(nil, false), 1, 0) == 0)

-- Historical periods are independently cached. No period number, client identity
-- or role can substitute for the active farm's authority over a particular site.
for period, kWh in ipairs({50, 10, 60, 10}) do
    local data = assert(deliver(request(observer, period, 0), 1))
    assert(data.period == period)
    near(data.stored, kWh)
end
assert(#request(observer, 1, 0, millKey, true) == 0)
assert(#request(other, 1, 0, millKey, true) == 0)
assert(#request(manager, 1, 0, foreignKey, true) == 0)
assert(#request(manager, 1, 0, plantKey, true) == 0)
assert(not U.getShopState(mill).enabled and not U.getShopState(foreign).enabled and not U.getShopState(plant).enabled)
localManager = false
M.request(1, 0, millKey, true)
assert(not U.getShopState(mill).enabled)
localManager = true

-- A valid command changes the simulation and immediately refreshes every period.
local enabledPackets = request(manager, 1, initial.revision, millKey, true)
local mixed = {first[1]}
for i = 2, #enabledPackets do mixed[i] = enabledPackets[i] end
assert(deliver(mixed, 1) == nil, "combined two revisions")
local changed = assert(deliver(enabledPackets, 1))
local active = row(changed.sites, millKey)
assert(changed.revision ~= initial.revision and active.enabled and active.boosted and U.getShopState(mill).boosted)
near(active.rate, 18)
local historical = assert(deliver(request(observer, 2, 0), 1))
assert(row(historical.sites, millKey).enabled)
near(historical.stored, 10)
local late = assert(deliver(request(client(1, false), 1, 0), 1))
compare(changed, late)
manager.player.farmId = 2
assert(#request(manager, 1, 0, millKey, false) == 0 and U.getShopState(mill).enabled)
manager.player.farmId = 1
local off = assert(deliver(request(manager, 1, changed.revision, millKey, false), 1))
assert(not row(off.sites, millKey).enabled and not U.getShopState(mill).enabled)

-- A real meter change should propagate on the next poll even without a command.
L.recordFlow(1, "production", mill.owningPlaceable, 0, 0, 0, P.drawFrom({cabinet}, 2))
g_time = g_time + M.INTERVAL_MS
local fresh = assert(deliver(request(observer, 1, off.revision), 1))
assert(fresh.revision ~= off.revision)
near(fresh.charge, 50)
near(row(fresh.sites, millKey).used, 10)
assert(#request(observer, 1, fresh.revision) == 0)
local partial = {}
for i = 1, #first - 1 do partial[i] = first[i] end
assert(deliver(partial, 1) == nil)
M.reset()
assert(deliver({first[#first]}, 1) == nil)
assert(#errors == 0, errors[1])
