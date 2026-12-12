"""3.0.0 continuous quote: every player input quotes one unit; the quote is the search.
Simulated client only: no game process, no real inputs, no real purchases."""

POLL = ('akzSNIPERDB={scanItemLimit=2,scanItemIDs={2592,4306},fastSummaryBuy=false,autoConfirmQuote=true,'
        'competitiveScan=true,quotePoll=true,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')


def poll_basics(host):
    h = host(POLL)
    h.execute('''
        akzSNIPERF11Button.scripts.OnClick()
        assert(AKZ_V2.running and AKZ_V2.state=="ARMED" and #QUERIES==0,"no searches: the quote is the search")
        Advance(10);assert(QUOTED==0,"timers never start a quote")
        assert(akzSNIPERPurchaseAction:IsEnabled(),"purchase key live while polling (a disabled button ignores the key)")
        local before=Counts().fail
        -- first input quotes object 1; dearer than its maximum -> cancelled, not a FAIL
        local c=CANCELLED
        Press();assert(QUOTED==1 and LAST_ID==2592 and LAST_N==1)
        Press();Press();assert(QUOTED==1,"inputs while a quote is pending are ignored")
        Fire("COMMODITY_PRICE_UPDATED",245,245);Advance(0)
        assert(CONFIRMED==0 and CANCELLED>c and Counts().fail==before and AKZ_V2.state=="ARMED","dear poll is free and silent")
        assert(AKZ_V2.poll.rejects==1)
        Advance(.2);assert(akzSNIPERPurchaseAction:IsEnabled(),"still live after a repaint")
        -- next input rotates to object 2
        Press();assert(QUOTED==2 and LAST_ID==4306)
        Fire("COMMODITY_PRICE_UNAVAILABLE");Advance(0)
        assert(CONFIRMED==0 and AKZ_V2.state=="ARMED")
        Stop()
    ''')
    print('PASS: continuous quote: no searches, one quote per input, dear quotes cancelled silently, rotation')


def poll_win_then_rest(host):
    h = host(POLL)
    h.execute('''
        akzSNIPERF11Button.scripts.OnClick()
        Press();assert(LAST_ID==2592 and LAST_N==1)
        Fire("COMMODITY_PRICE_UPDATED",50,50)
        assert(CONFIRMED==1 and LAST_N==1,"price within the maximum confirms in the same event")
        assert(Record().context.acquisition=="QUOTE_POLL","attempt recorded only once it is a real buy")
        Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,1);Advance(0)
        assert(not AKZ_V2.transport.job,"no listing read: the lot grows by quoting")
        assert(AKZ_V2.ramp and AKZ_V2.ramp.qty==4 and AKZ_V2.ramp.price==50,"x1 -> x4")
        -- 4 units, total exactly 4 x 50 -> bought
        Press();assert(LAST_ID==2592 and LAST_N==4)
        Fire("COMMODITY_PRICE_UPDATED",50,200);assert(CONFIRMED==2 and LAST_N==4)
        assert(Record().context.acquisition=="QUOTE_RAMP")
        Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,4);Advance(0)
        assert(AKZ_V2.ramp.qty==8,"x4 -> x8")
        -- 8 units: only 7 left at 50, the 8th at 120 -> 470 > 400: refused, nothing bought
        local c=CANCELLED
        Press();assert(LAST_N==8)
        Fire("COMMODITY_PRICE_UPDATED",58,470);Advance(0)
        assert(CONFIRMED==2 and CANCELLED>c and AKZ_V2.ramp and AKZ_V2.ramp.qty==4,"a dearer lot is never bought; 1.0.26: halved to x4")
        local tr=AKZ_V2.poll.trail.steps
        assert(#tr==3 and tr[1].qty==1 and tr[2].qty==4 and tr[3].qty==8 and tr[3].result=="caro","trail x1 ok > x4 ok > x8 caro")
        local joined=table.concat(MESSAGES," | ")
        assert(not joined:find("mas caro"),"3.2: lot steps are shown next to the name, not in chat")
        Press();assert(LAST_ID==2592 and LAST_N==4,"retries x4 of the same object")
        Fire("COMMODITY_PRICE_UPDATED",50,200);assert(CONFIRMED==3)
        Fire("COMMODITY_PURCHASE_SUCCEEDED");Fire("COMMODITY_PURCHASED",2592,4);Advance(0)
        assert(AKZ_V2.ramp and AKZ_V2.ramp.qty==4,"does not grow past the halved size")
        Press();assert(LAST_N==4);Fire("COMMODITY_PRICE_UPDATED",80,300);Advance(0)
        assert(AKZ_V2.ramp and AKZ_V2.ramp.qty==2,"x4 dearer -> x2")
        Press();assert(LAST_N==2);Fire("COMMODITY_PRICE_UPDATED",90,180);Advance(0)
        assert(not AKZ_V2.ramp and CONFIRMED==3,"x2 dearer: back to one unit")
        -- next input re-quotes ONE unit of the same object
        Press();assert(LAST_ID==2592 and LAST_N==1)
        Fire("COMMODITY_PRICE_UPDATED",50,50);assert(CONFIRMED==4)
        Fire("COMMODITY_PURCHASE_FAILED");Advance(0)
        assert(not AKZ_V2.ramp,"a lost race does not start a lot")
        Press();assert(LAST_ID==2592 and LAST_N==1,"3.5.4: a lost race re-quotes the same object")
        Stop()
    ''')
    h = host('akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},fastSummaryBuy=false,autoConfirmQuote=true,'
             'competitiveScan=true,quotePoll=true,minGoldBalanceCopper=0,buySpendCap=230,buyMaxUnits=200}')
    h.execute('''
        akzSNIPERF11Button.scripts.OnClick()
        Press();Fire("COMMODITY_PRICE_UPDATED",50,50);Fire("COMMODITY_PURCHASE_SUCCEEDED");Advance(0)
        Press();assert(LAST_N==4,"budget 230 allows 4 x 50");Fire("COMMODITY_PRICE_UPDATED",50,200);Fire("COMMODITY_PURCHASE_SUCCEEDED");Advance(0)
        assert(not AKZ_V2.ramp or AKZ_V2.ramp.qty<=4,"never beyond budget / price")
        Stop()
    ''')
    print('PASS: growing lot x1-x4-x8 at the won unit price; dearer lot refused; back to one unit; budget caps the size')


def poll_failures(host):
    h = host(POLL)
    h.execute('''
        akzSNIPERF11Button.scripts.OnClick()
        Press();assert(QUOTED==1)
        Advance(3.1);assert(AKZ_V2.poll.pending and AKZ_V2.poll.pending.stale,"slow quote stays pending")
        Press();assert(QUOTED==1,"no second quote while one is unanswered")
        Advance(7);assert(not AKZ_V2.poll.pending and AKZ_V2.poll.lost==1,"released after 10 s")
        Press();assert(QUOTED==2)
        Fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED");Advance(0)
        assert(not AKZ_V2.poll.pending and AKZ_V2.poll.lost==2,"dropped native message released at once")
        Press();assert(QUOTED==3)
        local c=CANCELLED;Stop();assert(CANCELLED>c and not AKZ_V2.poll.pending,"STOP cancels a pending quote")
        Fire("COMMODITY_PRICE_UPDATED",50,50);assert(CONFIRMED==0,"late answer after STOP never confirms")
    ''')
    h = host('akzSNIPERDB={scanItemLimit=1,scanItemIDs={2592},fastSummaryBuy=false,autoConfirmQuote=true,'
             'competitiveScan=true,quotePoll=true,minGoldBalanceCopper=0,buySpendCap=100,buyMaxUnits=200}')
    h.execute('''
        akzSNIPERF11Button.scripts.OnClick()
        Press();Fire("COMMODITY_PRICE_UPDATED",120,120)
        assert(CONFIRMED==0,"maximum per unit still applies (Wool max 150, budget 100)")
        Stop()
    ''')
    h = host(POLL)
    h.execute('''
        akzSNIPERF11Button.scripts.OnClick()
        Press();Fire("COMMODITY_PRICE_UPDATED",50,50);assert(CONFIRMED==1)
        Fire("COMMODITY_PURCHASE_FAILED");Advance(0)
        assert(Record().status=="SERVER FAILED")
        Advance(.1);assert(AKZ_V2.state=="ARMED" and not AKZ_V2.transport.job,"lost race: straight back to quoting")
        -- 3.5.4 the next input re-quotes the SAME object (one unit), not the next one
        Press();assert(QUOTED==2 and LAST_ID==2592 and LAST_N==1,"retry same object after a lost race")
        Fire("COMMODITY_PRICE_UPDATED",50,50);Fire("COMMODITY_PURCHASE_FAILED");Advance(.1)
        Press();assert(QUOTED==3 and LAST_ID==2592,"second retry")
        Fire("COMMODITY_PRICE_UPDATED",50,50);Fire("COMMODITY_PURCHASE_FAILED");Advance(.1)
        Press();assert(QUOTED==4 and LAST_ID==4306,"after 2 retries in a row it rotates again")
        Fire("COMMODITY_PRICE_UNAVAILABLE");Advance(.1)
        -- a won retry resets the counter
        Press();Fire("COMMODITY_PRICE_UPDATED",50,50);Fire("COMMODITY_PURCHASE_FAILED");Advance(.1)
        local lost=LAST_ID
        Press();assert(LAST_ID==lost,"retry");Fire("COMMODITY_PRICE_UPDATED",50,50);Fire("COMMODITY_PURCHASE_SUCCEEDED");Advance(.1)
        assert(AKZ_V2.poll.retryFails==0)
        Stop()
    ''')
    print('PASS: continuous quote handles timeouts, dropped messages, STOP, limits and lost races; a lost race retries the same object (max 2)')


def poll_no_misattribution(host):
    # Session 42: a slow Thick Leather quote was given up after 3 s, new quotes
    # went out, and a Mageweave price (384) was read as Thick Leather's.
    h = host(POLL)
    h.execute('''
        akzSNIPERF11Button.scripts.OnClick()
        Press();assert(QUOTED==1 and LAST_ID==2592)
        Fire("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
        Advance(3.1);Press();Press();assert(QUOTED==1,"blocked while our quote is unanswered")
        -- the late answer arrives with a tempting price: discarded, never confirmed
        Fire("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED");Fire("COMMODITY_PRICE_UPDATED",50,50);Advance(0)
        assert(CONFIRMED==0 and not AKZ_V2.poll.pending,"late price discarded")
        Press();assert(QUOTED==2 and LAST_ID==4306,"next object quoted only after the answer")
        Fire("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT");Fire("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
        Fire("COMMODITY_PRICE_UPDATED",999,999);Advance(0)
        -- a queued message from anything else also blocks a new quote
        Fire("AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED");Press();assert(QUOTED==2,"queued message blocks")
        Fire("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT");Press();assert(QUOTED==2,"in-flight message blocks")
        Fire("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED");Press();assert(QUOTED==3,"free again")
        -- a dropped queued quote releases at once
        Fire("AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED");Fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED");Advance(0)
        assert(not AKZ_V2.poll.pending);Press();assert(QUOTED==4)
        Stop()
    ''')
    print('PASS: one native message at a time; late prices are discarded and never confirmed')


def main(host):
    poll_basics(host)
    poll_win_then_rest(host)
    poll_failures(host)
    poll_no_misattribution(host)
