local ref, root, phase = table.unpack(arg)
package.path = "runtime/?.lua;"..ref.."/?.lua;"..package.path
local json = require("StandaloneJson")
local Shop = require("StandaloneShop")
local Clock = require("StandaloneClock")
local Bootstrap = require("StandaloneBootstrap")
local Store = require("PackedStore")
local shared = {clock=Clock.new(), clockModule=Clock, shop=Shop, json=json,
  wallet=require("StandaloneWallet"), items=require("StandaloneItems"),
  rewards=require("StandaloneRewards"), members=require("StandaloneMembers"),
  energy={settle=function() return true end}}
local pb,protoc = dofile("tests/lua/music_host_pb.lua")(require("Protoc").new())
package.loaded.Protoc,package.loaded.pb = protoc,pb
Proto = require("Proto")
protoc:load(Proto.Schema)
pb.option("use_default_values")
TableData = require("TableData")

-- Windows does not atomically replace a file via os.rename. Retain each
-- predecessor inside the unique pytest directory.
if package.config:sub(1,1) == "\\" then
  local rename,seq = os.rename,0
  os.rename = function(src,dst)
    if rename(src,dst) then return true end
    seq = seq+1
    assert(rename(dst,root.."/"..phase..seq))
    return rename(src,dst)
  end
end

local function stamp(y,m,d)
  return shared.clock:dayStartForKey(Clock.daysFromCivil(y,m,d))
end
local now,seq = stamp(2026,12,15),0
local store,snapshot,session = nil,nil,{}
local function open(slot)
  store = Store.new(root,json,nil,nil,Shop.valid,nil,slot)
  snapshot = assert(store:beginSession(assert(store:load()).revision,now))
end
function session:transact(key,request,apply)
  return store:transact(snapshot.revision,key,request,apply,snapshot.session)
end
local function balance(item)
  return shared.items.count(snapshot.profile.items,item)
end
local function bind()
  local replies = {}
  Bootstrap.bind(replies,snapshot,json,{Shop},shared)
  return replies
end
local function call(name,req,why,repeatSeq)
  local before = snapshot.revision
  seq = seq+1
  local result,err,_,saved = bind()[name](req,{session=session,sequence=repeatSeq or seq,now=now})
  if why then
    assert(not result and err == why, name.." expected "..why.." got "..tostring(err))
    assert(assert(store:load()).revision == before)
    return
  end
  assert(result,name.." failed "..tostring(err))
  if saved then assert(saved.revision == before+1) snapshot = saved end
  return result
end

-- Keep D415's services, schema, data cache, item tip conversion and sorting.
-- Only replace the transport and the FairyGUI side of the window boundary.
local handlers,popup,refresh = {},nil,0
local function push(name,data)
  local decoded = pb.decode(name,pb.encode(name,data))
  assert(handlers[name],name)(decoded)
  return decoded
end
Net = {
  AddListener=function(name,cb) handlers[name]=cb end,
  Send=function(name,req,cb)
    local result = call(name,req)
    local decoded = push(Proto.MsgNameByID[Proto.MsgIdByName[name]+100000],result)
    if cb then cb(decoded) end
  end,
}
WinResConfig = {ShopWindow={name="shop"}, AbyssShopWindow={name="abyss"}, GetItemTipsWindow={name="items"}, LotteryPaintingShowWindow={name="card"}}
WindowMsgEnum = {ShopWindow={REFRESH_NUM=1},AbyssShopWindow={REFRESH_SHOP=2}}
UIMgr = {IsWindowOpen=function(_,name) return name == "shop" end,
  SendWindowMessage=function(_,name,msg)
    if name == "shop" then assert(msg == 1) refresh = refresh+1
    else assert(name == "abyss" and msg == 2) end
  end}
GetItemTips = require("GetItemTips")
function OpenWindow(name,_,list)
  assert((name == "items" or name == "card") and #list > 0)
  popup = list
end
LoginData = {GetCurServerTime=function() return now end}
FEATURE_ENUM = {WORLD_BOSS=13001}
EnterClampUtil = {WhetherToEnter=function(id)
  return snapshot.profile.actor.level >= TableData.GetConfig(id,"BaseFeature").level
end}
require("ShopData")
require("ShopService")
package.loaded.Shop_ShopWindowByName = true
local window = require("ShopWindow")
local function read()
  ShopService.GetShopInfoReq({1,2,7})
  return ShopData.shopInfo
end
local function stock(kind,grid)
  for _,row in ipairs(ShopData.shopInfo[kind].goods) do
    if row.gridId == grid then return row.boughtNum end
  end
end

-- Run the real quantity and confirm callbacks, including the service's
-- close-on-success path. Generated FairyGUI controls are plain event sinks.
local function buyMaximum(goodsId,price,total)
  local function idle() end
  local function node()
    return setmetatable({Set=function(self,fn) self.click=fn end}, {
      __index=function(t,k) local child=node() t[k]=child return child end})
  end
  local ui,closed = node(),false
  package.loaded.Message_TokensTipsWindowByName = true
  GetMessage_TokensTipsWindowUis=function() return ui end
  WinResConfig.ShopTokensTipsWindow={name="confirm"}
  UIMgr.CloseWindow=function(_,name) assert(name=="confirm") closed=true end
  SoundUtil,SOUND_EVENT_ENUM={PlayUISfx=idle},{}
  LongPressGesture={GetLongPressGesture=node}
  ActorData={GetItemCount=balance}
  ShopMgr={GetLookDetailsBtn=function() return nil,{} end}
  UIUtil={SetText=idle, SetIconById=idle, SetBtnText=idle, GetResUrl=tostring}
  ChangeController,ChangeUIController=idle,idle
  Mathf,GetPreciseDecimal={FloorToInt=math.floor},math.floor
  T=tostring
  Split=function(text) return {text:match("^(%d+):(%d+):(%d+)$")} end
  require("ShopTokensTipsWindow").OnInit({
    argTable={goodsId}, SetViewAsync=function(_,_,_,ready) ready({Center=idle}) end})
  local modal=ui.Main.TokensTips.TokensTipsMain
  assert(modal.Price.Price1.PriceTxt.text==price)
  modal.NumberStrip.MaxBtn.onClick.click()
  assert(modal.Buy.AllPrice.NumberTxt.text==total)
  modal.Buy.SureBtn.onClick.click()
  assert(closed)
end

open(1)
local single, batch = "BuyShopGoodsReq","BuySealShopGoodsReq"
local one,seal,other = {gridId=23010101,num=5},{gridId=23010701,num=2},{gridId=23010702,num=1}
local decCard = {gridId=23010357,num=1}
local direct
Shop.bind({},snapshot.profile,function(name,fn)
  if name == single then direct=fn end
end,json,shared)
if phase == "reopen" then
  read()
  assert(stock(1,one.gridId)==5 and balance(21000201)==300 and balance(21100004)==12)
  assert(stock(2,decCard.gridId)==1 and balance(21000202)==330 and #snapshot.profile.cards==5)
  assert(snapshot.profile.cards[5].cardId==10000131)
  call(single,one,"SHOP_LIMIT")
  open(2)
  local basic = read()
  assert(#window.GetTokenData()==2 and not basic[7].isOpen and #basic[7].goods==0)
  assert(stock(1,one.gridId)==0 and balance(21000201)==600 and balance(21100004)==0)
  call(single,{gridId=23010901,num=1},"SHOP_CLOSED")
  call(batch,{bought={seal}},"SHOP_CLOSED")
  open(1)
  read()
  ShopData.curShopType=2
  now = stamp(2027,1,1)-1
  assert(not window.CanRefresh() and stock(2,decCard.gridId)==1)
  now = now+1
  assert(window.CanRefresh())
  Shop.refresh(bind(),now,push)
  assert(refresh==1 and stock(2,decCard.gridId)==nil and stock(2,23010301)==0)
  assert(stock(1,one.gridId)==0 and stock(7,23011107)==0)
  call(single,decCard,"SHOP_CLOSED")
  ShopService.BuyShopGoodsReq(one.gridId,1)
  assert(stock(1,one.gridId)==1 and balance(21000201)==240)
  now = stamp(2026,12,30)
  read()
  assert(stock(1,one.gridId)==1 and not stock(2,decCard.gridId))
  now = stamp(2027,1,5)
  Shop.refresh(bind(),now,push)
  assert(refresh==3 and stock(7,23011108)==0 and not stock(7,23011107))
  now = stamp(2027,2,5)
  read()
  assert(stock(7,23011101)==0 and stock(2,23010303)==0)
  -- The February rerun contains the very member bought in December.
  ShopService.BuyShopGoodsReq(23010303,1)
  assert(#snapshot.profile.cards==5 and balance(21000202)==142 and stock(2,23010303)==1)
  assert(balance(21070131)==1 and #popup==2)
  -- Fully awakened or five fragments in stock both use change_item_full.
  -- The 28-star refund cannot finance a shortfall on the 200-star price.
  for _,grade in ipairs({0,5}) do
    for _,cost in ipairs({199,200}) do
      local p = json.decode(json.encode(snapshot.profile))
      p.cards[5].grade = grade
      local fragments = grade==0 and 5 or 1
      shared.items.stack(p.items,21070131).count = fragments
      shared.items.stack(p.items,21000202).count = cost
      local result,err = direct(p,{gridId=23010321,num=1},nil,function() return 1000 end,stamp(2027,11,5))
      if cost<200 then assert(not result and err=="ITEM_NOT_ENOUGH")
      else
        assert(result and #result.goods==1 and shared.items.count(p.items,21000202)==28)
        assert(#p.cards==5 and shared.items.count(p.items,21070131)==fragments)
      end
    end
  end
  Shop.repeatRotations=false
  local closed = read()
  assert(#closed[2].goods==38 and #closed[7].goods==20)
  print("SHOP_OK reopen")
  return
end

assert(Shop.valid(snapshot.profile,json))
for _,bad in ipairs({'[]','{"schema":2,"purchases":{}}','{"schema":1,"purchases":[]}',
    '{"schema":1,"purchases":{"01":{"period":1,"count":2}}}',
    '{"schema":1,"purchases":{"23010101":{"period":1,"count":-1}}}'}) do
  assert(not Shop.valid({shop=json.decode(bad)},json))
end
-- Exercise each price twice on isolated drafts. No grants or limits from
-- these cases carry over to the persisted slot scenarios below.
local function checkPrice(row,goods,when)
  local currency,amount = goods.sell_price:match("^1:(%d+):(%d+)$")
  local kind,id,n = goods.item:match("^([12]):(%d+):(%d+)$")
  currency,amount,id,n = tonumber(currency),tonumber(amount),tonumber(id),tonumber(n)
  if kind=="2" then assert(n==1 and window.GetLimitNum(row.gridId)==1,row.gridId) end
  for delta=-1,0 do
    local p = json.decode(json.encode(snapshot.profile))
    local wallet = assert(shared.items.stack(p.items,currency))
    wallet.count = amount+delta
    local old,uid = shared.items.count(p.items,id),1000
    local function allocate() uid=uid+1 return uid end
    local result,err = direct(p,{gridId=row.gridId,num=1},nil,allocate,when)
    if delta<0 then
      assert(not result and err=="ITEM_NOT_ENOUGH" and not p.shop, row.gridId)
      assert(shared.items.count(p.items,currency)==amount-1)
    else
      assert(result and #result.goods>0, tostring(row.gridId).." "..tostring(err))
      assert(shared.items.count(p.items,currency)==0 and p.shop.purchases[tostring(row.gridId)].count==1)
      if kind=="1" then assert(shared.items.count(p.items,id)==old+n, id)
      else assert(#p.cards==5 and p.cards[5].cardId==id and p.cards[5].cardUid>1000, id) end
    end
  end
end

-- Sweep every dated grid, including the first and last original months.
local seen,count = {},0
for i=0,29 do
  local year,month = 2024+(7+i)//12,1+(7+i)%12
  local all = bind().GetShopInfoReq({types={1,2,7,5,6}},{now=stamp(year,month,15)})
  for _,view in ipairs(all.shopList) do
    assert(view.isOpen)
    for _,row in ipairs(view.goods) do
      local goods = TableData.GetConfig(row.goodsId,"BaseShopPool")
      assert(row.unlocked and row.gridId==goods.grid_id and row.nextRefreshTime==view.nextRefreshTime)
      assert(goods.sell_price:match("^1:%d+:%d+$") and goods.item:match("^[12]:%d+:%d+$"))
      if not seen[row.gridId] then
        checkPrice(row,goods,stamp(year,month,15))
        count,seen[row.gridId] = count+1,true
      end
    end
  end
end
assert(count==158,count)
local views = read()
assert(#views[1].goods==17 and #views[2].goods==40 and #views[7].goods==21)
assert(#window.GetTokenData()==3 and window.GetLimitNum(one.gridId)==5)
assert(views[1].nextRefreshTime==stamp(2027,1,1) and views[7].nextRefreshTime==stamp(2027,1,5))
ShopData.curShopType=1
window.SortGoods()
assert(views[1].goods[1].gridId==one.gridId)
call("GetShopInfoReq",{types={1,1}},"INVALID_SHOP")
call(single,{gridId=23010355,num=1},"SHOP_CLOSED")
call(single,{gridId=decCard.gridId,num=2},"SHOP_LIMIT")
call(single,{gridId=23010506,num=1},"SHOP_CLOSED")
call(single,{gridId=23010101,num=6},"SHOP_LIMIT")
for _,num in ipairs({0,-1,1.5,"1",0x80000000}) do
  call(single,{gridId=23010101,num=num},"INVALID_SHOP")
end
call(single,{gridId=23010201,num=61},"ITEM_NOT_ENOUGH")
buyMaximum(23110101,60,300)
local paidSeq = seq
assert(refresh==1 and popup and stock(1,one.gridId)==5 and balance(21100004)==5 and balance(21000201)==300)
call(single,one,"SHOP_REPLAY",paidSeq)
call(single,one,"SHOP_LIMIT")
ShopService.BuyShopGoodsReq(23010201,7)
assert(window.GetLimitNum(23010201)==-1 and balance(21100004)==12 and balance(21000202)==530)
ShopService.BuyShopGoodsReq(decCard.gridId,1)
assert(#snapshot.profile.cards==5 and balance(21000202)==330 and popup[1].item.itemId==10000131)
call(single,decCard,"SHOP_LIMIT")
call(batch,{bought={}},"INVALID_SHOP")
call(batch,{bought={seal,seal}},"INVALID_SHOP")
call(batch,{bought={seal,one}},"SHOP_CLOSED")
call(batch,{bought={seal,{gridId=23010702,num=6}}},"SHOP_LIMIT")
call(batch,{bought={{gridId=23010701,num=5},{gridId=23010702,num=5},{gridId=23010703,num=5}}},"ITEM_NOT_ENOUGH")
assert(balance(21000025)==600 and balance(21174101)==0)
ShopService.BuySealShopGoodsReq({seal,other})
assert(balance(21000025)==450 and balance(21174101)==2 and balance(21174201)==1)
assert(stock(5,seal.gridId)==2)
now = now+86400
ShopService.GetShopInfoReq({5,6})
assert(stock(5,seal.gridId)==0 and stock(1,one.gridId)==5)
print("SHOP_OK exchange")
