-- The ring that shows how far an inverter reaches: with empty hands at its marker, its size and colour, how long it stays, and only for who asked
UsedOilTank = {collectPoints = function() end, addFluid = function() end, remove = function() end}
local P, I, R, S, C = PowerStorage, PowerInverter, RangeRing, StorageControls, PowerStorage.CONFIG
local sounds, blocked, files = {}, false, {} ADS.ADS_Audio = {playAt = function(name, node) sounds[#sounds + 1] = name assert(node.x) end} ADS.ADS_WallMount = {canSeeControl = function() return not blocked end, initialize = function() end}
g_i18n.getText = function(_, key) return key == "psa_ring_show" and "show %.0f" or key end
-- The engine: the file with its three pieces, and what is made of them
local FILE = {children = {{name = "small"}, {name = "medium"}, {name = "large"}}} local roots, released = {}, 0
g_i3DManager = g_i3DManager or {} g_i3DManager.loadSharedI3DFile = function(_, path) files[#files + 1] = path return FILE, 77 end g_i3DManager.releaseSharedI3DFile = function(_, id) assert(id == 77) released = released + 1 end
function getChildAt(node, i) return assert(node.children[i + 1]) end function getRootNode() return "world" end function getTerrainHeightAtWorldPos(_, x, _, z) return 0.05 * x + 0.02 * z end g_terrainNode = 1 MathUtil.vector3Length = function(x, y, z) return math.sqrt(x * x + y * y + z * z) end
local plainGroup, plainLink, plainPlace = createTransformGroup, link, setTranslation
function createTransformGroup(name) local node = plainGroup(name) node.name = name if name == "psaRangeRing" then node.pieces = {} roots[node] = true end return node end
function clone(piece) return {piece = piece.name} end function link(parent, node) node.parent = parent if type(parent) == "table" and parent.pieces then table.insert(parent.pieces, node) end end
function setTranslation(node, x, y, z) if node.piece then node.x, node.y, node.z = x, y, z else plainPlace(node, x, y, z) end end function setDirection(node, ...) node.dir = {...} end function setScale(node, x, y, z) assert(x == 1 and y == 1) node.length = z end
local plainDelete = delete function delete(node) if roots[node] then roots[node] = nil else assert(node == FILE) end end
local function getRoots() local list = {} for root in pairs(roots) do list[#list + 1] = root end return list end
local function run(ms) for _ = 1, math.max(ms / 20, 1) do g_time = g_time + 20 R.update() end end
local MINUTE = 60000 g_time = 1000

-- Closed, on the ground, at its range, in the piece for it. A few pieces in each frame, and then nothing to do.
for _, case in ipairs({{50, "small", 31}, {100, "medium", 63}, {150, "large", 94}}) do
    local inverter = newInverter(20, -30, 1, 8, case[1]) assert(not R.getIsShown(inverter)) R.show(inverter) R.show(inverter) assert(R.getIsShown(inverter) and #getRoots() == 1) local root = getRoots()[1]
    R.update() assert(#root.pieces == 24) run(200) assert(#root.pieces == case[3], #root.pieces)
    for i, piece in ipairs(root.pieces) do local after = root.pieces[i % case[3] + 1] assert(piece.piece == case[2] and piece.isVisible) near(math.sqrt((piece.x - 20) ^ 2 + (piece.z + 30) ^ 2), case[1]) near(piece.y, 0.05 * piece.x + 0.02 * piece.z)
        near(piece.x + piece.dir[1] * piece.length, after.x) near(piece.y + piece.dir[2] * piece.length, after.y) near(piece.z + piece.dir[3] * piece.length, after.z) assert(piece.length > 9 and piece.length < 11) end
    R.hide(inverter) R.hide(inverter) assert(#getRoots() == 0 and not R.getIsShown(inverter)) I.remove(inverter)
end
assert(#files == 1 and files[1]:find("models/rangeRing.i3d", 1, true), "loaded once")
-- Not beyond the map
g_currentMission.terrainSize = 200 local edge = newInverter(80, 0, 1, 8, 50) R.show(edge) run(100) for _, piece in ipairs(getRoots()[1].pieces) do assert(piece.x < 100) end assert(#getRoots()[1].pieces < 31 and #getRoots()[1].pieces > 15) R.hide(edge) I.remove(edge) g_currentMission.terrainSize = 2048

-- 3 minutes, or what was chosen, also when it is chosen while the ring is there
local one, two = newInverter(0, 0, 1, 6, 50), newInverter(40, 0, 1, 40, 150) assert(C.RING_MINUTES == 3)
R.show(one) run(3 * MINUTE - 1000) assert(R.getIsShown(one)) run(2000) assert(not R.getIsShown(one) and #getRoots() == 0)
for _, minutes in ipairs({5, 10}) do C.RING_MINUTES = minutes R.show(one) run(minutes * MINUTE - 1000) assert(R.getIsShown(one)) run(2000) assert(not R.getIsShown(one)) end
R.show(one) run(4 * MINUTE) C.RING_MINUTES = 5 run(1000) assert(R.getIsShown(one)) C.RING_MINUTES = 3 run(1000) assert(not R.getIsShown(one))
-- Several at once, each with its own time
R.show(one) run(MINUTE) R.show(two) assert(#getRoots() == 2) run(2 * MINUTE + 1000) assert(not R.getIsShown(one) and R.getIsShown(two)) run(MINUTE) assert(#getRoots() == 0)
-- Moved in the build menu: it goes along and keeps its time. Sold: gone.
R.show(one) run(MINUTE) moveTo(one, 300) run(1000) assert(#getRoots() == 1 and #getRoots()[1].pieces == 31) near(math.sqrt((getRoots()[1].pieces[7].x - 300) ^ 2 + getRoots()[1].pieces[7].z ^ 2), 50) run(2 * MINUTE) assert(#getRoots() == 0) moveTo(one, 0)
R.show(one) R.show(two) I.remove(one) run(1000) assert(not R.getIsShown(one) and #getRoots() == 1) two.isDeleted = true run(1000) assert(#getRoots() == 0) two.isDeleted = nil one = newInverter(0, 0, 1, 6, 50)
-- Without one nothing is asked of the engine
local calls, position = 0, getWorldTranslation getWorldTranslation = function(...) calls = calls + 1 return position(...) end run(5000) assert(calls == 0) getWorldTranslation = position

-- The marker: at the front, in reach, with empty hands, where the impact wrench has its own
local held, holding, player = nil, false, newObject(0, 1.5) player.getHeldHandTool = function() return held end player.getAreHandsHoldingObject = function() return holding end g_localPlayer = player
local function points() local list = {} R.collectPoints(player, function(p, x, y, z) assert(x and y and z) list[#list + 1] = p end) return list end
moveTo(two, 500) local list = points() assert(#list == 1 and list[1].item == one and list[1].text == "show 50" and list[1].icon == StorageWheel.getOwnIcon("icons/range.dds") and list[1].isPowerStorage and list[1].action == S.RING)
player.rootNode.z = -1 assert(#points() == 0, "from behind") player.rootNode.z = 6 assert(#points() == 0, "too far") player.rootNode.z = 1.5 blocked = true assert(#points() == 0) blocked = false player.farmId = 2 assert(#points() == 0) player.farmId = 0 assert(#points() == 0) player.farmId = 1
-- Pressed: on this computer only, no word to the server, on a client as well
local events = 0 g_server.broadcastEvent = function() events = events + 1 end local server = g_server
for _, side in ipairs({server, false}) do g_server = side or nil g_client = {getServerConnection = function() return {sendEvent = function() events = events + 1 end} end}
    S.request(player, points()[1]) assert(R.getIsShown(one) and points()[1].text == "psa_ring_hide") S.request(player, points()[1]) assert(not R.getIsShown(one) and points()[1].text == "show 50") end
g_server = server assert(events == 0 and #sounds == 4 and sounds[1] == "world.button.press") assert(not S.requestServer(player, S.RING, one, 0, true, nil), "the server doesn't know it")
-- Leaving the map takes the ring and the file along
R.show(one) R.reset() assert(#getRoots() == 0 and released == 1 and not R.getIsShown(one)) R.reset() assert(released == 1)

-- The setting: each player's own. A client reads it from its file and nothing else, the host all of them.
local values, saved, saves = {}, {}, 0 function getUserProfileAppPath() return "/profile/" end function fileExists() return true end function createFolder() end function loadXMLFile() return 5 end function saveXMLFile() saves = saves + 1 end delete = function(file) assert(file == 5) end
function getXMLBool(_, key) return values[key] end function getXMLFloat(_, key) return values[key] end function setXMLBool(_, key, value) saved[key] = value end setXMLFloat = setXMLBool
local MINUTES, ENHANCED = "powerStorage.rangeRing#minutes", "powerStorage.enhancedPowerUsage#isOn"
g_server = nil values = {[MINUTES] = 10, [ENHANCED] = true} P.loadSettings() assert(C.RING_MINUTES == 10 and C.ENHANCED_POWER == false and saves == 0) P.saveSetting("ENHANCED_POWER") assert(saved[ENHANCED] == nil) C.RING_MINUTES = 3 values = {} P.loadSettings() assert(saved[MINUTES] == 3 and saved[ENHANCED] == nil and saves == 2)
g_server = server values = {[MINUTES] = 0, [ENHANCED] = true} P.loadSettings() assert(C.RING_MINUTES == 3 and C.ENHANCED_POWER == true) values[MINUTES] = 5 P.loadSettings() assert(C.RING_MINUTES == 5) C.ENHANCED_POWER, C.RING_MINUTES = false, 3
