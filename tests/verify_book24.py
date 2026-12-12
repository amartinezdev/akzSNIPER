"""akzSNIPER: el libro (solo el personaje comprador) y la ganancia estimada.

En directo: compra, venta del comprador (FIFO hasta que no queden lotes), venta de
otro personaje (no cuenta), envío por correo (sin beneficio), depósito, comprador
desconocido, cuadre contra la realidad y del oro; ganancia estimada (vendido,
en subasta, sin publicar), el Historial y el idioma inglés.

Corre con lupa (Lua 5.1) o, si no está, con texlua (Lua 5.3 + compatibilidad).
"""
from pathlib import Path
import subprocess, sys, shutil, tempfile, os

ROOT = Path(__file__).resolve().parents[1]

COMPAT = r'''
unpack=unpack or table.unpack
loadstring=loadstring or load
table.getn=table.getn or function(t) return #t end
wipe=wipe or function(t) for k in pairs(t) do t[k]=nil end return t end
if _VERSION~="Lua 5.1" then
  local fmt=string.format
  string.format=function(f,...)
    local a=table.pack(...);local i=0
    for spec in tostring(f):gmatch("%%[-+ #0]*%d*%.?%d*([%a%%])") do
      if spec~="%" then i=i+1
        if (spec=="d" or spec=="i" or spec=="x" or spec=="X" or spec=="c") and type(a[i])=="number" then a[i]=math.floor(a[i]) end
      end
    end
    return fmt(f,table.unpack(a,1,a.n))
  end
end
format=string.format
'''

TEST = r'''
local ROOT=...
local fails=0
local function check(ok,what) if ok then print("ok   "..what) else fails=fails+1;print("FAIL "..what) end end
local function near(a,b,tol) return math.abs((a or 0)-(b or 0))<=(tol or 1) end
local function load(mock)
  dofile(ROOT.."/tests/mock_wow.lua")
  mock()
  for line in io.lines(ROOT.."/akzSNIPER.toc") do
    line=line:gsub("\r","")
    if line:match("%.lua$") then assert(loadfile(ROOT.."/"..line:gsub("\\","/")))() end
  end
end
local NOWT=1796625000
local function baseMock(name,surname,money)
  time=function() return NOWT end
  date=function(f,t) return os.date(f,t or NOWT) end
  UnitName=function() return name,surname end
  GetMoney=function() return money end
  GetItemCount=function() return 0 end
end
local MSG={}
local function chat() DEFAULT_CHAT_FRAME={AddMessage=function(_,m) MSG[#MSG+1]=m end} end
local function pew() for _,f in ipairs(FRAMES) do if f.events and f.events.PLAYER_ENTERING_WORLD and f.scripts.OnEvent then f.scripts.OnEvent(f,"PLAYER_ENTERING_WORLD") end end end

-- ===================================================== 2. live =======
load(function() baseMock("Nim","Compra",1000000);akzSNIPERDB={v2={state="running",total0=1000000},v2firstLoad=true,v21=true,v22=true,v23=true,v231=true,v24=true,
  bookV2=true,bookV3=true,bookV4=true,bookV5=true,bookV6=true,v2fix1=true} end)
MSG={};chat()
Fire("ADDON_LOADED","akzSNIPER");pew()
LL=AKZ_LL;p=akzSNIPERDB
check(p.sniperChar==nil,"sin datos: comprador desconocido")
check(p.language=="es" and p.langV==1,"una instalación de antes de 3.0.0 sigue en español")
check(SlashCmdList.AKZCOMPRADOR==nil,"sin comando: el comprador es quien compra con akzSNIPER")
check(LL.bookSaleMail(1)==false,"sin comprador no se apunta ninguna carta")
-- market prices seen (Wool): 8 quotes, 75th percentile = 310 (7th of 8)
p.priceLog={[2592]={}}
for i,v in ipairs({250,260,270,280,290,300,310,320}) do p.priceLog[2592][i]={NOWT-3000+i*60,v} end
-- a purchase makes the buyer
LL.recordSessionBuy({serverSucceeded=true,id=2592,quantity=100,unit=200,total=20000})
check(LL.marketPrice(2592)==310,"precio de mercado = percentil 75 de lo visto en 3 h (310)")
local e0=LL.sessionEstimate(LL.goldSessionRec)
check(e0.profit==math.floor(100*310*.95-20000+.5) and e0.held==100,"GANANCIA ESTIMADA al comprar: 100 x 310 x 0,95 - 20000 = +9450 ("..tostring(e0.profit)..")")
check(p.sniperChar=="Nim Compra","comprar con akzSNIPER fija el comprador")
NOWT=NOWT+60
LL.recordSessionBuy({serverSucceeded=true,id=2592,quantity=50,unit=300,total=15000})
check(LL.sniperUnits(2592)==150,"150 Wool en lotes")
-- a deposit on the buyer
C_Item=C_Item or {};C_Item.GetItemID=function() return 2592 end
C_AuctionHouse.CalculateCommodityDeposit=function() return 300 end
LL.notePosting({},3,150,400)
local today=LL.dayKey(NOWT)
check(near(p.days[today].depPaid,300),"depósito de la publicación: en el día de los lotes")
-- a sale of the buyer: 120 at 4s (net 45600) from the oldest lots
LL.recordSale(2592,"Wool Cloth",120,45600,"correo",48000,240,NOWT)
check(LL.sniperUnits(2592)==30,"venta de 120: quedan 30 en lotes (FIFO)")
local s=LL.goldSessionRec
check(near(s.mailIn,45840),"sesión: dinero de cartas (para el cuadre)")
-- (100 a 2s y 50 a 3s en la misma sesión son un solo lote: 35000 / 150 por unidad)
check(near(p.days[today].cost,28000),"coste FIFO: 120 x 233,33 c = 28000 ("..tostring(p.days[today].cost)..")")
-- a sale bigger than the lots: the rest is "sin lote"
LL.recordSale(2592,"Wool Cloth",50,19000,"correo",20000,0,NOWT)
check(LL.sniperUnits(2592)==0,"venta de 50 con 30 en lotes: 30 del sniper, 20 sin lote")
check(p.salesLog[#p.salesLog].known==30 and p.salesLog[#p.salesLog].mailCount==50,"carta apuntada: 30 de 50 del sniper")
-- another character: nothing
UnitName=function() return "Nim","Farmeo" end
local n=#p.salesLog
LL.recordSessionBuy=LL.recordSessionBuy -- (no buy)
LL.recordSale(2592,"Wool Cloth",15,4000,"correo",4245,0,NOWT)
check(#p.salesLog==n,"venta de Nim Farmeo: no se apunta")
check(LL.goldSession(true)==nil,"Nim Farmeo no abre sesiones del sniper")
LL.notePosting({},3,10,400)
check(near(p.days[today].depPaid,300),"publicación de Nim Farmeo: su depósito no cuenta")
-- send: back on the buyer
UnitName=function() return "Nim","Compra" end
LL.recordSessionBuy({serverSucceeded=true,id=4338,quantity=40,unit=300,total=12000})
GetSendMailItem=function(j) if j==1 then return "Mageweave Cloth",4338,nil,25 end end
LL.noteSendMail("Nim Banco")
check(LL.sniperUnits(4338)==15,"envío de 25 Mageweave a Nim Banco: salen 25 de los lotes")
local it=p.days[today].items[4338]
check(it.sentU==25 and near(it.cost,7500) and (it.soldU or 0)==0,"envío: sin ingreso, su coste resta (25 x 3s)")
check(#p.sentLog==1 and p.sentLog[1].to=="Nim Banco","envío apuntado (sentLog)")
-- reality: the book says 15 Mageweave, the buyer has 10
local c=LL.charRec()
c.mailFull=true;c.mailAt=NOWT+30;c.ahAt=NOWT+30;c.mail={};c.ah={};c.sold={}
p.lastPostAt=NOWT
GetItemCount=function(id) return id==4338 and 10 or 0 end
NOWT=NOWT+40;LL.realityCheck()
check(p.realityGap[4338] and p.realityGap[4338].n==5,"cuadre: faltan 5 Mageweave (libro 15, tiene 10)")
local lv=LL.leftView()
local m;for _,o in ipairs(lv) do if o.id==4338 then m=o end end
check(m and m.units==15 and m.missing==5,"POR VENDER: 15 (faltan 5), sin valorar")
check(LL.sniperUnits(4338)==15,"el cuadre no ajusta nada solo")
-- gold check of the session
s.goldEnd=s.goldStart-20000-15000-12000-300+45840+19000
local gc=LL.lastGoldCheck()
check(gc and near(gc.other,0),"cuadre de oro de la sesión: otros = 0")

-- ============================== 3. the estimate: sold, on the AH, not posted ===
NOWT=NOWT+86400
load(function() baseMock("Nim","Compra",1000000);akzSNIPERDB={v2={state="running",total0=1000000},sniperChar="Nim Compra",pricesPerItem=true} end)
MSG={};chat()
Fire("ADDON_LOADED","akzSNIPER")
LL=AKZ_LL;p=akzSNIPERDB
p.priceLog={[2592]={}}
for i,v in ipairs({250,260,270,280,290,300,310,320}) do p.priceLog[2592][i]={NOWT-3000+i*60,v} end
LL.recordSessionBuy({serverSucceeded=true,id=2592,quantity=100,unit=200,total=20000})
local c=LL.charRec()
c.sold={[2592]=30};c.soldPrice={[2592]=380};c.ah={[2592]=60};c.ahPrice={[2592]=400}
local e=LL.sessionEstimate(LL.goldSessionRec)
-- 30 sold at 3s80, 60 on the AH at 4s, 10 not posted at the market (3s10): all x0.95 - 20000
check(e.pend==30 and e.ah==60 and e.held==10,"30 vendidas, 60 en subasta, 10 sin publicar")
check(near(e.profit,(30*380+60*400+10*310)*.95-20000),"GANANCIA ESTIMADA = (30x380 + 60x400 + 10x310) x 0,95 - 20000 = "..tostring(e.profit))
-- the History opens and shows what is left to sell
LL.showHistory();Advance(.1)
local f=akzSNIPERHistoryFrame
check(f and f:IsShown(),"el Historial se abre")
local text=AKZ_HISTORY.PlainText(AKZ_HISTORY.Days(LL.periodView("7"),tostring,LL.dayItems,LL.leftView(),{}))
check(text:find("POR VENDER",1,true) and text:find("100",1,true),"POR VENDER: las 100 unidades")

-- ===================================================== 4. English ====
-- every Spanish text marked with AKZ_L in the code has its English entry
local missing={}
local function accents(t) return t:find("[\195][\161\169\173\179\186\177\129\137\141\147\154\145]") or t:find("\194[\191\161]") end
for line in io.lines(ROOT.."/akzSNIPER.toc") do
  line=line:gsub("\r","")
  if line:match("^akzSNIPER.*%.lua$") then
    local fh=assert(io.open(ROOT.."/"..line,"rb"));local src=fh:read("*a");fh:close()
    for raw in src:gmatch('AKZ_L"(.-[^\\])"') do
      local ok,txt=pcall(assert(loadstring('return "'..raw..'"')))
      if ok and not AKZ_LANG_EN[txt] and (accents(txt) or (" "..txt:lower().." "):find("[^%a]de[^%a]")) then missing[#missing+1]=txt end
    end
  end
end
check(#missing==0,"cada texto en español tiene su traducción: "..table.concat(missing," | "))
-- in English nothing Spanish is drawn: main window, options, profiles, history
p.language="en"
local seen={}
local set=MOCK_METHODS.SetText
MOCK_METHODS.SetText=function(self,t) if type(t)=="string" then seen[#seen+1]=t end;return set(self,t) end
check(AKZ_L("Historial")=="History" and AKZ_L("Busqueda detenida: Seleccion incompleta")=="Search stopped: Incomplete selection","AKZ_L traduce textos y motivos compuestos")
SlashCmdList.AKZSNIPER();Advance(.1)
for _,b in ipairs(FRAMES) do if b.text=="Options" and b.scripts.OnClick then b.scripts.OnClick(b);break end end
local w=akzSNIPERPreferencesFrame
check(w~=nil,"en inglés el botón Options abre las opciones")
if w then for _,t in ipairs({"compra","precios","sonidos"}) do LL.optionsTab(w,t) end end
LL.openProfiles();LL.showHistory();Advance(.1)
local spanish={}
for _,t in ipairs(seen) do if accents(t) then spanish[#spanish+1]=t end end
check(#spanish==0,"en inglés no se dibuja nada en español: "..table.concat(spanish," | "))
local en=AKZ_HISTORY.PlainText(AKZ_HISTORY.Days(LL.periodView("7"),tostring,LL.dayItems,LL.leftView(),{}))
check(en:find("UNSOLD",1,true) and not en:find("POR VENDER",1,true),"el Historial en inglés: UNSOLD")
MOCK_METHODS.SetText=set
p.language="es"
check(AKZ_L("Historial")=="Historial","en español todo sigue igual")
p.language=nil

print(fails==0 and "TODO OK" or (fails.." FALLOS"))
if fails>0 then os.exit(1) end
'''

def run_lupa():
    from lupa.lua51 import LuaRuntime
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute(COMPAT)
    lua.execute('arg={}')
    f = lua.eval('function(src,root) local fn=assert(loadstring(src));return fn(root) end')
    os.environ.setdefault('TZ', 'Europe/Madrid')
    f(TEST, str(ROOT).replace('\\', '/'))

def run_texlua():
    exe = shutil.which('texlua')
    if not exe: sys.exit('ni lupa ni texlua')
    tmp = Path(tempfile.mkdtemp())
    (tmp / 'test.lua').write_text(TEST, encoding='utf-8')
    (tmp / 'main.lua').write_text(COMPAT + '\nassert(loadfile(arg[2]))(arg[1])\n', encoding='utf-8')
    env = dict(os.environ, TZ='Europe/Madrid')
    r = subprocess.run([exe, str(tmp / 'main.lua'), str(ROOT), str(tmp / 'test.lua')], env=env)
    sys.exit(r.returncode)

if __name__ == '__main__':
    try:
        import lupa  # noqa
        run_lupa()
    except ImportError:
        run_texlua()
