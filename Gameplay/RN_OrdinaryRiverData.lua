-- One-time ordinary-map data initialization. No units, turns or terrain edits.
include "RN_RiverGraph"
include "RN_RiverData"
include "RN_E2Rules"
local script = MapConfiguration.GetValue("MAP_SCRIPT")
if script == "RiverNavigation_E2Lab.lua" or script == "RiverNavigation_EdgeLab.lua"
    or script == "RiverNavigation_AttackQuotaLab.lua" then return end

local function Initialize(graph)
    if Game:GetProperty("RN_ORDINARY_RIVER_DATA") ~= nil then
        print("[RN RIVER DATA] saved data retained; "..tostring(Game:GetProperty("RN_ORDINARY_RIVER_SUMMARY")))
        return
    end
    local mapSeed = tonumber(MapConfiguration.GetValue("RANDOM_SEED")) or 0
    local plan = RN_RiverData.Plan(graph, mapSeed)
    local validDepths = {}
    for row in GameInfo.RN_DepthLevels() do validDepths[row.DepthGrade] = true end
    -- Validate the complete assignment before the first write. An unexpected
    -- partially assigned map is reported, never overwritten or auto-repaired.
    for _,id in ipairs(graph.edgeOrder) do
        local edge,value = graph.edges[id],plan.values[id]
        assert(edge.depth_grade == nil and edge.effective_width_dm == nil,
            "RN ordinary river initialization: existing unregistered parameters at "..id)
        assert(value ~= nil and validDepths[value.depth_grade]
            and value.effective_width_dm > 0 and value.effective_width_dm % 1 == 0,
            "RN ordinary river initialization: invalid assignment at "..id)
    end
    local mouthCount = 0
    for _ in pairs(plan.mouths) do mouthCount = mouthCount+1 end
    for _,id in ipairs(graph.edgeOrder) do
        local edge,value = graph.edges[id],plan.values[id]
        local plot = Map.GetPlotByIndex(edge.ownerPlot)
        local depthKey,widthKey = RN_RiverGraph.PropertyKeys(edge.slot)
        plot:SetProperty(depthKey,value.depth_grade)
        plot:SetProperty(widthKey,value.effective_width_dm)
        edge.depth_grade,edge.effective_width_dm=value.depth_grade,value.effective_width_dm
    end
    Game:SetProperty("RN_ORDINARY_MOUTHS",plan.mouths)
    local summary = "edges="..#graph.edgeOrder.." mouths="..mouthCount.." generator=2"
    Game:SetProperty("RN_ORDINARY_RIVER_SUMMARY",summary)
    Game:SetProperty("RN_ORDINARY_RIVER_DATA",2)
    print("[RN RIVER DATA] initialized; "..summary)
end

local graph=RN_RiverGraph.Build()
Initialize(graph)

local R=RN_E2Rules
if UnitManager.RN_ResetRiverProduction~=nil and UnitManager.RN_AddRiverProductionPlot~=nil
    and UnitManager.RN_ResetRiverProduction(Map.GetGridSize())==1 then
    local ships={}
    for row in GameInfo.RN_P1Parameters() do
        local unit=GameInfo.Units[row.UnitType]
        if unit~=nil and unit.Domain=="DOMAIN_SEA" and unit.CanTrain and R.CityShipType(unit.UnitType) then
            ships[#ships+1]=unit
        end
    end
    table.sort(ships,function(a,b) return a.Index<b.Index end)
    local plots=0
    for index,edges in pairs(graph.byPlot) do
        local plot=Map.GetPlotByIndex(index)
        if R.InlandRiverBank(graph,plot) then
            local qualified=false
            for _,unit in ipairs(ships) do
                for _,id in ipairs(edges) do
                    if R.Gate(graph.edges[id],unit.UnitType) then
                        UnitManager.RN_AddRiverProductionPlot(plot:GetX(),plot:GetY(),unit.Index)
                        qualified=true
                        break
                    end
                end
            end
            if qualified then plots=plots+1 end
        end
    end
    print("[RN RIVER PRODUCTION] eligible river-bank plots="..plots)
end
