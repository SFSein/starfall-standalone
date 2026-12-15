# T05 成员属性投影与等级字段核对

本文沿用 [#41](https://github.com/luckyking232/starfall-standalone/pull/41) 整理的成员字段表，对照固定客户端 build 23 的 `Proto.Schema`、`CardData` 和配置表核对。下文的实现说明以 [`test@888fc62`](https://github.com/luckyking232/starfall-standalone/tree/888fc62f42991eaacb5a4349bc44e97e8d981d59) 为准。成员养成与衣装、徽章、图鉴分别由 [#37](https://github.com/luckyking232/starfall-standalone/issues/37)、[#38](https://github.com/luckyking232/starfall-standalone/issues/38)、[#40](https://github.com/luckyking232/starfall-standalone/issues/40) 跟进。

## 一、101401 GetAllCardsRsp 与 CardInfo

`GetAllCardsRsp` 的字段 1 为 `cardList`，每一项是一个 `CardInfo`。字段 2 为 `syncKey`。客户端需要完整的成员对象，存档只保存必要的事实。下表最后一列说明[成员模块](../runtime/StandaloneMembers.lua)与[登录投影](../runtime/StandaloneBootstrap.lua)如何构造回包。

| 号 | 字段 | 类型 | 语义 | 存档或回包来源 |
|---|---|---|---|---|
| 1 | `cardUid` | `int64` | 成员实例 ID | 新成员在事务内通过 `allocate()` 取号，重登沿用原值 |
| 2 | `uin` | `int64` | 所属玩家 | `profile.actor.uin` |
| 3 | `cardId` | `int32` | 角色配置 ID | 存档值，对应 `BaseCard.id` |
| 4 | `level` | `int32` | 角色内部等级 | 存档原值，显示等级见第三节 |
| 5 | `quality` | `int32` | 突破阶段 | 成员存档值，关联 1403 `QualityUpCardReq` |
| 6 | `grade` | `int32` | 觉醒等级／星级 | 成员存档值，关联 1405、1416 |
| 7 | `power` | `int32` | 战力 | 根据属性与权重计算，见第四节 |
| 8 | `exp` | `int32` | 当前经验 | 成员存档值 |
| 9 | `skill2Level` | `map<int32, int32>` | 技能 ID 到等级 | 基线调用 `CardData.GetCardSkillFromConfig` |
| 10 | `gradeUpSkills` | `map<int32, int32>` | 觉醒影响的技能等级 | 基线为空表 |
| 11 | `attributes` | `map<int32, int32>` | 属性 ID 到数值，不含徽章加成 | 调用 `CardData.CalculatorCardAttr` |
| 12 | `fashionId` | `int32` | 当前衣装 | 基线取 `BaseCard.fashion_id`，校验 `BaseFashion` |
| 13 | `ownFashionIds` | `map<int32, int64>` | 衣装 ID 到获得时间 | 基线使用默认衣装和账号创建时间 |
| 14 | `wearBadgeUids` | `repeated int64` | 已穿戴徽章的实例 ID | 基线为空列表 |
| 15 | `badgeSuitIds` | `repeated int32` | 当前生效的套装 ID | 基线为空列表 |
| 16 | `badgeAttributes` | `repeated string` | 徽章加成，格式为 `attrId:initValue:extraRatio` | 基线为空列表 |
| 17 | `badgeId2Levels` | `map<int32, int32>` | 徽章配置 ID 到等级 | 基线为空表 |
| 18 | `focus` | `bool` | 关注状态 | 成员存档值，缺省为假，关联 1417 |
| 19 | `handBookReward` | `bool` | 图鉴奖励领取标记 | 基线固定为假，关联 1419 |

## 二、账号与成员身份

`101102 GetActorInfoRsp.actor` 和 `101002 EnterGameRsp.actor` 使用 `ActorInfo`。其中 2 为 `uin`，3 为 `exp`，4 为 `level`，6 为 `name`，8 为 `faceId`，9 为 `createStamp`，18、19 分别为 `actorHead` 和 `showFashionIds`。本地账号数据来自 `profile.actor`。

账号等级决定导航等功能门槛，成员等级决定角色成长。比如[当前新档](../config/local-seed.json)的账号为 3 级，四名初始成员各为 1 级。普通队伍按 `cardId` 引用成员，关卡阵位按 `cardUid` 引用实例，详见[成员与普通编队](members-teams.md)。

## 三、内部等级、显示等级与增量键

### 从内部等级查显示等级

按 `cardId` 取得角色的 `grow_model_id`，再使用原版成长表中的 `level_show`。读档时保留内部等级，避免把显示等级写回后丢失突破阶段对应的成长位置。

```lua
local base = CardData.GetBaseConfig(card.cardId)
local row = CardData.GetCardLevelUpConfig(base.grow_model_id, card.level)
local displayLevel = row.level_show
```

以 `cardId=10000101`（`grow_model_id=40002102`）为例，以下数值由固定版原函数在宿主读表得到。

| 内部等级 | BaseCardLevelUp.id | 显示等级 |
|---:|---:|---:|
| 1 | 40002102001 | 1 |
| 55 | 40002102055 | 25 |
| 280 | 40002102280 | 60 |
| 281 | 40002102281 | 61 |

### 读懂升级应答

`101402 LevelupCardRsp` 与 `101403 QualityUpCardRsp` 都通过 `updateInfo` 携带 `CardUpdate`。它的字段 1 是 `cardId`，字段 2 是 `basic` 映射。映射的键由 `CARD_BASE_ATTR` 定义，和第一节的 `CardInfo` 字段号属于两套编号。

| 含义 | CardInfo 字段号 | CardUpdate.basic 键 |
|---|---:|---:|
| 内部等级 | 4 | 1 |
| 突破 | 5 | 2 |
| 觉醒／星级 | 6 | 5 |
| 战力 | 7 | 6 |
| 经验 | 8 | 7 |

因此，贡献者提供的示例 `basic = {[1]=281, [6]=8064}` 按固定版枚举读作内部等级 281、战力 8064。要把某条记录对应到界面上的等级，还要核对客户端版本、同一角色和同一时点。上面的菲尼斯样例只说明查表方式。

## 四、属性、徽章与战力

基线先根据 `cardId`、`quality`、`grade` 取得技能，再调用原版 `CardData.CalculatorCardAttr(card, {})`。原协议将不含徽章加成的全量属性放在 `attributes`，将穿戴加成放在 `badgeAttributes`。接入徽章时要分别验证基础属性、装备加成和最终战力，避免在基础属性和客户端展示中重复加成。

基线尚无已穿戴徽章，`makeCards` 对参与计算的属性按 `BaseAttribute` 加权，最后统一除以 10000 并向下取整。

```lua
local weights = TableData.GetTable("BaseAttribute")
local total = 0
for id, value in pairs(card.attributes) do
  total = total + value * weights[id].power
end
card.power = math.floor(total / 10000)
```

## 五、物品与成员同步

`101301 GetItemsRsp` 的字段 1 为 `items`，字段 2 为 `syncKey`。`ItemInfo` 的字段 1 至 5 依次为 `itemUid`、`uin`、`count`、`itemId`、`expireStamp`。欧泊、金币和理性的编号依次为 21000001、21000003、21000004。

原协议中 `101106 EventNotifyRsp` 的事件类型 3 对应 `SyncItemsRsp`。本项目在事务成功后直接发送 `101302 SyncItemsRsp`，先更新原版物品缓存，再交付业务应答。同一笔改动只走一条同步路径。养成接入时让扣费和成员变化在同一笔[存档事务](profile-transactions.md)里提交，扣发示例见[钱包与理性](wallet-energy.md)。

## 六、复核入口

按[构建手册](build.md)准备固定版参考文件。可从 `Proto.Schema` 核对 `CardInfo`、`CardUpdate` 和 `CARD_BASE_ATTR`，用第三节的原版函数核对成长表。仓库的[运行时测试](../tests/lua/runtime_test.lua)展示了如何加载原版服务和配置。跨版本抓包和未随仓库提供的界面样本只作为研究线索。
