"""2.3.0: strict full lots below the maximum and direct detail scanning for 1-2 objects.
Simulated client only: no game process, no real inputs, no real purchases."""

ONE = ('akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},fastSummaryBuy=false,autoConfirmQuote=true,'
       'competitiveScan=true,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
TWO = ('akzSNIPERDB={scanItemLimit=2,scanItemIDs={2592,4306},fastSummaryBuy=false,autoConfirmQuote=true,'
       'competitiveScan=true,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')


def full_ladder(host):
    h = host(ONE)
    h.execute('''
        -- Wool max 150: 5@50 + 10@80 + 10@140 are below the maximum; 200 is not.
        DETAILS[2592]={{unitPrice=200,quantity=100,numOwnerItems=0,auctionID=4},
            {unitPrice=50,quantity=5,numOwnerItems=0,auctionID=1},
            {unitPrice=80,quantity=12,numOwnerItems=2,auctionID=2},
            {unitPrice=140,quantity=10,numOwnerItems=0,auctionID=3},
            {unitPrice=150,quantity=3,numOwnerItems=3,auctionID=5}}
        akzSNIPERF11Button.scripts.OnClick()
        assert(QUERIES[1].kind=="detail")
        Fire("COMMODITY_SEARCH_RESULTS_UPDATED",2592);Advance(0)
        local c=AKZ_V2.candidate
        assert(AKZ_V2.state=="ARMED" and c.quantity==25,"every unit below max, own units excluded: "..tostring(c and c.quantity))
        assert(c.expected==5*50+10*80+10*140,"exact expected total")
        Press();assert(QUOTED==1 and LAST_N==25)
        Fire("COMMODITY_PRICE_UPDATED",98,2450)
        assert(CONFIRMED==1,"exact lot confirms in the price event")
        assert(Record().context.expectedTotal==2450)
        Stop()
    ''')
    h = host(ONE)
    h.execute('''
        DETAILS[2592]={{unitPrice=50,quantity=5,numOwnerItems=0,auctionID=1},{unitPrice=140,quantity=10,numOwnerItems=0,auctionID=3},
            {unitPrice=400,quantity=100,numOwnerItems=0,auctionID=9}}
        akzSNIPERF11Button.scripts.OnClick();Fire("COMMODITY_SEARCH_RESULTS_UPDATED",2592);Advance(0)
        assert(AKZ_V2.candidate.quantity==15)
        -- Someone took two of the 50c units: the server fills with dearer units.
        -- Average 145 is still under 150, but the strict rule refuses it.
        Press();Fire("COMMODITY_PRICE_UPDATED",145,2175)
        assert(CONFIRMED==0 and Record().status=="QUOTE REJECTED","never fill a lot with units the read did not verify")
        Stop()
    ''')
    print('PASS: strict ladder buys every unit under the maximum (cheapest first) and refuses mixed fills')


def limits(host):
    h = host('akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},fastSummaryBuy=false,autoConfirmQuote=true,'
             'competitiveScan=true,minGoldBalanceCopper=0,buySpendCap=1000,buyMaxUnits=200}')
    h.execute('''
        DETAILS[2592]={{unitPrice=50,quantity=5,numOwnerItems=0,auctionID=1},{unitPrice=80,quantity=50,numOwnerItems=0,auctionID=2}}
        akzSNIPERF11Button.scripts.OnClick();Fire("COMMODITY_SEARCH_RESULTS_UPDATED",2592);Advance(0)
        local c=AKZ_V2.candidate
        assert(c.quantity==14 and c.expected==970,"budget filled cheapest first: "..c.quantity.." "..c.expected)
        Stop()
    ''')
    h = host('akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},fastSummaryBuy=false,autoConfirmQuote=true,'
             'competitiveScan=true,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=7}')
    h.execute('''
        DETAILS[2592]={{unitPrice=50,quantity=5,numOwnerItems=0,auctionID=1},{unitPrice=80,quantity=50,numOwnerItems=0,auctionID=2}}
        akzSNIPERF11Button.scripts.OnClick();Fire("COMMODITY_SEARCH_RESULTS_UPDATED",2592);Advance(0)
        assert(AKZ_V2.candidate.quantity==7 and AKZ_V2.candidate.expected==410,"unit cap")
        Stop()
    ''')
    h = host('akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},fastSummaryBuy=false,autoConfirmQuote=true,'
             'competitiveScan=true,minGoldBalanceCopper=99000,buySpendCap=100000,buyMaxUnits=200}')
    h.execute('''
        DETAILS[2592]={{unitPrice=50,quantity=5,numOwnerItems=0,auctionID=1},{unitPrice=80,quantity=50,numOwnerItems=0,auctionID=2}}
        akzSNIPERF11Button.scripts.OnClick();Fire("COMMODITY_SEARCH_RESULTS_UPDATED",2592);Advance(0)
        local c=AKZ_V2.candidate
        assert(c.quantity==14 and 100000-c.expected>=99000,"gold reserve")
        Stop()
        local P=AKZ_POLICY
        local cfg={ids={1},targets={[1]={enabled=true,max=100}},maxUnits=200,budget=5000,floor=1000}
        for cash=900,9000,173 do
            local tiers={{price=30,qty=7},{price=60,qty=9},{price=100,qty=40},{price=101,qty=99}}
            local n,total,top=P.Fill(cfg,1,tiers,cash)
            assert(n>=0 and top<=100 and total<=5000 and (n==0 or cash-total>=1000))
        end
    ''')
    print('PASS: strict lots respect transaction budget, unit cap and gold reserve')


def direct_two(host):
    h = host(TWO)
    h.execute('''
        DETAILS[2592]={{unitPrice=999,quantity=5,numOwnerItems=0,auctionID=1}}
        DETAILS[4306]={{unitPrice=999,quantity=5,numOwnerItems=0,auctionID=2}}
        akzSNIPERF11Button.scripts.OnClick()
        local seen={}
        for i=1,6 do
            local j=AKZ_V2.transport.job
            assert(j and j.kind=="DETAIL","two objects: no overview in the purchase path")
            seen[#seen+1]=j.ids[1]
            Fire("COMMODITY_SEARCH_RESULTS_UPDATED",j.ids[1]);Advance(.6)
        end
        assert(seen[1]~=seen[2] and seen[1]==seen[3] and seen[2]==seen[4],"alternates the two objects")
        for _,q in ipairs(QUERIES) do assert(q.kind~="browse") end
        assert(QUOTED==0 and CONFIRMED==0)
        Stop();local sent=#QUERIES;Advance(10);assert(#QUERIES==sent)
    ''')
    h = host('akzSNIPERDB={scanItemLimit=3,scanItemIDs={2592,4306,4338},fastSummaryBuy=false,autoConfirmQuote=true,'
             'competitiveScan=true,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
    h.execute('''
        akzSNIPERF11Button.scripts.OnClick()
        assert(QUERIES[1].kind=="browse","three or more objects keep the shared overview")
        Stop()
    ''')
    print('PASS: 1-2 objects read details directly and alternate; 3+ keep the overview')


def partial_sale_and_detail_pacing(host):
    h = host(ONE)
    h.execute('''
        DETAILS[2592]={{unitPrice=50,quantity=20,numOwnerItems=0,auctionID=101}}
        akzSNIPERF11Button.scripts.OnClick();Fire("COMMODITY_SEARCH_RESULTS_UPDATED",2592);Advance(0)
        Press();Fire("COMMODITY_PRICE_UPDATED",60,1200)
        assert(Record().status=="QUOTE REJECTED" and CONFIRMED==0)
        Advance(0)
        local j=AKZ_V2.transport.job
        assert(j and j.kind=="DETAIL" and j.notBefore==0,"fresh detail is requested at once; only native/own pacing applies")
        Advance(.5);assert(j.sent)
        -- Another buyer took 12 units of the same listing: the remaining 8 are real.
        DETAILS[2592]={{unitPrice=50,quantity=8,numOwnerItems=0,auctionID=101}}
        Fire("COMMODITY_SEARCH_RESULTS_UPDATED",2592);Advance(0)
        assert(AKZ_V2.state=="ARMED" and AKZ_V2.candidate.quantity==8,"remainder of a partly sold listing is eligible immediately")
        Press();Fire("COMMODITY_PRICE_UPDATED",50,400)
        assert(CONFIRMED==1 and LAST_N==8)
        Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,8);Advance(0)
        Stop()
    ''')
    h = host(ONE)
    h.execute('''
        DETAILS[2592]={{unitPrice=50,quantity=20,numOwnerItems=0,auctionID=101}}
        akzSNIPERF11Button.scripts.OnClick();Fire("COMMODITY_SEARCH_RESULTS_UPDATED",2592);Advance(0)
        Press();Fire("COMMODITY_PRICE_UPDATED",60,1200);Advance(0)
        -- Unchanged data after a rejection is stale: keep the existing 3 s pause.
        Fire("COMMODITY_SEARCH_RESULTS_UPDATED",2592);Advance(0)
        assert(AKZ_V2.state~="ARMED","identical rejected listing still sleeps")
        Stop()
    ''')
    print('PASS: partly sold listings are retried at once; identical stale listings keep their pause')


def main(host):
    full_ladder(host)
    limits(host)
    direct_two(host)
    partial_sale_and_detail_pacing(host)
    first_unit_then_rest(host)
    detail_database_error(host)


THREE = ('akzSNIPERDB={scanItemLimit=3,scanItemIDs={2592,4306,4338},fastSummaryBuy=false,autoConfirmQuote=true,'
         'competitiveScan=true,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')


def first_unit_then_rest(host):
    h = host(THREE)
    h.execute('''
        BROWSE={{itemKey={itemID=2592},minPrice=50,totalQuantity=900},{itemKey={itemID=4306},minPrice=999,totalQuantity=9},
            {itemKey={itemID=4338},minPrice=999,totalQuantity=9}}
        DETAILS[2592]={{unitPrice=50,quantity=20,numOwnerItems=0,auctionID=1},{unitPrice=120,quantity=5,numOwnerItems=0,auctionID=2},
            {unitPrice=245,quantity=900,numOwnerItems=0,auctionID=3}}
        akzSNIPERF11Button.scripts.OnClick()
        Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(0)
        assert(#QUERIES==1,"no detail read before the first unit")
        local c=AKZ_V2.candidate
        assert(AKZ_V2.state=="ARMED" and c.quantity==1 and c.acquisition=="SUMMARY_1")
        Press();assert(LAST_N==1)
        Fire("COMMODITY_PRICE_UPDATED",50,50);assert(CONFIRMED==1,"first unit confirmed in the price event")
        Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,1);Advance(0)
        local j=AKZ_V2.transport.job
        assert(j and j.kind=="DETAIL" and j.ids[1]==2592,"fresh detail for the rest right after the first unit")
        Advance(.6);assert(j.sent)
        DETAILS[2592][1].quantity=19
        Fire("COMMODITY_SEARCH_RESULTS_UPDATED",2592);Advance(0)
        c=AKZ_V2.candidate
        assert(AKZ_V2.state=="ARMED" and c.quantity==24 and c.expected==19*50+5*120,"rest: every unit under the maximum")
        Press();Fire("COMMODITY_PRICE_UPDATED",60,1550)
        assert(CONFIRMED==2 and LAST_N==24)
        Stop()
    ''')
    h = host(THREE)
    h.execute('''
        BROWSE={{itemKey={itemID=2592},minPrice=50,totalQuantity=900}}
        akzSNIPERF11Button.scripts.OnClick();Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(0)
        Press();Fire("COMMODITY_PRICE_UPDATED",245,245)
        assert(CONFIRMED==0 and Record().status=="QUOTE REJECTED","a dearer first unit is never bought")
        Advance(.6)
        local j=AKZ_V2.transport.job
        assert(j and j.kind=="BROWSE","refused first unit proves nothing is under the maximum: no wasted detail")
        Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(.6)
        j=AKZ_V2.transport.job
        assert(QUOTED==1 and j and j.kind=="DETAIL","same lagging overview price is verified by detail, not quoted blind again")
        Stop()
    ''')
    h = host(THREE)
    h.execute('''
        BROWSE={{itemKey={itemID=2592},minPrice=50,totalQuantity=900,containsOwnerItem=true}}
        akzSNIPERF11Button.scripts.OnClick();Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(.6)
        local j=AKZ_V2.transport.job
        assert(j and j.kind=="DETAIL" and QUOTED==0,"own units in the overview go through the detail")
        Stop()
    ''')
    h = host(TWO)
    h.execute('''
        akzSNIPERF11Button.scripts.OnClick()
        assert(QUERIES[1].kind=="detail","two objects keep the direct detail scan")
        Stop()
    ''')
    print('PASS: 3+ objects quote the first unit at once, then buy the rest under the maximum; refusals and own units handled')


def detail_database_error(host):
    # Session 27: the server answered 102 detail reads with DatabaseError +
    # BROWSE_FAILURE ~0.1 s after the query. That answer must not cost 3 s + 2 s.
    h = host(TWO)
    h.execute('''
        DETAILS[2592]={{unitPrice=999,quantity=5,numOwnerItems=0,auctionID=1}}
        DETAILS[4306]={{unitPrice=999,quantity=5,numOwnerItems=0,auctionID=2}}
        akzSNIPERF11Button.scripts.OnClick()
        local first=AKZ_V2.transport.job
        Advance(.12);Fire("AUCTION_HOUSE_SHOW_ERROR",10);Fire("AUCTION_HOUSE_BROWSE_FAILURE")
        assert(AKZ_V2.transport.job~=first,"error answer ends the detail at once")
        assert(not AKZ_V2.transport.retryAt and AKZ_V2.transport.failures==0,"no backoff for an answered detail")
        Advance(.6)
        local j=AKZ_V2.transport.job
        assert(j and j.kind=="DETAIL" and j.sent and j.ids[1]~=first.ids[1],"next object read right away")
        -- repeated errors never stop the session
        for i=1,6 do local k=AKZ_V2.transport.job;Advance(.1);Fire("AUCTION_HOUSE_BROWSE_FAILURE");Advance(.6) end
        assert(AKZ_V2.running,"session keeps running")
        -- a real offer afterwards is still bought
        DETAILS[2592]={{unitPrice=50,quantity=4,numOwnerItems=0,auctionID=9}}
        for i=1,2 do local k=AKZ_V2.transport.job;if k and k.sent then Fire("COMMODITY_SEARCH_RESULTS_UPDATED",k.ids[1]);Advance(0) end;if AKZ_V2.state=="ARMED" then break end;Advance(.6) end
        assert(AKZ_V2.state=="ARMED" and AKZ_V2.candidate.quantity==4)
        Stop()
    ''')
    h = host(ONE)
    h.execute('''
        akzSNIPERF11Button.scripts.OnClick()
        Fire("AUCTION_HOUSE_BROWSE_FAILURE")
        assert(AKZ_V2.transport.job and AKZ_V2.transport.job.sent,"a failure in the same instant as the send is not our answer")
        Stop()
    ''')
    print('PASS: detail answered with a server error moves on at once, without backoff or stopping')
