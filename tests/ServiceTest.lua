-- Filter, battery tester, workshop and markers at the open unit, one and two players
local P, C, S, K = PowerStorage, StorageCare, StorageService, StorageControls
P.CONFIG.UPKEEP = true C.PAID_SERVICE = true
g_i18n.formatMoney = function(_, v) return "$" .. v end
local refused, warned, given = 0, nil, nil
local function part(state, farm) local item = newObject(0, 0, farm) item.part = state item.isVehicleSaved = true return item end
local function hand(item) return {isAdsTool = true, getCanisterVehicle = function() return item end} end
ADS.ADS_Canisters = {FEEDBACK = {PART_UNAVAILABLE = 1}, CARTRIDGE_HAND_FILENAME = "", isGrippable = function() end, canUsePickupPoint = function() end, getTakeInHandText = function() end, getHandToolFilenameFor = function() end, applyCarryVisuals = function() end,
    isCanisterHandTool = function(t) return t.isAdsTool == true end, canTakeIntoHands = function(p) return p.tool == nil end, sendFeedback = function() refused = refused + 1 end, gripServer = function() end,
    storeHeldServer = function(p, t) if p.tool ~= t then return false end p.tool = nil return true end, clearStoredServer = function() end}
local canSpawn = true
ADS.ADS_ConsumablePack = {getPartState = function(item) return item.part end, spawnPartIntoHandsServer = function(p, unit, key, state) assert(key == "airFilter" and not C.get(unit).hasFilter) if not canSpawn then return false end p.tool = hand(part(state, 1)) return true end}
local testerRuns = 0 ADS.ADS_BatteryTester = {getSpec = function(t) return t.tester end, onUpdate = function(t) testerRuns = testerRuns + 1 g_inputBinding:setActionEventActive(t.tester.actionId, false) end} ADS.ADS_Maintenance = {getGradedConsumablePrice = function() return 50 end, getFluidPricePerLiter = function() return 6.5 end}
ADS.g_i18n = {getText = function(_, key) return key end}
local hoseSent ADS.ADS_DrainHose = {getSpec = function(t) return t.hose end, getTool = function() end, hasHose = function() end, getOffset = function() end} ADS.ADS_DrainHoseEvent = {send = function(unit, key, action) hoseSent = action end}
for name, list in pairs({ADS_FieldDrain = {"receive", "isActive"}, ADS_ServicePoints = {"getDrainPosition", "getDrainOutletOffset", "getOffsetPosition", "canAccess", "getDrainVehicleBlockKey", "isDrainWithinReach"}, ADS_Consumables = {"getFluidRoomLiters", "drainFluid"}, ADS_ConsumableActionEvent = {"refreshDialogs"}, ADS_EffectSyncEvent = {"send"}}) do ADS[name] = {} for _, f in ipairs(list) do ADS[name][f] = function() end end end
ADS.ADS_ServicePointHud = {getWorldControlFocus = function() end, activateWorldControl = function() end, drawStationMarker = function() end, draw = function() end, syncDrainHose = function() end, getFocus = function() end}
assert(K.installHooks() and S.installHooks())
local money = 5000 g_currentMission.getMoney = function() return money end g_currentMission.addMoney = function(_, v) money = money + v end g_currentMission.showBlinkingWarning = function(_, text) warned = text end
g_currentMission.environment = {daysPerPeriod = 1} g_currentMission.vehicleSystem = {vehicles = {}}
local function newPlayer(farmId) return {farmId = farmId, rootNode = {x = 0, y = 0, z = 1}, getHeldHandTool = function(p) return p.tool end, getAreHandsHoldingObject = function() return false end, getIsInVehicle = function() return false end} end
local one, two, stranger = newPlayer(1), newPlayer(1), newPlayer(2)
local unit = newUnit(6) for k, v in pairs({["#switchNode"] = {x = 0, y = 0.6, z = 0.1}, ["#node"] = {x = 0, y = 1.655, z = 0.1}, ["#door"] = 1}) do unit.xmlFile.values["placeable.batteryStorage.panel" .. k] = v end
PlaceableBatteryStorage.onDelete(unit) PlaceableBatteryStorage.onLoad(unit) PlaceableBatteryStorage.onFinalizePlacement(unit) fill(unit, 20)
local care, settings = unit.powerStorage.care, unit.powerStorage.settings
local function ask(action, player) return K.requestServer(player or one, action, unit, 1) end
-- Closed door, other farm, too far
assert(not ask(K.FILTER) and not ask(K.SERVICE)) PlaceableBatteryStorage.setDoor(unit, 1, true) assert(not ask(K.FILTER, stranger)) one.rootNode.z = 9 assert(not ask(K.FILTER)) one.rootNode.z = 1
-- Out, one filter for two players, cleaned as ADS does, back in
care.clogging, care.fixed = 0.8, 0.3 assert(ask(K.FILTER) and not care.hasFilter and not ask(K.FILTER, two) and two.tool == nil)
local loose = one.tool:getCanisterVehicle() assert(loose.part.grade == "S" and loose.part.quality == "ORIGINAL" and loose.part.clogging == 0.8 and loose.part.permanentClogging == 0.3 and loose.part.targetId == "airFilter") near(C.getWearFactor(care), 2)
loose.part.clogging = 0.3 assert(ask(K.FILTER) and one.tool == nil and loose.isDeleted and not loose.isVehicleSaved and care.hasFilter) near(care.clogging, 0.3) near(care.fixed, 0.3) near(C.getWearFactor(care), 1)
one.tool = hand(part({targetId = "airFilter", grade = "S", quality = "PREMIUM", clogging = 0, permanentClogging = 0}, 1)) assert(not ask(K.FILTER), "there is one") C.setFilter(unit, nil)
two.tool = hand(part({targetId = "airFilter", grade = "M", quality = "PREMIUM"}, 1)) assert(not ask(K.FILTER, two), "size") two.tool = hand(part({targetId = "battery", grade = "S"}, 1)) assert(not ask(K.FILTER, two)) two.tool = hand(part({targetId = "airFilter", grade = "S"}, 2)) assert(not ask(K.FILTER, two), "farm")
assert(ask(K.FILTER) and care.quality == 3) canSpawn = false one.tool, two.tool = nil, nil care.clogging = 0.4 assert(not ask(K.FILTER) and care.hasFilter and care.clogging == 0.4) canSpawn = true
-- Balancing: seconds with the tester, stops when the player leaves or puts it away
care.months = 18 C.apply(unit) assert(not ask(K.BALANCE), "tester") local tester = {tester = {actionId = 3}} one.tool = tester assert(ask(K.BALANCE) and not ask(K.BALANCE)) S.update(3000) near(care.months, 18) one.tool = nil S.update(3000) near(care.months, 18)
one.tool = tester assert(ask(K.BALANCE)) one.rootNode.z = 9 S.update(6000) near(care.months, 18) one.rootNode.z = 1 assert(ask(K.BALANCE)) S.update(3000) S.update(3000) near(care.months, 0) near(P.getCapacity(unit.powerStorage.slots[1]), 50) assert(not ask(K.BALANCE)) one.tool = nil
-- Markers by what is in the hands. No fill point and no overlap of what is shown at once
g_localPlayer = one g_cameraManager = {getActiveCamera = function() return {x = 0, y = 1.6, z = 5} end} g_gui = {getIsGuiVisible = function() return false end} g_inputBinding = {setActionEventText = function() end, setActionEventActive = function(_, id, on) given = {id, on} end}
local aimed = nil projectTest = function(x, y, z) if aimed == nil or math.abs(y - aimed) < 0.02 and math.abs(x) < 0.01 then return 0.5, 0.5 end return 0.5 + x, 0.5 + y / 10 end
g_time = 5000 local hud = ADS.ADS_ServicePointHud local function look(y) aimed = y g_time = g_time + 1000 K.reset() hud.draw() return hud.getWorldControlFocus(one, true) end

care.level, care.age, care.clogging = 0.6, 0.2, 0.7
local point = look(1.655 - 0.325) assert(point.action == K.FILTER and point.text:find("filterTake"), point and point.text) point = look(1.655 - 0.1) assert(point.action == K.SERVICE and point.text == "psa_care_service")
point = look(1.655 - 0.485) assert(point.action == K.HOSE and point.text:find("psa_care_switchOff")) K.request(one, point) assert(hoseSent == nil and warned == "psa_care_switchOff") settings.isOff = true point = look(1.655 - 0.485) assert(point.text:find("ads_drain_hose_take")) K.request(one, point) assert(hoseSent == "take")
assert(look(1.655 + 0.15) == nil, "the fill point is only there for coolant")
point = look(0.6) assert(point.action == K.SETTING and point.index == 1, "the switch is only a switch")
one.tool = {hose = {vehicle = unit}} point = look(1.655 - 0.485) assert(point.action == K.HOSE and point.returning and point.tool == one.tool) K.request(one, point) assert(hoseSent == "return") assert(look(1.655 - 0.325) == nil and look(0.6) == nil)
one.tool = tester care.months = 13 point = look(1.655 - 0.1) assert(point.action == K.BALANCE and point.text == "psa_care_balance")
-- ADS turns the button off with every update of the tester, ours is on again before anyone sees it; aimed elsewhere it stays off
ADS.ADS_BatteryTester.onUpdate(tester) assert(testerRuns == 1 and given[1] == 3 and given[2] == true) ADS.ADS_BatteryTester.onUpdate({tester = {actionId = 4}}) assert(given[1] == 4 and given[2] == false)
 hud.activateWorldControl(one, point, point.label, tester, true) g_time = g_time - 1000 assert(look(1.655 - 0.1).text == "psa_care_balanceRunning") S.update(5000) near(care.months, 0)
one.tool = {} assert(look(1.655 - 0.1) == nil) one.tool = nil PlaceableBatteryStorage.setDoor(unit, 1, false) assert(look(1.655 - 0.325) == nil) assert(not ask(K.FILTER)) PlaceableBatteryStorage.setDoor(unit, 1, true)
-- Workshop from the marker: asked first, only paid once
local text, yes, info YesNoDialog = {show = function(callback, target, t) text = t yes = function(v) callback(target, v) end end} InfoDialog = {show = function(t) info = t end}
point = look(1.655 - 0.1) K.request(one, point) assert(text:find("psa_care_total") and text:find("psa_care_jobTopUp") and text:find("psa_care_jobFilter")) yes(false) assert(money == 5000) yes(true) local after = money assert(after < 5000 and care.level == 1 and care.clogging == 0) yes(true) assert(money == after)
K.request(one, look(1.655 - 0.1)) assert(info:find("psa_care_serviceNone")) care.clogging = 1 money = 1 K.request(one, look(1.655 - 0.1)) assert(info:find("psa_care_noMoney") and care.clogging == 1)
-- Upkeep off: as before
P.CONFIG.UPKEEP = false assert(look(1.655 - 0.1) == nil and look(1.655 - 0.325).action == K.TAKE and not ask(K.FILTER)) assert(look(0.6).action == K.SETTING) P.CONFIG.UPKEEP = true
-- The request over the network
local event, stream = StorageControlEvent.new(unit, K.SERVICE, 1, false), Stream.new() money = 5000 event:writeStream(stream) g_currentMission.playerSystem = {getPlayerByConnection = function() return two end}
setmetatable({}, {__index = StorageControlEvent}):readStream(stream, {getIsServer = function() return false end}) assert(care.clogging == 0 and money == 4950)
-- An air filter in the hands has a button of ADS that only listens while its HUD aims at something: it does at our filter place
C.setFilter(unit, nil) one.tool = hand(part({targetId = "airFilter", grade = "S", quality = "ORIGINAL", clogging = 0}, 1)) point = look(1.655 - 0.325) assert(point.action == K.FILTER and point.tool == one.tool and point.returning)
local at, block, label = hud.getFocus() assert(at == unit and block == nil and label == "psa_care_filterInsert") look(3) assert(hud.getFocus() == nil) care.hasFilter = true look(1.655 - 0.325) assert(hud.getFocus() == nil) one.tool = nil look(1.655 - 0.325) assert(hud.getFocus() == nil)
-- As shipped there is no paid service: the marker shows the state, nothing is paid
C.PAID_SERVICE = false care.clogging, money, info, text = 1, 5000, nil, nil point = look(1.655 - 0.1) assert(point.action == K.SERVICE and point.text == "psa_care_show") K.request(one, point)
assert(text == nil and info:find("psa_care_exactWear") and not info:find("psa_care_job") and not info:find("psa_care_service")) assert(not ask(K.SERVICE) and care.clogging == 1 and money == 5000)
