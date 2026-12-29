-- Game functions the scripts need, as far as the tests use them.
g_currentModName, g_currentModDirectory, g_time = "PSA", ROOT, 0
g_server, g_screenAspectRatio = {}, 16 / 9
ADS = {}
ADS_ElectricityBillEvent = {send = function() end}     -- monthly note of newer ADS builds
_G["FS25_AdvancedDamageSystem"] = ADS
errors = {}
Logging = {error = function(text, ...) table.insert(errors, string.format(text, ...)) end, warning = function() end,
    info = function() end, xmlWarning = function() end, xmlError = function() end}
FarmManager = {SPECTATOR_FARM_ID = 0, FARM_ID_SEND_NUM_BITS = 4}
FSBaseMission = {INGAME_NOTIFICATION_CRITICAL = 3, INGAME_NOTIFICATION_INFO = 1}
Overlay = {new = function(file) return setmetatable({file = file}, {__index = function() return function() end end}) end}
MoneyType = {PROPERTY_INCOME = "property"}
notices = {}
VehiclePropertyState = {OWNED = 1, SHOP_CONFIG = 9}
PlaceablePropertyState = {OWNED = 1, CONSTRUCTION_PREVIEW = 9}
VehicleLoadingState, PlaceableLoadingState = {OK = 1, ERROR = 2}, {OK = 1, ERROR = 2}
XMLValueType = setmetatable({}, {__index = function(_, key) return key end})
InputAction = setmetatable({}, {__index = function(_, key) return key end})
MathUtil = {vector3Length = function(x, y, z) return math.sqrt(x * x + y * y + z * z) end,
    vector2Length = function(x, y) return math.sqrt(x * x + y * y) end}
Class = function(class, parent) return {__index = setmetatable(class, {__index = parent})} end
Event = {new = function(mt) return setmetatable({}, mt) end}
InitEventClass = function() end
Utils = {getFilename = function(name, dir) return dir .. name end,
    overwrittenFunction = function(old, new) return function(self, ...) return new(self, old, ...) end end,
    appendedFunction = function(a, b) return function(...) if a then a(...) end return b(...) end end}
g_i18n = {getText = function(_, key) return key end}
function bitAND(a, b) local r, p = 0, 1 while a > 0 and b > 0 do if a % 2 == 1 and b % 2 == 1 then r = r + p end
    a, b, p = math.floor(a / 2), math.floor(b / 2), p * 2 end return r end

-- Nodes: {x, y, z}
function getWorldTranslation(node) return node.x, node.y, node.z end
function localDirectionToWorld(node, x, y, z) local a = node.yaw or 0 return x * math.cos(a) + z * math.sin(a), y, z * math.cos(a) - x * math.sin(a) end
function localToWorld(node, x, y, z) return node.x + x, node.y + y, node.z + z end
function worldToLocal(node, x, y, z) return x - node.x, y - node.y, z - node.z end
function setVisibility(node, isVisible) node.isVisible = isVisible end
function getRotation(node) return 0, 0, 0 end
function setRotation(node, x, y, z) node.ry = y end
function project(...) if projectTest ~= nil then return projectTest(...) end return 0.5, 0.5 end
function createTransformGroup() return {x = 0, y = 0, z = 0} end
function link(parent, node) node.parent = parent end
function setTranslation(node, x, y, z) if node.parent ~= nil then x, y, z = x + node.parent.x, y + node.parent.y, z + node.parent.z end node.x, node.y, node.z = x, y, z end
function streamWriteFloat32(s, v) streamWriteString(s, string.format("%.9g", v)) end
function streamReadFloat32(s) return tonumber(streamReadString(s)) end
streamWriteInt32, streamReadInt32 = streamWriteFloat32, streamReadFloat32

-- Stream: a queue that checks types and sizes
Stream = {}
function Stream.new() return {first = 1, last = 0, items = {}} end
local function put(s, kind, value) s.last = s.last + 1 s.items[s.last] = {kind, value} end
local function get(s, kind) local item = s.items[s.first] assert(item, "stream empty for " .. kind)
    assert(item[1] == kind, "wrote " .. item[1] .. ", read " .. kind) s.first = s.first + 1 return item[2] end
function streamWriteBool(s, v) assert(type(v) == "boolean") put(s, "bool", v) return v end
function streamReadBool(s) return get(s, "bool") end
function streamWriteUIntN(s, v, bits) assert(v == math.floor(v) and v >= 0 and v < 2 ^ bits, "range " .. v) put(s, "uint" .. bits, v) end
function streamReadUIntN(s, bits) return get(s, "uint" .. bits) end
function streamWriteString(s, v) assert(type(v) == "string") put(s, "string", v) end
function streamReadString(s) return get(s, "string") end
function streamWriteUInt8(s, v) streamWriteUIntN(s, v, 8) end
function streamReadUInt8(s) return streamReadUIntN(s, 8) end
NetworkUtil = {writeNodeObject = function(s, o) put(s, "object", o) end, readNodeObject = function(s) return get(s, "object") end}

-- XML: flat key/value file
Xml = {}
Xml.__index = Xml
function Xml.new(values) return setmetatable({values = values or {}}, Xml) end
function Xml:setValue(key, value) assert(value ~= nil, key) self.values[key] = value end
function Xml:getValue(key, default, asTable)
    local value = self.values[key]
    if value == nil then value = default end
    if asTable == true and type(value) == "string" then
        local list = {} for number in value:gmatch("%S+") do list[#list + 1] = tonumber(number) end return list
    end
    return value
end
function Xml:hasProperty(key) for k in pairs(self.values) do if k:sub(1, #key) == key then return true end end return false end
function Xml:iterate(key, callback) local i = 0 while true do local k = string.format("%s(%d)", key, i)
    if not self:hasProperty(k) then return end callback(i, k) i = i + 1 end end

g_fillTypeManager = {getFillTypeIndexByName = function(_, name) return name == "ELECTRICCHARGE" and 7 or nil end,
    getFillTypeByIndex = function(_, index) return index == 7 and {pricePerLiter = 0.35} or nil end}
g_storeManager = {getItemByXMLFilename = function(_, name) return {lifetime = 240, xmlFilename = name} end}
g_currentMission = {getFarmId = function() return 1 end, addIngameNotification = function(_, _, text) table.insert(notices, text) end, accessHandler = {canPlayerAccess = function(_, object, player) return object:getOwnerFarmId() == player.farmId end,
    canFarmAccess = function(_, farmId, object) return object:getOwnerFarmId() == farmId end}}

local function dofileMod(name) return assert(loadfile(ROOT .. "scripts/" .. name))() end
dofileMod("PowerStorage.lua")
PowerStorage.CONFIG.UPKEEP = false      -- the tests from before the upkeep. CareTest.lua and the ones after it turn it on
PowerStorage.CONFIG.LIFE_SPREAD = 0       -- all packs alike. WeakestTest.lua turns it on
dofileMod("StorageCare.lua")
dofileMod("StorageSettings.lua")
dofileMod("StorageWheel.lua")
dofileMod("PowerLedger.lua")
dofileMod("PowerTariff.lua")
dofileMod("PowerGrid.lua")
dofileMod("PlaceableBatteryStorage.lua")
dofileMod("BatteryPackHolder.lua")
DynamicMountAttacher = {addDynamicMountedObject = function() end}
dofileMod("PowerGenerators.lua")
dofileMod("PowerProductions.lua")
dofileMod("PowerWaste.lua")
dofileMod("PowerUsage.lua")
dofileMod("PowerMenu.lua")
dofileMod("RangeRing.lua")
dofileMod("PowerInverter.lua")
dofileMod("StoragePowerPlant.lua")
dofileMod("PowerMonitor.lua")
dofileMod("StorageChargingStation.lua")
dofileMod("WaterPump.lua")
dofileMod("StorageScreen.lua")
dofileMod("StorageTrailerLock.lua")
dofileMod("MobileBatteryStorage.lua")
PlayerInputComponent = {}
ConfigurationUtil = {getSaveIdByConfigId = function(file, name, id) local item = g_storeManager:getItemByXMLFilename(file)
    return item.configurations and item.configurations[name] and item.configurations[name][id] and item.configurations[name][id].saveId end,
    getConfigItemByConfigId = function(file, name, id) local item = g_storeManager:getItemByXMLFilename(file) return item.configurations and item.configurations[name] and item.configurations[name][id] end}
dofileMod("StorageDelivery.lua")
dofileMod("PlantTransport.lua")
dofileMod("StorageControls.lua")
dofileMod("StorageInventory.lua")
dofileMod("StorageDismantle.lua")
dofileMod("PowerCategory.lua")
UsedOilTank = {addFluid = function() end, remove = function() end, collectPoints = function() end}
dofileMod("StorageService.lua")
ADS.ADS_Config = {COMPONENTS = {VEHICLE_LIFESPAN = 100}}

local nextId = 0
--- What every object of the game has. spec functions are called like the game does.
function newObject(x, z, farmId)
    nextId = nextId + 1
    return {isServer = true, isClient = false, isRegistered = true, rootNode = {x = x or 0, y = 0, z = z or 0}, farmId = farmId or 1,
        age = 0, dirty = 0, active = 0, uniqueId = "o" .. nextId, components = {{}}, propertyState = 1, price = 0,
        getOwnerFarmId = function(self) return self.farmId end, getNextDirtyFlag = function() return 1 end,
        raiseDirtyFlags = function(self) self.dirty = self.dirty + 1 end, raiseActive = function(self) self.active = self.active + 1 end,
        getPrice = function(self) return self.price end, getName = function() return "unit" end,
        removeFromPhysics = function() end, setVisibility = function() end, setMassDirty = function() end,
        register = function(self) self.isRegistered = true end, onSell = function(self) self.sold = true end,
        canBeSold = function() return true end, delete = function(self) self.isDeleted = true end}
end

--- Cabinet or skid with numSlots packs behind one door.
function newUnit(numSlots, x, z, farmId, enclosurePrice, packKind)
    local unit = newObject(x, z, farmId)
    unit.storeItem, unit.configFileName, unit.baseDirectory = {lifetime = 240}, "cabinet.xml", ""
    local values = {["placeable.batteryStorage#enclosurePrice"] = enclosurePrice or 3000, ["placeable.batteryStorage#pallet"] = "transport.xml", ["placeable.batteryStorage#packKind"] = packKind,
        ["placeable.batteryStorage.door(0)#node"] = {x = unit.rootNode.x, y = 1, z = unit.rootNode.z},
        ["placeable.batteryStorage.door(0)#openRotation"] = "0 1.5 0"}
    for i = 1, numSlots do
        local key = string.format("placeable.batteryStorage.pack(%d)", i - 1)
        values[key .. "#node"] = {x = unit.rootNode.x, y = 0.2 * i, z = unit.rootNode.z}
        values[key .. "#door"] = 1
    end
    unit.xmlFile = Xml.new(values)
    unit[PlaceableBatteryStorage.SPEC] = {}
    PlaceableBatteryStorage.onLoad(unit)
    unit.getSellPrice = function(self) return PlaceableBatteryStorage.getSellPrice(self) end
    PlaceableBatteryStorage.onFinalizePlacement(unit)
    return unit
end

function newHolder(kind, numSlots, x, z, farmId, enclosurePrice, packKind)
    local vehicle = newObject(x, z, farmId)
    vehicle.configFileName, vehicle.baseDirectory = kind .. ".xml", ""
    local values = {["vehicle.batteryPackHolder#kind"] = kind, ["vehicle.batteryPackHolder#numSlots"] = numSlots,
        ["vehicle.batteryPackHolder#enclosurePrice"] = enclosurePrice or 0, ["vehicle.batteryPackHolder#packKind"] = packKind}
    for i = 1, numSlots do values[string.format("vehicle.batteryPackHolder.slot(%d)#node", i - 1)] = {x = 0, y = 0, z = 0} end
    vehicle.xmlFile = Xml.new(values)
    vehicle[BatteryPackHolder.SPEC] = {}
    BatteryPackHolder.onLoad(vehicle)
    vehicle.getSellPrice = function(self) return BatteryPackHolder.getSellPrice(self) end
    BatteryPackHolder.onPostLoad(vehicle)
    return vehicle
end

--- Inverter on a wall. Everything within 100 m of it is connected.
--- maxPacks: 6 as the small one, nil for no limit. The small one can't sell. range: 100 m if nothing is said.
function newInverter(x, z, farmId, maxPacks, range)
    local inverter = newObject(x, z, farmId)
    inverter.configFileName, inverter.baseDirectory = "inverter.xml", ""
    inverter.xmlFile = Xml.new({["placeable.powerInverter#maxPacks"] = maxPacks, ["placeable.powerInverter#sellsPower"] = maxPacks == nil or maxPacks >= 40, ["placeable.powerInverter#pallet"] = "inverterTransport.xml", ["placeable.powerInverter#range"] = range, ["placeable.powerInverter#palletOption"] = maxPacks == 6 and 2 or nil, ["placeable.powerInverter#lampRun"] = {}, ["placeable.powerInverter#lampGrid"] = {},
        ["placeable.powerInverter#lampFault"] = {}, ["placeable.powerInverter.delivery.box(0)#min"] = "-0.575 -0.321 0", ["placeable.powerInverter.delivery.box(0)#max"] = "0.575 0.321 0.297"})
    inverter[PowerInverter.SPEC] = {}
    PowerInverter.onLoad(inverter)
    inverter.getSellPrice = function(self) return self.price end
    PowerInverter.onFinalizePlacement(inverter)
    return inverter
end
--- For tests that move things by hand.
function moveTo(object, x, z) object.rootNode.x, object.rootNode.z = x, z or object.rootNode.z PowerStorage.invalidate() end

function near(a, b, eps) assert(math.abs(a - b) <= (eps or 1e-6), string.format("expected %.9g, got %.9g", b, a)) end
function fill(unit, charge, throughput)
    for i = 1, unit.powerStorage.numSlots do unit.powerStorage.slots[i] = PowerStorage.newPack(charge, throughput) end
end
--- With an ADS that installs with the impact wrench: puts one into the player's hands, with the real work of ADS_WallMount.
--- Returns what lets that work run until it is done. Nothing changes with an older ADS.
function useWrench(player)
    if ADS.ADS_WallMount == nil then SpecializationUtil = SpecializationUtil or {} assert(loadfile(ADS_DIR .. "scripts/items/ADS_WallMount.lua"))() ADS.ADS_WallMount = ADS_WallMount end
    if ADS.ADS_WallMount.startInstallation == nil then return function() end end
    assert(loadfile(ADS_DIR .. "scripts/events/ADS_DismantleEvent.lua"))() ADS.ADS_DismantleEvent = ADS_DismantleEvent
    local wrench = {} player.getHeldHandTool = function() return wrench end
    ADS_PlayerWorkshop = {isImpactWrench = function(tool) return tool == wrench end, startMountWork = function() return true end, stopMountWork = function() end, playMountCompleted = function() end} ADS.ADS_PlayerWorkshop = ADS_PlayerWorkshop
    ADS_Utils, ADS_Hud = {isHeadlessServer = function() return false end}, {setHandActivity = function() end, clearHandActivity = function() end} ADS_Config = ADS_Config or ADS.ADS_Config
    ADS_Config.INSTALLATION_BOX = {INSTALL_MS = 2500, WORK_CHECK_MS = 100, PACKAGE_MOVE_M = 0.15}
    return function() for _ = 1, 60 do ADS_WallMount.update(50) end end
end
