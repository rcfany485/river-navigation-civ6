include "CityBannerManager"
local RN_BaseStrikeClick=OnCityStrikeButtonClick
function OnCityStrikeButtonClick(owner,id)
    RN_BaseStrikeClick(owner,id)
    LuaEvents.RN_E2_BeginShoreAttack({kind="CITY",owner=owner,id=id})
end
local RN_BaseUpdateRangeStrike=CityBanner.UpdateRangeStrike
function CityBanner:UpdateRangeStrike()
    RN_BaseUpdateRangeStrike(self)
    local city=self:GetCity()
    local district=self:GetDistrict()
    if city==nil or district==nil or district:GetType()~=GameInfo.Districts["DISTRICT_CITY_CENTER"].Index
        or city:GetOwner()~=Game.GetLocalPlayer() or self.m_Instance.CityStrike==nil then return end
    local query={action="shoreOption",kind="CITY",owner=city:GetOwner(),id=city:GetID()}
    LuaEvents.RN_E2_CombatInput(query)
    if query.allowed then self.m_Instance.CityStrike:SetHide(false) end
end
-- Use the original banner refresh, including its native attack permission.
local function RN_RefreshCityFire() RefreshPlayerRangeStrike(Game.GetLocalPlayer()) end
Events.GameCoreEventPublishComplete.Add(RN_RefreshCityFire)
Events.LoadScreenClose.Add(RN_RefreshCityFire)
local RN_BaseCityShutdown=OnShutdown
ContextPtr:SetShutdown(function()
    Events.GameCoreEventPublishComplete.Remove(RN_RefreshCityFire)
    Events.LoadScreenClose.Remove(RN_RefreshCityFire)
    -- FlushChanges otherwise retains this included manager after an in-process
    -- read, when its Lua globals have already been released.
    Events.GameCoreEventPublishComplete.Remove(FlushChanges)
    RN_BaseCityShutdown()
end)
local RN_BaseCityClick=OnCityBannerClick
function OnCityBannerClick(owner,id)
    local query={action="click",kind="CITY",owner=owner,id=id}
    LuaEvents.RN_E2_CombatInput(query)
    if not query.handled then return RN_BaseCityClick(owner,id) end
end
local RN_BaseCityInitialize=CityBanner.Initialize
function CityBanner:Initialize(owner,id,...)
    RN_BaseCityInitialize(self,owner,id,...)
    if owner==Game.GetLocalPlayer() and self.m_Instance.CityStrikeButton~=nil then
        self.m_Instance.CityStrikeButton:RegisterCallback(Mouse.eLClick,OnCityStrikeButtonClick)
    end
    if self.m_Instance.CityBannerButton~=nil then
        self.m_Instance.CityBannerButton:RegisterMouseEnterCallback(function()
            LuaEvents.RN_E2_CombatTargetHover("CITY",owner,id,true)
        end)
        self.m_Instance.CityBannerButton:RegisterMouseExitCallback(function()
            LuaEvents.RN_E2_CombatTargetHover("CITY",owner,id,false)
        end)
    end
end
