-- Drain hose of ADS at a cabinet and a skid. First ADS's own tests of it with our functions wrapped around ADS.
local probe = io.open(ADS_TESTS .. "tests/ADS_DrainHoseTest.lua") if probe == nil then return "SKIP" end probe:close()
local function load(name) return assert(loadfile(name))() end
PowerStorage.CONFIG.UPKEEP = true
local base = {} for k, v in pairs(_G) do base[k] = v end
local function fresh() for k in pairs(_G) do if base[k] == nil then _G[k] = nil end end for k, v in pairs(base) do _G[k] = v end end
-- What a test of ADS does not load is a stand-in for us only
local function install()
    local missing = {}
    _G["FS25_AdvancedDamageSystem"] = setmetatable({}, {__index = function(_, name) if rawget(_G, name) ~= nil then return _G[name] end
        missing[name] = missing[name] or setmetatable({}, {__index = function() return function() end end}) return missing[name] end})
    load(ROOT .. "scripts/StorageService.lua") errors = {}
    while not StorageService.installHooks() do local class, name = errors[#errors]:match("no ([%w_]+)%.([%w_]+)") _G[class][name] = function() end end
end
local print_ = print
for test, last in pairs({ADS_DrainHoseTest = "scripts/events/ADS_DrainHoseEvent.lua", ADS_ServicePointDrainTest = "scripts/core/ADS_FieldDrain.lua",
    ADS_OilDrainCartTest = "scripts/items/ADS_OilDrainCart.lua", ADS_DrainStreamGeometryTest = "scripts/items/ADS_DrainPan.lua"}) do
    fresh() print = function() end local isInstalled = false
    math.clamp = math.clamp or function(n, low, high) return math.max(low, math.min(n, high)) end
    dofile = function(name) local result = load(ADS_TESTS .. name) if name == last then isInstalled = true install() end return result end
    local ok, reason = pcall(load, ADS_TESTS .. "tests/" .. test .. ".lua") print = print_ assert(ok, test .. ": " .. tostring(reason)) assert(isInstalled, test)
end
fresh() print = print_ dofile = function(name) return load(ADS_TESTS .. name) end
-- ----------------------------------------------------------
-- Ours, with the real hose and field drain of ADS
-- ----------------------------------------------------------
_G["FS25_AdvancedDamageSystem"] = _G
g_currentModName, g_currentModDirectory, g_time, g_server, g_client = "ADS_TEST", "", 0, {}, nil
dofile("scripts/ADS_Config.lua")
local kept, spilled, room, box, streamOn, sent = 0, 0, 1e9, "drum", false, 0
ADS_VehicleProfile = {getHasDrainHose = function() error("asks ADS about a unit") end}
ADS_Consumables = {isConsumableApplicable = function() error("asks ADS about a unit") end, getFluidRoomLiters = function() return 0, 0, 1 end, drainFluid = function() return false end}
ADS_ServicePoints = {getDrainPosition = function() end, getDrainOutletOffset = function() end, canAccess = function() return false end, isDrainWithinReach = function() end, getDrainVehicleBlockKey = function() end,
    getOffsetPosition = function(vehicle, o) return localToWorld(o.node or vehicle.rootNode, o[1], o[2], o[3]) end}
ADS_ConsumableActionEvent, ADS_EffectSyncEvent = {refreshDialogs = function() error("vehicles only") end}, {send = function() error("clients of ADS refuse a unit") end}
local synced ADS_ServicePointHud = {syncDrainHose = function(held) synced = held or "none" return held ~= nil end}
ADS_DrumBung = {getSocket = function() end, hold = function() end}
ADS_OilDrainCart = {getWasteDrumAt = function() end, findStreamReceiver = function() end, findWasteStreamReceiver = function() if box ~= nil then return box, 0.3, 1 end end,
    collectStreamServer = function(target, key, amount) assert(target == box and key == "coolant") local taken = math.min(amount, room) room, kept = room - taken, kept + taken return taken end}
CollisionFlag = setmetatable({}, {__index = function() return 1 end}) raycastAll = function() end getTerrainHeightAtWorldPos = function() return 0 end
I3DUtil = {indexToObject = function(_, name) return {x = 0, y = 0, z = 0, name = name} end} getTranslation = function() return 0, 0, 0 end getParent = function() return {x = 0, y = 0, z = 0} end worldDirectionToLocal = function(_, x, y, z) return x, y, z end
dofile("scripts/items/ADS_DrainHose.lua") dofile("scripts/core/ADS_FieldDrain.lua") dofile("scripts/events/ADS_DrainHoseEvent.lua")
load(ROOT .. "scripts/StorageService.lua") assert(StorageService.installHooks()) assert(StorageService.installHooks())
g_server.broadcastEvent = function(_, event) spilled, streamOn, sent = event.liters, event.token > 0, sent + 1 last = event end
local hoses, care = ADS_DrainHose, StorageCare
local callback, arguments
HandToolLoadingState = {OK = 1}
HandToolLoadingData = {new = function() local d = {} for _, n in ipairs({"setFilename", "setOwnerFarmId", "setIsSaved", "setCanBeDropped", "setIsRegistered"}) do d[n] = function() end end d.load = function(_, f, _, a) callback, arguments = f, a end return d end}
local function newPlayer(farmId) return {farmId = farmId, rootNode = {x = 0, y = 0, z = 1}, getIsInVehicle = function() return false end, getAreHandsHoldingObject = function() return false end, getCanPickupHandTool = function() return true end,
    getHeldHandTool = function(p) return p.held end, getIsHoldingHandTool = function(p) return p.held ~= nil end, setCurrentHandTool = function(p, t) p.held = t t:onHeldStart() end, getLookRay = function() return 0, 1.6, 1, 0, 0, -1 end} end
local function complete(player)
    local tool = setmetatable({isServer = true, isClient = false, components = {}, getNextDirtyFlag = function() return 1 end, raiseDirtyFlags = function() end, getIsHeld = function(t) return player.held == t end, getCarryingPlayer = function(t) return t.carrier end, setHolder = function(t, p) t.carrier = p end, register = function() end,
        raiseActive = function() end, getIsSynchronized = function() return true end, delete = function(t) if not t.isDeleted then hoses.onDelete(t) t.isDeleted = true end if player.held == t then player.held = nil end end}, {__index = hoses})
    tool:onLoad() callback(nil, tool, 1, arguments) if not tool.isDeleted then player:setCurrentHandTool(tool) end return tool
end
local function newPanelUnit(numSlots)
    local unit = newUnit(numSlots) fill(unit, 20)
    local node = {x = 0, y = 1.655, z = 0}
    unit.xmlFile.values["placeable.batteryStorage.panel#switchNode"], unit.xmlFile.values["placeable.batteryStorage.panel#node"], unit.xmlFile.values["placeable.batteryStorage.panel#door"] = {x = 0, y = 0.6, z = 0}, node, 1
    PlaceableBatteryStorage.onDelete(unit) PlaceableBatteryStorage.onLoad(unit) fill(unit, 20) PlaceableBatteryStorage.onFinalizePlacement(unit)
    return unit
end
local mover, other, stranger = newPlayer(1), newPlayer(1), newPlayer(2) g_localPlayer = mover
local function ask(unit, action, player) return hoses.handleRequestServer(unit, "coolant", action, player or mover) end
local function run(tool, ms) for _ = 1, ms / 100 do g_time = g_time + 100 tool:onUpdate(100) ADS_FieldDrain.updateServer(100) if tool.isDeleted then return end end end
for _, case in ipairs({{8, 30, 18.75}, {40, 150, 60}}) do
    local unit = newPanelUnit(case[1]) local state, settings = unit.powerStorage.care, unit.powerStorage.settings
    kept, spilled, room, box = 0, 0, 1e9, "drum"
    -- Door closed, switched on, wrong fluid, other farm
    assert(not ask(unit, "take")) PlaceableBatteryStorage.setDoor(unit, 1, true) assert(not ask(unit, "take"), "runs") settings.isOff = true
    assert(not ask(unit, "take", stranger) and not hoses.handleRequestServer(unit, "motorOil", "take", mover)) mover.rootNode.z = 5 assert(not ask(unit, "take")) mover.rootNode.z = 1
    assert(ask(unit, "take") and not ask(unit, "take", other)) local tool = complete(mover) assert(mover.held == tool and not ask(unit, "take", other) and not ask(unit, "toggle", other))
    near(state.level, 1) assert(ADS_ServicePointHud.syncDrainHose(tool) == false and synced == "none")
    -- All of it, at the rate of ADS
    assert(ask(unit, "toggle")) run(tool, 5000) assert(state.level < 1 and state.level > 0 and streamOn) local ms = 5000
    while state.level > 0 do run(tool, 500) ms = ms + 500 assert(ms < 70000) end
    near(ms / 1000, case[3], 2.5) near(kept, case[2], 1e-6) near(spilled, 0) assert(not streamOn and not PowerStorage.getIsOn(unit)) settings.isOff = false assert(PowerStorage.getIsOn(unit), "works without coolant") settings.isOff = true
    assert(not ask(unit, "toggle"), "empty") assert(ask(unit, "return") and mover.held == nil and hoses.getTool(unit, "coolant") == nil)
    print(string.format("  %d packs: %d l in %.1f s", case[1], case[2], ms / 1000))
    -- A small container runs over, a change of container, nothing below: no litre is lost
    care.addCoolant(unit, 999, 1) near(state.level, 1) kept, room = 0, 5 ask(unit, "take") tool = complete(mover) ask(unit, "toggle") run(tool, 4000) near(kept, 5) assert(spilled > 0) ask(unit, "toggle") local first = spilled run(tool, 500) box, room = "second", 1e9 ask(unit, "toggle") run(tool, 3000) box = nil run(tool, 2000) if state.level > 0 then ask(unit, "toggle") end near(kept + first + spilled + state.level * case[2], case[2], 1e-6) assert(spilled > 0)
    -- Saved in the middle: what is left. Then another tool, the switch and the door close it
    local xml, back = Xml.new(), care.new() care.save(state, xml, "k") care.load(back, xml, "k") near(back.level, state.level)
    other.held = nil mover.held = nil local level = state.level run(tool, 400) assert(tool.isDeleted and not streamOn) near(state.level, level, 0.05)
    care.addCoolant(unit, 999, 1) ask(unit, "take") tool = complete(mover) ask(unit, "toggle") run(tool, 1000) settings.isOff = false run(tool, 300) assert(tool.isDeleted) settings.isOff = true
    ask(unit, "take") tool = complete(mover) ask(unit, "toggle") run(tool, 1000) PlaceableBatteryStorage.setDoor(unit, 1, false) run(tool, 300) assert(tool.isDeleted) PlaceableBatteryStorage.setDoor(unit, 1, true)
    ask(unit, "take") tool = complete(mover) mover.rootNode.z = 7 run(tool, 300) assert(tool.isDeleted) mover.rootNode.z = 1
    -- Sold while it runs
    ask(unit, "take") tool = complete(mover) ask(unit, "toggle") run(tool, 500) unit.isDeleted = true PlaceableBatteryStorage.onDelete(unit) run(tool, 300) assert(tool.isDeleted)
end
-- To the clients
assert(sent > 20) local got ADS_FieldDrain.receive = function(...) got = {...} end
local s = Stream.new() local event = StorageDrainEvent.new("unit", 1.25, -7, 0.3) event:writeStream(s) event = StorageDrainEvent.emptyNew() event:readStream(s, {getIsServer = function() return true end})
assert(got[1] == "unit" and got[2] == "coolant") near(got[3], 1.25) assert(got[4] == -7) got = nil event:run({getIsServer = function() return false end}) assert(got == nil)
