-- River routes. Rendering never supplies gameplay permission.
include "InstanceManager"
RN_RoutePreview = {}

function RN_RoutePreview.Create(c)
    local R = RN_E2Rules
    local layer = UILens.CreateLensLayerHash("Movement_Path")
    local dashIM = InstanceManager:new("SampleDash", "Root", Controls.SampleLines)
    local seaIM = InstanceManager:new("E2Sea", "Anchor", Controls.Markers)
    local seas = {}
    local route, lines, drawn, elapsed, lastSelection = nil, {}, false, 0, nil
    local ownExitIssued, ownExitFinishIssued, ownEntryIssued = false, false, false
    local carrierExitWait = 0
    local api = {}
    local function Visibility()
        local player=Game and Game.GetLocalPlayer()
        if player~=nil and player>=0 then return PlayersVisibility[player] end
    end
    local function Known(edge) return R.KnownEdge(edge, Visibility()) end
    local function NativeEntryUnit()
        local unit = UI.GetHeadSelectedUnit()
        if c.Get("S_PHASE") ~= "SEA" or unit == nil or unit:GetOwner() ~= c.Get("OWNER")
            or unit:GetID() ~= c.Get("SHIP_ID") then return nil end
        if Map.GetPlot(unit:GetX(), unit:GetY()):GetIndex() ~= c.Get("SEA") then return nil end
        if R.Ordinary then
            if not R.EntryUnit(unit) then return nil end
            local plot=Map.GetPlotByIndex(c.Get("SEA"))
            if R.RiverCity(c.Graph(),plot,c.Get("OWNER")) and R.CityShipType(c.Get("S_UNIT_TYPE")) then return unit end
            local found=false
            for mouth,sea in pairs(R.Mouths(c.Get)) do
                if sea==c.Get("SEA") and R.KnownVertex(c.Graph(),c.Graph().vertices[mouth],Visibility()) then found=true;break end
            end
            if not found then return nil end
        end
        return unit
    end
    local function Source()
        if c.Graph()==nil or Visibility()==nil then return nil end
        if c.ExitBusy() then return nil end
        if c.CombatActive() then return nil end
        if not Players[Game.GetLocalPlayer()]:IsTurnActive() then return nil end
        if c.Get("PENDING") ~= nil or c.Get("HALTED") == true then return nil end
        if c.ShipSelected() and c.Get("S_PHASE") == "RIVER" then return "RIVER", R.RiverMoveBudget(c.Get) end
        local unit = NativeEntryUnit()
        if unit ~= nil then return "SEA", unit:GetMovementMovesRemaining() end
    end
    function api.Clear()
        if drawn then
            UILens.ClearLayerHexes(layer)
            if UILens.IsLensActive("RNRouteSample") then UILens.SetActive("Default") end
        end
        drawn, route, lines = false, nil, {}
        Controls.SampleLines:SetHide(true)
        Controls.RouteBlockedPoint:SetHide(true)
        dashIM:ResetInstances()
    end
    local function SeaPosition()
        for _,sea in pairs(seas) do
            local plot = Map.GetPlotByIndex(sea.plotID)
            local x,y,z = UI.GridToWorld(plot:GetX(), plot:GetY())
            sea.Anchor:SetWorldPositionVal(x,y,z+5)
        end
    end
    local function Point(id)
        if seas[id] ~= nil then return seas[id].Anchor end
        return c.Vertices()[id].Anchor
    end
    local function IsVisible(id)
        if seas[id] ~= nil then return Visibility():IsVisible(seas[id].plotID) end
        for _, plotID in ipairs(c.Graph().vertices[id].plots) do
            if not Visibility():IsVisible(plotID) then return false end
        end
        return true
    end
    local function Pip(id, style)
        local plot, corner
        if seas[id] ~= nil then plot,corner = seas[id].plotID,6
        else
            local vertex=c.Graph().vertices[id]
            plot,corner=vertex.plotIndex,vertex.corner
        end
        -- Native pip variation: a plot centre plus one canonical corner offset.
        -- No vertex ID is passed to a plot-index API.
        UILens.SetLayerHexesPath(layer, Game.GetLocalPlayer(), {plot},
            {{"RNVertex_"..style.."_"..corner,plot}})
    end
    local function ModelPass()
        if route.phase == "SEA" then
            LuaEvents.RN_E2_ClearNativeMovementPath()
        end
        UILens.ClearLayerHexes(layer)
        UILens.SetActive("RNRouteSample")
        UILens.ToggleLayerOn(layer)
        for _,id in ipairs(route.points) do
            if not route.blocked or id~=route.goal then Pip(id,IsVisible(id) and "Known" or "Fog") end
        end
        if #route.points==0 and not route.blocked then Pip(route.goal,"Fog") end
        drawn=true
    end
    local function BuildLines()
        dashIM:ResetInstances(); lines={}
        for n=1,#route.points-1 do
            local a,b=route.points[n],route.points[n+1]
            local visible=IsVisible(a) and IsVisible(b)
            for i=1,4 do
                local instance=dashIM:GetInstance()
                instance.Dash:SetTexture(visible and "RN_Original_MovePath_Valid_Square.dds"
                    or "RN_Original_MovePath_FOW_Square.dds")
                lines[#lines+1]={instance=instance,a=a,b=b,t=(i-0.5)/4}
            end
        end
        Controls.SampleLines:SetSizeVal(UIManager:GetScreenSizeVal())
        Controls.SampleLines:SetHide(false)
        Controls.RouteBlockedPoint:SetHide(not route.blocked)
        ModelPass()
    end
    local function KnownFailureIsComplete(start)
        -- A closed, fully revealed component permits a definite failure result.
        -- At an exploration boundary keep the result unverified, never infer a
        -- hidden branch's presence, length, parameters, or alternative route.
        local graph=c.Graph(); local queue,seen={start},{[start]=true}; local head=1
        while head<=#queue do
            local vertex=graph.vertices[queue[head]]; head=head+1
            for _,plotID in ipairs(vertex.plots) do
                if not Visibility():IsRevealed(plotID) then return false end
            end
            for _,edgeID in ipairs(vertex.edges) do
                local edge=graph.edges[edgeID]
                if Known(edge) then
                    if edge.depth_grade==nil or edge.effective_width_dm==nil then return false end
                    local other=edge.a==vertex.id and edge.b or edge.a
                    if not seen[other] then seen[other]=true;queue[#queue+1]=other end
                end
            end
        end
        return true
    end
    local function Preview(goal)
        local phase,moves=Source()
        local graph=c.Graph()
        local mouths=R.Mouths(c.Get)
        local sea=seas[goal]
        if phase==nil or (sea~=nil and phase~="RIVER") then api.Clear();return end
        local plot
        if phase=="SEA" or sea~=nil then
            plot=Map.GetPlotByIndex(sea and sea.plotID or c.Get("SEA"))
        end
        local cityTransfer=R.RiverCity(graph,plot,c.Get("OWNER"))
        if mouths[goal]~=nil and not cityTransfer then api.Clear();return end
        local from=phase=="SEA" and c.Get("MOUTH") or c.Get("S_VERTEX")
        local unitType=c.Get("S_UNIT_TYPE")
        local function FindRoute(edgeFilter)
            if cityTransfer then
                return R.CityPlan(graph,plot,sea and c.Get("S_VERTEX") or goal,unitType,moves,c.Get("OWNER"),edgeFilter)
            end
            if phase=="SEA" or sea~=nil then
                return R.MouthPlan(graph,mouths,sea and sea.plotID or c.Get("SEA"),
                    sea and c.Get("S_VERTEX") or goal,unitType,moves,sea~=nil,edgeFilter)
            end
            return R.Plan(graph,from,goal,unitType,moves,0,edgeFilter)
        end
        local plan,reason,geometry=FindRoute(function(edge)
            if not Known(edge) then return false end
            local border=R.RiverBorderBlock(edge,c.Get("OWNER"))
            if border~=nil then return false,border end
            return not c.Occupied(edge.a) and not c.Occupied(edge.b)
        end)
        plan=plan or geometry
        api.Clear()
        route={goal=goal,points={},phase=phase,reason=reason,moves=moves,cost=plan and plan.cost}
        if plan~=nil then
            if plan.mouth~=nil then c.SetConnection(plan.mouth,plan.sea) end
            for _,id in ipairs(plan.vertices) do route.points[#route.points+1]=id end
            if phase=="SEA" then table.insert(route.points,1,R.Ordinary and ("SEA_"..c.Get("SEA")) or "SEA") end
            if sea~=nil then route.points[#route.points+1]=goal end
            local native=phase=="SEA" and NativeEntryUnit() or nil
            local sight=native and R.UnitSight(native) or c.Get("S_SIGHT")
            local sightOK,sightReason=R.MovementSight(graph,plan,unitType,sight)
            route.allowed=reason==nil and sightOK
            route.reason=reason or sightReason
            if sea~=nil then
                if route.allowed and not R.ExitSeaAvailable(plot,c.Get("OWNER"),unitType,cityTransfer) then
                    route.allowed=false
                    route.reason="目的格有占位或无法通行"
                end
                route.blocked=not route.allowed
            end
        else
            route.blocked=c.Occupied(goal) or (from~=nil and KnownFailureIsComplete(from))
        end
        BuildLines()
    end
    local function Confirm(goal,left)
        if left~=(UI.GetInterfaceMode()==InterfaceModeTypes.MOVE_TO) then
            if left then api.Cancel() end
            return
        end
        Preview(goal)
        if route==nil then return end
        if not route.allowed then
            local landing=seas[goal]
            if landing~=nil then
                print("[RN EXIT INPUT] DENIED vertex="..tostring(c.Get("S_VERTEX")).." plot="..landing.plotID
                    .." moves="..tostring(route.moves).." cost="..tostring(route.cost)
                    .." reason="..tostring(route.reason))
            end
            return
        end
        local action=seas[goal]~=nil and "exit" or (route.phase=="SEA" and "enter" or "move")
        if action=="enter" and R.Ordinary and (SimUnitSystem.RN_SetExitVisual==nil
            or not R.ExitTypeReady(SimUnitSystem,c.Get("S_UNIT_TYPE"))) then
            return
        end
        if action=="enter" then ownEntryIssued={owner=c.Get("OWNER"),nativeID=c.Get("SHIP_ID")} end
        api.Clear()
        UI.SetInterfaceMode(InterfaceModeTypes.SELECTION)
        local target=goal
        if seas[goal]~=nil then target=nil end
        if action=="exit" then
            local landing=seas[goal]
            if c.BeginExit(landing.city and Map.GetPlotByIndex(landing.plotID) or nil) then
                ownExitIssued,ownExitFinishIssued,carrierExitWait=c.ShipID(),false,0
            end
        else
            c.Request(action,nil,target)
        end
    end
    local function BindLanding(goal,plotID,city)
        local sea=seaIM:GetInstance()
        sea.plotID,sea.mouths,sea.city=plotID,{},city
        seas[goal]=sea
        sea.Hit:RegisterCallback(Mouse.eMouseEnter,function() Preview(goal) end)
        sea.Hit:RegisterCallback(Mouse.eMouseExit,function()
            if route~=nil and route.goal==goal then api.Clear() end
        end)
        sea.Hit:RegisterCallback(Mouse.eLClick,function() Confirm(goal,true) end)
        sea.Hit:RegisterCallback(Mouse.eRClick,function()
            if UI.GetInterfaceMode()==InterfaceModeTypes.MOVE_TO then api.CancelMode() else Confirm(goal,false) end
        end)
        return sea
    end
    function api.Refresh(force)
        if c.Graph()==nil then return end
        local phase,moves=Source()
        local selection=phase and (phase..":"..tostring(c.Get("S_VERTEX"))..":"..tostring(moves)
            ..":"..tostring(c.Get("SHIP_ID"))..":"..tostring(c.Get("OWNER"))) or "none"
        if selection==lastSelection and not force then return end
        if selection~=lastSelection then api.Clear();lastSelection=selection end
        local graph,owner,visibility=c.Graph(),c.Get("OWNER"),Visibility()
        local sourceCity=phase=="SEA" and R.RiverCity(graph,Map.GetPlotByIndex(c.Get("SEA")),owner)
        if sourceCity then
            local plotID=c.Get("SEA")
            local goal="SEA_"..plotID
            if seas[goal]==nil then BindLanding(goal,plotID,true) end
        end
        local adjacentCities={}
        if phase=="RIVER" then
            local vertex=graph.vertices[c.Get("S_VERTEX")]
            for _,plotID in ipairs(vertex and vertex.plots or {}) do
                local plot=Map.GetPlotByIndex(plotID)
                if R.RiverCity(graph,plot,owner) and R.CityShipType(c.Get("S_UNIT_TYPE")) then
                    local goal="SEA_"..plotID
                    if seas[goal]==nil then BindLanding(goal,plotID,true) end
                    adjacentCities[plotID]=true
                end
            end
        end
        for id,marker in pairs(c.Vertices()) do
            marker.Hit:SetHide(phase==nil or (not sourceCity and R.Mouths(c.Get)[id]~=nil)
                or not R.KnownVertex(graph,graph.vertices[id],visibility))
        end
        for _,sea in pairs(seas) do
            local known=sea.city and adjacentCities[sea.plotID] or false
            if phase~=nil then
                for _,mouth in ipairs(sea.mouths) do
                    if R.KnownVertex(graph,graph.vertices[mouth],visibility) then known=true;break end
                end
            end
            local cityOrigin=sourceCity and sea.city and sea.plotID==c.Get("SEA")
            sea.Anchor:SetHide(not cityOrigin and (phase==nil or not known or not visibility:IsRevealed(sea.plotID)))
            sea.Hit:SetHide(phase~="RIVER")
        end
        if phase~=nil then SeaPosition() end
    end
    function api.Bind()
        for mouth,plotID in pairs(R.Mouths(c.Get)) do
            local goal=R.Ordinary and ("SEA_"..plotID) or "SEA"
            if seas[goal]==nil then BindLanding(goal,plotID,false) end
            table.insert(seas[goal].mouths,mouth)
        end
        for id,marker in pairs(c.Vertices()) do
            local goal=id
            marker.Hit:RegisterCallback(Mouse.eMouseEnter,function() Preview(goal) end)
            marker.Hit:RegisterCallback(Mouse.eMouseExit,function()
                if route~=nil and route.goal==goal then api.Clear() end
            end)
            marker.Hit:RegisterCallback(Mouse.eLClick,function() Confirm(goal,true) end)
            marker.Hit:RegisterCallback(Mouse.eRClick,function()
                if UI.GetInterfaceMode()==InterfaceModeTypes.MOVE_TO then api.CancelMode() else Confirm(goal,false) end
            end)
        end
        api.Refresh()
    end
    function api.CancelMode()
        api.Clear()
        UI.SetInterfaceMode(InterfaceModeTypes.SELECTION)
    end
    function api.Cancel()
        api.CancelMode()
        LuaEvents.RN_E2_ClearRiverSelection()
    end
    function api.BeginRiverMove()
        if c.Get("S_PHASE")~="RIVER" then return end
        c.CancelCombat()
        LuaEvents.RN_E2_SelectRiverShip()
        UI.SetInterfaceMode(InterfaceModeTypes.MOVE_TO)
    end
    function api.Tick(dt)
        elapsed=elapsed+dt;if elapsed<0.04 then return end;elapsed=0
        -- Keep selection on this newly entered ship instead of the native
        -- engine's next idle unit after destruction of its sea Unit object.
        if ownEntryIssued then
            local id=c.FindEntered(ownEntryIssued.owner,ownEntryIssued.nativeID)
            if id~=nil and c.ShipGet(id,"PENDING")==nil then
                ownEntryIssued=false;LuaEvents.RN_E2_SelectRiverShip(id)
            end
        end
        -- Finish calls the native attack refresh and validates its result.
        -- Waiting for the pre-refresh remainder deadlocks a spent ship at 1.
        -- Only this UI-issued exit is completed, with its published pending
        -- state and the existing zero-move transition isolation still intact.
        if ownExitIssued then
            local id=ownExitIssued
            local nativeID=c.ShipGet(id,"SHIP_ID")
            local unit=Players[c.ShipGet(id,"OWNER")]:GetUnits():FindID(nativeID)
            if unit~=nil and unit:GetID()~=nativeID then unit=nil end
            local aircraft=c.ShipGet(id,"EXIT_AIRCRAFT")
            if c.ShipGet(id,"PENDING")=="EXIT" and unit~=nil and unit:GetMovesRemaining()==0
                and c.ShipGet(id,"HALTED")~=true
                and (not c.ShipGet(id,"S_RETAINED_CARRIER") or not c.ExitBusy()) then
                if aircraft~=nil and ownExitFinishIssued~=aircraft then
                    carrierExitWait=carrierExitWait+0.04
                end
                if not ownExitFinishIssued or (aircraft~=nil and carrierExitWait>=0.20) then
                    ownExitFinishIssued,carrierExitWait=aircraft or true,0
                    c.Request("finish",nil,nil,id)
                end
            elseif c.ShipGet(id,"S_PHASE")=="SEA" and c.ShipGet(id,"PENDING")==nil then
                ownExitIssued=false
                if unit~=nil then
                    UI.SelectUnit(unit)
                    if c.ShipGet(id,"S_RETAINED_CARRIER") then
                        LuaEvents.RN_RefreshCarrierDeck(unit:GetOwner(),nativeID)
                    end
                end
            elseif c.ShipGet(id,"HALTED")==true then ownExitIssued=false end
        end
        api.Refresh()
        if route==nil then return end
        if not UILens.IsLensActive("RNRouteSample") then ModelPass() end
        if route.blocked then
            local x,y=Point(route.goal):GetScreenOffset()
            Controls.RouteBlockedPoint:SetOffsetVal(x-16,y-16)
        end
        for _,line in ipairs(lines) do
            local ax,ay=Point(line.a):GetScreenOffset();local bx,by=Point(line.b):GetScreenOffset()
            local dx,dy=bx-ax,by-ay;local length=math.sqrt(dx*dx+dy*dy)
            local angle=math.deg(math.atan(dy/(dx==0 and 0.000001 or dx)))
            if dx<0 then angle=angle+180 end
            line.instance.Root:SetSizeVal(100,100)
            line.instance.Root:SetOffsetVal(ax+dx*line.t-50,ay+dy*line.t-50)
            line.instance.Shadow:SetSizeVal(length/4,length/4)
            line.instance.Shadow:Rotate(angle)
            line.instance.Dash:SetSizeVal(length/4,length/4)
            line.instance.Dash:Rotate(angle)
        end
    end
    local function QueryNativePath(result)
        local phase=Source()
        if drawn and phase==nil then api.Clear() end
        result.suppress=phase=="RIVER" or (route~=nil and phase=="SEA")
    end
    local nameStatus = {}
    local function QueryRiverHover(result)
        local graph=c.Graph()
        if graph==nil or not UIManager:GetMouseOverWorld() then return end
        local plot=Map.GetPlotByIndex(UI.GetCursorPlotID())
        if plot==nil then return end
        local candidates={}
        local function Add(id)
            for _,edgeID in ipairs(graph.byPlot[id] or {}) do candidates[edgeID]=true end
        end
        Add(plot:GetIndex())
        for direction=0,5 do
            local neighbour=Map.GetAdjacentPlot(plot:GetX(),plot:GetY(),direction)
            if neighbour~=nil then Add(neighbour:GetIndex()) end
        end
        local mx,my=UIManager:GetMousePos();local hit,distance=nil,100
        for edgeID in pairs(candidates) do
            local edge=graph.edges[edgeID]
            if Known(edge) then
                local ax,ay=Point(edge.a):GetScreenOffset();local bx,by=Point(edge.b):GetScreenOffset()
                local dx,dy=bx-ax,by-ay;local length2=dx*dx+dy*dy
                if length2>0 then
                    local t=((mx-ax)*dx+(my-ay)*dy)/length2
                    if t>0.12 and t<0.88 then
                        local ex,ey=mx-(ax+dx*t),my-(ay+dy*t)
                        local d=ex*ex+ey*ey
                        if d<distance then hit,distance=edge,d end
                    end
                end
            end
        end
        if hit==nil then return end
        local owner=Map.GetPlotByIndex(hit.ownerPlot)
        local dk,wk=RN_RiverGraph.PropertyKeys(hit.slot)
        hit.depth_grade,hit.effective_width_dm=owner:GetProperty(dk),owner:GetProperty(wk)
        result.edgeID=hit.id
        if nameStatus[hit.id]==nil then
            nameStatus[hit.id]=RN_RiverGraph.NameForEdge(hit, RiverManager.EnumerateRivers(hit.ownerPlot))
        end
        result.name=nameStatus[hit.id]
        result.details={"河流","移动力消耗："..R.EdgeCost,"------------------"}
        local function Line(text) result.details[#result.details+1]=text end
        local metres=hit.depth_grade~=nil and R.DepthMetres(hit.depth_grade) or nil
        Line("水深等级："..(hit.depth_grade and ("D"..hit.depth_grade..(metres and ("（等级对应"..metres.."米）") or "（等级表缺失）")) or "缺失"))
        Line("有效航道宽度："..(hit.effective_width_dm and (R.Width(hit.effective_width_dm).."米") or "缺失"))
        local unit=UI.GetHeadSelectedUnit()
        local unitType=c.ShipSelected() and c.Get("S_UNIT_TYPE") or (unit and GameInfo.Units[unit:GetType()].UnitType or nil)
        if unitType~=nil then
            local row=R.Requirement(unitType)
            if row~=nil then
                Line("舰船最低水深等级：D"..row.DepthGrade)
                Line("舰船最低航宽："..R.Width(row.RequiredWidthDM).."米")
                local _,reason,deep,wide=R.Gate(hit,unitType)
                Line("水深条件："..(deep==nil and "无法判定" or (deep and "满足" or "不够深")))
                Line("航宽条件："..(wide==nil and "无法判定" or (wide and "满足" or "航道过窄")))
                Line("深宽判定："..reason)
            elseif unitType=="UNIT_GREAT_ADMIRAL" or unitType=="UNIT_HERO_SINBAD" then Line("舰船深宽条件：豁免") end
        end
    end
    LuaEvents.RN_E2_QueryNativePath.Add(QueryNativePath)
    LuaEvents.RN_E2_QueryRiverHover.Add(QueryRiverHover)
    function api.Shutdown()
        api.Clear()
        LuaEvents.RN_E2_QueryNativePath.Remove(QueryNativePath)
        LuaEvents.RN_E2_QueryRiverHover.Remove(QueryRiverHover)
    end
    return api
end
