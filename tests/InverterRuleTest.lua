-- Electricity without an inverter is lost: wind, sun and productions, in the game's own payout for wind and sun and a stand-in for
-- productions (their code can't be read). Every kWh is stored, sold or lost, once, and all other income stays.
local P, G, Q, W, C, ELECTRIC, OTHER = PowerStorage, PowerGenerators, PowerProductions, PowerWaste, PowerStorage.CONFIG, 7, 9
Season = {WINTER = 3} FarmlandManager = {NO_OWNER_FARM_ID = 0} math.clamp = math.clamp or function(v, a, b) return math.max(a, math.min(b, v)) end
for _, name in ipairs({"PlaceableIncomePerHour", "PlaceableSolarPanels", "PlaceableWindTurbine"}) do assert(loadstring(gameSource(name .. ".lua")))() end G.installHooks()
local env = {timeAdjustment = 1, isSunOn = true, currentSeason = 1, currentMonotonicDay = 5, currentHour = 12, daysPerPeriod = 1, weather = {getIsRaining = function() return false end}} g_currentMission.environment = env
local paid, sales, events = {}, {}, {} g_currentMission.addMoney = function(_, amount, farmId, kind) assert(kind == "property" and amount > 0) paid[farmId] = (paid[farmId] or 0) + amount end
g_server.broadcastEvent = function(_, event) table.insert(events, event) end PowerGrid.settleAll = function() end Logging.info = function() end
local chain = {} g_currentMission.productionChainManager = {getProductionPointsForFarmId = function(_, id) return chain[id] or {} end}
ProductionPoint, Object = {OUTPUT_MODE = {}}, {} local mt = {__index = ProductionPoint}
function ProductionPoint:updateProduction() for _, p in ipairs(self.productions) do for _, o in ipairs(p.outputs) do
    if o.sellDirectly then self.soldFillTypesToPayOut[o.type] = (self.soldFillTypesToPayOut[o.type] or 0) + o.amount else self.level[o.type] = (self.level[o.type] or 0) + o.amount end end end end
-- The game's hour: what is set to selling leaves the storage, and everything sold is paid
local function gameHour(point) for t in pairs(point.outputFillTypeIdsDirectSell) do point.soldFillTypesToPayOut[t] = (point.soldFillTypesToPayOut[t] or 0) + (point.level[t] or 0) point.level[t] = 0 end
    for t, a in pairs(point.soldFillTypesToPayOut) do sales[t] = (sales[t] or 0) + a point.soldFillTypesToPayOut[t] = 0 end end
function ProductionPoint:updateInfo(info) table.insert(info, {title = "game"}) end PlaceableInfoTrigger = {updateInfo = function() end}
for _, name in ipairs({"saveToXMLFile", "loadFromXMLFile", "writeStream", "readStream", "registerSavegameXMLPaths"}) do ProductionPoint[name] = function() end end InGameMenuProductionFrame = {updateMenuButtons = function() end} Q.installHooks() W.installHooks()
local function newPoint(x, isDirect, mode, farmId, file) local place = newObject(x, 0, farmId) place.configFileName, place.getName = file, function() return "plant" end
    local point = setmetatable({isServer = true, owningPlaceable = place, level = {}, soldFillTypesToPayOut = {}, getOwnerFarmId = function() return place.farmId end, getName = function() return "plant" end,
        productions = {{outputs = {{type = ELECTRIC, amount = 100, sellDirectly = isDirect}, {type = OTHER, amount = 5, sellDirectly = true}}}}, outputFillTypeIdsDirectSell = {[ELECTRIC] = mode == "sell" or nil}, outputFillTypeIdsAutoDeliver = {[ELECTRIC] = mode == "deliver" or nil}}, mt)
    point.storage = {getFillLevel = function(_, t) return point.level[t] or 0 end, setFillLevel = function(_, l, t) assert(l >= 0) point.level[t] = l end} chain[place.farmId] = chain[place.farmId] or {} table.insert(chain[place.farmId], point) return point end
local function newGenerator(wind, solar, fixed, x, farmId) local g = newObject(x or 0, 0, farmId) g.spec_incomePerHour = {incomePerHour = fixed or 0, isFinished = true} g.getIncomePerHour = PlaceableIncomePerHour.getIncomePerHour g.spec_placement = {testAreas = {}}
    if wind then local super = g.getIncomePerHour g.spec_windTurbine = {incomePerHour = wind, rotSpeedFactor = 1} g.getIncomePerHour = function(s) return PlaceableWindTurbine.getIncomePerHour(s, super) end end
    if solar then local super = g.getIncomePerHour g.spec_solarPanels = {incomePerHour = solar, hasSolarPanels = true} g.getIncomePerHour = function(s) return PlaceableSolarPanels.getIncomePerHour(s, super) end end return g end
local function charge(u) return u ~= nil and (P.getListTotals({u})) or 0 end
local function hour(source) paid, sales = {}, {} if source.productions ~= nil then source:updateProduction() P.deliverProductions() gameHour(source) else PlaceableIncomePerHour.onHourChanged(source) G.sendReceived() end end
-- Every source, every inverter, with and without storage, both sides of 100 m. All make 100 kWh, 35 as money.
C.PRODUCTIONS_CHARGE = true      -- as shipped it is off, see the end
local SOURCES = {{"wind", function() return newGenerator(35) end}, {"sun", function() return newGenerator(nil, 35) end}, {"sun on a rented house", function() return newGenerator(nil, 35, 60) end}, {"small sun", function() return newGenerator(nil, 35) end}, {"small sun on a rented house", function() return newGenerator(nil, 35, 60) end},
    {"biogas", function() return newPoint(0, true) end}, {"biogas set to store", function() local p = newPoint(0, true) p.psaDistributesPower = true return p end},
    {"own storage, selling", function() return newPoint(0, false, "sell") end}, {"own storage, distributing", function() return newPoint(0, false, "deliver") end}, {"own storage, storing", function() return newPoint(0, false, "keep") end}}
local cases = 0
for _, source in ipairs(SOURCES) do for _, packs in ipairs({0, 6, 40}) do for _, distance in ipairs({100, 100.1}) do for _, room in ipairs({0, 40, 300}) do for _, rule in ipairs({true, false}) do cases = cases + 1
    P.reset() W.reset() Q.reset() notices, events, chain = {}, {}, {} C.INVERTER_RULE, C.SOLAR_LIMIT = rule, source[1]:find("small") and 35 or 34.99 local unit = nil
    if packs > 0 then newInverter(distance, 0, 1, packs) end if room > 0 then unit = newUnit(6, distance) fill(unit, 50 - room / 6) end
    local s, before = source[2](), charge(unit) hour(s) local name = source[1] local label = string.format("%s, %d packs, %.1f m, %d kWh free, rule %s", name, packs, distance, room, tostring(rule))
    local inRange = packs > 0 and distance <= 100 local canSell, free = inRange and packs == 40, inRange and room or 0
    local stored, sold = charge(unit) - before, s.productions and (sales[ELECTRIC] or 0) or ((paid[1] or 0) - (s.spec_incomePerHour.incomePerHour)) / 0.35 local wantStored, wantSold
    if name == "own storage, storing" then wantStored, wantSold = 0, 0 assert(s.level[ELECTRIC] == 100, label) elseif name == "own storage, distributing" then wantStored, wantSold = math.min(free, 100), 0 near(s.level[ELECTRIC], 100 - stored)
    else local sells = canSell or not rule or name:find("small") ~= nil wantStored = (sells and (name == "biogas" or name == "own storage, selling")) and 0 or math.min(free, 100) wantSold = sells and 100 - wantStored or 0 end
    assert(math.abs(stored - wantStored) < 1e-6 and math.abs(sold - wantSold) < 1e-6, string.format("%s: stored %.1f, sold %.1f", label, stored, sold))
    if s.productions then near(sales[OTHER], 5) end                                         -- what is not electricity is sold as always
    local isKept = name == "own storage, storing" or name == "own storage, distributing" local isLost = not isKept and wantStored + wantSold < 100 - 1e-6 assert(#notices == (isLost and 1 or 0) and (not isLost or rule), label) if isLost then assert(notices[1]:find(inRange and "noSale" or "noInverter"), label) end
    hour(s) assert(#notices <= 1, "told once") if #events > 0 and isLost then local n = 0 for _, e in ipairs(events) do if e.hasInverter ~= nil then n = n + 1 end end assert(n == 1) end
    -- What the info box says agrees with it
    local info = {} if s.productions then s:updateInfo(info) assert(table.remove(info, 1).title == "game") else PlaceableInfoTrigger.updateInfo(s, info) end local text = info[1] and info[1].text or ""
    if isLost and stored == 0 and not inRange then assert(text:find("power_noInverter"), label .. text) elseif not isLost then assert(not text:find("Lost") or room > 0 and not canSell and rule, label .. text) end if name:find("small") and rule then assert(text == (stored + free > 0 and "psa_power_storedSold" or room > 0 and inRange and "psa_power_storedSold" or "psa_power_sold"), label .. text) end if not rule and not inRange then assert(text == "", label .. text) end
end end end end end assert(cases == 10 * 3 * 2 * 3 * 2)
-- Small solar panels: the limit is before the split over the days of a month, 0 is no exception, a very high one all solar. Never wind, nor both in one, nor productions
for _, c in ipairs({{40, 1, 40, true}, {40, 0.5, 40, true}, {40.1, 0.5, 40, false}, {79, 0.5, 40, false}, {1, 1, 0, false}, {978, 1, 1e6, true}}) do P.reset() W.reset() notices, C.INVERTER_RULE, C.SOLAR_LIMIT, env.timeAdjustment = {}, true, c[3], c[2]
    local g = newGenerator(nil, c[1]) hour(g) if c[4] then near(paid[1], c[1] * c[2]) assert(#notices == 0) else assert(paid[1] == nil and #notices == 1) end end env.timeAdjustment = 1
for _, g in ipairs({newGenerator(20), newGenerator(20, 20), newPoint(0, true)}) do W.reset() notices = {} hour(g) assert(paid[1] == nil and sales[ELECTRIC] == nil or sales[ELECTRIC] == 0) assert(#notices == 1) end
-- At a small inverter with full storage it earns what it would without any
P.reset() W.reset() notices, C.SOLAR_LIMIT = {}, 40 local full = newUnit(6, 5) fill(full, 50) newInverter(0, 0, 1, 6) hour(newGenerator(nil, 27)) near(paid[1], 27) near(charge(full), 300) assert(#notices == 0) env.isSunOn = false hour(newGenerator(nil, 27)) assert(paid[1] == nil and #notices == 0) env.isSunOn = true
-- The message: once for each, also after loading. One that is gone is not kept
P.reset() W.reset() notices = {} local big, wind2, gone = newGenerator(nil, 372), newGenerator(41), newGenerator(41) for _ = 1, 3 do hour(big) hour(wind2) hour(gone) end assert(#notices == 3)
local files, tree = {}, nil function createXMLFile(_, p) tree = {} files[p] = tree return tree end function setXMLString(f, k, v) f[k] = v end getXMLString = function(f, k) return f[k] end getXMLInt, getXMLFloat, setXMLInt, setXMLFloat = getXMLString, getXMLString, setXMLString, setXMLString function hasXMLProperty(f, k) return f[k .. "#uniqueId"] ~= nil end function saveXMLFile() end function delete() end
function fileExists(p) return files[p] ~= nil end function loadXMLFile(_, p) return files[p] end g_currentMission.placeableSystem = {placeables = {big, wind2}} W.save({savegameDirectory = "s7"}) W.reset() notices = {}
g_currentMission.missionInfo = {savegameDirectory = "new"} W.load() hour(big) assert(#notices == 1, "another savegame") W.reset() notices = {} g_currentMission.missionInfo.savegameDirectory = "s7" W.load() hour(big) hour(wind2) assert(#notices == 0) hour(gone) assert(#notices == 1)
g_currentMission.missionInfo.savegameDirectory = nil W.load() W.save({}) W.save(nil) g_currentMission.missionInfo = nil W.load() W.reset() C.SOLAR_LIMIT = 40
-- Income that is not electric, nobody's and other farms' things: as in the game
P.reset() C.INVERTER_RULE = true notices, chain = {}, {} local rent = newGenerator(nil, nil, 100) hour(rent) near(paid[1], 100) local house = newGenerator(nil, 50, 100) house.spec_solarPanels.hasSolarPanels = false hour(house) near(paid[1], 100) hour(newGenerator(35, nil, 0, 0, 0)) assert(next(paid) == nil and #notices == 0)
local site = newGenerator(35) site.spec_incomePerHour.isFinished = false hour(site) assert(next(paid) == nil and #notices == 0) local map = newPoint(0, true, nil, 0) hour(map) near(sales[ELECTRIC], 100)
-- Client: nothing is taken there. Another farm's inverter does not help
local copy = newPoint(0, true) copy.isServer = false hour(copy) near(sales[ELECTRIC], 100) copy.isServer = true newInverter(0, 0, 2) hour(copy) near(sales[ELECTRIC], 0) near(#notices, 1)
-- An inverter that comes before the hour is over still helps; one that is sold does not
W.reset() copy:updateProduction() local late = newInverter(0) paid, sales = {}, {} P.deliverProductions() gameHour(copy) near(sales[ELECTRIC], 100) copy:updateProduction() PowerInverter.remove(late) sales = {} P.deliverProductions() gameHour(copy) near(sales[ELECTRIC], 100)
-- Wind doesn't charge by the settings: sold at a large inverter, lost at a small one
P.reset() C.GENERATORS_CHARGE = false local unit = newUnit(6, 10) fill(unit, 0) newInverter(0, 0, 1, 6) hour(newGenerator(35)) assert(paid[1] == nil) near(charge(unit), 0) newInverter(0) hour(newGenerator(35)) near(paid[1], 35) C.GENERATORS_CHARGE = true
-- The two of this mod: never, only to sell, always
for _, file in ipairs(C.POWER_SOURCES) do for needs, want in pairs({never = {100, 100}, toSell = {0, 100}, always = {0, 0}}) do P.reset() chain, C.OWN_SOURCES_NEED_INVERTER = {}, needs local far = newUnit(40, 5000) fill(far, 50)
    local selling = newPoint(0, false, "sell", 1, ROOT .. file) hour(selling) near(sales[ELECTRIC], want[1]) fill(far, 0) local giving = newPoint(0, false, "deliver", 1, ROOT .. file) chain[1] = {giving} hour(giving) near(charge(far), want[2])
    newInverter(0) fill(far, 50) hour(selling) near(sales[ELECTRIC], 100) end end C.OWN_SOURCES_NEED_INVERTER = "never"
-- Selling what is stored: at a large inverter, above the level and the reserve, not what the grid charged, at the plain price
P.reset() chain = {} local a, b, skid, far = newUnit(6, 0), newUnit(6, 10), newUnit(40, 20), newUnit(6, 900) newInverter(0) newInverter(900, 0, 1, 6) local function sell() paid = {} return P.sellStored() end
for _, u in ipairs({a, b, skid, far}) do fill(u, 50) end near(sell(), 0) assert(next(paid) == nil, "off until it is set")
for _, u in ipairs({a, skid, far}) do u.powerStorage.settings.sellLevel = 80 end near(sell(), 460) near(paid[1], 460 * 0.35) near(charge(a), 240, 0.2) near(charge(b), 300) near(charge(skid), 1600, 1) near(charge(far), 300) near(sell(), 0, 2)
assert(a.powerStorage.slots[1].throughput > 0 and b.powerStorage.slots[1].throughput == 0)
fill(a, 50) for i = 1, 6 do a.powerStorage.slots[i].bought = 45 end near(sell(), 30, 0.1) for i = 1, 6 do near(a.powerStorage.slots[i].bought, 45) end fill(a, 50) a.powerStorage.settings.sellLevel, a.powerStorage.settings.reserve = 50, 50 near(sell(), 150, 0.1) near(sell(), 0, 1)
fill(a, 50) a.powerStorage.settings.isOff = true P.invalidate() near(sell(), 0) a.powerStorage.settings.isOff = false P.invalidate() skid.powerStorage.settings.sellLevel = 0 fill(a, 50) near(sell(), 150, 0.1)
for inverter in pairs(P.getInverters()) do PowerInverter.remove(inverter) end fill(a, 50) near(sell(), 0) newInverter(0, 0, 1, 6) near(sell(), 0, 0, "the small one can't") local lines = {} StorageSettings.addInfoLines(function(k, v) lines[k] = v end, a.powerStorage.settings, a) assert(lines.psa_info_sell == "psa_info_sellNoInverter")
-- Buying at night and selling by day: nothing of it is ever sold
P.reset() a = newUnit(6, 0) newInverter(0) fill(a, 0) a.powerStorage.settings.sellLevel = 50 for i = 1, 6 do local p = a.powerStorage.slots[i] p.charge, p.bought = 40, 40 end for _ = 1, 5 do near(sell(), 0) end
-- The message in the network: only for the farm it is about, on the client once
local s, before = Stream.new(), #notices PowerWasteEvent.new(1, "x", true):writeStream(s) PowerWasteEvent.emptyNew():readStream(s, {getIsServer = function() return true end}) assert(#notices == before + 1 and s.first == s.last + 1) PowerWasteEvent.new(2, "x", true):run() assert(#notices == before + 1)
-- Info box for a turbine that has none: near it, own farm, on foot
local shown, boxes = 0, 0 InfoDisplayKeyValueBox = {} local lines = {} g_currentMission.hud = {infoDisplay = {createBox = function() boxes = boxes + 1 return {clear = function() lines = {} end, setTitle = function() end, addLine = function(_, k, v) lines[#lines + 1] = v end, showNextFrame = function() shown = shown + 1 end} end, destroyBox = function() boxes = boxes - 1 end}}
P.reset() local wind = newGenerator(35, nil, 0, 0) wind.getName = function() return "w" end g_currentMission.placeableSystem = {placeables = {wind, rent}} g_localPlayer = {rootNode = {x = 3, y = 0, z = 0}} g_time = g_time + 1000 W.update() assert(shown == 1 and boxes == 1 and lines[1]:find("noInverter"))
g_localPlayer.rootNode.x = 30 g_time = g_time + 1000 W.update() assert(shown == 1) g_localPlayer.rootNode.x, wind.farmId = 3, 2 g_time = g_time + 1000 W.update() assert(shown == 1) W.reset() assert(boxes == 0) g_localPlayer = nil
-- Settings: a file of 0.1.0.17 keeps its values and gets the new line, and off is off
local values, written = {["powerStorage.windAndSolar#chargeStorage"] = true, ["powerStorage.calendarAgeing#factor"] = 0.5}, 0 function getUserProfileAppPath() return "" end function fileExists() return true end function createFolder() end function loadXMLFile() return 1 end function getXMLBool(_, k) return values[k] end getXMLFloat = getXMLBool function setXMLBool(_, k, v) values[k] = v end setXMLFloat = setXMLBool function saveXMLFile() written = written + 1 end function delete() end
C.INVERTER_RULE = true P.loadSettings() assert(written == 1 and values["powerStorage.inverterRule#solarLimit"] == 40 and values["powerStorage.inverterRule#isOn"] == true and C.CALENDAR_FACTOR == 0.5) values["powerStorage.inverterRule#isOn"] = false P.loadSettings() assert(written == 1 and C.INVERTER_RULE == false)
-- On the ground: ADS is told of a wall only for one that hangs on it. The pallet sets up the new one, the old one goes back to the same pallet
local told = 0 ADS.ADS_WallMount = {initialize = function() told = told + 1 end} local function load(isStanding) local i = newInverter(0) i.xmlFile.values["placeable.powerInverter#isStanding"] = isStanding told = 0 PowerInverter.onLoad(i) return told end assert(load(true) == 0 and load(nil) == 1)
local function read(name) return assert(io.open(ROOT .. "storage/" .. name)):read("*a") end local ground, wall, pallet = read("inverterLargeGround.xml"), read("inverterLarge.xml"), read("inverterLargeTransport.xml")
assert(ground:find('isStanding="true"') and not wall:find("isStanding") and pallet:find('placeable="storage/inverterLargeGround.xml"') and not pallet:find("onWall") and read("inverterTransport.xml"):find('onWall="true"')) for _, text in ipairs({ground, wall}) do assert(text:find('pallet="storage/inverterLargeTransport.xml"') and text:find('sellsPower="true"') and text:find('maxPacks="40"')) end assert(not read("inverter.xml"):find("sellsPower"))
assert(#errors == 0, errors[1])
