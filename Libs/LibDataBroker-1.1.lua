-- LibDataBroker-1.1 compatible core, based on public LDB API by tekkub.
-- Self-contained standard registration API for LDB displays & minimap collectors.
-- Advertises only minor 1; later official LDB minor 4 can supersede this version.
local lib,oldminor=LibStub:NewLibrary("LibDataBroker-1.1",1)
if not lib then return end
lib.callbacks=lib.callbacks or LibStub("CallbackHandler-1.0"):New(lib)
lib.attributestorage=lib.attributestorage or {}
lib.namestorage=lib.namestorage or {}
lib.proxystorage=lib.proxystorage or {}
local storage,names,proxies=lib.attributestorage,lib.namestorage,lib.proxystorage
lib.domt=lib.domt or {
    __metatable="access denied",
    __index=function(object,key)
        local attrs=storage[object]
        return attrs and attrs[key]
    end,
    __newindex=function(object,key,value)
        local attrs=storage[object]
        if not attrs then attrs={};storage[object]=attrs end
        if attrs[key]==value then return end
        attrs[key]=value
        local name=names[object]
        if not name then return end
        lib.callbacks:Fire("LibDataBroker_AttributeChanged",name,key,value,object)
        lib.callbacks:Fire("LibDataBroker_AttributeChanged_"..name,name,key,value,object)
        lib.callbacks:Fire("LibDataBroker_AttributeChanged_"..name.."_"..key,name,key,value,object)
        lib.callbacks:Fire("LibDataBroker_AttributeChanged__"..key,name,key,value,object)
    end
}
function lib:NewDataObject(name,attributes)
    if self.proxystorage[name] then return nil end
    local object=attributes or {}
    assert(type(object)=="table","Expected data object table")
    local attrs={}
    for key,value in pairs(object) do attrs[key]=value;object[key]=nil end
    self.attributestorage[object]=attrs
    setmetatable(object,self.domt)
    self.proxystorage[name]=object
    self.namestorage[object]=name
    self.callbacks:Fire("LibDataBroker_DataObjectCreated",name,object)
    return object
end
function lib:DataObjectIterator() return pairs(self.proxystorage) end
function lib:GetDataObjectByName(name) return self.proxystorage[name] end
function lib:GetNameByDataObject(object) return self.namestorage[object] end
