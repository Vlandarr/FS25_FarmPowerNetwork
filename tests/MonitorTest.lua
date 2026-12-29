-- The power monitor EM-150: its door and buttons, what its screen shows, savegame, network, on the wall and back into its box
UsedOilTank = {collectPoints = function() end, addFluid = function() end, remove = function() end}
local P, L, M, C, D, I = PowerStorage, PowerLedger, PowerMonitor, StorageControls, StorageDelivery, StorageInventory
local sounds, blocked, known = {}, false, {} ADS.g_i18n = {getText = function(_, key) return "ADS " .. key end}
ADS.ADS_Audio = {playAt = function(name, node) sounds[#sounds + 1] = name assert(node.x) end} ADS.ADS_WallMount = {canSeeControl = function() return not blocked end, initialize = function(o, t) known[o] = t.clearance end}
g_currentMission.environment = {currentYear = 1, currentPeriod = 3, currentMonotonicDay = 10, currentHour = 8, daysPerPeriod = 2} L.update()
function setRotation(node, x, y, z) node.rx, node.ry, node.rz = x, y, z end function getTranslation(node) return node.lx, node.ly, node.lz end
local setPlace = setTranslation function setTranslation(node, x, y, z) if node.lx then node.now = {x, y, z} else setPlace(node, x, y, z) end end
local writes = 0 function setShaderParameter(node, name, a, b, c, d) writes = writes + 1 node[name] = {a, b, c, d} end
local painted = {} VehicleMaterial = {new = function() return {setColor = function(s, c) s.color = c end, apply = function(s, _, slot) painted[slot] = s.color end} end}
g_storeManager.getItemByXMLFilename = function(_, name) return {xmlFilename = name, configurations = {color = {[4] = {getColor = function() return "red" end}}}} end

-- Placed with what is in its own XML: the nodes in the mapping, the names in the code
local KEY = "placeable.powerMonitor" local file = assert(io.open(ROOT .. "storage/em150.xml")):read("*a") local tag = file:match("<powerMonitor.->") local function attribute(name) return assert(tag:match(name .. '="([^"]+)"'), name) end
local NODES = {"doorPivot", "latchPivot", "menuButton", "resetButton", "displayNow", "displayMore", "displayLevel", "displaySums"}
local function newMonitor(x, farmId, isPreview)
    local m = newObject(x, 0, farmId) local values = {[KEY .. "#pallet"] = attribute("pallet"), [KEY .. "#paintSlot"] = attribute("paintSlot")} m.isClient, m.baseDirectory, m.configFileName, m.configurations = true, "", "em150.xml", {color = 4}
    for i, name in ipairs(NODES) do attribute(name) values[KEY .. "#" .. name] = {x = m.rootNode.x, y = 1.6, z = 0.1, lx = 0.01 * i, ly = 0.2, lz = 0.13} end
    for i, low, high in file:gmatch('<box ()min="([^"]+)" max="([^"]+)"') do local n = 0 while values[KEY .. ".delivery.box(" .. n .. ")#min"] do n = n + 1 end values[KEY .. ".delivery.box(" .. n .. ")#min"], values[KEY .. ".delivery.box(" .. n .. ")#max"] = low, high end
    m.xmlFile, m[M.SPEC], m.price = Xml.new(values), {}, 300 if isPreview then m.propertyState = PlaceablePropertyState.CONSTRUCTION_PREVIEW end
    M.onLoad(m) M.onFinalizePlacement(m) m.getIsSynchronized, m.getSellPrice, m.getSellAction = function() return true end, function() return 150 end, function() return 1 end return m, m[M.SPEC] end
local one, spec = newMonitor(0) assert(M.getMonitors()[one] and known[one] == 0.001 and painted.ads_em100 == "red" and #spec.boxes == 3 and not spec.displays.displayNow.node.isVisible)
newMonitor(50, 1, true) local n = 0 for _ in pairs(M.getMonitors()) do n = n + 1 end assert(n == 1, "a preview in the build menu is none")

-- Door and buttons, through the same way as every control of the mod
local held, player = nil, newObject(0, 1.5) player.getHeldHandTool = function() return held end player.getAreHandsHoldingObject = function() return false end g_localPlayer = player
local events = {} g_server.broadcastEvent = function(_, event) events[#events + 1] = event end g_dedicatedServer = nil
local function points() local list = {} M.collectPoints(player, function(p, x, y, z) assert(x and y and z) list[#list + 1] = p end) table.sort(list, function(a, b) return a.index < b.index end) return list end
local function run(ms) for _ = 1, ms / 10 do g_time = g_time + 10 M.update() end end
local function press(button, target) return C.requestServer(player, C.MONITOR, target or one, button, not (target or one)[M.SPEC].isOpen) end
g_time = 1000 local list = points() assert(#list == 1 and list[1].index == M.DOOR and list[1].icon == "images/icons/service/portableEquipment/em100Open.dds" and list[1].text == "ADS ads_em100_open" and list[1].isPowerStorage)
assert(not press(M.MENU), "behind the closed door") player.rootNode.z = -1 assert(#points() == 0 and not press(M.DOOR), "from behind") player.rootNode.z = 6 assert(#points() == 0 and not press(M.DOOR), "too far") player.rootNode.z = 1.5
blocked = true assert(not press(M.DOOR)) blocked = false player.farmId = 2 assert(#points() == 0 and not press(M.DOOR)) player.farmId = 0 assert(not press(M.DOOR)) player.farmId = 1 held = {} assert(not press(M.DOOR)) held = nil assert(#events == 0 and #sounds == 0)
C.request(player, list[1]) assert(#events == 1 and spec.isOpen and sounds[1] == "world.meter.open" and events[1].button == M.DOOR) assert(#points() == 0 and not press(M.DOOR), "still moving")
run(100) assert(spec.latchPivot.rz < 0 and spec.doorPivot.ry == 0, "the latch first") run(300) assert(spec.doorPivot.ry < -0.1 and spec.doorPivot.ry > -2) run(300) near(spec.doorPivot.ry, math.rad(-120)) near(spec.latchPivot.rz, math.rad(-90))
list = points() assert(#list == 3 and list[1].icon:find("em100Close") and list[2].text == "ADS ads_em100_menu" and list[3].icon:find("em100Reset"))
C.request(player, list[2]) assert(spec.page == 1 and spec.isOpen and sounds[2] == "world.button.press") run(80) assert(spec.menuButton.now[3] < 0.13 - 0.001) run(100) near(spec.menuButton.now[3], 0.13) near(spec.menuButton.now[1], 0.03)
press(M.MENU) run(200) assert(spec.page == 2) press(M.MENU) run(200) assert(spec.page == 0, "around") press(M.MENU) run(200) press(M.RESET) run(200) assert(spec.page == 0) assert(not C.requestServer(player, C.MONITOR, one, M.DOOR, true), "is open already")

-- The screen: what the segments say, with ADS's own table of them
local shader = assert(io.open(ADS_DIR .. "scripts/items/ADS_ElectricityMeter.lua")):read("*a") local bits = shader:match("local DIGITS = {(.-)}") assert(bits, "ADS's digits") local glyph, digit = {}, 0 bits = bits:gsub("%[0%]%s*=", "") for v in bits:gmatch("%d+") do glyph[tonumber(v)] = tostring(digit) digit = digit + 1 end assert(digit == 10)
local function row(display, name) local node, text = spec.displays[display].node, "" for _, half in ipairs({"A", "B"}) do for _, v in ipairs(node[name .. "Digits" .. half]) do text = text .. (v == 0 and " " or assert(glyph[v], v)) end end
    local decimals = node.lcdState[name == "upper" and 3 or 4] return (decimals > 0 and text:sub(1, 8 - decimals) .. "." .. text:sub(9 - decimals) or text):gsub("^ +", "") end
local function shows(now, more, level, sums) for i, wanted in ipairs({now, more, level, sums}) do local d = NODES[4 + i] local text = row(d, "upper") .. " " .. row(d, "lower") assert(text == wanted, d .. ": " .. text .. ", not " .. wanted) end end
local unit = newUnit(8, 0) fill(unit, 0) run(2500) assert(spec.displays.displaySums.node.isVisible) shows("0.0 0.0", "0.0 0.0", "0 0.0", "0.0 0.0")
P.storeLater(60.04, {unit}) g_currentMission.environment.currentHour = 9 L.update() L.addUsed(1, 12.34) L.addSold(1, 1234567.8) run(2500) shows("60.0 60.0", "0.0 0.0", "15 60.0", "12.3 1234567.8") assert(spec.displays.displayNow.node.lcdState[1] == 0 and spec.displays.displayMore.node.lcdState[1] == 1 and spec.displays.displayLevel.node.lcdState[1] == 0)
press(M.MENU) run(1000) shows("60.0 60.0", "0.0 0.0", "15 0.0", "0.0 0.0") assert(spec.displays.displayLevel.node.lcdState[1] == 1 and spec.displays.displaySums.node.lcdState[1] == 1) press(M.MENU) run(1000) shows("60.0 60.0", "0.0 0.0", "15 60.0", "12.3 1234567.8") assert(spec.displays.displaySums.node.lcdState[1] == 2)
L.addSold(1, 98765432) g_currentMission.environment.currentHour = 10 L.update() run(2500) assert(row("displayMore", "lower") == "99999999" and row("displayNow", "lower") == "0.0", "sold in the hour that ended") assert(row("displaySums", "lower") == "99999999" or row("displaySums", "lower") == "99999999.", row("displaySums", "lower")) local before = writes run(3000) assert(writes == before, "nothing changed, nothing written")
player.rootNode.z = 30 run(1000) assert(not spec.displays.displayNow.node.isVisible, "from afar") player.rootNode.z = 1.5 run(1000) assert(spec.displays.displayNow.node.isVisible)
g_currentMission.getFarmId = function() return 2 end run(1000) assert(not spec.displays.displayNow.node.isVisible, "another farm's figures") g_currentMission.getFarmId = function() return 1 end

-- Savegame, and what a player gets who joins. Without movement or sound
local store, stream, quiet = Xml.new(), Stream.new(), #sounds M.saveToXMLFile(one, store, "k") assert(store.values["k#isOpen"] == true and store.values["k#page"] == 2) local toClient, toServer = {getIsServer = function() return false end}, {getIsServer = function() return true end}
local other, copy = newMonitor(20) M.loadFromXMLFile(other, store, "k") assert(copy.isOpen and copy.page == 2 and #sounds == quiet) near(copy.doorPivot.ry, math.rad(-120)) store.values["k#page"] = 7 M.loadFromXMLFile(other, store, "k") assert(copy.page == 0) M.loadFromXMLFile(other, Xml.new(), "k") assert(not copy.isOpen and copy.page == 0) near(copy.doorPivot.ry, 0)
M.onWriteStream(one, stream, toClient) M.onReadStream(other, stream, toServer) assert(copy.isOpen and copy.page == 2 and stream.first == stream.last + 1 and #sounds == quiet)
-- The event goes to clients only, one that the client doesn't know does nothing
local event = PowerMonitorEvent.new(other, M.DOOR, false, 1) event:writeStream(stream, toClient) PowerMonitorEvent.emptyNew():readStream(stream, toServer) assert(not copy.isOpen and copy.page == 1 and sounds[#sounds] == "world.meter.close" and stream.first == stream.last + 1) run(700) near(copy.doorPivot.ry, 0)
PowerMonitorEvent.new(other, M.DOOR, true, 1):run(toClient) assert(not copy.isOpen, "a client can't send it") PowerMonitorEvent.new(nil, M.DOOR, true, 1):run(toServer)
-- A second press before the first has ended: the first one's end is reached at once
PowerMonitorEvent.new(other, M.DOOR, true, 1):run(toServer) run(50) PowerMonitorEvent.new(other, M.MENU, true, 2):run(toServer) near(copy.doorPivot.ry, math.rad(-120)) run(300) near(copy.menuButton.now[3], 0.13)
-- A client asks the server
local sent local server = g_server g_server, g_client = nil, {getServerConnection = function() return {sendEvent = function(_, e) sent = e end} end} C.request(player, points()[2]) assert(sent.unit == one and sent.action == C.MONITOR and sent.index == M.MENU) g_server = server
StorageControlEvent.new(one, C.MONITOR, M.RESET, false):writeStream(stream, toServer) assert(stream.last >= stream.first) stream = Stream.new()
-- On a server without a screen nothing moves, but the reach is measured to where the door is
g_dedicatedServer = {} local bare, bareSpec = newMonitor(40) player.rootNode.x = 40 local silent = #sounds assert(press(M.DOOR, bare) and bareSpec.isOpen and #sounds == silent) near(bareSpec.doorPivot.ry, math.rad(-120)) run(1000) assert(press(M.MENU, bare) and bareSpec.page == 1) M.remove(bare) player.rootNode.x = 0 g_dedicatedServer = nil

-- In ADS's inventory; back at the shop it is in its box again
local pallet, packed = nil, nil VehicleLoadingData = {new = function() return setmetatable({setLoadingPlace = function() return true end, setFilename = function(_, f) pallet = f end, setStoreItem = function(_, item) pallet = item.xmlFilename end, load = function(_, callback, target, args) packed = newObject() callback(target, {packed}, 1, args) end}, {__index = function() return function() end end}) end}
ADS.ADS_Inventory = {CATEGORY = {TOOLS = "tools"}, LOCATION = {GROUND = "ground"}, classifyVehicle = function() end, getLocationInfo = function() end, formatLocationText = function() return "" end, canTeleport = function() return true end, canSell = function() end, getSellQuote = function() return "ads" end, getItemIcon = function() end, collectItems = function() return {tools = {}} end, resetToolToStoreServer = function() return "ads" end, sellItemServer = function(o) o:delete() return true end}
Farm, g_modManager = {PERMISSION = {}}, {getModByName = function() return {modDir = ""} end} g_currentMission.getHasPlayerPermission = function() return true end assert(I.installHooks()) local inventory, found = ADS.ADS_Inventory, 0
for _, item in ipairs(inventory.collectItems(1, player).tools) do if M.isMonitor(item.object) then found = found + 1 assert(item.canSell and item.contents == nil) end end assert(found == 2, found)
assert(inventory.resetToolToStoreServer(other, 1) and other.isDeleted and packed.price == 300 and pallet == "storage/em150Transport.xml" and M.getMonitors()[other] == nil) M.onDelete(other)
assert(inventory.sellItemServer(one) and M.getMonitors()[one] == nil and #points() == 0) M.reset() M.update() assert(#errors == 0, errors[1])
