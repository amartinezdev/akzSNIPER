"""Regressions from saved sessions 11/12; no game process or real inputs."""
import json
from pathlib import Path
from lupa.lua51 import LuaRuntime

ROOT = Path(__file__).resolve().parents[1]


def rejected_identity(host):
    captured = json.loads((ROOT / 'tests/session_204_diagnostics.json').read_text(encoding='utf-8'))
    records = captured['sessions'][-1]['attempts']
    rejected, repeated = records[7], records[8]
    a, b = rejected['context']['detailRows'][0], repeated['context']['detailRows'][0]
    assert a['auctionID'] == b['auctionID'] and a['quantity'] != b['quantity']
    h = host()
    h.globals().KEY = str(a['auctionID'])
    h.globals().PRICE = a['price']
    h.globals().BEFORE = a['quantity']
    h.globals().AFTER = b['quantity']
    h.execute('''
        local rejected={key=KEY,price=PRICE,qty=BEFORE,untilAt=3}
        assert(AKZ_POLICY.SameRejected(rejected,KEY,PRICE,AFTER,1.944),
            "captured rejected ID must stay blocked when quantity changes from 19 to 70")
        assert(not AKZ_POLICY.SameRejected(rejected,KEY.."1",PRICE,AFTER,1.944),"new ID is a new offer")
        assert(not AKZ_POLICY.SameRejected(rejected,KEY,PRICE-1,AFTER,1.944),"improved price is eligible")
        assert(not AKZ_POLICY.SameRejected(rejected,nil,PRICE,AFTER,1.944),"missing identity cannot suppress an offer")
        assert(not AKZ_POLICY.SameRejected(rejected,KEY,PRICE,AFTER,3),"cooldown expires")
    ''')


def fresh_detail_api(host):
    h = host('akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},fastSummaryBuy=false,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
    h.execute('''
        C_AuctionHouse.HasSearchResults=function(key) return key.itemID==2592 end
        C_AuctionHouse.RefreshCommoditySearchResults=function(id)
            QUERIES[#QUERIES+1]={kind="refresh",id=id,at=NOW}
        end
        Begin()
        assert(QUERIES[2].kind=="detail", "2.3.1: cached results are re-queried, never refreshed from stale cache")
        Stop()
    ''')
    for available in [False, True]:
        h = host('akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},fastSummaryBuy=false,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
        h.globals().HAS_REFRESH = available
        h.execute('''
            C_AuctionHouse.HasSearchResults=function() return false end
            if HAS_REFRESH then C_AuctionHouse.RefreshCommoditySearchResults=function() error("uncached refresh") end end
            Begin();assert(QUERIES[2].kind=="detail", "initial search and legacy client fallback")
            Stop()
        ''')
    h = host('akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},fastSummaryBuy=false,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
    h.execute('''
        C_AuctionHouse.HasSearchResults=function() return true end
        C_AuctionHouse.RefreshCommoditySearchResults=nil
        Begin();assert(QUERIES[2].kind=="detail","cached results on a client without refresh API")
        Stop()
    ''')


def bounded_lot_recheck(host):
    h = host('akzSNIPERDB={scanItemLimit=1,scanItemIDs={4338},fastSummaryBuy=false,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
    h.execute('''
        BROWSE={{itemKey={itemID=4338},minPrice=298,totalQuantity=1000}}
        DETAILS[4338]={{unitPrice=298,quantity=19,auctionID=273564796}}
        Begin();Quote(372,7076);Advance(.51)
        assert(QUERIES[#QUERIES].kind=="detail" and QUERIES[#QUERIES].id==4338,
            "fresh detail follows a known lot result without a redundant browse")
        assert(QUOTED==1 and CONFIRMED==0,"rechecking cannot start a purchase")
        DETAILS[4338]={{unitPrice=298,quantity=70,auctionID=273564796}}
        Fire("COMMODITY_SEARCH_RESULTS_UPDATED",4338);Advance(0)
        assert(AKZ_V2.state~="ARMED" and #AKZ_DIAG.runtime.session.attempts==1,
            "the captured same-ID failed retry is suppressed")
        Advance(1.01)
        assert(QUERIES[#QUERIES].kind=="browse","one recheck cannot starve the other targets")
        Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(0)
        DETAILS[4338]={{unitPrice=298,quantity=70,auctionID=273564797}}
        Fire("COMMODITY_SEARCH_RESULTS_UPDATED",4338);Advance(0)
        assert(AKZ_V2.state=="ARMED" and AKZ_V2.candidate.quantity==70,"new lot retains its full permitted quantity")
        Quote(298,20860);Press()
        assert(CONFIRMED==1 and LAST_N==70)
        Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",4338,70);Advance(0)
        assert(QUERIES[#QUERIES].kind=="detail", "success also allows one fresh remaining-stock check")
        Stop();local sent=#QUERIES;Advance(10);assert(#QUERIES==sent)
        assert(akzSNIPERDB.fastSummaryBuy==false and akzSNIPERDB.buyMaxUnits==200)
    ''')
    h = host('akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},fastSummaryBuy=false,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
    h.execute('''
        Begin();Quote();Press();Stop();Fire("COMMODITY_PURCHASE_FAILED");Advance(10)
        assert(not AKZ_V2.running and #QUERIES==2,"stop prevents result-triggered rechecks")
    ''')
    h = host('akzSNIPERDB={scanItemLimit=12,widePriorityItemID=2592,fastSummaryBuy=false,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
    h.execute('''
        Begin();Quote(999,19980);Advance(.51)
        assert(QUERIES[#QUERIES].kind=="browse","wide mode keeps full scoped discovery")
        Stop()
    ''')


def native_errors(host):
    h = host()
    h.execute('''
        local count=#AKZ_DIAG.runtime.session.events
        Fire("UI_ERROR_MESSAGE",1,"unrelated gameplay message")
        assert(#AKZ_DIAG.runtime.session.events==count,"no error logging outside the addon session")
        Begin();Press();Fire("UI_ERROR_MESSAGE",45,"auction error text")
        local r=Record()
        assert(r.lastNativeError.code==45 and r.lastNativeError.text=="auction error text")
        assert(AKZ_V2.state=="QUOTING","a shared error is not guessed to be our purchase outcome")
        local page=AKZ_DIAG.Page(akzSNIPERDB,1,1,false,tostring)
        assert(table.concat(page," | "):find("auction error text",1,true))
        Stop()
    ''')


def candidate_cache_revalidation(host):
    config='akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},fastSummaryBuy=false,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}'
    h=host(config)
    h.execute('''
        Begin()
        DETAILS[2592]={{unitPrice=999,quantity=20,auctionID=102}}
        Press()
        assert(QUOTED==0 and CONFIRMED==0 and Counts().fail==0,"a locally vanished cheap tier cannot open a quote")
        assert(AKZ_V2.candidate==nil)
        Advance(0);assert(QUERIES[#QUERIES].kind=="detail","invalidation schedules a fresh read")
        Stop()
    ''')
    for available in [5,200]:
        h=host(config)
        h.globals().AVAILABLE=available
        h.execute('''
            Begin()
            DETAILS[2592]={{unitPrice=50,quantity=AVAILABLE+10,numOwnerItems=10,auctionID=102}}
            local sent=#QUERIES
            Press()
            assert(QUOTED==1 and LAST_N==math.min(20,AVAILABLE),"use remaining non-owned units, without expanding the armed lot")
            assert(#QUERIES==sent,"local validation adds no server query")
            Fire("COMMODITY_PRICE_UPDATED",50,LAST_N*50);Press()
            assert(CONFIRMED==1)
            Stop()
        ''')


def main(host):
    checks = [rejected_identity, fresh_detail_api, bounded_lot_recheck, native_errors, candidate_cache_revalidation]
    failures = []
    for check in checks:
        try:
            check(host)
            print('PASS: ' + check.__name__)
        except Exception as exc:
            failures.append(check.__name__)
            print('FAIL: ' + check.__name__ + ': ' + str(exc).split('stack traceback:')[0].strip())
    assert not failures, failures


if __name__ == '__main__':
    from verify_v2 import host
    main(host)
