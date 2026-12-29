-- ==========================================================
--  PowerCategory
--  "Power" as a category of its own, in the store for everything that arrives there, and in the construction menu
--  for everything that is placed from it.
--
--  Both have to exist before the game reads the store items. The type is the one of the game's pallets, as for ADS's category.
-- ==========================================================

PowerCategory = {}
local M = PowerCategory

local MOD_DIR = g_currentModDirectory
local NAME = "psaPower"             -- as in the XML files
local PICTURE, ICON = "store/batterySkid.dds", "icons/power.dds"

function M.register(manager)
    local title = g_i18n:getText("psa_category")
    if manager:getCategoryByName(NAME) == nil then
        local pallets = manager:getCategoryByName("PALLETS")
        local after = manager:getCategoryByName("adsVehicleMaintenance") ~= nil and "adsVehicleMaintenance" or "pallets"
        if pallets == nil or not manager:addCategory(NAME, title, PICTURE, pallets.type, MOD_DIR, after) then
            Logging.warning("PowerStorage: no category of its own in the store")
        end
    end
    if Platform.hasContruction and manager:getConstructionCategoryByName(NAME) == nil then
        local uvs = {0, 0, 0, 1, 1, 0, 1, 1}
        manager:addConstructionCategory(NAME, title, ICON, uvs, MOD_DIR)
        manager:addConstructionTab(NAME, NAME, title, ICON, uvs, MOD_DIR)
    end
end

function M.installHooks()
    -- First called for the game's own items, after all categories
    StoreManager.loadItemsFromXML = Utils.prependedFunction(StoreManager.loadItemsFromXML, function(manager)
        M.register(manager)
    end)
end
