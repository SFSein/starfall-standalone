-- D415's no-SDK path submits a BasePayProduct id. Only the current local
-- profile and the frozen tables participate in these transactions.
local Purchase = {}
local FIRST_GIFT, MONTH_CARD, CARD_DAYS = 27000100, 25000101, 31
local MAX = 2147483647
local periods = {"day", "week", "month"}
local INVALID, LOCKED = "INVALID_BUY_CONFIG", "PURCHASE_LOCKED"
local CLAIMED, LIMIT = "PURCHASE_CLAIMED", "PURCHASE_LIMIT"
local function int(n, min, max)
  return math.type(n) == "integer" and n >= min and n <= (max or MAX)
end

local function config(name, id)
  if int(id, 1) then return TableData.GetConfig(id, name, true) end
end

local function sorted(rows)
  local ids = {}
  for id in pairs(rows) do ids[#ids+1] = id end
  table.sort(ids)
  return ids
end

local function newState()
  return {schema=1, products={}, gifts={}, steps={}, claims={}, week=0, amount=0, paid=0}
end

function Purchase.valid(profile, json)
  local s = profile.purchase
  if s == nil then return true end
  local object = json.isObject
  local function stamp(n) return int(n, 0, math.maxinteger) end
  if not object(s) or s.schema ~= 1 or not int(s.week, -100000)
      or not int(s.amount, 0) or not int(s.paid, 0, s.amount)
      or (s.first ~= nil and not stamp(s.first))
      or (s.cardEnd ~= nil and not int(s.cardEnd, 0))
      or (s.cardClaim ~= nil and (not s.cardEnd or not int(s.cardClaim, 0, s.cardEnd-1))) then
    return false
  end
  for _, name in ipairs({"products", "gifts", "steps", "claims"}) do
    local map = s[name]
    if not object(map) then return false end
    for id, v in pairs(map) do
      if type(id) ~= "string" or not id:match("^%d%d%d%d%d%d%d%d$") then return false end
      if name == "products" then
        if not s.first or not object(v) or not int(v.count, 1) or not stamp(v.stamp) then return false end
      elseif name == "gifts" then
        if not stamp(v) then return false end
      elseif name == "steps" then
        if not s.first or v ~= true then return false end
      elseif not int(v, -100000) then return false end
    end
  end
  return true
end

-- Count only the current period. A time correction cannot move a save
-- back into a previously spent day, week, month or passport season.
local function view(p, shared, now)
  local clock = shared.clock
  now = math.max(now or clock:now(), p.clock and p.clock.seen or 0)
  local day = clock:day(now)
  local s = p.purchase or newState()
  local week = clock:key("week", now)
  return {p=p, s=s, shared=shared, clock=clock, now=now, day=day, week=week,
    curDay=1 + day - clock:day(clock:start("week", now)),
    days=math.max(0, (s.cardEnd or day)-day)}
end

local function isPass(t) return t == 4 or t == 6 or t == 7 end
local function count(v, product)
  if not product then return 0 end
  if product.type == 2 then return v.days end
  local r = v.s.products[tostring(product.id)]
  if not r then return 0 end
  if isPass(product.type) then
    local pass = v.shared.passport
    if not pass or not pass.isActive(product.passport_id, v.p, v.now)
        or r.stamp < pass.period(v.p, v.now) then return 0 end
  end
  local kind = periods[product.sell_limit_type]
  if kind and r.stamp < v.clock:start(kind, v.now) then return 0 end
  return r.count
end

local function weekInfo(v)
  local current = v.s.week == v.week
  return {uin=v.p.actor.uin, index=1, consumeBindDiamond=0, bindDiamondReward=0,
    rechargeAmount=current and v.s.amount or 0, rechargeReward=current and v.s.paid or 0,
    resetStamp=v.clock:nextBoundary("week", v.now)}
end

local function info(v)
  local state = {monthCardDay={}, monthCardReward={}, limitRecord={},
    isBought=v.s.first ~= nil, weekPayInfo=weekInfo(v)}
  for key in pairs(v.s.products) do
    local id = tonumber(key)
    local total = count(v, config("BasePayProduct", id))
    if total > 0 then state.limitRecord[id] = total end
  end
  if v.days > 0 then
    local card = config("BasePayProduct", MONTH_CARD).month_card_type
    state.monthCardDay[card] = v.days
    state.monthCardReward[card] = v.s.cardClaim == v.day
  end
  return state
end

local function agreement(v, kind)
  for _, a in pairs(TableData.GetTable("BaseActivityAgreement")) do
    if a.type == kind and a.index == 1 and v.p.actor.level >= (a.level_limit or 1) then return a end
  end
end

local function available(v, row)
  if not row or row.is_backstage == 1 or row.activity_id then return false end
  local level = v.p.actor.level
  if level < config("BaseFeature",10107).level then return false end
  if row.sell_level and (level < row.sell_level[1] or level > row.sell_level[2]) then return false end
  local kind = row.type
  if isPass(kind) then
    local pass = v.shared.passport
    return pass and pass.isActive(row.passport_id, v.p, v.now)
  end
  if kind == 8 then return agreement(v, row.passport_id) ~= nil end
  return kind == 1 or (kind == 2 and row.id == MONTH_CARD)
      or (kind == 3 and row.banner_group ~= nil) or kind == 11
end

local function products(v, types)
  local want, rows = {}, {}
  for _, t in ipairs(types or {}) do want[t] = true end
  local function add(row, kind, area, order, owned)
    rows[#rows+1] = {id=row.id, productType=kind, endStamp=-1, shelfArea=area or 0,
      sort=order or row.id, newTag=false, owned=owned or false}
  end
  for _, row in pairs(TableData.GetTable("BasePayProduct")) do
    if row.type ~= 11 and want[row.type] and available(v, row) then
      add(row, row.type, row.banner_group, row.sort)
    end
  end
  -- PT_FASHION exposes fashion ids, never the id of the linked product.
  if want[11] then
    for id in pairs(TableData.GetTable("BaseFashion")) do
      local f = v.shared.rewards.fashionProduct(id)
      if f and (not f.product_id or available(v, config("BasePayProduct", f.product_id))) then
        add(f, 11, f.shop_type, f.buy_sort, v.shared.rewards.ownsFashion(v.p, f.id))
      end
    end
  end
  table.sort(rows, function(a,b) return a.id < b.id end)
  return {list=rows, shopLabels={}}
end

local function append(list, kind, id, n)
  if n > 0 then list[#list+1] = {tupleType=kind, itemId=id, count=n} end
end

local function tuples(list, specs, pass)
  for _, spec in ipairs(specs or {}) do
    local t, id, n = spec:match("^(%d+):(%d+):(%d+)$")
    t, id, n = tonumber(t), tonumber(id), tonumber(n)
    if not int(t,1) or not int(id,1) or not int(n,0) then return false end
    -- Passport.activate owns the season XP counter.
    if not (pass and id == 21000007) then append(list, t, id, n) end
  end
  return true
end

local function drops(items)
  local list = {}
  for i, row in ipairs(items) do list[i] = {item=row, changeItem={}, isNew=false} end
  return list
end

local function deliver(v, allocate, grants, costs)
  local reward, code = v.shared.rewards.apply(v.p, costs or {}, grants, v.shared, allocate, v.now)
  if not reward then return nil, code end
  v.p.purchase = v.s
  return {reward=reward, stamp=v.now}
end

function Purchase.buy(draft, id, shared, allocate, now)
  local v = view(draft, shared, now)
  local row = config("BasePayProduct", id)
  if not available(v, row) then return nil, LOCKED end
  local bought = count(v, row)
  if row.sell_limit_max >= 0 and bought >= row.sell_limit_max then return nil, LIMIT end
  for _, required in ipairs(row.pre or {}) do
    if count(v, config("BasePayProduct", required)) == 0 then return nil, LOCKED end
  end
  for _, excluded in ipairs(row.exclusion or {}) do
    if count(v, config("BasePayProduct", excluded)) > 0 then return nil, LOCKED end
  end
  local grants = {}
  append(grants, 1, 21000002, row.diamond + row.extra_diamond + (bought == 0 and row.first_diamond or 0))
  append(grants, 1, 21000001, row.bindDiamond + row.extra_bindDiamond + (bought == 0 and row.first_bindDiamond or 0))
  if not tuples(grants, row.rewards, isPass(row.type)) then return nil, INVALID end
  if row.type == 11 then
    local fashion = grants[1] and shared.rewards.fashionProduct(grants[1].itemId)
    if not fashion or fashion.product_id ~= id then return nil, INVALID end
    if shared.rewards.ownsFashion(draft, fashion.id) then return nil, LIMIT end
  elseif isPass(row.type) then
    local ok, reason = shared.passport.activate(draft, row, v.now)
    if not ok then return nil, reason end
    -- A returning phase can include a costume already acquired in a
    -- previous run or through the outfit shelf. Never issue a second copy.
    for i = #grants, 1, -1 do
      local g = grants[i]
      if g.tupleType == 4 and shared.rewards.ownsFashion(draft, g.itemId) then table.remove(grants, i) end
    end
  elseif row.type == 2 then
    v.s.cardEnd = v.day + v.days + CARD_DAYS
  end
  local s = v.s
  if s.week ~= v.week then s.week, s.amount, s.paid = v.week, 0, 0 end
  if bought >= MAX or s.amount > MAX - row.price then return nil, "COUNTER_EXHAUSTED" end
  s.amount = s.amount + row.price
  s.first = s.first or v.now
  s.products[tostring(id)] = {count=row.type == 2 and 1 or bought + 1, stamp=v.now}
  if row.type == 8 and #grants == 0 then
    draft.purchase = s
    return {reward={}, stamp=v.now}
  end
  return deliver(v, allocate, grants)
end

local function claimCard(v, req, allocate)
  local row = config("BasePayProduct", MONTH_CARD)
  if req.cardType ~= row.month_card_type or v.days == 0 then return nil, LOCKED end
  if v.s.cardClaim == v.day then return nil, CLAIMED end
  local grants = {}
  append(grants, 1, 21000002, row.day_diamond)
  append(grants, 1, 21000001, row.day_bindDiamond)
  if not tuples(grants, row.day_rewards) then return nil, INVALID end
  v.s.cardClaim = v.day
  return deliver(v, allocate, grants)
end

local function unlocked(v, row)
  for _, text in ipairs(row.condition or {}) do
    local level = text:match("^70020100:(%d+)$")
    if not level or v.p.actor.level < tonumber(level) then return false end
  end
  return true
end

local function giftStamp(v, row)
  local stamp = v.s.gifts[tostring(row.id)]
  local kind = periods[row.sell_limit_type]
  if stamp and (not kind or stamp >= v.clock:start(kind, v.now)) then return stamp end
end

local function giftInfo(v)
  local gifts, can = {}, {}
  for key in pairs(v.s.gifts) do
    local row = config("BaseGift", tonumber(key))
    local stamp = row and giftStamp(v, row)
    if stamp then gifts[#gifts+1] = {giftId=row.id, getStamp=stamp, rewards={}, boughtNum=1} end
  end
  if v.s.first then
    local gift = config("BaseGift", FIRST_GIFT)
    local taken, due = {}, {}
    local days = v.day - v.clock:day(v.s.first)
    for _, id in ipairs(gift.gift_reward_ids) do
      local step = config("BaseGiftReward", id)
      if v.s.steps[tostring(id)] then
        taken[#taken+1] = id
      elseif days >= step.days_limit and unlocked(v, step)
          and (not step.pre or v.s.steps[tostring(step.pre)] or due[step.pre]) then
        due[id] = true
        can[#can+1] = id
      end
    end
    gifts[#gifts+1] = {giftId=FIRST_GIFT, getStamp=v.s.first, rewards=taken, boughtNum=1}
  end
  table.sort(gifts, function(a,b) return a.giftId < b.giftId end)
  return {gifts=gifts, canRewards=can}
end

local function buyGift(v, req, allocate)
  local g = config("BaseGift", req.giftId)
  if not g or g.type ~= 2 or not g.banner_group or not g.rewards or g.sell_limit_max ~= 1 then
    return nil, INVALID
  end
  if not unlocked(v, g) or (g.pre and not v.s.gifts[tostring(g.pre)]) then return nil, LOCKED end
  if giftStamp(v, g) then return nil, LIMIT end
  local costs, grants = {}, {}
  if not tuples(costs, g.cost) or not tuples(grants, g.rewards) then return nil, INVALID end
  v.s.gifts[tostring(g.id)] = v.now
  return deliver(v, allocate, grants, costs)
end

local function claimGift(v, req, allocate)
  -- The typo gitfId and stepId=0 for "all" are both in the D415 client.
  if req.gitfId ~= FIRST_GIFT or not v.s.first then return nil, LOCKED end
  local grants = {}
  for _, id in ipairs(giftInfo(v).canRewards) do
    local step = config("BaseGiftReward", id)
    if (req.stepId == 0 or req.stepId == id) and (not step.pre or v.s.steps[tostring(step.pre)]) then
      if not tuples(grants, step.rewards) then return nil, INVALID end
      v.s.steps[tostring(id)] = true
    end
  end
  if #grants == 0 then return nil, CLAIMED end
  return deliver(v, allocate, grants)
end

local function claimWeek(v, req, allocate)
  if req.rewardType ~= 0 and req.rewardType ~= 2 then return nil, INVALID end
  local grants, w = {}, weekInfo(v)
  local rows = TableData.GetTable("BaseActivityPayWeek")
  for _, id in ipairs(sorted(rows)) do
    local row = rows[id]
    if row.index == w.index and row.type == 2 and row.parameter > w.rechargeReward
        and row.parameter <= w.rechargeAmount then
      if not tuples(grants, row.reward) then return nil, INVALID end
      v.s.paid = math.max(v.s.paid, row.parameter)
    end
  end
  if #grants == 0 then return nil, CLAIMED end
  return deliver(v, allocate, grants)
end

local function agreementInfo(v, row)
  local group = {season=row.id, rewards={}, openList={row.free_group_id}}
  for _, product in pairs(TableData.GetTable("BasePayProduct")) do
    if product.type == 8 and product.passport_id == row.type and count(v, product) > 0 then
      group.openList[2] = row.pay_group_id
      break
    end
  end
  for key, week in pairs(v.s.claims) do
    local reward = config("BaseActivityAgreementReward", tonumber(key))
    if week == v.week and reward and (reward.group_id == row.free_group_id
        or reward.group_id == row.pay_group_id) then
      group.rewards[#group.rewards+1] = reward.id
    end
  end
  table.sort(group.rewards)
  return group
end

local function agreements(v)
  local list = {}
  for _, row in pairs(TableData.GetTable("BaseActivityAgreement")) do
    if row.index == 1 and v.p.actor.level >= (row.level_limit or 1) then
      list[#list+1] = agreementInfo(v, row)
    end
  end
  table.sort(list, function(a,b) return a.season < b.season end)
  return {datas=list, curDay=v.curDay}
end

local function claimAgreement(v, req, allocate)
  local row = config("BaseActivityAgreement", req.season)
  if not row or row.index ~= 1 or v.p.actor.level < (row.level_limit or 1) then return nil, LOCKED end
  local grants, group = {}, agreementInfo(v, row)
  local rows = TableData.GetTable("BaseActivityAgreementReward")
  for _, id in ipairs(sorted(rows)) do
    local r = rows[id]
    if (req.rewardId == 0 or req.rewardId == id) and r.need_day <= v.curDay
        and (r.group_id == group.openList[1] or r.group_id == group.openList[2])
        and v.s.claims[tostring(id)] ~= v.week then
      if not tuples(grants, r.reward) then return nil, INVALID end
      v.s.claims[tostring(id)] = v.week
    end
  end
  if #grants == 0 then return nil, CLAIMED end
  return deliver(v, allocate, grants)
end

-- ShopData.SaveGiftInfo only merges rows. Replace expired entries when
-- the shared day changes so an already open shop can buy its daily gift.
function Purchase.refresh(p, shared, now)
  if not ShopData or not ShopService then return end
  local v = view(p, shared, now)
  ShopData.giftInfo = {}
  ShopService.GetGiftInfoRsp(giftInfo(v))
  ShopService.GetAgreementInfoRsp(agreements(v))
  ShopService.PurchaseGetRsp(info(v))
  if UIMgr and WinResConfig and WindowMsgEnum then
    UIMgr:SendWindowMessage(WinResConfig.ShopWindow.name, WindowMsgEnum.ShopWindow.REFRESH_PRODUCT)
  end
end

-- PurchaseBuyRsp already updates the original windows and requests the
-- latest week and first-purchase data. Keep the cached fashion flags in
-- step with the wardrobe before the clothing detail callback redraws.
local function purchased(_, _, saved)
  if saved.replayed then return end
  local list = ShopData and ShopData.productInfo and ShopData.productInfo[11]
  if list then
    for _, tuple in ipairs(saved.receipt.result.reward) do
      if tuple.tupleType == 4 then
        for _, row in ipairs(list) do
          if row.id == tuple.itemId then row.owned = true end
        end
      end
    end
  end
  if FloatTipsUtil and FloatTipsUtil.ShowWarnTips then
    FloatTipsUtil.ShowWarnTips("单机模拟购买成功，未扣款")
  end
end

-- D415 supplies the button templates, product art and navigation, but no
-- operator feed. Only link to pages that can be opened on this local slot.
local function recommendations(v)
  local rows = {}
  local function add(id, title, subtitle, image, target, finish)
    rows[#rows+1] = {uid=id, sortValue=#rows+1, cnName=title, enName=subtitle,
      imgLayout=1, images={image}, jumpTargets={target}, jumpTypes={2},
      levelLimit=3, endStamp=finish or -1, permanent=finish == nil}
  end
  local month = config("BasePayProduct", MONTH_CARD)
  if v.shared.marketView then
    local ok, reason = pcall(v.shared.marketView.prepare, month, CARD_DAYS, v.shared.trace)
    if not ok then v.shared.trace("market-prepare-error "..tostring(reason)) end
  end
  if available(v, month) then
    -- month.icon_pic references ShopPicMonth_1001, absent from D415.
    add(month.id, "探索合约", "Monthly Contract", "UIBackGround:Shop_1000", "3:"..month.id)
  end
  if v.shared.passport then
    for _, product in pairs(TableData.GetTable("BasePayProduct")) do
      if product.type == 4 and available(v, product) then
        local pass = config("BaseBattlePassport", product.passport_id)
        local _, finish = v.shared.passport.period(v.p, v.now)
        add(pass.id, "凭证", "Passport", pass.fashion_pic, "6:"..product.id, finish)
        break
      end
    end
  end
  return {infos=rows}
end

function Purchase.bind(replies, profile, write, json, shared)
  local function read(name, fn)
    replies[name] = function(req, ctx) return fn(view(profile, shared, ctx and ctx.now), req) end
  end
  read("PurchaseGetReq", info)
  read("GetGiftInfoReq", giftInfo)
  read("GetAgreementInfoReq", agreements)
  read("GetAllRecommendImgReq", recommendations)
  read("GetPurchaseProductsReq", function(v, req) return products(v, req.productTypes) end)

  -- Persist only this operation's grants. Rebuild numeric-keyed protobuf
  -- maps from the latest committed slot, including on receipt replay.
  local function register(name, apply, project, after)
    write(name, function(draft, req, _, allocate, now)
      if draft.actor.level < config("BaseFeature",10107).level then return nil, LOCKED end
      return apply(view(draft, shared, now), req, allocate)
    end, after, function(result, p, req)
      local v = view(p, shared, result.stamp)
      return project(v, result.reward, req)
    end)
  end
  register("PurchaseBuyReq", function(v, req, allocate)
    return Purchase.buy(v.p, req.id, shared, allocate, v.now)
  end, function(v, reward)
    local state = info(v)
    return {reward=reward, monthCardDay=state.monthCardDay, isBought=state.isBought,
      limitRecord=state.limitRecord}
  end, purchased)
  register("MonthCardDailyRewardReq", claimCard, function(v, reward)
    return {reward=reward, monthCardReward=info(v).monthCardReward}
  end)
  local function giftResult(v, reward)
    local result = giftInfo(v)
    result.goods = drops(reward)
    return result
  end
  register("BuyGiftReq", buyGift, function(v, reward)
    local result = giftResult(v, reward)
    result.rewards = reward
    return result
  end)
  register("GetGiftRewardReq", claimGift, giftResult)
  register("FetchWeekPayRewardReq", claimWeek, function(v, reward, req)
    return {weekPayInfo=weekInfo(v), rewardType=req.rewardType, rewards=drops(reward)}
  end)
  register("RewardAgreementReq", claimAgreement, function(v, reward, req)
    local group = agreementInfo(v, config("BaseActivityAgreement", req.season))
    return {agreement=group, rewards=group.rewards, reward=drops(reward)}
  end)
end

return Purchase
