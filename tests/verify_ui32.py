"""3.2.0: restart after STOP with a late quote, inline maximum, quick profiles, lot size tag."""
from verify_poll import POLL


def restart_after_stop(host):
    h = host(POLL)
    h.execute('''
        akzSNIPERF11Button.scripts.OnClick()
        Press();assert(QUOTED==1)
        akzSNIPERF11Button.scripts.OnClick();assert(not AKZ_V2.running)
        -- the answer arrives after STOP and opens a quote in the client
        local c=CANCELLED;NATIVE_DURATION=30
        Fire("COMMODITY_PRICE_UPDATED",50,50);Advance(0)
        assert(CONFIRMED==0 and CANCELLED>c,"late quote after STOP released, never confirmed")
        NATIVE_DURATION=30 -- still open for whatever reason
        akzSNIPERF11Button.scripts.OnClick()
        assert(AKZ_V2.running,"F11 starts again without /reload")
        Stop()
    ''')
    print('PASS: F11 restart works after STOP even with a late open quote')


def inline_max(host):
    h = host(POLL)
    h.execute('''
        local F=akzSNIPERCandidateDashboard
        local box=akzSNIPERMaxEdit1
        assert(box,"inline editor exists")
        local id=AKZ_V2 and nil
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        local first=AKZ_V2.config.ids[1]
        -- find the row index of the first scanned object
        local idx
        for i,it in ipairs(AKZ_SCAN.DefaultItems()) do if it.id==first then idx=i end end
        assert(idx,"row of first object")
        local b=_G["akzSNIPERMaxEdit"..idx]
        F._akzOnMaxEdit(idx,"80c",b,false)
        assert(AKZ_V2.config.targets[first].max==80,"running session uses the new maximum")
        Press();Fire("COMMODITY_PRICE_UPDATED",90,90);Advance(0)
        assert(CONFIRMED==0,"90 > new maximum 80: not bought")
        F._akzOnMaxEdit(idx,"basura",b,false)
        assert(AKZ_V2.config.targets[first].max==80 and b:GetText()=="80c","invalid text reverts")
        F._akzOnMaxEdit(idx,"0",b,false)
        assert(AKZ_V2.config.targets[first].max==80,"0 is not accepted inline")
        F._akzOnMaxEdit(idx,"1s",b,true)
        assert(AKZ_V2.config.targets[first].max==80,"Escape cancels")
        Stop()
    ''')
    print('PASS: inline maximum saves on focus loss, applies to a running session, rejects bad input')


def quick_profiles(host):
    h = host(POLL)
    h.execute('''
        local F=akzSNIPERCandidateDashboard
        local function profile(name,ids,max)
            local t={}
            for i,it in ipairs(AKZ_SCAN.DefaultItems()) do t[i]={id=it.id,max=max,enabled=true} end
            return {version=1,name=name,scanItemLimit=#ids,scanItemIDs=ids,widePriorityItemID=ids[1],cycleInterval=1,targets=t}
        end
        akzSNIPERDB.profiles={telas={},cuero={}}
        akzSNIPERDB.profiles.telas=profile("telas",{2592,4306},140)
        akzSNIPERDB.profiles.cuero=profile("cuero",{4338,2592},90)
        Advance(.1);F._akzOnProfileQuick("cuero");Advance(.1)
        assert(akzSNIPERDB.activeProfileKey=="cuero" and akzSNIPERDB.scanItemIDs[1]==4338,"one click loads the profile")
        assert(akzSNIPERQuickProfile1:IsShown() and akzSNIPERQuickProfile2:IsShown() and not akzSNIPERQuickProfile3:IsShown())
        assert(akzSNIPERQuickProfile1:GetText()=="cuero" and akzSNIPERQuickProfile2:GetText()=="telas")
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        local has={};for _,id in ipairs(AKZ_V2.config.ids) do has[id]=true end
        local cat=akzSNIPERDB.catalog[4338]
        local inProfile;for _,r in ipairs(akzSNIPERDB.profiles.cuero.targets) do if r.id==4338 then inProfile=r.max end end
        assert(AKZ_V2.running and #AKZ_V2.config.ids==2 and has[4338] and has[2592] and AKZ_V2.config.targets[4338].max==cat and inProfile==cat,
            "1.0.5: the object's own price wins over the profile's and the profile is aligned")
        F._akzOnProfileQuick("telas")
        assert(akzSNIPERDB.activeProfileKey=="cuero","no profile change while running")
        assert(not akzSNIPERQuickProfile1:IsEnabled(),"buttons disabled while running")
        -- inline maximum also updates the active profile
        local idx
        for i,it in ipairs(AKZ_SCAN.DefaultItems()) do if it.id==4338 then idx=i end end
        F._akzOnMaxEdit(idx,"75c",_G["akzSNIPERMaxEdit"..idx],false)
        local saved,other
        for _,r in ipairs(akzSNIPERDB.profiles.cuero.targets) do if r.id==4338 then saved=r.max end end
        for _,r in ipairs(akzSNIPERDB.profiles.telas.targets) do if r.id==4338 then other=r.max end end
        assert(saved==75 and other==75 and akzSNIPERDB.catalog[4338]==75,"one price per object: every profile gets it")
        Stop();Advance(.1)
        F._akzOnProfileQuick("telas");assert(akzSNIPERDB.activeProfileKey=="telas")
    ''')
    print('PASS: quick profiles load with one click while stopped; locked while running; one price per object shared by all profiles')


def lot_tag(host):
    h = host(POLL)
    h.execute('''
        local F=akzSNIPERCandidateDashboard
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        local function nameOf(id) for i,it in ipairs(AKZ_SCAN.DefaultItems()) do if it.id==id then return F._akzRows[i].name:GetText() end end end
        assert(nameOf(2592):find("x1"),"base size x1 next to the name")
        Press();Fire("COMMODITY_PRICE_UPDATED",50,50);Fire("COMMODITY_PURCHASE_SUCCEEDED");Advance(.1)
        assert(nameOf(2592):find("x4"),"x4 after a won unit")
        Press();Fire("COMMODITY_PRICE_UPDATED",50,200);Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,4);Advance(.1)
        assert(nameOf(2592):find("x8"),"x8 after a won lot of 4")
        local m=GetMoney();GetMoney=function() return m-250 end;Fire("PLAYER_MONEY")
        GetMoney=function() return m-200 end;Fire("PLAYER_MONEY") -- gold coming in is not spending
        Press();Advance(.1)
        assert(F._akzVisual.spent:GetText()==AKZ_UI.CoinMoney(250),"spent = what left your gold: "..tostring(F._akzVisual.spent:GetText()))
        local chat=table.concat(MESSAGES," | ")
        assert(not chat:find("Lote "),"no per-step chat lines")
        assert(chat:find("|cffffffff[|r|cfffff468akzSNIPER|r|cffffffff]:|r Sniped ",1,true) and chat:find("|cff4aa3ffx4|r |cff9aa3adfor|r ",1,true) and chat:find("a piece!",1,true),
            "chat: [akzSNIPER]: Sniped <item> x4 <price> a piece! -> "..chat)
        Stop()
    ''')
    print('PASS: lot size shown in blue next to the name (x1, x4, x8); no per-step chat lines; ORO GASTADO = gold that left your wallet')


def edit_mode(host):
    h = host(POLL)
    h.execute(r'''
        local F=akzSNIPERCandidateDashboard
        local T=akzSNIPERSelectionToggle
        local items=AKZ_SCAN.DefaultItems()
        local function idx(id) for i,it in ipairs(items) do if it.id==id then return i end end end
        local function row(id) return F._akzRows[idx(id)] end
        local function click(id,state) local c=row(id).check;c:SetChecked(state);c.scripts.OnClick(c) end
        Advance(.1)
        assert(T:GetText()=="Editar","Editar button")
        assert(not akzSNIPERMaxEdit1:IsShown(),"no price field outside Editar")
        local before=akzSNIPERDB.scanItemLimit
        AKZ_SCAN.SetScanMode(akzSNIPERDB,2);akzSNIPERDB.scanItemIDs={2592,4306}
        T.scripts.OnClick(T);Advance(.1)
        assert(T:GetText()=="Aceptar" and F._akzEditSelection,"edit mode")
        local ed=0;for i,row in ipairs(F._akzRows) do if row.check:IsShown() and row.maxEdit:IsShown() then ed=ed+1 end end
        assert(ed==12,"12 editable rows on screen")
        assert(row(2592).check:GetChecked() and row(4306).check:GetChecked() and not row(4338).check:GetChecked())
        -- third check refused in a 2-object mode
        click(4338,true)
        assert(not row(4338).check:GetChecked() and #akzSNIPERDB.scanItemIDs==2,"max checks = mode count")
        -- uncheck one, check another
        click(4306,false);click(4338,true)
        assert(#akzSNIPERDB.scanItemIDs==2 and akzSNIPERDB.scanItemIDs[2]==4338)
        -- price edit inside Editar
        F._akzOnMaxEdit(idx(4338),"95c",row(4338).maxEdit,false)
        -- uncheck one more and accept: mode shrinks to 1
        click(2592,false)
        T.scripts.OnClick(T);Advance(.1)
        assert(not F._akzEditSelection and T:GetText()=="Editar","Aceptar closes the editor")
        assert(akzSNIPERDB.scanItemLimit==1 and akzSNIPERDB.scanItemIDs[1]==4338,"only the checked object stays")
        assert(row(4338).limit:IsShown() and not row(4338).maxEdit:IsShown() and not row(2592).name:IsShown())
        -- nothing checked: Aceptar refuses
        T.scripts.OnClick(T);click(4338,false);T.scripts.OnClick(T)
        assert(F._akzEditSelection,"needs at least one")
        click(4338,true);T.scripts.OnClick(T);assert(not F._akzEditSelection)
        -- mode 12: a check turns the object on or off
        AKZ_SCAN.SetScanMode(akzSNIPERDB,12);Advance(.1)
        T.scripts.OnClick(T);Advance(.1)
        assert(row(4338).check:GetChecked(),"enabled objects checked in mode 12")
        click(4338,false)
        local en
        for _,r in ipairs(akzSNIPERDB.targets) do if r.id==4338 then en=r.enabled end end
        assert(en==false,"unchecked in mode 12 = disabled")
        click(4338,true)
        for _,r in ipairs(akzSNIPERDB.targets) do if r.id==4338 then en=r.enabled end end
        assert(en==true)
        T.scripts.OnClick(T);assert(not F._akzEditSelection)
        -- locked while running
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        T.scripts.OnClick(T);Advance(.1)
        assert(not F._akzEditSelection and not T:IsEnabled(),"Editar locked while running")
        Stop()
    ''')
    print('PASS: Editar: checks (max = mode), price fields only while editing, Aceptar keeps only the checked objects')


def id_edit(host):
    h = host(POLL)
    h.execute(r'''
        local F=akzSNIPERCandidateDashboard
        local T=akzSNIPERSelectionToggle
        Advance(.1)
        assert(F._akzVisual and akzSNIPERCandidateDashboard._priorityModeButtons[7]._scanLimit==12
            and akzSNIPERCandidateDashboard._priorityModeButtons[1]._scanLimit==1,"12 after 6")
        AKZ_SCAN.SetScanMode(akzSNIPERDB,2);akzSNIPERDB.scanItemIDs={2592,4306}
        T.scripts.OnClick(T);Advance(.1)
        local iv
        for i,row in ipairs(F._akzRows) do if row._akzVisible and row._akzLayoutSlot=="1e" then iv=i end end
        local r1=F._akzRows[iv]
        local id1=akzSNIPERDB.targets[iv].id
        assert(r1.idEdit:IsShown() and not r1.name:IsShown() and r1.idEdit:GetText()==tostring(id1),"ID field instead of the name")
        -- duplicate refused
        local id2=akzSNIPERDB.targets[iv==1 and 2 or 1].id
        F._akzOnIdEdit(iv,tostring(id2),r1.idEdit,false)
        assert(r1.idEdit:GetText()==tostring(id1),"duplicate refused")
        -- new object in row 1, keeps price and place in the selection
        F._akzOnIdEdit(iv,"8831",r1.idEdit,false)
        local found
        for _,r in ipairs(akzSNIPERDB.targets) do if r.id==8831 then found=r end end
        assert(found and akzSNIPERDB.targets[iv].id==8831,"saved in its row")
        local inSel=false
        for _,v in ipairs(akzSNIPERDB.scanItemIDs) do if v==8831 then inSel=true end end
        assert(inSel==(id1==2592 or id1==4306),"selection follows the row")
        T.scripts.OnClick(T);Advance(.1)
        assert(not r1.idEdit:IsShown(),"ID field hidden after Aceptar")
        -- status line + start sound
        local played;PlaySoundFile=function(f,ch) played=f;return true end
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        assert(played==569423,"rogue Stealth sound (569423) on F11: "..tostring(played))
        assert(not F._cycleTimingText:IsShown() or (F._cycleTimingText:GetText() or "")=="","no Barrida en curso line")
        local txt=F._akzDashboard.selected:GetText()
        assert(txt:find("^Sniping") or txt=="Comprando...","steady status: "..tostring(txt))
        Stop()
    ''')
    print('PASS: Editar: ItemID field replaces the object in the row; duplicates refused; mode 12 after 6; steady status line')


def long_list(host):
    # a saved list of 15 objects loads as is (lists are no longer fixed at 12)
    t = ','.join('{id=%d,max=%d,enabled=true}' % (i, 100) for i in
                 [2592,4306,4338,14047,2589,2996,2997,4305,4339,14048,2770,2771,2775,2772,3858])
    h = host('akzSNIPERDB={scanItemLimit=12,scanItemIDs={},widePriorityItemID=2592,fastSummaryBuy=false,autoConfirmQuote=true,'
             'competitiveScan=true,quotePoll=true,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200,targets={%s}}' % t)
    h.execute(r'''
        local F=akzSNIPERCandidateDashboard
        local T=akzSNIPERSelectionToggle
        Advance(.1)
        assert(#akzSNIPERDB.targets==15,"15 kept")
        local shown=0
        for i=1,15 do if F._akzRows[i].name:IsShown() then shown=shown+1 end end
        assert(shown==12 and akzSNIPERListScroll:IsShown(),"12 rows on screen + scroll bar, got "..shown)
        -- 1.0.3 normal view: TOP first (by rank), then category, A-Z
        do
            local catIndex={};for n,c in ipairs(AKZ_SCAN.CATEGORIES) do catIndex[c.key]=n end
            local items=F._akzLastData.items
            local function key(i) local id=items[i].id;local r=AKZ_SCAN.TopRank(id)
                return {r and 0 or 1,r or catIndex[AKZ_SCAN.CategoryOf(id) or ""] or 7,tostring(items[i].name):lower(),i} end
            local ord={};for i in ipairs(items) do ord[i]=i end
            table.sort(ord,function(a,b) local x,y=key(a),key(b);for n=1,4 do if x[n]~=y[n] then return x[n]<y[n] end end;return false end)
            for slot=1,12 do assert(F._akzRows[ord[slot]]._akzLayoutSlot==slot.."v","view slot "..slot) end
            assert(items[ord[1]].id==14047 and items[ord[2]].id==4306,"Runecloth (TOP 1), Silk (TOP 2) on top")
        end
        F.scripts.OnMouseWheel(F,-1)
        assert(F._akzScroll==3 and F._akzRows[15].name:IsShown() and not F._akzRows[1].name:IsShown(),"wheel scrolls")
        -- all 15 are scanned in mode Todos
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        assert(#AKZ_V2.config.ids==15,"engine gets 15 objects, got "..#AKZ_V2.config.ids)
        Stop();Advance(.1)
        -- add and remove in Editar
        T.scripts.OnClick(T);Advance(.1)
        assert(akzSNIPERAddItem:IsShown(),"add button in Editar")
        local top=0;for _,r in ipairs(akzSNIPERDB.targets) do if AKZ_SCAN.TopRank(r.id) then top=top+1 end end
        assert(top==12,"Mi lista brings in the 12 top sellers")
        -- 1.0.3 order: watched first; inside: TOP 1..12, then category (Mineria,
        -- Plantas, Telas, Cuero, Encantam., Otros), A-Z inside each category
        F._akzScroll=0;F._akzOnCategory("lista");Advance(.1)
        local catIndex={};for n,c in ipairs(AKZ_SCAN.CATEGORIES) do catIndex[c.key]=n end
        local names={};for i,it in ipairs(F._akzLastData.items) do names[i]=tostring(it.name) end
        local function key(i)
            local id=akzSNIPERDB.targets[i].id
            local rank=AKZ_SCAN.TopRank(id)
            return {F._akzRows[i]._akzIncluded and 0 or 1,rank and 0 or 1,rank or catIndex[AKZ_SCAN.CategoryOf(id) or ""] or 7,names[i]:lower(),i}
        end
        local expect={};for i in ipairs(akzSNIPERDB.targets) do expect[#expect+1]=i end
        table.sort(expect,function(a,b) local x,y=key(a),key(b);for n=1,5 do if x[n]~=y[n] then return x[n]<y[n] end end;return false end)
        local watched=0;for i in ipairs(akzSNIPERDB.targets) do if F._akzRows[i]._akzIncluded then watched=watched+1 end end
        assert(watched==15,"15 watched objects")
        for slot=1,12 do
            assert(F._akzRows[expect[slot]]._akzLayoutSlot==slot.."e","slot "..slot.." should be row "..expect[slot]..", got "..tostring(F._akzRows[expect[slot]]._akzLayoutSlot))
        end
        -- unticking a box does not move the rows
        local c=F._akzRows[expect[2]].check;c:SetChecked(false);c.scripts.OnClick(c);Advance(.1)
        assert(F._akzRows[expect[2]]._akzLayoutSlot=="2e" and F._akzRows[expect[3]]._akzLayoutSlot=="3e","rows stay put while editing")
        c:SetChecked(true);c.scripts.OnClick(c);Advance(.1)
        local n0=#akzSNIPERDB.targets
        F._akzOnAddItem("7912",akzSNIPERAddItemId);Advance(.1)
        local k=n0+1
        assert(#akzSNIPERDB.targets==k and akzSNIPERDB.targets[k].id==7912 and akzSNIPERDB.targets[k].enabled==false,"added unchecked")
        assert(F._akzRows[k].idEdit:IsShown(),"scrolled to the new object")
        local rc;for i,r in ipairs(akzSNIPERDB.targets) do if r.id==2592 then rc=i end end
        assert(F._akzRows[rc].idName:GetText():find("TOP 3"),"top seller tagged: "..tostring(F._akzRows[rc].idName:GetText()))
        F._akzOnAddItem("7912",akzSNIPERAddItemId)
        assert(#akzSNIPERDB.targets==k,"duplicate refused")
        F._akzOnMaxEdit(k,"2s",F._akzRows[k].maxEdit,false)
        local c=F._akzRows[k].check;c:SetChecked(true);c.scripts.OnClick(c)
        assert(akzSNIPERDB.targets[k].enabled==true and akzSNIPERDB.targets[k].max==200)
        F._akzOnRemoveItem(2);Advance(.1)
        assert(#akzSNIPERDB.targets==k-1 and akzSNIPERDB.targets[2].id==4338,"removed row 2")
        T.scripts.OnClick(T);Advance(.1)
        -- Aceptar never overwrites the active profile
        akzSNIPERDB.profiles={dos={version=1,name="dos",scanItemLimit=2,scanItemIDs={2592,4306},widePriorityItemID=2592,cycleInterval=1,
            targets=(function() local t={};for i,r in ipairs(akzSNIPERDB.targets) do t[i]={id=r.id,max=r.max,enabled=r.enabled} end;return t end)()}}
        akzSNIPERDB.activeProfileKey="dos";local before=#akzSNIPERDB.profiles.dos.targets
        T.scripts.OnClick(T);Advance(.1);F._akzOnRemoveItem(3);T.scripts.OnClick(T);Advance(.1)
        assert(#akzSNIPERDB.profiles.dos.targets==before,"profile untouched by Editar/Aceptar")
        -- profiles keep any length
        local key=AKZ_PROFILES.Save(akzSNIPERDB,"largo",AKZ_SCAN.DefaultItems() and (function()
            local items={};for _,r in ipairs(akzSNIPERDB.targets) do items[#items+1]={id=r.id} end;return items end)(),
            (function() local s={};for _,r in ipairs(akzSNIPERDB.targets) do s[r.id]={enabled=r.enabled,max=r.max} end;return s end)(),1,true)
        assert(key and AKZ_PROFILES.Validate(akzSNIPERDB.profiles[key]),"profile with 15 objects valid")
    ''')
    print('PASS: lists of any size: 15 saved objects load, 12 on screen with wheel/bar scroll, add/remove in Editar, engine and profiles take them all')


def categories(host):
    h = host(POLL)
    h.execute(r'''
        local F=akzSNIPERCandidateDashboard
        local T=akzSNIPERSelectionToggle
        local function idx(id) for i,r in ipairs(akzSNIPERDB.targets or {}) do if r.id==id then return i end end end
        local function shownIDs() local n=0;for i,r in ipairs(akzSNIPERDB.targets or {}) do if F._akzRows[i].idEdit:IsShown() then n=n+1 end end;return n end
        Advance(.1)
        T.scripts.OnClick(T);Advance(.1)
        assert(akzSNIPERCategory1:IsShown() and not akzSNIPERQuickProfile1:IsShown(),"category chips replace the profile row")
        F._akzOnCategory("telas");Advance(.1)
        assert(idx(14047) and idx(4339),"all cloth comes into the list")
        assert(akzSNIPERDB.targets[idx(14047)].enabled==false,"unchecked")
        assert(shownIDs()==12 and F._akzMaxScroll==0,"only the 12 cloth objects on screen")
        -- price + check Runecloth (mode 2 already has 2 checked: free one first)
        local function click(id,state) local c=F._akzRows[idx(id)].check;c:SetChecked(state);c.scripts.OnClick(c) end
        click(4306,false)
        F._akzOnMaxEdit(idx(14047),"5s",F._akzRows[idx(14047)].maxEdit,false)
        click(14047,true)
        -- Mineria
        F._akzOnCategory("mineria");Advance(.1)
        assert(idx(2770) and shownIDs()==12 and F._akzMaxScroll>0,"26 mining objects with scroll")
        -- custom object
        F._akzOnAddItem("987654",akzSNIPERAddItemId);Advance(.1)
        assert(idx(987654) and F._akzCategory=="otros","custom object shown under Otros")
        F._akzOnMaxEdit(idx(987654),"3s",F._akzRows[idx(987654)].maxEdit,false)
        T.scripts.OnClick(T);Advance(.1)
        assert(not F._akzEditSelection,"accepted")
        assert(idx(14047) and idx(987654) and idx(2770) and idx(4339),"3.5.6: every object stays in the list")
        -- a profile (template) replaces the list, the catalog remembers
        local t={};for i,it in ipairs(AKZ_SCAN.DefaultItems()) do t[i]={id=it.id,max=100,enabled=true} end
        akzSNIPERDB.profiles={base={version=1,name="base",scanItemLimit=2,scanItemIDs={2592,4306},widePriorityItemID=2592,cycleInterval=1,targets=t}}
        F._akzOnProfileQuick("base");Advance(.1)
        assert(not idx(14047) and not idx(987654),"profile list loaded")
        assert(akzSNIPERDB.activeProfileKey=="base" and akzSNIPERQuickProfile1._akzStyle.primary,"loaded profile highlighted")
        T.scripts.OnClick(T);Advance(.1)
        F._akzOnCategory("telas");Advance(.1)
        assert(akzSNIPERDB.activeProfileKey==nil,"leaving the profile deactivates it")
        T.scripts.OnClick(T);Advance(.1)
        assert(not akzSNIPERQuickProfile1._akzStyle.primary,"and it is no longer highlighted")
        T.scripts.OnClick(T);Advance(.1)
        F._akzOnCategory("telas");Advance(.1)
        -- button hover fades in and out
        local b=akzSNIPERQuickProfile1
        b.scripts.OnEnter(b);AKZ_UI.fadeDriver.scripts.OnUpdate(AKZ_UI.fadeDriver,.2)
        assert(b._akzStyle.t==1,"hover on")
        b.scripts.OnLeave(b);AKZ_UI.fadeDriver.scripts.OnUpdate(AKZ_UI.fadeDriver,.2)
        assert(b._akzStyle.t==0,"hover off")
        assert(akzSNIPERDB.targets[idx(14047)].max==500,"Runecloth comes back with its price")
        F._akzOnCategory("otros");Advance(.1)
        assert(idx(987654) and akzSNIPERDB.targets[idx(987654)].max==300,"custom object comes back with its price")
        T.scripts.OnClick(T);Advance(.1)
        -- Resetear items: an object removed by mistake comes back with its price
        T.scripts.OnClick(T);Advance(.1)
        assert(akzSNIPERResetItems:IsShown(),"reset button in Editar")
        F._akzOnRemoveItem(idx(987654));F._akzOnRemoveItem(idx(14047));Advance(.1)
        assert(not idx(987654) and not idx(14047),"removed")
        akzSNIPERResetItems.scripts.OnClick(akzSNIPERResetItems);Advance(.1)
        assert(idx(987654) and akzSNIPERDB.targets[idx(987654)].max==300,"custom object restored with its price")
        assert(idx(14047) and akzSNIPERDB.targets[idx(14047)].max==500,"Runecloth restored with its price")
        local n=0;for _,c in ipairs(AKZ_SCAN.CATEGORIES) do for _,row in ipairs(c.items) do if idx(row[1]) then n=n+1 end end end
        assert(n==105,"100% of the category lists restored, got "..n)
        T.scripts.OnClick(T);Advance(.1)
        assert(not akzSNIPERResetItems:IsShown(),"hidden outside Editar")
    ''')
    print('PASS: categories (Telas, Mineria...) open every object; Otros keeps your own; nothing leaves the list; Resetear items restores 100%; prices remembered across profiles')


def consult_prices(host):
    h = host(POLL)
    h.execute(r'''
        local F=akzSNIPERCandidateDashboard
        local T=akzSNIPERSelectionToggle
        local B=akzSNIPERConsultPrices
        Advance(.1)
        assert(B:IsShown() and B:IsEnabled() and B:GetText()=="Consultar precios","button next to Editar")
        local q0=#QUERIES
        B.scripts.OnClick(B);Advance(.05)
        assert(#QUERIES==q0+1 and QUERIES[#QUERIES].kind=="browse" and #QUERIES[#QUERIES].keys==2,"one browse for the 2 watched objects")
        assert(B:GetText()=="Consultando..." and not B:IsEnabled(),"busy while waiting")
        BROWSE={{itemKey={itemID=2592},minPrice=137,totalQuantity=500},{itemKey={itemID=4306},minPrice=211,totalQuantity=40}}
        Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(.1)
        local function row(id) for i,it in ipairs(F._akzLastData.items) do if it.id==id then return F._akzRows[i] end end end
        assert(row(2592).browse:GetText():find(AKZ_UI.CoinMoney(137).." x 500",1,true),"wool price filled (grey until there is a normal price): "..tostring(row(2592).browse:GetText()))
        assert(row(4306).browse:GetText():find(AKZ_UI.CoinMoney(211).." x 40",1,true),"silk price filled")
        assert(B:GetText()=="Consultar precios" and B:IsEnabled(),"ready again")
        assert(#QUERIES==q0+1,"only that one browse, no quotes")
        -- hidden while editing, disabled while running
        T.scripts.OnClick(T);Advance(.1);assert(not B:IsShown(),"hidden in Editar")
        T.scripts.OnClick(T);Advance(.1);assert(B:IsShown())
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        assert(not B:IsEnabled(),"disabled while sniping")
        Stop()
    ''')
    print('PASS: Consultar precios: one browse fills PRECIO ACTUAL, never buys; hidden in Editar, disabled while sniping')


def sniper_column(host):
    h = host(POLL)
    h.execute(r'''
        local F=akzSNIPERCandidateDashboard
        Advance(.1)
        local function row(id) for i,it in ipairs(F._akzLastData.items) do if it.id==id then return F._akzRows[i],i end end end
        local r,i=row(2592)
        F._akzOnMaxEdit(i,"1s",r.maxEdit,false)
        akzSNIPERDB.dropBuy=false -- mark only (1.0.6 behaviour)
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        local q0=QUOTED
        local presses=0
        local clock=500000;time=function() return clock end -- readings 20 s apart (a drop needs recent readings)
        local function quote(unit)
            -- poll rotates between the two objects: answer only Wool's quotes
            clock=clock+20
            for _=1,2 do
                Press();presses=presses+1
                if LAST_ID==2592 then Fire("COMMODITY_PRICE_UPDATED",unit,unit);Advance(.1);return end
                Fire("COMMODITY_PRICE_UNAVAILABLE");Advance(.1)
            end
        end
        quote(300);quote(310);quote(305)
        assert(not r.alert:IsShown(),"normal prices: no mark")
        quote(200)
        assert(r.alert:IsShown() and r.alertPct:GetText():find("^%-3%d%%"),"sharp drop above the maximum: hunter's mark "..tostring(r.alertPct:GetText()))
        local tip=table.concat(r.alert._akzLines," | ")
        assert(tip:find("por encima de tu máximo",1,true),"tooltip says it was above the max: "..tip)
        assert(QUOTED-q0==presses,"no extra AH messages: one quote per press")
        Stop()
    ''')
    print('PASS: SNIPER column marks a sharp drop (even above the max) using only the quotes already made')


def drop_buy(host):
    h = host(POLL)
    h.execute(r'''
        local F=akzSNIPERCandidateDashboard
        Advance(.1)
        local function row(id) for i,it in ipairs(F._akzLastData.items) do if it.id==id then return F._akzRows[i],i end end end
        local r,i=row(2592)
        F._akzOnMaxEdit(i,"1s",r.maxEdit,false)
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        local clock=500000;time=function() return clock end -- readings 20 s apart (a drop needs recent readings)
        local function quote(unit,after)
            clock=clock+20
            for _=1,2 do
                Press()
                if LAST_ID==2592 then Fire("COMMODITY_PRICE_UPDATED",unit,unit);if after then after() end;Advance(.1);return end
                Fire("COMMODITY_PRICE_UNAVAILABLE");Advance(.1)
            end
        end
        quote(300);quote(310);quote(305)
        assert(not AKZ_V2.quote,"normal dear prices are not bought")
        local bought
        quote(200,function()
            bought=AKZ_V2.quote
            Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,1)
        end)
        assert(bought and bought.dropBuy and bought.quantity==1 and bought.ceiling>=200 and bought.ceiling<300,
            "a sudden drop is bought on the same quote, above the 1s maximum")
        local saved;for _,t in ipairs(akzSNIPERDB.targets) do if t.id==2592 then saved=t.max end end
        assert(saved==100,"the saved maximum is not changed")
        Advance(.1)
        local chat=table.concat(MESSAGES," | ")
        assert(chat:find("(bajada brusca)",1,true),"chat marks the drop buy")
        assert(r.alert:IsShown(),"and the SNIPER column shows it")
        Stop()
    ''')
    print('PASS: drop buy: a sudden drop (>=20% under normal) is bought on the same quote even above the max; max unchanged')


def drop_buy_toggle(host):
    h = host(POLL)
    h.execute(r'''
        local F=akzSNIPERCandidateDashboard
        Advance(.1)
        F._actionButton.scripts.OnClick();Advance(.1)
        local cb=akzSNIPERDropBuyToggle
        assert(F._actionButton:GetText()=="Opciones","the purchase button is now Opciones")
        assert(cb and cb:GetChecked(),"Opciones shows the drop-buy switch, on by default")
        local pct=akzSNIPERDropPctBox
        assert(pct and pct:GetText()=="20","the % field shows the current drop %")
        pct:SetText("35");pct._akzOnCommit(pct,false)
        assert(akzSNIPERDB.alertDropPct==35 and pct:GetText()=="35","typing a % saves it")
        pct:SetText("99");pct._akzOnCommit(pct,false)
        assert(akzSNIPERDB.alertDropPct==35 and pct:GetText()=="35","out of range (5-90) is refused")
        pct:SetText("20");pct._akzOnCommit(pct,false)
        akzSNIPERBuySoundToggle:SetChecked(false);akzSNIPERBuySoundToggle.scripts.OnClick(akzSNIPERBuySoundToggle)
        assert(akzSNIPERDB.buySound==false,"buy sound switch")
        akzSNIPERBuySoundToggle:SetChecked(true);akzSNIPERBuySoundToggle.scripts.OnClick(akzSNIPERBuySoundToggle)
        akzSNIPERStartSoundToggle:SetChecked(false);akzSNIPERStartSoundToggle.scripts.OnClick(akzSNIPERStartSoundToggle)
        assert(akzSNIPERDB.startSound==false,"F11 sound switch")
        akzSNIPERStartSoundToggle:SetChecked(true);akzSNIPERStartSoundToggle.scripts.OnClick(akzSNIPERStartSoundToggle)
        cb:SetChecked(false);cb.scripts.OnClick(cb)
        assert(akzSNIPERDB.dropBuy==false,"unticking saves it at once")
        cb:GetParent():Hide();Advance(.1)
        local r,i;for n,it in ipairs(F._akzLastData.items) do if it.id==2592 then r,i=F._akzRows[n],n end end
        F._akzOnMaxEdit(i,"1s",r.maxEdit,false)
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        local clock=500000;time=function() return clock end -- readings 20 s apart (a drop needs recent readings)
        local function quote(unit)
            clock=clock+20
            for _=1,2 do
                Press()
                if LAST_ID==2592 then Fire("COMMODITY_PRICE_UPDATED",unit,unit);Advance(.1);return end
                Fire("COMMODITY_PRICE_UNAVAILABLE");Advance(.1)
            end
        end
        quote(300);quote(310);quote(305);quote(200)
        assert(not AKZ_V2.quote,"with the switch off a sudden drop above the max is not bought")
        assert(r.alert:IsShown(),"but the SNIPER column still marks it")
        Stop();Advance(.1)
        cb:SetChecked(true);cb.scripts.OnClick(cb)
        assert(akzSNIPERDB.dropBuy==true,"ticking it again saves it")
    ''')
    print('PASS: Opciones (3rd button): drop-buy switch + % field, sound switches; saved at once; off = only mark, no buy')


def drop_cap(host):
    h = host(POLL)
    h.execute(r'''
        local F=akzSNIPERCandidateDashboard
        Advance(.1)
        local r,i;for n,it in ipairs(F._akzLastData.items) do if it.id==2592 then r,i=F._akzRows[n],n end end
        F._akzOnMaxEdit(i,"1s",r.maxEdit,false)
        -- 2 days of readings: usual price 250c -> suggested max 250 x .95 x .85 = 201c
        local log={};local now=time()
        for k=1,40 do log[k]={now-k*60,({245,250,250,255,250})[k%5+1]} end
        akzSNIPERDB.priceLog={[2592]=log}
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        local function quote(unit)
            for _=1,2 do
                Press()
                if LAST_ID==2592 then Fire("COMMODITY_PRICE_UPDATED",unit,unit);Advance(.1);return end
                Fire("COMMODITY_PRICE_UNAVAILABLE");Advance(.1)
            end
        end
        quote(300);quote(310);quote(305)
        local before=CONFIRMED
        quote(244) -- 20 % under the spike, but back to the usual price: selling it would lose
        assert(CONFIRMED==before,"a drop from a spike back to the usual price is not bought")
        quote(195) -- a real bargain (under 201c) is still bought
        assert(CONFIRMED==before+1,"a real drop under the cap is bought")
        Stop()
    ''')
    print('PASS: drop buys work above any max, but a drop from a spike back to the usual price is not bought')


def auto_max(host):
    h = host(POLL)
    h.execute(r"""
        local F=akzSNIPERCandidateDashboard
        local T=akzSNIPERSelectionToggle
        Advance(.1)
        local r,i;for n,it in ipairs(F._akzLastData.items) do if it.id==2592 then r,i=F._akzRows[n],n end end
        local clock=500000
        local realTime=time;time=function() return clock end
        local function quote(unit,after,total)
            clock=clock+5
            for _=1,12 do
                Press()
                if LAST_ID==2592 then Fire("COMMODITY_PRICE_UPDATED",unit,total or unit);if after then after() end;Advance(.1);return end
                Fire("COMMODITY_PRICE_UNAVAILABLE");Advance(.1)
            end
        end
        local function buy() Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,1) end
        local function limit() T.scripts.OnClick(T);Advance(.1);T.scripts.OnClick(T);Advance(.1);return r.limit:GetText() end
        local function autoOn()
            T.scripts.OnClick(T);Advance(.1)
            akzSNIPERAutoMaxToggle:SetChecked(true);akzSNIPERAutoMaxToggle.scripts.OnClick(akzSNIPERAutoMaxToggle)
            T.scripts.OnClick(T);Advance(.1)
        end

        F._akzOnMaxEdit(i,"1s",r.maxEdit,false)
        akzSNIPERDB.dropBuy=false -- this test is about the automatic max only
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        for _,u in ipairs({245,250,250,255,250}) do quote(u) end -- the last 2 minutes at ~2s50
        Stop();Advance(.1)
        assert(not akzSNIPERAutoMaxToggle:IsShown(),"the check lives in Editar")
        T.scripts.OnClick(T);Advance(.1)
        assert(akzSNIPERAutoMaxToggle:IsShown() and not akzSNIPERAutoMaxToggle:GetChecked(),"Editar shows the check, off by default")
        akzSNIPERAutoMaxToggle:SetChecked(true);akzSNIPERAutoMaxToggle.scripts.OnClick(akzSNIPERAutoMaxToggle)
        assert(akzSNIPERDB.autoMax==true,"saved")
        assert(r.maxEdit:GetText()=="1s","your typed max is kept in the field: "..tostring(r.maxEdit:GetText()))
        T.scripts.OnClick(T);Advance(.1)
        -- 250 x .95 x .85 = 201c
        assert(r.limit:GetText():find(AKZ_UI.CoinMoney(201),1,true) and r.limit:GetText():find("auto",1,true),"MÁXIMO shows the automatic value: "..tostring(r.limit:GetText()))
        assert(r.browse:GetText()==AKZ_UI.CoinMoney(250),"PRECIO ACTUAL = price of the last 2 minutes: "..tostring(r.browse:GetText()))
        assert(r.gain:IsShown() and r.gain:GetText():find("15%",1,true),"GANANCIA vs the current price: "..tostring(r.gain:GetText()))
        local saved;for _,t in ipairs(akzSNIPERDB.targets) do if t.id==2592 then saved=t.max end end
        assert(saved==100 and akzSNIPERDB.catalog[2592]==100,"typed max unchanged in the saved data")
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        local before=CONFIRMED
        quote(230)
        assert(CONFIRMED==before,"above the automatic max: not bought")
        limit()
        assert(r.gain:GetText():find("15%",1,true),"one quote at 2s30 does not move the price: "..tostring(r.gain:GetText()))
        quote(195,buy)
        assert(CONFIRMED==before+1,"under the automatic max (201c), above your 1s: bought")
        Stop();Advance(.1);akzSNIPERF11Button.scripts.OnClick();Advance(.1) -- fresh x1 rotation
        -- the market goes up to 3s: 2 minutes later the old prices are gone
        clock=clock+121
        quote(300);quote(300);quote(300)
        assert(CONFIRMED==before+1,"3s is above any max")
        quote(240,buy) -- max now 300 x .95 x .85 = 242c
        assert(CONFIRMED==before+2,"the automatic max follows the market within 2 minutes")
        Stop();Advance(.1)
        T.scripts.OnClick(T);Advance(.1)
        akzSNIPERAutoMaxToggle:SetChecked(false);akzSNIPERAutoMaxToggle.scripts.OnClick(akzSNIPERAutoMaxToggle)
        T.scripts.OnClick(T);Advance(.1)
        assert(r.limit:GetText()==AKZ_UI.CoinMoney(100),"off: your typed max is back: "..tostring(r.limit:GetText()))
        time=realTime
    """)
    print('PASS: Máximo automático (Editar): buys up to the max from the last 2 minutes, follows the market live; typed max kept and restored')


def market_shift(host):
    h = host(POLL)
    h.execute(r"""
        local F=akzSNIPERCandidateDashboard
        local T=akzSNIPERSelectionToggle
        Advance(.1)
        local r,i;for n,it in ipairs(F._akzLastData.items) do if it.id==2592 then r,i=F._akzRows[n],n end end
        local clock=100000
        local realTime=time;time=function() return clock end
        local function quote(unit,after,total)
            clock=clock+6
            for _=1,12 do
                Press()
                if LAST_ID==2592 then Fire("COMMODITY_PRICE_UPDATED",unit,total or unit);if after then after() end;Advance(.1);return end
                Fire("COMMODITY_PRICE_UNAVAILABLE");Advance(.1)
            end
        end
        local function buy() Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,1) end
        local function limit() T.scripts.OnClick(T);Advance(.1);T.scripts.OnClick(T);Advance(.1);return r.limit:GetText() end
        local function autoOn()
            T.scripts.OnClick(T);Advance(.1)
            akzSNIPERAutoMaxToggle:SetChecked(true);akzSNIPERAutoMaxToggle.scripts.OnClick(akzSNIPERAutoMaxToggle)
            T.scripts.OnClick(T);Advance(.1)
        end

        F._akzOnMaxEdit(i,"1s",r.maxEdit,false)
        akzSNIPERDB.dropBuy=false
        local log={};for k=1,60 do log[k]={clock-3600+k*50,280} end -- the last hour at ~2s80
        akzSNIPERDB.priceLog={[2592]=log}
        autoOn()
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        local function phase(n,f) for k=1,n do quote(f(k)) end end
        -- 2 minutes at 2s80 (+-1c)
        phase(20,function(k) return 279+k%3 end)
        assert(limit():find(AKZ_UI.CoinMoney(math.floor(280*.95*.85)),1,true),"automatic max from the last 2 min: "..tostring(r.limit:GetText()))
        assert(r.browse:GetText()==AKZ_UI.CoinMoney(280),"PRECIO ACTUAL = last 2 min: "..tostring(r.browse:GetText()))
        assert(r.state:GetText():find("VISTO",1,true),"ESTADO tells what it saw: "..tostring(r.state:GetText()))
        -- cheap listings now and then (2s30, other buyers take them) do not move it
        phase(20,function(k) return k%3==0 and 230 or 280 end)
        limit()
        assert(r.browse:GetText()==AKZ_UI.CoinMoney(280),"bargains do not move the price: "..tostring(r.browse:GetText()))
        -- the market goes down to 2s60: followed within 2 minutes
        local t=0
        while r.browse:GetText()~=AKZ_UI.CoinMoney(260) and t<300 do quote(260);t=t+6;limit() end
        assert(t<=120,"lower price followed after "..t.." s")
        assert(limit():find(AKZ_UI.CoinMoney(209),1,true),"max follows: "..tostring(r.limit:GetText()))
        -- 1.0.37 back up to 3s: a short peak does NOT lift the price used / max
        for k=1,25 do quote(300) end -- 2.5 minutes at 3s
        limit()
        local used=r.browse:GetText()
        assert(used~=AKZ_UI.CoinMoney(300),"a 2-minute rise is not followed yet: "..used)
        assert(r.normal:GetText():find("ahora "..AKZ_UI.ShortMoney(300),1,true),"the list shows the price of right now: "..tostring(r.normal:GetText()))
        assert(not limit():find(AKZ_UI.CoinMoney(242),1,true),"max not lifted by the peak: "..tostring(r.limit:GetText()))
        -- a rise that lasts (the hour moves too) is followed
        local t=0
        while r.browse:GetText()~=AKZ_UI.CoinMoney(300) and t<5400 do clock=clock+14;quote(300);t=t+20;if t%200==0 then limit() end end
        limit()
        assert(r.browse:GetText()==AKZ_UI.CoinMoney(300) and t>=600 and t<=3600,"a lasting rise is followed once the hour moves: "..t.." s")
        assert(limit():find(AKZ_UI.CoinMoney(242),1,true),"max follows the lasting rise: "..tostring(r.limit:GetText()))
        Stop();time=realTime
    """)
    print('PASS: PRECIO ACTUAL = median of the last 2 minutes (bargains out): falls fast (2 min), rises slowly (only when the hour moves); max and ESTADO follow')


def drop_lagging_auto(host):
    h = host(POLL)
    h.execute(r'''
        local F=akzSNIPERCandidateDashboard
        local T=akzSNIPERSelectionToggle
        Advance(.1)
        local r,i;for n,it in ipairs(F._akzLastData.items) do if it.id==2592 then r,i=F._akzRows[n],n end end
        F._akzOnMaxEdit(i,"1s",r.maxEdit,false)
        local clock=200000
        local realTime=time;time=function() return clock end
        local log={}
        for k=1,40 do log[k]={clock-72000-(41-k)*60,160} end -- yesterday: 1s60
        akzSNIPERDB.priceLog={[2592]=log}
        T.scripts.OnClick(T);Advance(.1)
        akzSNIPERAutoMaxToggle:SetChecked(true);akzSNIPERAutoMaxToggle.scripts.OnClick(akzSNIPERAutoMaxToggle)
        T.scripts.OnClick(T);Advance(.1)
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        local function quote(unit,after)
            clock=clock+16
            for _=1,2 do
                Press()
                if LAST_ID==2592 then Fire("COMMODITY_PRICE_UPDATED",unit,unit);if after then after() end;Advance(.1);return end
                Fire("COMMODITY_PRICE_UNAVAILABLE");Advance(.1)
            end
        end
        for k=1,6 do quote(300) end -- today: 3s (a few readings are needed to judge a drop)
        local before=CONFIRMED
        quote(235,function() Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,1) end)
        assert(CONFIRMED==before+1,"a 20 % drop from today's 3s is bought while the automatic max still lags behind")
        Stop();time=realTime
    ''')
    print('PASS: drop buys keep working while the automatic max is still catching up (yesterday 1s60, today 3s, drop to 2s35 bought)')


def error_answer(host):
    h = host(POLL)
    h.execute(r'''
        Advance(.1)
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        -- normal rhythm: a dearer price is cancelled and the server answers the
        -- cancel with an error that often lands while the next quote waits
        Press();local q1=QUOTED
        Fire("COMMODITY_PRICE_UPDATED",99999,99999);Advance(.1)
        Press();assert(QUOTED==q1+1,"next quote out")
        local lost=AKZ_V2.poll.lost or 0
        Fire("AUCTION_HOUSE_SHOW_ERROR",10);Advance(1.2)
        assert((AKZ_V2.poll.lost or 0)==lost and AKZ_V2.poll.pending,"the cancel's error does not throw away the waiting quote")
        Fire("COMMODITY_PRICE_UPDATED",99999,99999);Advance(.1)
        assert(not AKZ_V2.poll.pending and (AKZ_V2.poll.lost or 0)==lost,"its price is used normally (not discarded)")
        Fire("AUCTION_HOUSE_SHOW_ERROR",10);Advance(.1) -- answer to that cancel
        -- after a lost race: an error nobody expects is the quote's answer
        Press();local q2=QUOTED
        Fire("AUCTION_HOUSE_SHOW_ERROR",10);Advance(.3)
        Press();assert(QUOTED==q2,"still waiting a moment for a late price")
        Advance(.3)
        Press();assert(QUOTED==q2+1,"0.5 s after an unexpected error the quote is given up (not 10 s)")
        Stop()
    ''')
    print('PASS: server errors: the one answering each cancel is ignored; an unexpected one gives the quote up after 0.5 s')


def drop_label(host):
    h = host(POLL)
    h.execute(r'''
        local F=akzSNIPERCandidateDashboard
        Advance(.1)
        local r,i;for n,it in ipairs(F._akzLastData.items) do if it.id==2592 then r,i=F._akzRows[n],n end end
        F._akzOnMaxEdit(i,"1s",r.maxEdit,false)
        local clock=400000
        local realTime=time;time=function() return clock end
        akzSNIPERDB.priceLog={[2592]={}};akzSNIPERDB.priceRef={[2592]={p=810,at=clock,checked=clock}}
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        local function quote(unit,after)
            clock=clock+20
            for _=1,2 do
                Press()
                if LAST_ID==2592 then Fire("COMMODITY_PRICE_UPDATED",unit,unit);if after then after() end;Advance(.1);return end
                Fire("COMMODITY_PRICE_UNAVAILABLE");Advance(.1)
            end
        end
        quote(810);quote(812);quote(808)
        local before=CONFIRMED
        -- normal 8s10, drop setting 20 %: 6s50 is -19.75 %, shown as -20 %: bought
        quote(650,function() Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,1) end)
        assert(CONFIRMED==before+1,"what the list calls -20 % is bought with a 20 % setting")
        Advance(.1);updateView=F._akzVisual
        Stop();Advance(.1)
        local T=akzSNIPERSelectionToggle;T.scripts.OnClick(T);Advance(.1);T.scripts.OnClick(T);Advance(.1)
        assert(r.state:GetText():find("BAJADA x1",1,true) and r.state:GetText():find("GAN. ",1,true),"ESTADO: "..tostring(r.state:GetText()))
        time=realTime
    ''')
    print('PASS: Thick case: normal 8s10, 6s50 (-20 %) is bought as a drop; ESTADO shows BAJADA with its profit')


def ramp_config(host):
    h = host(POLL)
    h.execute(r'''
        local F=akzSNIPERCandidateDashboard
        Advance(.1)
        F._actionButton.scripts.OnClick();Advance(.1)
        local a,b=akzSNIPERRampFirstBox,akzSNIPERRampFactorBox
        assert(a:GetText()=="4" and b:GetText()=="2","defaults x1, x4, then x2")
        a:SetText("10");a._akzOnCommit(a,false);b:SetText("3");b._akzOnCommit(b,false)
        assert(akzSNIPERDB.rampFirst==10 and akzSNIPERDB.rampFactor==3,"saved")
        b:SetText("9");b._akzOnCommit(b,false)
        assert(akzSNIPERDB.rampFactor==3 and b:GetText()=="3","factor over 4 refused")
        local hv=akzSNIPERRampHalveToggle
        assert(hv and hv:GetChecked(),"halving on by default")
        hv:SetChecked(false);hv.scripts.OnClick(hv);assert(akzSNIPERDB.rampHalve==false,"halving can be switched off")
        hv:SetChecked(true);hv.scripts.OnClick(hv)
        local hb=akzSNIPERRampHalvesBox
        assert(hb:GetText()=="3","3 halvings by default")
        hb:SetText("4");hb._akzOnCommit(hb,false)
        local tail=a:GetParent()._rampHalvesTail:GetText()
        assert(tail:find("x10 -> x5 -> x2",1,true) and tail:find("2 de 4",1,true),"10 with 4 halvings does only 2 (stops at x2): "..tostring(tail))
        hb:SetText("1");hb._akzOnCommit(hb,false)
        assert(akzSNIPERDB.rampHalves==1,"saved")
        assert(a:GetParent()._rampTail:GetText():find("1, 10, 30",1,true),"preview of the sequence: "..tostring(a:GetParent()._rampTail:GetText()))
        a:GetParent():Hide();Advance(.1)
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        local function nameOf(id) for i,it in ipairs(AKZ_SCAN.DefaultItems()) do if it.id==id then return F._akzRows[i].name:GetText() end end end
        Press();Fire("COMMODITY_PRICE_UPDATED",50,50);Fire("COMMODITY_PURCHASE_SUCCEEDED");Advance(.1)
        assert(nameOf(2592):find("x10"),"x10 after a won unit: "..tostring(nameOf(2592)))
        Press();assert(LAST_N==10,"quotes 10 units");Fire("COMMODITY_PRICE_UPDATED",50,500);Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,10);Advance(.1)
        assert(nameOf(2592):find("x30"),"then x3: "..tostring(nameOf(2592)))
        -- only 1 halving allowed: x30 dear -> x15; x15 dear -> back to x1
        Press();assert(LAST_N==30);Fire("COMMODITY_PRICE_UPDATED",60,1800);Advance(.1)
        assert(AKZ_V2.ramp and AKZ_V2.ramp.qty==15,"x30 dear -> x15")
        Press();assert(LAST_N==15);Fire("COMMODITY_PRICE_UPDATED",60,900);Advance(.1)
        assert(not AKZ_V2.ramp,"the 1 allowed halving is used: back to one unit")
        Stop()
    ''')
    print('PASS: Opciones: lot growth configurable (x1, x10, x30...); halvings limited to N and never under x2; saved and used at once')


def options_tabs(host):
    h = host(POLL)
    h.execute(r'''
        local F=akzSNIPERCandidateDashboard;Advance(.1)
        F._actionButton.scripts.OnClick();Advance(.1)
        local w=akzSNIPERDropBuyToggle:GetParent()
        assert(w._fields[1]:IsShown() and akzSNIPERRampFirstBox:IsShown() and not akzSNIPERDropBuyToggle:IsShown() and not akzSNIPERBuySoundToggle:IsShown(),"Compra tab first")
        akzSNIPEROptionsTab2.scripts.OnClick(akzSNIPEROptionsTab2)
        assert(akzSNIPERDropBuyToggle:IsShown() and akzSNIPERMarginBox:IsShown() and not w._fields[1]:IsShown(),"Precios y bajadas tab")
        akzSNIPEROptionsTab3.scripts.OnClick(akzSNIPEROptionsTab3)
        assert(akzSNIPERBuySoundToggle:IsShown() and akzSNIPERBuyVolumeBox:IsShown() and not akzSNIPERDropBuyToggle:IsShown(),"Sonidos tab")
        w:Hide();F._actionButton.scripts.OnClick();Advance(.1)
        assert(akzSNIPERBuySoundToggle:IsShown(),"reopens on the last tab")
    ''')
    print('PASS: Opciones in three tabs: Compra / Precios y bajadas / Sonidos')


def safety(host):
    h = host(POLL)
    h.execute(r'''
        local F=akzSNIPERCandidateDashboard
        Advance(.1)
        local r,i;for n,it in ipairs(F._akzLastData.items) do if it.id==2592 then r,i=F._akzRows[n],n end end
        F._akzOnMaxEdit(i,"1s",r.maxEdit,false)
        -- per-object limit: 1s20 per session
        F._actionButton.scripts.OnClick();Advance(.1)
        local cb=akzSNIPERItemCapBox
        assert(cb:GetText()==AKZ_UI.ShortMoney(50000),"5g per object by default: "..tostring(cb:GetText()))
        cb:SetText("1s20c");cb._akzOnCommit(cb,false)
        assert(akzSNIPERDB.itemCap==120,"saved: "..tostring(akzSNIPERDB.itemCap))
        cb:GetParent():Hide();Advance(.1)
        local money=10000000;GetMoney=function() return money end
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        local function quote(unit,total,after)
            for _=1,2 do
                Press()
                if LAST_ID==2592 then Fire("COMMODITY_PRICE_UPDATED",unit,total or unit);if after then after() end;Advance(.1);return end
                Fire("COMMODITY_PRICE_UNAVAILABLE");Advance(.1)
            end
        end
        local function win(n,cost) return function() money=money-cost;Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,n) end end
        local c0=CONFIRMED
        quote(50,50,win(1,50));Advance(.2)
        assert(CONFIRMED==c0+1,"first unit bought")
        if AKZ_V2.ramp then
            Press();assert(LAST_N==2,"lot already limited by the 1s20 when it was planned: x"..tostring(LAST_N))
            Fire("COMMODITY_PRICE_UPDATED",50,100);Advance(.2)
            assert(CONFIRMED==c0+1 and not AKZ_V2.ramp,"x2 = 1s would pass the 70c left: not bought")
        end
        quote(60,60,win(1,60));Advance(.2)
        assert(CONFIRMED==c0+2,"60c fits in the 70c left")
        quote(50,50);Advance(.2)
        assert(CONFIRMED==c0+2,"limit reached: not bought")
        T=akzSNIPERSelectionToggle
        -- emergency brake: gold leaves the wallet without a purchase
        assert(AKZ_V2.running,"still sniping")
        money=money-20000;Fire("PLAYER_MONEY");Advance(3.5)
        assert(not AKZ_V2.running,"2s unexplained: sniping stopped")
        assert(table.concat(MESSAGES,"\n"):find("FRENO DE EMERGENCIA",1,true),"and the chat says why")
    ''')
    print('PASS: safety: per-object limit per session (no buy / smaller lot over it); emergency brake when gold leaves without a purchase')


def anti_pump(host):
    h = host(POLL)
    h.execute(r"""
        local F=akzSNIPERCandidateDashboard
        local T=akzSNIPERSelectionToggle
        Advance(.1)
        local r,i;for n,it in ipairs(F._akzLastData.items) do if it.id==2592 then r,i=F._akzRows[n],n end end
        local clock=600000
        local realTime=time;time=function() return clock end
        local function quote(unit,after,total)
            clock=clock+5
            for _=1,12 do
                Press()
                if LAST_ID==2592 then Fire("COMMODITY_PRICE_UPDATED",unit,total or unit);if after then after() end;Advance(.1);return end
                Fire("COMMODITY_PRICE_UNAVAILABLE");Advance(.1)
            end
        end
        local function buy() Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,1) end
        local function limit() T.scripts.OnClick(T);Advance(.1);T.scripts.OnClick(T);Advance(.1);return r.limit:GetText() end
        local function autoOn()
            T.scripts.OnClick(T);Advance(.1)
            akzSNIPERAutoMaxToggle:SetChecked(true);akzSNIPERAutoMaxToggle.scripts.OnClick(akzSNIPERAutoMaxToggle)
            T.scripts.OnClick(T);Advance(.1)
        end

        F._akzOnMaxEdit(i,"1s",r.maxEdit,false)
        local log={};for k=1,60 do log[k]={clock-3000+k*40,300} end -- the last hour at 3s
        akzSNIPERDB.priceLog={[2592]=log}
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        for k=1,6 do quote(400) end -- someone lifted it to 4s
        Stop();Advance(.1)
        autoOn()
        -- price limited to 3s x 1.15 = 3s45 -> max 345 x .95 x .85 = 278
        -- 1.0.37 the hour (3s) is used: max 300 x .95 x .85 = 242
        assert(r.limit:GetText():find(AKZ_UI.CoinMoney(242),1,true),"max does not follow a pump: "..tostring(r.limit:GetText()))
        assert(r.normal:GetText():find("ahora "..AKZ_UI.ShortMoney(400),1,true),"the list shows the pumped price of now: "..tostring(r.normal:GetText()))
        time=realTime
    """)
    print('PASS: anti-pump: the current price is never more than 15 % over the price of the last hours')


def one_price(host):
    h = host(POLL)
    h.execute(r"""
        local F=akzSNIPERCandidateDashboard
        local T=akzSNIPERSelectionToggle
        Advance(.1)
        local r,i;for n,it in ipairs(F._akzLastData.items) do if it.id==2592 then r,i=F._akzRows[n],n end end
        local clock=400000
        local realTime=time;time=function() return clock end
        local function quote(unit,after,total)
            clock=clock+5
            for _=1,12 do
                Press()
                if LAST_ID==2592 then Fire("COMMODITY_PRICE_UPDATED",unit,total or unit);if after then after() end;Advance(.1);return end
                Fire("COMMODITY_PRICE_UNAVAILABLE");Advance(.1)
            end
        end
        local function buy() Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,1) end
        local function limit() T.scripts.OnClick(T);Advance(.1);T.scripts.OnClick(T);Advance(.1);return r.limit:GetText() end
        local function autoOn()
            T.scripts.OnClick(T);Advance(.1)
            akzSNIPERAutoMaxToggle:SetChecked(true);akzSNIPERAutoMaxToggle.scripts.OnClick(akzSNIPERAutoMaxToggle)
            T.scripts.OnClick(T);Advance(.1)
        end

        F._akzOnMaxEdit(i,"2s",r.maxEdit,false)
        akzSNIPERDB.suggestMargin=25;akzSNIPERDB.alertDropPct=20;akzSNIPERDB.dropBuy=true
        akzSNIPERDB.priceRef={[2592]={p=480,at=clock,checked=clock}} -- an old confirmed level is NOT used any more
        akzSNIPERF11Button.scripts.OnClick();Advance(.1)
        for k=1,5 do quote(420) end
        quote(360)
        Advance(1)
        assert(r.browse:GetText()==AKZ_UI.CoinMoney(420),"PRECIO ACTUAL is the price of the last 2 min (4s20, not 4s80): "..tostring(r.browse:GetText()))
        local st=r.state:GetText()
        assert(st:find("-14%",1,true) and st:find("BAJADA "..AKZ_UI.ShortMoney(338),1,true) and not st:find("freno",1,true),"ESTADO names the limit used (drop limit 4s20 x 0.805 = 3s38, over your 2s max): "..st)
        -- -20 % of the price you see is bought: no hidden brake
        local before=CONFIRMED
        quote(336,buy)
        assert(CONFIRMED==before+1,"what the list calls -20 % is bought with a 20 % setting")
        Advance(1)
        -- 4s20 x .95 = 3s99 -> (399-336)/399 = 16 %, same formula as MÍN. GANANCIA
        assert(r.state:GetText():find("BAJADA x1 A "..AKZ_UI.ShortMoney(336),1,true) and r.state:GetText():find("GAN. 16%",1,true),"ESTADO: "..r.state:GetText())
        assert(r.gain:GetText():find(math.floor((399-200)/399*100+.5).."%",1,true),"MÍN. GANANCIA at your max 2s: "..tostring(r.gain:GetText()))
        Advance(61)
        for _=1,6 do
            clock=clock+5;Press()
            if LAST_ID==2592 then Fire("COMMODITY_PRICE_UPDATED",350,1400);Advance(.1);break end
            Fire("COMMODITY_PRICE_UNAVAILABLE");Advance(.1)
        end
        Advance(1)
        st=r.state:GetText()
        assert(st:find("LOTE x",1,true) and st:find("de media",1,true) and not st:find("MÁX",1,true),"a rejected lot is shown as a lot, not against the max: "..st)
        Stop();time=realTime
    """)
    print('PASS: one price: PRECIO ACTUAL, max, drops, % and ESTADO all use the price of the last 2 minutes; ESTADO names the limit (MÁX/BAJADA); lots shown as lots')


def no_bridge(host):
    h = host(POLL)
    h.execute(r"""
        Advance(.1)
        assert(_G.akzSNIPERExternalSignal==nil and SlashCmdList.AKZBRIDGE==nil,"no coloured squares at the top left of the screen (old external bridge removed)")
        akzSNIPERF11Button.scripts.OnClick();Advance(1)
        assert(_G.akzSNIPERExternalSignal==nil,"not created while sniping either")
        Stop()
    """)
    print('PASS: the old external bridge (coloured squares at the top left of the screen) is gone')


def main(host):
    no_bridge(host)
    one_price(host)
    anti_pump(host)
    safety(host)
    options_tabs(host)
    ramp_config(host)
    drop_label(host)
    error_answer(host)
    drop_lagging_auto(host)
    market_shift(host)
    auto_max(host)
    drop_cap(host)
    drop_buy_toggle(host)
    drop_buy(host)
    sniper_column(host)
    consult_prices(host)
    categories(host)
    long_list(host)
    id_edit(host)
    edit_mode(host)
    restart_after_stop(host)
    inline_max(host)
    quick_profiles(host)
    lot_tag(host)
