-- Things moved after they were set up, without anyone being told (Move Placeables Advanced sets the position only): the networks
-- follow within two seconds, in and out of range, and nothing is worked out again while all stand still
local P, C = PowerStorage, PowerStorage.CONFIG
local settled = 0 PowerGrid.settleAll = function() settled = settled + 1 end
local function set(object, x, z, yaw) object.rootNode.x, object.rootNode.z, object.rootNode.yaw = x, z or 0, yaw end
local function wait() g_time = g_time + 2100 P.update() end
g_time = 5000 local unit, inverter = newUnit(6, 0), newInverter(50) fill(unit, 40) settled = 0
local function count(x) return #P.getFarmUnits(1, x or 50, 0) end
assert(count() == 1) wait() wait() assert(settled == 0, "nothing moved")
-- Storage out and in, the inverter out and in
set(unit, 500) P.update() assert(settled == 0 and count() == 1, "not in each frame") wait() assert(settled == 1 and count() == 0) set(unit, 0) wait() assert(count() == 1 and settled == 2)
set(inverter, 500) wait() assert(count() == 0 and not P.getHasInverter(1, 50, 0)) set(inverter, 50) wait() assert(count() == 1 and P.getHasInverter(1, 50, 0))
-- Bought and moved into range: Vlandarr's case
P.removeUnit(unit) local late = newUnit(6, 400) fill(late, 40) assert(count() == 0) set(late, 20) wait() assert(count() == 1) near(P.getAvailable(1, 50, 0), 240)
-- Solar panels, wind turbines and productions, asked before and after
local solar = newObject(300, 0) solar.rootNode.yaw = 0 assert(not P.getPlaceOf(solar).hasInverter and #P.getUnitsAround(solar) == 0) set(solar, 60) wait() assert(P.getPlaceOf(solar).hasInverter and #P.getUnitsAround(solar) == 1)
set(solar, 300) wait() assert(not P.getPlaceOf(solar).hasInverter) set(solar, 60) wait() assert(P.getPlaceOf(solar).hasInverter)
-- Turned on the spot counts: distances are to the edge. A tremble does not. Deleted things are no trouble
settled = 0 set(solar, 60, 0, 1.5) wait() assert(settled == 1) P.getPlaceOf(solar) set(solar, 60.1, 0, 1.5) wait() assert(settled == 1) solar.isDeleted = true solar.rootNode = nil wait() assert(settled == 1)
-- Other farms keep their network
local theirs = newInverter(900, 0, 2) local other = newUnit(6, 900, 0, 2) assert(#P.getFarmUnits(2, 900, 0) == 1) local list = P.getFarmUnits(2, 900, 0) assert(count() == 1) set(late, 500) wait() assert(count() == 0 and P.getFarmUnits(2, 900, 0) == list)
-- A client follows, but settles nothing
settled = 0 local server = g_server g_server = nil set(late, 20) wait() assert(count() == 1 and settled == 0) g_server = server
