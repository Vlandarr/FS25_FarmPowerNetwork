-- The warning at the cursor while a wind turbine or solar panel is placed: with a stand-in for the game's brush, whose code can't be read.
-- What it asks and writes (verifyPlacement, cursor:setMessage, cursor:setErrorMessage, each frame) is what other mods use of it.
local P, W, C = PowerStorage, PowerWaste, PowerStorage.CONFIG
PlaceableInfoTrigger, ProductionPoint = nil, nil
local shown, isBlocked, asks = nil, nil, true
local Cursor = {} Cursor.__index = Cursor function Cursor:setMessage(t) shown = {"white", t} end function Cursor:setErrorMessage(t) shown = {"red", t} end
ConstructionBrushPlaceable = {} ConstructionBrushPlaceable.__index = ConstructionBrushPlaceable
function ConstructionBrushPlaceable:verifyPlacement(x, y, z, yaw) if isBlocked then return 7, "blocked" end return nil end
function ConstructionBrushPlaceable:update(dt) assert(dt == 16) if asks then self.problem, self.text = self:verifyPlacement(self.x, 0, self.z, self.yaw) end
    if self.x == nil then return end if self.problem ~= nil then self.cursor:setErrorMessage(self.text) elseif self.price ~= 0 then self.cursor:setMessage("$" .. self.price) end end
W.installHooks()
local function newPreview(solar, wind, areas) local g = newObject(0, 0, 0) g.spec_placement = {testAreas = areas or {}} if solar then g.spec_solarPanels = {incomePerHour = solar, hasSolarPanels = solar > 0} end if wind then g.spec_windTurbine = {incomePerHour = wind} end return g end
local brush = setmetatable({cursor = setmetatable({}, Cursor), yaw = 0, x = 0, z = 0, price = 100}, ConstructionBrushPlaceable)
local function look(placeable, x, z) shown = nil if placeable then brush.placeable = placeable end brush.x, brush.z = x or brush.x, z or brush.z brush:update(16) assert(rawget(brush.cursor, "setMessage") == nil and rawget(brush.cursor, "setErrorMessage") == nil)
    return shown ~= nil and shown[1] == "red" and shown[2]:find("psa_place_noInverter") ~= nil end
local big, small, plain, wind = newPreview(372), newPreview(27), newPreview(0), newPreview(nil, 580)
-- None anywhere, then one in range, moving between both. It can always be placed, the price stays readable
assert(look(big) and shown[2]:find("$100", 1, true)) assert(brush:verifyPlacement(0, 0, 0, 0) == nil) local inverter = newInverter(150, 0, 1, 6) assert(look(big, 0)) assert(not look(big, 60) and shown[1] == "white" and shown[2] == "$100") assert(look(big, 49.9)) assert(not look(big, 50)) assert(look(big, 0))
newInverter(-90, 0, 2) assert(look(big, 0), "another farm's") local late = newInverter(0, 90, 1, 40) g_time = g_time + 1000 assert(not look(big, 0), "either kind, also when it comes while the preview stands still") PowerInverter.remove(late) g_time = g_time + 1000 assert(look(big, 0))
-- Small ones, a building without panels, one with neither, wind, wind without income
assert(not look(small) and not look(plain) and not look(newPreview())) assert(look(wind) and not look(newPreview(nil, 0))) assert(not look(newPreview(40)) and look(newPreview(41)))
C.SOLAR_LIMIT = 0 assert(look(small)) C.SOLAR_LIMIT = 1e6 assert(not look(big)) C.SOLAR_LIMIT = 40 g_time = g_time + 1000 assert(look(big)) g_time = g_time + 1000 C.INVERTER_RULE = false assert(not look(big) and not look(wind)) C.INVERTER_RULE = true g_time = g_time + 1000
-- What the game has to say comes first. Afterwards ours is back
isBlocked = true look(big) assert(shown[2] == "blocked") local problem, text = brush:verifyPlacement(0, 0, 0, 0) assert(problem == 7 and text == "blocked") isBlocked = false assert(look(big))
-- Without a price, not over the ground, and when the game doesn't ask in every frame
brush.price = 0 assert(look(big) and shown[2] == string.format("psa_place_noInverter", 100)) brush.price = 100 asks = false assert(look()) brush.x = nil shown = nil brush:update(16) assert(shown == nil) asks = true brush:update(16) assert(shown == nil) assert(look(big, 0, 0))
-- Not worked out again while it stands still
local count, get = 0, P.getHasInverterAt P.getHasInverterAt = function(...) count = count + 1 return get(...) end g_time = g_time + 1000 for _ = 1, 20 do g_time = g_time + 16 assert(look(big)) end assert(count == 1) look(big, 1) assert(count == 2) P.getHasInverterAt = get
-- The same distance as for one that stands: from its edge, however it is turned
local area = {center = {x = 10, z = 0}, size = {x = 40, z = 6}, rotYOffset = 0} local G = PowerGenerators
near(G.getDistanceAt(newPreview(372, nil, {area}), 5, 7, 0, 5 + 130, 7), 100) near(G.getDistanceAt(newPreview(372, nil, {area}), 5, 7, math.pi / 2, 5, 7 - 130), 100) near(G.getDistanceAt(newPreview(372, nil, {area}), 5, 7, math.pi / 2, 5 + 130, 7), 127)
local hall = newPreview(372, nil, {area}) hall.rootNode.x, hall.rootNode.z = 20, -4 for _, p in ipairs({{0, 0}, {150, 3}, {20, 99}, {-90, -60}}) do near(G.getDistance(hall, p[1], p[2]), G.getDistanceAt(hall, 20, -4, 0, p[1], p[2])) end
P.reset() newInverter(130, 0) assert(not look(newPreview(372, nil, {area}), 0, 0)) brush.yaw = math.pi / 2 assert(look()) brush.yaw = 0
-- Clients get the server's rule and limit
local s = Stream.new() PowerRuleEvent.new(false, 123):writeStream(s) PowerRuleEvent.emptyNew():readStream(s, {getIsServer = function() return true end}) assert(C.INVERTER_RULE == false and C.SOLAR_LIMIT == 123 and s.first == s.last + 1)
local sent W.synchronize({sendEvent = function(_, e) sent = e end}) assert(sent.isOn == false and sent.solarLimit == 123) C.INVERTER_RULE, C.SOLAR_LIMIT = true, 40 W.reset() assert(#errors == 0, errors[1])
