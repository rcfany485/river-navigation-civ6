if ContextPtr:GetID() ~= "ProductionPanel" then return end

-- The production panel can include ToolTipHelper through several scripts.
if RN_NavalProductionTooltipRegistered then return end
RN_NavalProductionTooltipRegistered = true

include "RN_NavigationText"

local function AddNavalProductionRequirements()
    -- Heroes & Legends can replace this formatter after loading ToolTipHelper.
    local baseUnitToolTip = ToolTipHelper.GetUnitToolTip
    ToolTipHelper.GetUnitToolTip = function(unitType, formationType, buildQueue)
        local tooltip = baseUnitToolTip(unitType, formationType, buildQueue)
        if buildQueue == nil then return tooltip end

        local requirement = RN_UnitRequirementText(GameInfo.Units[unitType].UnitType)
        if requirement == nil then return tooltip end
        return tooltip .. "[NEWLINE][NEWLINE]" .. requirement
    end
    Events.LoadGameViewStateDone.Remove(AddNavalProductionRequirements)
end

Events.LoadGameViewStateDone.Add(AddNavalProductionRequirements)
