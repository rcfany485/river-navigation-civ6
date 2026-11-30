include "UnitFlagManager"
local RN_BaseFlagClick=OnUnitFlagClick
function OnUnitFlagClick(owner,id)
    local query={action="click",kind="UNIT",owner=owner,id=id}
    LuaEvents.RN_E2_CombatInput(query)
    if not query.handled then return RN_BaseFlagClick(owner,id) end
end

LuaEvents.RN_RefreshCarrierDeck.Add(function(owner,id)
    local flag=GetUnitFlag(owner,id)
    if flag then flag:UpdateAircraftCounter() end
end)
