-- Coolant into a cabinet or skid with the real canister, trolley gun, drums and LP-200 of ADS (its own test world)
local probe = io.open(ADS_TESTS .. "tests/ADS_DrumFixture.lua") if probe == nil then return "SKIP" end probe:close()
local OURS = ROOT .. "scripts/"
local function load(name) return assert(loadfile(name))() end
PowerStorage.CONFIG.UPKEEP = true
dofile = function(name) return load(ADS_TESTS .. name) end
local world = dofile("tests/ADS_DrumFixture.lua")
for name, list in pairs({ADS_OilDrainCart = {"findWasteDrumTarget", "startPumpServer", "requestPumpStart", "updatePumpClient"}, ADS_OilDrainCartPumpEvent = {"sendRequest"}, ADS_UsedFluids = {"isPurchasedPallet", "addWasteToFillUnitServer"}, ADS_DrumBung = {"writeTarget"}}) do
    _G[name] = _G[name] or {} for _, f in ipairs(list) do _G[name][f] = _G[name][f] or function() end end end
dofile("scripts/items/ADS_DrumPump.lua")
_G["FS25_AdvancedDamageSystem"] = _G load(OURS .. "UsedOilTank.lua") load(OURS .. "StorageControls.lua") load(OURS .. "StorageService.lua")
errors = {} assert(UsedOilTank.installHooks(), errors[1])
local C, O, B, ids, near, T, Care = ADS_Canisters, ADS_OilBarrels, ADS_BarrelPallet, world.ids, world.near, UsedOilTank, StorageCare
FarmManager, g_time, g_dedicatedServer = {SPECTATOR_FARM_ID = 0}, 0, nil MathUtil.vector3Length = function(x, y, z) return math.sqrt(x * x + y * y + z * z) end
getWorldTranslation = function(n) return n.x or 0, n.y or 0, n.z or 0 end localToWorld = function(n, x, y, z) return (n.x or 0) + x, (n.y or 0) + y, (n.z or 0) + z end
createTransformGroup = function() return {} end link = function(p, n) n.parent = p end setTranslation = function(n, x, y, z) if n.parent then n.x, n.y, n.z = (n.parent.x or 0) + x, (n.parent.y or 0) + y, (n.parent.z or 0) + z end end
g_client, ADS_Electricity = nil, nil NetworkUtil.getObjectId = function(o) return o.id or 77 end
local warned g_currentMission.showBlinkingWarning = function(_, text) warned = text end
g_currentMission.vehicleSystem = {vehicles = {}} local sent = {} g_server = {broadcastEvent = function(_, e) table.insert(sent, e.isOpen) end}
local player, feedback = {farmId = 1, rootNode = {x = 0, y = 0, z = 0.6}, getIsInVehicle = function() return false end, getHeldHandTool = function(p) return p.tool end}, nil
g_localPlayer = player C.showFeedback = function(reason) feedback = reason end O.showGunFeedback = C.showFeedback
local function tool(p, spec) local t = {getCarryingPlayer = function() return p end, raiseActive = function() end, raiseDirtyFlags = function() end} for k, v in pairs(spec) do t[k] = v end
    t.getCanisterVehicle = function(s) return s[C.HAND_TOOL_SPEC_NAME].vehicle end p.tool = t return t end
for _, case in ipairs({{8, 30}, {40, 150}}) do
    local unit = newUnit(case[1]) unit.xmlFile.values["placeable.batteryStorage.panel#switchNode"], unit.xmlFile.values["placeable.batteryStorage.panel#node"], unit.xmlFile.values["placeable.batteryStorage.panel#door"] = {x = 0, y = 0.6, z = 0}, {x = 0, y = 1.655, z = 0}, 1
    PlaceableBatteryStorage.onDelete(unit) PlaceableBatteryStorage.onLoad(unit) PlaceableBatteryStorage.onFinalizePlacement(unit)
    g_currentMission.vehicleSystem.vehicles = {} local care, settings, doors = unit.powerStorage.care, unit.powerStorage.settings, unit.powerStorage.doors
    local can = world.canister(30) can.getFillUnitSupportsFillType = function() return true end
    local grip = {canPour = true, vehicle = can, dirtyFlag = 1} local hand = tool(player, {[C.HAND_TOOL_SPEC_NAME] = grip})
    local function pour() feedback = nil return C.startPourServer(player, hand, unit, nil, 1) end
    local function content(type) for _, t in pairs(ids) do can:addFillUnitFillLevel(1, 1, -30, t) end can:addFillUnitFillLevel(1, 1, 30, type) end
    local function points() local list = {} T.collectPoints(player, player.tool, function(p) table.insert(list, p) end) return list end
    -- Closed door, running, wrong fluids: nothing goes in, and no marker for other fluids
    content(ids.ADS_COOLANT_ORIGINAL) care.level = 0.5 assert(not pour()) doors[1].isOpen = true
    assert(not pour() and feedback == C.FEEDBACK.POUR_ENGINE_RUNNING) warned = nil assert(C.showDrumPourBlock(ids.ADS_COOLANT_ORIGINAL, unit, 1, player) and warned == "psa_care_switchOff") assert(#points() == 1 and points()[1].text:find("psa_care_switchOff"))
    settings.isOff = true
    for name, type in pairs(ids) do if not name:find("^ADS_COOLANT") then content(type) assert(not pour(), name) assert(#points() == 0, name) end end assert(StorageService.getGrade(99) == nil and StorageService.getGrade(nil) == nil)
    -- Canister, all three qualities, cost and litres right, full, switched on in the middle
    for _, name in ipairs({"ADS_COOLANT_LIZARD", "ADS_COOLANT_ORIGINAL", "ADS_COOLANT_PREMIUM"}) do
        content(ids[name]) care.level, care.age, care.grade = 0.1, 1, 1 local before = care.level * case[2]
        assert(#points() == 1 and points()[1].kind == "drumFill" and points()[1].tool == hand and not points()[1].isPowerStorage) assert(pour(), tostring(feedback)) C.updatePourServer(hand, 1000)
        near(care.level * case[2] - before, ADS_Config.HAND_TOOLS.CANISTER_POUR_LITERS_PER_SECOND.coolant) near(grip.pourCapacity, case[2]) C.updatePourServer(hand, 600000)
        near(care.level * case[2], math.min(before + 30, case[2])) near(can:getFillUnitFillLevel(1), before + 30 - care.level * case[2]) assert(not grip.isPouring) assert((math.abs(care.grade - 1) < 1e-9) == (name:find("ORIGINAL") ~= nil)) end
    assert(settings.isOff, "pouring never touches the switch")
    care.level = 0.1 content(ids.ADS_COOLANT_ORIGINAL) assert(pour()) C.updatePourServer(hand, 1000) settings.isOff = false C.updatePourServer(hand, 1000) assert(not grip.isPouring and feedback == C.FEEDBACK.POUR_ENGINE_RUNNING) settings.isOff = true
    care.level = 1 assert(not pour() and feedback == C.FEEDBACK.POUR_ALREADY_MAX)
    assert(C.getPourSocket(unit, 1).pose == "FILLER")
    player.tool = nil assert(#points() == 0, "empty hands: no fill point")
    -- Trolley with its gun
    local trolley = world.trolley() trolley.getFillUnitSupportsFillType = function() return true end trolley:addFillUnitFillLevel(1, 1, 200, ids.ADS_COOLANT_ORIGINAL) ADS_MainsCord = {getIsPowered = function() return true end}
    local gun = tool(player, {[O.GUN_SPEC] = {dirtyFlag = 1}, spec_tethered = {attachedHolder = {parent = trolley}}}) care.level = 0
    assert(O.startGunPourServer(player, gun, unit, nil, 1), tostring(feedback)) O.updateGunPourServer(gun, 1e6) near(care.level, 1) near(trolley:getFillUnitFillLevel(1), 200 - case[2])
    -- LP-200: from a drum of coolant beside it, stopped by the switch, by the door, at full. Used coolant is no source
    local cfg = ADS_Config.HAND_TOOLS.DRUM_PUMP local rate = cfg.LITERS_PER_CYCLE / cfg.CYCLE_MS
    local pallet = world.pallet({places = 3, painted = true}) pallet:addFillUnitFillLevel(1, 1, 200, ids.ADS_USED_COOLANT) pallet:addFillUnitFillLevel(1, 2, 200, ids.ADS_COOLANT_PREMIUM)
    g_currentMission.vehicleSystem.vehicles = {pallet} for _, socket in ipairs(B.getPumpSockets(pallet)) do socket.node.x = 1 end player.tool = nil care.level = 0
    local function toggle() return StorageControls.requestServer(player, StorageControls.PUMP, unit, 1) end
    pallet.pumps[1] = {} assert(not toggle(), "used coolant") pallet.pumps[2] = {} g_time = g_time + 1000 assert(#points() == 1 and points()[1].action == StorageControls.PUMP and points()[1].text:find("psa_usedOil_pump")) assert(toggle() and T.getIsPumping(unit))
    for _ = 1, 50 do T.update(16) end assert(care.level > 0) near(care.level * case[2] + pallet:getFillUnitFillLevel(2), 200) near(pallet:getFillUnitFillLevel(1), 200)
    settings.isOff = false T.update(1000) assert(not T.getIsPumping(unit) and not toggle()) settings.isOff = true assert(toggle()) doors[1].isOpen = false T.update(1000) assert(not T.getIsPumping(unit)) doors[1].isOpen = true
    assert(toggle()) for _ = 1, 5000 do T.update(100) end near(care.level, 1) assert(not T.getIsPumping(unit)) assert(settings.isOff)
    local own = T.getTank == nil and C.getPourSocket(unit, 1).node or nil if own then near(own.z - unit.powerStorage.panel.fillNode.z, 0.19) end T.remove(unit)
end
