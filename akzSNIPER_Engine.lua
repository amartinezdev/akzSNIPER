-- Input starts a quote; a validated Forever price event may confirm that same
-- player-requested purchase. Timers never start or confirm a purchase.
-- Transport owns read scheduling. Every timer checks generation and/or attempt.
AKZ_ENGINE={VERSION="3.0.0"}
local E=AKZ_ENGINE
E.__index=E
local P=AKZ_POLICY
local states={STOPPED=true,WAITING_SEARCH=true,SCANNING=true,ARMED=true,QUOTING=true,
    READY=true,CONFIRMING=true,COOLDOWN=true,DRAINING=true,BLOCKED=true}
function E.New(io)
    local self=setmetatable({io=io,state="STOPPED",running=false,generation=0,serial=0,lastChecked={},
        recent={},cycles=0,rotation=0,status="Detenido",settleUntil=0},E)
    self.transport=AKZ_TRANSPORT.New({now=io.now,after=io.after,open=io.open,ready=io.ready,
        search=io.search,browse=io.browse,detail=io.detail,
        trace=function(...) self:Trace(...) end,
        sent=function(j) self:State("SCANNING",j.kind=="DETAIL" and "Consulta detallada en curso" or "Barrida en curso") end,
        actionable=function(rows) return self.config and #P.Candidates(self.config,rows,self.lastChecked,io.cash())>0 end})
    return self
end
function E:Trace(name,a,b,c,q) if self.io.trace then self.io.trace(name,a,b,c,q) end end
function E:Notify() if self.io.changed then self.io.changed(self) end end
function E:State(state,status,quiet)
    assert(states[state],"unknown engine state")
    assert(not ((self.quote or self.candidate) and self.transport.job),"purchase and owned search overlap")
    local old=self.state
    self.state=state;self.status=status or state
    if old~=state then self:Trace("V2_STATE",old,state,self.generation,self.quote) end
    if not quiet then self:Notify() end
end
function E:Later(delay,fn)
    local generation=self.generation
    self.io.after(math.max(0,delay),function() if self.generation==generation then fn() end end)
end
function E:Start(c)
    if self.running then return false,"Ya esta iniciado" end
    if self.quote or self.state=="BLOCKED" or self.state=="DRAINING" then return false,"Resuelve la operacion pendiente antes de iniciar" end
    local config,why=P.Config(c)
    if not config then self:State("STOPPED",why);return false,why end
    if not self.io.open() then self:State("STOPPED","Abre la subasta");return false,self.status end
    local cash=P.Whole(self.io.cash())
    if not cash or cash<=config.floor then self:State("STOPPED","Saldo protegido por la reserva de oro");return false,self.status end
    local duration=self.io.duration()
    if duration and duration>0 then
        -- A late answer to a quote sent before STOP leaves an open quote in the
        -- client. It is never confirmed; release it instead of refusing to start.
        pcall(self.io.cancel)
        self:Trace("V3_STALE_QUOTE_RELEASED_AT_START",duration)
    end
    self.config=config;self.running=true;self.generation=self.generation+1;self.transport:Cancel()
    self.candidate=nil;self.lastChecked={};self.rejected={};self.summaryRejected={};self.cycles=0;self.rotation=0;self.searchFailures=0
    self.recheckID=nil;self.recheckUsed=false;self.poll={n=0,rejects=0,lost=0,rampBuys=0,rampEnds=0};self.pollIndex=0;self.ramp=nil
    self.nat={inflight=0,queued=0,at=self.io.now()}
    self.idleSweeps=0;self.summaryAt=nil;self.browseRows={}
    self.transport.minSpacing=config.competitiveScan and config.scope<12 and .5 or 0
    self:Trace("V2_SESSION_START",config.scope,config.scope==12 and "WIDE_LOTS" or config.fast and "FAST_1" or "LOTS",config.interval)
    self:Cycle()
    return true
end
function E:ScheduleCycle(delay)
    self.cycleWake=(self.cycleWake or 0)+1
    local wake=self.cycleWake
    self:Later(delay,function() if self.cycleWake==wake then self:Cycle() end end)
end
function E:Cycle()
    if not self.running or self.quote or self.candidate or self.transport.job then return end
    if not self.io.open() then self:Stop("AH CLOSED");return end
    local cash=P.Whole(self.io.cash())
    if not cash or cash<=self.config.floor then self:Stop("Reserva de oro alcanzada");return end
    if self.config.quotePoll and not self.recheckID then self:PollReady();return end
    self.cycles=self.cycles+1;self.cycleAt=self.io.now();self.cycleDone=nil
    self.nextCycle=self.cycleAt+self.config.interval
    -- 1-2 objects: the detail itself is the scan. An overview first would add
    -- one native message (~650 ms) before every purchase.
    local direct=self.config.competitiveScan and self.config.scope<=2 and not self.config.fast
    if direct and not self.recheckID then
        self.recheckUsed=false
        self.rotation=self.rotation%self.config.scope+1
        self.detailReason=self.config.scope==1 and "ONE_ITEM_DIRECT" or "DIRECT_ROTATION"
        self.detailPlan={self.config.ids[self.rotation]};self.detailIndex=0;self:NextDetail();return
    end
    if self.recheckID then
        local id=self.recheckID;self.recheckID=nil
        self.detailReason="RECHECK"
        self.detailPlan={id};self.detailIndex=0
        self:Trace("V2_LOT_RECHECK",id)
        self:NextDetail();return
    end
    -- At most one direct lot recheck between full scoped browses. The other
    -- selected objects must keep getting discovered even during a busy item.
    self.recheckUsed=false
    self:Read("BROWSE",self.config.ids,function(rows)
        self.browseRows=rows;self.summaryAt=self.io.now()
        if self.io.summary then self.io.summary(rows) end
        local candidates=P.Candidates(self.config,rows,self.lastChecked,self.io.cash())
        if self.config.competitiveScan and self.config.scope<12 and #candidates==0 then
            self.idleSweeps=self.idleSweeps+1
            if self.idleSweeps<4 then
                self:Trace("V2_IDLE_DETAIL_SKIPPED",self.idleSweeps,self.config.scope)
                self:FinishCycle();return
            end
            self.idleSweeps=0
        elseif #candidates>0 then self.idleSweeps=0 end
        self.detailReason=#candidates>0 and "SUMMARY_SIGNAL" or "IDLE_PROBE"
        -- 2.4.0 first unit: with 3-6 objects an overview offer is quoted for ONE
        -- unit straight away (the server prices exactly the cheapest unit, so the
        -- maximum still holds per unit). Its outcome triggers a fresh detail that
        -- buys every remaining unit under the maximum.
        local firstUnit=self.config.competitiveScan and self.config.scope>=3 and self.config.scope<12
        if self.config.scope<12 and (self.config.fast or firstUnit) then
            local now=self.io.now()
            for _,v in ipairs(candidates) do
                local sr=self.summaryRejected[v.id]
                local sleeping=sr and sr.price==v.price and now<sr.untilAt
                if not v.owner and not sleeping then
                    self:Arm(v.id,v.price,1,nil,"SUMMARY_1",nil,v.qty)
                    return
                end
            end
        end
        self.detailPlan={};self.detailIndex=0
        if self.config.scope==12 then
            -- 2.4.2 TODOS: your priority list first, in its order; then the rest
            local prios=self.config.priorities or {self.config.priority}
            local rank={}
            for i,id in ipairs(prios) do rank[id]=i end
            local function probe()
                self.priorityTurn=(self.priorityTurn or 0)%#prios+1
                return prios[self.priorityTurn]
            end
            local mine,otherOffer={},nil
            for _,v in ipairs(candidates) do
                if rank[v.id] then mine[#mine+1]=v
                elseif not otherOffer then otherOffer=v end
            end
            table.sort(mine,function(a,b) return rank[a.id]<rank[b.id] end)
            if mine[1] then
                self.detailPlan[1]=mine[1].id
                if mine[2] then self.detailPlan[2]=mine[2].id elseif otherOffer then self.detailPlan[2]=otherOffer.id end
            elseif otherOffer then
                -- Do not spend a native query interval on an above-limit priority
                -- before an actionable offer. Keep the priorities as the fallback.
                self.detailPlan[1]=otherOffer.id;self.detailPlan[2]=probe()
            else
                self.detailPlan[1]=probe()
                if self.cycles%4==0 then
                    for offset=1,#self.config.ids do
                        self.rotation=self.rotation%#self.config.ids+1
                        if not rank[self.config.ids[self.rotation]] then self.detailPlan[2]=self.config.ids[self.rotation];break end
                    end
                end
            end
        elseif #candidates>0 then
            for i=1,math.min(2,#candidates) do self.detailPlan[i]=candidates[i].id end
        else
            self.rotation=self.rotation%#self.config.ids+1
            self.detailPlan[1]=self.config.ids[self.rotation]
        end
        self:NextDetail()
    end)
end
function E:Read(kind,ids,done)
    if not self.running or self.quote or self.candidate then return end
    self:State("WAITING_SEARCH",kind=="DETAIL" and "Esperando detalle" or "Esperando barrida")
    self.transport:Request(kind,ids,kind=="BROWSE" and self.settleUntil or 0,function(data,err,job)
        if not self.running then return end
        if err and job.soft then
            -- A detail answered with a server error carries no offer: move on.
            self:Trace("V2_DETAIL_SOFT_FAILURE",job.serial,err,job.ids[1])
            done(nil);return
        end
        if err then
            self.searchFailures=(self.searchFailures or 0)+1
            self:Trace("V2_OWNED_SEARCH_FAILURE",job.serial,err,self.searchFailures)
            if self.searchFailures>=3 or err=="AH_CLOSED" then self:Stop("Busqueda detenida: "..err);return end
            self:State("COOLDOWN","Recuperando consulta de subasta")
            self:ScheduleCycle(math.max(0,(self.transport.retryAt or 0)-self.io.now()))
            return
        end
        self.searchFailures=0
        done(data)
    end)
end
function E:NextDetail()
    self.detailIndex=self.detailIndex+1
    local id=self.detailPlan[self.detailIndex]
    if not id then self:FinishCycle();return end
    self.lastChecked[id]=self.io.now()
    self:Read("DETAIL",{id},function(rows)
        if not rows then self:NextDetail();return end
        local price,qty,evidence=P.Detail(rows)
        if self.io.observation then self.io.observation(id,price,qty) end
        local n,total=P.Fill(self.config,id,P.Ladder(rows,self.config.targets[id].max),self.io.cash())
        local key=P.DetailKey(rows,price)
        if n>0 and not P.SameRejected(self.rejected[id],key,price,qty,self.io.now()) then
            self:Arm(id,price,n,qty,"DETAIL_LOT",evidence,nil,key,total)
        else self:NextDetail() end
    end)
end
function E:FinishCycle()
    self.cycleDone=self.io.now()
    self:State("COOLDOWN","Esperando siguiente barrida")
    local competitive=self.config.competitiveScan and self.config.scope<12 and self.config.interval<=1
    self:ScheduleCycle(competitive and 0 or math.max(0,self.nextCycle-self.io.now()))
end
function E:Arm(id,price,n,qty,lane,rows,totalSupply,key,expected)
    assert(not self.transport.job,"candidate while search pending")
    self.lastChecked[id]=self.io.now();self.cycleDone=self.io.now()
    self.candidate={id=id,price=price,quantity=n,qty=qty or 1,verifiedQty=qty,ceiling=self.config.targets[id].max,
        at=self.io.now(),summaryAt=self.summaryAt,source=lane,acquisition=lane,detailRows=rows,summaryQuantity=totalSupply,key=key,detailReason=self.detailReason,expected=expected}
    local candidate=self.candidate
    self:State("ARMED",self.config.autoConfirm and "Pulsa una vez para comprar si el precio cumple los limites"
        or lane=="SUMMARY_1" and "Via rapida: una unidad; pulsa para cotizar" or "Lote verificado; pulsa para cotizar")
    self:Later(5.01,function()
        if self.candidate==candidate then self.candidate=nil;self:Trace("V2_CANDIDATE_EXPIRED",id);self:Resume() end
    end)
end
function E:Mark(q,status,reason)
    if self.io.mark then self.io.mark(q,status,reason) end
end
function E:PlanRecheck(q,reason)
    -- A refused first-unit quote proves no unit is under the maximum: no recheck.
    local firstUnit=q.acquisition=="SUMMARY_1" and not q.refusedQuote
    if self.running and self.config.scope<12 and not self.config.fast
        and (q.acquisition=="DETAIL_LOT" or firstUnit) and not self.recheckUsed then
        self.recheckID=q.id;self.recheckUsed=true
        self:Trace("V2_LOT_RECHECK_PLANNED",q.id,reason,nil,q.diagnostics and q or nil)
    end
end
function E:CancelNative(q,force)
    if q.cancelled and not force then return q.cancelOK end
    q.cancelled=true
    local before=self.io.duration()
    local ok,err=pcall(self.io.cancel)
    q.cancelOK=ok
    self:Trace("V2_CANCEL_QUOTE",ok,before,self.io.duration(),q)
    if not ok then self:Trace("V2_CANCEL_ERROR",err,nil,nil,q) end
    return ok
end
function E:Cleanup(q,negative)
    self.quote=nil;self.candidate=nil
    if negative and q.acquisition=="QUOTE_RAMP" then self:RampStep(q.id,q.quantity,"perdido",q.unit) end
    if negative and self.ramp and (q.acquisition=="QUOTE_POLL" or q.acquisition=="QUOTE_RAMP") then self:EndRamp("LOST") end
    if negative and q.acquisition=="SUMMARY_1" and q.refusedQuote and self.summaryRejected then
        -- The overview may lag the quote: the same overview price for this object
        -- goes through the detail read for 3 s instead of another blind quote.
        self.summaryRejected[q.id]={price=q.observed,untilAt=self.io.now()+3}
    end
    if negative then
        self.settleUntil=math.max(self.settleUntil,self.io.now()+.5)
        -- Failed purchases are followed by shared DatabaseError/BROWSE_FAILURE
        -- messages for up to ~0.5 s; they are not answers to our next detail.
        self.transport.purchaseQuietUntil=self.io.now()+.5
        if q.key then self.rejected[q.id]={key=q.key,price=q.observed,qty=q.detailQty,untilAt=self.io.now()+3} end
    end
    if not self:CancelNative(q) then self.running=false;self:State("BLOCKED","No se pudo cancelar la cotizacion");return end
    self.cleanup=q;local started=self.io.now()
    local function check()
        if self.cleanup~=q then return end
        local duration=self.io.duration()
        if duration and duration>0 then
            if self.io.now()-started>=2 then self.running=false;self:State("BLOCKED","La cotizacion anterior sigue activa");return end
            self:Later(.05,check);return
        end
        self.cleanup=nil;self:Trace("V2_CLEANUP_RELEASED",self.io.now()-started,nil,nil,q)
        if negative then self:PlanRecheck(q,"NEGATIVE") end
        self:Resume()
    end
    self:State("DRAINING","Liberando cotizacion anterior")
    self:Later(0,check)
end
function E:Resume()
    if self.quote or self.candidate or self.cleanup or self.transport.job then return end
    if not self.running then self:State("STOPPED","Detenido");return end
    self:State("COOLDOWN","Preparando siguiente barrida")
    -- The settle window only protects overviews from shared browse failures.
    -- A detail goes straight to the native queue, which sends it the instant
    -- the throttle frees.
    local c=self.config
    local detailNext=self.recheckID or (c and c.quotePoll) or (c and c.competitiveScan and c.scope<=2 and not c.fast)
    self:ScheduleCycle(detailNext and 0 or math.max(0,self.settleUntil-self.io.now()))
end
function E:RefreshCandidate(c)
    if c.acquisition~="DETAIL_LOT" then return true end
    -- Read only the client cache. It may have changed between the search result
    -- and this input; do not spend a queued quote on stock already known gone.
    local ok,rows=pcall(self.io.detail,c.id)
    local price,qty,evidence=0,0,nil
    if ok and type(rows)=="table" then price,qty,evidence=P.Detail(rows) end
    local n,total=0,0
    if ok and type(rows)=="table" then n,total=P.Fill(self.config,c.id,P.Ladder(rows,c.ceiling),self.io.cash(),c.quantity) end
    local key=ok and type(rows)=="table" and P.DetailKey(rows,price) or nil
    if n<1 or P.SameRejected(self.rejected[c.id],key,price,qty,self.io.now()) then
        self:Trace("V2_CANDIDATE_INVALIDATED",c.id,ok and "LIMIT_OR_SUPPLY_MOVED" or "CACHE_READ_ERROR",price)
        self.candidate=nil;self:PlanRecheck(c,"LOCAL_INVALIDATION");self:Resume();return false
    end
    if n~=c.quantity or price~=c.price then self:Trace("V2_CANDIDATE_ADJUSTED",c.id,n,price) end
    c.price=price;c.quantity=n;c.verifiedQty=qty;c.detailRows=evidence;c.key=key;c.expected=total
    return true
end
function E:Input()
    self.inputs=(self.inputs or 0)+1;self.lastInputState=self.state
    if self.state=="ARMED" and self.running and not self.candidate and not self.quote
        and self.config and self.config.quotePoll then self:PollInput();return end
    if self.state=="ARMED" and self.running and self.candidate then
        local c=self.candidate
        if self.io.now()-c.at>5 or not self.io.open() then self.candidate=nil;self:Resume();return end
        if not self:RefreshCandidate(c) then return end
        local qty=c.expected and c.quantity or P.Quantity(self.config,c.id,c.price,c.quantity,self.io.cash())
        if qty<1 then self:Stop("Compra bloqueada por presupuesto o reserva");return end
        self.serial=self.serial+1
        local q={id=c.id,quantity=qty,ceiling=c.ceiling,budget=self.config.budget,detailQty=c.verifiedQty,
            playerRequested=true,generation=self.generation,autoConfirm=self.config.autoConfirm==true,
            detailReason=c.detailReason,
            detailRows=c.detailRows,observed=c.price,expected=c.expected,detailAge=self.io.now()-c.at,
            summaryAge=c.summaryAt and self.io.now()-c.summaryAt,source=c.source,
            acquisition=c.acquisition,summaryQuantity=c.summaryQuantity,key=c.key,mode="buy",phase="starting",serial=self.serial,started=self.io.now()}
        self.candidate=nil;self.quote=q
        if self.io.begin then self.io.begin(q) end
        -- Install state before calling native APIs; synchronous events cannot re-arm it.
        self:State("QUOTING","Cotizacion solicitada; esperando servidor")
        local ok,err=pcall(self.io.quote,q.id,q.quantity)
        self:Trace("START_RETURN",ok,err,nil,q)
        if not ok and self.quote==q then
            self:Mark(q,"START ERROR",tostring(err));self.running=false;self:CancelNative(q)
            self.quote=nil;self:State("BLOCKED","Error al solicitar precio; revisa la subasta");return
        end
        self:Later(7,function()
            if self.quote==q and q.phase=="starting" then
                self:Mark(q,"QUOTE TIMEOUT","Sin respuesta de cotizacion; se detiene para evitar mezclar respuestas tardias")
                self.running=false;self:CancelNative(q);self.quote=nil;self:State("BLOCKED","Cotizacion sin respuesta")
            end
        end)
    elseif self.state=="READY" and self.quote then
        local q=self.quote
        if self.io.input then self.io.input(q) end
        self:Confirm(q,"SECOND_INPUT")
    elseif self.quote and self.io.input then self.io.input(self.quote) end
end
function E:QuoteOwned(q)
    if not q.foreignMutation then return true end
    self:Mark(q,"QUOTE UNAVAILABLE","Otra operacion de subasta modifico la cotizacion: "..q.foreignMutation)
    self.running=false;self.quote=nil
    self:State("BLOCKED","Otra operacion modifico el precio; cierra la subasta para restablecer")
    return false
end
function E:Confirm(q,source)
    if self.quote~=q or q.phase~="ready" or not self.running or not q.playerRequested or q.generation~=self.generation then return end
    if not self:QuoteOwned(q) then return end
    local duration=self.io.duration()
    local ok,why=P.Quote(self.config,q,q.unit,q.total,self.io.cash())
    if not self.io.open() or self.io.now()-q.quotedAt>4 or (duration and duration<=0) then ok=false;why="Cotizacion caducada o subasta cerrada" end
    if not ok then self:Mark(q,"CONFIRM BLOCKED",why);self:Cleanup(q,true);return end
    -- Install ownership and accounting before the native call, including when
    -- its result is synchronous. No repaint or binding refresh before dispatch.
    q.phase="confirm_sent";q.confirmStarted=self.io.now();q.confirmSource=source
    if self.io.confirming then self.io.confirming(q) end
    self.recent[#self.recent+1]=q
    while #self.recent>32 do table.remove(self.recent,1) end
    self:State("CONFIRMING","Confirmacion solicitada; esperando subasta",true)
    q.cashBefore=P.Whole(self.io.cash())
    local called,err=pcall(self.io.confirm,q.id,q.quantity)
    self:Trace("CONFIRM_RETURN",called,err,nil,q)
    if not called and self.quote==q then self:Unknown(q,"CONFIRM ERROR",tostring(err));return end
    if self.quote==q and q.phase=="confirm_sent" then self:Notify() end
    self:Later(6,function()
        if self.quote==q and q.phase=="confirm_sent" then
            if q.history and q.history.confirmedUnits then self:Outcome(q,true,"RECEIPT CONFIRMED")
            else self:Unknown(q,"UNKNOWN OUTCOME","Sin resultado del servidor en 6 segundos") end
        end
    end)
end
-- 2.1.1 a purchase without any server answer used to block the session until
-- the AH was closed (session 18: 70 minutes stopped). The wallet settles it:
-- unchanged for 21 s = nothing was bought, the session goes on by itself;
-- charged no more than the approved quote = it was bought, it is booked and the
-- session goes on; anything else (or 3 silences in 5 minutes) stops with an alarm.
function E:Unknown(q,status,why)
    local was=self.running
    self:Mark(q,status,why);self.running=false;self.quote=nil;self.uncertain=q
    local now=self.io.now()
    local list={}
    for _,t in ipairs(self.unknownAt or {}) do if now-t<300 then list[#list+1]=t end end
    list[#list+1]=now;self.unknownAt=list
    if #list<=3 and P.Whole(q.cashBefore) then
        q.verify={left=4,resume=was};self.holdKey=was or nil
        self:Trace("V3_UNKNOWN_VERIFY",q.id,q.cashBefore,#list,q)
        self:State("BLOCKED","Sin respuesta del servidor: comprobando tu oro antes de seguir")
        self.io.after(3,function() self:VerifyUnknown(q) end)
    else
        self.holdKey=nil
        local text=#list>3 and "3 compras sin respuesta en 5 minutos: sesion detenida" or "Compra sin respuesta: revisa el inventario"
        if self.io.alarm and was then pcall(self.io.alarm,text) end
        self:State("BLOCKED","Resultado desconocido: "..text)
    end
end
function E:VerifyUnknown(q)
    local v=q.verify
    if self.uncertain~=q or not v then return end
    local cash,before=P.Whole(self.io.cash()),P.Whole(q.cashBefore)
    local total=tonumber(q.total) or 0
    v.left=v.left-1
    if cash and before and cash<before and before-cash<=total then
        q.verify=nil;self.holdKey=nil
        q.history.confirmedUnits=q.quantity;q.history.quantitySource="CASH"
        if before-cash<total then q.total=before-cash end
        self:Trace("V3_UNKNOWN_RESOLVED","CHARGED",before-cash,nil,q)
        if v.resume then self.running=true end
        self:Outcome(q,true,"RECEIPT CONFIRMED")
        if not v.resume then self:State("STOPPED","Detenido") end
        return
    end
    if cash and before and cash==before then
        if v.left>0 then self.io.after(4,function() self:VerifyUnknown(q) end);return end
        q.verify=nil;self.holdKey=nil;self.uncertain=nil;q.noChargeAt=self.io.now()
        self:Mark(q,"NO CHARGE","Sin respuesta y sin cobro en 21 s: no se compro nada")
        self:Trace("V3_UNKNOWN_RESOLVED","NO_CHARGE",0,nil,q)
        if v.resume and self.io.open() then self.running=true;self:Resume() else self:State("STOPPED","Detenido") end
        return
    end
    q.verify=nil;self.holdKey=nil
    self:Trace("V3_UNKNOWN_RESOLVED","GOLD_MOVED",cash and before and before-cash or "?",nil,q)
    if self.io.alarm then pcall(self.io.alarm,"El oro cambio sin confirmar la compra: sesion detenida") end
    self:State("BLOCKED","Revisa: el oro cambio sin confirmar la compra; no se reanuda")
end
function E:QuoteEvent(event,unit,total)
    if self.poll and self.poll.pending and not self.quote then self:PollQuote(event,unit,total);return end
    local q=self.quote
    if not q then
        -- answer to a continuous quote sent just before STOP: release it
        if self.lastPollAt and self.io.now()-self.lastPollAt<15 and event=="COMMODITY_PRICE_UPDATED" then
            pcall(self.io.cancel);self:Trace("V3_STRAY_QUOTE_RELEASED",unit)
        end
        return
    end
    if q.phase=="cancelling" then
        self:CancelNative(q,true);self.quote=nil;self:Resume();return
    end
    if q.phase=="confirm_sent" then self:Trace("POST_CONFIRM_QUOTE_IGNORED",event,unit,total,q);return end
    if not self:QuoteOwned(q) then return end
    if event=="COMMODITY_PRICE_UNAVAILABLE" then q.refusedQuote=true;self:Mark(q,"QUOTE UNAVAILABLE",event);self:Cleanup(q,true);return end
    unit,total=tonumber(unit),tonumber(total)
    if q.history then q.history.quoteUnit=unit;q.history.quoteTotal=total end
    local ok,why=P.Quote(self.config,q,unit,total,self.io.cash())
    if not ok then q.refusedQuote=true;self:Mark(q,"QUOTE REJECTED",why);self:Cleanup(q,true);return end
    q.unit=unit;q.total=total;q.quotedAt=self.io.now();q.phase="ready"
    if q.autoConfirm and q.playerRequested then self:Confirm(q,"PRICE_EVENT");return end
    self:Mark(q,"QUOTE READY");self:State("READY","Precio valido; pulsa de nuevo para confirmar")
    self:Later(4.01,function()
        if self.quote==q and q.phase=="ready" and self.io.now()-q.quotedAt>=4 then
            self:Mark(q,"QUOTE EXPIRED");self:Cleanup(q,true)
        end
    end)
end
function E:Outcome(q,success,status)
    local owned=self.quote==q or self.uncertain==q
    local receipt=q.history and q.history.confirmedUnits and q.history.quantitySource
    if receipt then success=true end
    self:Mark(q,success and (status or "SERVER SUCCESS") or "SERVER FAILED",
        success and "Exito o recibo de cantidad observado" or "Fallo del servidor sin causa detallada")
    if self.quote==q then self.quote=nil end
    if self.uncertain==q then
        self.uncertain=nil
        if q.verify then
            if q.verify.resume and self.io.open() then self.running=true end
            q.verify=nil;self.holdKey=nil
        end
    end
    if success then
        q.serverSucceeded=true
        if self.io.win then self.io.win(q) end
        if owned then
            if self.poll then self.poll.retryID=nil;self.poll.retryFails=0 end
            self:GrowRamp(q);self:PlanRecheck(q,"SUCCESS");self:Resume()
        end
    elseif owned then
        self:Cleanup(q,true)
        self:RetrySame(q)
    end
end
-- 3.5.4 a lost race (SERVER FAILED) on the continuous quote means someone
-- confirmed those exact units first; in session 56 the next quote of the SAME
-- object at the SAME price won 7 of 7 times. So the next input re-quotes that
-- object (one unit) instead of rotating; at most 2 retries in a row.
function E:RetrySame(q)
    local p=self.poll
    if not p or not self.running or not (self.config and self.config.quotePoll) then return end
    if q.acquisition~="QUOTE_POLL" and q.acquisition~="QUOTE_RAMP" then return end
    p.retryFails=(p.retryID==q.id) and (p.retryFails or 0)+1 or 1
    p.retryID=q.id
    if p.retryFails>2 then self:Trace("V3_RETRY_GIVE_UP",q.id,p.retryFails);return end
    for i,id in ipairs(self.config.ids) do if id==q.id then self.pollIndex=i-1;break end end
    p.retries=(p.retries or 0)+1
    self:Trace("V3_RETRY_SAME",q.id,p.retryFails)
end
function E:Receipt(id,qty,source)
    qty=P.Whole(qty)
    if not qty or qty<1 then return end
    local match,count=nil,0
    for _,q in ipairs(self.recent) do
        local h=q.history
        local late=h and h.status=="NO CHARGE"
        if q.id==id and self.io.now()-(q.confirmStarted or -1000)<=(late and 120 or 30) and qty<=q.quantity
            and h and (late or h.status=="SERVER SUCCESS" or h.status=="UNKNOWN OUTCOME" or h.status=="CONFIRM ERROR" or (self.quote==q and q.phase=="confirm_sent"))
            and not h.confirmedUnits then match=q;count=count+1 end
    end
    if count~=1 then self:Trace(count>1 and "V2_AMBIGUOUS_RECEIPT" or "V2_UNMATCHED_RECEIPT",id,qty,source);return end
    local q=match;q.history.confirmedUnits=qty;q.history.quantitySource=source
    self:Trace("QUANTITY_MATCHED",source,qty,nil,q)
    self:Outcome(q,true,q.serverSucceeded and "SERVER SUCCESS" or "RECEIPT CONFIRMED")
end
function E:Stop(reason)
    self.ramp=nil;if self.poll then self.poll.ramp=nil end
    if self.poll and self.poll.pending then self.poll.pending=nil;pcall(self.io.cancel) end
    self.running=false;self.generation=self.generation+1;self.transport:Cancel();self.candidate=nil
    self.recheckID=nil;self.holdKey=nil
    if self.uncertain and self.uncertain.verify then self.uncertain.verify.resume=false end
    self:Trace("V2_SESSION_STOP",reason)
    local q=self.quote
    if q and q.phase=="confirm_sent" then self:State("CONFIRMING","Detenido; esperando la compra ya enviada")
        -- STOP invalidated scan timers, but the confirmed purchase still needs a deadline.
        self:Later(6,function() if self.quote==q then self:Unknown(q,"UNKNOWN OUTCOME","Sin resultado tras detener") end end)
    elseif q then
        local pending=q.phase=="starting" or q.phase=="cancelling"
        self:Mark(q,reason=="AH CLOSED" and "AH CLOSED" or "USER CANCELLED",reason)
        self:CancelNative(q)
        if pending and reason~="AH CLOSED" then
            q.phase="cancelling";self:State("DRAINING","Esperando cierre de la cotizacion pendiente")
            self:Later(7,function() if self.quote==q then self:CancelNative(q,true);self.quote=nil;self:State("BLOCKED","Cotizacion cancelada sin respuesta de cierre") end end)
        else self.quote=nil;self:State("STOPPED",reason) end
    elseif self.state~="BLOCKED" or (reason=="AH CLOSED" and not self.uncertain) then self.cleanup=nil;self:State("STOPPED",reason) else self:Notify() end
end
function E:CancelQuote()
    local q=self.quote
    if not q or q.phase=="confirm_sent" or q.phase=="cancelling" then return end
    self:Stop("USER CANCELLED")
end
function E:Event(event,a,b)
    local n=self.nat
    if n then
        if event=="AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED" then n.queued=n.queued+1;n.at=self.io.now()
        elseif event=="AUCTION_HOUSE_THROTTLED_MESSAGE_SENT" then n.queued=math.max(0,n.queued-1);n.inflight=n.inflight+1;n.at=self.io.now()
        elseif event=="AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED" then n.inflight=math.max(0,n.inflight-1);n.at=self.io.now()
        elseif event=="AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" then n.queued=math.max(0,n.queued-1);n.at=self.io.now() end
    end
    local q=self.quote
    if event=="UI_ERROR_MESSAGE" and not (self.running or q or self.cleanup or self.uncertain) then return end
    if self.io.gameEvent then self.io.gameEvent(q,event,a,b) end
    if event=="PLAYER_LOGOUT" then
        if q and q.phase=="confirm_sent" then self:Unknown(q,"UNKNOWN OUTCOME","Recarga o salida con compra pendiente") end
        self:Stop("PLAYER_LOGOUT");return
    elseif event=="AUCTION_HOUSE_CLOSED" then self:Stop("AH CLOSED");return
    elseif event=="PLAYER_MONEY" then
        if self.running and (not P.Whole(self.io.cash()) or self.io.cash()<=self.config.floor) then self:Stop("Reserva de oro alcanzada") end
        return
    elseif event=="COMMODITY_PRICE_UPDATED" or event=="COMMODITY_PRICE_UNAVAILABLE" then self:QuoteEvent(event,a,b);return
    elseif event=="COMMODITY_PURCHASED" then self:Receipt(tonumber(a),tonumber(b),event);return
    elseif event=="AUCTION_HOUSE_SHOW_COMMODITY_WON_NOTIFICATION" then
        local ids={}
        for _,r in ipairs(self.recent) do if self.io.name(r.id)==a then ids[r.id]=true end end
        local id,count=nil,0;for k in pairs(ids) do id=k;count=count+1 end
        if count==1 then self:Receipt(id,tonumber(b),event) else self:Trace("V2_UNMATCHED_NAMED_RECEIPT",a,b) end
        return
    elseif event=="COMMODITY_PURCHASE_SUCCEEDED" or event=="COMMODITY_PURCHASE_FAILED" then
        local attempt=(q and q.phase=="confirm_sent" and q) or self.uncertain
        if attempt and self.io.now()-(attempt.confirmStarted or -1000)<=30 then self:Outcome(attempt,event=="COMMODITY_PURCHASE_SUCCEEDED")
        elseif q and q.phase=="starting" and event=="COMMODITY_PURCHASE_FAILED" then self:Mark(q,"QUOTE UNAVAILABLE",event);self:Cleanup(q,true)
        elseif not q and self.poll and self.poll.pending and event=="COMMODITY_PURCHASE_FAILED" then self:PollLost("PURCHASE_FAILED")
        else self:Trace("V2_UNATTRIBUTED_PURCHASE_RESULT",event) end
        return
    end
    if event=="AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED" and not q and self.poll and self.poll.pending then self:PollLost("DROPPED") end
    -- 1.0.26 every cancel of a quote is answered by the server with one
    -- DatabaseError (session 99: 948 errors = 890 rejected quotes + 2 x 28 lost
    -- races). Those expected errors are ignored. An error nobody expects while a
    -- quote waits is that quote's answer (it happens after a lost race): the
    -- quote is given up 0.5 s later instead of waiting 10 s.
    -- (1.0.23 gave up after ANY error and threw away good prices: fixed.)
    if event=="AUCTION_HOUSE_SHOW_ERROR" then
        local expected=self.io.expectedError and self.io.expectedError()
        if not expected and not q and self.poll and self.poll.pending then
            local p,pending=self.poll,self.poll.pending
            self:Trace("V3_UNEXPECTED_ERROR",pending.id)
            self:Later(.5,function() if p.pending==pending then self:PollLost("SERVER_ERROR") end end)
        end
    end
    if (event=="AUCTION_HOUSE_SHOW_ERROR" or event=="AUCTION_HOUSE_BROWSE_FAILURE" or event=="AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED") then
        local job=self.transport.job
        self:Trace("V2_SHARED_AH_EVENT",event,job and job.sent and job.serial or "NO_OWN_REQUEST",a)
    end
    self.transport:Event(event,a)
end

-- v3 continuous quote. The quote IS the search: every player input quotes ONE
-- unit of the next selected object. The server prices exactly the cheapest
-- unit and charges the quoted total, so a price at or under the maximum is
-- confirmed in the same price event (two native messages from listing to
-- purchase instead of three). Anything dearer is cancelled locally (no native
-- message) and the next input quotes again. Refused polls are counters, not
-- FAIL attempts. A won unit triggers one fresh detail read that buys every
-- remaining unit under the maximum. Timers never start a quote.
function E:PollReady()
    self.recheckUsed=false
    self:State("ARMED","Cotizacion continua: pulsa para consultar precio")
end
function E:PollNextID()
    local ids=self.config.ids
    for _=1,#ids do
        self.pollIndex=(self.pollIndex or 0)%#ids+1
        local id=ids[self.pollIndex];local t=self.config.targets[id]
        if t and t.enabled and P.Whole(t.max) and t.max>0 then return id end
    end
end
function E:PollInput()
    local p=self.poll
    if p.pending then return end
    -- COMMODITY_PRICE_UPDATED carries no item ID. A new quote while any native
    -- message is queued or unanswered could receive another object's price
    -- (seen in session 42: a Mageweave price was read as Thick Leather).
    local n=self.nat
    if n and (n.inflight>0 or n.queued>0) then
        if self.io.now()-n.at<10 then return end
        self:Trace("V3_NATIVE_COUNTERS_RESET",n.inflight,n.queued);n.inflight=0;n.queued=0
    end
    if not self.io.open() then self:Stop("AH CLOSED");return end
    local cash=P.Whole(self.io.cash())
    if not cash or cash<=self.config.floor then self:Stop("Reserva de oro alcanzada");return end
    local r=self.ramp
    local id,qty,expected
    if r and r.generation==self.generation then id,qty,expected=r.id,r.qty,r.qty*r.price
    else id=self:PollNextID();qty=1 end
    if self.poll.retryID and id~=self.poll.retryID then self.poll.retryID=nil;self.poll.retryFails=0 end
    if not id then self:Stop("Sin objetos validos");return end
    p.n=p.n+1;self.lastPollAt=self.io.now()
    local pending={id=id,qty=qty,expected=expected,at=self.io.now(),generation=self.generation,serial=p.n}
    p.pending=pending
    local ok,err=pcall(self.io.quote,id,qty)
    if not ok then
        p.pending=nil;self:Trace("V3_POLL_START_ERROR",id,tostring(err))
        self.running=false;self:State("BLOCKED","Error al pedir precio: "..tostring(err));return
    end
    -- A slow answer is NOT forgotten: it stays pending (and blocks new quotes)
    -- until it arrives and is discarded, the client drops it, or 10 s pass.
    self:Later(3,function() if p.pending==pending then pending.stale=true;self:Trace("V3_POLL_SLOW",id);self:Notify() end end)
    self:Later(10,function() if p.pending==pending then self:PollLost("TIMEOUT") end end)
    self:Notify()
end
function E:PollLost(why)
    local p=self.poll
    if not p.pending then return end
    self:Trace("V3_POLL_LOST",p.pending.id,why)
    p.pending=nil;p.lost=(p.lost or 0)+1
    pcall(self.io.cancel)
    self:Notify()
end
function E:PollQuote(event,unit,total)
    local p=self.poll;local pending=p.pending;p.pending=nil
    if pending.generation~=self.generation or not self.running then pcall(self.io.cancel);return end
    if pending.stale then
        -- late answer: never decide on it
        pcall(self.io.cancel);p.lost=(p.lost or 0)+1;self:Trace("V3_LATE_PRICE_DISCARDED",pending.id,unit);self:Notify();return
    end
    unit,total=tonumber(unit),tonumber(total)
    local t=self.config.targets[pending.id]
    p.lastAt=self.io.now();p.lastRTT=p.lastAt-pending.at
    if pending.qty>1 then
        if event~="COMMODITY_PRICE_UPDATED" or not P.Whole(total) or not t or total>pending.expected then
            -- fewer cheap units than asked: stop growing, next input re-quotes ONE of this object
            pcall(self.io.cancel);p.rejects=p.rejects+1
            self:RampStep(pending.id,pending.qty,"caro",P.Whole(unit))
            local r=self.ramp
            local maxHalves=math.floor(tonumber(self.config.rampHalves) or 3)
            if event=="COMMODITY_PRICE_UPDATED" and self.config.rampHalve~=false and r and r.id==pending.id and pending.qty>2
                and (r.halves or 0)<maxHalves then
                -- 1.0.26 fewer cheap units than asked: halve the lot and try again
                -- (x10 -> x5 -> x2) instead of dropping back to one unit at a time.
                -- 1.0.28 at most N halvings per run of the object; never under x2.
                r.qty=math.max(2,math.floor(pending.qty/2));r.cap=r.qty;r.halves=(r.halves or 0)+1
                self:Trace("V3_RAMP_SHRINK",pending.id,r.qty)
            else
                self:EndRamp("DEARER",pending.id)
            end
            -- 1.0.32 a lot is noted as a lot (its average vs the price it must match)
            if P.Whole(unit) and self.io.observation then
                self.io.observation(pending.id,unit,pending.qty,{lot=true,total=P.Whole(total),expected=pending.expected})
            end
            self:Notify();return
        end
    end
    -- akzSNIPER 1.0.7: a sudden drop (>= N% under the object's normal price)
    -- is bought on this very quote even above the maximum (dropBuy). The
    -- ceiling for this one unit becomes the drop ceiling; the saved maximum
    -- is not touched.
    local ceiling=t and t.max
    local dropCeiling,dropSeen
    -- a lot that grows from a drop buy keeps that buy's ceiling
    if pending.qty>1 and self.ramp and self.ramp.id==pending.id and P.Whole(self.ramp.ceiling) then ceiling=self.ramp.ceiling end
    if t and pending.qty==1 and event=="COMMODITY_PRICE_UPDATED" and P.Whole(unit) and unit>t.max
        and self.config.dropBuy and self.io.dropCeiling then
        local c=P.Whole(self.io.dropCeiling(pending.id))
        dropSeen=c
        if c and c>t.max and unit<=c then ceiling=c;dropCeiling=c end
    end
    if pending.qty>1 then
        -- lot already validated above
    elseif event~="COMMODITY_PRICE_UPDATED" or not P.Whole(unit) or not t or unit>ceiling then
        pcall(self.io.cancel);p.rejects=p.rejects+1
        p.last={id=pending.id,unit=unit,max=t and t.max}
        -- 1.0.32 the note shows the very limits used for this decision
        if P.Whole(unit) and self.io.observation then self.io.observation(pending.id,unit,1,{max=t and t.max or 0,drop=dropSeen}) end
        self:Notify()
        return
    end
    -- 1.0.30 per-object spending limit for this session (protects against
    -- buying a whole wall of one object at a price that turns out to be wrong)
    local allow=self.io.itemAllowance and P.Whole(self.io.itemAllowance(pending.id))
    local cost=pending.qty>1 and P.Whole(total) or P.Whole(unit)
    if allow and cost and cost>allow then
        pcall(self.io.cancel);p.rejects=p.rejects+1
        self:Trace("V3_ITEM_CAP",pending.id,cost,allow)
        if pending.qty>1 then self:EndRamp("ITEM_CAP",pending.id) end
        if self.io.itemCapped then self.io.itemCapped(pending.id,cost,allow) end
        self:Notify()
        return
    end
    -- Within the maximum: a real attempt from here on, validated and confirmed now.
    self.serial=self.serial+1
    local lane=pending.qty>1 and "QUOTE_RAMP" or "QUOTE_POLL"
    local q={id=pending.id,quantity=pending.qty,ceiling=ceiling,budget=self.config.budget,dropBuy=dropCeiling and true or nil,
        playerRequested=true,generation=self.generation,autoConfirm=self.config.autoConfirm==true,
        observed=pending.qty>1 and self.ramp and self.ramp.price or unit,expected=pending.expected,
        detailAge=0,source=lane,acquisition=lane,detailReason=lane,
        pollSerial=pending.serial,pollToPrice=p.lastRTT,mode="buy",phase="starting",serial=self.serial,started=pending.at}
    self.quote=q
    if self.io.begin then self.io.begin(q) end
    self:State("QUOTING","Precio dentro del maximo",true)
    self:QuoteEvent(event,unit,total)
end

-- 3.1 growing lot. After a won continuous quote at unit price P, the next
-- input quotes twice as many units of the same object, accepted only when the
-- server total is at most qty x P (P is already within the maximum). Cheapest
-- units fill first, so unless a cheaper listing appears in that same instant
-- every unit costs exactly P. A dearer total ends the lot; the next input
-- re-quotes ONE unit of that object and normal rotation resumes after it.
function E:GrowRamp(q)
    if not (self.config and self.config.quotePoll) then return end
    if q.acquisition~="QUOTE_POLL" and q.acquisition~="QUOTE_RAMP" then return end
    local price=q.acquisition=="QUOTE_RAMP" and self.ramp and self.ramp.price or P.Whole(q.unit)
    if not P.Whole(price) or price<1 then self:EndRamp("NO_PRICE");return end
    local p=self.poll
    if q.acquisition=="QUOTE_RAMP" then
        p.rampBuys=(p.rampBuys or 0)+1
        self:RampStep(q.id,q.quantity,"ok",price)
    else
        p.trail={id=q.id,steps={}}
        self:RampStep(q.id,1,"ok",price)
    end
    local cash=P.Whole(self.io.cash()) or 0
    -- x1 -> first lot -> x factor ... (1.0.25 configurable; default x1 -> x4 -> x8 -> x16)
    local first=math.floor(tonumber(self.config.rampFirst) or 4)
    local factor=tonumber(self.config.rampFactor) or 2
    local nextQty=q.quantity==1 and first or math.floor(q.quantity*factor)
    if nextQty<2 then nextQty=2 end
    -- after a halved lot, do not grow past it again for this run of the object
    local cap=self.ramp and self.ramp.id==q.id and self.ramp.cap
    if cap and q.acquisition=="QUOTE_RAMP" then nextQty=math.min(nextQty,cap) end
    local allow=self.io.itemAllowance and P.Whole(self.io.itemAllowance(q.id))
    -- the purchase just won is booked a moment later: count it here already
    if allow then allow=math.max(0,allow-(P.Whole(q.total) or price*(q.quantity or 1))) end
    local qty=math.min(nextQty,self.config.maxUnits,math.floor(self.config.budget/price),
        math.floor(math.max(0,cash-self.config.floor)/price),allow and math.floor(allow/price) or math.huge)
    if qty<2 then self:EndRamp("LIMIT");return end
    local halves=q.acquisition=="QUOTE_RAMP" and self.ramp and self.ramp.id==q.id and self.ramp.halves or nil
    self.ramp={id=q.id,price=price,qty=qty,generation=self.generation,ceiling=P.Whole(q.ceiling),cap=(q.acquisition=="QUOTE_RAMP") and cap or nil,halves=halves}
    self.poll.ramp=self.ramp
    self:Trace("V3_RAMP",q.id,qty,price)
end
function E:RampStep(id,qty,result,price)
    local p=self.poll
    if not p.trail or p.trail.id~=id then p.trail={id=id,steps={}} end
    local s=p.trail.steps
    s[#s+1]={qty=qty,result=result,price=price}
    while #s>8 do table.remove(s,1) end
    if self.io.rampStep then self.io.rampStep(id,qty,result,price) end
end
function E:EndRamp(why,sameID)
    if self.ramp then self.poll.rampEnds=(self.poll.rampEnds or 0)+1;self:Trace("V3_RAMP_END",self.ramp.id,why,self.ramp.qty) end
    self.ramp=nil;if self.poll then self.poll.ramp=nil end
    if sameID and self.config then
        for i,id in ipairs(self.config.ids) do if id==sameID then self.pollIndex=i-1;break end end
    end
end
