-- Keep the native popup, delay animation, layout and screen-edge positioning.
include "PlotTooltip_Expansion2"
local RN_BaseFetchData=FetchData
local RN_BaseGetDetails=GetDetails
local RN_BaseMouse=RealizeNewPlotTooltipMouse
local RN_BaseTouch=RealizeNewPlotTooltipTouch
local hovered,lastKey=nil,nil

function FetchData(plot)
    local data=RN_BaseFetchData(plot)
    if hovered~=nil then
        data.RN_RiverEdge=hovered
        data.TerrainTypeName=hovered.name
        data.IsLake=false
    end
    return data
end

function GetDetails(data)
    if data.RN_RiverEdge~=nil then return data.RN_RiverEdge.details end
    return RN_BaseGetDetails(data)
end

function RealizeNewPlotTooltipMouse()
    local target={}
    LuaEvents.RN_E2_QueryRiverHover(target)
    local key=target.edgeID or ("plot:"..tostring(UI.GetCursorPlotID()))
    hovered=target.edgeID and target or nil
    if key~=lastKey then
        lastKey=key
        -- Native invalidation resets its private plotId cache. The recursive
        -- mouse realization sees the same edge key, then calls the base once.
        OnPlotInfoUpdate()
        return
    end
    RN_BaseMouse()
end

function RealizeNewPlotTooltipTouch(input)
    hovered,lastKey=nil,nil
    return RN_BaseTouch(input)
end
