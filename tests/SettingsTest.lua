-- Main switch, reserve, panel and the way of the settings
local P, S, K, B, H, M = PowerStorage, StorageSettings, StorageControls, PlaceableBatteryStorage, BatteryPackHolder, MobileBatteryStorage
local settled = 0 PowerGrid.settleAll = function() settled = settled + 1 end
local function charge(u) return (P.getListTotals({u})) end
newInverter() local a, b = newUnit(6, 0), newUnit(6, 10) fill(a, 40) fill(b, 40)
local set = a.powerStorage.settings
assert(not set.isOff and set.gridMode == 0 and set.gridLimit == 50 and set.sourceLimit == 100 and set.reserve == 0)
-- Off: out of the pool, nothing in, nothing out. The other goes on. Ageing goes on.
S.change(set, S.POWER) near(P.getAvailable(1, 0, 0), 240) near(P.draw(1, 0, 0, 300), 240) near(charge(a), 240) near(charge(b), 0)
near(P.store(1, 1000), P.getListTotals({b}) ) near(charge(a), 240) assert(not P.getIsSupplying(a) and P.getIsAccessible(a))
assert(P.agePacks(a.powerStorage.slots, 6, 4)) S.change(set, S.POWER) fill(a, 40) fill(b, 40)
-- Reserve: only what is above it, and grid or wind may fill below it
for _ = 1, 5 do S.change(set, S.RESERVE) end assert(set.reserve == 50) near(P.getAvailable(1, 0, 0), 6 * 15 + 240)
near(P.draw(1, 0, 0, 1000), 330) near(charge(a), 150, 0.2) near(charge(b), 0) near(P.draw(1, 0, 0, 10), 0, 0.2)
near(P.store(1, 60), 60) S.change(set, S.RESERVE) assert(set.reserve == 0) near(P.getAvailable(1, 0, 0), charge(a) + charge(b))
-- The panel: door, reach, access; settled before it changes
local player = {farmId = 1, rootNode = {x = 0, y = 0, z = 1}, getHeldHandTool = function() end}
a.powerStorage.settings.isOff = false
assert(not K.setSettingServer(player, a, 1), "no panel")
local sw, front = {x = 0, y = 0.6, z = 0.4}, {x = 0, y = 1.65, z = 0.5}
local function values(prefix) return {[prefix .. ".panel#switchNode"] = sw, [prefix .. ".panel#node"] = front, [prefix .. ".panel#door"] = 1} end
a.powerStorage.panel = S.loadPanel(Xml.new(values("k")), "k") assert(#a.powerStorage.panel.entries == 6)
assert(a.powerStorage.panel.entries[1].markerOffset[2] == 0) for i = 2, 6 do near(a.powerStorage.panel.entries[i].markerOffset[2], a.powerStorage.panel.menu.markerOffset[2]) end
assert(not K.requestServer(player, K.SETTING, a, 1), "door closed") B.setDoor(a, 1, true)
settled, a.dirty = 0, 0 a.isRegistered = true
assert(K.requestServer(player, K.SETTING, a, 1) and set.isOff and settled == 1 and a.dirty == 1 and sw.ry == 0)
assert(K.requestServer(player, K.SETTING, a, 2) and set.gridMode == 1 and set.gridLimit == 50) assert(not K.requestServer(player, K.SETTING, a, 7))
for _, level in ipairs({50, 60, 70, 80, 90, 0, 50, 60, 70}) do assert(K.requestServer(player, K.SETTING, a, 5) and set.sellLevel == level) end
-- And back again, through every choice in the other direction
do local copy = {} for i, name in ipairs({"isOff", "gridMode", "gridLimit", "reserve", "sellLevel", "sourceLimit"}) do for _ = 1, 12 do copy = set[name] S.change(set, i) S.change(set, i, true) assert(set[name] == copy, name) S.change(set, i) end for _ = 1, 12 do S.change(set, i, true) end end assert(set.sellLevel == 70 and set.gridMode == 1) end
assert(K.requestServer(player, K.SETTING, a, 5, true) and set.sellLevel == 60 and K.requestServer(player, K.SETTING, a, 5))
player.farmId = 2 assert(not K.requestServer(player, K.SETTING, a, 1)) player.farmId = 1 player.rootNode.z = 9 assert(not K.requestServer(player, K.SETTING, a, 1)) player.rootNode.z = 1
set.gridLimit, set.sourceLimit, set.reserve = 90, 70, 30
-- Event and stream
local s = Stream.new() StorageControlEvent.new(a, K.SETTING, 4):writeStream(s) local e = StorageControlEvent.emptyNew() e.run = function() end e:readStream(s) assert(e.action == 3 and e.index == 4)
local function same(x) assert(x.isOff and x.gridMode == 1 and x.gridLimit == 90 and x.sourceLimit == 70 and x.reserve == 30 and x.sellLevel == 70) end
s = Stream.new() S.write(set, s) local got = S.new() S.read(got, s) same(got)
-- Savegame; an old one has none of this
local xml = Xml.new() B.saveToXMLFile(a, xml, "p") local c = newUnit(6, 900) B.loadFromXMLFile(c, xml, "p") same(c.powerStorage.settings)
got = S.new() S.load(got, Xml.new(), "p") assert(not got.isOff and got.reserve == 0 and got.gridLimit == 50 and got.sourceLimit == 100 and got.sellLevel == 0)
S.load(got, Xml.new({["p#gridLimit"] = 7, ["p#sourceLimit"] = 400, ["p#reserve"] = 900, ["p#gridMode"] = 9, ["p#sellLevel"] = 7}), "p") assert(got.sellLevel == 50) assert(got.gridLimit == 10 and got.sourceLimit == 100 and got.reserve == 50 and got.gridMode == 0)
-- Back to the shop and out again: transport form, its savegame, its stream
local t = newHolder("transport", 6) S.copy(set, t[H.SPEC].settings) same(t[H.SPEC].settings)
xml = Xml.new() H.saveToXMLFile(t, xml, "v.PSA.batteryPackHolder")
local again = newHolder("transport", 6) S.load(again[H.SPEC].settings, xml, "v.PSA.batteryPackHolder") same(again[H.SPEC].settings)
local toClient, toServer = {getIsServer = function() return false end}, {getIsServer = function() return true end}
again = newHolder("transport", 6) s = Stream.new() H.onWriteStream(t, s, toClient) H.onReadStream(again, s, toServer) assert(s.first == s.last + 1) same(again[H.SPEC].settings)
assert(newHolder("loose", 1)[H.SPEC].settings == nil)
-- Texts
local lines = {} S.addInfoLines(function(k, v) lines[k] = v end, set) assert(lines.psa_info_switch and lines.psa_info_grid == "psa_grid_night, 90 %" and lines.psa_info_sourceLimit == "70 %" and lines.psa_info_reserve == "30 %")
for i = 1, 6 do assert(S.getText(set, i) ~= "") end
local _, second = StorageScreen.getTexts(a.powerStorage.slots, 6, true) assert(second == "psa_screen_off")
-- Two limits: one for the grid (GridChargingTest.lua), one for sun, wind and productions
do set.isOff, set.gridLimit, set.sourceLimit, set.reserve, set.sellLevel = false, 50, 80, 0, 0 P.invalidate() local list = {a} fill(a, 0)
    g_currentMission.environment = {currentMonotonicDay = 1, currentHour = 1, currentDay = 1}
    near(P.store(1, 100, list), 100) near(P.store(1, 1000, list), 140) near(charge(a), 240) near(P.store(1, 10, list), 0)      -- 80 % of 300 kWh
    near(P.storeLater(10, list), 0) P.flush() fill(a, 30) near(P.storeLater(50, list), 50) near(P.storeLater(50, list), 10) P.flush() near(charge(a), 240)
    -- Above it already: keeps what it has, gets nothing until it is below. Packs below it still fill, the others stay
    fill(a, 49) near(P.store(1, 10, list), 0) near(charge(a), 294) a.powerStorage.slots[1].charge = 10 near(P.store(1, 100, list), 30) near(charge(a), 5 * 49 + 40)
    fill(a, 40) S.change(set, S.SOURCE_LIMIT) assert(set.sourceLimit == 90 and set.gridLimit == 50) near(P.store(1, 100, list), 30) near(charge(a), 270)
    local pack = a.powerStorage.slots[1] pack.charge = 10 near(P.getFree(pack, a, true), 15) near(P.getFree(pack, a), 35) pack.charge = 45 near(P.getFree(pack, a, true), 0)
    local text, does = S.getValue(set, S.SOURCE_LIMIT) assert(text == "90 %" and does) S.change(set, S.SOURCE_LIMIT) text, does = S.getValue(set, S.SOURCE_LIMIT) assert(text == "100 %" and not does)
    S.change(set, S.SOURCE_LIMIT) assert(set.sourceLimit == 10) S.change(set, S.SOURCE_LIMIT, true) assert(set.sourceLimit == 100) near(P.store(1, 1000, list), 300 - 45 - 5 * 45)
    lines = {} S.addInfoLines(function(k, v) lines[k] = v end, set) assert(lines.psa_info_sourceLimit == nil) end
