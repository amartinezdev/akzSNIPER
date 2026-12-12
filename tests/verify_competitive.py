from pathlib import Path
from statistics import mean
from lupa.lua51 import LuaRuntime

ROOT=Path(__file__).resolve().parents[1]


def main(host):
    h=host('akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},fastSummaryBuy=false,autoConfirmQuote=true,competitiveScan=true,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
    h.execute('''
        akzSNIPERF11Button.scripts.OnClick()
        assert(QUERIES[1].kind=="detail","one selected lot needs no overview")
        Fire("COMMODITY_SEARCH_RESULTS_UPDATED",2592);Advance(0)
        assert(AKZ_V2.state=="ARMED" and AKZ_V2.candidate.quantity==20)
        Press();Fire("COMMODITY_PRICE_UPDATED",50,1000)
        assert(CONFIRMED==1 and LAST_N==20)
        Stop()
    ''')
    h=host('akzSNIPERDB={scanItemLimit=5,scanItemIDs={2589,2592,4306,4338,2318},fastSummaryBuy=false,competitiveScan=true,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
    h.execute('''
        local items=AKZ_SCAN.DefaultItems();BROWSE={}
        for _,it in ipairs(items) do BROWSE[#BROWSE+1]={itemKey={itemID=it.id},minPrice=99999,totalQuantity=100} end
        akzSNIPERF11Button.scripts.OnClick()
        for round=1,3 do
            Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(.51)
            assert(QUERIES[#QUERIES].kind=="browse","idle overview keeps all five current without a wasted detail")
        end
        Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(.51)
        assert(QUERIES[#QUERIES].kind=="detail","periodic independent depth probe retained")
        assert(QUOTED==0 and CONFIRMED==0)
        Stop();local sent=#QUERIES;Advance(10);assert(#QUERIES==sent)
    ''')
    print('PASS: direct one-item lots, faster five-item overviews, periodic depth fallback, native pacing and STOP')
    h=host('akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},scanCycleInterval=2,oneSecondScanTestApplied=true,fastSummaryBuy=false,competitiveScan=true,minGoldBalanceCopper=0}')
    h.execute('''
        DETAILS[2592]={{unitPrice=99999,quantity=20,auctionID=1}}
        akzSNIPERF11Button.scripts.OnClick()
        Fire("COMMODITY_SEARCH_RESULTS_UPDATED",2592)
        Advance(1.99);assert(#QUERIES==1,"explicit slow interval preserved")
        Advance(.02);assert(#QUERIES==2)
        Stop()
    ''')
    h=host('akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},fastSummaryBuy=false,competitiveScan=true,minGoldBalanceCopper=0}')
    h.execute('''
        INFO_READS=0
        C_AuctionHouse.GetAuctionInfoByID=function(id) INFO_READS=INFO_READS+1;assert(id==1);return {buyoutAmount=1000} end
        C_AuctionHouse.GetNumItemSearchResults=function() return 0 end
        C_AuctionHouse.PlaceBid=function() error("route probe must not bid") end
        DETAILS[2592]={{unitPrice=50,quantity=20,auctionID=1}}
        akzSNIPERF11Button.scripts.OnClick()
        Fire("AUCTION_HOUSE_NEW_RESULTS_RECEIVED",{itemID=4306})
        assert(AKZ_V2.transport.job and not AKZ_V2.transport.job.nativeAt)
        Fire("AUCTION_HOUSE_NEW_RESULTS_RECEIVED",{itemID=2592})
        assert(AKZ_V2.transport.job and AKZ_V2.transport.job.nativeAt==NOW,"timing signal cannot complete a search")
        Fire("COMMODITY_SEARCH_RESULTS_UPDATED",2592)
        assert(INFO_READS==1 and QUOTED==0 and CONFIRMED==0)
        Press();assert(INFO_READS==1,"metadata read is bounded per item")
        Stop()
    ''')
    print('PASS: explicit intervals preserved; optional cache timing and ID metadata cannot trigger a purchase')


if __name__=='__main__':
    from verify_v2 import host
    main(host)
