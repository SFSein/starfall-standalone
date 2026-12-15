-- The final packed payload, D415 Net/MsgWaiter and stock client caches.
local case, login, menu, drain, path, read, waiter, warnings = ...
local first = case == "packed-market"
local now = 1797300000
os.time = function() return now end
local json = require("StandaloneJson")
local function saved() return json.decode(read(path.."profile.json")) end
local function check()
  drain()
  local trace = read(path.."diagnostics/lua.log")
  assert(not trace:find("%-error") and #waiter.waitMsgTable == 0, trace)
end
local function send(name, req)
  local received
  Net.Send(name, req or {}, function(r) received=r end)
  check()
  assert(received, name.." did not complete")
  return received
end

RED_DOT_DATA_TYPE.SHOP, RED_DOT_DATA_TYPE.PASSPORT = 9, 10
WindowMsgEnum.ShopWindow, WindowMsgEnum.Passport, WindowMsgEnum.ActivityCasket = {}, {}, {}
-- Stock success broadcasts include all activity variants of PassportWindow.
setmetatable(WinResConfig, {__index=function(_, key) return {name=key} end})
function OpenWindow(_, _, _, callback, done)
  if type(callback) == "function" then callback() end
  if type(done) == "function" then done() end
end
GetItemTips = require("GetItemTips")
for _, name in ipairs({"ShopData","ShopMgr","ShopService","PassportData","PassportMgr","PassportService"}) do
  require(name)
end
ShopService.Init()
PassportService.Init()
login.OnShowAnimationEnd()
if first then
  menu.create("A")
  menu.create("B")
end
menu.click("slot-1")
menu.choose()
check()
assert(ActorMgr.necessaryInfoSuccess)
local function refresh()
  send("PurchaseGetReq")
  send("GetGiftInfoReq")
  send("GetAgreementInfoReq")
  send("GetAllRecommendImgReq", {onlyOnShelf=true})
  send("GetPurchaseProductsReq", {productTypes={1,2,3,4,6,7,8,11}})
  send("GetBattlePassInfoReq")
  assert(#ShopData.RecommendInfo==2 and #ShopData.productInfo[11]==74)
  assert(PassportData.infoArr[1].passPortId==70040280)
end
refresh()
local function count(id) return ActorData.GetItemCount(id) end
if first then
  assert(not ShopData.isBought and count(21000002)==0)
  local before = read(path.."profile.json")
  Net.Send("FashionBuyReq", {buyFashionId=12001393, price=0})
  check()
  assert(read(path.."profile.json")==before and warnings[#warnings]=="物品数量不足")
  send("PurchaseBuyReq",{id=25000002})
  assert(count(21000002)==10 and ShopData.isBought and warnings[#warnings]=="单机模拟购买成功，未扣款")
  send("PurchaseBuyReq",{id=25000002})
  assert(count(21000002)==16)
  send("FashionBuyReq",{buyFashionId=12001393, price=0})
  assert(count(21000002)==1 and ShopData.GetProductInfoById(12001393).owned)
  local stamp = saved().profile.unboundFashions["12001393"]
  assert(stamp==now and send("GetAllCardFashionReq").ownFashions[12001393]==now)
  Net.Send("FashionBuyReq",{buyFashionId=12001393})
  check()
  assert(warnings[#warnings]=="已拥有该衣装" and count(21000002)==1)
  send("PurchaseBuyReq",{id=25000382})
  send("PurchaseBuyReq",{id=25000384})
  refresh()
end
-- Upgrading to black grants six crystals in addition to the levels.
assert(count(21000002)==7 and ShopData.GetProductInfoById(12001393).owned)
assert(ShopData.isBought and ShopData.limitRecord[25000002]==2)
assert(PassportData.infoArr[1].isUnLock and PassportData.infoArr[1].lv==10)
local intact = read(path.."profile.json")
menu.attach()
menu.click("manage-saves")
menu.click("slot-2")
menu.choose()
menu.click("confirm")
login.OnShowAnimationEnd()
check()
refresh()
assert(not ShopData.isBought and not ShopData.GetProductInfoById(12001393).owned)
assert(not PassportData.infoArr[1].isUnLock and PassportData.infoArr[1].lv==0)
assert(count(21000002)==0 and intact==read(path.."profile.json"))
