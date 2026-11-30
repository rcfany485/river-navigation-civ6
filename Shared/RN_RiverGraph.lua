-- Original plot-edge topology only. No terrain replacement or simulated unit.
RN_RiverGraph = {}

-- Vertex IDs encode an integer plot/corner. Use the same decimal key in the
-- native context, UI cache, saved properties and player-operation parameters.
function RN_RiverGraph.VertexID(value)
    if value == nil then return nil end
    return string.format("%d", tonumber(value))
end

local directions = {
    [0] = DirectionTypes.DIRECTION_NORTHEAST,
    DirectionTypes.DIRECTION_EAST, DirectionTypes.DIRECTION_SOUTHEAST,
    DirectionTypes.DIRECTION_SOUTHWEST, DirectionTypes.DIRECTION_WEST,
    DirectionTypes.DIRECTION_NORTHWEST,
}
local sides = {
    {slot = "W", direction = 1, exists = function(p) return p:IsWOfRiver() end},
    {slot = "NW", direction = 2, exists = function(p) return p:IsNWOfRiver() end},
    {slot = "NE", direction = 3, exists = function(p) return p:IsNEOfRiver() end},
}

function RN_RiverGraph.PropertyKeys(slot)
    return "RN_EDGE_" .. slot .. "_DEPTH_GRADE", "RN_EDGE_" .. slot .. "_WIDTH_DM"
end

-- Native RiverManager.Edges entries contain the two plot indices sharing
-- that edge. Match both banks, never the plot's aggregate/first river name.
function RN_RiverGraph.NameForEdge(edge, rivers)
    if rivers == nil or next(rivers) == nil then return "未命名河流" end
    local a,b = edge.plots[1],edge.plots[2]
    local name
    for _,river in pairs(rivers) do
        for _,banks in pairs(river.Edges) do
            if (banks[1] == a and banks[2] == b) or (banks[1] == b and banks[2] == a) then
                local found = river.Name or "未命名河流"
                if name ~= nil and name ~= found then return "河流（河边名称归属不唯一）" end
                name = found
            end
        end
    end
    return name or "河流（未找到河边名称归属）"
end

local function Neighbour(plot, direction)
    return Map.GetAdjacentPlot(plot:GetX(), plot:GetY(), directions[direction % 6])
end

-- Corner k is shared by a plot and its neighbours in directions k-1 and k.
-- Canonicalise the three local corner labels. Actual engine adjacency handles
-- wrapping; at a map boundary the remaining labels still distinguish corners.
local function Vertex(plot, corner)
    local smallest = plot:GetIndex() * 6 + corner
    local plots = {[plot:GetIndex()] = true}
    local nextPlot = Neighbour(plot, corner)
    if nextPlot ~= nil then
        smallest = math.min(smallest, nextPlot:GetIndex() * 6 + (corner + 4) % 6)
        plots[nextPlot:GetIndex()] = true
    end
    local previousPlot = Neighbour(plot, corner - 1)
    if previousPlot ~= nil then
        smallest = math.min(smallest, previousPlot:GetIndex() * 6 + (corner + 2) % 6)
        plots[previousPlot:GetIndex()] = true
    end
    local touching = {}
    for id in pairs(plots) do touching[#touching + 1] = id end
    table.sort(touching)
    return {
        id = RN_RiverGraph.VertexID(smallest), plotIndex = math.floor(smallest / 6),
        corner = smallest % 6, plots = touching, edges = {},
    }
end

function RN_RiverGraph.Build(plotIndices)
    local graph = {vertices = {}, edges = {}, edgeOrder = {}, byPlot = {}}
    local first, last = 0, Map.GetPlotCount() - 1
    if plotIndices ~= nil then first, last = 1, #plotIndices end
    for n = first, last do
        local i = plotIndices ~= nil and plotIndices[n] or n
        local plot = Map.GetPlotByIndex(i)
        for _, side in ipairs(sides) do
            if side.exists(plot) then
                local a = Vertex(plot, side.direction)
                local b = Vertex(plot, (side.direction + 1) % 6)
                graph.vertices[a.id] = graph.vertices[a.id] or a
                graph.vertices[b.id] = graph.vertices[b.id] or b
                local depthKey, widthKey = RN_RiverGraph.PropertyKeys(side.slot)
                local adjacent = Neighbour(plot, side.direction)
                local edge = {
                    id = tostring(i) .. ":" .. side.slot, ownerPlot = i, slot = side.slot,
                    a = a.id, b = b.id, plots = {i}, cost = 1,
                    depth_grade = plot:GetProperty(depthKey),
                    effective_width_dm = plot:GetProperty(widthKey),
                }
                if adjacent ~= nil then edge.plots[#edge.plots + 1] = adjacent:GetIndex() end
                graph.edges[edge.id] = edge
                graph.edgeOrder[#graph.edgeOrder + 1] = edge.id
                for _, vertexID in ipairs({edge.a, edge.b}) do
                    local vertex = graph.vertices[vertexID]
                    vertex.edges[#vertex.edges + 1] = edge.id
                end
                for _, plotID in ipairs(edge.plots) do
                    graph.byPlot[plotID] = graph.byPlot[plotID] or {}
                    table.insert(graph.byPlot[plotID], edge.id)
                end
            end
        end
    end
    return graph
end

-- UI coordinates for the canonical corner, using the installed map's actual
-- neighbouring centres. This is display geometry, never a Unit position.
function RN_RiverGraph.WorldGeometry()
    local width, height = Map.GetGridSize()
    local centre = Map.GetPlot(math.floor(width / 2), math.floor(height / 2))
    local cx, cy = UI.GridToWorld(centre:GetX(), centre:GetY())
    local vectors = {}
    for k = 0, 5 do
        local neighbour = Neighbour(centre, k)
        local nx, ny = UI.GridToWorld(neighbour:GetX(), neighbour:GetY())
        vectors[k] = {x = nx - cx, y = ny - cy}
    end
    return function(vertex)
        local plot = Map.GetPlotByIndex(vertex.plotIndex)
        local x, y, z = UI.GridToWorld(plot:GetX(), plot:GetY())
        local before, after = vectors[(vertex.corner - 1) % 6], vectors[vertex.corner]
        return x + (before.x + after.x) / 3, y + (before.y + after.y) / 3, z
    end
end
