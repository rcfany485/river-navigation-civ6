-- Keep the official panel and render the E2 river ship through its data view.
include "UnitPanel_Expansion2"
include "RN_NavigationText"
include "RN_FleetState"

local RN_BaseView = View
local RN_RiverSelected = false
local RN_RiverShipID = 1
local RN_RiverDeletePending = false
local function RN_Get(key)
    return RN_FleetState.Get(RN_RiverShipID, key)
end
local function RN_S(key) return RN_Get("S_" .. key) end
local function RN_HasRiverShip()
    return Game ~= nil and RN_S("PHASE") == "RIVER" and RN_Get("OWNER") == Game.GetLocalPlayer()
end
local function RN_ClearRiverSelection()
    if not RN_RiverSelected then return end
    RN_RiverSelected = false
    Controls.SelectionPanelUnitPortrait:SetDisabled(false)
    LuaEvents.RN_E2_RiverSelectionChanged(false)
end
local function RN_ConfirmRiverDelete(shipID, unitName)
    if RN_RiverDeletePending then return end
    RN_RiverDeletePending = true
    local popup = PopupDialogInGame:new("UnitPanelPopup")
    popup:ShowYesNoDialog(Locale.Lookup("LOC_HUD_UNIT_PANEL_ARE_YOU_SURE_DELETE", unitName),
        function()
            RN_RiverDeletePending = false
            LuaEvents.RN_E2_DeleteRiverShip(shipID)
        end,
        function() RN_RiverDeletePending = false end)
end
function View(data)
    if not data.RN_E2River then RN_ClearRiverSelection() end
    RN_BaseView(data)
    if data.UnitType == nil or data.UnitType == -1 then return end
    local unitType = GameInfo.Units[data.UnitType].UnitType
    local requirement = RN_UnitRequirementText(unitType)
    if requirement == nil then return end
    local tooltip = Locale.Lookup(data.Name)
    if data.UnitTypeName ~= nil and data.Name ~= data.UnitTypeName then
        tooltip = tooltip .. " " .. Locale.Lookup("LOC_UNIT_UNIT_TYPE_NAME_SUFFIX", data.UnitTypeName)
    end
    if data.RN_E2River and not data.RN_ProgressMissing then
        Controls.XPBar:SetPercent(math.min(1,data.UnitExperience/data.MaxExperience))
        local xpTip=Locale.Lookup("LOC_HUD_UNIT_PANEL_XP_TT",data.UnitExperience,data.MaxExperience,data.UnitLevel+1)
        if data.UnitExperience>=data.MaxExperience and RN_S("PROMOTION_COUNT")==0 then
            xpTip=xpTip.."[NEWLINE]经验已满足晋升条件，出河后可选择晋升"
        end
        Controls.XPArea:SetToolTipString(xpTip)
    end
    Controls.UnitName:SetToolTipString(tooltip .. "[NEWLINE]" .. requirement)
end

include "RN_E2Rules"
if not RN_E2Rules.NavigationEnabled then return end

-- XP2's filter looks up a native Unit again to read ParkCharges. An independent
-- river ship has no such Unit. Bind only this privateer's saved status fields;
-- keep XP2's original filter for every native unit.
local RN_BaseFilterUnitStats = FilterUnitStatsFromUnitData
function FilterUnitStatsFromUnitData(data, ignoreStatType)
    if not data.RN_E2River then return RN_BaseFilterUnitStats(data, ignoreStatType) end
    if data.RN_Sinbad then
        return {
            {Value = (data.MaxDamage-data.Damage).."/"..data.MaxDamage, Label = "生命",
                FontIcon = "[ICON_Strength_Large]", IconName = "ICON_STRENGTH"},
            {Value = data.MaxMoves, Type = "BaseMoves", Label = "LOC_HUD_UNIT_PANEL_MOVEMENT",
                FontIcon = "[ICON_Movement_Large]", IconName = "ICON_MOVES"},
            {Value = data.ActionCharges, Label = "LOC_HUD_UNIT_PANEL_CHARGES",
                FontIcon = "[ICON_ReligionStat_Large]", IconName = "ICON_STATS_SPREADCHARGES"},
            {Value = data.Lifespan, Label = "LOC_HUD_UNIT_PANEL_LIFESPAN",
                FontIcon = "[ICON_Lifespan]", IconName = "ICON_LIFESPAN"},
        }
    end
    local stats = {
        {Value = (data.MaxDamage-data.Damage).."/"..data.MaxDamage, Label = "生命",
            FontIcon = "[ICON_Strength_Large]", IconName = "ICON_STRENGTH"},
        {Value = data.RangedCombat, Label = "LOC_HUD_UNIT_PANEL_RANGED_STRENGTH",
            FontIcon = "[ICON_RangedStrength_Large]", IconName = "ICON_RANGED_STRENGTH"},
        {Value = data.MaxMoves, Type = "BaseMoves", Label = "LOC_HUD_UNIT_PANEL_MOVEMENT",
            FontIcon = "[ICON_Movement_Large]", IconName = "ICON_MOVES"},
    }
    if data.Range > 0 then
        table.insert(stats, {Value = data.Range, Type = "Range", Label = "LOC_HUD_UNIT_PANEL_ATTACK_RANGE",
            FontIcon = "[ICON_Range_Large]", IconName = "ICON_RANGE"})
    end
    return stats
end

local function RN_ReadRiverData()
    local definition = GameInfo.Units[RN_S("UNIT_TYPE")]
    local data = InitSubjectData()
    data.RN_E2River = true
    data.UnitType, data.UnitID, data.Owner = definition.Index, -1, RN_Get("OWNER")
    data.Name, data.UnitTypeName = RN_S("NAME"), definition.Name
    data.IconName, data.PrefixOnlyIconName, data.EraOnlyIconName, data.FallbackIconName =
        GetUnitPortraitIconNamesFromDefinition(data.Owner, definition)
    data.Moves, data.MovementMoves, data.MaxMoves = RN_S("MOVES"), RN_S("MOVES"), RN_S("MAX_MOVES")+(RN_S("ADMIRAL_TURN_MOVE") or 0)
    data.InFormation, data.MilitaryFormation = false, RN_S("FORMATION")
    data.Combat, data.RangedCombat, data.Range = RN_S("COMBAT"), RN_S("RANGED"), RN_S("RANGE")
    data.Damage, data.MaxDamage, data.UnitExperience = RN_S("DAMAGE"), RN_S("MAX_DAMAGE"), RN_S("XP")
    data.RN_Sinbad = definition.UnitType=="UNIT_HERO_SINBAD"
    if data.RN_Sinbad and ExposedMembers.RN_ReadRiverSinbad then
        local lifespan,charges=ExposedMembers.RN_ReadRiverSinbad(data.Owner,RN_Get("SHIP_ID"))
        data.Lifespan,data.ActionCharges=lifespan or "—",charges or "—"
    end
    local count, level, nextXP = RN_S("PROMOTION_COUNT"), RN_S("LEVEL"), RN_S("NEXT_XP")
    data.RN_ProgressMissing = count == nil or level == nil or nextXP == nil
    if not data.RN_ProgressMissing then data.UnitLevel, data.MaxExperience = level, nextXP end
    -- A numeric-looking property is not evidence of an earned promotion.
    -- Zero actual promotions must never parse an empty-list value as ID 0.
    if count ~= nil and count > 0 then
        for id in string.gmatch(RN_S("PROMOTIONS"), "%d+") do
            local promotion = GameInfo.UnitPromotions[tonumber(id)]
            table.insert(data.CurrentPromotions, {Name = promotion.Name, Desc = promotion.Description, Level = promotion.Level})
        end
    end
    -- Reuse the original Move To action and icon. Its callback only changes
    -- interface mode and does not require a native Unit object.
    data.Actions={MOVE={},ATTACK={},INPLACE={},BUILD={},SPECIFIC={},SECONDARY={},
        displayOrder={primaryArea={"SPECIFIC","MOVE","ATTACK","INPLACE"},secondaryArea={"SECONDARY"}}}
    local move=GameInfo.UnitOperations["UNITOPERATION_MOVE_TO"]
    local attack=GameInfo.UnitOperations["UNITOPERATION_RANGE_ATTACK"]
    local skip=GameInfo.UnitOperations["UNITOPERATION_SKIP_TURN"]
    local status={action="state"};LuaEvents.RN_E2_CombatInput(status)
    local locked=RN_Get("PENDING")~=nil or status.busy==true or RN_Get("HALTED")==true
        or not Players[Game.GetLocalPlayer()]:IsTurnActive()
    AddActionToTable(data.Actions,move,locked or RN_E2Rules.RiverMoveBudget(RN_Get)<=0,
        Locale.Lookup(move.Description),move.Hash,function(_,_,mode)
            if mode==InterfaceModeTypes.MOVE_TO then LuaEvents.RN_E2_CancelMode()
            else LuaEvents.RN_E2_BeginRiverMove() end
        end)
    local melee=RN_E2Rules.RiverMeleeType(definition.UnitType)
    if melee or data.Range>0 then
        AddActionToTable(data.Actions,attack,locked,
            melee and "河上近战" or Locale.Lookup(attack.Description),attack.Hash,function(_,_,mode)
                if mode==InterfaceModeTypes.RANGE_ATTACK then LuaEvents.RN_E2_CancelMode()
                else LuaEvents.RN_E2_BeginAttack() end
            end)
    end
    if definition.PromotionClass=="PROMOTION_CLASS_NAVAL_RAIDER" and ExposedMembers.RN_CorsairRaidReady then
        local raid=GameInfo.UnitOperations["UNITOPERATION_COASTAL_RAID"]
        AddActionToTable(data.Actions,raid,locked or not RN_E2Rules.RaiderCanRaid(RN_Get),
            Locale.Lookup(raid.Description).."[NEWLINE]选择相邻岸上改良设施",raid.Hash,
            function() LuaEvents.RN_E2_BeginCoastalRaid() end)
    end
    if definition.UnitType=="UNIT_GREAT_ADMIRAL" and ExposedMembers.RN_RiverAdmiralRetreatReady then
        local command=GameInfo.UnitCommands.UNITCOMMAND_ACTIVATE_GREAT_PERSON
        local info={};LuaEvents.RN_E2_QueryRetire(info)
        local detail=info.plot and ("作用地块："..info.plot:GetX()..","..info.plot:GetY())
            or "当前河顶点没有符合退役条件的相邻水格"
        AddActionToTable(data.Actions,command,locked or info.plot==nil,
            "河上退役[NEWLINE]"..detail,command.Hash,function() LuaEvents.RN_E2_BeginRetire() end)
    end
    AddActionToTable(data.Actions,skip,locked,Locale.Lookup(skip.Description),skip.Hash,
        function() LuaEvents.RN_E2_SkipRiverShip() end)
    if definition.FormationClass=="FORMATION_CLASS_NAVAL" then
        local command=GameInfo.UnitCommands.UNITCOMMAND_DELETE
        local id=RN_RiverShipID
        AddActionToTable(data.Actions,command,locked,Locale.Lookup(command.Description),command.Hash,
            function() RN_ConfirmRiverDelete(id, definition.Name) end)
    end
    return data
end

-- The original preview/commands require a native Unit. The river data view
-- supplies status only; existing E2 controls still submit authoritative actions.
local RN_BaseReadTargetData, RN_BaseOnShowCombat = ReadTargetData, OnShowCombat
function ReadTargetData(attacker)
    if RN_RiverSelected then return false end
    local query={action="riverTarget"};LuaEvents.RN_E2_CombatInput(query)
    if query.over then return false end
    return RN_BaseReadTargetData(attacker)
end
function OnShowCombat(showCombat)
    if not RN_RiverSelected then return RN_BaseOnShowCombat(showCombat) end
    for _, id in ipairs({"CombatPreview_CombatStat", "CombatPreviewBanners", "EnemyUnitPanel", "CombatBreakdownPanel",
        "BuildActionsPanel"}) do Controls[id]:SetHide(true) end
    Controls.UnitListPopup:SetHide(false)
    Controls.PromotionBanner:SetHide(#GetSubjectData().CurrentPromotions == 0)
end
local RN_BaseRefresh = Refresh
function Refresh(player, unitID)
    if RN_RiverSelected and (player == nil or player == -1 or unitID == nil or unitID == -1) then
        if not RN_HasRiverShip() then RN_ClearRiverSelection(); Hide(); return end
        View(RN_ReadRiverData())
        Controls.SelectionPanelUnitPortrait:SetDisabled(true)
        return
    end
    RN_ClearRiverSelection()
    return RN_BaseRefresh(player, unitID)
end
local function RN_SelectRiverShip(id)
    if id ~= nil then
        if RN_FleetState.Get(id,"S_PHASE") ~= "RIVER"
            or RN_FleetState.Get(id,"OWNER") ~= Game.GetLocalPlayer() then return end
        RN_RiverShipID = id
    end
    if not RN_HasRiverShip() then return end
    UI.SetInterfaceMode(InterfaceModeTypes.SELECTION)
    UI.DeselectAllUnits(); UI.DeselectAllCities()
    g_selectedPlayerId, g_UnitId = -1, -1
    RN_RiverSelected = true
    LuaEvents.RN_E2_RiverSelectionChanged(true, RN_RiverShipID)
    Refresh(-1, -1)
    Controls.UnitPanelAlpha:SetToBeginning(); Controls.UnitPanelAlpha:Play()
    Controls.UnitPanelSlide:SetToBeginning(); Controls.UnitPanelSlide:Play()
    print("[RN E2 Panel] SELECTED vertex=" .. RN_S("VERTEX") .. " moves=" .. RN_S("MOVES")
        .. " attacks=" .. RN_S("ATTACKS") .. " damage=" .. RN_S("DAMAGE") .. " xp=" .. RN_S("XP")
        .. " level=" .. tostring(RN_S("LEVEL")) .. " promotion_count=" .. tostring(RN_S("PROMOTION_COUNT"))
        .. " rendered_promotions=" .. #GetSubjectData().CurrentPromotions)
end
local RN_SeaAttackOption
local function RN_ShoreOption(unit)
    local query={action="shoreOption",kind="UNIT",owner=unit:GetOwner(),id=unit:GetID()}
    LuaEvents.RN_E2_CombatInput(query)
    return query
end

local function RN_RefreshRiverShip()
    if RN_RiverSelected then Refresh(-1, -1); return end
    local previous=RN_SeaAttackOption
    if previous==nil then return end
    local unit=UI.GetHeadSelectedUnit()
    if unit==nil or unit:GetOwner()~=previous.owner or unit:GetID()~=previous.id then return end
    local current=RN_ShoreOption(unit)
    if current.allowed~=previous.allowed or current.ship~=previous.ship then
        Refresh(current.owner, current.id)
    end
end
-- DeselectAllUnits queues the old native unit's deselection event. That
-- event can arrive after the river panel is shown and hide it again.
-- A selected native unit still uses the original handler and clears the
-- river selection normally; only the stale deselection is irrelevant here.
local RN_BaseSelectionChanged = OnUnitSelectionChanged
Events.UnitSelectionChanged.Remove(RN_BaseSelectionChanged)
function OnUnitSelectionChanged(player, unitID, x, y, z, selected, editable)
    if not selected and RN_RiverSelected and RN_HasRiverShip() then
        print("[RN E2 Panel] NATIVE_DESELECT_IGNORED player=" .. player .. " unit=" .. unitID)
        return
    end
    return RN_BaseSelectionChanged(player, unitID, x, y, z, selected, editable)
end
Events.UnitSelectionChanged.Add(OnUnitSelectionChanged)
local function RN_OnCitySelected(owner, cityID, x, y, z, selected)
    if selected then RN_ClearRiverSelection() end
end
local RN_BaseInputAction, RN_BaseInputHandler = OnInputActionTriggered, OnInputHandler
Events.InputActionTriggered.Remove(RN_BaseInputAction)
function OnInputActionTriggered(actionID)
    if not RN_RiverSelected then
        if actionID==Input.GetActionId("Attack") then
            local unit=UI.GetHeadSelectedUnit()
            if unit~=nil then
                local query=RN_ShoreOption(unit)
                if query.allowed then LuaEvents.RN_E2_BeginShoreAttack(query);return end
            end
        end
        RN_BaseInputAction(actionID);return
    end
    if actionID==Input.GetActionId("Attack") then LuaEvents.RN_E2_BeginAttack();return end
    for _,name in ipairs({"UNITOPERATION_MOVE_TO","UNITOPERATION_RANGE_ATTACK","UNITOPERATION_SKIP_TURN"}) do
        if actionID==Input.GetActionId(GameInfo.UnitOperations[name].HotkeyId) then RN_BaseInputAction(actionID);return end
    end
end
Events.InputActionTriggered.Add(OnInputActionTriggered)
local RN_BaseGetActions=GetUnitActionsTable
function GetUnitActionsTable(unit)
    local actions=RN_BaseGetActions(unit)
    local query=RN_ShoreOption(unit)
    RN_SeaAttackOption=query.sea and query.kind=="UNIT" and query or nil
    if not query.allowed then return actions end
    local operation=GameInfo.UnitOperations[query.kind=="AIR" and "UNITOPERATION_AIR_ATTACK" or "UNITOPERATION_RANGE_ATTACK"]
    for _,category in ipairs({"MOVE","ATTACK","INPLACE","BUILD","SPECIFIC"}) do
        for i=#actions[category],1,-1 do
            if actions[category][i].userTag==operation.Hash then table.remove(actions[category],i) end
        end
    end
    AddActionToTable(actions,operation,false,Locale.Lookup(operation.Description),operation.Hash,
        function() LuaEvents.RN_E2_BeginShoreAttack(query) end)
    return actions
end
ContextPtr:SetInputHandler(function(input)
    if RN_RiverSelected then return false end
    return RN_BaseInputHandler(input)
end, true)
LuaEvents.RN_E2_SelectRiverShip.Add(RN_SelectRiverShip)
local function RN_CancelRiverSelection()
    if RN_RiverSelected then RN_ClearRiverSelection();Hide() end
end
LuaEvents.RN_E2_ClearRiverSelection.Add(RN_CancelRiverSelection)
Events.GameCoreEventPublishComplete.Add(RN_RefreshRiverShip)
Events.LocalPlayerTurnBegin.Add(RN_RefreshRiverShip)
Events.CitySelectionChanged.Add(RN_OnCitySelected)
ContextPtr:SetShutdown(function()
    LuaEvents.RN_E2_SelectRiverShip.Remove(RN_SelectRiverShip)
    LuaEvents.RN_E2_ClearRiverSelection.Remove(RN_CancelRiverSelection)
    Events.GameCoreEventPublishComplete.Remove(RN_RefreshRiverShip)
    Events.LocalPlayerTurnBegin.Remove(RN_RefreshRiverShip)
    Events.CitySelectionChanged.Remove(RN_OnCitySelected)
    Events.InputActionTriggered.Remove(OnInputActionTriggered)
    Events.UnitSelectionChanged.Remove(OnUnitSelectionChanged)
end)
print("[RN E2 Panel] 0.4.8-e2-count1 river data view registered")
