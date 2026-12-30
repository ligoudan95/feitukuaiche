extends SceneTree

const DataRegistryScript = preload("res://scripts/core/data_registry.gd")
const InventoryServiceScript = preload("res://scripts/core/inventory_service.gd")
const TrainServiceScript = preload("res://scripts/core/train_service.gd")
const TravelServiceScript = preload("res://scripts/core/travel_service.gd")
const SaveServiceScript = preload("res://scripts/core/save_service.gd")
const ExplorationServiceScript = preload("res://scripts/core/exploration_service.gd")

var checks := 0
var failures := 0


func _init() -> void:
    test_partial_pickup_and_reentry()
    test_exact_weight_release()
    test_duplicate_body_and_settlement()
    test_pending_settlement_round_trip()
    print("M9 checks: %d, failures: %d" % [checks, failures])
    quit(int(failures > 0))


func check(value: bool, message: String) -> void:
    checks += 1
    if not value:
        failures += 1
        push_error(message)


func context(saved: Dictionary = {}) -> Dictionary:
    var registry = DataRegistryScript.new()
    check(registry.load_all(), "M9 配置加载失败")
    var state: Dictionary = registry.get_document("initial_state").state.duplicate(true) if saved.is_empty() else saved
    var inventory = InventoryServiceScript.new()
    inventory.setup(registry, state)
    var train = TrainServiceScript.new()
    train.setup(registry, inventory, state)
    var travel = TravelServiceScript.new()
    travel.setup(registry, inventory, train, state)
    var exploration = ExplorationServiceScript.new()
    exploration.setup(registry, inventory, state)
    state.current_node_id = "old_yard"
    if not state.visited_nodes.has("old_yard"):
        state.visited_nodes.append("old_yard")
    return {"registry":registry, "state":state, "inventory":inventory, "train":train, "travel":travel, "exploration":exploration}


func open_box(service, id: String) -> Dictionary:
    var box: Dictionary = service.get_container(id)
    var pos := Vector2(box.position.x, box.position.y)
    service.battle.enter(pos)
    var result: Dictionary = service.interact(pos)
    if result.get("pending", false):
        result = service.advance_unlock(service.battle.settings.unlock_seconds)
    service.battle.enter(service.battle.space.door)
    return result


func test_partial_pickup_and_reentry() -> void:
    var c := context()
    var e = c.exploration
    check(e.start_exploration("old_yard").ok, "W13 无法进入旧货场")
    e.state.exploration.temporary_inventory.scrap = 20
    e.squad.supply("scrap", 20, "test")
    var result := open_box(e, "entrance_crate")
    check(result.ok, "W13 部分拾取失败")
    check(not e.state.exploration.cleared_containers.has("entrance_crate"), "部分拾取错误清空来源")
    check(e.state.exploration.sources.entrance_crate.remaining.size() > 0, "部分拾取未保存来源余量")
    e.battle.enter(e.battle.space.door)
    check(e.extract().ok, "部分拾取撤离失败")
    var visit: Dictionary = c.state.visit
    check(visit.get("container_rewards", {}).has("entrance_crate"), "同站余量未写入停靠批次")
    var resumed := context(c.state)
    check(resumed.exploration.start_exploration("old_yard").ok, "同站重进失败")
    check(resumed.exploration.get_container("entrance_crate").rewards == visit.container_rewards.entrance_crate, "同站重进刷新箱子")


func test_exact_weight_release() -> void:
    var c := context()
    var e = c.exploration
    check(e.start_exploration("old_yard").ok, "W13 重量测试无法进入")
    e.state.exploration.temporary_inventory.scrap = 21
    e.squad.supply("scrap", 21, "test")
    check(e.squad.weight() == 5020, "5.02 千克基线错误")
    e.squad.consume("ammo", "train")
    check(e.squad.weight() == 5000, "消耗一发未释放 0.02 千克")
    var possible: Dictionary = e._possible_rewards(e.get_container("entrance_crate"))
    check(possible.is_empty(), "满载后仍错误允许继续装入")


func test_duplicate_body_and_settlement() -> void:
    var c := context()
    var e = c.exploration
    check(e.start_exploration("old_yard").ok, "W14 重复来源测试无法进入")
    var enemy: Dictionary = e.battle.actors["raider_entrance"]
    e.battle.register_body(enemy, "test", "lead_lan")
    e.battle.register_body(enemy, "test", "lead_lan")
    check(e.battle.run.drops.size() == 1 and e.battle.run.defeated_enemies.size() == 1, "同帧重复击杀生成多具尸体")
    e.battle.enter(e.battle.space.door)
    var first: Dictionary = e.extract()
    check(first.ok, "W14 首次结算失败")
    var id := String(c.state.last_exploration_result.report.settlement_id)
    check(not id.is_empty(), "结算缺少稳定 settlement_id")
    check(not e.extract().ok and String(c.state.last_exploration_result.report.settlement_id) == id, "重复结算改变原结果")


func test_pending_settlement_round_trip() -> void:
    var c := context()
    c.state.inventory.scrap = 680
    var e = c.exploration
    check(e.start_exploration("old_yard").ok, "W14 待选测试无法进入")
    check(open_box(e, "entrance_crate").ok, "待选测试搜箱失败")
    e.battle.enter(e.battle.space.door)
    var result: Dictionary = e.extract()
    check(result.ok and result.get("pending", false), "超仓未生成待选结算")
    check(e.has_pending_settlement(), "待选结算未写入内存")
    var path := "user://m9_pending_%d.json" % OS.get_process_id()
    var save := SaveServiceScript.new(c.registry, path)
    check(save.save_state(c.state).ok, "待选结算无法保存")
    var loaded := save.load_state()
    check(loaded.ok and loaded.state.pending_settlement.settlement_id == c.state.pending_settlement.settlement_id, "待选结算读档不一致")
    var resumed := context(loaded.state)
    check(resumed.exploration.resolve_pending_settlement(true).ok, "待选结算确认失败")
    check(resumed.state.pending_settlement.is_empty(), "待选结算确认后仍存在")
    check(not resumed.exploration.resolve_pending_settlement(true).ok, "待选结算重复提交未拒绝")
    DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
    DirAccess.remove_absolute(ProjectSettings.globalize_path(path + ".bak"))
