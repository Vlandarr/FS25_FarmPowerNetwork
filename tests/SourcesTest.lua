-- Without any inverter only the two plants of this mod charge storage, and what others hold in their own storage stays there.
local P, G, POWER = PowerStorage, PowerGenerators, 7
local function guard() return setmetatable({}, {__newindex = function(_, k) error("changed " .. k) end}) end
local chain = {} g_currentMission.productionChainManager = {getProductionPointsForFarmId = function(_, id) return chain[id] or {} end}
local function newPoint(file, farmId, level, mode) local storage = {level = level, getFillLevel = function(s, t) assert(t == POWER) return s.level end, setFillLevel = function(s, l, t) assert(t == POWER and l >= 0) s.level, s.isSet = l, true end}
    local place = newObject(-9000, 9000, farmId) place.configFileName = file
    local point = {getOwnerFarmId = function() return farmId end, storage = storage, owningPlaceable = place, outputFillTypeIdsAutoDeliver = {[POWER] = mode == "deliver" or nil}, outputFillTypeIdsDirectSell = {[POWER] = mode == "sell" or nil}, soldFillTypesToPayOut = guard()} chain[farmId] = chain[farmId] or {} table.insert(chain[farmId], point) return point end
local cabinet, skid = newUnit(6, 0, 0), newUnit(40, 5000, -5000) fill(cabinet, 0) fill(skid, 0) local function charge() return (P.getListTotals({cabinet, skid})) end
-- Others, from the map, other mods or the same file name elsewhere, whatever they are set to
local others = {} for _, file in ipairs({"data/placeables/planET/bga1MW/bga1MW.xml", "mods/FS25_biomassHeatingPlant/biomassHeatingPlant.xml", "mods/FS25_Other/productions/heizoEPower.xml", "productions/heizoEPower.xml"}) do for _, mode in ipairs({"deliver", "sell", "keep"}) do others[#others + 1] = newPoint(file, 1, 500, mode) end end
others[#others + 1] = newPoint(nil, 1, 500, "deliver") local orphan = newPoint("x", 1, 500, "deliver") orphan.owningPlaceable = nil
for _ = 1, 3 do P:onHourChanged() end near(charge(), 0) for _, point in ipairs(others) do assert(point.storage.level == 500 and not point.storage.isSet) end assert(not orphan.storage.isSet)
-- The two of this mod: without any inverter, anywhere, only when set to distribute
assert(next(P.getInverters()) == nil) local heizo = newPoint(ROOT .. "productions/heizoEPower.xml", 1, 168, "deliver") local oil = newPoint(ROOT .. "productions/usedOilGenerator.xml", 1, 95, "deliver") local selling = newPoint(ROOT .. "productions/usedOilGenerator.xml", 1, 95, "sell")
near(P.deliverProductions(), 263) near(charge(), 263) near(heizo.storage.level, 0) near(oil.storage.level, 0) near(selling.storage.level, 95) assert(cabinet.powerStorage.slots[1].bought == 0)
-- Not into what is switched off, not into what another farm owns, and what does not fit stays
cabinet.powerStorage.settings.isOff = true skid.powerStorage.settings.isOff = true P.invalidate() heizo.storage.level = 168 near(P.deliverProductions(), 0) near(heizo.storage.level, 168) cabinet.powerStorage.settings.isOff = false skid.powerStorage.settings.isOff = false P.invalidate()
local foreign = newPoint(ROOT .. "productions/heizoEPower.xml", 2, 168, "deliver") P.deliverProductions() near(foreign.storage.level, 168) near(charge(), 431)
fill(cabinet, 50) fill(skid, 50) heizo.storage.level = 168 near(P.deliverProductions(), 0) near(heizo.storage.level, 168) fill(skid, 49) near(P.deliverProductions(), 40) near(heizo.storage.level, 128)
-- What storage held stays when nothing may charge it any more; one line in the list lets another one in
local held = charge() for _ = 1, 5 do P:onHourChanged() end near(charge(), held)
-- The list names files that are there, and both are production items of this mod
local desc = assert(io.open(ROOT .. "modDesc.xml")):read("*a") assert(#P.CONFIG.POWER_SOURCES == 2) for _, file in ipairs(P.CONFIG.POWER_SOURCES) do assert(desc:find('storeItem xmlFilename="' .. file .. '"', 1, true)) local text = assert(io.open(ROOT .. file)):read("*a") assert(text:find('type="storagePowerPlant"') and text:find("ELECTRICCHARGE")) end
