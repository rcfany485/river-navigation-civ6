-- The first record retains the original save keys.
RN_FleetState = {}
local F = RN_FleetState

function F.Key(shipID, field)
    if shipID == 1 then return "RN_E2_" .. field end
    return "RN_FLEET_" .. shipID .. "_" .. field
end

function F.Get(shipID, field)
    if Game == nil then return nil end
    local value = Game:GetProperty(F.Key(shipID, field))
    -- Saves through v48 only stored privateers in the river fleet.
    if field == "S_UNIT_TYPE" then return value or "UNIT_PRIVATEER" end
    return value
end

function F.Count()
    return (Game ~= nil and Game:GetProperty("RN_FLEET_COUNT")) or 1
end

function F.EntryID(owner, nativeID)
    local count = F.Count()
    for id = 1, count do
        local phase = F.Get(id, "S_PHASE")
        if phase == nil or (phase == "SEA" and F.Get(id, "OWNER") == owner
            and F.Get(id, "SHIP_ID") == nativeID) then return id end
    end
    return count + 1
end

function F.FindEntered(owner, nativeID)
    for id = 1, F.Count() do
        if F.Get(id, "S_PHASE") == "RIVER" and F.Get(id, "OWNER") == owner
            and F.Get(id, "DELETED_ID") == nativeID then return id end
    end
end

function F.Occupied(vertex, shipID, visible)
    local target = tonumber(vertex)
    if target == nil then return false end
    for id = 1, F.Count() do
        local phase = F.Get(id, "S_PHASE")
        if id ~= shipID and (phase == "RIVER" or phase == "EXIT")
            and tonumber(F.Get(id, "S_VERTEX")) == target
            and (visible == nil or visible(id)) then return true end
    end
    return false
end
