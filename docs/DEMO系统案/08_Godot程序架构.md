# Godot 程序架构

## 当前工程实现

M8.5 起实际边界以[第 31 章](31_系统边界与MOD扩展合同.md)为准。以下目录、单例和 EventBus 为早期建议。当前采用 App 装配、显式命令/快照、会话模块和候选事务，尚未实现通用事件总线。

## 1. 架构目标

程序结构要支持快速替换配置、保存加载、系统解耦和后续扩展。核心玩法系统不直接依赖具体 UI 节点，也不在场景脚本中保存设计数据。

## 2. 推荐目录

res://
  scenes/
    bootstrap/
    train/
    world_map/
    exploration/
    combat/
    camp/
    ui/
  scripts/
    core/
    data/
    systems/
    train/
    world_map/
    exploration/
    combat/
    companions/
    quests/
    save/
    debug/
  data/
    balance/
    content/
    localization/
  art/
  audio/
  tests/

## 3. 自动加载单例

### GameRoot

负责启动、场景切换、暂停和全局信号。它不直接处理火车或战斗规则。

### DataRegistry

负责加载 CSV 和 JSON，提供按 ID 查询的数据对象，执行字段校验，并记录配置版本和来源。所有系统通过它读取设计数据。

### GameState

负责当前存档中的玩家状态，包括火车、资源、队友、地图开放、任务进度和世界状态。

### EventBus

负责跨系统事件，例如资源变化、车厢改造完成、队友受伤、任务完成和地图开放。

### SaveService

负责存档序列化、版本迁移、临时存档和损坏恢复。

### DebugService

负责开发模式指令、配置重载、运行时面板和测试快捷键。

## 4. 系统分层

数据层包含 DataRegistry、配置数据类、ID 引用、校验器和本地覆盖配置。数据层不依赖 UI。

领域层包含火车计算、资源库存、任务进度、战斗属性、掉落结算、移动消耗和地图状态。领域层只接收明确输入并返回结果。

表现层包含场景、角色、特效、动画、UI 和音频。表现层订阅领域层事件，不能自行修改存档数据。

流程层负责从地图到火车、从火车到小地图、从小地图到结算的流程切换。

## 5. 场景职责

| 场景 | 负责 | 不负责 |
|---|---|---|
| Main.tscn | 启动和自动加载 | 具体玩法 |
| TrainHub.tscn | 横向剖面、车厢聚焦、设备与岗位交互 | 资源规则本身 |
| WorldMap.tscn | 节点选择、路线预览 | 战斗计算 |
| ExplorationMap.tscn | 玩家、敌人、搜刮点和撤离 | 存档写入细节 |
| Camp.tscn | 治疗、制作、临时休息 | 任务数据定义 |
| BattleResult.tscn | 展示结算 | 决定掉落规则 |

## 6. 推荐领域服务

- TrainService 处理车厢购买、安装、拆除、重量、电力和损伤。
- InventoryService 处理资源增减、容量和交易。
- TravelService 处理节点移动、燃料消耗、时间和事件抽取。
- ExplorationService 处理小地图进入、搜刮带出和撤离结算。
- CombatService 处理伤害、倒地、技能冷却和敌人状态。
- 主角与队友共享角色属性和独立装备规则。CompanionService 处理两个同行席、岗位、伤势、信任和专业能力。
- QuestService 处理任务目标、奖励和解锁。
- LootService 处理掉落表、搜刮权重和带出结果。

敌人行为层依赖只读感知与导航快照，输出移动和攻击意图。物理层返回首次接触，战斗层结算伤害与死亡，掉落层按停靠批次预算分配。探索层是唯一的战场收益提交入口。场景节点只表现预警、交互和已裁决结果。

## 7. 数据流

改造车厢的流程为 UI 请求、TrainService 校验、InventoryService 扣除资源、GameState 写入车厢、EventBus 发出 train_changed、TrainHub 更新模型和外观、SaveService 标记存档脏状态。

小地图搜刮的流程为玩家互动、ExplorationService 查询搜刮点、LootService 按配置抽取、临时背包增加、UI 展示、撤离时写入 GameState、QuestService 检查目标。

铁路事件的流程为 TravelService 计算移动结果、EventService 查询事件配置、UI 展示选项、选项执行领域服务、记录结果、刷新地图和火车状态。

## 8. 数据对象建议

TrainState 保存 engine_id、car_slots、installed_modules、external_attachments、fuel_amount、damage_by_car、total_weight_cache 和 power_used_cache。

队伍状态分别记录固定主角 ID、两个同行 ID 和战斗中临时主控 ID。角色状态按角色 ID 保存生命、伤势、装备实例与成长。队友另存岗位和信任。探索期间的弹匣、技能冷却和位置按角色独立维护。

MapState 保存 unlocked_nodes、visited_nodes、cleared_exploration_maps、active_events 和 route_condition_by_id。

## 9. 信号建议

inventory_changed、train_changed、train_damage_changed、companion_state_changed、travel_started、travel_event_started、exploration_entered、loot_obtained、exploration_exited、quest_progressed、quest_completed 和 config_reloaded。

## 10. 禁止事项

- 禁止在 UI 脚本直接修改 GameState。
- 禁止用节点名称作为存档 ID。
- 禁止在场景脚本内写设计数值。
- 禁止通过复制粘贴为不同敌人写不同伤害逻辑。
- 禁止让一个全局单例承担所有领域规则。
- 禁止把临时背包直接当成永久库存。

## 11. 配置驱动实现要求

所有领域服务需要以 ID 查询配置。业务代码只调用数据访问接口和领域方法。武器伤害、射击间隔和技能冷却由 weapons.csv 与 companions.csv 提供。火车重量、安装格和模块效果由车厢配置提供。掉落、任务奖励和事件选项由 JSON 提供。

## 12. 测试分层

数据测试检查 CSV、JSON、ID 引用和边界值。领域测试检查资源增减、车厢安装、燃料公式、战斗伤害和任务结算。场景测试检查交互、UI 刷新、场景切换和输入映射。流程测试检查从出发到搜刮返回再到改造的完整循环。