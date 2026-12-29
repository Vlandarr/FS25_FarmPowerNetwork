-- ==========================================================
--  PowerMenu
--  The options of this mod in the game's menu: Settings, Game settings, below those of the game.
--
--  * The page and its elements belong to the game, which keeps them for as long as it runs. So they are added once, as
--    copies of a switch, a choice and a heading that are there, and filled in every time the page opens.
--  * "Enhanced power usage" is for the whole game: the host or an admin sets it. How long the ring at an inverter stays is
--    up to each player.
--  * If the page has changed in a new version of the game, the log says so and the options are still in
--    modSettings/FS25_FarmPowerNetwork.xml, enhancedPowerUsage#isOn and rangeRing#minutes.
-- ==========================================================

PowerMenu = {}
local M = PowerMenu

local isInstalled = false
local controls = {}             -- heading and boxes, for the focus of keyboard and controller
local enhanced, ringMinutes     -- the switch and the choice

local RING_MINUTES = {3, 5, 10}

--- What a copy brings along would be there twice.
local function renewFocusIds(element)
    element.focusId = FocusManager.serveAutoFocusId()
    for _, child in pairs(element.elements) do
        renewFocusIds(child)
    end
end

local function add(page, element)
    renewFocusIds(element)
    table.insert(page.controlsList, element)
    table.insert(controls, element)
end

local function addHeading(page)
    local layout = page.gameSettingsLayout
    for _, element in ipairs(layout.elements) do
        if element.name == "sectionHeader" then
            local heading = element:clone(layout)
            heading.id = "psaHeading"
            heading:setText(g_i18n:getText("psa_menu_title"))
            add(page, heading)
            return
        end
    end
end

--- A copy of an option of the game: its first element is the control with the help in it, its second the name.
local function addOption(page, template, id, title, help, callback)
    local box = template:clone(page.gameSettingsLayout)
    box.id = id .. "Box"
    local option = box.elements[1]
    option.id, option.target = id, M
    option:setCallback("onClickCallback", callback)
    option.elements[1]:setText(help)
    box.elements[2]:setText(title)
    add(page, box)
    return option
end

local function addEnhanced(page)
    enhanced = addOption(page, page.checkWoodHarvesterAutoCutBox, "psaEnhancedPower", g_i18n:getText("psa_menu_enhanced"),
        string.format(g_i18n:getText("psa_menu_enhancedHelp"), PowerUsage.POWER_SHARE * 100), "onEnhancedChanged")
end

local function addRingMinutes(page)
    local texts = {}
    for i, minutes in ipairs(RING_MINUTES) do
        texts[i] = string.format(g_i18n:getText("psa_menu_minutes"), minutes)
    end
    local option = addOption(page, page.multiVolumeVoiceBox, "psaRingMinutes", g_i18n:getText("psa_menu_ring"), g_i18n:getText("psa_menu_ringHelp"),
        "onRingMinutesChanged")
    option:setTexts(texts)
    option:setDisabled(false)
    ringMinutes = option
end

--- Shows what applies now.
function M.refresh()
    if enhanced ~= nil and g_currentMission ~= nil then
        enhanced:setState(PowerStorage.CONFIG.ENHANCED_POWER and BinaryOptionElement.STATE_RIGHT or BinaryOptionElement.STATE_LEFT)
        enhanced:setDisabled(not PowerUsage.getMayChange())
    end
    if ringMinutes ~= nil then
        -- Something else from the settings file shows as the next one of the choices
        local state = #RING_MINUTES
        for i = #RING_MINUTES, 1, -1 do
            state = PowerStorage.CONFIG.RING_MINUTES <= RING_MINUTES[i] and i or state
        end
        ringMinutes:setState(state)
    end
end

function M:onEnhancedChanged(state)
    PowerUsage.setEnhanced(state == BinaryOptionElement.STATE_RIGHT)
end

--- Also for rings that are there already.
function M:onRingMinutesChanged(state)
    PowerStorage.CONFIG.RING_MINUTES = RING_MINUTES[state] or RING_MINUTES[1]
    PowerStorage.saveSetting("RING_MINUTES")
end

local function registerFocus(_, gui)
    if #controls == 0 or gui ~= M.name then
        return
    end
    for _, control in ipairs(controls) do
        if FocusManager.currentFocusData.idToElementMapping[control.focusId] == nil then
            FocusManager:loadElementFromCustomValues(control, nil, nil, false, false)
        end
    end
    g_gui.screenControllers[InGameMenu].pageSettings.gameSettingsLayout:invalidateLayout()
end

function M.installHooks()
    if isInstalled or g_dedicatedServer ~= nil then
        return
    end
    isInstalled = true
    local menu = g_gui ~= nil and g_gui.screenControllers ~= nil and InGameMenu ~= nil and g_gui.screenControllers[InGameMenu] or nil
    local page = menu ~= nil and menu.pageSettings or nil
    if page == nil or page.gameSettingsLayout == nil or page.controlsList == nil or InGameMenuSettingsFrame == nil
        or InGameMenuSettingsFrame.onFrameOpen == nil then
        Logging.warning("PowerStorage: no options in the game's settings, the page is not there. They are in modSettings/FS25_FarmPowerNetwork.xml.")
        return
    end
    -- Each on its own: what is missing for one doesn't take the others along
    for _, part in ipairs({{"heading", addHeading}, {"enhancedPowerUsage", addEnhanced}, {"rangeRing", addRingMinutes}}) do
        local isDone, message = pcall(part[2], page)
        if not isDone then
            Logging.warning("PowerStorage: no %s in the game's settings (%s). The options are in modSettings/FS25_FarmPowerNetwork.xml.", part[1], tostring(message))
        end
    end
    if #controls == 0 then
        return
    end
    -- The focus only looks at elements whose target has the name of the page.
    M.name = page.name
    page.gameSettingsLayout:invalidateLayout()
    InGameMenuSettingsFrame.onFrameOpen = Utils.appendedFunction(InGameMenuSettingsFrame.onFrameOpen, M.refresh)
    FocusManager.setGui = Utils.appendedFunction(FocusManager.setGui, registerFocus)
end
