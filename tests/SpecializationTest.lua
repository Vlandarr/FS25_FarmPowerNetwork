-- The game sets up the specializations after loading the mods, when g_currentModName is nil again.
-- In 0.1.0.0 that stopped BatteryPackHolder: the packs in pallets and transports were not saved.
local registered = {}
local function newSchema()
    return {register = function(_, _, path) registered[path] = true end, setXMLSpecializationType = function() end,
        addDelayedRegistrationFunc = function() end}
end
Vehicle, LoadTrigger = Vehicle or {}, LoadTrigger or {registerXMLPaths = function() end}
Vehicle.xmlSchema, Vehicle.xmlSchemaSavegame = newSchema(), newSchema()
local name = g_currentModName
g_currentModName, g_currentModDirectory = nil, nil
BatteryPackHolder.initSpecialization()
if MobileBatteryStorage ~= nil then MobileBatteryStorage.initSpecialization() end
if StorageDelivery ~= nil then StorageDelivery.initSpecialization() end
PlaceableBatteryStorage.registerXMLPaths(newSchema(), "placeable")
PlaceableBatteryStorage.registerSavegameXMLPaths(newSchema(), "p")
StorageChargingStation.registerXMLPaths(newSchema(), "placeable")
WaterPump.registerXMLPaths(newSchema(), "placeable")
g_currentModName, g_currentModDirectory = name, ROOT
assert(registered["vehicles.vehicle(?)." .. name .. ".batteryPackHolder#isOpened"])
assert((MobileBatteryStorage == nil or registered["vehicles.vehicle(?)." .. name .. ".mobileStorage#openDoors"]) and registered["vehicles.vehicle(?)." .. name .. ".batteryPackHolder.pack(?)#calendar"])
-- No script reads the name later on
for _, file in ipairs({"PowerInverter", "StoragePowerPlant", "BatteryPackHolder", "MobileBatteryStorage", "StorageTrailerLock", "StorageScreen", "PowerGenerators", "PowerProductions", "StorageChargingStation", "WaterPump", "PowerMonitor", "PowerLedger", "PowerTariff", "StorageSettings", "PlaceableBatteryStorage", "StorageDelivery", "StorageControls", "StorageInventory", "PowerGrid", "PowerStorage", "main"}) do
    local depth = 0
    for line in io.lines(ROOT .. "scripts/" .. file .. ".lua") do
        assert(not (line:match("^%s+") and line:gsub("%-%-.*", ""):find("g_currentMod[ND]")), file .. ": " .. line)
    end
end
