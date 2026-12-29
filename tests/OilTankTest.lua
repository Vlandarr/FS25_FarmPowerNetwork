-- Filling the used oil tank by hand, with the real drums, trolley, gun, canister and costs of ADS (its own test world).
-- First ADS's own tests of drums, canisters, generator, service stations and guns, with our functions wrapped around ADS.
local probe = io.open(ADS_TESTS .. "tests/ADS_DrumFixture.lua") if probe == nil then return "SKIP" end probe:close()
local OURS, T = ROOT .. "scripts/", nil
local function load(name) return assert(loadfile(name))() end
load(OURS .. "StorageControls.lua")
local base = {} for k, v in pairs(_G) do base[k] = v end
local function fresh() for k in pairs(_G) do if base[k] == nil then _G[k] = nil end end for k, v in pairs(base) do _G[k] = v end end
local function install() for name, list in pairs({ADS_OilDrainCart = {"findWasteDrumTarget", "startPumpServer", "requestPumpStart", "updatePumpClient"}, ADS_OilDrainCartPumpEvent = {"sendRequest"}, ADS_UsedFluids = {"isPurchasedPallet", "addWasteToFillUnitServer"}, ADS_DrumBung = {"writeTarget"}}) do _G[name] = _G[name] or {} for _, f in ipairs(list) do _G[name][f] = _G[name][f] or function() end end end load(OURS .. "UsedOilTank.lua") T = UsedOilTank _G["FS25_AdvancedDamageSystem"] = _G errors = {} assert(T.installHooks(), errors[1]) end
local function adsDofile(name) local result = load(ADS_TESTS .. name) if name == "tests/ADS_DrumFixture.lua" then install() end return result end
for _, name in ipairs({"ADS_DrumPumpTransferTest", "ADS_DieselCanisterTest"}) do
    fresh() T = nil dofile = adsDofile load(ADS_TESTS .. "tests/" .. name .. ".lua") assert(T ~= nil, name) end
fresh() dofile = adsDofile
local world = dofile("tests/ADS_DrumFixture.lua")
dofile("scripts/items/ADS_DrumPump.lua") load(OURS .. "StorageControls.lua")
local C, O, B, S, ids, near = ADS_Canisters, ADS_OilBarrels, ADS_BarrelPallet, ADS_ServiceMaterial, world.ids, world.near
local OIL, DIRTY, FRESH = ids.ADS_USED_OIL, ids.ADS_USED_COOLANT, ids.ADS_MOTOR_OIL_ORIGINAL
FarmManager, g_time, g_dedicatedServer = {SPECTATOR_FARM_ID = 0}, 0, nil MathUtil.vector3Length = function(x, y, z) return math.sqrt(x * x + y * y + z * z) end
g_client = nil NetworkUtil.getObjectId = function(object) return object.id or 77 end ADS_Electricity = nil
-- The plant: only the tank of it
local writes = 0
local function newPlant(level) local storage = {level = {[OIL] = level}, getCapacity = function() return 946 end, getFillLevel = function(s, t) return s.level[t] end,
    setFillLevel = function(s, l, t) assert(t == OIL and l >= 0 and l <= 946 + 1e-9, l) s.level[t] = l writes = writes + 1 end}
    local plant = {id = 5, isServer = true, rootNode = {x = 0}, getOwnerFarmId = function() return 1 end, getName = function() return "generator" end,
        spec_productionPoint = {productionPoint = {storage = storage}}} T.add(plant, {x = 0}, OIL) return plant, storage.level end
local plant, tank = newPlant(0)
local sent = {} g_server = {broadcastEvent = function(_, event) table.insert(sent, event.isOpen) end}
local function newPlayer(farmId) local p = {farmId = farmId or 1, rootNode = {x = 0}, getIsInVehicle = function(s) return s.driving == true end} p.getHeldHandTool = function(s) return s.tool end return p end
local player, feedback = newPlayer(), nil C.showFeedback = function(reason) feedback = reason end O.showGunFeedback = C.showFeedback g_localPlayer = player
local tolerance = ADS_Config.HAND_TOOLS.GRIP_MARKER_DISTANCE
local function tool(p, spec) local t = {getCarryingPlayer = function() return p end, raiseActive = function() end, raiseDirtyFlags = function() end} for k, v in pairs(spec) do t[k] = v end
    t.getCanisterVehicle = function(s) return s[C.HAND_TOOL_SPEC_NAME].vehicle end p.tool = t return t end
-- Canister: emptied into the tank, cost gone from it, nothing lost. Other fluids and other farms refused
local can = world.canister(30) can.getFillUnitSupportsFillType = function() return true end can:addFillUnitFillLevel(1, 1, 30, OIL) S.setCost(can, 9)
local grip = {canPour = true, vehicle = can, dirtyFlag = 1} local hand = tool(player, {[C.HAND_TOOL_SPEC_NAME] = grip})
local function pour(p, h) feedback = nil return C.startPourServer(p or player, h or hand, plant, nil, 1) end
near(can:getFillUnitFillLevel(1), 30) assert(pour(), tostring(feedback)) C.updatePourServer(hand, 1000) near(tank[OIL], ADS_Config.HAND_TOOLS.CANISTER_POUR_LITERS_PER_SECOND.usedOil) near(grip.pourCapacity, 946) near(grip.pourLevel * 946, tank[OIL])
near(tank[OIL] + can:getFillUnitFillLevel(1), 30) C.updatePourServer(hand, 600000) near(tank[OIL], 30) assert(not grip.isPouring and feedback == C.FEEDBACK.POUR_CANISTER_EMPTIED) near(S.getCost(can), 0)
assert(not C.startPourServer(player, hand, plant, nil, 2))
for _, type in ipairs({DIRTY, FRESH}) do can:addFillUnitFillLevel(1, 1, -30, OIL) can:addFillUnitFillLevel(1, 1, -30, DIRTY) can:addFillUnitFillLevel(1, 1, 20, type)
    assert(not pour() and feedback == C.FEEDBACK.POUR_DRUM_MISMATCH) assert(C.getDrumPourBlockKey(type, plant, 1, player) == "ads_drum_pump_mismatch") C.updatePourServer(hand, 1000) end near(tank[OIL], 30)
can:addFillUnitFillLevel(1, 1, -30, FRESH) can:addFillUnitFillLevel(1, 1, 30, OIL)
player.farmId = 2 assert(not pour()) player.farmId = 1 player.rootNode.x = 9 assert(not pour()) player.rootNode.x = 0 player.driving = true assert(not pour()) player.driving = nil
-- Full while pouring: the rest stays in the canister. Refused by the source: nothing appears
tank[OIL] = 945 assert(pour()) C.updatePourServer(hand, 60000) near(tank[OIL], 946) near(can:getFillUnitFillLevel(1), 29) assert(not grip.isPouring and feedback == C.FEEDBACK.POUR_REACHED_MAX)
assert(not pour() and feedback == C.FEEDBACK.POUR_ALREADY_MAX) tank[OIL] = 0 can.refuseDebit = true assert(pour()) C.updatePourServer(hand, 1000) near(tank[OIL], 0) assert(not grip.isPouring) can.refuseDebit = nil
assert(C.getPourSocket(plant, 1).pose == "NECK" and ADS_Config.HAND_TOOLS.DRUM_BUNG.NECK.GUN and ADS_Config.HAND_TOOLS.DRUM_BUNG.NECK.CANISTER and C.getPourSocket(plant, 2) == nil)
assert(C.getDrumPourHint(OIL, plant, 1, player) == "ads_ws_detail_top_up")
-- Trolley with its gun, a second player at the same tank
local trolley = world.trolley() trolley.getFillUnitSupportsFillType = function() return true end trolley:addFillUnitFillLevel(1, 1, 200, OIL)
local two = newPlayer() local gun = tool(two, {[O.GUN_SPEC] = {dirtyFlag = 1}, spec_tethered = {attachedHolder = {parent = trolley}}}) local gunSpec, powered = gun[O.GUN_SPEC], false
g_localPlayer = two ADS_MainsCord = {getIsPowered = function() return powered end}
assert(not O.startGunPourServer(two, gun, plant, nil, 1) and feedback == O.GUN_FEEDBACK.NO_POWER) powered = true tank[OIL] = 0
assert(O.startGunPourServer(two, gun, plant, nil, 1) and gunSpec.pourConsumableKey == "motorOil") g_localPlayer = player assert(pour()) g_localPlayer = two
for _ = 1, 10 do O.updateGunPourServer(gun, 100) C.updatePourServer(hand, 100) end near(tank[OIL], 1.5 + 0.8) near(tank[OIL] + trolley:getFillUnitFillLevel(1) + can:getFillUnitFillLevel(1), 229)
C.stopPourServer(hand) powered = false O.updateGunPourServer(gun, 100) assert(not gunSpec.isPouring and feedback == O.GUN_FEEDBACK.NO_POWER) powered = true
assert(O.startGunPourServer(two, gun, plant, nil, 1)) O.updateGunPourServer(gun, 1e7) near(tank[OIL], 201.5 + 0.8 - 1.5) assert(feedback == O.GUN_FEEDBACK.BARREL_EMPTIED and O.hasTrolleyDrum(trolley))
trolley:addFillUnitFillLevel(1, 1, 200, OIL) tank[OIL] = 940 assert(O.startGunPourServer(two, gun, plant, nil, 1)) O.updateGunPourServer(gun, 1e6) near(tank[OIL], 946) near(trolley:getFillUnitFillLevel(1), 194) assert(feedback == O.GUN_FEEDBACK.REACHED_MAX)
trolley:addFillUnitFillLevel(1, 1, -200, OIL) trolley:addFillUnitFillLevel(1, 1, 100, DIRTY) tank[OIL] = 0 assert(not O.startGunPourServer(two, gun, plant, nil, 1) and feedback == O.GUN_FEEDBACK.DRUM_MISMATCH) near(tank[OIL], 0)
-- LP-200 mounted in a drum beside the filler
g_localPlayer = player local cfg = ADS_Config.HAND_TOOLS.DRUM_PUMP local rate = cfg.LITERS_PER_CYCLE / cfg.CYCLE_MS
local pallet = world.pallet({places = 3, painted = true}) pallet:addFillUnitFillLevel(1, 1, 50, DIRTY) pallet:addFillUnitFillLevel(1, 2, 50, OIL)
g_currentMission = {vehicleSystem = {vehicles = {can, trolley, pallet}}} for _, socket in ipairs(B.getPumpSockets(pallet)) do socket.node.x = 2 end
local function toggle(p) return StorageControls.requestServer(p or player, StorageControls.PUMP, plant, 1) end
player.tool = nil assert(not toggle()) pallet.pumps[1] = {} assert(not toggle(), "coolant") pallet.pumps[2] = {} assert(toggle()) assert(sent[#sent] == true and B.getPumpSockets(pallet)[2].operatorId == 5 and T.getIsPumping(plant))
for _ = 1, 100 do T.update(16) end near(tank[OIL] + pallet:getFillUnitFillLevel(2), 50) assert(math.abs(tank[OIL] - 1600 * rate) < 0.2) near(pallet:getFillUnitFillLevel(1), 50)
assert(toggle(newPlayer()) and sent[#sent] == false and B.getPumpSockets(pallet)[2].operatorId == nil, "anyone of the farm can stop it") local level = tank[OIL] T.update(500) near(tank[OIL], level)
assert(not toggle(newPlayer(2))) assert(toggle()) player.rootNode.x = tolerance + 1.5 T.update(200) assert(not T.getIsPumping(plant)) player.rootNode.x = 0
assert(toggle()) pallet.pumps[2] = nil T.update(200) assert(not T.getIsPumping(plant)) pallet.pumps[2] = {} for _, socket in ipairs(B.getPumpSockets(pallet)) do socket.node.x = 3.2 end assert(not toggle(), "too far") B.getPumpSockets(pallet)[2].node.x = 3
tank[OIL] = 0 pallet:addFillUnitFillLevel(1, 2, -200, OIL) pallet:addFillUnitFillLevel(1, 2, 10, OIL) assert(toggle()) for _ = 1, 200 do T.update(100) end near(tank[OIL], 10) near(pallet:getFillUnitFillLevel(2), 0) assert(not T.getIsPumping(plant) and B.isDrumPresent(pallet, 2))
pallet:addFillUnitFillLevel(1, 2, 200, OIL) tank[OIL] = 940 assert(toggle()) for _ = 1, 200 do T.update(100) end near(tank[OIL], 946) near(pallet:getFillUnitFillLevel(2), 194) assert(not T.getIsPumping(plant) and not toggle())
-- The pallets ADS makes itself: no place for a pump, it has to be in the hands
tank[OIL], pallet.pumps[2] = 0, nil local yellow = world.canister(400) yellow[O.PALLET_SPEC] = {} yellow.getFillUnitSupportsFillType = function() return true end yellow:addFillUnitFillLevel(1, 1, 300, OIL) g_currentMission.vehicleSystem.vehicles = {yellow}
assert(not toggle()) local isDrumPump = C.isDrumPump C.isDrumPump = function(item) return item.isPump == true end tool(player, {[C.HAND_TOOL_SPEC_NAME] = {vehicle = {isPump = true}}})
assert(toggle()) T.update(1000) near(tank[OIL], 1000 * rate) near(tank[OIL] + yellow:getFillUnitFillLevel(1), 300) player.tool = nil T.update(1000) assert(not T.getIsPumping(plant)) near(tank[OIL], 1000 * rate)
-- Markers: hand pump with empty hands, a target of ADS with something to pour, nothing with other tools
local got local function points() got = nil g_time = g_time + 1000 T.collectPoints(player, player.tool, function(point) got = point end) return got end
g_currentMission.vehicleSystem.vehicles = {pallet} pallet.pumps[2] = {} points() assert(got.isPowerStorage and got.action == StorageControls.PUMP and got.text:find("psa_usedOil_pump")) pallet.pumps[2] = nil points() assert(not got.text:find("pump"))
player.tool = hand points() assert(got.kind == "drumFill" and got.tool == hand and got.item == plant and got.control.index == 1 and not got.returning and not got.isPowerStorage)
player.tool = {} assert(points() == nil) player.tool = nil player.rootNode.x = 5 assert(points() == nil) player.rootNode.x = 0
-- Removed while it pumps, the drum is free again
pallet.pumps[2] = {} assert(toggle()) local count = #sent T.remove(plant) assert(#sent == count and B.getPumpSockets(pallet)[2].operatorId == nil) T.update(100) assert(not toggle())
