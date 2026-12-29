-- ==========================================================
--  StorageService
--  Upkeep of a cabinet or skid by hand, at the climate control behind its left door. From top to bottom:
--    settings         beside the small display (StorageSettings.lua)
--    coolant in       front of the large grille: canister, gun of the oil trolley, hand pump (UsedOilTank.addFluid).
--                     The marker is only there for who holds coolant
--    state, tester    lower part of the large grille. Empty hands: the exact state of everything (a paid service as well
--                     with StorageCare.PAID_SERVICE).
--                     Battery tester in the hands: balancing the packs, a few seconds
--    air filter       small grille: out into the hands, back in, or a new one. ADS cleans loose filters with its air gun
--    coolant out      low on the front: the drain hose of ADS as combines have it. Key, clicks, range, stream, puddle,
--                     containers and used coolant are those of ADS. Its functions are wrapped, vehicles go to ADS unchanged
--  Coolant goes in and out only while the unit is switched off. Everything needs the open door and is checked by the
--  server.
-- ==========================================================

StorageService = {}
local M = StorageService

M.KEY = "coolant"           -- name of the fluid in ADS
M.BALANCE_MS = 5000
local REACH = 2.6           -- of the hose holder, as StorageControls

-- How the tools are held at the grille. The canisters are too big for the compartment: they stay in front of it, to the right
-- of the open door, and pour in from there. Measured against both units with the 10 and 30 l canisters and the gun.
local POSE_OFFSET = {0.07, 0, 0.19}         -- from the marker
local POSES = {
    CANISTER = {SPOUT_PITCH = -20, HEIGHT = 0.13, SIDE = 30},
    GUN = {SPOUT_PITCH = -15, HEIGHT = -0.19, SIDE = 18}
}
local POUR = {1.2, 0.175}

local ICONS = {
    filter = "images/icons/service/consumables/airFilter.dds",
    drain = "images/icons/workshop/workshop_fluid_top_up.dds",
    battery = "images/icons/service/consumables/battery.dds",
    service = "images/icons/workshop/workshop_repair.dds",
    state = "images/icons/inspection/inspection_standard.dds"
}

local hooksInstalled, isButtonHooked = false, false
local sessions = {}         -- server: unit = who balances its packs
local balancing = {}        -- client: unit = until when

local function getAds(name)
    return PowerStorage.getAds(name)
end

-- ----------------------------------------------------------
--  Units
-- ----------------------------------------------------------
--- Can its upkeep be done at all? Transport forms have no panel.
local function getIsUnit(unit)
    return StorageCare.isOn() and PowerStorage.getIsUnit(unit) and StorageCare.get(unit) ~= nil and unit.powerStorage.panel ~= nil
end

local function getIsOpen(unit)
    return getIsUnit(unit) and PowerStorage.isLive(unit) and PowerStorage.getIsAccessible(unit) and StorageSettings.getIsPanelOpen(unit)
end

--- Name of the text that asks to switch it off.
local function getRunningBlock(unit)
    return not unit.powerStorage.settings.isOff and "psa_care_switchOff" or nil
end

function M.add(unit)
    local panel = unit.powerStorage.panel
    if panel == nil or StorageCare.get(unit) == nil then
        return
    end
    if panel.fillNode == nil then
        panel.fillNode = createTransformGroup("psaCoolantFill")
        link(panel.care.fill.markerNode, panel.fillNode)
        setTranslation(panel.fillNode, unpack(panel.care.fill.markerOffset))
        panel.poseNode = createTransformGroup("psaCoolantPose")
        link(panel.fillNode, panel.poseNode)
        setTranslation(panel.poseNode, unpack(POSE_OFFSET))
    end
    local capacity = StorageCare.getLiters(unit.powerStorage)
    UsedOilTank.addFluid(unit, panel.fillNode, {textLevel = "psa_care_level", isHidden = true, poses = POSES, poseNode = panel.poseNode, pour = POUR,
        accepts = function(fillType)
            return M.getGrade(fillType) ~= nil
        end,
        getLevel = function()
            return StorageCare.get(unit).level * capacity, capacity
        end,
        add = function(liters, fillType)
            StorageCare.addCoolant(unit, liters, M.getGrade(fillType))
        end,
        getBlock = function()
            return getRunningBlock(unit)
        end,
        getIsOpen = function()
            return getIsOpen(unit)
        end})
    StorageCare.tell(unit, true)
end

function M.remove(unit)
    UsedOilTank.remove(unit)
    StorageCare.forget(unit)
    sessions[unit], balancing[unit] = nil, nil
end

--- How fast coolant of this type ages, nil for everything else, water too.
function M.getGrade(fillType)
    if not fillType then
        return nil
    end
    for name, grade in pairs(StorageCare.COOLANT_TYPES) do
        if g_fillTypeManager:getFillTypeIndexByName(name) == fillType then
            return grade
        end
    end
    return nil
end

local function getHasAccess(player, unit, entry, distance)
    if player == nil or player.isDeleted or player.rootNode == nil or player.rootNode == 0 or player:getIsInVehicle()
        or player.farmId == nil or player.farmId == FarmManager.SPECTATOR_FARM_ID or player.farmId ~= unit:getOwnerFarmId()
        or not getIsOpen(unit) then
        return false
    end
    local x, y, z = PlaceableBatteryStorage.getMarkerPosition(entry)
    local px, py, pz = localToWorld(player.rootNode, 0, 1.6, 0)
    return MathUtil.vector3Length(x - px, y - py, z - pz) <= distance
end

-- ----------------------------------------------------------
--  Tools in the hands
-- ----------------------------------------------------------
--- State of the loose air filter in the hands, its item and the tool.
local function getHeldFilter(tool)
    local canisters, packs = getAds("ADS_Canisters"), getAds("ADS_ConsumablePack")
    if tool == nil or packs == nil or packs.getPartState == nil or not canisters.isCanisterHandTool(tool) then
        return nil
    end
    local item = tool:getCanisterVehicle()
    local state = PowerStorage.isLive(item) and packs.getPartState(item) or nil
    if state ~= nil and state.targetId == "airFilter" then
        return state, item
    end
    return nil
end

local function getSpecOf(name, tool)
    local class = getAds(name)
    return tool ~= nil and class ~= nil and class.getSpec ~= nil and class.getSpec(tool) or nil
end

--- What the player can do here with this tool: "filter", "tester", "hose" or nil.
function M.getHeldKind(tool)
    if tool == nil or not StorageCare.isOn() then
        return nil
    end
    local hose = getSpecOf("ADS_DrainHose", tool)
    return hose ~= nil and getIsUnit(hose.vehicle) and "hose" or getSpecOf("ADS_BatteryTester", tool) ~= nil and "tester"
        or getHeldFilter(tool) ~= nil and "filter" or nil
end

-- ----------------------------------------------------------
--  Client: markers and what a press does
-- ----------------------------------------------------------
local function getFilterText(care)
    return string.format(g_i18n:getText("psa_care_filterTake"), care.clogging * 100)
end

--- Hands every point to add(entry, action, text, icon).
function M.collectPoints(unit, held, kind, add)
    if not getIsUnit(unit) then
        return
    end
    local controls, care, entries = StorageControls, StorageCare.get(unit), unit.powerStorage.panel.care
    if kind == nil and held == nil then
        local service = StorageCare.getService(unit)
        add(entries.service, controls.SERVICE, not StorageCare.PAID_SERVICE and g_i18n:getText("psa_care_show") or service.isNeeded and string.format(g_i18n:getText("psa_care_service"), g_i18n:formatMoney(service.price, 0, true, true))
            or g_i18n:getText("psa_care_serviceNone"), StorageCare.PAID_SERVICE and ICONS.service or ICONS.state)
        if care.hasFilter then
            add(entries.filter, controls.FILTER, getFilterText(care), ICONS.filter)
        end
        local hoses = getAds("ADS_DrainHose")
        if hooksInstalled and care.level > 0 and hoses.getTool(unit, M.KEY) == nil then
            local block, capacity = getRunningBlock(unit), StorageCare.getLiters(unit.powerStorage)
            add(entries.drain, controls.HOSE, (block ~= nil and g_i18n:getText(block) or getAds("g_i18n"):getText("ads_drain_hose_take")) .. " - "
                .. string.format(g_i18n:getText("psa_care_level"), care.level * capacity, capacity), ICONS.drain)
        end
    elseif kind == "filter" then
        if not care.hasFilter then
            local isRight = getHeldFilter(held).grade == StorageCare.getFilterSize(unit.powerStorage.numSlots)
            add(entries.filter, controls.FILTER, isRight and g_i18n:getText("psa_care_filterInsert")
                or string.format(g_i18n:getText("psa_care_filterSize"), StorageCare.getFilterSize(unit.powerStorage.numSlots)), ICONS.filter)
        end
    elseif kind == "tester" then
        local isRunning = balancing[unit] ~= nil and g_time < balancing[unit]
        if isRunning or StorageCare.getCanBalance(unit) then
            add(entries.service, controls.BALANCE, g_i18n:getText(isRunning and "psa_care_balanceRunning" or "psa_care_balance"), ICONS.battery)
        else
            add(entries.service, controls.BALANCE, g_i18n:getText("psa_care_balanceNone"), ICONS.battery)
        end
    elseif kind == "hose" and getSpecOf("ADS_DrainHose", held).vehicle == unit then
        add(entries.drain, controls.HOSE, getAds("g_i18n"):getText("ads_drain_hose_return"), ICONS.drain)
    end
end

--- What exactly is in the unit, and what a paid service would do.
function M.getServiceText(unit)
    local care, service = StorageCare.get(unit), StorageCare.getService(unit)
    local capacity = StorageCare.getLiters(unit.powerStorage)
    local function text(name, ...)
        return string.format(g_i18n:getText(name), ...)
    end
    local lines = {
        care.hasFilter and text("psa_care_exactFilter", care.clogging * 100) or g_i18n:getText("psa_care_filterMissing"),
        text("psa_care_exactCoolant", care.level * capacity, capacity),
        text("psa_care_exactBalance", care.cycles),
        text("psa_care_exactWear", (StorageCare.getWearFactor(care) - 1) * 100)}
    if not StorageCare.PAID_SERVICE then
        return table.concat(lines, "\n"), {isNeeded = false}
    end
    table.insert(lines, "")
    for _, job in ipairs({{"filter", "psa_care_jobFilter"}, {"coolant", service.isChange and "psa_care_jobChange" or "psa_care_jobTopUp"}, {"balance", "psa_care_jobBalance"}}) do
        if service[job[1]] ~= nil then
            table.insert(lines, text(job[2], g_i18n:formatMoney(service[job[1]], 0, true, true)))
        end
    end
    table.insert(lines, service.isNeeded and text("psa_care_total", g_i18n:formatMoney(service.price, 0, true, true)) or g_i18n:getText("psa_care_serviceNone"))
    return table.concat(lines, "\n"), service
end

local function warn(name)
    g_currentMission:showBlinkingWarning(g_i18n:getText(name), 2500)
end

--- Before the request goes to the server. False: it is not sent, or not by send().
function M.onPressed(player, point, send)
    local unit, controls = point.item, StorageControls
    if point.action == controls.HOSE then
        local isReturn = player:getHeldHandTool() ~= nil
        if not isReturn and getRunningBlock(unit) ~= nil then
            warn("psa_care_switchOff")
        else
            getAds("ADS_DrainHoseEvent").send(unit, M.KEY, isReturn and "return" or "take")
        end
    elseif point.action == controls.SERVICE then
        local text, service = M.getServiceText(unit)
        if not service.isNeeded then
            InfoDialog.show(text)
        elseif g_currentMission:getMoney(unit:getOwnerFarmId()) < service.price then
            InfoDialog.show(text .. "\n" .. g_i18n:getText("psa_care_noMoney"))
        else
            YesNoDialog.show(function(_, yes)
                if yes and PowerStorage.isLive(unit) then
                    send()
                end
            end, M, text, g_i18n:getText("psa_care_serviceTitle"))
        end
    elseif point.action == controls.BALANCE then
        if StorageCare.getCanBalance(unit) and not (balancing[unit] ~= nil and g_time < balancing[unit]) then
            balancing[unit] = g_time + M.BALANCE_MS
            send()
        end
    else
        local state = getHeldFilter(player:getHeldHandTool())
        if state ~= nil and state.grade ~= StorageCare.getFilterSize(unit.powerStorage.numSlots) then
            g_currentMission:showBlinkingWarning(string.format(g_i18n:getText("psa_care_filterSize"), StorageCare.getFilterSize(unit.powerStorage.numSlots)), 2500)
        else
            send()
        end
    end
end

--- ADS turns the button of its tester off several times a second while it points at no vehicle. Ours is set right after
--- that, in the same frame. Otherwise the line in the help menu (F1) flickers.
local function hookTester()
    local tester = getAds("ADS_BatteryTester")
    if tester == nil or tester.onUpdate == nil then
        return
    end
    local onUpdate = tester.onUpdate
    tester.onUpdate = function(tool, ...)
        onUpdate(tool, ...)
        local spec, point = tester.getSpec(tool), StorageControls.getFocus()
        if spec ~= nil and spec.actionId ~= nil and point ~= nil and point.action == StorageControls.BALANCE and point.tool == tool then
            g_inputBinding:setActionEventText(spec.actionId, point.text)
            g_inputBinding:setActionEventActive(spec.actionId, true)
        end
    end
end

--- A held air filter has a button only while ADS's own HUD is aimed at something (its getFocus). Without this no click
--- reaches our marker: the filter could be taken out, but not put in.
local function hookFilterButton()
    local hud = getAds("ADS_ServicePointHud")
    if hud == nil or hud.getFocus == nil then
        return
    end
    local texts = getAds("g_i18n")
    if texts ~= nil and texts.texts ~= nil then
        texts.texts.psa_care_filterInsert = g_i18n:getText("psa_care_filterInsert")
    end
    local getFocus = hud.getFocus
    hud.getFocus = function(...)
        local vehicle, blockKey, label = getFocus(...)
        local point = StorageControls.getFocus()
        if vehicle == nil and point ~= nil and point.action == StorageControls.FILTER and point.tool ~= nil
            and g_localPlayer ~= nil and g_localPlayer:getHeldHandTool() == point.tool then
            return point.item, nil, "psa_care_filterInsert"
        end
        return vehicle, blockKey, label
    end
end

-- ----------------------------------------------------------
--  Server
-- ----------------------------------------------------------
--- With empty hands the filter comes out, with one in the hands it goes in.
local function filterServer(player, unit, connection)
    local canisters = getAds("ADS_Canisters")
    local tool, care = player:getHeldHandTool(), StorageCare.get(unit)
    if tool == nil then
        local state = StorageCare.getFilter(unit)
        if state == nil or not canisters.canTakeIntoHands(player) then
            return false
        end
        -- Out of the unit first: ADS loads the loose one from this state
        StorageCare.setFilter(unit, nil)
        if not getAds("ADS_ConsumablePack").spawnPartIntoHandsServer(player, unit, "airFilter", state, connection) then
            StorageCare.setFilter(unit, state)
            return false
        end
        return true
    end
    local state, item = getHeldFilter(tool)
    if state == nil or care.hasFilter or state.grade ~= StorageCare.getFilterSize(unit.powerStorage.numSlots)
        or item:getOwnerFarmId() ~= unit:getOwnerFarmId() or not canisters.storeHeldServer(player, tool, item) then
        return false
    end
    StorageCare.setFilter(unit, state)
    canisters.clearStoredServer(item)
    item.isVehicleSaved = false     -- delete() is carried out later, a save until then must not hold both
    item:delete()
    return true
end

function M.requestServer(player, action, unit, connection)
    local controls = StorageControls
    if g_server == nil or not getIsUnit(unit) then
        return false
    end
    local entries = unit.powerStorage.panel.care
    if not getHasAccess(player, unit, action == controls.FILTER and entries.filter or entries.service, 4) then
        return false
    end
    if action == controls.FILTER then
        return filterServer(player, unit, connection)
    elseif action == controls.BALANCE then
        if getSpecOf("ADS_BatteryTester", player:getHeldHandTool()) == nil or sessions[unit] ~= nil or not StorageCare.getCanBalance(unit) then
            return false
        end
        sessions[unit] = {player = player, tool = player:getHeldHandTool(), elapsed = 0}
        return true
    elseif action == controls.SERVICE then
        PowerGrid.settleAll()
        return StorageCare.serviceServer(unit)
    end
    return false
end

function M.update(dt)
    for unit, session in pairs(sessions) do
        session.elapsed = session.elapsed + dt
        if not getIsUnit(unit) or session.player.isDeleted or session.player:getHeldHandTool() ~= session.tool
            or not getHasAccess(session.player, unit, unit.powerStorage.panel.care.service, 4) then
            sessions[unit] = nil
        elseif session.elapsed >= M.BALANCE_MS then
            sessions[unit] = nil
            PowerGrid.settleAll()
            StorageCare.balance(unit)
        end
    end
end

-- ----------------------------------------------------------
--  Drain hose of ADS
-- ----------------------------------------------------------
local NEEDED = {
    ADS_DrainHose = {"hasHose", "getOffset", "getTool", "getSpec"},
    ADS_DrainHoseEvent = {"send"},
    ADS_FieldDrain = {"receive", "isActive"},
    ADS_ServicePoints = {"getDrainPosition", "getDrainOutletOffset", "getOffsetPosition", "canAccess", "getDrainVehicleBlockKey", "isDrainWithinReach"},
    ADS_Consumables = {"getFluidRoomLiters", "drainFluid"},
    ADS_ConsumableActionEvent = {"refreshDialogs"},
    ADS_EffectSyncEvent = {"send"},
    ADS_ServicePointHud = {"syncDrainHose"}
}

--- Where the hose hangs, as ADS has its points.
local function getHoseOffset(unit)
    local entry = unit.powerStorage.panel.care.drain
    if entry.adsOffset == nil then
        entry.adsOffset = {entry.markerOffset[1], entry.markerOffset[2], entry.markerOffset[3], node = entry.markerNode}
    end
    return entry.adsOffset
end

local function installHoseHooks()
    --- Ours for a unit, ADS's own for everything else.
    local function wrap(class, name, ours)
        local original = getAds(class)[name]
        getAds(class)[name] = function(unit, ...)
            if unit ~= nil and unit.powerStorage ~= nil and getIsUnit(unit) then
                return ours(unit, ...)
            end
            return original(unit, ...)
        end
    end
    local function isCoolant(key)
        return key == M.KEY
    end
    wrap("ADS_DrainHose", "hasHose", function(unit, key) return isCoolant(key) and not unit.isDeleted end)
    wrap("ADS_DrainHose", "getOffset", function(unit, key)
        if isCoolant(key) then
            return getHoseOffset(unit), getHoseOffset(unit)
        end
    end)
    wrap("ADS_ServicePoints", "getDrainPosition", function(unit)
        return getAds("ADS_ServicePoints").getOffsetPosition(unit, getHoseOffset(unit))
    end)
    wrap("ADS_ServicePoints", "getDrainOutletOffset", function(unit) return getHoseOffset(unit) end)
    wrap("ADS_ServicePoints", "canAccess", function(unit, player)
        return player ~= nil and player.farmId ~= nil and player.farmId ~= FarmManager.SPECTATOR_FARM_ID
            and player.farmId == unit:getOwnerFarmId() and getIsOpen(unit)
    end)
    wrap("ADS_ServicePoints", "isDrainWithinReach", function(unit, offset, px, py, pz)
        local x, y, z = getAds("ADS_ServicePoints").getOffsetPosition(unit, offset)
        return MathUtil.vector3Length(x - px, y - py - 1, z - pz) <= REACH
    end)
    wrap("ADS_ServicePoints", "getDrainVehicleBlockKey", function(unit)
        return getRunningBlock(unit) ~= nil and "ads_service_point_park_and_stop" or nil
    end)
    wrap("ADS_Consumables", "getFluidRoomLiters", function(unit, key)
        local capacity, level = StorageCare.getLiters(unit.powerStorage), StorageCare.get(unit).level
        return isCoolant(key) and capacity * (1 - level) or 0, isCoolant(key) and capacity or 0, isCoolant(key) and level or 0
    end)
    wrap("ADS_Consumables", "drainFluid", function(unit, key, liters)
        if g_server == nil or not isCoolant(key) then
            return false
        end
        local out = StorageCare.drainCoolant(unit, liters)
        return out > 0, out
    end)
    wrap("ADS_ConsumableActionEvent", "refreshDialogs", function() end)
    -- The clients of ADS take this for vehicles only
    wrap("ADS_EffectSyncEvent", "send", function(unit, _, key, liters, token, cartDrop)
        if g_server ~= nil and g_server.broadcastEvent ~= nil and isCoolant(key) then
            g_server:broadcastEvent(StorageDrainEvent.new(unit, liters, token, cartDrop or 0))
        end
    end)
    -- Its HUD would look for the service points of a vehicle
    local hud = getAds("ADS_ServicePointHud")
    local sync = hud.syncDrainHose
    hud.syncDrainHose = function(held)
        local spec = getSpecOf("ADS_DrainHose", held)
        if spec ~= nil and spec.vehicle ~= nil and spec.vehicle.powerStorage ~= nil then
            return sync(nil)
        end
        return sync(held)
    end
end

function M.installHooks()
    if hooksInstalled then
        return true
    end
    if not isButtonHooked then
        isButtonHooked = true
        hookTester()
        hookFilterButton()
    end
    for class, names in pairs(NEEDED) do
        for _, name in ipairs(names) do
            if getAds(class) == nil or getAds(class)[name] == nil then
                Logging.error("PowerStorage: this version of Advanced Damage System has no %s.%s. Coolant can't be drained.", class, name)
                return false
            end
        end
    end
    hooksInstalled = true
    installHoseHooks()
    return true
end

function M.reset()
    sessions, balancing = {}, {}
end

-- ----------------------------------------------------------
--  Network event: stream and puddle of the hose, to the clients
-- ----------------------------------------------------------
StorageDrainEvent = {}
local StorageDrainEvent_mt = Class(StorageDrainEvent, Event)
InitEventClass(StorageDrainEvent, "StorageDrainEvent")

function StorageDrainEvent.emptyNew()
    return Event.new(StorageDrainEvent_mt)
end

function StorageDrainEvent.new(unit, liters, token, cartDrop)
    local self = StorageDrainEvent.emptyNew()
    self.unit, self.liters, self.token, self.cartDrop = unit, liters, token, cartDrop
    return self
end

function StorageDrainEvent:writeStream(streamId, connection)
    NetworkUtil.writeNodeObject(streamId, self.unit)
    streamWriteFloat32(streamId, self.liters)
    streamWriteInt32(streamId, self.token)
    streamWriteFloat32(streamId, self.cartDrop)
end

function StorageDrainEvent:readStream(streamId, connection)
    self.unit = NetworkUtil.readNodeObject(streamId)
    self.liters, self.token, self.cartDrop = streamReadFloat32(streamId), streamReadInt32(streamId), streamReadFloat32(streamId)
    self:run(connection)
end

function StorageDrainEvent:run(connection)
    if connection:getIsServer() and self.unit ~= nil and getAds("ADS_FieldDrain") ~= nil then
        getAds("ADS_FieldDrain").receive(self.unit, M.KEY, self.liters, self.token, self.cartDrop)
    end
end
