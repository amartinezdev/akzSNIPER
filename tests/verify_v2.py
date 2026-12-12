from pathlib import Path
import ast
import hashlib
import json
from lupa.lua51 import LuaRuntime

ROOT=Path(__file__).resolve().parents[1]

def host(config=''):
    h=LuaRuntime(unpack_returned_tuples=True)
    h.execute((ROOT/'tests/mock_wow.lua').read_text(encoding='utf-8'))
    for line in (ROOT/'akzSNIPER.toc').read_text(encoding='utf-8').splitlines():
        if line.endswith('.lua'):
            h.execute((ROOT/line.replace('\\','/')).read_text(encoding='utf-8-sig'))
    h.execute(config or '''akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}''')
    # Legacy path remains covered; the immediate path opts in explicitly below.
    h.execute('if akzSNIPERDB.autoConfirmQuote==nil then akzSNIPERDB.autoConfirmQuote=false end')
    h.execute('if akzSNIPERDB.competitiveScan==nil then akzSNIPERDB.competitiveScan=false end')
    h.execute('if akzSNIPERDB.quotePoll==nil then akzSNIPERDB.quotePoll=false end')
    h.execute('Fire("ADDON_LOADED","akzSNIPER");SlashCmdList.AKZSNIPER()')
    h.execute(r'''
        QUOTED=0;CONFIRMED=0;CANCELLED=0;NATIVE_DURATION=0
        C_AuctionHouse.GetQuoteDurationRemaining=function() return NATIVE_DURATION end
        C_AuctionHouse.StartCommoditiesPurchase=function(id,n) QUOTED=QUOTED+1;NATIVE_DURATION=30;LAST_ID=id;LAST_N=n end
        C_AuctionHouse.ConfirmCommoditiesPurchase=function(id,n) CONFIRMED=CONFIRMED+1;assert(id==LAST_ID and n==LAST_N) end
        C_AuctionHouse.CancelCommoditiesPurchase=function() CANCELLED=CANCELLED+1;NATIVE_DURATION=0 end
        BROWSE={{itemKey={itemID=2592},minPrice=50,totalQuantity=9999}}
        DETAILS[2592]={{unitPrice=50,quantity=20,numOwnerItems=0,auctionID=101}}
        function Begin()
            akzSNIPERF11Button.scripts.OnClick()
            Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(.11)
            if AKZ_V2.transport.job and AKZ_V2.transport.job.kind=="DETAIL" then Fire("COMMODITY_SEARCH_RESULTS_UPDATED",AKZ_V2.transport.job.ids[1]);Advance(0) end
            assert(AKZ_V2.state=="ARMED",AKZ_V2.state)
        end
        function Quote(unit,total)
            akzSNIPERPurchaseAction.scripts.OnClick()
            Fire("COMMODITY_PRICE_UPDATED",unit or 50,total or LAST_N*50);Advance(0)
        end
        function Press() akzSNIPERPurchaseAction.scripts.OnClick() end
        function Stop() akzSNIPERF11Button.scripts.OnClick() end
        function Record() local a=AKZ_DIAG.runtime.session.attempts;return a[#a] end
        function Counts() return AKZ_DIAG.runtime.session.counts end
    ''')
    return h

def lifecycle():
    h=host()
    h.execute(r'''
        Begin()
        assert(#QUERIES==1 and QUOTED==0 and CONFIRMED==0,"fast arm sends no purchase from response")
        Quote();assert(QUOTED==1 and AKZ_V2.state=="READY" and LAST_N==1)
        Press();local r=Record()
        for i=1,50 do Press() end
        Fire("COMMODITY_PRICE_UPDATED",60,60);Fire("COMMODITY_PRICE_UNAVAILABLE")
        assert(CONFIRMED==1 and r.confirmCalls==1 and AKZ_V2.state=="CONFIRMING")
        Fire("AUCTION_HOUSE_SHOW_COMMODITY_WON_NOTIFICATION","Item 2592",1)
        Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,1)
        assert(Counts().buy==1 and Counts().fail==0 and r.confirmedUnits==1)
        assert(akzSNIPERDB.purchaseTotals.spent==50 and akzSNIPERDB.purchaseTotals.units==1)
        assert(r.context.addonVersion==AKZ_ENGINE.VERSION and r.context.acquisition=="SUMMARY_1")
        Stop();local sent=#QUERIES;Advance(10)
        assert(#QUERIES==sent and AKZ_V2.state=="STOPPED")
    ''')
    print('PASS: real UI -> v2 fast quote -> distinct confirm -> receipt/ACK; no duplicate purchases or accounting')

def safety_and_lots():
    h=host('akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},fastSummaryBuy=false,minGoldBalanceCopper=10000,buySpendCap=1000,buyMaxUnits=200}')
    h.execute(r'''
        DETAILS[2592]={{unitPrice=1,quantity=100,numOwnerItems=100},{unitPrice=50,quantity=40,numOwnerItems=10}}
        Begin();assert(#QUERIES==2 and QUERIES[2].kind=="detail")
        Quote();assert(LAST_N==20,"lot budget not total supply")
        Fire("COMMODITY_PRICE_UPDATED",51,1020);Press()
        assert(CONFIRMED==0 and Record().status=="QUOTE REJECTED")
        Advance(.1);Fire("AUCTION_HOUSE_SHOW_ERROR",10);Fire("AUCTION_HOUSE_BROWSE_FAILURE")
        assert(AKZ_V2.transport.stats.failed==0,"no own pending request, no fake query failure")
        Stop();Advance(.51)
        Begin();Quote();NATIVE_DURATION=0;Press()
        assert(CONFIRMED==0 and Record().status=="CONFIRM BLOCKED","native quote expiry")
    ''')
    h=host()
    h.execute(r'''
        Begin();Quote();function GetMoney() return 1000 end;Press()
        assert(CONFIRMED==0 and Record().status=="CONFIRM BLOCKED","cash rechecked on confirm")
    ''')
    h=host()
    h.execute(r'''
        Begin();Quote(151,151);Press()
        assert(CONFIRMED==0 and Record().status=="QUOTE REJECTED")
        Advance(.1);local sent=#QUERIES
        Fire("AUCTION_HOUSE_SHOW_ERROR",10);Fire("AUCTION_HOUSE_BROWSE_FAILURE")
        Advance(.38);assert(#QUERIES==sent)
        Advance(.03);assert(#QUERIES==sent+1,"read resumes after 500ms; no unrelated error backoff")
    ''')
    print('PASS: detailed lots, own-unit subtraction, unit/total/budget limits, gold reserve, native expiry and negative-result drain')

def cancellation_and_unknown():
    h=host()
    h.execute(r'''
        Begin();Press();assert(AKZ_V2.state=="QUOTING")
        Stop();assert(not AKZ_V2.running and AKZ_V2.state=="DRAINING")
        local sent=#QUERIES;Press();Advance(.1)
        Fire("COMMODITY_PRICE_UPDATED",50,50);Advance(0)
        assert(AKZ_V2.state=="STOPPED" and CONFIRMED==0 and Counts().cancelled==1)
        Advance(10);assert(#QUERIES==sent,"late price after STOP cannot restart/confirm")
        Begin();Quote();Press();Stop()
        assert(not AKZ_V2.running and AKZ_V2.state=="CONFIRMING")
        Advance(6.01)
        assert(AKZ_V2.state=="BLOCKED" and Counts().unknown==1 and Counts().fail==0)
        local attempts=#AKZ_DIAG.runtime.session.attempts
        akzSNIPERF11Button.scripts.OnClick();Press()
        assert(#AKZ_DIAG.runtime.session.attempts==attempts and CONFIRMED==1,"no retry of unknown outcome")
        Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,1);Advance(0)
        assert(Counts().unknown==0 and Counts().buy==1 and AKZ_V2.state=="STOPPED")
    ''')
    h=host()
    h.execute(r'''
        Begin();Quote();Press();Fire("AUCTION_HOUSE_CLOSED")
        Advance(6.01);assert(Counts().unknown==1 and CONFIRMED==1)
        Fire("COMMODITY_PURCHASED",2592,1);assert(Counts().buy==1 and Counts().unknown==0)
    ''')
    print('PASS: STOP in flight, late quote cancellation, stop/close after confirm, unknown blocking and late-result reconciliation')

def transport_and_scopes():
    h=host()
    h.execute(r'''
        BROWSE={};READY=false
        akzSNIPERF11Button.scripts.OnClick();Advance(.19)
        assert(#QUERIES==0)
        READY=true;Fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY");Advance(0)
        assert(#QUERIES==1)
        Fire("AUCTION_HOUSE_BROWSE_FAILURE");Fire("AUCTION_HOUSE_BROWSE_FAILURE")
        assert(AKZ_V2.transport.stats.failed==1,"one failure per owned query")
        local sent=#QUERIES;Stop();Advance(10);assert(#QUERIES==sent)
        READY=false;akzSNIPERF11Button.scripts.OnClick();Advance(20.5)
        assert(#QUERIES==sent,"readiness polling never sends when busy")
        Stop();Advance(10);assert(#QUERIES==sent)
    ''')
    for scope in [1,2,3,4,5,6,12]:
        h=host()
        h.globals().SCOPE=scope
        h.execute(r'''
            local items=AKZ_SCAN.DefaultItems()
            akzSNIPERDB.scanItemLimit=SCOPE;akzSNIPERDB.scanItemIDs={}
            if SCOPE<12 then for i=1,SCOPE do akzSNIPERDB.scanItemIDs[i]=items[i].id end end
            Fire("ADDON_LOADED","akzSNIPER")
            BROWSE={};for _,it in ipairs(items) do BROWSE[#BROWSE+1]={itemKey={itemID=it.id},minPrice=99999,totalQuantity=5} end
            akzSNIPERF11Button.scripts.OnClick()
            assert(#QUERIES[1].keys==(SCOPE==12 and 12 or SCOPE),"exact query scope")
            Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(.11)
            local j=AKZ_V2.transport.job
            assert(j and j.kind=="DETAIL")
            if SCOPE==12 then assert(j.ids[1]==2592,"wide mode priority")
            else local valid=false;for _,id in ipairs(akzSNIPERDB.scanItemIDs) do if id==j.ids[1] then valid=true end end;assert(valid) end
            Stop()
        ''')
    h=host()
    h.execute(r'''
        local t=AKZ_V2.transport
        for i=1,90 do t.times[i]=NOW end
        BROWSE={{itemKey={itemID=2592},minPrice=9999,totalQuantity=1}}
        akzSNIPERF11Button.scripts.OnClick();Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(.11)
        assert(#QUERIES==1,"detail rolling quota prevents 91st detail")
        Stop();Advance(61);assert(#QUERIES==1,"quota wake cannot outlive stopped session")
    ''')
    print('PASS: shared/owned failure distinction, readiness wake, stale timer cancellation, scopes 1-6/12 and rolling detail budget')

def ui_persistence():
    h=host()
    h.execute(r'''
        local db=akzSNIPERDB
        local items,settings=AKZ_SCAN.DefaultItems()
        local profile=assert(AKZ_PROFILES.Save(db,"TELAS",items,settings,1,false))
        local oldTotals=db.purchaseTotals;local oldDiagnostics=db.purchaseDiagnostics
        Fire("ADDON_LOADED","akzSNIPER")
        assert(db.purchaseTotals==oldTotals and db.purchaseDiagnostics==oldDiagnostics and db.profiles)
        AKZ_LL.openProfiles();assert(akzSNIPERProfilesFrame:IsShown());akzSNIPERProfilesFrame:Hide()
        for name in pairs(SlashCmdList) do assert(name=="AKZSNIPER","solo /akz: "..name) end
        AKZ_MINIMAP.SetShown(false);assert(akzSNIPERDB.minimap.hide==true and not AKZ_MINIMAP.IsShown(),"icono oculto desde Opciones")
        AKZ_MINIMAP.SetShown(true);assert(akzSNIPERDB.minimap.hide==false and AKZ_MINIMAP.IsShown(),"icono visible desde Opciones")
        local lib=LibStub("LibDBIcon-1.0");local b=lib:GetMinimapButton("akzSNIPER")
        assert(b and b.movable and b.scripts.OnDragStart and b.scripts.OnDragStop)
        Begin()
        local driver
        for _,f in ipairs(FRAMES) do if f.scripts.OnUpdate and not f:GetName() then f.scripts.OnUpdate(f,.1) end end
        assert(_G.akzSNIPERExternalSignal==nil,"1.0.33: no external bridge squares")
        akzSNIPERCandidateDashboard:Hide()
        for _,f in ipairs(FRAMES) do if f.scripts.OnUpdate and not f:GetName() then f.scripts.OnUpdate(f,.1) end end
        assert(not AKZ_V2.running,"closing the window stops the engine")
        Fire("PLAYER_LOGOUT")
        assert(AKZ_DIAG.runtime.session.endedAt)
    ''')
    print('PASS: preserved profiles/history/diagnostics/minimap, no external bridge and dashboard-close shutdown')

def replay_recorded_attempts():
    store=json.loads((ROOT/'tests/session_205_diagnostics.json').read_text(encoding='utf-8'))
    count=0;strict=0
    for session in store['sessions']:
        for record in session.get('attempts',[]):
            h=host('akzSNIPERDB={fastSummaryBuy=false,scanItemLimit=1,scanItemIDs={2592},minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
            # Only plain captured market/price data enters the replay.
            q=h.table_from({k:record[k] for k in ['itemID','requested','observed','ceiling','quoteUnit','quoteTotal','status']})
            h.globals().R=q
            h.execute(r'''
                local c={scope=1,ids={R.itemID},targets={[R.itemID]={enabled=true,max=R.ceiling}},priority=R.itemID,
                    fast=false,maxUnits=R.requested,budget=10000000,floor=1000,interval=1}
                function GetMoney() return 100000000 end
                BROWSE={{itemKey={itemID=R.itemID},minPrice=R.observed,totalQuantity=R.requested}}
                DETAILS[R.itemID]={{unitPrice=R.observed,quantity=R.requested,numOwnerItems=0,auctionID=999}}
                assert(AKZ_V2:Start(c))
                Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(.11)
                Fire("COMMODITY_SEARCH_RESULTS_UPDATED",R.itemID);Advance(0)
                assert(AKZ_V2.state=="ARMED")
                Press();Fire("COMMODITY_PRICE_UPDATED",R.quoteUnit,R.quoteTotal);Advance(0)
                -- 2.3.0 strict lots: a multi-unit quote above the verified units' exact
                -- total is rejected even when its average is under the maximum.
                if R.status=="QUOTE REJECTED" or (R.requested>1 and R.quoteTotal>R.observed*R.requested) then
                    STRICT_CHANGED=(R.status~="QUOTE REJECTED")
                    assert(CONFIRMED==0 and Record().status=="QUOTE REJECTED")
                else
                    STRICT_CHANGED=false
                    assert(AKZ_V2.state=="READY")
                    Press();for i=1,20 do Press() end
                    Fire("COMMODITY_PRICE_UPDATED",R.quoteUnit,R.quoteTotal)
                    if R.status=="RECEIPT CONFIRMED" then
                        Fire("COMMODITY_PURCHASED",R.itemID,R.requested);Fire("COMMODITY_PURCHASE_SUCCEEDED")
                    else
                        Fire(R.status=="SERVER SUCCESS" and "COMMODITY_PURCHASE_SUCCEEDED" or "COMMODITY_PURCHASE_FAILED")
                        if R.status=="SERVER SUCCESS" then Fire("COMMODITY_PURCHASED",R.itemID,R.requested) end
                    end
                    assert(CONFIRMED==1 and Record().status==R.status)
                end
                AKZ_V2:Stop("Replay ended")
            ''')
            count+=1
            strict+=int(bool(h.globals().STRICT_CHANGED))
    assert count==205,count
    print(f'PASS: replay of all {count} recorded attempts; {strict} mixed-tier lots now rejected by the strict 2.3.0 rule; one-confirm invariant kept')

def synchronous_and_ambiguous():
    h=host()
    h.execute(r'''
        C_AuctionHouse.StartCommoditiesPurchase=function(id,n)
            QUOTED=QUOTED+1;LAST_ID=id;LAST_N=n;NATIVE_DURATION=30
            Fire("COMMODITY_PRICE_UPDATED",50,n*50)
        end
        C_AuctionHouse.ConfirmCommoditiesPurchase=function(id,n)
            CONFIRMED=CONFIRMED+1
            Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",id,n)
        end
        Begin();Press();assert(AKZ_V2.state=="READY")
        Press();Advance(0)
        assert(CONFIRMED==1 and Counts().buy==1)
        assert(#QUERIES==2,"ACK and receipt cannot create duplicate scan resumes")
        Stop()
    ''')
    h=host()
    h.execute(r'''
        Begin();Quote()
        C_AuctionHouse.ConfirmCommoditiesPurchase=function() CONFIRMED=CONFIRMED+1;error("injected API exception") end
        Press();assert(AKZ_V2.state=="BLOCKED" and Counts().unknown==1 and Counts().fail==0)
        Fire("COMMODITY_PURCHASED",2592,1)
        assert(Counts().buy==1 and Counts().unknown==0 and CONFIRMED==1)
    ''')
    h=host()
    h.execute(r'''
        Begin();Quote();Press()
        Fire("COMMODITY_PURCHASE_SUCCEEDED");Advance(0)
        NATIVE_DURATION=0;Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(.11)
        Quote();Press();Fire("COMMODITY_PURCHASE_SUCCEEDED");Advance(0)
        Fire("COMMODITY_PURCHASED",2592,1)
        assert(Counts().buy==2 and akzSNIPERDB.purchaseTotals.units==0,"two unreceived same-item purchases: do not guess receipt ownership")
        Stop()
    ''')
    print('PASS: synchronous native events, single resume after ACK+receipt, API exceptions and ambiguous late receipt handling')

def ui_controls_and_malformed_data():
    h=host()
    h.execute(r'''
        -- Existing action/quantity window edits the same persisted settings.
        for _,f in ipairs(FRAMES) do if f:GetText()=="Opciones" and f.scripts.OnClick then f.scripts.OnClick();break end end
        assert(akzSNIPERPreferencesFrame:IsShown())
        akzSNIPERFastSummaryToggle:SetChecked(false)
        for _,f in ipairs(FRAMES) do if f:GetParent()==akzSNIPERPreferencesFrame and f:GetText()=="Guardar" then f.scripts.OnClick();break end end
        assert(akzSNIPERDB.fastSummaryBuy==false and akzSNIPERDB.buyMaxUnits==200)
        akzSNIPERPreferencesFrame:Hide()
        Begin();Quote();assert(LAST_N==20,"saved lot mode reaches new engine")
        Stop();Advance(.1)
        local before=#MESSAGES;Advance(5)
        assert(#MESSAGES==before,"recovery/status never chat-spams")
        local P=AKZ_POLICY
        assert(not P.Whole(0/0) and not P.Whole(math.huge) and not P.Whole(-1))
        local c={scope=1,ids={1},targets={[1]={enabled=true,max=100}},priority=1,fast=true,maxUnits=200,budget=1000,floor=1000,interval=1}
        assert(P.Config(c))
        local q={quantity=2,ceiling=100,budget=1000}
        assert(not P.Quote(c,q,0/0,10,100000))
        assert(not P.Quote(c,q,100,201,100000))
        assert(not P.Quote(c,q,100,200,1199))
        local key=P.DetailKey({{unitPrice=50,quantity=3,numOwnerItems=0,auctionID=100}},50)
        assert(key=="100")
        local rejected={key=key,price=50,qty=3,untilAt=NOW+3}
        assert(P.SameRejected(rejected,"100",50,3,NOW+1))
        assert(not P.SameRejected(rejected,"101",50,3,NOW+1))
        assert(not P.SameRejected(rejected,nil,50,3,NOW+1))
        assert(not P.SameRejected(rejected,"100",50,3,NOW+3))
        for cash=900,2000,11 do
            for price=1,101,7 do
                local n=P.Quantity(c,1,price,9999,cash)
                assert(n>=0 and n<=200)
                if n>0 then assert(price<=100 and n*price<=1000 and cash-n*price>=1000) end
            end
        end
        local function plain(v,stack)
            local kind=type(v)
            assert(kind=="nil" or kind=="string" or kind=="number" or kind=="boolean" or kind=="table")
            if kind~="table" then return end
            assert(not stack[v],"cyclic runtime state in SavedVariables")
            stack[v]=true;for k,value in pairs(v) do plain(k,stack);plain(value,stack) end;stack[v]=nil
        end
        plain(akzSNIPERDB,{})
    ''')
    print('PASS: existing preference controls use v2, recovery chat stays quiet, malformed data and generated affordability cases')

def latency_regressions():
    h=host()
    h.execute(r'''
        local clock=0
        function debugprofilestop() clock=clock+2.5;return clock end
        akzSNIPERF11Button.scripts.OnClick()
        akzSNIPERPurchaseAction:Disable()
        Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
        assert(AKZ_V2.state=="ARMED" and akzSNIPERPurchaseAction:IsEnabled(),"input enabled before delayed paint")
        assert(QUOTED==0,"enabling input cannot purchase")
        Advance(.11);Press()
        local r=Record()
        assert(r.context.uiLastMs==2.5 and r.context.summaryAge>=0,"render CPU and detection timings are data")
        akzSNIPERPurchaseAction:Disable()
        Fire("COMMODITY_PRICE_UPDATED",50,50)
        assert(AKZ_V2.state=="READY" and akzSNIPERPurchaseAction:IsEnabled(),"confirmation does not wait for repaint")
        assert(CONFIRMED==0);Press();assert(CONFIRMED==1)
        Stop()
    ''')
    for priority_price in [999,50]:
        h=host('akzSNIPERDB={scanItemLimit=12,widePriorityItemID=4306,fastSummaryBuy=true,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
        h.globals().PRIORITY_PRICE=priority_price
        h.execute(r'''
            BROWSE={{itemKey={itemID=2592},minPrice=50,totalQuantity=200},
                {itemKey={itemID=4306},minPrice=PRIORITY_PRICE,totalQuantity=200}}
            akzSNIPERF11Button.scripts.OnClick();Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(0)
            assert(QUERIES[2].kind=="detail")
            if PRIORITY_PRICE>100 then
                assert(QUERIES[2].id==2592,"qualifying secondary must precede above-limit priority")
                DETAILS[2592]={{unitPrice=999,quantity=20}}
                Fire("COMMODITY_SEARCH_RESULTS_UPDATED",2592);Advance(0)
                assert(QUERIES[3].id==4306,"priority retained if detected offer is gone")
            else assert(QUERIES[2].id==4306,"priority wins when its summary also qualifies") end
            Stop()
        ''')
    h=host()
    h.execute(r'''
        READY=false
        akzSNIPERF11Button.scripts.OnClick();Advance(.3)
        READY=true;Fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY");Advance(0)
        local wait
        for _,e in ipairs(AKZ_DIAG.runtime.session.events) do if e.name=="V2_SEARCH_WAIT" and e.b=="NATIVE_READY" then wait=e.c end end
        assert(wait and math.abs(wait-.3)<.001,"native readiness waits attributed separately")
        Stop()
    ''')
    print('PASS: immediate input availability, render CPU metadata, wide opportunity-first order and explicit native-wait telemetry')

def main():
    lifecycle()
    safety_and_lots()
    cancellation_and_unknown()
    transport_and_scopes()
    ui_persistence()
    replay_recorded_attempts()
    synchronous_and_ambiguous()
    ui_controls_and_malformed_data()
    latency_regressions()
    from verify_failures import main as verify_failure_fixes
    verify_failure_fixes(host)
    from verify_instant import main as verify_instant_confirm
    verify_instant_confirm(host)
    from verify_competitive import main as verify_competitive_scan
    verify_competitive_scan(host)
    from verify_strict import main as verify_strict_lots
    verify_strict_lots(host)
    from verify_poll import main as verify_quote_poll
    verify_quote_poll(host)
    from verify_ui32 import main as verify_ui32
    verify_ui32(host)
    from verify_todos import main as verify_todos
    verify_todos(host)

if __name__=='__main__':
    main()
