UsedOilTank = assert(loadfile(ROOT .. "scripts/UsedOilTank.lua"))() or UsedOilTank
-- The Heizo-ePower: its own XML file, the prices of several maps, months of 1 to 3 days: an hour makes less on longer months, a month the same. The production itself is
-- a stand-in: the game divides by the length of the month and, with shared throughput, by the number of lines running.
local P, H, MODE = PowerStorage, StoragePowerPlant, {KEEP = 0, DIRECT_SELL = 1, AUTO_DELIVER = 2}
ProductionPoint = {OUTPUT_MODE = MODE, PROD_STATUS = {INACTIVE = 0, RUNNING = 1, MISSING_INPUTS = 2}} PlaceablePropertyState = {CONSTRUCTION_PREVIEW = 9}
local text = assert(io.open(ROOT .. "productions/heizoEPower.xml")):read("*a")
local file, n = {}, 0
for block in text:gmatch("<production id=.-</production>") do local k = "placeable.productionPoint.productions.production(" .. n .. ")" n = n + 1
    local input, amount = block:match('<input fillType="(%w+)" amount="([%d.]+)"') local output, kWh = block:match('<output fillType="(%w+)" amount="([%d.]+)"')
    file[k .. ".inputs.input(0)#fillType"], file[k .. ".inputs.input(0)#amount"], file[k .. ".outputs.output(0)#fillType"], file[k .. ".outputs.output(0)#amount"] = input, tonumber(amount), output, tonumber(kWh)
    file[k .. "#cyclesPerHour"] = tonumber(block:match('cyclesPerHour="([%d.]+)"')) assert(block:match('costsPerActiveHour="0"')) end
assert(n == 2 and text:find('sharedThroughputCapacity="true"') and text:find("<dailyUpkeep>0<") and not text:find("sellDirectly"))
file["placeable.storagePowerPlant#matchPrices"] = text:find('matchPrices="true"') ~= nil or nil
local slot = 0 local capacity = {} for name, l in text:gmatch('<capacity fillType="(%w+)" capacity="(%d+)"') do capacity[name] = tonumber(l) local k = "placeable.productionPoint.storage.capacity(" .. slot .. ")" slot = slot + 1 file[k .. "#fillType"], file[k .. "#capacity"] = name, tonumber(l) end
assert(capacity.ELECTRICCHARGE == 168)
local NAMES, prices = {[7] = "ELECTRICCHARGE", [8] = "WOODCHIPS", [9] = "STRAW"}, {}
local INDEX = {} for i, name in pairs(NAMES) do INDEX[name] = i end
g_fillTypeManager = {getFillTypeIndexByName = function(_, name) return INDEX[name] end, getFillTypeNameByIndex = function(_, i) return NAMES[i] end, getFillTypeByIndex = function(_, i) return prices[NAMES[i]] end}
local function setPrices(wood, straw, power) prices = {} for name, p in pairs({WOODCHIPS = wood, STRAW = straw, ELECTRICCHARGE = power}) do prices[name] = {pricePerLiter = p, economy = {factors = {}}} for m = 1, 12 do prices[name].economy.factors[m] = 1 + (m % 2 == 0 and 0.2 or -0.2) end end end
local env = {timeAdjustment = 1} g_currentMission.environment = env
local logged = {} Logging.info = function(...) table.insert(logged, string.format(...)) end Logging.warning = function(...) error(string.format(...)) end
local function newPlant(isClient, savegame)
    local values = {} for k, v in pairs(file) do values[k] = v end
    local plant = newObject(5000, 5000) plant.xmlFile, plant.isServer, plant[H.SPEC] = Xml.new(values), not isClient, {}
    H.onPreLoad(plant, savegame)
    plant.configFileName = ROOT .. "productions/heizoEPower.xml" local point = {owningPlaceable = plant, productions = {}, activeProductions = {}, modes = {}, level = {[7] = 0, [8] = 0, [9] = 0}, getOwnerFarmId = function() return plant.farmId end}
    for i = 0, 1 do local k = "placeable.productionPoint.productions.production(" .. i .. ")" local perHour = values[k .. "#cyclesPerHour"]
        point.productions[i + 1] = {status = 1, cyclesPerHour = perHour, cyclesPerMinute = perHour / 60, cyclesPerMonth = perHour * 24, inputs = {{type = INDEX[values[k .. ".inputs.input(0)#fillType"]], amount = values[k .. ".inputs.input(0)#amount"]}},
            outputs = {{type = 7, amount = values[k .. ".outputs.output(0)#amount"]}}} end
    point.setOutputDistributionMode = function(_, fillType, mode) point.modes[fillType] = mode point.outputFillTypeIdsAutoDeliver = {[7] = mode == MODE.AUTO_DELIVER or nil} end
    point.storage = {getCapacity = function(_, t) return capacity[NAMES[t]] end, getFillLevel = function(_, t) return point.level[t] end, setFillLevel = function(_, l, t) point.level[t] = l end}
    plant.spec_productionPoint = {productionPoint = point} H.onLoad(plant, savegame) H.onFinalizePlacement(plant) return plant, point
end
--- One game hour. Returns kWh made and litres used of each.
local function hour(point, ...) local active, made, used = {...}, 0, {}
    for _, i in ipairs(active) do local p = point.productions[i] local cycles = p.cyclesPerMinute * 60 * env.timeAdjustment / #active
        cycles = math.min(cycles, point.level[p.inputs[1].type] / p.inputs[1].amount, (capacity.ELECTRICCHARGE - point.level[7]) / p.outputs[1].amount)
        point.level[p.inputs[1].type] = point.level[p.inputs[1].type] - cycles * p.inputs[1].amount used[i] = cycles * p.inputs[1].amount
        local kWh = cycles * p.outputs[1].amount made = made + kWh if point.modes[7] ~= MODE.DIRECT_SELL then point.level[7] = point.level[7] + kWh end end
    return made, used end
local function refill(point) point.level = {[7] = 0, [8] = capacity.WOODCHIPS, [9] = capacity.STRAW} end
-- What is in the file is right for the base game
setPrices(0.32 * 0.9983, 0.041 * 1.0008, 0.35) local plant, point = newPlant() assert(point.productions[1].inputs[1].amount == 84 and point.productions[2].inputs[1].amount == 651, point.productions[2].inputs[1].amount)
for k, v in pairs(plant.xmlFile.values) do assert(file[k] == v, k) end assert(point.modes[7] == MODE.DIRECT_SELL and #logged == 1 and logged[1]:find("WOODCHIPS 0.319 .*84 l make 84 kWh, worth 1.10 times"))
-- Every map: 10 % more than the input sold, the same power from both, any length of the month, half of each together
for _, map in ipairs({{0.3195, 0.041, 0.35}, {0.52, 0.09, 0.35}, {0.4, 0.025, 0.15}, {0.08, 0.019, 0.11}, {0.32, 0.041, 0.53}}) do setPrices(unpack(map)) plant, point = newPlant()
    for days = 1, 3 do env.timeAdjustment = 1 / days H.onHourChanged() refill(point)
        for i = 1, 2 do local kWh, used = hour(point, i) near(kWh, 168 / days) near(kWh * 24 * days, 4032) local ratio = kWh * map[3] / (used[i] * map[i]) assert(math.abs(ratio - 1.1) < 0.02, ratio) end
        local kWh, both = hour(point, 1, 2) near(kWh, 168 / days) refill(point) local _, wood = hour(point, 1) local _, straw = hour(point, 2) near(both[1], wood[1] / 2) near(both[2], straw[2] / 2)
        near(point.productions[1].cyclesPerMonth, 48) end env.timeAdjustment = 1 H.onHourChanged() end
-- A map without prices: those of the base game, and it says so. Never less than a litre
setPrices(0, 0, 0) logged = {} plant, point = newPlant() assert(point.productions[1].inputs[1].amount == 84 and point.productions[2].inputs[1].amount == 652 or point.productions[2].inputs[1].amount == 651) assert(logged[1]:find("STRAW 0.041 assumed"))
setPrices(500, 500, 0.01) plant, point = newPlant() assert(point.productions[1].inputs[1].amount == 1)
setPrices(0.3195, 0.041, 0.35) plant, point = newPlant()
-- Selling: nothing gets into storage. Distributing: a skid anywhere on the map is full in 12 hours on months of a day, no inverter needed
local skid = newUnit(40, -4000) fill(skid, 0) local function charge() return (P.getListTotals({skid})) end
g_currentMission.productionChainManager = {getProductionPointsForFarmId = function(_, farmId) return farmId == 1 and {point} or {} end}
refill(point) for _ = 1, 3 do hour(point, 1) P.deliverProductions() end near(charge(), 0) near(point.level[7], 0)
for days = 1, 3 do env.timeAdjustment = 1 / days H.onHourChanged() point:setOutputDistributionMode(7, MODE.AUTO_DELIVER) refill(point) fill(skid, 0)
    for h = 1, 12 * days do hour(point, 1, 2) P.deliverProductions() near(charge(), math.min(h * 168 / days, 2000)) end near(charge(), 2000) near(point.level[7], 16) end env.timeAdjustment = 1
-- Full: the electricity waits, then the production stops and uses nothing more
for _ = 1, 10 do hour(point, 1) P.deliverProductions() end near(point.level[7], 168) local left = point.level[8] near(hour(point, 1), 0) near(point.level[8], left) fill(skid, 0) P.deliverProductions() near(charge(), 168) near(point.level[7], 0)
-- Kept in its own storage: stays there. More than a day of fuel fits
point:setOutputDistributionMode(7, MODE.KEEP) fill(skid, 0) hour(point, 1) P.deliverProductions() near(charge(), 0) near(point.level[7], 168) env.timeAdjustment = 1 H.onHourChanged()
assert(capacity.WOODCHIPS > 24 * 168 and capacity.STRAW > 24 * 1302)
-- Loaded from a savegame: the player's choice is left alone
local _, loaded = newPlant(false, {}) assert(loaded.modes[7] == nil)
-- A client with other prices gets the server's litres, no log, and the same speed
setPrices(9, 9, 1) logged = {} env.timeAdjustment = 0.5 local client, copy = newPlant(true) assert(#logged == 0 and copy.modes[7] == nil and copy.productions[1].inputs[1].amount ~= 84)
local list, i = {}, 0 streamWriteFloat32 = function(_, v) list[#list + 1] = v end streamReadFloat32 = function() i = i + 1 return list[i] end streamWriteBool, streamReadBool = streamWriteFloat32, streamReadFloat32
H.onWriteStream(plant, {}, {getIsServer = function() return false end}) H.onReadStream(client, {}, {getIsServer = function() return true end}) assert(#list == 3 and i == 3 and list[3] == false)
for k = 1, 2 do assert(copy.productions[k].inputs[1].amount == plant.spec_productionPoint.productionPoint.productions[k].inputs[1].amount) end refill(copy) near(hour(copy, 1), 84)
-- A preview does nothing, smoke only while it runs, and only switched when that changes
local smoke, calls = {}, 0 local setVis = setVisibility setVisibility = function(node, v) calls = calls + 1 node.isVisible = v end client[H.SPEC].smokeNode = smoke
copy.activeProductions = {copy.productions[1]} g_time = 5000 H.update() assert(smoke.isVisible and calls == 1) g_time = 7000 H.update() assert(calls == 1) copy.productions[1].status = 2 g_time = 9000 H.update() assert(not smoke.isVisible and calls == 2) setVisibility = setVis
H.onDelete(client) H.reset() H.update() assert(#errors == 0, errors[1])
