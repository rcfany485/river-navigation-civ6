include "RN_E2Rules"
include "RN_FleetState"
local R, graph = RN_E2Rules, nil
local F, shipID = RN_FleetState, 1
if not R.NavigationEnabled then return end
ExposedMembers.RN_CorsairRaidReady=UnitManager.RN_CoastalRaidRiver~=nil
ExposedMembers.RN_SeaDogCaptureReady=UnitManager.RN_CaptureSeaUnitFromRiver~=nil
ExposedMembers.RN_RiverPrizeReady=UnitManager.RN_RollRiverPrize~=nil
ExposedMembers.RN_RiverAirReady=UnitManager.RN_ResolveRiverAirCombat~=nil
ExposedMembers.RN_RiverLevelRestoreReady=UnitManager.RN_RestoreRiverShipWithLevel~=nil
ExposedMembers.RN_CityMeleeReady=UnitManager.RN_ResolveRiverCityMelee~=nil
    and UnitManager.RN_GetUnitLevel~=nil and UnitManager.RN_BerthRiverCityMeleeWinner~=nil
ExposedMembers.RN_CityMeleeProgressReady=UnitManager.RN_PrepareRiverCityMeleeShip~=nil
ExposedMembers.RN_CorsairDetectorSight=nil
if UnitManager.RN_CompareUnitSight then
    ExposedMembers.RN_CorsairDetectorSight=function(owner,id)
        local unit=Players[owner]:GetUnits():FindID(id)
        if unit==nil or unit:GetID()~=id or unit:GetAbility():GetAbilityCount("ABILITY_SEE_HIDDEN")<=0 then return nil end
        local sight=UnitManager.RN_CompareUnitSight(owner,id,unit:GetX(),unit:GetY())
        return sight and sight:match(" actual=(.-) query=")
    end
end
ExposedMembers.RN_SightQuery=nil
ExposedMembers.RN_RiverAttackStateReady=UnitManager.RN_RecordRiverAttack~=nil
ExposedMembers.RN_RiverAdmiralRetreatReady=UnitManager.RN_RestoreRiverAdmiral~=nil
if UnitManager.RN_QueryNativeSight~=nil then
    ExposedMembers.RN_SightQuery=function(owner,x,y,range)
        return UnitManager.RN_QueryNativeSight(owner,x,y,range)
    end
end
print("[RN EXIT BRIDGE] gameplay_api="..type(UnitManager.RN_RestoreRiverShip))
local function Get(key)
    -- The native getter can return zero Lua values for an unset property.
    local value = F.Get(key == "INITIALIZED" and 1 or shipID, key)
    if key == "MOUTH" or key == "S_VERTEX" or key == "PENDING_VERTEX" then return RN_RiverGraph.VertexID(value) end
    return value
end
local function Set(key, value) Game:SetProperty(F.Key(shipID, key), value) end
local function WithShip(id, action, ...)
    local previous = shipID
    shipID = id
    local ok, result = pcall(action, ...)
    shipID = previous
    if not ok then error(result, 0) end
    return result
end
local function S(key) return Get("S_" .. key) end
local function SS(key, value) Set("S_" .. key, value) end
local function Message(value) Set("MESSAGE", value); print("[RN E2] " .. value) end
local function Halt(value) Set("HALTED", true); Message("STOP: " .. value) end
local function Graph() if graph == nil then graph = RN_RiverGraph.Build() end; return graph end
local function Ship()
    if S("PHASE") ~= "SEA" and S("PHASE") ~= "EXIT" then return nil end
    local id = Get("SHIP_ID")
    local unit = Players[Get("OWNER")]:GetUnits():FindID(id)
    if unit ~= nil and unit:GetID() == id then return unit end
end
local function RiverHero()
    if S("PHASE")~="RIVER" or S("UNIT_TYPE")~="UNIT_HERO_SINBAD" then return nil end
    local id=Get("SHIP_ID")
    local unit=Players[Get("OWNER")]:GetUnits():FindID(id)
    if unit and unit:GetID()==id and unit:GetX()==-9999 and unit:GetY()==-9999 then return unit end
end
local function RiverCarrier()
    if S("PHASE")~="RIVER" or not S("RETAINED_CARRIER") then return nil end
    local id=Get("SHIP_ID")
    local unit=Players[Get("OWNER")]:GetUnits():FindID(id)
    if unit and unit:GetID()==id and unit:GetX()==-9999 and unit:GetY()==-9999 then return unit end
end
-- UnitPropertyKeys.LifespanRemaining from the stock hero panel.
local lifespanKey=-1318296071
function ExposedMembers.RN_ReadRiverSinbad(owner, nativeID)
    local unit=Players[owner]:GetUnits():FindID(nativeID)
    if unit and unit:IsHero() and GameInfo.Units[unit:GetType()].UnitType=="UNIT_HERO_SINBAD"
        and unit:GetX()==-9999 and unit:GetY()==-9999 then
        return unit:GetProperty(lifespanKey),unit:GetActionCharges()
    end
end
local function Centre(city)
    return city:GetDistricts():GetDistrict(GameInfo.Districts["DISTRICT_CITY_CENTER"].Index, 0)
end
local function Parameter(name) return tonumber(GameInfo.GlobalParameters[name].Value) end
local function Vertex() return Graph().vertices[S("VERTEX")] end
local function Vision(vertexID)
    local covered,reason=R.RiverSight(Graph().vertices[vertexID],S("SIGHT"))
    assert(covered~=nil,reason)
    return covered
end
local function ChangeVision(oldID, newID)
    local old,new={},newID~=nil and Vision(newID) or {}
    if oldID~=nil then
        local stored=S("VISION_PLOTS")
        if stored~=nil then
            for _,id in ipairs(stored) do old[id]=true end
        else
            -- Earlier accepted E2 saves contain only flat, featureless tiles.
            -- Ordinary-map river ships did not exist before this candidate.
            assert(not R.Ordinary,"RN ordinary river ship is missing its contributed sight list")
            old=R.RiverCoverage(Graph().vertices[oldID],S("SIGHT"))
        end
    end
    local visibility=PlayersVisibility[Get("OWNER")]
    for id in pairs(old) do if not new[id] then visibility:ChangeVisibilityCount(id,-1) end end
    for id in pairs(new) do if not old[id] then visibility:ChangeVisibilityCount(id,1) end end
    local stored={}
    for id in pairs(new) do stored[#stored+1]=id end
    table.sort(stored)
    SS("VISION_PLOTS",newID~=nil and stored or nil)
end
local function FollowRiverSight(vertices, previous)
    -- The full route has passed validation. Explore each visited corner while
    -- keeping only the current corner's contribution to live visibility.
    local first = previous == nil and 1 or 2
    for i = first, #vertices do
        ChangeVision(previous, vertices[i])
        previous = vertices[i]
    end
end
local function Promotions(unit)
    local list = {}
    for row in GameInfo.UnitPromotions() do
        if unit:GetExperience():HasPromotion(row.Index) then list[#list + 1] = tostring(row.Index) end
    end
    return table.concat(list, ","), #list
end
local function ResetLedger(object)
    object:SetProperty("RN_E2_TURN", Game.GetCurrentGameTurn())
    object:SetProperty("RN_E2_NATIVE", 0); object:SetProperty("RN_E2_CUSTOM", 0)
end
local function SetSpentAttacks(unit,spent)
    local ability=unit:GetAbility()
    for index=1,2 do
        local key="ABILITY_RN_AQ_SPENT_"..index
        local count=ability:GetAbilityCount(key)
        local value=index<=spent and 1 or 0
        if count~=value then ability:ChangeAbilityCount(key,value-count) end
    end
end
local function Damage(attack, defense)
    local extra = Game.GetRandNum(Parameter("COMBAT_MAX_EXTRA_DAMAGE") + 1, "RN E2 combat")
    return R.DamageAt(attack, defense, extra)
end
local function Wounded(strength, damage, maximum)
    return R.Wounded(strength, damage, maximum)
end
local function RiverDeath(expired, removalMessage)
    local hero=RiverHero()
    local carrier=RiverCarrier()
    ChangeVision(S("VERTEX"), nil); SS("PHASE", "DEAD")
    if hero and not expired then Players[Get("OWNER")]:GetUnits():Destroy(hero) end
    if carrier then
        local units=Players[Get("OWNER")]:GetUnits()
        local aircraft=S("AIRCRAFT") or {}
        units:Destroy(carrier)
        for _, id in ipairs(aircraft) do
            local unit=units:FindID(id)
            if unit and unit:GetX()==-9999 and unit:GetY()==-9999 then units:Destroy(unit) end
        end
    end
    Message(removalMessage or (expired and "辛巴达寿命已尽，已移除河上旗标与视野"
        or "河船阵亡；独立船态停用，顶点视野移除，不重建原生船"))
end
local function Finish()
    local key = Get("PENDING")
    if key ~= "EXIT" then return end
    local unit = Ship()
    if unit == nil or unit:GetMovesRemaining() ~= 0 then Halt("出河暂存原生船状态改变"); return end
    if S("UNIT_TYPE")~="UNIT_HERO_SINBAD" or unit:GetAttacksRemaining()~=S("ATTACKS") then
        UnitManager.RestoreUnitAttacks(unit)
    end
    if unit:GetAttacksRemaining() ~= S("ATTACKS") then Halt("出河原版攻击余次同步失败"); return end
    if S("RETAINED_CARRIER") then
        local units=Players[Get("OWNER")]:GetUnits()
        local deck=S("AIRCRAFT") or {}
        for index, id in ipairs(deck) do
            local aircraft=units:FindID(id)
            if not aircraft or aircraft:GetID()~=id then
                Halt("舰载机记录已丢失");return
            end
            if aircraft:GetX()~=unit:GetX() or aircraft:GetY()~=unit:GetY() then
                if UnitManager.RN_SetSinbadPosition(Get("OWNER"),id,aircraft:GetType(),unit:GetX(),unit:GetY(),0)~=1 then
                    Halt("舰载机未能随航母返海");return
                end
                -- The original add handler clears the bridge's single
                -- placement slot on the view update, after this call.
                if index<#deck then Set("EXIT_AIRCRAFT",id);return end
            end
        end
        Set("EXIT_AIRCRAFT",nil)
    end
    unit:ChangeMovesRemaining(S("MOVES"))
    SS("PHASE", "SEA"); Set("PENDING", nil)
    Message("EXIT 完成：新原生ID=" .. unit:GetID() .. "，移动=" .. unit:GetMovesRemaining()
        .. "，原版余次=" .. unit:GetAttacksRemaining() .. "；没有补满余额")
end
local function RouteEdgeAllowed(edge, owner)
    if not R.KnownEdge(edge, PlayersVisibility[owner]) then return false end
    local border = R.RiverBorderBlock(edge, owner)
    if border ~= nil then return false, border end
    return not R.Ordinary or (not F.Occupied(edge.a, shipID) and not F.Occupied(edge.b, shipID))
end
local function KnownToOwner(edge)
    return RouteEdgeAllowed(edge, Get("OWNER"))
end
local function Enter(params, owner)
    local unit = R.Ordinary and Players[owner]:GetUnits():FindID(params.NativeUnitID) or Ship()
    if not Players[owner]:IsTurnActive() then Message("DENIED: 当前不是船只所有者回合"); return end
    if (not R.Ordinary and S("PHASE") ~= "SEA") or S("PHASE") == "RIVER" or S("PHASE") == "EXIT" then
        Message("DENIED: 此船正在河上或同步出河"); return
    end
    if unit == nil then Message("DENIED: 原生船已不存在"); return end
    local sea = R.Ordinary and Map.GetPlot(unit:GetX(),unit:GetY()) or Map.GetPlotByIndex(Get("SEA"))
    if sea == nil or unit:GetX() ~= sea:GetX() or unit:GetY() ~= sea:GetY() then Message("DENIED: 船必须位于指定河口海格"); return end
    local supported,unitReason = R.EntryUnit(unit)
    if not supported then Message("DENIED: "..unitReason); return end
    local definition=GameInfo.Units[unit:GetType()]
    if UnitManager.RN_RestoreRiverShip == nil or not R.ExitTypeReady(UnitManager,definition.UnitType) then
        Message("DENIED: 出河原生扩展未加载；原船和移动力未改变"); return
    end
    local currentGraph, mouth = Graph(), Get("MOUTH")
    local target = RN_RiverGraph.VertexID(params.Vertex)
    local mouths = R.Mouths(Get)
    local fromCity=R.RiverCity(currentGraph,sea,owner)
    if target == nil or (not fromCity and mouths[target] ~= nil) then
        Message("DENIED: 请直接选择内河顶点，河口不是目的地"); return
    end
    local function EntryEdge(edge) return RouteEdgeAllowed(edge,owner) end
    local plan,pathReason
    local availableMoves=unit:GetMovementMovesRemaining()
    if fromCity then
        plan,pathReason=R.CityPlan(currentGraph,sea,target,definition.UnitType,availableMoves,owner,EntryEdge)
    else
        plan,pathReason=R.MouthPlan(currentGraph,mouths,sea:GetIndex(),target,
            definition.UnitType,availableMoves,false,EntryEdge)
    end
    if plan == nil then Message("DENIED: " .. pathReason .. "；未删船、未扣移动"); return end
    local sight=R.UnitSight(unit)
    local sightOK,sightReason=R.MovementSight(currentGraph,plan,definition.UnitType,sight)
    if not sightOK then Message("DENIED: "..sightReason.."；原船和移动力未改变");return end
    local vertex = currentGraph.vertices[target]
    if vertex == nil then Halt("目标顶点未映射到当前河网；未删船、未扣移动"); return end
    if params.NativeUnitID ~= unit:GetID() or params.NativeLevel == nil then
        Message("DENIED: 界面未提供此船的原版等级，未删船、未扣移动"); return
    end
    if R.Ordinary and unit:GetMilitaryFormation()~=MilitaryFormationTypes.STANDARD_FORMATION
        and UnitManager.RN_RestoreRiverFrigateFormation==nil then
        Message("DENIED: 编队恢复扩展未加载；未删船、未扣移动");return
    end
    local level=UnitManager.RN_GetUnitLevel and UnitManager.RN_GetUnitLevel(owner,unit:GetID()) or params.NativeLevel
    if R.Ordinary and level>1 and UnitManager.RN_RestoreRiverShipWithLevel==nil then
        Message("DENIED: 出河等级恢复扩展未加载；未删船、未扣移动");return
    end
    local hero=definition.UnitType=="UNIT_HERO_SINBAD"
    local retainCarrier=R.Ordinary and definition.UnitType=="UNIT_AIRCRAFT_CARRIER"
    local aircraft={}
    if retainCarrier then
        for _, aboard in ipairs(Units.GetUnitsInPlotLayerID(sea:GetX(),sea:GetY(),MapLayers.ANY)) do
            if aboard:GetOwner()==owner and GameInfo.Units[aboard:GetType()].Domain=="DOMAIN_AIR" then
                aircraft[#aircraft+1]=aboard
            end
        end
    end
    local oldID=unit:GetID()
    local remainingMoves=unit:GetMovesRemaining()-plan.cost
    local remainingAttacks=unit:GetAttacksRemaining()
    local maxAttacks=R.AttackLimit(unit)
    local beforeVision,visibility={},PlayersVisibility[owner]
    for id in pairs(R.Coverage({sea:GetIndex()},sight)) do
        beforeVision[id]=visibility:GetVisibilityCount(id)
    end
    local offMapAircraft={}
    for _, aboard in ipairs(aircraft) do
        local id=aboard:GetID()
        if UnitManager.RN_SetSinbadPosition(owner,id,aboard:GetType(),-9999,-9999,0)~=1 then
            for _, moved in ipairs(aircraft) do
                if moved:GetX()==-9999 then
                    UnitManager.RN_SetSinbadPosition(owner,moved:GetID(),moved:GetType(),sea:GetX(),sea:GetY(),0)
                end
            end
            Message("DENIED: 舰载机无法随航母离开海格");return
        end
        offMapAircraft[#offMapAircraft+1]=id
    end
    if (hero or retainCarrier) and UnitManager.RN_SetSinbadPosition(owner,oldID,definition.Index,-9999,-9999,0)~=1 then
        Message("DENIED: 辛巴达未能离开海格");return
    end
    if R.Ordinary then
        if shipID > F.Count() then Game:SetProperty("RN_FLEET_COUNT", shipID) end
        Set("OWNER",owner);Set("SHIP_ID",unit:GetID());Set("SEA",sea:GetIndex())
        Set("MOUTH",plan.mouth);Set("BASE_FORMATION",unit:GetMilitaryFormation())
    end
    SS("UNIT_TYPE", definition.UnitType)
    SS("RETAINED_CARRIER",retainCarrier or nil);SS("AIRCRAFT",retainCarrier and offMapAircraft or nil)
    if definition.UnitType=="UNIT_ENGLISH_SEADOG" then
        SS("PRIZE_SHIPS",unit:GetAbility():GetAbilityCount("ABILITY_PRIZE_SHIPS")>0)
    end
    SS("VERTEX", vertex.id); SS("DAMAGE", unit:GetDamage()); SS("MAX_DAMAGE", unit:GetMaxDamage())
    local experience = unit:GetExperience()
    local promotions, promotionCount = Promotions(unit)
    SS("XP", experience:GetExperiencePoints()); SS("PROMOTIONS", promotions)
    SS("PROMOTION_COUNT", promotionCount)
    SS("LEVEL", level); SS("NEXT_XP", experience:GetExperienceForNextLevel())
    local rawPromotions = S("PROMOTIONS")
    print("[RN E2] ENTER_PROGRESS native_count=" .. promotionCount
        .. " stored_count=" .. S("PROMOTION_COUNT") .. " raw_promotions=" .. tostring(rawPromotions)
        .. " raw_type=" .. type(rawPromotions) .. " xp=" .. S("XP")
        .. " level=" .. S("LEVEL") .. " next_xp=" .. S("NEXT_XP"))
    SS("FORMATION", unit:GetMilitaryFormation()); SS("NAME", unit:GetName())
    local maxMoves=unit:GetMaxMoves()
    -- The sea admiral grants one temporary move. The river cap is reused every turn.
    if R.Ordinary and unit:GetAbility():GetAbilityCount("ABILITY_GREAT_ADMIRAL_MOVEMENT")>0 then
        for argument in GameInfo.ModifierArguments() do
            if argument.ModifierId=="GREAT_ADMIRAL_MOVEMENT" and argument.Name=="Amount" then
                maxMoves=maxMoves-tonumber(argument.Value)
                break
            end
        end
    end
    SS("ADMIRAL_TURN_MOVE",nil)
    SS("MOVES", remainingMoves); SS("MAX_MOVES", maxMoves)
    SS("ATTACKS", remainingAttacks); SS("MAX_ATTACKS", maxAttacks)
    SS("RANGE", unit:GetRange()); SS("COMBAT", unit:GetCombat()); SS("RANGED", unit:GetRangedCombat())
    SS("SIGHT", sight)
    if definition.UnitType=="UNIT_GREAT_ADMIRAL" then
        SS("ADMIRAL",unit:GetGreatPerson():GetIndividual())
    end
    SS("TURN", Game.GetCurrentGameTurn())
    SS("MOVED_TURN",Game.GetCurrentGameTurn())
    SS("ATTACKED_TURN",remainingAttacks<maxAttacks and Game.GetCurrentGameTurn() or nil)
    for id,count in pairs(beforeVision) do
        Set("BEFORE_VISION_" .. id,count)
    end
    Set("DELETED_ID", oldID)
    if hero or retainCarrier then unit:ChangeMovesRemaining(-unit:GetMovesRemaining())
    else Players[Get("OWNER")]:GetUnits():Destroy(unit) end
    SS("PHASE", "RIVER"); FollowRiverSight(plan.vertices, nil)
    Message("ENTER 原生ID=" .. oldID .. ((hero or retainCarrier) and "已离开海格；河船#" or "已删除；河船#") .. shipID .. "顶点=" .. vertex.id
        .. "，经过" .. #plan.edges .. "条河边，扣" .. plan.cost .. "移动"
        .. "，移动=" .. S("MOVES") .. "，余次=" .. S("ATTACKS") .. "；请发布后核对原海格")
end
local function Move(to)
    if not Players[Get("OWNER")]:IsTurnActive() then Message("DENIED: 当前不是船只所有者回合"); return end
    to = RN_RiverGraph.VertexID(to)
    if S("PHASE") ~= "RIVER" or Graph().vertices[to] == nil then Message("DENIED: 无有效河船或目标顶点"); return end
    if R.Mouths(Get)[to] ~= nil then Message("DENIED: 河口不是目的地；请直接选择绑定海格出河"); return end
    local unitType=S("UNIT_TYPE")
    local plan, reason = R.Plan(Graph(), S("VERTEX"), to, unitType, R.RiverMoveBudget(Get), 0, KnownToOwner)
    if plan == nil then Message("DENIED: " .. reason); return end
    local sightOK,sightReason=R.MovementSight(Graph(),plan,unitType,S("SIGHT"))
    if not sightOK then Message("DENIED: "..sightReason);return end
    if #plan.edges == 0 then return end
    local from = S("VERTEX"); SS("MOVES", S("MOVES") - plan.cost)
    SS("MOVED_TURN",Game.GetCurrentGameTurn())
    FollowRiverSight(plan.vertices, from); SS("VERTEX", to)
    Message("MOVE " .. from .. " -> " .. to .. "，经过" .. #plan.edges .. "条合格河边，扣"
        .. plan.cost .. "移动，剩余" .. S("MOVES"))
end
local function Exit(params)
    if not Players[Get("OWNER")]:IsTurnActive() then Message("DENIED: 当前不是船只所有者回合"); return end
    if S("PHASE") ~= "RIVER" then Message("DENIED: 船不在河上"); return end
    local seaID = R.Ordinary and params.SeaPlot or Get("SEA")
    local unitType=S("UNIT_TYPE")
    local sea = type(seaID)=="number" and Map.GetPlotByIndex(seaID) or nil
    local owner=Get("OWNER")
    local toCity=R.RiverCity(Graph(),sea,owner)
    local plan,reason
    if toCity then
        plan,reason=R.CityPlan(Graph(),sea,S("VERTEX"),unitType,R.RiverMoveBudget(Get),owner,KnownToOwner)
    else
        plan,reason=R.MouthPlan(Graph(),R.Mouths(Get),seaID,S("VERTEX"),unitType,R.RiverMoveBudget(Get),true,KnownToOwner)
    end
    if plan == nil then Message("DENIED: " .. reason); return end
    local sightOK,sightReason=R.MovementSight(Graph(),plan,unitType,S("SIGHT"))
    if not sightOK then Message("DENIED: "..sightReason);return end
    if R.StoredPromotions(Get)==nil then Message("DENIED: 河态晋升记录无法恢复");return end
    if not R.ExitSeaAvailable(sea,owner,unitType,toCity) then
        Message("DENIED: 目标地块有占位或无法通行"); return
    end
    if UnitManager.RN_RestoreRiverShip == nil or type(params.ExitHeading) ~= "number"
        or not R.ExitTypeReady(UnitManager,unitType) then
        Message("DENIED: 出河所需的扩展或方向数据不可用，船只仍在河上"); return
    end
    if toCity and UnitManager.RN_PlaceRiverShipInCity==nil then
        Message("DENIED: 市中心放置接口不可用，船只仍在河上"); return
    end
    local unitIndex=GameInfo.Units[unitType].Index
    local units=Players[owner]:GetUnits()
    local admiral=S("ADMIRAL")
    local penalty = S("MAX_ATTACKS") - S("ATTACKS")
    if toCity and (penalty < 0 or penalty > 2) then
        Message("DENIED: 无法同步停靠后的攻击次数"); return
    end
    local restore=admiral and UnitManager.RN_RestoreRiverAdmiral or UnitManager.RN_RestoreRiverShip
    local formation=S("FORMATION")
    local formed=R.Ordinary and formation~=MilitaryFormationTypes.STANDARD_FORMATION
    if formed then
        restore=UnitManager.RN_RestoreRiverFrigateFormation
        if restore==nil then Message("DENIED: 编队恢复扩展未加载");return end
    elseif R.Ordinary and not admiral and (S("LEVEL") or 1)>1 then
        restore=UnitManager.RN_RestoreRiverShipWithLevel
        if restore==nil then Message("DENIED: 出河等级恢复扩展未加载");return end
    end
    local unit
    if unitType=="UNIT_HERO_SINBAD" or S("RETAINED_CARRIER") then
        unit=RiverHero() or RiverCarrier()
        if not unit or UnitManager.RN_SetSinbadPosition(owner,unit:GetID(),unitIndex,
            sea:GetX(),sea:GetY(),params.ExitHeading)~=1 then
            Message("DENIED: 辛巴达未能返回海格");return
        end
    else
        unit = restore(owner, unitIndex,
        sea:GetX(), sea:GetY(), S("DAMAGE"), S("XP"), params.ExitHeading,
        function()
            if unitType~="UNIT_GREAT_ADMIRAL" then
                if not toCity then return units:Create(unitIndex,sea:GetX(),sea:GetY()) end
                local created=units:Create(unitIndex)
                if not created then
                    print("[RN CITY BERTH] unplaced unit creation failed")
                    return nil
                end
                local id=created:GetID()
                local placed=UnitManager.RN_PlaceRiverShipInCity(owner,id,unitIndex,sea:GetX(),sea:GetY())
                created=units:FindID(id)
                if not created or created:GetID()~=id then
                    print("[RN CITY BERTH] unit missing after placement")
                    return nil
                end
                local x,y=created:GetX(),created:GetY()
                print("[RN CITY BERTH] requested="..sea:GetX()..","..sea:GetY().." actual="..x..","..y)
                if placed~=1 or x~=sea:GetX() or y~=sea:GetY() then
                    units:Destroy(created)
                    return nil
                end
                return created
            end
            Game.GetGreatPeople():CreatePerson(owner,admiral,sea:GetX(),sea:GetY())
            for _,object in ipairs(Units.GetUnitsInPlot(sea:GetX(),sea:GetY())) do
                if object:GetOwner()==owner and object:GetType()==unitIndex
                    and object:GetGreatPerson():GetIndividual()==admiral then return object end
            end
        end, S("LEVEL"), formation)
    end
    if unit == nil then
        if toCity then Message("DENIED: 原版引擎未能把船放置在市中心")
        else Halt("原生河船重建失败") end
        return
    end
    if unit:GetMilitaryFormation()~=formation then
        units:Destroy(unit)
        if toCity then Message("DENIED: 停靠后无法保留原有编队")
        else Halt("原生重建的编队与河态不符") end
        return
    end
    if R.Ordinary then Set("SEA",seaID);Set("MOUTH",plan.mouth) end
    -- During the two-step resync, zero moves prevents native actions. This is
    -- temporary transition isolation, not the mechanism for spending attacks.
    unit:ChangeMovesRemaining(-unit:GetMovesRemaining())
    if S("PROMOTION_COUNT") > 0 then
        for id in string.gmatch(S("PROMOTIONS"), "%d+") do unit:GetExperience():SetPromotion(tonumber(id)) end
    end
    if unitType~="UNIT_HERO_SINBAD" then
        unit:GetExperience():ChangeExperience(S("XP") - unit:GetExperience():GetExperiencePoints())
        unit:GetExperience():SetVeteranName(S("NAME"))
    end
    unit:SetDamage(S("DAMAGE"))
    local _, promotionCount = Promotions(unit)
    print("[RN E2] EXIT_PROGRESS stored_count=" .. S("PROMOTION_COUNT")
        .. " native_count=" .. promotionCount .. " xp=" .. unit:GetExperience():GetExperiencePoints())
    if penalty < 0 or penalty > 2 then Halt("无法同步出河后的攻击次数"); return end
    SetSpentAttacks(unit,penalty)
    if UnitManager.RN_RecordRiverAttack and S("ATTACKED_TURN")==Game.GetCurrentGameTurn()
        and not R.UnitPromotion(unit,"PROMOTION_DECK_CREWS") then
        UnitManager.RN_RecordRiverAttack(owner,unit:GetID())
    end
    SS("MOVES", S("MOVES") - plan.cost)
    FollowRiverSight(plan.vertices, S("VERTEX"))
    ChangeVision(plan.mouth, nil); SS("PHASE", "EXIT")
    Set("SHIP_ID", unit:GetID()); Set("PENDING", "EXIT")
    Message("EXIT 准备：经" .. #plan.edges .. "条河边并出河，合计扣" .. plan.cost
        .. "点移动；等待自动同步剩余移动力和攻击次数")
end
local function StageAdmiralRetirement(owner)
    if not R.Ordinary or not Players[owner]:IsTurnActive() or S("PHASE")~="RIVER"
        or S("UNIT_TYPE")~="UNIT_GREAT_ADMIRAL" or not UnitManager.RN_RestoreRiverAdmiral then return end
    local individual=S("ADMIRAL")
    local person=GameInfo.GreatPersonIndividuals[individual]
    local vertex=Graph().vertices[S("VERTEX")]
    local plot=R.AdmiralRetirementPlot(owner,Graph(),vertex,person,R.Mouths(Get))
    if not plot then
        Message("DENIED: 当前河顶点没有符合该统帅退役条件的相邻水格")
        return
    end
    local x,y=plot:GetX(),plot:GetY()
    local kind=GameInfo.Units.UNIT_GREAT_ADMIRAL.Index
    local unit=UnitManager.RN_RestoreRiverAdmiral(owner,kind,x,y,0,0,0,function()
        Game.GetGreatPeople():CreatePerson(owner,individual,x,y)
        for _,object in ipairs(Units.GetUnitsInPlot(x,y)) do
            if object:GetOwner()==owner and object:GetType()==kind
                and object:GetGreatPerson():GetIndividual()==individual then return object end
        end
    end)
    if not unit then Message("DENIED: 未能在相邻地块准备原版统帅退役");return end
    unit:ChangeMovesRemaining(S("MOVES")-unit:GetMovesRemaining())
    Set("RETIRE_NATIVE",unit:GetID());Set("PENDING","RETIRE")
    print("[RN ADMIRAL RETIRE] moves="..unit:GetMovesRemaining()
        .." charges="..unit:GetGreatPerson():GetActionCharges())
    print("[RN ADMIRAL RETIRE] staged person="..individual.." native="..unit:GetID()
        .." plot="..x..","..y.." vertex="..S("VERTEX"))
end

local function CancelAdmiralRetirement(owner)
    local id=Get("RETIRE_NATIVE")
    local units=Players[owner]:GetUnits()
    local unit=units:FindID(id)
    if unit and unit:GetID()==id then units:Destroy(unit) end
    Set("RETIRE_NATIVE",nil);Set("PENDING",nil)
    Message("DENIED: 当前地块未通过原版退役检查，统帅仍在河上")
end

local function OnAdmiralRetired(owner, id)
    for slot=1,F.Count() do
        if F.Get(slot,"OWNER")==owner and F.Get(slot,"RETIRE_NATIVE")==id
            and F.Get(slot,"PENDING")=="RETIRE" then
            WithShip(slot,function()
                ChangeVision(S("VERTEX"),nil)
                SS("PHASE","RETIRED");Set("RETIRE_NATIVE",nil);Set("PENDING",nil)
                Message("统帅已在河上发动退役，效果由原版结算")
                print("[RN ADMIRAL RETIRE] committed native="..id.." person="..S("ADMIRAL"))
            end)
            return
        end
    end
end

local function ForceAdmiralRetreat(source,target)
    local player=Players[target.owner]
    local capital=player:GetCities():GetCapitalCity()
    local x,y=capital:GetX(),capital:GetY()
    local kind=GameInfo.Units.UNIT_GREAT_ADMIRAL.Index
    local unit=UnitManager.RN_RestoreRiverAdmiral(target.owner,kind,x,y,0,0,0,function()
        Game.GetGreatPeople():CreatePerson(target.owner,target.admiral,x,y)
        for _, admiral in ipairs(Units.GetUnitsInPlot(x,y)) do
            if admiral:GetOwner()==target.owner and admiral:GetType()==kind
                and admiral:GetGreatPerson():GetIndividual()==target.admiral then return admiral end
        end
    end)
    if not unit then Message("DENIED: 未能将统帅撤回首都");return false end
    unit:ChangeMovesRemaining(-unit:GetMovesRemaining())
    WithShip(target.id,function()
        ChangeVision(target.vertex,nil)
        Set("SHIP_ID",unit:GetID())
        SS("MOVES",0);SS("PHASE","SEA")
    end)
    ChangeVision(source.vertex,target.vertex)
    SS("VERTEX",target.vertex);SS("ATTACKS",source.attacks-1);SS("MOVES",0)
    SS("MOVED_TURN",Game.GetCurrentGameTurn());SS("ATTACKED_TURN",Game.GetCurrentGameTurn())
    Set("COMBAT_TARGET_NAME",target.name);Set("COMBAT_DAMAGE",0)
    Set("COMBAT_CAPTURED",false);Set("COMBAT_RECOIL",nil);Set("COMBAT_RETREAT",true)
    Message("敌方统帅已撤回本国首都；我方占据目标顶点")
    print("[RN RIVER RETREAT] person="..unit:GetGreatPerson():GetIndividual()
        .." owner="..unit:GetOwner().." coords="..unit:GetX()..","..unit:GetY()
        .." moves="..unit:GetMovesRemaining().." charges="..unit:GetGreatPerson():GetActionCharges()
        .." attacker_vertex="..S("VERTEX").." attacker_moves="..S("MOVES").." attacks="..S("ATTACKS"))
    return true
end
local function RiverMelee(source,target)
    local health=source.maximum-source.damage
    local strength=Wounded(source.combat,source.damage,source.maximum)
    local hit=math.min(target.health,Damage(strength,target.defense))
    local recoil=math.min(health,Damage(target.defense,strength))
    local kill=hit==target.health
    local xp=Parameter("EXPERIENCE_NOT_COMBAT_RANGED")
    SS("ATTACKS",source.attacks-1);SS("MOVES",0)
    SS("ATTACKED_TURN",Game.GetCurrentGameTurn())
    SS("DAMAGE",source.damage+recoil)
    SS("XP",S("XP")+xp+Parameter("EXPERIENCE_COMBAT_ATTACKER_BONUS")
        +(kill and Parameter("EXPERIENCE_KILL_BONUS") or 0))
    WithShip(target.id,function()
        SS("DAMAGE",target.damage+hit)
        SS("XP",S("XP")+xp)
        if kill then RiverDeath() end
    end)
    if recoil==health then RiverDeath()
    elseif kill then
        ChangeVision(source.vertex,target.vertex)
        SS("VERTEX",target.vertex)
        SS("MOVED_TURN",Game.GetCurrentGameTurn())
    end
    Set("COMBAT_TARGET_NAME",target.name);Set("COMBAT_DAMAGE",hit)
    Set("COMBAT_CAPTURED",false);Set("COMBAT_RECOIL",recoil)
    Message("近战：目标受伤"..hit.."，我方受伤"..recoil.."，当前位置"..S("VERTEX")
        .."，攻击余次"..S("ATTACKS"))
    print("[RN RIVER MELEE] source="..source.vertex.." target="..target.vertex
        .." hit="..hit.." recoil="..recoil.." killed="..tostring(kill)
        .." end="..S("VERTEX").." moves="..S("MOVES").." attacks="..S("ATTACKS"))
    return true
end
local function RiverCityMelee(source,target)
    local unitIndex=GameInfo.Units[source.unitType].Index
    local units=Players[source.owner]:GetUnits()
    local unit=units:Create(unitIndex)
    if not unit then Message("DENIED: 无法创建无占位的攻城船");return false end
    if unit:GetX()~=-9999 or unit:GetY()~=-9999 then
        units:Destroy(unit)
        Message("DENIED: 原版攻城船未保持无占位状态")
        return false
    end

    local id=unit:GetID()
    local experience=unit:GetExperience()
    experience:SetVeteranName(S("NAME"))
    local prepare=UnitManager.RN_PrepareRiverCityMeleeShip
    if prepare then
        if prepare(source.owner,id,unitIndex,source.level,S("XP"),source.formation)~=1 then
            units:Destroy(unit)
            Message("DENIED: 原版攻城船无法恢复经验或编队")
            return false
        end
    else
        experience:ChangeExperience(S("XP")-experience:GetExperiencePoints())
    end
    if S("PROMOTION_COUNT")>0 then
        for promotionID in string.gmatch(S("PROMOTIONS"),"%d+") do experience:SetPromotion(tonumber(promotionID)) end
    end
    unit:SetDamage(S("DAMAGE"))
    unit:ChangeMovesRemaining(source.moves-unit:GetMovesRemaining())
    local _,promotionCount=Promotions(unit)
    if unit:GetDamage()~=S("DAMAGE") or experience:GetExperiencePoints()~=S("XP")
        or promotionCount~=S("PROMOTION_COUNT") or unit:GetMilitaryFormation()~=source.formation
        or UnitManager.RN_GetUnitLevel(source.owner,id)~=(S("LEVEL") or 1)
        or unit:GetMovesRemaining()~=source.moves or unit:GetAttacksRemaining()~=source.attacks then
        units:Destroy(unit)
        Message("DENIED: 攻城船状态未同步")
        return false
    end
    local admiralAbility="ABILITY_GREAT_ADMIRAL_STRENGTH"
    local grantAdmiral=source.admiralStrength>0 and unit:GetAbility():GetAbilityCount(admiralAbility)==0
    if grantAdmiral then unit:GetAbility():ChangeAbilityCount(admiralAbility,1) end
    local resolved=UnitManager.RN_ResolveRiverCityMelee(source.owner,id,unitIndex,target.owner,target.x,target.y)
    local survivor=units:FindID(id)
    if grantAdmiral and survivor then survivor:GetAbility():ChangeAbilityCount(admiralAbility,-1) end
    if resolved~=1 then
        if survivor then units:Destroy(survivor) end
        Message("DENIED: 原版拒绝河船近战攻城")
        return false
    end
    if not Players[source.owner]:IsHuman() then
        print("[RN AI CITY MELEE] owner="..source.owner.." ship="..shipID
            .." city="..target.owner..":"..target.id.." vertex="..source.vertex)
    end

    local city=CityManager.GetCityAt(target.x,target.y)
    local captured=city~=nil and city:GetOwner()==source.owner
    SS("MOVES",0);SS("ATTACKS",source.attacks-1)
    SS("ATTACKED_TURN",Game.GetCurrentGameTurn())
    Set("COMBAT_TARGET_NAME",target.name);Set("COMBAT_CAPTURED",captured)
    if survivor==nil or survivor:GetDamage()>=survivor:GetMaxDamage() then
        RiverDeath()
        print("[RN CITY MELEE] resolved attacker_lost captured="..tostring(captured))
        return true
    end

    experience=survivor:GetExperience()
    SS("DAMAGE",survivor:GetDamage());SS("XP",experience:GetExperiencePoints())
    SS("NEXT_XP",experience:GetExperienceForNextLevel())
    SS("LEVEL",UnitManager.RN_GetUnitLevel(source.owner,id) or S("LEVEL"))
    local nativeMoves=survivor:GetMovesRemaining()
    if nativeMoves>0 then survivor:ChangeMovesRemaining(-nativeMoves) end
    if captured then
        local cityPlot=Map.GetPlot(target.x,target.y)
        if (survivor:GetX()~=target.x or survivor:GetY()~=target.y)
            and R.ExitSeaAvailable(cityPlot,source.owner,source.unitType,true) then
            UnitManager.RN_BerthRiverCityMeleeWinner(source.owner,id,unitIndex,target.x,target.y)
        end
        local landed=units:FindID(id)
        if landed and landed:GetX()==target.x and landed:GetY()==target.y and landed:GetAttacksRemaining()==0 then
            ChangeVision(source.vertex,nil)
            Set("SHIP_ID",id);Set("SEA",cityPlot:GetIndex())
            SS("PHASE","SEA")
            print("[RN CITY MELEE] captured and berthed id="..id.." attacks="..landed:GetAttacksRemaining())
            return true
        end
        survivor=landed
    end
    if survivor then units:Destroy(survivor) end
    print("[RN CITY MELEE] resolved berth=false captured="..tostring(captured).." damage="..S("DAMAGE")
        .." xp="..S("XP").." vertex="..S("VERTEX"))
    return true
end
local function RiverShotTarget(kind, targetOwner, targetID, targetVertex)
    local source,target,object=R.ReadRiverAttack(Get,Graph(),kind,targetOwner,targetID,targetVertex)
    local evaluation=R.EvaluateRiverAttack(source,target)
    if not evaluation.allowed then Message("DENIED: "..evaluation.reason); return false end
    if evaluation.cityMelee then return RiverCityMelee(source,target) end
    if evaluation.retreat then return ForceAdmiralRetreat(source,target) end
    Set("COMBAT_RETREAT",nil)
    if evaluation.melee then return RiverMelee(source,target) end
    Set("COMBAT_RECOIL",nil)
    local extra=Game.GetRandNum(Parameter("COMBAT_MAX_EXTRA_DAMAGE")+1,"RN E2 combat")
    local damage=R.RiverDamageAt(source,target,extra)
    local captured=false
    local prizeDamage,prizeAttacks
    if source.prizeShip and target.naval and damage>=target.health then
        local shipType=GameInfo.Units[S("UNIT_TYPE")].Index
        if kind=="RIVER" then
            local result
            local targetType=GameInfo.Units[F.Get(targetID,"S_UNIT_TYPE")].Index
            result,prizeDamage,prizeAttacks=UnitManager.RN_RollRiverPrize(source.owner,shipType,targetOwner,targetType)
            if result==nil or prizeDamage<0 or prizeDamage>=target.maximum or prizeAttacks<0 or prizeAttacks>1 then
                Message("DENIED: 原版河上俘舰无法开始");return false
            end
            captured=result~=0
        else
            local result=UnitManager.RN_CaptureSeaUnitFromRiver(source.owner,shipType,targetOwner,targetID)
            if result==nil then Message("DENIED: 原版俘舰无法开始");return false end
            if result~=0 then
                for _,unit in ipairs(Units.GetUnitsInPlot(target.x,target.y)) do
                    if unit:GetOwner()==source.owner then captured=true;break end
                end
                if not captured then Halt("原版俘舰未返回己方单位");return false end
            end
        end
    end
    SS("ATTACKS",evaluation.attacksAfter);SS("MOVES",evaluation.movesAfter)
    SS("ATTACKED_TURN",Game.GetCurrentGameTurn())
    local xp = Parameter("EXPERIENCE_COMBAT_RANGED") + Parameter("EXPERIENCE_COMBAT_ATTACKER_BONUS")
    local killed = false
    if kind == "CITY" then
        local district = Centre(object)
        district:ChangeDamage(target.walls > 0 and DefenseTypes.DISTRICT_OUTER or DefenseTypes.DISTRICT_GARRISON, damage)
    elseif kind == "RIVER" then
        killed=damage>=target.health
        WithShip(targetID,function()
            if captured then
                local vertex=S("VERTEX")
                ChangeVision(vertex,nil)
                Set("OWNER",source.owner);Set("SHIP_ID",nil);Set("DELETED_ID",nil)
                SS("DAMAGE",prizeDamage);SS("XP",0);SS("LEVEL",1)
                SS("MOVES",0);SS("ATTACKS",prizeAttacks);SS("TURN",Game.GetCurrentGameTurn())
                SS("SKIP_TURN",nil)
                ChangeVision(nil,vertex)
                Message("河船被俘，留在顶点"..vertex.."，归属转给玩家"..source.owner)
                return
            end
            SS("DAMAGE",S("DAMAGE")+damage)
            SS("XP",S("XP")+Parameter("EXPERIENCE_COMBAT_RANGED"))
            if killed then RiverDeath()
            else Message("河船受到"..damage.."伤害；防守未消耗攻击额度") end
        end)
        if killed then xp=xp+Parameter("EXPERIENCE_KILL_BONUS") end
    else
        killed = damage >= target.health
        if killed then
            if not captured then Players[targetOwner]:GetUnits():Destroy(object) end
            xp = xp + Parameter("EXPERIENCE_KILL_BONUS")
        else
            object:ChangeDamage(damage); object:GetExperience():ChangeExperience(Parameter("EXPERIENCE_COMBAT_RANGED"))
        end
    end
    SS("XP", S("XP") + xp)
    if killed and target.naval and source.promotions.PROMOTION_BOARDING then
        Players[source.owner]:GetTreasury():ChangeGoldBalance(R.BoardingGold(target.baseStrength))
    end
    Set("COMBAT_TARGET_NAME",target.name);Set("COMBAT_DAMAGE",damage)
    Set("COMBAT_CAPTURED",captured)
    print("[RN PLAYER COMBAT] target="..kind..":"..targetOwner..":"..targetID.." vertex="..S("VERTEX")
        .." rolled_extra="..extra.." preview="..evaluation.minimum.."-"..evaluation.maximum.." damage="..damage)
    if kind=="RIVER" then
        print("[RN RIVER DUEL] DONE source="..source.owner..":"..shipID.." target="..targetOwner..":"..targetID
            .." source_vertex="..S("VERTEX").." target_vertex="..target.vertex.." moves="..S("MOVES")
            .." attacks="..S("ATTACKS").." xp="..S("XP").." target_damage="..F.Get(targetID,"S_DAMAGE")
            .." target_xp="..F.Get(targetID,"S_XP").." killed="..tostring(killed and not captured)
            .." captured="..tostring(captured))
    end
    Message("河船 -> " .. target.name .. "，伤害" .. damage .. "，击沉=" .. tostring(killed and not captured)
        .. "，俘获="..tostring(captured)
        .. "，余次=" .. S("ATTACKS") .. "，移动=" .. S("MOVES") .. "，经验+" .. xp
        .. "；远程无免费即时反击，敌方独立耗次回射")
    return true
end
local function PlayerRiverShot(owner,params)
    if type(params.Serial) ~= "number" or params.Serial <= (Get("COMBAT_ACK") or 0) then return end
    Set("COMBAT_ACK",params.Serial);Set("COMBAT_OK",false)
    if params.SourceKind ~= "RIVER" or params.SourceOwner ~= owner or params.SourceID ~= shipID
        or RN_RiverGraph.VertexID(params.SourceVertex) ~= S("VERTEX") then
        Message("DENIED: 攻击来源或河上位置已变化");return
    end
    local vertex=params.TargetKind=="RIVER" and RN_RiverGraph.VertexID(tonumber(params.TargetVertex)) or nil
    Set("COMBAT_OK",RiverShotTarget(params.TargetKind,params.TargetOwner,params.TargetID,vertex)==true)
end
local function RememberPlayerActor(kind,object)
    local actors=Get("PLAYER_ACTORS") or {}
    local owner,id=object:GetOwner(),object:GetID()
    actors[kind..":"..owner..":"..id]={kind=kind,owner=owner,id=id}
    Set("PLAYER_ACTORS",actors)
end
local function ClearPlayerCaps(playerID)
    -- Only actors that actually consumed a custom shot; no world/unit scan.
    local actors=Get("PLAYER_ACTORS") or {}
    for _,entry in pairs(actors) do
        if entry.owner==playerID then
            local player=Players[entry.owner]
            local object
            if entry.kind=="CITY" then object=player:GetCities():FindID(entry.id)
            else object=player:GetUnits():FindID(entry.id) end
            if object~=nil and object:GetID()==entry.id then
                if entry.kind=="CITY" then Map.GetPlot(object:GetX(),object:GetY()):SetProperty("RN_AQ_CITY_SPENT",0)
                else SetSpentAttacks(object,0) end
            end
        end
    end
end
local function DenyPlayerShot(serial,reason)
    Set("COMBAT_ACK",serial);Set("COMBAT_OK",false);Message("DENIED: "..reason)
end
local function ReserveShoreShot(source,object,serial,ai)
    local owner=object:GetOwner()
    if object:GetProperty("RN_E2_TURN")~=Game.GetCurrentGameTurn() then ResetLedger(object) end
    Set("PENDING","PLAYER_SHORE");Set("P_SHORE_KIND",source.kind)
    Set("P_SHORE_AI",ai==true)
    Set("P_SHORE_OWNER",owner);Set("P_SHORE_ID",source.id);Set("P_SHORE_SERIAL",serial)
    Set("PENDING_TURN",Game.GetCurrentGameTurn());Set("PENDING_VERTEX",S("VERTEX"))
    Set("PENDING_DAMAGE",S("DAMAGE"));Set("PENDING_NATIVE",source.native)
    Set("P_SHORE_X",source.x);Set("P_SHORE_Y",source.y)
    Set("P_SHORE_CUSTOM",source.custom)
    if source.kind=="CITY" then
        if object:GetProperty("RN_E2_PLAYER_CITY_ATTACHED")~=true then
            -- The original fixture city already has this exact modifier.
            if object:GetOwner()~=Get("ENEMY") or object:GetID()~=Get("CITY_ID") then
                object:AttachModifierByID("RN_AQ_CITY_SPENT_MODIFIER")
            end
            object:SetProperty("RN_E2_PLAYER_CITY_ATTACHED",true)
        end
        Set("P_SHORE_ACTOR_DAMAGE",Centre(object):GetDamage(DefenseTypes.DISTRICT_GARRISON))
        Map.GetPlot(source.x,source.y):SetProperty("RN_AQ_CITY_SPENT",1)
    else
        Set("P_SHORE_MOVES",source.moves);Set("P_SHORE_REMAINING",source.attacks)
        Set("P_SHORE_ACTOR_DAMAGE",object:GetDamage())
        SetSpentAttacks(object,ai and 1 or source.capacity-source.attacks+1)
    end
    RememberPlayerActor(source.kind,object)
    print("[RN PLAYER SHORE] PREPARE source="..source.kind..":"..owner..":"..source.id
        .." serial="..tostring(serial).." ai="..tostring(ai==true))
    Message("正在同步本次射击额度")
end
local function PlayerShoreShot(owner,params)
    local serial=params.Serial
    if type(serial)~="number" or serial<=(Get("COMBAT_ACK") or 0) then return end
    if Get("PENDING")~=nil then DenyPlayerShot(serial,"正在处理上一个行动");return end
    if params.SourceOwner~=owner or params.TargetKind~="RIVER" or params.TargetOwner~=Get("OWNER")
        or params.TargetID~=shipID or RN_RiverGraph.VertexID(params.TargetVertex)~=S("VERTEX") then
        DenyPlayerShot(serial,"攻击来源或目标河船已变化");return
    end
    local source,target,object=R.ReadShoreAttack(Get,Graph(),params.SourceKind,owner,params.SourceID)
    local evaluation=R.EvaluateShoreAttack(source,target)
    if not evaluation.allowed then DenyPlayerShot(serial,evaluation.reason);return end
    ReserveShoreShot(source,object,serial,false)
end
local function CityAttackStrength(district)
    local city=district:GetCity()
    local read=ExposedMembers.RN_CityAttack
    local value=read and read(city:GetOwner(),city:GetID()) or nil
    if value==nil or value.owner~=city:GetOwner() or value.id~=city:GetID()
        or value.turn~=Game.GetCurrentGameTurn() or value.x~=city:GetX() or value.y~=city:GetY()
        or value.district~=district:GetID() or type(value.strength)~="number" then return nil end
    return value.strength
end
local function FinishPlayerShore(owner,params)
    if Get("PENDING")~="PLAYER_SHORE" or owner~=Get("P_SHORE_OWNER") then return end
    local kind,id=Get("P_SHORE_KIND"),Get("P_SHORE_ID")
    local ai=Get("P_SHORE_AI")==true
    local source,target,object=R.ReadShoreAttack(Get,Graph(),kind,owner,id)
    local valid=object~=nil and Players[owner]:IsTurnActive()
        and Game.GetCurrentGameTurn()==Get("PENDING_TURN") and S("VERTEX")==Get("PENDING_VERTEX")
        and S("DAMAGE")==Get("PENDING_DAMAGE") and source.x==Get("P_SHORE_X") and source.y==Get("P_SHORE_Y")
        and source.native==Get("PENDING_NATIVE") and source.custom==Get("P_SHORE_CUSTOM")
    if not valid then Halt("玩家射击两步之间实际来源、目标或回合改变");return end
    local evaluation=R.EvaluateShoreAttack(source,target)
    if not evaluation.allowed then Halt("玩家射击同步重读拒绝："..evaluation.reason);return end
    if kind=="CITY" then
        if ai then
            params={CityOwner=owner,CityID=id,CityTurn=Game.GetCurrentGameTurn(),CityStrength=CityAttackStrength(Centre(object))}
        end
        if source.spent~=1 or Centre(object):GetDamage(DefenseTypes.DISTRICT_GARRISON)~=Get("P_SHORE_ACTOR_DAMAGE")
            or params.CityOwner~=owner or params.CityID~=id or params.CityTurn~=Game.GetCurrentGameTurn()
            or type(params.CityStrength)~="number" then Halt("当前城市修正或实时强度桥接不匹配");return end
        source.attack=params.CityStrength
    else
        if object:GetDamage()~=Get("P_SHORE_ACTOR_DAMAGE")
            or (not ai and (source.moves~=Get("P_SHORE_MOVES") or source.attacks~=Get("P_SHORE_REMAINING"))) then
            Halt("岸军同步前实际状态改变");return
        end
        if not ai then UnitManager.RestoreUnitAttacks(object) end
        print("[RN PLAYER SHORE] UNIT_COUNTER owner="..owner.." id="..id.." remaining="..object:GetAttacksRemaining())
        local expected=ai and source.capacity-1 or Get("P_SHORE_REMAINING")-1
        if object:GetAttacksRemaining()~=expected
            or object:GetMovesRemaining()~=source.moves then
            Halt("己方岸军真实攻击次数同步未通过");return
        end
    end
    if kind=="UNIT" then
        if not source.moveAfterAttack and object:GetAttacksRemaining()==0 then
            object:ChangeMovesRemaining(-object:GetMovesRemaining())
        end
        if UnitManager.RN_RecordRiverAttack~=nil and UnitManager.RN_RecordRiverAttack(owner,id)~=0 then
            Halt("原生射击治疗资格同步失败");return
        end
    end
    local extra=Game.GetRandNum(Parameter("COMBAT_MAX_EXTRA_DAMAGE")+1,"RN E2 combat")
    local damage=R.ShoreDamageAt(source,target,extra)
    SS("DAMAGE",S("DAMAGE")+damage);SS("XP",S("XP")+Parameter("EXPERIENCE_COMBAT_RANGED"))
    local killed=S("DAMAGE")>=S("MAX_DAMAGE")
    if kind=="UNIT" then
        local xp=Parameter("EXPERIENCE_COMBAT_RANGED")+Parameter("EXPERIENCE_COMBAT_ATTACKER_BONUS")
        if killed then xp=xp+Parameter("EXPERIENCE_KILL_BONUS") end
        object:GetExperience():ChangeExperience(xp)
        if killed and R.UnitPromotion(object,"PROMOTION_BOARDING") then
            Players[owner]:GetTreasury():ChangeGoldBalance(R.BoardingGold(target.combat))
        end
    end
    object:SetProperty("RN_E2_CUSTOM",source.custom+1)
    if killed then RiverDeath() end
    Set("COMBAT_TARGET_NAME",S("NAME"));Set("COMBAT_DAMAGE",damage)
    if ai then Set("AI_FINISHED",(Get("AI_FINISHED") or 0)+1)
    else Set("COMBAT_OK",true);Set("COMBAT_ACK",Get("P_SHORE_SERIAL")) end
    Set("PENDING",nil);Set("P_SHORE_AI",false)
    print("[RN PLAYER SHORE] DONE source="..kind..":"..owner..":"..id.." turn="..Game.GetCurrentGameTurn()
        .." damage="..damage.." river_damage="..S("DAMAGE").." native="..source.native.." custom="..(source.custom+1)
        .." ai="..tostring(ai).." attack="..source.attack)
    Message("河船受到"..damage.."伤害；攻击者本回合共享射击额度已扣除")
end
local function BestOrdinaryShot(owner,best)
    local player=Players[owner]
    if S("PHASE")~="RIVER" or owner==Get("OWNER") or player:IsHuman()
        or not player:GetDiplomacy():IsAtWarWith(Get("OWNER")) or not R.RiverDetected(Get,Graph(),owner) then return best end
    local candidates={}
    -- Supported naval ranges reach three; a stock range promotion can add one.
    for plotID in pairs(R.Coverage(Vertex().plots,3)) do
        local plot=Map.GetPlotByIndex(plotID)
        local city=CityManager.GetCityAt(plot:GetX(),plot:GetY())
        if city~=nil and city:GetOwner()==owner then candidates[#candidates+1]={kind="CITY",id=city:GetID()} end
        for _,unit in ipairs(Units.GetUnitsInPlot(plot:GetX(),plot:GetY())) do
            if unit:GetOwner()==owner and (GameInfo.Units[unit:GetType()].UnitType=="UNIT_CROSSBOWMAN"
                or R.SeaCombatUnit(unit)) then
                candidates[#candidates+1]={kind="UNIT",id=unit:GetID()}
            end
        end
    end
    table.sort(candidates,function(a,b) if a.kind==b.kind then return a.id<b.id end;return a.kind<b.kind end)
    for _,candidate in ipairs(candidates) do
        local source,target,object=R.ReadShoreAttack(Get,Graph(),candidate.kind,owner,candidate.id,CityAttackStrength)
        local evaluation=R.EvaluateShoreAttack(source,target,true)
        print("[RN ORDINARY AI] CANDIDATE owner="..owner.." kind="..candidate.kind.." id="..candidate.id
            .." ship="..shipID.." vertex="..S("VERTEX").." allowed="..tostring(evaluation.allowed)
            .." minimum="..tostring(evaluation.minimum).." reason="..tostring(evaluation.reason))
        if evaluation.allowed and source.attack~=nil and (best==nil or evaluation.minimum>best.damage) then
            best={shipID=shipID,source=source,object=object,damage=evaluation.minimum}
        end
    end
    return best
end
local function HealRiverShip(turn)
    local damage=S("DAMAGE")
    if damage<=0 or S("MOVED_TURN")==turn then return end
    local promotions=R.StoredPromotions(Get)
    if not promotions or (S("ATTACKED_TURN")==turn and not promotions.PROMOTION_DECK_CREWS) then return end
    local unitType=S("UNIT_TYPE")
    local resource=GameInfo.Units_XP2 and GameInfo.Units_XP2[unitType]
    local resourceType=resource and resource.ResourceMaintenanceType
    if resourceType and Players[Get("OWNER")]:GetResources():GetResourceAmount(resourceType)
        < Parameter("STRATEGIC_RESOURCE_MINIMUM_FOR_UNIT_HEALING") then return end
    local healing=R.RiverHealing(unitType,Get("OWNER"),Vertex(),promotions)
    if healing>0 then SS("DAMAGE",math.max(0,damage-healing)) end
end
local function OnTurn(id)
    if Get("INITIALIZED") ~= true or Get("HALTED") then return end
    if Get("PENDING") ~= nil then Halt("河船行动尚未完成时进入下一回合");return end
    if id~=Get("OWNER") then return end
    local unit = Ship()
    if unit~=nil then SetSpentAttacks(unit,0) end
    if S("TURN") ~= Game.GetCurrentGameTurn() then
        if S("PHASE")=="RIVER" and S("TURN")~=nil then HealRiverShip(S("TURN")) end
        SS("TURN",Game.GetCurrentGameTurn())
        if S("PHASE") == "RIVER" then
            local _,extra=R.RiverAdmiralBonus(Get,Graph())
            SS("ADMIRAL_TURN_MOVE",extra)
            SS("MOVES",S("MAX_MOVES")+extra);SS("ATTACKS",S("MAX_ATTACKS"))
        end
    end
end
local function EnemyRiverShot()
    local best,bestDamage
    local function Compare(kind,owner,id,vertex)
        local source,target=R.ReadRiverAttack(Get,Graph(),kind,owner,id,vertex)
        local evaluation=R.EvaluateRiverAttack(source,target)
        if evaluation.allowed and (bestDamage==nil or evaluation.minimum>bestDamage) then
            best,bestDamage=target,evaluation.minimum
        end
    end
    for id=1,F.Count() do
        local owner=F.Get(id,"OWNER")
        if owner~=nil and owner~=Get("OWNER") and F.Get(id,"S_PHASE")=="RIVER" then
            Compare("RIVER",owner,id,RN_RiverGraph.VertexID(F.Get(id,"S_VERTEX")))
        end
    end
    local plots=R.RiverCoverage(Vertex(),S("RANGE"))
    for id in pairs(plots) do
        local plot=Map.GetPlotByIndex(id)
        if plot:IsWater() then
            for _,unit in ipairs(Units.GetUnitsInPlot(plot:GetX(),plot:GetY())) do
                if unit:GetOwner()~=Get("OWNER") and R.SeaShip(unit) then
                    Compare("UNIT",unit:GetOwner(),unit:GetID())
                end
            end
        end
    end
    if best~=nil then
        print("[RN RIVER DUEL] AI source="..Get("OWNER")..":"..shipID.." target="..best.owner..":"..best.id.." kind="..best.kind
            .." turn="..Game.GetCurrentGameTurn())
        return RiverShotTarget(best.kind,best.owner,best.id,best.vertex)
    end
end

-- Seek a legal shot from a reachable vertex using the same rules as execution.
local function AIReachableShot(owner,from,unitType,moves,range,read,sea,moveBudget)
    local river,mouths=Graph(),R.Mouths(Get)
    local visibility,diplomacy=PlayersVisibility[owner],Players[owner]:GetDiplomacy()
    local queue,cost={from},{[from]=0}
    local best,head=nil,1
    while head<=#queue do
        local vertex=queue[head];head=head+1
        local spent=cost[vertex]
        if mouths[vertex]==nil then
            local function State(key)
                if key=="S_VERTEX" then return vertex end
                if key=="S_MOVES" then return moves-spent end
                return read(key)
            end
            local function Consider(kind,object,index)
                local other=object:GetOwner()
                if other==owner or not diplomacy:IsAtWarWith(other)
                    or (sea~=nil and Map.GetPlotDistance(sea,index)<=range) then return end
                local source,target=R.ReadRiverAttack(State,river,kind,other,object:GetID())
                local result=R.EvaluateRiverAttack(source,target)
                if not result.allowed then return end
                local damage=result.minimum
                if result.cityMelee then
                    -- Rank eligible cities here; the engine still resolves the actual hit.
                    local strength=R.Wounded(source.combat,source.damage,source.maximum)
                    damage=R.DamageAt(strength,target.defense,0)
                end
                if damage<=0 then return end
                local better=best==nil or damage>best.damage
                if best and damage==best.damage then
                    better=spent<best.cost or (spent==best.cost and vertex<best.vertex)
                end
                if better then
                    best={kind=kind,owner=other,id=object:GetID(),vertex=vertex,cost=spent,damage=damage}
                end
            end
            if range==0 then
                if sea==nil then
                    for id=1,F.Count() do
                        local defender=F.Get(id,"OWNER")
                        local at=RN_RiverGraph.VertexID(F.Get(id,"S_VERTEX"))
                        if defender~=nil and defender~=owner and F.Get(id,"S_PHASE")=="RIVER" then
                            local source,target=R.ReadRiverAttack(State,river,"RIVER",defender,id,at)
                            local result=R.EvaluateRiverAttack(source,target)
                            if result.allowed and result.minimum>0 and (not best or result.minimum>best.damage) then
                                best={kind="RIVER",owner=defender,id=id,vertex=vertex,
                                    targetVertex=at,cost=spent,damage=result.minimum}
                            end
                        end
                    end
                end
                if ExposedMembers.RN_CityMeleeReady and R.RiverCityMeleeType(unitType) then
                    for _,index in ipairs(river.vertices[vertex].plots) do
                        if visibility:IsVisible(index) then
                            local plot=Map.GetPlotByIndex(index)
                            local city=Cities.GetCityInPlot(plot:GetX(),plot:GetY())
                            if city then Consider("CITY",city,index) end
                        end
                    end
                end
            else
                local indices={}
                for index in pairs(R.RiverCoverage(river.vertices[vertex],range)) do
                    if visibility:IsVisible(index) then indices[#indices+1]=index end
                end
                table.sort(indices)
                for _,index in ipairs(indices) do
                    local plot=Map.GetPlotByIndex(index)
                    if plot:IsCity() then
                        local city=Cities.GetCityInPlot(plot:GetX(),plot:GetY())
                        if city then Consider("CITY",city,index) end
                    end
                    for _,unit in ipairs(Units.GetUnitsInPlot(plot:GetX(),plot:GetY())) do
                        if R.SeaShip(unit) or unit:GetType()==GameInfo.Units.UNIT_CROSSBOWMAN.Index then
                            Consider("UNIT",unit,index)
                        end
                    end
                end
            end
        end
        if spent+R.EdgeCost<moves and (moveBudget==nil or spent+R.EdgeCost<=moveBudget) then
            for _,key in ipairs(river.vertices[vertex].edges) do
                local edge=river.edges[key]
                local nextVertex=edge.a==vertex and edge.b or edge.a
                if cost[nextVertex]==nil and RouteEdgeAllowed(edge,owner) and R.Gate(edge,unitType) then
                    cost[nextVertex]=spent+R.EdgeCost
                    queue[#queue+1]=nextVertex
                end
            end
        end
    end
    return best
end

local function AIExitHeading(vertex, sea)
    local width=Map.GetGridSize()
    local dx,dy=0,0
    for _,index in ipairs(vertex.plots) do
        local plot=Map.GetPlotByIndex(index)
        local offset=sea:GetX()-plot:GetX()
        if offset>width/2 then offset=offset-width
        elseif offset< -width/2 then offset=offset+width end
        dx=dx+offset+(sea:GetY()%2-plot:GetY()%2)/2
        dy=dy+(sea:GetY()-plot:GetY())*math.sqrt(3)/2
    end
    return math.atan(dy/(dx==0 and 0.0000001 or dx))+(dx<0 and math.pi or 0)
end

local function AINavigateRiver()
    if EnemyRiverShot() then return end
    local owner,unitType,moves=Get("OWNER"),S("UNIT_TYPE"),S("MOVES")
    local moveBudget=R.RiverMoveBudget(Get)
    local from,range=S("VERTEX"),S("RANGE")
    local target
    target=AIReachableShot(owner,from,unitType,moves,range,Get,nil,moveBudget)
    if target then
        if from~=target.vertex then
            Move(target.vertex)
            if S("VERTEX")~=target.vertex then return end
            print("[RN AI NAVIGATION] reroute owner="..owner.." from="..from.." destination="..target.vertex)
        end
        RiverShotTarget(target.kind,target.owner,target.id,target.targetVertex)
        return
    end
    if moveBudget==0 then return end
    if UnitManager.RN_RestoreRiverShip==nil or not R.ExitTypeReady(UnitManager,unitType) then return end
    local river,mouths=Graph(),R.Mouths(Get)
    local best
    for _,index in pairs(mouths) do
        local sea=Map.GetPlotByIndex(index)
        if PlayersVisibility[owner]:IsRevealed(index) and R.ExitSeaAvailable(sea,owner,unitType) then
            local plan=R.MouthPlan(river,mouths,index,from,unitType,math.huge,true,KnownToOwner)
            if plan and (best==nil or plan.cost<best.cost or (plan.cost==best.cost and index<best.sea)) then best=plan end
        end
    end
    if best==nil and UnitManager.RN_PlaceRiverShipInCity~=nil then
        for _,index in ipairs(river.vertices[from].plots) do
            local city=Map.GetPlotByIndex(index)
            local plan=R.CityPlan(river,city,from,unitType,moves,owner,KnownToOwner)
            if plan and R.ExitSeaAvailable(city,owner,unitType,true) then best=plan;break end
        end
    end
    if best==nil then return end
    if best.cost>moves then
        for i=math.min(#best.vertices-1,moves+1),2,-1 do
            if mouths[best.vertices[i]]==nil then Move(best.vertices[i]);return end
        end
        return
    end
    local sea=Map.GetPlotByIndex(best.sea)
    local heading=AIExitHeading(river.vertices[best.mouth],sea)
    Exit({SeaPlot=best.sea,ExitHeading=heading})
    if S("PHASE")=="EXIT" then
        Finish()
        print("[RN AI NAVIGATION] exit owner="..owner.." sea="..best.sea.." phase="..S("PHASE"))
    end
end

local function AIApproachStep(unit,sea,mouthSea,visibility)
    if sea==mouthSea then return nil end
    local maximum=unit:GetMaxMoves()
    if Map.GetPlotDistance(sea,mouthSea)>maximum then return nil end
    local path=UnitManager.GetMoveToPath(unit,mouthSea)
    if type(path)~="table" or #path<2 or #path-1>maximum
        or path[1]~=sea or path[#path]~=mouthSea then return nil end
    for _,index in ipairs(path) do
        if not visibility:IsRevealed(index) or not Map.GetPlotByIndex(index):IsWater() then return nil end
    end
    local step=path[2]
    if Map.GetPlotDistance(sea,step)==1
        and R.ExitSeaAvailable(Map.GetPlotByIndex(step),unit:GetOwner(),GameInfo.Units[unit:GetType()].UnitType) then
        return step,#path-1
    end
end

local function AINavigateFromSea(owner)
    if UnitManager.RN_GetUnitLevel==nil or UnitManager.RN_RestoreRiverShip==nil then return end
    local player=Players[owner]
    local visibility=PlayersVisibility[owner]
    local mouths,river=R.Mouths(Get),Graph()
    local best
    for _,unit in player:GetUnits():Members() do
        local definition=GameInfo.Units[unit:GetType()]
        local range=unit:GetRange()
        local unitType=definition.UnitType
        local origin=(range>0 or R.RiverMeleeType(unitType)) and R.EntryType(unitType) and Map.GetPlot(unit:GetX(),unit:GetY())
        local city=origin and R.RiverCity(river,origin,owner) and R.CityShipType(unitType)
        local canSeekFromSea=range>0 or (ExposedMembers.RN_CityMeleeReady and R.RiverCityMeleeType(unitType))
        if origin and (city or (canSeekFromSea and origin:IsWater())) and unit:GetAttacksRemaining()>0
            and unit:GetMovementMovesRemaining()>0 and R.EntryUnit(unit)
            and R.ExitTypeReady(UnitManager,definition.UnitType) then
            local nativeID,sea=unit:GetID(),origin:GetIndex()
            local level=UnitManager.RN_GetUnitLevel(owner,nativeID)
            local slot=F.EntryID(owner,nativeID)
            local status=F.Get(slot,"S_PHASE")
            if level and status~="EXIT" and not F.Get(slot,"HALTED") and F.Get(slot,"PENDING")==nil
                and F.Get(slot,"RN_AI_EXIT_TURN")~=Game.GetCurrentGameTurn() then
                local formation=unit:GetMilitaryFormation()
                local promotions,promotionCount=Promotions(unit)
                local stats={OWNER=owner,S_PHASE="RIVER",S_UNIT_TYPE=unitType,S_LEVEL=level,
                    S_ATTACKS=unit:GetAttacksRemaining(),S_DAMAGE=unit:GetDamage(),S_COMBAT=unit:GetCombat(),
                    S_MAX_DAMAGE=unit:GetMaxDamage(),S_RANGED=unit:GetRangedCombat(),S_RANGE=range,
                    S_PROMOTION_COUNT=promotionCount,S_PROMOTIONS=promotions,S_FORMATION=formation,BASE_FORMATION=formation}
                local function Read(key) return stats[key] end
                local function Prefer(entry,attack,distance,step,mouth)
                    if attack==nil then return end
                    local better=best==nil or distance<best.distance
                    if best and distance==best.distance then
                        better=attack.damage>best.attack.damage or (attack.damage==best.attack.damage
                            and (nativeID<best.id or (nativeID==best.id and mouth<best.mouth)))
                    end
                    if better then
                        best={unit=unit,id=nativeID,slot=slot,sea=sea,mouth=mouth,entry=entry,
                            distance=distance,step=step,attack=attack,level=level}
                    end
                end
                if city then
                    local budget=unit:GetMovementMovesRemaining()
                    for _,edgeID in ipairs(river.byPlot[sea]) do
                        local edge=river.edges[edgeID]
                        for _,entry in ipairs({edge.a,edge.b}) do
                            local plan=WithShip(slot,R.CityPlan,river,origin,entry,unitType,budget,owner,
                                function(approach) return RouteEdgeAllowed(approach,owner) end)
                            if plan and budget>plan.cost then
                                local attack=WithShip(slot,AIReachableShot,owner,entry,unitType,
                                    budget-plan.cost,range,Read)
                                Prefer(entry,attack,0,nil,entry)
                            end
                        end
                    end
                else
                    for raw,index in pairs(mouths) do
                        local mouth=RN_RiverGraph.VertexID(raw)
                        if river.vertices[mouth] and visibility:IsRevealed(index)
                            and R.KnownVertex(river,river.vertices[mouth],visibility) then
                            local step,distance
                            if index==sea then distance=0
                            elseif UnitManager.MoveUnit and UnitManager.GetMoveToPath
                                and R.ExitSeaAvailable(Map.GetPlotByIndex(index),owner,definition.UnitType) then
                                step,distance=AIApproachStep(unit,sea,index,visibility)
                            end
                            if distance~=nil then
                                local budget=distance==0 and unit:GetMovementMovesRemaining() or unit:GetMaxMoves()
                                local attack=WithShip(slot,AIReachableShot,owner,mouth,unitType,budget,range,Read,index)
                                Prefer(attack and attack.vertex,attack,distance,step,mouth)
                            end
                        end
                    end
                end
            end
        end
    end
    if best==nil then return end
    if best.step then
        local destination=Map.GetPlotByIndex(best.step)
        UnitManager.MoveUnit(best.unit,destination:GetX(),destination:GetY())
        local actual=Map.GetPlot(best.unit:GetX(),best.unit:GetY()):GetIndex()
        print("[RN AI NAVIGATION] approach owner="..owner.." native="..best.id.." from="..best.sea
            .." expected="..best.step.." actual="..actual.." moves="..best.unit:GetMovementMovesRemaining())
        return
    end
    WithShip(best.slot,function()
        Enter({NativeUnitID=best.id,NativeLevel=best.level,Vertex=best.entry},owner)
        if S("PHASE")=="RIVER" and Get("DELETED_ID")==best.id then
            print("[RN AI NAVIGATION] enter owner="..owner.." native="..best.id.." vertex="..S("VERTEX"))
            if S("VERTEX")~=best.attack.vertex then Move(best.attack.vertex) end
            if S("VERTEX")==best.attack.vertex then
                RiverShotTarget(best.attack.kind,best.attack.owner,best.attack.id,best.attack.targetVertex)
                if S("PHASE")=="RIVER" and S("ATTACKS")>0 and S("ATTACKS")<S("MAX_ATTACKS") then AINavigateRiver() end
            end
        end
    end)
end
local function OnTurnReady(id)
    if id==Get("OWNER") and S("PHASE")=="RIVER" and S("UNIT_TYPE")=="UNIT_HERO_SINBAD" then
        local hero=RiverHero()
        if hero==nil then RiverDeath(true)
        else
            hero:ChangeMovesRemaining(-hero:GetMovesRemaining())
            print("[RN SINBAD] TURN_READY native_moves="..hero:GetMovesRemaining()
                .." river_moves="..S("MOVES"))
        end
    end
    if id==Get("OWNER") then
        local carrier=RiverCarrier()
        if carrier then carrier:ChangeMovesRemaining(-carrier:GetMovesRemaining()) end
    end
    if Get("INITIALIZED")==true and not Get("HALTED") and Get("PENDING")=="PLAYER_SHORE"
        and Get("P_SHORE_AI")==true and Get("P_SHORE_OWNER")==id then FinishPlayerShore(id) end
end
local function CoastalRaid(owner,params)
    local serial=(Get("COMBAT_ACK") or 0)+1
    if params.Serial~=serial then return end
    Set("COMBAT_ACK",serial);Set("COMBAT_OK",false)
    if Get("PENDING")~=nil or Get("HALTED") or not Players[owner]:IsTurnActive()
        or not R.RaiderCanRaid(Get) or UnitManager.RN_CoastalRaidRiver==nil then
        Message("DENIED: 当前无法执行河上沿岸劫掠");return
    end
    local plot=R.CorsairRaidPlot(owner,Graph().vertices[S("VERTEX")],params.Actor)
    if plot==nil then Message("DENIED: 目标必须是可见、无人占位的敌方相邻岸上改良设施");return end
    local oldMoves,oldDamage=S("MOVES"),S("DAMAGE")
    local definition=GameInfo.Units[S("UNIT_TYPE")]
    local promotions=R.StoredPromotions(Get)
    local loot=promotions and promotions.PROMOTION_LOOT and GameInfo.UnitPromotions.PROMOTION_LOOT.Index or -1
    local result,rawMoves,damage,remains=UnitManager.RN_CoastalRaidRiver(owner,definition.Index,
        plot:GetX(),plot:GetY(),oldMoves,oldDamage,loot)
    if result~=257 or not plot:IsImprovementPillaged() then
        if plot:IsImprovementPillaged() or remains==1 then Halt("沿岸劫掠未完整结算")
        else Message("DENIED: 原版沿岸劫掠未执行") end
        return
    end
    if remains~=0 or rawMoves<0 or rawMoves>oldMoves*256 or rawMoves%256~=0
        or damage<0 or damage>S("MAX_DAMAGE") then
        Halt("沿岸劫掠原生状态异常");return
    end
    SS("DAMAGE",damage);SS("MOVES",rawMoves/256);SS("MOVED_TURN",Game.GetCurrentGameTurn())
    Set("COMBAT_OK",true)
    Message("RAID 地块="..plot:GetIndex().." 伤害="..oldDamage.."→"..damage
        .." 移动="..oldMoves.." 攻击余次="..S("ATTACKS"))
end
local function PlayerRiverAirAttack(owner,params)
    if params.Serial~=(Get("COMBAT_ACK") or 0)+1 or params.SourceOwner~=owner
        or params.TargetOwner~=Get("OWNER") or params.TargetID~=shipID
        or RN_RiverGraph.VertexID(params.TargetVertex)~=S("VERTEX") then return end
    Set("COMBAT_ACK",params.Serial);Set("COMBAT_OK",false)
    local attack,plane=R.ReadRiverAirAttack(Get,Graph(),owner,params.SourceID)
    if not attack.allowed then Message("DENIED: "..(attack.reason or "目标不可用"));return end
    local old=S("DAMAGE")
    local definition=GameInfo.Units[S("UNIT_TYPE")]
    local hit,_,modifier,damage,remaining,xp=UnitManager.RN_ResolveRiverAirCombat(owner,plane:GetID(),
        Get("OWNER"),definition.Index,attack.tile:GetX(),attack.tile:GetY(),old,attack.promotion,attack.formation)
    if hit==nil then Message("DENIED: 原版空袭未能开始");return end
    if damage~=math.min(S("MAX_DAMAGE"),old+hit) or (remaining>=0 and remaining~=attack.attacksAfter) then
        Halt("原版空袭返回的伤害或攻击额度不一致");return
    end
    SS("DAMAGE",damage);SS("XP",S("XP")+xp)
    if damage>=S("MAX_DAMAGE") then RiverDeath() end
    Set("COMBAT_OK",true)
    Message("空袭河船：伤害"..(damage-old).."，防御修正"..modifier
        ..(remaining<0 and "，飞机损失" or "，飞机攻击余次"..remaining))
end
local function Request(owner, params)
    if Get("INITIALIZED")~=true then return end
    if R.Ordinary and params.Action == "enter" then
        if not Get("HALTED") and Get("PENDING") == nil then Enter(params,owner) end
        return
    end
    if params.Action=="shoreCombat" then PlayerShoreShot(owner,params);return end
    if params.Action=="shoreFinish" then FinishPlayerShore(owner,params);return end
    if params.Action=="airCombat" then PlayerRiverAirAttack(owner,params);return end
    if owner~=Get("OWNER") then return end
    if S("PHASE")=="RIVER" and S("UNIT_TYPE")=="UNIT_HERO_SINBAD" then
        local hero=RiverHero()
        if hero==nil or hero:GetProperty(lifespanKey)==0 then RiverDeath(true);return end
    end
    if params.Action=="sinbadExpired" then return end
    if params.Action=="coastalRaid" then CoastalRaid(owner,params);return end
    if params.Action == "combat" then PlayerRiverShot(owner,params);return end
    if Get("HALTED") then return end
    if Get("PENDING")=="RETIRE" then
        if params.Action=="retireCancel" then CancelAdmiralRetirement(owner) end
        return
    end
    if Get("PENDING") ~= nil and params.Action ~= "finish" then Message("DENIED: 上一项行动仍在结算"); return end
    if params.Action == "move" then Move(params.Vertex)
    elseif params.Action == "exit" then Exit(params)
    elseif params.Action == "retire" then StageAdmiralRetirement(owner)
    elseif params.Action == "finish" then
        Finish()
    elseif params.Action == "delete" then
        if S("PHASE")=="RIVER" and Players[owner]:IsTurnActive()
            and GameInfo.Units[S("UNIT_TYPE")].FormationClass=="FORMATION_CLASS_NAVAL" then
            RiverDeath(false, "已删除河船")
        end
    elseif params.Action == "skip" then
        if S("PHASE")~="RIVER" or not Players[owner]:IsTurnActive() then Message("DENIED: 当前不能略过河船");return end
        SS("SKIP_TURN",Game.GetCurrentGameTurn());Message("河船本回合已略过；移动与攻击余额未改变，可重新选中行动")
    end
end
local function OnCombat(result)
    if not Get("INITIALIZED") then return end
    local attacker = result[CombatResultParameters.ATTACKER][CombatResultParameters.ID]
    local player=Players[attacker.player]
    if player==nil then return end
    local object,key
    if attacker.type==ComponentType.UNIT then
        object=player:GetUnits():FindID(attacker.id)
        if object==nil then return end
        if R.SeaCombatUnit(object) then
            key="SEA"
        elseif GameInfo.Units[object:GetType()].UnitType=="UNIT_CROSSBOWMAN" then key="ARCHER"
        else return end
    elseif attacker.type==ComponentType.DISTRICT then
        local district=player:GetDistricts():FindID(attacker.id)
        if district~=nil then object=district:GetCity() end
        if object==nil or Centre(object):GetID()~=attacker.id then return end
        key="CITY"
    else return end
    local fixed=attacker.player==Get("ENEMY") and ((key=="ARCHER" and attacker.id==Get("ARCHER_ID"))
        or (key=="CITY" and attacker.id==Get("CITY_DISTRICT_ID")))
    if not fixed and key~="SEA" then
        if S("PHASE")~="RIVER" or attacker.player==Get("OWNER")
            or not player:GetDiplomacy():IsAtWarWith(Get("OWNER")) then return end
        if key=="ARCHER" and Promotions(object)~="" then return end
        local range=key=="CITY" and 2 or object:GetRange()
        if not R.ShoreTargetAllowed(Map.GetPlot(object:GetX(),object:GetY()),range,Vertex(),object:GetOwner()) then return end
    end
    if object:GetProperty("RN_E2_TURN")~=Game.GetCurrentGameTurn() then ResetLedger(object) end
    object:SetProperty("RN_E2_NATIVE",object:GetProperty("RN_E2_NATIVE")+1)
    local capacity=key=="SEA" and R.AttackLimit(object) or 1
    if (fixed or object:GetProperty("RN_E2_CUSTOM")>0)
        and object:GetProperty("RN_E2_NATIVE")+object:GetProperty("RN_E2_CUSTOM")>capacity then Halt(key.."合计攻击超额") end
    print("[RN E2] NATIVE_COMBAT "..key.." owner="..attacker.player.." id="..object:GetID()
        .." native="..object:GetProperty("RN_E2_NATIVE"))
    return true
end
local function DispatchRequest(owner, params)
    local id = params.ShipID or 1
    if params.Action == "enter" then
        if type(params.NativeUnitID) ~= "number" then return end
        id = F.EntryID(owner, params.NativeUnitID)
    elseif type(id) ~= "number" or id % 1 ~= 0 or id < 1 or id > F.Count() then
        return
    end
    WithShip(id, Request, owner, params)
end
local function AdvanceFleetTurn(player)
    for id = 1, F.Count() do
        WithShip(id, ClearPlayerCaps, player)
        WithShip(id, OnTurn, player)
    end
    -- Compare legal shots before reserving the single AI action for this turn.
    local best
    for id = 1, F.Count() do
        if F.Get(id, "HALTED") ~= true and F.Get(id, "PENDING") == nil then
            best=WithShip(id,BestOrdinaryShot,player,best)
        end
    end
    if best~=nil then
        WithShip(best.shipID,function()
            ResetLedger(best.object)
            ReserveShoreShot(best.source,best.object,nil,true)
            print("[RN ORDINARY AI] RESERVED owner="..player.." kind="..best.source.kind.." id="..best.source.id
                .." ship="..shipID.." vertex="..S("VERTEX").." minimum="..best.damage.." turn="..Game.GetCurrentGameTurn())
        end)
    end
end
local function FinishFleetTurn(player)
    for id = 1, F.Count() do WithShip(id, OnTurnReady, player) end
    if Players[player]:IsHuman() or not Players[player]:IsTurnActive() then return end
    for id=1,F.Count() do
        if F.Get(id,"OWNER")==player and F.Get(id,"S_PHASE")=="RIVER"
            and F.Get(id,"PENDING")==nil and not F.Get(id,"HALTED")
            and F.Get(id,"S_MOVES")>0 and (F.Get(id,"S_RANGE")>0 or R.RiverMeleeType(F.Get(id,"S_UNIT_TYPE"))) then
            WithShip(id,function()
                local before=S("ATTACKS")
                AINavigateRiver()
                if S("PHASE")=="RIVER" and S("ATTACKS")>0 and S("ATTACKS")<before then AINavigateRiver() end
            end)
            if F.Get(id,"S_PHASE")=="SEA" then
                Game:SetProperty(F.Key(id,"RN_AI_EXIT_TURN"),Game.GetCurrentGameTurn())
            end
        end
    end
    AINavigateFromSea(player)
end
local function RecordNativeCombat(result)
    for id = 1, F.Count() do
        if WithShip(id, OnCombat, result) then return end
    end
end
GameEvents.RN_E2Request.Add(DispatchRequest)
GameEvents.OnGreatPersonActivated.Add(OnAdmiralRetired)
GameEvents.PlayerTurnStarted.Add(AdvanceFleetTurn)
GameEvents.PlayerTurnStartComplete.Add(FinishFleetTurn)
Events.Combat.Add(RecordNativeCombat)
if not Get("INITIALIZED") then Set("INITIALIZED",true) end
