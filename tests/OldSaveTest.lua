-- A skid that a savegame of 0.1.0.4 holds on the Fliegl Vario V2, with the sections for the trailer off: cargo, packs as they were
if MobileBatteryStorage ~= nil then return "SKIP" end
local P, H = PowerStorage, BatteryPackHolder
local key = "vehicles.vehicle(0)" local own = key .. "." .. H.SPEC:sub(6)
local values = {[own .. "#hasPacks"] = true, [own .. "#isOpened"] = false, [key .. ".PSA.mobileStorage#openDoors"] = 8}
for i = 1, 40 do local p = own .. (".pack(%d)"):format(i - 1) values[p .. "#slot"], values[p .. "#charge"], values[p .. "#throughput"], values[p .. "#calendar"] = i, i, i * 10, 0.01 end
local skid = newHolder("transport", 40, 0, 0, 1, 10000) newInverter() H.onLoad(skid, {xmlFile = Xml.new(values), key = key})
local slots = skid[H.SPEC].slots for i = 1, 40 do near(slots[i].charge, i) near(slots[i].throughput, i * 10) near(slots[i].calendar, 0.01) end
assert(skid.powerStorage == nil and skid.psaTrailer == nil and StorageTrailerLock == nil) near(P.getAvailable(1, 0, 0), 0) near(P.store(1, 50), 0)
MountableObject = {MOUNT_TYPE_NONE = 0} skid.dynamicMountType = 0 assert(not StorageInventory.getIsMounted(skid) and #errors == 0, errors[1])
