local root, reference, step = table.unpack(arg)
package.path = "runtime/?.lua;" .. reference .. "/?.lua;" .. package.path
local json, Clock = require("StandaloneJson"), require("StandaloneClock")
local Passport, Bootstrap = require("StandalonePassport"), require("StandaloneBootstrap")
local Purchase = require("StandalonePurchase")
local shared = {passport=Passport, clock=Clock.new(), clockModule=Clock, json=json,
  rewards=require("StandaloneRewards"), members=require("StandaloneMembers"), badges=require("StandaloneBadges"),
  story=require("StandaloneStory"), growth=require("StandaloneGrowth"),
  wallet=require("StandaloneWallet"), items=require("StandaloneItems"), energy={settle=function() return true end}}
Passport.install(nil, shared)
local pb, protoc = dofile("tests/lua/music_host_pb.lua")(require("Protoc").new())
package.loaded.pb, package.loaded.Protoc = pb, protoc
Proto, TableData = require("Proto"), require("TableData")
protoc:load(Proto.Schema)
pb.option("use_default_values")
local callbacks, opened = {}, nil
Net = {AddListener=function(name, callback) callbacks[name]=callback end}
RedDotMgr, RED_DOT_DATA_TYPE = {UpdateNode=function() end}, {PASSPORT=1, ACTIVITY_DUNGENON=2}
WinResConfig = {PassportWindow={name="PassportWindow"}, PassportBuyLevelWindow={name="BuyLevel"},
  PassportLevelUpTipsWindow={name="LevelUp"}}
WindowMsgEnum = {Passport={BUY=1}}
UIMgr = {SendWindowMessage=function() end, CloseWindow=function() end}
function OpenWindow(name) opened=name end
function table.getLen(list) return #list end
function table.contain(list, target)
  for _, item in pairs(list) do if item == target then return true end end
  return false
end
function Split(str, sep)
  local list = {}
  for word in str:gmatch("[^"..sep.."]+") do list[#list+1]=word end
  return list
end
require("PassportData")
require("PassportMgr")
require("PassportService")
require("RedDot_Passport")
package.loaded.Passport_PassportWindowByName, package.loaded.Passport_BuyLevelDesWindowByName = true, true
local window, buy = require("PassportWindow"), require("PassportBuyLevelWindow")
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
  return Passport.valid(p, codec) and shared.items.valid(p, codec) and Purchase.valid(p, codec)
    and shared.rewards.valid(p, codec) and shared.growth.valid(p, codec)
end)
local snapshot = assert(store:load())
local session, sequence, now = {}, step=="first" and 0 or 1000, 1797282000
function session:transact(key, params, apply)
  return store:transact(snapshot.revision, key, params, apply, snapshot.session)
end
local function change(apply, failure)
  local saved, code = session:transact(nil, {}, function(p, allocate)
    assert(Clock.settle(p, shared.clock, now))
    return apply(p, allocate)
  end)
  if failure then assert(not saved and code==failure, tostring(code)); return end
  snapshot = assert(saved, code)
end
local function send(name, request, failure, retry)
  local replies = {}
  Bootstrap.bind(replies, snapshot, json, {Passport, Purchase, shared.wallet}, shared)
  sequence = sequence + 1
  local revision = snapshot.revision
  local result, reason, after, saved = assert(replies[name], name)(request or {},
    {session=session, sequence=retry or sequence, now=now})
  if failure then
    assert(not result and reason==failure, name.." got "..tostring(reason))
    assert(store:load().revision==revision)
    return
  end
  assert(result, name.." got "..tostring(reason))
  if retry then assert(saved.replayed and saved.revision==revision) end
  if saved then snapshot=saved end
  local response = assert(Proto.MsgNameByID[assert(Proto.MsgIdByName[name])+100000])
  local data = pb.decode(response, pb.encode(response, result))
  if name:find("BattlePass") then assert(callbacks[response], response)(data) end
  if after then after() end
  return data
end
Net.Send = function(name, request, callback)
  local data = send(name, request)
  if callback then callback(data) end
end
local function read()
  PassportService.GetBattlePassInfoReq()
  assert(#PassportData.infoArr==1)
  PassportData.info=PassportData.infoArr[1]
  return PassportData.info
end
local function balance(id)
  local row = shared.items.stack(snapshot.profile.items, id)
  return row and row.count or 0
end
local function activate(kind, failure)
  local product = assert(PassportMgr.GetPlatformId(read().passPortId, kind))
  return send("PurchaseBuyReq", {id=product.id}, failure)
end
local function crossDay(expired)
  local replies, notified, warning = {}, 0, nil
  Bootstrap.bind(replies, snapshot, json, {Passport}, shared)
  local windows = {PassportWindow=true, BuyLevel=expired}
  WindowMsgEnum.Common = {E_MSG_CROSS_DAY=99}
  UIMgr.IsWindowOpen = function(_, name) return windows[name] end
  UIMgr.CloseWindow = function(_, name) windows[name]=nil end
  FloatTipsUtil = {ShowWarnTips=function(message) warning=message end}
  UIMgr.SendWindowMessage = function(_, name, message)
    assert(name=="PassportWindow" and message==99)
    assert(PassportData.info==PassportData.infoArr[1])
    notified=notified+1
  end
  Passport.refresh(replies, now, function(name, data)
    assert(name=="GetBattlePassInfoRsp")
    callbacks[name](pb.decode(name, pb.encode(name, data)))
  end)
  if expired then
    assert(not next(windows) and warning and notified==0)
  else
    assert(notified==1 and not warning and windows.PassportWindow)
    assert(PassportData.info.dailyTask[1].state==ProtoEnum.TASK_STATE.FINISHED)
  end
end
-- Original unlock popup, with only the FairyGUI nodes and local shop entry substituted.
local function buySilver()
  local kind = ProtoEnum.PRODUCT_TYPE.PT_BATTLE_PASS
  ShopData = {productInfo={}}
  function ld(_, callback) callback() end
  ShopService = {GetPurchaseProductsReq=function(types, platform)
    assert(platform==ProtoEnum.PLATFORM_TYPE.PFT_ANDROID and types[1]==kind)
    local list = send("GetPurchaseProductsReq", {productTypes=types, platformType=platform}).list
    assert(#list==1 and list[1].id==25000382)
    ShopData.productInfo[kind]=list
  end}
  window.GetBuyInfo()
  local function button() return {onClick={Set=function(self, fn) self.click=fn end}} end
  local main = {TouchScreenBtn=button(), BuyItemBtn=button(), PriceTxt={}}
  WinResConfig.PassportBuyWindow={name="PassportBuyWindow"}
  package.loaded.Passport_BuyWindowByName=true
  function GetPassport_BuyWindowUis() return {Main=main} end
  function T(_, value) return value end
  UIUtil, SoundUtil, SOUND_EVENT_ENUM = {SetBtnText=function() end}, {PlayUISfx=function() end}, {}
  WindowMsgEnum.Passport.ACTIVATE=2
  UIMgr.SendWindowMessage=function(_, name, msg)
    assert(name=="PassportWindow" and msg==WindowMsgEnum.Passport.ACTIVATE)
    window.PassportActivate()
  end
  ShopMgr = {BuyProduct=function(product, callback)
    local result = send("PurchaseBuyReq", {id=product})
    assert(result.limitRecord[product]==1)
    callback()
  end}
  window.OpenBuyWindow()
  assert(opened=="PassportBuyWindow")
  require("PassportBuyWindow").OnInit({SetViewAsync=function(_, _, _, callback)
    callback({Center=function() end})
  end})
  assert(main.PriceTxt.text==68)
  main.BuyItemBtn.onClick.click()
end
local id, free, paid = 70040280, 70040281, 70040282
local all = {phaseId=id, rewardAll=true}
local claim = {phaseId=id, passId=free, rewardLv=0}
local task = {phaseId=id, taskUid=0}
if step == "first" then
  assert(not snapshot.profile.passport)
  for offset=0,27 do
    now = Passport.replayFrom + offset*Passport.periodDays*86400
    local phase = read()
    assert(phase.passPortId==id-offset*10 and Passport.isActive(phase.passPortId,snapshot.profile,now))
    assert(phase.endStamp==now+Passport.periodDays*86400 and phase.lv==0 and #phase.openList==1)
    assert(#phase.dailyTask==4 and #phase.weeklyTask==7 and #phase.totalTask==4)
    for _, kind in ipairs({4,6,7}) do assert(PassportMgr.GetPlatformId(phase.passPortId,kind)) end
    for _, track in ipairs(TableData.GetConfig(phase.passPortId,"BaseBattlePassport").pass_ids) do
      local rewards = PassportData.GetRewardDataByPhaseId(track)
      assert(#rewards==51 and rewards[1].level==0 and rewards[51].level==50)
    end
  end
  now = 1797282000
  assert(not snapshot.profile.passport)
  change(function(p) p.actor.level=2; return {} end)
  assert(#send("GetBattlePassInfoReq").info==0)
  send("BattlePassGetRewardReq", all, "PASSPORT_LOCKED")
  change(function(p) p.actor.level=3; return {} end)
  PassportService.GetBattlePassInfoReq(function() PassportMgr.OpenPassportWindow() end)
  assert(opened=="PassportWindow" and PassportMgr.GetNormalPassportCount()==1)
  local info = read()
  assert(info.openList[1]==free and RedDotPassport.ShowHome() and RedDotPassport.CanReward(id))
  assert(info.dailyTask[1].state==ProtoEnum.TASK_STATE.FINISHED)
  assert(window.IsReward(free,0)==2 and window.IsReward(free,1)==0)
  send("BattlePassGetRewardReq", {phaseId=id,passId=paid,rewardLv=0}, "PASSPORT_LOCKED")
  send("BattlePassGetRewardReq", {phaseId=id,passId=free,rewardLv=1}, "PASSPORT_EMPTY")
  local before = balance(21010001)
  shared.limits = {[21010001]=function() return before end}
  send("BattlePassGetRewardReq", all, "ITEM_OVERFLOW")
  assert(balance(21010001)==before and read().rewards[1].rewardLvs[1]==nil)
  shared.limits = nil
  PassportService.BattlePassGetRewardReq(id,free,0,false,function(data)
    assert(#data.goods==1 and data.goods[1].itemId==21010001 and data.goods[1].count==1000)
    PassportData.info=data.info
  end)
  assert(window.IsReward(free,0)==1 and balance(21010001)==before+1000)
  assert(not RedDotPassport.CanReward(id))
  send("BattlePassGetRewardReq", claim, "PASSPORT_EMPTY")
  local login = {phaseId=id,taskUid=info.dailyTask[1].uid}
  assert(send("BattlePassTaskRewardReq", login).exp==5)
  assert(send("BattlePassTaskRewardReq", login,nil,sequence).exp==5)
  send("BattlePassTaskRewardReq", task, "PASSPORT_EMPTY")
  assert(read().exp==5 and not RedDotPassport.CanTask(id))
  buy.GetLvData(1,0)
  assert(buy.GetGold(2)==600)
  send("BattlePassBuyLevelReq", {phaseId=id,buyLevel=6}, "ITEM_NOT_ENOUGH")
  send("BattlePassBuyLevelReq", {phaseId=id,buyLevel=0}, "PASSPORT_LIMIT")
  PassportService.BattlePassBuyLevelReq(id,2,buy.BuyLevelRsp)
  assert(opened=="LevelUp" and PassportData.info.lv==2 and balance(21000001)==900)
  assert(read().exp==5 and read().lv==2)
  activate(7, "PURCHASE_LOCKED")
  send("PurchaseBuyReq", {id=25000379}, "PURCHASE_LOCKED")
  buySilver()
  assert(PassportData.info.openList[2]==paid and PassportData.info.lv==2)
  assert(balance(21000001)==2400 and shared.rewards.ownsFashion(snapshot.profile,12001734))
  activate(4, "PURCHASE_LIMIT")
  activate(6, "PURCHASE_LOCKED")
  activate(7)
  window.PassportActivate()
  assert(PassportData.info.lv==12 and PassportData.info.exp==5 and PassportData.info.expLimit==5)
  assert(balance(21000001)==2400 and balance(21000002)==6 and balance(21000007)==0)
  activate(7, "PURCHASE_LIMIT")
  local result = send("BattlePassGetRewardReq", all)
  assert(#result.info.rewards==2 and #result.info.rewards[1].rewardLvs==13)
  assert(#result.info.rewards[2].rewardLvs==13 and #result.goods<25)
  local previous = balance(21010001)
  send("BattlePassGetRewardReq", all, nil, sequence)
  assert(previous==balance(21010001))
  send("BattlePassGetRewardReq", all, "PASSPORT_EMPTY")
  local bad = json.decode(json.encode(snapshot.profile))
  bad.passport.paid=1 << 13
  assert(not Passport.valid(bad,json))
else
  local info = read()
  assert(info.lv==12 and info.exp==5 and info.expLimit==5 and info.openList[2]==paid)
  assert(window.IsReward(paid,0)==1 and #info.rewards[2].rewardLvs==13)
  send("BattlePassGetRewardReq", all, "PASSPORT_EMPTY")
  activate(6, "PURCHASE_LOCKED")
  local bought = send("PurchaseGetReq").limitRecord
  assert(bought[25000382]==1 and bought[25000384]==1 and not bought[25000383])
  assert(shared.rewards.ownsFashion(snapshot.profile,12001734))
  local fresh = json.decode(json.encode(seed))
  local uid = 2000
  assert(Purchase.buy(fresh,25000383,shared,function() uid=uid+1; return uid end,now))
  assert(fresh.passport.tier==2 and fresh.passport.level==10 and fresh.passport.weekExp==0)
  assert(shared.rewards.ownsFashion(fresh,12001734) and shared.items.stack(fresh.items,21000001).count==3000)
  assert(not Purchase.buy(fresh,25000382,shared,nil,now))
  assert(not Purchase.buy(fresh,25000384,shared,nil,now))
  local function item(id, count) return {tupleType=1,itemId=id,count=count} end
  change(function(p, allocate)
    assert(shared.wallet.apply(p, {}, {item(21000003,30000), item(21000004,3000),
      item(21000015,40), item(21000001,15000)}, shared, allocate, now))
    return {}
  end)
  local consume = {items={item(21000003,30000),item(21000004,3000)}}
  send("ConsumeItemReq", {items={item(21000004,4000)}}, "ITEM_NOT_ENOUGH")
  assert(read().dailyTask[2].value==0)
  send("ConsumeItemReq",consume)
  send("ConsumeItemReq",consume,nil,sequence)
  info = read()
  assert(info.dailyTask[2].value==100 and info.dailyTask[3].value==40 and info.dailyTask[4].value==0)
  assert(info.weeklyTask[1].value==1000 and info.weeklyTask[2].value==30000)
  assert(info.totalTask[1].value==3000 and info.totalTask[2].value==0)
  PassportService.BattlePassTaskRewardReq(id,0,function(data)
    assert(data.exp==155 and data.info.expLimit==160 and data.info.lv==17 and data.info.exp==10)
  end)
  send("BattlePassTaskRewardReq", task, "PASSPORT_EMPTY")
  now=now+86400
  crossDay(false)
  send("BattlePassTaskRewardReq", {phaseId=id,taskUid=info.dailyTask[1].uid}, "PASSPORT_EMPTY")
  assert(read().dailyTask[2].value==0 and read().weeklyTask[1].state==ProtoEnum.TASK_STATE.REWARD)
  change(function(p) p.passport.weekExp=498; return {} end)
  assert(send("BattlePassTaskRewardReq", task).exp==2)
  send("BattlePassTaskRewardReq", task, "PASSPORT_LIMIT")
  now=now+7*86400
  assert(read().expLimit==0 and read().weeklyTask[1].value==0 and read().totalTask[1].state==2)
  send("BattlePassBuyLevelReq", {phaseId=id,buyLevel=34}, "PASSPORT_LIMIT")
  assert(send("BattlePassBuyLevelReq", {phaseId=id,buyLevel=33}).level==50)
  assert(read().lv==50 and read().exp==0 and balance(21000001)==7500)
  send("BattlePassTaskRewardReq", task, "PASSPORT_LIMIT")
  assert(window.IsGetAllReward(send("BattlePassGetRewardReq", all).info))
  send("BattlePassGetRewardReq", all, "PASSPORT_EMPTY")
  now=info.endStamp
  crossDay(true)
  assert(read().passPortId==id-10 and #read().openList==1 and read().lv==0)
  assert(not send("PurchaseGetReq").limitRecord[25000382])
  send("BattlePassGetRewardReq", all, "PASSPORT_EXPIRED")
  activate(6)
  assert(read().lv==10 and #read().openList==2 and #read().rewards[1].rewardLvs==0)
  now=now-86400
  assert(read().passPortId==id-10)
  now=info.endStamp + 27 * Passport.periodDays * 86400
  assert(read().passPortId==id and read().lv==0 and #read().openList==1)
  assert(not send("PurchaseGetReq").limitRecord[25000382])
  send("BattlePassGetRewardReq",claim)
  local repeatBuy = activate(6)
  assert(repeatBuy.limitRecord[25000383]==1 and read().lv==10 and window.IsReward(free,0)==1)
  for _, grant in ipairs(repeatBuy.reward) do assert(grant.itemId~=12001734) end
end
print("PASSPORT_OK "..step)
