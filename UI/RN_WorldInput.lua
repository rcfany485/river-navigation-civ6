include "WorldInput_Expansion2"
LuaEvents.RN_E2_ClearNativeMovementPath.Add(ClearMovementPath)
local RN_BaseShutdown = OnShutdown
ContextPtr:SetShutdown(function()
    LuaEvents.RN_E2_ClearNativeMovementPath.Remove(ClearMovementPath)
    RN_BaseShutdown()
end)

local RN_BaseRealizeMovementPath=RealizeMovementPath
function RealizeMovementPath(...)
    local request={}
    LuaEvents.RN_E2_QueryNativePath(request)
    if request.suppress then return end
    return RN_BaseRealizeMovementPath(...)
end

local RN_BaseRangeClick=OnMouseUnitRangeAttack
function OnMouseUnitRangeAttack(input)
    local query={action="click",plot=UI.GetCursorPlotID()}
    LuaEvents.RN_E2_CombatInput(query)
    if query.handled then return true end
    return RN_BaseRangeClick(input)
end
local RN_BaseCityRangeClick=CityRangeAttack
function CityRangeAttack(input)
    local query={action="click",plot=UI.GetCursorPlotID()}
    LuaEvents.RN_E2_CombatInput(query)
    if query.handled then return true end
    return RN_BaseCityRangeClick(input)
end
local RN_BaseAirClick=UnitAirAttack
function UnitAirAttack(input)
    local query={action="click",plot=UI.GetCursorPlotID()}
    LuaEvents.RN_E2_CombatInput(query)
    if query.handled then return true end
    return RN_BaseAirClick(input)
end
local RN_BaseMoveCancel=OnMouseMoveToCancel
function OnMouseMoveToCancel(input)
    local query={}
    LuaEvents.RN_E2_QueryRiverSelection(query)
    if query.selected then
        LuaEvents.RN_E2_CancelMode();return true
    end
    return RN_BaseMoveCancel(input)
end
local RN_BaseRangeEnter=OnInterfaceModeChange_UnitRangeAttack
function OnInterfaceModeChange_UnitRangeAttack(mode)
    local query={action="state"};LuaEvents.RN_E2_CombatInput(query)
    if query.active and query.sourceKind=="RIVER" then
        g_targetPlots={};UIManager:SetUICursor(CursorTypes.RANGE_ATTACK);return
    end
    return RN_BaseRangeEnter(mode)
end
