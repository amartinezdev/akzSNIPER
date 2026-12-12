-- akzSNIPER 1.5.2 minimap launcher. Dragging owns no AH/purchase state.
local ADDON,LDB_NAME="akzSNIPER","akzSNIPER"
local ICON="Interface\\Icons\\Ability_Hunter_SniperShot"
local dbicon,launcher,positionDB
local driver=CreateFrame("Frame","akzSNIPERMinimapDragController")
local moving
local wireDragging
local shapes={
    ROUND={true,true,true,true},SQUARE={false,false,false,false},
    ["CORNER-TOPLEFT"]={false,false,false,true},["CORNER-TOPRIGHT"]={false,false,true,false},
    ["CORNER-BOTTOMLEFT"]={false,true,false,false},["CORNER-BOTTOMRIGHT"]={true,false,false,false},
    ["SIDE-LEFT"]={false,true,false,true},["SIDE-RIGHT"]={true,false,true,false},
    ["SIDE-TOP"]={false,false,true,true},["SIDE-BOTTOM"]={true,true,false,false},
    ["TRICORNER-TOPLEFT"]={false,true,true,true},["TRICORNER-TOPRIGHT"]={true,false,true,true},
    ["TRICORNER-BOTTOMLEFT"]={true,true,false,true},["TRICORNER-BOTTOMRIGHT"]={true,true,true,false},
}
local function notify(message)
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage(AKZ_L"|cffffffff[|rakz|cfffff468SNIPER|r|cffffffff]|r "..message) end
end
local function settings()
    if type(akzSNIPERDB)~="table" then return nil end
    if type(akzSNIPERDB.minimap)~="table" then akzSNIPERDB.minimap={} end
    local db=akzSNIPERDB.minimap
    db.lock=false;db.isButtonLocked=false
    if type(db.hide)~="boolean" then db.hide=false end
    local angle=tonumber(db.minimapPos)
    db.minimapPos=angle and angle==angle and angle>=0 and angle<=360 and angle or 225
    return db
end
local function getButton()
    return dbicon and dbicon.GetMinimapButton and dbicon:GetMinimapButton(LDB_NAME)
end
local function position(button)
    if not button or not Minimap or not positionDB then return end
    local angle=math.rad(positionDB.minimapPos or 225)
    local x,y=math.cos(angle),math.sin(angle)
    local q=1;if x<0 then q=q+1 end;if y>0 then q=q+2 end
    local shape=shapes[(GetMinimapShape and GetMinimapShape()) or "ROUND"] or shapes.ROUND
    local radius=tonumber(dbicon and dbicon.radius) or 5
    local w,h=Minimap:GetWidth()/2+radius,Minimap:GetHeight()/2+radius
    if shape[q] then x,y=x*w,y*h
    else
        x=math.max(-w,math.min(x*(math.sqrt(2*w*w)-10),w))
        y=math.max(-h,math.min(y*(math.sqrt(2*h*h)-10),h))
    end
    button:ClearAllPoints();button:SetPoint("CENTER",Minimap,"CENTER",x,y)
end
local function step(button)
    local cx,cy=Minimap:GetCenter()
    local x,y=GetCursorPosition()
    local scale=Minimap:GetEffectiveScale() or 1
    if not cx or not cy or not x or not y or scale<=0 then return end
    x,y=x/scale-cx,y/scale-cy
    if x==0 and y==0 then return end
    local a
    if math.atan2 then a=math.atan2(y,x)
    elseif x==0 then a=y>=0 and math.pi/2 or -math.pi/2
    else a=math.atan(y/x);if x<0 then a=a+(y>=0 and math.pi or -math.pi) end end
    positionDB.minimapPos=(math.deg(a)+360)%360
    -- Do NOT call LibDBIcon:Refresh here: some installed versions replace
    -- OnDragStart/OnDragStop in Refresh, including during the drag itself.
    position(button)
end
local function stop(button,hidden)
    if moving~=button then return end
    if button._akzDragging then
        if not hidden then step(button) end
        button._akzIgnoreClickUntil=GetTime()+.25
    end
    button._akzDragging=false;button.isMoving=nil;button._akzMouseButton=nil
    moving=nil
end
local function mouseDown(button,which)
    if which~="LeftButton" and which~="RightButton" then return end
    if wireDragging then wireDragging() end
    if moving then stop(moving,true) end
    positionDB=settings();if not positionDB then return end
    button.db=positionDB
    local x,y=GetCursorPosition()
    button._akzStartX=x;button._akzStartY=y;button._akzMouseButton=which
    moving=button
end
local function beginDrag(button,which)
    if moving~=button then mouseDown(button,which or "LeftButton") end
    if moving~=button then return end
    button._akzDragging=true;button.isMoving=true
    if GameTooltip then GameTooltip:Hide() end
    step(button)
end
local function endDrag(button) stop(button,false) end
wireDragging=function()
    local button=getButton()
    if not button or not Minimap then return end
    button:SetMovable(true);button:EnableMouse(true)
    button:RegisterForDrag("LeftButton","RightButton")
    button:SetFrameLevel(math.max(button:GetFrameLevel(),Minimap:GetFrameLevel()+10))
    if Minimap.GetFrameStrata and button.SetFrameStrata then button:SetFrameStrata(Minimap:GetFrameStrata()) end
    button:SetScript("OnDragStart",beginDrag);button:SetScript("OnDragStop",endDrag)
    if not button._akzMouseHooks then
        button._akzMouseHooks=true
        button:HookScript("OnMouseDown",mouseDown)
        button:HookScript("OnMouseUp",function(self) stop(self,false) end)
        button:HookScript("OnHide",function(self) stop(self,true) end)
    end
    button._akzDragWired=true
end
local function refreshIcon()
    positionDB=settings()
    if dbicon and positionDB then dbicon:Refresh(LDB_NAME,positionDB) end
    wireDragging()
end
local function click(button,which)
    if button and (button._akzDragging or (button._akzIgnoreClickUntil or 0)>GetTime()) then return end
    if which=="LeftButton" or which=="RightButton" then
        if SlashCmdList and SlashCmdList.AKZSNIPER then SlashCmdList.AKZSNIPER("") end
    end
end
local function registerLauncher()
    if launcher then wireDragging();return end
    local stub=_G.LibStub
    if not stub then return end
    local ldb=stub("LibDataBroker-1.1",true)
    dbicon=stub("LibDBIcon-1.0",true)
    if not ldb or not dbicon then return end
    positionDB=settings();if not positionDB then return end
    launcher=ldb:GetDataObjectByName(LDB_NAME)
    if not launcher then
        launcher=ldb:NewDataObject(LDB_NAME,{
            type="launcher",label="akzSNIPER",text="akzSNIPER",icon=ICON,OnClick=click,
            OnTooltipShow=function(tooltip)
                if not tooltip or not tooltip.AddLine then return end
                tooltip:AddLine("akz|cfffff468SNIPER|r",1,1,1)
                tooltip:AddLine(AKZ_L"Clic: abrir/cerrar. Arrastrar: mover alrededor del minimapa.",1,1,1)
            end,
        })
    else launcher.OnClick=click end
    if not dbicon:IsRegistered(LDB_NAME) then dbicon:Register(LDB_NAME,launcher,positionDB) end
    refreshIcon()
end
driver:SetScript("OnUpdate",function(_,elapsed)
    if moving then
        local button=moving
        if not button:IsShown() or (IsMouseButtonDown and not IsMouseButtonDown(button._akzMouseButton or "LeftButton")) then
            stop(button,not button:IsShown())
        else
            local x,y=GetCursorPosition()
            local dx,dy=x-(button._akzStartX or x),y-(button._akzStartY or y)
            if button._akzDragging or dx*dx+dy*dy>=9 then
                button._akzDragging=true;button.isMoving=true
                step(button)
            end
        end
    end
    driver._repairElapsed=(driver._repairElapsed or 0)+elapsed
    if driver._repairElapsed>=.5 then
        driver._repairElapsed=0
        local button=getButton()
        if button and (button:GetScript("OnDragStart")~=beginDrag or button:GetScript("OnDragStop")~=endDrag) then wireDragging() end
    end
end)
-- 3.0.0 shown / hidden from Opciones (no chat command)
AKZ_MINIMAP={}
function AKZ_MINIMAP.IsShown()
    local db=settings()
    return db~=nil and not db.hide
end
function AKZ_MINIMAP.SetShown(on)
    positionDB=settings();if not positionDB then return end
    positionDB.hide=not on
    if dbicon then
        if on then dbicon:Show(LDB_NAME) end
        refreshIcon()
    end
end
driver:RegisterEvent("ADDON_LOADED");driver:RegisterEvent("PLAYER_LOGIN")
driver:SetScript("OnEvent",function(_,event,name)
    if event=="ADDON_LOADED" and name==ADDON then
        local ok,err=pcall(registerLauncher)
        if not ok then notify(AKZ_L"Error del icono: "..tostring(err)..AKZ_L". Usa /akz.") end
    elseif launcher then C_Timer.After(0,wireDragging) end
end)
