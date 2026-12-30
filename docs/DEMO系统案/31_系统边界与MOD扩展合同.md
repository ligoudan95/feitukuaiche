# 31 系统边界与 MOD 扩展合同

基线为已验收 M8（0681f0b）。M8.5 在 refactor/m8-m9-decoupling 分支迭代，main 与 M8 存档保留。完成后继续 W13，后续编号不变，日历尚未重排。

## 1 依赖方向

App 负责装配与场景流程，分别创建库存、角色、旅行、任务、列车与探索服务。探索服务协调弹道、敌人和小队。Squad 作为兼容协调器，通过 BattleContext 的显式端口组织弹药、目标、技能、救援、跟随与动作计时模块。核心组件不依赖 App、场景、永久角色服务与文件存档。

BattleContext 允许共享可变战场实体，但永久角色、携行、规则与武器输入以副本进入。动作调度只控制计时、打断和完成调用，换弹、部署和医疗分别注册完成处理。

SaveService 只负责字节、临时文件、备份与恢复，委托 SaveCodec 处理版本与兼容，LegacySaveMigration 处理历史迁移，StateSchema 组合角色、地图、库存等校验。人物模型不再校验旧货场箱子和敌人。

核心模块仍使用 Godot 的 RefCounted、Vector2 和导航 API，可脱离具体场景测试。本轮没有迁移到独立于 Godot 的库。

## 2 数据归属

| 数据 | 所属与规则 |
|---|---|
| 永久资源数量与堆叠 | InventoryService，calculate 在副本计算增减 |
| 人物、编组与装备所在位置 | CrewModel / CompanionService，EquipmentPolicy 纯计算交换 |
| 携行与质量 | LoadoutPolicy，输入定义、请求和可用量，输出数量与克数 |
| 列车与旅行 | TrainService / TravelService，在候选服务运行，只能发布声明的根字段 |
| 任务和成长 | QuestService / GrowthPolicy，同笔候选包含资源、解锁、任务和成长 |
| 弹匣、预留、临时背包、技能与位置 | BattleContext，本次探索会话 |
| 回车生命、伤势、次数与地图差量 | ExplorationSettlement / RecoveryPolicy，纯候选后一次提交 |
| 字节和备份 | SaveService，不直接实现角色和战斗规则 |

TransactionService 私有保存 expected、changes 与 result 副本。修改外部预览不会污染候选。提交比较原快照，校验候选副本，再次确认原状态未变，最后连续应用根字段。失败、取消和越权根修改均不发布。新建可选字段同时校验原来的存在状态。

事务内存去重限定在事务对象生命周期，同笔重复 commit 返回原结果。跨进程防重仍由任务 claimed、run_id、已提交摘要和存档流程保证。本轮未引入持久化通用事务日志，不承诺所有未来操作天然具备跨进程恰好一次语义。M9 待选结算需持久化冻结候选和操作编号，再使用统一提交接口。

保留现有 GameState 字典和旧查询入口，减少存档迁移风险。内部可信服务与测试仍存在可写查询，不能作为 MOD 公共脚本 API。新增写入必须通过所属服务，多系统操作经候选事务提交。

## 3 输入和表现

ExplorationCommands 处理切人、取消、技能、装填、用药、小队指令与暂停收尾。场景不再写 preview、selected_id、job 或弹匣，不调用小队内部变更方法。ExplorationReadModel 与 SquadReadModel 提供深拷贝，改变显示副本不能改变实际战斗。音效和通知通过 take_feedback 消费。

observer 保留编辑器与场景测试的重定位接缝，检查有限坐标与合法地面，不作为 MOD 移动 API。正常移动仍走 step 和碰撞。测试明确使用领域测试接缝设置样本，不能通过显示副本写战斗。

角色界面仍直接读取 App 永久状态作展示，修改调用角色服务。App 不是数据安全沙箱。当前小地图通过深拷贝获得清晰边界，大地图和大量敌人应后续评估按版本增量快照，保持接口语义不变。

## 4 内容包合同 v1

默认不启用 MOD。运行时只读取 user://mods/enabled.json 中 enabled 数组明确列出的包目录，例如 {"enabled":["fieldkit"]}。包文件位于 user://mods/fieldkit/manifest.json。ID 为小写字母起始，后接小写字母、数字或下划线，最长 48 字符，保留 core。目录 ID 禁止路径字符，清单上限 1 MiB。

完整例子放在 mods/examples/fieldkit/manifest.json。必填 schema、api、id、version、tables，可选 requires 和 overrides。当前 schema 与 api 均为 1。requires 使用精确三段版本，不解析范围。缺依赖、重复 ID、循环依赖和未知字段拒绝整组加载。

v1 支持 resources、weapons、equipment。每行由 id、extends 和 fields 组成，从合法父定义继承并覆盖已有字段。新增 ID 必须为 包ID:对象ID。覆盖已有对象必须声明 表名/对象ID。继承或覆盖其他包必须声明其精确版本依赖。无依赖关系的包同时修改一个对象时报冲突。

先按依赖拓扑排序，同层按 ID 字典序，不使用目录枚举顺序。同包条目按数组顺序解析，父条目先声明。数值范围、整数、引用和全局校验均通过后，才替换当前注册表。失败只更新 pack_errors，保留原表、文档和内容锁。

row_snapshot 和 content_snapshot 返回副本。旧 get_row/get_table 为内部兼容入口。包不能加载脚本或任意资源，不能新增尚未实现的行为。示例增加 fieldkit:wire 资源、fieldkit:carbine 枪械与装备，默认不发放免费物品。测试创建普通装备实例后验证装备、射击、入库与保存加载。

## 5 存档与内容兼容

无 MOD 的 M8 文件继续按结构 3、内容 3、构建 M8-1 读取，旧 1/2 迁移集中在 LegacySaveMigration。原文件保留。

MOD 存档保存按加载顺序排列的包 ID、精确版本、API 和规范 JSON 摘要。默认槽为 demo_mod_内容锁摘要.json，无 MOD 继续 demo_m8.json。显式测试槽也检查内容锁。缺包、换包和同版本内容变化都不能静默继续或覆盖原档。

当前采用精确内容兼容，改描述也会改变摘要。未来可实现显式内容迁移、兼容声明与缺失定义占位，本轮不自动推断。切换组合后若默认槽无进度则显示无对应存档，原组合文件仍保留，恢复匹配组合即可继续。

## 6 长期扩展顺序

1. M9、M10 使用既有事务与来源接口完成部分拾取、待选结算、生产交易，公共合同持续加测试。
2. 扩展 schema 到敌人、任务、地图与掉落，同时把主线硬编码迁为内容定义。加载、引用校验、实例化、保存与恢复都有测试后才开放类型。
3. 定义稳定行为与效果注册，新增引擎处理器同时声明 API 与状态迁移。
4. 若决定开放脚本 MOD，再设计权限、生命周期、错误隔离、存档命名空间和可信度。直接加载 GDScript 不构成安全隔离。
5. 最后接资源包、分发和社区工具，另测导出包行为。外部接口不依赖私有字典字段、节点名或当前文件布局。

## 7 仍保留的边界

本轮仍为固定四人、固定主线和已有敌人 AI。新增角色、任意技能效果、地图任务 MOD 未开放。列车旅行仍共享 GameState 输入，但跨根写入已有事务白名单。Squad 仍为兼容协调器，战场内部仍使用字典实体。全局数据校验还含 DEMO 内容约束。

这轮交付可验证的数据 MOD 基础与可维护边界，未把工程改造成能任意替换全部系统的插件引擎。后续沿服务和测试渐进收紧。

## 8 验证入口

运行 tools/run_headless_validation.ps1 和 python -m pytest -q tests。架构专项为 tests/run_architecture_tests.gd，静态边界为 tests/test_architecture_boundaries.py。D01～D05 实际验证与限制见[实施记录](../implementation/M8.5_系统解耦与数据扩展.md)。
