-- How far inverters reach, which of them work as one, and what they do for greenhouses and productions in range
local P, I, U, D, C, W = PowerStorage, PowerInverter, PowerUsage, StorageDelivery, PowerStorage.CONFIG, WaterPump
local function count(x, farm) return #P.getPlaceAt(farm or 1, x, 0).near end
local function charging(x) return #P.getPlaceAt(1, x, 0).charging end
-- On its own: a 12 kW one for the 90 kWh cabinet, 50 m, it can't sell
local box, small, large = newInverter(0, 0, 1, 6, 50), newUnit(6, 50, 0, 1, 1500, "BP15"), newUnit(8, 60) fill(small, 10) fill(large, 10)
assert(count(50) == 1 and count(51) == 0 and count(-50) == 1 and P.getPlaceAt(1, 0, 0).near[1] == small and not P.getIsAtSellingInverter(small)) assert(charging(0) == 1)
moveTo(large, 45) assert(count(0) == 2 and charging(0) == 1) moveTo(large, 60)
-- A 100 kW one within 100 m: the two are one, whatever is in range of either of them reaches the storage of both
local inverter = newInverter(-40, 0, 1, 8) assert(count(60) == 2 and count(61) == 0 and count(-140) == 2 and count(-141) == 0 and charging(0) == 2)
-- The larger range counts, from either side, up to its edge. Beyond it each is on its own.
moveTo(inverter, -100) assert(count(-200) == 1 and count(50) == 1) moveTo(inverter, -101) assert(count(-200) == 0 and count(50) == 1)
moveTo(large, -101) assert(count(50) == 1 and P.getPlaceAt(1, 50, 0).near[1] == small and P.getPlaceAt(1, -200, 0).near[1] == large) moveTo(inverter, -100) assert(count(50) == 2) moveTo(inverter, -40) moveTo(large, 60)
-- In a row, and it doesn't matter which was there first. 200 m further on none of them is in range of the first.
moveTo(inverter, -100) moveTo(large, -190) assert(count(50) == 2) local second = newInverter(145, 0, 1, 40, 150) assert(count(295) == 2 and count(296) == 0 and count(-200) == 2)
P.removeInverter(box) assert(count(-200) == 1 and count(295) == 1) P.addInverter(box) assert(count(295) == 2)
-- Not with those of another farm
local other = newInverter(200, 0, 2, 8) assert(count(200, 2) == 0) P.removeInverter(other)
-- A 350 kW one sells what a cabinet at the far end holds. Without it nobody does, and a skid isn't charged any more.
assert(P.getIsAtSellingInverter(large) and P.getIsAtSellingInverter(small)) local skid = newUnit(40, -195) fill(skid, 10) assert(count(50) == 3) P.removeInverter(second) assert(not P.getIsAtSellingInverter(large) and count(50) == 3 and charging(50) == 2) P.removeUnit(skid)
moveTo(inverter, -40) moveTo(large, 60)
-- Lamp and info box: what can be reached there, also when only the inverter next to it can take it
P.removeUnit(small) moveTo(large, 40) assert(#P.getInverterUnits(box) == 1 and I.getLamp(box, {}) == "lampRun") fill(large, 0) assert(I.getLamp(box, {}) == "lampGrid") fill(large, 10)
local function getInfo() local info, lines = {}, {} I.updateInfo(box, function() end, info) for _, line in ipairs(info) do lines[line.title] = line.text end return lines end
assert(getInfo().psa_inverter_storage == "1, 80 / 400 kWh" and getInfo().psa_inverter_range == "50 m" and getInfo().psa_inverter_tooLarge == nil and getInfo().psa_box_water == nil and getInfo().psa_menu_enhanced == nil)
C.ENHANCED_POWER = true assert(getInfo().psa_menu_enhanced == "ui_on") C.ENHANCED_POWER = false
P.removeInverter(inverter) assert(I.getLamp(box, {}) == "lampRun" and getInfo().psa_inverter_tooLarge == "1" and getInfo().psa_inverter_storage == "1, 80 / 400 kWh") P.addInverter(inverter) moveTo(inverter, -90) moveTo(large, -60)

-- Greenhouses: pump and greenhouse in range of the same network, a quarter of the tank, 1,000 l an hour, 20 kWh for them.
-- The storage is at the linked inverter: the batteries give 20 for 20
local WATER = 9 g_fillTypeManager.getFillTypeIndexByName = function(_, name) return ({ELECTRICCHARGE = 7, WATER = WATER})[name] end
Object, Storage = {}, nil local STORAGE = {getIsFillTypeSupported = function(s, t) return s.levels[t] ~= nil end, getFillLevel = function(s, t) return s.levels[t] end, getCapacity = function(s) return s.capacity end,
    getFreeCapacity = function(s, t) return s.capacity - s.levels[t] end, setFillLevel = function(s, level, t) assert(level <= s.capacity) s.levels[t] = level end}
local points = {} g_currentMission.productionChainManager = {getProductionPointsForFarmId = function(_, farmId) local list = {} for _, p in ipairs(points) do if p:getOwnerFarmId() == farmId then table.insert(list, p) end end return list end}
local function newPoint(x, level, isGreenhouse) local place = newObject(x, 0) place.spec_greenhouse = isGreenhouse ~= false and {} or nil
    local point = {isServer = true, owningPlaceable = place, productionCostsToClaim = 0, storage = setmetatable({capacity = 40000, levels = {[WATER] = level}}, {__index = STORAGE}), getOwnerFarmId = function() return place.farmId end}
    table.insert(points, point) return point end
local house, bakery = newPoint(45, 0), newPoint(45, 0, false) fill(large, 40)
local function stored() return (P.getListTotals({large})) end local function water() return house.storage.levels[WATER] end
U.passHour() near(water(), 0) local pump = newObject(-95, 0) W.onFinalizePlacement(pump) assert(getInfo().psa_box_water == "psa_box_hasPump")
U.passHour() near(water(), 1000) near(stored(), 300) near(U.getKW(1), 20) near(bakery.storage.levels[WATER], 0)
house.storage.levels[WATER] = 9600 U.passHour() near(water(), 10000) near(stored(), 292) U.passHour() near(water(), 10000) near(stored(), 292, 1e-3) near(U.getKW(1), 0)
-- An inverter that is no hybrid one does the same. Pump or greenhouse out of range: nothing
P.removeInverter(box) moveTo(house.owningPlaceable, 9) house.storage.levels[WATER] = 0 U.passHour() near(water(), 1000) near(stored(), 272) moveTo(house.owningPlaceable, 11) U.passHour() near(water(), 1000) P.addInverter(box) moveTo(house.owningPlaceable, 51) U.passHour() near(water(), 1000) moveTo(house.owningPlaceable, 45)
W.onDelete(pump) moveTo(pump, -191) W.onFinalizePlacement(pump) assert(not P.getPlaceOf(house.owningPlaceable).hasPump and P.getPlaceOf(house.owningPlaceable).hasInverter and getInfo().psa_box_water == nil) U.passHour() near(water(), 1000) W.onDelete(pump) moveTo(pump, -190) W.onFinalizePlacement(pump) house.storage.levels[WATER] = 0
-- Down to the reserve, no further, and then as much as there is power for
large.powerStorage.settings.reserve = 50 fill(large, 26) U.passHour() near(water(), 400, 1) near(stored(), 200, 0.1) U.passHour() near(water(), 400, 1)
-- The info box says why there is no water: at the reserve, switched off, or no storage in range
local function waterLine() P.invalidate() return getInfo().psa_box_water end
assert(waterLine() == "psa_box_noPower") large.powerStorage.settings.reserve = 0 assert(waterLine() == "psa_box_hasPump")
large.powerStorage.settings.isOff = true assert(waterLine() == "psa_box_noPower") large.powerStorage.settings.isOff = false assert(waterLine() == "psa_box_hasPump")
P.removeUnit(large) assert(waterLine() == "psa_box_noPower") U.passHour() near(water(), 400, 1) P.addUnit(large) assert(waterLine() == "psa_box_hasPump") points = {}

-- Enhanced power usage: 90 % of the running costs, at the day price, while it is on and an inverter is in range
ProductionPoint = {updateProduction = function(self, costs) if self.isPaid then self.productionCostsToClaim, self.isPaid = 0, nil end self.productionCostsToClaim = self.productionCostsToClaim + costs return "done" end} U.installHooks() U.installHooks()
PowerTariff.getPrices = function() return 0.5, 0.25 end C.LOG_PRODUCTIONS = false
local settled = 0 PowerGrid.settleAll = function() settled = settled + 1 end
local mill = newPoint(40, 0, false) local function run(costs) assert(ProductionPoint.updateProduction(mill, costs) == "done") end fill(large, 40)
run(10) near(mill.productionCostsToClaim, 10) mill.productionCostsToClaim = 0 C.ENHANCED_POWER = true
for _ = 1, 10 do run(1) end near(mill.productionCostsToClaim, 1) near(stored(), 320) U.passHour() near(mill.productionCostsToClaim, 1) near(stored(), 302) near(U.getKW(1), 18) assert(settled == 1) U.passHour() near(stored(), 302, 1e-3) near(U.getKW(1), 0)
-- Paid by the game in between: only what is new counts
mill.isPaid = true run(0.5) near(mill.productionCostsToClaim, 0.05) U.settle() near(stored(), 301.1, 1e-3) mill.productionCostsToClaim = 0
-- Not enough stored: the rest is paid in money, and all in the network get the same share
fill(large, 1) local dairy = newPoint(-150, 0, false) mill, dairy = dairy, mill run(10) mill, dairy = dairy, mill run(30) U.passHour() near(stored(), 0) near(mill.productionCostsToClaim, 30 - 27 * 8 / 72) near(dairy.productionCostsToClaim, 1 + 9 * (1 - 8 / 72))
-- No inverter in range, no farm, a client: as always
mill.productionCostsToClaim = 0 moveTo(mill.owningPlaceable, 51) run(10) near(mill.productionCostsToClaim, 10) moveTo(mill.owningPlaceable, 40) mill.owningPlaceable.farmId = 0 run(10) near(mill.productionCostsToClaim, 20) mill.owningPlaceable.farmId = 1 mill.isServer = false run(10) near(mill.productionCostsToClaim, 30) mill.isServer = true
-- Sold before the hour is over: nothing is left behind
fill(large, 40) run(10) mill.isDeleted = true U.passHour() near(stored(), 320) mill.isDeleted = nil

-- The switch: the host or an admin, everyone gets to know, and it is kept in the settings file
local events, saved = {}, {} g_server.broadcastEvent = function(_, event) table.insert(events, event) end
function getUserProfileAppPath() return "/profile/" end function fileExists() return true end function createFolder() end function loadXMLFile() return 5 end function saveXMLFile(file) saved.file = file end function delete() end function setXMLBool(_, key, value) saved[key] = value end
mill.productionCostsToClaim = 0 run(10) U.setEnhanced(false) near(stored(), 302) assert(C.ENHANCED_POWER == false and saved["powerStorage.enhancedPowerUsage#isOn"] == false and saved.file == 5 and #events == 1) U.setEnhanced(false) assert(#events == 1)
local isMaster = false g_currentMission.userManager = {getUserByConnection = function() return {getIsMasterUser = function() return isMaster end} end}
local function send(isOn, fromServer) local s, event = Stream.new(), PowerUsageEvent.new(isOn) event:writeStream(s) setmetatable({}, {__index = PowerUsageEvent}):readStream(s, {getIsServer = function() return fromServer end}) assert(s.first == s.last + 1) end
send(true, false) assert(C.ENHANCED_POWER == false) isMaster = true send(true, false) assert(C.ENHANCED_POWER == true and #events == 2)
local server = g_server g_server = nil assert(not U.getMayChange()) g_currentMission.isMasterUser = true assert(U.getMayChange()) send(false, true) assert(C.ENHANCED_POWER == false) local sent g_client = {getServerConnection = function() return {sendEvent = function(_, e) sent = e end} end} U.setEnhanced(true) assert(sent.isOn and C.ENHANCED_POWER == false) g_server = server

-- In the game's settings: a heading, a switch and a choice, once, as copies of the game's own
local created = 0 local function newElement(name, elements) local e = {name = name, elements = elements or {}} e.clone = function(self, parent) created = created + 1 local copies = {} for i, child in ipairs(self.elements) do copies[i] = child:clone() end local copy = newElement(self.name, copies) copy.isCopy = true if parent then table.insert(parent.elements, copy) end return copy end
    e.setText = function(self, text) self.text = text end e.setCallback = function(self, name, func) self[name] = self.target[func] end e.setState = function(self, state) self.state = state end e.setDisabled = function(self, is) self.disabled = is end e.setTexts = function(self, texts) self.texts = texts end e.invalidateLayout = function() e.laidOut = (e.laidOut or 0) + 1 end return e end
newElement = setfenv(newElement, setmetatable({newElement = function(...) return newElement(...) end}, {__index = _G}))
local layout, template = newElement("layout", {newElement("sectionHeader"), newElement("sectionHeader")}), newElement("box", {newElement("switch", {newElement("tooltip")}), newElement("label")})
local voice = newElement("box", {newElement("choice", {newElement("tooltip")}), newElement("label")})
local page = {name = "settings", gameSettingsLayout = layout, checkWoodHarvesterAutoCutBox = template, multiVolumeVoiceBox = voice, controlsList = {}} InGameMenu, g_gui, BinaryOptionElement = {}, {screenControllers = {}}, {STATE_LEFT = 1, STATE_RIGHT = 2} g_gui.screenControllers[InGameMenu] = {pageSettings = page}
InGameMenuSettingsFrame = {onFrameOpen = function() end} local ids, loaded = 0, {} FocusManager = {serveAutoFocusId = function() ids = ids + 1 return "f" .. ids end, setGui = function() end, currentFocusData = {idToElementMapping = {}}, loadElementFromCustomValues = function(_, e) table.insert(loaded, e) FocusManager.currentFocusData.idToElementMapping[e.focusId] = e return true end}
PowerMenu.installHooks() PowerMenu.installHooks() assert(#layout.elements == 5 and #page.controlsList == 3 and layout.elements[3].text == "psa_menu_title" and PowerMenu.name == "settings")
local switch = layout.elements[4].elements[1] assert(layout.elements[4].elements[2].text == "psa_menu_enhanced" and switch.elements[1].text ~= nil and switch.focusId ~= template.elements[1].focusId)
InGameMenuSettingsFrame.onFrameOpen(page) assert(switch.state == 1 and switch.disabled == false) switch.onClickCallback(switch.target, 2, switch) assert(C.ENHANCED_POWER == true) InGameMenuSettingsFrame.onFrameOpen(page) assert(switch.state == 2)
FocusManager.setGui(FocusManager, "other") assert(#loaded == 0) FocusManager.setGui(FocusManager, "settings") FocusManager.setGui(FocusManager, "settings") assert(#loaded == 3)
-- How long the ring stays: 3 minutes unless something else is chosen, of this player only and kept
local choice = layout.elements[5].elements[1] assert(choice.name == "choice" and #choice.texts == 3 and layout.elements[5].elements[2].text == "psa_menu_ring" and choice.elements[1].text == "psa_menu_ringHelp" and C.RING_MINUTES == 3 and choice.state == 1 and choice.disabled == false and choice.focusId ~= switch.focusId)
events, saved = {}, {} function setXMLFloat(_, key, value) saved[key] = value end choice.onClickCallback(choice.target, 3, choice) assert(C.RING_MINUTES == 10 and saved["powerStorage.rangeRing#minutes"] == 10 and saved.file == 5 and #events == 0)
g_server = nil choice.onClickCallback(choice.target, 2, choice) assert(C.RING_MINUTES == 5 and saved["powerStorage.rangeRing#minutes"] == 5) InGameMenuSettingsFrame.onFrameOpen(page) assert(choice.state == 2)
for minutes, state in pairs({[1] = 1, [3] = 1, [4] = 2, [10] = 3, [60] = 3}) do C.RING_MINUTES = minutes PowerMenu.refresh() assert(choice.state == state, minutes) end C.RING_MINUTES = 3 g_server = server

-- Bought for a wall or with a stand: that is what it becomes, and what it is packed into again
local XML = {["vehicle.storageDelivery#mountPoint"] = {}, ["vehicle.storageDelivery.option(0)#placeable"] = "wall.xml", ["vehicle.storageDelivery.option(0)#onWall"] = true, ["vehicle.storageDelivery.option(1)#placeable"] = "ground.xml"}
local function newPallet(design) local pallet = newObject(0) pallet.baseDirectory, pallet.configurations, pallet.xmlFile, pallet[D.SPEC or "spec_PSA.storageDelivery"] = "mod/", design and {design = design} or {}, Xml.new(XML), {} D.installHooks = function() return true end D.onLoad(pallet) return pallet["spec_PSA.storageDelivery"] end
local one, two = newPallet(1), newPallet(2) assert(one.placeable:find("wall.xml", 1, true) and one.isOnWall == true and two.placeable:find("ground.xml", 1, true) and two.isOnWall == false and newPallet().isOnWall == true)
local set = {} local data = {setConfigurations = function(_, c) set.now = c end, setBoughtConfigurations = function(_, c) set.bought = c end} D.copyToPallet(box, data, {}) assert(set.now.design == 2 and set.bought.design[2]) set = {} D.copyToPallet(inverter, data, {}) assert(next(set.now) == nil)
