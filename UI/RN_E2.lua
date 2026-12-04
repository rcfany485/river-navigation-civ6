include "InstanceManager"
include "RN_E2Rules"
include "RN_FleetState"
include "RN_RoutePreview"
include "RN_CombatInput"
local R, graph, world = RN_E2Rules, nil, nil
local F, shipID = RN_FleetState, 1
if not R.NavigationEnabled then return end
-- Read-only bridge for an AI city's real current strength. Gameplay checks
-- the returned identity/turn before using it, as for existing player strikes.
local function ReadCityAttack(owner,id)
    local city=Players[owner]:GetCities():FindID(id)
    if city==nil or city:GetID()~=id then return nil end
    local district=city:GetDistricts():GetDistrict(GameInfo.Districts["DISTRICT_CITY_CENTER"].Index,0)
    return {owner=owner,id=id,turn=Game.GetCurrentGameTurn(),x=city:GetX(),y=city:GetY(),
        district=district:GetID(),strength=district:GetAttackStrength()}
end
ExposedMembers.RN_CityAttack=ReadCityAttack
local connectionMouth,connectionSea = nil,nil
local vertexIM = InstanceManager:new("E2Vertex", "Anchor", Controls.Markers)
local shipIM = InstanceManager:new("E2Ship", "Anchor", Controls.Markers)
local vertices, shipMarkers = {}, {}
local shipSelected = false
local routeUI = nil
local combatUI = nil
local handoff = nil
local playerShoreFinishRequested = {}
local loadScreenClosed = false
local closed, InitializeMarkers = false, nil
local function ShipGet(id, key)
    local value = F.Get(id, key)
    if key == "MOUTH" or key == "S_VERTEX" then return RN_RiverGraph.VertexID(value) end
    return value
end
local function Get(key)
    if Game == nil then return nil end
    local value = ShipGet(shipID, key)
    if R.Ordinary then
        local phase=F.Get(shipID, "S_PHASE")
        if key=="INITIALIZED" then return Game:GetProperty("RN_ORDINARY_RIVER_DATA")~=nil end
        if not shipSelected and handoff==nil and phase~="EXIT" then
            local unit=UI.GetHeadSelectedUnit()
            local unitType=unit~=nil and GameInfo.Units[unit:GetType()].UnitType
            if unit~=nil and unit:GetOwner()==Game.GetLocalPlayer() and R.EntryType(unitType) then
                if key=="S_UNIT_TYPE" then return unitType end
                if key=="OWNER" then return unit:GetOwner() end
                if key=="SHIP_ID" then return unit:GetID() end
                if key=="SEA" then return Map.GetPlot(unit:GetX(),unit:GetY()):GetIndex() end
                if key=="S_PHASE" then return "SEA" end
                if key=="BASE_FORMATION" then return MilitaryFormationTypes.STANDARD_FORMATION end
            end
        end
        if key=="MOUTH" and connectionMouth~=nil then return connectionMouth end
        if key=="SEA" and connectionSea~=nil and phase=="RIVER" then return connectionSea end
    end
    return value
end
local function S(key) return Get("S_" .. key) end
local function Occupied(vertex)
    if not R.Ordinary then return false end
    local owner = Game.GetLocalPlayer()
    return F.Occupied(vertex, shipSelected and shipID or nil, function(id)
        return F.Get(id, "OWNER") == owner
            or R.RiverDetected(function(key) return ShipGet(id, key) end, graph, owner)
    end)
end
local function Request(action, actor, vertex, requestedShip)
    if closed or Game == nil or Get("INITIALIZED") ~= true then return end
    if handoff ~= nil and action ~= "finish"
        and not (action == "exit" and handoff.requested) then return false end
    local params = {OnStart = "RN_E2Request", Action = action, Actor = actor, Vertex = vertex,
        ShipID = requestedShip or shipID}
    if R.Ordinary then params.SeaPlot=Get("SEA") end
    if action == "exit" and world ~= nil and graph ~= nil then
        local px,py=world(graph.vertices[Get("MOUTH")])
        local sea=Map.GetPlotByIndex(Get("SEA"))
        local cx,cy=UI.GridToWorld(sea:GetX(),sea:GetY())
        local dx,dy=cx-px,cy-py
        params.ExitHeading=math.atan(dy/(dx==0 and 0.0000001 or dx))
        if dx<0 then params.ExitHeading=params.ExitHeading+math.pi end
        print("[RN EXIT BRIDGE] request heading="..params.ExitHeading)
    end
    if action == "enter" then
        local player=Get("OWNER")~=nil and Players[Get("OWNER")] or nil
        local unit = player~=nil and Get("SHIP_ID")~=nil and player:GetUnits():FindID(Get("SHIP_ID")) or nil
        if unit ~= nil then
            params.NativeUnitID, params.NativeLevel = unit:GetID(), unit:GetExperience():GetLevel()
        end
    end
    UI.RequestPlayerOperation(Game.GetLocalPlayer(), PlayerOperations.EXECUTE_SCRIPT,
        params)
end
local function CreateShipMarker(id)
    local shipMarker = shipIM:GetInstance()
    shipMarkers[id] = shipMarker
    local primary, secondary = UI.GetPlayerColors(ShipGet(id, "OWNER") or Game.GetLocalPlayer())
    shipMarker.FlagBase:SetColor(primary)
    shipMarker.HealthBarBG:SetColor(primary)
    shipMarker.Selected:SetColor(secondary)
    shipMarker.Selected:SetHide(not (shipSelected and shipID == id))
    shipMarker.UnitIcon:SetColor(secondary)
    shipMarker.Hit:RegisterCallback(Mouse.eLClick, function()
        if handoff ~= nil or combatUI.Busy() then return end
        local query={action="click",kind="RIVER",owner=ShipGet(id, "OWNER"),id=id,vertex=ShipGet(id, "S_VERTEX")}
        LuaEvents.RN_E2_CombatInput(query)
        if not query.handled and ShipGet(id, "OWNER")==Game.GetLocalPlayer() then LuaEvents.RN_E2_SelectRiverShip(id) end
    end)
    shipMarker.Hit:RegisterMouseEnterCallback(function()
        LuaEvents.RN_E2_CombatTargetHover("RIVER",ShipGet(id, "OWNER"),id,true)
    end)
    shipMarker.Hit:RegisterMouseExitCallback(function()
        LuaEvents.RN_E2_CombatTargetHover("RIVER",ShipGet(id, "OWNER"),id,false)
    end)
    shipMarker.Anchor:SetHide(true)
    return shipMarker
end
local function RenderShip(id)
    local function read(key) return ShipGet(id, key) end
    local function S(key) return read("S_" .. key) end
    local state = S("PHASE")
    local shipMarker = shipMarkers[id]
    if shipMarker == nil then
        if state ~= "RIVER" then return end
        shipMarker = CreateShipMarker(id)
    end
    if state=="RIVER" and S("UNIT_TYPE")=="UNIT_HERO_SINBAD"
        and read("OWNER")==Game.GetLocalPlayer() and ExposedMembers.RN_ReadRiverSinbad
        and ExposedMembers.RN_ReadRiverSinbad(read("OWNER"),read("SHIP_ID"))==0 then
        -- The stock hero can still be found for the rest of its expiration turn.
        shipMarker.Anchor:SetHide(true)
        local turn=Game.GetCurrentGameTurn()
        if Players[read("OWNER")]:IsTurnActive() and shipMarker.expiryRequestedTurn~=turn then
            shipMarker.expiryRequestedTurn=turn
            UI.RequestPlayerOperation(read("OWNER"),PlayerOperations.EXECUTE_SCRIPT,
                {OnStart="RN_E2Request",Action="sinbadExpired",ShipID=id})
        end
        return
    end
    shipMarker.Anchor:SetHide(state ~= "RIVER" or not R.RiverDetected(read,graph,Game.GetLocalPlayer()))
    if state == "RIVER" then
        local unitType=S("UNIT_TYPE")
        if shipMarker.unitType~=unitType then
            shipMarker.UnitIcon:SetIcon("ICON_"..unitType)
            shipMarker.unitType=unitType
        end
        if shipMarker.owner~=read("OWNER") then
            local primary,secondary=UI.GetPlayerColors(read("OWNER"))
            shipMarker.FlagBase:SetColor(primary);shipMarker.HealthBarBG:SetColor(primary)
            shipMarker.Selected:SetColor(secondary);shipMarker.UnitIcon:SetColor(secondary)
            shipMarker.owner=read("OWNER")
        end
        -- Native UnitFlagManager.UpdateHealth: same textures, percentage,
        -- full-health hiding and 0.8 / 0.4 colour boundaries. Read river state.
        local healthPercent = 0
        if S("MAX_DAMAGE") > 0 then
            healthPercent = math.max(math.min((S("MAX_DAMAGE")-S("DAMAGE"))/S("MAX_DAMAGE"),1),0)
        end
        shipMarker.HealthBarBG:SetHide(healthPercent >= 1)
        shipMarker.FlagBase:SetHide(healthPercent < 1)
        local colour = healthPercent >= 0.8 and "COLOR_STANDARD_GREEN_LT"
            or (healthPercent >= 0.4 and "COLOR_YELLOW" or "COLOR_RED")
        shipMarker.HealthBar:SetColor(UI.GetColorValue(colour))
        shipMarker.HealthBar:SetPercent(healthPercent)
        local x, y, z = world(graph.vertices[S("VERTEX")])
        shipMarker.Anchor:SetWorldPositionVal(x, y, z + 22)
        local shipName=Locale.Lookup(S("NAME"))
        local health="生命 "..(S("MAX_DAMAGE")-S("DAMAGE")).."/"..S("MAX_DAMAGE")
        if read("OWNER")~=Game.GetLocalPlayer() then
            shipMarker.Hit:SetToolTipString(shipName.."[NEWLINE]"..health)
            return
        end
        local vertex=graph.vertices[S("VERTEX")]
        local edge=graph.edges[vertex.edges[1]]
        local name=RN_RiverGraph.NameForEdge(edge,RiverManager.EnumerateRivers(edge.ownerPlot))
        shipMarker.Hit:SetToolTipString(shipName .. "[NEWLINE]" .. Locale.Lookup(name)
            .. "[NEWLINE]" .. health
            .. "；经验 " .. S("XP")
            .. "[NEWLINE]" .. R.RequirementText(unitType))
    end
end
local function Refresh()
    if closed or Game == nil or Game.GetLocalPlayer() < 0 then return end
    if Get("INITIALIZED") == true and graph == nil then InitializeMarkers() end
    local ready = Get("INITIALIZED") == true and graph ~= nil
    Controls.Markers:SetHide(not ready)
    if not ready then return end
    local playerVis = PlayersVisibility[Game.GetLocalPlayer()]
    for _, edge in pairs(graph.edges) do
        local plot = Map.GetPlotByIndex(edge.ownerPlot)
        local dk, wk = RN_RiverGraph.PropertyKeys(edge.slot)
        edge.depth_grade, edge.effective_width_dm = plot:GetProperty(dk), plot:GetProperty(wk)
    end
    for id, marker in pairs(vertices) do
        local revealed = false
        for _, plotID in ipairs(graph.vertices[id].plots) do if playerVis:IsRevealed(plotID) then revealed = true end end
        marker.Anchor:SetHide(not revealed)
    end
    for id = 1, F.Count() do RenderShip(id) end
    if routeUI ~= nil then routeUI.Refresh(true) end
    local owner=Game.GetLocalPlayer()
    for id=1,F.Count() do
        if ShipGet(id,"PENDING")~="PLAYER_SHORE" then playerShoreFinishRequested[id]=nil
        elseif loadScreenClosed and not ShipGet(id,"HALTED") and not playerShoreFinishRequested[id]
            and ShipGet(id,"P_SHORE_OWNER")==owner and Players[owner]:IsTurnActive() then
            local params={OnStart="RN_E2Request",Action="shoreFinish",ShipID=id}
            if ShipGet(id,"P_SHORE_KIND")=="CITY" then
                local city=Players[owner]:GetCities():FindID(ShipGet(id,"P_SHORE_ID"))
                if city~=nil then
                    local district=city:GetDistricts():GetDistrict(GameInfo.Districts["DISTRICT_CITY_CENTER"].Index,0)
                    params.CityOwner,params.CityID=city:GetOwner(),city:GetID()
                    params.CityTurn,params.CityStrength=Game.GetCurrentGameTurn(),district:GetAttackStrength()
                end
            end
            playerShoreFinishRequested[id]=true
            UI.RequestPlayerOperation(owner,PlayerOperations.EXECUTE_SCRIPT,params)
        end
    end
    if combatUI~=nil then combatUI.Published() end
end
InitializeMarkers = function()
    graph = RN_RiverGraph.Build(); world = RN_RiverGraph.WorldGeometry()
    for id, vertex in pairs(graph.vertices) do
        local marker = vertexIM:GetInstance(); local x, y, z = world(vertex)
        marker.Anchor:SetWorldPositionVal(x, y, z + 5)
        vertices[id] = marker
    end
    if routeUI ~= nil then routeUI.Bind() end
end
local function HandoffCleanup()
    if handoff~=nil and handoff.asset~=nil then
        AssetPreview.Destroy(handoff.asset)
        SimUnitSystem.RN_SetExitVisual(-1)
        print("[RN QUIET HANDOFF] destroyed own asset="..handoff.asset)
        handoff.asset=nil
    end
end
local function DenyExit(message)
    print("[RN EXIT INPUT] DENIED "..message)
    return false
end
local function StartHandoff(destination)
    if handoff~=nil or graph==nil or S("PHASE")~="RIVER" or Get("PENDING")~=nil
        or Get("HALTED")==true or not Players[Get("OWNER")]:IsTurnActive() then return false end
    local unitType=S("UNIT_TYPE")
    if SimUnitSystem.RN_SetExitVisual==nil or SimUnitSystem.RN_GetExitOpaqueSubmission==nil
        or not R.ExitTypeReady(SimUnitSystem,unitType) then
        return DenyExit("出河表现扩展未加载；船只状态和移动力未改变")
    end
    if R.Ordinary and (S("LEVEL") or 1)>1 and not ExposedMembers.RN_RiverLevelRestoreReady then
        return DenyExit("出河等级恢复扩展未加载；船只状态未改变")
    end
    if R.StoredPromotions(Get)==nil or S("FORMATION")~=Get("BASE_FORMATION")
        or type(S("XP"))~="number" or S("XP")<0 then
        return DenyExit("船只晋升、编队或经验记录无法恢复")
    end
    local vis=PlayersVisibility[Game.GetLocalPlayer()]
    if vis==nil then return DenyExit("当前玩家视野暂不可用") end
    local moves,sight=R.RiverMoveBudget(Get),S("SIGHT")
    local function ExitEdge(edge)
        if not R.KnownEdge(edge,vis) then return false end
        local border=R.RiverBorderBlock(edge,Get("OWNER"))
        if border~=nil then return false,border end
        return not Occupied(edge.a) and not Occupied(edge.b)
    end
    if destination~=nil and R.RiverCity(graph,destination,Get("OWNER")) then
        local plan=R.CityPlan(graph,destination,S("VERTEX"),unitType,moves,Get("OWNER"),ExitEdge)
        if plan==nil or not R.MovementSight(graph,plan,unitType,sight)
            or not R.ExitSeaAvailable(destination,Get("OWNER"),unitType,true) then return false end
        connectionMouth,connectionSea=plan.mouth,plan.sea
        -- A ship berthed in the city may have no visible model until selected.
        -- Complete its native placement without waiting for a water animation.
        Request("exit",nil,nil,shipID)
        return true
    end
    local plan,reason=R.MouthPlan(graph,R.Mouths(Get),Get("SEA"),S("VERTEX"),unitType,moves,true,ExitEdge)
    if plan==nil then
        return DenyExit(tostring(reason))
    end
    local sightOK,sightReason=R.MovementSight(graph,plan,unitType,sight)
    if not sightOK then return DenyExit(sightReason) end
    if R.Ordinary then connectionMouth,connectionSea=plan.mouth,plan.sea end
    local px,py,pz=world(graph.vertices[Get("MOUTH")])
    local sea=Map.GetPlotByIndex(Get("SEA"))
    if not R.ExitSeaAvailable(sea,Get("OWNER"),unitType) then
        return DenyExit("河口海格有占位或无法通行；船只状态未改变")
    end
    local cx,cy,cz=UI.GridToWorld(sea:GetX(),sea:GetY())
    local asset=R.ExitAsset(unitType)
    if unitType=="UNIT_GREAT_ADMIRAL" then
        local era=Players[Get("OWNER")]:GetEra()
        if era<GameInfo.Eras.ERA_RENAISSANCE.Index then asset="GreatAdmiral_Classical_Quadrireme"
        else asset="GreatAdmiral_Modern_Destroyer" end
    end
    local id=AssetPreview.Create(asset,px,py,pz)
    if id<0 then print("[RN QUIET HANDOFF] asset creation failed");return false end
    if SimUnitSystem.RN_SetExitVisual(id)~=1 then
        AssetPreview.Destroy(id)
        print("[RN QUIET HANDOFF] exact visual registration refused; no exit requested");return false
    end
    local dx,dy=cx-px,cy-py
    local heading=math.atan(dy/(dx==0 and 0.0000001 or dx))
    if dx<0 then heading=heading+math.pi end
    AssetPreview.SetInstanceScale(id,0.65)
    AssetPreview.SetInstanceOrientation(id,heading)
    AssetPreview.SetInstanceAnimation(id,"ANY","RUN")
    handoff={asset=id,time=0,px=px,py=py,pz=pz,cx=cx,cy=cy,cz=cz,
        owner=Get("OWNER"),seaX=sea:GetX(),seaY=sea:GetY(),oldID=Get("SHIP_ID"),shipID=shipID,
        unitIndex=GameInfo.Units[unitType].Index,
        retainsHero=unitType=="UNIT_HERO_SINBAD",
        retainsCarrier=S("RETAINED_CARRIER")==true}
    print("[RN QUIET HANDOFF] start asset="..id.." heading="..heading.." moves="..S("MOVES")
        .." attacks="..S("ATTACKS").." damage="..S("DAMAGE").." xp="..S("XP"))
    Refresh()
    return true
end
local function HandoffAdded(owner,id,x,y)
    local h=handoff
    if h==nil or not h.requested or owner~=h.owner
        or x~=h.seaX or y~=h.seaY then return end
    if (h.retainsHero or h.retainsCarrier)~=(id==h.oldID) then return end
    local unit=Players[owner]:GetUnits():FindID(id)
    if unit==nil or unit:GetType()~=h.unitIndex then return end
    h.newID=id
end
local retireRequested={}
local function RetireTick(dt)
    if not loadScreenClosed then return end
    local owner=Game.GetLocalPlayer()
    local player=Players[owner]
    if not player or not player:IsTurnActive() then return end
    for id,done in pairs(retireRequested) do
        local native=ShipGet(id,"RETIRE_NATIVE")
        if ShipGet(id,"PENDING")=="RETIRE" and type(done)=="number" and native~=nil then
            local unit=player:GetUnits():FindID(native)
            if unit and unit:GetID()==native then
                retireRequested[id]=done+dt
                if done<0.30 then return end
                retireRequested[id]=true
                local command=GameInfo.UnitCommands.UNITCOMMAND_ACTIVATE_GREAT_PERSON.Hash
                local allowed=UnitManager.CanStartCommand(unit,command,false,true)
                print("[RN ADMIRAL RETIRE UI] native="..native.." allowed="..tostring(allowed)
                    .." command="..command.." moves="..unit:GetMovesRemaining())
                if allowed then UnitManager.RequestCommand(unit,command)
                else Request("retireCancel",nil,nil,id) end
            end
        elseif done==true and ShipGet(id,"PENDING")~="RETIRE" then
            retireRequested[id]=nil
        end
    end
end

local function BeginRetire()
    if handoff or combatUI.Busy() or Get("PENDING")~=nil then return end
    routeUI.Cancel()
    retireRequested[shipID]=0
    Request("retire")
end
local function QueryRetire(result)
    if not graph or S("UNIT_TYPE")~="UNIT_GREAT_ADMIRAL" or S("PHASE")~="RIVER" then return end
    local individual=S("ADMIRAL")
    local person=individual and GameInfo.GreatPersonIndividuals[individual]
    result.plot=R.AdmiralRetirementPlot(Get("OWNER"),graph,graph.vertices[S("VERTEX")],person,R.Mouths(Get))
end
local function DeleteRiverShip(id)
    if ShipGet(id,"S_PHASE")~="RIVER" or ShipGet(id,"OWNER")~=Game.GetLocalPlayer() then return end
    if shipSelected and id==shipID then CancelMode() end
    Request("delete",nil,nil,id)
end

local function HandoffTick(dt)
    local h=handoff
    if h==nil then return end
    h.time=h.time+dt
    if not h.requested then
        local t=math.max(0,math.min(1,h.time))
        AssetPreview.SetInstancePosition(h.asset,h.px+(h.cx-h.px)*t,h.py+(h.cy-h.py)*t,h.pz+(h.cz-h.pz)*t)
        if t==1 then
            h.requested=true
            print("[RN QUIET HANDOFF] at C; requesting original Exit at elapsed="..h.time)
            Request("exit",nil,nil,h.shipID)
        end
    elseif h.newID~=nil and (SimUnitSystem.RN_GetExitOpaqueSubmission(h.owner,h.newID)==1
        or (h.retainsCarrier and h.carrierModelReadyAt and h.time>=h.carrierModelReadyAt+0.20)) then
        HandoffCleanup()
        print("[RN QUIET HANDOFF] native model handoff completed elapsed="..h.time)
        handoff=nil
        Refresh()
    elseif S("PHASE")=="RIVER" and Get("MESSAGE")~=nil and string.find(Get("MESSAGE"),"DENIED",1,true) then
        HandoffCleanup();handoff=nil
        print("[RN QUIET HANDOFF] core refused Exit; no gameplay fallback performed")
    end
end
local function HandoffSimPosition(owner,id,_,_,_,visible,complete)
    local h=handoff
    if h==nil or not h.requested or owner~=h.owner or id~=h.newID then return end
    if visible and complete and h.retainsCarrier and not h.carrierModelReadyAt then
        -- Retained carriers publish the completed visible position without
        -- the opaque-pass marker seen on newly restored surface ships.
        h.carrierModelReadyAt=h.time
    end
end
Events.UnitAddedToMap.Add(HandoffAdded)
Events.UnitSimPositionChanged.Add(HandoffSimPosition)
local function RetireSinbadActor(owner,id)
    if SimUnitSystem.RN_RetireSinbadActor then SimUnitSystem.RN_RetireSinbadActor(owner,id) end
end
Events.UnitRemovedFromMap.Add(RetireSinbadActor)

local function OnRiverSelectionChanged(selected, id)
    if selected and id ~= nil and id ~= shipID then
        shipID = id
        connectionMouth,connectionSea = nil,nil
        if routeUI ~= nil then routeUI.Clear() end
    end
    shipSelected = selected == true
    for markerID, marker in pairs(shipMarkers) do
        marker.Selected:SetHide(not (shipSelected and shipID == markerID))
    end
    if not shipSelected and combatUI~=nil and combatUI.Active() then combatUI.Cancel() end
end
local function OnInit()
    ContextPtr:SetHide(false)
    Refresh()
end
local function OnViewLoaded()
    ContextPtr:SetHide(false)
    -- A cold load can create markers while GridToWorld still returns zero.
    -- Refresh the display geometry once the map view is actually loaded.
    if graph ~= nil then
        world = RN_RiverGraph.WorldGeometry()
        for id, marker in pairs(vertices) do
            local x, y, z = world(graph.vertices[id])
            marker.Anchor:SetWorldPositionVal(x, y, z + 5)
        end
    end
    Refresh()
end
local function OnLoadScreenClosed()
    -- The additional UI must finish attaching before its context is moved.
    -- OnInit reparenting did not survive a full cold load.
    local worldLayer = ContextPtr:LookUpControl("/InGame/WorldViewControls")
    ContextPtr:ChangeParent(worldLayer)
    loadScreenClosed = true
    Refresh()
end
local function OnShutdown()
    if ExposedMembers.RN_CityAttack==ReadCityAttack then ExposedMembers.RN_CityAttack=nil end
    if combatUI~=nil then combatUI.Shutdown() end
    HandoffCleanup();Events.UnitAddedToMap.Remove(HandoffAdded);Events.UnitSimPositionChanged.Remove(HandoffSimPosition)
    Events.UnitRemovedFromMap.Remove(RetireSinbadActor)
    if routeUI ~= nil then routeUI.Shutdown() end
    ContextPtr:ClearUpdate()
    closed = true
    Events.LoadGameViewStateDone.Remove(OnViewLoaded)
    Events.LoadScreenClose.Remove(OnLoadScreenClosed)
    Events.GameCoreEventPublishComplete.Remove(Refresh)
    Events.LocalPlayerTurnBegin.Remove(Refresh)
    LuaEvents.RN_E2_RiverSelectionChanged.Remove(OnRiverSelectionChanged)
    LuaEvents.RN_E2_BeginRiverMove.Remove(BeginRiverMove)
    LuaEvents.RN_E2_CancelMode.Remove(CancelMode)
    LuaEvents.RN_E2_QueryRiverSelection.Remove(QueryRiverSelection)
    LuaEvents.RN_E2_QueryRiverLocation.Remove(QueryRiverLocation)
    LuaEvents.RN_E2_SkipRiverShip.Remove(SkipRiverShip)
    LuaEvents.RN_E2_DeleteRiverShip.Remove(DeleteRiverShip)
    LuaEvents.RN_E2_BeginRetire.Remove(BeginRetire)
    LuaEvents.RN_E2_QueryRetire.Remove(QueryRetire)
end
routeUI = RN_RoutePreview.Create({Get=Get, Request=Request, ShipGet=ShipGet, Occupied=Occupied,
    ShipID=function() return shipID end, FindEntered=F.FindEntered,
    SetConnection=function(mouth,sea) if R.Ordinary then connectionMouth,connectionSea=mouth,sea end end,
    BeginExit=StartHandoff, ExitBusy=function() return handoff~=nil end,
    CombatActive=function() return combatUI~=nil and combatUI.Active() end,
    CancelCombat=function() if combatUI~=nil and combatUI.Active() then combatUI.Cancel() end end,
    Graph=function() return graph end, Vertices=function() return vertices end,
    ShipSelected=function() return shipSelected end})
combatUI=RN_CombatInput.Create({Get=Get,ShipGet=ShipGet,ShipID=function() return shipID end,Graph=function() return graph end,
    Vertices=function() return vertices end,World=function() return world end,
    Route=function() return routeUI end,Selected=function() return shipSelected end,
    ExitBusy=function() return handoff~=nil end})
function BeginRiverMove() routeUI.BeginRiverMove() end
function CancelMode()
    if combatUI.Busy() or handoff~=nil then return end
    if combatUI.Active() then combatUI.Cancel() end
    routeUI.CancelMode()
end
function QueryRiverSelection(query)
    query.selected=shipSelected
    query.busy=handoff~=nil or (combatUI~=nil and combatUI.Busy())
end
function QueryRiverLocation(query)
    local id = query.shipID or shipID
    if graph==nil or ShipGet(id,"S_PHASE")~="RIVER" then return end
    local vertex=graph.vertices[ShipGet(id,"S_VERTEX")]
    if vertex==nil then return end
    local edge=graph.edges[vertex.edges[1]]
    query.name=RN_RiverGraph.NameForEdge(edge,RiverManager.EnumerateRivers(edge.ownerPlot))
    local plot=Map.GetPlotByIndex(vertex.plots[1])
    query.x,query.y=plot:GetX(),plot:GetY()
end
function SkipRiverShip()
    CancelMode();Request("skip")
end
LuaEvents.RN_E2_BeginRiverMove.Add(BeginRiverMove)
LuaEvents.RN_E2_CancelMode.Add(CancelMode)
LuaEvents.RN_E2_QueryRiverSelection.Add(QueryRiverSelection)
LuaEvents.RN_E2_QueryRiverLocation.Add(QueryRiverLocation)
LuaEvents.RN_E2_SkipRiverShip.Add(SkipRiverShip)
LuaEvents.RN_E2_DeleteRiverShip.Add(DeleteRiverShip)
LuaEvents.RN_E2_BeginRetire.Add(BeginRetire)
LuaEvents.RN_E2_QueryRetire.Add(QueryRetire)
ContextPtr:SetUpdate(function(dt) routeUI.Tick(dt);HandoffTick(dt);combatUI.Tick(dt);RetireTick(dt) end)
ContextPtr:SetInputHandler(function(input)
    if (shipSelected or combatUI.Active()) and input:GetMessageType()==KeyEvents.KeyUp and input:GetKey()==Keys.VK_ESCAPE then
        if combatUI.Active() or UI.GetInterfaceMode()==InterfaceModeTypes.MOVE_TO then CancelMode()
        else routeUI.Cancel() end
        return true
    end
    if (shipSelected or combatUI.Active()) and input:GetMessageType()==MouseEvents.RButtonUp
        and (combatUI.Active() or UI.GetInterfaceMode()==InterfaceModeTypes.MOVE_TO) then
        CancelMode();return true
    end
    return false
end,true)
ContextPtr:SetInitHandler(OnInit)
ContextPtr:SetShutdown(OnShutdown)
Events.LoadGameViewStateDone.Add(OnViewLoaded)
Events.LoadScreenClose.Add(OnLoadScreenClosed)
Events.GameCoreEventPublishComplete.Add(Refresh)
Events.LocalPlayerTurnBegin.Add(Refresh)
LuaEvents.RN_E2_RiverSelectionChanged.Add(OnRiverSelectionChanged)
