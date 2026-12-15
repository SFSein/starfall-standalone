-- Fulfil configured goods inside the caller's slot transaction. Never accept
-- prices or reward lists from the purchase request. A failed draft is discarded.
local Rewards = {}

local function positive(n)
  return math.type(n) == "integer" and n > 0
end

local function config(name, id)
  if positive(id) then return TableData.GetConfig(id, name, true) end
end

function Rewards.valid(profile, json)
  if profile.unboundFashions == nil then return true end
  if not json.isObject(profile.unboundFashions) then return false end
  for key, stamp in pairs(profile.unboundFashions) do
    local id = tonumber(key)
    if not positive(id) or tostring(id) ~= key or not positive(stamp) then return false end
  end
  return true
end

local function owner(profile, id)
  local f = config("BaseFashion", id)
  if f then
    for _, card in ipairs(profile.cards) do
      if card.cardId == f.card_id then return card end
    end
  end
end

function Rewards.ownsFashion(profile, id)
  local key = tostring(id)
  if profile.unboundFashions and profile.unboundFashions[key] then return true end
  local card = owner(profile, id)
  if not card then return false end
  return config("BaseCard", card.cardId).fashion_id == id
    or (card.ownFashionIds and card.ownFashionIds[key] ~= nil) or false
end

local function unlockFashion(draft, id, now)
  local f = config("BaseFashion", id)
  if not f or not config("BaseCard", f.card_id) or not positive(now) then return nil, "INVALID_FASHION" end
  if Rewards.ownsFashion(draft, id) then return nil, "FASHION_OWNED" end
  local card = owner(draft, id)
  -- An outfit may be bought before recruiting the member. Never mint a
  -- member here. Members.acquire moves these timestamps when they join.
  local target, field = card or draft, card and "ownFashionIds" or "unboundFashions"
  target[field] = target[field] or {}
  target[field][tostring(id)] = now
  return true
end

local function item(spec)
  local id, n = spec:match("^1:(%d+):(%d+)$")
  id, n = tonumber(id), tonumber(n)
  if config("BaseItem", id) and positive(n) then
    return {tupleType=ProtoEnum.TUPLE_TYPE.ITEM, itemId=id, count=n}
  end
end

function Rewards.fashionProduct(id)
  local row = config("BaseFashion", id)
  if not row or not row.buy_sort then return end
  if row.shop_type == 1 then
    if row.cost and #row.cost == 1 and item(row.cost[1]) then return row end
  elseif row.shop_type == 2 or row.shop_type == 3 then
    local product = config("BasePayProduct", row.product_id)
    if product and product.type == 11 and product.rewards and product.rewards[1] == "4:"..id..":1" then
      return row
    end
  end
end

-- ShopTokensTipsWindow checks the current grade and the dedicated fragment
-- balance against grade_max. Count fragments already staged in this batch.
local function grantMember(draft, id, shared, allocate, now, items, goods)
  local card, fresh = shared.members.acquire(draft, id, allocate)
  if not card then return nil, fresh end
  if fresh then
    if not positive(card.cardUid) then return nil, "COUNTER_EXHAUSTED" end
    goods[#goods+1] = {tupleType=ProtoEnum.TUPLE_TYPE.CARD,itemId=id,uid=card.cardUid,count=1}
    return true
  end
  local base = config("BaseCard", id)
  if not base or not base.convert_item then return nil, "INVALID_MEMBER" end
  local owned = shared.items.count(draft.items, base.convert_item, now)
  for _, grant in ipairs(items) do
    if grant.itemId == base.convert_item then owned = owned + grant.count end
  end
  local full = card.grade >= base.grade_max or owned >= base.grade_max
  local specs = full and base.change_item_full or base.change_item
  if not specs or #specs == 0 then return nil, "INVALID_MEMBER" end
  for _, spec in ipairs(specs) do
    local grant = item(spec)
    if not grant then return nil, "INVALID_ITEM" end
    items[#items+1] = grant
  end
  return true
end

function Rewards.apply(draft, costs, grants, shared, allocate, now)
  local types, goods, items = ProtoEnum.TUPLE_TYPE, shared.json.array(), {}
  local size = 0
  for index in pairs(grants) do
    if not positive(index) or index > #grants then return nil, "INVALID_ITEM" end
    size = size + 1
  end
  if size ~= #grants or size == 0 then return nil, "INVALID_ITEM" end
  for _, grant in ipairs(grants) do
    local kind, id, n = grant.tupleType, grant.itemId, grant.count
    if not positive(id) or not positive(n) then return nil, "INVALID_ITEM" end
    if kind == types.ITEM then
      items[#items+1] = grant
    elseif kind == types.CARD and n == 1 then
      local ok, reason = grantMember(draft, id, shared, allocate, now, items, goods)
      if not ok then return nil, reason end
    elseif kind == types.BADGE then
      local added, reason = shared.badges.grant(draft, id, n, allocate, shared.json, shared.badgeRules)
      if not added then return nil, reason end
      for _, row in ipairs(added) do
        goods[#goods+1] = {tupleType=kind, itemId=id, uid=row.badgeUid, count=1}
      end
    elseif n == 1 and (kind == types.T_FASHION or kind == types.CG or kind == types.BGM
        or kind == types.STORY_MONSTER) then
      local ok, reason
      if kind == types.T_FASHION then ok, reason = unlockFashion(draft, id, now)
      else ok, reason = shared.story.unlock(draft, kind, id) end
      if not ok then return nil, reason end
      goods[#goods+1] = {tupleType=kind, itemId=id, count=1}
    else
      return nil, "INVALID_ITEM"
    end
  end
  if #items > 0 or next(costs) then
    local batch, code = shared.wallet.apply(draft, costs, items, shared, allocate, now)
    if not batch then return nil, code end
    local tuples, reason = shared.wallet.rewardTuples(batch)
    if not tuples then return nil, reason end
    for _, tuple in ipairs(tuples) do goods[#goods+1] = tuple end
  end
  return goods
end

function Rewards.bind(replies, profile, write, json, shared)
  write("FashionBuyReq", function(draft, request, _, allocate, now)
    local row = Rewards.fashionProduct(request.buyFashionId)
    if not row or row.shop_type ~= 1 or draft.actor.level < config("BaseFeature",10107).level then
      return nil, "SHOP_CLOSED"
    end
    local grants = {{tupleType=ProtoEnum.TUPLE_TYPE.T_FASHION, itemId=row.id, count=1}}
    local goods, reason = Rewards.apply(draft, {item(row.cost[1])}, grants, shared, allocate, now)
    if not goods then return nil, reason end
    return {buyFashionId=row.id}
  end)
end

return Rewards
