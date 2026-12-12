"""2.4.2 TODOS (modo 12): se vigila todo y tu lista de prioridades va primero, en su orden."""
import sys, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from verify_v2 import host

SETUP = r'''
    ITEMS0=AKZ_SCAN.DefaultItems()
    local function has(id) for _,it in ipairs(ITEMS0) do if it.id==id then return true end end end
    assert(has(4338) and has(2592) and has(2589),"objetos de la prueba en la lista por defecto")
    function Browse(prices)
        BROWSE={}
        for _,it in ipairs(ITEMS0) do BROWSE[#BROWSE+1]={itemKey={itemID=it.id},minPrice=prices[it.id] or 99999,totalQuantity=5} end
        for _,it in ipairs(ITEMS0) do DETAILS[it.id]={{unitPrice=prices[it.id] or 99999,quantity=5,numOwnerItems=0,auctionID=it.id}} end
    end
    function Cycle()
        Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(.11)
        local j=AKZ_V2.transport.job
        assert(j and j.kind=="DETAIL","detalle tras la barrida")
        return j.ids[1]
    end
    function Finish(id) Fire("COMMODITY_SEARCH_RESULTS_UPDATED",id);Advance(0) end
'''

def main(h_factory=host):
    # 1. switching to TODOS keeps your list as the priority, in order
    h = h_factory('akzSNIPERDB={scanItemLimit=5,scanItemIDs={4338,2592,2589,4306,2318},widePriorityItemID=4306,minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
    h.execute(SETUP + r'''
        AKZ_SCAN.SetScanMode(akzSNIPERDB,12)
        local p=akzSNIPERDB.priorityItemIDs
        assert(#p==5 and p[1]==4338 and p[2]==2592 and p[5]==2318,"TODOS usa tu lista: "..table.concat(p,","))
        AKZ_SCAN.SetScanMode(akzSNIPERDB,5)
        assert(#akzSNIPERDB.scanItemIDs==5 and akzSNIPERDB.scanItemIDs[1]==4338,"al volver a 5 tu lista sigue igual")
    ''')
    print('PASS: TODOS toma tu lista (no la prioridad antigua) y al volver a 5 sigue igual')

    # 2. no offers: your list in turns (not always the same one)
    h = h_factory('akzSNIPERDB={scanItemLimit=12,scanItemIDs={4338,2592},minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
    h.execute(SETUP + r'''
        Browse({})
        akzSNIPERF11Button.scripts.OnClick()
        local a=Cycle();Finish(a);Advance(1.2)
        local b=Cycle()
        assert(a==4338 and b==2592,"sin ofertas, tu lista por turnos: "..a..", "..b)
        Stop()
    ''')
    print('PASS: sin ofertas, revisa tu lista por turnos (4338, luego 2592)')

    # 3. offers: yours first in your order, before any other object
    h = h_factory('akzSNIPERDB={scanItemLimit=12,scanItemIDs={4338,2592},minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
    h.execute(SETUP + r'''
        Browse({[2589]=1,[2592]=1,[4338]=1})
        akzSNIPERF11Button.scripts.OnClick()
        Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(.11)
        local j=AKZ_V2.transport.job
        assert(j and j.kind=="DETAIL" and j.ids[1]==4338,"tu primera prioridad con oferta va antes: "..tostring(j and j.ids[1]))
        assert(AKZ_V2.detailPlan[2]==2592,"después tu segunda, no otro objeto: "..tostring(AKZ_V2.detailPlan[2]))
        Stop()
    ''')
    print('PASS: con ofertas, primero las de tu lista en tu orden (4338, 2592) y luego el resto')

    # 4. an offer of another object only: it is looked at, and your list stays as the fallback
    h = h_factory('akzSNIPERDB={scanItemLimit=12,scanItemIDs={4338,2592},minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
    h.execute(SETUP + r'''
        Browse({[2589]=1})
        akzSNIPERF11Button.scripts.OnClick()
        Fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED");Advance(.11)
        assert(AKZ_V2.detailPlan[1]==2589 and AKZ_V2.detailPlan[2]==4338,"oferta de otro objeto, y tu lista detrás")
        Stop()
    ''')
    print('PASS: si solo hay oferta de otro objeto, se mira y tu lista queda detrás')

    # 5. the price limit still holds: an offer above your maximum is never quoted
    h = h_factory('akzSNIPERDB={scanItemLimit=12,scanItemIDs={4338},minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
    h.execute(SETUP + r'''
        Browse({})
        akzSNIPERF11Button.scripts.OnClick()
        for k=1,6 do local id=Cycle();Finish(id);Advance(1.2) end
        assert(QUOTED==0 and CONFIRMED==0,"nada por encima del máximo")
        Stop()
    ''')
    print('PASS: el precio máximo se respeta (nada cotizado por encima)')

    # 6. profiles in TODOS keep the list
    h = h_factory('akzSNIPERDB={scanItemLimit=12,scanItemIDs={4338,2592},minGoldBalanceCopper=0,buySpendCap=100000,buyMaxUnits=200}')
    h.execute(SETUP + r'''
        local items,settings={},{}
        for i,it in ipairs(ITEMS0) do items[i]={id=it.id};settings[it.id]={enabled=true,max=100} end
        local p=assert(AKZ_PROFILES.Capture(akzSNIPERDB,"todos",items,settings,1))
        assert(AKZ_PROFILES.Validate(p),"perfil de TODOS con lista válido")
    ''')
    print('PASS: un perfil en TODOS guarda y valida tu lista')

if __name__ == '__main__':
    main()
