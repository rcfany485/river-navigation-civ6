-- One depth/width pair per original river edge. Widths are integer decimetres.
RN_RiverData = {}
local D = RN_RiverData
local headwater = {minWidth=100, maxWidth=320, depths={50, 35, 15}}
local middle = {minWidth=140, maxWidth=600, depths={20, 30, 28, 16, 6}}
local downstream = {minWidth=200, maxWidth=900, depths={2, 8, 25, 29, 26, 10}}

local modulus = 2147483647
local function EdgeRandom(mapSeed, id)
    local state = 1 + mapSeed % (modulus - 1)
    for i = 1, #id do
        state = 1 + (state * 48271 + id:byte(i)) % (modulus - 1)
    end
    -- Independent of edge iteration order and of the game's shared RNG.
    return function()
        state = state * 48271 % modulus
        return state / modulus
    end
end

local function Depth(weights, roll)
    local target = roll * 100
    for grade, weight in ipairs(weights) do
        target = target - weight
        if target < 0 then return grade end
    end
    return #weights
end

local function BiasedRoll(random, bias)
    local roll = random()
    if random() < math.abs(bias) then
        local second = random()
        if bias > 0 then return math.max(roll, second) end
        return math.min(roll, second)
    end
    return roll
end

function D.Mouths(graph)
    local mouths = {}
    for id,vertex in pairs(graph.vertices) do
        -- A coastal endpoint has two land banks and exactly one sea plot.
        -- Lakes, incomplete map corners and ambiguous coastal edges do not bind.
        if #vertex.edges == 1 and #vertex.plots == 3 then
            local sea, waterCount = nil,0
            for _,plotID in ipairs(vertex.plots) do
                local plot = Map.GetPlotByIndex(plotID)
                if plot:IsWater() then
                    waterCount = waterCount+1
                    if not plot:IsLake() then sea = plotID end
                end
            end
            local edge = graph.edges[vertex.edges[1]]
            if waterCount == 1 and sea ~= nil and #edge.plots == 2
                and not Map.GetPlotByIndex(edge.plots[1]):IsWater()
                and not Map.GetPlotByIndex(edge.plots[2]):IsWater() then
                mouths[id] = sea
            end
        end
    end
    return mouths
end

local function DrainageDistances(graph, mouths)
    local outlet, upstream, queue = {}, {}, {}
    for vertex in pairs(mouths) do
        outlet[vertex] = 0
        queue[#queue+1] = vertex
    end
    -- Distance to the nearest ocean outlet, following only actual river edges.
    local first = 1
    while first <= #queue do
        local vertex = queue[first]
        first = first + 1
        for _, edgeID in ipairs(graph.vertices[vertex].edges) do
            local edge = graph.edges[edgeID]
            local other = edge.a == vertex and edge.b or edge.a
            if outlet[other] == nil then
                outlet[other] = outlet[vertex] + 1
                queue[#queue+1] = other
            end
        end
    end
    -- Retain the longest upstream arm at a confluence. Equal-distance edges
    -- have no implied flow direction and cannot create a drainage cycle.
    for i = #queue, 1, -1 do
        local vertex = queue[i]
        local distance = (upstream[vertex] or 0) + 1
        for _, edgeID in ipairs(graph.vertices[vertex].edges) do
            local edge = graph.edges[edgeID]
            local other = edge.a == vertex and edge.b or edge.a
            if outlet[other] == outlet[vertex] - 1 then
                upstream[other] = math.max(upstream[other] or 0, distance)
            end
        end
    end
    return outlet, upstream
end

local function Bands(edge, graph, outlet, upstream, relief)
    local a, b = outlet[edge.a], outlet[edge.b]
    if a == 0 or b == 0 then return downstream end
    if a == nil or b == nil then
        if relief >= 0.5 or #graph.vertices[edge.a].edges == 1
            or #graph.vertices[edge.b].edges == 1 then return headwater end
        return middle
    end
    local up = (upstream[a >= b and edge.a or edge.b] or 0) + 0.5
    if a == b then up = math.max(upstream[edge.a] or 0, upstream[edge.b] or 0) + 0.5 end
    local down = math.min(a, b) + 0.5
    local progress = up / (up + down) - 0.15 * relief
    if progress < 0.30 then return headwater end
    if progress < 0.70 then return middle end
    return downstream
end

function D.Plan(graph, mapSeed)
    local mouths, values = D.Mouths(graph), {}
    local outlet, upstream = DrainageDistances(graph, mouths)
    local _, height = Map.GetGridSize()
    for _, id in ipairs(graph.edgeOrder) do
        local edge = graph.edges[id]
        local y, relief = 0, 0
        for _, plotID in ipairs(edge.plots) do
            local bank = Map.GetPlotByIndex(plotID)
            y = y + bank:GetY()
            if bank:IsMountain() then
                relief = relief + 1
            elseif bank:IsHills() then
                relief = relief + 0.5
            end
        end
        relief = relief / #edge.plots
        local centre = 1 - math.abs(2 * y / #edge.plots / math.max(1, height - 1) - 1)
        -- Latitude and bank relief can reweight a draw, but cannot fix its value.
        local bias = 0.12 * (2 * centre - 1) - 0.16 * relief
        local band = Bands(edge, graph, outlet, upstream, relief)
        local random = EdgeRandom(mapSeed, id)
        values[id] = {
            depth_grade = Depth(band.depths, BiasedRoll(random, bias)),
            effective_width_dm = band.minWidth
                + math.floor(BiasedRoll(random, bias) * (band.maxWidth - band.minWidth + 1)),
        }
    end
    return {values=values, mouths=mouths}
end
