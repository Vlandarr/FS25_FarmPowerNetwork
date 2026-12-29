-- Productions without the inverter rule: storing is a choice, at an inverter near them. The rule: InverterRuleTest.lua.
-- The game's code for direct sales can't be read. The payout here is a stand-in for it: what is made
-- is added to soldFillTypesToPayOut and paid later. Saving, loading and the schema of the class are the game's.
local P, Q, C, ELECTRIC, OTHER = PowerStorage, PowerProductions, PowerStorage.CONFIG, 7, 9 C.INVERTER_RULE = false
-- Off as shipped (end of this file), the choice itself still works
assert(C.PRODUCTIONS_CHARGE == false) C.PRODUCTIONS_CHARGE = true
Object = {} ProductionPoint = {} local mt = {__index = ProductionPoint}
local money, menuInfo = {}, nil
function ProductionPoint:updateProduction() if self.payFirst then self:pay() end
    for _, p in ipairs(self.productions) do for _, o in ipairs(p.outputs) do
        if o.sellDirectly then self.soldFillTypesToPayOut[o.type] = (self.soldFillTypesToPayOut[o.type] or 0) + o.amount
        else self.stored = (self.stored or 0) + o.amount end end end return "done" end
function ProductionPoint:pay() for t, a in pairs(self.soldFillTypesToPayOut) do money[t] = (money[t] or 0) + a self.soldFillTypesToPayOut[t] = 0 end end
function ProductionPoint:saveToXMLFile() end function ProductionPoint:loadFromXMLFile() return true end function ProductionPoint:writeStream(s) streamWriteBool(s, true) end function ProductionPoint:readStream(s) streamReadBool(s) end
function ProductionPoint.registerSavegameXMLPaths() end
InGameMenuProductionFrame = {POINTS_OWNED = 1, updateMenuButtons = function(self) self.menuButtonInfo = {{inputAction = "MENU_BACK"}, {inputAction = "MENU_EXTRA_2"}} end}
Q.installHooks() local hooked = ProductionPoint.updateProduction Q.installHooks() assert(hooked == ProductionPoint.updateProduction)
local paths = {} ProductionPoint.registerSavegameXMLPaths({register = function(_, _, path) paths[path] = true end}, "a") assert(paths["a#psaDistributesPower"])
local settled, events, logged = 0, {}, {} PowerGrid.settleAll = function() settled = settled + 1 end
g_server.broadcastEvent = function(_, e) table.insert(events, e) end Logging.info = function(...) table.insert(logged, string.format(...)) end
local allowed = true g_currentMission.getHasPlayerPermission = function(_, name) assert(name == "manageProductions") return allowed end
local function plant(outputs, x, farmId) local place = newObject(x or 0, 0, farmId)
    return setmetatable({isServer = true, owningPlaceable = place, productions = {{outputs = outputs}}, soldFillTypesToPayOut = {}, getOwnerFarmId = function() return place.farmId end, getName = function() return "plant" end}, mt) end
local function electric(amount, direct) return {type = ELECTRIC, amount = amount, sellDirectly = direct ~= false} end
local function charge(u) return (P.getListTotals({u})) end
local function run(point, n) money = {} for _ = 1, n or 1 do assert(point:updateProduction() == "done") end point:pay() return money[ELECTRIC] or 0 end
newInverter(50) local unit = newUnit(6, 100) fill(unit, 0) settled = 0 local now = P.deliverProductions
local function run(point, n) money = {} for _ = 1, n or 1 do assert(point:updateProduction() == "done") end now() point:pay() return money[ELECTRIC] or 0 end
-- As bought: biogas sells as always, next to empty storage
local bga = plant({electric(85), {type = OTHER, amount = 10}, {type = 11, amount = 4, sellDirectly = true}})
near(run(bga, 2), 170) near(charge(unit), 0) assert(settled == 0 and Q.getIsSupported(bga) and not Q.getIsDistributing(bga))
-- Distributing: storage at the same inverter, once an hour, the rest is paid, other outputs untouched
Q.setDistributing(bga, true) near(run(bga, 2), 0) near(charge(unit), 170) near(money[11], 8) near(bga.stored, 40) assert(settled == 1)
local rest = run(bga, 3) near(charge(unit) + rest, 170 + 255) near(charge(unit), 300) near(money[11], 12) near(run(bga), 85)
assert(unit.powerStorage.slots[1].bought == 0)
-- Paid within the same update
fill(unit, 0) bga.payFirst = true money = {} bga.soldFillTypesToPayOut[ELECTRIC] = 100 bga:updateProduction() near(money[ELECTRIC], 100) near(charge(unit), 0) now() near(charge(unit), 85) near(bga.soldFillTypesToPayOut[ELECTRIC], 0)
-- Little was waiting: not told apart from what is new, so that part is paid. Still every kWh once.
bga.soldFillTypesToPayOut[ELECTRIC] = 20 bga:updateProduction() now() near(charge(unit) + bga.soldFillTypesToPayOut[ELECTRIC], 170) bga.payFirst = nil bga.soldFillTypesToPayOut = {}
-- Off, other farm, setting off, client: all paid
fill(unit, 0) unit.powerStorage.settings.isOff = true P.invalidate() near(run(bga), 85) unit.powerStorage.settings.isOff = false P.invalidate()
bga.owningPlaceable.farmId = 2 near(run(bga), 85) bga.owningPlaceable.farmId = 1
C.PRODUCTIONS_CHARGE = false near(run(bga), 85) C.PRODUCTIONS_CHARGE = true
bga.isServer = false near(run(bga), 85) bga.isServer = true near(charge(unit), 0) P.removeUnit(unit) near(run(bga), 85) P.addUnit(unit)
-- The biomass test plant stores its electricity: the game distributes it, not this
local biomass = plant({electric(60, false)}) assert(not Q.getIsSupported(biomass)) biomass.psaDistributesPower = true run(biomass) near(charge(unit), 0) near(biomass.stored, 60)
-- Field missing: sells on, one error with a hint
bga.soldFillTypesToPayOut = nil bga.other = {[ELECTRIC] = 1} local update = bga.productions bga.productions = {{outputs = {}}}
bga:updateProduction() assert(#errors == 0) bga.productions = update bga.updateProduction = nil
local broken = setmetatable({}, {__index = function(_, k) if k == "soldFillTypesToPayOut" then return nil end return bga[k] end}) broken.isServer = true broken.other = bga.other
local keep = ProductionPoint.updateProduction
ProductionPoint = {updateProduction = function() end, loadFromXMLFile = function() end} bga.productions = {{outputs = {electric(85)}}}
for i = 1, 60 do local name, value = debug.getupvalue(keep, i) if name == nil then break end if name == "new" then value(bga, function() end) value(bga, function() end) end end
assert(#errors == 1 and errors[1]:find("other")) errors = {} ProductionPoint = getmetatable(bga).__index bga.other = nil bga.productions, bga.soldFillTypesToPayOut = update, {}
-- Hourly line, can be switched off
logged = {} P:onHourChanged() assert(#logged == 1 and logged[1]:find("plant made")) P:onHourChanged() assert(#logged == 1)
C.LOG_PRODUCTIONS = false run(bga) P:onHourChanged() assert(#logged == 1) C.LOG_PRODUCTIONS = true
-- Savegame and joining
local xml = Xml.new() bga:saveToXMLFile(xml, "p") local again = plant({electric(85)}) assert(again:loadFromXMLFile(xml, "p") and again.psaDistributesPower)
again = plant({electric(85)}) again:loadFromXMLFile(Xml.new(), "p") assert(not Q.getIsDistributing(again))
local toClient, toServer = {getIsServer = function() return false end}, {getIsServer = function() return true end}
local s = Stream.new() bga:writeStream(s, toClient) again:readStream(s, toServer) assert(again.psaDistributesPower and s.first == s.last + 1)
-- Request of a client: own farm, permission, only for productions like this
local player = {farmId = 1} g_currentMission.playerSystem = {getPlayerByConnection = function() return player end}
local function request(point, isOn) s = Stream.new() PowerProductionEvent.new(point, isOn):writeStream(s) PowerProductionEvent.emptyNew():readStream(s, toClient) return point.psaDistributesPower end
events = {} assert(request(bga, false) == false and #events == 1) player.farmId = 2 assert(request(bga, true) == false) player.farmId = 1 allowed = false assert(request(bga, true) == false) allowed = true
local before = biomass.psaDistributesPower assert(request(biomass, not before) == before) assert(request(bga, true)) s = Stream.new() events[#events]:writeStream(s) bga.psaDistributesPower = false PowerProductionEvent.emptyNew():readStream(s, toServer) assert(bga.psaDistributesPower)
-- The button: a free key, and what it does
local selected = bga local frame = setmetatable({pointsSelector = {getState = function() return 1 end}, getSelectedProduction = function() return nil, selected end}, {__index = InGameMenuProductionFrame})
frame:updateMenuButtons() local button = frame.menuButtonInfo[3] assert(button.inputAction == "MENU_EXTRA_1" and button.text == "psa_production_sell")
button.callback() assert(not bga.psaDistributesPower and #frame.menuButtonInfo == 3 and frame.menuButtonInfo[3].text == "psa_production_store")
selected = biomass frame:updateMenuButtons() assert(#frame.menuButtonInfo == 2) selected = nil frame:updateMenuButtons() assert(#frame.menuButtonInfo == 2)
selected, allowed = bga, false frame:updateMenuButtons() assert(#frame.menuButtonInfo == 2)
-- As shipped: no choice, no request, a savegame that says so goes back to selling and is saved without it
allowed, selected, bga.psaDistributesPower = true, bga, true fill(unit, 0) C.PRODUCTIONS_CHARGE = false
frame:updateMenuButtons() assert(#frame.menuButtonInfo == 2) near(run(bga), 85) near(charge(unit), 0) assert(not Q.getIsDistributing(bga))
xml = Xml.new() bga:saveToXMLFile(xml, "p") again = plant({electric(85)}) again:loadFromXMLFile(xml, "p") assert(not again.psaDistributesPower)
bga.psaDistributesPower = false assert(request(bga, true) == false)
