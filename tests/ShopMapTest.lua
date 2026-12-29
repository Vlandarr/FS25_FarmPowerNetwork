-- Verify the native shop's map bindings with normalized GUI coordinates, including
-- non-default overview borders. No HUD object should be resized or moved by the shop.
dofile(ROOT .. "scripts/PowerShopMap.lua")
local map = PowerShopMap
local px, py = 1 / 1920, 1 / 1080
GuiUtils = {getNormalizedScreenValues = function() return {px, py} end}
Input = {MOUSE_BUTTON_LEFT = 1, MOUSE_BUTTON_WHEEL_UP = 4, MOUSE_BUTTON_WHEEL_DOWN = 5}
RenderText = {ALIGN_CENTER = 0, ALIGN_LEFT = 1}
local function noop() end
setTextColor, setTextAlignment, setTextBold, renderText, drawFilledRect = noop, noop, noop, noop, noop
local lines, created, released, projections = 0, 0, 0, 0
function drawLine2D() lines = lines + 1 end
function Overlay.new(filename)
    created = created + 1
    local t = {filename = filename, draws = 0, setColor = noop}
    function t:setPosition(x, y) self.x, self.y = x, y end
    function t:setDimension(w, h) self.w, self.h = w, h end
    function t:render(left, bottom, right, top)
        assert(not self.dead)
        self.left, self.bottom, self.right, self.top = left, bottom, right, top
        self.draws = self.draws + 1
    end
    function t:delete()
        assert(not self.dead)
        self.dead, released = true, released + 1
    end
    return t
end
local hudMap = {mapOverlay = {filename = "overview.dds"}, worldSizeX = 2048, worldSizeZ = 2048,
    worldCenterOffsetX = 1024, worldCenterOffsetZ = 1024, mapExtensionScaleFactor = 0.5,
    mapExtensionOffsetX = 0.25, mapExtensionOffsetZ = 0.25}
g_currentMission.hud = {getIngameMap = function() projections = projections + 1 return hudMap end}
g_currentMission.terrainSize = 2048

local function originalMouse(_, x, y, down, up, button, used) return used end
local function control(x, y, w, h)
    local c = {absPosition = {x * px, y * py}, absSize = {w * px, h * py}, mouseEvent = originalMouse}
    function c:setText(text) self.text = text end
    function c:setVisible(state) self.visible = state end
    function c:setSize(width, height) self.absSize = {width or self.absSize[1], height or self.absSize[2]} end
    function c:setPosition(left, bottom) self.absPosition = {left or self.absPosition[1], bottom or self.absPosition[2]} end
    return c
end
local area = control(656, 181, 888, 560)
local frame = {shopMapArea = area, shopMapPanel = control(650, 136, 900, 660), shopMapCanvas = control(650, 136, 900, 660)}
for _, id in ipairs({"Border", "Surface", "Controls", "Title", "Selection", "Ranges", "Links", "Fit", "Focus", "Expand"}) do
    frame["shopMap" .. id] = control(0, 0, 0, 0)
end
frame.invPanel = control(0, 0, 1550, 796)
local rows = {
    {key = "a", label = "1", x = 0, z = 0, range = 150, kw = 350, network = "#1", name = "A"},
    {key = "b", x = 120, z = 0, range = 100, kw = 150, network = "#1", name = "B"},
    {key = "c", label = "3", x = 205, z = 30, range = 50, kw = 75, network = "#1", name = "C"}
}
local clicks = 0
function frame:onShopSelectInverter(index)
    clicks = clicks + 1
    map.show(self, rows, index)
end
map.bind(frame)
g_dedicatedServer = {}
map.show(frame, rows, 1)
assert(frame.fpnMap == nil and created == 0)
g_dedicatedServer = nil
map.show(frame, {}, nil)
frame:onDrawPowerMapPanel()
frame:onDrawPowerMap()
local view = frame.fpnMap
assert(frame.shopMapPanel.visible and #view.pins == 0 and frame.shopMapSelection.text == "psa_shop_noInverters")
map.show(frame, rows, 1)
frame:onDrawPowerMap()
assert(created == 3 and view.map ~= hudMap.mapOverlay and view.map.filename == hudMap.mapOverlay.filename)
assert(#view.links == 2 and lines == 4 and view.ring.draws == 3)
assert(view.pins[2].text == "2")
near(view.map.w, 4096 * view.dx)
near(view.map.h, 4096 * view.dy)
near(view.map.left, area.absPosition[1])
near(view.map.top, area.absPosition[2] + area.absSize[2])
near(view.ring.left, view.map.left)
near(view.ring.top, view.map.top)
for _, pin in ipairs(view.pins) do
    assert(pin.visible)
    near(pin.u, view.map.x + (0.5 + pin.x / 4096) * view.map.w)
    near(pin.v, view.map.y + (0.5 - pin.z / 4096) * view.map.h)
end

-- Changing only the battery statistics does not rebuild the layout or project it again.
local cache, reads = view.links, projections
rows[1].charge = 42
frame:onPowerMapLinks()
frame:onPowerMapRanges()
map.show(frame, rows, 1)
frame:onDrawPowerMap()
assert(view.links == cache and projections == reads and view.ring.draws == 3 and lines == 4)
frame:onPowerMapLinks()
frame:onPowerMapRanges()
local function event(x, y, down, up, button, used)
    return area:mouseEvent(x, y, down, up, button or 1, used or false)
end
local u, v = view.pins[2].u, view.pins[2].v
assert(not event(0, 0, true, false))
assert(event(u, v, true, false) and event(u, v, false, true))
frame:onDrawPowerMap()
assert(clicks == 1 and view.selected == 2 and view.cx == rows[2].x)
near(view.pins[2].u, view.left + view.w / 2)
local h = view.height
assert(event(u, v, true, false, Input.MOUSE_BUTTON_WHEEL_UP))
near(view.height, h * 0.75)
frame:onPowerMapMinus()
near(view.height, h)
assert(event(u, v, true, false))
assert(event(u + 90 * px, v, false, false))
assert(event(u + 90 * px, v, false, true))
assert(clicks == 1 and view.cx < rows[2].x)
frame:onPowerMapFocus()
assert(view.cx == 120 and view.cz == 0)
map.focus(frame)
frame:onDrawPowerMap()
assert(view.expanded and not view.fit)
-- Behind the large map there is no list, and the legend is only below it. Both come back with the small one
local writes, write = 0, renderText
renderText = function(...) writes = writes + 1 return write(...) end
frame:onDrawPowerMapPanel()
assert(frame.invPanel.visible == false and writes == 0)
map.show(frame, rows, 2)                            -- a new snapshot meanwhile
assert(frame.invPanel.visible == false)
frame:onPowerMapExpand()
frame:onDrawPowerMapPanel()
assert(frame.invPanel.visible and writes == 3)
frame:onPowerMapExpand()
assert(not frame.invPanel.visible)
renderText = write
near(view.w, 1538 * px)
near(frame.shopMapPanel.absPosition[1], 0)
near(frame.shopMapPanel.absPosition[2], 136 * py)
frame:onPowerMapFit()
frame:onDrawPowerMap()
assert(view.fit)
rows[3].network = "#2"
map.show(frame, rows, 1)
assert(#view.links == 1)
map.hide(frame)
frame:onDrawPowerMap()
near(area.absSize[1], 888 * px)
near(frame.shopMapPanel.absPosition[1], 650 * px)
assert(not frame.shopMapPanel.visible and not view.expanded and #view.pins == 0 and frame.invPanel.visible)
assert(not event(u, v, true, false))
map.show(frame, rows, 1)
frame:onDrawPowerMap()
assert(created == 3)
map.delete(frame)
map.delete(frame)
assert(released == created and frame.fpnMap == nil and area.mouseEvent == originalMouse)
