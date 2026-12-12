-- v2 read coordinator. Exactly one owned search, one generation, one deadline.
-- Purchase APIs deliberately do not exist in this module.
AKZ_TRANSPORT={}
local T=AKZ_TRANSPORT
T.__index=T
function T.New(io)
    return setmetatable({io=io,generation=0,serial=0,times={},failures=0,stats={sent=0,failed=0,ignored=0}},T)
end
function T:Cancel()
    self.generation=self.generation+1;self.job=nil
end
function T:Emit(name,a,b,c) if self.io.trace then self.io.trace(name,a,b,c) end end
function T:Request(kind,ids,notBefore,callback)
    assert(not self.job,"v2 permits only one owned search")
    self.serial=self.serial+1
    local j={serial=self.serial,generation=self.generation,kind=kind,ids=ids,notBefore=notBefore or 0,
        created=self.io.now(),callback=callback,expected={}}
    for _,id in ipairs(ids) do j.expected[id]=true end
    self.job=j;self:Pump(j)
end
function T:Later(j,delay)
    j.wake=(j.wake or 0)+1
    local wake=j.wake
    self.io.after(delay,function() if self.job==j and j.generation==self.generation and j.wake==wake then self:Pump(j) end end)
end
function T:Wait(j,kind)
    if j.waitKind==kind then return end
    if j.waitKind and j.waitAt then
        j.waits=j.waits or {}
        j.waits[j.waitKind]=(j.waits[j.waitKind] or 0)+math.max(0,self.io.now()-j.waitAt)
    end
    j.waitKind=kind;j.waitAt=kind and self.io.now() or nil
end
function T:Pump(j)
    if self.job~=j or j.generation~=self.generation or j.sent then return end
    local now=self.io.now()
    while self.times[1] and now-self.times[1]>=60 do table.remove(self.times,1) end
    local deadline=math.max(j.notBefore,self.retryAt or 0)
    if self.lastSentAt then deadline=math.max(deadline,self.lastSentAt+(self.minSpacing or 0)) end
    local quota=j.kind=="DETAIL" and #self.times>=90 and self.times[1]+60.01 or nil
    if quota then deadline=math.max(deadline,quota) end
    if now<deadline then
        self:Wait(j,quota and quota>=deadline and "DETAIL_QUOTA" or "PACING")
        self:Later(j,math.max(.01,deadline-now));return
    end
    if not self.io.open() then self:Done(j,nil,"AH_CLOSED");return end
    if not self.io.ready() then
        self:Wait(j,"NATIVE_READY")
        if now-j.created>=20 then self:Done(j,nil,"READINESS_TIMEOUT") else self:Later(j,.2) end
        return
    end
    self:Wait(j,nil)
    for reason,seconds in pairs(j.waits or {}) do self:Emit("V2_SEARCH_WAIT",j.serial,reason,seconds) end
    j.sent=true;j.sentAt=now
    self.lastSentAt=now
    if j.kind=="DETAIL" then self.times[#self.times+1]=now end
    self.stats.sent=self.stats.sent+1
    if self.io.sent then self.io.sent(j) end
    self:Emit("V2_SEARCH_REQUEST",j.serial,j.kind,table.concat(j.ids,","))
    -- Ownership is installed before invoking the API (which can fire synchronously).
    local ok,err=pcall(self.io.search,j.kind,j.ids)
    if not ok then self:Done(j,nil,"SEARCH_API_ERROR: "..tostring(err));return end
    -- Real detail answers take ~0.1 s; do not sit 8 s on a lost one.
    self.io.after(j.kind=="DETAIL" and 3 or 8,function() if self.job==j and j.sent then self:Done(j,nil,"SEARCH_RESPONSE_TIMEOUT") end end)
end
function T:Done(j,data,err)
    if self.job~=j or j.generation~=self.generation then return end
    self.job=nil;j.wake=(j.wake or 0)+1
    if err and j.soft then self.stats.failed=self.stats.failed+1
    elseif err then
        self.failures=self.failures+1;self.stats.failed=self.stats.failed+1
        self.retryAt=self.io.now()+math.min(8,2^(math.min(3,self.failures)))
    else self.failures=0;self.retryAt=nil end
    self:Emit(err and "V2_SEARCH_FAILED" or "V2_SEARCH_RESULT",j.serial,err or j.kind,self.io.now()-(j.sentAt or j.created))
    if j.nativeAt then self:Emit("V2_UI_RESULT_DELAY",j.serial,j.kind,math.max(0,self.io.now()-j.nativeAt)) end
    j.callback(data,err,j)
end
function T:Browse(j,settled)
    if self.job~=j then return end
    local ok,source=pcall(self.io.browse)
    if not ok or type(source)~="table" then self:Done(j,nil,"BROWSE_READ_ERROR");return end
    local rows,count={},0
    for _,r in ipairs(source) do
        local id=r.itemKey and r.itemKey.itemID
        if j.expected[id] and not rows[id] then
            rows[id]={price=r.minPrice or 0,qty=r.totalQuantity or 0,owner=r.containsOwnerItem};count=count+1
        end
    end
    if not settled and count<#j.ids and not (self.io.actionable and self.io.actionable(rows)) then
        if not j.settle then j.settle=true;self.io.after(.1,function() self:Browse(j,true) end) end
        return
    end
    self:Emit("V2_BROWSE_SNAPSHOT",j.serial,count,#j.ids)
    self:Done(j,rows)
end
function T:Event(event,id)
    local j=self.job
    if event=="AUCTION_HOUSE_THROTTLED_SYSTEM_READY" and j and not j.sent then self:Later(j,0);return end
    if not j or not j.sent then return end
    if event=="AUCTION_HOUSE_NEW_RESULTS_RECEIVED" then
        local matches=(j.kind=="BROWSE" and id==nil) or (j.kind=="DETAIL" and type(id)=="table" and id.itemID==j.ids[1])
        if matches and not j.nativeAt then j.nativeAt=self.io.now();self:Emit("V2_NATIVE_RESULTS_RECEIVED",j.serial,j.kind,type(id)=="table" and id.itemID or nil) end
        return -- measure cache/UI timing before relying on this optional signal
    end
    if event=="AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" and j.kind=="BROWSE" then self:Browse(j,false)
    elseif (event=="COMMODITY_SEARCH_RESULTS_UPDATED" or event=="COMMODITY_SEARCH_RESULTS_ADDED") and j.kind=="DETAIL" and id==j.ids[1] then
        local ok,rows=pcall(self.io.detail,id)
        if ok and type(rows)=="table" then self:Done(j,rows) else self:Done(j,nil,"DETAIL_READ_ERROR") end
    elseif event=="AUCTION_HOUSE_BROWSE_FAILURE" then
        if j.kind=="BROWSE" then self:Done(j,nil,"SHARED_BROWSE_FAILURE_WHILE_PENDING")
        elseif self.io.now()-(j.sentAt or 0)>=.03 and self.io.now()>=(self.purchaseQuietUntil or 0) then
            -- 2.4.1: session 27 had 103 detail "timeouts"; 102 were this failure
            -- arriving 0.08-0.18 s after our own detail query. It IS the answer:
            -- skip the object now, without backoff, instead of idling 3 s + 2 s.
            j.soft=true;self:Done(j,nil,"DETAIL_DATABASE_ERROR")
        else self.stats.ignored=self.stats.ignored+1;self:Emit("V2_SHARED_BROWSE_FAILURE_IGNORED",j.serial,j.kind) end
    end
end
