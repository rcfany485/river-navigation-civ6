local plotTooltipPath = "/InGame/HUD/PlotToolTip"
local refreshInterval = 0.05
local elapsed = 0
local hoveredEdge = nil
local hiddenPlotTooltip = nil
local dragging = false
local shiftDown = false

local function Clear(refreshPlot)
    if hoveredEdge == nil then return end
    hoveredEdge = nil
    Controls.RiverTooltip:SetHide(true)
    if hiddenPlotTooltip ~= nil then
        hiddenPlotTooltip:SetHide(false)
        hiddenPlotTooltip = nil
        if refreshPlot then LuaEvents.PlotInfo_UpdatePlotTooltip() end
    end
end

local function Update(dt)
    elapsed = elapsed + dt
    if elapsed < refreshInterval then return end
    elapsed = 0

    local target = {}
    if not dragging and UIManager:GetMouseOverWorld() and not TTManager:IsTooltipShowing() then
        LuaEvents.RN_E2_QueryRiverHover(target)
    end
    if target.edgeID == nil then
        Clear(UIManager:GetMouseOverWorld() and not dragging and not TTManager:IsTooltipShowing())
        return
    end

    local followsMouse = UserConfiguration.GetValue("PlotToolTipFollowsMouse") == 1
    if hoveredEdge ~= target.edgeID then
        if hiddenPlotTooltip == nil then
            local plotTooltip = ContextPtr:LookUpControl(plotTooltipPath)
            if plotTooltip ~= nil and not plotTooltip:IsHidden() then
                plotTooltip:SetHide(true)
                hiddenPlotTooltip = plotTooltip
            end
        end
        hoveredEdge = target.edgeID
        Controls.RiverName:LocalizeAndSetText(target.name)
        Controls.RiverDetails:SetText(table.concat(target.details, "[NEWLINE]"))
        Controls.RiverInfo:CalculateSize()
        local width, height = Controls.RiverInfo:GetSizeVal()
        Controls.RiverBacking:SetSizeVal(width + 20, height + 20)
        Controls.RiverTooltip:SetSizeVal(width + 20, height + 20)
        local delay = 0
        if followsMouse and not shiftDown then
            delay = UserConfiguration.GetPlotTooltipDelay() or 1.1
        end
        Controls.RiverTooltip:SetPauseTime(delay)
        Controls.RiverTooltip:SetToBeginning()
        Controls.RiverTooltip:Play()
        Controls.RiverTooltip:SetHide(false)
    end

    if followsMouse then
        local x, y = UIManager:GetMousePos()
        local screenWidth, screenHeight = UIManager:GetScreenSizeVal()
        local width, height = Controls.RiverTooltip:GetSizeVal()
        local left, bottom = x + 40, screenHeight - y - 20
        if left + width > screenWidth then left = x - 40 - width end
        if bottom + height > screenHeight - 50 then bottom = bottom - height end
        Controls.RiverTooltip:SetOffsetVal(math.max(0, left), math.max(0, bottom))
    else
        Controls.RiverTooltip:SetOffsetVal(0, 200)
    end
end

local function OnDragBegin()
    dragging = true
    Clear(false)
end

local function OnDragEnd()
    dragging = false
end

local function EnableContext()
    -- InGame loads additional UI contexts hidden. Only the popup starts hidden.
    ContextPtr:SetHide(false)
end

LuaEvents.WorldInput_DragMapBegin.Add(OnDragBegin)
LuaEvents.WorldInput_DragMapEnd.Add(OnDragEnd)
ContextPtr:SetInitHandler(EnableContext)
Events.LoadGameViewStateDone.Add(EnableContext)
ContextPtr:SetInputHandler(function(input)
    shiftDown = input:IsShiftDown()
    return false
end, true)
ContextPtr:SetUpdate(Update)
ContextPtr:SetShutdown(function()
    Clear(false)
    Events.LoadGameViewStateDone.Remove(EnableContext)
    LuaEvents.WorldInput_DragMapBegin.Remove(OnDragBegin)
    LuaEvents.WorldInput_DragMapEnd.Remove(OnDragEnd)
end)
