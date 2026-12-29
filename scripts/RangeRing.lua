-- ==========================================================
--  RangeRing
--  Shows how far an inverter reaches: a ring on the ground at its range, orange for a small one, green, blue for a large one.
--
--  * With empty hands, at the marker where the impact wrench removes and packs it. The same again takes it away, otherwise
--    it goes by itself after CONFIG.RING_MINUTES (in the game's settings, PowerMenu.lua).
--  * Only the player who asked for it sees it. Nothing goes over the network, and nothing is saved.
--  * It is made of straight pieces of models/rangeRing.i3d that follow the ground, a few in each frame until it is closed.
--    After that it costs nothing in Lua but a look at the clock.
--  * What has an edge, like wind turbines, solar panels and productions, counts from there. The ring is for the middle.
-- ==========================================================

RangeRing = {}
local M = RangeRing

local MOD_DIR = g_currentModDirectory

local FILE = "models/rangeRing.i3d"
local ICON = "icons/range.dds"
local SEGMENT_M = 10
local MIN_SEGMENTS = 12
local SEGMENTS_PER_FRAME = 24           -- of each ring
local CHECK_MS = 500
local MOVED_M = 0.25
local REACH = 2.6                       -- eye to the marker
local EYE_HEIGHT = 1.6
local SMALL_M, MEDIUM_M = 50, 100       -- up to this the first piece in the file, up to this the second

local rings = {}                        -- [inverter] = {root, piece, x, z, range, count, done, startedAt, lastY}
local pieces, request = nil, nil        -- the file, kept until the map is left
local nextCheck = 0

-- ----------------------------------------------------------
--  The ring
-- ----------------------------------------------------------
local function getPiece(range)
    if pieces == nil then
        local root, id = g_i3DManager:loadSharedI3DFile(MOD_DIR .. FILE, false, false)
        if root == nil or root == 0 then
            return nil
        end
        pieces, request = root, id
    end
    return getChildAt(pieces, range <= SMALL_M and 0 or range <= MEDIUM_M and 1 or 2)
end

--- Everything from the start, at the place where the inverter is now.
local function start(ring, inverter)
    if ring.root ~= nil then
        delete(ring.root)
    end
    local x, _, z = getWorldTranslation(inverter.rootNode)
    ring.x, ring.z, ring.done, ring.lastY = x, z, 0, nil
    ring.root = createTransformGroup("psaRangeRing")
    link(getRootNode(), ring.root)
end

local function getPoint(ring, i)
    local angle = 2 * math.pi * i / ring.count
    return ring.x + math.sin(angle) * ring.range, ring.z + math.cos(angle) * ring.range
end

local function addSegments(ring)
    local half = (g_currentMission.terrainSize or math.huge) * 0.5
    local last = math.min(ring.done + SEGMENTS_PER_FRAME, ring.count)
    for i = ring.done, last - 1 do
        local x, z = getPoint(ring, i)
        local nextX, nextZ = getPoint(ring, i + 1)
        local y = ring.lastY or getTerrainHeightAtWorldPos(g_terrainNode, x, 0, z)
        local nextY = getTerrainHeightAtWorldPos(g_terrainNode, nextX, 0, nextZ)
        ring.lastY = nextY
        if math.max(math.abs(x), math.abs(z), math.abs(nextX), math.abs(nextZ)) < half then         -- not beyond the map
            local dx, dy, dz = nextX - x, nextY - y, nextZ - z
            local length = MathUtil.vector3Length(dx, dy, dz)
            local node = clone(ring.piece, false, false, false)
            link(ring.root, node)
            setTranslation(node, x, y, z)
            setDirection(node, dx / length, dy / length, dz / length, 0, 1, 0)
            setScale(node, 1, 1, length)
            setVisibility(node, true)
        end
    end
    ring.done = last
end

function M.getIsShown(inverter)
    return rings[inverter] ~= nil
end

function M.show(inverter)
    local range = PowerInverter.getRange(inverter)
    local piece = getPiece(range)
    if piece == nil or rings[inverter] ~= nil then
        return
    end
    local ring = {piece = piece, range = range, startedAt = g_time,
        count = math.max(math.floor(2 * math.pi * range / SEGMENT_M + 0.5), MIN_SEGMENTS)}
    start(ring, inverter)
    rings[inverter] = ring
end

function M.hide(inverter)
    if rings[inverter] ~= nil then
        delete(rings[inverter].root)
        rings[inverter] = nil
    end
end

local function getHasMoved(ring, inverter)
    local x, _, z = getWorldTranslation(inverter.rootNode)
    return (x - ring.x) ^ 2 + (z - ring.z) ^ 2 > MOVED_M ^ 2
end

function M.update()
    if next(rings) == nil then
        return
    end
    local isCheck = g_time >= nextCheck
    if isCheck then
        nextCheck = g_time + CHECK_MS
    end
    for inverter, ring in pairs(rings) do
        if isCheck and (not PowerStorage.isLive(inverter) or PowerStorage.getInverters()[inverter] == nil
            or g_time - ring.startedAt >= PowerStorage.CONFIG.RING_MINUTES * 60000) then
            M.hide(inverter)
        else
            if isCheck and getHasMoved(ring, inverter) then
                start(ring, inverter)
            end
            if ring.done < ring.count then
                addSegments(ring)
            end
        end
    end
end

function M.reset()
    for inverter in pairs(rings) do
        M.hide(inverter)
    end
    if pieces ~= nil then
        delete(pieces)
        g_i3DManager:releaseSharedI3DFile(request)
    end
    rings, pieces, request, nextCheck = {}, nil, nil, 0
end

-- ----------------------------------------------------------
--  The marker at the inverter
-- ----------------------------------------------------------
--- In reach, in front of it and not behind something. Returns the node of the marker.
local function getReachable(inverter, player, px, pz)
    local x, _, z = getWorldTranslation(inverter.rootNode)
    if (x - px) ^ 2 + (z - pz) ^ 2 > (2 * REACH) ^ 2 or not PowerStorage.isLive(inverter)
        or player.farmId == nil or player.farmId == FarmManager.SPECTATOR_FARM_ID
        or not g_currentMission.accessHandler:canPlayerAccess(inverter, player) then
        return nil
    end
    local node = StorageDismantle.getMarkNode(inverter)
    if node == nil then
        return nil
    end
    local mx, my, mz = getWorldTranslation(node)
    local ex, ey, ez = localToWorld(player.rootNode, 0, EYE_HEIGHT, 0)
    local _, _, ahead = worldToLocal(inverter.rootNode, getWorldTranslation(player.rootNode))
    if ahead <= 0 or MathUtil.vector3Length(mx - ex, my - ey, mz - ez) > REACH then
        return nil
    end
    local wall = PowerStorage.getAds("ADS_WallMount")
    if wall ~= nil and wall.canSeeControl ~= nil and not wall.canSeeControl(inverter, player, node) then
        return nil
    end
    return node
end

--- For StorageControls, with empty hands.
function M.collectPoints(player, collect)
    local px, _, pz = getWorldTranslation(player.rootNode)
    for inverter in pairs(PowerStorage.getInverters()) do
        local node = getReachable(inverter, player, px, pz)
        if node ~= nil then
            local spec = inverter[PowerInverter.SPEC]
            if spec.ringPoint == nil then
                spec.ringPoint = {item = inverter, control = spec, index = 0, action = StorageControls.RING, isPowerStorage = true, kind = "powerStorage"}
            end
            local point = spec.ringPoint
            point.icon = StorageWheel.getOwnIcon(ICON)
            point.text = M.getIsShown(inverter) and g_i18n:getText("psa_ring_hide")
                or string.format(g_i18n:getText("psa_ring_show"), PowerInverter.getRange(inverter))
            collect(point, getWorldTranslation(node))
        end
    end
end

function M.onPressed(inverter)
    if M.getIsShown(inverter) then
        M.hide(inverter)
    else
        M.show(inverter)
    end
    local audio, node = PowerStorage.getAds("ADS_Audio"), StorageDismantle.getMarkNode(inverter)
    if audio ~= nil and audio.playAt ~= nil and node ~= nil then
        audio.playAt("world.button.press", node)
    end
end
