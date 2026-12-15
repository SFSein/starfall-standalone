-- D415 token shelves. Keep periods on the grid, never on the wallet stack.
local Shop = {repeatRotations=true}
local MAX = 0x7fffffff
local function positive(value)
  return math.type(value) == "integer" and value > 0 and value <= MAX
end

function Shop.valid(profile, json)
  local state = profile.shop
  if state == nil then return true end
  if not json.isObject(state) or state.schema ~= 1 or not json.isObject(state.purchases) then return false end
  for key, row in pairs(state.purchases) do
    if not positive(tonumber(key)) or tostring(tonumber(key)) ~= key or not json.isObject(row)
        or math.type(row.period) ~= "integer" or row.period < 0 or not positive(row.count) then return false end
  end
  return true
end

local function dense(list, max)
  if type(list) ~= "table" or #list == 0 or #list > max then return false end
  local size = 0
  for i in pairs(list) do
    if not positive(i) or i > #list then return false end
    size = size+1
  end
  return size == #list
end

-- The pinned tables use a single level condition on shops, grids and pools.
local function unlocked(row, level)
  local conditions = row.open_condition
  if not conditions or #conditions ~= 1 then return false end
  local minimum = tonumber(conditions[1]:match("^70020100:(%d+)$"))
  return minimum and level >= minimum
end

local function month(text, day, time)
  if type(text) ~= "string" then return end
  local y,m,d,t = text:match("^4:(%d%d%d%d)(%d%d)(%d%d)(%d%d%d%d):MX0$")
  if y and tonumber(d) == day and t == time and tonumber(m) >= 1 and tonumber(m) <= 12 then
    return tonumber(y)*12 + tonumber(m)-1
  end
end

-- Each D415 shelf has a common boundary. Monthly groups refresh on the
-- first or fifth. The dated rows on the fifth have no extra reset_time.
local function schedule(rows, clock, now)
  local kind, day
  for _,grid in ipairs(rows) do
    if grid.reset_type == 1 then
      local text = grid.reset_time and grid.reset_time[1]
      local d = text and tonumber(text:match("^3:(%d%d)0500:MX0$"))
      local k = text == "1:0500:MX0" and "day" or (d and d >= 1 and d <= 28 and "month")
      if not k or (kind and (kind ~= k or day ~= d)) then return end
      kind, day = k, d
    elseif grid.reset_type ~= 0 or not grid.begin_time then return end
  end
  if not kind then return end
  local offset = ((day or 1)-1)*86400
  local start = clock:start(kind, now-offset)+offset
  local finish = clock:nextBoundary(kind, now-offset)+offset
  local index = clock:key(kind, now-offset)
  local first, last, rotation = math.huge, -math.huge, {}
  for _,grid in ipairs(rows) do
    if grid.begin_time or grid.end_time then
      local from = month(grid.begin_time, day, "0500")
      local to = month(grid.end_time, day, "0459")
      if not from or not to or to ~= from+1 then return end
      rotation[grid.id] = from
      first,last = math.min(first,from), math.max(last,to)
    end
  end
  -- Replay only after the last original month. The saved period always
  -- uses actual local time, even if the same grid returns in a later cycle.
  if Shop.repeatRotations and first < last and index >= last then
    index = first + (index-first) % (last-first)
  end
  return start,finish,index,rotation
end

local function shelf(profile, kind, clock, now)
  local level = profile.actor.level
  local view = {uin=profile.actor.uin, typeId=kind, isOpen=false, nextRefreshTime=0, goods={}}
  local available, rows, pools = {}, {}, {}
  local shop
  for _,entry in pairs(TableData.GetTable("BaseShop")) do
    if entry.type == kind then shop = entry break end
  end
  -- The two manor shops are part of the separate Abyss progression.
  if not shop or not (shop.show_type == 1 or kind == 5 or kind == 6)
      or not unlocked(shop,level) or level < TableData.GetConfig(10107,"BaseFeature").level then
    return view, available
  end
  for _,grid in pairs(TableData.GetTable("BaseShopGrid")) do
    if grid.shop_type == kind then rows[#rows+1] = grid end
  end
  local start,finish,index,rotation = schedule(rows,clock,now)
  if not start then return view,available end
  -- No rerolls. Every sellable D415 grid has exactly one 100% pool.
  for _,pool in pairs(TableData.GetTable("BaseShopPool")) do
    if pools[pool.grid_id] == nil then pools[pool.grid_id] = pool
    else pools[pool.grid_id] = false end
  end
  table.sort(rows,function(a,b)
    if a.sort_index == b.sort_index then return a.id < b.id end
    return a.sort_index > b.sort_index
  end)
  view.isOpen,view.nextRefreshTime = true,finish
  for _,grid in ipairs(rows) do
    local pool, date = pools[grid.id],rotation[grid.id]
    local record = profile.shop and profile.shop.purchases[tostring(grid.id)]
    if pool and pool.prob == 10000 and pool.sell_price and (not date or date == index)
        and unlocked(grid,level) and unlocked(pool,level) and (not record or record.period <= start) then
      local bought = record and record.period == start and record.count or 0
      view.goods[#view.goods+1] = {gridId=grid.id, goodsId=pool.id, boughtNum=bought,
        nextRefreshTime=finish, unlocked=true, startTime=date and start or 0, endTime=date and finish or 0}
      available[grid.id] = {pool=pool,limit=grid.sell_limit_time,bought=bought,period=start}
    end
  end
  return view,available
end

local function scaled(text, num)
  if type(text) ~= "string" then return end
  local kind,id,count = text:match("^([12]):(%d+):(%d+)$")
  kind,id,count = tonumber(kind),tonumber(id),tonumber(count)
  if not positive(id) or not positive(count) or count > MAX // num then return end
  return {tupleType=kind,itemId=id,count=count*num}
end

local function effective(profile, now)
  return math.max(now,profile.clock and profile.clock.seen or 0)
end

function Shop.bind(replies, profile, write, json, shared)
  replies.GetShopInfoReq = function(req, context)
    if not dense(req.types,7) then return nil,"INVALID_SHOP" end
    local list, seen = {}, {}
    local now = effective(profile, context and context.now or shared.clock:now())
    for i,kind in ipairs(req.types) do
      if not positive(kind) or kind > 7 or seen[kind] then return nil,"INVALID_SHOP" end
      list[i] = shelf(profile,kind,shared.clock,now)
      seen[kind] = true
    end
    return {shopList=list}
  end

  local function buy(draft,orders,kind,allocate,now)
    now = effective(draft,now)
    local _,available = shelf(draft,kind,shared.clock,now)
    local changes, costs, grants = {}, {}, {}
    for i,order in ipairs(orders) do
      if type(order) ~= "table" or not positive(order.gridId) or not positive(order.num) then
        return nil,"INVALID_SHOP"
      end
      local key,num,row = tostring(order.gridId),order.num,available[order.gridId]
      if not row then return nil,"SHOP_CLOSED" end
      if changes[key] then return nil,"INVALID_SHOP" end
      if num > MAX-row.bought or (row.limit ~= -1 and (not positive(row.limit) or num > row.limit-row.bought)) then
        return nil,"SHOP_LIMIT"
      end
      costs[i],grants[i] = scaled(row.pool.sell_price,num),scaled(row.pool.item,num)
      if not costs[i] or costs[i].tupleType ~= ProtoEnum.TUPLE_TYPE.ITEM or not grants[i] then
        return nil,"INVALID_SHOP"
      end
      changes[key] = {period=row.period,count=row.bought+num}
    end
    local goods,reason = shared.rewards.apply(draft,costs,grants,shared,allocate,now)
    if not goods then return nil,reason end
    if not draft.shop then draft.shop = json.decode('{"schema":1,"purchases":{}}') end
    for key,row in pairs(changes) do draft.shop.purchases[key] = row end
    return {goods=goods,typeId=kind,stamp=now}
  end

  -- Keep a compact receipt. Never show another acquisition popup or put
  -- yesterday's stock back into ShopData when handling a duplicate delivery.
  local function project(result,saved,_,_,commit)
    if commit.replayed then return nil,"SHOP_REPLAY" end
    return {goods=result.goods,shop=shelf(saved,result.typeId,shared.clock,result.stamp)}
  end
  write("BuyShopGoodsReq",function(draft,req,_,allocate,now)
    if not positive(req.gridId) then return nil,"INVALID_SHOP" end
    local grid = TableData.GetConfig(req.gridId,"BaseShopGrid",true)
    if not grid then return nil,"SHOP_CLOSED" end
    return buy(draft,{req},grid.shop_type,allocate,now)
  end,nil,project)
  write("BuySealShopGoodsReq",function(draft,req,_,allocate,now)
    if not dense(req.bought,12) then return nil,"INVALID_SHOP" end
    return buy(draft,req.bought,5,allocate,now)
  end,nil,project)
end

function Shop.refresh(replies, now, push)
  local window = WinResConfig and WinResConfig.ShopWindow
  if not window or not ShopData or not ShopData.shopInfo or not UIMgr:IsWindowOpen(window.name) then return end
  -- The three token tabs share a cache. Switching the side tab doesn't
  -- request new data, even if a different shelf just crossed its boundary.
  local types = {1,2,7}
  for _,kind in ipairs(types) do
    local cached = ShopData.shopInfo[kind]
    if cached and cached.nextRefreshTime > 0 and cached.nextRefreshTime <= now then
      push("GetShopInfoRsp",replies.GetShopInfoReq({types=types},{now=now}))
      if ShopData.shopInfo[ShopData.curShopType] then
        UIMgr:SendWindowMessage(window.name,WindowMsgEnum.ShopWindow.REFRESH_NUM)
      end
      return
    end
  end
end

return Shop
