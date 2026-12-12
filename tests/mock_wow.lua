-- Minimal WoW host simulation for addon load and scanner lifecycle tests.
NOW=0; TIMERS={}; FRAMES={}; QUERIES={}; MESSAGES={}; READY=true
SlashCmdList={}; UISpecialFrames={}
local methods={}
MOCK_METHODS=methods
local function noop() end
local function object(name)
    local o={name=name,scripts={},events={},shown=true,text="",width=400,height=400}
    setmetatable(o,{__index=function(_,k) if k:sub(1,1)=="_" then return nil end;return methods[k] or noop end})
    if name then _G[name]=o end
    return o
end
function methods:SetScript(k,f) self.scripts[k]=f end
function methods:HookScript(k,f)
    local prior=self.scripts[k]
    self.scripts[k]=function(...) if prior then prior(...) end;f(...) end
end
function methods:RegisterEvent(k) self.events[k]=true end
function methods:UnregisterEvent(k) self.events[k]=nil end
function methods:CreateTexture() local child=object();child.parent=self;return child end
function methods:CreateFontString() return object() end
function methods:IsEnabled() return self.enabled~=false end
function methods:Enable() self.enabled=true;if self.scripts.OnEnable then self.scripts.OnEnable(self) end end
function methods:Disable() self.enabled=false;if self.scripts.OnDisable then self.scripts.OnDisable(self) end end
function methods:SetMovable(value) self.movable=value end
function methods:RegisterForDrag(...) self.dragButtons={...} end
function methods:GetScript(key) return self.scripts[key] end
function methods:GetCenter() return 100,100 end
function methods:GetName() return rawget(self,"name") end
function methods:SetText(t) self.text=t end
function methods:GetText() return self.text end
function methods:SetColorTexture(r,g,b,a) self.color={r,g,b,a} end
function methods:SetTextColor(r,g,b,a) self._textColor={r,g,b,a} end
function methods:GetFont() return "font",12,"" end
function methods:GetStringHeight() return 12 end
function methods:GetStringWidth() return #self.text*6 end
function methods:SetSize(w,h) self.width=w;self.height=h end
function methods:GetWidth() return self.width end
function methods:GetHeight() return self.height end
function methods:SetHeight(h) self.height=h end
function methods:GetEffectiveScale() return 1 end
function methods:GetFrameLevel() return 1 end
function methods:GetScale() return 1 end
function methods:GetLeft() return 0 end
function methods:GetBottom() return 0 end
function methods:GetTop() return 800 end
function methods:GetRight() return 1200 end
function methods:SetPoint(...) self._point={...} end
function methods:ClearAllPoints() self._point=nil end
function methods:GetPoint() if self._point then return unpack(self._point) end;return "CENTER",UIParent,"CENTER",0,0 end
function methods:GetFrameStrata() return "MEDIUM" end
function methods:IsShown() return self.shown end
function methods:IsVisible() return self.shown end
function methods:Show() local was=self.shown;self.shown=true;if not was and self.scripts.OnShow then self.scripts.OnShow(self) end end
function methods:Hide() local was=self.shown;self.shown=false;if was and self.scripts.OnHide then self.scripts.OnHide(self) end end
function methods:GetNormalTexture() return object() end
function methods:GetPushedTexture() return object() end
function methods:GetDisabledTexture() return object() end
function methods:GetHighlightTexture() return object() end
function methods:GetChecked() return self.checked end
function methods:SetChecked(v) self.checked=v end
function methods:GetParent() return rawget(self,"parent") or UIParent end
function CreateFrame(_,name,parent) local f=object(name);f.parent=parent;FRAMES[#FRAMES+1]=f;return f end
UIParent=object("UIParent");Minimap=object("Minimap");GameTooltip=object("GameTooltip")
DEFAULT_CHAT_FRAME={AddMessage=function(_,s) MESSAGES[#MESSAGES+1]=s end}
C_Timer={After=function(delay,f) TIMERS[#TIMERS+1]={at=NOW+delay,fn=f} end}
function Advance(dt)
    local untilAt=NOW+dt
    local count=0
    while true do
        local pick
        for i,t in ipairs(TIMERS) do if t.at<=untilAt and (not pick or t.at<TIMERS[pick].at) then pick=i end end
        if not pick then break end
        local t=table.remove(TIMERS,pick);NOW=t.at;t.fn();count=count+1
        assert(count<10000,"runaway timers")
    end
    NOW=untilAt
end
function Fire(event,...)
    for _,f in ipairs(FRAMES) do if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f,event,...) end end
end
function GetTime() return NOW end
function GetMoney() return 100000 end
function InCombatLockdown() return false end
function GetItemInfo(id) return "Item "..id,nil,nil,nil,nil,nil,nil,nil,nil,134400 end
function GetItemIcon() return 134400 end
function GetItemInfoInstant(id) return id,nil,nil,nil,134400 end
function GetLocale() return MOCK_LOCALE or "esES" end
function UnitName() return "akz" end
function GetRealmName() return "Test" end
function GetCursorPosition() return 0,0 end
function GetCVar() return "0" end
function IsAddOnLoaded() return false end
function SetOverrideBindingClick() end
function ClearOverrideBindings() end
function PlaySound() end
function GetCoinTextureString(v) return tostring(v) end
function date(fmt,t) if t and os and os.date then return os.date(fmt,t) end;return "2026-11-25" end
function time() return 1 end
function wipe(t) for k in pairs(t) do t[k]=nil end;return t end
AuctionHouseFrame=CreateFrame("Frame","AuctionHouseFrame")
BROWSE={}; DETAILS={}
C_AuctionHouse={
 IsThrottledMessageSystemReady=function() return READY end,
 MakeItemKey=function(id) return {itemID=id} end,
 SearchForItemKeys=function(keys) QUERIES[#QUERIES+1]={kind="browse",keys=keys,at=NOW} end,
 SendSearchQuery=function(key) QUERIES[#QUERIES+1]={kind="detail",id=key.itemID,at=NOW} end,
 GetBrowseResults=function() return BROWSE end,
 GetNumCommoditySearchResults=function(id) return #(DETAILS[id] or {}) end,
 GetCommoditySearchResultInfo=function(id,i) return DETAILS[id][i] end,
 CancelCommoditiesPurchase=function() end,
 StartCommoditiesPurchase=function() error("unexpected purchase") end,
 ConfirmCommoditiesPurchase=function() error("unexpected confirm") end,
}
