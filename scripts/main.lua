-- ==========================================================
--  Farm Power Network (ADS). The file is still called FS25_FarmPowerNetwork, see RENAME.md
--  Loads the parts of the mod and connects them with Advanced Damage System.
--
--  This mod loads after ADS: mods load by name, and ADS is a dependency. ADS is not changed,
--  its functions are wrapped while the game runs. If something ADS used to have is missing,
--  the log says which part of this mod does not work.
-- ==========================================================

local DIR = g_currentModDirectory

source(DIR .. "scripts/PowerStorage.lua")
source(DIR .. "scripts/StorageSettings.lua")
source(DIR .. "scripts/StorageCare.lua")
source(DIR .. "scripts/StorageWheel.lua")
source(DIR .. "scripts/PowerLedger.lua")
source(DIR .. "scripts/PowerTariff.lua")
source(DIR .. "scripts/PowerGrid.lua")
source(DIR .. "scripts/PowerGenerators.lua")
source(DIR .. "scripts/PowerProductions.lua")
source(DIR .. "scripts/PowerWaste.lua")
source(DIR .. "scripts/PowerUsage.lua")
source(DIR .. "scripts/PowerMenu.lua")
source(DIR .. "scripts/PowerShop.lua")
source(DIR .. "scripts/PowerShopMap.lua")
source(DIR .. "scripts/PowerShopFrame.lua")
source(DIR .. "scripts/RangeRing.lua")
source(DIR .. "scripts/StorageChargingStation.lua")
source(DIR .. "scripts/StorageScreen.lua")
--[[ VARIO V2: SKID LOCKS ONTO THE TRAILER. On and off with tools/sections.py vario
source(DIR .. "scripts/StorageTrailerLock.lua")
--]]
source(DIR .. "scripts/StorageControls.lua")
source(DIR .. "scripts/StorageInventory.lua")
source(DIR .. "scripts/StorageDismantle.lua")
source(DIR .. "scripts/PowerCategory.lua")
source(DIR .. "scripts/UsedOilTank.lua")
source(DIR .. "scripts/StorageService.lua")

-- Before the map: the game registers savegame paths and builds productions before loadMap.
PowerProductions.installHooks()
PowerWaste.installHooks()
PowerUsage.installHooks()
PowerCategory.installHooks()

local PowerStorageMain = {}

function PowerStorageMain:loadMap()
    if PowerStorage.getAds("ADS_Config") == nil then
        Logging.error("PowerStorage: Advanced Damage System was not loaded before this mod. Battery packs, billing and installation don't work without it.")
    end
    PowerGrid.installHooks()
    PowerGenerators.installHooks()
    StorageControls.installHooks()
    UsedOilTank.installHooks()
    StorageService.installHooks()
    StorageInventory.installHooks()
    StorageDelivery.installHooks()
    StorageDismantle.installHooks()
    PowerStorage.loadSettings()
    PowerWaste.load()
    PowerMenu.installHooks()
    self.shopRegistered = PowerShopFrame.register()
    self.shopTimer = 0
    g_messageCenter:subscribe(MessageType.DAY_CHANGED, PowerStorage.onDayChanged, PowerStorage)
    g_messageCenter:subscribe(MessageType.HOUR_CHANGED, PowerStorage.onHourChanged, PowerStorage)
    g_messageCenter:subscribe(MessageType.HOUR_CHANGED, PowerTariff.onHourChanged, PowerTariff)
    g_messageCenter:subscribe(MessageType.HOUR_CHANGED, StoragePowerPlant.onHourChanged, StoragePowerPlant)
end

function PowerStorageMain:deleteMap()
    g_messageCenter:unsubscribeAll(PowerStorage)
    g_messageCenter:unsubscribeAll(PowerTariff)
    g_messageCenter:unsubscribeAll(StoragePowerPlant)
    PowerShopFrame.reset()
    PowerShop.reset()
    PowerTariff.reset()
    PowerGenerators.reset()
    PowerProductions.reset()
    PowerWaste.reset()
    PowerUsage.reset()
    WaterPump.reset()
    PowerGrid.resetGridCharging()
    StorageChargingStation.reset()
    PowerStorage.reset()
    StorageControls.reset()
    StorageScreen.reset()
    PowerInverter.reset()
    RangeRing.reset()
    PowerLedger.reset()
    PowerMonitor.reset()
    StoragePowerPlant.reset()
    UsedOilTank.reset()
    StorageService.reset()
    StorageDismantle.reset()
    StorageCare.reset()
end

function PowerStorageMain:update(dt)
    -- The ADS fleet page can be registered after our loadMap callback.
    if not self.shopRegistered then
        self.shopTimer = self.shopTimer + dt
        if self.shopTimer >= 500 then
            self.shopTimer = self.shopTimer % 500
            self.shopRegistered = PowerShopFrame.register()
        end
    end
    PowerStorage.update()
    PowerTariff.update()
    PowerGenerators.sendReceived()
    StorageScreen.update()
    PowerInverter.update()
    RangeRing.update()
    PowerLedger.update()
    PowerMonitor.update()
    PowerWaste.update()
    StoragePowerPlant.update()
    UsedOilTank.update(dt)
    StorageService.update(dt)
    StorageDismantle.update(dt)
end

FSBaseMission.sendInitialClientState = Utils.appendedFunction(FSBaseMission.sendInitialClientState, function(_, connection)
    PowerTariff.synchronize(connection)
    PowerWaste.synchronize(connection)
    PowerUsage.synchronize(connection)
    PowerLedger.synchronize(connection)
end)

-- Electricity of productions that is still on its way goes into storage or back to be sold. Then what they use is taken.
FSBaseMission.saveSavegame = Utils.prependedFunction(FSBaseMission.saveSavegame, function()
    PowerStorage.deliverProductions(true)
    PowerUsage.settle()
end)

-- Charging from the grid counts from here. Saving settles everything, so a loaded game goes on.
FSBaseMission.onStartMission = Utils.appendedFunction(FSBaseMission.onStartMission, function()
    PowerGrid.resetGridCharging()
    PowerGrid.settleAll()
    StoragePowerPlant.onHourChanged()
end)

addModEventListener(PowerStorageMain)
