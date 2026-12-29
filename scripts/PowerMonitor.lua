-- ==========================================================
--  PowerMonitor
--  The EM-150: a wall cabinet as ADS's EM-100, half as large again, with a screen for the farm's electricity.
--
--  Screen, left: STORED, IN, OUT and SOLD as they are now. Right: how full storage is, and next to IN, OUT and SOLD their
--  sums today, with the period behind the unit. MENU goes on to yesterday and this month, RESET back to today. What is counted: PowerLedger.lua.
--  It shows all storage of its owner, wherever it hangs, and needs neither inverter nor meter near it. Like an EM-100 it
--  connects charging stations and water pumps near it to the grid (StorageChargingStation.getHasGrid), and greenhouses near
--  it to such a pump (PowerUsage.lua).
--
--  XML: placeable.powerMonitor
--    #pallet           vehicle XML it is packed into, #paintSlot material that takes the chosen colour
--    #doorPivot #latchPivot #menuButton #resetButton
--    #displayNow #displayMore #displayLevel #displaySums   four times the EM-100's display, two rows each, for ADS's shader:
--                      stored and in, out and sold, level and sum in, sums out and sold
--    .delivery.box(?)  #min #max   solid parts, see StorageDelivery.lua
--
--  Door and buttons work as on the EM-100, with its times and sounds. The server decides, every press goes to all clients.
-- ==========================================================

PowerMonitor = {}
local M = PowerMonitor

local SPEC = "spec_" .. g_currentModName .. ".powerMonitor"
local KEY = "placeable.powerMonitor"
M.SPEC = SPEC

M.DOOR, M.MENU, M.RESET = 1, 2, 3       -- what can be pressed, index in StorageControls.lua

local CONTROLS = {"doorPivot", "latchPivot", "menuButton", "resetButton"}
local DISPLAYS = {"displayNow", "displayMore", "displayLevel", "displaySums"}
local ICONS = "images/icons/service/portableEquipment/em100"            -- of ADS, as the texts
local STROKES = {[M.MENU] = 0.00145, [M.RESET] = 0.00091}
local DOOR_ANGLE, LATCH_ANGLE = math.rad(-120), math.rad(-90)
local FALLBACK = {LATCH_MS = 160, DOOR_MS = 450, BUTTON_MS = 170}
local PAGE_BITS = 2

local REACH, SERVER_REACH = 2.6, 4      -- eye to the control, as in StorageControls.lua
local EYE_HEIGHT = 1.6
local DISPLAY_DISTANCE = 12
local DISPLAY_MS = 500
local READING_MS = 2000

local monitors = {}
local animations = {}                   -- monitors with a moving part
local displayTime, readingTime = 0, 0

function M.prerequisitesPresent(specializations)
    return true
end

function M.registerEventListeners(placeableType)
    for _, name in ipairs({"onLoad", "onFinalizePlacement", "onDelete", "onReadStream", "onWriteStream"}) do
        SpecializationUtil.registerEventListener(placeableType, name, M)
    end
end

function M.registerXMLPaths(schema, basePath)
    local key = basePath .. ".powerMonitor"
    schema:setXMLSpecializationType("PowerMonitor")
    schema:register(XMLValueType.STRING, key .. "#pallet", "Vehicle XML it is packed into")
    schema:register(XMLValueType.STRING, key .. "#paintSlot", "Material that takes the chosen colour")
    for _, list in ipairs({CONTROLS, DISPLAYS}) do
        for _, name in ipairs(list) do
            schema:register(XMLValueType.NODE_INDEX, key .. "#" .. name, "Part of the cabinet")
        end
    end
    schema:register(XMLValueType.VECTOR_TRANS, key .. ".delivery.box(?)#min", "Solid part, lowest corner")
    schema:register(XMLValueType.VECTOR_TRANS, key .. ".delivery.box(?)#max", "Solid part, highest corner")
    schema:setXMLSpecializationType()
end

function M.registerSavegameXMLPaths(schema, basePath)
    schema:setXMLSpecializationType("PowerMonitor")
    schema:register(XMLValueType.BOOL, basePath .. "#isOpen", "The door is open")
    schema:register(XMLValueType.INT, basePath .. "#page", "Period of the sums, 0 is today")
    schema:setXMLSpecializationType()
end

function M.isMonitor(object)
    return object ~= nil and object[SPEC] ~= nil
end

function M.getMonitors()
    return monitors
end

-- ----------------------------------------------------------
--  Door and buttons
-- ----------------------------------------------------------
local function getTimes()
    local config = PowerStorage.getAds("ADS_Config")
    return config ~= nil and config.ELECTRICITY ~= nil and config.ELECTRICITY.METER or FALLBACK
end

local function smooth(t)
    t = math.max(0, math.min(1, t))
    return t * t * (3 - 2 * t)
end

local function setDoor(spec, door, latch)
    setRotation(spec.doorPivot, 0, DOOR_ANGLE * door, 0)
    setRotation(spec.latchPivot, 0, 0, LATCH_ANGLE * latch)
end

--- The latch turns before the door opens. Closing goes the same way back.
local function animate(monitor)
    local spec, times = monitor[SPEC], getTimes()
    local left = math.max(spec.busyUntil - g_time, 0)
    if spec.moving == M.DOOR then
        local t = spec.isOpen and times.LATCH_MS + times.DOOR_MS - left or left
        setDoor(spec, smooth((t - times.LATCH_MS) / times.DOOR_MS), smooth(t / times.LATCH_MS))
    else
        local button = spec.buttons[spec.moving]
        setTranslation(button.node, button.x, button.y, button.z - smooth(1 - math.abs(2 * left / times.BUTTON_MS - 1)) * STROKES[spec.moving])
    end
    if left <= 0 then
        animations[monitor] = nil
    end
end

--- pressed: nil without movement and sound, when it is loaded or someone joins.
local function setState(monitor, isOpen, page, pressed)
    local spec, times = monitor[SPEC], getTimes()
    if animations[monitor] then         -- to its end at once
        spec.busyUntil = g_time
        animate(monitor)
    end
    local hasMoved = spec.isOpen ~= isOpen
    spec.isOpen, spec.page, spec.moving = isOpen, page, pressed
    if not spec.isVisual or pressed == nil or pressed ~= M.DOOR and hasMoved then
        setDoor(spec, isOpen and 1 or 0, isOpen and 1 or 0)         -- the server checks the reach to where it is
    end
    spec.busyUntil = pressed == nil and 0 or g_time + (pressed == M.DOOR and times.LATCH_MS + times.DOOR_MS or times.BUTTON_MS)
    if spec.isVisual and pressed ~= nil then
        animations[monitor] = true
        local audio = PowerStorage.getAds("ADS_Audio")
        if audio ~= nil and audio.playAt ~= nil then
            audio.playAt(pressed ~= M.DOOR and "world.button.press" or isOpen and "world.meter.open" or "world.meter.close",
                pressed == M.DOOR and spec.doorPivot or spec.buttons[pressed].node)
        end
    end
    displayTime = 0
end

local function getNode(spec, button)
    if button == M.DOOR then
        return spec.latchPivot
    end
    return spec.isOpen and spec.buttons[button] ~= nil and spec.buttons[button].node or nil
end

--- Free, in reach and in front of it. Returns the node of the control.
local function getCanPress(monitor, player, button, reach)
    if monitors[monitor] == nil or not PowerStorage.isLive(monitor) or player == nil or player.isDeleted
        or player.farmId == nil or player.farmId == FarmManager.SPECTATOR_FARM_ID
        or not g_currentMission.accessHandler:canPlayerAccess(monitor, player) or g_time < monitor[SPEC].busyUntil then
        return nil
    end
    local node = getNode(monitor[SPEC], button)
    if node == nil then
        return nil
    end
    local x, y, z = getWorldTranslation(node)
    local px, py, pz = localToWorld(player.rootNode, 0, EYE_HEIGHT, 0)
    local _, _, ahead = worldToLocal(monitor.rootNode, getWorldTranslation(player.rootNode))
    if ahead <= 0 or MathUtil.vector3Length(x - px, y - py, z - pz) > reach then
        return nil
    end
    local wall = PowerStorage.getAds("ADS_WallMount")
    if wall ~= nil and wall.canSeeControl ~= nil and not wall.canSeeControl(monitor, player, node) then
        return nil
    end
    return node
end

--- Server: a player has pressed it. isOpen: what the door is to be.
function M.pressServer(player, monitor, button, isOpen)
    if g_server == nil or not M.isMonitor(monitor) or player:getHeldHandTool() ~= nil or player:getAreHandsHoldingObject()
        or getCanPress(monitor, player, button, SERVER_REACH) == nil then
        return false
    end
    local spec = monitor[SPEC]
    local page = spec.page
    if button == M.DOOR then
        if spec.isOpen == isOpen then
            return false
        end
    else
        isOpen = spec.isOpen
        page = button == M.MENU and (page + 1) % #PowerLedger.PERIODS or 0
    end
    setState(monitor, isOpen, page, button)
    g_server:broadcastEvent(PowerMonitorEvent.new(monitor, button, isOpen, page))
    return true
end

--- Points for StorageControls: the door, and behind it the two buttons. Texts and pictures of the EM-100.
function M.collectPoints(player, collect)
    for monitor in pairs(monitors) do
        local spec = monitor[SPEC]
        for button = M.DOOR, M.RESET do
            local node = getCanPress(monitor, player, button, REACH)
            if node ~= nil then
                local point = spec.points[button]
                if point == nil then
                    point = {item = monitor, control = spec, index = button, action = StorageControls.MONITOR, isPowerStorage = true, kind = "powerStorage"}
                    spec.points[button] = point
                end
                local name = button == M.DOOR and (spec.isOpen and "Close" or "Open") or button == M.MENU and "Menu" or "Reset"
                point.icon = ICONS .. name .. ".dds"
                point.text = PowerStorage.getAds("g_i18n"):getText("ads_em100_" .. name:lower())
                collect(point, getWorldTranslation(node))
            end
        end
    end
end

-- ----------------------------------------------------------
--  Screen
-- ----------------------------------------------------------
--- Eight digits of seven segments in a row, the bits of ADS's shader. Fewer decimals before it runs over.
local DIGITS = {[0] = 63, 6, 91, 79, 102, 109, 125, 7, 127, 111}
local MOST = 99999999

local function toNumber(value, decimals)
    local number = math.floor(value * 10 ^ decimals + 0.5)
    while number > MOST and decimals > 0 do
        decimals = decimals - 1
        number = math.floor(value * 10 ^ decimals + 0.5)
    end
    return math.max(math.min(number, MOST), 0), decimals
end

local function writeRow(node, name, number, decimals)
    local d = {}
    for i = 8, 1, -1 do
        d[i] = (number > 0 or i >= 8 - decimals) and DIGITS[number % 10] or 0
        number = math.floor(number / 10)
    end
    setShaderParameter(node, name .. "DigitsA", d[1], d[2], d[3], d[4], false)
    setShaderParameter(node, name .. "DigitsB", d[5], d[6], d[7], d[8], false)
end

--- Two rows. page: which labels, hasLine: a line below. Only what has changed goes to the shader.
local function show(display, page, hasLine, upper, upperDecimals, lower)
    local a, aDecimals = toNumber(upper, upperDecimals)
    local b, bDecimals = toNumber(lower, 1)
    if a ~= display.a or aDecimals ~= display.aDecimals then
        writeRow(display.node, "upper", a, aDecimals)
    end
    if b ~= display.b or bDecimals ~= display.bDecimals then
        writeRow(display.node, "lower", b, bDecimals)
    end
    if page ~= display.page or aDecimals ~= display.aDecimals or bDecimals ~= display.bDecimals then
        setShaderParameter(display.node, "lcdState", page, hasLine and 1 or 0, aDecimals, bDecimals, false)
    end
    display.a, display.b, display.aDecimals, display.bDecimals, display.page = a, b, aDecimals, bDecimals, page
end

local function setDisplaysVisible(spec, isVisible)
    if spec.isShown ~= isVisible then
        spec.isShown = isVisible
        for _, display in pairs(spec.displays) do
            setVisibility(display.node, isVisible)
        end
    end
end

local function showReading(spec, reading)
    setDisplaysVisible(spec, reading ~= nil)
    if reading ~= nil then
        local displays, sums = spec.displays, reading[PowerLedger.PERIODS[spec.page + 1]]
        show(displays.displayNow, 0, true, reading.charge, 1, reading.inKW)
        show(displays.displayMore, 1, false, reading.outKW, 1, reading.soldKW)
        show(displays.displayLevel, spec.page, true, reading.level, 0, sums.stored)
        show(displays.displaySums, spec.page, false, sums.used, 1, sums.sold)
    end
end

--- Only near the player, and only to the farm it belongs to.
local function updateDisplays()
    local farmId, x, y, z = g_currentMission:getFarmId(), nil, nil, nil
    if g_localPlayer ~= nil and g_localPlayer.rootNode ~= nil and g_localPlayer.rootNode ~= 0 then
        x, y, z = getWorldTranslation(g_localPlayer.rootNode)
    end
    for monitor in pairs(monitors) do
        if PowerStorage.isLive(monitor) then
            local mx, my, mz = getWorldTranslation(monitor.rootNode)
            local isNear = x ~= nil and monitor:getOwnerFarmId() == farmId and MathUtil.vector3Length(mx - x, my - y, mz - z) <= DISPLAY_DISTANCE
            showReading(monitor[SPEC], isNear and PowerLedger.getReading(farmId) or nil)
        end
    end
end

function M.update()
    if next(monitors) == nil then
        return
    end
    for monitor in pairs(animations) do
        animate(monitor)
    end
    if g_server ~= nil and g_time >= readingTime then
        readingTime = g_time + READING_MS
        local farms = {}
        for monitor in pairs(monitors) do
            if PowerStorage.isLive(monitor) then
                farms[monitor:getOwnerFarmId()] = true
            end
        end
        PowerLedger.refresh(farms)
    end
    if g_dedicatedServer == nil and g_time >= displayTime then
        displayTime = g_time + DISPLAY_MS
        updateDisplays()
    end
end

function M.reset()
    monitors, animations, displayTime, readingTime = {}, {}, 0, 0
end

-- ----------------------------------------------------------
--  Placeable
-- ----------------------------------------------------------
function M:onLoad(savegame)
    local spec, xmlFile = self[SPEC], self.xmlFile
    local pallet = xmlFile:getValue(KEY .. "#pallet")
    spec.pallet = pallet ~= nil and Utils.getFilename(pallet, self.baseDirectory) or nil
    spec.boxes = PowerStorage.loadBoxes(xmlFile, KEY)
    for _, name in ipairs(CONTROLS) do
        spec[name] = xmlFile:getValue(KEY .. "#" .. name, nil, self.components, self.i3dMappings)
    end
    spec.buttons, spec.points, spec.displays = {}, {}, {}
    for button, node in pairs({[M.MENU] = spec.menuButton, [M.RESET] = spec.resetButton}) do
        local x, y, z = getTranslation(node)
        spec.buttons[button] = {node = node, x = x, y = y, z = z}
    end
    for _, name in ipairs(DISPLAYS) do
        spec.displays[name] = {node = xmlFile:getValue(KEY .. "#" .. name, nil, self.components, self.i3dMappings)}
    end
    setDisplaysVisible(spec, false)
    spec.isOpen, spec.page, spec.busyUntil = false, 0, 0
    spec.isVisual = self.isClient and g_dedicatedServer == nil
    StoragePowerPlant.applyPaint(self, xmlFile:getValue(KEY .. "#paintSlot"))
    -- Known to ADS as something on a wall, so that it puts nothing onto it.
    local wall = PowerStorage.getAds("ADS_WallMount")
    if wall ~= nil and wall.initialize ~= nil then
        wall.initialize(self, {clearance = 0.001})
    end
end

function M:onFinalizePlacement()
    if self.propertyState ~= PlaceablePropertyState.CONSTRUCTION_PREVIEW then
        monitors[self] = true
        displayTime, readingTime = 0, 0
    end
end

--- Also before it is sold or packed up, delete() comes later.
function M.remove(self)
    monitors[self], animations[self] = nil, nil
end

function M:onDelete()
    M.remove(self)
end

function M:loadFromXMLFile(xmlFile, key)
    local page = xmlFile:getValue(key .. "#page", 0)
    setState(self, xmlFile:getValue(key .. "#isOpen", false), page > 0 and page < #PowerLedger.PERIODS and page or 0)
end

function M:saveToXMLFile(xmlFile, key, usedModNames)
    xmlFile:setValue(key .. "#isOpen", self[SPEC].isOpen)
    xmlFile:setValue(key .. "#page", self[SPEC].page)
end

function M:onWriteStream(streamId, connection)
    if not connection:getIsServer() then
        streamWriteBool(streamId, self[SPEC].isOpen)
        streamWriteUIntN(streamId, self[SPEC].page, PAGE_BITS)
    end
end

function M:onReadStream(streamId, connection)
    if connection:getIsServer() then
        local isOpen = streamReadBool(streamId)
        setState(self, isOpen, streamReadUIntN(streamId, PAGE_BITS))
    end
end

-- ----------------------------------------------------------
--  Network event: something was pressed, from the server to all
-- ----------------------------------------------------------
PowerMonitorEvent = {}
local PowerMonitorEvent_mt = Class(PowerMonitorEvent, Event)
InitEventClass(PowerMonitorEvent, "PowerMonitorEvent")

function PowerMonitorEvent.emptyNew()
    return Event.new(PowerMonitorEvent_mt)
end

function PowerMonitorEvent.new(monitor, button, isOpen, page)
    local self = PowerMonitorEvent.emptyNew()
    self.monitor, self.button, self.isOpen, self.page = monitor, button, isOpen, page
    return self
end

function PowerMonitorEvent:writeStream(streamId, connection)
    NetworkUtil.writeNodeObject(streamId, self.monitor)
    streamWriteUIntN(streamId, self.button, 2)
    streamWriteBool(streamId, self.isOpen)
    streamWriteUIntN(streamId, self.page, PAGE_BITS)
end

function PowerMonitorEvent:readStream(streamId, connection)
    self.monitor = NetworkUtil.readNodeObject(streamId)
    self.button = streamReadUIntN(streamId, 2)
    self.isOpen = streamReadBool(streamId)
    self.page = streamReadUIntN(streamId, PAGE_BITS)
    self:run(connection)
end

function PowerMonitorEvent:run(connection)
    if connection:getIsServer() and self.monitor ~= nil and monitors[self.monitor] ~= nil then
        setState(self.monitor, self.isOpen, self.page, self.button)
    end
end
