-- Every marker of a storage unit is on what it belongs to: read from its XML and its i3d. front: the climate control as measured
-- in the Blender files, {left, right, bottom, top, how far forward}, in the coordinates of the i3d
local S = StorageSettings
local UNITS = {
    batteryCabinet = {i3d = "cabinet", front = {-0.616, -0.370, 1.117, 2.192, 0.541}, places = {menu = 0.455, fill = 0.15, service = -0.1, filter = -0.325, drain = -0.485}},
    batteryCabinetSmall = {i3d = "cabinetSmall", front = {-0.426, -0.256, 0.701, 1.347, 0.351}},
    batterySkid = {i3d = "skid", front = {-2.108, -1.862, 1.262, 2.337, 1.060}, places = {menu = 0.455, fill = 0.15, service = -0.1, filter = -0.325, drain = -0.485}},
    batterySkidTransport = {i3d = "skidTransport", places = {menu = 0.455, fill = 0.15, service = -0.1, filter = -0.325, drain = -0.485}},
}
-- The parts on that front, as shares of its height from below: display, large grille, filter behind the small grille, bottom plate
local PARTS = {menu = {0.88, 0.96}, fill = {0.33, 0.86}, service = {0.33, 0.86}, filter = {0.11, 0.31}, drain = {0, 0.10}}
local function read(name) local file = assert(io.open(ROOT .. name, "rb")) local text = file:read("*a") file:close() return text end
local function vector(text) local v = {} for number in text:gmatch("[-%d.]+") do table.insert(v, tonumber(number)) end return v end
local function within(value, low, high, ...) assert(value >= low and value <= high, string.format("%s %s: %.3f is not within %.3f and %.3f", select(1, ...), select(2, ...), value, low, high)) end

for name, unit in pairs(UNITS) do
    local xml, i3d = read("storage/" .. name .. ".xml"), read("models/" .. unit.i3d .. ".i3d")
    local function node(id) local text = i3d:match('name="' .. id .. '" translation="([^"]*)"') or error(name .. ": " .. id) return vector(text) end
    local tag = xml:match("<panel ([^>]*)/>")
    local file = {getValue = function(_, key, default, a, b)
        local value = tag:match("%f[%w]" .. key:match("#(%w+)$") .. '="([^"]*)"')
        if key:find("ode$") then return node(value) end
        if a == true then return vector(value or default) end
        return tonumber(value) or default
    end}
    local panel = S.loadPanel(file, "x", {}, {})
    local shown = {menu = panel.menu} for key, entry in pairs(panel.care) do shown[key] = entry end
    if unit.places ~= nil then      -- as they always were
        for key, y in pairs(unit.places) do local o = shown[key].markerOffset assert(o[1] == 0 and o[2] == y and o[3] == 0.03, name .. " " .. key) end
    end
    if unit.front ~= nil then
        local front, height = unit.front, unit.front[4] - unit.front[3]
        local low, size = node("testArea"), node("testAreaEnd") local top = low[2] + size[2]
        local function place(entry) local n, o = entry.markerNode, entry.markerOffset return n[1] + o[1], n[2] + o[2], n[3] + o[3] end
        local heights = {}
        for key, entry in pairs(shown) do
            local x, y, z = place(entry)
            within(y, low[2], top, name, key) within(x, front[1], front[2], name, key) within(z - front[5], 0, 0.05, name, key)
            within((y - front[3]) / height, PARTS[key][1], PARTS[key][2], name, key)
            table.insert(heights, y)
        end
        -- Each one can be aimed at: the nearest to the crosshair counts, and from 2.6 m they still are about 3 % of the screen's height apart
        table.sort(heights) for i = 2, #heights do assert(heights[i] - heights[i - 1] >= 0.09, name) end
        for index = S.GRID_MODE, S.NUM_SETTINGS do assert(panel.entries[index].markerOffset[2] == panel.menu.markerOffset[2]) end
        -- The rotary switch, below the front. Doors, closed, and packs: inside the unit as well
        local x, y = place(panel.entries[S.POWER]) within(y, low[2], front[3], name, "switch") within(x, front[1], front[2], name, "switch")
        for door in xml:gmatch("<door ([^>]*)/>") do
            local pivot, offset = node(door:match('node="(%w+)"')), vector(door:match('markerOffset="([^"]*)"'))
            within(pivot[2] + offset[2], low[2], top, name, "door") within(pivot[1] + offset[1], low[1], low[1] + size[1], name, "door")
        end
        for pack in xml:gmatch("<pack ([^>]*)/>") do
            local pivot, offset = node(pack:match('node="(%w+)"')), vector(pack:match('markerOffset="([^"]*)"') or "0 0.11 0.55")
            within(pivot[2] + offset[2], low[2], top, name, "pack") within(pivot[3] + offset[3], 0, low[3] + size[3], name, "pack")
        end
    end
end
