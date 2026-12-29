-- ==========================================================
--  PowerShopMap
--  Client view of the farm's installed inverters. A private copy of the HUD overview overlay
--  keeps zoom and pan in the shop independent of the mini-map. Use the same world offsets and
--  border scale as IngameMap:drawHotspot, including on a map with a non-standard border.
--  The server's network membership is authoritative. Lines only show direct links, never
--  every pair in a chain. Projected positions are cached until geometry or the view changes.
-- ==========================================================

PowerShopMap = PowerShopMap or {}
local M = PowerShopMap
local DIR = g_currentModDirectory
local SMALL, MEDIUM, LARGE = {1, 0.41, 0.06}, {0.39, 0.70, 0.05}, {0.18, 0.51, 0.96}
local BLACK, WHITE = {0.008, 0.010, 0.006}, {1, 1, 1}
local MIN_HEIGHT = 65
local PIN_RADIUS = 18

local function getColor(range)
    if range <= 50 then return SMALL end
    if range <= 100 then return MEDIUM end
    return LARGE
end

local function clamp(value, low, high)
    return math.max(low, math.min(value, high))
end

local function getOverview()
    local hud = g_currentMission ~= nil and g_currentMission.hud or nil
    return hud ~= nil and hud.getIngameMap ~= nil and hud:getIngameMap() or nil
end

-- The map rectangle can extend beyond the view. Overlay:render clips it without stretching.
local function updateBackground(view)
    local map = getOverview()
    local filename = map ~= nil and map.mapOverlay ~= nil and map.mapOverlay.filename or nil
    if filename == nil then return end
    if view.map == nil or view.map.filename ~= filename then
        if view.map ~= nil then view.map:delete() end
        view.map = Overlay.new(filename, 0, 0, 1, 1)
        view.map:setColor(0.76, 0.76, 0.76, 1)
    end
    local sx, sz = map.worldSizeX or view.worldSize, map.worldSizeZ or view.worldSize
    local border = map.mapExtensionScaleFactor or 1
    if border <= 0 then border = 1 end
    local u = (view.cx + (map.worldCenterOffsetX or sx / 2)) / sx * border + (map.mapExtensionOffsetX or 0)
    local v = (view.cz + (map.worldCenterOffsetZ or sz / 2)) / sz * border + (map.mapExtensionOffsetZ or 0)
    local width, height = sx * view.dx / border, sz * view.dy / border
    view.map:setDimension(width, height)
    view.map:setPosition(view.left + view.w / 2 - u * width, view.bottom + view.h / 2 - (1 - v) * height)
end

local function project(frame, view)
    local area = frame.shopMapArea
    local w, h = area.absSize[1], area.absSize[2]
    if w <= 0 or h <= 0 then return false end
    local x, y = area.absPosition[1], area.absPosition[2]
    if not view.dirty and view.left == x and view.bottom == y and view.w == w and view.h == h then return true end
    view.left, view.bottom, view.right, view.top = x, y, x + w, y + h
    view.w, view.h = w, h
    -- Derive dimensions from the actual element after UI scaling, not a fixed screen resolution.
    view.py, view.px = h / 560, h / 560 / g_screenAspectRatio
    local aspect = w * g_screenAspectRatio / h
    if view.fit and #view.pins == 0 then
        view.cx, view.cz, view.height = 0, 0, view.worldSize
    elseif view.fit then
        local x1, x2, z1, z2 = math.huge, -math.huge, math.huge, -math.huge
        for _, pin in ipairs(view.pins) do
            x1, x2 = math.min(x1, pin.x - pin.range), math.max(x2, pin.x + pin.range)
            z1, z2 = math.min(z1, pin.z - pin.range), math.max(z2, pin.z + pin.range)
        end
        view.cx, view.cz = (x1 + x2) / 2, (z1 + z2) / 2
        view.height = math.max(MIN_HEIGHT, (x2 - x1) / aspect, z2 - z1) * 1.12
    end
    view.dy, view.dx = h / view.height, h / view.height / g_screenAspectRatio
    updateBackground(view)
    for _, pin in ipairs(view.pins) do
        pin.u = x + w / 2 + (pin.x - view.cx) * view.dx
        pin.v = y + h / 2 - (pin.z - view.cz) * view.dy
        local rx, ry = (PIN_RADIUS + 6) * view.px, (PIN_RADIUS + 6) * view.py
        pin.visible = pin.u >= x + rx and pin.u <= view.right - rx and pin.v >= y + ry and pin.v <= view.top - ry
    end
    local meters = 10
    while meters * view.dy < 60 * view.py do meters = meters * 2 end
    view.scaleWidth, view.scaleText = meters * view.dx, string.format("%d m", meters)
    view.dirty = false
    return true
end

-- Only recompute connections when the layout changes, not when a battery changes charge.
local function sameLayout(pins, rows)
    if #pins ~= #rows then return false end
    for i, row in ipairs(rows) do
        local pin = pins[i]
        if pin.key ~= row.key or pin.x ~= row.x or pin.z ~= row.z or pin.label ~= row.label
            or pin.range ~= row.range or pin.network ~= row.network then return false end
    end
    return true
end

local function setLayout(view, rows)
    view.pins, view.links = {}, {}
    for i, row in ipairs(rows) do
        local pin = {x = row.x, z = row.z, range = row.range, key = row.key, network = row.network,
            color = getColor(row.range), label = row.label, text = tostring(row.label or i)}
        for _, other in ipairs(view.pins) do
            if pin.network == other.network and PowerStorage.getAreInvertersLinked(pin, other) then
                table.insert(view.links, {pin, other})
            end
        end
        view.pins[i] = pin
    end
    view.dirty = true
end

-- ----------------------------------------------------------
--  Map controls
-- ----------------------------------------------------------
local function expand(frame, view, expanded)
    if view.expanded == expanded then return end
    local panel = frame.shopMapPanel
    local pixel = GuiUtils.getNormalizedScreenValues("1px 1px")
    local extra = expanded and 650 or 0
    frame.invPanel:setVisible(not expanded)         -- the list and the details, with all that can be clicked or focused in them
    panel:setPosition((650 - extra) * pixel[1], nil)
    panel:setSize((900 + extra) * pixel[1], nil)
    frame.shopMapBorder:setSize((900 + extra) * pixel[1], nil)
    frame.shopMapSurface:setSize((896 + extra) * pixel[1], nil)
    frame.shopMapCanvas:setSize((900 + extra) * pixel[1], nil)
    frame.shopMapArea:setSize((888 + extra) * pixel[1], nil)
    frame.shopMapControls:setPosition((179 + extra) * pixel[1], nil)
    frame.shopMapSelection:setSize((605 + extra) * pixel[1], nil)
    frame.shopMapExpand:setText(g_i18n:getText(expanded and "psa_shop_collapse" or "psa_shop_expand"))
    view.expanded, view.dirty = expanded, true
end

local function center(view)
    local pin = view.pins[view.selected]
    if pin ~= nil then
        view.cx, view.cz, view.height = pin.x, pin.z, pin.range * 2.6
        view.dirty, view.fit = true, false
    end
end

function M.focus(frame)
    local view = frame.fpnMap
    if view ~= nil and view.active and view.pins[view.selected] ~= nil then
        expand(frame, view, true)
        center(view)
    end
end

local function zoom(view, direction)
    view.height = clamp(view.height * direction, MIN_HEIGHT, view.worldSize * 1.25)
    view.fit, view.dirty = false, true
end

local function mouse(frame, view, x, y, down, up, button, used)
    if not view.active or view.w == nil then return used end
    if used then
        if up and button == Input.MOUSE_BUTTON_LEFT then view.startX = nil end
        return true
    end
    local inside = x >= view.left and y >= view.bottom and x <= view.right and y <= view.top
    if inside and down and button == Input.MOUSE_BUTTON_LEFT then
        view.startX, view.startY, view.drag = x, y, false
        view.startCX, view.startCZ = view.cx, view.cz
        return true
    end
    if inside and down and button ~= nil and (button == Input.MOUSE_BUTTON_WHEEL_UP or button == Input.MOUSE_BUTTON_WHEEL_DOWN) then
        zoom(view, button == Input.MOUSE_BUTTON_WHEEL_UP and 0.75 or 1 / 0.75)
        return true
    end
    if view.startX == nil then return inside end
    local deltaX, deltaY = x - view.startX, y - view.startY
    if view.drag or math.abs(deltaX) > 4 * view.px or math.abs(deltaY) > 4 * view.py then
        local limit = view.worldSize / 2
        view.cx = clamp(view.startCX - deltaX / view.dx, -limit, limit)
        view.cz = clamp(view.startCZ + deltaY / view.dy, -limit, limit)
        view.drag, view.dirty, view.fit = true, true, false
    end
    if up and button == Input.MOUSE_BUTTON_LEFT then
        view.startX = nil
        if inside and not view.drag then
            local best, nearest = nil, (PIN_RADIUS + 4)^2
            for i, pin in ipairs(view.pins) do
                if pin.visible then
                    local d = ((pin.u - x) / view.px)^2 + ((pin.v - y) / view.py)^2
                    if d < nearest then best, nearest = i, d end
                end
            end
            if best ~= nil then frame:onShopSelectInverter(best) end
        end
    end
    return true
end

local function toggle(frame, view)
    frame.shopMapRanges:setText(g_i18n:getText("psa_shop_ranges") .. " " .. g_i18n:getText(view.ranges and "ui_on" or "ui_off"))
    frame.shopMapLinks:setText(g_i18n:getText("psa_shop_links") .. " " .. g_i18n:getText(view.lines and "ui_on" or "ui_off"))
end

local function create(frame)
    local area = frame.shopMapArea
    local view = {pins = {}, links = {}, cx = 0, cz = 0, dirty = true, fit = true, ranges = true, lines = true,
        worldSize = g_currentMission.terrainSize or 2048, height = 650, previousMouse = area.mouseEvent}
    view.ring = Overlay.new(DIR .. "icons/shopRange.dds", 0, 0, 1, 1)
    view.dot = Overlay.new(DIR .. "icons/shopPin.dds", 0, 0, 1, 1)
    frame.shopMapTitle:setText(g_i18n:getText("psa_shop_map"))
    frame.shopMapFit:setText(g_i18n:getText("psa_shop_fit"))
    frame.shopMapFocus:setText(g_i18n:getText("psa_shop_focus"))
    frame.shopMapExpand:setText(g_i18n:getText("psa_shop_expand"))
    toggle(frame, view)
    -- Only this leaf of the shop tree handles map drags. Never replace the game's map or mouse handlers.
    area.mouseEvent = function(element, x, y, down, up, button, used)
        local consumed = view.previousMouse(element, x, y, down, up, button, used)
        return mouse(frame, view, x, y, down, up, button, consumed)
    end
    frame.fpnMap = view
    return view
end

function M.show(frame, inverters, selectedIndex)
    if g_dedicatedServer ~= nil or frame.shopMapArea == nil then return end
    local view = frame.fpnMap or create(frame)
    local old = view.pins[view.selected]
    if not sameLayout(view.pins, inverters) then setLayout(view, inverters) end
    local pin = view.pins[selectedIndex]
    view.active, view.selected = true, selectedIndex
    if pin ~= nil and old ~= nil and pin.key ~= old.key then
        view.cx, view.cz = pin.x, pin.z
        view.fit, view.dirty = false, true
    end
    if (pin == nil) ~= (old == nil) then
        view.fit, view.dirty = true, true
    end
    local row = inverters[selectedIndex]
    frame.shopMapSelection:setText(row ~= nil and string.format("%s   %s    /    %d kW    /    %d m", pin.text, row.name, row.kw, row.range)
        or g_i18n:getText("psa_shop_noInverters"))
    frame.shopMapPanel:setVisible(true)
end

function M.hide(frame)
    local view = frame.fpnMap
    if view ~= nil and view.active then
        if view.expanded then expand(frame, view, false) end
        view.active, view.startX, view.fit, view.dirty = false, nil, true, true
        view.pins, view.links, view.w = {}, {}, nil
    end
    if frame.shopMapPanel ~= nil then frame.shopMapPanel:setVisible(false) end
end

function M.delete(frame)
    local view = frame.fpnMap
    if view == nil then return end
    M.hide(frame)
    frame.shopMapArea.mouseEvent = view.previousMouse
    if view.map ~= nil then view.map:delete() end
    view.ring:delete()
    view.dot:delete()
    frame.fpnMap = nil
end

-- ----------------------------------------------------------
--  Draw callbacks run only while this panel is on screen.
-- ----------------------------------------------------------
local function circle(overlay, x, y, rx, ry, color, clip)
    overlay:setPosition(x - rx, y - ry)
    overlay:setDimension(2 * rx, 2 * ry)
    overlay:setColor(color[1], color[2], color[3], 1)
    if clip ~= nil then
        overlay:render(clip.left, clip.bottom, clip.right, clip.top)
    else
        overlay:render()
    end
end

local function legend(view, x, y, px, py, color, label)
    circle(view.dot, x, y, 6 * px, 6 * py, color)
    renderText(x + 12 * px, y - 7 * py, 15 * py, label)
end

local function drawPanel(frame)
    local view = frame.fpnMap
    if view == nil or not view.active then return end
    if view.expanded then return end                -- the legend below the map says the same
    local canvas = frame.shopMapCanvas
    local x, y, h = canvas.absPosition[1], canvas.absPosition[2], canvas.absSize[2]
    local py, px = h / 660, h / 660 / g_screenAspectRatio
    setTextAlignment(RenderText.ALIGN_LEFT)
    setTextBold(false)
    setTextColor(1, 1, 1, 1)
    legend(view, x + 24 * px, y + 22 * py, px, py, SMALL, "50 m")
    legend(view, x + 98 * px, y + 22 * py, px, py, MEDIUM, "100 m")
    legend(view, x + 180 * px, y + 22 * py, px, py, LARGE, "150 m")
end

local function drawPin(view, pin, selected)
    local px, py = view.px, view.py
    local radius = selected and PIN_RADIUS + 3 or PIN_RADIUS
    if selected then
        circle(view.dot, pin.u, pin.v, (radius + 3) * px, (radius + 3) * py, WHITE)
    end
    circle(view.dot, pin.u, pin.v, radius * px, radius * py, BLACK)
    circle(view.dot, pin.u, pin.v, (radius - 2) * px, (radius - 2) * py, pin.color)
    local size = #pin.text >= 3 and 13 or 17
    renderText(pin.u, pin.v - size * 0.46 * py, size * py, pin.text)
end

local function drawMap(frame)
    local view = frame.fpnMap
    if view == nil or not view.active or not project(frame, view) then return end
    local px, py = view.px, view.py
    drawFilledRect(view.left, view.bottom, view.w, view.h, 0.008, 0.009, 0.008, 1)
    if view.map ~= nil then view.map:render(view.left, view.bottom, view.right, view.top) end
    if view.ranges then
        for _, pin in ipairs(view.pins) do
            local rx, ry = pin.range * view.dx, pin.range * view.dy
            if pin.u + rx > view.left and pin.u - rx < view.right and pin.v + ry > view.bottom and pin.v - ry < view.top then
                circle(view.ring, pin.u, pin.v, rx, ry, pin.color, view)
            end
        end
    end
    if view.lines then
        for _, pair in ipairs(view.links) do
            local a, b = pair[1], pair[2]
            if a.visible and b.visible then
                drawLine2D(a.u, a.v, b.u, b.v, 5 * px, 0, 0, 0, 0.8)
                drawLine2D(a.u, a.v, b.u, b.v, 2 * px, 1, 1, 1, 0.95)
            end
        end
    end
    setTextAlignment(RenderText.ALIGN_CENTER)
    setTextBold(true)
    setTextColor(0, 0, 0, 1)
    for i, pin in ipairs(view.pins) do
        if pin.visible and i ~= view.selected then drawPin(view, pin, false) end
    end
    local selected = view.pins[view.selected]
    if selected ~= nil and selected.visible then drawPin(view, selected, true) end
    setTextBold(false)
    setTextColor(1, 1, 1, 1)
    local x, y = view.left + 20 * px, view.bottom + 18 * py
    drawFilledRect(x - 10 * px, y - 8 * py, view.scaleWidth + 20 * px, 34 * py, 0, 0, 0, 0.78)
    drawFilledRect(x, y, view.scaleWidth, 2 * py, 1, 1, 1, 1)
    renderText(x + view.scaleWidth / 2, y + 5 * py, 15 * py, view.scaleText)
    setTextAlignment(RenderText.ALIGN_LEFT)
end

function M.bind(frameClass)
    frameClass.onDrawPowerMapPanel = drawPanel
    frameClass.onDrawPowerMap = drawMap
    function frameClass:onPowerMapRanges()
        self.fpnMap.ranges = not self.fpnMap.ranges
        toggle(self, self.fpnMap)
    end
    function frameClass:onPowerMapLinks()
        self.fpnMap.lines = not self.fpnMap.lines
        toggle(self, self.fpnMap)
    end
    function frameClass:onPowerMapMinus()
        zoom(self.fpnMap, 1 / 0.75)
    end
    function frameClass:onPowerMapPlus()
        zoom(self.fpnMap, 0.75)
    end
    function frameClass:onPowerMapFit()
        self.fpnMap.fit, self.fpnMap.dirty = true, true
    end
    function frameClass:onPowerMapFocus()
        center(self.fpnMap)
    end
    function frameClass:onPowerMapExpand()
        expand(self, self.fpnMap, not self.fpnMap.expanded)
    end
end
