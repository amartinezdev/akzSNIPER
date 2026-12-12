-- akzSNIPER scheduler: no AH APIs, timers or purchase actions.
AKZ_SCAN = {}
local S = AKZ_SCAN
S.MAX_ITEMS=150 -- longest object list (Editar > Añadir / categorias)
-- 3.5.0 object categories for Editar (vanilla trade goods; names are the
-- English fallback until the client returns the localized name)
S.CATEGORIES={
    {key="mineria",label="Minería",items={
        {2770,"Copper Ore"},{2771,"Tin Ore"},{2775,"Silver Ore"},{2772,"Iron Ore"},{2776,"Gold Ore"},{3858,"Mithril Ore"},
        {7911,"Truesilver Ore"},{10620,"Thorium Ore"},{11370,"Dark Iron Ore"},{2840,"Copper Bar"},{3576,"Tin Bar"},{2841,"Bronze Bar"},
        {2842,"Silver Bar"},{3575,"Iron Bar"},{3577,"Gold Bar"},{3859,"Steel Bar"},{3860,"Mithril Bar"},{6037,"Truesilver Bar"},
        {12359,"Thorium Bar"},{11371,"Dark Iron Bar"},{12360,"Arcanite Bar"},{2835,"Rough Stone"},{2836,"Coarse Stone"},{2838,"Heavy Stone"},
        {7912,"Solid Stone"},{12365,"Dense Stone"},
    }},
    {key="plantas",label="Plantas",items={
        {2447,"Peacebloom"},{765,"Silverleaf"},{2449,"Earthroot"},{785,"Mageroyal"},{2450,"Briarthorn"},{2452,"Swiftthistle"},
        {3820,"Stranglekelp"},{2453,"Bruiseweed"},{3355,"Wild Steelbloom"},{3369,"Grave Moss"},{3356,"Kingsblood"},{3357,"Liferoot"},
        {3818,"Fadeleaf"},{3821,"Goldthorn"},{3358,"Khadgar's Whisker"},{3819,"Wintersbite"},{4625,"Firebloom"},{8831,"Purple Lotus"},
        {8836,"Arthas' Tears"},{8838,"Sungrass"},{8839,"Blindweed"},{8845,"Ghost Mushroom"},{8846,"Gromsblood"},{13464,"Golden Sansam"},
        {13463,"Dreamfoil"},{13465,"Mountain Silversage"},{13466,"Plaguebloom"},{13467,"Icecap"},{13468,"Black Lotus"},
    }},
    {key="telas",label="Telas",items={
        {2589,"Linen Cloth"},{2592,"Wool Cloth"},{4306,"Silk Cloth"},{4338,"Mageweave Cloth"},{14047,"Runecloth"},{14256,"Felcloth"},
        {14342,"Mooncloth"},{2996,"Bolt of Linen Cloth"},{2997,"Bolt of Woolen Cloth"},{4305,"Bolt of Silk Cloth"},{4339,"Bolt of Mageweave"},{14048,"Bolt of Runecloth"},
    }},
    {key="cuero",label="Cuero",items={
        {2934,"Ruined Leather Scraps"},{2318,"Light Leather"},{2319,"Medium Leather"},{4234,"Heavy Leather"},{4304,"Thick Leather"},{8170,"Rugged Leather"},
        {783,"Light Hide"},{4232,"Medium Hide"},{4235,"Heavy Hide"},{8169,"Thick Hide"},{8171,"Rugged Hide"},{4231,"Cured Light Hide"},
        {4233,"Cured Medium Hide"},{4236,"Cured Heavy Hide"},{8172,"Cured Thick Hide"},
    }},
    {key="encantamiento",label="Encantam.",items={
        {10940,"Strange Dust"},{11083,"Soul Dust"},{11137,"Vision Dust"},{11176,"Dream Dust"},{16204,"Illusion Dust"},{10938,"Lesser Magic Essence"},
        {10939,"Greater Magic Essence"},{10998,"Lesser Astral Essence"},{11082,"Greater Astral Essence"},{11134,"Lesser Mystic Essence"},{11135,"Greater Mystic Essence"},{11174,"Lesser Nether Essence"},
        {11175,"Greater Nether Essence"},{16202,"Lesser Eternal Essence"},{16203,"Greater Eternal Essence"},{10978,"Small Glimmering Shard"},{11084,"Large Glimmering Shard"},{11138,"Small Glowing Shard"},
        {11139,"Large Glowing Shard"},{11177,"Small Radiant Shard"},{11178,"Large Radiant Shard"},{14343,"Small Brilliant Shard"},{14344,"Large Brilliant Shard"},
    }},
}
-- "Mi lista" default: 12 of the trade goods sold most per day on the auction
-- house (market data of November 2026, ammunition excluded).
S.TOP_SELLERS={
    {14047,"Runecloth"},{4306,"Silk Cloth"},{2592,"Wool Cloth"},{8170,"Rugged Leather"},
    {4338,"Mageweave Cloth"},{2838,"Heavy Stone"},{2841,"Bronze Bar"},{4304,"Thick Leather"},
    {4234,"Heavy Leather"},{3858,"Mithril Ore"},{10620,"Thorium Ore"},{12359,"Thorium Bar"},
}
function S.TopRank(id)
    for i,row in ipairs(S.TOP_SELLERS) do if row[1]==id then return i end end
end
function S.CategoryOf(id)
    for _,c in ipairs(S.CATEGORIES) do for _,row in ipairs(c.items) do if row[1]==id then return c.key,row[2] end end end
end

-- Lowest last-check timestamp wins; discount breaks ties. A failed summary
-- sleeps briefly, but a changed summary price makes the item eligible again.



-- akz's default target preset; all prices are copper per unit.
function AKZ_SCAN.DefaultItems()
    local defaults={
        {2589,"Linen Cloth",16},
        {2592,"Wool Cloth",150},
        {4306,"Silk Cloth",100},
        {3820,"Stranglekelp",200},
        {2318,"Light Leather",67},
        {4338,"Mageweave Cloth",300},
        {2319,"Medium Leather",100},
        {10940,"Strange Dust",90},
        {2450,"Briarthorn",330},
        {3356,"Kingsblood",130},
        {3818,"Fadeleaf",500},
        {4305,"Bolt of Silk Cloth",500},
    }
    local items,settings={},{}
    for i,row in ipairs(defaults) do
        items[i]={id=row[1],name=row[2],defaultMax=row[3]}
        settings[row[1]]={enabled=true,max=row[3]}
    end
    return items,settings
end

-- Scan modes: 12 stored slots with one priority, or a selected set of 1-6
-- objects, all with a guaranteed round-robin detailed turn.
local function copyIDs(source,limit)
    local list,seen={},{}
    if type(source)=="table" then
        for _,raw in ipairs(source) do
            local id=tonumber(raw)
            if id and id>=1 and id<=9999999 and id==math.floor(id) and not seen[id] and #list<limit then
                list[#list+1]=id;seen[id]=true
            end
        end
    end
    return list
end
-- 2.4.2 TODOS (12): every active object is watched and YOUR LIST (the objects
-- of modes 1-6, up to 6, in its order) goes first; with no list, the single
-- wide priority of before
local function syncMode(prefs)
    if prefs.scanItemLimit==12 then
        local list=copyIDs(prefs.scanItemIDs,6)
        if #list==0 and prefs.widePriorityItemID then list={prefs.widePriorityItemID} end
        prefs.priorityItemIDs=list;prefs.prioritySlots=#list
    else prefs.priorityItemIDs=copyIDs(prefs.scanItemIDs,prefs.scanItemLimit);prefs.prioritySlots=prefs.scanItemLimit end
    prefs.priorityItemID=prefs.priorityItemIDs[1]
end
function S.NormalizePriorities(prefs,items,settings)
    local count=tonumber(prefs.scanItemLimit)
    if not count or count~=math.floor(count) or (count~=12 and (count<1 or count>6)) then count=12 end
    prefs.scanItemLimit=count
    if not prefs.widePriorityItemID then
        prefs.widePriorityItemID=prefs.priorityItemID or (type(prefs.priorityItemIDs)=="table" and prefs.priorityItemIDs[1])
        if not prefs.widePriorityItemID then
            if settings[2592] and settings[2592].enabled and settings[2592].max>0 then prefs.widePriorityItemID=2592
            else
                for _,it in ipairs(items) do
                    local cfg=settings[it.id]
                    if cfg and cfg.enabled and cfg.max>0 then prefs.widePriorityItemID=it.id;break end
                end
            end
        end
    end
    prefs.scanItemIDs=copyIDs(prefs.scanItemIDs,count==12 and 6 or count)
    syncMode(prefs)
    return prefs.priorityItemIDs,prefs.prioritySlots
end
function S.PriorityMap(prefs)
    local map={}
    for i,id in ipairs(prefs.priorityItemIDs or {}) do map[id]=i end
    return map
end
function S.ScanMap(prefs,items,settings)
    local map={}
    if prefs.scanItemLimit==12 then
        for _,it in ipairs(items) do if settings[it.id] and settings[it.id].enabled then map[it.id]=true end end
    else
        for _,id in ipairs(prefs.scanItemIDs or {}) do map[id]=true end
    end
    return map
end
function S.ScopedTargets(prefs,items,settings)
    local included=S.ScanMap(prefs,items,settings)
    local copy={}
    for _,it in ipairs(items) do
        local cfg=settings[it.id]
        copy[it.id]={enabled=included[it.id] and cfg and cfg.enabled or false,max=cfg and cfg.max or 0}
    end
    return copy
end
function S.ValidatePriorities(prefs,items,settings)
    local list=prefs.priorityItemIDs or {}
    local exists={}
    for _,it in ipairs(items) do exists[it.id]=true end
    if prefs.scanItemLimit==12 then
        -- 2.4.2 TODOS: the objects of your list that are active and have a price, in order
        local copy={}
        for _,id in ipairs(list) do
            local cfg=settings[id]
            if exists[id] and cfg and cfg.enabled and cfg.max>0 then copy[#copy+1]=id end
        end
        if #copy==0 then return nil,AKZ_L"Elige al menos un objeto prioritario con precio (Editar > Añadir prioridad)." end
        return copy
    end
    local expected=prefs.scanItemLimit
    if #list~=expected then return nil,string.format(AKZ_L"Selecciona %d objetos para este modo: tienes %d.",expected,#list) end
    local copy={}
    for i,id in ipairs(list) do
        local cfg=settings[id]
        if not exists[id] or not cfg or not cfg.enabled or cfg.max<=0 then
            return nil,AKZ_L"Objeto seleccionado no disponible: ItemID "..id..AKZ_L". Activarlo y configurar su precio, o quitarlo del modo."
        end
        copy[i]=id
    end
    return copy
end
function S.SetScanMode(prefs,count)
    count=tonumber(count)
    if not count or count~=math.floor(count) or (count~=12 and (count<1 or count>6)) then return false end
    prefs.scanItemLimit=count
    prefs.scanItemIDs=copyIDs(prefs.scanItemIDs,count==12 and 6 or count)
    if count~=12 and #prefs.scanItemIDs==0 and prefs.widePriorityItemID then prefs.scanItemIDs[1]=prefs.widePriorityItemID end
    syncMode(prefs)
    return true
end
function S.ToggleScanItem(prefs,id)
    -- 2.4.2 in TODOS the same list is edited (up to 6 priorities, in order)
    local cap=prefs.scanItemLimit==12 and 6 or prefs.scanItemLimit
    if type(prefs.scanItemIDs)~="table" then prefs.scanItemIDs={} end
    local list=prefs.scanItemIDs
    for i,chosen in ipairs(list) do
        if chosen==id then table.remove(list,i);syncMode(prefs);return true end
    end
    if #list>=cap then return false,prefs.scanItemLimit==12 and AKZ_L"Ya tienes 6 prioridades. Quita una para añadir otra." or AKZ_L"El modo ya tiene todos sus objetos. Quita uno para cambiarlo." end
    list[#list+1]=id
    if prefs.scanItemLimit==12 and #list==1 then prefs.widePriorityItemID=id end
    syncMode(prefs);return true
end
-- Prioritize actionable opportunities before spending any AH capacity on rotation.

-- Named target profiles. Budget, keys, gold floor and history stay global.
AKZ_PROFILES={}
local P=AKZ_PROFILES
local function profileName(raw)
    if type(raw)~="string" then return nil end
    local name=raw:gsub("^%s+", ""):gsub("%s+$", "")
    if name=="" or #name>48 or name:find("[%c|]") then return nil end
    return name,name:lower()
end
local function clone(value)
    if type(value)~="table" then return value end
    local result={}
    for key,v in pairs(value) do result[key]=clone(v) end
    return result
end
function P.Key(name)
    local _,key=profileName(name)
    return key
end
function P.Init(db)
    if type(db.profiles)~="table" then db.profiles={} end
    if not db.profiles[db.activeProfileKey or false] then db.activeProfileKey=nil end
end
function P.Validate(profile)
    if type(profile)~="table" or profile.version~=1 or not profileName(profile.name)
        or type(profile.targets)~="table" or #profile.targets<1 or #profile.targets>S.MAX_ITEMS then return nil,AKZ_L"Perfil incompleto o no compatible." end
    local count=profile.scanItemLimit
    if type(count)~="number" or count~=math.floor(count) or (count~=12 and (count<1 or count>6)) then return nil,AKZ_L"Modo de perfil no valido." end
    local items,settings,seen={},{},{}
    for i,row in ipairs(profile.targets) do
        if type(row)~="table" then return nil,AKZ_L"Lista de objetos no valida." end
        local id,max=row.id,row.max
        if type(id)~="number" or id<1 or id>9999999 or id~=math.floor(id) or seen[id]
            or type(max)~="number" or max<0 or max>100000 or max~=math.floor(max)
            or type(row.enabled)~="boolean" then return nil,AKZ_L"Lista de objetos no valida." end
        seen[id]=true;items[i]={id=id};settings[id]={enabled=row.enabled,max=max}
    end
    if type(profile.cycleInterval)~="number" or profile.cycleInterval<1 or profile.cycleInterval>5
        or profile.cycleInterval~=profile.cycleInterval then return nil,AKZ_L"Intervalo del perfil no valido." end
    if type(profile.scanItemIDs)~="table" or #profile.scanItemIDs>6 then return nil,AKZ_L"Seleccion del perfil no valida." end
    local chosen={}
    for _,id in ipairs(profile.scanItemIDs) do
        if type(id)~="number" or id<1 or id>9999999 or id~=math.floor(id) or (count~=12 and not seen[id]) or chosen[id] then return nil,AKZ_L"Seleccion del perfil no valida." end
        chosen[id]=true
    end
    local db={scanItemLimit=count,scanItemIDs=clone(profile.scanItemIDs),widePriorityItemID=profile.widePriorityItemID}
    S.NormalizePriorities(db,items,settings)
    local ids,why=S.ValidatePriorities(db,items,settings)
    if not ids then return nil,why end
    return true
end
function P.Capture(db,name,items,settings,interval)
    local clean=profileName(name)
    if not clean then return nil,AKZ_L"Nombre: 1-48 caracteres, sin saltos de linea ni |." end
    local profile={version=1,name=clean,scanItemLimit=db.scanItemLimit or 12,
        scanItemIDs=clone(db.scanItemIDs or {}),widePriorityItemID=db.widePriorityItemID,
        cycleInterval=tonumber(interval),targets={}}
    for i,it in ipairs(items) do
        local cfg=settings[it.id]
        profile.targets[i]={id=it.id,max=cfg and cfg.max,enabled=cfg and cfg.enabled or false}
    end
    local ok,why=P.Validate(profile)
    if not ok then return nil,why end
    return profile
end
function P.Save(db,name,items,settings,interval,overwrite)
    local clean,key=profileName(name)
    if not clean then return nil,AKZ_L"Escribe un nombre de perfil valido." end
    P.Init(db)
    if db.profiles[key] and not overwrite then return nil,AKZ_L"Ese nombre ya existe. Seleccionalo y pulsa Actualizar." end
    local profile,why=P.Capture(db,clean,items,settings,interval)
    if not profile then return nil,why end
    local previous=db.profiles[key]
    profile.createdAt=previous and previous.createdAt or (type(time)=="function" and time() or 0)
    profile.updatedAt=type(time)=="function" and time() or 0
    db.profiles[key]=profile;db.activeProfileKey=key;db.scanCycleInterval=profile.cycleInterval
    return key
end
function P.Apply(db,key)
    local profile=type(db.profiles)=="table" and db.profiles[key]
    local ok,why=P.Validate(profile)
    if not ok then return nil,why end
    -- akzSNIPER 1.0.5: prices belong to the object, not to the profile; the
    -- object's own price (catalog) wins and the profile is aligned with it.
    if type(db.catalog)=="table" then
        for _,row in ipairs(profile.targets) do
            local price=tonumber(db.catalog[row.id])
            if price and price>0 then row.max=price end
        end
    end
    local copy=clone(profile)
    db.targets=copy.targets;db.scanItemLimit=copy.scanItemLimit;db.scanItemIDs=copy.scanItemIDs
    db.widePriorityItemID=copy.widePriorityItemID;db.priorityItemID=copy.widePriorityItemID
    db.priorityItemIDs=nil;db.prioritySlots=nil
    db.activeProfileKey=key;db.scanCycleInterval=copy.cycleInterval
    return copy.cycleInterval
end
function P.Delete(db,key)
    if type(db.profiles)~="table" or not db.profiles[key] then return nil,AKZ_L"Selecciona un perfil guardado." end
    db.profiles[key]=nil
    if db.activeProfileKey==key then db.activeProfileKey=nil end
    return true
end
function P.List(db)
    local rows={}
    for key,profile in pairs(type(db.profiles)=="table" and db.profiles or {}) do
        if type(key)=="string" and type(profile)=="table" and type(profile.name)=="string" then rows[#rows+1]={key=key,profile=profile} end
    end
    table.sort(rows,function(a,b) return a.key<b.key end)
    return rows
end
function P.Matches(profile,db,items,settings,interval)
    if type(profile)~="table" or type(profile.targets)~="table" or type(profile.scanItemIDs)~="table" or profile.scanItemLimit~=db.scanItemLimit or profile.cycleInterval~=tonumber(interval)
        or profile.widePriorityItemID~=db.widePriorityItemID or #profile.targets~=#items then return false end
    for i,it in ipairs(items) do
        local row,cfg=profile.targets[i],settings[it.id]
        if not row or not cfg or row.id~=it.id or row.max~=cfg.max or row.enabled~=cfg.enabled then return false end
    end
    local ids=db.scanItemIDs or {}
    if #profile.scanItemIDs~=#ids then return false end
    for i,id in ipairs(ids) do if profile.scanItemIDs[i]~=id then return false end end
    return true
end
function P.Label(db,items,settings,interval)
    local profile=type(db.profiles)=="table" and db.profiles[db.activeProfileKey or false]
    if type(profile)~="table" or type(profile.name)~="string" then return AKZ_L"Sin perfil" end
    return profile.name..(P.Matches(profile,db,items,settings,interval) and "" or " *")
end

-- Status thresholds are excess time relative to the configured cycle target.
function S.CycleHealth(elapsed,target)
    local excess=elapsed-target
    if excess>2 then return "LONG",1,.30,.30 end
    if excess>=.5 then return "MID",1,.82,.20 end
    return "OK",.30,.90,.50
end

-- Per-addon detail budget, deliberately below Blizzard's documented 100/min.
-- Browse calls have no documented identical quota; do not invent one for them.
-- Keep this state across STOP/START and profile switches, until an actual reload.
-- Only suppress an identified listing. Equal price and quantity do not prove
-- the same offer: competitors may post a NEW auction with those exact values.
function S.DetailKey(rows)
    local ids,lowest={},nil
    for _,row in ipairs(rows or {}) do
        if (row.buyable or 0)>0 then
            if not lowest or row.price<lowest then ids={};lowest=row.price end
            if row.price==lowest then
                if not row.auctionID or row.auctionID<=0 then return nil end
                ids[#ids+1]=tostring(row.auctionID)
            end
        end
    end
    table.sort(ids)
    return #ids>0 and table.concat(ids,",") or nil
end

-- Blizzard subtracts numOwnerItems when calculating purchasable supply.

-- Escalate consecutive backend failures, not independent errors separated by
-- successful responses. Keep the already imposed deadline and rolling quota.

-- Browse gives total supply, not cheap-tier quantity. Quote ONE unit only;
-- server quote is the price/affordability authority before a later confirm input.
