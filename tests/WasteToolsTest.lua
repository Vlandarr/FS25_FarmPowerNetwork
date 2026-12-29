-- Drain cart, drain pan and the waste hose of a service truck into the used oil tank, with ADS's real transfer.
-- First ADS's own tests of these tools with our functions wrapped around ADS.
local probe = io.open(ADS_TESTS .. "tests/ADS_WastePumpTest.lua") if probe == nil then return "SKIP" end probe:close()
local function load(name) return assert(loadfile(name))() end
load(ROOT .. "scripts/StorageControls.lua")
local base = {} for k, v in pairs(_G) do base[k] = v end
local function fresh() for k in pairs(_G) do if base[k] == nil then _G[k] = nil end end for k, v in pairs(base) do _G[k] = v end end
local T local function install(isTemporary) local added = {} load(ROOT .. "scripts/UsedOilTank.lua") T = UsedOilTank _G["FS25_AdvancedDamageSystem"] = _G
    -- parts of ADS the test at hand doesn't load
    for name, functions in pairs({ADS_Canisters = {"getPourSocket", "canReachPourTarget", "getPourRoom", "getDrumPourTextKey", "getDrumPourBlockKey", "pourIntoDrum", "getDrumPourFeedback", "getPourFullFeedback", "refreshDrumPourDisplay", "getHeldContentKey", "getHeldPourFluid", "isCanisterHandTool", "isDrumPump"},
        ADS_OilBarrels = {"isGun"}, ADS_BarrelPallet = {}, ADS_DrumPump = {"setOperator"}, ADS_OilDrainCartPumpEvent = {"sendRequest"}, ADS_DrumBung = {"writeTarget"}}) do
        if _G[name] == nil then _G[name], added[name] = {}, true end for _, f in ipairs(functions) do _G[name][f] = _G[name][f] or function() end end end
    ADS_OilBarrels.PALLET_SPEC = ADS_OilBarrels.PALLET_SPEC or "spec_ADS.adsBarrelPallet" errors = {} assert(T.installHooks(), errors[1]) for name in pairs(isTemporary and added or {}) do _G[name] = nil end end
for name, after in pairs({ADS_WastePumpTest = "scripts/items/ADS_OilDrainCart.lua", ADS_StationWasteTest = "scripts/items/ADS_UsedFluids.lua", ADS_WasteDrumsTest = "scripts/items/ADS_BarrelPallet.lua",
    ADS_FactoryDrumWasteTest = "scripts/items/ADS_UsedFluids.lua", ADS_OilDrainCartTest = "scripts/items/ADS_UsedFluids.lua"}) do
    fresh() T = nil dofile = function(file) local r = load(ADS_TESTS .. file) if T == nil and file == after then
        for _, need in ipairs({"scripts/items/ADS_UsedFluids.lua", "scripts/items/ADS_BarrelPallet.lua", "scripts/items/ADS_OilDrainCart.lua"}) do
            if _G[need:match("(ADS_%w+)%.lua")] == nil then load(ADS_TESTS .. need) end end install(true) end return r end
    local ok, message = pcall(load, ADS_TESTS .. "tests/" .. name .. ".lua") assert(ok, name .. ": " .. tostring(message)) assert(T ~= nil, name) end
fresh() dofile = function(file) return load(ADS_TESTS .. file) end
do local units = io.open(ADS_TESTS .. "scripts/ADS_Units.lua") if units ~= nil then units:close() dofile("scripts/ADS_Units.lua") end end      -- newer ADS
g_currentModName, g_currentModDirectory = "ADS", "" FillType, ToolType = {UNKNOWN = 0}, {UNDEFINED = 1}
CollisionFlag = {STATIC_OBJECT = 1, BUILDING = 2, TREE = 4, VEHICLE = 8, VEHICLE_FORK = 16, DYNAMIC_OBJECT = 32, TERRAIN = 64, ROAD = 128}
local OIL, MIXED = 1, 2 g_fillTypeManager = {getFillTypeIndexByName = function(_, n) return n == "ADS_USED_OIL" and OIL or MIXED end}
g_i18n = {getText = function(_, k) return k == "psa_usedOil_level" and "Tank %.1f/%.0f" or k end} ADS_OilBarrels = {GUN_SPEC = "gun", PALLET_SPEC = "spec_ADS.adsBarrelPallet"}
ADS_PushCart = {getGunCarrier = function(t) local h = t.spec_tethered and t.spec_tethered.attachedHolder return h and h.parent.isCart and h.parent or nil end}
Event = {new = function(mt) return setmetatable({}, mt) end} Class = function(c) return {__index = c} end InitEventClass = function() end
for _, f in ipairs({"ADS_Config", "items/ADS_UsedFluids", "items/ADS_BarrelPallet", "items/ADS_OilDrainCart", "items/ADS_DrumBung", "items/ADS_DrainPanHandTool", "events/ADS_OilDrainCartEvent"}) do dofile("scripts/" .. f .. ".lua") end
ADS_DrainPan = {isPan = function(v) return v ~= nil and v.isPan == true end} install() ADS_Canisters.isParked = function(v) return not v.lifted end
local pump, cfg = ADS_OilDrainCart, ADS_Config.OIL_DRAIN_CART g_time = 0 local function near(a, b) assert(math.abs(a - b) < 1e-6, a .. " ~= " .. b) end
-- World: the filler 1.1 m high, 1 m in front of the player
MathUtil = {vector3Length = function(x, y, z) return math.sqrt(x * x + y * y + z * z) end} entityExists = function(n) return n ~= nil end getParent = function() return 0 end
getWorldTranslation = function(n) return n.x, n.y or 0, 0 end worldToLocal = function(n, x, y, z) return x - n.x, y - (n.y or 0), z end
local filler, body, wall = {x = 1, y = 1.1}, {}, nil local storage = {level = 0, setFillLevel = function(s, l, t) assert(t == OIL and l <= 946) s.level = l end, getFillLevel = function(s) return s.level end, getCapacity = function() return 946 end}
local plant = {isServer = true, getOwnerFarmId = function() return 1 end, getName = function() return "g" end, spec_productionPoint = {productionPoint = {storage = storage}}} T.add(plant, filler, OIL)
raycastAll = function(x, y, z, dx, dy, dz, reach, cb, c) c[cb](c, body, 0, 0, 0, 0.7) if wall then c[cb](c, {}, 0, 0, 0, wall) end end
local function player() local p = {rootNode = {x = 0, y = 0}, getIsInVehicle = function() return false end, farmId = 1} p.look = {1, -0.5} p.getHeldHandTool = function(s) return s.held end
    p.targeter = {getLastLookRay = function() local l = math.sqrt(p.look[1] ^ 2 + p.look[2] ^ 2) return 0, 1.6, 0, p.look[1] / l, p.look[2] / l, 0 end} return p end
local one, two = player(), player() local denied g_currentMission = {accessHandler = {canPlayerAccess = function(_, o, p) return o:getOwnerFarmId() == p.farmId end}, connectionsToPlayer = {}, getNodeObject = function(_, n) return n == body and plant or nil end}
local function source(capacity, liters, fill, extra) local v = {isServer = true, isAddedToPhysics = true, rootNode = {x = 0}, liters = liters, fill = fill, getOwnerFarmId = function() return 1 end}
    v.getFillUnitCapacity = function() return capacity end v.getFillUnitFillLevel = function(s) return s.liters end v.getFillUnitFillType = function(s) return s.fill end v.getFillUnitFreeCapacity = function(s) return capacity - s.liters end
    v.addFillUnitFillLevel = function(s, farm, _, delta, fill) assert(farm == 1) if s.refuse then return 0 end local before = s.liters s.liters = math.max(0, math.min(capacity, before + delta)) return s.liters - before end for k, x in pairs(extra or {}) do v[k] = x end return v end
local function tool(p, spec) local t = {isServer = true, getCarryingPlayer = function() return p end, getIsHeld = function() return p.held ~= nil end, getIsSynchronized = function() return true end, raiseActive = function() end, raiseDirtyFlags = function() end} for k, v in pairs(spec) do t[k] = v end p.held = t return t end
local powered = true ADS_MainsCord = {getIsPowered = function() return powered end}
local function hose(parent, spec) return {gun = spec or {}, spec_tethered = {maximumRange = 6, attachedHolder = {parent = parent, holderNode = {x = 0, y = 0.6}}}} end
local cart = source(65, 60, OIL, {isCart = true, ["spec_ADS.adsOilDrainCart"] = {phase = 0}}) local pan = source(18, 10, OIL, {isPan = true}) local truck = source(400, 100, OIL)
local canUse = true ADS_FieldServiceSkid = {getWasteToolSupply = function(t) if t.gun ~= nil and t.gun.isWastePickup then return truck, 1, 6 end end, canUseToolSupply = function() return canUse end}
local cartGun = tool(one, hose(cart)) local panTool = tool(one, {["spec_ADS.adsDrainPanHandTool"] = {}, ["spec_ADS.adsCanisterHandTool"] = {vehicle = pan}}) local truckHose = tool(one, hose(truck, {isWastePickup = true}))
local function step(t, ms) g_time = g_time + ms pump.updatePumpServer(t, ms) end
-- All three at the rate ADS uses, nothing lost
for _, c in ipairs({{cartGun, cart, cfg.PUMP_LITERS_PER_SECOND}, {panTool, pan, cfg.PAN_POUR_LITERS_PER_SECOND}, {truckHose, truck, cfg.PUMP_LITERS_PER_SECOND}}) do
    local t, from, rate = c[1], c[2], c[3] one.held = t storage.level = 0 local before, spec = from.liters, t.gun or t["spec_ADS.adsDrainPanHandTool"]
    pump.requestPumpStart(t, from) assert(spec.isPouring and not spec.wasteTaking and spec.actionHintText == "Tank 0.0/946", spec.actionNoticeText) step(t, 100) near(storage.level, rate * 0.1) near(storage.level + from.liters, before)
    near(spec.pourCapacity, 946) g_localPlayer = one near(pump.getLocalPourDisplay().sourceLiters, from.liters)
    -- let go, looked away, a wall between, source runs dry, tank full
    pump.requestPumpStop(t) assert(not spec.isPouring) pump.requestPumpStart(t, from) one.look = {1, 1} g_time = g_time + 200 pump.updatePumpClient(t, from) assert(not spec.isPouring and spec.actionHintText == nil) one.look = {1, -0.5}
    wall = 0.5 pump.requestPumpStart(t, from) assert(not spec.isPouring) wall = nil
    storage.level = 945.95 before = from.liters pump.requestPumpStart(t, from) step(t, 100) near(storage.level, 946) near(from.liters, before - 0.05) assert(not spec.isPouring) pump.requestPumpStop(t)
    pump.requestPumpStart(t, from) assert(not spec.isPouring and spec.actionNoticeText == "ads_canister_pour_already_max", spec.actionNoticeText) storage.level = 0
    from.fill = MIXED pump.requestPumpStart(t, from) assert(not spec.isPouring and spec.actionNoticeText == "ads_drum_pump_mismatch") from.fill = OIL
    before, from.liters = from.liters, 0.05 pump.requestPumpStart(t, from) step(t, 100) near(storage.level, 0.05) near(from.liters, 0) assert(not spec.isPouring) pump.requestPumpStop(t) from.liters, storage.level = before, 0
    from.refuse = true pump.requestPumpStart(t, from) step(t, 100) near(storage.level, 0) from.refuse = nil pump.requestPumpStop(t)
    one.farmId = 2 pump.requestPumpStart(t, from) assert(not spec.isPouring) one.farmId = 1 end
-- Cart without mains, hose out of range, truck not usable
one.held = cartGun powered = false pump.requestPumpStart(cartGun, cart) assert(not cartGun.gun.isPouring and cartGun.gun.actionNoticeText == "ads_pump_noPower") powered = true
for _, t in ipairs({cartGun, truckHose}) do one.held = t t.spec_tethered.attachedHolder.holderNode.x = -9 pump.requestPumpStart(t, cart) assert(not t.gun.isPouring) t.spec_tethered.attachedHolder.holderNode.x = 0 end
canUse = false pump.requestPumpStart(truckHose) assert(not truckHose.gun.isPouring) canUse = true
-- Over the network: the plant is what travels, the server checks again, two players at once
NetworkUtil = {writeNodeObject = function(s, o) s[#s + 1] = o end, readNodeObject = function(s) return table.remove(s, 1) end, getObjectId = function(o) return o == plant and 7 or nil end, writeNodeObjectId = function(s, v) s[#s + 1] = assert(v) end}
streamWriteUIntN, streamWriteBool = function(s, v) s[#s + 1] = v end, function(s, v) s[#s + 1] = v return v end streamReadUIntN, streamReadBool = NetworkUtil.readNodeObject, NetworkUtil.readNodeObject
local toClient, toServer = {getIsServer = function() return false end}, {} local sender
function toServer:sendEvent(event) local s = {} event:writeStream(s, self) if s[2] == 0 or s[3] ~= nil then assert(s[3] == plant) end for _, v in ipairs(s) do assert(type(v) ~= "table" or not v.getFillUnitFreeCapacity or v.liters) end
    g_currentMission.connectionsToPlayer[toClient] = sender ADS_OilDrainCartPumpEvent.emptyNew():readStream(s, toClient) end g_client = {getServerConnection = function() return toServer end}
local E = ADS_OilDrainCartPumpEvent.ACTION cartGun.gun, truckHose.gun = {}, {isWastePickup = true} cartGun.getCarryingPlayer = function() return two end two.held, one.held = cartGun, truckHose
local target, index = pump.findWasteDrumTarget(two) assert(target ~= nil and target ~= plant and index == 1)
sender = one ADS_OilDrainCartPumpEvent.sendRequest(cartGun, E.START, target, index) assert(not cartGun.gun.isPouring) sender = two ADS_OilDrainCartPumpEvent.sendRequest(cartGun, E.START, target, 2) assert(not cartGun.gun.isPouring)
ADS_OilDrainCartPumpEvent.sendRequest(cartGun, E.START, target, index) assert(cartGun.gun.isPouring) sender = one ADS_OilDrainCartPumpEvent.sendRequest(truckHose, E.START, target, index) assert(truckHose.gun.isPouring)
local sum = cart.liters + truck.liters g_time = g_time + 100 pump.updatePumpServer(cartGun, 100) pump.updatePumpServer(truckHose, 100) near(storage.level, 0.5) near(cart.liters + truck.liters, sum - 0.5)
local s = {} ADS_DrumBung.writeTarget(s, cartGun.gun) assert(s[1] == true and s[2] == 7 and s[3] == 1 and cartGun.gun.wastePump.pallet == target) assert(ADS_Canisters.getPourSocket(target, 1) == ADS_Canisters.getPourSocket(plant, 1) and ADS_Canisters.getPourSocket(plant, 1).pose == "NECK")
-- No sign of life from the client, then the plant is sold
g_time = g_time + cfg.PUMP_REQUEST_TIMEOUT_MS pump.updatePumpServer(truckHose, 100) assert(not truckHose.gun.isPouring) near(storage.level, 0.5)
sender = two ADS_OilDrainCartPumpEvent.sendRequest(cartGun, E.STOP) ADS_OilDrainCartPumpEvent.sendRequest(cartGun, E.START, target, index) assert(cartGun.gun.isPouring) T.remove(plant) step(cartGun, 100) assert(not cartGun.gun.isPouring and pump.findWasteDrumTarget(two) == nil)
