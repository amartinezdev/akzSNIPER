-- Persistent purchase accounting. No AH APIs and no wallet-delta guesses.
AKZ_HISTORY = {}
local H=AKZ_HISTORY
local fields={"purchases","units","spent","unpriced","unverified","pendingQuoted"}
local function whole(v)
    v=tonumber(v)
    if v and v==v and v>=0 and v<math.huge and v==math.floor(v) then return v end
    return 0
end
local function contribution(h)
    local id=whole(h.id)
    local qty=whole(h.confirmedUnits)
    local requested=whole(h.requested)
    local success=h.status=="SERVER SUCCESS"
    local receipt=qty>0 and qty<=requested and type(h.quantitySource)=="string"
    local failed=h.status=="SERVER FAILED" or h.status=="START ERROR" or h.status=="USER CANCELLED"
    if id==0 or failed or not (success or receipt) then return nil end
    if qty>requested then qty=0 end
    if not success and not receipt then qty=0 end
    -- Full matched quantity makes the accepted quote attributable to this buy.
    -- Partial fills are counted as units but their exact cost stays unknown.
    local quoted=whole(h.quoteTotal)
    local paid=(qty>0 and qty==requested and quoted>0) and quoted or 0
    return {id=id,purchases=1,units=qty,spent=paid,
        unpriced=paid>0 and 0 or 1,unverified=qty>0 and 0 or 1,
        pendingQuoted=paid>0 and 0 or quoted}
end
local function apply(t,c,sign)
    if not c then return end
    local item=t.byItem[c.id]
    if not item then item={id=c.id};t.byItem[c.id]=item end
    for _,key in ipairs(fields) do
        local delta=(c[key] or 0)*sign
        t[key]=math.max(0,(t[key] or 0)+delta)
        item[key]=math.max(0,(item[key] or 0)+delta)
    end
end
function H.Sync(db,h)
    if type(h)~="table" then return end
    local t=db.purchaseTotals
    if not t then return end
    local nextValue=contribution(h)
    local old=h.akzAccounted
    apply(t,old,-1)
    apply(t,nextValue,1)
    h.akzAccounted=nextValue
end
function H.Init(db,history)
    if type(db.purchaseTotals)~="table" or db.purchaseTotals.version~=1
        or type(db.purchaseTotals.byItem)~="table" then
        db.purchaseTotals={version=1,byItem={},startedAt=type(time)=="function" and time() or 0}
        for _,h in ipairs(history) do if type(h)=="table" then h.akzAccounted=nil end end
    end
    for _,h in ipairs(history) do H.Sync(db,h) end
    return db.purchaseTotals
end
function H.Items(t)
    local rows={}
    for _,v in pairs(t.byItem) do if (v.purchases or 0)>0 then rows[#rows+1]=v end end
    table.sort(rows,function(a,b)
        if (a.spent or 0)~=(b.spent or 0) then return (a.spent or 0)>(b.spent or 0) end
        return a.id<b.id
    end)
    return rows
end
function H.Lines(view,t,history,money,name,dateText,labels)
    local lines={}
    if view=="summary" then
        lines[#lines+1]=AKZ_L"|cfffff468RESUMEN POR OBJETO|r"
        lines[#lines+1]=""
        for _,v in ipairs(H.Items(t)) do
            lines[#lines+1]=string.format(AKZ_L"|T%s:20:20|t  |cfff2f5f7%s|r  |cff8b96a5(ID %d)|r",AKZ_UI.ItemIcon(v.id),name(v.id),v.id)
            lines[#lines+1]=string.format(AKZ_L"     %d unidades confirmadas   /   %d compras   /   Gastado: %s",v.units or 0,v.purchases or 0,money(v.spent or 0))
            -- An average is meaningful only when every unit in the group has a price.
            if (v.units or 0)>0 and (v.unpriced or 0)==0 then
                lines[#lines+1]=AKZ_L"     Precio medio: "..money(math.floor(v.spent/v.units))..AKZ_L" por unidad"
            elseif (v.unpriced or 0)>0 then
                lines[#lines+1]="     "..v.unpriced..AKZ_L" compras con importe o cantidad pendientes de verificar"
            end
            lines[#lines+1]=""
        end
        if #H.Items(t)==0 then lines[#lines+1]=AKZ_L"Todavia no hay compras registradas." end
        if (t.unpriced or 0)>0 then
            lines[#lines+1]=AKZ_L"|cffffca80DATOS PENDIENTES|r"
            lines[#lines+1]=string.format(AKZ_L"%d compras sin importe completo; %d sin cantidad confirmada.",t.unpriced or 0,t.unverified or 0)
            lines[#lines+1]=AKZ_L"Cotizaciones pendientes de verificar: "..money(t.pendingQuoted or 0)..AKZ_L" (excluidas del gasto)."
        end
        lines[#lines+1]=""
        lines[#lines+1]=AKZ_L"El gasto suma la cotizacion aceptada de compras con toda la cantidad confirmada."
        lines[#lines+1]=AKZ_L"Se importan las entradas antiguas disponibles; no se recuperan registros ya eliminados."
    else
        local count=0
        for i=#history,1,-1 do
            local h=history[i]
            if type(h)=="table" and (view=="attempts" or contribution(h)) then
                count=count+1
                lines[#lines+1]=string.format(AKZ_L"|cfff2f5f7%s|r   |cff8b96a5%s|r",name(tonumber(h.id) or 0),dateText(h))
                lines[#lines+1]="     "..(labels[h.status] or tostring(h.status or "UNKNOWN"))
                lines[#lines+1]=string.format(AKZ_L"     Solicitadas: %s   /   Confirmadas: %s   /   Cotizacion: %s",tostring(h.requested or "?"),tostring(h.confirmedUnits or AKZ_L"sin verificar"),money(h.quoteTotal))
                local c=contribution(h)
                lines[#lines+1]=AKZ_L"     Gasto registrado: "..(c and c.spent>0 and money(c.spent) or AKZ_L"pendiente / sin compra confirmada")
                if h.reason then lines[#lines+1]="     "..tostring(h.reason) end
                lines[#lines+1]=""
            end
        end
        if count==0 then lines[#lines+1]=AKZ_L"No hay entradas en esta seccion." end
    end
    return lines
end

-- 1.0.9 gold book per session (login / reload): spent and estimated profit.
local function coins(v)
    v=tonumber(v) or 0
    local sign=v<0 and "-" or ""
    return sign..AKZ_UI.CoinMoney(math.floor(math.abs(v)))
end
local function signed(v)
    v=tonumber(v) or 0
    local text=(v>0 and "+" or "")..coins(v)
    if v>0 then return "|cff73e680"..text.."|r" elseif v<0 then return "|cffff6673"..text.."|r" end
    return text
end

-- 1.0.27 book views: each session = what it bought, what of that is already
-- sold (real profit) and what is still unsold (estimated at today's price)

-- 1.1.0 ledger views ---------------------------------------------------------
local WEEK={"Dom","Lun","Mar","Mié","Jue","Vie","Sáb"}
local function dayLabel(key)
    local y,m,d=tostring(key):match("^(%d+)-(%d+)-(%d+)$")
    if not y then return tostring(key) end
    local wd
    if type(time)=="function" and type(date)=="function" then
        local ok,t=pcall(time,{year=tonumber(y),month=tonumber(m),day=tonumber(d),hour=12})
        if ok and t then local ok2,w=pcall(date,"%w",t);if ok2 then wd=AKZ_L(WEEK[(tonumber(w) or 0)+1]) end end
    end
    return (wd and (wd.." ") or "")..d.."-"..m
end
H.DayLabel=dayLabel
local function hm(t)
    t=tonumber(t)
    if not t or t<=0 or type(date)~="function" then return "?" end
    local ok,v=pcall(date,"%H:%M",t);return ok and v or "?"
end
local function dm(t)
    t=tonumber(t)
    if not t or t<=0 or type(date)~="function" then return "?" end
    local ok,v=pcall(date,"%d-%m %H:%M",t);return ok and v or "?"
end
local function gold(v) v=tonumber(v) or 0;return v~=0 and coins(v) or "|cff6b7783—|r" end
local function money(v) v=tonumber(v);return v and coins(v) or "|cff6b7783—|r" end

-- 1.2.0 RESUMEN: everything of a period in one place: chart, per object
-- (lo básico) and per day (with its sessions) / per month
local ITEMCOLS={{w=168},{w=70,align="RIGHT"},{w=100,align="RIGHT"},{w=62,align="RIGHT"},{w=100,align="RIGHT"},{w=86,align="RIGHT"},{w=100,align="RIGHT"},{w=74,align="RIGHT"},{w=150,align="RIGHT"}}
local DAYCOLS={{w=170},{w=72,align="RIGHT"},{w=118,align="RIGHT"},{w=72,align="RIGHT"},{w=118,align="RIGHT"},{w=118,align="RIGHT"},{w=100,align="RIGHT"},{w=132,align="RIGHT"}}
local DASH="|cff6b7783—|r"
local PERIOD={today="HOY",["7"]="ÚLTIMOS 7 DÍAS",["30"]="ÚLTIMOS 30 DÍAS",all="TODO"}
local MONTHS={"Enero","Febrero","Marzo","Abril","Mayo","Junio","Julio","Agosto","Septiembre","Octubre","Noviembre","Diciembre"}

-- 2.2.0 DÍA A DÍA: what you are making, which day and why. One line per day
-- (or month): its profit; click it to see each object (bought, sold at, profit).
local FOLDCOLS={{w=30},{w=250},{w=210,align="RIGHT"},{w=430,align="RIGHT"}}
local DETCOLS={{w=36},{w=200},{w=165,align="RIGHT"},{w=165,align="RIGHT"},{w=140,align="RIGHT"},{w=214,align="RIGHT"}}
local LEFTCOLS={{w=40},{w=250},{w=90,align="RIGHT"},{w=250,align="RIGHT"},{w=140,align="RIGHT"},{w=150,align="RIGHT"}}
local function fullDay(key)
    local y,m,d=tostring(key):match("^(%d+)-(%d+)-(%d+)$")
    if not y then
        local yy,mm=tostring(key):match("^(%d+)-(%d+)$")
        if yy then return (AKZ_L(MONTHS[tonumber(mm)]) or mm).." "..yy end
        return tostring(key)
    end
    local wd=dayLabel(key):match("^(%S+) ")
    return (wd and (wd.."  ") or "")..d.."/"..m.."/"..y
end
H.FullDay=fullDay
local function per(total,n)
    n=tonumber(n) or 0
    if n<=0 then return DASH end
    return math.floor(n)..AKZ_L" |cff8b96a5×|r "..coins(math.floor((tonumber(total) or 0)/n+.5))
end
local function big(v)
    v=math.floor((tonumber(v) or 0)+.5)
    if v==0 then return "|cff8b96a50|r" end
    return signed(v)
end
-- v = LL.periodView(period); items(d) = LL.dayItems; left = LL.leftView();
-- open[key] = unfolded days
function H.Days(v,name,items,left,open)
    local out={}
    -- 2.3.2 your gold: now, what you started with, the difference
    local gr=v.gold
    if type(gr)=="table" and gr.state=="running" and gr.start then
        local st=gr.start
        if st.ch and v.goldChar and st.ch~=v.goldChar then
            out[#out+1]=AKZ_L"|cfffff468ORO|r   |cff8b96a5el oro inicial es de "..st.ch.." ("..coins(st.total0 or 0)..AKZ_L"): entra con ese personaje o fíjalo para este con «Oro inicial»|r"
        else
            local when=type(date)=="function" and st.at and date("%d/%m %H:%M",st.at) or ""
            out[#out+1]=AKZ_L"|cfffff468ORO|r   ahora "..coins(gr.now.total)..AKZ_L"   |cff8b96a5·  empezaste con|r "..coins(st.total0 or 0)..AKZ_L" |cff8b96a5("..when..AKZ_L")  ·|r  diferencia "..big(gr.gained)
            out[#out+1]=AKZ_L"|cff8b96a5     todo tu oro: personaje + correo + subastas (sin el 5 %). Incluye lo farmeado y lo que pases entre personajes; si pasas oro, cambia el oro inicial.|r"
        end
        out[#out+1]=""
    end
    -- 2.4.0 the buyer's last session: its gold against sales - purchases - deposits
    local gc=v.goldCheck
    if type(gc)=="table" then
        local s=gc.s
        out[#out+1]=AKZ_L"|cfffff468CUADRE DE ORO|r   |cff8b96a5última sesión de "..tostring(s.ch or "?").."  "..dm(s.startedAt).." – "..hm(s.updatedAt).."|r"
        out[#out+1]=AKZ_L"     oro "..big(gc.real)..AKZ_L"  |cff8b96a5=|r  cartas de venta "..big(gc.mail)..AKZ_L"  −  compras "..coins(gc.paid)..AKZ_L"  −  depósitos "..coins(gc.dep)..
            AKZ_L"  |cff8b96a5·|r  otros "..(math.abs(gc.other)<1 and AKZ_L"|cff73e6800 (cuadra)|r" or big(gc.other)..AKZ_L" |cff8b96a5(reparar, vendedor, envíos de oro…)|r")
        out[#out+1]=""
    end
    out[#out+1]=AKZ_L"|cfffff468BENEFICIO DÍA A DÍA|r   |cff8b96a5"..AKZ_L(PERIOD[v.period] or "")..AKZ_L"  ·  cada día = lo que te han dado las compras de ese día|r"
    out[#out+1]=""
    out[#out+1]={chart={days=v.chart,title=v.period=="today" and AKZ_L"por hora" or v.period=="all" and AKZ_L"por mes" or AKZ_L"por día"}}
    out[#out+1]=v.period=="all" and AKZ_L"|cfffff468MESES|r   |cff8b96a5pulsa uno para ver qué compraste y vendiste|r" or AKZ_L"|cfffff468DÍAS|r   |cff8b96a5pulsa un día para ver qué compraste y vendiste|r"
    for _,d in ipairs(v.rows) do
        local key=d.key
        local isOpen=open[key]
        local done=(tonumber(d.knownRev) or 0)-(tonumber(d.cost) or 0)-(tonumber(d.depPaid) or 0)+(tonumber(d.depBack) or 0)
        local pd=v.pending and v.pending[key] or {profit=0,units=0,ah=0}
        local p=done+pd.profit
        local bits={}
        if (tonumber(d.units) or 0)>0 then bits[#bits+1]=AKZ_L"compradas "..math.floor(d.units)..AKZ_L" |cff8b96a5("..coins(d.paid or 0)..")|r" end
        if math.abs(done)>=1 or (tonumber(d.soldU) or 0)>0 then bits[#bits+1]=AKZ_L"cobrado "..big(done) end
        if (tonumber(d.sentU) or 0)>0 then bits[#bits+1]="|cff8b96a5"..math.floor(d.sentU)..AKZ_L" enviadas|r" end
        out[#out+1]={cols=FOLDCOLS,kind="fold",toggle=key,open=isOpen,cells={isOpen and "|cfffff468-|r" or "|cfffff468+|r",fullDay(key),big(p),table.concat(bits,"  ·  ")}}
        if isOpen then
            out[#out+1]={cols=DETCOLS,kind="head",cells={"",AKZ_L"OBJETO",AKZ_L"COMPRADAS",AKZ_L"VENDIDAS",AKZ_L"BENEFICIO",AKZ_L"ESTADO"}}
            local list=items(d,v.pending and v.pending[key])
            for _,it in ipairs(list) do
                local st={}
                if it.pend>0 then st[#st+1]=it.pend..AKZ_L" por cobrar" end
                if it.ah>0 then st[#st+1]=it.ah..AKZ_L" en subasta" end
                if it.left>0 then st[#st+1]=it.left..AKZ_L" sin vender" end
                if (it.sent or 0)>0 then st[#st+1]=it.sent..AKZ_L" enviadas" end
                if it.adj>0 then st[#st+1]=it.adj..AKZ_L" ya no están" end
                if #st==0 and it.u>0 then st[1]=AKZ_L"|cff73e680todo vendido|r" end
                local pc=""
                if it.pend>0 and math.abs(it.done)>=1 then pc=AKZ_L" |cff8b96a5("..big(it.later)..AKZ_L" por cobrar)|r" end
                out[#out+1]={cols=DETCOLS,kind="row",cells={string.format("|T%s:18:18|t",AKZ_UI.ItemIcon(it.id or 0)),name(it.id),
                    per(it.paid,it.u),per(it.rev,it.s),(it.s>0 or math.abs(it.profit)>=1) and big(it.profit) or DASH,
                    "|cff8b96a5"..table.concat(st," · ").."|r"..pc}}
            end
            if #list==0 then out[#out+1]=AKZ_L"     Sin compras ni ventas." end
            local dep=tonumber(d.depPaid) or 0
            local depNet=dep-(tonumber(d.depBack) or 0)
            if depNet>=1 then out[#out+1]=AKZ_L"     |cff8b96a5Depósitos que no han vuelto (aún en subasta, caducadas o canceladas): -"..coins(depNet)..AKZ_L" (ya restados)|r" end
            out[#out+1]=""
        end
    end
    if #v.rows==0 then out[#out+1]=AKZ_L"     Sin compras ni ventas en este periodo." end
    out[#out+1]=""
    -- what is left to sell, and where
    out[#out+1]=AKZ_L"|cfffff468POR VENDER|r   |cff8b96a5lo comprado con akzSNIPER que aún no se ha vendido ni enviado (no se valora: cuenta al venderse)|r"
    if #left==0 then out[#out+1]=AKZ_L"     Nada: todo lo comprado está vendido."
    else
        out[#out+1]={cols=LEFTCOLS,kind="head",cells={"",AKZ_L"OBJETO","UDS.",AKZ_L"DÓNDE (última lectura)",AKZ_L"COSTÓ",AKZ_L"CUADRE"}}
        local tu,tc=0,0
        for _,o in ipairs(left) do
            local where={}
            for _,w in ipairs(o.where) do where[#where+1]=w[2]..AKZ_L" en "..w[1] end
            tu=tu+o.units;tc=tc+o.cost
            local check=DASH
            if o.missing then check=o.missing>0 and (AKZ_L"|cffff6673faltan "..o.missing.."|r") or "|cff73e680cuadra|r" end
            out[#out+1]={cols=LEFTCOLS,kind="row",cells={string.format("|T%s:18:18|t",AKZ_UI.ItemIcon(o.id)),name(o.id),"|cfffff468"..o.units.."|r",
                "|cff8b96a5"..(#where>0 and table.concat(where," · ") or "?").."|r",coins(o.cost),check}}
        end
        if #left>1 then out[#out+1]={cols=LEFTCOLS,kind="total",cells={"","TOTAL",tostring(tu),"",coins(tc),""}} end
    end
    out[#out+1]=""
    out[#out+1]=AKZ_L"|cff8b96a5BENEFICIO de un día = lo que han dado las unidades compradas ese día al venderse (sin el 5 %) − lo que costaron − lo que enviaste a otros personajes (su coste) − depósitos que no han vuelto. Lo que no se ha vendido no suma nada hasta que se vende.|r"
    out[#out+1]=AKZ_L"|cff8b96a5Solo cuenta el personaje comprador: cada venta suya de un objeto comprado con akzSNIPER sale de las compras más antiguas. CUADRE = lo que dicen las compras frente a lo que tiene de verdad (bolsas, banco, correo y subasta).|r"
    return out
end

-- MOVIMIENTOS (1.3.0): every buy, post, sale part and adjustment of the last
-- 7 days. A sale is split by the purchase its units come from: each part with
-- what you paid and what you got per unit and its real profit.
local MOVECOLS={{w=52},{w=92},{w=170},{w=52,align="RIGHT"},{w=96,align="RIGHT"},{w=96,align="RIGHT"},{w=92,align="RIGHT"},{w=112,align="RIGHT"},{w=150}}
local function unit(v,k) k=tonumber(k) or 0;if k<=0 or not v then return DASH end;return coins(math.floor(v/k+.5)) end
local function profitCell(v) v=math.floor((tonumber(v) or 0)+.5);if v==0 then return "0" end;return signed(v) end

-- text version (for copying / checks)
function H.PlainText(entries)
    local out={}
    for _,e in ipairs(entries) do
        if type(e)=="table" and e.cells then out[#out+1]=table.concat(e.cells," | ")
        elseif type(e)=="table" and e.chart then out[#out+1]=AKZ_L"[gráfica de oro: "..#(e.chart.days or {})..AKZ_L" días]"
        else out[#out+1]=tostring(e) end
    end
    return table.concat(out,"\n")
end

-- Persistent diagnostic sessions. Raw traces are data, never executable code.
AKZ_DIAG={}
local D=AKZ_DIAG
local failures={ ["START ERROR"]=true,["QUOTE TIMEOUT"]=true,["QUOTE EXPIRED"]=true,
    ["QUOTE REJECTED"]=true,["QUOTE UNAVAILABLE"]=true,["CONFIRM BLOCKED"]=true,
    ["REJECTED AT GOLD FLOOR"]=true,["CANCELLED AT GOLD FLOOR"]=true,["SERVER FAILED"]=true,["NO CHARGE"]=true }
local errors={AUCTION_HOUSE_SHOW_ERROR=true,ADDON_ACTION_BLOCKED=true,ADDON_ACTION_FORBIDDEN=true,
    AUCTION_HOUSE_BROWSE_FAILURE=true,AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED=true,UI_ERROR_MESSAGE=true}
local watched={COMMODITY_PRICE_UPDATED=true,COMMODITY_PRICE_UNAVAILABLE=true,COMMODITY_PURCHASE_FAILED=true,
    COMMODITY_PURCHASE_SUCCEEDED=true,COMMODITY_PURCHASED=true,AUCTION_HOUSE_SHOW_COMMODITY_WON_NOTIFICATION=true,
    AUCTION_HOUSE_CLOSED=true,PLAYER_LOGOUT=true,PLAYER_MONEY=true,AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED=true,
    AUCTION_HOUSE_THROTTLED_MESSAGE_SENT=true,AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED=true,
    AUCTION_HOUSE_THROTTLED_SYSTEM_READY=true}
local function value(v)
    if v==nil then return nil end
    local kind=type(v)
    if kind=="number" or kind=="boolean" then return v end
    return tostring(v)
end
local function notify() if D.onChange then D.onChange() end end
function D.Init(db)
    if D.runtime and D.runtime.db==db then return D.runtime.session end
    if type(db.purchaseDiagnostics)~="table" then db.purchaseDiagnostics={version=1,sessions={},nextId=0} end
    local store=db.purchaseDiagnostics
    if type(store.sessions)~="table" then store.sessions={} end
    -- 1.2.0 bounded traces: newest sessions only, at most 3 days, 12 sessions
    -- and about 15000 events in total (they were growing without limit)
    local now=type(time)=="function" and time() or 0
    local keep,events={},0
    for i=#store.sessions,1,-1 do
        local x=store.sessions[i]
        local n=type(x)=="table" and type(x.events)=="table" and #x.events or 0
        if type(x)=="table" and #keep<12 and now-(tonumber(x.startedAt) or 0)<=3*86400 and events+n<=15000 then
            table.insert(keep,1,x);events=events+n
        end
    end
    store.sessions=keep
    store.nextId=(tonumber(store.nextId) or 0)+1
    local s={id=store.nextId,clockStarted=GetTime(),startedAt=type(time)=="function" and time() or 0,
        counts={fail=0,buy=0,pending=0,unknown=0,cancelled=0},attempts={},events={}}
    store.sessions[#store.sessions+1]=s
    D.runtime={db=db,session=s,recent={}}
    notify();return s
end
-- 1.2.0 echoes of every cancelled quote (each one also leaves its own
-- AUCTION_HOUSE_SHOW_ERROR, which is kept) are not stored
local NOISE={V2_SHARED_AH_EVENT=true,AUCTION_HOUSE_BROWSE_FAILURE=true}
local EVENT_CAP=4000
local function event(list,at,name,phase,a,b,c)
    if phase=="shared" and NOISE[name] then return end
    if #list>=EVENT_CAP then
        -- drop the oldest quarter at once (cheap) and keep going
        local cut=math.floor(EVENT_CAP/4)
        for k=1,#list-cut do list[k]=list[k+cut] end
        for k=#list,#list-cut+1,-1 do list[k]=nil end
    end
    a,b,c=value(a),value(b),value(c)
    local prior=list[#list]
    if prior and prior.name==name and prior.phase==phase and prior.a==a and prior.b==b and prior.c==c then
        prior.repeats=(prior.repeats or 1)+1;prior.lastAt=at
    else list[#list+1]={at=at,name=name,phase=phase,a=a,b=b,c=c} end
end
function D.Event(q,name,a,b,c)
    if not q or not q.diagnostics then return end
    local r=q.diagnostics
    event(r.events,GetTime()-r.clockStarted,name,q.phase,a,b,c)
end
function D.Global(name,a,b,c)
    if D.runtime then event(D.runtime.session.events,GetTime()-(D.runtime.session.clockStarted or 0),name,"shared",a,b,c) end
end
function D.Begin(q,context)
    if not D.runtime then return end
    local s=D.runtime.session
    local r={id=#s.attempts+1,sessionId=s.id,serial=q.serial,itemID=q.id,requested=q.quantity,
        available=q.detailQty,observed=q.observed,ceiling=q.ceiling,budget=q.budget,
        cashBefore=q.history and q.history.cashBefore,clockStarted=GetTime(),
        recordedAt=type(time)=="function" and time() or 0,context=context or {},
        status="QUOTE REQUESTED",outcome="pending",events={},inputs={quote_request=1},confirmCalls=0}
    s.attempts[#s.attempts+1]=r;s.counts.pending=s.counts.pending+1
    q.diagnostics=r;q.diagnosticSession=s
    if q.history then q.history.diagnosticSessionId=s.id;q.history.diagnosticAttemptId=r.id end
    D.Event(q,"QUOTE_REQUEST",q.id,q.quantity,q.observed)
    notify()
end
function D.Input(q)
    if not q or not q.diagnostics then return end
    local r=q.diagnostics
    local phase=q.phase or "unknown"
    r.inputs[phase]=(r.inputs[phase] or 0)+1
    r.lastInputAt=GetTime()-r.clockStarted
end
function D.Confirm(q)
    if not q or not q.diagnostics then return end
    local r=q.diagnostics
    r.confirmCalls=r.confirmCalls+1;r.confirmAt=GetTime()-r.clockStarted
    r.confirmSource=q.confirmSource
    if q.quotedAt then r.priceToConfirmSeconds=math.max(0,GetTime()-q.quotedAt) end
    D.Event(q,"CONFIRM_REQUEST",q.id,q.quantity,q.total)
    local recent=D.runtime.recent
    recent[#recent+1]=q
    while #recent>32 do table.remove(recent,1) end
end
function D.Mark(q,status,reason)
    if not q or not q.diagnostics then return end
    local r,s=q.diagnostics,q.diagnosticSession
    local outcome="pending"
    if status=="SERVER SUCCESS" or status=="RECEIPT CONFIRMED" then outcome="buy"
    elseif failures[status] then outcome="fail"
    elseif status=="UNKNOWN OUTCOME" or status=="CONFIRM ERROR" then outcome="unknown"
    elseif status=="USER CANCELLED" or status=="AH CLOSED" then outcome="cancelled" end
    if r.outcome~=outcome then
        s.counts[r.outcome]=math.max(0,(s.counts[r.outcome] or 0)-1)
        s.counts[outcome]=(s.counts[outcome] or 0)+1;r.outcome=outcome
    end
    r.status=status;r.reason=reason and tostring(reason) or r.reason
    r.quoteUnit=q.unit or (q.history and q.history.quoteUnit)
    r.quoteTotal=q.total or (q.history and q.history.quoteTotal)
    r.cashAfter=q.history and q.history.cashAfter
    r.confirmedUnits=q.history and q.history.confirmedUnits
    r.lastStateAt=GetTime()-r.clockStarted
    if outcome~="pending" then r.resultAt=r.lastStateAt end
    D.Event(q,"STATUS:"..status,reason)
    notify()
end
function D.Receipt(q)
    if not q or not q.diagnostics then return end
    q.diagnostics.confirmedUnits=q.history and q.history.confirmedUnits
    D.Event(q,"QUANTITY_MATCHED",q.history and q.history.quantitySource,q.history and q.history.confirmedUnits)
    -- A matched game receipt is stronger evidence than a missing server ACK.
    D.Mark(q,q.history.status,q.history.reason)
end
function D.ErrorName(code)
    local enum=Enum and Enum.AuctionHouseError
    if enum then for name,value in pairs(enum) do if value==code then return name end end end
    -- Verified in the client 16001 Blizzard AuctionHouseEnums documentation.
    if code==10 then return "DatabaseError" end
    return tostring(code)
end
function D.Breakdown(s)
    local rejected,server=0,0
    for _,r in ipairs(s.attempts or {}) do
        if r.status=="QUOTE REJECTED" then rejected=rejected+1 end
        if r.status=="SERVER FAILED" then server=server+1 end
    end
    return rejected,server
end
function D.GameEvent(q,name,a,b,c)
    if name=="AUCTION_HOUSE_SHOW_ERROR" then c=D.ErrorName(a) end
    if q and q.mode=="buy" and q.diagnostics and (watched[name] or errors[name]) then
        D.Event(q,name,a,b,c)
        local r=q.diagnostics
        local elapsed=GetTime()-r.clockStarted
        if name=="UI_ERROR_MESSAGE" or name=="AUCTION_HOUSE_SHOW_ERROR" then
            r.lastNativeError={event=name,code=value(a),text=value(name=="UI_ERROR_MESSAGE" and b or c),at=elapsed}
        end
        if name=="COMMODITY_PRICE_UPDATED" and not r.quoteAt then r.quoteAt=elapsed end
        if q.phase=="starting" then
            if name=="AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED" and not r.quoteQueuedAt then r.quoteQueuedAt=elapsed end
            if name=="AUCTION_HOUSE_THROTTLED_MESSAGE_SENT" and not r.quoteSentAt then
                r.quoteSentAt=elapsed
                if r.quoteQueuedAt then r.quoteQueueSeconds=math.max(0,elapsed-r.quoteQueuedAt) end
            end
        end
        if q.phase=="confirm_sent" then
            if name=="AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED" and not r.confirmQueuedAt then r.confirmQueuedAt=elapsed end
            if name=="AUCTION_HOUSE_THROTTLED_MESSAGE_SENT" and not r.confirmSentAt then
                r.confirmSentAt=elapsed
                if r.confirmQueuedAt then r.confirmQueueSeconds=math.max(0,elapsed-r.confirmQueuedAt) end
            end
        end
    elseif errors[name] or ((name:match("^COMMODITY_PURCHASE") or name=="COMMODITY_PRICE_UPDATED" or name=="COMMODITY_PRICE_UNAVAILABLE") and not q) then D.Global(name,a,b,c) end
end
local function clockText(stamp)
    if stamp and type(date)=="function" then return date("%Y-%m-%d %H:%M:%S",stamp) end
    return tostring(stamp or "?")
end
function D.Page(db,sessionIndex,page,onlyFailures,nameOf)
    local sessions=db.purchaseDiagnostics and db.purchaseDiagnostics.sessions or {}
    local s=sessions[sessionIndex]
    if not s then return {AKZ_L"Todavia no hay trazas de compra."},1,1 end
    local selected={}
    for i=#s.attempts,1,-1 do
        local r=s.attempts[i]
        if not onlyFailures or r.outcome=="fail" or r.outcome=="unknown" then selected[#selected+1]=r end
    end
    local pages=math.max(1,math.ceil(#selected/8));page=math.max(1,math.min(page or 1,pages))
    local counts=s.counts
    local rejected,server=D.Breakdown(s)
    local lines={AKZ_L"SESION "..s.id.." / "..clockText(s.startedAt),
        string.format(AKZ_L"FAIL: %d | BUY: %d | pendientes: %d | desconocidas: %d | canceladas: %d",counts.fail,counts.buy,counts.pending,counts.unknown,counts.cancelled),
        string.format(AKZ_L"Cotizaciones rechazadas: %d | fallos tras confirmar: %d (incluidos en FAIL)",rejected,server),
        AKZ_L"Datos monetarios en cobres. Los eventos de AH y tiempos de cola pueden ser compartidos.",
        AKZ_L"Las pulsaciones se agrupan; Confirm indica llamadas reales a la API.",""}
    for i=(page-1)*8+1,math.min(page*8,#selected) do
        local r=selected[i]
        lines[#lines+1]=string.format("#%d %s (%d) / %s / %s",r.id,nameOf(r.itemID),r.itemID,r.status,clockText(r.recordedAt))
        lines[#lines+1]=string.format(AKZ_L"  Solicitadas %s; disponibles %s; confirmadas %s; observado %s; max/unidad %s; presupuesto %s",tostring(r.requested),tostring(r.available or "?"),tostring(r.confirmedUnits or "?"),tostring(r.observed),tostring(r.ceiling),tostring(r.budget))
        lines[#lines+1]=string.format(AKZ_L"  Cotizacion %s/unidad, %s total; oro %s -> %s; llamadas Confirm %d",tostring(r.quoteUnit or "?"),tostring(r.quoteTotal or "?"),tostring(r.cashBefore or "?"),tostring(r.cashAfter or "?"),r.confirmCalls or 0)
        lines[#lines+1]=string.format(AKZ_L"  Tiempos desde solicitud: cotizacion %s s; Confirm %s s; resultado %s s",
            r.quoteAt and string.format("%.3f",r.quoteAt) or "?",r.confirmAt and string.format("%.3f",r.confirmAt) or "?",r.resultAt and string.format("%.3f",r.resultAt) or "?")
        if r.confirmSentAt then lines[#lines+1]=string.format(AKZ_L"  Mensaje enviado +%.3fs; espera en cola %s s (evento AH compartido)",r.confirmSentAt,r.confirmQueueSeconds and string.format("%.3f",r.confirmQueueSeconds) or "?") end
        if r.confirmSource then lines[#lines+1]=string.format(AKZ_L"  Confirmacion: %s; precio -> llamada: %.3fs",r.confirmSource,r.priceToConfirmSeconds or 0) end
        local context=r.context or {}
        if type(context.summaryAge)=="number" then
            lines[#lines+1]=string.format(AKZ_L"  Resumen -> solicitud: %.3fs; dato -> pulsacion: %.3fs",context.summaryAge,context.detailAge or 0)
        end
        if type(context.uiLastMs)=="number" then
            lines[#lines+1]=string.format(AKZ_L"  Dibujo UI (CPU): ultimo %.2fms; media %.2fms; maximo %.2fms",context.uiLastMs,context.uiAverageMs or 0,context.uiMaxMs or 0)
        end
        if r.lastNativeError then
            local err=r.lastNativeError
            lines[#lines+1]=string.format(AKZ_L"  Error de juego observado (compartido): %s / %s / %s / +%.3fs",err.event,tostring(err.code),tostring(err.text or ""),err.at)
        end
        lines[#lines+1]=AKZ_L"  Via: "..tostring(context.acquisition or "DETAIL_LOT")..AKZ_L"; total del resumen (no tramo barato): "..tostring(context.summaryQuantity or "-")
        if r.quoteSentAt then lines[#lines+1]=string.format(AKZ_L"  Detalle -> envio cotizacion: %.3fs; cola cotizacion: %s s; version %s",(context.detailAge or 0)+r.quoteSentAt,r.quoteQueueSeconds and string.format("%.3f",r.quoteQueueSeconds) or "0",tostring(context.addonVersion or "anterior")) end
        lines[#lines+1]=string.format(AKZ_L"  Perfil %s; modo %s; intervalo %s; reserva %s; edad detalle %s",tostring(context.profile or "-"),tostring(context.mode),tostring(context.interval),tostring(context.floor),tostring(context.detailAge))
        for _,row in ipairs(context.detailRows or {}) do
            lines[#lines+1]=string.format(AKZ_L"  Detalle: precio %s; unidades %s; propias %s; comprables %s; subasta %s",tostring(row.price),tostring(row.quantity),tostring(row.ownerQuantity or 0),tostring(row.buyable),tostring(row.auctionID or "?"))
        end
        if r.reason then lines[#lines+1]=AKZ_L"  Motivo: "..r.reason end
        local inputs={};for phase,n in pairs(r.inputs or {}) do inputs[#inputs+1]=phase.."="..n end;table.sort(inputs)
        lines[#lines+1]=AKZ_L"  Pulsaciones por fase: "..table.concat(inputs,", ")
        for _,e in ipairs(r.events or {}) do
            local payload={};for _,key in ipairs({"a","b","c"}) do if e[key]~=nil then payload[#payload+1]=tostring(e[key]) end end
            lines[#lines+1]=string.format(AKZ_L"    +%.3fs [%s] %s %s%s",e.at or 0,tostring(e.phase),e.name,table.concat(payload," / "),e.repeats and (" x"..e.repeats..AKZ_L" hasta +"..string.format("%.3f",e.lastAt or e.at).."s") or "")
        end
        lines[#lines+1]=""
    end
    if #selected==0 then lines[#lines+1]=AKZ_L"No hay compras en este filtro." end
    if #s.events>0 then
        lines[#lines+1]=AKZ_L"EVENTOS GENERALES (sin compra atribuible; ultimos 12 en pantalla)"
        for i=math.max(1,#s.events-11),#s.events do
            local e=s.events[i];lines[#lines+1]=string.format(AKZ_L"+%.3fs %s / %s / %s / %s%s",e.at or 0,e.name,tostring(e.a==nil and "" or e.a),tostring(e.b==nil and "" or e.b),tostring(e.c==nil and "" or e.c),e.repeats and (" x"..e.repeats..AKZ_L" hasta +"..string.format("%.3f",e.lastAt or e.at).."s") or "")
        end
        lines[#lines+1]=AKZ_L"El registro guardado conserva todos los eventos generales."
    end
    return lines,page,pages
end
