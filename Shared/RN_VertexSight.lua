-- River-only sight from the actual corner, at the user-confirmed river level.
-- Coverage is supplied by RN_E2Rules: three contact cells, then R-1 rings.
-- This is a corner adapter using stock obstruction levels, not the stock
-- integer-cell-origin LOS function. Native cell-origin LOS remains separate.
RN_VertexSight = {}
local V = RN_VertexSight
local epsilon, tau = 1e-9, math.pi * 2
local directions = {
    DirectionTypes.DIRECTION_NORTHEAST, DirectionTypes.DIRECTION_EAST,
    DirectionTypes.DIRECTION_SOUTHEAST, DirectionTypes.DIRECTION_SOUTHWEST,
    DirectionTypes.DIRECTION_WEST, DirectionTypes.DIRECTION_NORTHWEST,
}

local function Axes()
    local width,height = Map.GetGridSize()
    local plot = Map.GetPlot(math.floor(width/2),math.floor(height/2))
    local function Centre(p) return p:GetX()+p:GetY()%2/2,p:GetY()*math.sqrt(3)/2 end
    local x,y = Centre(plot)
    local vectors = {}
    for k=0,5 do
        local p=Map.GetAdjacentPlot(plot:GetX(),plot:GetY(),directions[k+1])
        local px,py=Centre(p)
        vectors[k]={x=px-x,y=py-y}
    end
    return vectors
end

-- Unwrap only the local coverage by following actual engine adjacency. This
-- keeps corners on a map seam together without reading a second river graph.
local function Cells(vertex,covered)
    local vectors = Axes()
    local a,b = vectors[(vertex.corner-1)%6],vectors[vertex.corner]
    local sx,sy=(a.x+b.x)/3,(a.y+b.y)/3
    local positions={[vertex.plotIndex]={x=0,y=0}}
    local queue,head={vertex.plotIndex},1
    while head<=#queue do
        local id=queue[head];head=head+1
        local p,centre=Map.GetPlotByIndex(id),positions[id]
        for k=0,5 do
            local other=Map.GetAdjacentPlot(p:GetX(),p:GetY(),directions[k+1])
            if other and covered[other:GetIndex()] and not positions[other:GetIndex()] then
                local nextID=other:GetIndex()
                positions[nextID]={x=centre.x+vectors[k].x,y=centre.y+vectors[k].y}
                queue[#queue+1]=nextID
            end
        end
    end
    local cells,angles={}, {0,tau}
    for _,id in ipairs(queue) do
        local p,c=Map.GetPlotByIndex(id),positions[id]
        local terrain=GameInfo.Terrains[p:GetTerrainType()]
        local feature=p:GetFeatureType()>=0 and GameInfo.Features[p:GetFeatureType()] or nil
        if terrain==nil or terrain.SightThroughModifier==nil
            or (p:GetFeatureType()>=0 and (feature==nil or feature.SightThroughModifier==nil)) then
            return nil,"河顶点视野缺少实际地形或地貌的遮挡参数"
        end
        c.id,c.height=id,terrain.SightThroughModifier+(feature and feature.SightThroughModifier or 0)
        cells[#cells+1]=c
        for k=0,5 do
            local v,w=vectors[(k-1)%6],vectors[k]
            local x,y=c.x+(v.x+w.x)/3-sx,c.y+(v.y+w.y)/3-sy
            if x*x+y*y>epsilon then
                local angle=math.atan2(y,x)
                angles[#angles+1]=angle<0 and angle+tau or angle
            end
        end
    end
    table.sort(angles)
    return cells,angles,sx,sy,vectors
end

local function Intersect(cell,sx,sy,dx,dy,vectors)
    local enter,leave=0,math.huge
    -- A regular hex has six outward unit normals and apothem 1/2.
    for k=0,5 do
        local v=vectors[k]
        local numerator=0.5-v.x*(sx-cell.x)-v.y*(sy-cell.y)
        local denominator=v.x*dx+v.y*dy
        if math.abs(denominator)<=epsilon then
            if numerator < -epsilon then return nil end
        elseif denominator>0 then leave=math.min(leave,numerator/denominator)
        else enter=math.max(enter,numerator/denominator) end
        if leave-enter<=epsilon then return nil end
    end
    return enter
end

function V.FromVertex(vertex,covered)
    local cells,angles,sx,sy,vectors=Cells(vertex,covered)
    if cells==nil then return nil,angles end
    local visible={}
    -- Between consecutive polygon-vertex angles the ray/cell order is fixed.
    -- Sweep every nonzero interval, rather than sampling a few chosen rays.
    for i=1,#angles-1 do
        if angles[i+1]-angles[i]>epsilon then
            local angle=(angles[i]+angles[i+1])/2
            local dx,dy=math.cos(angle),math.sin(angle)
            local hits={}
            for _,cell in ipairs(cells) do
                local distance=Intersect(cell,sx,sy,dx,dy,vectors)
                if distance~=nil then hits[#hits+1]={cell=cell,distance=distance} end
            end
            table.sort(hits,function(a,b) return a.distance<b.distance end)
            local obstruction=0 -- river surface, never a neighbouring hill
            for _,hit in ipairs(hits) do
                local cell=hit.cell
                -- Stock discrete-height rule: clear at observer level, or
                -- the destination rises above the preceding obstruction.
                if obstruction<=0 or cell.height>obstruction then visible[cell.id]=true end
                obstruction=math.max(obstruction,cell.height)
            end
        end
    end
    for _,id in ipairs(vertex.plots) do visible[id]=true end
    return visible
end
