-- The D415 home window uses group 1. Dungeon passports have separate schedules.
local Passport = {}
-- The phase table contains no dates. Replay the latest regular phase first,
-- then the older ones in descending order. Both endpoints are local policy.
Passport.replayFrom = 1796072400 -- 2026-12-01 05:00 UTC+8
Passport.periodDays = 42
local clock, phases
local cycles = {
  {field="dailyTask", ids="day_task", kind="day"},
  {field="weeklyTask", ids="week_task", kind="week"},
  {field="totalTask", ids="period_task"},
}

function Passport.install(_, shared)
  clock = shared.clock
end

local function integer(n, low, high)
  return math.type(n) == "integer" and n >= low and n <= (high or math.maxinteger)
end

-- Validation must also work before Lua tables are loaded on the slot screen.
-- All 28 regular D415 phases have 51 rewards per track (including level 0).
function Passport.valid(profile, codec)
  local state = profile.passport
  if state == nil then return true end
  local function object(t)
    return type(t) == "table" and t ~= codec.null and not codec.isArray(t)
  end
  if not object(state) or not integer(state.schema, 1, 1) or not integer(state.start, 0)
      or not integer(state.id, 70040010, 70040280) or state.id % 10 ~= 0
      or not integer(state.tier, 0, 2) or not integer(state.level, 0, 50)
      or not integer(state.exp, 0, 29) or (state.level == 50 and state.exp ~= 0)
      or not integer(state.week, 0) or not integer(state.weekExp, 0, 500)
      or not object(state.tasks) then return false end
  local mask = (1 << (state.level + 1)) - 1
  if not integer(state.free, 0, mask) or not integer(state.paid, 0, state.tier > 0 and mask or 0) then
    return false
  end
  for key, task in pairs(state.tasks) do
    if type(key) ~= "string" or not key:match("^%d%d%d%d%d%d%d%d$") or not object(task)
        or not integer(task.stamp, state.start) or not integer(task.value, 0, 0x7fffffff)
        or type(task.claimed) ~= "boolean" then return false end
  end
  return true
end

local function effective(profile, now)
  return math.max(now, profile.clock and profile.clock.seen or 0)
end

local function unlocked(profile)
  return profile.actor.level >= TableData.GetConfig(10111, "BaseFeature").level -- HOME_TASK
end

function Passport.period(profile, now)
  local duration = Passport.periodDays * 86400
  local index = (effective(profile, now) - Passport.replayFrom) // duration
  local start = Passport.replayFrom + index * duration
  return start, start + duration, index
end

local function phase(profile, now)
  if not phases then
    phases = {}
    for _, row in pairs(TableData.GetTable("BaseBattlePassport")) do
      if row.group_id == 1 then phases[#phases+1] = row end
    end
    table.sort(phases, function(a, b) return a.id > b.id end)
  end
  local start, finish, index = Passport.period(profile, now)
  return phases[index % #phases + 1], start, finish
end

function Passport.isActive(id, profile, now)
  return unlocked(profile) and phase(profile, now).id == id
end

-- A read never initializes or rolls over the stored snapshot. The next
-- committed operation persists the new cycle only in that slot.
local function current(profile, now, write)
  now = effective(profile, now)
  local config, start, finish = phase(profile, now)
  local week = clock:start("week", now)
  local state = profile.passport
  if not state or state.id ~= config.id or state.start ~= start then
    state = {schema=1, id=config.id, start=start, tier=0, level=0, exp=0, free=0, paid=0,
      week=week, weekExp=0, tasks={}}
  end
  if write then
    if state.week ~= week then state.week, state.weekExp = week, 0 end
    profile.passport = state
  end
  return state, config, finish
end

local function tasks(state, config, now, visit)
  for _, group in ipairs(cycles) do
    local stamp = group.kind and math.max(state.start, clock:start(group.kind, now)) or state.start
    for _, id in ipairs(config[group.ids]) do
      local row = TableData.GetConfig(id, "BaseTask")
      local key = tostring(id)
      local task = state.tasks[key]
      if not task or task.stamp ~= stamp then
        -- The active session has logged in on this game day. No backfill.
        task = {stamp=stamp, value=row.task_condition == 500 and 1 or 0, claimed=false}
      end
      local uid = clock:day(stamp) * 100000000 + id
      visit(row, task, key, uid, group.field)
    end
  end
end

-- Called after actual reservations and grants, in the *same* draft. D415's
-- other tasks need recruitment, combat or exploration results of their own.
function Passport.track(draft, now, spent, granted)
  local function relevant(list, id)
    for _, change in ipairs(list) do if change.itemId == id then return true end end
  end
  if not (relevant(spent, 21000004) or relevant(spent, 21000003) or relevant(granted, 21000015)) then
    return true
  end
  if not unlocked(draft) then return true end
  now = effective(draft, now)
  local state, config = current(draft, now, true)
  tasks(state, config, now, function(row, task, key)
    local source = row.task_condition == 400 and spent or row.task_condition == 401 and granted
    if not source or task.claimed then return end
    local target, id = table.unpack(row.task_parameter)
    for _, change in ipairs(source) do
      if change.itemId == id then
        task.value = task.value + math.min(target - task.value, change.count)
        state.tasks[key] = task
      end
    end
  end)
  return true
end

local function tracks(config, state)
  local list = {}
  for _, id in ipairs(config.pass_ids) do
    local open = TableData.GetConfig(id, "BaseBattlePass").open
    if open or state.tier > 0 then
      list[#list+1] = {id=id, field=open and "free" or "paid"}
    end
  end
  return list
end

local function info(profile, now, codec)
  now = effective(profile, now)
  local state, config, finish = current(profile, now)
  local result = {passPortId=config.id, endStamp=finish, isUnLock=state.tier > 0,
    lv=state.level, exp=state.exp, expLimit=state.week == clock:start("week", now) and state.weekExp or 0,
    openList=codec.array(), rewards=codec.array(),
    dailyTask=codec.array(), weeklyTask=codec.array(), totalTask=codec.array()}
  for i, track in ipairs(tracks(config, state)) do
    local levels = codec.array()
    for level = 0, state.level do
      if state[track.field] & (1 << level) ~= 0 then levels[#levels+1] = level end
    end
    result.openList[i] = track.id
    result.rewards[i] = {passId=track.id, rewardLvs=levels}
  end
  local status = ProtoEnum.TASK_STATE
  tasks(state, config, now, function(row, task, _, uid, field)
    local completed = task.value >= row.task_parameter[1]
    result[field][#result[field]+1] = {uin=profile.actor.uin, uid=uid, taskId=row.id,
      value=task.value, startStamp=task.stamp,
      state=task.claimed and status.REWARD or completed and status.FINISHED or status.NORMAL}
  end)
  return result
end

local function levels(config)
  local rows = {}
  for _, row in pairs(TableData.GetTable("BaseBattlePassLevel")) do
    if row.type == config.grow_model_id then rows[row.level] = row end
  end
  return rows
end

local function addExp(state, config, amount)
  local rows, left = levels(config), amount
  while state.level < config.level_max and left > 0 do
    local need = rows[state.level].next_exp - state.exp
    if left < need then
      state.exp, left = state.exp + left, 0
    else
      state.level, state.exp, left = state.level + 1, 0, left - need
    end
  end
  return amount - left
end

-- The local purchase module checks the catalog and handles all other grants.
-- Only the black tier and its upgrade include 21000007, worth ten levels.
function Passport.activate(draft, product, now)
  if not unlocked(draft) then return nil, "PASSPORT_LOCKED" end
  local state, config = current(draft, now, true)
  if product.passport_id ~= config.id then return nil, "PASSPORT_EXPIRED" end
  local kind = product.type
  if kind == 4 and state.tier == 0 then
    state.tier = 1
  elseif (kind == 6 and state.tier == 0) or (kind == 7 and state.tier == 1) then
    for _, raw in ipairs(product.rewards) do
      local amount = raw:match("^1:21000007:(%d+)$")
      if amount then addExp(state, config, tonumber(amount)) end
    end
    state.tier = 2
  else
    return nil, "PASSPORT_LOCKED"
  end
  return true
end

local function appendItems(out, raw)
  for _, tuple in ipairs(raw) do
    local item, count = tuple:match("^1:(%d+):(%d+)$")
    if not item then return false end
    out[#out+1] = {tupleType=ProtoEnum.TUPLE_TYPE.ITEM, itemId=tonumber(item), count=tonumber(count)}
  end
  return #raw > 0
end

-- GetBattlePassInfoRsp updates the home cache and red dots. An open window
-- also holds a separate selected row. Its cross-day handler refreshes the
-- task renderer, but cannot resolve an expired phase in the new list.
function Passport.refresh(replies, now, push)
  if not PassportData then return end
  local selected = PassportData.info
  local response = replies.GetBattlePassInfoReq({}, {now=now})
  push("GetBattlePassInfoRsp", response)
  local window = WinResConfig and WinResConfig.PassportWindow
  if not selected or not window or not UIMgr:IsWindowOpen(window.name) then return end
  local nextPhase = response.info[1]
  if nextPhase and nextPhase.passPortId == selected.passPortId and nextPhase.endStamp == selected.endStamp then
    PassportData.info = PassportData.GetPassInfo(selected.passPortId)
    UIMgr:SendWindowMessage(window.name, WindowMsgEnum.Common.E_MSG_CROSS_DAY)
    return
  end
  for _, name in ipairs({"PassportLevelUpTipsWindow", "PassportBuyLevelWindow", "PassportBuyWindow", "PassportWindow"}) do
    local entry = WinResConfig[name]
    if entry and UIMgr:IsWindowOpen(entry.name) then UIMgr:CloseWindow(entry.name) end
  end
  FloatTipsUtil.ShowWarnTips("本期凭证已结束，请重新进入")
end

function Passport.bind(replies, profile, write, codec, shared)
  clock = shared.clock
  replies.GetBattlePassInfoReq = function(_, context)
    if not unlocked(profile) then return {info=codec.array()} end
    return {info={info(profile, context and context.now or clock:now(), codec)}}
  end

  write("BattlePassTaskRewardReq", function(draft, request, _, _, now)
    if not unlocked(draft) then return nil, "PASSPORT_LOCKED" end
    now = effective(draft, now)
    local state, config = current(draft, now, true)
    if request.phaseId ~= config.id then return nil, "PASSPORT_EXPIRED" end
    if state.level >= config.level_max or state.weekExp >= config.exp_max then return nil, "PASSPORT_LIMIT" end
    local gained = 0
    tasks(state, config, now, function(row, task, key, uid)
      if (request.taskUid == 0 or request.taskUid == uid)
          and not task.claimed and task.value >= row.task_parameter[1] then
        local amount = addExp(state, config, math.min(row.passport_exp, config.exp_max - state.weekExp))
        if amount > 0 then
          gained, state.weekExp = gained + amount, state.weekExp + amount
          task.claimed, state.tasks[key] = true, task
        end
      end
    end)
    if gained == 0 then return nil, "PASSPORT_EMPTY" end
    return {exp=gained, info=info(draft, now, codec)}
  end)

  write("BattlePassBuyLevelReq", function(draft, request, _, allocate, now)
    if not unlocked(draft) then return nil, "PASSPORT_LOCKED" end
    local state, config = current(draft, now, true)
    if request.phaseId ~= config.id then return nil, "PASSPORT_EXPIRED" end
    if not integer(request.buyLevel, 1, config.level_max - state.level) then return nil, "PASSPORT_LIMIT" end
    local costs, rows, target = {}, levels(config), state.level + request.buyLevel
    -- The original preview prices destination rows, including level 50.
    for level = state.level + 1, target do
      if not appendItems(costs, rows[level].next_cost) then return nil, "INVALID_ITEM" end
    end
    local batch, code = shared.wallet.apply(draft, costs, {}, shared, allocate, now)
    if not batch then return nil, code end
    state.level = target
    if target == config.level_max then state.exp = 0 end
    return {phaseId=config.id, level=target}
  end)

  write("BattlePassGetRewardReq", function(draft, request, _, allocate, now)
    if not unlocked(draft) then return nil, "PASSPORT_LOCKED" end
    local state, config = current(draft, now, true)
    if request.phaseId ~= config.id then return nil, "PASSPORT_EXPIRED" end
    local all = request.rewardAll == true
    if not all and not integer(request.rewardLv, 0, state.level) then return nil, "PASSPORT_EMPTY" end
    local grants, allowed = {}, false
    for _, track in ipairs(tracks(config, state)) do
      if all or request.passId == track.id then
        allowed = true
        local rows = {}
        for _, row in pairs(TableData.GetTable("BaseBattlePassReward")) do
          if row.pass_id == track.id then rows[row.level] = row end
        end
        for level = 0, state.level do
          local bit = 1 << level
          if (all or level == request.rewardLv) and state[track.field] & bit == 0 then
            if not rows[level] or not appendItems(grants, rows[level].reward) then return nil, "INVALID_ITEM" end
            state[track.field] = state[track.field] | bit
          end
        end
      end
    end
    if not allowed then return nil, "PASSPORT_LOCKED" end
    if #grants == 0 then return nil, "PASSPORT_EMPTY" end
    local batch, reason = shared.wallet.apply(draft, {}, grants, shared, allocate, now)
    if not batch then return nil, reason end
    local goods, code = shared.wallet.rewardTuples(batch)
    if not goods then return nil, code end
    return {goods=goods, info=info(draft, now, codec)}
  end)
end

return Passport
