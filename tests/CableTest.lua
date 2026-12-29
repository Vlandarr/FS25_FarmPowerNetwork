-- Every link between packs is there exactly while both of its packs are, in any order
assert(loadstring(io.open(ROOT .. "scripts/PowerStorage.lua"):read("*a")))()
local shown = {}
setVisibility = function(node, isShown) shown[node] = isShown end
for file, stacks in pairs({["storage/batteryCabinet.xml"] = {1, 8}, ["storage/batterySkid.xml"] = {5, 8}, ["storage/batterySkidTransport.xml"] = {5, 8}}) do
    local text, cables = io.open(ROOT .. file):read("*a"), {}
    for node, first, last in text:gmatch('<cables node="([^"]+)" first="(%d+)" last="(%d+)"/>') do
        table.insert(cables, {node = node, first = tonumber(first), last = tonumber(last)})
        assert(text:find('i3dMapping id="' .. node .. '"', 1, true), node)
    end
    local perStack = stacks[2]
    local total = stacks[1] * perStack
    assert(#cables == stacks[1] * (perStack + 1), file)
    local function check(removed)
        local slots = {}
        for i = 1, total do if not removed[i] then slots[i] = {} end end
        local count = 0
        for _, c in ipairs(cables) do PowerStorage.showCables(c, slots) end
        for _, c in ipairs(cables) do
            assert(shown[c.node] == (not removed[c.first] and not removed[c.last]), file .. " " .. c.node)
            assert(math.floor((c.first - 1) / perStack) == math.floor((c.last - 1) / perStack), "a link stays within its stack")
            if not shown[c.node] then count = count + 1 end
        end
        return count
    end
    assert(check({}) == 0)
    for i = 1, total do
        assert(check({[i] = true}) == 2, "one pack out: only its two connections go")
        assert(check({}) == 0, "and both come back with it")
    end
    assert(check({[2] = true, [3] = true}) == 3)
    assert(check({[1] = true, [perStack] = true}) == 4)
    local all = {} for i = 1, total do all[i] = true end
    assert(check(all) == #cables)
end
