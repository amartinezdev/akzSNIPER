-- LibDBIcon-1.0 compatible minimap button, built from the GPLv2+ DBIcon API.
-- Original LibDBIcon copyright (C) 2008-2010 Rabbit; GPL-2.0-or-later.
-- This is a compact adapted implementation; see docs/THIRD_PARTY_NOTICES.md.
-- It honors LibStub versioning, LDB launchers, movable Minimap buttons, and
-- :Register/:Refresh/:Show/:Hide/:IsRegistered/:GetMinimapButton.
local LDB=LibStub("LibDataBroker-1.1",true)
if not LDB then return end
local lib=LibStub:NewLibrary("LibDBIcon-1.0",20)
if not lib then return end
lib.objects=lib.objects or {}
lib.notCreated=lib.notCreated or {}
lib.callbacks=lib.callbacks or LibStub("CallbackHandler-1.0"):New(lib)
local shapes={
    ROUND={true,true,true,true},
    SQUARE={false,false,false,false},
    ["CORNER-TOPLEFT"]={true,false,false,false},
    ["CORNER-TOPRIGHT"]={false,false,true,false},
    ["CORNER-BOTTOMLEFT"]={false,true,false,false},
    ["CORNER-BOTTOMRIGHT"]={false,false,false,true},
    ["SIDE-LEFT"]={true,true,false,false},
    ["SIDE-RIGHT"]={false,false,true,true},
    ["SIDE-TOP"]={true,false,true,false},
    ["SIDE-BOTTOM"]={false,true,false,true},
    ["TRICORNER-TOPLEFT"]={true,true,true,false},
    ["TRICORNER-TOPRIGHT"]={true,false,true,true},
    ["TRICORNER-BOTTOMLEFT"]={true,true,false,true},
    ["TRICORNER-BOTTOMRIGHT"]={false,true,true,true},
}
local function position(btn)
    if not Minimap then return end
    local angle=math.rad(tonumber(btn.db and btn.db.minimapPos) or 225)
    local x,y=math.cos(angle),math.sin(angle)
    local quadrant=1
    if x<0 then quadrant=quadrant+1 end
    if y>0 then quadrant=quadrant+2 end
    local shape=(GetMinimapShape and GetMinimapShape()) or "ROUND"
    local allowed=shapes[shape] or shapes.ROUND
    local width=(type(Minimap.GetWidth)=="function" and Minimap:GetWidth() or 140)/2+5
    local height=(type(Minimap.GetHeight)=="function" and Minimap:GetHeight() or 140)/2+5
    if allowed[quadrant] then
        x,y=x*width,y*height
    else
        local dw=math.sqrt(2*width*width)-10
        local dh=math.sqrt(2*height*height)-10
        x=math.max(-width,math.min(x*dw,width))
        y=math.max(-height,math.min(y*dh,height))
    end
    btn:ClearAllPoints()
    btn:SetPoint("CENTER",Minimap,"CENTER",x,y)
end
local function calcAngle(y,x)
    if math.atan2 then return math.atan2(y,x) end
    if x==0 then return y>=0 and math.pi/2 or -math.pi/2 end
    local a=math.atan(y/x)
    if x<0 then a=a+(y>=0 and math.pi or -math.pi) end
    return a
end
local function dragStep(button)
    local cx,cy=Minimap:GetCenter()
    local mx,my=GetCursorPosition()
    local scale=Minimap:GetEffectiveScale() or 1
    mx,my=mx/scale,my/scale
    local angle=(math.deg(calcAngle(my-cy,mx-cx))+360)%360
    if button.db then button.db.minimapPos=angle end
    position(button)
end
local function startDrag(button)
    button.isMoving=true
    button:SetScript("OnUpdate",dragStep)
    if GameTooltip then GameTooltip:Hide() end
end
local function endDrag(button)
    button.isMoving=nil
    button:SetScript("OnUpdate",nil)
end
local function enter(button)
    if button.isMoving then return end
    local data=button.dataObject
    if data and data.OnTooltipShow and GameTooltip then
        GameTooltip:SetOwner(button,"ANCHOR_LEFT")
        data.OnTooltipShow(GameTooltip)
        GameTooltip:Show()
    elseif data and data.OnEnter then
        data.OnEnter(button)
    end
end
local function leave(button)
    local data=button.dataObject
    if GameTooltip then GameTooltip:Hide() end
    if data and data.OnLeave then data.OnLeave(button) end
end
local function makeButton(name,data,db)
    if not Minimap then return nil end
    local button=CreateFrame("Button","LibDBIcon10_"..name,Minimap)
    button.dataObject=data
    button.db=db
    button:SetSize(31,31)
    button:SetFrameStrata("MEDIUM")
    button:SetFrameLevel(8)
    if button.RegisterForClicks then button:RegisterForClicks("AnyUp") end
    if button.RegisterForDrag then button:RegisterForDrag("LeftButton") end
    button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    local border=button:CreateTexture(nil,"OVERLAY")
    border:SetSize(53,53)
    border:SetPoint("TOPLEFT")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    local bg=button:CreateTexture(nil,"BACKGROUND")
    bg:SetSize(20,20)
    bg:SetPoint("TOPLEFT",7,-5)
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    local icon=button:CreateTexture(nil,"ARTWORK")
    icon:SetSize(20,20)
    icon:SetPoint("TOPLEFT",7,-5)
    icon:SetTexture(data.icon)
    icon:SetTexCoord(.05,.95,.05,.95)
    button.icon=icon
    button:SetScript("OnClick",function(self,which)
        if self.dataObject.OnClick then self.dataObject.OnClick(self,which) end
    end)
    button:SetScript("OnEnter",enter)
    button:SetScript("OnLeave",leave)
    button:SetScript("OnDragStart",startDrag)
    button:SetScript("OnDragStop",endDrag)
    position(button)
    if db and db.hide then button:Hide() else button:Show() end
    lib.objects[name]=button
    if lib.callbacks then lib.callbacks:Fire("LibDBIcon_IconCreated",button,name) end
    return button
end
-- Keep the icon data dynamic, so competing LDB displays see changes as well.
if not lib.callbackRegistered then
    function lib:IconCallback(_,name,key,value)
        local button=lib.objects[name]
        if button and button.icon then button.icon:SetTexture(value) end
    end
    LDB.RegisterCallback(lib,"LibDataBroker_AttributeChanged__icon","IconCallback")
    lib.callbackRegistered=true
end
function lib:Register(name,data,db)
    if self.disabled then return end
    if self.objects[name] or self.notCreated[name] then return end
    if not data or not data.icon then error("LibDBIcon requires an LDB icon") end
    db=db or {}
    self.notCreated[name]={data,db}
    if Minimap then
        local button=makeButton(name,data,db)
        if button then self.notCreated[name]=nil end
    end
end
function lib:IsRegistered(name)
    return (self.objects[name] or self.notCreated[name]) and true or false
end
function lib:GetMinimapButton(name)
    return self.objects[name]
end
function lib:Refresh(name,db)
    local button=self.objects[name]
    if not button then return end
    if db then button.db=db end
    position(button)
    if self.disabled or (button.db and button.db.hide) then button:Hide() else button:Show() end
end
function lib:Show(name)
    if self.disabled then return end
    local button=self.objects[name]
    if not button and self.notCreated[name] then
        local pending=self.notCreated[name]
        button=makeButton(name,pending[1],pending[2])
        if button then self.notCreated[name]=nil end
    end
    if button then button:Show();position(button) end
end
function lib:Hide(name)
    local button=self.objects[name]
    if button then button:Hide() end
end

function lib:EnableLibrary()
    self.disabled=nil
    for _,button in pairs(self.objects) do
        if not button.db or not button.db.hide then
            button:Show()
            position(button)
        end
    end
end
function lib:DisableLibrary()
    self.disabled=true
    for _,button in pairs(self.objects) do button:Hide() end
end
-- Re-evaluate minimap geometry after login when minimap shape/scale addons
-- have had an opportunity to install their GetMinimapShape overrides.
if not lib.loggedIn then
    local loginFrame=CreateFrame("Frame")
    loginFrame:RegisterEvent("PLAYER_LOGIN")
    loginFrame:SetScript("OnEvent",function(self,event)
        if event~="PLAYER_LOGIN" then return end
        self:UnregisterEvent("PLAYER_LOGIN")
        lib.loggedIn=true
        for _,button in pairs(lib.objects) do
            position(button)
            if lib.disabled or (button.db and button.db.hide) then button:Hide()
            else button:Show() end
        end
    end)
end
