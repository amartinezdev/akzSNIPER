"""Forever event-driven confirmation; mocks never touch the running game."""
from pathlib import Path
import json


def main(host):
    config='akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},autoConfirmQuote=true,fastSummaryBuy=false,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}'
    h=host(config)
    h.execute('''
        Begin();Press();assert(QUOTED==1 and CONFIRMED==0)
        local received=NOW
        Fire("COMMODITY_PRICE_UPDATED",50,LAST_N*50)
        assert(CONFIRMED==1 and AKZ_V2.state=="CONFIRMING","valid quote confirms in the same callback")
        local r=Record()
        assert(r.confirmSource=="PRICE_EVENT" and r.confirmAt==r.quoteAt,"zero input/frame delay")
        for i=1,30 do Press();Fire("COMMODITY_PRICE_UPDATED",50,LAST_N*50) end
        Advance(.2);assert(CONFIRMED==1 and r.confirmCalls==1,"only one confirmation")
        Fire("COMMODITY_PURCHASED",2592,LAST_N);Fire("COMMODITY_PURCHASE_SUCCEEDED")
        assert(Counts().buy==1 and akzSNIPERDB.purchaseTotals.units==LAST_N)
        Stop()
    ''')
    for unit,total in [(151,3020),(51,1020),(50,1001),(0,0)]:
        h=host(config)
        h.globals().UNIT=unit;h.globals().TOTAL=total
        h.execute('''
            Begin();Press();Fire("COMMODITY_PRICE_UPDATED",UNIT,TOTAL)
            assert(CONFIRMED==0 and Record().status=="QUOTE REJECTED","unexpected totals cannot confirm")
            Stop()
        ''')
    for price,total,confirm in [(75,75,1),(151,151,0),(50,51,0)]:
        h=host(config)
        h.globals().PRICE=price;h.globals().TOTAL=total;h.globals().EXPECTED=confirm
        h.execute('''
            DETAILS[2592]={{unitPrice=50,quantity=1,auctionID=102}}
            Begin();assert(AKZ_V2.candidate.quantity==1 and not AKZ_V2.config.fast)
            Press();Fire("COMMODITY_PRICE_UPDATED",PRICE,TOTAL)
            assert(CONFIRMED==EXPECTED,"one remaining unit obeys configured ceiling, exact total and cash guards")
            Stop()
        ''')
    h=host(config)
    h.execute('''
        Fire("COMMODITY_PRICE_UPDATED",50,1000);assert(CONFIRMED==0,"foreign quote without our request")
        Begin();Press();Stop();Fire("COMMODITY_PRICE_UPDATED",50,1000);Advance(.1)
        assert(CONFIRMED==0 and not AKZ_V2.running,"STOP cancels pending automatic confirmation")
    ''')
    h=host(config)
    h.execute('''
        Begin();Press();function GetMoney() return 100 end
        Fire("COMMODITY_PRICE_UPDATED",50,LAST_N*50)
        assert(CONFIRMED==0 and Record().status=="QUOTE REJECTED","current cash is checked")
        Stop()
    ''')
    h=host(config)
    h.execute('''
        C_AuctionHouse.StartCommoditiesPurchase=function(id,n)
            QUOTED=QUOTED+1;LAST_ID=id;LAST_N=n;NATIVE_DURATION=30
            Fire("COMMODITY_PRICE_UPDATED",50,n*50)
        end
        C_AuctionHouse.ConfirmCommoditiesPurchase=function(id,n)
            CONFIRMED=CONFIRMED+1
            Fire("COMMODITY_PURCHASED",id,n);Fire("COMMODITY_PURCHASE_SUCCEEDED")
        end
        Begin();Press();Advance(0)
        assert(QUOTED==1 and CONFIRMED==1 and Counts().buy==1,"synchronous quote+confirm+receipt")
        Stop()
    ''')
    h=host(config)
    h.execute('''
        C_AuctionHouse.ConfirmCommoditiesPurchase=function() CONFIRMED=CONFIRMED+1;error("API error") end
        Begin();Press();Fire("COMMODITY_PRICE_UPDATED",50,LAST_N*50)
        assert(AKZ_V2.state=="BLOCKED" and Counts().unknown==1 and CONFIRMED==1)
        for i=1,20 do Press();Fire("COMMODITY_PRICE_UPDATED",50,LAST_N*50) end
        Advance(8);assert(CONFIRMED==1,"uncertain confirmation cannot be retried")
    ''')
    h=host(config)
    h.execute('''
        Begin();Press();AKZ_V2.quote.foreignMutation="StartCommoditiesPurchase"
        Fire("COMMODITY_PRICE_UPDATED",50,LAST_N*50)
        assert(CONFIRMED==0 and AKZ_V2.state=="BLOCKED" and not AKZ_V2.running,"a foreign quote cannot authorize our confirmation")
    ''')
    h=host()
    h.execute('''
        akzSNIPERDB.autoConfirmQuote=nil;Fire("ADDON_LOADED","akzSNIPER")
        assert(akzSNIPERDB.autoConfirmQuote==true,"new default enabled without changing lot configuration")
        for _,f in ipairs(FRAMES) do if f:GetText()=="Opciones" and f.scripts.OnClick then f.scripts.OnClick();break end end
        assert(akzSNIPERAutoConfirmToggle:GetChecked())
        akzSNIPERAutoConfirmToggle:SetChecked(false)
        for _,f in ipairs(FRAMES) do if f:GetParent()==akzSNIPERPreferencesFrame and f:GetText()=="Guardar" then f.scripts.OnClick();break end end
        akzSNIPERPreferencesFrame:Hide()
        Begin();Quote();assert(AKZ_V2.state=="READY" and CONFIRMED==0,"manual confirmation option remains usable")
        Press();assert(CONFIRMED==1 and Record().confirmSource=="SECOND_INPUT");Stop()
    ''')
    print('PASS: same-event confirmation, one initial input, unchanged lot size, total/cash guards, STOP, reentrant events and no duplicate confirm')
    replay_prices(host)


def replay_prices(host):
    root=Path(__file__).resolve().parents[1]
    data=json.loads((root/'tests/session_220_diagnostics.json').read_text(encoding='utf-8'))
    accepted,rejected=0,0
    for session in data['sessions']:
        for record in session.get('attempts') or []:
            h=host('akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},autoConfirmQuote=true,fastSummaryBuy=false,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
            h.globals().R=h.table_from({k:record[k] for k in ['itemID','requested','observed','ceiling','quoteUnit','quoteTotal']})
            expected=(record['quoteUnit']<=record['ceiling'] and record['quoteTotal']<=record['ceiling']*record['requested']
                      and (record['quoteUnit']==record['quoteTotal'] if record['requested']==1
                           else record['quoteTotal']<=record['observed']*record['requested']))
            h.globals().EXPECTED=expected
            h.execute('''
                function GetMoney() return 100000000 end
                local c={scope=1,ids={R.itemID},targets={[R.itemID]={enabled=true,max=R.ceiling}},priority=R.itemID,
                    fast=false,autoConfirm=true,maxUnits=R.requested,budget=10000000,floor=1000,interval=1}
                BROWSE={{itemKey={itemID=R.itemID},minPrice=R.observed,totalQuantity=R.requested}}
                DETAILS[R.itemID]={{unitPrice=R.observed,quantity=R.requested,auctionID=999}}
                assert(AKZ_V2:Start(c));Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(.11)
                Fire("COMMODITY_SEARCH_RESULTS_UPDATED",R.itemID);Advance(0)
                Press();Fire("COMMODITY_PRICE_UPDATED",R.quoteUnit,R.quoteTotal)
                assert(CONFIRMED==(EXPECTED and 1 or 0))
                if EXPECTED then assert(Record().confirmAt==Record().quoteAt) end
                for i=1,10 do Press() end
                assert(CONFIRMED<=1)
                Stop()
            ''')
            accepted+=int(expected);rejected+=int(not expected)
    assert accepted+rejected==256
    print(f'PASS: 256 captured server prices on immediate path: {accepted} accepted once, {rejected} rejected before confirm')


if __name__=='__main__':
    from verify_v2 import host
    main(host)
