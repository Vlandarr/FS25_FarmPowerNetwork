-- ==========================================================
--  StorageWheel
--  The settings of a cabinet or skid behind one marker, as a wheel like the one of ADS's wall heater: the marker
--  opens it, a click on a part takes the next choice, a right click the one before, the middle closes it.
--
--  ADS draws its wheels in functions of its own that can't be called. This is a small wheel of this mod with
--  the pictures, sizes, colours and sounds of ADS, read from ADS's folder.
-- ==========================================================

StorageWheel = {}
local M = StorageWheel

local MOD_DIR = g_currentModDirectory

-- As in ADS_ServicePointHud.lua. Sizes are shares of the screen height
local DIAMETER, RADIUS, HUB = 0.268, 0.092, 0.036
local INNER, OUTER = 55 / 256, 120 / 256
local KEEP_OPEN = 0.55 * DIAMETER
local WHEEL_TEXTURE, WHEEL_ATLAS, WHEEL_TILE, WHEEL_COLUMNS = "images/textures/ui/servicePointWheel.dds", {2048, 4096}, 512, 4
local MARKER_TEXTURE = "images/textures/ui/servicePointMarker.dds"
local BACK_ICON = "images/icons/workshop/workshop_collapse.dds"
local CREAM, ACCENT = {1, 0.89, 0.60}, {0.61, 0.67, 0.043}
local GROUND, GROUND_AIMED = {0.016, 0.015, 0.011}, {0.037, 0.041, 0.012}
local FILL, FILL_AIMED, EDGE = {0.023, 0.021, 0.017}, {0.076, 0.084, 0.013}, {0.24, 0.23, 0.18}
local TEXT_SIZE, LABEL_SIZE, HINT_SIZE = 0.0125, 0.016, 0.012

M.ICON = "icons/settings.dds"
-- From the top to the left and round: StorageSettings index and picture, of ADS or in icons/ of this mod
local PARTS = {
    {StorageSettings.GRID_MODE, "images/icons/service/powerPlug.dds"},
    {StorageSettings.GRID_LIMIT, "images/icons/workshop/workshop_performance_battery_charge.dds"},
    {StorageSettings.SOURCE_LIMIT, "icons/sun.dds"},
    {StorageSettings.RESERVE, "images/icons/workshop/workshop_performance_battery_capacity.dds"},
    {StorageSettings.SELL, "images/icons/workshop/workshop_total_cost.dds"},
}
local COUNT = #PARTS
local STEP = 2 * math.pi / COUNT

local wheel = nil           -- {point, openedAt, choice, isBack, pressed}
local overlays = {}

local function play(action)
    local audio = PowerStorage.getAds("ADS_Audio")
    if audio ~= nil and audio.play2D ~= nil then
        audio.play2D("ui.radial." .. action)
    end
end

--- Pictures of this mod for ADS's markers, which take a path into ADS or an overlay.
function M.getOwnIcon(file)
    if overlays[file] == nil then
        overlays[file] = Overlay.new(MOD_DIR .. file, 0, 0, 0, 0)
    end
    return overlays[file]
end

local function getAdsPicture(key, file, uvs, atlas)
    if overlays[key] == nil then
        local overlay = Overlay.new(g_modManager:getModByName("FS25_AdvancedDamageSystem").modDir .. file, 0, 0, 0, 0)
        if uvs ~= nil then
            overlay:setUVs(GuiUtils.getUVs(uvs, atlas))
        end
        overlays[key] = overlay
    end
    return overlays[key]
end

local function getPicture(file)
    return file:sub(1, 6) == "icons/" and M.getOwnIcon(file) or getAdsPicture(file, file)
end

local function getProgress()
    local config = PowerStorage.getAds("ADS_Config")
    local duration = config ~= nil and config.SERVICE_POINTS ~= nil and config.SERVICE_POINTS.MENU_OPEN_MS or 200
    return math.min(math.max((g_time - wheel.openedAt) / math.max(duration, 1), 0), 1)
end

local function getVisuals(progress)
    return 1 - 0.72 * (1 - progress) ^ 3, math.max(0, (progress - 0.2) / 0.8)
end

function M.getIsOpen(point)
    return wheel ~= nil and (point == nil or wheel.point == point)
end

function M.close()
    wheel = nil
end

--- With what is on the screen now. The wheel stays while its marker can be used and the crosshair is not beside it.
function M.aim(shown)
    if wheel == nil then
        return nil
    end
    local point
    for _, candidate in ipairs(shown) do
        if candidate == wheel.point then
            point = candidate
        end
    end
    if point == nil or point.aim > KEEP_OPEN then
        M.close()
        return nil
    end
    local progress = getProgress()
    local diameter = DIAMETER * getVisuals(progress)
    local dx, dy = (0.5 - point.x) * g_screenAspectRatio, 0.5 - point.y
    local choice, isBack = nil, false
    if progress > 0.2 then
        isBack = point.aim < diameter * INNER
        if not isBack and point.aim <= diameter * OUTER then
            choice = math.floor((math.atan2(-dx, dy) / STEP + 0.5) % COUNT) + 1
        end
    end
    local hovered = isBack and "back" or choice
    if hovered ~= nil and hovered ~= wheel.hovered then
        play("hover")
    end
    wheel.hovered, wheel.choice, wheel.isBack = hovered, choice, isBack
    return point
end

--- The button of the marker. send(index, isReverse) asks the server for the change.
function M.press(point, send)
    if wheel == nil or wheel.point ~= point then
        wheel = {point = point, openedAt = g_time}
        play("open")
    elseif wheel.isBack then
        M.close()
        play("select")
    elseif wheel.choice ~= nil then
        send(PARTS[wheel.choice][1], false)
        play("select")
    end
end

--- Right mouse button: pressed and let go over the same part.
function M.onRightClick(isDown, isUp, send)
    if wheel == nil then
        return false
    end
    if isDown then
        wheel.pressed = wheel.choice
    elseif isUp then
        local pressed = wheel.pressed
        wheel.pressed = nil
        if pressed ~= nil and pressed == wheel.choice then
            send(PARTS[pressed][1], true)
            play("select")
        end
    end
    return true
end

--- What the prompt and the line under the wheel say.
function M.getTitle(settings)
    if wheel == nil or wheel.choice == nil then
        return g_i18n:getText(wheel ~= nil and wheel.isBack and "psa_wheel_close" or "psa_wheel_title")
    end
    return StorageSettings.getText(settings, PARTS[wheel.choice][1])
end

-- ----------------------------------------------------------
--  Drawing
-- ----------------------------------------------------------
local function drawPicture(overlay, x, y, height, color, alpha, angle)
    local width = height / g_screenAspectRatio
    if angle ~= nil then
        overlay:setRotation(angle, width * 0.5, height * 0.5)
    end
    overlay:setPosition(x - width * 0.5, y - height * 0.5)
    overlay:setDimension(width, height)
    overlay:setColor(color[1], color[2], color[3], alpha)
    overlay:render()
end

local function drawText(x, y, size, text, color, alpha, isBold)
    setTextAlignment(RenderText.ALIGN_CENTER)
    setTextBold(isBold == true)
    setTextColor(color[1], color[2], color[3], alpha)
    renderText(x, y - size * 0.4, size, text)
    setTextBold(false)
    setTextColor(1, 1, 1, 1)
    setTextAlignment(RenderText.ALIGN_LEFT)
end

local function drawLabel(x, y, title, alpha)
    local hint = wheel.choice ~= nil and g_i18n:getText("psa_wheel_hint") or nil
    local width = math.max(getTextWidth(LABEL_SIZE, title), hint ~= nil and getTextWidth(HINT_SIZE, hint) or 0) + 0.028 / g_screenAspectRatio
    local height = hint ~= nil and 0.052 or 0.034
    local bottom = y + 0.017 - height
    drawFilledRect(x - width * 0.5, bottom, width, height, EDGE[1], EDGE[2], EDGE[3], 0.95 * alpha)
    local px, py = g_pixelSizeX or 0.0005, g_pixelSizeY or 0.001
    drawFilledRect(x - width * 0.5 + px, bottom + py, width - 2 * px, height - 2 * py, GROUND[1], GROUND[2], GROUND[3], 0.96 * alpha)
    drawText(x, y, LABEL_SIZE, title, CREAM, alpha)
    if hint ~= nil then
        drawText(x, y - 0.02, HINT_SIZE, hint, ACCENT, alpha)
    end
end

--- The open wheel around its marker.
function M.draw(settings)
    local x, y = wheel.point.x, wheel.point.y
    local progress = getProgress()
    local scale, alpha = getVisuals(progress)
    local tile = (COUNT - 1) * 2
    for i, part in ipairs(PARTS) do
        local angle, isAimed = (i - 1) * STEP, wheel.choice == i
        for layer = 0, 1 do
            local column, row = (tile + layer) % WHEEL_COLUMNS, math.floor((tile + layer) / WHEEL_COLUMNS)
            local mask = getAdsPicture("wheel" .. layer, WHEEL_TEXTURE, {column * WHEEL_TILE, row * WHEEL_TILE, WHEEL_TILE, WHEEL_TILE}, WHEEL_ATLAS)
            local color = layer == 0 and (isAimed and FILL_AIMED or FILL) or isAimed and ACCENT or EDGE
            drawPicture(mask, x, y, DIAMETER * scale, color, progress, angle)
        end
        if alpha > 0 then
            local px, py = x - math.sin(angle) * RADIUS * scale / g_screenAspectRatio, y + math.cos(angle) * RADIUS * scale
            local value, isOn = StorageSettings.getValue(settings, part[1])
            drawPicture(getPicture(part[2]), px, py + 0.007 * scale, 0.03 * scale, isOn and ACCENT or CREAM, alpha)
            drawText(px, py - 0.016 * scale, TEXT_SIZE * scale, value, CREAM, alpha, true)
        end
    end
    local hub = HUB * scale
    drawPicture(getAdsPicture("hub", MARKER_TEXTURE, {0, 0, 256, 256}, {512, 512}), x, y, hub, wheel.isBack and GROUND_AIMED or GROUND, 0.97 * progress)
    drawPicture(getAdsPicture("hubEdge", MARKER_TEXTURE, {256, 0, 256, 256}, {512, 512}), x, y, hub, wheel.isBack and ACCENT or CREAM, progress)
    drawPicture(getAdsPicture(BACK_ICON, BACK_ICON), x, y, hub * 0.5, CREAM, alpha, math.pi / 2)
    if alpha > 0 then
        drawLabel(x, y - RADIUS - 0.062, M.getTitle(settings), alpha)
    end
end

function M.reset()
    M.close()
    for _, overlay in pairs(overlays) do
        overlay:delete()
    end
    overlays = {}
end
