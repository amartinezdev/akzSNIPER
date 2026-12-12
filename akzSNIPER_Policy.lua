-- v2 purchase policy. Pure Lua: no frames, timers, AH calls or SavedVariables.
AKZ_POLICY = {}
local P=AKZ_POLICY
function P.Whole(n)
    n=tonumber(n)
    return n and n==n and n>=0 and n<math.huge and n==math.floor(n) and n or nil
end
function P.Config(c)
    if type(c)~="table" or (c.scope~=12 and (not P.Whole(c.scope) or c.scope<1 or c.scope>6)) then return nil,"Modo de objetos invalido" end
    if not P.Whole(c.maxUnits) or c.maxUnits<1 or c.maxUnits>200 then return nil,"Cantidad maxima invalida" end
    if not P.Whole(c.budget) or c.budget<1 or c.budget>2147483600 or not P.Whole(c.floor) then return nil,"Limites monetarios invalidos" end
    if type(c.interval)~="number" or c.interval~=c.interval or c.interval<1 or c.interval>5 then return nil,"Intervalo invalido" end
    if c.autoConfirm~=nil and type(c.autoConfirm)~="boolean" then return nil,"Confirmacion invalida" end
    if c.competitiveScan~=nil and type(c.competitiveScan)~="boolean" then return nil,"Modo competitivo invalido" end
    if c.quotePoll~=nil and type(c.quotePoll)~="boolean" then return nil,"Cotizacion continua invalida" end
    local seen,n={},0
    for _,id in ipairs(c.ids or {}) do
        local t=c.targets and c.targets[id]
        if not P.Whole(id) or id<1 or seen[id] or not t or not t.enabled or not P.Whole(t.max) or t.max<1 then return nil,"Objeto invalido o desactivado" end
        seen[id]=true;n=n+1
    end
    local prioritiesSeen=seen[c.priority]
    for _,id in ipairs(c.priorities or {}) do if not seen[id] then prioritiesSeen=false end end
    if n==0 or (c.scope<12 and n~=c.scope) or n>((AKZ_SCAN and AKZ_SCAN.MAX_ITEMS) or 40) or (c.scope==12 and not prioritiesSeen) then return nil,"Seleccion incompleta" end
    return c
end
function P.Candidates(c,rows,last,cash,exclude)
    local out={}
    local spare=P.Whole(cash) and math.max(0,cash-c.floor) or 0
    for _,id in ipairs(c.ids) do
        local r,t=rows[id],c.targets[id]
        if id~=exclude and r and P.Whole(r.price) and r.price>0 and (tonumber(r.qty) or 0)>0
            and r.price<=math.min(t.max,c.budget,spare) then
            out[#out+1]={id=id,price=r.price,qty=r.qty,owner=r.owner,last=last[id] or -math.huge,ratio=r.price/t.max}
        end
    end
    table.sort(out,function(a,b)
        if a.last~=b.last then return a.last<b.last end
        if a.ratio~=b.ratio then return a.ratio<b.ratio end
        return a.id<b.id
    end)
    return out
end
function P.Detail(rows)
    local price,qty,evidence=nil,0,{}
    for _,r in ipairs(rows) do
        local n=math.max(0,(P.Whole(r.quantity) or 0)-(P.Whole(r.numOwnerItems) or 0))
        if P.Whole(r.unitPrice) and r.unitPrice>0 and n>0 then
            if not price or r.unitPrice<price then price=r.unitPrice;qty=n
            elseif r.unitPrice==price then qty=qty+n end
        end
        if #evidence<8 then evidence[#evidence+1]={price=r.unitPrice,quantity=r.quantity,ownerQuantity=r.numOwnerItems or 0,buyable=n,auctionID=r.auctionID} end
    end
    return price or 0,qty,evidence
end
-- 2.3.0 strict lots: every buyable unit at or below the item's maximum,
-- cheapest first. Owner units never count. Higher tiers are never included.
function P.Ladder(rows,ceiling)
    local tiers={}
    for _,r in ipairs(rows or {}) do
        local n=math.max(0,(P.Whole(r.quantity) or 0)-(P.Whole(r.numOwnerItems) or 0))
        if P.Whole(r.unitPrice) and r.unitPrice>0 and n>0 and (not ceiling or r.unitPrice<=ceiling) then
            tiers[#tiers+1]={price=r.unitPrice,qty=n}
        end
    end
    table.sort(tiers,function(a,b) return a.price<b.price end)
    return tiers
end
-- Fill cheapest first inside max price, units, transaction budget and gold
-- reserve. Returns units, exact expected total and the highest unit price used.
function P.Fill(c,id,tiers,cash,limit)
    local t=c.targets[id]
    if not t or not t.enabled or not P.Whole(cash) then return 0,0,0 end
    local cap=math.min(c.maxUnits,P.Whole(limit) or c.maxUnits)
    local spare=cash-c.floor
    local n,total,top=0,0,0
    for _,tier in ipairs(tiers or {}) do
        if tier.price>t.max or n>=cap then break end
        local room=math.min(tier.qty,cap-n,math.floor((c.budget-total)/tier.price),math.floor((spare-total)/tier.price))
        if room<1 then break end
        n=n+room;total=total+room*tier.price;top=tier.price
    end
    return n,total,top
end
function P.Quantity(c,id,price,qty,cash)
    local t=c.targets[id]
    if not t or not t.enabled or not P.Whole(price) or price<1 or price>t.max or not P.Whole(cash) then return 0 end
    return math.max(0,math.min(P.Whole(qty) or 0,c.maxUnits,math.floor(c.budget/price),math.floor(math.max(0,cash-c.floor)/price)))
end
function P.Quote(c,q,unit,total,cash)
    unit,total=P.Whole(unit),P.Whole(total)
    if not unit or not total or unit<1 or total<1 then return false,"Precio del servidor invalido" end
    if unit>q.ceiling or total>q.ceiling*q.quantity then return false,"Precio del servidor supera el maximo por objeto" end
    if q.quantity==1 and unit~=total then return false,"Precio unitario y total incoherentes" end
    -- A single unit has an exact price: an increase still inside the configured
    -- ceiling is valid. For multi-unit lots retain the mixed-tier price guard.
    -- Strict lot: the server total may never exceed the exact sum of the
    -- verified units below the maximum. Missing units -> fresh read, never a
    -- silent fill with dearer tiers.
    if q.quantity>1 and P.Whole(q.expected) and q.expected>0 then
        if total>q.expected then return false,"Parte del lote ya no esta; requiere lectura fresca" end
    elseif q.autoConfirm and q.quantity>1 and (not P.Whole(q.observed) or total>q.observed*q.quantity) then
        return false,"El lote cambio de precio; requiere lectura fresca"
    end
    if total>q.budget then return false,"Precio total supera el presupuesto" end
    if not P.Whole(cash) or cash-total<c.floor then return false,"La compra vulneraria la reserva de oro" end
    return true
end

-- A known rejected listing sleeps briefly. Quantity is mutable and does not
-- make the same auction identity new. New IDs/prices or missing IDs stay eligible.
function P.DetailKey(rows,price)
    local ids={}
    for _,r in ipairs(rows) do
        if r.unitPrice==price and (tonumber(r.quantity) or 0)>(tonumber(r.numOwnerItems) or 0) then
            if not P.Whole(r.auctionID) or r.auctionID<1 then return nil end
            ids[#ids+1]=tostring(r.auctionID)
        end
    end
    table.sort(ids)
    return #ids>0 and table.concat(ids,",") or nil
end
function P.SameRejected(rejected,key,price,qty,now)
    -- A fresh read where the same listing LOST units shows another buyer took
    -- part of it: the remainder is real and eligible immediately.
    if rejected and P.Whole(qty) and P.Whole(rejected.qty) and qty<rejected.qty then return false end
    return rejected and key and rejected.key==key and rejected.price==price
        and now<rejected.untilAt
end
