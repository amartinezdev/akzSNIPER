-- Small CallbackHandler-1.0 compatible fallback, for standalone offline use.
-- Implements the public New/RegisterCallback/UnregisterCallback/UnregisterAllCallbacks/Fire contract.
-- Based on the CallbackHandler API by the Ace3 development team (BSD-2-Clause);
-- this compact compatibility implementation is a Supasensory adaptation, minor 1.
local lib=LibStub:NewLibrary("CallbackHandler-1.0",1)
if not lib then return end
function lib:New(target,regName,unregName,unregAllName)
    regName=regName or "RegisterCallback"
    unregName=unregName or "UnregisterCallback"
    if unregAllName==nil then unregAllName="UnregisterAllCallbacks" end
    local handlers={}
    local registry={}
    function registry:Fire(event,...)
        local eventHandlers=handlers[event]
        if not eventHandlers then return end
        -- snapshot avoids an event callback altering the traversal cursor
        local pending={}
        for owner,fn in pairs(eventHandlers) do pending[#pending+1]={owner,fn} end
        for _,entry in ipairs(pending) do
            if eventHandlers[entry[1]]==entry[2] then
                if type(securecallfunction)=="function" then securecallfunction(entry[2],event,...)
                else pcall(entry[2],event,...) end
            end
        end
    end
    target[regName]=function(owner,event,method,arg)
        assert(type(event)=="string","Expected callback event name")
        method=method or event
        local callback
        if type(method)=="string" then
            assert(type(owner)=="table" and type(owner[method])=="function","Missing callback method")
            if arg~=nil then callback=function(...) owner[method](owner,arg,...) end
            else callback=function(...) owner[method](owner,...) end end
        else
            assert(type(method)=="function","Expected callback function")
            if arg~=nil then callback=function(...) method(arg,...) end
            else callback=method end
        end
        local bucket=handlers[event]
        if not bucket then bucket={};handlers[event]=bucket end
        local first=not next(bucket)
        bucket[owner]=callback
        if first and registry.OnUsed then registry.OnUsed(registry,target,event) end
    end
    target[unregName]=function(owner,event)
        local bucket=handlers[event]
        if not bucket then return end
        bucket[owner]=nil
        if not next(bucket) and registry.OnUnused then registry.OnUnused(registry,target,event) end
    end
    if unregAllName then
        target[unregAllName]=function(owner)
            for event,bucket in pairs(handlers) do
                bucket[owner]=nil
                if not next(bucket) and registry.OnUnused then registry.OnUnused(registry,target,event) end
            end
        end
    end
    return registry
end
