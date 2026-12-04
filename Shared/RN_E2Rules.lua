-- Shared river navigation rules for gameplay and UI.
include "RN_RiverGraph"
include "RN_VertexSight"
include "RN_FleetState"
RN_E2Rules = {}
local R = RN_E2Rules
local mapScript = MapConfiguration.GetValue("MAP_SCRIPT")
R.Ordinary = mapScript ~= "RiverNavigation_E2Lab.lua"
    and mapScript ~= "RiverNavigation_EdgeLab.lua" and mapScript ~= "RiverNavigation_AttackQuotaLab.lua"
R.NavigationEnabled = R.Ordinary
R.EdgeCost = 1
local requirements, depths = {}, {}
for row in GameInfo.RN_P1Parameters() do requirements[row.UnitType] = row end
for row in GameInfo.RN_DepthLevels() do depths[row.DepthGrade] = row.DepthM end

function R.Requirement(unitType)
    return requirements[unitType]
end

function R.Gate(edge, unitType)
    if unitType == "UNIT_GREAT_ADMIRAL" or unitType == "UNIT_HERO_SINBAD" then return true, "豁免" end
    if edge.depth_grade == nil or edge.effective_width_dm == nil then
        return false, "河段深度或航宽参数缺失"
    end
    local row = R.Requirement(unitType)
    if row == nil then return false, "无正式船只参数" end
    local depthOK = edge.depth_grade >= row.DepthGrade
    local widthOK = edge.effective_width_dm >= row.RequiredWidthDM
    if not depthOK and not widthOK then return false, "两项均不足", depthOK, widthOK end
    if not depthOK then return false, "不够深", depthOK, widthOK end
    if not widthOK then return false, "航道过窄", depthOK, widthOK end
    return true, "深宽均满足", depthOK, widthOK
end

function R.Coverage(plots, rings)
    local covered, frontier = {}, {}
    for _, id in ipairs(plots) do covered[id] = true; frontier[#frontier + 1] = id end
    for _ = 1, rings do
        local nextRing = {}
        for _, id in ipairs(frontier) do
            local plot = Map.GetPlotByIndex(id)
            for direction = 0, 5 do
                local adjacent = Map.GetAdjacentPlot(plot:GetX(), plot:GetY(), direction)
                if adjacent ~= nil and not covered[adjacent:GetIndex()] then
                    local other = adjacent:GetIndex()
                    covered[other] = true; nextRing[#nextRing + 1] = other
                end
            end
        end
        frontier = nextRing
    end
    return covered
end

function R.RiverCoverage(vertex, range)
    return R.Coverage(vertex.plots, math.max(0, range - 1))
end

function R.TouchCount(vertex, covered)
    local count = 0
    for _, id in ipairs(vertex.plots) do if covered[id] then count = count + 1 end end
    return count
end

local admiralEra, admiralAmount, navyEra = {}, {}, {}
local admiralRadius
if R.Ordinary then
    for row in GameInfo.GreatPersonIndividualBirthModifiers() do
        local era=row.ModifierId:match("^GREATPERSON_COMBAT_STRENGTH_AOE_(%u+)_SEA$")
        if era then admiralEra[row.GreatPersonIndividualType]=GameInfo.Eras["ERA_"..era].Index end
    end
    for argument in GameInfo.ModifierArguments() do
        if argument.Name=="Amount" then
            if argument.ModifierId=="GREAT_ADMIRAL_STRENGTH" then admiralAmount.strength=tonumber(argument.Value)
            elseif argument.ModifierId=="GREAT_ADMIRAL_MOVEMENT" then admiralAmount.moves=tonumber(argument.Value) end
        end
    end
    for argument in GameInfo.RequirementArguments() do
        if argument.RequirementId=="AOE_REQUIRES_OWNER_ADJACENCY" and argument.Name=="MaxDistance" then
            admiralRadius=tonumber(argument.Value)
            break
        end
    end
    for unit in GameInfo.Units() do
        if unit.Domain=="DOMAIN_SEA" and unit.Combat>0 then
            local tech=unit.PrereqTech and GameInfo.Technologies[unit.PrereqTech]
            local civic=unit.PrereqCivic and GameInfo.Civics[unit.PrereqCivic]
            local era=(tech and tech.EraType) or (civic and civic.EraType)
            if era then navyEra[unit.UnitType]=GameInfo.Eras[era].Index end
        end
    end
end

function R.RiverAdmiralBonus(get,graph)
    local era=navyEra[get("S_UNIT_TYPE")]
    if not era or not admiralRadius or get("S_PHASE")~="RIVER" then return 0,0 end
    local vertex=graph.vertices[get("S_VERTEX")]
    if not vertex then return 0,0 end
    local owner=get("OWNER")
    local covered
    for id=1,RN_FleetState.Count() do
        if RN_FleetState.Get(id,"OWNER")==owner and RN_FleetState.Get(id,"S_PHASE")=="RIVER"
            and RN_FleetState.Get(id,"S_UNIT_TYPE")=="UNIT_GREAT_ADMIRAL" then
            local individual=RN_FleetState.Get(id,"S_ADMIRAL")
            local person=individual and GameInfo.GreatPersonIndividuals[individual]
            local first=person and admiralEra[person.GreatPersonIndividualType]
            local position=graph.vertices[RN_RiverGraph.VertexID(RN_FleetState.Get(id,"S_VERTEX"))]
            if first and era>=first and era<=first+1 and position then
                if not covered then covered=R.Coverage(vertex.plots,admiralRadius) end
                if R.TouchCount(position,covered)>=2 then
                    return admiralAmount.strength or 0,admiralAmount.moves or 0
                end
            end
        end
    end
    return 0,0
end

function R.RiverTargetAllowed(source, range, target)
    return R.TouchCount(target, R.RiverCoverage(source, range)) >= 2
end

-- Integer-cell native LOS for real shore/city origins. The UI calls the
-- gameplay read-only bridge; it never supplies an allowed/denied verdict.
function R.PlotSight(plot, range, owner)
    local query=UnitManager.RN_QueryNativeSight or ExposedMembers.RN_SightQuery
    if query==nil then return nil,"原生格中心视线查询未加载" end
    local raw=query(owner,plot:GetX(),plot:GetY(),range)
    if raw==nil then return nil,"原生格中心视线查询未返回结果" end
    local entries=raw:match(" query=(.*)")
    if entries==nil then return nil,"原生格中心视线查询结果缺失" end
    local geometric=R.Coverage({plot:GetIndex()},range)
    local covered={}
    for value in entries:gmatch("(%d+):%d+") do
        local id=tonumber(value)
        if geometric[id] then covered[id]=true end
    end
    return covered
end

function R.RiverSight(vertex, range)
    return RN_VertexSight.FromVertex(vertex,R.RiverCoverage(vertex,range))
end

function R.ShoreTargetAllowed(plot, range, vertex, owner)
    local covered,reason=R.PlotSight(plot,range,owner)
    if covered==nil then return false,reason end
    return R.TouchCount(vertex,covered)>=1,"顶点未接触同时满足射程和视线的格"
end

function R.Path(graph, from, to, unitType, edgeFilter)
    from, to = RN_RiverGraph.VertexID(from), RN_RiverGraph.VertexID(to)
    if graph.vertices[from] == nil or graph.vertices[to] == nil then
        return nil, "当前河网缺少起点或目标端点，无法计算路径"
    end
    if from == to then return {} end
    local queue, previous = {from}, {[from] = false}
    local head, denied, filtered = 1, "目标顶点不可达", nil
    while head <= #queue do
        local current = queue[head]; head = head + 1
        for _, edgeID in ipairs(graph.vertices[current].edges) do
            local edge = graph.edges[edgeID]
            local other = edge.a == current and edge.b or edge.a
            -- Filter player-unknown edges before consulting their parameters.
            local allowed, reason = true, nil
            if edgeFilter ~= nil then allowed, reason = edgeFilter(edge) end
            if allowed then
                allowed, reason = R.Gate(edge, unitType)
                if not allowed then denied = reason end
            elseif reason ~= nil then
                filtered = reason
            end
            if allowed and previous[other] == nil then
                previous[other] = {vertex = current, edge = edgeID}
                if other == to then
                    local path, cursor = {}, to
                    while cursor ~= from do
                        table.insert(path, 1, previous[cursor].edge)
                        cursor = previous[cursor].vertex
                    end
                    return path
                end
                queue[#queue + 1] = other
            end
        end
    end
    return nil, filtered or denied or "目标顶点不可达"
end

-- One ordered path and one complete budget check for UI and gameplay.
function R.Plan(graph, from, to, unitType, moves, conversionCost, edgeFilter)
    from, to = RN_RiverGraph.VertexID(from), RN_RiverGraph.VertexID(to)
    local path, reason = R.Path(graph, from, to, unitType, edgeFilter)
    if path == nil then return nil, reason end
    local plan = {edges = path, vertices = {from}, cost = #path * R.EdgeCost + conversionCost}
    local current = from
    for _, id in ipairs(path) do
        local edge = graph.edges[id]
        current = edge.a == current and edge.b or edge.a
        plan.vertices[#plan.vertices + 1] = current
    end
    if moves < plan.cost then return nil, "本回合移动力不足", plan end
    return plan
end

function R.Mouths(get)
    if R.Ordinary then return Game:GetProperty("RN_ORDINARY_MOUTHS") or {} end
    local mouth,sea = get("MOUTH"),get("SEA")
    return mouth ~= nil and {[mouth]=sea} or {}
end

function R.MovementSight(graph, plan, unitType, sight)
    if R.Ordinary and UnitManager.RN_QueryNativeSight==nil and ExposedMembers.RN_SightQuery==nil then
        return false,"原生视线扩展未加载"
    end
    sight=sight or GameInfo.Units[unitType].BaseSightRange
    for _,id in ipairs(plan.vertices) do
        local covered,reason=R.RiverSight(graph.vertices[id],sight)
        if covered==nil then return false,reason end
    end
    return true
end

-- Several mouths may bind the same sea hex. Compare complete known routes,
-- with a stable tie-break, before publishing the chosen connection.
function R.MouthPlan(graph, mouths, sea, vertex, unitType, moves, exiting, edgeFilter)
    local riverVertex=RN_RiverGraph.VertexID(vertex)
    local ids = {}
    for id,bound in pairs(mouths) do
        if bound == sea then ids[#ids+1] = RN_RiverGraph.VertexID(id) end
    end
    table.sort(ids)
    local best,geometry,reason
    for _,mouth in ipairs(ids) do
        local from,to = mouth,riverVertex
        if exiting then from,to = riverVertex,mouth end
        -- Exiting from the mouth itself still spends one move.
        local transferCost = exiting and from==to and R.EdgeCost or 0
        local plan,denial,short = R.Plan(graph,from,to,unitType,moves,transferCost,edgeFilter)
        local route = plan or short
        if route ~= nil then
            route.mouth,route.sea = mouth,sea
            if plan ~= nil and (best == nil or plan.cost < best.cost) then best = plan end
            if geometry == nil or route.cost < geometry.cost then geometry = route end
        elseif reason == nil then reason = denial end
    end
    if best ~= nil then return best end
    if geometry ~= nil then return nil,"本回合移动力不足",geometry end
    return nil,reason or "此海格没有已知的合格入海口通路"
end

function R.InlandRiverBank(graph, plot)
    if not R.Ordinary or plot==nil or plot:IsWater() or graph.byPlot[plot:GetIndex()]==nil then return false end
    for direction=0,5 do
        local neighbour=Map.GetAdjacentPlot(plot:GetX(),plot:GetY(),direction)
        if neighbour~=nil and neighbour:IsWater() then return false end
    end
    return true
end

function R.RiverCity(graph, plot, owner)
    return plot~=nil and plot:IsCity() and plot:GetOwner()==owner and R.InlandRiverBank(graph,plot)
end

function R.CityShipType(unitType)
    return R.EntryType(unitType) and R.Requirement(unitType)~=nil and unitType~="UNIT_AIRCRAFT_CARRIER"
end

-- A city is a transfer from an endpoint of a real river edge on its bank.
-- The transfer costs one movement point in either direction.
function R.CityPlan(graph, plot, vertex, unitType, moves, owner, edgeFilter)
    if not R.RiverCity(graph,plot,owner) or not R.CityShipType(unitType) then
        return nil,"该城市或舰种不能从河上停靠"
    end
    vertex=RN_RiverGraph.VertexID(vertex)
    local denial="目标必须接触市中心旁的河边"
    for _,id in ipairs(graph.byPlot[plot:GetIndex()]) do
        local edge=graph.edges[id]
        if edge.a==vertex or edge.b==vertex then
            local allowed,reason=edgeFilter(edge)
            if allowed then allowed,reason=R.Gate(edge,unitType) end
            if allowed then
                local plan={edges={},vertices={vertex},cost=R.EdgeCost,mouth=vertex,sea=plot:GetIndex()}
                if moves<plan.cost then return nil,"本回合移动力不足",plan end
                return plan
            end
            if reason~=nil then denial=reason end
        end
    end
    return nil,denial
end

local rangedShips={
    UNIT_QUADRIREME="Quadrireme",
    UNIT_FRIGATE="Frigate",
    UNIT_BYZANTINE_DROMON="Dromon",
    UNIT_DE_ZEVEN_PROVINCIEN="DeZevenProvincien_A",
    UNIT_BATTLESHIP="Battleship",
    UNIT_BRAZILIAN_MINAS_GERAES="MinasGaraesA",
    UNIT_MISSILE_CRUISER="MissileCruiser",
    UNIT_INDONESIAN_JONG="Jong_A",
}
local submarines={
    UNIT_SUBMARINE="Submarine",
    UNIT_NUCLEAR_SUBMARINE="Nuclear_Submarine",
    UNIT_GERMAN_UBOAT="Uboat",
}
local function NavalRangedType(unitType) return rangedShips[unitType]~=nil end
local function SingleCombatHull(unitType) return unitType=="UNIT_QUADRIREME" or unitType=="UNIT_FRIGATE" end
local function DromonStrength(unitType) return unitType=="UNIT_BYZANTINE_DROMON" and 10 or 0 end
local function OceanStrength(unitType,plot)
    return unitType=="UNIT_GERMAN_UBOAT" and plot~=nil
        and plot:GetTerrainType()==GameInfo.Terrains.TERRAIN_OCEAN.Index and 10 or 0
end

local surfaceShips={
    UNIT_GALLEY="GalleyA",
    UNIT_CARAVEL="Caravel",
    UNIT_IRONCLAD="IroncladA",
    UNIT_DESTROYER="DestroyerA",
    UNIT_NORWEGIAN_LONGSHIP="VikingLongshipA",
    UNIT_PHOENICIA_BIREME="Bireme",
    UNIT_PORTUGUESE_NAU="Nau",
    UNIT_AIRCRAFT_CARRIER="AircraftCarrier",
}

local corsairType = "UNIT_OTTOMAN_BARBARY_CORSAIR"
local seaDogType = "UNIT_ENGLISH_SEADOG"

function R.EntryType(unitType)
    return unitType=="UNIT_PRIVATEER" or (R.Ordinary
        and (NavalRangedType(unitType) or submarines[unitType]~=nil or surfaceShips[unitType]~=nil
             or unitType=="UNIT_GREAT_ADMIRAL" or unitType=="UNIT_HERO_SINBAD"
             or unitType==corsairType or unitType==seaDogType))
end

function R.ExitAsset(unitType)
    if unitType=="UNIT_PRIVATEER" then return "PrivateerA" end
    if unitType==corsairType then return "Barbary_Corsair" end
    if unitType==seaDogType then return "SeadogA" end
    if unitType=="UNIT_HERO_SINBAD" then return "Sinbad" end
    return rangedShips[unitType] or submarines[unitType] or surfaceShips[unitType]
end

local exitCapabilities={
    UNIT_QUADRIREME="RN_QuadriremeExitReady",
    UNIT_FRIGATE="RN_FrigateExitReady",
    UNIT_BYZANTINE_DROMON="RN_FleetExitReady",
    UNIT_DE_ZEVEN_PROVINCIEN="RN_FleetExitReady",
    UNIT_BATTLESHIP="RN_FleetExitReady",
    UNIT_BRAZILIAN_MINAS_GERAES="RN_FleetExitReady",
    UNIT_MISSILE_CRUISER="RN_FleetExitReady",
    UNIT_INDONESIAN_JONG="RN_FleetExitReady",
    UNIT_SUBMARINE="RN_FleetExitReady",
    UNIT_NUCLEAR_SUBMARINE="RN_FleetExitReady",
    UNIT_GERMAN_UBOAT="RN_FleetExitReady",
    UNIT_OTTOMAN_BARBARY_CORSAIR="RN_CorsairExitReady",
    UNIT_ENGLISH_SEADOG="RN_SeaDogExitReady",
    UNIT_HERO_SINBAD="RN_SinbadExitReady",
}
function R.ExitTypeReady(system,unitType)
    local capability=exitCapabilities[unitType]
    if unitType=="UNIT_GREAT_ADMIRAL" then return system.RN_AdmiralExitReady==1 end
    if surfaceShips[unitType]~=nil then capability="RN_SurfaceExitReady" end
    if unitType=="UNIT_AIRCRAFT_CARRIER" then
        return system.RN_SurfaceExitReady==1 and system.RN_SinbadExitReady==1
    end
    return capability==nil or system[capability]==1
end

function R.CombatFormation(unitType,formation)
    return formation==MilitaryFormationTypes.STANDARD_FORMATION or (R.Ordinary
        and R.EntryType(unitType) and R.Requirement(unitType)~=nil
        and (formation==MilitaryFormationTypes.CORPS_FORMATION or formation==MilitaryFormationTypes.ARMY_FORMATION))
end

local navalPromotionClasses={
    PROMOTION_CLASS_NAVAL_MELEE=true, PROMOTION_CLASS_NAVAL_RANGED=true,
    PROMOTION_CLASS_NAVAL_RAIDER=true, PROMOTION_CLASS_NAVAL_CARRIER=true,
}
local function SupportedPromotion(unitType,row)
    local unit=GameInfo.Units[unitType]
    return R.Ordinary and R.EntryType(unitType) and unit~=nil and navalPromotionClasses[unit.PromotionClass]
        and row.PromotionClass==unit.PromotionClass
end

local modifierArguments
local function ModifierArgument(modifier,name)
    if not modifierArguments then
        modifierArguments={}
        for argument in GameInfo.ModifierArguments() do
            local key=argument.ModifierId
            modifierArguments[key]=modifierArguments[key] or {}
            modifierArguments[key][argument.Name]=argument.Value
        end
    end
    return modifierArguments[modifier] and modifierArguments[modifier][name]
end
local function PromotionAmount(modifier) return tonumber(ModifierArgument(modifier,"Amount")) or 0 end

function R.UnitPromotion(unit,name)
    local promotion=GameInfo.UnitPromotions[name]
    return promotion~=nil and unit:GetExperience():HasPromotion(promotion.Index)
end
function R.UnitSight(unit)
    return GameInfo.Units[unit:GetType()].BaseSightRange
        +(R.UnitPromotion(unit,"PROMOTION_RUTTER") and PromotionAmount("RUTTER_SIGHT_BONUS") or 0)
        +(R.UnitPromotion(unit,"PROMOTION_OBSERVATION") and PromotionAmount("OBSERVATION_INCREASED_SIGHT_RANGE") or 0)
        +(R.UnitPromotion(unit,"PROMOTION_SCOUT_PLANES") and PromotionAmount("SCOUT_PLANES_BONUS_SIGHT") or 0)
end
function R.AttackLimit(unit)
    return 1+(R.UnitPromotion(unit,"PROMOTION_WOLFPACK") and PromotionAmount("WOLFPACK_ADDITIONAL_ATTACK") or 0)
end
function R.BoardingGold(defeatedStrength)
    local percent=tonumber(ModifierArgument("BOARDING_GOLD_FROM_NAVAL_VICTORY","PercentDefeatedStrength")) or 0
    return math.floor(defeatedStrength*percent/100)
end

local function NavalPromotionBonus(promotions,opponent,rangedDefense)
    if not promotions then return 0 end
    local row=opponent and GameInfo.Units[opponent]
    return (row and row.Domain=="DOMAIN_SEA" and promotions.PROMOTION_EMBOLON
        and PromotionAmount("EMBOLON_BONUS_VS_NAVAL") or 0)
        +(row and row.Domain=="DOMAIN_SEA" and promotions.PROMOTION_HOMING_TORPEDOES
        and PromotionAmount("HOMING_TORPEDOES_BONUS_VS_NAVAL") or 0)
        +(row and row.PromotionClass=="PROMOTION_CLASS_NAVAL_RAIDER" and promotions.PROMOTION_CREEPING_ATTACK
        and PromotionAmount("CREEPING_ATTACK_BONUS_VS_RAIDERS") or 0)
        +(rangedDefense and promotions.PROMOTION_REINFORCED_HULL
        and PromotionAmount("REINFORCED_HULL_BONUS_VS_RANGED") or 0)
end
local function UnitPromotionsSupported(unit)
    local unitType=GameInfo.Units[unit:GetType()].UnitType
    for row in GameInfo.UnitPromotions() do
        if unit:GetExperience():HasPromotion(row.Index) and not SupportedPromotion(unitType,row) then return false end
    end
    return true
end

function R.StoredPromotions(get)
    local count=get("S_PROMOTION_COUNT")
    if count==0 then return {} end
    if count==nil then return nil end
    local stored,listed={},0
    local unitType=get("S_UNIT_TYPE")
    for id in tostring(get("S_PROMOTIONS") or ""):gmatch("%d+") do
        local row=GameInfo.UnitPromotions[tonumber(id)]
        if row==nil or not SupportedPromotion(unitType,row) or stored[row.UnitPromotionType] then return nil end
        stored[row.UnitPromotionType]=true
        listed=listed+1
    end
    if listed~=count then return nil end
    return stored
end

function R.RiverMoveBudget(get)
    local moves=get("S_MOVES") or 0
    local promotions=R.StoredPromotions(get)
    if promotions and promotions.PROMOTION_WOLFPACK and not promotions.PROMOTION_SILENT_RUNNING
        and get("S_ATTACKS")<(get("S_MAX_ATTACKS") or 1) then return 0 end
    return moves
end

function R.RiverHealing(unitType,owner,vertex,promotions)
    if not vertex or not promotions or R.Requirement(unitType)==nil then return 0 end
    local diplomacy=Players[owner]:GetDiplomacy()
    local territory="FRIENDLY"
    -- A vertex has several banks. Use the least favorable territory it touches.
    for _,id in ipairs(vertex.plots) do
        local other=Map.GetPlotByIndex(id):GetOwner()
        if other>=0 and other~=owner and diplomacy:IsAtWarWith(other) then
            territory="ENEMY"
            break
        elseif other~=owner then territory="NEUTRAL" end
    end
    local healing=tonumber(GameInfo.GlobalParameters["COMBAT_HEAL_NAVAL_"..territory].Value)
    if territory=="FRIENDLY" then return healing end
    if promotions.PROMOTION_AUXILIARY_SHIPS then
        healing=healing+PromotionAmount("AUXILIARY_SHIPS_"..territory.."_TERRITORY_HEAL")
    elseif promotions.PROMOTION_SUPPLY_FLEET then
        healing=healing+PromotionAmount("SUPPLY_FLEET_"..territory.."_TERRITORY_HEAL")
    elseif promotions.PROMOTION_SUPER_CARRIER then
        healing=healing+PromotionAmount("SUPER_CARRIER_"..territory.."_TERRITORY_HEAL")
    end
    return healing
end

function R.ExitSeaAvailable(sea,owner,unitType,riverCity)
    if sea==nil or (not riverCity and not sea:IsWater()) or sea:IsImpassable() then return false end
    local formation=GameInfo.Units[unitType].FormationClass
    for _,object in ipairs(Units.GetUnitsInPlot(sea:GetX(),sea:GetY())) do
        if object:GetOwner()~=owner or GameInfo.Units[object:GetType()].FormationClass==formation then return false end
    end
    return true
end

-- Stock retire effects need a real water plot next to the river position.
function R.AdmiralRetirementPlot(owner, graph, vertex, person, mouths)
    if not vertex or not person then return end
    local visibility=PlayersVisibility[owner]
    local plots={}
    for _,index in ipairs(vertex.plots) do
        plots[#plots+1]=index
    end
    -- An immediately connected mouth can supply a sea-only native effect.
    for _,edgeID in ipairs(vertex.edges) do
        local edge=graph.edges[edgeID]
        local other=edge.a==vertex.id and edge.b or edge.a
        if mouths[other] and R.KnownEdge(edge,visibility) and not R.RiverBorderBlock(edge,owner) then
            plots[#plots+1]=mouths[other]
        end
    end
    for _,index in ipairs(plots) do
        local plot=Map.GetPlotByIndex(index)
        local territory=plot:GetOwner()
        if visibility:IsVisible(index) and plot:IsWater() and not plot:IsImpassable()
            and (territory==owner or (territory==-1 and not person.ActionRequiresOwnedTile)) then
            local available, military, target=true,false,false
            for _,unit in ipairs(Units.GetUnitsInPlot(plot:GetX(),plot:GetY())) do
                local row=GameInfo.Units[unit:GetType()]
                if unit:GetOwner()~=owner or row.FormationClass==GameInfo.Units.UNIT_GREAT_ADMIRAL.FormationClass then
                    available=false
                elseif row.FormationClass=="FORMATION_CLASS_MILITARY" then
                    military=true
                    target=target or (row.Domain==person.ActionRequiresMilitaryUnitDomain
                        and (not person.ActionRequiresUnitMilitaryFormation
                            or unit:GetMilitaryFormation()==MilitaryFormationTypes.STANDARD_FORMATION))
                end
            end
            if available and (not person.ActionRequiresNoMilitaryUnit or not military)
                and (not person.ActionRequiresMilitaryUnitDomain or target) then return plot end
        end
    end
end

function R.EntryUnit(unit)
    if unit == nil or not R.EntryType(GameInfo.Units[unit:GetType()].UnitType) then
        return false,"此舰种的河态尚未接入"
    end
    local unitType=GameInfo.Units[unit:GetType()].UnitType
    if unitType=="UNIT_GREAT_ADMIRAL" then
        local person=unit:GetGreatPerson()
        local definition=person and GameInfo.GreatPersonIndividuals[person:GetIndividual()]
        if not definition or person:GetActionCharges()~=definition.ActionCharges then
            return false,"统帅身份或已使用的退役次数暂不能完整恢复"
        end
    end
    if unitType~="UNIT_GREAT_ADMIRAL" and not R.CombatFormation(unitType,unit:GetMilitaryFormation()) then
        return false,"此舰种的编队通航尚未接入"
    end
    if not UnitPromotionsSupported(unit) then return false,"此晋升的河态适配待完成" end
    if unit:GetAttacksRemaining()>R.AttackLimit(unit) then return false,"无法同步此船的额外攻击次数" end
    return true
end

function R.RaiderCanRaid(get)
    local unit=GameInfo.Units[get("S_UNIT_TYPE")]
    return R.Ordinary and unit~=nil and unit.PromotionClass=="PROMOTION_CLASS_NAVAL_RAIDER"
        and get("S_PHASE")=="RIVER" and R.RiverMoveBudget(get)>0
end

-- The existing vertex contacts are the adjacent bank tiles. Gameplay and the
-- player highlight use the same test before running the stock effect.
function R.CorsairRaidPlot(owner,vertex,plotID)
    if vertex==nil or type(plotID)~="number" or plotID%1~=0 then return nil end
    for _,id in ipairs(vertex.plots) do
        if id==plotID then
            if not PlayersVisibility[owner]:IsVisible(id) then return nil end
            local plot=Map.GetPlotByIndex(id)
            if plot:IsWater() or plot:IsCity() or plot:IsImprovementPillaged()
                or plot:GetImprovementType()<0 then return nil end
            local other=plot:GetOwner()
            if other<0 or not Players[owner]:GetDiplomacy():IsAtWarWith(other)
                or #Units.GetUnitsInPlot(plot:GetX(),plot:GetY())~=0 then return nil end
            return plot
        end
    end
end

function R.DepthMetres(grade)
    return depths[grade]
end

function R.Width(dm)
    return string.format("%d.%d", math.floor(dm / 10), dm % 10)
end

function R.RequirementText(unitType)
    if unitType=="UNIT_GREAT_ADMIRAL" or unitType=="UNIT_HERO_SINBAD" then return "舰船深宽条件：豁免" end
    local row = R.Requirement(unitType)
    return "最低 D" .. row.DepthGrade .. "（" .. depths[row.DepthGrade] .. "米），航宽"
        .. R.Width(row.RequiredWidthDM) .. "米"
end

function R.EdgeText(edge)
    if edge.depth_grade == nil or edge.effective_width_dm == nil then return "河段参数缺失" end
    return "D" .. edge.depth_grade .. "（" .. tostring(depths[edge.depth_grade]) .. "米），有效航宽"
        .. R.Width(edge.effective_width_dm) .. "米"
end

-- Revealed river-edge input only: never consult hidden depth/width first.
function R.KnownEdge(edge, visibility)
    if visibility==nil then return false end
    for _, plotID in ipairs(edge.plots) do
        if not visibility:IsRevealed(plotID) then return false end
    end
    return true
end

function R.KnownVertex(graph, vertex, visibility)
    for _, edgeID in ipairs(vertex.edges) do
        if R.KnownEdge(graph.edges[edgeID], visibility) then return true end
    end
    return false
end

function R.RiverBorderBlock(edge, owner)
    if not R.Ordinary or #edge.plots ~= 2 then return nil end
    local territory = Map.GetPlotByIndex(edge.plots[1]):GetOwner()
    if territory < 0 or territory == owner or territory ~= Map.GetPlotByIndex(edge.plots[2]):GetOwner() then
        return nil
    end
    local diplomacy = Players[owner]:GetDiplomacy()
    if diplomacy:IsAtWarWith(territory) then return nil end
    local open
    if diplomacy.HasOpenBordersFrom then
        open = diplomacy:HasOpenBordersFrom(territory)
    elseif UnitManager.RN_HasOpenBordersFrom then
        local result = UnitManager.RN_HasOpenBordersFrom(owner, territory)
        if result ~= nil then open = result == 1 end
    end
    if open == nil then return "无法读取此河段的原版通行权" end
    if not open then return "两岸同属未开放边界的领土" end
end

-- Combat remains the stated flat E2 candidate. Preview never draws randomness.
local function CombatParameter(name) return tonumber(GameInfo.GlobalParameters[name].Value) end
function R.Wounded(strength, damage, maximum)
    return strength - CombatParameter("COMBAT_WOUNDED_DAMAGE_MULTIPLIER") * damage / maximum
end
function R.DamageAt(attack, defense, extra)
    return math.max(1, math.floor((CombatParameter("COMBAT_BASE_DAMAGE") + extra)
        * math.exp(CombatParameter("COMBAT_POWER_SCALING") * (attack - defense))))
end
function R.RiverDamageAt(source, target, extra)
    local attack = R.Wounded(source.ranged, source.damage, source.maximum)+(source.admiralStrength or 0)
    local promotions=source.promotions or {}
    if target.kind=="CITY" then
        attack=attack-CombatParameter("COMBAT_RANGED_VS_DISTRICT_STRENGTH_MODIFIER")
            +(source.unitType=="UNIT_DE_ZEVEN_PROVINCIEN" and 7 or 0)
            +(promotions.PROMOTION_BOMBARDMENT and 7 or 0)+(promotions.PROMOTION_ROLLING_BARRAGE and 10 or 0)
    else
        attack=attack+DromonStrength(source.unitType)
            +(target.domain=="DOMAIN_SEA" and promotions.PROMOTION_LINE_OF_BATTLE and 7 or 0)
            +(target.domain=="DOMAIN_LAND" and promotions.PROMOTION_PREPARATORY_FIRE and 7 or 0)
            +NavalPromotionBonus(promotions,target.unitType,false)
    end
    local damage = R.DamageAt(attack, target.defense, extra)
    if target.kind == "CITY" and target.walls > 0 then
        return math.min(target.walls, math.max(1, math.floor(damage
            * CombatParameter("COMBAT_DEFENSE_DAMAGE_PERCENT_RANGED") / 100)))
    end
    return math.min(damage, math.max(0, target.health - (target.kind == "CITY" and 1 or 0)))
end

-- Both contexts independently read actual objects. No UI-supplied allowance,
-- damage, health or movement value is accepted by authoritative gameplay.
function R.SeaShip(unit)
    local unitType=GameInfo.Units[unit:GetType()].UnitType
    if not R.Ordinary or not R.EntryType(unitType) or R.Requirement(unitType)==nil then return false end
    if unit:GetX()<0 or unit:GetY()<0 then return false end
    local plot=Map.GetPlot(unit:GetX(),unit:GetY())
    return plot~=nil and plot:IsWater()
end

function R.SeaCombatUnit(unit)
    return unit:GetRange()>0 and unit:GetRangedCombat()>0 and R.SeaShip(unit)
end

function R.RiverMeleeType(unitType)
    local unit=GameInfo.Units[unitType]
    return R.Ordinary and unit~=nil and unit.Combat>0 and unit.PromotionClass=="PROMOTION_CLASS_NAVAL_MELEE"
end

function R.RiverCityMeleeType(unitType)
    return R.RiverMeleeType(unitType) and R.EntryType(unitType) and R.Requirement(unitType)~=nil
end

local function CityMeleeContact(graph, cityPlot, source)
    for _,id in ipairs(graph.byPlot[cityPlot:GetIndex()] or {}) do
        local edge=graph.edges[id]
        if (edge.a==source.vertex or edge.b==source.vertex) and R.Gate(edge,source.unitType) then
            return true
        end
    end
    return false
end

function R.ReadRiverAttack(get, graph, kind, owner, id, expectedVertex)
    local source = {owner=get("OWNER"), phase=get("S_PHASE"), vertex=get("S_VERTEX"),
        moves=get("S_MOVES"), attacks=get("S_ATTACKS"), damage=get("S_DAMAGE"),
        maximum=get("S_MAX_DAMAGE"), ranged=get("S_RANGED"), range=get("S_RANGE"),
        unitType=get("S_UNIT_TYPE"),promotions=R.StoredPromotions(get),formation=get("S_FORMATION"),
        level=get("S_LEVEL") or 1,
        baseFormation=get("BASE_FORMATION"), pending=get("PENDING"), halted=get("HALTED")}
    source.prizeShip=get("S_UNIT_TYPE")==seaDogType and get("S_PRIZE_SHIPS")~=false
    source.melee=R.RiverMeleeType(source.unitType)
    source.admiralStrength=R.RiverAdmiralBonus(get,graph)
    source.combat=(get("S_COMBAT") or 0)+source.admiralStrength
    source.active = source.owner ~= nil and Players[source.owner]:IsTurnActive()
    local target = {kind=kind, owner=owner, id=id, exists=false}
    local player = owner ~= nil and Players[owner] or nil
    if player == nil or type(id) ~= "number" then return source,target end
    if kind == "RIVER" then
        if not R.Ordinary or source.phase~="RIVER" or source.owner==nil
            or id % 1 ~= 0 or id < 1 or id > RN_FleetState.Count() then return source,target end
        local function read(key)
            local value=RN_FleetState.Get(id,key)
            if key=="S_VERTEX" then return RN_RiverGraph.VertexID(value) end
            return value
        end
        local vertex=read("S_VERTEX")
        target.exists=read("OWNER")==owner and read("S_PHASE")=="RIVER"
            and vertex==expectedVertex and graph.vertices[vertex]~=nil
        target.visible=target.exists and R.RiverDetected(read,graph,source.owner)
        if not target.visible then return source,target end
        target.vertex,target.name=vertex,read("S_NAME")
        target.naval=true
        local targetType=read("S_UNIT_TYPE")
        target.unitType=targetType
        target.domain="DOMAIN_SEA"
        target.prizeEligible=SingleCombatHull(targetType) and read("S_PROMOTION_COUNT")==0
            and read("S_FORMATION")==MilitaryFormationTypes.STANDARD_FORMATION
        target.atWar=owner~=source.owner and Players[source.owner]:GetDiplomacy():IsAtWarWith(owner)
        target.admiral=source.melee and targetType=="UNIT_GREAT_ADMIRAL"
            and read("S_ADMIRAL") or nil
        target.retreatCapital=target.admiral and player:GetCities():GetCapitalCity()~=nil
        target.supported=R.StoredPromotions(read)~=nil and read("S_FORMATION")==read("BASE_FORMATION")
            and (targetType~="UNIT_GREAT_ADMIRAL" or target.admiral~=nil)
        target.pending=read("PENDING")~=nil or read("HALTED")==true
        target.maximum,target.damage=read("S_MAX_DAMAGE"),read("S_DAMAGE")
        target.health=target.maximum-target.damage
        target.baseStrength=read("S_COMBAT")
        target.defense=R.Wounded(target.baseStrength,target.damage,target.maximum)+DromonStrength(targetType)
            +R.RiverAdmiralBonus(read,graph)
            +NavalPromotionBonus(R.StoredPromotions(read),source.unitType,not source.melee)
        if source.melee then source.combat=source.combat+NavalPromotionBonus(source.promotions,targetType,false) end
        local origin=graph.vertices[source.vertex]
        if origin~=nil then
            local destination=graph.vertices[vertex]
            if source.melee then
                for _, key in ipairs(origin.edges) do
                    local edge=graph.edges[key]
                    if edge.a==vertex or edge.b==vertex then
                        target.inRange=true
                        target.reach,target.sightReason=R.Gate(edge,source.unitType)
                        local border=R.RiverBorderBlock(edge,source.owner)
                        if border~=nil then target.reach,target.sightReason=false,border end
                        break
                    end
                end
            else
                target.inRange=R.RiverTargetAllowed(origin,source.range,destination)
                local sight,reason=R.RiverSight(origin,source.range)
                target.flat=sight~=nil and R.TouchCount(destination,sight)>0
                target.sightReason=reason or "当前河顶点与目标之间没有视线"
            end
        end
        return source,target
    end
    if kind ~= "UNIT" and kind ~= "CITY" then return source,target end
    local object
    if kind == "CITY" then object=player:GetCities():FindID(id) else object=player:GetUnits():FindID(id) end
    if object == nil or object:GetOwner() ~= owner or object:GetID() ~= id then return source,target end
    target.exists=true
    target.x,target.y=object:GetX(),object:GetY()
    local plot=Map.GetPlot(target.x,target.y)
    if source.owner==nil then return source,target,object end
    local visibility=PlayersVisibility[source.owner]
    target.visible=visibility:IsVisible(plot:GetIndex())
    target.supported=true
    if kind == "UNIT" then
        local definition=GameInfo.Units[object:GetType()]
        target.domain,target.unitType=definition.Domain,definition.UnitType
        target.naval=R.SeaShip(object)
        target.supported=definition.UnitType=="UNIT_CROSSBOWMAN" or target.naval
        if source.prizeShip and target.naval then
            target.prizeEligible=SingleCombatHull(definition.UnitType)
                and #Units.GetUnitsInPlotLayerID(target.x,target.y,MapLayers.ANY)==1
        end
        target.visible=(target.supported or visibility.IsUnitVisible~=nil) and R.RiverUnitTargetVisible(object,source.owner,graph)
    end
    -- Do not fill name/health of an undiscovered target, even in a denial.
    if not target.visible then return source,target,object end
    target.name=object:GetName()
    target.atWar=owner ~= source.owner and Players[source.owner]:GetDiplomacy():IsAtWarWith(owner)
    local vertex=graph.vertices[source.vertex]
    if vertex ~= nil then
        target.inRange=R.RiverCoverage(vertex,source.range)[plot:GetIndex()] == true
        local sight,reason=R.RiverSight(vertex,source.range)
        target.flat=sight~=nil and sight[plot:GetIndex()]==true
        target.sightReason=reason or "当前河顶点与目标之间没有视线"
    end
    if kind == "CITY" then
        local district=object:GetDistricts():GetDistrict(GameInfo.Districts["DISTRICT_CITY_CENTER"].Index,0)
        target.defense=district:GetDefenseStrength()
        target.health=district:GetMaxDamage(DefenseTypes.DISTRICT_GARRISON)-district:GetDamage(DefenseTypes.DISTRICT_GARRISON)
        target.walls=district:GetMaxDamage(DefenseTypes.DISTRICT_OUTER)-district:GetDamage(DefenseTypes.DISTRICT_OUTER)
        if source.melee and R.RiverCityMeleeType(source.unitType) then
            target.cityMeleeContact=CityMeleeContact(graph,plot,source)
        end
    else
        target.maximum,target.damage=object:GetMaxDamage(),object:GetDamage()
        target.health=target.maximum-target.damage
        target.baseStrength=object:GetCombat()
        local promotions={}
        for _,name in ipairs({"PROMOTION_EMBOLON","PROMOTION_HOMING_TORPEDOES",
            "PROMOTION_REINFORCED_HULL","PROMOTION_CREEPING_ATTACK"}) do
            promotions[name]=R.UnitPromotion(object,name)
        end
        target.defense=R.Wounded(target.baseStrength,target.damage,target.maximum)
            +math.min(6,object:GetFortifyTurns()*3)+plot:GetDefenseModifier()
            +DromonStrength(target.unitType)+OceanStrength(target.unitType,plot)
            +NavalPromotionBonus(promotions,source.unitType,not source.melee)
        -- The stock Convoy requirement refers to a linked escort, not fleet size.
        if R.UnitPromotion(object,"PROMOTION_CONVOY") and object.GetFormationUnitCount
            and object:GetFormationUnitCount()>1 then
            target.defense=target.defense+PromotionAmount("CONVOY_BONUS_IN_FORMATION")
        end
    end
    return source,target,object
end

function R.EvaluateRiverAttack(source,target)
    local result={allowed=false,target=target,movesAfter=0,attacksAfter=source.attacks and math.max(0,source.attacks-1)}
    local function Deny(reason) result.reason=reason;return result end
    if source.phase ~= "RIVER" then return Deny("河船不在河上") end
    local cityMelee=source.melee and target.kind=="CITY" and R.RiverCityMeleeType(source.unitType)
    if source.melee then
        if target.kind~="RIVER" and not cityMelee then return Deny("河上近战目标不可用") end
    elseif source.range<=0 or source.ranged<=0 then return Deny("此船没有远程攻击") end
    if not source.active then return Deny("当前不是攻击者的行动回合") end
    if source.pending ~= nil or source.halted then return Deny("正在处理上一个行动") end
    if source.promotions==nil or source.formation~=source.baseFormation then return Deny("此河船的晋升或编队尚未接入战斗") end
    if not target.exists or not target.visible then return Deny("当前没有可见目标") end
    if not target.atWar then return Deny("双方尚未交战") end
    if target.pending then return Deny("目标河船正在处理其他行动") end
    if not target.supported then
        return Deny("当前战斗候选尚未接入此目标")
    end
    if source.attacks <= 0 then return Deny("本回合攻击次数已用完") end
    if source.moves <= 0 then return Deny("本回合移动力已用完") end
    if cityMelee then
        if not ExposedMembers.RN_CityMeleeReady or ((source.level>1
            or source.formation~=MilitaryFormationTypes.STANDARD_FORMATION)
            and not ExposedMembers.RN_CityMeleeProgressReady) then return Deny("河上攻城扩展未加载") end
        if not target.cityMeleeContact then return Deny("船只必须位于与市中心相接的可通航河边端点") end
        result.allowed,result.cityMelee=true,true
        return result
    end
    if source.melee then
        if not target.inRange then return Deny("近战目标必须在同一条河边的另一端") end
        if not target.reach then return Deny(target.sightReason or "目标河边无法通行") end
        if target.admiral~=nil then
            if not target.retreatCapital then return Deny("统帅所属文明没有可撤回的首都") end
            if not ExposedMembers.RN_RiverAdmiralRetreatReady then return Deny("统帅撤退扩展未加载") end
            result.allowed,result.retreat=true,true
            return result
        end
        local strength=R.Wounded(source.combat,source.damage,source.maximum)
        local extra=CombatParameter("COMBAT_MAX_EXTRA_DAMAGE")
        result.allowed,result.melee=true,true
        result.minimum=R.DamageAt(strength,target.defense,0)
        result.maximum=R.DamageAt(strength,target.defense,extra)
        result.recoilMinimum=R.DamageAt(target.defense,strength,0)
        result.recoilMaximum=R.DamageAt(target.defense,strength,extra)
        if result.maximum>=target.health and result.recoilMaximum>=source.maximum-source.damage then
            result.allowed=false
            result.reason="双方均可能沉没的近战尚待原版结算对照"
        end
        return result
    end
    if not target.inRange then
        return Deny(target.kind=="RIVER" and "超出射程：目标顶点须接触至少两个覆盖格" or "超出射程")
    end
    if not target.flat then return Deny(target.sightReason or "当前没有视线") end
    result.allowed=true
    if source.promotions.PROMOTION_SILENT_RUNNING or result.attacksAfter>0 then result.movesAfter=source.moves end
    result.minimum=R.RiverDamageAt(source,target,0)
    result.maximum=R.RiverDamageAt(source,target,CombatParameter("COMBAT_MAX_EXTRA_DAMAGE"))
    if source.prizeShip and target.naval and result.maximum>=target.health then
        if not target.prizeEligible then
            result.allowed=false
            result.reason="此舰种、编队或叠驻状态的俘舰尚未接入"
        elseif ExposedMembers.RN_SeaDogCaptureReady~=true
            or (target.kind=="RIVER" and ExposedMembers.RN_RiverPrizeReady~=true) then
            result.allowed=false;result.reason="原版俘舰扩展未加载"
        end
    end
    return result
end

local function RiverDetectorSees(viewer,contacts,riverOnly)
    if next(contacts)==nil then return false end
    local query=ExposedMembers.RN_CorsairDetectorSight
    if query and not riverOnly then
        for _,unit in Players[viewer]:GetUnits():Members() do
            local cells=query(viewer,unit:GetID())
            if cells then
                for id in cells:gmatch("(%d+):%d+") do
                    if contacts[tonumber(id)] then return true end
                end
            end
        end
    end
    for id=1,RN_FleetState.Count() do
        local unitType=RN_FleetState.Get(id,"S_UNIT_TYPE")
        if (unitType=="UNIT_PRIVATEER" or unitType==corsairType or unitType==seaDogType or submarines[unitType])
            and RN_FleetState.Get(id,"OWNER")==viewer and RN_FleetState.Get(id,"S_PHASE")=="RIVER" then
            for _,plot in ipairs(RN_FleetState.Get(id,"S_VISION_PLOTS") or {}) do
                if contacts[plot] then return true end
            end
        end
    end
    return false
end

function R.RiverUnitTargetVisible(unit,viewer,graph)
    local plot=Map.GetPlot(unit:GetX(),unit:GetY())
    local index=plot:GetIndex()
    local visibility=PlayersVisibility[viewer]
    if not visibility:IsVisible(index) then return false end
    local hasNativeCheck=visibility.IsUnitVisible~=nil
    local nativeVisible=hasNativeCheck and visibility:IsUnitVisible(unit)
    if not submarines[GameInfo.Units[unit:GetType()].UnitType] or not plot:IsWater() then
        return not hasNativeCheck or nativeVisible
    end
    if nativeVisible then return true end
    -- The native check cannot see independent river observers.
    if not hasNativeCheck then
        for plotID in pairs(R.Coverage({index},1)) do
            local cell=Map.GetPlotByIndex(plotID)
            for _,observer in ipairs(Units.GetUnitsInPlot(cell:GetX(),cell:GetY())) do
                if observer:GetOwner()==viewer then return true end
            end
        end
    end
    local contact={[index]=true}
    for id=1,RN_FleetState.Count() do
        if RN_FleetState.Get(id,"OWNER")==viewer and RN_FleetState.Get(id,"S_PHASE")=="RIVER" then
            local vertex=graph.vertices[RN_RiverGraph.VertexID(RN_FleetState.Get(id,"S_VERTEX"))]
            if vertex and R.TouchCount(vertex,contact)>0 then return true end
        end
    end
    return RiverDetectorSees(viewer,contact,hasNativeCheck)
end

-- Keep privateer adjacency detection in the actual contact cells. A river
-- observer is adjacent when its corner shares the two cells of the same edge.
function R.RiverDetected(get,graph,viewer)
    if get("S_PHASE")~="RIVER" then return false end
    if viewer==get("OWNER") then return true end
    local vertex=graph.vertices[get("S_VERTEX")]
    if vertex==nil then return false end
    local vis=PlayersVisibility[viewer]
    local unitType=get("S_UNIT_TYPE")
    local requiresAdjacentDetector=not NavalRangedType(unitType)
        and surfaceShips[unitType]==nil and unitType~="UNIT_GREAT_ADMIRAL" and unitType~="UNIT_HERO_SINBAD"
    local visibleContacts={}
    for _,id in ipairs(vertex.plots) do
        if vis:IsVisible(id) then
            if not requiresAdjacentDetector then return true end
            visibleContacts[id]=true
            local plot=Map.GetPlotByIndex(id)
            for _,unit in ipairs(Units.GetUnitsInPlot(plot:GetX(),plot:GetY())) do
                if unit:GetOwner()==viewer then return true end
            end
        end
    end
    if R.Ordinary then
        for id=1,RN_FleetState.Count() do
            if RN_FleetState.Get(id,"OWNER")==viewer and RN_FleetState.Get(id,"S_PHASE")=="RIVER" then
                local observer=graph.vertices[RN_RiverGraph.VertexID(RN_FleetState.Get(id,"S_VERTEX"))]
                if observer~=nil and R.TouchCount(observer,visibleContacts)>=2 then return true end
            end
        end
    end
    return (unitType==corsairType or unitType==seaDogType or submarines[unitType]~=nil)
        and RiverDetectorSees(viewer,visibleContacts)
end

function R.ReadShoreAttack(get,graph,kind,owner,id,cityStrength)
    local source={kind=kind,owner=owner,id=id,exists=false,pending=get("PENDING"),halted=get("HALTED"),capacity=1}
    local target={owner=get("OWNER"),vertex=get("S_VERTEX"),exists=get("S_PHASE")=="RIVER",
        damage=get("S_DAMAGE"),maximum=get("S_MAX_DAMAGE"),combat=get("S_COMBAT")}
    if get("S_UNIT_TYPE")=="UNIT_GREAT_ADMIRAL" then target.exists=false end
    if not target.exists then return source,target end
    local player=owner~=nil and Players[owner] or nil
    if player==nil or (kind~="CITY" and kind~="UNIT") or type(id)~="number" then return source,target end
    local object
    if kind=="CITY" then object=player:GetCities():FindID(id) else object=player:GetUnits():FindID(id) end
    if object==nil or object:GetOwner()~=owner or object:GetID()~=id then return source,target end
    source.exists,source.active=true,player:IsTurnActive()
    source.name,source.x,source.y=object:GetName(),object:GetX(),object:GetY()
    source.atWar=owner~=target.owner and player:GetDiplomacy():IsAtWarWith(target.owner)
    source.reserved=get("PENDING")=="PLAYER_SHORE" and get("P_SHORE_KIND")==kind
        and get("P_SHORE_OWNER")==owner and get("P_SHORE_ID")==id
    source.precharged=source.reserved and get("P_SHORE_AI")==true
    source.actionStateReady=not R.Ordinary or ExposedMembers.RN_RiverAttackStateReady==true
    local current=object:GetProperty("RN_E2_TURN")==Game.GetCurrentGameTurn()
    source.native=current and (object:GetProperty("RN_E2_NATIVE") or 0) or 0
    source.custom=current and (object:GetProperty("RN_E2_CUSTOM") or 0) or 0
    source.range=kind=="CITY" and 2 or object:GetRange()
    if kind=="CITY" then
        local district=object:GetDistricts():GetDistrict(GameInfo.Districts["DISTRICT_CITY_CENTER"].Index,0)
        source.supported=district:GetMaxDamage(DefenseTypes.DISTRICT_OUTER)>0
        source.spent=Map.GetPlot(source.x,source.y):GetProperty("RN_AQ_CITY_SPENT") or 0
        if cityStrength~=nil then source.attack=cityStrength(district) end
    else
        local unitType=GameInfo.Units[object:GetType()].UnitType
        source.unitType=unitType
        source.sea=R.SeaCombatUnit(object)
        source.supported=UnitPromotionsSupported(object) and (unitType=="UNIT_CROSSBOWMAN"
            or (source.sea and R.CombatFormation(unitType,object:GetMilitaryFormation())))
        source.moves,source.attacks=object:GetMovesRemaining(),object:GetAttacksRemaining()
        source.capacity=R.AttackLimit(object)
        source.moveAfterAttack=R.UnitPromotion(object,"PROMOTION_SILENT_RUNNING")
        source.attack=R.Wounded(object:GetRangedCombat(),object:GetDamage(),object:GetMaxDamage())
            +DromonStrength(unitType)+OceanStrength(unitType,Map.GetPlot(source.x,source.y))
        local navalPromotion=GameInfo.UnitPromotions.PROMOTION_LINE_OF_BATTLE
        if object:GetExperience():HasPromotion(navalPromotion.Index) then source.attack=source.attack+7 end
        if R.UnitPromotion(object,"PROMOTION_HOMING_TORPEDOES") then
            source.attack=source.attack+PromotionAmount("HOMING_TORPEDOES_BONUS_VS_NAVAL")
        end
    end
    target.visible=target.exists and R.RiverDetected(get,graph,owner)
    if target.visible then
        target.name=get("S_NAME");target.health=target.maximum-target.damage
        target.defenseBonus=R.RiverAdmiralBonus(get,graph)
            +NavalPromotionBonus(R.StoredPromotions(get),source.unitType,true)
        if kind=="UNIT" then target.defenseBonus=target.defenseBonus+DromonStrength(get("S_UNIT_TYPE")) end
        local covered,reason=R.PlotSight(Map.GetPlot(source.x,source.y),source.range,source.owner)
        target.sightReason=reason
        target.inRange=false
        if covered~=nil then
            local vertex=graph.vertices[target.vertex]
            local contacts,visibility=0,PlayersVisibility[owner]
            for _,plotID in ipairs(vertex.plots) do
                if covered[plotID] and visibility:IsVisible(plotID) then contacts=contacts+1 end
            end
            target.inRange=contacts>=(source.sea and 2 or 1)
        end
    end
    return source,target,object
end

function R.Aircraft(unit)
    if unit==nil then return false end
    local definition=GameInfo.Units[unit:GetType()]
    return definition.Domain=="DOMAIN_AIR" and unit:GetRange()>0
        and math.max(unit:GetCombat(),unit:GetRangedCombat(),unit:GetBombardCombat())>0
end

function R.ReadRiverAirAttack(get,graph,owner,id)
    local target={kind="RIVER",exists=get("S_PHASE")=="RIVER",vertex=get("S_VERTEX")}
    local result={allowed=false,target=target}
    local function Deny(reason) result.reason=reason;return result end
    if not R.Ordinary or not target.exists or graph==nil then return result end
    local player=owner~=nil and Players[owner] or nil
    local unit=player and type(id)=="number" and player:GetUnits():FindID(id) or nil
    if not R.Aircraft(unit) or unit:GetID()~=id or unit:GetOwner()~=owner then return Deny("飞机已不可用") end
    if not R.RiverDetected(get,graph,owner) then return Deny("当前没有可见目标") end
    target.visible=true
    target.name=get("S_NAME")
    target.health=get("S_MAX_DAMAGE")-get("S_DAMAGE")
    if not player:IsTurnActive() then return Deny("当前不是飞机的行动回合") end
    if owner==get("OWNER") or not player:GetDiplomacy():IsAtWarWith(get("OWNER")) then return Deny("双方尚未交战") end
    if get("PENDING")~=nil or get("HALTED") then return Deny("目标河船正在处理其他行动") end
    if ExposedMembers.RN_RiverAirReady~=true then return Deny("原生空袭扩展未加载") end
    if R.Requirement(get("S_UNIT_TYPE"))==nil then return Deny("此单位不能作为河上空袭目标") end
    local fuses=GameInfo.UnitPromotions.PROMOTION_PROXIMITY_FUSES.Index
    local promotions=R.StoredPromotions(get)
    if promotions==nil then
        return Deny("此河船的晋升组合尚未接入空袭结算")
    end
    local attacks=unit:GetAttacksRemaining()
    if attacks<=0 or unit:GetMovesRemaining()<=0 then return Deny("飞机原版攻击余次或行动许可已耗尽") end
    local x,y=unit:GetX(),unit:GetY()
    if Map.GetPlot(x,y)==nil then return Deny("飞机没有有效的地图位置") end
    local contacts,nearest,tile=0,nil,nil
    local vis=PlayersVisibility[owner]
    for _,plotID in ipairs(graph.vertices[target.vertex].plots) do
        if vis:IsVisible(plotID) then
            local plot=Map.GetPlotByIndex(plotID)
            local distance=Map.GetPlotDistance(x,y,plot:GetX(),plot:GetY())
            if distance<=unit:GetRange() then
                contacts=contacts+1
                if nearest==nil or distance<nearest or (distance==nearest and plotID<tile:GetIndex()) then
                    nearest,tile=distance,plot
                end
            end
        end
    end
    if contacts<2 then return Deny("河船端点需要两个可见且在飞机射程内的接触格") end
    result.allowed,result.tile,result.attacksAfter=true,tile,attacks-1
    result.promotion=promotions.PROMOTION_PROXIMITY_FUSES and fuses or -1
    result.formation=get("S_FORMATION") or MilitaryFormationTypes.STANDARD_FORMATION
    return result,unit
end

function R.ShoreDamageAt(source,target,extra)
    local defense=R.Wounded(target.combat,target.damage,target.maximum)+(target.defenseBonus or 0)
    return math.min(target.health,R.DamageAt(source.attack,defense,extra))
end
function R.EvaluateShoreAttack(source,target,incomingReset)
    local result={allowed=false,source=source,target=target,attacksAfter=0,movesAfter=0}
    local function Deny(reason) result.reason=reason;return result end
    if not source.exists then return Deny("攻击者已不存在") end
    if not source.active then return Deny("当前不是攻击者的行动回合") end
    if source.halted or (source.pending~=nil and not source.reserved) then return Deny("正在处理上一个行动") end
    if not target.exists or not target.visible then return Deny("当前没有可见目标") end
    if not source.atWar then return Deny("双方尚未交战") end
    if not source.supported then return Deny("当前战斗候选尚未接入此攻击来源") end
    if source.kind=="UNIT" and source.actionStateReady==false then return Deny("原生射击状态扩展未加载") end
    if not incomingReset and source.native+source.custom>=source.capacity then return Deny("本回合原版与河船射击共享次数已用完") end
    if source.kind=="CITY" then
        if not incomingReset and source.spent>0 and not source.reserved then return Deny("本回合城防攻击次数已用完") end
    elseif not incomingReset then
        if source.moves<=0 or (source.attacks<=0 and not source.precharged) then return Deny("原版攻击余次或移动许可已耗尽") end
        if source.precharged and source.attacks~=source.capacity-source.native-source.custom-1 then
            return Deny("AI预占额度尚未经原版刷新")
        end
    end
    if not target.inRange then
        return Deny(target.sightReason or (source.sea and "河船端点需要两个同时可见且在射程、视线内的接触格"
            or "顶点未接触射程及视线内的格"))
    end
    result.allowed=true
    if source.kind=="UNIT" then
        result.attacksAfter=source.precharged and source.attacks or math.max(0,source.attacks-1)
        if source.moveAfterAttack or result.attacksAfter>0 then result.movesAfter=source.moves end
    end
    if source.attack~=nil then
        result.minimum=R.ShoreDamageAt(source,target,0)
        result.maximum=R.ShoreDamageAt(source,target,CombatParameter("COMBAT_MAX_EXTRA_DAMAGE"))
    end
    return result
end
