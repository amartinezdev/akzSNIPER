-- akzSNIPER Phase 1 UI support.
-- VISUAL/PARSING ONLY: no auction queries, quotes, confirmation or scan scheduling.
-- Loaded before the original addon to keep the large v0.27.7 Lua chunk safely
-- below Lua 5.1's strict 60-upvalue and 200-local limits.
-- 3.0.0 language. Every text is written in Spanish and that text is the key of
-- AKZ_LANG_EN (end of this file). "auto" follows the game client; Opciones can
-- force Spanish or English (akzSNIPERDB.language).
AKZ_LANG_EN = AKZ_LANG_EN or {}
function AKZ_LANGUAGE()
    local db=akzSNIPERDB
    local pick=type(db)=="table" and db.language
    if pick=="es" or pick=="en" then return pick end
    local ok,loc=pcall(GetLocale)
    return (ok and type(loc)=="string" and loc:sub(1,2)=="es") and "es" or "en"
end
function AKZ_L(s)
    if type(s)~="string" or s=="" or AKZ_LANGUAGE()=="es" then return s end
    local t=AKZ_LANG_EN[s]
    if t then return t end
    -- "Prefix: reason" built at run time (engine and profile messages)
    local head,rest=s:match("^(.-: )(.+)$")
    if head and AKZ_LANG_EN[head] then return AKZ_LANG_EN[head]..AKZ_L(rest) end
    return s
end
AKZ_UI = AKZ_UI or {}
local UI = AKZ_UI
local GOLD, SILVER, COPPER =
    "|TInterface\\MoneyFrame\\UI-GoldIcon:12:12:0:0|t",
    "|TInterface\\MoneyFrame\\UI-SilverIcon:12:12:0:0|t",
    "|TInterface\\MoneyFrame\\UI-CopperIcon:12:12:0:0|t"

-- Entry grammar is intentionally strict. Bare integers are copper (including
-- in the spending field); old *saved* spend remains an integer in copper.
-- No floats, unknown units, repeated units, malformed text, or overflow.
function UI.ParseMoney(value, maximum)
    if type(value)~="string" and type(value)~="number" then return nil end
    local raw=tostring(value):lower():gsub("%s+", "")
    if raw=="" then return nil end
    if raw:match("^%d+$") then
        local v=tonumber(raw)
        if v and v==math.floor(v) and v>=0 and v<=(maximum or 2147483600) then return v end
        return nil
    end
    local pos,total,lastRank,any=1,0,4,false
    local rank={g=3,s=2,c=1}
    while pos<=#raw do
        local a,b,n,unit=raw:find("(%d+)([gsc])",pos)
        if a~=pos or not n or not unit or rank[unit]>=lastRank then return nil end
        local v=tonumber(n)
        local factor=(unit=="g" and 10000) or (unit=="s" and 100) or 1
        if not v or v>2147483600 or v>math.floor(((maximum or 2147483600)-total)/factor) then return nil end
        total=total+v*factor
        lastRank=rank[unit]
        pos=b+1
        any=true
    end
    if any and total<= (maximum or 2147483600) then return total end
    return nil
end

function UI.PlainMoney(value)
    local n=tonumber(value)
    if not n or n<0 or n~=math.floor(n) then return "?" end
    local g=math.floor(n/10000)
    local s=math.floor(n%10000/100)
    local c=n%100
    if g>0 then return g.."g "..s.."s "..c.."c" end
    if s>0 then return s.."s "..c.."c" end
    return c.."c"
end

-- Compact editable form accepted by ParseMoney: 3s, 2s55c, 80c, 1g2s.
function UI.ShortMoney(value)
    local n=tonumber(value)
    if not n or n<0 or n~=math.floor(n) then return "" end
    local g,s,c=math.floor(n/10000),math.floor(n%10000/100),n%100
    local out=(g>0 and (g.."g") or "")..(s>0 and (s.."s") or "")..(c>0 and (c.."c") or "")
    return out~="" and out or "0c"
end
UI.RampColor="|cff4aa3ff"

function UI.CoinMoney(value)
    local n=tonumber(value)
    if not n or n<0 or n~=math.floor(n) then return "?" end
    local g=math.floor(n/10000)
    local s=math.floor(n%10000/100)
    local c=n%100
    local result={}
    if g>0 then result[#result+1]=g..GOLD end
    if s>0 then result[#result+1]=s..SILVER end
    if c>0 or #result==0 then result[#result+1]=c..COPPER end
    return table.concat(result," ")
end

-- Visual primitives only. All animation is hover/press feedback, never polling.
UI.Colors={text={.92,.95,.98},muted={.50,.57,.65},teal={1,.957,.408}, -- 3.6.0 rogue yellow (#FFF468) replaces turquoise
    red={1,.40,.45},amber={1,.60,.22},blue={.42,.73,1}}
function UI.Type(label,size,color)
    local face=label:GetFont()
    if label._akzFontSize~=size then
        label:SetFont(face or STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF",size,"")
        label._akzFontSize=size
    end
    label:SetTextColor(unpack(color or UI.Colors.text))
end
function UI.Rect(parent,x,y,w,h,color,layer)
    local t=parent:CreateTexture(nil,layer or "BACKGROUND")
    t:SetPoint("TOPLEFT",parent,"TOPLEFT",x,-y);t:SetSize(w,h);t:SetColorTexture(unpack(color))
    return t
end
function UI.Caption(parent,text,x,y,size,color,width)
    local f=parent:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    f:SetPoint("TOPLEFT",parent,"TOPLEFT",x,-y);f:SetText(text)
    f:SetJustifyH("LEFT");UI.Type(f,size or 11,color)
    if width then f:SetWidth(width) end
    return f
end
function UI.SkinWindow(frame,category)
    if not frame or frame._sahSkinned then return end
    frame._sahSkinned=true;frame._sahCategory=category
    if frame.SetBackdrop then frame:SetBackdrop(nil) end
    if frame._akzOldBackground then frame._akzOldBackground:Hide() end
    local base=frame:CreateTexture(nil,"BACKGROUND",nil,-7)
    base:SetAllPoints(frame);base:SetColorTexture(.012,.017,.023,.94)
    frame._akzSurface=base
    local edges={}
    for _,side in ipairs({"TOP","BOTTOM","LEFT","RIGHT"}) do
        local edge=frame:CreateTexture(nil,"BORDER")
        if side=="TOP" or side=="BOTTOM" then
            edge:SetHeight(1);edge:SetPoint(side.."LEFT",frame,side.."LEFT",0,0);edge:SetPoint(side.."RIGHT",frame,side.."RIGHT",0,0)
        else
            edge:SetWidth(1);edge:SetPoint("TOP"..side,frame,"TOP"..side,0,0);edge:SetPoint("BOTTOM"..side,frame,"BOTTOM"..side,0,0)
        end
        edge:SetColorTexture(.24,.32,.37,.8);edges[#edges+1]=edge
    end
    frame._akzEdges=edges
    local accent=frame:CreateTexture(nil,"BORDER")
    accent:SetPoint("TOPLEFT",frame,"TOPLEFT",0,0);accent:SetPoint("TOPRIGHT",frame,"TOPRIGHT",0,0)
    accent:SetHeight(2);accent:SetColorTexture(1,.957,.408,.9)
    frame._sahAccent=accent
end
-- Buttons, ElvUI-like: flat dark fill, 1 px border. Hover only lights the
-- border in rogue yellow (and lifts the fill a hair); nothing else moves.
local function mix(a,b,t) return a+(b-a)*t end
UI.ButtonPalette={
    normal ={fill={.085,.085,.095},hover={.12,.12,.13},edge={.22,.22,.24},edgeHover={1,.957,.408},text={.95,.95,.95}},
    primary={fill={.085,.085,.095},hover={.12,.12,.13},edge={.62,.57,.25},edgeHover={1,.957,.408},text={1,.957,.408}},
    danger ={fill={.13,.05,.06},hover={.17,.06,.07},edge={.48,.15,.18},edgeHover={1,.35,.40},text={1,.72,.74}},
}
-- Template art (UIPanelButtonTemplate, or another UI pack's skin) must never
-- show through: every texture that is not ours stays invisible.
function UI.StripButton(button)
    local style=button._akzStyle
    for _,getter in ipairs({"GetNormalTexture","GetPushedTexture","GetHighlightTexture","GetDisabledTexture"}) do
        local f=button[getter];local t=f and f(button)
        if t and t.SetAlpha then t:SetAlpha(0) end
    end
    if button.GetRegions then
        for _,region in ipairs({button:GetRegions()}) do
            if region and region.GetObjectType and region:GetObjectType()=="Texture" and not (style and style.own[region]) then
                region:SetAlpha(0)
            end
        end
    end
end
function UI.PaintButton(button)
    local style=button._akzStyle
    if not style then return end
    UI.StripButton(button)
    local enabled=not button.IsEnabled or button:IsEnabled()
    local pal=UI.ButtonPalette[style.variant=="danger" and "danger" or style.primary and "primary" or "normal"]
    local t=enabled and (style.t or 0) or 0
    local r,g,b=mix(pal.fill[1],pal.hover[1],t),mix(pal.fill[2],pal.hover[2],t),mix(pal.fill[3],pal.hover[3],t)
    if style.pressed and enabled then r,g,b=r*.8,g*.8,b*.8 end
    style.fill:SetColorTexture(r,g,b,enabled and .98 or .5)
    local er,eg,eb=mix(pal.edge[1],pal.edgeHover[1],t),mix(pal.edge[2],pal.edgeHover[2],t),mix(pal.edge[3],pal.edgeHover[3],t)
    for _,edge in ipairs(style.edges) do edge:SetColorTexture(er,eg,eb,enabled and 1 or .35) end
    local font=button:GetFontString()
    if font then UI.Type(font,12,enabled and pal.text or {.40,.42,.45}) end
end
-- one shared driver animates every button whose hover is fading
UI.fading={}
UI.fadeDriver=CreateFrame("Frame")
UI.fadeDriver:Hide()
UI.fadeDriver:SetScript("OnUpdate",function(self,elapsed)
    local busy=false
    for button in pairs(UI.fading) do
        local style=button._akzStyle
        local goal=style.hover and 1 or 0
        local step=(elapsed or .016)/.06
        if style.t<goal then style.t=math.min(goal,style.t+step) else style.t=math.max(goal,style.t-step) end
        UI.PaintButton(button)
        if style.t==goal then UI.fading[button]=nil else busy=true end
    end
    if not busy then self:Hide() end
end)
function UI.FadeButton(button)
    local style=button._akzStyle
    style.t=style.t or 0
    UI.fading[button]=true;UI.fadeDriver:Show()
end
function UI.SkinButton(button,primary)
    if not button then return end
    if button._akzStyle then
        if primary~=nil then button._akzStyle.primary=primary end
        UI.PaintButton(button);return
    end
    button:SetNormalTexture("");button:SetPushedTexture("");button:SetDisabledTexture("")
    button:SetHighlightTexture("")
    for _,part in ipairs({"Left","Middle","Right"}) do
        local region=button[part]
        if (type(region)=="table" or type(region)=="userdata") and region.Hide then region:Hide() end
        local name=button:GetName()
        region=name and _G[name..part]
        if region and region.Hide then region:Hide() end
    end
    if button.SetBackdrop then button:SetBackdrop(nil) end
    local fill=button:CreateTexture(nil,"BACKGROUND")
    fill:SetAllPoints(button)
    local style={primary=primary,fill=fill,edges={},t=0,own={[fill]=true}}
    button._akzStyle=style
    for _,side in ipairs({"TOP","BOTTOM","LEFT","RIGHT"}) do
        local edge=button:CreateTexture(nil,"BORDER");style.own[edge]=true
        if side=="TOP" or side=="BOTTOM" then
            edge:SetHeight(1);edge:SetPoint(side.."LEFT",button,side.."LEFT",0,0);edge:SetPoint(side.."RIGHT",button,side.."RIGHT",0,0)
        else
            edge:SetWidth(1);edge:SetPoint("TOP"..side,button,"TOP"..side,0,0);edge:SetPoint("BOTTOM"..side,button,"BOTTOM"..side,0,0)
        end
        style.edges[#style.edges+1]=edge
    end
    button:SetNormalFontObject("GameFontHighlightSmall")
    button:SetHighlightFontObject("GameFontHighlightSmall")
    button:SetDisabledFontObject("GameFontDisableSmall")
    button:HookScript("OnEnter",function(self) if self:IsEnabled() then self._akzStyle.hover=true;UI.FadeButton(self) end end)
    button:HookScript("OnLeave",function(self) self._akzStyle.hover=false;self._akzStyle.pressed=false;UI.FadeButton(self) end)
    button:HookScript("OnMouseDown",function(self) self._akzStyle.pressed=true;UI.PaintButton(self) end)
    button:HookScript("OnMouseUp",function(self) self._akzStyle.pressed=false;UI.PaintButton(self) end)
    button:HookScript("OnEnable",UI.PaintButton)
    button:HookScript("OnDisable",function(self) self._akzStyle.hover=false;self._akzStyle.t=0;UI.PaintButton(self) end)
    UI.PaintButton(button)
end
function UI.CreateButton(name,parent,template)
    local button=CreateFrame("Button",name,parent,template=="UIPanelCloseButton" and "UIPanelButtonTemplate" or template)
    UI.SkinButton(button)
    if template=="UIPanelCloseButton" then
        button:SetSize(28,28);button:SetText("x")
        button:SetScript("OnClick",function() parent:Hide() end)
    end
    return button
end

function UI.SkinInput(box)
    if not box or box._sahInputSkinned then return end
    box._sahInputSkinned=true
    UI.Type(box,13,UI.Colors.text)
    local under=box:CreateTexture(nil,"BACKGROUND")
    under:SetColorTexture(.0,.18,.24,.55)
    under:SetPoint("BOTTOMLEFT",4,1)
    under:SetPoint("BOTTOMRIGHT",-4,1)
    under:SetHeight(2)
end

-- 1.0.11 flat input (same look as the list fields): dark fill, 1 px border,
-- rogue-yellow border on hover/focus. Works on InputBoxTemplate boxes too:
-- the template's gold frame textures are hidden; its scripts are kept.
function UI.FlatInput(box)
    if not box or box._akzFlat then return end
    box._akzFlat=true
    if box.GetRegions then
        for _,region in ipairs({box:GetRegions()}) do
            if region and region.GetObjectType and region:GetObjectType()=="Texture" then region:SetAlpha(0) end
        end
    end
    for _,k in ipairs({"Left","Middle","Right"}) do local t=box[k];if type(t)=="table" and t.SetAlpha then t:SetAlpha(0) end end
    UI.Type(box,13,UI.Colors.text)
    if box.SetTextInsets then box:SetTextInsets(9,9,0,0) end
    local fill=box:CreateTexture(nil,"BACKGROUND");fill:SetAllPoints()
    local edges={}
    for k=1,4 do edges[k]=box:CreateTexture(nil,"BORDER") end
    edges[1]:SetPoint("TOPLEFT");edges[1]:SetPoint("TOPRIGHT");edges[1]:SetHeight(1)
    edges[2]:SetPoint("BOTTOMLEFT");edges[2]:SetPoint("BOTTOMRIGHT");edges[2]:SetHeight(1)
    edges[3]:SetPoint("TOPLEFT");edges[3]:SetPoint("BOTTOMLEFT");edges[3]:SetWidth(1)
    edges[4]:SetPoint("TOPRIGHT");edges[4]:SetPoint("BOTTOMRIGHT");edges[4]:SetWidth(1)
    local function paint(mode)
        local c=mode=="focus" and {1,.957,.408,1} or mode=="hover" and {1,.957,.408,.6} or {.22,.32,.38,.95}
        for _,e in ipairs(edges) do e:SetColorTexture(c[1],c[2],c[3],c[4]) end
        if mode=="focus" then fill:SetColorTexture(.10,.09,.04,.96) else fill:SetColorTexture(.03,.06,.08,.96) end
    end
    box._akzPaint=paint;paint()
    local hook=box.HookScript and "HookScript" or "SetScript"
    box[hook](box,"OnEnter",function(self) if not self:HasFocus() then paint("hover") end end)
    box[hook](box,"OnLeave",function(self) if not self:HasFocus() then paint() end end)
    box[hook](box,"OnEditFocusGained",function() paint("focus") end)
    box[hook](box,"OnEditFocusLost",function() paint() end)
end

function UI.ItemIcon(id)
    id=tonumber(id)
    if not id then return "Interface\\Icons\\INV_Misc_QuestionMark" end
    local texture=nil
    if type(GetItemIcon)=="function" then
        local ok,v=pcall(GetItemIcon,id)
        if ok then texture=v end
    end
    if not texture and C_Item and type(C_Item.GetItemIconByID)=="function" then
        local ok,v=pcall(C_Item.GetItemIconByID,id)
        if ok then texture=v end
    end
    if not texture then return "Interface\\Icons\\INV_Misc_QuestionMark" end
    return texture
end

function UI.RefreshIcons(rows, items)
    if not rows or not items then return end
    for i,item in ipairs(items) do
        local row=rows[i]
        if row and row._sahIcon then
            if row._sahIconID~=item.id or row._sahPlaceholder then
                local texture=UI.ItemIcon(item.id)
                row._sahIcon:SetTexture(texture)
                row._sahIconID=item.id
                row._sahPlaceholder=(texture=="Interface\\Icons\\INV_Misc_QuestionMark")
            end
        end
    end
end

-- Dark input field: border lights up (rogue yellow) on hover and while editing; a small
-- pencil marks it as editable. With coins=true the value is drawn with coin
-- icons while the field is not being edited. Commits on Enter / focus loss
-- through box._akzOnCommit(box,cancelled).
UI.DY=36
UI.SNIPER_ICON="Interface\\Icons\\Ability_Hunter_SniperShot" -- same as the addon icon
function UI.FieldBox(parent,name,width,level,coins)
    local box=CreateFrame("EditBox",name,parent)
    box:SetSize(width,24);box:SetAutoFocus(false);box:SetMaxLetters(16)
    if box.SetFontObject then box:SetFontObject(ChatFontNormal or GameFontHighlight) end
    if box.SetTextInsets then box:SetTextInsets(10,24,0,0) end
    if level then box:SetFrameLevel(level) end
    local fill=box:CreateTexture(nil,"BACKGROUND");fill:SetAllPoints();fill:SetColorTexture(.03,.06,.08,.96)
    local edges={}
    for k=1,4 do edges[k]=box:CreateTexture(nil,"BORDER") end
    edges[1]:SetPoint("TOPLEFT");edges[1]:SetPoint("TOPRIGHT");edges[1]:SetHeight(1)
    edges[2]:SetPoint("BOTTOMLEFT");edges[2]:SetPoint("BOTTOMRIGHT");edges[2]:SetHeight(1)
    edges[3]:SetPoint("TOPLEFT");edges[3]:SetPoint("BOTTOMLEFT");edges[3]:SetWidth(1)
    edges[4]:SetPoint("TOPRIGHT");edges[4]:SetPoint("BOTTOMRIGHT");edges[4]:SetWidth(1)
    local function paint(mode)
        local c=mode=="focus" and {1,.957,.408,1} or mode=="hover" and {1,.957,.408,.6} or {.22,.32,.38,.95}
        for _,e in ipairs(edges) do e:SetColorTexture(c[1],c[2],c[3],c[4]) end
        if mode=="focus" then fill:SetColorTexture(.10,.09,.04,.96) else fill:SetColorTexture(.03,.06,.08,.96) end
    end
    local pen=box:CreateTexture(nil,"OVERLAY")
    pen:SetSize(12,12);pen:SetPoint("RIGHT",-7,0)
    pen:SetTexture("Interface\\Buttons\\UI-GuildButton-PublicNote-Up");pen:SetAlpha(.5)
    local shown
    if coins then
        shown=box:CreateFontString(nil,"OVERLAY","GameFontHighlight")
        shown:SetPoint("LEFT",10,0);UI.Type(shown,13)
        box._akzShown=shown;box:SetTextColor(1,1,1,0)
    end
    paint()
    box:SetScript("OnEnter",function(self) if not self:HasFocus() then paint("hover") end end)
    box:SetScript("OnLeave",function(self) if not self:HasFocus() then paint() end end)
    box:SetScript("OnEnterPressed",function(self) self:ClearFocus() end)
    box:SetScript("OnEscapePressed",function(self) self._akzCancel=true;self:ClearFocus() end)
    box:SetScript("OnEditFocusGained",function(self)
        self._akzCancel=false;paint("focus");pen:SetAlpha(1)
        if shown then shown:Hide();self:SetTextColor(.92,.95,.98,1) end
        self:HighlightText()
    end)
    box:SetScript("OnEditFocusLost",function(self)
        self:HighlightText(0,0);paint();pen:SetAlpha(.5)
        if shown then shown:Show();self:SetTextColor(1,1,1,0) end
        if self._akzOnCommit then self._akzOnCommit(self,self._akzCancel) end
    end)
    return box
end

function UI.PaintRow(row)
    if not row._sahShade then return end
    local inRange,operation=row._akzInRange,row._akzOperation
    local color=inRange and (operation and {.30,.25,.05,.82} or {.16,.14,.03,.72}) or {.025,.034,.044,.5}
    row._sahShade:SetColorTexture(unpack(color))
    if row._akzRail then
        row._akzRail:SetColorTexture(1,.957,.408,inRange and (operation and 1 or .55) or 0)
    end
end
function UI.PositionDashboardRow(frame,row,slot,edit)
    local key=slot..(edit and "e" or "v")
    if row._akzLayoutSlot==key then return end
    row._akzLayoutSlot=key
    local y=334+UI.DY+(slot-1)*30
    local shift=edit and 30 or 0
    row.name:SetWidth(edit and 236 or 255)
    for _,entry in ipairs({{row.name,74+shift,0},{row.limit,350,0},{row.normal,488,15},{row.maxEdit,346,-5},{row.check,32,-5},{row.idEdit,100,-5},{row.idName,192,1},{row.remove,484,-5},{row.gain,612,0},{row.browse,488,0},{row.state,764,1},{row.suggest,758,-4},{row.alert,690,-3},{row.alertPct,714,0},
        {row._sahIcon,38+shift,-5},{row._sahShade,27,-7},{row._akzRail,27,-7},
        {row._akzStatusFill,752,-4},{row._akzSelect,27,-7}}) do
        entry[1]:ClearAllPoints();entry[1]:SetPoint("TOPLEFT",frame,"TOPLEFT",entry[2],-y-entry[3])
    end
end
UI.ROWS=12
function UI.LayoutDashboardRows(frame,items,included,targets,showAll,filter,sortTop,orderKey)
    local visible,active,total,order,scrollTo=0,0,0,{},nil
    for i,it in ipairs(items) do
        local row=frame._akzRows[i];local cfg=targets[it.id]
        row._akzIncluded=included[it.id] and cfg and cfg.enabled and (tonumber(cfg.max) or 0)>0 or false
        if row._akzIncluded then active=active+1 end
        local inView
        if showAll then inView=not filter or filter[it.id] else inView=row._akzIncluded end
        if inView then total=total+1;order[total]=i end
    end
    -- 1.0.3 list order (normal view and Editar): TOP 1..12 first, then by
    -- category (Mineria, Plantas, Telas, Cuero, Encantam., Otros) and A-Z
    -- inside each one. In Editar your watched objects come first (same order
    -- as the normal view) and the order is frozen while it is open, so rows
    -- never jump while you tick boxes; objects added later go last.
    local function sortKey(i,it,watchedFirst)
        local rank=AKZ_SCAN and AKZ_SCAN.TopRank and AKZ_SCAN.TopRank(it.id)
        local cat=7
        if not rank and AKZ_SCAN and AKZ_SCAN.CategoryOf then
            local key=AKZ_SCAN.CategoryOf(it.id)
            for n,c in ipairs(AKZ_SCAN.CATEGORIES or {}) do if c.key==key then cat=n end end
        end
        return {watchedFirst and not frame._akzRows[i]._akzIncluded and 1 or 0,rank and 0 or 1,rank or cat,
            string.lower(tostring(it.name or "")),i}
    end
    local function less(a,b)
        for n=1,5 do if a[n]~=b[n] then return a[n]<b[n] end end
        return false
    end
    local keys={}
    if showAll and orderKey then
        if frame._akzOrderFor~=orderKey then
            local map={}
            for i,it in ipairs(items) do map[it.id]=sortKey(i,it,true) end
            frame._akzOrderMap=map;frame._akzOrderFor=orderKey
        end
        for _,i in ipairs(order) do keys[i]=frame._akzOrderMap[items[i].id] or {2,0,0,"",5000+i} end
    else
        if not showAll then frame._akzOrderFor=nil end
        for _,i in ipairs(order) do keys[i]=sortKey(i,items[i],false) end
    end
    table.sort(order,function(a,b) return less(keys[a],keys[b]) end)
    for k,i in ipairs(order) do if frame._akzScrollTo==i then scrollTo=k end end
    -- 3.4.0 at most UI.ROWS rows on screen; the rest scroll (wheel / bar)
    local window=UI.ROWS
    local maxScroll=math.max(0,total-window)
    local scroll=math.floor(tonumber(frame._akzScroll) or 0)
    if scrollTo then
        if scrollTo<=scroll then scroll=scrollTo-1 elseif scrollTo>scroll+window then scroll=scrollTo-window end
        frame._akzScrollTo=nil
    end
    scroll=math.max(0,math.min(maxScroll,scroll));frame._akzScroll=scroll;frame._akzMaxScroll=maxScroll
    local slotOf={}
    for k,i in ipairs(order) do if k>scroll and k<=scroll+window then slotOf[i]=k-scroll end end
    for i,row in ipairs(frame._akzRows) do
        local slot=items[i] and slotOf[i]
        local shown=slot and true or false
        if shown then visible=visible+1;UI.PositionDashboardRow(frame,row,slot,showAll) end
        if row._akzVisible~=shown then
            row._akzVisible=shown;row._akzHover=false
            for _,region in ipairs(row._akzParts) do if shown then region:Show() else region:Hide() end end
        end
    end
    local p,ui=frame._akzDashboard,frame._akzVisual
    if ui.scroll then
        if maxScroll>0 then
            ui.scroll._akzSet=true;ui.scroll:SetMinMaxValues(0,maxScroll);ui.scroll:SetValue(scroll);ui.scroll._akzSet=false
            ui.scroll:Show()
            ui.scrollInfo:SetText((scroll+1).."-"..math.min(total,scroll+window)..AKZ_L" de "..total);ui.scrollInfo:Show()
        else ui.scroll:Hide();ui.scrollInfo:Hide() end
    end
    if visible==0 then ui.empty:Show() else ui.empty:Hide() end
    if frame._akzVisibleRowCount~=visible then
        frame._akzVisibleRowCount=visible
        local offset=(math.max(1,visible)-12)*30
        ui.listFill:SetHeight(398+offset)
        ui.footerFill:ClearAllPoints();ui.footerFill:SetPoint("TOPLEFT",26,-716-UI.DY-offset)
        for _,entry in ipairs({{p.selected,42,731},{p.quote,42,757},{p.buy,758,733},{p.footer,26,803},
            {frame._cycleTimingText,30,701}}) do
            entry[1]:ClearAllPoints();entry[1]:SetPoint("TOPLEFT",frame,"TOPLEFT",entry[2],-entry[3]-UI.DY-offset)
        end
        local height=824+UI.DY+offset
        frame:SetHeight(height)
        local screenW,screenH=UIParent:GetWidth(),UIParent:GetHeight()
        if screenW>48 and screenH>48 then frame:SetScale(math.min(1,(screenW-48)/1000,(screenH-48)/height)) end
    end
    return active
end
function UI.SkinDashboard(frame,p,rows,items)
    UI.SkinWindow(frame,"dashboard")
    frame:SetSize(1000,824+UI.DY);frame._akzDashboard=p;frame._akzRows=rows
    local screenW,screenH=UIParent:GetWidth(),UIParent:GetHeight()
    if screenW>48 and screenH>48 then frame:SetScale(math.min(1,(screenW-48)/1000,(screenH-48)/(824+UI.DY))) end
    local ui={};frame._akzVisual=ui
    UI.Rect(frame,26,77,948,1,{.16,.23,.27,.8},"BORDER")
    local logo=frame:CreateTexture(nil,"ARTWORK")
    logo:SetSize(30,30);logo:SetPoint("TOPLEFT",28,-24)
    logo:SetTexture("Interface\\Icons\\Ability_Hunter_SniperShot")
    logo:SetTexCoord(.08,.92,.08,.92)
    p.title:ClearAllPoints();p.title:SetPoint("TOPLEFT",72,-22)
    p.title:SetText("akz|cfffff468SNIPER|r");UI.Type(p.title,23,{1,1,1})
    UI.Caption(frame,AKZ_L"AUCTION SNIPER",74,51,9,UI.Colors.muted)
    UI.Caption(frame,AKZ_L"PERFIL ACTIVO",426,22,9,UI.Colors.muted)
    frame._profileLabel:ClearAllPoints();frame._profileLabel:SetPoint("TOPLEFT",426,-39)
    frame._profileLabel:SetWidth(340);UI.Type(frame._profileLabel,14)
    ui.badgeFill=UI.Rect(frame,796,28,140,24,{.08,.12,.15,1},"BORDER")
    ui.badge=UI.Caption(frame,AKZ_L"DETENIDO",808,34,10,UI.Colors.muted,120)
    if frame._headerClose then frame._headerClose:Hide() end
    ui.close=UI.CreateButton(nil,frame,"UIPanelButtonTemplate")
    ui.close:SetPoint("TOPRIGHT",-25,-26);ui.close:SetSize(25,26);ui.close:SetText("x")
    ui.close:SetScript("OnClick",function() frame:Hide() end)
    -- objects and prices are edited in the list itself (Editar), so the old
    -- "Objetos y precios" window has no button any more
    if p.targets then p.targets:Hide();p.targets.Show=function() end end
    local buttons={p.history,frame._profileButton,p.action}
    local labels={AKZ_L"Historial",AKZ_L"Perfiles",AKZ_L"Opciones"}
    for i,button in ipairs(buttons) do
        button:ClearAllPoints();button:SetPoint("TOPLEFT",26+(i-1)*240,-88);button:SetSize(230,34)
        button:SetText(labels[i]);UI.SkinButton(button)
    end
    p.start:ClearAllPoints();p.start:SetPoint("TOPLEFT",746,-88);p.start:SetSize(228,34);UI.SkinButton(p.start,true)
    -- 1.0.9 cards: gold | purchases | big session card (spent + estimated profit).
    -- FAIL lives only in the traces of the Historial.
    for _,c in ipairs({{26,258},{294,190},{494,480}}) do
        UI.Rect(frame,c[1],140,c[2],78,{.045,.062,.080,.88},"BORDER")
        UI.Rect(frame,c[1],140,c[2],1,{.18,.26,.31,.9},"BORDER")
    end
    UI.Caption(frame,AKZ_L"ORO DISPONIBLE",40,151,10,UI.Colors.muted)
    p.balance:ClearAllPoints();p.balance:SetPoint("TOPLEFT",40,-173);p.balance:SetWidth(232);UI.Type(p.balance,18)
    ui.reserve=UI.Caption(frame,AKZ_L"Reserva",40,199,10,UI.Colors.muted,232)
    UI.Caption(frame,AKZ_L"COMPRAS",308,151,10,UI.Colors.muted)
    ui.buy=UI.Caption(frame,AKZ_L"BUY  0",308,173,20,UI.Colors.teal,166)
    ui.pending=UI.Caption(frame,AKZ_L"Sin pendientes",308,199,10,UI.Colors.muted,166)
    -- gold spent and estimated profit in this session (since login or /reload)
    UI.Rect(frame,734,152,1,54,{.18,.26,.31,.9},"BORDER")
    UI.Caption(frame,AKZ_L"ORO GASTADO",508,151,10,UI.Colors.muted)
    ui.spent=UI.Caption(frame,"",508,171,22,UI.Colors.text,216)
    ui.spentHint=UI.Caption(frame,AKZ_L"En esta sesión",508,199,10,UI.Colors.muted,216)
    UI.Caption(frame,AKZ_L"GANANCIA ESTIMADA",750,151,10,UI.Colors.muted)
    ui.profit=UI.Caption(frame,"",750,171,22,UI.Colors.teal,214)
    ui.profitHint=UI.Caption(frame,AKZ_L"Precio de mercado - 5 % - lo pagado",750,199,10,UI.Colors.muted,214)
    ui.mode=UI.Caption(frame,"",684,174,17,UI.Colors.text,276);ui.mode:Hide()
    ui.modeHint=UI.Caption(frame,"",684,200,10,UI.Colors.muted,276);ui.modeHint:Hide()
    -- Quick profiles: own row under OBJETOS A VIGILAR, aligned with its buttons.
    ui.profilesCaption=UI.Caption(frame,AKZ_L"PERFILES",26,281,10,UI.Colors.muted)
    -- Editar: category chips take the place of the profile row
    ui.catCaption=UI.Caption(frame,AKZ_L"CATEGORÍAS",26,281,10,UI.Colors.muted);ui.catCaption:Hide()
    ui.cats={}
    local chips={{"lista",AKZ_L"Mi lista"}}
    for _,c in ipairs(AKZ_SCAN and AKZ_SCAN.CATEGORIES or {}) do chips[#chips+1]={c.key,AKZ_L(c.label)} end
    chips[#chips+1]={"otros",AKZ_L"Otros"}
    for k,chip in ipairs(chips) do
        local b=UI.CreateButton("akzSNIPERCategory"..k,frame,"UIPanelButtonTemplate")
        b:SetPoint("TOPLEFT",158+(k-1)*116,-272);b:SetSize(110,28);b:SetText(chip[2]);b._akzKey=chip[1]
        b:SetScript("OnClick",function(self) if frame._akzOnCategory then frame._akzOnCategory(self._akzKey) end end)
        UI.SkinButton(b);b:Hide();ui.cats[k]=b
    end
    ui.profiles={}
    for i=1,6 do
        local b=UI.CreateButton("akzSNIPERQuickProfile"..i,frame,"UIPanelButtonTemplate")
        b:SetPoint("TOPLEFT",158+(i-1)*136,-272);b:SetSize(130,28)
        b:SetScript("OnClick",function(self) if self._akzKey and frame._akzOnProfileQuick then frame._akzOnProfileQuick(self._akzKey) end end)
        b:Hide();ui.profiles[i]=b
    end
    ui.noProfiles=UI.Caption(frame,AKZ_L"Sin perfiles: configura la lista y pulsa Perfiles > Guardar actual. Luego carga cada perfil con un clic aquí.",158,281,10,UI.Colors.muted,800)
    if frame._modeLabel then frame._modeLabel:Hide() end
    UI.Caption(frame,AKZ_L"OBJETOS A VIGILAR",26,245,10,UI.Colors.muted)
    for i,button in ipairs(frame._priorityModeButtons) do
        button:ClearAllPoints();button:SetPoint("TOPLEFT",158+(i-1)*40,-236);button:SetSize(32,28)
        if button._scanLimit==12 then button:SetText(AKZ_L"Todos");button:SetSize(54,28) end
    end
    frame._priorityButton:ClearAllPoints();frame._priorityButton:SetPoint("TOPRIGHT",-26,-236)
    frame._priorityButton:SetSize(190,28)
    frame._priorityText:ClearAllPoints();frame._priorityText:SetPoint("TOPLEFT",620,-243)
    frame._priorityText:SetSize(154,18);UI.Type(frame._priorityText,11,UI.Colors.muted)
    ui.selectionToggle=UI.CreateButton("akzSNIPERSelectionToggle",frame,"UIPanelButtonTemplate")
    ui.selectionToggle:SetPoint("TOPLEFT",456,-236);ui.selectionToggle:SetSize(150,28)
    ui.selectionToggle:SetText(AKZ_L"Editar")
    ui.selectionToggle:SetScript("OnClick",function()
        if frame._akzSelectionLocked then return end
        if frame._akzEditSelection and frame._akzOnAcceptSelection then frame._akzOnAcceptSelection();return end
        frame._akzEditSelection=not frame._akzEditSelection;frame._akzSelectionNote=nil
        frame._akzCategory=frame._akzEditSelection and "lista" or nil;frame._akzScroll=0
        -- Mi lista always brings in the top sellers (unchecked if new)
        if frame._akzEditSelection and frame._akzOnCategory then frame._akzOnCategory("lista");return end
        if p.onViewChanged then p.onViewChanged() end
    end)
    p.subtitle:ClearAllPoints();p.subtitle:SetPoint("TOPLEFT",26,-277-UI.DY);p.subtitle:SetWidth(948)
    p.subtitle:SetText(AKZ_L"Solo tus objetos activos. Las filas se iluminan cuando el precio está dentro de tu máximo.")
    UI.Type(p.subtitle,11,UI.Colors.muted)
    ui.listFill=UI.Rect(frame,26,302+UI.DY,948,398,{.018,.027,.036,.76})
    UI.Rect(frame,26,302+UI.DY,948,27,{.07,.095,.12,.95},"BORDER")
    for j,heading in ipairs(p.headings) do
        heading:ClearAllPoints();heading:SetPoint("TOPLEFT",({74,350,488})[j],-311-UI.DY)
        heading:SetText(({AKZ_L"OBJETO",AKZ_L"MÁXIMO / UNIDAD",AKZ_L"PRECIO ACTUAL"})[j]);UI.Type(heading,10,UI.Colors.muted)
    end
    ui.stateHeading=UI.Caption(frame,AKZ_L"ESTADO",764,311+UI.DY,10,UI.Colors.muted)
    -- 1.0.20 approximate profit buying at your max and selling at the current price
    ui.gainHeading=UI.Caption(frame,AKZ_L"MÍN. GANANCIA",612,312+UI.DY,9,UI.Colors.muted)
    ui.sniperHeading=UI.Caption(frame,"SNIPER",690,311+UI.DY,10,UI.Colors.muted)
    -- Editar: add an object by its ItemID (header bar, right side)
    ui.addId=UI.FieldBox(frame,"akzSNIPERAddItemId",104,nil,false)
    ui.addId:SetPoint("TOPLEFT",712,-(304+UI.DY));if ui.addId.SetNumeric then ui.addId:SetNumeric(true) end
    ui.addId:SetMaxLetters(7);ui.addId:SetHeight(23)
    ui.addIdHint=ui.addId:CreateFontString(nil,"OVERLAY","GameFontDisableSmall")
    ui.addIdHint:SetPoint("LEFT",10,0);ui.addIdHint:SetText(AKZ_L"ID del objeto")
    ui.addId:HookScript("OnEditFocusGained",function() ui.addIdHint:Hide() end)
    ui.addId:HookScript("OnEditFocusLost",function(self) if (self:GetText() or "")=="" then ui.addIdHint:Show() end end)
    ui.addButton=UI.CreateButton("akzSNIPERAddItem",frame,"UIPanelButtonTemplate")
    ui.addButton:SetPoint("TOPLEFT",822,-(304+UI.DY));ui.addButton:SetSize(146,23);ui.addButton:SetText(AKZ_L"+ Añadir objeto")
    UI.SkinButton(ui.addButton,true)
    local function add()
        if frame._akzOnAddItem then
            frame._akzAddPending=true
            frame._akzOnAddItem(ui.addId:GetText(),ui.addId)
            frame._akzAddPending=false
        end
    end
    ui.addButton:SetScript("OnClick",add)
    -- Editar: bring back every object you have ever used (header row)
    ui.resetItems=UI.CreateButton("akzSNIPERResetItems",frame,"UIPanelButtonTemplate")
    ui.resetItems:SetPoint("TOPLEFT",618,-236);ui.resetItems:SetSize(156,28);ui.resetItems:SetText(AKZ_L"Resetear items")
    ui.resetItems:SetScript("OnClick",function() if frame._akzOnResetItems then frame._akzOnResetItems() end end)
    ui.resetItems:Hide()
    -- 1.0.4 one browse request to fill PRECIO ACTUAL (hidden while editing)
    ui.consult=UI.CreateButton("akzSNIPERConsultPrices",frame,"UIPanelButtonTemplate")
    ui.consult:SetPoint("TOPLEFT",784,-236);ui.consult:SetSize(190,28);ui.consult:SetText(AKZ_L"Consultar precios")
    ui.consult:SetScript("OnClick",function() if frame._akzOnConsultPrices then frame._akzOnConsultPrices() end end)
    -- 1.0.15 automatic maximum (Editar): every object uses its suggested max
    ui.autoMax=CreateFrame("CheckButton","akzSNIPERAutoMaxToggle",frame,"UICheckButtonTemplate")
    ui.autoMax:SetPoint("TOPLEFT",784,-238);ui.autoMax:SetSize(24,24)
    ui.autoMaxLabel=UI.Caption(frame,AKZ_L"Máximo automático",812,242,12,UI.Colors.text,160)
    ui.autoMax:SetScript("OnClick",function(self) if frame._akzOnAutoMax then frame._akzOnAutoMax(self:GetChecked() and true or false) end end)
    ui.autoMax:SetScript("OnEnter",function(self)
        if not GameTooltip then return end
        GameTooltip:SetOwner(self,"ANCHOR_BOTTOMLEFT")
        GameTooltip:AddLine(AKZ_L"Máximo automático",1,.957,.408)
        GameTooltip:AddLine(AKZ_L"Cada objeto compra hasta su máximo sugerido (mediana - 5 % - margen, con el freno del P20) y se ajusta solo con cada lectura de precio.",.9,.9,.9,true)
        GameTooltip:AddLine(AKZ_L"Tu máximo escrito se guarda: vuelve al desmarcar y se usa en objetos sin datos de precio.",.9,.9,.9,true)
        GameTooltip:Show()
    end)
    ui.autoMax:SetScript("OnLeave",function() if GameTooltip then GameTooltip:Hide() end end)
    ui.autoMax:Hide();ui.autoMaxLabel:Hide()
    ui.addId._akzOnCommit=function(self,cancel)
        if not cancel and not frame._akzAddPending and (self:GetText() or "")~="" and self._akzEnter then self._akzEnter=false;add() end
    end
    ui.addId:SetScript("OnEnterPressed",function(self) self._akzEnter=true;self:ClearFocus() end)
    ui.addId:Hide();ui.addButton:Hide()
    -- scrolling for long lists: mouse wheel anywhere on the window, or the bar
    ui.scroll=CreateFrame("Slider","akzSNIPERListScroll",frame)
    ui.scroll:SetOrientation("VERTICAL");ui.scroll:SetSize(8,12*30-8)
    ui.scroll:SetPoint("TOPLEFT",964,-(334+UI.DY-4));ui.scroll:SetValueStep(1)
    if ui.scroll.SetObeyStepOnDrag then ui.scroll:SetObeyStepOnDrag(true) end
    local track=ui.scroll:CreateTexture(nil,"BACKGROUND");track:SetAllPoints();track:SetColorTexture(.08,.12,.15,.9)
    local thumb=ui.scroll:CreateTexture(nil,"OVERLAY");thumb:SetSize(8,40);thumb:SetColorTexture(1,.957,.408,.85)
    ui.scroll:SetThumbTexture(thumb)
    ui.scroll:SetScript("OnValueChanged",function(self,value)
        if self._akzSet then return end
        local v=math.floor((value or 0)+.5)
        if v~=frame._akzScroll then frame._akzScroll=v;if frame._akzLastData then UI.UpdateDashboard(frame,frame._akzLastData) end end
    end)
    ui.scroll:Hide()
    ui.scrollInfo=UI.Caption(frame,"",600,311+UI.DY,10,UI.Colors.muted,140);ui.scrollInfo:Hide()
    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel",function(_,delta)
        if (frame._akzMaxScroll or 0)<=0 then return end
        frame._akzScroll=(frame._akzScroll or 0)-(delta or 0)*3
        if frame._akzLastData then UI.UpdateDashboard(frame,frame._akzLastData) end
    end)
    for i,row in ipairs(rows) do
        local y=334+UI.DY+(i-1)*30
        row.name:ClearAllPoints();row.name:SetPoint("TOPLEFT",74,-y);row.name:SetWidth(255);UI.Type(row.name,13)
        row.limit:ClearAllPoints();row.limit:SetPoint("TOPLEFT",350,-y);row.limit:SetWidth(126);UI.Type(row.limit,12)
        if not row.gain then
            row.gain=frame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
            row.gain:SetWidth(62);row.gain:SetJustifyH("LEFT");UI.Type(row.gain,12);row.gain:Hide()
        end
        if not row.normal then
            row.normal=frame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
            row.normal:SetWidth(122);row.normal:SetJustifyH("LEFT");UI.Type(row.normal,9,UI.Colors.muted);row.normal:Hide()
        end
        row.browse:ClearAllPoints();row.browse:SetPoint("TOPLEFT",488,-y);row.browse:SetWidth(120);UI.Type(row.browse,12)
        -- 1.0.6 SNIPER column: hunter's mark when the price dropped sharply
        if not row.alert then
            local alert=CreateFrame("Button",nil,frame)
            alert:SetSize(20,20);alert:SetFrameLevel((frame:GetFrameLevel() or 1)+6)
            local tex=alert:CreateTexture(nil,"ARTWORK");tex:SetAllPoints();tex:SetTexture(UI.SNIPER_ICON);tex:SetTexCoord(.07,.93,.07,.93)
            local edge=alert:CreateTexture(nil,"BACKGROUND");edge:SetPoint("TOPLEFT",-1,1);edge:SetPoint("BOTTOMRIGHT",1,-1);edge:SetColorTexture(1,.957,.408,.9)
            alert._akzTex=tex;alert._akzEdge=edge
            alert:SetScript("OnEnter",function(self)
                if not self._akzLines or not GameTooltip then return end
                GameTooltip:SetOwner(self,"ANCHOR_RIGHT")
                for k,line in ipairs(self._akzLines) do
                    if k==1 then GameTooltip:AddLine(line,1,.957,.408) else GameTooltip:AddLine(line,.9,.9,.9,true) end
                end
                GameTooltip:Show()
            end)
            alert:SetScript("OnLeave",function() if GameTooltip then GameTooltip:Hide() end end)
            alert:Hide();row.alert=alert
            row.alertPct=frame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
            row.alertPct:SetWidth(46);row.alertPct:SetJustifyH("LEFT");UI.Type(row.alertPct,11,{1,.45,.45});row.alertPct:Hide()
        end
        row.state:ClearAllPoints();row.state:SetPoint("TOPLEFT",764,-y-1);row.state:SetWidth(190);UI.Type(row.state,10)
        -- 1.0.13 suggested maximum (Editar): click to use it
        if not row.suggest then
            local sug=CreateFrame("Button","akzSNIPERSuggest"..i,frame)
            sug:SetSize(196,22);sug:SetFrameLevel((frame:GetFrameLevel() or 1)+8)
            local fs=sug:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
            fs:SetPoint("LEFT",6,0);fs:SetWidth(186);fs:SetJustifyH("LEFT");UI.Type(fs,11,UI.Colors.text)
            sug._akzText=fs
            local line=sug:CreateTexture(nil,"BORDER");line:SetPoint("BOTTOMLEFT",4,1);line:SetPoint("BOTTOMRIGHT",-4,1);line:SetHeight(1)
            line:SetColorTexture(1,.957,.408,0);sug._akzLine=line
            sug:SetScript("OnClick",function() if frame._akzOnSuggest then frame._akzOnSuggest(i) end end)
            sug:SetScript("OnEnter",function(self)
                self._akzLine:SetColorTexture(1,.957,.408,.8)
                if GameTooltip and self._akzTip then
                    GameTooltip:SetOwner(self,"ANCHOR_LEFT")
                    for k,l in ipairs(self._akzTip) do if k==1 then GameTooltip:AddLine(l,1,.957,.408) else GameTooltip:AddLine(l,.9,.9,.9,true) end end
                    GameTooltip:Show()
                end
            end)
            sug:SetScript("OnLeave",function(self) self._akzLine:SetColorTexture(1,.957,.408,0);if GameTooltip then GameTooltip:Hide() end end)
            sug:Hide();row.suggest=sug
        end
        row.detail:Hide();row.state:Show()
        row._sahIcon=row._sahIcon or frame:CreateTexture(nil,"ARTWORK")
        row._sahIcon:ClearAllPoints();row._sahIcon:SetPoint("TOPLEFT",38,-y+5);row._sahIcon:SetSize(24,24)
        row._sahIcon:SetTexCoord(.06,.94,.06,.94)
        row._sahShade=row._sahShade or frame:CreateTexture(nil,"BORDER")
        row._sahShade:ClearAllPoints();row._sahShade:SetPoint("TOPLEFT",27,-y+7);row._sahShade:SetSize(946,28)
        row._akzRail=UI.Rect(frame,27,y-7,2,28,{1,.957,.408,0},"ARTWORK")
        row._akzStatusFill=UI.Rect(frame,752,y-4,208,20,{.055,.075,.09,.8},"BORDER")
        local select=p.selection[i]
        select:ClearAllPoints();select:SetPoint("TOPLEFT",27,-y+7);select:SetSize(946,28)
        row._akzSelect=select
        -- Inline maximum: dark field with coin icons (see UI.FieldBox).
        local box=UI.FieldBox(frame,"akzSNIPERMaxEdit"..i,132,(select:GetFrameLevel() or 1)+2,true)
        box:SetPoint("TOPLEFT",346,-y+5)
        box._akzOnCommit=function(self,cancel)
            if frame._akzOnMaxEdit then frame._akzOnMaxEdit(i,self:GetText(),self,cancel) end
        end
        row.maxEdit=box
        -- ItemID field (Editar): replaces the name; a new ID puts another object in this row
        local idBox=UI.FieldBox(frame,"akzSNIPERIdEdit"..i,84,(select:GetFrameLevel() or 1)+2,false)
        idBox:SetPoint("TOPLEFT",100,-y+5)
        if idBox.SetNumeric then idBox:SetNumeric(true) end
        idBox:SetMaxLetters(7)
        idBox._akzOnCommit=function(self,cancel)
            if frame._akzOnIdEdit then frame._akzOnIdEdit(i,self:GetText(),self,cancel) end
        end
        idBox:Hide();row.idEdit=idBox
        row.idName=frame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
        row.idName:SetPoint("TOPLEFT",192,-y-1);row.idName:SetWidth(148);row.idName:SetJustifyH("LEFT")
        UI.Type(row.idName,11,UI.Colors.muted);row.idName:Hide()
        -- remove this object from the list (Editar)
        local remove=UI.CreateButton("akzSNIPERRemoveItem"..i,frame,"UIPanelButtonTemplate")
        remove:SetSize(24,24);remove:SetText("x");remove:SetFrameLevel((select:GetFrameLevel() or 1)+3)
        remove:SetScript("OnClick",function() if frame._akzOnRemoveItem then frame._akzOnRemoveItem(i) end end)
        UI.SkinButton(remove);remove:Hide();row.remove=remove
        -- selection check (only while editing the selection in modes 1-6)
        local check=CreateFrame("CheckButton","akzSNIPERRowCheck"..i,frame,"UICheckButtonTemplate")
        check:SetSize(26,26);check:SetPoint("TOPLEFT",34,-y+6);check:SetFrameLevel((select:GetFrameLevel() or 1)+3)
        check:SetScript("OnClick",function(self)
            if frame._akzOnCheck then frame._akzOnCheck(i,self:GetChecked() and true or false,self) end
        end)
        check:Hide();row.check=check
        -- clicking anywhere on the row toggles its check while editing (modes 1-6;
        -- in mode 12 a row click selects the object for Fijar prioridad)
        select:HookScript("OnClick",function()
            if frame._akzRowToggles and check:IsShown() and check:IsEnabled() and frame._akzOnCheck then
                check:SetChecked(not check:GetChecked());frame._akzOnCheck(i,check:GetChecked() and true or false,check)
            end
        end)
        row._akzParts={row.name,row.browse,row.state,row._sahIcon,row._sahShade,row._akzRail,row._akzStatusFill,select}
        box:Hide()
        select:HookScript("OnEnter",function() row._akzHover=true;UI.PaintRow(row) end)
        select:HookScript("OnLeave",function() row._akzHover=false;UI.PaintRow(row) end)
    end
    ui.empty=UI.Caption(frame,AKZ_L"Sin objetos activos. Pulsa Editar para marcarlos y ponerles precio.",42,344+UI.DY,12,UI.Colors.muted,900)
    ui.empty:Hide()
    ui.footerFill=UI.Rect(frame,26,716+UI.DY,948,74,{.045,.067,.08,.95},"BORDER")
    p.selected:ClearAllPoints();p.selected:SetPoint("TOPLEFT",42,-731-UI.DY);p.selected:SetWidth(670);UI.Type(p.selected,14)
    p.quote:ClearAllPoints();p.quote:SetPoint("TOPLEFT",42,-757-UI.DY);p.quote:SetWidth(670);UI.Type(p.quote,11,UI.Colors.muted)
    p.buy:ClearAllPoints();p.buy:SetPoint("TOPLEFT",758,-733-UI.DY);p.buy:SetSize(198,40);UI.SkinButton(p.buy)
    p.footer:ClearAllPoints();p.footer:SetPoint("TOPLEFT",26,-803-UI.DY);p.footer:SetWidth(948);UI.Type(p.footer,10,UI.Colors.muted)
    frame._cycleTimingText:ClearAllPoints();frame._cycleTimingText:SetPoint("TOPLEFT",30,-701-UI.DY)
    frame._cycleTimingText:SetSize(940,14);UI.Type(frame._cycleTimingText,10,UI.Colors.muted)
    frame._cycleTimingText:Hide() -- 3.5.7 no "Barrida en curso" line
    p.info:Hide();p.evidence:Hide();p.review:Hide();p.heading:Hide();p.actionStatus:Hide();p.close:Hide()
    UI.RefreshIcons(rows,items)
end

-- Projection only: no calls into the auction API, no state transitions.
function UI.UpdateDashboard(frame,d)
    local p,ui=frame._akzDashboard,frame._akzVisual
    if not p or not ui then return end
    local palette=UI.Colors
    local states={STOPPED={AKZ_L"DETENIDO",AKZ_L"Listo para buscar",palette.muted},
        WAITING_SEARCH={"SNIPING","Sniping",palette.teal},SCANNING={"SNIPING","Sniping",palette.teal},
        ARMED={AKZ_L"OFERTA",AKZ_L"Oferta detectada",palette.amber},QUOTING={AKZ_L"COTIZANDO",AKZ_L"Consultando el precio",palette.blue},
        READY={AKZ_L"LISTO",AKZ_L"Compra lista para confirmar",palette.teal},CONFIRMING={AKZ_L"COMPRANDO",AKZ_L"Esperando el resultado de la compra",palette.blue},
        COOLDOWN={"SNIPING","Sniping",palette.teal},DRAINING={AKZ_L"EN ESPERA",AKZ_L"Cerrando la operación anterior",palette.amber},
        BLOCKED={AKZ_L"REVISAR",AKZ_L"Sesión detenida para revisión",palette.amber}}
    -- Continuous quote: waiting for the next input is normal operation, not an offer.
    local polling=d.poll and not d.candidate and not d.quote
    if polling and d.state=="ARMED" then
        states.ARMED=d.poll.pending and {AKZ_L"CONSULTANDO",AKZ_L"Consultando el precio",palette.blue}
            or {AKZ_L"CONSULTA",AKZ_L"Cotización continua: pulsa sin parar",palette.teal}
    end
    local state=states[d.state] or states.STOPPED
    ui.badge:SetText(state[1]);ui.badge:SetTextColor(unpack(state[3]))
    ui.badgeFill:SetColorTexture(state[3][1]*.15,state[3][2]*.15,state[3][3]*.15,1)
    if ui.spent then
        ui.spent:SetText(UI.CoinMoney(d.spent or 0))
        ui.spentHint:SetText(AKZ_L"En esta sesión"..((d.spentBuys or 0)>0 and ("  ·  "..d.spentBuys..AKZ_L" compras") or ""))
    end
    if ui.profit then
        local v=tonumber(d.profit) or 0
        ui.profit:SetText((v<0 and "-" or v>0 and "+" or "")..UI.CoinMoney(math.abs(v)))
        UI.Type(ui.profit,22,v<0 and UI.Colors.red or v>0 and {.45,.90,.50} or UI.Colors.text)
        local sa=d.sales
        local e=d.profitDetail
        if e and (e.units or 0)>0 then
            -- 2.4.1 where the units of the session are (each valued at what it gives)
            local bits={}
            local sold=(e.sold or 0)+(e.pend or 0)
            if sold>0 then bits[#bits+1]=sold..AKZ_L" vendidas" end
            if (e.ah or 0)>0 then bits[#bits+1]=e.ah..AKZ_L" en subasta" end
            if (e.held or 0)>0 then bits[#bits+1]=e.held..AKZ_L" sin publicar" end
            if (e.sent or 0)>0 then bits[#bits+1]=e.sent..AKZ_L" enviadas" end
            ui.profitHint:SetText(e.units..AKZ_L" uds.: "..table.concat(bits,", "))
        elseif sa and (sa.units or 0)>0 then
            local r=tonumber(sa.profit) or 0
            ui.profitHint:SetText(AKZ_L"Vendido "..sa.units..AKZ_L" uds.: real "..(r<0 and "|cffff6673-" or "|cff73e680+")..UI.CoinMoney(math.abs(r)).."|r")
        else
            ui.profitHint:SetText((d.profitUnits or 0)>0 and (d.profitUnits..AKZ_L" uds.  ·  sin el 5 % de comisión") or AKZ_L"Precio de mercado - 5 % - lo pagado")
        end
    end
    p.balance:SetText(UI.CoinMoney(d.cash or 0));ui.reserve:SetText(AKZ_L"Reserva protegida: "..UI.CoinMoney(d.floor or 0))
    local c=d.counts or {buy=0,fail=0,pending=0,unknown=0}
    ui.buy:SetText(AKZ_L"BUY  "..c.buy)
    ui.pending:SetText(c.pending>0 and (c.pending..AKZ_L" en curso") or c.unknown>0 and (c.unknown..AKZ_L" por verificar") or AKZ_L"Sin pendientes")
    frame._akzLastData=d
    frame._akzSelectionLocked=d.selectionLocked
    if d.selectionLocked and frame._akzEditSelection then frame._akzEditSelection=false;frame._akzSelectionNote=nil end
    if d.running and not frame._akzEditSelection then frame._akzSelectionNote=nil end
    local editing=frame._akzEditSelection and not d.selectionLocked
    local activeCount=UI.LayoutDashboardRows(frame,d.items,d.included,d.targets,editing,editing and d.filter or nil,
        editing and (d.category or "lista")=="lista",editing and (d.category or "lista") or nil)
    frame._akzRowToggles=editing and d.scope~=12
    if ui.addId then
        if editing then ui.addId:Show();ui.addButton:Show();ui.stateHeading:Hide();ui.sniperHeading:Hide();ui.gainHeading:Hide()
        else
            if ui.addId:HasFocus() then ui.addId:ClearFocus() end
            ui.addId:Hide();ui.addButton:Hide();ui.stateHeading:Show();ui.sniperHeading:Show();ui.gainHeading:Show()
        end
        if #d.items>=(AKZ_SCAN and AKZ_SCAN.MAX_ITEMS or 40) then ui.addButton:Disable() else ui.addButton:Enable() end
    end
    if p.headings and p.headings[1] then p.headings[1]:SetText(editing and AKZ_L"     ID              OBJETO" or AKZ_L"OBJETO") end
    ui.selectionToggle:SetText(editing and AKZ_L"Aceptar" or AKZ_L"Editar")
    UI.SkinButton(ui.selectionToggle,editing)
    if frame._priorityButton then if editing and d.scope==12 then frame._priorityButton:Show() else frame._priorityButton:Hide() end end
    if d.selectionLocked then ui.selectionToggle:Disable() else ui.selectionToggle:Enable() end
    frame._priorityText:SetText(d.scope==12 and (activeCount..AKZ_L" activos / "..(d.priorityCount or 1)..AKZ_L" prioridad"..((d.priorityCount or 1)==1 and "" or "es")) or (activeCount.." / "..d.scope..AKZ_L" activos"))
    if ui.resetItems then
        if editing then ui.resetItems:Show();frame._priorityText:Hide() else ui.resetItems:Hide();frame._priorityText:Show() end
    end
    if ui.consult then
        if editing then ui.consult:Hide() else ui.consult:Show() end
        if ui.autoMax then
            if editing then ui.autoMax:Show();ui.autoMaxLabel:Show();ui.autoMax:SetChecked(d.autoMax and true or false)
            else ui.autoMax:Hide();ui.autoMaxLabel:Hide() end
        end
        ui.consult:SetText(d.sweeping and AKZ_L"Consultando..." or AKZ_L"Consultar precios")
        if d.running or d.sweeping or d.selectionLocked then ui.consult:Disable() else ui.consult:Enable() end
    end
    local catLabel
    if editing and d.category and d.category~="lista" then
        catLabel=d.category=="otros" and AKZ_L"Otros" or d.category
        for _,c in ipairs(AKZ_SCAN and AKZ_SCAN.CATEGORIES or {}) do if c.key==d.category then catLabel=AKZ_L(c.label) end end
    end
    p.subtitle:SetText(editing and (frame._akzSelectionNote or (catLabel and (catLabel..AKZ_L": marca y pon precio a lo que quieras vigilar. Todos los objetos quedan guardados en tu lista."))
        or (d.scope==12
            and AKZ_L"Marca los objetos y su precio máximo; con «Añadir prioridad» eliges tu orden (hasta 6). Pulsa Aceptar."
            or (AKZ_L"Marca hasta "..d.scope..AKZ_L" objetos, pon su precio máximo y pulsa Aceptar.")))
        or frame._akzSelectionNote
        or (d.selectionLocked and d.running and AKZ_L"Tus objetos activos. Para cambiar objetos o precios, detén con F11 y pulsa Editar.")
        or AKZ_L"Tus objetos activos. Pulsa Editar para cambiar objetos o precios.")
    local fast=d.fast and d.scope<12
    local operation=d.quote or d.candidate
    if operation then fast=operation.acquisition=="SUMMARY_1" end
    ui.mode:SetText(d.poll and AKZ_L"Cotización continua" or fast and AKZ_L"Vía rápida / 1 unidad" or AKZ_L"Compra por lotes")
    ui.modeHint:SetText(d.poll and (AKZ_L"1 ud por consulta; luego el lote (hasta "..d.maxUnits..")") or fast and AKZ_L"Cotización directa desde el resumen" or (AKZ_L"Hasta "..d.maxUnits..AKZ_L" unidades por compra"))
    p.start:SetText(d.running and AKZ_L"DETENER  /  F11" or AKZ_L"INICIAR  /  F11")
    p.start._akzStyle.variant=d.running and "danger" or nil;UI.SkinButton(p.start,not d.running)
    if frame._profileLabel then frame._profileLabel:SetText((frame._profileLabel:GetText() or ""):gsub("^Perfil:%s*","")) end
    -- status line: steady "Buscando" with animated dots while searching,
    -- "Comprando..." while a purchase is in progress
    local buying=(d.state=="CONFIRMING" or d.state=="READY" or ((d.state=="QUOTING" or d.state=="ARMED") and not polling))
    if d.running and buying then frame._akzStatusMode="buy";p.selected:SetText(AKZ_L"Comprando...")
    elseif d.running and d.state~="BLOCKED" and d.state~="DRAINING" then
        if frame._akzStatusMode~="search" then frame._akzStatusMode="search";frame._akzDots=0 end
        p.selected:SetText("Sniping"..string.rep(".",frame._akzDots or 0))
    else frame._akzStatusMode=nil;p.selected:SetText(state[2]) end
    if not ui.dots then
        ui.dots=CreateFrame("Frame",nil,frame);ui.dots._t=0
        ui.dots:SetScript("OnUpdate",function(self,elapsed)
            if frame._akzStatusMode~="search" then return end
            self._t=self._t+(elapsed or 0)
            if self._t<.4 then return end
            self._t=0;frame._akzDots=((frame._akzDots or 0)+1)%4
            p.selected:SetText("Sniping"..string.rep(".",frame._akzDots))
        end)
    end
    local hint=AKZ_L"Elige tus objetos e inicia la búsqueda con F11."
    local q=d.quote;local candidate=d.candidate
    if candidate then hint=(candidate.quantity or 1).." x "..d.name(candidate.id)..AKZ_L" / pulsa "..d.key..(d.autoConfirm and AKZ_L" para comprar si cumple tus limites" or AKZ_L" para consultar precio")
    elseif q and d.state=="READY" then hint=q.quantity.." x "..d.name(q.id)..AKZ_L" / Total "..UI.CoinMoney(q.total or 0)..AKZ_L" / confirma con "..d.key
    elseif d.state=="QUOTING" then hint=d.autoConfirm and AKZ_L"Validando precio; confirmacion inmediata si cumple tus limites." or AKZ_L"Comprobando el precio y la disponibilidad con la subasta."
    elseif d.state=="CONFIRMING" then hint=AKZ_L"Compra enviada. Esperando confirmación de la subasta."
    elseif d.state=="BLOCKED" or d.state=="DRAINING" then hint=AKZ_L(d.status)
    elseif polling and d.state=="ARMED" then
        hint=AKZ_L"Pulsa "..d.key..AKZ_L" sin parar: cada pulsación consulta el precio  ("..(d.poll.n or 0)..AKZ_L" consultas)"
    elseif d.running then hint=AKZ_L"Revisando "..activeCount..AKZ_L" objetos / objetivo de barrida: "..d.interval.." s" end
    p.quote:SetText(hint)
    p.buy:SetText(d.state=="READY" and AKZ_L"COMPRAR AHORA" or (polling and d.state=="ARMED") and AKZ_L"CONSULTAR / COMPRAR" or d.state=="ARMED" and (d.autoConfirm and AKZ_L"COMPRAR SI CUMPLE" or AKZ_L"CONSULTAR PRECIO") or AKZ_L"EN ESPERA")
    UI.SkinButton(p.buy,d.state=="READY" or d.state=="ARMED")
    p.footer:SetText(AKZ_L"F11  Iniciar / detener      "..d.key..AKZ_L"  Consultar y comprar      Editar: objetos y precios      Perfiles: clic para cargar")
    -- quick profiles
    local list=d.profiles or {}
    for i,b in ipairs(ui.profiles or {}) do
        local entry=list[i]
        if entry then
            b._akzKey=entry.key;b:SetText(entry.name);b:Show()
            UI.SkinButton(b,entry.key==d.activeProfile)
            if d.profilesLocked then b:Disable() else b:Enable() end
        else b._akzKey=nil;b:Hide() end
    end
    if ui.noProfiles then if #list==0 then ui.noProfiles:Show() else ui.noProfiles:Hide() end end
    -- while editing, the profile row shows the category chips instead
    if ui.cats then
        if editing then
            for _,b in ipairs(ui.profiles or {}) do b:Hide() end
            ui.noProfiles:Hide();ui.profilesCaption:Hide();ui.catCaption:Show()
            for _,b in ipairs(ui.cats) do
                b:Show();UI.SkinButton(b,b._akzKey==(d.category or "lista"))
            end
        else
            ui.profilesCaption:Show();ui.catCaption:Hide()
            for _,b in ipairs(ui.cats) do b:Hide() end
        end
    end
    for i,it in ipairs(d.items) do
        local row=frame._akzRows[i];local included=row._akzIncluded;local v=d.rows[it.id]
        local price,qty=v and tonumber(v.price) or 0,v and tonumber(v.qty) or 0
        local handling=operation and operation.id==it.id and (d.state=="ARMED" or d.state=="QUOTING" or d.state=="READY" or d.state=="CONFIRMING")
        if handling then
            price=tonumber(operation.unit or operation.price or operation.observed) or 0
            qty=tonumber(operation.quantity) or 0
        end
        local inRange=included and price>0 and qty>0 and price<=d.targets[it.id].max
        local text,color=AKZ_L"NO INCLUIDO",palette.muted
        if included then
            text,color=AKZ_L"ESPERANDO",palette.muted
            if price>0 and qty>0 then text,color=inRange and AKZ_L"EN RANGO" or AKZ_L"SOBRE TU MÁXIMO",inRange and palette.teal or palette.muted end
            if handling then text,color=state[1].."  x"..qty,inRange and state[3] or palette.muted
            elseif editing and d.scope==12 and d.selected==it.id then text=AKZ_L"SELECCIONADO" end
            if editing then text,color=AKZ_L"MARCADO",palette.teal
            elseif not handling and d.actions and d.actions[it.id] then
                local a=d.actions[it.id]
                text=a.text
                color=a.kind=="buy" and {.45,.90,.50} or a.kind=="lost" and palette.red or a.kind=="miss" and {1,.957,.408} or palette.muted
            end
        elseif editing then
            local cfg=d.targets[it.id]
            text=(cfg and (tonumber(cfg.max) or 0)>0) and AKZ_L"SIN MARCAR" or AKZ_L"SIN PRECIO"
        end
        -- current lot size of the continuous quote, in blue next to the name
        local tag=""
        if d.poll and included then
            local size=(d.poll.ramp and d.poll.ramp.id==it.id and d.poll.ramp.qty)
                or (d.poll.pending and d.poll.pending.id==it.id and d.poll.pending.qty) or 1
            tag="  "..UI.RampColor.."x"..size.."|r"
        end
        row.name:SetText(it.name..tag);row.name:SetTextColor(unpack(inRange and palette.teal or included and palette.text or {.38,.43,.49}))
        local cfg=d.targets[it.id]
        local hasMax=cfg and (tonumber(cfg.max) or 0)>0
        if row.idEdit then
            if editing and row._akzVisible then
                local rank=AKZ_SCAN and AKZ_SCAN.TopRank and AKZ_SCAN.TopRank(it.id)
                row.name:Hide();row.idEdit:Show();row.idName:Show()
                row.idName:SetText(it.name..(rank and ("  "..UI.RampColor..AKZ_L"TOP "..rank.."|r") or ""))
                if not row.idEdit:HasFocus() then row.idEdit:SetText(tostring(it.id)) end
            else
                if row.idEdit:HasFocus() then row.idEdit:ClearFocus() end
                row.idEdit:Hide();row.idName:Hide()
                if row._akzVisible then row.name:Show() end
            end
        end
        row.limit:SetText(hasMax and (UI.CoinMoney(cfg.max)..(cfg.auto and "  "..UI.RampColor.."auto|r" or "")) or "--")
        if row.gain then
            local nvp=d.normals and d.normals[it.id]
            local now=nvp and tonumber(nvp.p) or 0
            local mx=hasMax and tonumber(cfg.max) or 0
            if row._akzVisible and not editing and included and now>0 and mx>0 then
                -- % kept when buying at your max and selling at the current price, after the 5 % cut
                local net=now*.95
                local g=math.floor((net-mx)/net*100+.5)
                local margin=d.suggestMargin or 15
                local c=g<0 and "|cffff6673" or g<margin and "|cfffff468" or "|cff73e680"
                row.gain:SetText(c..g.."%|r");row.gain:Show()
            elseif row._akzVisible and not editing and included then
                row.gain:SetText("|cff6b7783--|r");row.gain:Show()
            else row.gain:Hide() end
        end
        if row.normal then
            local nv=d.normals and d.normals[it.id]
            if nv and row._akzVisible and not editing and included then
                -- 1.0.37 the price of right now when the one used is lower (hour / limit)
                local now=tonumber(nv.now)
                local note=(now and now>nv.p and (AKZ_L"ahora "..UI.ShortMoney(now)..(nv.src=="limitado" and AKZ_L" (subida rara)" or ""))) or nil
                if note then row.normal:SetText(note);row.normal:Show() else row.normal:Hide() end
            else row.normal:Hide() end
        end
        local manual=cfg and (tonumber(cfg.manual) or tonumber(cfg.max)) or 0
        if row.maxEdit then
            if editing and row._akzVisible then
                row.maxEdit:Show();row.limit:Hide()
                if not row.maxEdit:HasFocus() then
                    row.maxEdit:SetText(manual>0 and UI.ShortMoney(manual) or "")
                    row.maxEdit._akzShown:SetText(manual>0 and UI.CoinMoney(manual) or AKZ_L"|cff6b7783escribe un precio|r")
                end
            else
                if row.maxEdit:HasFocus() then row.maxEdit:ClearFocus() end
                row.maxEdit:Hide()
                if row._akzVisible then row.limit:Show() else row.limit:Hide() end
            end
        end
        if row.check then
            if editing and row._akzVisible then
                row.check:Show();row.check:Enable();row.check:SetChecked(included and true or false)
            else row.check:Hide() end
        end
        if row.remove then
            if editing and row._akzVisible and #d.items>1 then row.remove:Show() else row.remove:Hide() end
        end
        if row.suggest then
            local sg=d.suggest and d.suggest[it.id]
            if editing and row._akzVisible then
                row.state:Hide()
                if sg then
                    local same=d.autoMax and hasMax or (manual>0 and sg.max==manual)
                    row.suggest._akzText:SetText((same and "|cff73e680" or "|cfffff468")..AKZ_L"Sug.|r "..UI.CoinMoney(sg.max)..(same and (d.autoMax and AKZ_L"  |cff73e680auto|r" or AKZ_L"  |cff73e680= tu máx.|r") or AKZ_L"  |cff8b96a5usar|r")..(sg.stats and "" or AKZ_L"  |cff6b7783(pocos datos)|r"))
                    if sg.stats then
                        row.suggest._akzTip={AKZ_L"Máximo sugerido: "..UI.CoinMoney(sg.max),
                            AKZ_L"Precio actual: "..UI.CoinMoney(sg.normal)..(sg.src=="limitado" and AKZ_L"  (limitado: subida rara)" or sg.src=="hora" and AKZ_L"  (precio de la última hora)" or AKZ_L"  (últimos 2 min)"),
                            AKZ_L"Baja rápido, sube despacio: el menor entre los últimos 2 min y la última hora. Las gangas no cuentan.",
                            AKZ_L"Precio actual - 5 % de comisión - "..(d.suggestMargin or 15)..AKZ_L" % de margen. Clic para ponerlo como máximo."}
                    else
                        row.suggest._akzTip={AKZ_L"Máximo sugerido: "..UI.CoinMoney(sg.max)..AKZ_L"  (pocos datos)",
                            AKZ_L"Precio normal ~"..UI.CoinMoney(sg.normal).."  ·  "..(sg.n or 0)..AKZ_L" de 20 lecturas recientes",
                            AKZ_L"- 5 % de comisión - "..(d.suggestMargin or 15)..AKZ_L" % de margen - 10 % extra por tener pocos datos.",
                            AKZ_L"Con pocos datos lee cada 15 s: en ~5 min de sniping se afina. Clic para usarlo."}
                    end
                else
                    row.suggest._akzText:SetText(AKZ_L"|cff6b7783Sug.: sin precio aún|r")
                    row.suggest._akzTip={AKZ_L"Sin precio normal todavía",AKZ_L"Pulsa Consultar precios o snipea un rato para tener datos."}
                end
                row.suggest:Show()
            else
                row.suggest:Hide()
                if row._akzVisible then row.state:Show() end
            end
        end
        if row.alert then
            local a=d.alerts and d.alerts[it.id]
            if a and row._akzVisible and not editing then
                row.alert:Show();row.alertPct:Show();row.alertPct:SetText("-"..a.pct.."%")
                row.alert:SetAlpha(a.fresh and 1 or .45);row.alertPct:SetAlpha(a.fresh and 1 or .55)
                row.alert._akzLines=a.lines
            else row.alert:Hide();row.alertPct:Hide() end
        end
        row.limit:SetTextColor(unpack(included and {.81,.85,.89} or {.38,.43,.49}))
        row.browse:SetTextColor(unpack(included and palette.text or {.35,.40,.46}))
        -- 1.0.31 PRECIO ACTUAL = the normal price (steady; bargains do not move
        -- it). The last price seen goes to ESTADO ("VISTO ...").
        local nv=d.normals and d.normals[it.id]
        if nv then row.browse:SetText(UI.CoinMoney(nv.p))
        elseif v and v.detail then
            -- no normal price yet: the last price seen, in grey
            row.browse:SetText("|cff8b96a5"..(d.poll and UI.CoinMoney(v.price) or (UI.CoinMoney(v.price).." x "..v.qty)).."|r")
        end
        row._akzSelected=d.selected==it.id;row._akzInRange=inRange;row._akzOperation=handling;UI.PaintRow(row)
        row.state:SetText(text);row.state:SetTextColor(unpack(color))
        row._akzStatusFill:SetColorTexture(color[1]*.11,color[2]*.11,color[3]*.11,.94)
    end
    for i=#d.items+1,#frame._akzRows do
        local row=frame._akzRows[i]
        for _,w in ipairs({row.limit,row.maxEdit,row.idEdit,row.idName,row.check,row.remove,row.detail,row.alert,row.alertPct,row.suggest,row.normal,row.gain}) do
            if w then if w.HasFocus and w:HasFocus() then w:ClearFocus() end w:Hide() end
        end
    end
end


function UI.SkinPrefs(frame,p)
    UI.SkinWindow(frame,"prefs")
    frame:SetSize(725,463)
    p.title:ClearAllPoints();p.title:SetPoint("TOPLEFT",30,-25)
    p.title:SetText(AKZ_L"Opciones");UI.Type(p.title,20)
    local ys={-104,-148,-192,-236}
    local names={AKZ_L"Unidades máximas por compra",AKZ_L"Gasto máximo por compra",AKZ_L"Tecla de compra (SPACE, F, BUTTON4...)",AKZ_L"Oro mínimo a conservar (reserva)"}
    for i,entry in ipairs(p.inputs) do
        local label,box=entry[1],entry[2]
        label:ClearAllPoints();label:SetPoint("TOPLEFT",37,ys[i]);label:SetWidth(360);UI.Type(label,12)
        if names[i] then label:SetText(names[i]) end
        box:ClearAllPoints();box:SetPoint("TOPLEFT",414,ys[i]+5)
        box:SetSize((i==3 and 192) or 204,26)
        UI.FlatInput(box)
    end
    p.help:ClearAllPoints();p.help:SetPoint("TOPLEFT",36,-297);p.help:SetWidth(653)
    p.help:SetText(AKZ_L"Max spend is per transaction; money accepts 10g, 50s, 2s21c, or raw copper.\nUses your per-item maximum, transaction budget, max units and protected gold reserve.\nSPACE temporarily overrides Jump while scanning. F11 starts/stops scans.")
    p.message:ClearAllPoints();p.message:SetPoint("BOTTOMLEFT",36,84);p.message:SetWidth(640)
    p.apply:ClearAllPoints();p.apply:SetPoint("BOTTOMLEFT",36,27);p.apply:SetSize(191,32)
    p.reset:ClearAllPoints();p.reset:SetPoint("BOTTOMRIGHT",-36,27);p.reset:SetSize(214,32)
    p.apply:SetText(AKZ_L"Guardar");p.reset:SetText(AKZ_L"Tecla por defecto (SPACE)")
    UI.SkinButton(p.apply,true);UI.SkinButton(p.reset)
end

-- 1.0.35 history windows: text drawn one line per font string. Exact heights,
-- so the end can always be scrolled to (the old single text box kept the
-- height of the previous text and cut the rest), and each entry gets its own
-- shaded card, bigger type and clear indentation.
function UI.RenderLines(f,lines,opts)
    opts=opts or {}
    local child,scroll=f._scrollChild or f._child,f._scroll
    if not child then return end
    local width=opts.width or ((child:GetWidth() or 800)-12)
    f._linePool=f._linePool or {};f._cardPool=f._cardPool or {}
    local pool,cards=f._linePool,f._cardPool
    local y,used,cardN,blockStart,blockN=6,0,0,nil,0
    local function card(top,h,r,g,b,a)
        cardN=cardN+1
        local c=cards[cardN]
        if not c then c=child:CreateTexture(nil,"BACKGROUND");cards[cardN]=c end
        c:ClearAllPoints();c:SetPoint("TOPLEFT",child,"TOPLEFT",0,-top);c:SetSize(width+8,math.max(2,h))
        c:SetColorTexture(r,g,b,a);c:Show()
    end
    local function closeCard(yEnd)
        if not blockStart then return end
        if blockN%2==0 then card(blockStart-7,yEnd-blockStart+10,.080,.100,.128,.95) else card(blockStart-7,yEnd-blockStart+10,.058,.074,.095,.95) end
        blockStart=nil
    end
    local function text(x,top,w,body,size,color,just)
        used=used+1
        local fs=pool[used]
        if not fs then
            fs=child:CreateFontString(nil,"OVERLAY","GameFontHighlight");pool[used]=fs
            fs:SetJustifyV("TOP");if fs.SetWordWrap then fs:SetWordWrap(true) end
        end
        UI.Type(fs,size,color)
        fs:SetJustifyH(just or "LEFT")
        fs:ClearAllPoints();fs:SetPoint("TOPLEFT",child,"TOPLEFT",x,-top)
        fs:SetWidth(w);fs:SetText(body);fs:Show()
        local h=tonumber((fs:GetStringHeight())) or size
        return h<size and size or h
    end
    local rowN=0
    f._foldPool=f._foldPool or {}
    local folds=0
    local function foldButton(top,h,key)
        folds=folds+1
        local b=f._foldPool[folds]
        if not b then
            b=CreateFrame("Button",nil,child);f._foldPool[folds]=b
            if b.RegisterForClicks then b:RegisterForClicks("AnyUp") end
            local hl=b:CreateTexture(nil,"HIGHLIGHT");hl:SetAllPoints(b);hl:SetColorTexture(1,.957,.408,.07)
        end
        b:ClearAllPoints();b:SetPoint("TOPLEFT",child,"TOPLEFT",0,-top);b:SetSize(width+8,h)
        b:SetScript("OnClick",function() if opts.onToggle then opts.onToggle(key) end end)
        b:Show()
    end
    for n,entry in ipairs(lines) do
        if type(entry)=="table" and entry.chart then
            -- 1.1.0 gold chart
            closeCard(y)
            local h=UI.DrawChart(f,child,entry.chart,y,width+8)
            y=y+h+14
        elseif type(entry)=="table" and entry.cells then
            -- 1.1.0 table row: cells at fixed columns
            closeCard(y)
            local kind=entry.kind or "row"
            local size=kind=="head" and 11 or kind=="fold" and 15 or (kind=="day" or kind=="total") and 13 or 12
            local color=kind=="head" and {.54,.62,.71} or (kind=="day" or kind=="total" or kind=="fold") and {.95,.97,1} or {.82,.87,.92}
            if kind=="fold" then y=y+4 end
            local top=y+(kind=="head" and 2 or kind=="fold" and 11 or 5)
            local x,h=10,size
            for i,col in ipairs(entry.cols) do
                local cell=entry.cells[i]
                if cell and cell~="" then h=math.max(h,text(x,top,col.w-8,tostring(cell),size,color,col.align)) end
                x=x+col.w
            end
            local rh=h+(kind=="head" and 8 or kind=="fold" and 22 or 10)
            if kind=="fold" then
                if entry.open then card(y,rh,.16,.15,.07,.98);card(y,rh,1,.957,.408,.9);cards[cardN]:SetWidth(3)
                else card(y,rh,.085,.10,.13,.96) end
                foldButton(y,rh,entry.toggle)
                rowN=0
            elseif kind=="day" then card(y,rh,.13,.12,.06,.95)
            elseif kind=="total" then card(y,rh,.16,.15,.06,.98)
            elseif kind=="head" then card(y+rh-1,1,1,.957,.408,.45)
            else rowN=rowN+1;if rowN%2==0 then card(y,rh,.070,.088,.112,.92) else card(y,rh,.055,.070,.090,.92) end end
            y=y+rh
        else
            local line=tostring(entry or "")
            if line=="" then
                closeCard(y);y=y+12;rowN=0
            else
                local indent=#(line:match("^( *)") or "")
                local body=line:gsub("^ +","")
                local title=n==1
                local size=title and 16 or indent==0 and 14 or indent>=6 and 12 or 13
                local x=12+math.min(indent,10)*5
                if not title and not blockStart then blockStart=y;blockN=blockN+1 end
                local h=text(x,y,width-x,body,size,title and {1,.957,.408} or indent==0 and {.95,.97,1} or indent>=6 and {.70,.76,.82} or {.84,.88,.93})
                y=y+h+(indent==0 and 7 or 5)
            end
        end
    end
    closeCard(y)
    for k=folds+1,#f._foldPool do f._foldPool[k]:Hide() end
    for k=used+1,#pool do pool[k]:SetText("");pool[k]:Hide() end
    for k=cardN+1,#cards do cards[k]:Hide() end
    if f._chart and not f._chartUsed then f._chart:Hide() end
    f._chartUsed=nil
    local height=math.max(opts.min or 100,y+20)
    child:SetHeight(height)
    if scroll then
        if scroll.UpdateScrollChildRect then scroll:UpdateScrollChildRect() end
        local range=math.max(0,height-(tonumber((scroll:GetHeight())) or 0))
        if (tonumber((scroll:GetVerticalScroll())) or 0)>range then scroll:SetVerticalScroll(range) end
    end
    return height
end
-- 1.1.0 gold chart, one group per day: GASTADO (red) and COBRADO (green)
-- bars, and the BENEFICIO REAL added up day after day (yellow line).
-- c={days={{label=,spent=,rev=,cum=}...}} oldest first
local function shortGold(v)
    v=tonumber(v) or 0
    local a=math.abs(v)
    local t=a>=10000 and (math.floor(a/10000+.5).."g") or a>=100 and (math.floor(a/100+.5).."s") or (math.floor(a).."c")
    return (v<0 and "-" or "")..t
end
UI.ShortGold=shortGold
function UI.DrawChart(f,child,c,top,width)
    local H=240
    local ch=f._chart
    if not ch then
        ch=CreateFrame("Frame",nil,child);f._chart=ch;ch._tex={};ch._txt={};ch._lines={}
        local bg=ch:CreateTexture(nil,"BACKGROUND");bg:SetAllPoints(ch);bg:SetColorTexture(.05,.065,.085,.95);ch._bg=bg
    end
    f._chartUsed=true
    ch:ClearAllPoints();ch:SetPoint("TOPLEFT",child,"TOPLEFT",0,-top);ch:SetSize(width,H);ch:Show()
    local nt,nx,nl=0,0,0
    local function tex(x,y,w,h,r,g,b,a)
        nt=nt+1
        local t=ch._tex[nt];if not t then t=ch:CreateTexture(nil,"ARTWORK");ch._tex[nt]=t end
        t:ClearAllPoints();t:SetPoint("TOPLEFT",ch,"TOPLEFT",x,-y);t:SetSize(math.max(1,w),math.max(1,h));t:SetColorTexture(r,g,b,a or 1);t:Show()
    end
    local function txt(x,y,w,body,size,color,just)
        nx=nx+1
        local t=ch._txt[nx];if not t then t=ch:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall");ch._txt[nx]=t end
        UI.Type(t,size or 10,color or {.62,.68,.75});t:SetJustifyH(just or "LEFT")
        t:ClearAllPoints();t:SetPoint("TOPLEFT",ch,"TOPLEFT",x,-y);t:SetWidth(w);t:SetText(body);t:Show()
    end
    local function line(x1,y1,x2,y2)
        if not ch.CreateLine then return end
        nl=nl+1
        local l=ch._lines[nl];if not l then l=ch:CreateLine(nil,"OVERLAY");ch._lines[nl]=l end
        if not l then return end
        l:SetThickness(2);l:SetColorTexture(1,.957,.408,1)
        l:SetStartPoint("TOPLEFT",ch,x1,-y1);l:SetEndPoint("TOPLEFT",ch,x2,-y2);l:Show()
    end
    local days=c.days or {}
    -- 2.0.0 legend: bars = real profit of each slot, line = gold gained since the start
    tex(16,14,10,10,.36,.82,.50);txt(30,12,170,AKZ_L"Beneficio real (barras)",11,{.85,.88,.92})
    tex(206,18,14,2,1,.957,.408);txt(224,12,300,AKZ_L"Ganado desde el inicio (línea)",11,{.85,.88,.92})
    if c.title then txt(width-330,12,316,c.title,11,{.54,.62,.71},"RIGHT") end
    local left,right,pt,pb=64,width-16,40,H-34
    local vmax,vmin=1,0
    for _,d in ipairs(days) do
        vmax=math.max(vmax,d.profit or 0,d.gained or 0)
        vmin=math.min(vmin,d.profit or 0,d.gained or 0)
    end
    vmax=vmax*1.08;if vmin<0 then vmin=vmin*1.08 end
    local function Y(v) return pt+(vmax-v)/(vmax-vmin)*(pb-pt) end
    -- grid: 0, max, half (and min)
    for _,v in ipairs({vmax,vmax/2,0,vmin<0 and vmin or nil}) do
        if v then
            local yy=Y(v)
            tex(left,yy,right-left,1,1,1,1,v==0 and .25 or .08)
            txt(4,yy-6,left-8,shortGold(v),10,{.54,.62,.71},"RIGHT")
        end
    end
    local function tidy()
        for k=nt+1,#ch._tex do ch._tex[k]:Hide() end
        for k=nx+1,#ch._txt do ch._txt[k]:Hide() end
        for k=nl+1,#ch._lines do if ch._lines[k] then ch._lines[k]:Hide() end end
    end
    if #days==0 then txt(left,H/2-8,right-left,AKZ_L"Todavía no hay días con compras o ventas.",12,{.62,.68,.75},"CENTER");tidy();return H end
    local slot=(right-left)/#days
    local bw=math.max(3,math.min(30,slot*.5))
    local prevX,prevY,lastX,lastY,lastV
    for i,d in ipairs(days) do
        local cx=left+slot*(i-.5)
        local y0=Y(0)
        local p=d.profit or 0
        if p>0 then local yp=Y(p);tex(cx-bw/2,yp,bw,y0-yp,.36,.82,.50,.95)
        elseif p<0 then local yp=Y(p);tex(cx-bw/2,y0,bw,yp-y0,.90,.35,.38,.95) end
        if d.gained then
            local yc=Y(d.gained)
            tex(cx-3,yc-3,6,6,1,.957,.408,1)
            if prevX then line(prevX,prevY,cx,yc) end
            prevX,prevY=cx,yc
            lastX,lastY,lastV=cx,yc,d.gained
        end
        if #days<=16 or i%math.ceil(#days/16)==0 or i==#days then txt(cx-30,pb+8,60,d.label or "",10,{.62,.68,.75},"CENTER") end
    end
    -- the latest value of the line, written next to it
    if lastX then txt(math.min(lastX+8,right-120),lastY-16,120,(lastV<0 and "-" or "+")..shortGold(math.abs(lastV)),12,{1,.957,.408}) end
    tidy()
    return H
end
-- 1.3.1 the inventories selector: button text and the list with checks
-- mouse wheel: 3 lines per notch is too slow for long histories
function UI.WheelScroll(scroll,step)
    if scroll.EnableMouseWheel then scroll:EnableMouseWheel(true) end
    scroll:SetScript("OnMouseWheel",function(self,delta)
        local child=self.GetScrollChild and self:GetScrollChild()
        local range=(self.GetVerticalScrollRange and tonumber((self:GetVerticalScrollRange()))) or 0
        if child and child.GetHeight then range=math.max(range,(tonumber((child:GetHeight())) or 0)-(tonumber((self:GetHeight())) or 0)) end
        local v=(tonumber((self:GetVerticalScroll())) or 0)-delta*(step or 80)
        self:SetVerticalScroll(math.max(0,math.min(range,v)))
    end)
end
-- fit a big window on small screens
function UI.FitScreen(f,w,h)
    local sw,sh=UIParent:GetWidth(),UIParent:GetHeight()
    if sw and sh and sw>48 and sh>48 then f:SetScale(math.min(1,(sw-40)/w,(sh-40)/h)) end
end

function UI.BuildHistory(onRefresh,onClose,onClear)
    local f=CreateFrame("Frame","akzSNIPERHistoryFrame",UIParent,"BackdropTemplate")
    f:SetSize(1000,780);f:SetPoint("CENTER",0,0);f:SetFrameStrata("FULLSCREEN_DIALOG");f:SetFrameLevel(650)
    UI.FitScreen(f,1000,780)
    f:SetClampedToScreen(true);f:EnableMouse(true);f:SetMovable(true);f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart",f.StartMoving);f:SetScript("OnDragStop",f.StopMovingOrSizing)
    local bg=f:CreateTexture(nil,"BACKGROUND");bg:SetAllPoints(f);bg:SetColorTexture(.015,.02,.03,.97)
    f._akzOldBackground=bg;UI.SkinWindow(f,"companion")
    local title=f:CreateFontString(nil,"OVERLAY","GameFontNormalLarge")
    title:SetPoint("TOPLEFT",28,-24);title:SetText(AKZ_L"akz|cfffff468SNIPER|r  /  Historial");UI.Type(title,22,{.94,.97,1})
    local sub=f:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT",28,-52);sub:SetText(AKZ_L"Compras, ventas y beneficio de tus snipes");UI.Type(sub,12,{.55,.62,.70})
    local close=UI.CreateButton(nil,f,"UIPanelButtonTemplate");close:SetSize(30,28);close:SetPoint("TOPRIGHT",-24,-22)
    close:SetText("x");close:SetScript("OnClick",onClose)
    -- 2.3.2 the gold you start with: shown and editable
    local gb=UI.CreateButton("akzSNIPERStartGoldButton",f,"UIPanelButtonTemplate")
    gb:SetSize(260,28);gb:SetPoint("TOPRIGHT",-64,-22);gb:SetText(AKZ_L"Oro inicial");UI.SkinButton(gb)
    f._goldButton=gb
    local pop=CreateFrame("Frame","akzSNIPERStartGoldFrame",f)
    pop:SetSize(380,178);pop:SetPoint("TOPRIGHT",gb,"BOTTOMRIGHT",0,-4);pop:SetFrameLevel(f:GetFrameLevel()+40);pop:EnableMouse(true);pop:Hide()
    local pbg=pop:CreateTexture(nil,"BACKGROUND");pbg:SetAllPoints(pop);pbg:SetColorTexture(.05,.06,.08,.98)
    local ptop=pop:CreateTexture(nil,"BORDER");ptop:SetPoint("TOPLEFT");ptop:SetPoint("TOPRIGHT");ptop:SetHeight(2);ptop:SetColorTexture(1,.957,.408,.85)
    local pt=pop:CreateFontString(nil,"OVERLAY","GameFontNormal");pt:SetPoint("TOPLEFT",14,-14);pt:SetText(AKZ_L"ORO CON EL QUE EMPIEZAS");UI.Type(pt,13,{1,.957,.408})
    local ph=pop:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall");ph:SetPoint("TOPLEFT",14,-34);ph:SetWidth(352);ph:SetJustifyH("LEFT")
    ph:SetText(AKZ_L"Cámbialo cuando pases oro a otro personaje. Ejemplo: 150g 20s");UI.Type(ph,11,{.6,.67,.75})
    local edit=CreateFrame("EditBox","akzSNIPERStartGoldEdit",pop,"InputBoxTemplate")
    edit:SetSize(200,26);edit:SetPoint("TOPLEFT",20,-64);edit:SetAutoFocus(false)
    if edit.SetFontObject then edit:SetFontObject("GameFontHighlight") end
    local pnow=pop:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall");pnow:SetPoint("TOPLEFT",14,-100);pnow:SetWidth(352);pnow:SetJustifyH("LEFT");UI.Type(pnow,11,{.6,.67,.75})
    local perr=pop:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall");perr:SetPoint("LEFT",edit,"RIGHT",12,0);perr:SetWidth(140);perr:SetJustifyH("LEFT");UI.Type(perr,11,{1,.4,.45})
    local function api() return f._goldApi end
    local function save()
        local a=api();if not a then return end
        local c=a.parse(edit:GetText())
        if not c then perr:SetText(AKZ_L"Cantidad no válida");return end
        a.set(c);pop:Hide()
    end
    edit:SetScript("OnEnterPressed",save);edit:SetScript("OnEscapePressed",function() pop:Hide() end)
    local ok=UI.CreateButton("akzSNIPERStartGoldSave",pop,"UIPanelButtonTemplate");ok:SetSize(110,26);ok:SetPoint("BOTTOMLEFT",14,14);ok:SetText(AKZ_L"Guardar");UI.SkinButton(ok,true)
    ok:SetScript("OnClick",save)
    local cur=UI.CreateButton("akzSNIPERStartGoldNow",pop,"UIPanelButtonTemplate");cur:SetSize(130,26);cur:SetPoint("LEFT",ok,"RIGHT",8,0);cur:SetText(AKZ_L"Usar oro actual");UI.SkinButton(cur)
    cur:SetScript("OnClick",function() local a=api();if a then a.set(a.now());pop:Hide() end end)
    local no=UI.CreateButton("akzSNIPERStartGoldCancel",pop,"UIPanelButtonTemplate");no:SetSize(90,26);no:SetPoint("LEFT",cur,"RIGHT",8,0);no:SetText(AKZ_L"Cancelar");UI.SkinButton(no)
    no:SetScript("OnClick",function() pop:Hide() end)
    local function fmt(c) c=math.floor(tonumber(c) or 0);local g,s,k=math.floor(c/10000),math.floor(c/100)%100,c%100
        return g.."g "..s.."s "..k.."c" end
    gb:SetScript("OnClick",function()
        if pop:IsShown() then pop:Hide();return end
        local a=api();if not a then return end
        local start=a.start()
        edit:SetText(start and fmt(start) or fmt(a.now()));perr:SetText("")
        pnow:SetText(AKZ_L"Oro ahora (personaje + correo + subastas, sin el 5 %): "..fmt(a.now()))
        pop:Show();edit:SetFocus();if edit.HighlightText then edit:HighlightText() end
    end)
    f:HookScript("OnHide",function() pop:Hide() end)
    f._stats={};f._captions={};f._subs={}
    for i,label in ipairs({AKZ_L"BENEFICIO",AKZ_L"VENDIDO",AKZ_L"INVERTIDO",AKZ_L"POR VENDER"}) do
        local card=CreateFrame("Frame",nil,f);card:SetSize(228,76);card:SetPoint("TOPLEFT",28+(i-1)*238,-84)
        local color=card:CreateTexture(nil,"BACKGROUND");color:SetAllPoints(card);color:SetColorTexture(.07,.085,.11,.95)
        local top=card:CreateTexture(nil,"BORDER");top:SetPoint("TOPLEFT");top:SetPoint("TOPRIGHT");top:SetHeight(2);top:SetColorTexture(1,.957,.408,.85)
        local caption=card:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
        caption:SetPoint("TOPLEFT",12,-13);caption:SetText(label);UI.Type(caption,11,{.54,.62,.71});f._captions[i]=caption
        local value=card:CreateFontString(nil,"OVERLAY","GameFontNormalLarge")
        value:SetPoint("TOPLEFT",12,-32);value:SetWidth(206);value:SetJustifyH("LEFT");UI.Type(value,20,{.95,.97,1})
        f._stats[i]=value
        local sub=card:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
        sub:SetPoint("TOPLEFT",12,-58);sub:SetWidth(206);sub:SetJustifyH("LEFT");UI.Type(sub,10,{.54,.62,.71})
        f._subs[i]=sub
    end
    f._view="summary";f._tabs={}
    -- 1.2.0 three views; the period buttons choose what Resumen and the cards show
    for i,tab in ipairs({{"summary",AKZ_L"Día a día"},{"attempts",AKZ_L"Intentos de hoy"}}) do
        local b=UI.CreateButton(nil,f,"UIPanelButtonTemplate")
        b:SetSize(150,32);b:SetPoint("TOPLEFT",28+(i-1)*158,-178);b:SetText(tab[2])
        local key=tab[1]
        b:SetScript("OnClick",function() f._view=key;onRefresh() end)
        f._tabs[key]=b
    end
    f._periods={}
    for i,p in ipairs({{"today",AKZ_L"Hoy"},{"7",AKZ_L"7 días"},{"30",AKZ_L"30 días"},{"all",AKZ_L"Todo"}}) do
        local b=UI.CreateButton(nil,f,"UIPanelButtonTemplate")
        b:SetSize(100,32);b:SetPoint("TOPRIGHT",-28-(4-i)*106,-178);b:SetText(p[2])
        local key=p[1]
        b:SetScript("OnClick",function() f._period=key;f._view="summary";onRefresh() end)
        f._periods[key]=b
    end
    local scroll=CreateFrame("ScrollFrame",nil,f,"UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT",28,-224);scroll:SetPoint("BOTTOMRIGHT",-46,70)
    f._scrollChild=CreateFrame("Frame",nil,scroll);f._scrollChild:SetSize(920,480);scroll:SetScrollChild(f._scrollChild)
    f._scroll=scroll;UI.WheelScroll(scroll,90)
    -- full text kept (hidden) for copying / checks; what you see is drawn by UI.RenderLines
    f._body=f._scrollChild:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall");f._body:Hide()
    local note=f:CreateFontString(nil,"OVERLAY","GameFontDisableSmall")
    note:SetPoint("BOTTOMLEFT",28,28);note:SetWidth(700);note:SetJustifyH("LEFT");UI.Type(note,11,{.50,.56,.63})
    note:SetText(AKZ_L"Se guarda entre sesiones. Rueda del ratón para desplazarte.")
    -- 1.0.35 wipe the whole history (two clicks: the first one asks)
    local clear=UI.CreateButton("akzSNIPERHistoryClear",f,"UIPanelButtonTemplate")
    clear:SetSize(220,32);clear:SetPoint("BOTTOMRIGHT",-28,22);clear:SetText(AKZ_L"Eliminar historial");UI.SkinButton(clear)
    f._clear=clear
    local function reset() clear._armed=nil;clear:SetText(AKZ_L"Eliminar historial") end
    clear:SetScript("OnClick",function()
        if clear._armed then reset();if onClear then onClear() end;return end
        clear._armed=true;clear:SetText(AKZ_L"|cffff6673¿Seguro? Pulsa otra vez|r")
        local mine={};clear._token=mine
        if C_Timer and C_Timer.After then C_Timer.After(5,function() if clear._token==mine and clear._armed then reset() end end) end
    end)
    f:HookScript("OnHide",reset)
    f:Hide()
    return f
end

function UI.BuildProfiles(onAction,onClose)
    local f=CreateFrame("Frame","akzSNIPERProfilesFrame",UIParent,"BackdropTemplate")
    f:SetSize(900,600);f:SetPoint("CENTER",0,0);f:SetFrameStrata("FULLSCREEN_DIALOG");f:SetFrameLevel(700)
    f:SetClampedToScreen(true);f:EnableMouse(true);f:SetMovable(true);f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart",f.StartMoving);f:SetScript("OnDragStop",f.StopMovingOrSizing)
    local bg=f:CreateTexture(nil,"BACKGROUND");bg:SetAllPoints(f);bg:SetColorTexture(.015,.02,.03,.96)
    f._akzOldBackground=bg;UI.SkinWindow(f,"companion")
    local title=f:CreateFontString(nil,"OVERLAY","GameFontNormalLarge")
    title:SetPoint("TOPLEFT",28,-25);title:SetText(AKZ_L"akz|cfffff468SNIPER|r  /  Perfiles");title:SetTextColor(.94,.97,1)
    local sub=f:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    sub:SetPoint("TOPLEFT",28,-54);sub:SetText(AKZ_L"Guarda combinaciones de objetos y recuperalas con un clic.");sub:SetTextColor(.55,.63,.72)
    local close=UI.CreateButton(nil,f,"UIPanelButtonTemplate");close:SetSize(30,28);close:SetPoint("TOPRIGHT",-24,-22)
    close:SetText("x");close:SetScript("OnClick",onClose)
    local saved=f:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    saved:SetPoint("TOPLEFT",28,-92);saved:SetText(AKZ_L"PERFILES GUARDADOS");saved:SetTextColor(.45,.85,.8)
    local scroll=CreateFrame("ScrollFrame",nil,f,"UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT",28,-120);scroll:SetPoint("BOTTOMLEFT",28,83);scroll:SetWidth(210)
    f._listChild=CreateFrame("Frame",nil,scroll);f._listChild:SetSize(205,350);scroll:SetScrollChild(f._listChild)
    f._listRows={}
    local nameCaption=f:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    nameCaption:SetPoint("TOPLEFT",282,-92);nameCaption:SetText(AKZ_L"NOMBRE DEL PERFIL");nameCaption:SetTextColor(.6,.68,.76)
    f._name=CreateFrame("EditBox",nil,f,"InputBoxTemplate")
    f._name:SetSize(574,30);f._name:SetPoint("TOPLEFT",287,-119);f._name:SetAutoFocus(false);f._name:SetMaxLetters(48)
    f._name:SetScript("OnEnterPressed",function(self) self:ClearFocus() end)
    f._name:SetScript("OnEscapePressed",function(self) self:ClearFocus();onClose() end)
    UI.SkinInput(f._name)
    f._actions={}
    for _,entry in ipairs({{"save",AKZ_L"Guardar actual",282,142},{"update",AKZ_L"Actualizar",436,110},{"load",AKZ_L"Cargar",558,104},{"delete",AKZ_L"Eliminar",772,100}}) do
        local b=UI.CreateButton(nil,f,"UIPanelButtonTemplate");b:SetSize(entry[4],30);b:SetPoint("TOPLEFT",entry[3],-171)
        b:SetText(entry[2]);UI.SkinButton(b,entry[1]=="load")
        local action=entry[1]
        b:SetScript("OnClick",function() onAction(action) end);f._actions[action]=b
    end
    f._preview=f:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    f._preview:SetPoint("TOPLEFT",282,-232);f._preview:SetWidth(588);f._preview:SetHeight(270)
    f._preview:SetJustifyH("LEFT");f._preview:SetJustifyV("TOP");f._preview:SetSpacing(4)
    f._message=f:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    f._message:SetPoint("BOTTOMLEFT",282,63);f._message:SetWidth(588);f._message:SetJustifyH("LEFT");f._message:SetTextColor(.6,.9,.82)
    local note=f:CreateFontString(nil,"OVERLAY","GameFontDisableSmall")
    note:SetPoint("BOTTOMLEFT",28,22);note:SetWidth(842);note:SetJustifyH("LEFT")
    note:SetText(AKZ_L"Cargar sustituye objetos, precios y modo; no inicia el escaneo. Presupuesto, reserva de oro, tecla e historial son comunes.")
    f:SetScript("OnHide",function() f._name:ClearFocus() end)
    f:Hide()
    return f
end
function UI.RefreshProfiles(f,db,nameOf,onAction)
    local rows=AKZ_PROFILES.List(db)
    for i,row in ipairs(rows) do
        local b=f._listRows[i]
        if not b then b=UI.CreateButton(nil,f._listChild,"UIPanelButtonTemplate");b:SetSize(202,30);f._listRows[i]=b end
        b:ClearAllPoints();b:SetPoint("TOPLEFT",0,-(i-1)*37);b:SetText(row.profile.name)
        local font=b:GetFontString()
        if font then font:SetWidth(184);font:SetWordWrap(false) end
        local key=row.key
        b:SetScript("OnClick",function() onAction("select",key) end)
        UI.SkinButton(b,key==f._selected);b:Show()
    end
    for i=#rows+1,#f._listRows do f._listRows[i]:Hide() end
    f._listChild:SetHeight(math.max(350,#rows*37))
    local profile=db.profiles and db.profiles[f._selected or false]
    for _,action in ipairs({"load","update","delete"}) do
        if profile then f._actions[action]:Enable() else f._actions[action]:Disable() end
    end
    if not profile then
        f._preview:SetText(AKZ_L"Todavia no has seleccionado un perfil.\n\nConfigura tus objetos en la ventana principal, escribe un nombre y pulsa Guardar actual.\n\nEjemplo: modo 5 con cinco telas, guardado como TELAS.")
        return
    end
    local ok,why=AKZ_PROFILES.Validate(profile)
    if not ok then f._preview:SetText(AKZ_L"Perfil no compatible: "..tostring(why));return end
    local lines={"|cff70d9cc"..profile.name.."|r",profile.scanItemLimit==12 and AKZ_L"Modo 12 objetos / 1 prioridad" or (AKZ_L"Modo "..profile.scanItemLimit..AKZ_L" objetos / ofertas primero; revision rotativa de respaldo"),AKZ_L"Intervalo: "..profile.cycleInterval.." s",""}
    local config={};for _,row in ipairs(profile.targets) do config[row.id]=row end
    local ids={}
    if profile.scanItemLimit==12 then for _,row in ipairs(profile.targets) do ids[#ids+1]=row.id end
    else ids=profile.scanItemIDs end
    for _,id in ipairs(ids) do
        local row=config[id]
        local tag=""
        if profile.scanItemLimit==12 then for r,pid in ipairs(profile.scanItemIDs or {}) do if pid==id then tag="[P"..r.."] " end end end
        lines[#lines+1]=tag..nameOf(id).."  /  "..UI.CoinMoney(row.max)..(row.enabled and "" or AKZ_L"  (desactivado)")
    end
    f._preview:SetText(table.concat(lines,"\n"))
end


-- 3.0.0 English texts. The Spanish text is the key; anything missing shows in Spanish.
AKZ_LANG_EN={
    ["     %d unidades confirmadas   /   %d compras   /   Gastado: %s"]="     %d units confirmed   /   %d purchases   /   Spent: %s",
    ["     Gasto registrado: "]="     Recorded spend: ",
    ["     ID              OBJETO"]="     ID              ITEM",
    ["     Nada: todo lo comprado está vendido."]="     Nothing: everything bought has been sold.",
    ["     Precio medio: "]="     Average price: ",
    ["     Sin compras ni ventas en este periodo."]="     No purchases or sales in this period.",
    ["     Sin compras ni ventas."]="     No purchases or sales.",
    ["     Solicitadas: %s   /   Confirmadas: %s   /   Cotizacion: %s"]="     Requested: %s   /   Confirmed: %s   /   Quote: %s",
    ["     oro "]="     gold ",
    ["     |cff8b96a5Depósitos que no han vuelto (aún en subasta, caducadas o canceladas): -"]="     |cff8b96a5Deposits not returned (still listed, expired or cancelled): -",
    ["   |cff8b96a5·  empezaste con|r "]="   |cff8b96a5·  you started with|r ",
    ["  (desactivado)"]="  (off)",
    ["  (limitado: subida rara)"]="  (capped: unusual rise)",
    ["  (pocos datos)"]="  (little data)",
    ["  (precio de la última hora)"]="  (last hour price)",
    ["  (quedan pocas baratas)"]="  (few cheap ones left)",
    ["  (sin lecturas recientes)"]="  (no recent readings)",
    ["  (últimos 2 min)"]="  (last 2 min)",
    ["  Confirmacion: %s; precio -> llamada: %.3fs"]="  Confirmation: %s; price -> call: %.3fs",
    ["  Consultar y comprar      Editar: objetos y precios      Perfiles: clic para cargar"]="  Check and buy      Edit: items and prices      Profiles: click to load",
    ["  Cotizacion %s/unidad, %s total; oro %s -> %s; llamadas Confirm %d"]="  Quote %s/unit, %s total; gold %s -> %s; Confirm calls %d",
    ["  Detalle -> envio cotizacion: %.3fs; cola cotizacion: %s s; version %s"]="  Detail -> quote sent: %.3fs; quote queue: %s s; version %s",
    ["  Detalle: precio %s; unidades %s; propias %s; comprables %s; subasta %s"]="  Detail: price %s; units %s; own %s; buyable %s; auction %s",
    ["  Dibujo UI (CPU): ultimo %.2fms; media %.2fms; maximo %.2fms"]="  UI drawing (CPU): last %.2fms; average %.2fms; max %.2fms",
    ["  Error de juego observado (compartido): %s / %s / %s / +%.3fs"]="  Game error seen (shared): %s / %s / %s / +%.3fs",
    ["  Mensaje enviado +%.3fs; espera en cola %s s (evento AH compartido)"]="  Message sent +%.3fs; queue wait %s s (shared AH event)",
    ["  Motivo: "]="  Reason: ",
    ["  Perfil %s; modo %s; intervalo %s; reserva %s; edad detalle %s"]="  Profile %s; mode %s; interval %s; reserve %s; detail age %s",
    ["  Pulsaciones por fase: "]="  Presses per phase: ",
    ["  Resumen -> solicitud: %.3fs; dato -> pulsacion: %.3fs"]="  Summary -> request: %.3fs; data -> press: %.3fs",
    ["  Solicitadas %s; disponibles %s; confirmadas %s; observado %s; max/unidad %s; presupuesto %s"]="  Requested %s; available %s; confirmed %s; seen %s; max/unit %s; budget %s",
    ["  Tiempos desde solicitud: cotizacion %s s; Confirm %s s; resultado %s s"]="  Times since request: quote %s s; Confirm %s s; result %s s",
    ["  y luego x1"]="  and then x1",
    ["  |cff6b7783(pocos datos)|r"]="  |cff6b7783(little data)|r",
    ["  |cff73e680= tu máx.|r"]="  |cff73e680= your max|r",
    ["  |cff8b96a5=|r  cartas de venta "]="  |cff8b96a5=|r  sale mails ",
    ["  |cff8b96a5usar|r"]="  |cff8b96a5use|r",
    ["  |cff8b96a5·|r  otros "]="  |cff8b96a5·|r  other ",
    ["  ·  GAN. "]="  ·  PROFIT ",
    ["  ·  cada día = lo que te han dado las compras de ese día|r"]="  ·  each day = what that day's purchases earned you|r",
    ["  ·  haz /reload para aplicarlo"]="  ·  /reload to apply it",
    ["  ·  reserva "]="  ·  reserve ",
    ["  −  compras "]="  −  purchases ",
    ["  −  depósitos "]="  −  deposits ",
    [" % de margen - 10 % extra por tener pocos datos."]="% margin - 10 % extra for having little data.",
    [" % de margen. Clic para ponerlo como máximo."]="% margin. Click to set it as max.",
    [" (diferencia "]=" (difference ",
    [" (el resto no tiene ofertas ahora)."]=" (the rest have no listings now).",
    [" (excluidas del gasto)."]=" (excluded from spend).",
    [" (faltan "]=" (missing ",
    [" (oro "]=" (gold ",
    [" (subida rara)"]=" (unusual rise)",
    [" (sugerido con "]=" (suggested with ",
    [" (tope)"]=" (cap)",
    [" (ya restados)|r"]=" (already subtracted)|r",
    [" - máximo: "]=" - max: ",
    [" / confirma con "]=" / confirm with ",
    [" / pulsa "]=" / press ",
    [" activos"]=" active",
    [" activos / "]=" active / ",
    [" cobrado · "]=" collected · ",
    [" compras"]=" purchases",
    [" compras con importe o cantidad pendientes de verificar"]=" purchases with amount or quantity still to verify",
    [" consultas)"]=" checks)",
    [" de "]=" of ",
    [" de 20 lecturas recientes"]=" of 20 recent readings",
    [" de media"]=" on average",
    [" de tu oro y las compras suman "]=" of your gold and purchases add up to ",
    [" días]"]=" days]",
    [" en "]=" in ",
    [" en curso"]=" in progress",
    [" en subasta"]=" on the AH",
    [" enviadas"]=" sent",
    [" enviadas a "]=" sent to ",
    [" enviadas|r"]=" sent|r",
    [" hasta +"]=" up to +",
    [" iniciado: "]=" started: ",
    [" no se apila; el sniper solo compra objetos apilables."]=" does not stack; the sniper only buys stackable items.",
    [" objetos"]=" items",
    [" objetos / objetivo de barrida: "]=" items / sweep target: ",
    [" objetos / ofertas primero; revision rotativa de respaldo"]=" items / listings first; rotating backup check",
    [" objetos con su último precio (sin marcar). Marca los que quieras y Aceptar."]=" items with their last price (unticked). Tick the ones you want and press OK.",
    [" objetos en este modo: desmarca uno o elige un modo mayor arriba."]=" items in this mode: untick one or choose a bigger mode above.",
    [" objetos en la lista."]=" items in the list.",
    [" objetos | "]=" items | ",
    [" objetos): quita objetos que no uses."]=" items): remove items you don't use.",
    [" objetos, pon su precio máximo y pulsa Aceptar."]=" items, set their max price and press OK.",
    [" objetos."]=" items.",
    [" objetos..."]=" items...",
    [" para comprar si cumple tus limites"]=" to buy if it meets your limits",
    [" para consultar precio"]=" to check the price",
    [" por cobrar"]=" to collect",
    [" por cobrar)|r"]=" to collect)|r",
    [" por sesión"]=" per session",
    [" por unidad"]=" per unit",
    [" por verificar"]=" to verify",
    [" prioridad"]=" priority",
    [" sin parar: cada pulsación consulta el precio  ("]=" repeatedly: each press checks the price  (",
    [" sin publicar"]=" not listed",
    [" sin vender"]=" unsold",
    [" sin vender y "]=" unsold and ",
    [" tiene "]=" has ",
    [" uds."]=" units",
    [" uds.  ·  sin el 5 % de comisión"]=" units  ·  minus the 5 % AH cut",
    [" uds. cobradas (sin el 5 %)"]=" units collected (minus 5 %)",
    [" uds. compradas"]=" units bought",
    [" uds.: "]=" units: ",
    [" uds.: real "]=" units: actual ",
    [" unidades por compra"]=" units per purchase",
    [" vendidas"]=" sold",
    [" ya está en la lista ("]=" is already in the list (",
    [" ya no están"]=" are gone",
    [" |cff8b96a5(reparar, vendedor, envíos de oro…)|r"]=" |cff8b96a5(repairs, vendor, gold sent…)|r",
    [" |cffff7373(bajada brusca)|r"]=" |cffff7373(sharp drop)|r",
    [" · visto en "]=" · seen at ",
    [" · |cffff6673faltan "]=" · |cffff6673missing ",
    ["% de margen)."]="% margin).",
    ["% o más bajo el precio normal, aunque supere el máximo"]="% or more below the normal price, even above the max",
    ["% o más bajo el precio normal."]="% or more below the normal price.",
    ["%d compras sin importe completo; %d sin cantidad confirmada."]="%d purchases without full amount; %d without confirmed quantity.",
    ["(0 = sin límite; se reinicia con cada /reload)"]="(0 = no limit; resets on every /reload)",
    [")  ·|r  diferencia "]=")  ·|r  difference ",
    ["). Sniping parado. Si fue otro gasto tuyo (depósitos, reparaciones), pulsa F11 para seguir."]="). Sniping stopped. If it was another expense of yours (deposits, repairs), press F11 to continue.",
    [").|r Revísalo: no se ajusta solo."]=").|r Check it: it doesn't adjust itself.",
    ["): entra con ese personaje o fíjalo para este con «Oro inicial»|r"]="): log in with that character or set it for this one with \"Starting gold\"|r",
    ["): se recuperaron "]="): recovered ",
    ["+ Añadir objeto"]="+ Add item",
    [", correo "]=", mail ",
    [", subasta "]=", AH ",
    ["- 5 % de comisión - "]="- 5 % AH cut - ",
    [". Activarlo y configurar su precio, o quitarlo del modo."]=". Enable it and set its price, or remove it from the mode.",
    [". Solo sus compras, ventas, envíos y depósitos cuentan."]=". Only its purchases, sales, mail sent and deposits count.",
    [". Tecla: "]=". Key: ",
    [". Usa /akz."]=". Use /akz.",
    ["1 ud por consulta; luego el lote (hasta "]="1 unit per check; then the batch (up to ",
    ["3 compras sin respuesta en 5 minutos: sesion detenida"]="3 unanswered purchases in 5 minutes: session stopped",
    ["30 DÍAS"]="30 DAYS",
    ["30 días"]="30 days",
    ["7 DÍAS"]="7 DAYS",
    ["7 días"]="7 days",
    [": el libro dice "]=": the book says ",
    [": marca y pon precio a lo que quieras vigilar. Todos los objetos quedan guardados en tu lista."]=": tick and price whatever you want to watch. Every item stays saved in your list.",
    [": salen de akzSNIPER sin beneficio (costaron "]=": they leave akzSNIPER with no profit (cost ",
    ["; luego el resto"]="; then the rest",
    ["; total del resumen (no tramo barato): "]="; summary total (not the cheap band): ",
    ["Abre /akz antes de iniciar."]="Open /akz before starting.",
    ["Abre la casa de subastas para consultar precios."]="Open the auction house to check prices.",
    ["Abre la subasta"]="Open the auction house",
    ["Abril"]="April",
    ["Aceptar"]="OK",
    ["Activa el item y configura un precio mayor que cero para priorizarlo."]="Enable the item and set a price above zero to prioritise it.",
    ["Actualizar"]="Update",
    ["Agosto"]="August",
    ["Al comprar: Backstab (con la ventana abierta)"]="On purchase: Backstab (with the window open)",
    ["Al iniciar con F11: Sigilo del pícaro"]="On F11 start: Rogue Stealth",
    ["Añadido con su último precio: márcalo para vigilarlo."]="Added with its last price: tick it to watch it.",
    ["Añadido. Cargando el nombre del objeto "]="Added. Loading the name of item ",
    ["Añadido: escribe su precio máximo y márcalo."]="Added: type its max price and tick it.",
    ["Añadir prioridad"]="Add priority",
    ["BAJADA"]="DROP",
    ["BENEFICIO"]="PROFIT",
    ["BENEFICIO · "]="PROFIT · ",
    ["Baja rápido, sube despacio: el menor entre los últimos 2 min y la última hora. Las gangas no cuentan."]="Falls fast, rises slowly: the lower of the last 2 min and the last hour. Bargains don't count.",
    ["Bajada brusca = "]="Sharp drop = ",
    ["Barrida en curso"]="Sweep in progress",
    ["Barrida en curso: %s | %.1f s / objetivo %.1f s"]="Sweep in progress: %s | %.1f s / target %.1f s",
    ["Beneficio real (barras)"]="Actual profit (bars)",
    ["Busqueda detenida: "]="Search stopped: ",
    ["CARRERA PERDIDA ("]="RACE LOST (",
    ["CATEGORÍAS"]="CATEGORIES",
    ["COMPRADAS"]="BOUGHT",
    ["COMPRADO"]="BOUGHT",
    ["COMPRANDO"]="BUYING",
    ["COMPRAR AHORA"]="BUY NOW",
    ["COMPRAR SI CUMPLE"]="BUY IF IT FITS",
    ["COMPRAS"]="PURCHASES",
    ["CONSULTA"]="CHECK",
    ["CONSULTANDO"]="CHECKING",
    ["CONSULTAR / COMPRAR"]="CHECK / BUY",
    ["CONSULTAR PRECIO"]="CHECK PRICE",
    ["COSTÓ"]="COST",
    ["COTIZANDO"]="QUOTING",
    ["CUADRE"]="CHECK",
    ["Cada objeto compra hasta su máximo sugerido (mediana - 5 % - margen, con el freno del P20) y se ajusta solo con cada lectura de precio."]="Each item buys up to its suggested max (median - 5 % - margin, braked by P20) and adjusts itself with every price reading.",
    ["Cambiar"]="Change",
    ["Cancelar"]="Cancel",
    ["Cantidad maxima invalida"]="Invalid max quantity",
    ["Cantidad no válida"]="Invalid quantity",
    ["Cargando el nombre"]="Loading the name",
    ["Cargando el nombre del objeto "]="Loading the name of item ",
    ["Cargar"]="Load",
    ["Cargar sustituye objetos, precios y modo; no inicia el escaneo. Presupuesto, reserva de oro, tecla e historial son comunes."]="Load replaces items, prices and mode; it doesn't start scanning. Budget, gold reserve, key and history are shared.",
    ["Cerrando la operación anterior"]="Closing the previous operation",
    ["Cierra Perfiles antes de iniciar el escaneo."]="Close Profiles before starting to scan.",
    ["Cierra el editor de objetos o de preferencias antes de cambiar de perfil."]="Close the item or settings editor before switching profile.",
    ["Cierra las trazas antes de iniciar el escaneo."]="Close the traces before starting to scan.",
    ["Clic: abrir/cerrar. Arrastrar: mover alrededor del minimapa."]="Click: open/close. Drag: move around the minimap.",
    ["Compra"]="Buying",
    ["Compra bloqueada por presupuesto o reserva"]="Purchase blocked by budget or reserve",
    ["Compra enviada. Esperando confirmación de la subasta."]="Purchase sent. Waiting for the auction house to confirm.",
    ["Compra lista para confirmar"]="Purchase ready to confirm",
    ["Compra por lotes"]="Batch buying",
    ["Compra sin respuesta: revisa el inventario"]="Purchase unanswered: check your inventory",
    ["Comprando..."]="Buying...",
    ["Comprar bajadas bruscas de"]="Buy sharp drops of",
    ["Comprar bajadas bruscas: ACTIVADO. Se aplica al iniciar con F11."]="Buy sharp drops: ON. Applies when you start with F11.",
    ["Comprar bajadas bruscas: DESACTIVADO (solo se marca la columna SNIPER). Se aplica al iniciar con F11."]="Buy sharp drops: OFF (only the SNIPER column is marked). Applies when you start with F11.",
    ["Comprar con 1 pulsación: confirmar al recibir un precio válido"]="Buy with 1 press: confirm as soon as a valid price arrives",
    ["Compras, ventas y beneficio de tus snipes"]="Purchases, sales and profit of your snipes",
    ["Comprobando el precio y la disponibilidad con la subasta."]="Checking price and availability with the auction house.",
    ["Con pocos datos lee cada 15 s: en ~5 min de sniping se afina. Clic para usarlo."]="With little data it reads every 15 s: it sharpens after ~5 min of sniping. Click to use it.",
    ["Confirmacion invalida"]="Invalid confirmation",
    ["Confirmacion solicitada; esperando subasta"]="Confirmation requested; waiting for the auction house",
    ["Consulta detallada en curso"]="Detailed check in progress",
    ["Consultando el precio"]="Checking the price",
    ["Consultando precios de "]="Checking prices of ",
    ["Consultando..."]="Checking...",
    ["Consultar precios"]="Check prices",
    ["Cotizacion caducada o subasta cerrada"]="Quote expired or auction house closed",
    ["Cotizacion cancelada sin respuesta de cierre"]="Quote cancelled with no close answer",
    ["Cotizacion continua invalida"]="Invalid continuous quote",
    ["Cotizacion continua: pulsa para consultar precio"]="Continuous quote: press to check the price",
    ["Cotizacion sin respuesta"]="Quote unanswered",
    ["Cotizacion solicitada; esperando servidor"]="Quote requested; waiting for the server",
    ["Cotizaciones pendientes de verificar: "]="Quotes still to verify: ",
    ["Cotizaciones rechazadas: %d | fallos tras confirmar: %d (incluidos en FAIL)"]="Rejected quotes: %d | failures after confirming: %d (included in FAIL)",
    ["Cotización continua"]="Continuous quote",
    ["Cotización continua: pulsa sin parar"]="Continuous quote: keep pressing",
    ["Cotización directa desde el resumen"]="Direct quote from the summary",
    ["Cuero"]="Leather",
    ["Cámbialo cuando pases oro a otro personaje. Ejemplo: 150g 20s"]="Change it when you move gold to another character. Example: 150g 20s",
    ["DETENER  /  F11"]="STOP  /  F11",
    ["DETENIDO"]="STOPPED",
    ["Datos monetarios en cobres. Los eventos de AH y tiempos de cola pueden ser compartidos."]="Money data in copper. AH events and queue times may be shared.",
    ["Desactiva Supasensory antes de iniciar akzSNIPER."]="Disable Supasensory before starting akzSNIPER.",
    ["Deten el escaneo y termina cualquier compra antes de abrir perfiles."]="Stop scanning and finish any purchase before opening profiles.",
    ["Deten el escaneo y termina cualquier compra antes de usar perfiles."]="Stop scanning and finish any purchase before using profiles.",
    ["Deten el escaneo y termina la compra antes de cambiar el modo o sus objetos."]="Stop scanning and finish the purchase before changing the mode or its items.",
    ["Detenido"]="Stopped",
    ["Detenido por F11 / boton"]="Stopped by F11 / button",
    ["Detenido; esperando la compra ya enviada"]="Stopped; waiting for the purchase already sent",
    ["Detén el snipe (F11) para consultar precios."]="Stop sniping (F11) to check prices.",
    ["Detén el sniper (F11) antes de eliminar el historial."]="Stop the sniper (F11) before deleting the history.",
    ["Diciembre"]="December",
    ["Dom"]="Sun",
    ["DÓNDE (última lectura)"]="WHERE (last reading)",
    ["Día a día"]="Day by day",
    ["EN ESPERA"]="ON HOLD",
    ["EN RANGO"]="IN RANGE",
    ["ESPERANDO"]="WAITING",
    ["ESTADO"]="STATUS",
    ["EVENTOS GENERALES (sin compra atribuible; ultimos 12 en pantalla)"]="GENERAL EVENTS (no attributable purchase; last 12 shown)",
    ["Editar"]="Edit",
    ["El % de bajada brusca va de 5 a 90."]="The sharp drop % goes from 5 to 90.",
    ["El gasto suma la cotizacion aceptada de compras con toda la cantidad confirmada."]="Spend adds the accepted quote of purchases with their full quantity confirmed.",
    ["El lote cambio de precio; requiere lectura fresca"]="The batch changed price; needs a fresh reading",
    ["El modo ya tiene todos sus objetos. Quita uno para cambiarlo."]="The mode already has all its items. Remove one to change it.",
    ["El objeto "]="Item ",
    ["El oro cambio sin confirmar la compra: sesion detenida"]="Gold changed without a confirmed purchase: session stopped",
    ["El registro guardado conserva todos los eventos generales."]="The saved log keeps every general event.",
    ["Elige al menos un objeto prioritario con precio (Editar > Añadir prioridad)."]="Choose at least one priority item with a price (Edit > Add priority).",
    ["Elige tus objetos e inicia la búsqueda con F11."]="Choose your items and start searching with F11.",
    ["Eliminar"]="Delete",
    ["Eliminar historial"]="Delete history",
    ["En esta sesión"]="This session",
    ["Encantam."]="Enchant.",
    ["Enero"]="January",
    ["Error al pedir precio: "]="Error requesting price: ",
    ["Error al solicitar precio; revisa la subasta"]="Error requesting price; check the auction house",
    ["Error del icono: "]="Icon error: ",
    ["Escaneo pausado para compra."]="Scanning paused for a purchase.",
    ["Escribe el ID del objeto a añadir (ej. 14047 = Runecloth)."]="Type the ID of the item to add (e.g. 14047 = Runecloth).",
    ["Escribe primero el precio máximo de "]="First type the max price of ",
    ["Escribe un nombre de perfil valido."]="Type a valid profile name.",
    ["Ese nombre ya existe. Seleccionalo y pulsa Actualizar."]="That name already exists. Select it and press Update.",
    ["Esperando barrida"]="Waiting for sweep",
    ["Esperando cierre de la cotizacion pendiente"]="Waiting for the pending quote to close",
    ["Esperando detalle"]="Waiting for detail",
    ["Esperando el resultado de la compra"]="Waiting for the purchase result",
    ["Esperando siguiente barrida"]="Waiting for next sweep",
    ["Exito o recibo de cantidad observado"]="Success or quantity receipt seen",
    ["F11  Iniciar / detener      "]="F11  Start / stop      ",
    ["F11 está reservada para iniciar / parar."]="F11 is reserved for start / stop.",
    ["FAIL: %d | BUY: %d | pendientes: %d | desconocidas: %d | canceladas: %d"]="FAIL: %d | BUY: %d | pending: %d | unknown: %d | cancelled: %d",
    ["Fallo del servidor sin causa detallada"]="Server failure with no detailed cause",
    ["Fallos y resultados desconocidos"]="Failures and unknown results",
    ["Febrero"]="February",
    ["Fijar oro inicial"]="Set starting gold",
    ["Freno de emergencia"]="Emergency brake",
    ["GANANCIA ESTIMADA"]="ESTIMATED PROFIT",
    ["Ganado desde el inicio (línea)"]="Earned since start (line)",
    ["Gasto máximo por compra"]="Max spend per purchase",
    ["Gasto máximo por objeto en cada sesión:"]="Max spend per item each session:",
    ["Guarda combinaciones de objetos y recuperalas con un clic."]="Save item combinations and bring them back with one click.",
    ["Guarda o cierra el editor de objetos y preferencias antes de abrir perfiles."]="Save or close the item and settings editor before opening profiles.",
    ["Guardado. Reserva: "]="Saved. Reserve: ",
    ["Guardar"]="Save",
    ["Guardar actual"]="Save current",
    ["Guardar actual captura la configuracion actual de la ventana principal."]="Save current captures the current setup of the main window.",
    ["HOY"]="TODAY",
    ["Hace "]="",
    ["Hace %s min"]="%s min ago",
    ["Hace menos de 1 min"]="Less than 1 min ago",
    ["Hasta "]="Up to ",
    ["Historial"]="History",
    ["Historial reiniciado. Abre el buzón y la casa de subastas (con el sniper parado) para fijar el oro de partida."]="History reset. Open the mailbox and the auction house (with the sniper stopped) to set the starting gold.",
    ["Hoy"]="Today",
    ["ID del objeto"]="Item ID",
    ["ID no válido: escribe el número del objeto (ej. 2592)."]="Invalid ID: type the item number (e.g. 2592).",
    ["INICIAR  /  F11"]="START  /  F11",
    ["INVERTIDO"]="INVESTED",
    ["INVERTIDO · "]="INVESTED · ",
    ["Idioma: "]="Language: ",
    ["Incluir objeto"]="Include item",
    ["Intentos de hoy"]="Today's attempts",
    ["Intervalo del perfil no valido."]="Invalid profile interval.",
    ["Intervalo invalido"]="Invalid interval",
    ["Intervalo: "]="Interval: ",
    ["Jue"]="Thu",
    ["Julio"]="July",
    ["Junio"]="June",
    ["LISTO"]="READY",
    ["LOTE x"]="BATCH x",
    ["La compra vulneraria la reserva de oro"]="The purchase would break the gold reserve",
    ["La cotizacion anterior sigue activa"]="The previous quote is still active",
    ["La lista necesita al menos 1 objeto."]="The list needs at least 1 item.",
    ["La subasta no respondió a tiempo. Prueba otra vez en unos segundos."]="The auction house didn't answer in time. Try again in a few seconds.",
    ["Las pulsaciones se agrupan; Confirm indica llamadas reales a la API."]="Presses are grouped; Confirm shows real API calls.",
    ["Liberando cotizacion anterior"]="Releasing previous quote",
    ["Limites monetarios invalidos"]="Invalid money limits",
    ["Lista de objetos no valida."]="Invalid item list.",
    ["Lista llena (máximo "]="List full (max ",
    ["Listo para buscar"]="Ready to search",
    ["Lote %s %s: comprado a %s/ud"]="Batch %s %s: bought at %s/unit",
    ["Lote %s %s: mas caro (media %s), cancelado; vuelve a x1"]="Batch %s %s: dearer (average %s), cancelled; back to x1",
    ["Lote %s %s: perdido, otro llego antes; vuelve a x1"]="Batch %s %s: lost, someone got there first; back to x1",
    ["Lote verificado; pulsa para cotizar"]="Batch verified; press to quote",
    ["Lotes al ganar: x1, luego x"]="Batches when winning: x1, then x",
    ["Lotes con detalle. "]="Batches with detail. ",
    ["Lun"]="Mon",
    ["MARCADO"]="TICKED",
    ["MODO %d OBJETOS | ofertas primero; sin ofertas, detalle por turnos | %ss"]="MODE %d ITEMS | listings first; no listings, detail in turns | %ss",
    ["Mar"]="Tue",
    ["Marca al menos 1 objeto."]="Tick at least 1 item.",
    ["Marca hasta "]="Tick up to ",
    ["Marca los objetos y su precio máximo; con «Añadir prioridad» eliges tu orden (hasta 6). Pulsa Aceptar."]="Tick the items and their max price; \"Add priority\" sets your order (up to 6). Press OK.",
    ["Marzo"]="March",
    ["Mayo"]="May",
    ["Mi lista"]="My list",
    ["Minería"]="Mining",
    ["Mié"]="Wed",
    ["Modo "]="Mode ",
    ["Modo 12 objetos / 1 prioridad"]="Mode 12 items / 1 priority",
    ["Modo 12: una prioridad. Modos 1-6: ofertas dentro de rango primero; sin ofertas, revision por turnos."]="Mode 12: one priority. Modes 1-6: in-range listings first; no listings, checked in turns.",
    ["Modo competitivo invalido"]="Invalid competitive mode",
    ["Modo competitivo: aprovechar la disponibilidad de subastas"]="Competitive mode: use the auction house availability",
    ["Modo de objetos invalido"]="Invalid item mode",
    ["Modo de perfil no valido."]="Invalid profile mode.",
    ["Mostrar el icono en el minimapa"]="Show the minimap icon",
    ["Motor "]="Engine ",
    ["MÁX"]="MAX",
    ["MÁXIMO / UNIDAD"]="MAX / UNIT",
    ["MÍN. GANANCIA"]="MIN. PROFIT",
    ["Máximo "]="Max ",
    ["Máximo automático"]="Auto max",
    ["Máximo automático: ACTIVADO. Cada objeto compra hasta su máximo sugerido y se ajusta con cada lectura."]="Auto max: ON. Each item buys up to its suggested max and adjusts with every reading.",
    ["Máximo automático: DESACTIVADO. Vuelven tus máximos escritos."]="Auto max: OFF. Your typed maxes are back.",
    ["Máximo sugerido / automático: precio normal - 5 % - margen de"]="Suggested / auto max: normal price - 5 % - margin of",
    ["Máximo sugerido: "]="Suggested max: ",
    ["NO INCLUIDO"]="NOT INCLUDED",
    ["NOMBRE DEL PERFIL"]="PROFILE NAME",
    ["No faltaba ningún objeto: tu lista ya tiene todos los que has usado."]="No item was missing: your list already has every one you have used.",
    ["No hay compras en este filtro."]="No purchases in this filter.",
    ["No hay entradas en esta seccion."]="No entries in this section.",
    ["No se pudo cancelar la cotizacion"]="Could not cancel the quote",
    ["No se pudo consultar: "]="Could not check: ",
    ["No uses los botones principales del ratón; elige una tecla o BUTTON4/BUTTON5."]="Don't use the main mouse buttons; choose a key or BUTTON4/BUTTON5.",
    ["No vigilas ningún objeto: pulsa Editar y marca alguno."]="You aren't watching any item: press Edit and tick some.",
    ["No válido: 1-200 unidades, gasto positivo (10g, 50s, 2s21c), reserva y tecla válidas."]="Invalid: 1-200 units, positive spend (10g, 50s, 2s21c), valid reserve and key.",
    ["Nombre: 1-48 caracteres, sin saltos de linea ni |."]="Name: 1-48 characters, no line breaks or |.",
    ["Noviembre"]="November",
    ["OBJETO"]="ITEM",
    ["OBJETOS A VIGILAR"]="ITEMS TO WATCH",
    ["OFERTA"]="LISTING",
    ["ORO CON EL QUE EMPIEZAS"]="GOLD YOU START WITH",
    ["ORO DISPONIBLE"]="AVAILABLE GOLD",
    ["ORO GASTADO"]="GOLD SPENT",
    ["Objeto invalido o desactivado"]="Invalid or disabled item",
    ["Objeto seleccionado no disponible: ItemID "]="Selected item not available: ItemID ",
    ["Objetos:"]="Items:",
    ["Octubre"]="October",
    ["Oferta detectada"]="Listing found",
    ["Ojo: "]="Note: ",
    ["Opciones"]="Options",
    ["Oro actual "]="Current gold ",
    ["Oro ahora (personaje + correo + subastas, sin el 5 %): "]="Gold now (character + mail + auctions, minus 5 %): ",
    ["Oro inicial"]="Starting gold",
    ["Oro inicial: "]="Starting gold: ",
    ["Oro mínimo a conservar (reserva)"]="Minimum gold to keep (reserve)",
    ["Otra operacion de subasta modifico la cotizacion: "]="Another auction operation changed the quote: ",
    ["Otra operacion modifico el precio; cierra la subasta para restablecer"]="Another operation changed the price; close the auction house to reset",
    ["Otros"]="Other",
    ["PERFIL ACTIVO"]="ACTIVE PROFILE",
    ["PERFILES"]="PROFILES",
    ["PERFILES GUARDADOS"]="SAVED PROFILES",
    ["POR VENDER"]="UNSOLD",
    ["PRECIO ACTUAL"]="CURRENT PRICE",
    ["Pagina "]="Page ",
    ["Para el snipe (F11) para cambiar de perfil."]="Stop sniping (F11) to switch profile.",
    ["Para el snipe (F11) para cambiar objetos."]="Stop sniping (F11) to change items.",
    ["Para el snipe (F11) para recuperar objetos."]="Stop sniping (F11) to recover items.",
    ["Parte del lote ya no esta; requiere lectura fresca"]="Part of the batch is gone; needs a fresh reading",
    ["Perfil cargado. Pulsa START cuando quieras iniciar el escaneo."]="Profile loaded. Press START when you want to begin scanning.",
    ["Perfil eliminado."]="Profile deleted.",
    ["Perfil guardado: "]="Profile saved: ",
    ["Perfil incompleto o no compatible."]="Incomplete or incompatible profile.",
    ["Perfil no compatible: "]="Incompatible profile: ",
    ["Perfil: "]="Profile: ",
    ["Perfiles"]="Profiles",
    ["Plantas"]="Herbs",
    ["Posible snipe: -"]="Possible snipe: -",
    ["Precio actual - 5 % de comisión - "]="Current price - 5 % AH cut - ",
    ["Precio actual: "]="Current price: ",
    ["Precio actual: el menor entre el de los últimos 2 minutos y el de la última hora (sin gangas). Baja\nrápido y sube despacio; todo se calcula con él: máximo automático, bajadas, % y ganancia.\n\nBajadas bruscas: compran por encima de cualquier máximo cuando el precio cae el % indicado bajo el precio\nactual (nunca por encima de precio actual x 0,95). Todo se guarda al momento."]="Current price: the lower of the last 2 minutes and the last hour (no bargains). It falls\nfast and rises slowly; everything is worked out from it: auto max, drops, % and profit.\n\nSharp drops: buy above any max when the price falls the given % below the current\nprice (never above current price x 0.95). Everything saves instantly.",
    ["Precio de mercado - 5 % - lo pagado"]="Market price - 5 % - amount paid",
    ["Precio del servidor invalido"]="Invalid server price",
    ["Precio del servidor supera el maximo por objeto"]="Server price is above the item max",
    ["Precio dentro del maximo"]="Price within the max",
    ["Precio no válido. Ejemplos: 2s55c, 3s, 80c (máximo 10g)."]="Invalid price. Examples: 2s55c, 3s, 80c (max 10g).",
    ["Precio normal ~"]="Normal price ~",
    ["Precio total supera el presupuesto"]="Total price is above the budget",
    ["Precio unitario y total incoherentes"]="Unit and total price do not match",
    ["Precio valido; pulsa de nuevo para confirmar"]="Valid price; press again to confirm",
    ["Precios actualizados: "]="Prices updated: ",
    ["Precios y bajadas"]="Prices and drops",
    ["Preparando siguiente barrida"]="Preparing next sweep",
    ["Probar"]="Test",
    ["Pulsa "]="Press ",
    ["Pulsa Consultar precios o snipea un rato para tener datos."]="Press Check prices or snipe for a while to get data.",
    ["Pulsa una vez para comprar si el precio cumple los limites"]="Press once to buy if the price meets the limits",
    ["Quitado: "]="Removed: ",
    ["Quitar objeto"]="Remove item",
    ["Quitar prioridad"]="Remove priority",
    ["REVISAR"]="REVIEW",
    ["Recarga o salida con compra pendiente"]="Reload or logout with a pending purchase",
    ["Recuperados "]="Recovered ",
    ["Recuperando consulta de subasta"]="Recovering auction house query",
    ["Reserva"]="Reserve",
    ["Reserva de oro alcanzada"]="Gold reserve reached",
    ["Reserva protegida: "]="Protected reserve: ",
    ["Resetear items"]="Reset items",
    ["Resuelve la operacion pendiente antes de iniciar"]="Resolve the pending operation before starting",
    ["Resultado desconocido: "]="Unknown result: ",
    ["Revisa: el oro cambio sin confirmar la compra; no se reanuda"]="Check: gold changed without a confirmed purchase; not resuming",
    ["Revisando "]="Checking ",
    ["SELECCIONADO"]="SELECTED",
    ["SESION "]="SESSION ",
    ["SIN MARCAR"]="UNTICKED",
    ["SIN PRECIO"]="NO PRICE",
    ["SOBRE TU MÁXIMO"]="ABOVE YOUR MAX",
    ["Saldo protegido por la reserva de oro"]="Balance protected by the gold reserve",
    ["Se guarda entre sesiones. Rueda del ratón para desplazarte."]="Kept between sessions. Mouse wheel to scroll.",
    ["Se importan las entradas antiguas disponibles; no se recuperan registros ya eliminados."]="Available old entries are imported; already deleted records are not recovered.",
    ["Seleccion del perfil no valida."]="Invalid profile selection.",
    ["Seleccion incompleta"]="Incomplete selection",
    ["Selecciona %d objetos para este modo: tienes %d."]="Select %d items for this mode: you have %d.",
    ["Selecciona el perfil que quieres actualizar. Para otro nombre usa Guardar actual."]="Select the profile to update. For another name use Save current.",
    ["Selecciona un perfil guardado."]="Select a saved profile.",
    ["Septiembre"]="September",
    ["Sesion "]="Session ",
    ["Sesión detenida para revisión"]="Session stopped for review",
    ["Si el lote sale caro, probar la mitad hasta"]="If the batch comes out dear, try half up to",
    ["Sin objetos activos. Pulsa Editar para marcarlos y ponerles precio."]="No active items. Press Edit to tick them and price them.",
    ["Sin objetos validos"]="No valid items",
    ["Sin pendientes"]="Nothing pending",
    ["Sin perfil"]="No profile",
    ["Sin perfiles: configura la lista y pulsa Perfiles > Guardar actual. Luego carga cada perfil con un clic aquí."]="No profiles: set up the list and press Profiles > Save current. Then load each profile with one click here.",
    ["Sin precio normal todavía"]="No normal price yet",
    ["Sin respuesta de cotizacion; se detiene para evitar mezclar respuestas tardias"]="No quote answer; stopping to avoid mixing late answers",
    ["Sin respuesta del servidor: comprobando tu oro antes de seguir"]="No server answer: checking your gold before continuing",
    ["Sin respuesta y sin cobro en 21 s: no se compro nada"]="No answer and no charge in 21 s: nothing was bought",
    ["Sin resultado del servidor en 6 segundos"]="No server result in 6 seconds",
    ["Sin resultado tras detener"]="No result after stopping",
    ["Solo tus objetos activos. Las filas se iluminan cuando el precio está dentro de tu máximo."]="Only your active items. Rows light up when the price is within your max.",
    ["Sonido, icono, idioma"]="Sound, icon, language",
    ["Sonidos e icono"]="Sounds and icon",
    ["Sáb"]="Sat",
    ["TODO"]="ALL",
    ["TODOS | primero: "]="ALL | first: ",
    ["TOPE POR OBJETO: "]="CAP PER ITEM: ",
    ["Tecla de compra (SPACE, F, BUTTON4...)"]="Buy key (SPACE, F, BUTTON4...)",
    ["Tecla de compra: SPACE. Guardado."]="Buy key: SPACE. Saved.",
    ["Tecla por defecto (SPACE)"]="Default key (SPACE)",
    ["Telas"]="Cloth",
    ["Todavia no has seleccionado un perfil.\n\nConfigura tus objetos en la ventana principal, escribe un nombre y pulsa Guardar actual.\n\nEjemplo: modo 5 con cinco telas, guardado como TELAS."]="You haven't selected a profile yet.\n\nSet up your items in the main window, type a name and press Save current.\n\nExample: mode 5 with five cloths, saved as CLOTH.",
    ["Todavia no hay compras registradas."]="No purchases recorded yet.",
    ["Todavia no hay trazas de compra."]="No purchase traces yet.",
    ["Todavía no hay días con compras o ventas."]="No days with purchases or sales yet.",
    ["Todo"]="All",
    ["Todos"]="All",
    ["Todos los intentos"]="All attempts",
    ["Tu máximo escrito se guarda: vuelve al desmarcar y se usa en objetos sin datos de precio."]="Your typed max is kept: it comes back when unticked and is used for items without price data.",
    ["Tus objetos activos. Para cambiar objetos o precios, detén con F11 y pulsa Editar."]="Your active items. To change items or prices, stop with F11 and press Edit.",
    ["Tus objetos activos. Pulsa Editar para cambiar objetos o precios."]="Your active items. Press Edit to change items or prices.",
    ["Unidades máximas por compra"]="Max units per purchase",
    ["Usar oro actual"]="Use current gold",
    ["VENDIDAS"]="SOLD",
    ["VENDIDO"]="SOLD",
    ["VENDIDO · "]="SOLD · ",
    ["VISTO "]="SEEN ",
    ["Validando precio; confirmacion inmediata si cumple tus limites."]="Validating price; instant confirmation if it meets your limits.",
    ["Vendido "]="Sold ",
    ["Ventana cerrada"]="Window closed",
    ["Via rapida: una unidad; pulsa para cotizar"]="Fast lane: one unit; press to quote",
    ["Vie"]="Fri",
    ["Volumen"]="Volume",
    ["Vía rápida (1-6 objetos): cotizar 1 unidad desde el resumen"]="Fast lane (1-6 items): quote 1 unit from the summary",
    ["Vía rápida / 1 unidad"]="Fast lane / 1 unit",
    ["Vía rápida: 1 unidad. "]="Fast lane: 1 unit. ",
    ["Vía rápida: una unidad; desmárcala para lotes con el máximo configurado.  Una pulsación: confirma al recibir un precio válido.\nCompetitivo: busca al ritmo que permite la subasta.  Lotes: se paran en las unidades y el gasto máximos.\nGuardar aplica los campos de arriba; el resto se guarda al momento. F11 inicia / para."]="Fast lane: one unit; untick it for batches up to the set max.  One press: confirms as soon as a valid price arrives.\nCompetitive: searches as fast as the auction house allows.  Batches: stop at the max units and spend.\nSave applies the fields above; the rest saves instantly. F11 starts / stops.",
    ["Ya esta iniciado"]="Already started",
    ["Ya tienes 6 prioridades. Quita una para añadir otra."]="You already have 6 priorities. Remove one to add another.",
    ["[gráfica de oro: "]="[gold chart: ",
    ["a mano"]="by hand",
    ["ahora "]="now ",
    ["akz|cfffff468SNIPER|r  /  Historial"]="akz|cfffff468SNIPER|r  /  History",
    ["akz|cfffff468SNIPER|r  /  Perfiles"]="akz|cfffff468SNIPER|r  /  Profiles",
    ["automático (el del juego)"]="automatic (the game's)",
    ["aún sin ventas"]="no sales yet",
    ["banco"]="bank",
    ["bolsas"]="bags",
    ["bolsas y banco"]="bags and bank",
    ["cobrado "]="collected ",
    ["compra con akzSNIPER"]="buys with akzSNIPER",
    ["compradas "]="bought ",
    ["correo"]="mail",
    ["costaron "]="cost ",
    ["cotización"]="quote",
    ["cotización continua: cada pulsación consulta precio"]="continuous quote: each press checks the price",
    ["dentro de tu máximo"]="within your max",
    ["lotes verificados"]="verified batches",
    ["ninguno"]="none",
    ["objeto "]="item ",
    ["pendiente / sin compra confirmada"]="pending / no confirmed purchase",
    ["personaje comprador: |cfffff468"]="buyer character: |cfffff468",
    ["por día"]="per day",
    ["por encima de tu máximo ("]="above your max (",
    ["por hora"]="per hour",
    ["por mes"]="per month",
    ["punto de partida fijado. Oro total "]="starting point set. Total gold ",
    ["sin verificar"]="unverified",
    ["subasta"]="AH",
    ["todo cobrado"]="all collected",
    ["veces (desactivado)"]="times (off)",
    ["veces, nunca bajo x2:  "]="times, never below x2:  ",
    ["vendidas sin cobrar"]="sold, not collected",
    ["ventana abierta (objetos/ajustes/historial)"]="window open (items/settings/history)",
    ["vía rápida de 1 unidad"]="1-unit fast lane",
    ["y cada lote siguiente x"]="and each next batch x",
    ["|cff6b7783Sug.: sin precio aún|r"]="|cff6b7783Sug.: no price yet|r",
    ["|cff6b7783escribe un precio|r"]="|cff6b7783type a price|r",
    ["|cff73e6800 (cuadra)|r"]="|cff73e6800 (matches)|r",
    ["|cff73e680todo vendido|r"]="|cff73e680all sold|r",
    ["|cff8b96a5     todo tu oro: personaje + correo + subastas (sin el 5 %). Incluye lo farmeado y lo que pases entre personajes; si pasas oro, cambia el oro inicial.|r"]="|cff8b96a5     all your gold: character + mail + auctions (minus 5 %). Includes farmed gold and what you move between characters; if you move gold, change the starting gold.|r",
    ["|cff8b96a5BENEFICIO de un día = lo que han dado las unidades compradas ese día al venderse (sin el 5 %) − lo que costaron − lo que enviaste a otros personajes (su coste) − depósitos que no han vuelto. Lo que no se ha vendido no suma nada hasta que se vende.|r"]="|cff8b96a5PROFIT of a day = what the units bought that day earned when sold (minus 5 %) − what they cost − what you mailed to other characters (its cost) − deposits not returned. Unsold items add nothing until they sell.|r",
    ["|cff8b96a5Solo cuenta el personaje comprador: cada venta suya de un objeto comprado con akzSNIPER sale de las compras más antiguas. CUADRE = lo que dicen las compras frente a lo que tiene de verdad (bolsas, banco, correo y subasta).|r"]="|cff8b96a5Only the buyer character counts: each of its sales of an item bought with akzSNIPER comes out of the oldest purchases. CHECK = what the purchases say versus what it really has (bags, bank, mail and AH).|r",
    ["|cffff6673FRENO DE EMERGENCIA|r: desde F11 han salido "]="|cffff6673EMERGENCY BRAKE|r: since F11 you have lost ",
    ["|cffff6673faltan "]="|cffff6673missing ",
    ["|cffff6673¿Seguro? Pulsa otra vez|r"]="|cffff6673Sure? Press again|r",
    ["|cffffca80DATOS PENDIENTES|r"]="|cffffca80PENDING DATA|r",
    ["|cfffff468BENEFICIO DÍA A DÍA|r   |cff8b96a5"]="|cfffff468PROFIT DAY BY DAY|r   |cff8b96a5",
    ["|cfffff468CUADRE DE ORO|r   |cff8b96a5última sesión de "]="|cfffff468GOLD CHECK|r   |cff8b96a5last session of ",
    ["|cfffff468DÍAS|r   |cff8b96a5pulsa un día para ver qué compraste y vendiste|r"]="|cfffff468DAYS|r   |cff8b96a5click a day to see what you bought and sold|r",
    ["|cfffff468INTENTOS DE HOY|r   |cff8b96a5(se vacía solo cada día)|r"]="|cfffff468TODAY'S ATTEMPTS|r   |cff8b96a5(empties itself every day)|r",
    ["|cfffff468MESES|r   |cff8b96a5pulsa uno para ver qué compraste y vendiste|r"]="|cfffff468MONTHS|r   |cff8b96a5click one to see what you bought and sold|r",
    ["|cfffff468ORO|r   ahora "]="|cfffff468GOLD|r   now ",
    ["|cfffff468ORO|r   |cff8b96a5el oro inicial es de "]="|cfffff468GOLD|r   |cff8b96a5the starting gold is from ",
    ["|cfffff468POR VENDER|r   |cff8b96a5lo comprado con akzSNIPER que aún no se ha vendido ni enviado (no se valora: cuenta al venderse)|r"]="|cfffff468UNSOLD|r   |cff8b96a5what was bought with akzSNIPER and not yet sold or mailed (not valued: it counts when sold)|r",
    ["|cfffff468RESUMEN POR OBJETO|r"]="|cfffff468SUMMARY PER ITEM|r",
    ["ÚLTIMOS 30 DÍAS"]="LAST 30 DAYS",
    ["ÚLTIMOS 7 DÍAS"]="LAST 7 DAYS",
}
