local root, reference, step = table.unpack(arg)
package.path = "runtime/?.lua;" .. reference .. "/?.lua;" .. package.path
local json, Clock = require("StandaloneJson"), require("StandaloneClock")
local Purchase, Bootstrap = require("StandalonePurchase"), require("StandaloneBootstrap")
local shared = {clock=Clock.new(), clockModule=Clock, purchase=Purchase, json=json,
  passport=require("StandalonePassport"), members=require("StandaloneMembers"),
  rewards=require("StandaloneRewards"), wallet=require("StandaloneWallet"),
  items=require("StandaloneItems"), energy={settle=function() return true end}}
shared.passport.install(nil, shared)
local pb, parser = dofile("tests/lua/music_host_pb.lua")(require("Protoc").new())
package.loaded.pb, package.loaded.Protoc = pb, parser
Proto, TableData = require("Proto"), require("TableData")
parser:load(Proto.Schema)
pb.option("use_default_values")
local file = assert(io.open("config/local-seed.json", "rb"))
local seed = json.decode(file:read("a"))
file:close()
if package.config:sub(1,1) == "\\" then
  local rename, serial = os.rename, 0
  os.rename = function(src, dst)
    if rename(src, dst) then return true end
    serial = serial + 1
    assert(rename(dst, root.."/"..step..serial))
    return rename(src, dst)
  end
end
local store = require("PackedStore").new(root, json, seed, nil, function(p, codec)
  return Purchase.valid(p, codec) and shared.passport.valid(p, codec)
    and shared.rewards.valid(p, codec) and shared.items.valid(p, codec)
end)
local snapshot = assert(store:load())
local monday, day = 1797195600, 86400
local session, seq, now = {}, step=="first" and 0 or 1000, monday
function session:transact(key, params, fn)
  return store:transact(snapshot.revision, key, params, fn, snapshot.session)
end

local handlers, opened = {}, nil
local confirmations = 0
FloatTipsUtil = {ShowWarnTips=function(text)
  assert(text=="单机模拟购买成功，未扣款")
  confirmations = confirmations+1
end}
Net = {AddListener=function(name, fn) handlers[name]=fn end}
LoginData = {GetCurServerTime=function() return now end}
SDKManager = {UseSDK=false}
RedDotMgr, RED_DOT_DATA_TYPE = {UpdateNode=function() end}, {SHOP=1}
WinResConfig = setmetatable({}, {__index=function(_, k) return {name=k} end})
WindowMsgEnum = {ShopWindow={}, Passport={}, ActivityCasket={}}
UIMgr = {SendWindowMessage=function() end}
GetItemTips = require("GetItemTips")
function OpenWindow(name, _, items, callback, done)
  opened = name
  if name=="GetItemTipsWindow" then
    assert(#items>0)
    if done then done() end
  elseif name=="ClothesGetShowWindow" and callback then
    callback()
  end
end
function table.contain(list, value)
  for _, v in pairs(list) do if v==value then return true end end
  return false
end
require("ShopData")
require("ShopService")
require("ShopMgr")
ShopService.Init()
package.loaded.Shop_ShopWindowByName = true
local window = require("ShopWindow")

local function call(name, req, failure, retry)
  local replies = {}
  Bootstrap.bind(replies, snapshot, json, {Purchase}, shared)
  assert(not replies.CreatePayOrderReq and not replies.CancelPayOrderReq)
  seq = seq+1
  local before = snapshot.revision
  local r, code, after, saved = assert(replies[name], name)(req or {},
    {session=session, sequence=retry or seq, now=now})
  if failure then
    assert(not r and code == failure, name.." expected "..failure.." got "..tostring(code))
    assert(store:load().revision == before)
    return
  end
  assert(r, name.." failed "..tostring(code))
  if saved then snapshot = saved end
  if retry then assert(saved.replayed and saved.revision==before) end
  local rsp = assert(rawget(Proto.MsgNameByID, assert(rawget(Proto.MsgIdByName, name), name)+100000))
  local decoded = pb.decode(rsp, pb.encode(rsp, r))
  assert(handlers[rsp], rsp)(decoded)
  if after then after() end
  return decoded
end
function Net.Send(name, req, callback)
  local value = call(name, req)
  if callback then callback(value) end
end
local function balance(id) return shared.items.count(snapshot.profile.items, id) end
local function buy(id, err, retry) return call("PurchaseBuyReq", {id=id}, err, retry) end
local function claimMonth(err) return call("MonthCardDailyRewardReq", {cardType=1}, err) end
local function gift(id, err) return call("BuyGiftReq", {giftId=id}, err) end
local function unlock(season, reward, err)
  return call("RewardAgreementReq", {season=season, rewardId=reward}, err)
end
local function firstGift(err) return call("GetGiftRewardReq", {gitfId=27000100, stepId=0}, err) end
local function weekly(err) return call("FetchWeekPayRewardReq", {rewardType=0}, err) end

call("PurchaseGetReq")
call("GetGiftInfoReq")
call("GetAgreementInfoReq")
local offers = call("GetAllRecommendImgReq", {onlyOnShelf=true})
assert(#offers.infos==2 and ShopData.RecommendInfo[1].jumpTargets[1]=="3:25000101")
assert(offers.infos[1].images[1]=="UIBackGround:Shop_1000" and offers.infos[1].endStamp==-1)
assert(offers.infos[2].images[1]=="PassportPic:PassportBanner_1028")
assert(offers.infos[2].jumpTargets[1]=="6:25000382" and offers.infos[2].endStamp>now)
local listing = call("GetPurchaseProductsReq", {productTypes={1,2,3,4,6,7,8,11,12}})
assert(#ShopData.productInfo[1]==6 and #ShopData.productInfo[2]==1 and #ShopData.productInfo[3]==22)
assert(#ShopData.productInfo[11]==74 and #ShopData.productInfo[8]==1 and not ShopData.productInfo[12])
assert(#ShopData.productInfo[4]==1 and ShopData.productInfo[4][1].id==25000382)
assert(#listing.shopLabels==0 and #ShopData.agreementInfo.datas==1)
assert(ShopData.GetProductInfoById(12001703) and not ShopData.GetProductInfoById(12001164))
assert(not ShopData.GetProductInfoById(25000675))
if step=="first" then
  local outfits = 0
  for _, product in ipairs(ShopData.productInfo[11]) do
    local outfit = shared.rewards.fashionProduct(product.id)
    if outfit.shop_type == 1 then
      local price = assert(tonumber(outfit.cost[1]:match("^1:21000002:(%d+)$")))
      local p, uid = json.decode(json.encode(seed)), 1000
      local function allocate() uid=uid+1 return uid end
      local function buyClothes()
        local result, err
        shared.rewards.bind({},p,function(name, apply)
          if name=="FashionBuyReq" then
            result, err = apply(p,{buyFashionId=outfit.id,price=0},nil,allocate,now)
          end
        end,json,shared)
        return result, err
      end
      assert(shared.items.grant(p.items,21000002,price,p.actor.uin,allocate))
      assert(buyClothes().buyFashionId==outfit.id)
      assert(shared.items.count(p.items,21000002)==0 and shared.rewards.ownsFashion(p,outfit.id))
      local _, err = buyClothes()
      assert(err=="FASHION_OWNED")
      -- Before recruitment a purchased outfit is visible in the global
      -- wardrobe, but the purchase must not add the member.
      assert(#p.cards==#seed.cards)
      local member = assert(shared.members.acquire(p,outfit.card_id,allocate))
      assert(member.ownFashionIds[tostring(outfit.id)]==now and not p.unboundFashions)
      assert(shared.rewards.ownsFashion(p,outfit.id) and not p.purchase)
      outfits=outfits+1
    end
  end
  assert(outfits==17)
  for _, raw in ipairs({'[]','{"0":123}', '{"12001393":0}', '{"12001393":false}'}) do
    assert(not shared.rewards.valid({unboundFashions=json.decode(raw)},json))
  end
  assert(snapshot.profile.actor.level==3 and not snapshot.profile.purchase)
  assert(not ShopData.isBought and #ShopData.canRewards==0 and balance(21000002)==0)
  assert(#window.GetGiftDataByType(1)==12 and #window.GetGiftDataByType(2)==14)
  -- Exercise every price tier, pack and cash outfit on disposable drafts.
  local tested = 0
  for _, item in ipairs(listing.list) do
    local id = item.id
    if item.productType==11 then id = shared.rewards.fashionProduct(id).product_id end
    if id and item.productType~=7 then
      local draft, uid = json.decode(json.encode(seed)), 1000
      local grant, reason = Purchase.buy(draft, id, shared, function() uid=uid+1 return uid end, now)
      assert(grant, id.." failed "..tostring(reason))
      assert(Purchase.valid(json.decode(json.encode(draft)),json))
      if item.productType==11 then assert(shared.rewards.ownsFashion(draft,item.id)) end
      if item.productType==6 then assert(draft.passport.level==10 and draft.passport.tier==2) end
      tested = tested+1
    end
  end
  assert(tested==89)
  buy(25000675, "PURCHASE_LOCKED")
  buy(25000301, "PURCHASE_LOCKED")
  buy(25000384, "PURCHASE_LOCKED")
  buy(25000402, "PURCHASE_LOCKED")
  buy(25000801, "PURCHASE_LOCKED")
  firstGift("PURCHASE_LOCKED")
  claimMonth("PURCHASE_LOCKED")
  gift(27000402, "PURCHASE_LOCKED")
  gift(27000401)
  gift(27000402)
  gift(27000403, "PURCHASE_LOCKED")
  gift(27000301)
  gift(27000502)
  gift(27000502, "PURCHASE_LIMIT")
  assert(not ShopData.isBought and balance(21000001)==1640)
  local old = seq+1
  local done = false
  ShopMgr.BuyProduct(25000002, function() done = true end)
  assert(done and balance(21000002)==10 and ShopData.isBought)
  assert(ShopData.limitRecord[25000002]==1 and ShopData.canRewards[1]==27100101)
  buy(25000002)
  assert(balance(21000002)==16)
  buy(25000002, nil, old)
  assert(ShopData.limitRecord[25000002]==2 and balance(21000002)==16 and confirmations==2)
  assert(#firstGift().goods==2)
  firstGift("PURCHASE_CLAIMED")
  weekly()
  assert(ShopData.weekPayInfo.rechargeReward==30 and balance(21000023)==2)
  weekly("PURCHASE_CLAIMED")
  assert(ShopData.agreementInfo.curDay==1)
  unlock(70820001,70821021,"PURCHASE_CLAIMED")
  unlock(70820001,70821012,"PURCHASE_CLAIMED")
  unlock(70820101,0,"PURCHASE_LOCKED")
  buy(25000401)
  buy(25000401,"PURCHASE_LIMIT")
  call("GetAgreementInfoReq")
  assert(#ShopData.agreementInfo.datas[1].openList==2)
  assert(#unlock(70820001,0).rewards==2)
  unlock(70820001,0,"PURCHASE_CLAIMED")
  buy(25000101)
  assert(opened=="MonthGetWindow" and ShopData.monthCardDay[1]==31 and ShopMgr.CheckMonthCardDay(true))
  local opal, herbs = balance(21000001), balance(21110003)
  claimMonth()
  assert(not ShopMgr.CheckMonthCardDay(true) and balance(21000001)==opal+150 and balance(21110003)==herbs+2)
  buy(25000101)
  claimMonth("PURCHASE_CLAIMED")
  assert(ShopData.monthCardDay[1]==62)
  buy(25000101, "PURCHASE_LIMIT")
  buy(25000211)
  buy(25000211, "PURCHASE_LIMIT")
  buy(25000221)
  buy(25000236)
  buy(25000236)
  buy(25000236, "PURCHASE_LIMIT")
  buy(25000701)
  assert(opened=="ClothesGetShowWindow" and shared.rewards.ownsFashion(snapshot.profile,12001703)
    and ShopData.GetProductInfoById(12001703).owned)
  buy(25000701, "PURCHASE_LIMIT")
  shared.limits = {[21000001]=function() return 1 end}
  buy(25000382, "ITEM_OVERFLOW")
  assert(not snapshot.profile.passport and not shared.rewards.ownsFashion(snapshot.profile,12001734))
  shared.limits = nil
  buy(25000382)
  assert(snapshot.profile.passport.tier==1 and shared.rewards.ownsFashion(snapshot.profile,12001734))
  buy(25000383,"PURCHASE_LOCKED")
  buy(25000384)
  assert(snapshot.profile.passport.tier==2 and snapshot.profile.passport.level==10 and balance(21000007)==0)
  buy(25000384,"PURCHASE_LIMIT")
else
  assert(ShopData.monthCardDay[1]==62 and ShopData.monthCardReward[1] and ShopData.isBought)
  assert(ShopData.GetProductInfoById(12001703).owned and ShopData.limitRecord[25000384]==1)
  claimMonth("PURCHASE_CLAIMED")
  now = monday + day - 1
  buy(25000211,"PURCHASE_LIMIT")
  now = now+1
  Purchase.refresh(snapshot.profile, shared, now)
  assert(not ShopData.GetGiftInfoById(27000502) and ShopData.monthCardDay[1]==61)
  assert(ShopData.canRewards[1]==27100102 and ShopData.limitRecord[25000211]==nil)
  firstGift()
  claimMonth()
  gift(27000502)
  buy(25000211)
  buy(25000101)
  assert(ShopData.monthCardDay[1]==92)
  now = monday
  claimMonth("PURCHASE_CLAIMED")
  buy(25000211,"PURCHASE_LIMIT")
  now = monday+7*day
  Purchase.refresh(snapshot.profile, shared, now)
  assert(ShopData.weekPayInfo.rechargeAmount==0 and #ShopData.agreementInfo.datas[1].openList==1)
  assert(#ShopData.agreementInfo.datas[1].rewards==0 and ShopData.canRewards[1]==27100103)
  firstGift()
  buy(25000221)
  buy(25000236,"PURCHASE_LIMIT")
  now = shared.clock:nextBoundary("month", now)
  buy(25000236)
  now = monday+93*day
  call("PurchaseGetReq")
  assert(not ShopData.monthCardDay[1] and not ShopData.limitRecord[25000382])
  claimMonth("PURCHASE_LOCKED")
  local diamonds = balance(21000002)
  snapshot = assert(session:transact(nil, {}, function(draft)
    draft.actor.level = 40
    return {}
  end))
  gift(27000302)
  assert(balance(21000002)==diamonds-2)
  gift(27000302, "PURCHASE_LIMIT")
  buy(25000402)
  call("GetAgreementInfoReq")
  assert(#ShopData.agreementInfo.datas==2)
  local mountain = unlock(70820101,0)
  assert(#mountain.rewards==2*ShopData.agreementInfo.curDay and #mountain.reward==2)
  now = monday+28*shared.passport.periodDays*day
  buy(25000382)
  assert(snapshot.profile.passport.tier==1 and shared.rewards.ownsFashion(snapshot.profile,12001734))
  local other = json.decode(json.encode(seed))
  Purchase.refresh(other, shared, now)
  assert(not ShopData.isBought and not next(ShopData.limitRecord) and #ShopData.giftInfo==0)
  assert(Purchase.valid(other,json) and not other.purchase)
  other.purchase = json.decode(json.encode(snapshot.profile.purchase))
  other.purchase.products["25000002"].count = -1
  assert(not Purchase.valid(other,json))
end
print("PURCHASE_OK "..step)
