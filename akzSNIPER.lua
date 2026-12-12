-- akzSNIPER 3.0.0 (sucesor de akzSNIPPER 3.6.1), by akz.
-- Based on Supasensory AH Sniper 0.28.4, distributed under MIT (LICENSE.txt).
-- Existing windows and isolated read-only labs. Live session ownership is AKZ_ENGINE.
-- Player input requests price; Forever can confirm that validated quote on its event.
-- Saved settings, frames and commands are isolated from the original addon.

local VERSION = "3.0.0"
assert(AKZ_ENGINE and AKZ_POLICY and AKZ_TRANSPORT,"akzSNIPER v2 engine modules missing")
local PREFIX = "|cffffffff[|rakz|cfffff468SNIPER|r|cffffffff]|r "
local ITEMS = AKZ_SCAN.DefaultItems()

-- Authorized default preset. Saved custom targets still take precedence.
local targetSettings = {}
local savedTargetsRestored = false
for _, it in ipairs(ITEMS) do
    targetSettings[it.id] = {enabled=true, max=it.defaultMax}
end
local function itemDisplayName(id, old)
    if old and old.id==id and old.name then return old.name end
    local name
    if type(GetItemInfo)=="function" then
        local ok, value=pcall(GetItemInfo,id)
        if ok and type(value)=="string" and value~="" then name=value end
    end
    if not name and C_Item and type(C_Item.GetItemNameByID)=="function" then
        local ok,value=pcall(C_Item.GetItemNameByID,id)
        if ok and type(value)=="string" and value~="" then name=value end
    end
    if not name and AKZ_SCAN and AKZ_SCAN.CategoryOf then
        local _,fallback=AKZ_SCAN.CategoryOf(id);name=fallback
    end
    return name or ("Item "..tostring(id))
end
-- A user-selected production priority is authoritative. When an existing
-- saved target becomes disabled/unconfigured or its ID is replaced, do NOT
-- silently prioritize a different commodity. Require an explicit new choice.
-- Old installations without this preference retain their prior default:
-- enabled/configured Wool, otherwise the first eligible target.
-- Defined here, rather than later, to make priority selection available to
-- the existing preference loader and scan planner without adding Lua locals.
local preferences={}
local function preferredPriorityID()
    local list=preferences.priorityItemIDs
    local chosen=type(list)=="table" and list[1] or preferences.priorityItemID
    if chosen then
        local cfg=targetSettings[chosen]
        return cfg and cfg.enabled and cfg.max>0 and chosen or nil
    end
    if type(list)=="table" then return nil end
    local wool=targetSettings[2592]
    if wool and wool.enabled and wool.max>0 then return 2592 end
    for _,it in ipairs(ITEMS) do
        local cfg=targetSettings[it.id]
        if cfg and cfg.enabled and cfg.max>0 then return it.id end
    end
end

-- Every lab attempt is session-only; it never creates a buying candidate,
-- calls ConfirmCommoditiesPurchase, or updates SavedVariables.
local LL={trials={},ahBudget={searchTimes={}}}
AKZ_LL=LL -- 1.3.0 shared with akzSNIPER_Stock.lua
function LL.prefs() return preferences end
local updateCandidateDashboard
local dashboardFrame, dashboardRows, dashboardInfo, dashboardEvidence, dashboardHeading
local purchaseHistoryFrame, purchaseHistoryText, purchaseHistoryScrollChild, balanceStatusDisplay
local refreshPurchaseHistory

-- One WoW UISpecialFrames proxy, NOT one entry per panel. On Classic-family
-- clients, the default Escape handler can hide all registered addon panels in
-- one pass. The proxy instead hides exactly ONE topmost akzSNIPER panel and
-- re-arms itself only if another one remains. No keyboard override is used:
-- F11 scan toggle and the separate hardware buy action are untouched.
local windowStack={}
local escapeSuppress=false
local escapeProxy=CreateFrame("Frame","akzSNIPEREscapeLayer",UIParent)
escapeProxy:SetSize(1,1)
escapeProxy:SetPoint("TOPLEFT",UIParent,"TOPLEFT",-4,4)
escapeProxy:EnableMouse(false)
escapeProxy:SetAlpha(0)
escapeProxy:Hide()
local function topSniperWindow()
    for i=#windowStack,1,-1 do
        local w=windowStack[i]
        if w and w:IsShown() then return w end
    end
    return nil
end
local function syncEscapeLayer()
    if topSniperWindow() then
        if not escapeProxy:IsShown() then escapeProxy:Show() end
    elseif escapeProxy:IsShown() then
        escapeSuppress=true
        escapeProxy:Hide()
        escapeSuppress=false
    end
end
local function closeTopSniperWindow()
    local w=topSniperWindow()
    if w then w:Hide();syncEscapeLayer();return true end
    return false
end
escapeProxy:SetScript("OnHide",function()
    if escapeSuppress then return end
    if UIParent and not UIParent:IsShown() then return end
    -- WoW's ESC handler hid the proxy. Hide only the top panel, then keep
    -- the proxy visible if there are older panels behind that one.
    closeTopSniperWindow()
end)
if type(UISpecialFrames)=="table" then
    local exists=false
    for _,name in ipairs(UISpecialFrames) do
        if name=="akzSNIPEREscapeLayer" then exists=true;break end
    end
    if not exists then table.insert(UISpecialFrames,"akzSNIPEREscapeLayer") end
end
local function trackSniperWindow(w)
    local prevShow=w:GetScript("OnShow")
    local prevHide=w:GetScript("OnHide")
    w:SetScript("OnShow",function(self,...)
        if prevShow then prevShow(self,...) end
        for i=#windowStack,1,-1 do
            if windowStack[i]==self then table.remove(windowStack,i) end
        end
        windowStack[#windowStack+1]=self
        syncEscapeLayer()
    end)
    w:SetScript("OnHide",function(self,...)
        if prevHide then prevHide(self,...) end
        for i=#windowStack,1,-1 do
            if windowStack[i]==self then table.remove(windowStack,i) end
        end
        syncEscapeLayer()
    end)
end
local function escapeFromInput(editBox)
    editBox:ClearFocus()
    closeTopSniperWindow() -- focused EditBoxes consume ESC before UISpecialFrames
end
local selectedDashboardItem = 2592
local primedCandidate = nil
local streamWanted = false -- always OFF on /reload; explicit in-game click required
local streamCycles = 0
local streamLastStop = "Not started"
-- Session-only state stored in an EXISTING local table: no new Lua 5.1
-- main-chunk locals, no SavedVariables writes and no purchase behavior.
local start -- forward declaration; used ONLY by controlled scan resume
local toggleScanning, applyToggleBinding, clearToggleBinding -- temporary F11 binding
local dashboardBuyButton
local BUY_CASH_RESERVE_COPPER = 1000
local DEFAULT_MIN_BALANCE = 10000 -- 1 gold on a fresh install; player can edit
local minGoldBalanceCopper = DEFAULT_MIN_BALANCE
local function effectiveCashFloor()
    return math.max(BUY_CASH_RESERVE_COPPER,minGoldBalanceCopper)
end
local purchaseHistory={}
local purchaseHistoryLimit=100
-- The minimum-balance field accepts e.g. 1g, 1g25s, 1g25s4c or 0.

-- Currency/API safety bound, NOT a 20-silver policy cap. 2,147,483,600 copper
-- fits inside signed 32-bit money arithmetic. Other safeguards (200 max units,
-- configured target price, saved budget and reserve) remain intact.
local BUY_MAX_SAFE_COPPER = 2147483600
-- Blizzard restores SavedVariables after Lua executes, before ADDON_LOADED.
-- Rebind 'preferences' to the restored DB at that event; don't overwrite it at file load.
local function whole(v, default, low, high)
    local n=tonumber(v)
    if not n or n~=n then return default end
    return math.min(high,math.max(low,math.floor(n)))
end
-- v0.21 no percentage sizing; old preference key is no longer used.
local buyMaxUnits=whole(preferences.buyMaxUnits,20,1,200)
local buySpendCap=whole(preferences.buySpendCap,2000,1,BUY_MAX_SAFE_COPPER)
local actionKey=type(preferences.actionKey)=="string" and preferences.actionKey or "SPACE"
if actionKey=="F11" or (actionKey~="WHEEL" and not actionKey:match("^[A-Z0-9%-]+$")) then actionKey="SPACE" end
local actionApplyBinding, actionClearBinding, actionStatusDisplay
local function loadSavedConfiguration()
    local db=type(akzSNIPERDB)=="table" and akzSNIPERDB or {}
    akzSNIPERDB=db
    preferences=db
    AKZ_PROFILES.Init(preferences)
    AKZ_DIAG.Init(preferences)
    LL.updatePurchaseDiagnostics()
    -- New additive preference only. No change to prices, budget or history.
    if preferences.priorityItemID~=nil then
        local n=tonumber(preferences.priorityItemID)
        if n and n>=1 and n<=9999999 and n==math.floor(n) then
            preferences.priorityItemID=n
        else
            preferences.priorityItemID=nil
        end
    end
    buyMaxUnits=whole(preferences.buyMaxUnits,20,1,200)
    if type(preferences.fastSummaryBuy)~="boolean" then preferences.fastSummaryBuy=true end
    if type(preferences.autoConfirmQuote)~="boolean" then preferences.autoConfirmQuote=true end
    if type(preferences.competitiveScan)~="boolean" then preferences.competitiveScan=true end
    if type(preferences.quotePoll)~="boolean" then preferences.quotePoll=true end
    buySpendCap=whole(preferences.buySpendCap,2000,1,BUY_MAX_SAFE_COPPER)
    actionKey=type(preferences.actionKey)=="string" and preferences.actionKey or "SPACE"
    if actionKey=="F11" or (actionKey~="WHEEL" and not actionKey:match("^[A-Z0-9%-]+$")) then actionKey="SPACE" end
    preferences.buyPercent=nil
    minGoldBalanceCopper=whole(preferences.minGoldBalanceCopper,DEFAULT_MIN_BALANCE,0,100000000)
    if type(preferences.purchaseHistory)~="table" then preferences.purchaseHistory={} end
    purchaseHistory=preferences.purchaseHistory
    AKZ_HISTORY.Init(preferences,purchaseHistory)
    while #purchaseHistory>purchaseHistoryLimit do table.remove(purchaseHistory,1) end
    -- Never silently migrate old session-only trial prices. An incomplete,
    -- malformed or duplicate saved target set is ignored in its entirety.
    savedTargetsRestored=false
    local stored=preferences.targets
    if type(stored)=="table" and #stored>=1 and #stored<=AKZ_SCAN.MAX_ITEMS then
        local checked,seen={},{}
        local valid=true
        for i=1,#stored do
            local r=stored[i]
            local id=r and tonumber(r.id)
            local max=r and tonumber(r.max)
            if not id or id<1 or id>9999999 or id~=math.floor(id)
                or not max or max<0 or max>100000 or max~=math.floor(max) or seen[id]
                or type(r.enabled)~="boolean" then valid=false;break end
            seen[id]=true
            checked[i]={id=id,max=max,enabled=r.enabled}
        end
        if valid then
            local previous={}
            for _,it in ipairs(ITEMS) do previous[it.id]=it end
            local updated={}
            for i,r in ipairs(checked) do
                local old=previous[r.id]
                ITEMS[i]={id=r.id,name=itemDisplayName(r.id,old)}
                updated[r.id]={enabled=r.enabled,max=r.max}
            end
            for i=#ITEMS,#checked+1,-1 do ITEMS[i]=nil end
            targetSettings=updated
            savedTargetsRestored=true
        end
    end
    if not savedTargetsRestored then
        ITEMS,targetSettings=AKZ_SCAN.DefaultItems()
    end
    AKZ_SCAN.NormalizePriorities(preferences,ITEMS,targetSettings)
    if cycleIntervalBox then
        local interval=tonumber(preferences.scanCycleInterval)
        if not interval or interval~=interval or interval<1 or interval>5 then interval=1 end
        preferences.scanCycleInterval=interval
        cycleIntervalBox:SetText(tostring(interval))
    end
    selectedDashboardItem=preferredPriorityID() or ITEMS[1].id
end
local liveBrowseMinimum={}
local lastBrowseUpdate=0
local quoteState, quoteStatus = nil, "No quote requested. A quote is NOT a purchase."
local dashboardQuoteText
local function say(msg)
    if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage(PREFIX .. tostring(AKZ_L(msg))) end
end
local function coin(n)
    if type(n) ~= "number" or n < 0 then return "?" end
    n = math.floor(n)
    local g, s, c = math.floor(n/10000), math.floor((n%10000)/100), n%100
    if g > 0 then return string.format(AKZ_L"%dg %ds %dc", g,s,c) end
    if s > 0 then return string.format(AKZ_L"%ds %dc", s,c) end
    return tostring(c) .. "c"
end
local function currentGold()
    if type(GetMoney)~="function" then return nil end
    local n=tonumber(GetMoney())
    if not n or n<0 then return nil end
    return math.floor(n)
end
local function appendPurchaseHistory(q)
    -- Append small record once per explicit purchase quote. Kept in SavedVariables.
    -- Capture only an epoch counter in the purchase hot path; date formatting
    -- happens when the player opens the history screen, never before an AH call.
    local stamp=type(time)=="function" and time() or nil
    local h={recordedAt=stamp,
        id=q.id, requested=q.quantity, available=q.detailQty, observed=q.observed,
        ceiling=q.ceiling, budget=q.budget, cashBefore=currentGold(),status="QUOTE REQUESTED"}
    purchaseHistory[#purchaseHistory+1]=h
    while #purchaseHistory>purchaseHistoryLimit do table.remove(purchaseHistory,1) end
    q.history=h
    AKZ_DIAG.Begin(q,{profile=preferences.activeProfileKey,mode=preferences.scanItemLimit,
        interval=preferences.scanCycleInterval,floor=effectiveCashFloor(),detailAge=q.detailAge,source=q.source,detailRows=q.detailRows,addonVersion=VERSION,acquisition=q.acquisition or "DETAIL_LOT",summaryQuantity=q.summaryQuantity,expectedTotal=q.expected,
        summaryAge=q.summaryAge,autoConfirmQuote=q.autoConfirm,competitiveScan=preferences.competitiveScan,detailReason=q.detailReason,uiLastMs=LL.uiPerf and LL.uiPerf.lastMs,uiMaxMs=LL.uiPerf and LL.uiPerf.maxMs,
        uiAverageMs=LL.uiPerf and LL.uiPerf.totalMs/math.max(1,LL.uiPerf.renders)})
    return h
end
local function markPurchaseHistory(q,status,reason)
    if not q or not q.history then return end
    q.history.status=status
    if reason then q.history.reason=tostring(reason) end
    if status=="SERVER SUCCESS" or status=="SERVER FAILED" or status=="UNKNOWN OUTCOME" or status=="NO CHARGE" then
        q.history.cashAfter=currentGold()
    end
    AKZ_HISTORY.Sync(preferences,q.history)
    AKZ_DIAG.Mark(q,status,reason)
    -- UI/history rendering must never occur on the quote/confirm hot path.
    if refreshPurchaseHistory then
        C_Timer.After(0,function() if refreshPurchaseHistory then refreshPurchaseHistory() end end)
    end
end
local function auctionOpen()
    return AuctionHouseFrame and AuctionHouseFrame:IsShown()
end
-- Scan-only action key capture. Normally the purchase override is created
-- only after a verified bargain has armed. Before that, SPACE still performs
-- WoW's JUMP unless it is temporarily overridden by a harmless click target.
-- A separate owner avoids touching the purchase override/hardware buy path.
-- Keep this state in LL: Lua 5.1 main chunk is close to its local limit.
LL.scanKeyOwner=CreateFrame("Frame","akzSNIPERScanKeyOwner",UIParent)
LL.scanKeySink=CreateFrame("Button","akzSNIPERScanKeySink",UIParent)
if LL.scanKeySink.RegisterForClicks then LL.scanKeySink:RegisterForClicks("AnyUp") end
LL.scanKeySink:SetScript("OnClick",function() end) -- intentionally no quote, buy or timer
LL.scanKeyActive=false
LL.clearScanKey=function()
    if type(InCombatLockdown)=="function" and InCombatLockdown() then return end
    if type(ClearOverrideBindings)=="function" then
        pcall(ClearOverrideBindings,LL.scanKeyOwner)
        LL.scanKeyActive=false
    end
end
LL.applyScanKey=function()
    -- Only consume the configured key during an explicitly started continuous
    -- session with the AH and main sniper UI visible. The key is released when
    -- idle, editing preferences, or waiting for/handling a buy quote.
    if not streamWanted or not dashboardFrame or not dashboardFrame:IsShown()
        or not auctionOpen() or actionKey=="WHEEL" or primedCandidate or quoteState then
        LL.clearScanKey()
        return
    end
    if type(InCombatLockdown)=="function" and InCombatLockdown() then return end
    if type(SetOverrideBindingClick)~="function" or type(ClearOverrideBindings)~="function" then
        return -- never alter permanent WoW keybindings as a fallback
    end
    LL.clearScanKey()
    local ok,err=pcall(SetOverrideBindingClick,LL.scanKeyOwner,true,actionKey,
        "akzSNIPERScanKeySink","LeftButton")
    LL.scanKeyActive=ok
    if not ok then say(AKZ_L"Scan key could not suppress WoW's normal action: "..tostring(err)..AKZ_L". Choose WHEEL or click BUY.") end
end
local function throttleReady()
    local ok, val = pcall(C_AuctionHouse.IsThrottledMessageSystemReady)
    return ok and val == true
end
local function makeKeys(ids)
    local keys = {}
    for _, id in ipairs(ids) do
        local ok, key = pcall(C_AuctionHouse.MakeItemKey, id)
        if not ok or not key then return nil, AKZ_L"MakeItemKey failed for item ID " .. tostring(id) end
        keys[#keys+1] = key
    end
    return keys
end
-- 3.0.0 after any change: the window shows it (the old diagnostics view is gone)
local function refresh()
    if updateCandidateDashboard then updateCandidateDashboard() end
end
local targetFrame -- (nil: the old 12-slot editor is gone)
local settingsWindow -- purchase preferences window, shares the ESC layer
-- Read-only candidate dashboard. It consumes the EXISTING MULTI run's browse
-- and detailed snapshots; opening the dashboard sends no AH requests.
-- The displayed browse snapshot is always one cycle. Older detail results are
-- NOT presented as if they verified the current browse price.
-- dashboard fields were forward-declared so the stream's browse-response updater can see them.
local dashboardReview, dashboardSelected
selectedDashboardItem=2592
local dashboardSelectionButtons={}

-- COMMODITY_PURCHASED quantity event. Also accept the independently documented
-- AUCTION_HOUSE_SHOW_COMMODITY_WON_NOTIFICATION(name, quantity), matching a
-- recent player-confirmed buy by item NAME and bounded quantity. The two
-- events are AH-wide, so suppress claims that cannot be confidently matched.
-- This is reporting only: quote/confirm API calls and safety gates are untouched.
LL.winEventTrace={}
LL.ahErrorTrace={}
function LL.traceWin(entry)
    local t=LL.winEventTrace
    t[#t+1]=string.format("t=%.2f %s",GetTime(),tostring(entry))
    if #t>12 then table.remove(t,1) end
end
function LL.quoteRemaining()
    if C_AuctionHouse and type(C_AuctionHouse.GetQuoteDurationRemaining)=="function" then
        local ok,value=pcall(C_AuctionHouse.GetQuoteDurationRemaining)
        if ok and type(value)=="number" then return value end
    end
end
-- v0.27.7: Chat-only currency rendering. Prefer WoW Forever's native
-- coin-texture formatter; retain the legacy API and standard money-frame
-- textures as fallbacks for clients with different Currency APIs.
function LL.chatUnitCoin(amount)
    amount=tonumber(amount)
    if not amount or amount<0 or amount~=math.floor(amount) then return "?" end
    local formatter=C_CurrencyInfo and C_CurrencyInfo.GetCoinTextureString
    if type(formatter)~="function" then formatter=GetCoinTextureString end
    if type(formatter)=="function" then
        local ok,formatted=pcall(formatter,amount,14)
        if ok and type(formatted)=="string" and formatted~="" then return formatted end
    end
    local gold=math.floor(amount/10000)
    local silver=math.floor((amount%10000)/100)
    local copper=amount%100
    local result={}
    if gold>0 then result[#result+1]=gold.."|TInterface\\MoneyFrame\\UI-GoldIcon:14:14:0:0|t" end
    if silver>0 then result[#result+1]=silver.."|TInterface\\MoneyFrame\\UI-SilverIcon:14:14:0:0|t" end
    if copper>0 or #result==0 then result[#result+1]=copper.."|TInterface\\MoneyFrame\\UI-CopperIcon:14:14:0:0|t" end
    return table.concat(result," ")
end
-- Growing-lot feedback: one short line per step (x1, x4, x8 ...).
function LL.announceRampStep(id,qty,result,price)
    if true then return end -- 3.2: shown next to the object name instead of chat
    local tag=(result=="ok" and "|cfffff468" or "|cffff6060").."x"..qty.."|r"
    local name=itemDisplayName(id)
    local coin=tonumber(price) and LL.chatUnitCoin(tonumber(price)) or "?"
    if result=="ok" then say(string.format(AKZ_L"Lote %s %s: comprado a %s/ud",tag,name,coin))
    elseif result=="caro" then say(string.format(AKZ_L"Lote %s %s: mas caro (media %s), cancelado; vuelve a x1",tag,name,coin))
    else say(string.format(AKZ_L"Lote %s %s: perdido, otro llego antes; vuelve a x1",tag,name)) end
end
function LL.announceSniperWin(q,allowUnverified)
    if not q or q.chatAnnounced or not q.serverSucceeded then return end
    local units=q.history and tonumber(q.history.confirmedUnits)
    local verified=units and units>=1 and units<=q.quantity and units==math.floor(units)
    if not verified and not allowUnverified then return end
    q.chatAnnounced=true -- at most one line for a given guarded purchase
    local name=itemDisplayName(q.id)
    local unit=tonumber(q.unit)
    local unitValid=unit and unit>0 and unit==math.floor(unit)
    local message
    if verified and unitValid and units==q.quantity and tonumber(q.total)==units*unit then
        -- The full matched quantity has a single exact per-unit quote.
        -- This is the accepted quote, not an independent wallet audit.
        -- 3.5.8: [akzSNIPER]: Sniped Runecloth x4 2s 15c a piece!  (x4 in blue)
        message=string.format(AKZ_L"Sniped %s |cff4aa3ffx%d|r |cff9aa3adfor|r %s a piece!",name,units,LL.chatUnitCoin(unit))
        if q.dropBuy then message=message..AKZ_L" |cffff7373(bajada brusca)|r"
        else
            local pct=LL.dropPctOf(q.id,unit)
            if pct and pct>=LL.alertPct() then message=message..AKZ_L" |cffff7373(-"..pct.."%)|r" end
        end
    elseif verified and unitValid then
        -- Partial fills or tiered quotes cannot support an EXACT paid-per-unit
        -- claim; the quoted unit amount remains an upper bound only.
        message=string.format(AKZ_L"Sniped %s |cff4aa3ffx%d|r |cff9aa3adfor up to|r %s a piece",name,units,LL.chatUnitCoin(unit))
    elseif verified then
        message=string.format(AKZ_L"Sniped %s |cff4aa3ffx%d|r",name,units)
    elseif unitValid then
        message=string.format(AKZ_L"Purchase succeeded: %s (requested X %d @ up to %s a piece; quantity unverified).",
            name,q.quantity,LL.chatUnitCoin(unit))
    else
        message=string.format(AKZ_L"Purchase succeeded: %s (quantity and unit price unverified; check bags).",name)
    end
    LL.traceWin("CHAT: "..message)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage(AKZ_L"|cffffffff[|r|cfffff468akzSNIPER|r|cffffffff]:|r "..message) -- rogue class colour
    end
end
-- Isolated quote-only lab UI. It never confirms a purchase.

-- the main window: mode, priorities, profile line and buy key; the rows and
-- the status are painted by LL.paintEngine (engine 2)
function LL.busy()
    local e=LL.engine2
    return (e and (e.running or e.quote or e.candidate)) or (LL.profileFrame and LL.profileFrame:IsShown()) or false
end
updateCandidateDashboard=function(setSelectedPriority,prioritySlots)
    if not dashboardFrame or not dashboardFrame:IsShown() then return end
    if setSelectedPriority or prioritySlots then
        if LL.busy() then
            say(AKZ_L"Deten el escaneo y termina la compra antes de cambiar el modo o sus objetos.");return
        end
        if prioritySlots then
            AKZ_SCAN.SetScanMode(preferences,prioritySlots)
            dashboardFrame._akzEditSelection=true
        else
            local cfg=targetSettings[selectedDashboardItem]
            local selected=AKZ_SCAN.PriorityMap(preferences)[selectedDashboardItem]
            if not selected and (not cfg or not cfg.enabled or cfg.max<=0) then
                say(AKZ_L"Activa el item y configura un precio mayor que cero para priorizarlo.");return
            end
            local ok,why=AKZ_SCAN.ToggleScanItem(preferences,selectedDashboardItem)
            if not ok then say(why);return end
        end
        refresh()
        return
    end
    if balanceStatusDisplay then
        balanceStatusDisplay:SetText(AKZ_L"Gold "..coin(currentGold() or -1)..AKZ_L" | Stop floor "..coin(effectiveCashFloor()))
    end
    local priorityMap=AKZ_SCAN.PriorityMap(preferences)
    if LL.syncActiveProfile then LL.syncActiveProfile() end
    if dashboardFrame._profileLabel then
        dashboardFrame._profileLabel:SetText(AKZ_L"Perfil: "..AKZ_PROFILES.Label(preferences,ITEMS,targetSettings,tonumber(cycleIntervalBox:GetText())))
    end
    local busy=LL.busy()
    if dashboardFrame._priorityText then
        local ids,why=AKZ_SCAN.ValidatePriorities(preferences,ITEMS,targetSettings)
        if ids then
            local names={}
            for _,id in ipairs(ids) do names[#names+1]=itemDisplayName(id) end
            dashboardFrame._priorityText:SetText(preferences.scanItemLimit==12
                and (AKZ_L"TODOS | primero: "..table.concat(names," > ")..AKZ_L"; luego el resto")
                or string.format(AKZ_L"MODO %d OBJETOS | ofertas primero; sin ofertas, detalle por turnos | %ss",preferences.scanItemLimit,cycleIntervalBox:GetText()))
            dashboardFrame._priorityText:SetTextColor(1,.957,.408)
        else
            dashboardFrame._priorityText:SetText(why)
            dashboardFrame._priorityText:SetTextColor(1,.64,.35)
        end
    end
    if dashboardFrame._priorityModeButtons then
        for _,button in ipairs(dashboardFrame._priorityModeButtons) do
            AKZ_UI.SkinButton(button,button._scanLimit==preferences.scanItemLimit)
            if busy then button:Disable() else button:Enable() end
        end
    end
    if dashboardFrame._priorityButton then
        local cfg=targetSettings[selectedDashboardItem]
        local chosen=priorityMap[selectedDashboardItem]
        dashboardFrame._priorityButton:SetText(preferences.scanItemLimit==12 and (chosen and AKZ_L"Quitar prioridad" or AKZ_L"Añadir prioridad") or (chosen and AKZ_L"Quitar objeto" or AKZ_L"Incluir objeto"))
        if busy or (not chosen and (not cfg or not cfg.enabled or cfg.max<=0)) then
            dashboardFrame._priorityButton:Disable()
        else dashboardFrame._priorityButton:Enable() end
    end
    if dashboardBuyButton then
        if auctionOpen() then dashboardBuyButton:Enable() else dashboardBuyButton:Disable() end
    end
    if LL.paintEngine then LL.paintEngine() end
end
-- F11 is temporary: overrides game binding ONLY while sniper UI is visible.
-- Its owner is separate from the purchase-action override, so arming/clearing
-- a purchase never unbinds the scanning toggle.
local toggleOwner=CreateFrame("Frame","akzSNIPERF11Owner",UIParent)
local toggleButton=CreateFrame("Button","akzSNIPERF11Button",UIParent)
if toggleButton.RegisterForClicks then toggleButton:RegisterForClicks("AnyUp") end
clearToggleBinding=function()
    if type(ClearOverrideBindings)=="function" then
        if type(InCombatLockdown)~="function" or not InCombatLockdown() then
            pcall(ClearOverrideBindings,toggleOwner)
        end
    end
end
applyToggleBinding=function()
    if not dashboardFrame or not dashboardFrame:IsShown() or not auctionOpen() then return end
    if type(InCombatLockdown)=="function" and InCombatLockdown() then return end
    if type(SetOverrideBindingClick)~="function" then return end
    local ok,err=pcall(SetOverrideBindingClick,toggleOwner,true,"F11","akzSNIPERF11Button","LeftButton")
    if not ok then say(AKZ_L"F11 temporary binding unavailable: "..tostring(err)..AKZ_L". Use Start/Stop button.") end
end
toggleScanning=function()
    if LL.purchaseTraces and LL.purchaseTraces:IsShown() then say(AKZ_L"Cierra las trazas antes de iniciar el escaneo.");return end
    if LL.profileFrame and LL.profileFrame:IsShown() then say(AKZ_L"Cierra Perfiles antes de iniciar el escaneo.");return end
    if (targetFrame and targetFrame:IsShown()) or (settingsWindow and settingsWindow:IsShown())
        or (purchaseHistoryFrame and purchaseHistoryFrame:IsShown()) then
        say(AKZ_L"Close the settings panels before toggling scanning.");return
    end
    if LL.engine2.running or LL.engine2.holdKey then LL.engine2:Stop(AKZ_L"Detenido por F11 / boton") else LL.startEngine() end
end
toggleButton:SetScript("OnClick",function() toggleScanning() end)
-- History describes recorded purchase ATTEMPTS. A server success is not proof
-- of delivered count, and old v0.23 records have no recoverable timestamp.
local HISTORY_STATUS_LABELS={
    ["QUOTE REQUESTED"]="Quote requested",
    ["QUOTE READY"]="Quote accepted - awaiting player",
    ["SERVER SUCCESS"]="Success reported by server",
    ["RECEIPT CONFIRMED"]="Confirmed by matching game receipt",
    ["SERVER FAILED"]="Purchase failed (server)",
    ["START ERROR"]="Could not start quote",
    ["QUOTE TIMEOUT"]="Quote timed out",
    ["QUOTE EXPIRED"]="Quote expired",
    ["QUOTE REJECTED"]="Quote rejected by price/budget guard",
    ["QUOTE UNAVAILABLE"]="Price unavailable",
    ["REJECTED AT GOLD FLOOR"]="Blocked by minimum gold",
    ["CANCELLED AT GOLD FLOOR"]="Cancelled - minimum gold reached",
    ["CONFIRM BLOCKED"]="Confirmation blocked by safety guard",
    ["CONFIRM ERROR"]="Confirmation API error",
    ["UNKNOWN OUTCOME"]="Outcome unknown - check inventory",
    ["NO CHARGE"]="No server answer and no gold charged - not bought",
    ["USER CANCELLED"]="Cancelled by player",
    ["AH CLOSED"]="Auction house closed",
}
local function purchaseHistoryDate(h)
    local stamp=tonumber(h.recordedAt)
    if stamp and stamp>0 and type(date)=="function" then
        local ok,formatted=pcall(date,"%Y-%m-%d  %H:%M:%S",stamp)
        if ok and type(formatted)=="string" and formatted~="" then return formatted end
    end
    -- Pre-v0.23.1 attempts were saved with 'when=session', never a date.
    return AKZ_L"Earlier entry (time not recorded)"
end
local function historyMoney(value)
    local n=tonumber(value)
    return (n and n>=0) and coin(n) or AKZ_L"not recorded"
end
refreshPurchaseHistory=function()
    if not purchaseHistoryFrame or not purchaseHistoryFrame:IsShown() then return end
    LL.pruneAttempts()
    local totals=AKZ_HISTORY.Init(preferences,purchaseHistory)
    local f=purchaseHistoryFrame
    f._period=f._period or preferences.historyPeriod or "7"
    preferences.historyPeriod=f._period
    for key,tab in pairs(f._tabs) do AKZ_UI.SkinButton(tab,key==f._view) end
    for key,b in pairs(f._periods or {}) do AKZ_UI.SkinButton(b,key==f._period);if f._view=="summary" then b:Show() else b:Hide() end end
    if f._lastView~=(f._view..f._period) then f._scroll:SetVerticalScroll(0);f._lastView=f._view..f._period end
    if LL.updateGoldSession then LL.updateGoldSession() end
    -- 1.2.0 cards: the selected period (faltan por vender = now)
    local v=LL.periodView(f._period)
    local t=v.totals
    -- 2.0.0 cards: ORO TOTAL and what you have gained since the start
    local gr=LL.goldReport()
    v.gold=gr;v.goldChar=LL.charName()
    v.goldCheck=LL.lastGoldCheck and LL.lastGoldCheck() or nil
    if f._goldButton then
        f._goldButton:SetText(gr.state=="running" and (AKZ_L"Oro inicial: "..AKZ_UI.CoinMoney(math.floor(tonumber(gr.start.total0) or 0))) or AKZ_L"Fijar oro inicial")
    end
    local function signedCoins(x) x=math.floor((tonumber(x) or 0)+.5);return (x<0 and "|cffff6673-" or "|cff73e680+")..AKZ_UI.CoinMoney(math.abs(x)).."|r" end
    -- 2.2.0 four numbers: profit, sold, invested (period) and what is left
    local names={today=AKZ_L"HOY",["7"]=AKZ_L"7 DÍAS",["30"]=AKZ_L"30 DÍAS",all=AKZ_L"TODO"}
    local pn=names[f._period] or ""
    f._captions[1]:SetText(AKZ_L"BENEFICIO · "..pn);f._captions[2]:SetText(AKZ_L"VENDIDO · "..pn);f._captions[3]:SetText(AKZ_L"INVERTIDO · "..pn);f._captions[4]:SetText(AKZ_L"POR VENDER")
    -- 2.3.0 what the purchases of the period gave: collected + waiting in the mail
    local done=LL.profitOf(t);local later=tonumber(v.later) or 0
    f._stats[1]:SetText(signedCoins(done+later))
    local soldU=math.floor(tonumber(t.soldU) or 0)
    f._subs[1]:SetText(math.abs(later)>=1 and (signedCoins(done)..AKZ_L" cobrado · "..signedCoins(later)..AKZ_L" por cobrar") or (soldU>0 and AKZ_L"todo cobrado" or AKZ_L"aún sin ventas"))
    f._stats[2]:SetText(AKZ_UI.CoinMoney(math.floor((t.knownRev or t.rev or 0)+.5)))
    f._subs[2]:SetText(soldU..AKZ_L" uds. cobradas (sin el 5 %)")
    f._stats[3]:SetText(AKZ_UI.CoinMoney(math.floor((t.paid or 0)+.5)))
    f._subs[3]:SetText(math.floor(tonumber(t.units) or 0)..AKZ_L" uds. compradas")
    local leftList=LL.leftView()
    local lu,lc,miss=0,0,0
    for _,o in ipairs(leftList) do lu=lu+o.units;lc=lc+o.cost;miss=miss+(tonumber(o.missing) or 0) end
    f._stats[4]:SetText(lu..AKZ_L" uds.")
    f._subs[4]:SetText(AKZ_L"costaron "..AKZ_UI.CoinMoney(math.floor(lc+.5))..(miss>0 and (AKZ_L" · |cffff6673faltan "..miss.."|r") or ""))
    local lines
    if f._view=="attempts" then
        lines=AKZ_HISTORY.Lines("attempts",totals,purchaseHistory,historyMoney,itemDisplayName,purchaseHistoryDate,HISTORY_STATUS_LABELS)
        table.insert(lines,1,AKZ_L"|cfffff468INTENTOS DE HOY|r   |cff8b96a5(se vacía solo cada día)|r");table.insert(lines,2,"")
    else
        -- the newest day opens by itself the first time a period is shown
        f._open=f._open or {}
        if f._openFor~=f._period then
            f._openFor=f._period;f._open={}
            if v.rows[1] then f._open[v.rows[1].key]=true end
        end
        lines=AKZ_HISTORY.Days(v,itemDisplayName,LL.dayItems,leftList,f._open)
    end
    purchaseHistoryText:SetText(AKZ_HISTORY.PlainText(lines))
    AKZ_UI.RenderLines(f,lines,{min=300,onToggle=function(key)
        f._open[key]=not f._open[key] or nil
        refreshPurchaseHistory()
    end})
end
-- 1.0.35 "Eliminar historial": purchases, attempts, sales, sessions, lots and
-- traces start again from zero. Prices, profiles, objects and settings stay.
-- 2.0.0 reset: compras, ventas, sesiones, días, lotes, intentos y trazas
-- empiezan de cero. Se conservan precios, perfiles, objetos, ajustes, dónde
-- están tus unidades y los correos de venta ya vistos (no se cuentan dos veces).
function LL.wipeLedger()
    preferences.purchaseHistory={};purchaseHistory=preferences.purchaseHistory
    preferences.purchaseTotals=nil
    preferences.goldSessions={};preferences.lots={};preferences.salesLog={};preferences.stock={}
    preferences.itemBook={};preferences.postLog={};preferences.days={};preferences.months={};preferences.adjLog={}
    preferences.goldSeries={};preferences.listings={};preferences.held={};preferences.sniperAH=nil
    if AKZ_HISTORY and AKZ_HISTORY.Init then AKZ_HISTORY.Init(preferences,purchaseHistory) end
    LL.goldSessionRec=nil;LL.moneySpent=0
    LL.moneyLast=type(GetMoney)=="function" and tonumber(GetMoney()) or LL.moneyLast
    LL.lastAction={};LL.alerts={}
    if LL.hourCache then LL.hourCache={} end
end
function LL.resetAll(quiet)
    LL.wipeLedger()
    preferences.purchaseDiagnostics=nil
    if AKZ_DIAG then AKZ_DIAG.runtime=nil;AKZ_DIAG.Init(preferences) end
    if LL.purchaseTraces then LL.purchaseTraces._sessionIndex=nil;LL.purchaseTraces._page=1 end
    preferences.v2={state="waiting",resetAt=type(time)=="function" and time() or 0}
    if not quiet then say(AKZ_L"Historial reiniciado. Abre el buzón y la casa de subastas (con el sniper parado) para fijar el oro de partida.") end
    if LL.trySetStart then LL.trySetStart() end
end
function LL.clearHistory()
    if (LL.engine2 and LL.engine2.running) or streamWanted then
        say(AKZ_L"Detén el sniper (F11) antes de eliminar el historial.");return false
    end
    LL.resetAll()
    if refreshPurchaseHistory then refreshPurchaseHistory() end
    if LL.refreshPurchaseTraces then LL.refreshPurchaseTraces() end
    if updateCandidateDashboard then updateCandidateDashboard() end
    return true
end
local function showPurchaseHistory()
    if not purchaseHistoryFrame then
        purchaseHistoryFrame=AKZ_UI.BuildHistory(function() if refreshPurchaseHistory then refreshPurchaseHistory() end end,
            function() purchaseHistoryFrame:Hide() end,function() LL.clearHistory() end)
        purchaseHistoryFrame._view="summary"
        -- 2.3.2 the gold you start with (you can set it)
        purchaseHistoryFrame._goldApi={
            start=function() local v=LL.v2();return v.state=="running" and tonumber(v.total0) or nil,v end,
            now=function() return LL.goldTotal().total end,
            set=function(c) local ok=LL.setStartGold(c,AKZ_L"a mano");if refreshPurchaseHistory then refreshPurchaseHistory() end;return ok end,
            parse=function(t) return LL.parseGold(t) end}
        purchaseHistoryText=purchaseHistoryFrame._body
        purchaseHistoryScrollChild=purchaseHistoryFrame._scrollChild
        trackSniperWindow(purchaseHistoryFrame)
    end
    purchaseHistoryFrame:Show()
    refreshPurchaseHistory()
end
LL.showHistory=showPurchaseHistory -- (the Historial button)
-- 2.3.2 /akzoro 150g 20s -> the gold you start with from now on

local function showCandidateDashboard()
    if not dashboardFrame then
        dashboardFrame=CreateFrame("Frame","akzSNIPERCandidateDashboard",UIParent,"BackdropTemplate")
        dashboardFrame:SetSize(850,725)
        dashboardFrame:SetPoint("CENTER")
        dashboardFrame:SetFrameStrata("FULLSCREEN_DIALOG")
        dashboardFrame:SetFrameLevel(140)
        dashboardFrame:SetClampedToScreen(true)
        dashboardFrame:EnableMouse(true)
        dashboardFrame:SetMovable(true)
        dashboardFrame:RegisterForDrag("LeftButton")
        dashboardFrame:SetScript("OnHide",function()
            dashboardFrame._akzEditSelection=false
            if settingsWindow and settingsWindow:IsShown() then settingsWindow:Hide() end
            if targetFrame and targetFrame:IsShown() then targetFrame:Hide() end
            if purchaseHistoryFrame and purchaseHistoryFrame:IsShown() then purchaseHistoryFrame:Hide() end
            if LL.profileFrame and LL.profileFrame:IsShown() then LL.profileFrame:Hide() end
            if LL.engine2 then LL.engine2:Stop(AKZ_L"Ventana cerrada") end
            if clearToggleBinding then clearToggleBinding() end
            if actionClearBinding then actionClearBinding() end
        end)
        dashboardFrame:SetScript("OnDragStart",dashboardFrame.StartMoving)
        dashboardFrame:SetScript("OnDragStop",dashboardFrame.StopMovingOrSizing)
        dashboardFrame:SetBackdrop({bgFile="Interface\\Buttons\\WHITE8X8",edgeFile="Interface\\DialogFrame\\UI-DialogBox-Border",edgeSize=20,
            insets={left=5,right=5,top=5,bottom=5}})
        dashboardFrame:SetBackdropColor(0,0,0,0)
        local bg=dashboardFrame:CreateTexture(nil,"BACKGROUND")
        bg:SetAllPoints(dashboardFrame)
        dashboardFrame._akzOldBackground=bg
        bg:SetColorTexture(0,0,0,0.72)
        local title=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontNormalLarge")
        title:SetPoint("TOPLEFT",24,-23)
        title:SetText("akz|cfffff468SNIPER|r")

        local close=AKZ_UI.CreateButton(nil,dashboardFrame,"UIPanelCloseButton")
        dashboardFrame._headerClose=close
        close:SetPoint("TOPRIGHT",-4,-4)
        close:SetScript("OnClick",function()dashboardFrame:Hide()end)
        local liveStart=AKZ_UI.CreateButton(nil,dashboardFrame,"UIPanelButtonTemplate")
        liveStart:SetSize(220,27)
        liveStart:SetPoint("TOPRIGHT",-42,-18)
        liveStart:SetText(AKZ_L"START / STOP CONTINUOUS")
        liveStart:SetScript("OnClick",function() toggleScanning() end)
        local targetsButton=AKZ_UI.CreateButton(nil,dashboardFrame,"UIPanelButtonTemplate")
        targetsButton:SetSize(174,27)
        targetsButton:SetPoint("TOPRIGHT",-446,-18)
        targetsButton:SetText(AKZ_L"Items / Max Prices")
        targetsButton:SetScript("OnClick",openTargetEditor)
        local historyButton=AKZ_UI.CreateButton(nil,dashboardFrame,"UIPanelButtonTemplate")
        historyButton:SetSize(220,27)
        -- Directly below START / STOP: x aligns, so the title stays readable.
        historyButton:SetPoint("TOPRIGHT",liveStart,"BOTTOMRIGHT",0,-4)
        historyButton:SetText(AKZ_L"Purchase History")
        historyButton:SetScript("OnClick",showPurchaseHistory)
        -- Action and quantity preferences are intentionally OUTSIDE the search/buy hot path.
        local actionPrefs=AKZ_UI.CreateButton(nil,dashboardFrame,"UIPanelButtonTemplate")
        actionPrefs:SetSize(162,27)
        actionPrefs:SetPoint("TOPRIGHT",-272,-18)
        actionPrefs:SetText(AKZ_L"Action + Quantity")
        local function openActionSettings()
            if LL.busy() then
                say(AKZ_L"Stop scanning and finish any armed quote before editing purchase settings.")
                return
            end
            if not settingsWindow then
                settingsWindow=CreateFrame("Frame","akzSNIPERPreferencesFrame",UIParent,"BackdropTemplate")
                settingsWindow:SetSize(510,375)
                settingsWindow:SetPoint("CENTER",0,15)
                settingsWindow:SetFrameStrata("FULLSCREEN_DIALOG")
                settingsWindow:SetFrameLevel(550)
                settingsWindow:SetClampedToScreen(true)
                settingsWindow:EnableMouse(true)
                settingsWindow:SetBackdrop({bgFile="Interface\\Buttons\\WHITE8X8",edgeFile="Interface\\DialogFrame\\UI-DialogBox-Border",edgeSize=20,
                    insets={left=5,right=5,top=5,bottom=5}})
                settingsWindow:SetBackdropColor(0,0,0,0)
                local dark=settingsWindow:CreateTexture(nil,"BACKGROUND")
                dark:SetAllPoints(settingsWindow)
                settingsWindow._akzOldBackground=dark
                dark:SetColorTexture(0,0,0,0.72)
                local titleText=settingsWindow:CreateFontString(nil,"OVERLAY","GameFontNormalLarge")
                titleText:SetPoint("TOPLEFT",20,-20)
                titleText:SetText(AKZ_L"Sniper purchase preferences")
                -- Explicit close control: UIPanelCloseButton became invisible on this
                -- FULLSCREEN_DIALOG layer in the live client. Its own solid backdrop,
                -- higher child frame level, and OVERLAY glyph keep the X readable.
                -- This changes only UI dismissal, never the scan or purchase hot path.
                local dismiss=CreateFrame("Button","akzSNIPERPreferencesCloseButton",settingsWindow,"BackdropTemplate")
                dismiss:SetSize(31,29)
                dismiss:SetPoint("TOPRIGHT",-9,-8)
                dismiss:SetFrameStrata("FULLSCREEN_DIALOG")
                dismiss:SetFrameLevel(settingsWindow:GetFrameLevel()+20)
                dismiss:EnableMouse(true)
                local closeGlyph=dismiss:CreateFontString(nil,"OVERLAY","GameFontNormalLarge")
                closeGlyph:SetPoint("CENTER",0,0)
                closeGlyph:SetText("x")
                closeGlyph:SetTextColor(.92,.95,.98,1)
                dismiss:SetScript("OnClick",function()settingsWindow:Hide()end)
                AKZ_UI.SkinButton(dismiss)
                settingsWindow._sahLabels={}
                local function inputRow(labelText,y,wide,numeric)
                    local label=settingsWindow:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
                    label:SetPoint("TOPLEFT",24,y)
                    label:SetWidth(237)
                    label:SetJustifyH("LEFT")
                    label:SetText(labelText)
                    settingsWindow._sahLabels[#settingsWindow._sahLabels+1]=label
                    local box=CreateFrame("EditBox",nil,settingsWindow,"InputBoxTemplate")
                    box:SetSize(wide or 110,22)
                    box:SetPoint("TOPLEFT",277,y+2)
                    box:SetAutoFocus(false)
                    box:SetMaxLetters(18)
                    box:SetScript("OnEnterPressed",function(self) self:ClearFocus() end)
                    box:SetScript("OnEscapePressed",escapeFromInput)
                    if numeric then box:SetNumeric(true) end
                    return box
                end
                local unitsBox=inputRow(AKZ_L"Maximum units per transaction",-68,115,true)
                local spendBox=inputRow(AKZ_L"Maximum spend (per transaction)",-105,160,false)
                local keyBox=inputRow(AKZ_L"Action key (SPACE, F, BUTTON4)",-142,145,false)
                local floorBox=inputRow(AKZ_L"Minimum gold to keep (reserve)",-179,160,false)
                floorBox:SetMaxLetters(24)
                local fast=CreateFrame("CheckButton","akzSNIPERFastSummaryToggle",settingsWindow,"UICheckButtonTemplate")
                local fastLabel=settingsWindow:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
                fastLabel:SetText(AKZ_L"Vía rápida (1-6 objetos): cotizar 1 unidad desde el resumen")
                settingsWindow._fastSummary=fast
                local instant=CreateFrame("CheckButton","akzSNIPERAutoConfirmToggle",settingsWindow,"UICheckButtonTemplate")
                local instantLabel=settingsWindow:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
                instantLabel:SetText(AKZ_L"Comprar con 1 pulsación: confirmar al recibir un precio válido")
                settingsWindow._autoConfirm=instant
                local competitive=CreateFrame("CheckButton","akzSNIPERCompetitiveToggle",settingsWindow,"UICheckButtonTemplate")
                local competitiveLabel=settingsWindow:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
                competitiveLabel:SetText(AKZ_L"Modo competitivo: aprovechar la disponibilidad de subastas")
                settingsWindow._competitive=competitive
                local help=settingsWindow:CreateFontString(nil,"OVERLAY","GameFontDisableSmall")
                help:SetPoint("TOPLEFT",23,-226)
                help:SetWidth(464)
                help:SetJustifyH("LEFT")
                help:SetText(AKZ_L"Spend is your per-transaction limit in whole silver (20 = 20s; 100 = 1g). No 20s cap. Gold floor, 10s reserve, max units and configured item ceilings remain. Action: WHEEL, SPACE, F, SHIFT-G, BUTTON4/BUTTON5. SPACE temporarily overrides Jump while scanning.")
                local apply=AKZ_UI.CreateButton(nil,settingsWindow,"UIPanelButtonTemplate")
                apply:SetSize(115,27);apply:SetPoint("BOTTOMLEFT",23,23);apply:SetText(AKZ_L"Apply settings")
                local reset=AKZ_UI.CreateButton(nil,settingsWindow,"UIPanelButtonTemplate")
                reset:SetSize(172,27);reset:SetPoint("LEFT",apply,"RIGHT",10,0);reset:SetText(AKZ_L"Reset to Default (SPACE)")
                local message=settingsWindow:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
                message:SetPoint("BOTTOMLEFT",23,66);message:SetWidth(462);message:SetJustifyH("LEFT")
                apply:SetScript("OnClick",function()
                    local units=tonumber(unitsBox:GetText())
                    local spend=AKZ_UI.ParseMoney(spendBox:GetText(),BUY_MAX_SAFE_COPPER)
                    local key=(keyBox:GetText() or ""):upper():gsub("%s+","")
                    local floor=AKZ_UI.ParseMoney(floorBox:GetText(),100000000)
                    if floor==nil or not units or units<1 or units>200 or units~=math.floor(units)
                        or not spend or spend<1 or spend>BUY_MAX_SAFE_COPPER or spend~=math.floor(spend)
                        or #key<1 or #key>18 or (key~="WHEEL" and not key:match("^[A-Z0-9%-]+$")) then
                        message:SetText(AKZ_L"No válido: 1-200 unidades, gasto positivo (10g, 50s, 2s21c), reserva y tecla válidas.")
                        return
                    end
                    if key=="F11" then
                        message:SetText(AKZ_L"F11 está reservada para iniciar / parar.");return
                    end
                    if key=="LEFTBUTTON" or key=="RIGHTBUTTON" or key=="BUTTON1" or key=="BUTTON2" then
                        message:SetText(AKZ_L"No uses los botones principales del ratón; elige una tecla o BUTTON4/BUTTON5.")
                        return
                    end
                    buyMaxUnits=units;buySpendCap=spend;actionKey=key
                    minGoldBalanceCopper=floor;preferences.minGoldBalanceCopper=floor
                    preferences.buyMaxUnits=buyMaxUnits
                    preferences.fastSummaryBuy=not not fast:GetChecked()
                    preferences.autoConfirmQuote=not not instant:GetChecked()
                    preferences.competitiveScan=not not competitive:GetChecked()
                    LL.commitDropPct(true)
                    preferences.buySpendCap=buySpendCap;preferences.actionKey=actionKey
                    if actionClearBinding then actionClearBinding() end
                    message:SetText((preferences.fastSummaryBuy and AKZ_L"Vía rápida: 1 unidad. " or AKZ_L"Lotes con detalle. ")..AKZ_L"Guardado. Reserva: "..coin(effectiveCashFloor())..AKZ_L". Tecla: "..actionKey..".")
                    if actionStatusDisplay then actionStatusDisplay:SetText(AKZ_L"Action: "..actionKey) end
                end)
                reset:SetScript("OnClick",function()
                    actionKey="SPACE";preferences.actionKey="SPACE";keyBox:SetText("SPACE")
                    if actionClearBinding then actionClearBinding() end
                    message:SetText(AKZ_L"Tecla de compra: SPACE. Guardado.")
                    if actionStatusDisplay then actionStatusDisplay:SetText(AKZ_L"Action: SPACE") end
                end)
                settingsWindow._fields={unitsBox,spendBox,keyBox,message,floorBox}
                AKZ_UI.SkinPrefs(settingsWindow,{title=titleText,
                    inputs={{settingsWindow._sahLabels[1],unitsBox},{settingsWindow._sahLabels[2],spendBox},
                        {settingsWindow._sahLabels[3],keyBox},{settingsWindow._sahLabels[4],floorBox}},
                    help=help,message=message,apply=apply,reset=reset})
                settingsWindow:SetHeight(644)
                fast:SetPoint("TOPLEFT",31,-282);fast:SetSize(24,24)
                fastLabel:SetPoint("LEFT",fast,"RIGHT",7,0);fastLabel:SetWidth(610);fastLabel:SetJustifyH("LEFT")
                instant:SetPoint("TOPLEFT",31,-312);instant:SetSize(24,24)
                instantLabel:SetPoint("LEFT",instant,"RIGHT",7,0);instantLabel:SetWidth(610);instantLabel:SetJustifyH("LEFT")
                competitive:SetPoint("TOPLEFT",31,-342);competitive:SetSize(24,24)
                competitiveLabel:SetPoint("LEFT",competitive,"RIGHT",7,0);competitiveLabel:SetWidth(610);competitiveLabel:SetJustifyH("LEFT")
                LL.buildOptions(settingsWindow,help,{fast,fastLabel,instant,instantLabel,competitive,competitiveLabel},apply,reset)
                settingsWindow:SetScript("OnHide",function()
                    unitsBox:ClearFocus();spendBox:ClearFocus();keyBox:ClearFocus();floorBox:ClearFocus()
                end)
                trackSniperWindow(settingsWindow)
                settingsWindow:Hide()
            end
            settingsWindow._fastSummary:SetChecked(preferences.fastSummaryBuy)
            settingsWindow._autoConfirm:SetChecked(preferences.autoConfirmQuote)
            settingsWindow._competitive:SetChecked(preferences.competitiveScan)
            LL.refreshOptions(settingsWindow)
            local f=settingsWindow._fields
            f[1]:SetText(tostring(buyMaxUnits))
            f[2]:SetText(AKZ_UI.PlainMoney(buySpendCap))
            f[3]:SetText(actionKey);f[5]:SetText(AKZ_UI.PlainMoney(minGoldBalanceCopper));f[4]:SetText(AKZ_L"Oro actual "..coin(currentGold() or -1)..AKZ_L"  ·  reserva "..coin(minGoldBalanceCopper)..".")
            settingsWindow:Show()
        end
        actionPrefs:SetScript("OnClick",openActionSettings)
        dashboardFrame._actionButton=actionPrefs
        dashboardHeading=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
        dashboardHeading:SetPoint("TOPLEFT",24,-62)
        dashboardHeading:SetWidth(550)
        dashboardHeading:SetJustifyH("LEFT")
        balanceStatusDisplay=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontNormalSmall")
        balanceStatusDisplay:SetPoint("TOPLEFT",24,-46)
        balanceStatusDisplay:SetWidth(380)
        balanceStatusDisplay:SetJustifyH("LEFT")
        -- Visible and editable in the MAIN sniper UI, independent of selected
        -- result row. Never changes live scan plans or buying decisions mid-run.
        dashboardFrame._priorityText=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontNormalSmall")
        dashboardFrame._priorityText:SetPoint("TOPLEFT",24,-93)
        dashboardFrame._priorityText:SetWidth(560)
        dashboardFrame._priorityText:SetJustifyH("LEFT")
        dashboardFrame._priorityButton=AKZ_UI.CreateButton(nil,dashboardFrame,"UIPanelButtonTemplate")
        dashboardFrame._priorityButton:SetSize(207,27)
        dashboardFrame._priorityButton:SetPoint("TOPRIGHT",-24,-86)
        dashboardFrame._priorityButton:SetText(AKZ_L"Set selected PRIORITY")
        -- Keep the constructor below Lua 5.1's hard 60-upvalue limit.
        dashboardFrame._priorityButton:SetScript("OnClick",function()
            updateCandidateDashboard(true)
        end)
        dashboardFrame._cycleTimingText=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
        dashboardFrame._cycleTimingText:SetPoint("TOPLEFT",31,-102)
        dashboardFrame._cycleTimingText:SetWidth(855);dashboardFrame._cycleTimingText:SetHeight(28)
        dashboardFrame._cycleTimingText:SetJustifyH("LEFT");dashboardFrame._cycleTimingText:SetText("")
        dashboardFrame._profileButton=AKZ_UI.CreateButton(nil,dashboardFrame,"UIPanelButtonTemplate")
        dashboardFrame._profileButton:SetSize(126,25);dashboardFrame._profileButton:SetPoint("TOPRIGHT",-31,-53)
        dashboardFrame._profileButton:SetText(AKZ_L"Perfiles")
        dashboardFrame._profileButton:SetScript("OnClick",function() LL.openProfiles() end)
        dashboardFrame._profileLabel=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
        dashboardFrame._profileLabel:SetPoint("TOPLEFT",423,-61);dashboardFrame._profileLabel:SetWidth(320)
        dashboardFrame._profileLabel:SetJustifyH("LEFT");dashboardFrame._profileLabel:SetTextColor(.6,.7,.75)
        dashboardFrame._priorityModeButtons={}
        local modeLabel=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
        dashboardFrame._modeLabel=modeLabel
        modeLabel:SetPoint("TOPLEFT",31,-61);modeLabel:SetText(AKZ_L"Objetos:");modeLabel:SetTextColor(.6,.7,.75)
        for n,countValue in ipairs({1,2,3,4,5,6,12}) do
            local count=countValue
            local button=AKZ_UI.CreateButton(nil,dashboardFrame,"UIPanelButtonTemplate")
            button:SetSize(32,25);button:SetPoint("TOPLEFT",126+(n-1)*39,-53);button:SetText(tostring(count));button._scanLimit=count
            button:SetScript("OnClick",function() updateCandidateDashboard(false,count) end)
            dashboardFrame._priorityModeButtons[n]=button
        end
        local sub=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontDisableSmall")
        sub:SetPoint("TOPLEFT",24,-128)
        sub:SetWidth(790)
        sub:SetJustifyH("LEFT")
        sub:SetText(AKZ_L"Modo 12: una prioridad. Modos 1-6: ofertas dentro de rango primero; sin ofertas, revision por turnos.")
        local headings={{"Material",25},{AKZ_L"Max buy",218},{AKZ_L"Browse min (price x total listed)",316}}
        dashboardFrame._sahHeadings={}
        for _,h in ipairs(headings) do
            local label=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontNormalSmall")
            label:SetPoint("TOPLEFT",h[2],-158)
            label:SetText(h[1])
            dashboardFrame._sahHeadings[#dashboardFrame._sahHeadings+1]=label
        end
        dashboardRows={}
        -- rows for the largest list; unused rows stay hidden (3.4.0 lists of any size)
        for i=1,AKZ_SCAN.MAX_ITEMS do
            local y=-184-(i-1)*29
            local row={}
            for _,k in ipairs({"name","limit","browse","detail","state"}) do
                local x=({name=25,limit=218,browse=316,detail=466,state=624})[k]
                row[k]=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
                row[k]:SetPoint("TOPLEFT",x,y)
                row[k]:SetJustifyH("LEFT")
                row[k]:SetWidth(k=="state" and 192 or k=="name" and 175 or 148)
            end
            dashboardRows[i]=row
            -- Transparent click surface; selecting rows never initiates a query.
            local selectButton=CreateFrame("Button",nil,dashboardFrame)
            selectButton:SetPoint("TOPLEFT",24,y+3)
            selectButton:SetSize(790,26)
            selectButton._supasensorySlot=i
            selectButton:SetScript("OnClick",function(self)
                if streamWanted or quoteState then
                    say(AKZ_L"Stop continuous sniper / finish quote before selecting a different item.") return
                end
                -- Resolve the current slot at click time: target editing replaces ITEMS[i].
                if not ITEMS[self._supasensorySlot] then return end
                selectedDashboardItem=ITEMS[self._supasensorySlot].id
                primedCandidate=nil
                updateCandidateDashboard()
            end)
            dashboardSelectionButtons[i]=selectButton
        end
        dashboardInfo=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontNormalSmall")
        dashboardInfo:SetPoint("TOPLEFT",25,-543)
        dashboardInfo:SetWidth(795)
        dashboardInfo:SetJustifyH("LEFT")
        dashboardEvidence=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
        dashboardEvidence:SetPoint("TOPLEFT",25,-571)
        dashboardEvidence:SetWidth(795)
        dashboardEvidence:SetJustifyH("LEFT")
        dashboardEvidence:SetJustifyV("TOP")
        dashboardSelected=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontNormalSmall")
        dashboardSelected:SetPoint("BOTTOMLEFT",25,102)
        dashboardSelected:SetWidth(800)
        dashboardSelected:SetJustifyH("LEFT")
        dashboardReview=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
        dashboardReview:SetPoint("BOTTOMLEFT",25,81)
        dashboardReview:SetWidth(800)
        dashboardReview:SetJustifyH("LEFT")
        dashboardQuoteText=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
        dashboardQuoteText:SetPoint("BOTTOMLEFT",25,59)
        dashboardQuoteText:SetWidth(795)
        dashboardQuoteText:SetJustifyH("LEFT")
        dashboardQuoteText:SetText(AKZ_L"No quote requested. A quote is NOT a purchase.")
        dashboardBuyButton=AKZ_UI.CreateButton("akzSNIPERPurchaseAction",dashboardFrame,"UIPanelButtonTemplate")
        dashboardBuyButton:SetSize(152,26)
        dashboardBuyButton:SetPoint("BOTTOMLEFT",215,20)
        dashboardBuyButton:SetText(AKZ_L"BUY / CONFIRM")
        actionClearBinding=function()
            if dashboardFrame and type(ClearOverrideBindings)=="function"
                and (type(InCombatLockdown)~="function" or not InCombatLockdown()) then
                pcall(ClearOverrideBindings,dashboardFrame)
            end
            -- During searching/recovery, keep the normal gameplay binding
            -- suppressed; during stop/hide/quote, release it as appropriate.
            LL.applyScanKey()
        end
        actionApplyBinding=function()
            if not dashboardFrame or actionKey=="WHEEL" then return end
            if type(InCombatLockdown)=="function" and InCombatLockdown() then return end
            if type(SetOverrideBindingClick)~="function" then
                quoteStatus=AKZ_L"Key override unsupported on client; click BUY instead."
                return
            end
            LL.clearScanKey() -- never compete with the armed purchase binding
            if actionClearBinding then actionClearBinding() end
            local ok,err=pcall(SetOverrideBindingClick,dashboardFrame,true,actionKey,"akzSNIPERPurchaseAction","LeftButton")
            if not ok then quoteStatus=AKZ_L"Binding unavailable: "..tostring(err)..AKZ_L". Click BUY instead." end
        end
        local function onHumanBuyInput()
            LL.rawInputs=(LL.rawInputs or 0)+1
            if (targetFrame and targetFrame:IsShown()) or (settingsWindow and settingsWindow:IsShown())
                or (copyFrame and copyFrame:IsShown())
                or (purchaseHistoryFrame and purchaseHistoryFrame:IsShown()) then LL.inputBlocked=AKZ_L"ventana abierta (objetos/ajustes/historial)";return end
            LL.inputBlocked=nil
            LL.engine2:Input()
        end
        dashboardBuyButton:SetScript("OnClick",onHumanBuyInput)
        -- Wheel events over the DASHBOARD are intentionally ignored while
        -- searching and used only once a verified candidate is armed.
        -- They cannot be synthesized by timers or auction responses.
        if dashboardFrame.EnableMouseWheel then
            dashboardFrame:EnableMouseWheel(true)
            dashboardFrame:SetScript("OnMouseWheel",function(_,delta)
                if delta~=0 and actionKey=="WHEEL" then onHumanBuyInput() end
            end)
        end
        -- Mouse wheel is a player-generated input, NOT an automatic timer.
        -- If the Forever client declines this protected use, use the click button.
        if dashboardBuyButton.EnableMouseWheel then
            dashboardBuyButton:EnableMouseWheel(true)
            dashboardBuyButton:SetScript("OnMouseWheel",function(_,delta)
                if delta~=0 and actionKey=="WHEEL" then onHumanBuyInput() end
            end)
        end
        local footer=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontDisableSmall")
        footer:SetPoint("BOTTOMLEFT",25,6)
        footer:SetText(AKZ_L"F11 toggles scanning; configured action key is consumed while searching (no Jump). Two deliberate buy inputs.")
        actionStatusDisplay=dashboardFrame:CreateFontString(nil,"OVERLAY","GameFontDisableSmall")
        actionStatusDisplay:SetPoint("TOPRIGHT",-279,-49)
        actionStatusDisplay:SetText(AKZ_L"Action: "..(actionKey=="WHEEL" and AKZ_L"scroll wheel" or actionKey)..AKZ_L" | F11: Start/Stop")
        local done=AKZ_UI.CreateButton(nil,dashboardFrame,"UIPanelButtonTemplate")
        done:SetSize(100,26)
        done:SetPoint("BOTTOMRIGHT",-24,20)
        done:SetText("Close")
        done:SetScript("OnClick",function()dashboardFrame:Hide()end)
        dashboardFrame._scanButton=liveStart
        AKZ_UI.SkinDashboard(dashboardFrame,{title=title,start=liveStart,targets=targetsButton,
            action=actionPrefs,history=historyButton,balance=balanceStatusDisplay,
            heading=dashboardHeading,subtitle=sub,headings=dashboardFrame._sahHeadings,
            selection=dashboardSelectionButtons,info=dashboardInfo,evidence=dashboardEvidence,
            selected=dashboardSelected,review=dashboardReview,quote=dashboardQuoteText,
            footer=footer,actionStatus=actionStatusDisplay,buy=dashboardBuyButton,
            close=done,onViewChanged=updateCandidateDashboard},dashboardRows,ITEMS)
        dashboardFrame._akzOnMaxEdit=function(i,text,box,cancel) LL.onDashboardMaxEdit(i,text,box,cancel) end
        dashboardFrame._akzOnSuggest=function(i) LL.useSuggested(i) end
        dashboardFrame._akzOnAutoMax=function(on) LL.setAutoMax(on) end
        dashboardFrame._akzOnProfileQuick=function(key) LL.quickLoadProfile(key) end
        dashboardFrame._akzOnCheck=function(i,checked,box) LL.onSelectionCheck(i,checked,box) end
        dashboardFrame._akzOnAcceptSelection=function() LL.onAcceptSelection() end
        dashboardFrame._akzOnIdEdit=function(i,text,box,cancel) LL.onDashboardIdEdit(i,text,box,cancel) end
        dashboardFrame._akzOnAddItem=function(text,box) return LL.addItem(text,box) end
        dashboardFrame._akzOnRemoveItem=function(i) LL.removeItem(i) end
        dashboardFrame._akzOnCategory=function(key) LL.openCategory(key) end
        dashboardFrame._akzOnResetItems=function() LL.resetItems() end
        dashboardFrame._akzOnConsultPrices=function() LL.consultPrices() end
        trackSniperWindow(dashboardFrame)
        dashboardFrame:Hide()
    end
    dashboardFrame:Show()
    AKZ_UI.RefreshIcons(dashboardRows,ITEMS)
    if applyToggleBinding then applyToggleBinding() end
    updateCandidateDashboard()
end

-- 3.0.0 the cycle interval (seconds between overviews, 1-5) lives in the
-- preferences; this object keeps the old box interface for its callers
cycleIntervalBox={
    GetText=function() return tostring(tonumber(preferences.scanCycleInterval) or 1) end,
    SetText=function(_,v) local n=tonumber(v);if n and n>=1 and n<=5 then preferences.scanCycleInterval=n end end,
    Enable=function() end,Disable=function() end,
}


function LL.refreshPurchaseTraces()
    local f=LL.purchaseTraces
    if not f or not f:IsShown() then return end
    local sessions=preferences.purchaseDiagnostics and preferences.purchaseDiagnostics.sessions or {}
    f._sessionIndex=math.max(1,math.min(f._sessionIndex or #sessions,#sessions))
    local lines,page,pages=AKZ_DIAG.Page(preferences,f._sessionIndex,f._page,f._onlyFailures,itemDisplayName)
    f._page=page;f._pages=pages
    f._body:SetText(table.concat(lines,"\n"))
    AKZ_UI.RenderLines(f,lines,{min=300})
    f._session:SetText(AKZ_L"Sesion "..f._sessionIndex..AKZ_L" de "..#sessions.." | "..(f._onlyFailures and AKZ_L"Fallos y resultados desconocidos" or AKZ_L"Todos los intentos"))
    f._pageText:SetText(AKZ_L"Pagina "..page.." / "..pages)
    AKZ_UI.SkinButton(f._actions.filter,f._onlyFailures);AKZ_UI.SkinButton(f._actions.all,not f._onlyFailures)
end
function LL.updatePurchaseDiagnostics()
    LL.refreshPurchaseTraces()
end
AKZ_DIAG.onChange=function()
    if LL.diagRefreshPending then return end
    LL.diagRefreshPending=true
    C_Timer.After(0,function() LL.diagRefreshPending=false;LL.updatePurchaseDiagnostics() end)
end

function LL.profileBusy()
    return streamWanted or primedCandidate or quoteState or false
end
function LL.refreshProfiles()
    if LL.profileFrame and LL.profileFrame:IsShown() then
        AKZ_UI.RefreshProfiles(LL.profileFrame,preferences,itemDisplayName,LL.profileAction)
    end
end
function LL.profileAction(action,value)
    local f=LL.profileFrame
    if not f then return end
    if LL.profileBusy() then f._message:SetText(AKZ_L"Deten el escaneo y termina cualquier compra antes de usar perfiles.");return end
    if action=="select" then
        if not preferences.profiles[value] then return end
        f._selected=value;f._name:SetText(preferences.profiles[value].name);f._name:ClearFocus()
        f._message:SetText("")
    elseif action=="save" or action=="update" then
        local name=f._name:GetText()
        if action=="update" and (not f._selected or AKZ_PROFILES.Key(name)~=f._selected) then
            f._message:SetText(AKZ_L"Selecciona el perfil que quieres actualizar. Para otro nombre usa Guardar actual.");return
        end
        local key,why=AKZ_PROFILES.Save(preferences,name,ITEMS,targetSettings,tonumber(cycleIntervalBox:GetText()),action=="update")
        if not key then f._message:SetText(why);return end
        f._selected=key;f._name:SetText(preferences.profiles[key].name);f._name:ClearFocus()
        f._message:SetText(AKZ_L"Perfil guardado: "..preferences.profiles[key].name)
    elseif action=="load" then
        local interval,why=AKZ_PROFILES.Apply(preferences,f._selected)
        if not interval then f._message:SetText(why);return end
        if dashboardFrame then dashboardFrame._akzEditSelection=false end
        loadSavedConfiguration()
        cycleIntervalBox:SetText(tostring(interval))
        liveBrowseMinimum={};lastBrowseUpdate=0
        if targetFrame then targetFrame:Hide() end
        if dashboardRows then AKZ_UI.RefreshIcons(dashboardRows,ITEMS) end
        f._name:SetText(preferences.profiles[f._selected].name);f._name:ClearFocus()
        f._message:SetText(AKZ_L"Perfil cargado. Pulsa START cuando quieras iniciar el escaneo.")
    elseif action=="delete" then
        local ok,why=AKZ_PROFILES.Delete(preferences,f._selected)
        if not ok then f._message:SetText(why);return end
        local rows=AKZ_PROFILES.List(preferences)
        f._selected=rows[1] and rows[1].key
        f._name:SetText(rows[1] and rows[1].profile.name or "")
        f._message:SetText(AKZ_L"Perfil eliminado.")
    end
    LL.refreshProfiles();refresh()
end
function LL.openProfiles()
    if LL.profileBusy() then say(AKZ_L"Deten el escaneo y termina cualquier compra antes de abrir perfiles.");return end
    if (targetFrame and targetFrame:IsShown()) or (settingsWindow and settingsWindow:IsShown()) then
        say(AKZ_L"Guarda o cierra el editor de objetos y preferencias antes de abrir perfiles.");return
    end
    AKZ_PROFILES.Init(preferences)
    if not LL.profileFrame then
        LL.profileFrame=AKZ_UI.BuildProfiles(LL.profileAction,function() LL.profileFrame:Hide();refresh() end)
        trackSniperWindow(LL.profileFrame)
        LL.profileFrame:HookScript("OnHide",function() refresh() end)
    end
    local f=LL.profileFrame
    local rows=AKZ_PROFILES.List(preferences)
    f._selected=preferences.activeProfileKey or (rows[1] and rows[1].key)
    f._name:SetText(f._selected and preferences.profiles[f._selected].name or "")
    f._message:SetText(AKZ_L"Guardar actual captura la configuracion actual de la ventana principal.")
    f:Show();LL.refreshProfiles();refresh()
end

-- Visual cycle health only: no timing/delay messages are written to chat.
function LL.pollCycleNotice()
    if LL.engine2 then return LL.paintCycleV2() end
end
function LL.setupCycleNotices()
    LL.cycleMonitor=CreateFrame("Frame","akzSNIPERCycleMonitor")
    LL.cycleMonitor:SetScript("OnUpdate",function(_,elapsed)
        LL.cycleMonitorElapsed=(LL.cycleMonitorElapsed or 0)+elapsed
        if LL.cycleMonitorElapsed<.10 then return end
        LL.cycleMonitorElapsed=0
        LL.pollCycleNotice()
    end)
end
LL.setupCycleNotices()


-- v2 UI adapter. The engine owns operations; these fields only project its state.
function LL.projectEngine(e)
    -- 2.1.1 while a silent purchase is being checked the key stays owned by the
    -- sniper: SPACE never falls back to JUMP during an active session.
    streamWanted=e.running or e.holdKey or false;primedCandidate=e.candidate;quoteState=e.quote
    streamLastStop=e.status;streamCycles=e.cycles;quoteStatus=e.status
    if e.candidate then selectedDashboardItem=e.candidate.id end
    if e.quote then selectedDashboardItem=e.quote.id end
    -- Input availability is not a visual effect. Never wait for the 50ms paint
    -- callback to allow a newly armed quote or a valid confirmation.
    if dashboardBuyButton and (e.state=="ARMED" or e.state=="READY") and not dashboardBuyButton:IsEnabled() then dashboardBuyButton:Enable() end
    -- Continuous quote needs the purchase key for every check while running.
    local binding=(e.candidate or e.quote or (e.config and e.config.quotePoll)) and e.running and "purchase" or ((e.running or e.holdKey) and "scan" or "off")
    if LL.engineBinding~=binding then
        LL.engineBinding=binding
        if binding=="purchase" and actionApplyBinding then actionApplyBinding()
        elseif actionClearBinding then actionClearBinding() end
    end
    if not LL.enginePaintPending then
        LL.enginePaintPending=true
        C_Timer.After(.05,function()
            LL.enginePaintPending=false
            local started=type(debugprofilestop)=="function" and debugprofilestop()
            if updateCandidateDashboard then updateCandidateDashboard() end
            if started then
                local ms=math.max(0,debugprofilestop()-started)
                LL.uiPerf=LL.uiPerf or {renders=0,totalMs=0,maxMs=0}
                local perf=LL.uiPerf
                perf.renders=perf.renders+1;perf.totalMs=perf.totalMs+ms;perf.lastMs=ms;perf.maxMs=math.max(perf.maxMs,ms)
            end
        end)
    end
end
function LL.paintCycleV2()
    local line=dashboardFrame and dashboardFrame._cycleTimingText
    if not line then return end
    -- 3.5.7 the green "Barrida en curso" line is gone
    line:SetText("");line:Hide();do return end
    local e=LL.engine2
    if not e.running then line:SetText("");return end
    if e.quote or e.candidate then line:SetText(AKZ_L"Escaneo pausado para compra.");return end
    local elapsed=e.cycleAt and math.max(0,(e.cycleDone or GetTime())-e.cycleAt) or 0
    local target=e.config and e.config.interval or 1
    local label,red,green,blue=AKZ_SCAN.CycleHealth(elapsed,target)
    line:SetText(string.format(AKZ_L"Barrida en curso: %s | %.1f s / objetivo %.1f s",label,elapsed,target))
    line:SetTextColor(red,green,blue)
end
function LL.paintEngine()
    local e=LL.engine2
    if not e or not dashboardFrame or not dashboardFrame:IsShown() then return end
    LL.syncActiveProfile()
    local scope=AKZ_SCAN.ScanMap(preferences,ITEMS,targetSettings)
    local counts=AKZ_DIAG.runtime and AKZ_DIAG.runtime.session.counts
    AKZ_UI.UpdateDashboard(dashboardFrame,{state=e.state,status=e.status,running=e.running,
        quote=e.quote,candidate=e.candidate,scope=preferences.scanItemLimit,priorityCount=#(preferences.priorityItemIDs or {}),fast=preferences.fastSummaryBuy,
        poll=e.running and e.config and e.config.quotePoll and e.poll or nil,
        autoConfirm=preferences.autoConfirmQuote,
        selected=selectedDashboardItem,included=scope,items=ITEMS,targets=LL.viewTargets(),rows=liveBrowseMinimum,autoMax=preferences.autoMax==true,
        selectionLocked=LL.profileBusy() or (LL.profileFrame and LL.profileFrame:IsShown()),
        counts=counts,cash=currentGold(),floor=effectiveCashFloor(),maxUnits=buyMaxUnits,
        interval=preferences.scanCycleInterval or 1,key=actionKey,name=itemDisplayName,
        profiles=LL.quickProfiles(),activeProfile=preferences.activeProfileKey,
        filter=LL.categoryFilter(),category=dashboardFrame._akzCategory,
        spent=LL.sessionSpent(),spentBuys=counts and counts.buy or 0,
        profit=select(1,LL.sessionProfit()),profitUnits=select(2,LL.sessionProfit()),profitDetail=select(3,LL.sessionProfit()),sales=LL.goldSessionRec and LL.goldSessionRec.sales,
        suggest=LL.suggestions(),suggestMargin=LL.suggestMargin(),actions=LL.actionView(),normals=LL.normalView(),
        sweeping=LL.priceSweep and true or false,alerts=LL.alertView(),
        profilesLocked=LL.profileBusy() or (LL.profileFrame and LL.profileFrame:IsShown()) or false})
    LL.paintCycleV2()
end
function LL.engineConfig()
    local selected,why=AKZ_SCAN.ValidatePriorities(preferences,ITEMS,targetSettings)
    if not selected then return nil,why end
    local limits=AKZ_SCAN.ScopedTargets(preferences,ITEMS,targetSettings)
    if preferences.autoMax then for id,t in pairs(limits) do if t.max>0 then t.max=LL.effectiveMax(id) end end end
    local ids={}
    for _,it in ipairs(ITEMS) do local t=limits[it.id];if t and t.enabled and t.max>0 then ids[#ids+1]=it.id end end
    return {scope=preferences.scanItemLimit,ids=ids,targets=limits,priority=selected[1],priorities=selected,
        autoConfirm=preferences.autoConfirmQuote==true,
        competitiveScan=preferences.competitiveScan==true,quotePoll=preferences.quotePoll==true,dropBuy=preferences.dropBuy~=false,rampFirst=LL.rampFirst(),rampFactor=LL.rampFactor(),rampHalve=preferences.rampHalve~=false,rampHalves=LL.rampHalves(),
        fast=preferences.fastSummaryBuy~=false,maxUnits=buyMaxUnits,budget=buySpendCap,
        floor=effectiveCashFloor(),interval=tonumber(cycleIntervalBox:GetText()) or 1}
end
function LL.engineNative(name,...)
    local owner=LL.nativeOwner
    LL.nativeOwner="v2"
    local ok,result=pcall(C_AuctionHouse[name],...)
    LL.nativeOwner=owner
    if not ok then error(result) end
    return result
end
function LL.observeForeignAH()
    if LL.ahObserver or type(hooksecurefunc)~="function" then return end
    LL.ahObserver=true
    for _,api in ipairs({"SearchForItemKeys","SendSearchQuery","RefreshCommoditySearchResults","SendBrowseQuery",
        "SendSellSearchQuery","RefreshItemSearchResults","RequestMoreCommoditySearchResults","RequestMoreBrowseResults",
        "StartCommoditiesPurchase","ConfirmCommoditiesPurchase","CancelCommoditiesPurchase"}) do
        if type(C_AuctionHouse[api])=="function" then
            local name=api
            local ok=pcall(hooksecurefunc,C_AuctionHouse,name,function(a,b)
                local e=LL.engine2
                if LL.nativeOwner~="v2" and e and (e.running or e.quote) then
                    if e.quote and (name=="StartCommoditiesPurchase" or name=="CancelCommoditiesPurchase" or name=="ConfirmCommoditiesPurchase") then
                        e.quote.foreignMutation=name
                    end
                    e:Trace("V2_FOREIGN_AH_CALL",name,type(a)=="number" and a or "search",b,e.quote)
                end
            end)
            if not ok then AKZ_DIAG.Global("V2_AH_OBSERVER_UNAVAILABLE",name) end
        end
    end
end
function LL.ensureEngine()
    if LL.engine2 then return end
    LL.engine2=AKZ_ENGINE.New({now=GetTime,after=C_Timer.After,open=auctionOpen,ready=throttleReady,cash=currentGold,
        duration=function() return LL.quoteRemaining() end,name=itemDisplayName,
        search=function(kind,ids)
            local keys,why=makeKeys(ids);assert(keys,why)
            if kind=="DETAIL" then
                local cached=false
                if type(C_AuctionHouse.HasSearchResults)=="function" then
                    local ok,has=pcall(C_AuctionHouse.HasSearchResults,keys[1]);cached=ok and has
                end
                -- 2.3.1: never Refresh. In this client it re-fires the cached (stale)
                -- results in ~15 ms while the real request still occupies a native
                -- slot. Measured: 73/73 refreshes answered in <40 ms.
                local refresh=false
                local api=refresh and "RefreshCommoditySearchResults" or "SendSearchQuery"
                AKZ_DIAG.Global("V2_DETAIL_SOURCE",ids[1],api)
                if refresh then return LL.engineNative(api,ids[1]) end
                return LL.engineNative(api,keys[1],{},false)
            end
            return LL.engineNative("SearchForItemKeys",keys,{})
        end,
        browse=function() return C_AuctionHouse.GetBrowseResults() end,
        detail=function(id)
            local rows={};local n=C_AuctionHouse.GetNumCommoditySearchResults(id)
            for i=1,math.min(n,250) do local row=C_AuctionHouse.GetCommoditySearchResultInfo(id,i);if row then rows[#rows+1]=row end end
            LL.routeSeen=LL.routeSeen or {}
            if not LL.routeSeen[id] and rows[1] and type(C_AuctionHouse.GetAuctionInfoByID)=="function" then
                LL.routeSeen[id]=true
                pcall(function()
                    local info=C_AuctionHouse.GetAuctionInfoByID(rows[1].auctionID)
                    AKZ_DIAG.Global("V2_ID_ROUTE",id,info and info.buyoutAmount or "NO_NATIVE_BUYOUT",rows[1].auctionID)
                    if info and info.buyoutAmount and type(C_AuctionHouse.GetNumItemSearchResults)=="function" then
                        AKZ_DIAG.Global("V2_ID_ITEM_ROWS",id,C_AuctionHouse.GetNumItemSearchResults(C_AuctionHouse.MakeItemKey(id)),info.buyoutAmount)
                    end
                end)
            end
            return rows
        end,
        quote=function(id,n) return LL.engineNative("StartCommoditiesPurchase",id,n) end,
        confirm=function(id,n) return LL.engineNative("ConfirmCommoditiesPurchase",id,n) end,
        cancel=function() LL.expectError();return LL.engineNative("CancelCommoditiesPurchase") end,
        expectedError=function() return LL.consumeExpectedError() end,
        itemAllowance=function(id) return LL.itemAllowance(id) end,
        itemCapped=function(id,cost,allow) LL.noteAction(id,"miss",AKZ_L"TOPE POR OBJETO: "..AKZ_UI.ShortMoney(LL.itemCap())..AKZ_L" por sesión") end,
        trace=function(name,a,b,c,q) if q then AKZ_DIAG.Event(q,name,a,b,c) else AKZ_DIAG.Global(name,a,b,c) end end,
        begin=appendPurchaseHistory,mark=function(q,status,reason) markPurchaseHistory(q,status,reason);LL.noteMark(q,status) end,
        input=AKZ_DIAG.Input,confirming=AKZ_DIAG.Confirm,gameEvent=AKZ_DIAG.GameEvent,
        changed=LL.projectEngine,
        summary=function(rows) liveBrowseMinimum=rows;lastBrowseUpdate=GetTime() end,
        observation=function(id,price,qty,info)
            liveBrowseMinimum[id]={price=price,qty=qty,detail=true}
            -- 1.0.32 the note first, with the prices the decision was made on
            LL.noteSeen(id,price,info,qty)
            if type(info)=="table" and info.lot then return end -- a lot's average is not a market price
            LL.noteLive(id,price)
            LL.observePrice(id,price,AKZ_L"cotización");if qty==1 then LL.samplePrice(id,price) end
        end,
        dropCeiling=function(id) return LL.dropCeiling(id) end,
        win=function(q) LL.playBuySound(q);LL.noteWin(q);C_Timer.After(0,function() LL.announceSniperWin(q,false);LL.recordSessionBuy(q);LL.observePrice(q.id,q.observed,"compra");if tonumber(q.quantity)==1 then LL.noteLive(q.id,q.observed);LL.samplePrice(q.id,q.observed) end end) end,
        rampStep=function(id,qty,result,price) LL.announceRampStep(id,qty,result,price) end,
        alarm=function(text) LL.alarm(text) end})
    AKZ_V2=LL.engine2 -- runtime only; never stored in SavedVariables
    LL.observeForeignAH()
end
-- 2.1.1 a stop that needs the player: chat line, raid-warning text, sound and
-- taskbar flash, so an unattended session is never silently stuck.
function LL.alarm(text)
    text=AKZ_L"akzSNIPER: "..tostring(text)
    say("|cffff4040"..text.."|r")
    if RaidNotice_AddMessage and RaidWarningFrame then
        pcall(RaidNotice_AddMessage,RaidWarningFrame,text,{r=1,g=.25,b=.25})
    end
    if PlaySound then pcall(PlaySound,(SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959,"Master") end
    if FlashClientIcon then pcall(FlashClientIcon) end
end
function LL.startEngine()
    LL.ensureEngine()
    if not dashboardFrame or not dashboardFrame:IsShown() then say(AKZ_L"Abre /akz antes de iniciar.");return end
    if (C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("SupasensoryAHBatchProbe")) or (IsAddOnLoaded and IsAddOnLoaded("SupasensoryAHBatchProbe")) then say(AKZ_L"Desactiva Supasensory antes de iniciar akzSNIPER.");return end
    local c,why=LL.engineConfig()
    if not c then say(why);return end
    dashboardFrame._akzEditSelection=false
    local ok,errorText=LL.engine2:Start(c)
    if not ok then say(errorText);return end
    LL.priceSweep=nil
    LL.brake={money=GetMoney(),paid=0}
    LL.playStartSound()
    LL.bridgeCounter=((LL.bridgeCounter or math.floor(GetTime()*1000))%200)+1
    LL.bridgeSession=LL.bridgeCounter
    say(AKZ_L"Motor "..AKZ_ENGINE.VERSION..AKZ_L" iniciado: "..c.scope..AKZ_L" objetos | "..(c.quotePoll and AKZ_L"cotización continua: cada pulsación consulta precio" or c.fast and c.scope<12 and AKZ_L"vía rápida de 1 unidad" or AKZ_L"lotes verificados"))
end

-- 1.0.33 the old external "bridge" (8 coloured squares at the top left of the
-- screen, read by an outside program) is gone: nothing uses it.

local events=CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGOUT")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("AUCTION_HOUSE_SHOW")
events:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
pcall(events.RegisterEvent,events,"AUCTION_HOUSE_NEW_RESULTS_RECEIVED")
events:RegisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
events:RegisterEvent("COMMODITY_PRICE_UPDATED")
events:RegisterEvent("COMMODITY_PRICE_UNAVAILABLE")
events:RegisterEvent("COMMODITY_PURCHASE_FAILED")
events:RegisterEvent("COMMODITY_PURCHASE_SUCCEEDED")
events:RegisterEvent("COMMODITY_PURCHASED")
-- Optional on legacy/Forever clients; an unrecognized event must not prevent /sah commands loading.
pcall(events.RegisterEvent,events,"AUCTION_HOUSE_SHOW_COMMODITY_WON_NOTIFICATION")
events:RegisterEvent("PLAYER_MONEY")
events:RegisterEvent("ADDON_ACTION_BLOCKED")
events:RegisterEvent("ADDON_ACTION_FORBIDDEN")
events:RegisterEvent("AUCTION_HOUSE_SHOW_ERROR")
pcall(events.RegisterEvent,events,"UI_ERROR_MESSAGE")
events:RegisterEvent("AUCTION_HOUSE_BROWSE_FAILURE")
events:RegisterEvent("AUCTION_HOUSE_CLOSED")
events:RegisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
events:RegisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED")
events:RegisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
events:RegisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
events:RegisterEvent("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
events:SetScript("OnEvent",function(_,event,...)
    if event=="ADDON_LOADED" then
        if (...)=="akzSNIPER" then
            loadSavedConfiguration()
            -- 3.0.0 installs from before the English translation keep Spanish
            if preferences.langV==nil then
                if type(preferences.v2)=="table" and preferences.language==nil then preferences.language="es" end
                preferences.langV=1
            end
            -- first start: an empty book; the gold you start with is set when you
            -- open the mailbox and the auction house
            if type(preferences.v2)~="table" then LL.resetAll(true) end
            preferences.pricesPerItem=true
            -- your list and the price of each object are saved from the start
            if type(preferences.targets)~="table" then LL.persistTargets() end
            -- each object has its own price (the same in every profile): from your list
            local catalog=LL.catalog()
            for _,it in ipairs(ITEMS) do
                local cfg=targetSettings[it.id];local max=cfg and tonumber(cfg.max)
                if max and max>0 and not catalog[it.id] then catalog[it.id]=max end
            end
            LL.compactBook()
            LL.pruneAttempts()
            LL.hookMail();LL.hookPosting()
            LL.ensureEngine()
            if actionStatusDisplay then actionStatusDisplay:SetText(AKZ_L"Action: "..actionKey..AKZ_L" | F11: Start/Stop") end
            refresh()
        end
        return
    end
    -- every other event belongs to the purchase engine (engine 2)
    if LL.engine2 then
        LL.engine2:Event(event,...)
        if event=="PLAYER_LOGOUT" and AKZ_DIAG.runtime then
            AKZ_DIAG.runtime.session.endedAt=type(time)=="function" and time() or 0
            AKZ_DIAG.Global("SESSION_END","PLAYER_LOGOUT")
        elseif event=="AUCTION_HOUSE_CLOSED" then
            if clearToggleBinding then clearToggleBinding() end
        end
    end
    if event=="PLAYER_REGEN_ENABLED" then
        if dashboardFrame and dashboardFrame:IsShown() then
            if applyToggleBinding then applyToggleBinding() end
        elseif clearToggleBinding then
            clearToggleBinding() -- release a binding deferred by combat lockdown
        end
        LL.applyScanKey() -- restore scan-only key capture after combat
    elseif event=="AUCTION_HOUSE_SHOW" then
        if applyToggleBinding then applyToggleBinding() end
        LL.applyScanKey()
    end
end)
SLASH_AKZSNIPER1="/akz"
SlashCmdList.AKZSNIPER=function()
    if dashboardFrame and dashboardFrame:IsShown() then dashboardFrame:Hide()
    else showCandidateDashboard() end
end
refresh()



-- 3.2 inline maximum per object (dashboard). Saved when the field loses focus.
function LL.onDashboardMaxEdit(i,text,box,cancel)
    local it=ITEMS[i]
    local cfg=it and targetSettings[it.id]
    if not cfg then return end
    local value=not cancel and AKZ_UI.ParseMoney(text,100000) or nil
    if cancel or value==cfg.max or not tostring(text or ""):match("%S") then box:SetText(AKZ_UI.ShortMoney(cfg.max));return end
    if not value or value<1 then
        box:SetText(AKZ_UI.ShortMoney(cfg.max))
        say(AKZ_L"Precio no válido. Ejemplos: 2s55c, 3s, 80c (máximo 10g).");return
    end
    cfg.max=value
    LL.catalog()[it.id]=value
    LL.setProfilePrices(it.id,value)
    LL.persistTargets()
    -- a running session uses the new maximum from the next price check on
    local e=LL.engine2
    if e and e.config and e.config.targets and e.config.targets[it.id] then e.config.targets[it.id].max=LL.effectiveMax(it.id) end
    -- profiles are templates: they change only with Perfiles > Actualizar
    box:SetText(AKZ_UI.ShortMoney(value))
    if updateCandidateDashboard then updateCandidateDashboard() end
    refresh()
end
-- 3.2 quick profiles on the dashboard: one click loads (only while stopped).
function LL.quickProfiles()
    local out={}
    for _,row in ipairs(AKZ_PROFILES.List(preferences)) do
        if #out>=6 then break end
        out[#out+1]={key=row.key,name=row.profile.name}
    end
    return out
end
function LL.quickLoadProfile(key)
    if LL.profileBusy() then say(AKZ_L"Para el snipe (F11) para cambiar de perfil.");return end
    if (targetFrame and targetFrame:IsShown()) or (settingsWindow and settingsWindow:IsShown()) then
        say(AKZ_L"Cierra el editor de objetos o de preferencias antes de cambiar de perfil.");return
    end
    local interval,why=AKZ_PROFILES.Apply(preferences,key)
    if not interval then say(why);return end
    if dashboardFrame then dashboardFrame._akzEditSelection=false end
    loadSavedConfiguration()
    cycleIntervalBox:SetText(tostring(interval))
    liveBrowseMinimum={};lastBrowseUpdate=0
    if dashboardRows then AKZ_UI.RefreshIcons(dashboardRows,ITEMS) end
    LL.refreshProfiles()
    if updateCandidateDashboard then updateCandidateDashboard() end
    refresh()
end


-- 3.2.1 Editar: checks + prices in the list itself. Modes 1-6: at most the
-- mode's count can be checked; Aceptar keeps only the checked objects (fewer
-- checked -> smaller mode). Mode 12: a check turns the object on or off.
-- saved list of objects/prices always rebuilt from the live settings
function LL.persistTargets()
    local list={}
    for i,it in ipairs(ITEMS) do
        local cfg=targetSettings[it.id] or {}
        list[i]={id=it.id,max=tonumber(cfg.max) or 0,enabled=cfg.enabled and true or false}
        if LL.archiveAdd and ((tonumber(cfg.max) or 0)>0 or cfg.enabled) then LL.archiveAdd(it.id) end
    end
    preferences.targets=list;savedTargetsRestored=true
end
function LL.setTargetEnabled(id,flag)
    local cfg=targetSettings[id]
    if not cfg then return end
    cfg.enabled=flag and true or false
    LL.persistTargets()
end
function LL.onSelectionCheck(i,checked,box)
    local it=ITEMS[i]
    if not it or not dashboardFrame then return end
    if LL.profileBusy() then box:SetChecked(not checked);return end
    local cfg=targetSettings[it.id]
    local note=nil
    if checked and (not cfg or (tonumber(cfg.max) or 0)<=0) then
        box:SetChecked(false);note=AKZ_L"Escribe primero el precio máximo de "..it.name.."."
        local edit=dashboardFrame._akzRows and dashboardFrame._akzRows[i] and dashboardFrame._akzRows[i].maxEdit
        if edit and edit.SetFocus then edit:SetFocus() end
    elseif preferences.scanItemLimit==12 then
        LL.setTargetEnabled(it.id,checked)
    else
        local has=false
        for _,id in ipairs(preferences.scanItemIDs or {}) do if id==it.id then has=true end end
        if checked and not has then
            if #(preferences.scanItemIDs or {})>=preferences.scanItemLimit then
                box:SetChecked(false)
                note=AKZ_L"Máximo "..preferences.scanItemLimit..AKZ_L" objetos en este modo: desmarca uno o elige un modo mayor arriba."
            else
                AKZ_SCAN.ToggleScanItem(preferences,it.id);LL.setTargetEnabled(it.id,true)
            end
        elseif checked then LL.setTargetEnabled(it.id,true)
        elseif has then AKZ_SCAN.ToggleScanItem(preferences,it.id) end
    end
    dashboardFrame._akzSelectionNote=note
    if updateCandidateDashboard then updateCandidateDashboard() end
    refresh()
end
function LL.onAcceptSelection()
    if not dashboardFrame then return end
    local focus=dashboardFrame._akzRows
    for _,row in ipairs(focus or {}) do if row.maxEdit and row.maxEdit:HasFocus() then row.maxEdit:ClearFocus() end end
    local count=0
    if preferences.scanItemLimit==12 then
        for _,it in ipairs(ITEMS) do
            local cfg=targetSettings[it.id]
            if cfg and cfg.enabled and (tonumber(cfg.max) or 0)>0 then count=count+1 end
        end
    else
        count=#(preferences.scanItemIDs or {})
        if count>0 and count<preferences.scanItemLimit then AKZ_SCAN.SetScanMode(preferences,count) end
    end
    LL.fixWidePriority()
    if count==0 then
        dashboardFrame._akzSelectionNote=AKZ_L"Marca al menos 1 objeto."
        if updateCandidateDashboard then updateCandidateDashboard() end
        return
    end
    -- 3.5.6 nothing leaves the list on Aceptar: every object stays saved
    dashboardFrame._akzCategory=nil;dashboardFrame._akzScroll=0
    -- profiles are templates: Aceptar never touches them (Perfiles > Actualizar does)
    dashboardFrame._akzEditSelection=false;dashboardFrame._akzSelectionNote=nil
    if updateCandidateDashboard then updateCandidateDashboard() end
    refresh()
end

-- 3.3.0 mode 12 needs an enabled priority object with a price
function LL.fixWidePriority()
    if preferences.scanItemLimit~=12 then return end
    -- 2.4.2 your list stays; only when none of it is active, the first active object
    if AKZ_SCAN.ValidatePriorities(preferences,ITEMS,targetSettings) then return end
    if #(preferences.scanItemIDs or {})>=6 then preferences.scanItemIDs={} end
    for _,it in ipairs(ITEMS) do
        local cfg=targetSettings[it.id]
        if cfg and cfg.enabled and (tonumber(cfg.max) or 0)>0 then
            AKZ_SCAN.ToggleScanItem(preferences,it.id);selectedDashboardItem=it.id;return
        end
    end
end
-- 3.3.0 Editar: typing another ItemID puts that object in the row (keeps the
-- row's price, check and place in the selection).
LL.nameWait={}
function LL.onDashboardIdEdit(i,text,box,cancel)
    local old=ITEMS[i]
    if not old or not dashboardFrame then return end
    local id=tonumber(text)
    if cancel or not id or id==old.id then box:SetText(tostring(old.id));return end
    local note
    if LL.profileBusy() then note=AKZ_L"Para el snipe (F11) para cambiar objetos."
    elseif id<1 or id>9999999 or id~=math.floor(id) then note=AKZ_L"ID no válido: escribe el número del objeto (ej. 2592)."
    else
        for j,it in ipairs(ITEMS) do
            if j~=i and it.id==id then note=AKZ_L"El objeto "..id..AKZ_L" ya está en la lista ("..it.name..")." end
        end
    end
    if note then
        box:SetText(tostring(old.id));dashboardFrame._akzSelectionNote=note
        if updateCandidateDashboard then updateCandidateDashboard() end
        return
    end
    local cfg=targetSettings[old.id] or {enabled=false,max=0}
    targetSettings[old.id]=nil
    targetSettings[id]={enabled=cfg.enabled,max=cfg.max}
    ITEMS[i]={id=id,name=itemDisplayName(id)}
    LL.markCustom(id);LL.archiveAdd(id)
    for k,v in ipairs(preferences.scanItemIDs or {}) do if v==old.id then preferences.scanItemIDs[k]=id end end
    for _,key in ipairs({"widePriorityItemID","priorityItemID"}) do if preferences[key]==old.id then preferences[key]=id end end
    if type(preferences.priorityItemIDs)=="table" then
        for k,v in ipairs(preferences.priorityItemIDs) do if v==old.id then preferences.priorityItemIDs[k]=id end end
    end
    if selectedDashboardItem==old.id then selectedDashboardItem=id end
    liveBrowseMinimum[old.id]=nil
    LL.persistTargets()
    AKZ_SCAN.NormalizePriorities(preferences,ITEMS,targetSettings)
    if dashboardRows then AKZ_UI.RefreshIcons(dashboardRows,ITEMS) end
    -- the name may not be cached yet: ask the client and fill it in when it arrives
    note=nil
    if ITEMS[i].name==("Item "..id) then
        LL.nameWait[id]=true
        if C_Item and type(C_Item.RequestLoadItemDataByID)=="function" then pcall(C_Item.RequestLoadItemDataByID,id) end
        note=AKZ_L"Cargando el nombre del objeto "..id.."..."
    elseif type(GetItemInfo)=="function" then
        local ok,_,_,_,_,_,_,_,stack=pcall(GetItemInfo,id)
        if ok and stack==1 then note=AKZ_L"Ojo: "..ITEMS[i].name..AKZ_L" no se apila; el sniper solo compra objetos apilables." end
    end
    dashboardFrame._akzSelectionNote=note
    if updateCandidateDashboard then updateCandidateDashboard() end
    refresh()
end
function LL.onItemInfo(id)
    if not LL.nameWait[id] then return end
    for _,it in ipairs(ITEMS) do
        if it.id==id then
            local name=itemDisplayName(id)
            if name~=("Item "..id) then it.name=name;LL.nameWait[id]=nil end
        end
    end
    if dashboardRows then AKZ_UI.RefreshIcons(dashboardRows,ITEMS) end
    if dashboardFrame and dashboardFrame._akzSelectionNote and dashboardFrame._akzSelectionNote:find(AKZ_L"Cargando el nombre",1,true) then
        dashboardFrame._akzSelectionNote=nil
    end
    if updateCandidateDashboard then updateCandidateDashboard() end
end
LL.itemInfoFrame=CreateFrame("Frame")
LL.itemInfoFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
LL.itemInfoFrame:SetScript("OnEvent",function(_,_,id,ok) if ok~=false then LL.onItemInfo(tonumber(id)) end end)

-- 3.5.0 gold spent since login / reload: every drop of the gold you have
-- counts (simply what is subtracted from your available gold).
function LL.trackMoney()
    local now=type(GetMoney)=="function" and tonumber(GetMoney()) or nil
    if not now then return end
    if LL.moneyLast and now<LL.moneyLast then
        LL.moneySpent=(LL.moneySpent or 0)+(LL.moneyLast-now)
        LL.updateGoldSession()
        if LL.engine2 and LL.engine2.running and LL.brake then C_Timer.After(3,LL.checkBrake) end
    end
    LL.moneyLast=now
end

-- 1.0.9 per-session gold book: spent (gold that left the wallet) and an
-- estimated profit = units bought x current price - what was paid. Saved in
-- akzSNIPERDB.goldSessions (newest last, 100 kept); a session = login/reload.
-- No AH calls: the current price is the one the list already shows.
LL.GOLD_SESSIONS_KEPT=100
LL.GOLD_SESSIONS_KEPT=400
function LL.goldSession(create)
    -- 2.4.0 sessions are the buyer's: another character's gold is not akzSNIPER's
    if preferences.sniperChar and LL.charName and preferences.sniperChar~=LL.charName() then return nil end
    local s=LL.goldSessionRec
    local now=type(time)=="function" and time() or 0
    -- 1.1.0 a session never spans two days: after midnight the next activity
    -- starts a new one (so every day adds up exactly)
    if s and create and s.day and s.day~=LL.dayKey(now) then s=nil;LL.goldSessionRec=nil end
    if s then return s end
    if not create then return nil end
    if type(preferences.goldSessions)~="table" then preferences.goldSessions={} end
    local list=preferences.goldSessions
    local m=type(GetMoney)=="function" and tonumber(GetMoney()) or nil
    s={startedAt=now,day=LL.dayKey(now),updatedAt=now,spent=0,spent0=LL.moneySpent or 0,profit=0,units=0,paid=0,buys=0,items={},
        rev=0,soldU=0,cost=0,knownRev=0,noCostU=0,noCostRev=0,approxU=0,depPaid=0,depBack=0,goldStart=m,goldEnd=m,
        -- 2.4.0 the gold before the spend that opened it; mail money and every deposit (cuadre)
        ch=LL.charName and LL.charName() or nil,gold24=true,mailIn=0,depAll=0}
    if m and tonumber(LL.moneyLast) and LL.moneyLast>m then s.goldStart=LL.moneyLast end
    list[#list+1]=s
    while #list>LL.GOLD_SESSIONS_KEPT do table.remove(list,1) end
    LL.goldSessionRec=s
    -- 1.2.0 keep the book small (also when playing past midnight)
    if LL.compactBook then LL.compactBook() end
    if LL.pruneAttempts then LL.pruneAttempts() end
    return s
end
function LL.currentPrice(id)
    local r=liveBrowseMinimum and liveBrowseMinimum[id]
    local p=r and tonumber(r.price)
    if p and p>0 and p==math.floor(p) then return p end
end
function LL.updateGoldSession()
    local s=LL.goldSession((LL.moneySpent or 0)>0)
    if not s then return end
    s.spent=math.max(0,(LL.moneySpent or 0)-(tonumber(s.spent0) or 0))
    -- 2.4.0 only what is sold counts (nothing is valued at the reference price)
    s.profit=math.floor((LL.profitOf and LL.profitOf(s) or 0)+.5)
    s.updatedAt=type(time)=="function" and time() or s.updatedAt
end
function LL.recordSessionBuy(q)
    if not q or q.akzProfitCounted or not q.serverSucceeded then return end
    local id=tonumber(q.id)
    local units=q.history and tonumber(q.history.confirmedUnits) or tonumber(q.quantity)
    local unit,total=tonumber(q.unit),tonumber(q.total)
    if not id or not units or units<1 then return end
    local paid=(total and total>0 and units==tonumber(q.quantity)) and total or (unit and unit*units)
    if not paid or paid<=0 then return end
    q.akzProfitCounted=true
    -- 2.4.0 who buys with akzSNIPER is the buyer
    if LL.setSniper then LL.setSniper(nil,AKZ_L"compra con akzSNIPER") end
    local s=LL.goldSession(true)
    if not s then return end
    local it=s.items[id]
    if not it then it={units=0,paid=0};s.items[id]=it end
    it.units=it.units+units;it.paid=it.paid+paid
    -- until a current price is seen, the item counts at what was paid (0 profit)
    if not it.ref then it.ref=math.floor(paid/units) end
    s.units=s.units+units;s.paid=s.paid+paid;s.buys=s.buys+1
    LL.touchSession(s)
    LL.bookDay({paid=paid,units=units,buys=1},id,{u=units,paid=paid})
    local b=LL.itemBook(id);b.spent=b.spent+paid;b.bought=b.bought+units
    LL.addStock(id,units,paid)
    LL.addLot(id,units,paid,s.startedAt)
    if LL.brake then LL.brake.paid=LL.brake.paid+paid end
    LL.updateGoldSession()
end
-- 2.4.1 the market price of an object: the 75th percentile of the prices
-- seen in the last 3 hours (24 h if there are fewer than 6). The median
-- includes the cheap units you snipe and stays ~5 % under what you sell at;
-- the 75th percentile was within +0.3 % on average (6 % per case) of the real
-- sale price of 24 sessions of objects bought from 03-12 to 06-12-2026.
function LL.marketPrice(id)
    id=tonumber(id)
    local log=id and type(preferences.priceLog)=="table" and preferences.priceLog[id]
    local t=type(time)=="function" and time() or 0
    for _,win in ipairs({10800,86400}) do
        local v={}
        if type(log)=="table" then
            for k=#log,1,-1 do
                local e=log[k];local at=type(e)=="table" and tonumber(e[1])
                if not at or t-at>win then break end
                if tonumber(e[2]) then v[#v+1]=tonumber(e[2]) end
            end
        end
        if #v>=6 then table.sort(v);return v[math.min(#v,math.floor(#v*.75)+1)],"mercado" end
    end
    local p=LL.normalPrice and LL.normalPrice(id) or nil
    if p and p>0 then return p,"normal" end
    return LL.reference(id) or LL.currentPrice(id),"referencia"
end
-- 2.4.1 GANANCIA ESTIMADA of a session: each unit it bought at what it
-- really gives or will most likely give, without the 5 %, minus what it cost:
--   sold and collected ........ what it brought
--   sold, waiting in the mail . its sale price
--   on the AH ................. your posted price (average of your auctions)
--   not posted yet ............ the market price (LL.marketPrice)
-- The buyer's oldest units are the ones sold / on the AH first (FIFO).
-- Deposits of units on the AH or sold come back: only lost ones count.
function LL.sessionEstimate(s)
    local t=type(GetTime)=="function" and GetTime() or 0
    local c0=LL.estCache
    local sig=s and ((s.units or 0).."/"..(s.soldU or 0).."/"..(s.depPaid or 0).."/"..(type(preferences.salesLog)=="table" and #preferences.salesLog or 0)) or ""
    if c0 and c0.s==s and c0.sig==sig and t-c0.t<2 then return c0 end
    local r={value=0,paid=0,units=0,sold=0,sent=0,pend=0,ah=0,held=0,left=0,profit=0,real=0,s=s,t=t,sig=sig}
    if not s then return r end
    local p=preferences
    local c=p.sniperChar and LL.where and type(LL.where().chars[p.sniperChar])=="table" and LL.where().chars[p.sniperChar] or {}
    local soldN=type(c.sold)=="table" and c.sold or {}
    local ahN=type(c.ah)=="table" and c.ah or {}
    local soldP=type(c.soldPrice)=="table" and c.soldPrice or {}
    local ahP=type(c.ahPrice)=="table" and c.ahPrice or {}
    -- deposit per unit: the buyer's last post of each object
    local function depUnit(id)
        local list=type(p.postings)=="table" and p.postings[id]
        if type(list)~="table" then return 0 end
        for k=#list,1,-1 do
            local x=list[k]
            if (not x.ch or x.ch==p.sniperChar) and (tonumber(x.qty) or 0)>0 then return (tonumber(x.dep) or 0)/x.qty end
        end
        return 0
    end
    local pos,market,back={},{},0
    for _,l in ipairs(LL.lots()) do
        local id=tonumber(l.id);local rr=tonumber(l.r) or 0
        if id and rr>0 then
            local o=pos[id];if not o then o={pend=tonumber(soldN[id]) or 0,ah=tonumber(ahN[id]) or 0};pos[id]=o end
            local k1=math.min(rr,o.pend);o.pend=o.pend-k1
            local k2=math.min(rr-k1,o.ah);o.ah=o.ah-k2
            local k3=rr-k1-k2
            if l.s==s.startedAt then
                if market[id]==nil then market[id]=LL.marketPrice(id) or false end
                local mk=market[id] or 0
                local v=k1*(tonumber(soldP[id]) or mk)+k2*(tonumber(ahP[id]) or mk)+k3*mk
                r.value=r.value+v*(1-LL.AH_CUT)-(tonumber(l.c) or 0)/math.max(1,tonumber(l.u) or 1)*rr
                r.pend=r.pend+k1;r.ah=r.ah+k2;r.held=r.held+k3;r.left=r.left+rr
                back=back+(k1+k2)*depUnit(id)
            end
        end
        if l.s==s.startedAt then r.paid=r.paid+(tonumber(l.c) or 0);r.units=r.units+(tonumber(l.u) or 0) end
    end
    r.sold=math.floor(tonumber(s.soldU) or 0);r.sent=math.floor(tonumber(s.sentU) or 0)
    -- what is done: sold and sent units, deposits paid and returned
    r.real=(tonumber(s.knownRev) or 0)-(tonumber(s.cost) or 0)
    local depOut=(tonumber(s.depPaid) or 0)-(tonumber(s.depBack) or 0)
    local lost=math.max(0,depOut-math.min(math.max(0,depOut),back))
    r.lostDep=lost
    r.profit=math.floor(r.real+r.value-lost+.5)
    LL.estCache=r
    return r
end
function LL.sessionProfit()
    LL.updateGoldSession()
    local s=LL.goldSession()
    if not s then return 0,0 end
    local e=LL.sessionEstimate(s)
    return e.profit,e.units,e
end
function LL.sessionSpent()
    LL.trackMoney()
    return LL.moneySpent or 0
end
LL.moneyFrame=CreateFrame("Frame")
LL.moneyFrame:RegisterEvent("PLAYER_MONEY")
LL.moneyFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
LL.moneyFrame:RegisterEvent("PLAYER_LOGOUT")
LL.moneyFrame:SetScript("OnEvent",function(_,event)
    -- a /reload or logout in the middle of a quieter Backstab: put Dialog back
    if (event=="PLAYER_ENTERING_WORLD" or event=="PLAYER_LOGOUT") and preferences.akzDialogRestore~=nil then LL.restoreDialogVolume() end
    if event~="PLAYER_LOGOUT" then LL.trackMoney() end
    -- 1.1.0 the character's gold at the end of the session / day
    if LL.goldSessionRec then LL.touchSession(LL.goldSessionRec) end
end)

-- 3.4.0 lists of any size (1..AKZ_SCAN.MAX_ITEMS): add / remove objects in Editar
function LL.itemNote(note)
    if dashboardFrame then dashboardFrame._akzSelectionNote=note end
    if updateCandidateDashboard then updateCandidateDashboard() end
    refresh()
end
function LL.addItem(text,box)
    if not dashboardFrame then return end
    if LL.profileBusy() then LL.itemNote(AKZ_L"Para el snipe (F11) para cambiar objetos.");return end
    local id=tonumber(text)
    if not id or id<1 or id>9999999 or id~=math.floor(id) then
        LL.itemNote(AKZ_L"Escribe el ID del objeto a añadir (ej. 14047 = Runecloth).");return
    end
    for _,it in ipairs(ITEMS) do
        if it.id==id then LL.itemNote(AKZ_L"El objeto "..id..AKZ_L" ya está en la lista ("..it.name..").");return end
    end
    if #ITEMS>=AKZ_SCAN.MAX_ITEMS then LL.itemNote(AKZ_L"Máximo "..AKZ_SCAN.MAX_ITEMS..AKZ_L" objetos en la lista.");return end
    local i=#ITEMS+1
    ITEMS[i]={id=id,name=itemDisplayName(id)}
    targetSettings[id]={enabled=false,max=tonumber(LL.catalog()[id]) or 0}
    LL.markCustom(id);LL.archiveAdd(id)
    local filter=LL.categoryFilter()
    if filter and not filter[id] then dashboardFrame._akzCategory=AKZ_SCAN.CategoryOf(id) or "otros" end
    LL.persistTargets()
    if box then box:SetText("") end
    if dashboardRows then AKZ_UI.RefreshIcons(dashboardRows,ITEMS) end
    dashboardFrame._akzScrollTo=i
    local note=AKZ_L"Añadido: escribe su precio máximo y márcalo."
    if ITEMS[i].name==("Item "..id) then
        LL.nameWait[id]=true
        if C_Item and type(C_Item.RequestLoadItemDataByID)=="function" then pcall(C_Item.RequestLoadItemDataByID,id) end
        note=AKZ_L"Añadido. Cargando el nombre del objeto "..id.."..."
    end
    if (tonumber(targetSettings[id].max) or 0)>0 then note=AKZ_L"Añadido con su último precio: márcalo para vigilarlo." end
    LL.itemNote(note)
    local row=dashboardRows and dashboardRows[i]
    if row and row.maxEdit and row.maxEdit.SetFocus then row.maxEdit:SetFocus() end
    return true
end
function LL.removeItem(i)
    local it=ITEMS[i]
    if not it or not dashboardFrame then return end
    if LL.profileBusy() then LL.itemNote(AKZ_L"Para el snipe (F11) para cambiar objetos.");return end
    if #ITEMS<=1 then LL.itemNote(AKZ_L"La lista necesita al menos 1 objeto.");return end
    table.remove(ITEMS,i)
    targetSettings[it.id]=nil
    LL.unmarkCustom(it.id)
    local list=preferences.scanItemIDs or {}
    for k=#list,1,-1 do if list[k]==it.id then table.remove(list,k) end end
    for _,key in ipairs({"widePriorityItemID","priorityItemID"}) do if preferences[key]==it.id then preferences[key]=nil end end
    if type(preferences.priorityItemIDs)=="table" then
        for k=#preferences.priorityItemIDs,1,-1 do if preferences.priorityItemIDs[k]==it.id then table.remove(preferences.priorityItemIDs,k) end end
    end
    if selectedDashboardItem==it.id then selectedDashboardItem=ITEMS[1].id end
    liveBrowseMinimum[it.id]=nil
    LL.persistTargets()
    AKZ_SCAN.NormalizePriorities(preferences,ITEMS,targetSettings)
    LL.fixWidePriority()
    if dashboardRows then AKZ_UI.RefreshIcons(dashboardRows,ITEMS) end
    LL.itemNote(AKZ_L"Quitado: "..it.name..".")
end

-- 3.5.0 catalog: every object you priced or added is remembered, whatever
-- profile you load. preferences.catalog[id]=last maximum; customItems = objects
-- outside the categories (Otros).
function LL.catalog()
    if type(preferences.catalog)~="table" then
        preferences.catalog={}
        for _,r in ipairs(type(preferences.targets)=="table" and preferences.targets or {}) do
            local max=tonumber(r.max)
            if r.id and max and max>0 then preferences.catalog[r.id]=max end
        end
    end
    if type(preferences.customItems)~="table" then
        preferences.customItems={}
        for _,it in ipairs(ITEMS) do
            if not AKZ_SCAN.CategoryOf(it.id) then preferences.customItems[#preferences.customItems+1]=it.id end
        end
    end
    return preferences.catalog,preferences.customItems
end
function LL.markCustom(id)
    local _,custom=LL.catalog()
    if AKZ_SCAN.CategoryOf(id) then return end
    for _,v in ipairs(custom) do if v==id then return end end
    custom[#custom+1]=id
end
function LL.unmarkCustom(id)
    local _,custom=LL.catalog()
    for k=#custom,1,-1 do if custom[k]==id then table.remove(custom,k) end end
end
function LL.categoryIDs(key)
    local ids={}
    if key=="lista" then
        for _,row in ipairs(AKZ_SCAN.TOP_SELLERS) do ids[#ids+1]=row[1] end
    elseif key=="otros" then
        local _,custom=LL.catalog()
        for _,id in ipairs(custom) do ids[#ids+1]=id end
    else
        for _,c in ipairs(AKZ_SCAN.CATEGORIES) do
            if c.key==key then for _,row in ipairs(c.items) do ids[#ids+1]=row[1] end end
        end
    end
    return ids
end
function LL.categoryFilter()
    local key=dashboardFrame and dashboardFrame._akzEditSelection and dashboardFrame._akzCategory
    if not key or key=="lista" then return nil end
    local set={}
    if key=="otros" then
        for _,it in ipairs(ITEMS) do if not AKZ_SCAN.CategoryOf(it.id) then set[it.id]=true end end
    else
        for _,id in ipairs(LL.categoryIDs(key)) do set[id]=true end
    end
    return set
end
-- Editar > category: every object of the category comes into the list
-- (unchecked, with its remembered price) and the view shows only them.
function LL.openCategory(key)
    if not dashboardFrame then return end
    if LL.profileBusy() then LL.itemNote(AKZ_L"Para el snipe (F11) para cambiar objetos.");return end
    dashboardFrame._akzCategory=key;dashboardFrame._akzScroll=0
    local catalog=LL.catalog()
    local have={}
    for _,it in ipairs(ITEMS) do have[it.id]=true end
    local added,full=0,false
    do
        for _,id in ipairs(LL.categoryIDs(key)) do
            if not have[id] then
                if #ITEMS>=AKZ_SCAN.MAX_ITEMS then full=true;break end
                ITEMS[#ITEMS+1]={id=id,name=itemDisplayName(id)}
                targetSettings[id]={enabled=false,max=tonumber(catalog[id]) or 0}
                LL.nameWait[id]=true
                if C_Item and type(C_Item.RequestLoadItemDataByID)=="function" then pcall(C_Item.RequestLoadItemDataByID,id) end
                added=added+1
            end
        end
    end
    if added>0 then
        LL.persistTargets()
        if dashboardRows then AKZ_UI.RefreshIcons(dashboardRows,ITEMS) end
    end
    LL.itemNote(full and (AKZ_L"Lista llena (máximo "..AKZ_SCAN.MAX_ITEMS..AKZ_L" objetos): quita objetos que no uses.") or nil)
end
-- Aceptar: objects with neither price nor check leave the list (their price,
-- if any, stays in the catalog; the category brings them back in one click).

-- 3.5.1 leaving a profile: as soon as the list no longer matches the loaded
-- profile (a price, a check, a category opened...), no profile is active and
-- none is highlighted under PERFILES. Loading one again selects it.
function LL.syncActiveProfile()
    local key=preferences.activeProfileKey
    if not key then return end
    local prof=type(preferences.profiles)=="table" and preferences.profiles[key]
    if type(prof)~="table" or not AKZ_PROFILES.Matches(prof,preferences,ITEMS,targetSettings,preferences.scanCycleInterval) then
        preferences.activeProfileKey=nil
    end
end

-- 3.5.5 archive of every object you ever used (priced, checked, added by ID
-- or in any profile). Nothing removes ids from it; "Resetear items" brings all
-- of them back into the list with their last price (unchecked if new).
function LL.archive()
    if type(preferences.itemArchive)~="table" then
        preferences.itemArchive={}
        local seen={}
        local function put(id) id=tonumber(id);if id and not seen[id] then seen[id]=true;preferences.itemArchive[#preferences.itemArchive+1]=id end end
        for _,it in ipairs(ITEMS) do put(it.id) end
        local catalog,custom=LL.catalog()
        for _,id in ipairs(custom) do put(id) end
        local ids={}
        for id in pairs(catalog) do ids[#ids+1]=tonumber(id) end
        table.sort(ids);for _,id in ipairs(ids) do put(id) end
        for _,row in ipairs(AKZ_PROFILES.List(preferences)) do
            for _,t in ipairs(type(row.profile.targets)=="table" and row.profile.targets or {}) do put(t.id) end
        end
    end
    return preferences.itemArchive
end
function LL.archiveAdd(id)
    id=tonumber(id);if not id then return end
    local list=LL.archive()
    for _,v in ipairs(list) do if v==id then return end end
    list[#list+1]=id
end
function LL.profilePrice(id)
    for _,row in ipairs(AKZ_PROFILES.List(preferences)) do
        for _,t in ipairs(type(row.profile.targets)=="table" and row.profile.targets or {}) do
            if t.id==id and (tonumber(t.max) or 0)>0 then return t.max end
        end
    end
end
function LL.resetItems()
    if not dashboardFrame then return end
    if LL.profileBusy() then LL.itemNote(AKZ_L"Para el snipe (F11) para recuperar objetos.");return end
    local catalog=LL.catalog()
    local have={}
    for _,it in ipairs(ITEMS) do have[it.id]=true end
    local ids={}
    for _,id in ipairs(LL.archive()) do ids[#ids+1]=id end
    for _,row in ipairs(AKZ_SCAN.TOP_SELLERS) do ids[#ids+1]=row[1] end
    -- 3.5.6 plus 100% of the category lists (Mineria, Plantas, Telas, Cuero, Encantam.)
    for _,c in ipairs(AKZ_SCAN.CATEGORIES) do for _,row in ipairs(c.items) do ids[#ids+1]=row[1] end end
    local added,full=0,false
    for _,id in ipairs(ids) do
        if not have[id] then
            if #ITEMS>=AKZ_SCAN.MAX_ITEMS then full=true;break end
            have[id]=true
            ITEMS[#ITEMS+1]={id=id,name=itemDisplayName(id)}
            targetSettings[id]={enabled=false,max=tonumber(catalog[id]) or tonumber((LL.profilePrice(id))) or 0}
            LL.nameWait[id]=true
            if C_Item and type(C_Item.RequestLoadItemDataByID)=="function" then pcall(C_Item.RequestLoadItemDataByID,id) end
            if not AKZ_SCAN.CategoryOf(id) then LL.markCustom(id) end
            added=added+1
        end
    end
    if added>0 then
        LL.persistTargets()
        if dashboardRows then AKZ_UI.RefreshIcons(dashboardRows,ITEMS) end
    end
    dashboardFrame._akzCategory="lista";dashboardFrame._akzScroll=0
    LL.itemNote(full and (AKZ_L"Lista llena (máximo "..AKZ_SCAN.MAX_ITEMS..AKZ_L"): se recuperaron "..added..AKZ_L" objetos.")
        or added>0 and (AKZ_L"Recuperados "..added..AKZ_L" objetos con su último precio (sin marcar). Marca los que quieras y Aceptar.")
        or AKZ_L"No faltaba ningún objeto: tu lista ya tiene todos los que has usado.")
end

-- 3.5.9 F11 start sound: the rogue's own Stealth sound
-- (sound/spells/stealth.ogg, FileDataID 569423, found with Leatrix Sounds).
-- /akzsonido on | off | test | addon (whoosh in Media\stealth.ogg) | reset | <FileDataID>
LL.STEALTH_ID=569423
LL.START_SOUND="Interface\\AddOns\\akzSNIPER\\Media\\stealth.ogg"
function LL.playStartSound()
    if preferences.startSound==false then return end
    if type(PlaySoundFile)~="function" then return end
    local id=tonumber(preferences.startSoundID) or LL.STEALTH_ID
    local played=false
    if id>0 then
        local ok,willPlay=pcall(PlaySoundFile,id,"Master")
        played=ok and willPlay~=false
    end
    if not played then pcall(PlaySoundFile,LL.START_SOUND,"Master") end
end
-- 1.0.10 Backstab impact on every purchase while the window is open
-- (sound/spells/backstab_impact_chest.ogg, FileDataID 569555).
LL.BUY_SOUND_ID=569555
LL.BUY_SOUND_PATH="Sound\\Spells\\Backstab_Impact_Chest.ogg"
function LL.playBuySound(q,force)
    if not force then
        if preferences.buySound==false or not q or q.akzBuySound or not q.serverSucceeded then return end
        if not dashboardFrame or not dashboardFrame:IsShown() then return end
        q.akzBuySound=true
    end
    if type(PlaySoundFile)~="function" then return end
    LL.playScaled(LL.BUY_SOUND_ID,LL.BUY_SOUND_PATH,LL.buyVolume())
end
-- 1.0.12 PlaySoundFile has no volume. To play the Backstab at N % the sound
-- goes to the Dialog channel with Sound_DialogVolume set to N % for ~2 s,
-- then your own Dialog volume is put back (also after a /reload in between).
-- If the Dialog channel is off, it plays at full volume on Master.
function LL.buyVolume()
    local v=tonumber(preferences.buySoundVolume) or 50
    return math.max(5,math.min(100,math.floor(v)))
end
function LL.restoreDialogVolume()
    local saved=preferences.akzDialogRestore
    if saved~=nil and type(SetCVar)=="function" then pcall(SetCVar,"Sound_DialogVolume",saved) end
    preferences.akzDialogRestore=nil
end
function LL.playScaled(id,path,pct)
    local canScale=pct<100 and type(SetCVar)=="function" and type(GetCVar)=="function"
        and GetCVar("Sound_EnableDialog")~="0" and GetCVar("Sound_EnableAllSound")~="0"
    if not canScale then
        local ok,willPlay=pcall(PlaySoundFile,id,"Master")
        if not (ok and willPlay~=false) then pcall(PlaySoundFile,path,"Master") end
        return
    end
    if preferences.akzDialogRestore==nil then preferences.akzDialogRestore=GetCVar("Sound_DialogVolume") or "1" end
    pcall(SetCVar,"Sound_DialogVolume",tostring(pct/100))
    local ok,willPlay=pcall(PlaySoundFile,id,"Dialog")
    if not (ok and willPlay~=false) then pcall(PlaySoundFile,path,"Dialog") end
    LL.dialogToken=(LL.dialogToken or 0)+1
    local token=LL.dialogToken
    C_Timer.After(2,function() if token==LL.dialogToken then LL.restoreDialogVolume() end end)
end

-- 1.0.4 "Consultar precios": one browse request (a single AH message) for the
-- objects you watch, only to fill PRECIO ACTUAL. Never buys; only while stopped.
function LL.consultPrices()
    if not dashboardFrame then return end
    if LL.priceSweep then return end
    if LL.profileBusy() then LL.itemNote(AKZ_L"Detén el snipe (F11) para consultar precios.");return end
    if not auctionOpen() then LL.itemNote(AKZ_L"Abre la casa de subastas para consultar precios.");return end
    local scope=AKZ_SCAN.ScanMap(preferences,ITEMS,targetSettings)
    local ids={}
    for _,it in ipairs(ITEMS) do
        local cfg=targetSettings[it.id]
        if scope[it.id] and cfg and cfg.enabled and (tonumber(cfg.max) or 0)>0 then ids[#ids+1]=it.id end
    end
    if #ids==0 then LL.itemNote(AKZ_L"No vigilas ningún objeto: pulsa Editar y marca alguno.");return end
    local keys,err=makeKeys(ids)
    if not keys then LL.itemNote(tostring(err));return end
    local sweep={ids=ids,sentAt=GetTime()}
    LL.priceSweep=sweep
    local ok,sendErr=pcall(C_AuctionHouse.SearchForItemKeys,keys,{})
    if not ok then LL.priceSweep=nil;LL.itemNote(AKZ_L"No se pudo consultar: "..tostring(sendErr));return end
    LL.itemNote(AKZ_L"Consultando precios de "..#ids..AKZ_L" objetos...")
    C_Timer.After(8,function()
        if LL.priceSweep==sweep then
            LL.priceSweep=nil
            LL.itemNote(AKZ_L"La subasta no respondió a tiempo. Prueba otra vez en unos segundos.")
        end
    end)
end
function LL.onPriceSweep()
    local sweep=LL.priceSweep
    if not sweep then return end
    local ok,rows=pcall(C_AuctionHouse.GetBrowseResults)
    if not ok or type(rows)~="table" then return end
    local want,seen={},{}
    for _,id in ipairs(sweep.ids) do want[id]=true end
    for _,row in ipairs(rows) do
        local id=row and row.itemKey and row.itemKey.itemID
        local price=tonumber(row and row.minPrice) or 0
        local qty=tonumber(row and row.totalQuantity) or 0
        if id and want[id] and price>0 and not seen[id] then
            seen[id]=true
            liveBrowseMinimum[id]={price=price,qty=qty,detail=true,at=GetTime()}
            LL.noteLive(id,price);LL.observePrice(id,price,"consulta");LL.samplePrice(id,price)
        end
    end
    local found=0
    for _,id in ipairs(sweep.ids) do if seen[id] then found=found+1 end end
    LL.priceSweep=nil
    LL.itemNote(AKZ_L"Precios actualizados: "..found..AKZ_L" de "..#sweep.ids..AKZ_L" objetos"..(found<#sweep.ids and AKZ_L" (el resto no tiene ofertas ahora)." or "."))
end
LL.priceFrame=CreateFrame("Frame")
LL.priceFrame:RegisterEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
LL.priceFrame:SetScript("OnEvent",function() LL.onPriceSweep() end)

-- 1.0.5 one price per object, shared by every profile. Changing it anywhere
-- changes it everywhere (current list, catalog and all saved profiles).
function LL.setProfilePrices(id,value)
    for _,row in ipairs(AKZ_PROFILES.List(preferences)) do
        for _,t in ipairs(type(row.profile.targets)=="table" and row.profile.targets or {}) do
            if t.id==id then t.max=value end
        end
    end
end
-- Once: profiles saved before 1.0.5 may hold different prices for the same
-- object. The object's price becomes the last one you typed (catalog), else
-- the current list's, else the first profile's; all profiles are aligned.

-- 1.0.6 SNIPER column. Uses only prices the addon already receives (every
-- continuous-quote answer, every purchase, "Consultar precios"): no extra AH
-- messages. Each object keeps a running "normal" price; a price that suddenly
-- comes in N% (default 20) below it marks the row with the hunter's mark, also
-- when it is above your maximum, so you can see snipe-worthy drops you miss.
LL.alerts={}
function LL.alertPct() return tonumber(preferences.alertDropPct) or 20 end
function LL.observePrice(id,price,source)
    id,price=tonumber(id),tonumber(price)
    if not id or not price or price<=0 then return end
    local s=LL.alerts[id]
    if not s then s={n=0,streak=0,history={}};LL.alerts[id]=s end
    -- 1.0.32 the SNIPER mark uses the same normal price as the list
    local base=LL.reference and LL.reference(id) or (s.n>=2 and s.ref)
    if base and base>0 then
        local drop=(base-price)/base
        if drop*100>=LL.alertPct() then
            s.streak=s.streak+1
            local cfg=targetSettings[id]
            local a={price=price,ref=base,pct=math.floor(drop*100+.5),at=GetTime(),clock=date("%H:%M"),
                max=cfg and tonumber(cfg.max) or 0,source=source}
            if not (s.last and s.last.price==price and GetTime()-s.last.at<30) then
                table.insert(s.history,1,a);while #s.history>5 do table.remove(s.history) end
            end
            s.last=a
            -- the same low level many times in a row means the market moved
            if s.streak>=6 then s.ref=price;s.streak=0 end
            return
        end
    end
    s.streak=0
    s.ref=s.ref and (s.ref*.75+price*.25) or price
    s.n=s.n+1
    if source~="compra" then LL.noteNormalPrice(id,price) end
end
function LL.alertView()
    local now=GetTime()
    local out={}
    for id,s in pairs(LL.alerts) do
        local a=s.last
        if a and now-a.at<3600 then
            local mins=math.floor((now-a.at)/60)
            local lines={AKZ_L"Posible snipe: -"..a.pct.."%"}
            for _,h in ipairs(s.history) do
                local tag=h.max>0 and (h.price<=h.max and AKZ_L"dentro de tu máximo" or AKZ_L"por encima de tu máximo ("..AKZ_UI.CoinMoney(h.max)..")") or ""
                lines[#lines+1]=h.clock.."  "..AKZ_UI.CoinMoney(h.price)..AKZ_L"  (normal ~"..AKZ_UI.CoinMoney(math.floor(h.ref+.5))..", -"..h.pct.."%)  "..tag
            end
            lines[#lines+1]=(mins<1 and AKZ_L"Hace menos de 1 min" or string.format(AKZ_L"Hace %s min",mins))..AKZ_L" · visto en "..tostring(a.source)
            out[id]={pct=a.pct,fresh=now-a.at<300,lines=lines}
        end
    end
    return out
end
-- 1.0.7 drop buy: price ceiling for a sudden drop (normal price minus N%),
-- only once the object's normal price rests on at least 3 readings.
-- 1.0.24 one base for drops, labels and chat: the higher of the normal price
-- (the one shown in the list) and the live smoothed price. The % is rounded
-- like the label: what the list calls "-20 %" is bought with a 20 % setting.
-- 1.0.32 the base is exactly the normal price shown in PRECIO ACTUAL
function LL.dropBase(id)
    local ref=LL.reference(id)
    return ref
end
function LL.dropCeiling(id)
    if preferences.dropBuy==false then return nil end
    local base=LL.dropBase(id)
    if not base then return nil end
    -- 1.0.32 a drop is exactly what you see: N % (your setting) under the
    -- normal price of the list. That price already follows the last 10
    -- minutes, so there is no second hidden brake. Needs recent readings,
    -- and never above break-even (normal x 0.95) whatever the setting.
    local c=math.floor(base*(1-(LL.alertPct()-.5)/100))
    c=math.min(c,math.floor(base*(1-LL.AH_CUT)))
    return c
end
-- usual price of the last 10 readings of the last 10 min (bargains left out)

function LL.setDropBuy(on)
    preferences.dropBuy=on and true or false
    local w=_G.akzSNIPERDropBuyToggle
    if w and w.SetChecked then w:SetChecked(preferences.dropBuy) end
    say(on and AKZ_L"Comprar bajadas bruscas: ACTIVADO. Se aplica al iniciar con F11."
        or AKZ_L"Comprar bajadas bruscas: DESACTIVADO (solo se marca la columna SNIPER). Se aplica al iniciar con F11.")
end

-- 1.0.11 Opciones window: buy switches, drop-buy % field and sounds.
-- Built here (not in the dashboard constructor) to stay clear of Lua 5.1
-- upvalue limits. Switches and the % save at once.
function LL.optionCheck(w,name,y,text,onClick)
    local cb=CreateFrame("CheckButton",name,w,"UICheckButtonTemplate")
    cb:SetPoint("TOPLEFT",31,y);cb:SetSize(24,24)
    local label=w:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    label:SetPoint("LEFT",cb,"RIGHT",7,0);label:SetJustifyH("LEFT");label:SetText(text)
    AKZ_UI.Type(label,12)
    cb:SetScript("OnClick",function(self) onClick(self:GetChecked() and true or false) end)
    return cb,label
end
function LL.optionTest(w,y,onClick)
    local b=AKZ_UI.CreateButton(nil,w,"UIPanelButtonTemplate")
    b:SetSize(86,24);b:SetPoint("TOPRIGHT",-36,y);b:SetText(AKZ_L"Probar")
    b:SetScript("OnClick",onClick);AKZ_UI.SkinButton(b)
    return b
end
function LL.commitDropPct(quiet)
    local box=_G.akzSNIPERDropPctBox
    if not box then return end
    local n=tonumber(box:GetText())
    if n and n>=5 and n<=90 and n==math.floor(n) then
        if n~=LL.alertPct() then
            preferences.alertDropPct=n
            if not quiet then say(AKZ_L"Bajada brusca = "..n..AKZ_L"% o más bajo el precio normal.") end
        end
    else
        if not quiet then say(AKZ_L"El % de bajada brusca va de 5 a 90.") end
    end
    box:SetText(tostring(LL.alertPct()))
end
-- 1.0.25 Opciones in three tabs: Compra / Precios y bajadas / Sonidos
function LL.buildOptions(w,help,buyChecks,apply,reset)
    local muted=AKZ_UI.Colors.muted
    local pages={compra={},precios={},sonidos={}}
    local function on(page,...) for _,x in ipairs({...}) do if x then pages[page][#pages[page]+1]=x end end end
    -- tabs
    w._akzTabs={}
    for i,t in ipairs({{"compra",AKZ_L"Compra"},{"precios",AKZ_L"Precios y bajadas"},{"sonidos",AKZ_L"Sonido, icono, idioma"}}) do
        local b=AKZ_UI.CreateButton("akzSNIPEROptionsTab"..i,w,"UIPanelButtonTemplate")
        b:SetSize(170,26);b:SetPoint("TOPLEFT",30+(i-1)*178,-60);b:SetText(t[2]);AKZ_UI.SkinButton(b)
        b:SetScript("OnClick",function() LL.optionsTab(w,t[1]) end)
        b._akzLabel=t[2];w._akzTabs[t[1]]=b
    end
    local line=w:CreateTexture(nil,"BORDER");line:SetPoint("TOPLEFT",30,-90);line:SetSize(665,1);line:SetColorTexture(.18,.26,.31,.9)
    -- COMPRA: the four fields, the three buy switches, lots, help, Guardar
    for i=1,4 do on("compra",w._sahLabels[i]) end
    local f=w._fields
    on("compra",f[1],f[2],f[3],f[5],apply,reset,help)
    for _,x in ipairs(buyChecks or {}) do on("compra",x) end
    local rLabel=w:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    rLabel:SetPoint("TOPLEFT",37,-384);rLabel:SetText(AKZ_L"Lotes al ganar: x1, luego x");AKZ_UI.Type(rLabel,12)
    local first=LL.optionNumber(w,"akzSNIPERRampFirstBox",3,function(n) if n>=2 and n<=200 then preferences.rampFirst=n end;return LL.rampFirst() end)
    first:SetPoint("LEFT",rLabel,"RIGHT",6,0);w._rampFirst=first
    local rMid=w:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    rMid:SetPoint("LEFT",first,"RIGHT",8,0);rMid:SetText(AKZ_L"y cada lote siguiente x");AKZ_UI.Type(rMid,12)
    local factor=LL.optionNumber(w,"akzSNIPERRampFactorBox",1,function(n) if n>=1 and n<=4 then preferences.rampFactor=n end;return LL.rampFactor() end)
    factor:SetPoint("LEFT",rMid,"RIGHT",6,0);w._rampFactor=factor
    local rTail=w:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    rTail:SetPoint("LEFT",factor,"RIGHT",8,0);rTail:SetJustifyH("LEFT");AKZ_UI.Type(rTail,11,muted)
    w._rampTail=rTail
    on("compra",rLabel,first,rMid,factor,rTail)
    w._rampHalve,w._rampHalveLabel=LL.optionCheck(w,"akzSNIPERRampHalveToggle",-412,AKZ_L"Si el lote sale caro, probar la mitad hasta",
        function(v) preferences.rampHalve=v;local e=LL.engine2;if e and e.config then e.config.rampHalve=v end;LL.rampPreview(w) end)
    local halves=LL.optionNumber(w,"akzSNIPERRampHalvesBox",1,function(n) if n>=1 and n<=6 then preferences.rampHalves=n end;return LL.rampHalves() end)
    halves:SetPoint("LEFT",w._rampHalveLabel,"RIGHT",6,0);w._rampHalves=halves
    local hTail=w:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    hTail:SetPoint("LEFT",halves,"RIGHT",8,0);hTail:SetJustifyH("LEFT");AKZ_UI.Type(hTail,11,muted)
    w._rampHalvesTail=hTail
    on("compra",w._rampHalve,w._rampHalveLabel,halves,hTail)
    local cLabel=w:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    cLabel:SetPoint("TOPLEFT",37,-446);cLabel:SetText(AKZ_L"Gasto máximo por objeto en cada sesión:");AKZ_UI.Type(cLabel,12)
    local capBox=AKZ_UI.FieldBox(w,"akzSNIPERItemCapBox",90,(w:GetFrameLevel() or 1)+5)
    capBox:SetPoint("LEFT",cLabel,"RIGHT",8,0);capBox:SetMaxLetters(10)
    if capBox.SetTextInsets then capBox:SetTextInsets(10,8,0,0) end
    capBox._akzOnCommit=function(self,cancel)
        local t=(self:GetText() or ""):gsub("%s","")
        if not cancel then
            if t=="0" or t=="" then preferences.itemCap=0
            else local v=AKZ_UI.ParseMoney(t,10000000);if v and v>0 then preferences.itemCap=v end end
        end
        self:SetText(LL.itemCap()>0 and AKZ_UI.ShortMoney(LL.itemCap()) or "0")
    end
    w._itemCap=capBox
    local cTail=w:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    cTail:SetPoint("LEFT",capBox,"RIGHT",8,0);cTail:SetText(AKZ_L"(0 = sin límite; se reinicia con cada /reload)");AKZ_UI.Type(cTail,11,muted)
    on("compra",cLabel,capBox,cTail)
    help:ClearAllPoints();help:SetPoint("TOPLEFT",36,-480)
    help:SetText(AKZ_L"Vía rápida: una unidad; desmárcala para lotes con el máximo configurado.  Una pulsación: confirma al recibir un precio válido.\nCompetitivo: busca al ritmo que permite la subasta.  Lotes: se paran en las unidades y el gasto máximos.\nGuardar aplica los campos de arriba; el resto se guarda al momento. F11 inicia / para.")
    -- PRECIOS Y BAJADAS
    w._dropBuy,w._dropBuyLabel=LL.optionCheck(w,"akzSNIPERDropBuyToggle",-112,AKZ_L"Comprar bajadas bruscas de",
        function(v) LL.setDropBuy(v) end)
    local pct=AKZ_UI.FieldBox(w,"akzSNIPERDropPctBox",54,(w:GetFrameLevel() or 1)+5)
    pct:SetPoint("LEFT",w._dropBuyLabel,"RIGHT",8,0);pct:SetMaxLetters(2)
    if pct.SetNumeric then pct:SetNumeric(true) end
    if pct.SetTextInsets then pct:SetTextInsets(10,8,0,0) end
    pct._akzOnCommit=function(self,cancel) if cancel then self:SetText(tostring(LL.alertPct())) else LL.commitDropPct(false) end end
    w._dropPct=pct
    local tail=w:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    tail:SetPoint("LEFT",pct,"RIGHT",8,0);tail:SetJustifyH("LEFT")
    tail:SetText(AKZ_L"% o más bajo el precio normal, aunque supere el máximo");AKZ_UI.Type(tail,12)
    local mLabel=w:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    mLabel:SetPoint("TOPLEFT",37,-160);mLabel:SetText(AKZ_L"Máximo sugerido / automático: precio normal - 5 % - margen de");AKZ_UI.Type(mLabel,12)
    local margin=AKZ_UI.FieldBox(w,"akzSNIPERMarginBox",54,(w:GetFrameLevel() or 1)+5)
    margin:SetPoint("LEFT",mLabel,"RIGHT",8,0);margin:SetMaxLetters(2)
    if margin.SetNumeric then margin:SetNumeric(true) end
    if margin.SetTextInsets then margin:SetTextInsets(10,8,0,0) end
    margin._akzOnCommit=function(self,cancel)
        local n=tonumber(self:GetText())
        if not cancel and n and n>=0 and n<=60 then preferences.suggestMargin=math.floor(n);if updateCandidateDashboard then updateCandidateDashboard() end end
        self:SetText(tostring(LL.suggestMargin()))
    end
    w._margin=margin
    local mPct=w:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    mPct:SetPoint("LEFT",margin,"RIGHT",6,0);mPct:SetText("%");AKZ_UI.Type(mPct,12)
    local info=w:CreateFontString(nil,"OVERLAY","GameFontDisableSmall")
    info:SetPoint("TOPLEFT",37,-206);info:SetWidth(650);info:SetJustifyH("LEFT");AKZ_UI.Type(info,11,muted)
    info:SetText(AKZ_L"Precio actual: el menor entre el de los últimos 2 minutos y el de la última hora (sin gangas). Baja\nrápido y sube despacio; todo se calcula con él: máximo automático, bajadas, % y ganancia.\n\nBajadas bruscas: compran por encima de cualquier máximo cuando el precio cae el % indicado bajo el precio\nactual (nunca por encima de precio actual x 0,95). Todo se guarda al momento.")
    on("precios",w._dropBuy,w._dropBuyLabel,pct,tail,mLabel,margin,mPct,info)
    -- SONIDOS
    w._startSound,w._startSoundLabel=LL.optionCheck(w,"akzSNIPERStartSoundToggle",-112,AKZ_L"Al iniciar con F11: Sigilo del pícaro",
        function(v) preferences.startSound=v;if v then LL.playStartSound() end end)
    local t1=LL.optionTest(w,-112,function() local was=preferences.startSound;preferences.startSound=true;LL.playStartSound();preferences.startSound=was end)
    w._buySound,w._buySoundLabel=LL.optionCheck(w,"akzSNIPERBuySoundToggle",-148,AKZ_L"Al comprar: Backstab (con la ventana abierta)",
        function(v) preferences.buySound=v;if v then LL.playBuySound(nil,true) end end)
    local test=LL.optionTest(w,-148,function() LL.playBuySound(nil,true) end)
    local vol=AKZ_UI.FieldBox(w,"akzSNIPERBuyVolumeBox",54,(w:GetFrameLevel() or 1)+5)
    vol:SetPoint("RIGHT",test,"LEFT",-30,0);vol:SetMaxLetters(3)
    if vol.SetNumeric then vol:SetNumeric(true) end
    if vol.SetTextInsets then vol:SetTextInsets(10,8,0,0) end
    vol._akzOnCommit=function(self,cancel)
        local n=tonumber(self:GetText())
        if not cancel and n and n>=5 and n<=100 then preferences.buySoundVolume=math.floor(n) end
        self:SetText(tostring(LL.buyVolume()))
    end
    w._buyVolume=vol
    local volLabel=w:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    volLabel:SetPoint("RIGHT",vol,"LEFT",-8,0);volLabel:SetText(AKZ_L"Volumen");AKZ_UI.Type(volLabel,12,muted)
    local volPct=w:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    volPct:SetPoint("LEFT",vol,"RIGHT",6,0);volPct:SetText("%");AKZ_UI.Type(volPct,12,muted)
    -- 3.0.0 the minimap icon
    w._minimap,w._minimapLabel=LL.optionCheck(w,"akzSNIPERMinimapToggle",-184,AKZ_L"Mostrar el icono en el minimapa",
        function(v) if AKZ_MINIMAP then AKZ_MINIMAP.SetShown(v) end end)
    -- 3.0.0 language: automatic (the game's), Spanish or English; applies on /reload
    local langLabel=w:CreateFontString(nil,"OVERLAY","GameFontHighlightSmall")
    langLabel:SetPoint("TOPLEFT",37,-226);langLabel:SetWidth(520);langLabel:SetJustifyH("LEFT");AKZ_UI.Type(langLabel,12)
    local lang=AKZ_UI.CreateButton("akzSNIPERLanguageButton",w,"UIPanelButtonTemplate")
    lang:SetSize(120,24);lang:SetPoint("TOPRIGHT",-36,-220);lang:SetText(AKZ_L"Cambiar");AKZ_UI.SkinButton(lang)
    lang:SetScript("OnClick",function()
        local nxt={auto="es",es="en",en="auto"}
        local cur=preferences.language or "auto"
        local pick=nxt[cur] or "auto"
        preferences.language=pick~="auto" and pick or nil
        w._langChanged=true
        LL.refreshOptions(w)
    end)
    w._langLabel,w._lang=langLabel,lang
    on("sonidos",w._startSound,w._startSoundLabel,t1,w._buySound,w._buySoundLabel,test,vol,volLabel,volPct,w._minimap,w._minimapLabel,langLabel,lang)
    w._akzPages=pages
    LL.optionsTab(w,w._akzTab or "compra")
end
function LL.optionsTab(w,key)
    if not w._akzPages or not w._akzPages[key] then key="compra" end
    w._akzTab=key
    for page,list in pairs(w._akzPages) do
        for _,x in ipairs(list) do if page==key then x:Show() else x:Hide() end end
    end
    for k,b in pairs(w._akzTabs or {}) do
        b:SetText(k==key and ("|cfffff468"..b._akzLabel.."|r") or b._akzLabel)
    end
end
function LL.refreshOptions(w)
    if w._langLabel then
        local names={auto=AKZ_L"automático (el del juego)",es="Español",en="English"}
        w._langLabel:SetText(AKZ_L"Idioma: "..(names[preferences.language or "auto"] or names.auto)
            ..(w._langChanged and AKZ_L"  ·  haz /reload para aplicarlo" or ""))
    end
    if w._dropBuy then w._dropBuy:SetChecked(preferences.dropBuy~=false) end
    if w._dropPct and not w._dropPct:HasFocus() then w._dropPct:SetText(tostring(LL.alertPct())) end
    if w._startSound then w._startSound:SetChecked(preferences.startSound~=false) end
    if w._buySound then w._buySound:SetChecked(preferences.buySound~=false) end
    if w._margin and not w._margin:HasFocus() then w._margin:SetText(tostring(LL.suggestMargin())) end
    if w._rampFirst and not w._rampFirst:HasFocus() then w._rampFirst:SetText(tostring(LL.rampFirst())) end
    if w._rampHalve then w._rampHalve:SetChecked(preferences.rampHalve~=false) end
    if w._rampHalves and not w._rampHalves:HasFocus() then w._rampHalves:SetText(tostring(LL.rampHalves())) end
    if w._itemCap and not w._itemCap:HasFocus() then w._itemCap:SetText(LL.itemCap()>0 and AKZ_UI.ShortMoney(LL.itemCap()) or "0") end
    if w._rampFactor and not w._rampFactor:HasFocus() then w._rampFactor:SetText(tostring(LL.rampFactor())) end
    LL.rampPreview(w)
    if w._buyVolume and not w._buyVolume:HasFocus() then w._buyVolume:SetText(tostring(LL.buyVolume())) end
    if w._minimap and AKZ_MINIMAP then w._minimap:SetChecked(AKZ_MINIMAP.IsShown()) end
end

-- 1.0.13 (a) estimated profit after the 5 % auction-house cut
LL.AH_CUT=0.05
function LL.netValue(gross) return (tonumber(gross) or 0)*(1-LL.AH_CUT) end

-- 1.0.13 (b) suggested maximum per object for Editar:
-- normal price x 0.95 (AH cut) x (1 - margin). The normal price is a smoothed
-- price seen in quotes / price checks (never your own purchases), saved.
function LL.suggestMargin()
    local m=tonumber(preferences.suggestMargin) or 15
    return math.max(0,math.min(60,math.floor(m)))
end
function LL.noteNormalPrice(id,price)
    id,price=tonumber(id),tonumber(price)
    if not id or not price or price<=0 then return end
    if type(preferences.normalPrices)~="table" then preferences.normalPrices={} end
    local r=preferences.normalPrices[id]
    if type(r)~="table" then r={};preferences.normalPrices[id]=r end
    r.p=r.p and math.floor(r.p*.8+price*.2+.5) or math.floor(price+.5)
    r.n=(r.n or 0)+1
    r.at=type(time)=="function" and time() or 0
end
function LL.normalPrice(id)
    local r=type(preferences.normalPrices)=="table" and preferences.normalPrices[id]
    if type(r)=="table" and tonumber(r.p) and r.p>0 then return r.p,r.n or 0 end
    local now=LL.currentPrice(id)
    if now then return now,0 end
end
-- 1.0.14 statistics. The market's lowest price is sampled at most once a
-- minute per object from single-unit quotes (bought or not) and price checks:
-- the quote rhythm does not depend on the price, so the sample is fair. Kept
-- 7 days (300 readings per object). From the last 48 h (or all, if few):
--   median (P50) = price you can normally sell at
--   P20          = a bad moment (only 1 in 5 readings was lower)
-- Suggested max = the lower of
--   P50 x 0.95 x (1 - margin)   -> your margin when you sell at the usual price
--   P20 x 0.95                  -> no loss even if you must sell in a bad moment
-- With fewer than 20 readings it falls back to the smoothed price with an
-- extra 10 % safety for the uncertainty ("pocos datos").
LL.SAMPLE_GAP=20;LL.SAMPLE_KEEP=900;LL.SAMPLE_MIN=20
-- 1.0.18 normal price, rethought with real traces. The lowest price of these
-- objects jumps between two levels: the usual price, and moments with cheap
-- listings (the snipes). Those cheap moments are not a price you can sell at
-- (they get bought) and must not pull the max down. So:
--   * readings are weighted by age (half-life 2 h) plus a shared memory worth
--     10 readings: recent prices rule, old ones fade, one odd reading can't
--     move it, ~20 new readings (5 min) outweigh yesterday's prices;
--   * "bargains" (more than 15 % under the upper quartile) are left out;
--   * normal price = weighted median of what is left;
--   * suggested max = normal x 0.95 (AH cut) x (1 - margin);
--   * until there are ~20 recent readings: a reading every 15 s and 10 %
--     extra safety. Readings are taken at a steady pace otherwise (fair sample).
LL.SAMPLE_FAST=15;LL.HALF_LIFE=7200;LL.BARGAIN=.85;LL.PRIOR=10
local function wquantile(list,q)
    -- list: {price,weight}, sorted by price
    local total=0
    for _,e in ipairs(list) do total=total+e[2] end
    if total<=0 then return nil end
    local acc=0
    for _,e in ipairs(list) do acc=acc+e[2];if acc>=q*total then return e[1] end end
    return list[#list][1]
end
function LL.priceStats(id)
    local log=type(preferences.priceLog)=="table" and preferences.priceLog[id]
    if type(log)~="table" or #log==0 then return nil end
    local now=type(time)=="function" and time() or 0
    local list,fresh={},0
    for _,e in ipairs(log) do
        local t,p=tonumber(e[1]) or 0,tonumber(e[2])
        local age=math.max(0,now-t)
        if p and age<=48*3600 then
            local w=0.5^(age/LL.HALF_LIFE)
            fresh=fresh+w
            list[#list+1]={p,w}
        end
    end
    -- all the readings of the last 48 h also share a fixed weight of 10 fresh
    -- readings: a memory of the usual price, so a few odd readings can never
    -- move it on their own, and ~20 new ones (5 min) outweigh old prices
    for _,e in ipairs(list) do e[2]=e[2]+LL.PRIOR/#list end
    if #list==0 then return nil end
    table.sort(list,function(x,y) return x[1]<y[1] end)
    local p75=wquantile(list,.75)
    local kept,cheap,all={},0,0
    for _,e in ipairs(list) do
        all=all+e[2]
        if e[1]>=p75*LL.BARGAIN then kept[#kept+1]=e else cheap=cheap+e[2] end
    end
    local normal=wquantile(kept,.5)
    -- neff = recent readings (a reading now counts 1, one 2 h old 0.5...)
    return {n=#list,neff=fresh,p50=normal,p75=p75,cheapShare=all>0 and cheap/all or 0}
end
function LL.samplePrice(id,price)
    id,price=tonumber(id),tonumber(price)
    if not id or not price or price<=0 or price~=math.floor(price) then return end
    if type(preferences.priceLog)~="table" then preferences.priceLog={} end
    local log=preferences.priceLog[id]
    if type(log)~="table" then log={};preferences.priceLog[id]=log end
    local now=type(time)=="function" and time() or 0
    local last=log[#log]
    if last and now-(tonumber(last[1]) or 0)<LL.SAMPLE_GAP then return end
    log[#log+1]={now,price}
    LL.hourCache[id]=nil
    while #log>LL.SAMPLE_KEEP or (log[1] and now-(tonumber(log[1][1]) or 0)>7*86400) do table.remove(log,1) end
    -- 1.0.34 the 5-minute "settled level" is no longer used (price = last 2 min)
    if preferences.autoMax then LL.refreshAutoMax(id) end
end
-- 1.0.19/1.0.20 reference price = the level the price settles at. Every 5
-- minutes the readings of those 5 minutes are checked (bargains left out):
--   change up to 3 %   -> same level, nothing to do
--   change 3-10 %      -> taken at once if the window was steady (+-5 %)
--   change over 10 %   -> must show up in two checks in a row (10 min): a
--                         lingering cheap listing or a short spike can't move
--                         it; the less extreme of the two levels is taken
LL.REF_WINDOW=300;LL.REF_BAND=.05;LL.REF_SAME=.03;LL.REF_BIG=.10
-- the long-run estimate (1.0.18): used until there is a reference
function LL.longNormal(id)
    local st=LL.priceStats(id)
    return st and st.p50,st
end
-- 1.0.29 SAFETY (28-11: Wool bought at 2s49 with a normal price of 3s13 left
-- over from the day before). A normal price is trusted only if it was
-- confirmed in the last 2 hours. Otherwise the price of the last 10 minutes
-- is used (the lower of both); with no recent readings there is no normal
-- price, so nothing is bought above your typed max until there are some.
LL.REF_FRESH=2*3600
-- 1.0.34 live quotes of the last 2 minutes (memory only, every quote counts)
LL.LIVE_WINDOW=120;LL.LIVE_MIN=3
LL.live={}
function LL.noteLive(id,price)
    id,price=tonumber(id),tonumber(price)
    if not id or not price or price<=0 or price~=math.floor(price) then return end
    local now=type(time)=="function" and time() or 0
    local b=LL.live[id];if not b then b={};LL.live[id]=b end
    b[#b+1]={now,price}
    while b[1] and (now-b[1][1]>LL.LIVE_WINDOW or #b>600) do table.remove(b,1) end
    -- the automatic max follows every quote (not only the saved readings)
    if preferences.autoMax then LL.refreshAutoMax(id) end
end
function LL.liveLevel(id)
    local b=LL.live[tonumber(id)]
    if not b then return nil end
    local now=type(time)=="function" and time() or 0
    local v={}
    for _,e in ipairs(b) do if now-e[1]<=LL.LIVE_WINDOW and now>=e[1] then v[#v+1]=e[2] end end
    if #v<LL.LIVE_MIN then return nil,#v end
    table.sort(v)
    local p75=v[math.max(1,math.ceil(#v*.75))]
    local kept={}
    for _,p in ipairs(v) do if p>=p75*LL.BARGAIN then kept[#kept+1]=p end end
    return kept[math.ceil(#kept/2)],#v
end
-- 1.0.37 usual price of the LAST HOUR (saved readings, one per 20 s; bargains
-- left out, needs 6). Cached 10 s: it only changes with a new reading.
LL.HOUR_WINDOW=3600;LL.HOUR_MIN=6
LL.hourCache={}
function LL.hourLevel(id)
    id=tonumber(id)
    local now=type(time)=="function" and time() or 0
    local c=LL.hourCache[id]
    if c and now>=c.t and now-c.t<10 then return c.v end
    local log=type(preferences.priceLog)=="table" and preferences.priceLog[id]
    local v={}
    if type(log)=="table" then
        for k=#log,1,-1 do
            local e=log[k];local t=tonumber(e[1])
            if not t or now-t>LL.HOUR_WINDOW then break end
            if t<=now and tonumber(e[2]) then v[#v+1]=tonumber(e[2]) end
        end
    end
    local out
    if #v>=LL.HOUR_MIN then
        table.sort(v)
        local p75=v[math.max(1,math.ceil(#v*.75))]
        local kept={}
        for _,p in ipairs(v) do if p>=p75*LL.BARGAIN then kept[#kept+1]=p end end
        out=kept[math.ceil(#kept/2)]
    end
    LL.hourCache[id]={t=now,v=out}
    return out
end
function LL.reference(id)
    -- 1.0.34 the price of the LAST 2 MINUTES (median of every quote, bargains
    -- left out, needs 3 quotes).
    -- 1.0.37 FALLS FAST, RISES SLOWLY: the lower of the last 2 minutes and the
    -- last hour. A drop is followed within 2 minutes; a short peak (prices
    -- jump 10-13 % back and forth every few minutes) does not lift the max,
    -- only a rise that lasts and moves the hour's price too.
    local live,n=LL.liveLevel(id)
    if not live then return nil,nil,nil end
    local out,src=live,"2min"
    local hour=LL.hourLevel(id)
    if hour and hour<out then out,src=hour,"hora" end
    -- 1.0.30 anti-pump: never more than 15 % above the price of the last hours
    -- (someone who buys the cheap stock and relists high can't lift your max)
    local long,st=LL.longNormal(id)
    if long and st and st.n>=20 and out>long*1.15 then out=math.floor(long*1.15);src="limitado" end
    return out,src,{n=n,now=live,hour=hour}
end
function LL.suggestedMax(id)
    local m=LL.suggestMargin()/100
    local normal,src,r=LL.reference(id)
    if not normal then return nil end
    -- 1.0.32 the normal price already includes the last 10 minutes
    local v=math.floor(normal*(1-LL.AH_CUT)*(1-m))
    if v<1 then return nil end
    return v,math.floor(normal+.5),0,{stats=true,src=src,why=r and r.why,up=r and r.pend,at=r and r.at}
end
-- 1.0.19 what happened last with each object (ESTADO column)
LL.lastAction={}
function LL.noteAction(id,kind,text)
    id=tonumber(id);if not id then return end
    local now=GetTime()
    local prev=LL.lastAction[id]
    -- a purchase / lost race / missed drop stays visible 60 s over plain "seen"
    if kind=="seen" and prev and prev.kind~="seen" and now-prev.at<60 then return end
    LL.lastAction[id]={kind=kind,text=text,at=now}
end
function LL.dropPctOf(id,price)
    local base=LL.dropBase(id)
    if base and base>0 and price and price<base then return math.floor((1-price/base)*100+.5) end
end
-- ESTADO for a price that was not bought. 1.0.32: the limits shown are the
-- ones the engine really used for that quote (info from the engine), named:
-- MÁX = your max, BAJADA = the drop limit. Lots get their own line.
function LL.noteSeen(id,price,info,qty)
    local short=AKZ_UI.ShortMoney
    info=type(info)=="table" and info or {}
    if info.lot then
        local q=tonumber(qty) or 0
        local total,want=tonumber(info.total),tonumber(info.expected)
        local avg=(total and q>0) and math.floor(total/q+.5) or tonumber(price) or 0
        local text=AKZ_L"LOTE x"..q.."  "..short(avg)..AKZ_L" de media"
        if want and q>0 then text=text.." > "..short(math.floor(want/q+.5))..AKZ_L"  (quedan pocas baratas)" end
        LL.noteAction(id,"seen",text)
        return
    end
    local max,dc
    if info.max~=nil then max,dc=tonumber(info.max) or 0,tonumber(info.drop)
    else max=tonumber((LL.effectiveMax(id))) or 0;dc=LL.dropCeiling(id) end
    local top,label=max,AKZ_L"MÁX"
    if dc and dc>max then top,label=dc,AKZ_L"BAJADA" end
    local pct=LL.dropPctOf(id,price)
    if pct and pct>=10 then
        local why=""
        if pct>=LL.alertPct() and preferences.dropBuy~=false and not dc then why=AKZ_L"  (sin lecturas recientes)" end
        LL.noteAction(id,"miss","-"..pct.."%  "..short(price).." > "..label.." "..short(top)..why)
    else
        LL.noteAction(id,"seen",AKZ_L"VISTO "..short(price).."  ·  "..label.." "..short(top))
    end
end
function LL.noteMark(q,status)
    if not q or status~="SERVER FAILED" then return end
    LL.noteAction(q.id,"lost",AKZ_L"CARRERA PERDIDA ("..AKZ_UI.ShortMoney(tonumber(q.unit) or 0)..")")
end
-- 1.0.36 ESTADO after a buy uses the SAME numbers as the list: GAN. is the
-- profit selling at PRECIO ACTUAL after the 5 % cut, exactly like the
-- MÍN. GANANCIA column; BAJADA = bought above your max as a sudden drop.
function LL.noteWin(q)
    local unit=tonumber(q.unit) or 0
    local max=tonumber((LL.effectiveMax(q.id))) or 0
    local normal=tonumber((LL.reference(q.id)))
    local text=(unit>max and AKZ_L"BAJADA" or AKZ_L"COMPRADO").." x"..(tonumber(q.quantity) or 1).." A "..AKZ_UI.ShortMoney(unit)
    if normal and normal>0 and unit>0 then
        local net=normal*(1-LL.AH_CUT)
        text=text..AKZ_L"  ·  GAN. "..math.floor((net-unit)/net*100+.5).."%"
    end
    LL.noteAction(q.id,"buy",text)
end
function LL.actionView()
    local out={}
    local now=GetTime()
    for id,a in pairs(LL.lastAction) do if now-a.at<300 then out[id]=a end end
    return out
end
function LL.normalView()
    local out={}
    for _,it in ipairs(ITEMS) do
        local p,src,r=LL.reference(it.id)
        if p then out[it.id]={p=math.floor(p+.5),src=src,now=r and r.now} end
    end
    return out
end
function LL.suggestions()
    local out={}
    for _,it in ipairs(ITEMS) do
        local v,normal,n,info=LL.suggestedMax(it.id)
        if v then out[it.id]={max=v,normal=normal,n=n,stats=info and info.stats,src=info and info.src,up=info and info.up} end
    end
    return out
end
function LL.useSuggested(i)
    local it=ITEMS[i]
    local v=it and LL.suggestedMax(it.id)
    if not v or not dashboardFrame then return end
    local row=dashboardFrame._akzRows and dashboardFrame._akzRows[i]
    if row and row.maxEdit then LL.onDashboardMaxEdit(i,AKZ_UI.ShortMoney(v),row.maxEdit,false) end
    say(itemDisplayName(it.id)..AKZ_L" - máximo: "..coin(v)..AKZ_L" (sugerido con "..LL.suggestMargin()..AKZ_L"% de margen).")
end

-- 1.0.13 (c) real sales. Stock = units bought by akzSNIPER and their cost
-- (average). When you collect an "auction successful" mail, the money
-- received (sale - AH cut) minus the average cost of those units is the real
-- profit. Units sold that akzSNIPER did not buy count as sold without cost.
function LL.stock()
    if type(preferences.stock)~="table" then preferences.stock={} end
    return preferences.stock
end
function LL.addStock(id,units,paid)
    local st=LL.stock()
    local r=st[id];if type(r)~="table" then r={units=0,cost=0};st[id]=r end
    r.units=r.units+units;r.cost=r.cost+paid
end
function LL.itemIdByName(name)
    if type(name)~="string" or name=="" then return nil end
    local seen={}
    local function try(id)
        id=tonumber(id)
        if id and not seen[id] then
            seen[id]=true
            if itemDisplayName(id)==name then return id end
            if type(GetItemInfo)=="function" then local n=GetItemInfo(id);if n==name then return id end end
        end
    end
    for _,l in ipairs(LL.lots()) do local r=try(l.id);if r then return r end end
    for _,it in ipairs(ITEMS) do local r=try(it.id);if r then return r end end
    for id in pairs(LL.catalog()) do local r=try(id);if r then return r end end
    if type(GetItemInfo)=="function" then
        local _,link=GetItemInfo(name)
        local id=link and tonumber(tostring(link):match("item:(%d+)"))
        if id then return id end
    end
end
-- 1.3.0 taking the money of a sale mail: booked once (the mailbox scan of
-- akzSNIPER_Stock.lua normally booked it already when the mail was shown)
function LL.onMailMoney(index)
    if not LL.bookSaleMail or not LL.readSaleMail then return end
    -- the same mail taken twice in a row (money + loot of one click): once
    LL.bookSaleMail(index)
end
-- Units in a sale mail: total / the unit price you posted it at (remembered
-- from your own posts, also TSM's); otherwise total / the usual price (aprox.).
function LL.saleCount(id,bid)
    bid=tonumber(bid) or 0
    if bid<=0 then return 1,"aprox." end
    local posts=id and type(preferences.postings)=="table" and preferences.postings[id]
    if type(posts)=="table" then
        for k=#posts,1,-1 do
            local u=tonumber(posts[k].unit)
            if u and u>0 then
                -- a sale pays exactly units x posted price
                local r=math.floor(bid/u+.5)
                if r>=1 and bid==r*u then return r,"publicado" end
            end
        end
    end
    local p=id and (LL.reference(id) or LL.normalPrice(id))
    if p and p>0 then return math.max(1,math.floor(bid/p+.5)),"aprox." end
    return 1,"aprox."
end
function LL.notePosting(itemLocation,duration,quantity,unitPrice)
    local id
    if C_Item and type(C_Item.GetItemID)=="function" and itemLocation then
        local ok,v=pcall(C_Item.GetItemID,itemLocation);if ok then id=tonumber(v) end
    end
    unitPrice=tonumber(unitPrice)
    if not id or not unitPrice or unitPrice<=0 then return end
    if type(preferences.postings)~="table" then preferences.postings={} end
    local list=preferences.postings[id]
    if type(list)~="table" then list={};preferences.postings[id]=list end
    -- 1.1.0 the deposit you pay to post (given back inside the sale mail)
    local dep=0
    if C_AuctionHouse and type(C_AuctionHouse.CalculateCommodityDeposit)=="function" then
        local ok,v=pcall(C_AuctionHouse.CalculateCommodityDeposit,id,duration,quantity)
        if ok then dep=math.max(0,math.floor(tonumber(v) or 0)) end
    end
    list[#list+1]={unit=unitPrice,qty=tonumber(quantity) or 0,at=type(time)=="function" and time() or 0,dep=dep,ch=LL.charName()}
    while #list>300 do table.remove(list,1) end
    preferences.lastPostAt=type(time)=="function" and time() or 0
    if LL.queryOwned and C_Timer then C_Timer.After(2,LL.queryOwned) end
    -- 2.4.0 only the buyer's posts: the deposit of the akzSNIPER units posted
    -- (as many as are left in its lots) goes to the days of those lots; it
    -- comes back inside the sale mail
    if not (LL.isSniper and LL.isSniper()) then return end
    local qty=tonumber(quantity) or 0
    local s=LL.goldSession(true)
    if s then s.depAll=(tonumber(s.depAll) or 0)+dep;LL.touchSession(s) end
    local mine=math.min(qty,LL.sniperUnits(id))
    if mine<=0 or qty<=0 then return end
    local depMine=dep*mine/qty
    LL.bookPostDeposit(id,mine,depMine)
    local p=LL.postLog();p[#p+1]={at=type(time)=="function" and time() or 0,id=id,qty=mine,fullQty=qty,unit=unitPrice,dep=depMine,ch=LL.charName()}
    while #p>3000 do table.remove(p,1) end
end
function LL.hookPosting()
    if LL.postHooked or not C_AuctionHouse or type(C_AuctionHouse.PostCommodity)~="function" or type(hooksecurefunc)~="function" then return end
    LL.postHooked=true
    hooksecurefunc(C_AuctionHouse,"PostCommodity",function(...) pcall(LL.notePosting,...) end)
end
-- 1.0.16 rebuild of the book: the first sales were booked as 1 unit each.
-- Stock = every purchase in the saved sessions; sales applied in order at
-- average cost; each session's sales summary rebuilt.
function LL.recordSale(id,name,count,revenue,how,bid,deposit,soldAt,approx)
    count=math.max(1,math.floor(tonumber(count) or 1));revenue=tonumber(revenue) or 0
    deposit=math.max(0,tonumber(deposit) or 0)
    -- 2.4.0 only the buyer's sale mails count: the units of a sale of an
    -- object with lots come out of the oldest lots (FIFO) until none are left;
    -- the rest is a sale "sin lote" (not bought with akzSNIPER)
    local gross=(tonumber(bid) or 0)>0 and bid/count or revenue/(1-LL.AH_CUT)/count
    local sniper=LL.isSniper and LL.isSniper()
    local want=(sniper and id) and math.min(count,LL.sniperUnits(id)) or 0
    local fullCount,fullRevenue=count,revenue
    local alloc,known,cogs=LL.allocSale(id,want,revenue*want/count)
    local knownRevenue=revenue*known/count
    local depBack=deposit*known/count
    local profit=math.floor(knownRevenue-cogs+.5)
    if sniper then
        -- the gold of the session (cuadre): every sale mail of the buyer
        local s=LL.goldSession(true)
        if s then s.mailIn=(tonumber(s.mailIn) or 0)+revenue+deposit;LL.touchSession(s) end
    end
    -- each part in the day and the session its units were BOUGHT
    if known>0 then LL.bookSniperParts(id,alloc,"sale",depBack,how) end
    if id and LL.charRec then
        local c=LL.charRec()
        -- 2.0.1 first the units already shown as sold (their gold is now in the mail)
        local sold=tonumber(c.sold[id]) or 0
        local fromSold=math.min(sold,count)
        if fromSold>0 then
            c.sold[id]=sold-fromSold
            local sp=c.soldPrice and tonumber(c.soldPrice[id]) or 0
            c.soldValue=math.max(0,(tonumber(c.soldValue) or 0)-math.floor(fromSold*sp*(1-LL.AH_CUT)+.5))
        end
        local onAH=tonumber(c.ah[id]) or 0
        if onAH>0 and count-fromSold>0 then
            local k=math.min(onAH,count-fromSold)
            c.ah[id]=onAH-k
            local price=c.ahPrice and tonumber(c.ahPrice[id]) or 0
            c.ahValue=math.max(0,(tonumber(c.ahValue) or 0)-math.floor(k*price*(1-LL.AH_CUT)+.5))
        end
    end
    if id and known>0 then
        local b=LL.itemBook(id)
        b.rev=b.rev+knownRevenue;b.sold=b.sold+known;b.cost=b.cost+cogs;b.knownRev=b.knownRev+knownRevenue
        b.depBack=(tonumber(b.depBack) or 0)+depBack
    end
    -- every sale mail of a followed object is kept (also with 0 akzSNIPER
    -- units): the book can always be replayed from it
    if id and sniper then
        if type(preferences.salesLog)~="table" then preferences.salesLog={} end
        local log=preferences.salesLog
        log[#log+1]={at=type(time)=="function" and time() or 0,soldAt=soldAt,id=id,name=name,count=known,revenue=knownRevenue,cogs=cogs,profit=profit,known=known,
            how=how or AKZ_L"correo",bid=bid,dep=depBack,alloc=alloc,mailCount=fullCount,mailRevenue=fullRevenue,depFull=deposit,unit=gross,approx=approx or nil,ch=LL.charName()}
        while #log>3000 do table.remove(log,1) end
    end
    count,revenue=known,knownRevenue
    if known==0 then
        if updateCandidateDashboard and dashboardFrame and dashboardFrame:IsShown() then updateCandidateDashboard() end
        return
    end
    -- [akzSNIPER]: Sold Thick Leather x20 for 1g 50s (profit +30s)
    if DEFAULT_CHAT_FRAME then
        DEFAULT_CHAT_FRAME:AddMessage(AKZ_L"|cffffffff[|r|cfffff468akzSNIPER|r|cffffffff]:|r "..string.format(AKZ_L"Sold %s |cff4aa3ffx%d|r%s |cff9aa3adfor|r %s%s",
            tostring(name or ("item "..tostring(id))),count,how=="aprox." and AKZ_L" |cff9aa3ad(aprox.)|r" or "",LL.chatUnitCoin(math.floor(revenue+.5)),
            known>0 and (AKZ_L" |cff9aa3ad(profit|r "..(profit>=0 and "|cff73e680+" or "|cffff6673-")..LL.chatUnitCoin(math.abs(profit)).."|r|cff9aa3ad)|r") or AKZ_L" |cff9aa3ad(not bought by akzSNIPER)|r"))
    end
    if updateCandidateDashboard and dashboardFrame and dashboardFrame:IsShown() then updateCandidateDashboard() end
end
LL.mailHooked={}
function LL.hookMail()
    for _,fname in ipairs({"TakeInboxMoney","AutoLootMailItem"}) do
        local orig=_G[fname]
        if type(orig)=="function" and not LL.mailHooked[fname] then
            LL.mailHooked[fname]=true
            _G[fname]=function(index,...) pcall(LL.onMailMoney,index);return orig(index,...) end
        end
    end
end
LL.hookMail()

-- 1.0.15 automatic maximum. With the Editar check on, every object that has a
-- price of yours buys up to its suggested max (statistics above) and follows
-- each new price reading, also while sniping. Your typed max is kept: it comes
-- back when the check is off and is used for objects with no price data yet.
function LL.effectiveMax(id)
    local cfg=targetSettings[id]
    local manual=cfg and tonumber(cfg.max) or 0
    if preferences.autoMax and manual>0 then
        local v=LL.suggestedMax(id)
        if v then return math.min(v,100000),true end
    end
    return manual,false
end
function LL.viewTargets()
    if not preferences.autoMax then return targetSettings end
    local out={}
    for id,cfg in pairs(targetSettings) do
        local eff,auto=LL.effectiveMax(id)
        out[id]={id=cfg.id,enabled=cfg.enabled,max=eff,manual=cfg.max,auto=auto}
    end
    return out
end
function LL.refreshAutoMax(only)
    local e=LL.engine2
    local targets=e and e.config and e.config.targets
    if type(targets)~="table" then return end
    for id,t in pairs(targets) do
        if (not only or id==only) and (tonumber(t.max) or 0)>0 then t.max=LL.effectiveMax(id) end
    end
end
function LL.setAutoMax(on)
    local was=preferences.autoMax==true
    preferences.autoMax=on and true or false
    -- turning it off gives each object back its typed max (live too)
    local e=LL.engine2
    local targets=e and e.config and e.config.targets
    if type(targets)=="table" then
        for id,t in pairs(targets) do
            local cfg=targetSettings[id]
            if cfg and (tonumber(cfg.max) or 0)>0 then t.max=LL.effectiveMax(id) end
        end
    end
    if was~=preferences.autoMax then
        say(preferences.autoMax and AKZ_L"Máximo automático: ACTIVADO. Cada objeto compra hasta su máximo sugerido y se ajusta con cada lectura."
            or AKZ_L"Máximo automático: DESACTIVADO. Vuelven tus máximos escritos.")
    end
    if updateCandidateDashboard then updateCandidateDashboard() end
end

-- 1.0.25 lot growth after a won unit: x1 -> first -> x factor ... capped by
-- "Unidades máximas por compra" (<= 200), "Gasto máximo por compra" and the
-- gold reserve. Applies at once, also while sniping.
function LL.rampFirst()
    local v=math.floor(tonumber(preferences.rampFirst) or 4)
    return math.max(2,math.min(200,v))
end
function LL.rampFactor()
    local v=math.floor(tonumber(preferences.rampFactor) or 2)
    return math.max(1,math.min(4,v))
end
function LL.rampPreview(w)
    local tail=w and w._rampTail
    if not tail then return end
    local seq,q={"1"},LL.rampFirst()
    local cap=math.max(2,math.min(200,tonumber(buyMaxUnits) or 200))
    for _=1,6 do
        if q>=cap then seq[#seq+1]=tostring(cap)..AKZ_L" (tope)";break end
        seq[#seq+1]=tostring(q)
        local nq=math.floor(q*LL.rampFactor())
        if nq<=q then seq[#seq+1]="...";break end
        q=nq
    end
    tail:SetText("= "..table.concat(seq,", "))
    -- halvings of the first lot: x10 -> x5 -> x2 (stops at x2 or at N)
    local h=w._rampHalvesTail
    if h then
        if preferences.rampHalve==false then h:SetText(AKZ_L"veces (desactivado)")
        else
            local steps,qq,n={"x"..LL.rampFirst()},LL.rampFirst(),0
            while qq>2 and n<LL.rampHalves() do qq=math.max(2,math.floor(qq/2));n=n+1;steps[#steps+1]="x"..qq end
            h:SetText(AKZ_L"veces, nunca bajo x2:  "..table.concat(steps," -> ")..(n<LL.rampHalves() and ("  ("..n..AKZ_L" de "..LL.rampHalves()..")") or "")..AKZ_L"  y luego x1")
        end
    end
end
function LL.optionNumber(w,name,letters,apply)
    local box=AKZ_UI.FieldBox(w,name,48,(w:GetFrameLevel() or 1)+5)
    box:SetMaxLetters(letters)
    if box.SetNumeric then box:SetNumeric(true) end
    if box.SetTextInsets then box:SetTextInsets(10,8,0,0) end
    box._akzOnCommit=function(self,cancel)
        local n=tonumber(self:GetText())
        local v=(not cancel and n) and apply(math.floor(n)) or apply(-1)
        self:SetText(tostring(v))
        local e=LL.engine2
        if e and e.config then e.config.rampFirst=LL.rampFirst();e.config.rampFactor=LL.rampFactor();e.config.rampHalves=LL.rampHalves() end
        LL.rampPreview(w)
    end
    return box
end

-- 1.0.26 each cancel is answered by one server error; remember them (2 s)
LL.cancelTimes={}
function LL.expectError()
    local t=LL.cancelTimes;t[#t+1]=GetTime()
    while #t>20 do table.remove(t,1) end
end
function LL.consumeExpectedError()
    local t,now=LL.cancelTimes,GetTime()
    while t[1] and now-t[1]>2 do table.remove(t,1) end
    if t[1] then table.remove(t,1);return true end
    return false
end

-- 1.0.27 book of lots. Every purchase is a lot (object, units, cost, the
-- session that bought it, units left). Sales take units from the oldest lots
-- first and credit each part to the session that bought it. Unsold units are
-- valued at the normal price minus the 5 % cut (estimate).
function LL.lots()
    if type(preferences.lots)~="table" then preferences.lots={} end
    return preferences.lots
end
function LL.addLot(id,units,paid,session)
    local lots=LL.lots()
    local last=lots[#lots]
    -- consecutive buys of the same object in the same session share one lot
    if last and last.id==id and last.s==session and last.r==last.u and not last.opening then
        last.u=last.u+units;last.r=last.r+units;last.c=last.c+paid
    else
        preferences.lotSeq=(tonumber(preferences.lotSeq) or 0)+1
        lots[#lots+1]={n=preferences.lotSeq,id=id,u=units,r=units,c=paid,s=session,at=type(time)=="function" and time() or 0}
    end
end
function LL.allocSale(id,count,revenue)
    local alloc,known,cogs={},0,0
    if not id then return alloc,0,0 end
    local left=count
    for _,l in ipairs(LL.lots()) do
        if left<=0 then break end
        if l.id==id and (l.r or 0)>0 then
            local k=math.min(left,l.r)
            local cost=l.c/l.u*k
            alloc[#alloc+1]={s=l.s,l=l.n,at=l.at,k=k,cost=math.floor(cost+.5),rev=math.floor(revenue*k/count+.5)}
            l.r=l.r-k;left=left-k;known=known+k;cogs=cogs+cost
        end
    end
    return alloc,known,math.floor(cogs+.5)
end
-- rebuild the lots from the saved sessions and replay every sale (once)
-- value of one unit if sold now: normal price (or current) minus the cut
-- everything the History needs, per session (by start) and per object

-- 1.0.27 recount the sales booked as 1 unit by the mail (price posted first)

-- 1.1.0 LEDGER. Everything that moves gold is booked in the session where it
-- happens (a session = while you play, never across midnight):
--   compra   -> gastado + unidades, and a lot (its cost, kept until sold)
--   venta    -> cobrado from the mail (after the 5 % cut); the units come out
--               of the oldest lots (FIFO, any day / session) -> their cost ->
--               beneficio real. Units not bought by akzSNIPER: no cost known.
--   depósito -> paid when posting, given back inside the sale mail
-- A day = its sessions. Per object: running totals that are never trimmed.
function LL.dayKey(t)
    t=tonumber(t) or (type(time)=="function" and time() or 0)
    if type(date)=="function" then
        local ok,v=pcall(date,"%Y-%m-%d",t)
        if ok and type(v)=="string" and v~="" then return v end
    end
    return tostring(math.floor(t/86400))
end
function LL.itemBook(id)
    if type(preferences.itemBook)~="table" then preferences.itemBook={} end
    if not id then return preferences.itemBook end
    local r=preferences.itemBook[id]
    if type(r)~="table" then r={spent=0,bought=0,rev=0,sold=0,cost=0,knownRev=0,noCostU=0,noCostRev=0};preferences.itemBook[id]=r end
    return r
end
function LL.postLog()
    if type(preferences.postLog)~="table" then preferences.postLog={} end
    return preferences.postLog
end
function LL.touchSession(s)
    if not s then return end
    s.updatedAt=type(time)=="function" and time() or s.updatedAt
    local m=type(GetMoney)=="function" and tonumber(GetMoney()) or nil
    if m and m<=0 then m=nil end
    if m then
        s.goldEnd=m;if not s.goldStart then s.goldStart=m end
        local d=LL.dayRec();d.goldEnd=m;if not d.goldStart then d.goldStart=m end
    end
end
LL.LEDGER_FIELDS={"adjU","adjCost","paid","units","buys","rev","soldU","cost","knownRev","noCostU","noCostRev","approxU","depPaid","depBack","sentU"}
-- 1.1.0 migration: old sessions get their day and ledger fields (sales they
-- collected were already booked to them), lots get a number, objects totals
-- 2.1.0 akzSNIPER units of an object: still owned (lots), how many of them are
-- on the AH (posted, not sold) and how many are free to post
function LL.sniperUnits(id)
    local r=0
    for _,l in ipairs(LL.lots()) do if tonumber(l.id)==id then r=r+(tonumber(l.r) or 0) end end
    return r
end
-- units still to sell (and what they cost) per object, from the lots
function LL.unsold()
    local out={}
    for _,l in ipairs(LL.lots()) do
        local id,r,u,c=tonumber(l.id),tonumber(l.r) or 0,tonumber(l.u) or 0,tonumber(l.c) or 0
        if id and r>0 then
            local o=out[id] or {units=0,cost=0};out[id]=o
            o.units=o.units+r;o.cost=o.cost+(u>0 and c/u*r or 0)
        end
    end
    return out
end
-- 1.2.0 BOUNDED BOOK (one year of daily use stays small and fast):
--   detail (sessions, sales, posts, sold lots) ........ last 14 days
--   one summary per day (totals + per object) .......... last 120 days
--   one summary per month (totals + per object) ........ forever
--   per object totals (itemBook), unsold lots .......... always
-- Days are filled at the moment each thing happens, so trimming the detail
-- never changes a total.
LL.DETAIL_DAYS=7;LL.DAY_KEEP=120
function LL.days()
    if type(preferences.days)~="table" then preferences.days={} end
    return preferences.days
end
function LL.months()
    if type(preferences.months)~="table" then preferences.months={} end
    return preferences.months
end
function LL.newSummary(key)
    local d={key=key,items={}}
    for _,f in ipairs(LL.LEDGER_FIELDS) do d[f]=0 end
    return d
end
function LL.dayRec(t)
    local key=LL.dayKey(t)
    local days=LL.days()
    local d=days[key]
    if type(d)~="table" then d=LL.newSummary(key);days[key]=d end
    if type(d.items)~="table" then d.items={} end
    return d
end
LL.ITEM_FIELDS={"u","paid","soldU","rev","cost","knownRev","adjU","depPaid","depBack","sentU"}
function LL.addInto(dst,src)
    for _,f in ipairs(LL.LEDGER_FIELDS) do dst[f]=(tonumber(dst[f]) or 0)+(tonumber(src[f]) or 0) end
    for id,it in pairs(type(src.items)=="table" and src.items or {}) do
        local o=dst.items[id];if not o then o={};dst.items[id]=o end
        for _,f in ipairs(LL.ITEM_FIELDS) do o[f]=(tonumber(o[f]) or 0)+(tonumber(it[f]) or 0) end
    end
end
-- at = the day it belongs to (2.3.0: a sale goes to the day its units were bought)
function LL.bookDay(deltas,id,itemDeltas,at)
    local d=LL.dayRec(at)
    for k,v in pairs(deltas or {}) do d[k]=(tonumber(d[k]) or 0)+(tonumber(v) or 0) end
    id=tonumber(id)
    if id and itemDeltas then
        local o=d.items[id];if not o then o={};d.items[id]=o end
        for k,v in pairs(itemDeltas) do o[k]=(tonumber(o[k]) or 0)+(tonumber(v) or 0) end
    end
end
-- 1.2.0 migration (once): purchases from the sessions; sales again from the
-- sales log (the exact, recounted FIFO record) - the old per-session sales
-- summaries were not updated when the sales were recounted (1.0.27)
-- 1.2.0 trim: detail older than 7 days (1.3.0), days older than 120 -> months
function LL.compactBook()
    local now=type(time)=="function" and time() or 0
    local detailFrom=now-LL.DETAIL_DAYS*86400
    local dayFrom=LL.dayKey(now-LL.DAY_KEEP*86400)
    local function keep(list,ok)
        if type(list)~="table" then return end
        local out={}
        for _,e in ipairs(list) do if ok(e) then out[#out+1]=e end end
        if #out~=#list then for k=#list,1,-1 do list[k]=nil end;for k,e in ipairs(out) do list[k]=e end end
    end
    keep(preferences.goldSessions,function(x) return x==LL.goldSessionRec or (tonumber(x.updatedAt or x.startedAt) or 0)>=detailFrom end)
    keep(preferences.salesLog,function(e) return (tonumber(e.at) or 0)>=detailFrom end)
    keep(preferences.postLog,function(e) return (tonumber(e.at) or 0)>=detailFrom end)
    keep(preferences.adjLog,function(e) return (tonumber(e.at) or 0)>=detailFrom end)
    keep(preferences.sentLog,function(e) return (tonumber(e.at) or 0)>=detailFrom end)
    keep(preferences.lots,function(l) return (tonumber(l.r) or 0)>0 or (tonumber(l.at) or 0)>=detailFrom end)
    local days,months=LL.days(),LL.months()
    for key,d in pairs(days) do
        if key<dayFrom then
            local mk=key:sub(1,7)
            local m=months[mk];if type(m)~="table" then m=LL.newSummary(mk);months[mk]=m end
            LL.addInto(m,d)
            if d.goldEnd then m.goldEnd=d.goldEnd end
            days[key]=nil
        end
    end
end
-- 2.3.0 the parts of a sale, each in the day of its purchase
-- a deposit that does not come back (auction ended unsold, or cancelled)
-- 2.1.0 the money an akzSNIPER object (or a day) really made: what its sold
-- units brought (without the 5 %) - what they cost - deposits paid + deposits
-- given back
function LL.profitOf(d)
    if type(d)~="table" then return 0 end
    return (tonumber(d.knownRev) or 0)-(tonumber(d.cost) or 0)-(tonumber(d.depPaid) or 0)+(tonumber(d.depBack) or 0)
end
-- what to sell still, per object
function LL.periodStart(period)
    local now=type(time)=="function" and time() or 0
    if period=="today" then return LL.dayKey(now) end
    if period=="7" then return LL.dayKey(now-6*86400) end
    if period=="30" then return LL.dayKey(now-29*86400) end
    return nil
end
-- 1.2.0 everything the History shows for a period, in one place
function LL.periodView(period)
    local from=LL.periodStart(period)
    local v={period=period,totals=LL.newSummary("total"),rows={},chart={}}
    local days=LL.days()
    local keys={}
    for key in pairs(days) do if not from or key>=from then keys[#keys+1]=key end end
    table.sort(keys)
    for _,key in ipairs(keys) do LL.addInto(v.totals,days[key]) end
    if not from then
        -- everything: months (with the days of each month added)
        local byMonth={}
        for mk,m in pairs(LL.months()) do local r=LL.newSummary(mk);LL.addInto(r,m);r.goldEnd=m.goldEnd;byMonth[mk]=r;LL.addInto(v.totals,m) end
        for _,key in ipairs(keys) do
            local mk=key:sub(1,7)
            local r=byMonth[mk];if not r then r=LL.newSummary(mk);byMonth[mk]=r end
            LL.addInto(r,days[key]);if days[key].goldEnd then r.goldEnd=days[key].goldEnd end
        end
        local mks={};for mk in pairs(byMonth) do mks[#mks+1]=mk end;table.sort(mks)
        local cum=0
        for _,mk in ipairs(mks) do
            local r=byMonth[mk];r.month=true
            local p=LL.profitOf(r);cum=cum+p
            v.chart[#v.chart+1]={key=mk,label=mk:sub(6,7).."/"..mk:sub(3,4),profit=p,gained=cum}
        end
        for i=#mks,1,-1 do v.rows[#v.rows+1]=byMonth[mks[i]] end
    else
        -- day by day (also the empty ones, so the chart has a real time axis)
        local now=type(time)=="function" and time() or 0
        local n=period=="today" and 1 or period=="7" and 7 or 30
        local cum=0
        for k=n-1,0,-1 do
            local key=LL.dayKey(now-k*86400)
            local d=days[key]
            local p=d and LL.profitOf(d) or 0
            cum=cum+p
            v.chart[#v.chart+1]={key=key,label=key:sub(9,10).."-"..key:sub(6,7),profit=p,gained=cum}
        end
        for i=#keys,1,-1 do
            local d=days[keys[i]]
            local active=(d.paid or 0)>0 or (d.rev or 0)>0 or (d.depPaid or 0)>0
            if active then v.rows[#v.rows+1]=d end
        end
        -- sessions of each day (detail kept 14 days)
        v.sessions={}
        for _,s in ipairs(type(preferences.goldSessions)=="table" and preferences.goldSessions or {}) do
            local key=s.day or LL.dayKey(s.startedAt)
            local active=(tonumber(s.paid) or 0)>0 or (tonumber(s.rev) or 0)>0 or (tonumber(s.depPaid) or 0)>0
            if active and (not from or key>=from) then
                v.sessions[key]=v.sessions[key] or {}
                table.insert(v.sessions[key],s)
            end
        end
        -- today: hour by hour (profit of the sales of each hour, gold line)
        if period=="today" then
            v.chart={}
            local today=LL.dayKey(now)
            local hourNow=tonumber(type(date)=="function" and date("%H",now) or 0) or 0
            -- 2.3.0 by the hour of the PURCHASE: collected + waiting in the mail
            local profit={}
            for _,e in ipairs(type(preferences.salesLog)=="table" and preferences.salesLog or {}) do
                for _,a in ipairs(type(e.alloc)=="table" and e.alloc or {}) do
                    if LL.dayKey(tonumber(a.at) or 0)==today then
                        local h=tonumber(date("%H",a.at)) or 0
                        profit[h]=(profit[h] or 0)+(tonumber(a.rev) or 0)-(tonumber(a.cost) or 0)
                    end
                end
            end
            if LL.lotStates then
                for l,st in pairs(LL.lotStates()) do
                    if LL.dayKey(tonumber(l.at) or 0)==today then local h=tonumber(date("%H",l.at)) or 0;profit[h]=(profit[h] or 0)+st.pendNet-st.pendCost end
                end
            end
            local cum=0
            for h=0,hourNow do
                cum=cum+(profit[h] or 0)
                v.chart[#v.chart+1]={label=string.format("%02d h",h),profit=profit[h] or 0,gained=cum}
            end
        end
    end
    -- 2.3.0 what each day's purchases still have to give (sold, in the mail)
    if LL.pendingBy then
        v.pending=LL.pendingBy(not from)
        v.later=0
        for key,pd in pairs(v.pending) do if not from or key>=from then v.later=v.later+pd.profit end end
        for _,c in ipairs(v.chart) do
            local key=c.key
            if key and v.pending[key] then c.profit=c.profit+v.pending[key].profit end
        end
        local cum=0
        for _,c in ipairs(v.chart) do cum=cum+c.profit;c.gained=cum end
        -- days with only something waiting are days too
        local seen={}
        for _,d in ipairs(v.rows) do seen[d.key]=true end
        for key in pairs(v.pending) do
            if not seen[key] and (not from or key>=from) then
                local d=from and LL.days()[key] or LL.newSummary(key)
                if type(d)=="table" then v.rows[#v.rows+1]=d end
            end
        end
        table.sort(v.rows,function(a,b) return tostring(a.key)>tostring(b.key) end)
    end
    v.unsold=LL.unsold()
    v.totals.left=0
    for _,o in pairs(v.unsold) do v.totals.left=v.totals.left+o.units end
    return v
end
-- 2.1.0 the book again from its logs, keeping only what akzSNIPER bought:
-- purchases (lots), the akzSNIPER part of each sale (units out of its lots)
-- and of each posting (deposit), adjustments. Days, sessions and objects.

-- 1.1.0 "Intentos de hoy": the attempts list starts again every day
function LL.pruneAttempts()
    if type(purchaseHistory)~="table" then return end
    local today=LL.dayKey()
    local keep={}
    for _,h in ipairs(purchaseHistory) do
        local t=type(h)=="table" and tonumber(h.recordedAt)
        if t and LL.dayKey(t)==today then keep[#keep+1]=h end
    end
    if #keep==#purchaseHistory then return end
    for k=#purchaseHistory,1,-1 do purchaseHistory[k]=nil end
    for k,h in ipairs(keep) do purchaseHistory[k]=h end
end

-- 1.0.28 how many times a dear lot may be halved (1-6, default 3)
function LL.rampHalves()
    local v=math.floor(tonumber(preferences.rampHalves) or 3)
    return math.max(1,math.min(6,v))
end

-- 1.0.30 per-object spending limit per session (default 5g, 0 = none)
function LL.itemCap()
    local v=tonumber(preferences.itemCap)
    if v==nil then v=50000 end
    return math.max(0,math.floor(v))
end
function LL.itemAllowance(id)
    local cap=LL.itemCap()
    if cap<=0 then return nil end
    local s=LL.goldSessionRec
    local it=s and s.items and s.items[id]
    return math.max(0,cap-(it and tonumber(it.paid) or 0))
end
-- 1.0.30 emergency brake: if, while sniping, more gold leaves the wallet than
-- the purchases account for (2 % or 50s of margin), sniping stops at once
function LL.checkBrake()
    local b=LL.brake
    if not b or not (LL.engine2 and LL.engine2.running) then return end
    local gone=(b.money or 0)-GetMoney()
    local extra=gone-b.paid
    if extra>math.max(5000,b.paid*.02) then
        LL.engine2:Stop(AKZ_L"Freno de emergencia")
        say(AKZ_L"|cffff6673FRENO DE EMERGENCIA|r: desde F11 han salido "..coin(gone)..AKZ_L" de tu oro y las compras suman "..coin(b.paid)..
            AKZ_L" (diferencia "..coin(extra)..AKZ_L"). Sniping parado. Si fue otro gasto tuyo (depósitos, reparaciones), pulsa F11 para seguir.")
        LL.brake=nil
        if updateCandidateDashboard then updateCandidateDashboard() end
    end
end

-- 1.3.0 STOCK & SALE MAILS (inside a function: no new file, a /reload is enough)
(function()
-- akzSNIPER 1.3.0 - where your units really are, and every sale mail.
--
-- FALTAN POR VENDER = what you really have: bags + bank (this and your other
-- characters), warband bank, on the auction house, in the mailbox and in mail
-- on its way to one of your characters. Other characters: their own snapshot
-- (when they log in with akzSNIPER) or, if TradeSkillMaster is installed, its
-- per-character counts.
--
-- Sale mails are booked when the mailbox shows them (not only when you take
-- the money), each mail once: identical mails (same object, same money, same
-- minute) are told apart, so none is lost or counted twice.
--
-- The purchase lots (cost, oldest first) follow your real stock: when the
-- mailbox and your auctions were just read and the lots say you have more
-- than you really have (used, vendored, given away, or sold before 1.3.0
-- without its mail being seen), the difference is taken out of the oldest
-- lots and listed as "Ajuste".
local LL=AKZ_LL
local function now() return type(time)=="function" and time() or 0 end
local function P() return LL.prefs() end

-- 2.4.0 WoW Forever: UnitName gives name AND surname ("Akz","Bank"): the
-- character is "Akz Bank" (as TSM shows it). With the name alone every
-- character of the account was "Akz".
function LL.charName()
    if type(UnitName)~="function" then return "?" end
    local n,surname=UnitName("player")
    n=tostring(n or "?")
    if type(surname)=="string" and surname~="" then
        local sep=" "
        local C=type(Constants)=="table" and Constants.CharacterNameSeparatorConsts
        if type(C)=="table" and type(C.CHARACTERNAME_SURNAME_SEPARATOR)=="string" then sep=C.CHARACTERNAME_SURNAME_SEPARATOR end
        n=n..sep..surname
    end
    return n
end
function LL.where()
    local p=P()
    if type(p.stockWhere)~="table" then p.stockWhere={} end
    local w=p.stockWhere
    if type(w.chars)~="table" then w.chars={} end
    if type(w.account)~="table" then w.account={} end
    if type(w.transit)~="table" then w.transit={} end
    return w
end
local function charRec(name)
    local w=LL.where()
    name=name or LL.charName()
    local c=w.chars[name]
    if type(c)~="table" then c={bags={},mail={},ah={},sold={}};w.chars[name]=c end
    for _,k in ipairs({"bags","mail","ah","sold"}) do if type(c[k])~="table" then c[k]={} end end
    return c
end
LL.charRec=charRec

-- objects to follow: bought ones, still in lots, and the list
function LL.trackedIds()
    local ids={}
    for _,l in ipairs(LL.lots()) do local id=tonumber(l.id);if id then ids[id]=true end end
    for id in pairs(LL.itemBook()) do id=tonumber(id);if id then ids[id]=true end end
    for _,t in ipairs(type(P().targets)=="table" and P().targets or {}) do local id=tonumber(t.id);if id then ids[id]=true end end
    return ids
end
local function count(id,bank,account)
    if type(GetItemCount)~="function" then return nil end
    local ok,n=pcall(GetItemCount,id,bank,false,bank,account)
    return ok and tonumber(n) or nil
end

-- bags + bank of this character (and the warband bank)
function LL.snapshotBags()
    if type(GetItemCount)~="function" then return end
    local c=charRec()
    local w=LL.where()
    c.bags={}
    for id in pairs(LL.trackedIds()) do
        local mine=count(id,true,false)
        if mine and mine>0 then c.bags[id]=mine end
        local all=count(id,true,true)
        if mine and all then w.account[id]=math.max(0,all-mine) end
    end
    c.at=now()
end

-- your auctions (active and sold-not-collected)
function LL.queryOwned()
    if not C_AuctionHouse or type(C_AuctionHouse.QueryOwnedAuctions)~="function" then return end
    if LL.engine2 and LL.engine2.running then return end
    pcall(C_AuctionHouse.QueryOwnedAuctions,{})
end
function LL.scanOwned()
    if not C_AuctionHouse or type(C_AuctionHouse.GetNumOwnedAuctions)~="function" then return end
    local c=charRec()
    c.ah={};c.sold={};c.ahPrice={};c.soldPrice={}
    local ahSum,soldSum={},{}
    local value,soldValue=0,0
    local okN,n=pcall(C_AuctionHouse.GetNumOwnedAuctions)
    for i=1,(okN and tonumber(n) or 0) do
        local ok,a=pcall(C_AuctionHouse.GetOwnedAuctionInfo,i)
        local id=ok and type(a)=="table" and type(a.itemKey)=="table" and tonumber(a.itemKey.itemID)
        if id then
            local q=tonumber(a.quantity) or 1
            local unitPrice=tonumber(a.buyoutAmount) or tonumber(a.bidAmount) or 0
            if a.status==1 then
                -- 2.0.2 a SOLD entry gives the TOTAL it sold for (one entry per
                -- buyer), not the price of one unit: 121 Thick -> 82159c = 121 x 679c
                local total=unitPrice
                local list=type(P().postings)=="table" and P().postings[id]
                local posted=type(list)=="table" and list[#list] and tonumber(list[#list].unit)
                if posted and posted>0 and q>1 and math.abs(unitPrice-posted)<math.abs(unitPrice-q*posted) then total=unitPrice*q end
                c.sold[id]=(c.sold[id] or 0)+q;soldValue=soldValue+total;soldSum[id]=(soldSum[id] or 0)+total
            else c.ah[id]=(c.ah[id] or 0)+q;value=value+q*unitPrice;ahSum[id]=(ahSum[id] or 0)+q*unitPrice end
        end
    end
    -- 2.4.1 the price of one unit: the average of your auctions of that object
    for id,v in pairs(ahSum) do c.ahPrice[id]=v/c.ah[id] end
    for id,v in pairs(soldSum) do c.soldPrice[id]=v/c.sold[id] end
    c.ahAt=now();c.ahValue=math.floor(value*(1-LL.AH_CUT)+.5)
    -- 2.0.1 sold, its gold not in the mail yet (it arrives later): still yours
    c.soldValue=math.floor(soldValue*(1-LL.AH_CUT)+.5)
    if LL.realityCheck then pcall(LL.realityCheck) end
    if LL.trySetStart then LL.trySetStart();LL.noteTotal(true) end
end

-- ---------------------------------------------------------------- mail ----
LL.mailVisitUsed={}
local function saleRecords()
    local p=P()
    if type(p.saleMails)~="table" then p.saleMails={} end
    return p.saleMails
end
-- 2.2.0 "Auction successful: Thick Leather (131)" -> "Thick Leather", 131
function LL.parseSoldSubject(subject)
    subject=tostring(subject or "")
    local fmt=type(AUCTION_SOLD_MAIL_SUBJECT)=="string" and AUCTION_SOLD_MAIL_SUBJECT or "Auction successful: %s"
    local pat="^"..fmt:gsub("([%^%$%(%)%.%[%]%*%+%-%?])","%%%1"):gsub("%%s","(.+)").."$"
    local name=subject:match(pat)
    if not name then return nil end
    local base,n=name:match("^(.-) %((%d+)%)$")
    if base then return base,tonumber(n) end
    return name,1
end
-- a mail's identity: subject + money, and when it arrived (from its days left)
function LL.mailKey(i)
    if type(GetInboxHeaderInfo)~="function" then return nil end
    local ok,_,_,_,subject,money,_,daysLeft=pcall(GetInboxHeaderInfo,i)
    money=ok and tonumber(money) or 0
    if money<=0 then return nil end
    local dl=tonumber(daysLeft) or 30
    if dl>30 then dl=30 end
    return tostring(subject).."|"..money,math.floor(now()-(30-dl)*86400+.5),subject,money
end
-- the sale mail at inbox index i (nil if it is not one)
function LL.readSaleMail(i)
    local key,arrival,subject,money=LL.mailKey(i)
    if not key then return nil end
    local ok,kind,itemName,bid,deposit,consignment,mailCount
    local function invoice()
        if type(GetInboxInvoiceInfo)~="function" then return end
        local o,k,n,_,b,_,d,c,_,_,m=pcall(GetInboxInvoiceInfo,i)
        ok,kind,itemName,bid,deposit,consignment,mailCount=o,k,n,b,d,c,m
    end
    invoice()
    -- the invoice of a mail not opened yet may not be loaded: load it
    if not (ok and kind) and type(GetInboxText)=="function" then pcall(GetInboxText,i);invoice() end
    local approx=nil
    if ok and kind and kind~="seller" then return nil end
    if not (ok and kind=="seller") then
        local name,n=LL.parseSoldSubject(subject)
        if not name then return nil end
        itemName,mailCount,bid,deposit,consignment,approx=name,n,0,0,0,true
    end
    return {key=key,arrival=arrival,itemName=itemName,subject=subject,approx=approx,
        bid=tonumber(bid) or 0,deposit=tonumber(deposit) or 0,consignment=tonumber(consignment) or 0,money=money,mailCount=mailCount}
end
-- book the sale mail at index i once. 2.2.0 identical mails (same subject,
-- money and arrival) are COUNTED: booked only while fewer are booked than
-- are in the box now. Opening, reading or taking it again books nothing.
function LL.bookSaleMail(i)
    -- 2.4.0 while the buyer is not known, sale mails are left to be booked later
    if not preferences.sniperChar then return false end
    local m=LL.readSaleMail(i)
    if not m then return false end
    local recs=saleRecords()
    local list=recs[m.key]
    if type(list)~="table" then list={};recs[m.key]=list end
    local present=0
    local okN,n=pcall(GetInboxNumItems)
    for j=1,(okN and tonumber(n) or 0) do
        if j==i then present=present+1
        else
            local k2,a2=LL.mailKey(j)
            if k2==m.key and math.abs(a2-m.arrival)<=180 then present=present+1 end
        end
    end
    if present<1 then present=1 end
    local booked=0
    for _,a in ipairs(list) do if math.abs((tonumber(a) or 0)-m.arrival)<=180 then booked=booked+1 end end
    if booked>=present then return false end
    list[#list+1]=m.arrival
    -- the money of the sale (without the deposit that comes back with it)
    local revenue=m.bid>0 and (m.bid-m.consignment) or (m.money-m.deposit)
    local id=LL.itemIdByName(m.itemName)
    -- 2.3.1 how many units: the SUBJECT says it ("Wool Cloth (43)"; no number
    -- = 1). Before, it was guessed from the posted prices with 1c of slack and
    -- 43 Wool at 2s 53c (10879) were taken for 42 at 2s 59c.
    local n,how
    local subjectCount=tonumber(tostring(m.subject or ""):match("%((%d+)%)%s*$"))
    if subjectCount then n,how=subjectCount,AKZ_L"correo"
    else
        n,how=LL.saleCount(id,m.bid>0 and m.bid or revenue/(1-LL.AH_CUT))
    end
    LL.recordSale(id,m.itemName,n,revenue,how,m.bid,m.bid>0 and m.deposit or 0,m.arrival,m.approx)
    return true
end
-- every mail in the box: sales booked, objects in the mail counted
function LL.scanInbox()
    if type(GetInboxNumItems)~="function" then return end
    local okN,n,total=pcall(GetInboxNumItems)
    n=okN and tonumber(n) or 0
    local tracked=LL.trackedIds()
    local c=charRec()
    c.mail={}
    local money=0
    for i=1,n do
        pcall(LL.bookSaleMail,i)
        local _,_,_,_,m,_,_,items=GetInboxHeaderInfo(i)
        money=money+(tonumber(m) or 0)
        if (tonumber(items) or 0)>0 and type(GetInboxItem)=="function" then
            for j=1,(ATTACHMENTS_MAX_RECEIVE or 16) do
                local ok,_,itemID,_,cnt=pcall(GetInboxItem,i,j)
                itemID=ok and tonumber(itemID)
                if itemID and tracked[itemID] then c.mail[itemID]=(c.mail[itemID] or 0)+(tonumber(cnt) or 0) end
            end
        end
    end
    c.mailAt=now();c.mailMoney=money
    -- the whole mailbox was read (not only the first 50 of more)
    c.mailFull=not (okN and tonumber(total) and tonumber(total)>n)
    -- mail sent to this character has arrived (it is now counted here)
    local w=LL.where()
    for k=#w.transit,1,-1 do if w.transit[k].to==LL.charName() then table.remove(w.transit,k) end end
    -- a year of records stays small: 32 days
    local recs=saleRecords()
    for key,list in pairs(recs) do
        local keep={}
        for _,a in ipairs(list) do if now()-(tonumber(a) or 0)<32*86400 then keep[#keep+1]=a end end
        recs[key]=#keep>0 and keep or nil
    end
    if LL.realityCheck then pcall(LL.realityCheck) end
    if LL.trySetStart then LL.trySetStart();LL.noteTotal(true) end
end
-- mail you send to one of your characters: still yours while on its way
function LL.noteSendMail(recipient)
    recipient=tostring(recipient or ""):gsub("%-.*$","")
    if recipient=="" or type(GetSendMailItem)~="function" then return end
    local mine=LL.where().chars[recipient]~=nil
    if not mine then for _,name in ipairs(LL.tsmCharacters()) do if name==recipient then mine=true end end end
    -- 2.4.0 what the buyer mails (to anyone) leaves akzSNIPER: no profit, its cost is lost
    local sniper=LL.isSniper and LL.isSniper()
    if not mine and not sniper then return end
    local tracked=LL.trackedIds()
    for j=1,(ATTACHMENTS_MAX_SEND or 12) do
        local ok,_,itemID,_,cnt=pcall(GetSendMailItem,j)
        itemID=ok and tonumber(itemID)
        if itemID and tracked[itemID] and (tonumber(cnt) or 0)>0 then
            if mine then
                local t=LL.where().transit
                t[#t+1]={to=recipient,id=itemID,qty=tonumber(cnt),at=now()}
            end
            if sniper and LL.sendFromLots then LL.sendFromLots(itemID,cnt,recipient) end
        end
    end
end

-- ---------------------------------------------------- other characters ----
-- TradeSkillMaster keeps bag / bank / mail / auction counts per character
local function tsmChars()
    local out={}
    local db=type(TradeSkillMasterDB)=="table" and TradeSkillMasterDB or nil
    if not db then return out end
    for key,v in pairs(db) do
        if type(key)=="string" and type(v)=="table" then
            local name,what=key:match("^s@(.-) %- .-@internalData@(%a+)Quantity$")
            if name and (what=="bag" or what=="bank" or what=="mail" or what=="auction") then
                local c=out[name] or {};out[name]=c
                for item,n in pairs(v) do
                    local id=tonumber(tostring(item):match("^i:(%d+)$"))
                    if id then c[id]=(c[id] or 0)+(tonumber(n) or 0) end
                end
            end
        end
    end
    return out
end
function LL.tsmCharacters()
    local names={}
    for name in pairs(tsmChars()) do names[#names+1]=name end
    return names
end

-- 1.3.1 which inventories count as your stock to sell (History selector):
-- by default only the character you are playing
-- where the units of an object are: total and parts {{label,n}}, only in the
-- selected inventories (sel: default = the History selection)

-- ------------------------------------------------------------ reconcile ---
function LL.adjLog()
    local p=P()
    if type(p.adjLog)~="table" then p.adjLog={} end
    return p.adjLog
end
-- take k units out of the oldest lots of the object (no sale: an adjustment)
-- only when everything was just read: mailbox (sales booked, objects in mail)
-- and your auctions after your last post, on this character

-- -------------------------------------------------------------- events ----
local f=CreateFrame("Frame")
for _,e in ipairs({"PLAYER_ENTERING_WORLD","BAG_UPDATE_DELAYED","BANKFRAME_CLOSED","PLAYER_LOGOUT","MAIL_SHOW","MAIL_CLOSED",
    "MAIL_INBOX_UPDATE","OWNED_AUCTIONS_UPDATED","AUCTION_HOUSE_SHOW"}) do f:RegisterEvent(e) end
local bagsAt,inboxAt=-100,-100
f:SetScript("OnEvent",function(_,event)
    if not LL.prefs or type(LL.prefs())~="table" then return end
    if event=="PLAYER_ENTERING_WORLD" then C_Timer.After(3,function() pcall(LL.snapshotBags) end)
    elseif event=="BAG_UPDATE_DELAYED" or event=="BANKFRAME_CLOSED" then
        if GetTime()-bagsAt>2 then bagsAt=GetTime();C_Timer.After(.5,function() pcall(LL.snapshotBags) end) end
    elseif event=="PLAYER_LOGOUT" then pcall(LL.snapshotBags)
    elseif event=="MAIL_SHOW" or event=="MAIL_CLOSED" then LL.mailVisitUsed={};LL.hookSendMail()
    elseif event=="MAIL_INBOX_UPDATE" then
        -- 2.2.0 at once: an "open all" addon may take the mail right after this event
        if GetTime()-inboxAt>.2 then inboxAt=GetTime();pcall(LL.scanInbox)
        elseif not LL.inboxLater then LL.inboxLater=true;C_Timer.After(.25,function() LL.inboxLater=nil;inboxAt=GetTime();pcall(LL.scanInbox) end) end
    elseif event=="OWNED_AUCTIONS_UPDATED" then pcall(LL.scanOwned)
    elseif event=="AUCTION_HOUSE_SHOW" then C_Timer.After(1.5,LL.queryOwned) end
end)
LL.stockFrame=f

-- ------------------------------------------------------------ gold (2.0) --
-- ORO TOTAL = oro del personaje + oro en el correo + lo que está en subasta
-- (al precio publicado, ya sin el 5 %). Desde el punto de partida:
--   GANADO DESDE EL INICIO = oro total ahora - oro total al empezar
--   CON LA SUBASTA = ventas cobradas (+ depósitos devueltos) - compras
--                    - depósitos + cambio del valor en subasta
--   OTROS = lo demás (misiones, reparaciones, oro de otros personajes...)
-- and GANADO = CON LA SUBASTA + OTROS, exactly.
function LL.v2()
    local p=P()
    if type(p.v2)~="table" then p.v2={state="waiting",resetAt=now()} end
    return p.v2
end
function LL.goldTotal()
    local c=charRec()
    local wallet=type(GetMoney)=="function" and tonumber(GetMoney()) or 0
    local mail=tonumber(c.mailMoney) or 0
    local listed=tonumber(c.ahValue) or 0
    local soldPending=tonumber(c.soldValue) or 0
    local ah=listed+soldPending
    return {wallet=wallet,mail=mail,ah=ah,listed=listed,soldPending=soldPending,total=wallet+mail+ah,mailAt=c.mailAt,ahAt=c.ahAt}
end
function LL.strategyCash()
    local t={rev=0,depBack=0,paid=0,depPaid=0,knownRev=0,cost=0}
    for _,d in pairs(LL.days()) do for k in pairs(t) do t[k]=t[k]+(tonumber(d[k]) or 0) end end
    for _,m in pairs(LL.months()) do for k in pairs(t) do t[k]=t[k]+(tonumber(m[k]) or 0) end end
    t.cash=t.rev+t.depBack-t.paid-t.depPaid
    return t
end
-- bought units still in bags / bank / mail (not on the AH): their cost (the
-- ones on the AH are the oldest, so these are the newest lots)
function LL.unpostedStock()
    local c=charRec()
    local units,cost=0,0
    local byId={}
    for _,l in ipairs(LL.lots()) do
        local id=tonumber(l.id)
        if id and (tonumber(l.r) or 0)>0 then byId[id]=byId[id] or {};table.insert(byId[id],l) end
    end
    for id,list in pairs(byId) do
        local r=0;for _,l in ipairs(list) do r=r+l.r end
        local k=math.max(0,r-(tonumber(c.ah[id]) or 0)-(tonumber(c.sold[id]) or 0))
        units=units+k
        for i=#list,1,-1 do
            if k<=0 then break end
            local l=list[i];local x=math.min(k,l.r)
            cost=cost+(tonumber(l.c) or 0)/math.max(1,tonumber(l.u) or 1)*x;k=k-x
        end
    end
    return units,math.floor(cost+.5)
end
function LL.goldReport()
    local v=LL.v2()
    local g=LL.goldTotal()
    local r={state=v.state,now=g,start=v}
    if v.state~="running" then return r end
    local cash=LL.strategyCash()
    r.cash=cash
    r.gained=g.total-(tonumber(v.total0) or 0)
    r.ahChange=g.ah-(tonumber(v.ah0) or 0)
    r.other=(g.wallet+g.mail)-((tonumber(v.wallet0) or 0)+(tonumber(v.mail0) or 0))-(cash.cash-(tonumber(v.cash0) or 0))
    r.strategy=r.gained-r.other
    r.profit=cash.knownRev-cash.cost
    r.stockUnits,r.stockCost=LL.unpostedStock()
    return r
end
-- 2.3.2 "150g 20s 5c", "150g", "150", "150.5" -> copper (nil if not a number)
function LL.parseGold(text)
    text=tostring(text or ""):lower():gsub(",",".")
    local g=text:match("([%d%.]+)%s*g");local s=text:match("(%d+)%s*s");local c=text:match("(%d+)%s*c")
    if g or s or c then
        return math.floor((tonumber(g) or 0)*10000+(tonumber(s) or 0)*100+(tonumber(c) or 0)+.5)
    end
    local n=tonumber(text:match("^%s*([%d%.]+)%s*$"))
    return n and math.floor(n*10000+.5) or nil
end
-- 2.3.2 the gold you start with, set by you (you passed gold to another
-- character...). The book of akzSNIPER is not touched.
function LL.setStartGold(copper,why)
    copper=tonumber(copper)
    if not copper or copper<0 then return false end
    copper=math.floor(copper+.5)
    local v=LL.v2();local g=LL.goldTotal()
    if type(v.log)~="table" then v.log={} end
    v.log[#v.log+1]={at=now(),from=v.state=="running" and tonumber(v.total0) or nil,to=copper,ch=LL.charName(),why=why}
    while #v.log>50 do table.remove(v.log,1) end
    v.state="running";v.at=now();v.total0=copper;v.mail0=g.mail;v.ah0=g.ah;v.wallet0=copper-g.mail-g.ah
    v.cash0=LL.strategyCash().cash;v.ch=LL.charName();v.manual=true
    P().goldSeries={}
    pcall(LL.noteTotal,true)
    return true
end
-- what a unit you already had is worth at the start (x0.95 when sold)
-- the starting point: mailbox and your auctions just read (this character),
-- not buying, not right after posting
function LL.trySetStart()
    local v=LL.v2()
    if v.state=="running" then return end
    local c=charRec()
    local t=now()
    if not c.mailAt or not c.ahAt or t-c.mailAt>900 or t-c.ahAt>900 then return end
    if (tonumber(c.mailAt) or 0)<(tonumber(v.resetAt) or 0) or (tonumber(c.ahAt) or 0)<(tonumber(v.resetAt) or 0) then return end
    if (tonumber(P().lastPostAt) or 0)>c.ahAt then return end
    if LL.engine2 and (LL.engine2.running or LL.engine2.quote) then return end
    LL.wipeLedger()
    -- 2.1.0 only what akzSNIPER buys from now on is followed: what you already
    -- had is not part of it (no opening stock)
    local g=LL.goldTotal()
    v.state="running";v.at=t;v.wallet0=g.wallet;v.mail0=g.mail;v.ah0=g.ah;v.total0=g.total
    say(AKZ_L"punto de partida fijado. Oro total "..AKZ_UI.CoinMoney(g.total)..AKZ_L" (oro "..AKZ_UI.CoinMoney(g.wallet)..AKZ_L", correo "..AKZ_UI.CoinMoney(g.mail)..AKZ_L", subasta "..AKZ_UI.CoinMoney(g.ah)..").")
end
-- the gold over time (chart): every 10 minutes and at each change, 7 days
function LL.noteTotal(force)
    local v=LL.v2()
    if v.state~="running" then return end
    local r=LL.goldReport()
    local list=P().goldSeries
    if type(list)~="table" then list={};P().goldSeries=list end
    local t=now()
    local last=list[#list]
    if force or not last or t-last[1]>=600 or last[2]~=r.gained then
        if last and t-last[1]<60 then list[#list]={t,r.gained,r.strategy} else list[#list+1]={t,r.gained,r.strategy} end
    end
    while list[1] and (t-list[1][1]>7*86400 or #list>1500) do table.remove(list,1) end
    local d=LL.dayRec();d.gainedEnd=r.gained;d.strategyEnd=r.strategy;d.totalEnd=r.now.total
end
LL.stockFrame:RegisterEvent("PLAYER_MONEY")
LL.stockFrame:HookScript("OnEvent",function(_,event)
    if event=="PLAYER_MONEY" then pcall(LL.noteTotal) end
end)
if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(300,function() pcall(LL.noteTotal) end) end
-- outgoing mail to your own characters
function LL.hookSendMail()
    if LL.sendHooked or type(SendMail)~="function" then return end
    LL.sendHooked=true
    local orig=SendMail
    SendMail=function(recipient,...) pcall(LL.noteSendMail,recipient);return orig(recipient,...) end
end
LL.hookSendMail()

end)()

-- ================================================================ 2.4.0 ===
-- EL LIBRO SIMPLE. Solo cuenta el personaje que compra con akzSNIPER
-- (preferences.sniperChar, nombre completo: "Akz Bank"):
--   compra ............ un lote (unidades, coste, día y sesión de la compra)
--   carta de venta .... en el comprador, de un objeto con lotes: sus unidades
--                       salen de los lotes más antiguos (FIFO) hasta que no
--                       queden; lo que sobra es "venta sin lote" (no cuenta)
--   envío por correo .. lo que el comprador manda sale de los lotes sin
--                       ingreso: su coste resta en el día de su compra
--   depósito .......... al publicar en el comprador: se paga en el día de los
--                       lotes publicados; vuelve dentro de la carta de venta
--   lo no vendido ..... no se valora: cuenta cuando se vende, a lo que se vendió
-- Cuadre: lo que dicen los lotes frente a lo que tiene de verdad el comprador
-- (bolsas + banco + correo + subasta + vendido sin cobrar), y el oro de cada
-- sesión frente a cartas - compras - depósitos. Nunca se ajusta solo.
;(function()
local LL=AKZ_LL
local function now() return type(time)=="function" and time() or 0 end
local function P() return LL.prefs() end
local function say(text) if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage(AKZ_L"|cfffff468akzSNIPER:|r "..tostring(AKZ_L(text))) end end
local function coins(v) return AKZ_UI and AKZ_UI.CoinMoney and AKZ_UI.CoinMoney(math.floor((tonumber(v) or 0)+.5)) or tostring(math.floor((tonumber(v) or 0)+.5)) end
local function itemName(id)
    if type(GetItemInfo)=="function" then local ok,n=pcall(GetItemInfo,id);if ok and n then return n end end
    return AKZ_L"objeto "..tostring(id)
end

-- ------------------------------------------------------ the buyer --------
function LL.isSniper(ch)
    local s=P().sniperChar
    return s~=nil and s==(ch or LL.charName())
end
function LL.setSniper(ch,why)
    ch=ch or LL.charName()
    local p=P()
    if p.sniperChar==ch then return end
    p.sniperChar=ch;p.sniperGoldHint=nil
    if type(p.v2)=="table" and not p.v2.ch then p.v2.ch=ch end
    say(AKZ_L"personaje comprador: |cfffff468"..ch.."|r"..(why and (" ("..why..")") or "")..AKZ_L". Solo sus compras, ventas, envíos y depósitos cuentan.")
end

-- --------------------------------------------------- lots, sessions ------
function LL.sessionOf(startedAt)
    for _,s in ipairs(type(P().goldSessions)=="table" and P().goldSessions or {}) do
        if s.startedAt==startedAt then return s end
    end
end
-- oldest lots with units of an object, without taking them
local function overLots(id,units,fn)
    local left=units
    for _,l in ipairs(LL.lots()) do
        if left<=0 then break end
        if tonumber(l.id)==id and (tonumber(l.r) or 0)>0 then
            local k=math.min(left,l.r);left=left-k;fn(l,k)
        end
    end
end
-- the parts of a sale ("sale") or a send ("sent") of the buyer, each in the
-- day and the session of its purchase; depBack = deposit that came back
function LL.bookSniperParts(id,alloc,kind,depBack,how)
    local byN={}
    for _,l in ipairs(LL.lots()) do byN[l.n]=l end
    local known=0
    for _,a in ipairs(alloc) do known=known+(tonumber(a.k) or 0) end
    for _,a in ipairs(alloc) do
        local k,rev,cost=tonumber(a.k) or 0,tonumber(a.rev) or 0,tonumber(a.cost) or 0
        if k>0 then
            -- units that leave a lot are no longer on the AH with a deposit
            local l=byN[a.l];if l and (tonumber(l.p) or 0)>0 then l.p=math.max(0,l.p-k) end
            local d,it
            if kind=="sent" then
                d={cost=cost,sentU=k};it={cost=cost,sentU=k}
            else
                local dep=known>0 and (tonumber(depBack) or 0)*k/known or 0
                a.dep=dep>0 and math.floor(dep+.5) or nil
                d={rev=rev,soldU=k,cost=cost,knownRev=rev,depBack=dep,approxU=how=="aprox." and k or 0}
                it={soldU=k,rev=rev,cost=cost,knownRev=rev,depBack=dep}
            end
            LL.bookDay(d,id,it,a.at)
            local s=LL.sessionOf(a.s)
            if s then for f,v in pairs(d) do s[f]=(tonumber(s[f]) or 0)+v end end
        end
    end
end
-- a deposit of the buyer: in the days of the lots that were posted (the
-- oldest units not already on the AH; l.p = units of a lot with a deposit
-- paid; when all are, the oldest ones: a repost of what came back)
function LL.bookPostDeposit(id,units,amount)
    id=tonumber(id);units=tonumber(units) or 0;amount=tonumber(amount) or 0
    if not id or units<=0 then return end
    local function pay(l,k)
        l.p=math.min(tonumber(l.r) or 0,(tonumber(l.p) or 0)+k)
        if amount<=0 then return end
        local a=amount*k/units
        LL.bookDay({depPaid=a},id,{depPaid=a},l.at)
        local s=LL.sessionOf(l.s);if s then s.depPaid=(tonumber(s.depPaid) or 0)+a end
    end
    local left=units
    for _,l in ipairs(LL.lots()) do
        if left<=0 then break end
        local free=(tonumber(l.r) or 0)-(tonumber(l.p) or 0)
        if tonumber(l.id)==id and free>0 then local k=math.min(left,free);left=left-k;pay(l,k) end
    end
    if left>0 then overLots(id,left,pay) end
    local b=LL.itemBook(id);b.depPaid=(tonumber(b.depPaid) or 0)+amount
end
function LL.sentLog()
    local p=P()
    if type(p.sentLog)~="table" then p.sentLog={} end
    return p.sentLog
end
-- units the buyer mails away leave akzSNIPER: no income, their cost is lost
function LL.sendFromLots(id,cnt,to,at)
    id=tonumber(id)
    local k=id and math.min(math.floor(tonumber(cnt) or 0),LL.sniperUnits(id)) or 0
    if k<=0 then return 0 end
    local alloc,got,cost=LL.allocSale(id,k,0)
    LL.bookSniperParts(id,alloc,"sent")
    local b=LL.itemBook(id);b.cost=(tonumber(b.cost) or 0)+cost;b.sentU=(tonumber(b.sentU) or 0)+got
    local log=LL.sentLog()
    log[#log+1]={at=at or now(),id=id,k=got,to=to,cost=cost,alloc=alloc,ch=LL.charName()}
    while #log>3000 do table.remove(log,1) end
    say(got.." "..itemName(id)..AKZ_L" enviadas a "..tostring(to)..AKZ_L": salen de akzSNIPER sin beneficio (costaron "..coins(cost)..").")
    return got
end

-- ------------------------------------------------- the bank (reality) ----
function LL.snapshotBank()
    if type(GetItemCount)~="function" then return end
    local c=LL.charRec()
    c.bank={}
    for id in pairs(LL.trackedIds()) do
        local ok,all=pcall(GetItemCount,id,true,false,true,false)
        local ok2,bags=pcall(GetItemCount,id,false,false,false,false)
        if ok and ok2 then local n=(tonumber(all) or 0)-(tonumber(bags) or 0);if n>0 then c.bank[id]=n end end
    end
    c.bankAt=now()
end
LL.bankFrame=CreateFrame("Frame")
for _,e in ipairs({"BANKFRAME_OPENED","PLAYERBANKSLOTS_CHANGED","BANKFRAME_CLOSED"}) do pcall(LL.bankFrame.RegisterEvent,LL.bankFrame,e) end
LL.bankFrame:SetScript("OnEvent",function(_,event)
    if not LL.prefs or type(LL.prefs())~="table" then return end
    if event=="BANKFRAME_OPENED" then LL.bankOpen=true end
    if event=="BANKFRAME_CLOSED" then LL.bankOpen=nil;return end
    if LL.bankOpen and C_Timer then C_Timer.After(.3,function() if LL.bankOpen then pcall(LL.snapshotBank) end end) end
end)
-- what the buyer really has of an object: bags + bank + mail + its auctions
-- (active and sold, not collected)
function LL.realHave(id,c)
    c=c or LL.charRec()
    local ok,all=pcall(GetItemCount,id,true,false,true,true)
    local ok2,bags=pcall(GetItemCount,id,false,false,false,false)
    local inv=math.max(ok and tonumber(all) or 0,(ok2 and tonumber(bags) or 0)+(type(c.bank)=="table" and tonumber(c.bank[id]) or 0))
    return inv+(tonumber(c.mail[id]) or 0)+(tonumber(c.ah[id]) or 0)+(tonumber(c.sold[id]) or 0)
end
-- the lots against reality: only on the buyer, right after reading the whole
-- mailbox with its auctions seen, not buying, nothing bought since. Never
-- adjusts anything: it shows "faltan N" (and says it once it lasts a minute)
function LL.realityCheck()
    if not LL.isSniper() or type(GetItemCount)~="function" then return end
    local p=P();local c=LL.charRec();local t=now()
    if not c.mailFull or not c.mailAt or t-c.mailAt>120 then return end
    if not c.ahAt or t-c.ahAt>900 or (tonumber(p.lastPostAt) or 0)>c.ahAt then return end
    if LL.engine2 and (LL.engine2.running or LL.engine2.quote) then return end
    for _,l in ipairs(LL.lots()) do if (tonumber(l.at) or 0)>c.mailAt-10 then return end end
    local old=type(p.realityGap)=="table" and p.realityGap or {}
    local gap={}
    for id,o in pairs(LL.unsold()) do
        local have=LL.realHave(id,c)
        local n=math.max(0,o.units-have)
        local was=old[id]
        local since=(was and was.n==n) and was.since or t
        gap[id]={n=n,have=have,book=o.units,at=t,since=since,told=(was and was.n==n) and was.told or nil}
        if n>0 and not gap[id].told and t-since>=60 then
            gap[id].told=true
            say("|cffff6673"..itemName(id)..AKZ_L": el libro dice "..o.units..AKZ_L" sin vender y "..LL.charName()..AKZ_L" tiene "..have..AKZ_L" (faltan "..n..AKZ_L").|r Revísalo: no se ajusta solo.")
        end
    end
    p.realityGap=gap;c.checkAt=t
end

-- ------------------------------------------------- the History lines ----
-- 2.4.0 nothing is valued before it is sold: no "por cobrar", no estimate
function LL.lotStates() return {} end
function LL.pendingBy() return {} end
-- a day (or month) of the book: per object bought / sold / sent / profit;
-- "sin vender" = what is left in the lots of that day
function LL.dayItems(d)
    local out={}
    local left={}
    local key=type(d)=="table" and d.key
    if key then
        for _,l in ipairs(LL.lots()) do
            local k=LL.dayKey(tonumber(l.at) or 0)
            if k==key or (#tostring(key)==7 and k:sub(1,7)==key) then
                local id=tonumber(l.id);if id then left[id]=(left[id] or 0)+(tonumber(l.r) or 0) end
            end
        end
    end
    for id0,it in pairs(type(d)=="table" and type(d.items)=="table" and d.items or {}) do
        local id=tonumber(id0)
        local u,paid=tonumber(it.u) or 0,tonumber(it.paid) or 0
        local s,rev=tonumber(it.soldU) or 0,tonumber(it.knownRev) or tonumber(it.rev) or 0
        local sent=tonumber(it.sentU) or 0
        local dep=(tonumber(it.depPaid) or 0)-(tonumber(it.depBack) or 0)
        local profit=rev-(tonumber(it.cost) or 0)-dep
        if u>0 or s>0 or sent>0 or math.abs(profit)>=1 then
            out[#out+1]={id=id,u=u,paid=paid,s=s,rev=rev,cost=tonumber(it.cost) or 0,profit=profit,done=profit,later=0,
                pend=0,ah=0,sent=sent,left=left[id] or 0,dep=dep,adj=tonumber(it.adjU) or 0}
        end
    end
    table.sort(out,function(a,b)
        if (a.s>0)~=(b.s>0) then return a.s>0 end
        if a.profit~=b.profit then return a.profit>b.profit end
        return (a.id or 0)<(b.id or 0)
    end)
    return out
end
-- what is still to sell, per object: units and cost (the lots) and where the
-- buyer has them (last reading) and what is missing (cuadre)
function LL.leftView()
    local out={}
    local p=P()
    local c=p.sniperChar and type(LL.where().chars[p.sniperChar])=="table" and LL.where().chars[p.sniperChar] or nil
    local gap=type(p.realityGap)=="table" and p.realityGap or {}
    for id,o in pairs(LL.unsold()) do
        if o.units>0 then
            local where={}
            if c then
                local function add(label,n) n=tonumber(n) or 0;if n>0 then where[#where+1]={label,n} end end
                add(AKZ_L"bolsas y banco",type(c.bags)=="table" and c.bags[id]);add(AKZ_L"correo",type(c.mail)=="table" and c.mail[id])
                add(AKZ_L"subasta",type(c.ah)=="table" and c.ah[id]);add(AKZ_L"vendidas sin cobrar",type(c.sold)=="table" and c.sold[id])
            end
            local g=gap[id]
            out[#out+1]={id=id,units=o.units,cost=o.cost,ah=0,where=where,missing=g and g.n or nil,have=g and g.have or nil}
        end
    end
    table.sort(out,function(a,b) return a.cost>b.cost end)
    return out
end
-- the buyer's last session with its gold: is it what the sales, purchases
-- and deposits say? (other = repairs, vendor, postage, gold sent...)
function LL.lastGoldCheck()
    local best
    for _,s in ipairs(type(P().goldSessions)=="table" and P().goldSessions or {}) do
        if s.gold24 and tonumber(s.goldStart) and tonumber(s.goldEnd) and (not best or (tonumber(s.startedAt) or 0)>(tonumber(best.startedAt) or 0)) then best=s end
    end
    if not best then return nil end
    local real=best.goldEnd-best.goldStart
    local mail,paid,dep=tonumber(best.mailIn) or 0,tonumber(best.paid) or 0,tonumber(best.depAll) or 0
    return {s=best,real=real,mail=mail,paid=paid,dep=dep,other=real-(mail-paid-dep)}
end

end)()
