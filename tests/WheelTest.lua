-- The settings behind one marker: opens, shows and changes values as ADS's wall heater, right click goes back, closes in the middle or beside it
UsedOilTank = {collectPoints = function() end, remove = function() end} StorageDelivery.collectWrenchHints = function() end StorageService.collectPoints = function() end StorageService.getHeldKind = function() end
local C, W, S, B = StorageControls, StorageWheel, StorageSettings, PlaceableBatteryStorage
local heater, sounds, marks = {}, {}, {} RenderText = {ALIGN_CENTER = 1, ALIGN_LEFT = 0} local texts = {}
for _, name in ipairs({"setTextAlignment", "setTextBold", "setTextColor", "drawFilledRect"}) do _G[name] = function() end end function renderText(_, _, _, text) texts[text] = true end function getTextWidth() return 0.1 end
GuiUtils = {getUVs = function(uvs) return uvs end} g_modManager = {getModByName = function() return {modDir = "ADS/"} end}
local drawn = {} Overlay.new = function(file) drawn[file] = true return setmetatable({}, {__index = function() return function() end end}) end
ADS.ADS_Audio = {play2D = function(id) sounds[#sounds + 1] = id end} ADS.ADS_Config = {SERVICE_POINTS = {MENU_OPEN_MS = 115}}
ADS.ADS_Canisters = setmetatable({}, {__index = function() return function() end end})
ADS.ADS_ServicePointHud = {getWorldControlFocus = function() end, activateWorldControl = function() error("not ours") end, draw = function() end, onHeaterRightClick = function() heater[#heater + 1] = true end,
    drawStationMarker = function(x, y, isAimed, icon, text) marks[#marks + 1] = {isAimed = isAimed, icon = icon, text = text} end}
assert(C.installHooks()) local hud = ADS.ADS_ServicePointHud
local unit = newUnit(8, 0, 0) unit.powerStorage.doors[1].node = {x = 9, y = 9, z = 9} local set = unit.powerStorage.settings for i = 1, 8 do unit.powerStorage.packs[i].markerNode = {x = 0, y = 50, z = 0} end
unit.powerStorage.panel = S.loadPanel(Xml.new({["k.panel#switchNode"] = {x = -0.3, y = 1.6, z = 0.4}, ["k.panel#node"] = {x = 0, y = 1.2, z = 0.4}, ["k.panel#door"] = 1}), "k")
local held local player = {farmId = 1, rootNode = {x = 0, y = 0, z = 1.5}, getHeldHandTool = function() return held end, getAreHandsHoldingObject = function() return false end, getIsInVehicle = function() return false end} g_localPlayer = player
g_cameraManager = {getActiveCamera = function() return {x = 0, y = 1.6, z = 5} end} g_gui = {getIsGuiVisible = function() return false end} g_screenAspectRatio = 1
local cx, cy = 0, 0 projectTest = function(x, y) return 0.5 + x - cx, 0.5 + (y - 1.655) - cy, 0.5 end       -- the marker is at 1.655
local function look(x, y) cx, cy = x, y g_time = g_time + 1000 marks, texts = {}, {} hud.draw() return hud.getWorldControlFocus(player, true) end
assert(look(0, 0) == nil, "door is closed") B.setDoor(unit, 1, true)
local point = look(0, 0) if point == nil then error("no marker for the settings") end
assert(point.isMenu and #marks == 2 and point.text == "psa_wheel_title", "one marker for five settings, and the switch") assert(marks[1].icon:find("generatorSwitch") and point.icon ~= marks[1].icon)
local function press() local p = assert(hud.getWorldControlFocus(player, true)) hud.activateWorldControl(player, p, p.label) end
press() assert(W.getIsOpen(point) and sounds[1] == "ui.radial.open" and set.gridMode == 0) look(0, 0) assert(#marks == 0 and texts.psa_wheel_close and texts.psa_grid_off and texts["50 %"] and texts["100 %"] and texts["0 %"])
assert(drawn[ROOT .. "icons/sun.dds"]) for file in pairs({["ADS/images/textures/ui/servicePointWheel.dds"] = 1, ["ADS/images/icons/service/powerPlug.dds"] = 1}) do assert(drawn[file], file) end
if ADS_DIR then for file in pairs(drawn) do if file:sub(1, 4) == "ADS/" then local f = io.open(ADS_DIR .. file:sub(5)) assert(f, file) f:close() end end end
-- Five parts, from the top to the left and round
local function part(n) local angle = (n - 1) * 2 * math.pi / 5 return -0.09 * math.sin(angle), 0.09 * math.cos(angle) end
local function at(n, index) look(part(n)) assert(point.text == S.getText(set, index), point.text) press() end
at(1, S.GRID_MODE) assert(set.gridMode == 1) at(2, S.GRID_LIMIT) assert(set.gridLimit == 60) at(3, S.SOURCE_LIMIT) assert(set.sourceLimit == 10) at(4, S.RESERVE) assert(set.reserve == 10) at(5, S.SELL) assert(set.sellLevel == 50 and W.getIsOpen())
local function right(from, to) look(part(from)) hud.onHeaterRightClick(true, false) look(part(to)) hud.onHeaterRightClick(false, true) end
right(5, 5) assert(set.sellLevel == 0) right(5, 5) assert(set.sellLevel == 90) right(5, 2) assert(set.sellLevel == 90 and set.gridLimit == 60) right(3, 3) assert(set.sourceLimit == 100) assert(#heater == 0)
-- Middle, beside it, another thing in the hands, door shut: closed, nothing changed. Right clicks are ADS's again
look(0, 0) press() assert(not W.getIsOpen()) hud.onHeaterRightClick(true, false) assert(#heater == 1)
local function open() look(0, 0) press() assert(W.getIsOpen()) end open() look(0.2, 0) assert(not W.getIsOpen()) open() held = {} look(0, 0) assert(not W.getIsOpen()) held = nil
open() B.setDoor(unit, 1, false) look(0, 0) assert(not W.getIsOpen()) B.setDoor(unit, 1, true) open() player.rootNode.z = 9 look(0, 0) assert(not W.getIsOpen()) assert(set.reserve == 10 and set.gridMode == 1)
-- A client asks the server
player.rootNode.z = 1.5 open() look(0, 0.09) local sent g_server, g_client = nil, {getServerConnection = function() return {sendEvent = function(_, e) sent = e end} end} press() assert(sent.index == S.GRID_MODE and not sent.isOpen and set.gridMode == 1) right(3, 3) assert(sent.index == S.SOURCE_LIMIT and sent.isOpen and sent.action == C.SETTING)
C.reset() assert(not W.getIsOpen())
