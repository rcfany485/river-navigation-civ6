include "ActionPanel_Expansion2"
include "RN_FleetState"

local function RN_ReadyRiverShip()
    local owner=Game.GetLocalPlayer()
    local player=Players[owner]
    if player==nil or not player:IsTurnActive() or not Game.IsAllowTacticalCommands(owner) then return end
    local F = RN_FleetState
    for id = 1, F.Count() do
        if F.Get(id,"OWNER")==owner and F.Get(id,"S_PHASE")=="RIVER"
            and F.Get(id,"PENDING")==nil and F.Get(id,"HALTED")~=true
            and F.Get(id,"S_MOVES")>0 and F.Get(id,"S_SKIP_TURN")~=Game.GetCurrentGameTurn() then
            return id
        end
    end
end
local RN_BaseCheckMoves=CheckUnitsHaveMovesState
function CheckUnitsHaveMovesState()
    return RN_BaseCheckMoves() or RN_ReadyRiverShip()~=nil
end
local RN_BaseDoEndTurn=DoEndTurn
function DoEndTurn(optionalBlocker)
    local owner=Game.GetLocalPlayer()
    local player=Players[owner]
    if player==nil or UI.IsProcessingMessages()
        or (player:CanUnreadyTurn() and not UI.IsTurnTimerElapsed(owner)) then
        return RN_BaseDoEndTurn(optionalBlocker)
    end
    local blocker=optionalBlocker or NotificationManager.GetFirstEndTurnBlocking(owner)
    local unitStep=blocker==EndTurnBlockingTypes.NO_ENDTURN_BLOCKING
        or blocker==EndTurnBlockingTypes.ENDTURN_BLOCKING_UNIT_NEEDS_ORDERS
        or blocker==EndTurnBlockingTypes.ENDTURN_BLOCKING_UNITS
    if unitStep then
        local F = RN_FleetState
        local state={};LuaEvents.RN_E2_QueryRiverSelection(state)
        if state.busy then return end
        for id = 1, F.Count() do
            if F.Get(id,"OWNER")==owner and F.Get(id,"PENDING")~=nil then return end
        end
        local id = RN_ReadyRiverShip()
        if id~=nil and player:GetUnits():GetFirstReadyUnit()==nil then
            local location={shipID=id};LuaEvents.RN_E2_QueryRiverLocation(location)
            if location.x~=nil then UI.LookAtPlot(location.x,location.y) end
            LuaEvents.RN_E2_SelectRiverShip(id)
            print("[RN PLAYER READY] river selected; native ready list empty")
            return
        end
    end
    return RN_BaseDoEndTurn(optionalBlocker)
end
local lastReady=nil
local function RN_RefreshReady()
    local ready=RN_ReadyRiverShip()~=nil
    if ready~=lastReady then lastReady=ready;ContextPtr:RequestRefresh() end
end
Events.GameCoreEventPublishComplete.Add(RN_RefreshReady)
Events.LoadScreenClose.Add(RN_RefreshReady)
ContextPtr:SetShutdown(function()
    Events.GameCoreEventPublishComplete.Remove(RN_RefreshReady)
    Events.LoadScreenClose.Remove(RN_RefreshReady)
end)
