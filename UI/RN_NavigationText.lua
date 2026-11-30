-- Read the independent approved-parameter component shared by river logic/UI.
-- This is a static lookup, built once per UI context, not a plot/unit scan.
local requirements = {}
for row in GameInfo.RN_P1Parameters() do
    requirements[row.UnitType] = row
end
local depthMetres = {}
for row in GameInfo.RN_DepthLevels() do
    depthMetres[row.DepthGrade] = row.DepthM
end

function RN_FormatWidthDM(widthDM)
    -- Integer decimetres: formatting only, no rounding or recalculation.
    return string.format("%d.%d", math.floor(widthDM / 10), widthDM % 10)
end

function RN_UnitRequirementText(unitType)
    if unitType == "UNIT_GREAT_ADMIRAL" or unitType == "UNIT_HERO_SINBAD" then
        return Locale.Lookup("LOC_RN_NAV_EXEMPT")
    end
    local row = requirements[unitType]
    if row == nil then
        return nil
    end
    return Locale.Lookup("LOC_RN_NAV_UNIT_REQUIREMENT", row.DepthGrade,
        depthMetres[row.DepthGrade], RN_FormatWidthDM(row.RequiredWidthDM))
end
