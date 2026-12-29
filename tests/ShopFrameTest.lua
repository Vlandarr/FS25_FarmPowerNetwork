-- Native shop frame against its actual XML controls, list templates and button callbacks.
-- Map rendering and network packets have their own tests. Here we check their handoff.
local function read(path)
    local file = assert(io.open(path, "rb"))
    local contents = file:read("*a")
    file:close()
    return contents
end
local function noop() end
local farm, manager, money = 1, true, 42000
g_currentMission.getFarmId = function() return farm end
g_currentMission.getMoney = function() return money end
g_currentMission.getHasPlayerPermission = function(_, key) return manager and key == "manageProductions" end
g_pixelSizeScaledX = 1 / 1920
GuiUtils = {getUVs = function(uvs) return uvs end}
local english = {}
for key, value in read(ROOT .. "translations/l10n_en.xml"):gmatch('<text name="(.-)" text="(.-)"') do
    english[key] = value
end
g_i18n.getText = function(_, key)
    if key:find("^psa_") then return assert(english[key], key) end
    return key
end
g_i18n.formatMoney = function(_, amount) return tostring(amount) end
ADS.ADS_Utils = {isHeadlessServer = function() return false end,
    updateMoneyBoxLayout = function(_, balance, _, _, _, value) balance:setText(value) end}
ShopMenu = {GUI_PROFILE = {SHOP_MONEY = "positive", SHOP_MONEY_NEGATIVE = "negative"}}

local Base = {initialize = noop, onFrameOpen = noop, onFrameClose = noop, update = noop,
    setMenuButtonInfo = function(self, buttons) self.buttons = buttons end, setMenuButtonInfoDirty = noop}
function Base.new(_, mt) return setmetatable({}, mt) end
TabbedMenuFrameElement = Base
local originalClass = Class
function Class(class, parent)
    class.superClass = function() return parent end
    return originalClass(class, parent)
end

local Element = {}
Element.__index = Element
function Element:setVisible(visible) self.visible = visible end
function Element:setDisabled(disabled) self.disabled = disabled end
function Element:setText(text) assert(type(text) == "string") self.text = text end
function Element:setImageFilename(path) assert(io.open(path, "rb")):close() self.image = path end
function Element:setSize(width) self.width = width end
function Element:setTexts(texts) self.texts = texts end
function Element:setState(state) self.state = state end
function Element:invalidateLayout() self.maxFlowSize = 0.3 end
function Element:applyProfile(profile) self.profile = profile end
function Element:getDescendantByName(name) return assert(self.children[name], name) end
function Element:getAttribute(name) return assert(self.children[name], name) end
function Element:setDataSource(source) self.source = source end
function Element:setDelegate(delegate) self.delegate = delegate end
function Element:setSelectedItem(section, index, notify)
    assert(self.cells[index], self.id .. " selected missing row")
    self.index = index
    if notify then self.delegate:onListSelectionChanged(self, section, index) end
end
function Element:reloadData()
    self.cells = {}
    for i = 1, self.source:getNumberOfItemsInSection(self, 1) do
        local name = self.source:getCellTypeForItemInSection(self, 1, i)
        local template = assert(self.source[name], "missing list template " .. name)
        local cell = setmetatable({children = {}}, Element)
        for attr in pairs(template.children) do cell.children[attr] = setmetatable({}, Element) end
        self.source:populateCellForItemInSection(self, 1, i, cell)
        self.cells[i] = cell
    end
end
local function click(frame, button)
    assert(not button.disabled, button.id .. " is disabled")
    return frame[button.action](frame, button)
end

g_gui = {loadProfiles = function(_, path) read(path) end}
function g_gui:loadGui(path, _, frame)
    local xml = read(path)
    for tag in xml:gmatch("<%w+%s+[^>]+>") do
        local id, action = tag:match(' id="(.-)"'), tag:match(' onClick="(.-)"')
        if action then assert(type(frame[action]) == "function", "missing callback " .. action) end
        if id ~= nil then
            local control = setmetatable({id = id, name = tag:match(' name="(.-)"'), action = action, children = {}}, Element)
            local group, index = id:match("^(%w+)%[(%d+)%]$")
            if group ~= nil then
                frame[group] = frame[group] or {}
                frame[group][tonumber(index)] = control
                if group == "subCategoryTabs" then
                    local tab = xml:match('id="subCategoryTabs%[' .. index .. '%]".-</Button>')
                    assert(tab:find('name="background"', 1, true))
                    control.children.background = {}
                end
            else
                assert(frame[id] == nil, "duplicate XML id " .. id)
                frame[id] = control
            end
        end
    end
    for name, content in xml:gmatch('<ListItem [^>]-name="(.-)"[^>]*>(.-)</ListItem>') do
        for attr in content:gmatch(' name="(.-)"') do frame[name].children[attr] = true end
    end
end

local fleet, mods = {}, {}
local paging = {elements = {fleet, mods}, pages = {{element = fleet}, {element = mods}},
    updateAbsolutePosition = noop, updatePageMapping = noop}
function paging:addElement(element)
    table.insert(self.elements, element)
    table.insert(self.pages, {element = element})
end
g_shopMenu = {pageADSFleet = fleet, pagingElement = paging, controlIDs = {}, pageFrames = {fleet, mods},
    exposeControlsAsFields = noop, rebuildTabList = noop,
    registerPage = function(self, frame) table.insert(self.pageFrames, frame) end,
    addPageTab = function(self, frame, icon) self.icon = icon end}

local map = {focusCount = 0}
PowerShopMap = map
function map.bind(class)
    for _, suffix in ipairs({"Ranges", "Links", "Plus", "Minus", "Fit", "Focus", "Expand"}) do
        class["onPowerMap" .. suffix] = noop
    end
end
function map.show(_, inverters, index) map.visible, map.index = true, index end
function map.hide() map.visible = false end
function map.focus() assert(map.visible) map.focusCount = map.focusCount + 1 end
function map.delete() map.deleted = true end
local requests = {}
dofile(ROOT .. "scripts/PowerShop.lua")
local requestAsHost = PowerShop.request
function PowerShop.request(period, known, key, enabled)
    table.insert(requests, {period = period, known = known, key = key, enabled = enabled})
end
dofile(ROOT .. "scripts/PowerShopFrame.lua")
local M = PowerShopFrame
g_dedicatedServer = {}
assert(M.register() and g_shopMenu.pageFarmPowerNetwork == nil)
g_dedicatedServer = nil
assert(M.register() and #errors == 0, errors[1])
local frame = assert(g_shopMenu.pageFarmPowerNetwork)
assert(M.register() and #g_shopMenu.pageFrames == 3)
assert(paging.elements[2] == frame and paging.pages[2].element == frame and g_shopMenu.pageFrames[2] == frame)
assert(g_shopMenu.icon == frame.shopLogo.image)
frame:onFrameOpen()
assert(frame.shopWait.visible and #requests == 1 and requests[1].period == 1 and requests[1].known == 0)

local function blank(period)
    return {farmId = 1, period = period, revision = 1, enhanced = true, partial = false,
        charge = 0, capacity = 0, reserve = 0, used = 0, stored = 0, sold = 0, sources = 0, networks = 0,
        flows = {}, sites = {}, inverters = {}, storage = {}}
end
local data = blank(1)
data.charge, data.capacity, data.stored, data.sources, data.used, data.sold, data.networks = 40, 100, 25, 20, 8, 6, 2
local function flow(kind, name, stored, sold, lost, used)
    table.insert(data.flows, {kind = kind, key = kind, name = name, network = "#2",
        stored = stored, sold = sold, lost = lost, used = used})
end
flow("plant", "Plant", 5, 3, 0, 0)
flow("solar", "Roof", 15, 1, 2, 0)
flow("grid", "", 5, 0, 0, 0)
flow("sale", "Battery", 0, 2, 0, 0)
flow("ads", "Heater", 0, 0, 0, 6)
flow("production", "Mill", 0, 0, 0, 2)
for i = 1, 4 do
    data.storage[i] = {key = "unit" .. i, name = "Battery " .. i, network = "#1", slots = 6,
        on = true, charge = 10, capacity = 25, reserve = 2}
end
for i = 1, 2 do
    data.inverters[i] = {key = "inv" .. i, name = "Inverter " .. i, network = "#" .. i, x = i * 100, z = 1,
        kw = i == 1 and 350 or 100, range = 100, members = 1, units = 2, charge = 20, capacity = 50,
        usable = 15, reserve = 5, maxKW = 350, tooLarge = 0, arriving = 12, others = 2, canSell = i == 1, pump = false}
end
data.sites = {
    {key = "mill", name = "Mill", product = "Flour", network = "#2", status = "ready", used = 2,
        rate = 9, normalRate = 9, boostRate = 18, enabled = false, boosted = false},
    {key = "plant", name = "Plant", product = "", network = "*", status = "generator", used = 0,
        rate = 0, normalRate = 0, boostRate = 0, enabled = false, boosted = false}}

local function tab(index)
    click(frame, frame.subCategoryTabs[index])
    assert(frame.tab == index and frame.subCategoryPaging.state == index)
    for i = 1, 4 do
        assert(frame.shopPage[i].visible == (i == index))
        assert(frame.subCategoryTabs[i]:getIsSelected() == (i == index))
    end
end
M.receive(data)
tab(1)
assert(not frame.shopWait.visible and frame.stat0.text == "40.0 kWh" and frame.stat2.text == "8.0 kWh")
assert(frame.detail.key == "ads" and frame.loadValue.text == "6.0 kWh")
assert(frame.breakdownList.cells[1]:getAttribute("v1").text == "Heater")
-- Losses have a row once there are any, with those they were lost for behind it.
assert(#frame.loadsList.cells == 5)
table.insert(data.flows, {kind = "transmission", key = "transmission:1", name = "Heater", network = "", stored = 0, sold = 0, lost = 0, used = 1.5})
data.used = data.used + 1.5
M.receive(data)
assert(#frame.loadsList.cells == 6 and frame.stat2.text == "9.5 kWh")
frame.loadsList:setSelectedItem(1, 3, true)
assert(frame.detail.key == "transmission" and frame.loadTitle.text == "Lost in transmission" and frame.loadValue.text == "1.5 kWh")
assert(#frame.breakdownList.cells == 1 and frame.breakdownList.cells[1]:getAttribute("v1").text == "Heater")
table.remove(data.flows)
data.used = data.used - 1.5
M.receive(data)
frame.loadsList:setSelectedItem(1, 2, true)
assert(frame.detail.key == "production" and frame.loadValue.text == "2.0 kWh")
frame:onStorageNext()
assert(frame.storeName1.text == "Battery 4" and not frame.storeCard2.visible)
frame:onStorageBack()
assert(frame.storeName1.text == "Battery 1")
click(frame, frame.storeMap1)
assert(frame.tab == 3 and map.index == 1)

-- Purchases appear once, separately from generation and the battery sale.
tab(2)
assert(#frame.genList.cells == 3 and frame.detail.key == "solar")
assert(frame.genList.cells[1]:getAttribute("v4").text == "18.0 kWh")
click(frame, frame.genListSort4)
assert(frame.detail.key == "solar" and frame.genList.index == 3 and data.flows[1].key == "plant")
click(frame, frame.sourceMap)
assert(frame.tab == 3 and map.visible and map.index == 2 and map.focusCount == 2)
tab(3)
click(frame, frame.invListSort2)
assert(frame.detail.key == "inv2" and frame.invList.index == 1 and map.index == 2)
frame:onShopSelectInverter(1)
assert(frame.detail.key == "inv1" and frame.invList.index == 2 and map.index == 1)
assert(data.inverters[1].key == "inv1", "sorting mutated the cached snapshot")

-- Only a server response changes the selected mode. Generators and read-only members cannot request it.
tab(4)
assert(not map.visible and frame.detail.key == "mill")
assert(frame.modeLabel1.text:find("+20 %", 1, true))
assert(frame.modeRate0.text == "9.0 kW" and frame.modeRate1.text == "18.0 kW")
assert(frame.mode0.disabled and not frame.mode1.disabled)
click(frame, frame.mode1)
assert(requests[#requests].key == "mill" and requests[#requests].enabled and not data.sites[1].enabled)
local mill = data.sites[1]
mill.enabled, mill.boosted, mill.status, mill.rate = true, true, "active", 18
M.receive(data)
assert(not frame.mode0.disabled and frame.mode1.disabled and frame.modeBorder1.visible)
click(frame, frame.mode0)
assert(requests[#requests].enabled == false)
-- Waiting for power, for the first update or for an inverter: Normal can be chosen, Boost already is.
for status, label in pairs({paused = "psa_shop_paused", range = "psa_shop_range", ready = "psa_shop_ready"}) do
    mill.boosted, mill.status, mill.rate = false, status, 9
    M.receive(data)
    assert(not frame.mode0.disabled and frame.mode1.disabled and frame.modeBorder1.visible and not frame.modeBorder0.visible)
    assert(frame.siteStatus.text == english[label])
    assert((frame.boostNote.text == english.psa_shop_range) == (status == "range"))
    local sent = #requests
    frame:onBoost()
    assert(#requests == sent)
    click(frame, frame.mode0)
    assert(#requests == sent + 1 and requests[#requests].enabled == false)
end
-- Why there is no power: in the list and below it, for a waiting boost only below
for _, reason in ipairs({"switchedOff", "noBattery", "noBilling", "power"}) do
    local label = english[reason == "power" and "psa_shop_low" or "psa_shop_" .. reason]
    assert(label ~= nil)
    mill.enabled, mill.status, mill.reason = true, "paused", reason
    M.receive(data)
    assert(frame.siteStatus.text == english.psa_shop_paused and frame.boostNote.text == label)
    mill.enabled, mill.status = false, reason
    M.receive(data)
    assert(frame.siteStatus.text == label and frame.boostNote.text == label and frame.mode1.disabled)
end
mill.enabled, mill.status, mill.reason = true, "ready", ""
M.receive(data)
frame.prodList:setSelectedItem(1, 2, true)
assert(frame.mode0.disabled and frame.mode1.disabled and frame.siteMap.disabled)
local before = #requests
frame:onBoost()
manager = false
frame.prodList:setSelectedItem(1, 1, true)
assert(frame.mode0.disabled and frame.mode1.disabled)
frame:onNormal()
assert(#requests == before)
manager = true
click(frame, frame.siteMap)
assert(frame.tab == 3 and map.index == 2)
tab(4)

-- Period changes clear old readings. Only matching replies are accepted.
frame:onPeriodBack()
assert(requests[#requests].period == 4 and frame.shopWait.visible)
M.receive(data)
assert(frame.data == nil)
local empty = blank(4)
empty.farmId = 2
M.receive(empty)
assert(frame.data == nil)
empty.farmId = 1
M.receive(empty)
assert(frame.prodListEmpty.visible and frame.mode0.disabled and frame.mode1.disabled)
tab(3)
assert(frame.invListEmpty.visible and frame.onMap.disabled and not frame.invBar.visible)
tab(2)
assert(#frame.genList.cells == 1 and frame.sourceMap.disabled)
tab(1)
assert(frame.storageEmpty.visible and frame.breakdownListEmpty.visible and not frame.chargeBar.visible)
frame:onPeriodNext()
M.receive(data)
assert(frame.detail.key == "production", "selection should survive period changes")
money = -250
frame:update(PowerShop.INTERVAL_MS)
assert(frame.balanceElement.profile == "negative" and requests[#requests].known == data.revision)

-- Pass one live snapshot through the same controls. A missing field between the
-- server's schema and the production or inverter details must fail this check.
local unit = newUnit(2, 5)
fill(unit, 30)
unit.powerStorage.settings.reserve = 20
newInverter(0)
local line = {name = "Flour", outputs = {{type = 13}}, cyclesPerMonth = 240, costsPerActiveMonth = 240, status = 1}
local millPoint = {owningPlaceable = newObject(10), activeProductions = {line}, productions = {line},
    getOwnerFarmId = function() return 1 end, productionCostsToClaim = 0, isServer = true}
ProductionPoint = {PROD_STATUS = {RUNNING = 1}}
PowerStorage.CONFIG.ENHANCED_POWER = true
PowerTariff.getPrices = function() return 1 end
g_currentMission.environment = {dayTime = 0, timeAdjustment = 1}
g_currentMission.productionChainManager = {getProductionPointsForFarmId = function() return {millPoint} end}
requestAsHost(1, 0)
tab(3)
assert(frame.invUsable.text:find("20.0 kWh", 1, true))
tab(4)
assert(frame.modeRate0.text == "9.0 kW" and frame.modeRate1.text == "18.0 kW")
farm, before = 0, #requests
frame:update(1)
assert(frame.data == nil and frame.shopWait.visible and #requests == before)
frame:onFrameClose()
frame:update(PowerShop.INTERVAL_MS)
assert(#requests == before and not map.visible)
M.reset()
assert(map.deleted and #errors == 0, errors[1])
