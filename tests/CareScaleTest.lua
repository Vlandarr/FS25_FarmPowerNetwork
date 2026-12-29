-- Upkeep of 40 units: work of the hour, and nothing in a frame. Counts what Lua does, not time.
local P, S = PowerStorage, StorageService
g_currentMission.environment = {daysPerPeriod = 1, weather = {getCurrentTemperature = function() return 20 end}} g_currentMission.vehicleSystem = {vehicles = {}}
newInverter() local units = {} for i = 1, 40 do units[i] = newUnit(i % 2 == 0 and 40 or 6, i % 7, i % 5) fill(units[i], 25) end
local function work(callback) local count = 0 debug.sethook(function() count = count + 1 end, "", 1) callback() debug.sethook() return count end
local function hour() return work(function() P:onHourChanged() end) end
P.CONFIG.UPKEEP = false hour() local off = hour() P.CONFIG.UPKEEP = true hour() local on = hour()
local events = 0 g_server.broadcastEvent = function() events = events + 1 end hour() assert(events <= 40, events)
local frame = work(function() S.update(16) end)
local start = os.clock() for _ = 1, 50 do P:onHourChanged() end local ms = (os.clock() - start) * 20
print(string.format("  40 units: hour %d steps without, %d with upkeep, %.2f ms; frame %d steps; %d messages an hour", off, on, ms, frame, events))
assert(frame < 200 and (on - off) / 40 < 6000, (on - off) / 40)
