-- LibStub, public domain; compatible with the standard LibStub 1.0 API.
-- https://github.com/lua-wow/LibStub (upstream minor 2).
local MAJOR, MINOR = "LibStub", 2
local stub = _G[MAJOR]
if not stub or (stub.minor or 0) < MINOR then
    stub = stub or {libs={},minors={}}
    stub.libs = stub.libs or {}
    stub.minors = stub.minors or {}
    stub.minor = MINOR
    _G[MAJOR]=stub
    function stub:NewLibrary(major, minor)
        assert(type(major)=="string", "Library major name expected")
        local n=tonumber(minor) or tonumber(tostring(minor):match("%d+"))
        assert(n,"Library minor version expected")
        local old=self.minors[major]
        if old and old>=n then return nil end
        self.minors[major]=n
        self.libs[major]=self.libs[major] or {}
        return self.libs[major],old
    end
    function stub:GetLibrary(major,silent)
        if not self.libs[major] and not silent then error("Cannot find library "..tostring(major),2) end
        return self.libs[major],self.minors[major]
    end
    function stub:IterateLibraries() return pairs(self.libs) end
    setmetatable(stub,{__call=stub.GetLibrary})
end
