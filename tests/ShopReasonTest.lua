-- Why no stored power reaches a production: what the shop says, with the layouts that all once said "above reserve".
local U, P = PowerUsage, PowerStorage
local status = {RUNNING = 1, INACTIVE = 2, MISSING_INPUTS = 3, NO_OUTPUT_SPACE = 4}
local env = {dayTime = 0, timeAdjustment = 1}
g_currentMission.environment = env
PowerTariff.getPrices = function() return 1 end
local function recipe(output, direct)
    return {outputs = {{type = output or 13, sellDirectly = direct}}, status = status.RUNNING,
        costsPerActiveMonth = 240, cyclesPerMonth = 240, cyclesPerHour = 10, cyclesPerMinute = 1 / 6}
end

local function newPoint(line, x)
    local place = newObject(x or 10, 0)
    return {isServer = true, owningPlaceable = place, productions = {line}, activeProductions = {line},
        productionCostsToClaim = 0, getOwnerFarmId = function() return place.farmId end,
        input = 1000, output = 0}
end

ProductionPoint = {PROD_STATUS = status, delete = function(self) return self end}
function ProductionPoint:updateProduction(hours)
    local duration = env.timeAdjustment * hours
    for _, line in ipairs(self.activeProductions) do
        near(line.cyclesPerMonth, line.cyclesPerHour * 24)
        near(line.cyclesPerMinute, line.cyclesPerHour / 60)
        if self.throw then error("callback error") end
        if self.steal then PowerLedger.recordFlow(1, "ads", nil, 0, 0, 0, P.drawFrom(P.getFarmUnits(1), 1000)) end
        if self.block then line.status = status.NO_OUTPUT_SPACE end
        self.productionCostsToClaim = self.productionCostsToClaim + line.costsPerActiveMonth * duration / 24
        if line.status == status.RUNNING then
            local cycles = line.cyclesPerHour * duration / #self.activeProductions
            self.input, self.output = self.input - 2 * cycles, self.output + cycles
        end
    end
    return 1, nil, 3
end
U.installHooks()
U.installHooks()
local function run(point, hours)
    env.dayTime = env.dayTime + hours * 3600000
    local a, b, c = ProductionPoint.updateProduction(point, hours)
    assert(a == 1 and b == nil and c == 3)
    for _, line in ipairs(point.activeProductions) do
        assert(line.cyclesPerMonth == 240 and line.cyclesPerHour == 10 and line.cyclesPerMinute == 1 / 6)
    end
end

P.CONFIG.ENHANCED_POWER = true
local SS = StorageSettings
local function switch(unit) SS.change(unit.powerStorage.settings, SS.POWER) end
local function is(point, status, reason)
    local state = U.getShopState(point)
    assert(state.status == status and state.reason == (reason or ""), string.format("%s, %s instead of %s, %s", state.status, tostring(state.reason), status, reason or "none"))
    if status ~= "ready" and status ~= "active" and not state.enabled then assert(not U.setBoost(point, true)) end
end
local function clear(...)
    for _, object in ipairs({...}) do if object.powerStorage ~= nil then PlaceableBatteryStorage.onDelete(object) else PowerInverter.remove(object) end end
    P.invalidate()
end
local mill = newPoint(recipe())

-- A full skid at 100 kW and a full cabinet that is off: any inverter supplies from any size
local inverter, skid, cabinet = newInverter(0, 0, 1, 8, 100), newUnit(40, 5, 0), newUnit(8, 2, 0)
fill(skid, 48.96) fill(cabinet, 46.6) switch(cabinet)
is(mill, "ready") near(P.getSupply(P.getPlaceOf(mill.owningPlaceable)), 1958.4)
switch(skid) is(mill, "switchedOff", "switchedOff") switch(cabinet) is(mill, "ready") clear(cabinet)
is(mill, "switchedOff", "switchedOff") clear(skid, inverter)
-- 400 kWh at 12 kW, nothing at all, 90 kWh in range of no inverter, and no inverter for the mill
local small = newInverter(0, 0, 1, 6, 50)
cabinet = newUnit(8, 2, 0) fill(cabinet, 46.6) is(mill, "ready") clear(cabinet)
is(mill, "noBattery", "noBattery")
local unit = newUnit(6, 60, 0) fill(unit, 14) is(mill, "noBattery", "noBattery")
switch(unit) is(mill, "noBattery", "noBattery") switch(unit)
-- Moved into range by hand, it is noticed. Off through a linked inverter counts as in range
moveTo(unit, 2) is(mill, "ready")
moveTo(unit, 80) local second = newInverter(45, 0, 1, 6, 50) switch(unit) is(mill, "switchedOff", "switchedOff") switch(unit) is(mill, "ready") clear(second) moveTo(unit, 2)
moveTo(small, 500) is(mill, "range") moveTo(small, 0)
-- In range of an inverter far away it supplies as well, and says it when it is off
moveTo(unit, 900) is(mill, "noBattery", "noBattery") local far = newInverter(900, 0, 1, 6, 50) is(mill, "ready") switch(unit) is(mill, "switchedOff", "switchedOff") switch(unit) clear(far) moveTo(unit, 2)

-- Storage that counts: at its reserve, and with less than one update needs
unit.powerStorage.settings.reserve = 50 fill(unit, 1) is(mill, "power", "power")
unit.powerStorage.settings.reserve = 0 run(mill, 1) fill(unit, 2) is(mill, "power", "power") fill(unit, 14) is(mill, "ready")

-- Nothing to bill with is not the storage
PowerTariff.getPrices = function() return 0 end is(mill, "noBilling", "noBilling") PowerTariff.getPrices = function() return 1 end
local costs = mill.productionCostsToClaim mill.productionCostsToClaim = nil is(mill, "noBilling", "noBilling") mill.productionCostsToClaim = costs

-- A waiting boost stays "paused" and tells the reason beside it
run(mill, 1 / 60) assert(U.setBoost(mill, true)) run(mill, 1 / 60) is(mill, "active")
switch(unit) run(mill, 1 / 60) is(mill, "paused", "switchedOff") switch(unit)
unit.powerStorage.settings.reserve = 50 fill(unit, 1) run(mill, 1 / 60) is(mill, "paused", "power")
-- Enough again, it only waits for the next update: no reason. The reserve is step 42 of the test list
unit.powerStorage.settings.reserve = 0 fill(unit, 14) is(mill, "paused") run(mill, 1.1 / 60) run(mill, 1.1 / 60) is(mill, "active")

-- Only the shop looks for the reason, never an update, and once for all productions at the same place
local calls, reasonOf = 0, P.getShopReason
P.getShopReason = function(...) calls = calls + 1 return reasonOf(...) end
switch(unit) for _ = 1, 20 do run(mill, 1 / 60) end U.passHour() assert(calls == 0)
is(mill, "paused", "switchedOff") assert(calls == 1)
P.getShopReason = reasonOf
local other, looked, getIsOn = newPoint(recipe()), 0, P.getIsOn
P.getIsOn = function(...) looked = looked + 1 return getIsOn(...) end
is(other, "switchedOff", "switchedOff") is(mill, "paused", "switchedOff") assert(looked == 0)
P.getIsOn = getIsOn
