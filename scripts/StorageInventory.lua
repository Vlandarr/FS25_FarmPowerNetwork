-- ==========================================================
--  StorageInventory
--  Packs, pallets, cabinets, skids, inverters, power monitors and used oil generators in ADS's Inventory tab, under Tools & Equipment.
--
--  * ADS only lists its own objects. The functions of ADS_Inventory that decide what an object
--    is and what can be done with it are wrapped, so list, buttons, permissions and the network
--    stay ADS's own.
--  * Resetting a placed cabinet or skid packs it up: its transport form at the shop, with the
--    same packs, their charge and their wear (on the spot: StorageDismantle.lua). The used oil generator comes back without its oil and
--    electricity, unpaid. ADS's question before a reset says so.
--  * ADS pays at least half of the price for its tools. Here it is what equipment and packs
--    are worth, whatever is stored in them.
-- ==========================================================

StorageInventory = {}
local M = StorageInventory

local ICON = "images/icons/service/consumables/battery.dds"

local hooksInstalled = false

--- Is something held by forks or a trailer?
function M.getIsMounted(vehicle)
    return vehicle.dynamicMountType ~= nil and vehicle.dynamicMountType ~= MountableObject.MOUNT_TYPE_NONE
end

local function isUnit(object)
    return PlaceableBatteryStorage.isStorage(object) or PowerInverter.isInverter(object) or StoragePowerPlant.isMovable(object)
        or PowerMonitor.isMonitor(object)
end

local function removeUnit(unit)
    if StoragePowerPlant.isMovable(unit) then
        return StoragePowerPlant.retire(unit)
    end
    if PowerInverter.isInverter(unit) then
        PowerInverter.remove(unit)
    elseif PowerMonitor.isMonitor(unit) then
        PowerMonitor.remove(unit)
    else
        PowerStorage.removeUnit(unit)
    end
end

local function isOurs(object)
    return object ~= nil and (isUnit(object) or BatteryPackHolder.getKind(object) ~= nil or StorageDelivery.isTransport(object))
end

--- Nil for an inverter, a power monitor and the used oil generator, packed or not.
local function getSlots(object)
    if PowerInverter.isInverter(object) or object.powerStorage == nil and object[BatteryPackHolder.SPEC] == nil then
        return nil
    elseif isUnit(object) then
        return object.powerStorage.slots, object.powerStorage.numSlots
    end
    return object[BatteryPackHolder.SPEC].slots, object[BatteryPackHolder.SPEC].numSlots
end

local function getIsBusy(object)
    return object.psaIsBeingPacked or object.psaTakePending
end

-- ----------------------------------------------------------
--  Server: back to the shop
-- ----------------------------------------------------------
function M.onTransportLoaded(_, vehicles, loadingState, unit)
    unit.psaIsBeingPacked = nil
    local vehicle = vehicles ~= nil and vehicles[1] or nil
    if loadingState ~= VehicleLoadingState.OK or not PowerStorage.isLive(vehicle) or not PowerStorage.isLive(unit)
        or getIsBusy(unit) or vehicle:getOwnerFarmId() ~= unit:getOwnerFarmId() then
        if PowerStorage.isLive(vehicle) then
            vehicle:delete()
        end
        return
    end
    M.moveInto(unit, vehicle)
    unit:delete()
end

--- Server: everything the unit has goes into its transport form. Afterwards the unit only has to be deleted.
function M.moveInto(unit, vehicle)
    PowerGrid.settleAll()
    if getSlots(unit) ~= nil then
        BatteryPackHolder.setSlots(vehicle, PowerStorage.copySlots(getSlots(unit)))
        StorageSettings.copy(unit.powerStorage.settings, vehicle[BatteryPackHolder.SPEC].settings)
        StorageCare.copy(unit.powerStorage.care, vehicle[BatteryPackHolder.SPEC].care)
    end
    if PlantTransport.getState(vehicle) ~= nil then
        PlantTransport.setState(vehicle, (StoragePowerPlant.getState(unit)))
        PlantTransport.empty(vehicle)
    end
    vehicle.price = unit:getPrice()
    vehicle.age = unit.age
    -- delete() may be carried out later. Nothing may be drawn or stored until then.
    removeUnit(unit)
    unit:onSell()
end

function M.packServer(unit)
    local filename = (unit[PlaceableBatteryStorage.SPEC] or unit[PowerInverter.SPEC] or unit[StoragePowerPlant.SPEC] or unit[PowerMonitor.SPEC]).pallet
    local storeItem = filename ~= nil and g_storeManager:getItemByXMLFilename(filename) or nil
    if storeItem == nil then
        Logging.error("StorageInventory: transport form '%s' not found", tostring(filename))
        return false
    end
    local data = VehicleLoadingData.new()
    data:setStoreItem(storeItem)
    data:setPropertyState(VehiclePropertyState.OWNED)
    data:setOwnerFarmId(unit:getOwnerFarmId())
    StorageDelivery.copyToPallet(unit, data, storeItem)
    if not data:setLoadingPlace(g_currentMission.storeSpawnPlaces, {}) then
        g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_INFO, g_i18n:getText("psa_shopFull"))
        return false
    end
    unit.psaIsBeingPacked = true
    data:load(M.onTransportLoaded, M, unit)
    return true
end

-- ----------------------------------------------------------
--  ADS
-- ----------------------------------------------------------
local function getDistance(player, x, z)
    if player == nil or player.rootNode == nil or player.rootNode == 0 then
        return nil
    end
    local px, _, pz = getWorldTranslation(player.rootNode)
    return MathUtil.vector2Length(x - px, z - pz)
end

--- Oil and electricity of the used oil generator, installed or not, and the size of its tank. Nil for anything else.
local function getPlantState(object)
    local state = PlantTransport.getState(object)
    if state ~= nil then
        return state, object[PlantTransport.SPEC].capacity
    elseif StoragePowerPlant.isMovable(object) then
        return StoragePowerPlant.getState(object)
    end
    return nil
end

local function setContents(entry, object)
    local slots, numSlots = getSlots(object)
    local state, capacity = getPlantState(object)
    if state ~= nil then
        local text = PlantTransport.describe(state, capacity)
        entry.purposeText = g_i18n:getText("psa_inventory_plant")
        entry.contents = {unit = "l", used = state.fuel, capacity = capacity, text = text}
        entry.detailText = text
        return
    end
    entry.purposeText = g_i18n:getText("psa_inventory_purpose")
    if slots == nil then
        return
    end
    local totals = PowerStorage.getTotals(slots, numSlots)
    local text = string.format(g_i18n:getText("psa_inventory_contents"), totals.packs, numSlots, totals.charge, totals.health * 100)
    entry.contents = {unit = "kWh", used = totals.charge, capacity = totals.capacity, text = text}
    entry.detailText = text
end

local function buildUnitEntry(inventory, unit, player)
    local quote = inventory.getSellQuote(unit, player)
    local info = inventory.getLocationInfo(unit, player)
    local storeItem = g_storeManager:getItemByXMLFilename(unit.configFileName)
    local farmId = unit:getOwnerFarmId()
    local entry = {
        object = unit, uniqueId = unit.uniqueId, category = inventory.CATEGORY.TOOLS, isStorage = false, storeItem = storeItem,
        name = unit:getName(), imageFilename = storeItem ~= nil and storeItem.imageFilename or nil,
        iconFilename = inventory.getItemIcon(unit), locationInfo = info, location = info.location,
        locationText = inventory.formatLocationText(info), placeText = inventory.formatLocationText(info, true),
        functionText = storeItem ~= nil and storeItem.functions ~= nil and table.concat(storeItem.functions, " ") or "",
        worldX = info.worldX, worldZ = info.worldZ, distance = info.distance,
        sellPrice = quote ~= nil and quote.payout or 0, isDisposal = false,
        canTeleport = inventory.canTeleport(unit, farmId), canSell = quote ~= nil and inventory.canSell(unit, farmId, player)
    }
    setContents(entry, unit)
    return entry
end

--- ADS asks before a reset. What is lost is added to its question, only while ADS asks it.
local function installWarning()
    local page = PowerStorage.getAds("ADS_InventoryPage")
    if page == nil or page.onClickTeleport == nil or YesNoDialog == nil then
        Logging.warning("PowerStorage: no question before a reset to add the loss of oil and electricity to")
        return
    end
    local onClickTeleport = page.onClickTeleport
    page.onClickTeleport = function(frame, element, ...)
        local row = element ~= nil and element.adsInvRow or nil
        local state = row ~= nil and row.object ~= nil and getPlantState(row.object) or nil
        if state == nil or state.fuel <= 0 and state.charge <= 0 then
            return onClickTeleport(frame, element, ...)
        end
        local show = YesNoDialog.show
        YesNoDialog.show = function(callback, target, text, ...)
            YesNoDialog.show = show
            return show(callback, target, tostring(text) .. "\n" .. g_i18n:getText("psa_reset_loses"), ...)
        end
        local isOk, message = pcall(onClickTeleport, frame, element, ...)
        YesNoDialog.show = show
        if not isOk then
            error(message, 0)
        end
    end
end

function M.installHooks()
    local inventory = PowerStorage.getAds("ADS_Inventory")
    if hooksInstalled or inventory == nil then
        return hooksInstalled
    end
    local orig = {}
    for _, name in ipairs({"classifyVehicle", "getLocationInfo", "formatLocationText", "canTeleport", "canSell", "getSellQuote",
        "getItemIcon", "collectItems", "resetToolToStoreServer", "sellItemServer"}) do
        orig[name] = inventory[name]
        if orig[name] == nil then
            Logging.error("PowerStorage: this version of Advanced Damage System has no ADS_Inventory.%s. Power storage is not listed there.", name)
            return false
        end
    end
    hooksInstalled = true
    installWarning()

    inventory.classifyVehicle = function(object, ...)
        if isOurs(object) then
            local isListed = PowerStorage.isLive(object)
                and (isUnit(object) and object.propertyState ~= PlaceablePropertyState.CONSTRUCTION_PREVIEW
                    or not isUnit(object) and object.propertyState == VehiclePropertyState.OWNED)
            return isListed and inventory.CATEGORY.TOOLS or nil
        end
        return orig.classifyVehicle(object, ...)
    end

    -- A placeable is neither held nor mounted.
    inventory.getLocationInfo = function(object, player, ...)
        if not isUnit(object) then
            return orig.getLocationInfo(object, player, ...)
        end
        local x, _, z = getWorldTranslation(object.rootNode)
        return {location = inventory.LOCATION.GROUND, worldX = x, worldZ = z, distance = getDistance(player, x, z)}
    end

    inventory.canTeleport = function(object, farmId, ...)
        if isUnit(object) then
            return PowerStorage.isLive(object) and not getIsBusy(object) and (farmId == nil or object:getOwnerFarmId() == farmId)
        end
        if isOurs(object) and M.getIsMounted(object) then
            return false
        end
        return orig.canTeleport(object, farmId, ...)
    end

    inventory.canSell = function(object, farmId, ...)
        if isUnit(object) then
            return PowerStorage.isLive(object) and not getIsBusy(object) and (farmId == nil or object:getOwnerFarmId() == farmId)
                and (object:canBeSold()) == true
        end
        return orig.canSell(object, farmId, ...)
    end

    inventory.getSellQuote = function(object, ...)
        if not isOurs(object) then
            return orig.getSellQuote(object, ...)
        end
        if inventory.classifyVehicle(object) == nil or getIsBusy(object) then
            return nil
        end
        return {payout = math.floor((object:getSellPrice())), isDisposal = false}
    end

    inventory.getItemIcon = function(object, ...)
        if isOurs(object) then
            return g_modManager:getModByName("FS25_AdvancedDamageSystem").modDir .. ICON
        end
        return orig.getItemIcon(object, ...)
    end

    inventory.collectItems = function(farmId, player, ...)
        local items = orig.collectItems(farmId, player, ...)
        if g_currentMission == nil or farmId == nil or farmId == 0 then
            return items
        end
        for _, entry in ipairs(items.tools) do
            if isOurs(entry.object) then
                setContents(entry, entry.object)
            end
        end
        local function addUnit(unit)
            -- A skid on a trailer is a vehicle, ADS has listed it already.
            if isUnit(unit) and PowerStorage.isLive(unit) and unit:getOwnerFarmId() == farmId
                and g_currentMission.accessHandler:canPlayerAccess(unit, player) ~= false then
                table.insert(items.tools, buildUnitEntry(inventory, unit, player))
            end
        end
        for unit in pairs(PowerStorage.getUnits()) do
            addUnit(unit)
        end
        for inverter in pairs(PowerStorage.getInverters()) do
            addUnit(inverter)
        end
        for plant in pairs(StoragePowerPlant.getPlants()) do
            addUnit(plant)
        end
        for monitor in pairs(PowerMonitor.getMonitors()) do
            addUnit(monitor)
        end
        table.sort(items.tools, function(a, b)
            local nameA, nameB = string.lower(tostring(a.name or "")), string.lower(tostring(b.name or ""))
            if nameA ~= nameB then
                return nameA < nameB
            end
            return tostring(a.uniqueId or "") < tostring(b.uniqueId or "")
        end)
        return items
    end

    inventory.resetToolToStoreServer = function(object, farmId, ...)
        if not isUnit(object) then
            if isOurs(object) and M.getIsMounted(object) then
                return false
            end
            local isReset = orig.resetToolToStoreServer(object, farmId, ...)
            if isReset == true and PlantTransport.getState(object) ~= nil then
                PlantTransport.empty(object)
            end
            return isReset
        end
        return g_server ~= nil and inventory.canTeleport(object, farmId) and M.packServer(object)
    end

    -- ADS checks the rights, pays and deletes. A placeable also wants to know that it is sold.
    inventory.sellItemServer = function(object, ...)
        if not isUnit(object) or g_server == nil then
            if PowerStorage.getIsUnit(object) and g_server ~= nil then
                PowerGrid.settleAll()
            end
            return orig.sellItemServer(object, ...)
        end
        if getIsBusy(object) or not (object:canBeSold()) then
            return false
        end
        PowerGrid.settleAll()
        local ownDelete = rawget(object, "delete")
        object.delete = function(unit, ...)
            unit.delete = ownDelete
            removeUnit(unit)
            unit:onSell()
            unit:delete(...)
        end
        local isSold, offer = orig.sellItemServer(object, ...)
        object.delete = ownDelete
        return isSold, offer
    end
    return true
end
