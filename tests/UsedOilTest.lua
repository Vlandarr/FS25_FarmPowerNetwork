-- The used oil generator with its own XML file: 8 l and 95 kWh an hour, one hour of room for electricity, the filler
local P, H, OIL, COOLANT, POWER = PowerStorage, StoragePowerPlant, 21, 22, 7
local MODE = {KEEP = 0, DIRECT_SELL = 1, AUTO_DELIVER = 2} ProductionPoint = {OUTPUT_MODE = MODE, PROD_STATUS = {RUNNING = 1}} PlaceablePropertyState = {CONSTRUCTION_PREVIEW = 9} PlaceableLoadingState = {ERROR = "error"} ToolType = {UNDEFINED = 0}
local NAMES = {ELECTRICCHARGE = POWER, ADS_USED_OIL = OIL, ADS_USED_COOLANT = COOLANT, STRAW = 9, WOODCHIPS = 8}
g_fillTypeManager = {getFillTypeIndexByName = function(_, name) return NAMES[name] end, getFillTypeNameByIndex = function() return "?" end, getFillTypeByIndex = function() return {pricePerLiter = 0.08} end}
local env = {timeAdjustment = 1} g_currentMission.environment = env g_currentMission.getNodeObject = function(_, node) return node.owner end
local added, pumping UsedOilTank = {add = function(p, node, type) assert(node and type == OIL) added = p end, remove = function() added = nil end, getIsPumping = function() return pumping == true end, setIsPumping = function(_, v) pumping = v end}
local logged = {} Logging.info = function(...) table.insert(logged, string.format(...)) end Logging.warning = Logging.info
local triggers = {} function addTrigger(node, name, target) triggers[node] = function(...) target[name](target, node, ...) end end function removeTrigger(node) triggers[node] = nil end
local function read(name, shared) local text = assert(io.open(ROOT .. "productions/" .. name)):read("*a"):gsub("<!%-%-.-%-%->", "") local v, n = {}, 0
    for b in text:gmatch("<production id=.-</production>") do local k = "placeable.productionPoint.productions.production(" .. n .. ")" n = n + 1 v[k .. "#cyclesPerHour"] = tonumber(b:match('cyclesPerHour="([%d.]+)"'))
        v[k .. ".inputs.input(0)#fillType"], v[k .. ".inputs.input(0)#amount"] = b:match('<input fillType="([%w_]+)" amount="([%d.]+)"') v[k .. ".outputs.output(0)#amount"] = tonumber(b:match('<output fillType="ELECTRICCHARGE" amount="([%d.]+)"')) v[k .. ".inputs.input(0)#amount"] = tonumber(v[k .. ".inputs.input(0)#amount"]) end
    local c = 0 for t, l in text:gmatch('<capacity fillType="([%w_]+)" capacity="(%d+)"') do local k = "placeable.productionPoint.storage.capacity(" .. c .. ")" c = c + 1 v[k .. "#fillType"], v[k .. "#capacity"] = t, 1 * (t == "ELECTRICCHARGE" and 5000 or l) end
    v["placeable.storagePowerPlant.filler#node"], v["placeable.storagePowerPlant.filler#fillType"] = text:find("<filler") and {} or nil, text:match('<filler [^>]*fillType="([%w_]+)"')
    if shared ~= nil then v["placeable.productionPoint.productions#sharedThroughputCapacity"] = shared end return v end
local function newPlant(name, savegame, shared)
    local plant = newObject(3000, 3000) plant.xmlFile, plant.isServer, plant[H.SPEC] = Xml.new(read(name or "usedOilGenerator.xml", shared)), true, {} plant.getName = function() return "plant" end plant.setLoadingState = function(s, state) s.state = state end
    H.onPreLoad(plant, savegame) if plant.state then return plant end local v = plant.xmlFile.values
    local cap = {} for i = 0, 2 do local k = "placeable.productionPoint.storage.capacity(" .. i .. ")" if v[k .. "#fillType"] then cap[NAMES[v[k .. "#fillType"]]] = v[k .. "#capacity"] end end
    local k = "placeable.productionPoint.productions.production(0)" local perHour = v[k .. "#cyclesPerHour"]
    plant.configFileName = ROOT .. "productions/" .. (name or "usedOilGenerator.xml") local point = {owningPlaceable = plant, level = {}, cap = cap, productions = {{cyclesPerMinute = perHour / 60, cyclesPerMonth = perHour * 24, inputs = {{type = NAMES[v[k .. ".inputs.input(0)#fillType"]], amount = v[k .. ".inputs.input(0)#amount"]}}, outputs = {{type = POWER, amount = v[k .. ".outputs.output(0)#amount"]}}}}, getOwnerFarmId = function() return plant.farmId end}
    point.setOutputDistributionMode = function(_, t, mode) point.mode = mode point.outputFillTypeIdsAutoDeliver = {[t] = mode == MODE.AUTO_DELIVER or nil} end
    point.storage = {getFillLevel = function(_, t) return point.level[t] or 0 end, getCapacity = function(_, t) return cap[t] end, setFillLevel = function(_, l, t) assert(l >= 0 and l <= cap[t] + 1e-6, l) point.level[t] = l end}
    plant.spec_productionPoint = {productionPoint = point} H.onLoad(plant, savegame) H.onFinalizePlacement(plant) return plant, point end
-- One hour of its output, whatever the file says. Lines that do not share add up
local plant, point = newPlant() assert(point.cap[POWER] == 95 and point.cap[OIL] == 946 and point.mode == MODE.DIRECT_SELL and #logged == 0) near(point.cap[OIL], 250 * 3.785411784, 0.5)
near(select(2, newPlant("heizoEPower.xml")).cap[POWER], 168) near(select(2, newPlant("heizoEPower.xml", nil, false)).cap[POWER], 336) H.reset() triggers = {} plant, point = newPlant()
-- Played through: production every step of game time, delivery at the full hour, steps up to 100 game seconds that do not meet the hour.
-- A step that does not fit makes nothing, the strictest the game could be.
local skid = newUnit(40, -4000) local function charge() return (P.getListTotals({skid})) end
g_currentMission.productionChainManager = {getProductionPointsForFarmId = function() return {point} end}
local function play(hours, step, isEarly) local waited, time, nextHour, line = 0, 0, 3600, point.productions[1] point.level = {[OIL] = 946, [POWER] = 0} fill(skid, 0)
    while time < hours * 3600 do time = time + step g_time = g_time + 1000
        local cycles = line.cyclesPerMinute * env.timeAdjustment * step / 60
        if (point.level[POWER] or 0) + cycles * 95 > 95 + 1e-9 then waited = waited + 1 else point.level[POWER] = point.level[POWER] + cycles * 95 point.level[OIL] = point.level[OIL] - cycles * 8 end
        if time >= nextHour then nextHour = nextHour + 3600 H.onHourChanged() P.deliverProductions() end if isEarly then H.update() end end
    return waited, 946 - point.level[OIL], charge() + point.level[POWER], time / 3600 end
point:setOutputDistributionMode(POWER, MODE.AUTO_DELIVER)
for days = 1, 3 do env.timeAdjustment = 1 / days H.onHourChanged() for _, step in ipairs({2, 7, 41, 100}) do
    local waited, oil, kWh, hours = play(20, step, true) assert(waited == 0, waited) near(oil, 8 * hours / days, 1e-6) near(kWh, 95 * hours / days, 1e-3)
    local late, less, made = play(20, step, false) assert(late <= 20 and made <= 95 * hours / days + 1e-3) near(made / less, 95 / 8, 1e-6) end end
-- Batteries full: tried early only once an hour, then it waits with one hour in its own room and uses no more oil
fill(skid, 50) point.level = {[OIL] = 946, [POWER] = 95} H.onHourChanged() local calls, deliver = 0, P.deliverProductions P.deliverProductions = function(...) calls = calls + 1 return deliver(...) end
for _ = 1, 50 do g_time = g_time + 1000 H.update() end assert(calls == 1) near(point.level[POWER], 95) H.onHourChanged() g_time = g_time + 1000 H.update() assert(calls == 2)
point:setOutputDistributionMode(POWER, MODE.DIRECT_SELL) H.onHourChanged() g_time = g_time + 1000 H.update() assert(calls == 2) P.deliverProductions = deliver
-- The filler belongs to it as long as it stands
assert(added == plant and next(triggers) == nil) H.onDelete(plant) assert(added == nil)
-- A client that joins learns the recipe and whether the hand pump runs
function streamWriteFloat32(s, v) s.last = s.last + 1 s.items[s.last] = {"float", v} end function streamReadFloat32(s) s.first = s.first + 1 return s.items[s.first - 1][2] end
local s, toClient, toServer = Stream.new(), {getIsServer = function() return false end}, {getIsServer = function() return true end} pumping = true
H.onWriteStream(plant, s, toClient) pumping = nil point.productions[1].inputs[1].amount = 0 H.onReadStream(plant, s, toServer) assert(point.productions[1].inputs[1].amount == 8 and pumping == true)
-- Loaded: the player's choice stays. Without the fill type it is not loaded, one line in the log
assert(select(2, newPlant(nil, {})).mode == nil) H.reset() NAMES.ADS_USED_OIL = nil logged = {} local broken = newPlant() assert(broken.state == "error" and #logged == 1 and logged[1]:find("ADS_USED_OIL")) assert(#errors == 0, errors[1])
