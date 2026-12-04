-- River and shore combat targeting through the shared evaluation.
include "InstanceManager"
RN_CombatInput={}
function RN_CombatInput.Create(c)
    print("[RN PLAYER UI] shoreline-input-r3")
    local R=RN_E2Rules
    local layer=UILens.CreateLensLayerHash("Attack_Range")
    local marks=InstanceManager:new("CombatTarget","Anchor",Controls.CombatMarkers)
    local choices=InstanceManager:new("CombatChoice","Button",Controls.CombatChoiceStack)
    local active,pending,flag,choosing=false,nil,nil,false
    local actor=nil
    local raiding=false
    local riverHovered=nil
    local elapsed=0
    local api={}
    local function ShoreEvaluation(kind,owner,id,ship)
        if kind=="AIR" then return R.ReadRiverAirAttack(function(key) return c.ShipGet(ship,key) end,c.Graph(),owner,id) end
        local source,target=R.ReadShoreAttack(function(key) return c.ShipGet(ship,key) end,c.Graph(),kind,owner,id,
            function(district) return district:GetAttackStrength() end)
        return R.EvaluateShoreAttack(source,target)
    end
    local function AttackMode()
        if actor~=nil and actor.kind=="CITY" then return InterfaceModeTypes.CITY_RANGE_ATTACK end
        if actor~=nil and actor.kind=="AIR" then return InterfaceModeTypes.AIR_ATTACK end
        return InterfaceModeTypes.RANGE_ATTACK
    end
    local function ShoreTargets(source)
        if not source.sea then return {c.ShipID()} end
        local targets={}
        for id=1,RN_FleetState.Count() do
            if c.ShipGet(id,"OWNER")~=source.owner and c.ShipGet(id,"S_PHASE")=="RIVER" then
                targets[#targets+1]=id
            end
        end
        return targets
    end
    local function RiverTarget(id)
        return {kind="RIVER",owner=c.ShipGet(id,"OWNER"),id=id,vertex=c.ShipGet(id,"S_VERTEX")}
    end
    local function OverRiver()
        if c.Graph()==nil then return nil end
        for _,id in ipairs(ShoreTargets(actor)) do
            local function read(key) return c.ShipGet(id,key) end
            if R.RiverDetected(read,c.Graph(),actor.owner) then
                if riverHovered==id then return RiverTarget(id) end
                local point=c.Vertices()[read("S_VERTEX")]
                if point~=nil and UIManager:GetMouseOverWorld() then
                    local x,y=point.Anchor:GetScreenOffset();local mx,my=UIManager:GetMousePos()
                    if (mx-x)^2+(my-y)^2<=12^2 then return RiverTarget(id) end
                end
            end
        end
    end
    local function Evaluate(target)
        if actor~=nil then return ShoreEvaluation(actor.kind,actor.owner,actor.id,target.id) end
        local source,state=R.ReadRiverAttack(c.Get,c.Graph(),target.kind,target.owner,target.id,target.vertex)
        return R.EvaluateRiverAttack(source,state)
    end
    local function Pick(plotID)
        local result={}
        local plot=plotID and Map.GetPlotByIndex(plotID) or nil
        local vis=PlayersVisibility[Game.GetLocalPlayer()]
        if plot==nil or not vis:IsVisible(plotID) then return result end
        local city=CityManager.GetCityAt(plot:GetX(),plot:GetY())
        if city~=nil and city:GetOwner()~=Game.GetLocalPlayer() then
            result[#result+1]={kind="CITY",owner=city:GetOwner(),id=city:GetID()}
        end
        for _,unit in ipairs(Units.GetUnitsInPlot(plot:GetX(),plot:GetY())) do
            if unit:GetOwner()~=Game.GetLocalPlayer() and R.RiverUnitTargetVisible(unit,Game.GetLocalPlayer(),c.Graph()) then
                result[#result+1]={kind="UNIT",owner=unit:GetOwner(),id=unit:GetID()}
            end
        end
        return result
    end
    local function Preview(target)
        if target==nil then Controls.CombatPreview:SetHide(true);return end
        local e=Evaluate(target)
        if not e.target.exists or not e.target.visible then Controls.CombatPreview:SetHide(true);return end
        local t=e.target
        Controls.CombatPreview:SetHide(false)
        Controls.CombatTitle:SetText(Locale.Lookup(t.name))
        local text="生命："..t.health
        if t.kind=="CITY" then text=text.."[NEWLINE]城防："..t.walls end
        if e.allowed then
            if actor~=nil and actor.kind=="AIR" then
                text=text.."[NEWLINE]空袭后飞机攻击余次："..e.attacksAfter
                if e.promotion>=0 then text=text.."[NEWLINE]"..Locale.Lookup("LOC_PROMOTION_PROXIMITY_FUSES_NAME") end
            elseif e.retreat then
                text=text.."[NEWLINE]统帅将撤回其首都"
                    .."[NEWLINE]攻击后：移动0，攻击余次"..e.attacksAfter
            elseif e.melee then
                text=text.."[NEWLINE]预计伤害："..e.minimum.."–"..e.maximum
                    .."[NEWLINE]预计反伤："..e.recoilMinimum.."–"..e.recoilMaximum
                    .."[NEWLINE]攻击后：移动0，攻击余次"..e.attacksAfter
            elseif not e.cityMelee then
                text=text.."[NEWLINE]预计伤害："..e.minimum.."–"..e.maximum
                    ..(actor~=nil and actor.kind=="CITY" and "[NEWLINE]攻击后：城防射击余次0"
                        or "[NEWLINE]攻击后：移动"..e.movesAfter.."，攻击余次"..e.attacksAfter)
                    .."[NEWLINE]远程射击无即时反击"
            end
        else text=text.."[NEWLINE]"..e.reason end
        Controls.CombatDetails:SetText(text.."[NEWLINE]左键确认，右键／Esc退出模式")
    end
    function api.Active() return active end
    function api.Busy() return pending~=nil end
    function api.Cancel()
        local wasActive=active
        local mode=AttackMode()
        active,choosing=false,false
        raiding=false
        actor=nil
        marks:ResetInstances();choices:ResetInstances()
        Controls.CombatPreview:SetHide(true);Controls.CombatChoices:SetHide(true)
        UILens.ClearLayerHexes(layer)
        if wasActive and UI.GetInterfaceMode()==mode then
            UI.SetInterfaceMode(InterfaceModeTypes.SELECTION)
        end
        c.Route().Refresh(true)
    end
    function api.RefreshTargets()
        marks:ResetInstances()
        if not active or c.Graph()==nil then return end
        if raiding then
            local vertex=c.Graph().vertices[c.Get("S_VERTEX")]
            local owner=Game.GetLocalPlayer()
            local targets={}
            for _,id in ipairs(vertex and vertex.plots or {}) do
                if R.CorsairRaidPlot(owner,vertex,id) then targets[#targets+1]=id end
            end
            UILens.SetLayerHexesArea(layer,owner,targets,{})
            UILens.ToggleLayerOn(layer)
            return
        end
        if actor~=nil then
            for _,id in ipairs(ShoreTargets(actor)) do
                local target=RiverTarget(id)
                if Evaluate(target).allowed then
                    local marker=marks:GetInstance()
                    local x,y,z=c.World()(c.Graph().vertices[target.vertex])
                    marker.Anchor:SetWorldPositionVal(x,y,z+25)
                    marker.Icon:SetIcon(actor.kind=="AIR" and "ICON_UNITOPERATION_AIR_ATTACK" or "ICON_UNITOPERATION_RANGE_ATTACK")
                    marker.Icon:SetColor(UI.GetColorValue("COLOR_RED"))
                end
            end
            return
        end
        local vertex=c.Graph().vertices[c.Get("S_VERTEX")]
        if vertex==nil then return end
        local visible,vis={},PlayersVisibility[Game.GetLocalPlayer()]
        local ranged=c.Get("S_RANGE")>0
        local cityMelee=ExposedMembers.RN_CityMeleeReady and R.RiverCityMeleeType(c.Get("S_UNIT_TYPE"))
        local plots=ranged and R.RiverCoverage(vertex,c.Get("S_RANGE")) or cityMelee and R.RiverCoverage(vertex,1) or {}
        for id in pairs(plots) do
            if ranged and vis:IsRevealed(id) then visible[#visible+1]=id end
            for _,target in ipairs(Pick(id)) do
                local e=Evaluate(target)
                if e.allowed then
                    local marker=marks:GetInstance()
                    local x,y,z=UI.GridToWorld(e.target.x,e.target.y)
                    marker.Anchor:SetWorldPositionVal(x,y,z+22)
                    marker.Icon:SetIcon("ICON_UNITOPERATION_RANGE_ATTACK")
                    marker.Icon:SetColor(UI.GetColorValue("COLOR_RED"))
                end
            end
        end
        if R.Ordinary then
            for id=1,RN_FleetState.Count() do
                if c.ShipGet(id,"OWNER")~=Game.GetLocalPlayer() and c.ShipGet(id,"S_PHASE")=="RIVER" then
                    local target=RiverTarget(id)
                    if Evaluate(target).allowed then
                        local marker=marks:GetInstance()
                        local x,y,z=c.World()(c.Graph().vertices[target.vertex])
                        marker.Anchor:SetWorldPositionVal(x,y,z+25)
                        marker.Icon:SetIcon("ICON_UNITOPERATION_RANGE_ATTACK")
                        marker.Icon:SetColor(UI.GetColorValue("COLOR_RED"))
                    end
                end
            end
        end
        UILens.SetLayerHexesArea(layer,Game.GetLocalPlayer(),visible,{})
        UILens.ToggleLayerOn(layer)
    end
    function api.Begin()
        if not c.Selected() or c.Get("S_PHASE")~="RIVER" then return end
        if pending~=nil or c.Get("PENDING")~=nil or c.ExitBusy() then return end
        if not Players[Game.GetLocalPlayer()]:IsTurnActive() then return end
        raiding=false
        c.Route().Clear();actor=nil;active,choosing=true,false
        UI.SetInterfaceMode(InterfaceModeTypes.RANGE_ATTACK)
        c.Route().Refresh(true);api.RefreshTargets()
    end
    local function BeginRaid()
        if raiding then api.Cancel();return end
        local owner=Game.GetLocalPlayer()
        if not c.Selected() or not R.RaiderCanRaid(c.Get) or not ExposedMembers.RN_CorsairRaidReady
            or pending~=nil or c.Get("PENDING")~=nil or c.ExitBusy()
            or not Players[owner]:IsTurnActive() then return end
        c.Route().Clear();actor=nil;raiding=true;active,choosing=true,false
        Controls.CombatChoices:SetHide(true);Controls.CombatPreview:SetHide(true)
        UI.SetInterfaceMode(InterfaceModeTypes.RANGE_ATTACK)
        c.Route().Refresh(true);api.RefreshTargets()
    end
    local function BeginShore(query)
        if pending~=nil then return end
        if c.Graph()==nil or query.owner~=Game.GetLocalPlayer() then return end
        local e=ShoreEvaluation(query.kind,query.owner,query.id,query.ship or c.ShipID())
        if not e.allowed then return end
        raiding=false
        actor={kind=query.kind,owner=query.owner,id=query.id,sea=query.kind=="AIR" or e.source.sea}
        active,choosing=true,false;c.Route().Clear()
        UI.SetInterfaceMode(AttackMode());c.Route().Refresh(true);api.RefreshTargets()
    end
    local function Confirm(target)
        if pending~=nil then return end
        local e=Evaluate(target)
        Preview(target)
        if not e.allowed then return end
        local ship=actor~=nil and target.id or c.ShipID()
        local serial=(c.ShipGet(ship,"COMBAT_ACK") or 0)+1
        pending={serial=serial,ship=ship}
        Controls.CombatChoices:SetHide(true);choosing=false
        print("[RN PLAYER INPUT] combat serial="..serial.." target="..target.kind..":"..target.owner..":"..target.id)
        local action=actor==nil and "combat" or actor.kind=="AIR" and "airCombat" or "shoreCombat"
        local params={OnStart="RN_E2Request",Action=action,Serial=serial,
            SourceKind=actor~=nil and actor.kind or "RIVER",SourceOwner=Game.GetLocalPlayer(),
            ShipID=ship,SourceID=actor~=nil and actor.id or ship,SourceVertex=c.ShipGet(ship,"S_VERTEX"),
            TargetKind=target.kind,TargetOwner=target.owner,TargetID=target.id,TargetVertex=target.vertex}
        UI.RequestPlayerOperation(Game.GetLocalPlayer(),PlayerOperations.EXECUTE_SCRIPT,params)
    end
    local function Click(query)
        if not active then return end
        if raiding then
            query.handled=true
            if pending~=nil or query.kind~=nil then return end
            local owner,ship=Game.GetLocalPlayer(),c.ShipID()
            local plot=R.CorsairRaidPlot(owner,c.Graph().vertices[c.Get("S_VERTEX")],query.plot)
            if plot==nil then return end
            local serial=(c.ShipGet(ship,"COMBAT_ACK") or 0)+1
            pending={serial=serial,ship=ship}
            UI.RequestPlayerOperation(owner,PlayerOperations.EXECUTE_SCRIPT,
                {OnStart="RN_E2Request",Action="coastalRaid",ShipID=ship,Serial=serial,Actor=plot:GetIndex()})
            return
        end
        if actor~=nil then
            if pending~=nil then query.handled=true;return end
            local target
            if query.kind=="RIVER" then
                for _,id in ipairs(ShoreTargets(actor)) do
                    if id==query.id then target=RiverTarget(id);break end
                end
            elseif query.kind==nil then target=OverRiver() end
            if target~=nil then
                query.handled=true
                if target.owner~=Game.GetLocalPlayer() then Confirm(target) end
            end
            return
        end
        if query.owner==Game.GetLocalPlayer() then api.Cancel();return end
        query.handled=true
        if pending~=nil then return end
        local targets
        if query.kind=="RIVER" then targets={RiverTarget(query.id)}
        elseif query.kind~=nil then targets={{kind=query.kind,owner=query.owner,id=query.id}}
        elseif flag~=nil then targets={flag}
        else targets=Pick(query.plot or UI.GetCursorPlotID()) end
        if #targets==0 then return end
        if #targets==1 then Confirm(targets[1]);return end
        -- The map cell is ambiguous; each row binds one actual object.
        choosing=true;choices:ResetInstances();Controls.CombatChoices:SetHide(false)
        for _,target in ipairs(targets) do
            local entry=choices:GetInstance()
            local e=Evaluate(target)
            entry.Button:SetText((target.kind=="CITY" and "城市：" or "单位：")..Locale.Lookup(e.target.name))
            entry.Button:RegisterCallback(Mouse.eMouseEnter,function() Preview(target) end)
            entry.Button:RegisterCallback(Mouse.eLClick,function() Confirm(target) end)
        end
        Controls.CombatChoiceStack:CalculateSize()
    end
    local function Hover(kind,owner,id,entered)
        if kind=="RIVER" then
            if entered then riverHovered=id elseif riverHovered==id then riverHovered=nil end
            if active then
                if actor~=nil then Preview(OverRiver())
                else Preview(riverHovered~=nil and owner~=Game.GetLocalPlayer() and RiverTarget(riverHovered) or nil) end
            end
            return
        end
        if actor~=nil then return end
        if entered then flag={kind=kind,owner=owner,id=id};if active then Preview(flag) end
        elseif flag~=nil and flag.kind==kind and flag.owner==owner and flag.id==id then flag=nil end
    end
    local function UnitEnter(owner,id) Hover("UNIT",owner,id,true) end
    local function UnitExit(owner,id) Hover("UNIT",owner,id,false) end
    local function CitySelected(owner,id,x,y,z,selected)
        -- CityPanel cancels CITY_RANGE_ATTACK when its native target scan is
        -- empty. Its selection event arrives after the strike-button callback.
        if not selected or not active or actor==nil or actor.kind~="CITY"
            or actor.owner~=owner or actor.id~=id then return end
        if UI.GetInterfaceMode()==InterfaceModeTypes.SELECTION
            and ShoreEvaluation("CITY",owner,id,c.ShipID()).allowed then
            UI.SetInterfaceMode(InterfaceModeTypes.CITY_RANGE_ATTACK)
        end
    end
    local function Query(query)
        if query.action=="cancel" and active then query.handled=true;api.Cancel()
        elseif query.action=="click" then Click(query)
        elseif query.action=="state" then
            query.active=active;query.busy=pending~=nil;query.sourceKind=actor~=nil and actor.kind or "RIVER"
        elseif query.action=="shoreOption" and c.Graph()~=nil then
            local player=Players[query.owner]
            if player==nil or query.owner~=Game.GetLocalPlayer() then return end
            local unit=query.kind=="UNIT" and player:GetUnits():FindID(query.id) or nil
            query.sea=unit~=nil and R.SeaCombatUnit(unit)
            if R.Aircraft(unit) then query.kind,query.sea="AIR",true end
            if query.kind=="UNIT" and (unit==nil
                or (not query.sea and GameInfo.Units[unit:GetType()].UnitType~="UNIT_CROSSBOWMAN")) then return end
            for _,id in ipairs(ShoreTargets(query)) do
                local e=ShoreEvaluation(query.kind,query.owner,query.id,id)
                query.reason=e.reason
                if e.allowed then query.allowed=true;query.ship=id;break end
            end
        elseif query.action=="riverTarget" then query.over=active and actor~=nil and OverRiver()~=nil end
    end
    function api.Published()
        if pending~=nil and c.ShipGet(pending.ship,"COMBAT_ACK")==pending.serial then
            local ok=c.ShipGet(pending.ship,"COMBAT_OK")==true
            pending=nil
            if ok then api.Cancel() end
        end
        if active then api.RefreshTargets() end
    end
    function api.Tick(dt)
        if not active then return end
        local selected=nil
        if actor~=nil then
            if actor.kind=="CITY" then selected=UI.GetHeadSelectedCity() else selected=UI.GetHeadSelectedUnit() end
        end
        local same=actor~=nil and selected~=nil and selected:GetOwner()==actor.owner and selected:GetID()==actor.id
        if (actor==nil and (not c.Selected() or c.Get("S_PHASE")~="RIVER")) or (actor~=nil and not same)
            or UI.GetInterfaceMode()~=AttackMode() or not Players[Game.GetLocalPlayer()]:IsTurnActive() then api.Cancel();return end
        if raiding then return end
        elapsed=elapsed+dt;if elapsed<0.08 then return end;elapsed=0
        if pending~=nil or choosing then return end
        if actor~=nil then Preview(OverRiver());return end
        if riverHovered~=nil and c.ShipGet(riverHovered,"OWNER")~=Game.GetLocalPlayer() then
            Preview(RiverTarget(riverHovered));return
        end
        if flag~=nil then Preview(flag);return end
        if not UIManager:GetMouseOverWorld() then Controls.CombatPreview:SetHide(true);return end
        local plot=UI.GetCursorPlotID()
        local targets=Pick(plot)
        if #targets==1 then Preview(targets[1])
        elseif #targets>1 then
            Controls.CombatPreview:SetHide(false);Controls.CombatTitle:SetText("此格有多个目标")
            Controls.CombatDetails:SetText("点城市旗标或单位旗标选择具体对象；点格内可展开目标列表")
        else Controls.CombatPreview:SetHide(true) end
    end
    LuaEvents.RN_E2_BeginAttack.Add(api.Begin)
    LuaEvents.RN_E2_BeginShoreAttack.Add(BeginShore)
    LuaEvents.RN_E2_BeginCoastalRaid.Add(BeginRaid)
    LuaEvents.RN_E2_CombatInput.Add(Query)
    LuaEvents.RN_E2_CombatTargetHover.Add(Hover)
    LuaEvents.UnitFlagManager_PointerEntered.Add(UnitEnter)
    LuaEvents.UnitFlagManager_PointerExited.Add(UnitExit)
    Events.CitySelectionChanged.Add(CitySelected)
    function api.Shutdown()
        api.Cancel()
        LuaEvents.RN_E2_BeginAttack.Remove(api.Begin)
        LuaEvents.RN_E2_BeginShoreAttack.Remove(BeginShore)
        LuaEvents.RN_E2_BeginCoastalRaid.Remove(BeginRaid)
        LuaEvents.RN_E2_CombatInput.Remove(Query)
        LuaEvents.RN_E2_CombatTargetHover.Remove(Hover)
        LuaEvents.UnitFlagManager_PointerEntered.Remove(UnitEnter)
        LuaEvents.UnitFlagManager_PointerExited.Remove(UnitExit)
        Events.CitySelectionChanged.Remove(CitySelected)
    end
    return api
end
