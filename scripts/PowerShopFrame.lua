-- ==========================================================
--  PowerShopFrame
--  One shop page immediately after the ADS fleet. The four subcategories
--  share the selected accounting period and one farm snapshot. Sort and
--  select presentation rows without changing the server's cached data.
-- ==========================================================
PowerShopFrame = {}
local M = PowerShopFrame
local DIR = g_currentModDirectory
local current
local PAGE = "pageFarmPowerNetwork"
local ICON = "icons/shopPower.dds"
local LISTS = {loadsList = 5, breakdownList = 3, genList = 9, invList = 6, prodList = 9}
local MAIN = {"loadsList", "genList", "invList", "prodList"}
local PERIODS = {"psa_shop_today", "psa_shop_yesterday", "psa_shop_month", "psa_shop_last"}
local GENERATORS = {solar = "psa_shop_solar", wind = "psa_shop_wind", plant = "psa_shop_plant", grid = "psa_shop_grid"}
local LOADS = {charger = "psa_shop_charger", production = "psa_shop_productions", ads = "psa_shop_ads",
    pump = "psa_shop_pump", irrigation = "psa_shop_irrigation", transmission = "psa_shop_transmission"}
local PHOTOS = {solar = "icons/sun.dds", wind = ICON, plant = "store/heizoEPower.dds", grid = "store/em150.dds",
    charger = "store/chargerUltra.dds", production = ICON, ads = "store/em150.dds",
    pump = "store/waterPump.dds", irrigation = "store/waterPump.dds",
    transmission = "store/inverterLarge.dds"}
local STATUS = {generator = "psa_shop_generator", off = "psa_shop_off", range = "psa_shop_range",
    idle = "psa_shop_idle", inputs = "psa_shop_inputs", outputs = "psa_shop_outputs", power = "psa_shop_low", paused = "psa_shop_paused",
    switchedOff = "psa_shop_switchedOff", noBattery = "psa_shop_noBattery", noBilling = "psa_shop_noBilling",
    ready = "psa_shop_ready", active = "psa_shop_active"}
local DASH = "–"

function M.reset()
    if current ~= nil then
        PowerShopMap.delete(current)
        current.isPageOpen, current.data = false, nil
        current = nil
    end
end

if TabbedMenuFrameElement == nil then
    function M.register() return true end
    return
end
local mt = Class(M, TabbedMenuFrameElement)

local function text(key, ...)
    local value = g_i18n:getText(key)
    if select("#", ...) > 0 then return string.format(value, ...) end
    return value
end

local function energy(value)
    return string.format("%.1f kWh", value)
end

local function power(value)
    return string.format("%.1f kW", value)
end

local function fraction(value, total)
    return total > 0 and math.min(1, math.max(0, value / total)) or 0
end

local function bar(element, width, share)
    element:setVisible(share > 0)
    if share > 0 then element:setSize(math.max(3, width * share) * g_pixelSizeScaledX, nil) end
end

local function photo(element, path)
    element:setVisible(path ~= nil)
    if path ~= nil and path ~= element.fpnImage then
        element:setImageFilename(DIR .. path)
        element.fpnImage = path
    end
end

local function network(label)
    if label == "*" then return text("psa_shop_farm") end
    return label ~= "" and label or DASH
end

local function inverterIndex(self, label)
    if label == nil then return nil end
    local id = string.match(label, "^#%d+")
    for i, row in ipairs(self.data.inverters) do
        if row.network == id then return i end
    end
end

local function openNetwork(self, label)
    local i = inverterIndex(self, label)
    if i == nil then return end
    self.selected.invList = self.data.inverters[i].key
    self:onShopPage(3)
    PowerShopMap.focus(self)
end

-- ----------------------------------------------------------
--  Native list sources, selection and sorting
-- ----------------------------------------------------------
function M:getNumberOfSections(list) return 1 end
function M:getTitleForSectionHeader(list, section) return "" end

function M:getNumberOfItemsInSection(list, section)
    return #(self.rows[list] or {})
end

function M:getCellTypeForItemInSection(list, section, index)
    return self.listNames[list] .. "Row"
end

function M:populateCellForItemInSection(list, section, index, cell)
    local row = self.rows[list][index]
    if row == nil then return end
    for i, value in ipairs(row.cells) do cell:getAttribute("v" .. i):setText(value) end
    if row.share ~= nil then bar(cell:getAttribute("loadBar"), 204, row.share) end
end

local function reload(self, name, rows)
    local list, order = self[name], self.order[name]
    if order ~= nil then
        local c = order.column
        table.sort(rows, function(a, b)
            local left, right = a.sort[c] or a.cells[c], b.sort[c] or b.cells[c]
            if left == right then return a.key < b.key end
            if order.desc then return right < left end
            return left < right
        end)
    end
    local index = math.max(1, math.min(#rows, self.indices[name] or 1))
    for i, row in ipairs(rows) do
        if row.key == self.selected[name] then index = i end
    end
    self.loading = true
    self.rows[list] = rows
    list:reloadData()
    if #rows > 0 then list:setSelectedItem(1, index, false, false) end
    self.indices[name], self.selected[name] = index, rows[index] and rows[index].key
    self[name .. "Empty"]:setVisible(#rows == 0)
    self[name .. "Scroll"]:setVisible(#rows > LISTS[name])
    self.loading = false
    return rows[index]
end

function M:onShopSort(button)
    local name = MAIN[self.tab]
    if self.data == nil or button == nil then return end
    local i = tonumber(string.match(button.name or "", "^col(%d+)$"))
    if i == nil then return end
    local order = self.order[name]
    local descending = order ~= nil and order.column == i and not order.desc or false
    self.order[name] = {column = i, desc = descending}
    self:refresh()
end

function M:onListSelectionChanged(list, section, index)
    if self.loading or not self.isPageOpen or self.data == nil then return end
    local name = self.listNames[list]
    local row = self.rows[list] and self.rows[list][index]
    if row == nil then return end
    self.indices[name], self.selected[name] = index, row.key
    if name == MAIN[self.tab] then self:showDetails(row) end
end

-- ----------------------------------------------------------
--  Overview and storage
-- ----------------------------------------------------------
local function showStorage(self, page)
    local units = self.data.storage
    local pages = math.max(1, math.ceil(#units / 3))
    self.storagePage = (page - 1) % pages + 1
    self.storageEmpty:setVisible(#units == 0)
    for i = 1, 3 do
        local unit = units[(self.storagePage - 1) * 3 + i]
        self["storeCard" .. i]:setVisible(unit ~= nil)
        if unit ~= nil then
            local model = unit.slots <= 6 and "batteryCabinetSmall" or (unit.slots <= 8 and "batteryCabinet" or "batterySkid")
            photo(self["storePhoto" .. i], "store/" .. model .. ".dds")
            self["storeName" .. i]:setText(unit.name)
            self["storeValue" .. i]:setText(string.format("%.1f / %.1f kWh", unit.charge, unit.capacity))
            bar(self["storeBar" .. i], 341, fraction(unit.charge, unit.capacity))
            self["storeNet" .. i]:setText(network(unit.network) .. "   " .. (unit.on and text("psa_shop_reserve", energy(unit.reserve)) or text("ui_off")))
            self["storeMap" .. i]:setDisabled(inverterIndex(self, unit.network) == nil)
        end
    end
end

function M:onStorageBack() showStorage(self, self.storagePage - 1) end
function M:onStorageNext() showStorage(self, self.storagePage + 1) end
function M:onStorageMap(button)
    local i = tonumber(string.match(button.name or "", "^unit(%d+)$"))
    local unit = i and self.data.storage[(self.storagePage - 1) * 3 + i]
    if unit ~= nil then openNetwork(self, unit.network) end
end

local function overview(self)
    local data, groups, sales, direct = self.data, {}, 0, 0
    for kind, key in pairs(LOADS) do
        groups[kind] = {key = kind, name = text(key), used = 0, items = {}}
    end
    for _, r in ipairs(data.flows) do
        local group = groups[r.kind]
        if group ~= nil and r.used > 0 then
            group.used = group.used + r.used
            table.insert(group.items, {key = r.key, cells = {r.name ~= "" and r.name or group.name, energy(r.used)}})
        elseif r.kind == "sale" then
            sales = sales + r.sold
        elseif GENERATORS[r.kind] ~= nil then
            direct = direct + r.sold
        end
    end
    local rows = {}
    if groups.transmission.used == 0 then groups.transmission = nil end      -- only from one network to another
    for _, group in pairs(groups) do
        local share = fraction(group.used, data.used)
        group.share = share
        group.cells = {group.name, "", string.format("%.0f %%", share * 100), energy(group.used)}
        group.sort = {[2] = share, [3] = share, [4] = group.used}
        table.insert(rows, group)
    end
    self.stat0:setText(energy(data.charge))
    self.statNote0:setText(text("psa_shop_capacity", energy(data.capacity)))
    bar(self.chargeBar, 271, fraction(data.charge, data.capacity))
    self.stat1:setText(energy(data.stored))
    self.statNote1:setText(text("psa_shop_bought", energy(math.max(0, data.stored - data.sources))))
    self.stat2:setText(energy(data.used))
    self.statNote2:setText(text(PERIODS[self.period]))
    self.stat3:setText(energy(data.sold))
    self.statNote3:setText(data.partial and DASH or text("psa_shop_soldDirect", energy(direct)))
    self.useTotal:setText(text("psa_shop_totalUse", energy(data.used)))
    self.loadNote:setText(text(data.partial and "psa_shop_partial" or "psa_shop_useNote"))
    self.delta:setText(text("psa_shop_net", data.partial and DASH or string.format("%+.1f kWh", data.stored - data.used - sales)))
    showStorage(self, math.min(math.max(1, math.ceil(#data.storage / 3)), self.storagePage))
    return reload(self, "loadsList", rows)
end

local function loadDetails(self, row)
    self.loadTitle:setText(row.name)
    photo(self.loadPhoto, PHOTOS[row.key])
    self.loadValue:setText(energy(row.used))
    self.loadShare:setText(text("psa_shop_ofTotal", row.cells[3]))
    reload(self, "breakdownList", row.items)
end

-- ----------------------------------------------------------
--  Incoming energy. Grid purchases are never generation.
-- ----------------------------------------------------------
local function generation(self)
    local data, rows = self.data, {}
    local generated, direct, unused, sales = 0, 0, 0, 0
    local bought = math.max(0, data.stored - data.sources)
    local function insert(r, grid)
        local made = grid and 0 or r.stored + r.sold + r.lost
        local kind = text(GENERATORS[r.kind])
        local name = r.name ~= "" and r.name or kind
        table.insert(rows, {key = r.key, item = r, cells = {name, grid and text("psa_shop_purchase") or kind,
            network(r.network), grid and DASH or energy(made), energy(r.stored),
            grid and DASH or energy(r.sold), grid and DASH or energy(r.lost)},
            sort = {[4] = made, [5] = r.stored, [6] = r.sold, [7] = r.lost}})
        generated, direct, unused = generated + made, direct + r.sold, unused + r.lost
    end
    for _, r in ipairs(data.flows) do
        if r.kind == "sale" then
            sales = sales + r.sold
        elseif GENERATORS[r.kind] ~= nil and r.kind ~= "grid" then
            insert(r, false)
        end
    end
    insert({key = "grid", kind = "grid", name = "", network = "*", stored = bought, sold = 0, lost = 0}, true)
    self.genTotals:setText(text("psa_shop_genTotal", data.partial and DASH or energy(generated), energy(data.sources),
        energy(bought), data.partial and DASH or energy(unused)))
    self.salesSplit:setText(data.partial and text("psa_shop_partial") or text("psa_shop_sales", energy(direct), energy(sales)))
    return reload(self, "genList", rows)
end

local function sourceDetails(self, row)
    local r = row.item
    photo(self.sourcePhoto, PHOTOS[r.kind])
    self.sourceName:setText(row.cells[1])
    self.sourceKind:setText(row.cells[2])
    self.sourceNetwork:setText(text("psa_shop_network") .. "   " .. row.cells[3])
    self.sourceMap:setDisabled(inverterIndex(self, r.network) == nil)
    for i, value in ipairs({r.stored, r.sold, r.lost}) do
        bar(self["flowBar" .. (i - 1)], 267, fraction(value, r.stored + r.sold + r.lost))
        self["flowValue" .. (i - 1)]:setText(energy(value))
    end
end

function M:onSourceMap() openNetwork(self, self.detail.item.network) end

-- ----------------------------------------------------------
--  Inverters. The fixed map index travels with sortable rows.
-- ----------------------------------------------------------
local function inverters(self)
    local rows = {}
    for i, r in ipairs(self.data.inverters) do
        table.insert(rows, {key = r.key, item = r, mapIndex = i,
            cells = {i .. "   " .. r.name, string.format("%d kW", r.kw), string.format("%d m", r.range), network(r.network)},
            sort = {r.name, r.kw, r.range, tonumber(r.network:sub(2)) or 0}})
    end
    self.networkCount:setText(text("psa_shop_networks", self.data.networks))
    self.invLegend:setText(text("psa_shop_legend"))
    return reload(self, "invList", rows)
end

local function inverterDetails(self, row)
    local r = row and row.item
    PowerShopMap.show(self, self.data.inverters, row and row.mapIndex)
    self.onMap:setDisabled(r == nil)
    self.invName:setText(row and row.cells[1] or DASH)
    self.invLink:setText(r and text("psa_shop_members", r.network, r.members, r.units) or "")
    self.invSale:setText(r and text(r.canSell and "psa_shop_saleYes" or "psa_shop_saleNo") or "")
    self.invStored:setText(r and string.format("%.1f / %.1f kWh", r.charge, r.capacity) or DASH)
    self.invArriving:setText(r and text("psa_shop_arriving", energy(r.arriving), r.others) or "")
    self.invUsable:setText(r and text("psa_shop_usable", energy(r.usable), energy(r.reserve)) or "")
    bar(self.invBar, 595, r and fraction(r.charge, r.capacity) or 0)
    local model = r and (r.kw == 350 and "inverterLarge" or (r.kw == 100 and "inverter" or "hybridInverter"))
    photo(self.invPhoto, model and ("store/" .. model .. ".dds"))
    local hint = ""
    if r ~= nil then
        hint = text("psa_shop_max", r.maxKW) .. "     " .. text("psa_shop_excluded", r.tooLarge)
            .. "     " .. text("psa_shop_pump") .. "   " .. text(r.pump and "ui_on" or "ui_off")
            .. string.format("     X %.0f   Z %.0f", r.x, r.z)
    end
    self.invHint:setText(hint)
end

function M:onShopSelectInverter(index)
    for i, row in ipairs(self.rows[self.invList]) do
        if row.mapIndex == index then
            self.invList:setSelectedItem(1, i, true, false)
            if self.detail ~= row then self:onListSelectionChanged(self.invList, 1, i) end
            return
        end
    end
end

function M:onCenterMap() PowerShopMap.focus(self) end

-- ----------------------------------------------------------
--  Production modes. Only the server commits a change.
-- ----------------------------------------------------------
local function productions(self)
    local data, rows, total, boosted = self.data, {}, 0, 0
    for _, r in ipairs(data.sites) do
        local generator = r.status == "generator"
        if r.boosted then boosted = boosted + 1 end
        total = total + r.used
        table.insert(rows, {key = r.key, item = r, cells = {r.name, r.product ~= "" and r.product or DASH,
            network(r.network), text(STATUS[r.status]), generator and DASH or energy(r.used),
            generator and DASH or power(r.rate), generator and DASH or text(r.boosted and "psa_shop_boost" or "psa_shop_normal")},
            sort = {[5] = r.used, [6] = r.rate}})
    end
    self.enhancedButton:setText(text("psa_menu_enhanced") .. "    " .. text(data.enhanced and "ui_on" or "ui_off"))
    self.enhancedButton:setDisabled(not PowerUsage.getMayChange())
    self.prodTotals:setText(text("psa_shop_prodTotal", #rows, boosted, energy(total)) .. (data.partial and ("    " .. text("psa_shop_partial")) or ""))
    return reload(self, "prodList", rows)
end

local function siteDetails(self, row)
    local r = row and row.item
    local generator = r and r.status == "generator"
    local canChange = r ~= nil and self.data.enhanced and not generator and PowerShop.mayManage(self.data.farmId)
    self.siteName:setText(r and r.name or DASH)
    self.siteStatus:setText(row and row.cells[4] or "")
    self.siteDraw:setText(row and not generator and text("psa_shop_siteUse", row.cells[6], row.cells[5]) or DASH)
    self.siteMap:setDisabled(r == nil or inverterIndex(self, r.network) == nil)
    self.siteDemand:setText(text("psa_shop_estimate"))
    self.modeLabel0:setText(text("psa_shop_normal") .. "    100 %")
    self.modeLabel1:setText(text("psa_shop_boost") .. string.format("    +%.0f %%", (PowerUsage.BOOST_SPEED - 1) * 100))
    self.modeRate0:setText(r and r.normalRate > 0 and power(r.normalRate) or DASH)
    self.modeRate1:setText(r and r.boostRate > 0 and power(r.boostRate) or DASH)
    self.modeBorder0:setVisible(r ~= nil and not generator and not r.enabled)
    self.modeBorder1:setVisible(r ~= nil and r.enabled)
    self.mode0:setDisabled(not canChange or not r.enabled)
    self.mode1:setDisabled(not canChange or r.enabled or r.status ~= "ready")
    local note
    if r == nil then note = "psa_shop_empty"
    elseif generator then note = "psa_shop_blocked"
    elseif not self.data.enhanced then note = "psa_shop_enableHint"
    elseif not canChange then note = "psa_shop_permission"
    elseif r.status == "paused" then note = STATUS[r.reason]       -- none while it only waits for the next update
    elseif r.status ~= "ready" and r.status ~= "active" then note = STATUS[r.status] end
    self.boostNote:setText(note and text(note) or text("psa_shop_boostHint", (PowerUsage.BOOST_SPEED - 1) * 100, PowerUsage.BOOST_POWER))
end

function M:onEnhanced()
    if not PowerUsage.getMayChange() then return end
    local enable = not self.data.enhanced
    YesNoDialog.show(function(_, yes)
        if yes and self.isPageOpen and PowerUsage.getMayChange() then
            PowerUsage.setEnhanced(enable)
            PowerShop.request(self.period, 0)
        end
    end, self, text(enable and "psa_shop_turnOn" or "psa_shop_turnOff"))
end

local function changeMode(self, enabled)
    local row = self.detail
    if self.tab ~= 4 or row == nil or not PowerShop.mayManage(self.data.farmId) then return end
    if enabled and (row.item.enabled or row.item.status ~= "ready") then return end
    if not enabled and not row.item.enabled then return end
    PowerShop.request(self.period, 0, row.key, enabled)
end

function M:onSiteMap() openNetwork(self, self.detail.item.network) end
function M:onNormal() changeMode(self, false) end
function M:onBoost() changeMode(self, true) end

local pages = {overview, generation, inverters, productions}
local details = {loadDetails, sourceDetails, inverterDetails, siteDetails}

function M:showDetails(row)
    self.detail = row
    details[self.tab](self, row)
end

function M:refresh()
    if self.tab ~= 3 or self.data == nil then PowerShopMap.hide(self) end
    self.shopWait:setVisible(self.data == nil)
    for i, page in ipairs(self.shopPage) do page:setVisible(self.data ~= nil and self.tab == i) end
    if self.data == nil then
        self.detail = nil
        return
    end
    if self.tab ~= 3 then self["periodText" .. self.tab]:setText(text(PERIODS[self.period])) end
    self:showDetails(pages[self.tab](self))
end

function M:onShopPage(index)
    if pages[index] == nil then return end
    self.tab = index
    self.subCategoryPaging:setState(index, false)
    if self.isPageOpen then self:refresh() end
end

function M:onShopTab1() self:onShopPage(1) end
function M:onShopTab2() self:onShopPage(2) end
function M:onShopTab3() self:onShopPage(3) end
function M:onShopTab4() self:onShopPage(4) end

local function changePeriod(self, offset)
    self.period = (self.period - 1 + offset) % #PERIODS + 1
    self.data = nil
    self:refresh()
    PowerShop.request(self.period, 0)
end

function M:onPeriodBack() changePeriod(self, -1) end
function M:onPeriodNext() changePeriod(self, 1) end

-- ==========================================================
--  CLIENT LIFECYCLE
-- ==========================================================
function M.receive(data)
    if current == nil or not current.isPageOpen or data.period ~= current.period
        or data.farmId ~= g_currentMission:getFarmId() then return end
    current.data = data
    current:refresh()
end

local function updateBalance(self)
    local money = g_currentMission:getMoney()
    if self.money == money then return end
    self.money = money
    self.balanceElement:applyProfile(money < 0 and ShopMenu.GUI_PROFILE.SHOP_MONEY_NEGATIVE or ShopMenu.GUI_PROFILE.SHOP_MONEY, nil, true)
    PowerStorage.getAds("ADS_Utils").updateMoneyBoxLayout(self.balanceTitleElement, self.balanceElement,
        self.moneyBox, self.moneyBoxBg, text("ui_balance"), g_i18n:formatMoney(money, 0, true))
end

local function requestSnapshot(self)
    local farm = g_currentMission:getFarmId()
    if self.farm ~= farm then
        self.farm, self.data, self.selected, self.indices, self.storagePage = farm, nil, {}, {}, 1
        self:refresh()
    end
    local member = farm ~= nil and farm > 0 and farm ~= FarmManager.SPECTATOR_FARM_ID
    self.shopWait:setText(text(member and "psa_shop_waiting" or "psa_shop_join"))
    if member then PowerShop.request(self.period, self.data and self.data.revision or 0) end
end

function M:initialize()
    M:superClass().initialize(self)
    photo(self.shopLogo, ICON)
    photo(self.skidPhoto, "store/batterySkid.dds")
    self.loadsListSort2:setVisible(false)
    for i, tab in ipairs(self.subCategoryTabs) do
        local function isSelected() return self.tab == i end
        tab.getIsSelected = isSelected
        tab:getDescendantByName("background").getIsSelected = isSelected
    end
    self.subCategoryPaging:setTexts({"1", "2", "3", "4"})
    self.subCategoryPaging:setState(self.tab, false)
    self.subCategoryBox:invalidateLayout()
    for name in pairs(LISTS) do
        local list = self[name]
        self.listNames[list] = name
        list:setDataSource(self)
        list:setDelegate(self)
    end
    self:setMenuButtonInfo({
        {inputAction = InputAction.MENU_BACK},
        {inputAction = InputAction.MENU_PAGE_PREV, text = text("ui_ingameMenuPrev"), callback = function() g_shopMenu:onPagePrevious() end},
        {inputAction = InputAction.MENU_PAGE_NEXT, text = text("ui_ingameMenuNext"), callback = function() g_shopMenu:onPageNext() end}
    })
    self:setMenuButtonInfoDirty()
end

function M:onFrameOpen()
    current = self
    self.subCategoryBox:invalidateLayout()
    self.subCategoryPaging:setSize(self.subCategoryBox.maxFlowSize + 140 * g_pixelSizeScaledX)
    self.subCategoryPaging:setState(self.tab, false)
    M:superClass().onFrameOpen(self)
    self.isPageOpen, self.elapsed, self.money = true, 0, nil
    self:refresh()
    updateBalance(self)
    requestSnapshot(self)
end

function M:onFrameClose()
    self.isPageOpen, self.data, self.detail, self.rows = false, nil, nil, {}
    PowerShopMap.hide(self)
    M:superClass().onFrameClose(self)
end

function M:update(dt)
    M:superClass().update(self, dt)
    if not self.isPageOpen then return end
    self.elapsed = self.elapsed + dt
    if self.elapsed >= PowerShop.INTERVAL_MS or self.farm ~= g_currentMission:getFarmId() then
        self.elapsed = self.elapsed % PowerShop.INTERVAL_MS
        updateBalance(self)
        requestSnapshot(self)
    end
end

-- ADS's helper always installs its own menu icon. Follow its insertion
-- order in all three shop collections while keeping our page independent.
PowerShopMap.bind(M)

local function moveAfterFleet(list, frame, position, nested)
    for i, entry in ipairs(list) do
        if (nested and entry.element or entry) == frame then
            table.remove(list, i)
            table.insert(list, math.min(position, #list + 1), entry)
            return
        end
    end
end

local function install(shop, position)
    local frame = TabbedMenuFrameElement.new(nil, mt)
    frame.hasCustomMenuButtons = true
    frame.rows, frame.listNames, frame.indices, frame.selected = {}, {}, {}, {}
    frame.order = {loadsList = {column = 4, desc = true}, genList = {column = 4, desc = true},
        prodList = {column = 1, desc = false}}
    frame.tab, frame.period, frame.storagePage = 1, 1, 1
    g_gui:loadProfiles(DIR .. "gui/shopProfiles.xml")
    g_gui:loadGui(DIR .. "gui/PowerShopFrame.xml", "fpnShopFrame", frame, false)
    local paging = shop.pagingElement
    shop.controlIDs[PAGE] = nil
    shop[PAGE] = frame
    paging:addElement(frame)
    shop:exposeControlsAsFields(PAGE)
    moveAfterFleet(paging.elements, frame, position, false)
    moveAfterFleet(paging.pages, frame, position, true)
    paging:updateAbsolutePosition()
    paging:updatePageMapping()
    shop:registerPage(frame, nil, function() return true end)
    shop:addPageTab(frame, DIR .. ICON, GuiUtils.getUVs({0, 0, 1024, 1024}))
    moveAfterFleet(shop.pageFrames, frame, position, false)
    shop:rebuildTabList()
    frame:initialize()
    current = frame
end

function M.register()
    if g_dedicatedServer ~= nil then return true end
    local utils = PowerStorage.getAds("ADS_Utils")
    if utils == nil then return false end
    if utils.isHeadlessServer() then return true end
    if g_shopMenu == nil or g_gui == nil or g_shopMenu.pageADSFleet == nil then return false end
    if g_shopMenu[PAGE] ~= nil then return true end
    for i, page in ipairs(g_shopMenu.pagingElement.elements) do
        if page == g_shopMenu.pageADSFleet then
            local ok, message = pcall(install, g_shopMenu, i + 1)
            if not ok then Logging.error("Farm Power Network shop: %s", tostring(message)) end
            return true
        end
    end
    return false
end
