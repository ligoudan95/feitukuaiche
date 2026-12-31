# DEMO 配置表

这些文件是系统案中的可编辑设计数据样例。Godot 工程落地时建议把它们复制到 res://data/balance/ 和 res://data/content/，或由 DataRegistry 统一读取本目录。

## 使用规则

1. 修改前先确认字段含义。
2. 不修改已有 ID，除非同步处理存档迁移。
3. 新增内容先增加配置行，再制作场景和资源。
4. JSON 修改后执行格式校验。
5. 调整数值后运行旧货场固定流程。

## 建议拆分

- balance 目录保存车厢、模块、角色、武器、敌人和资源数值。
- content 目录保存地图、任务、事件和掉落。
- input 目录保存输入映射。
- debug 目录保存开发模式配置。

## 配置表中的数字

表格中的数值是 DEMO 初版基线。正式实现时不能再在 GDScript、场景 Inspector 或 UI 脚本中写第二份相同数值。
## M10 经营配置

train_rules.json 保存车头、牵引、车况、维修、救援和批量边界，station_offers.json 保存灰烬站报价，recipes.json 保存即时生产配方。三份均由 DataRegistry 集中加载及校验。线路基础油耗只从 routes.json 读取，maps.csv 不再保存该字段。经济子存档使用 v1，主存档结构维持 v3。
