extends SceneTree

const DataRegistryScript = preload("res://scripts/core/data_registry.gd")
const InventoryServiceScript = preload("res://scripts/core/inventory_service.gd")
const TrainServiceScript = preload("res://scripts/core/train_service.gd")
const SaveServiceScript = preload("res://scripts/core/save_service.gd")
const TravelServiceScript = preload("res://scripts/core/travel_service.gd")
const ExplorationServiceScript = preload("res://scripts/core/exploration_service.gd")

var passed := 0
var failures: Array[String] = []

func _init() -> void:
    _run_test("配置加载", _test_config_loading)
    _run_test("安装和重复安装", _test_install_and_duplicate)
    _run_test("车厢兼容性", _test_car_compatibility)
    _run_test("拆除返还", _test_remove_refund)
    _run_test("返还失败不改变车厢", _test_remove_refund_capacity_failure)
    _run_test("临时存档读写", _test_save_round_trip)
    _run_test("连续存档备份", _test_save_backup)
    _run_test("损坏正式存档回退备份", _test_corrupt_save_fallback)
    _run_test("路线预览与燃料计算", _test_route_preview)
    _run_test("麦的断轨抢修", _test_engineer_rail_repair)
    _run_test("断轨失败恢复", _test_search_parts_damage_recovery)
    _run_test("旅行重复请求拒绝", _test_duplicate_travel_rejected)
    _run_test("旅行中断存档恢复", _test_pending_travel_save_restore)
    _run_test("旧货场探索搜刮撤离", _test_exploration_extract)
    _run_test("探索倒地保留任务物品", _test_exploration_failure_keeps_objective)
    _run_test("编队校验、停靠和入口限制", _test_party)
    _run_test("任的侦察与苏的恢复", _test_support)
    _run_test("倒地重进与撤离原子性", _test_retry)
    _run_test("主线奖励与红沙门槛", _test_reward_flow)
    _run_test("领取前后读档与旧版迁移", _test_m4_save)
    _run_test("M4 配置错误定位", _test_bad_config)
    if failures.is_empty():
        print("M1/M2/M3/M4 headless tests passed: %d" % passed)
        quit(0)
        return
    for failure in failures:
        push_error(failure)
    print("M1/M2/M3/M4 headless tests failed: %d" % failures.size())
    quit(1)

func _run_test(test_name: String, callback: Callable) -> void:
    var result: Dictionary = callback.call()
    if result.get("ok", false):
        passed += 1
        print("PASS  " + test_name)
    else:
        failures.append("FAIL  %s  %s" % [test_name, result.get("error", "unknown error")])

func _new_context(saved: Dictionary = {}) -> Dictionary:
    var registry = DataRegistryScript.new()
    if not registry.load_all():
        return {"ok": false, "error": "配置加载失败: " + "; ".join(registry.get_errors())}
    var state: Dictionary = registry.get_document("initial_state").get("state", {}).duplicate(true)
    if not saved.is_empty():
        state = saved
    var inventory = InventoryServiceScript.new()
    inventory.setup(registry, state)
    var train = TrainServiceScript.new()
    train.setup(registry, inventory, state)
    var travel = TravelServiceScript.new()
    travel.setup(registry, inventory, train, state)
    var exploration = ExplorationServiceScript.new()
    exploration.setup(registry, inventory, state)
    var quests = preload("res://scripts/core/quest_service.gd").new()
    quests.setup(registry, inventory, state, travel)
    return {"ok": true, "quests": quests, "party": exploration.party, "registry": registry, "state": state, "inventory": inventory, "train": train, "travel": travel, "exploration": exploration}

func _test_config_loading() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    var registry = context.get("registry")
    var state: Dictionary = context.get("state", {})
    if registry.get_table("resources").size() != 7:
        return {"ok": false, "error": "资源配置数量不正确"}
    if state.get("inventory", {}).get("credit", 0) != 300:
        return {"ok": false, "error": "初始货币不正确"}
    return {"ok": true}

func _test_install_and_duplicate() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    context.state.unlocked_modules.append("disassembly_bench")  # M1 installation fixture
    var train = context.get("train")
    var inventory = context.get("inventory")
    var result: Dictionary = train.install_module(1, "disassembly_bench")
    if not result.get("ok", false):
        return {"ok": false, "error": "拆解台安装失败"}
    if inventory.get_amount("credit") != 260 or inventory.get_amount("scrap") != 13 or inventory.get_amount("mechanical_part") != 3:
        return {"ok": false, "error": "安装成本扣除错误"}
    var duplicate: Dictionary = train.install_module(1, "disassembly_bench")
    if duplicate.get("ok", false):
        return {"ok": false, "error": "重复安装未被拒绝"}
    if inventory.get_amount("credit") != 260:
        return {"ok": false, "error": "重复安装改变了库存"}
    return {"ok": true}

func _test_car_compatibility() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    context.state.unlocked_modules.append("disassembly_bench")  # M1 installation fixture
    var train = context.get("train")
    var result: Dictionary = train.install_module(0, "disassembly_bench")
    if result.get("ok", false):
        return {"ok": false, "error": "货运车厢错误地接受了工坊模块"}
    return {"ok": true}

func _test_remove_refund() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    context.state.unlocked_modules.append("disassembly_bench")  # M1 installation fixture
    var train = context.get("train")
    var inventory = context.get("inventory")
    var install_result: Dictionary = train.install_module(1, "disassembly_bench")
    if not install_result.get("ok", false):
        return {"ok": false, "error": "拆除测试的前置安装失败"}
    var remove_result: Dictionary = train.remove_module(1, "disassembly_bench")
    if not remove_result.get("ok", false):
        return {"ok": false, "error": "拆解台拆除失败"}
    if inventory.get_amount("credit") != 280 or inventory.get_amount("scrap") != 15 or inventory.get_amount("mechanical_part") != 4:
        return {"ok": false, "error": "拆除返还计算错误"}
    return {"ok": true}

func _test_save_round_trip() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    var state: Dictionary = context.get("state", {})
    context.state.unlocked_modules.append("disassembly_bench")  # M1 installation fixture
    var train = context.get("train")
    var install_result: Dictionary = train.install_module(1, "disassembly_bench")
    if not install_result.get("ok", false):
        return {"ok": false, "error": "存档测试的前置安装失败"}
    var save_service = SaveServiceScript.new()
    var save_path := "user://m1_headless_save.json"
    var temp_path := "user://m1_headless_save.tmp"
    var backup_path := "user://m1_headless_save.backup.json"
    var save_result: Dictionary = save_service.save_state_to_paths(state, save_path, temp_path, backup_path)
    if not save_result.get("ok", false):
        return {"ok": false, "error": "存档写入失败"}
    var file := FileAccess.open(save_path, FileAccess.READ)
    if file == null:
        return {"ok": false, "error": "存档文件不存在"}
    var payload = JSON.parse_string(file.get_as_text())
    if not (payload is Dictionary) or payload.get("state", {}).get("train", {}).get("cars", [])[1].get("installed_modules", []).find("disassembly_bench") < 0:
        return {"ok": false, "error": "存档没有保存模块状态"}
    DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path))
    if FileAccess.file_exists(ProjectSettings.globalize_path(temp_path)):
        DirAccess.remove_absolute(ProjectSettings.globalize_path(temp_path))
    if FileAccess.file_exists(ProjectSettings.globalize_path(backup_path)):
        DirAccess.remove_absolute(ProjectSettings.globalize_path(backup_path))
    return {"ok": true}

func _test_remove_refund_capacity_failure() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    var state: Dictionary = context.get("state", {})
    context.state.unlocked_modules.append("disassembly_bench")  # M1 installation fixture
    var train = context.get("train")
    if not train.install_module(1, "disassembly_bench").get("ok", false):
        return {"ok": false, "error": "返还失败测试的前置安装失败"}
    state["inventory"]["credit"] = 999999
    var before: Array = train.get_car(1).get("installed_modules", []).duplicate()
    var result: Dictionary = train.remove_module(1, "disassembly_bench")
    if result.get("ok", false):
        return {"ok": false, "error": "返还超过上限时没有拒绝"}
    var after: Array = train.get_car(1).get("installed_modules", [])
    if before != after:
        return {"ok": false, "error": "返还失败仍改变了模块列表"}
    return {"ok": true}

func _test_save_backup() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    var state: Dictionary = context.get("state", {})
    var save_service = SaveServiceScript.new()
    var save_path := "user://m1_backup_save.json"
    var temp_path := "user://m1_backup_save.tmp"
    var backup_path := "user://m1_backup_save.backup.json"
    var first: Dictionary = save_service.save_state_to_paths(state, save_path, temp_path, backup_path)
    if not first.get("ok", false):
        return {"ok": false, "error": "第一次存档失败"}
    state["inventory"]["credit"] = 260
    var second: Dictionary = save_service.save_state_to_paths(state, save_path, temp_path, backup_path)
    if not second.get("ok", false):
        return {"ok": false, "error": "第二次存档失败"}
    var loaded: Dictionary = save_service.load_state_from_paths(save_path, backup_path)
    if not loaded.get("ok", false) or loaded.get("state", {}).get("inventory", {}).get("credit", 0) != 260:
        return {"ok": false, "error": "连续存档没有读取最新状态"}
    var backup_file := FileAccess.open(backup_path, FileAccess.READ)
    if backup_file == null:
        return {"ok": false, "error": "没有生成备份文件"}
    var backup_payload = JSON.parse_string(backup_file.get_as_text())
    if not (backup_payload is Dictionary) or backup_payload.get("state", {}).get("inventory", {}).get("credit", 0) != 300:
        return {"ok": false, "error": "备份没有保留上一次状态"}
    for path in [save_path, temp_path, backup_path]:
        if FileAccess.file_exists(path):
            DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
    return {"ok": true}

func _test_corrupt_save_fallback() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    var state: Dictionary = context.get("state", {})
    var save_service = SaveServiceScript.new()
    var save_path := "user://m1_corrupt_save.json"
    var temp_path := "user://m1_corrupt_save.tmp"
    var backup_path := "user://m1_corrupt_save.backup.json"
    var first: Dictionary = save_service.save_state_to_paths(state, save_path, temp_path, backup_path)
    if not first.get("ok", false):
        return {"ok": false, "error": "损坏存档测试的第一次写入失败"}
    state["inventory"]["credit"] = 260
    var second: Dictionary = save_service.save_state_to_paths(state, save_path, temp_path, backup_path)
    if not second.get("ok", false):
        return {"ok": false, "error": "损坏存档测试的第二次写入失败"}
    var corrupt := FileAccess.open(save_path, FileAccess.WRITE)
    if corrupt == null:
        return {"ok": false, "error": "无法制造损坏存档"}
    corrupt.store_string("{broken json")
    corrupt.close()
    var loaded: Dictionary = save_service.load_state_from_paths(save_path, backup_path)
    if not loaded.get("ok", false) or loaded.get("source", "") != backup_path:
        return {"ok": false, "error": "损坏正式存档没有回退到备份"}
    if loaded.get("state", {}).get("inventory", {}).get("credit", 0) != 300:
        return {"ok": false, "error": "备份内容不是上一次有效状态"}
    for path in [save_path, temp_path, backup_path]:
        if FileAccess.file_exists(path):
            DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
    return {"ok": true}

func _test_route_preview() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    var travel = context.get("travel")
    var preview: Dictionary = travel.preview_route("old_yard")
    if not preview.get("ok", false):
        return {"ok": false, "error": "旧货场路线预览失败"}
    if int(preview.get("fuel_cost", 0)) != 5:
        return {"ok": false, "error": "路线燃料计算错误，实际 %s" % preview.get("fuel_cost", 0)}
    if preview.get("event_id", "") != "broken_rail":
        return {"ok": false, "error": "路线没有关联断轨事件"}
    return {"ok": true}

func _test_engineer_rail_repair() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    var travel = context.get("travel")
    var inventory = context.get("inventory")
    var start: Dictionary = travel.start_travel("old_yard")
    if not start.get("ok", false) or start.get("status", "") != "event_pending":
        return {"ok": false, "error": "断轨事件没有进入待处理状态"}
    var result: Dictionary = travel.resolve_pending_event("engineer_repair")
    if not result.get("ok", false):
        return {"ok": false, "error": "麦的抢修选项执行失败"}
    if travel.get_current_node_id() != "old_yard":
        return {"ok": false, "error": "处理事件后没有抵达旧货场"}
    if inventory.get_amount("mechanical_part") != 4:
        return {"ok": false, "error": "麦的抢修成本不正确"}
    if context.get("state", {}).get("travel_history", []).size() != 1:
        return {"ok": false, "error": "旅行历史没有记录"}
    return {"ok": true}

func _test_search_parts_damage_recovery() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    var travel = context.get("travel")
    var state: Dictionary = context.get("state", {})
    if not travel.start_travel("old_yard").get("ok", false):
        return {"ok": false, "error": "断轨失败恢复测试无法出发"}
    var result: Dictionary = travel.resolve_pending_event("search_parts")
    if not result.get("ok", false):
        return {"ok": false, "error": "寻找零件选项执行失败"}
    if travel.get_current_node_id() != "old_yard":
        return {"ok": false, "error": "事件失败后没有继续到达旧货场"}
    if float(state.get("train", {}).get("cars", [])[0].get("condition", 1.0)) >= 1.0:
        return {"ok": false, "error": "事件损伤没有记录"}
    return {"ok": true}

func _test_duplicate_travel_rejected() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    var travel = context.get("travel")
    if not travel.start_travel("old_yard").get("ok", false):
        return {"ok": false, "error": "重复旅行测试无法出发"}
    var duplicate: Dictionary = travel.start_travel("old_yard")
    if duplicate.get("ok", false):
        return {"ok": false, "error": "待处理事件期间重复出发没有被拒绝"}
    return {"ok": true}

func _test_pending_travel_save_restore() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    var state: Dictionary = context.get("state", {})
    var travel = context.get("travel")
    if not travel.start_travel("old_yard").get("ok", false):
        return {"ok": false, "error": "旅行存档测试无法出发"}
    var save_service = SaveServiceScript.new()
    var save_path := "user://m2_pending_save.json"
    var temp_path := "user://m2_pending_save.tmp"
    var backup_path := "user://m2_pending_save.backup.json"
    var save_result: Dictionary = save_service.save_state_to_paths(state, save_path, temp_path, backup_path)
    if not save_result.get("ok", false):
        return {"ok": false, "error": "旅行中断状态写入失败"}
    var loaded: Dictionary = save_service.load_state_from_paths(save_path, backup_path)
    if not loaded.get("ok", false):
        return {"ok": false, "error": "旅行中断状态读取失败"}
    var loaded_state: Dictionary = loaded.get("state", {})
    if loaded_state.get("pending_travel", {}).get("status", "") != "event_pending":
        return {"ok": false, "error": "读取后没有保留待处理旅行事件"}
    for path in [save_path, temp_path, backup_path]:
        if FileAccess.file_exists(path):
            DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
    return {"ok": true}

func _test_exploration_extract() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    var state: Dictionary = context.get("state", {})
    state["current_node_id"] = "old_yard"
    var exploration = context.get("exploration")
    if not exploration.start_exploration("old_yard").get("ok", false):
        return {"ok": false, "error": "无法进入旧货场"}
    if not exploration.search_container("entrance_crate").get("ok", false):
        return {"ok": false, "error": "入口箱搜刮失败"}
    var locked: Dictionary = exploration.search_container("repair_locked")
    if not locked.get("ok", false):
        return {"ok": false, "error": "工程师无法打开锁定容器"}
    var extracted: Dictionary = exploration.extract()
    if not extracted.get("ok", false):
        return {"ok": false, "error": "探索撤离失败"}
    if context.get("inventory").get_amount("railway_map") != 1:
        return {"ok": false, "error": "铁路图纸没有带回永久库存"}
    if not state.get("cleared_exploration_maps", []).has("old_yard"):
        return {"ok": false, "error": "旧货场没有标记为已完成"}
    return {"ok": true}

func _test_exploration_failure_keeps_objective() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    var state: Dictionary = context.get("state", {})
    state["current_node_id"] = "old_yard"
    var exploration = context.get("exploration")
    if not exploration.start_exploration("old_yard").get("ok", false):
        return {"ok": false, "error": "倒地测试无法进入旧货场"}
    if not exploration.search_container("repair_locked").get("ok", false):
        return {"ok": false, "error": "倒地测试无法取得铁路图纸"}
    var failed: Dictionary = exploration.fail_exploration()
    if failed.get("status", "") != "failed":
        return {"ok": false, "error": "探索失败状态错误"}
    if context.get("inventory").get_amount("railway_map") != 1:
        return {"ok": false, "error": "探索失败没有保留任务物品"}
    if not state.get("exploration", {}).is_empty():
        return {"ok": false, "error": "探索失败后临时状态没有清理"}
    return {"ok": true}

func _test_party() -> Dictionary:
    var c := _new_context()
    var before: Array = c.state.active_companions.duplicate()
    for ids in [[], ["unknown"], ["medic_su", "medic_su"], ["medic_su", "scout_ren", "engineer_mai"]]:
        if c.party.set_party(ids).ok or c.state.active_companions != before:
            return {"ok": false, "error": "无效名单改变了队伍"}
    c.party.set_party(["scout_ren", "medic_su"])
    c.travel.start_travel("old_yard")
    if c.party.set_party(["engineer_mai"]).ok or c.travel.resolve_pending_event("engineer_repair").ok:
        return {"ok": false, "error": "断轨期间换队或无麦抢修"}
    c.travel.resolve_pending_event("pay_parts")
    if c.exploration.start_exploration("old_yard").ok:
        return {"ok": false, "error": "无麦进入后可能无法取得图纸"}
    c.party.set_party(["engineer_mai"])
    if not c.exploration.start_exploration("old_yard").ok or c.party.set_party(before).ok:
        return {"ok": false, "error": "停靠换人或探索锁定失败"}
    c.exploration.search_container("repair_locked")
    c.exploration.search_container("shelf_crate")
    c.exploration.extract()
    return {"ok": c.quests.get_quest_status("quest_departure").status == "ready"}

func _extracted(second: String) -> Dictionary:
    var c := _new_context()
    c.party.set_party(["engineer_mai", second])
    c.travel.start_travel("old_yard")
    c.travel.resolve_pending_event("engineer_repair")
    c.exploration.start_exploration("old_yard")
    c.exploration.apply_player_damage(50)
    c.exploration.search_container("repair_locked")
    c.exploration.extract()
    return c

func _test_support() -> Dictionary:
    var ren := _extracted("scout_ren")
    var su := _extracted("medic_su")
    if ren.party.scout_hint("old_yard").is_empty() or not su.party.scout_hint("old_yard").is_empty():
        return {"ok": false, "error": "侦察提示未随编队改变"}
    if ren.state.player_health != 70 or su.state.player_health != 75:
        return {"ok": false, "error": "恢复量不符"}
    su.exploration.start_exploration("old_yard")
    return {"ok": su.state.exploration.player_health == 75 and su.exploration.extract().recovery.after == 100}

func _test_retry() -> Dictionary:
    var c := _new_context()
    var e = c.exploration
    c.travel.start_travel("old_yard")
    c.travel.resolve_pending_event("engineer_repair")
    e.start_exploration("old_yard")
    e.search_container("repair_locked")
    if c.quests.claim_reward("quest_departure").ok or e.search_container("repair_locked").ok:
        return {"ok": false, "error": "临时库存提前结算或重复搜刮"}
    e.apply_player_damage(999)
    if e.fail_exploration().ok or c.state.inventory.railway_map != 1:
        return {"ok": false, "error": "倒地结算异常"}
    e.start_exploration("old_yard")
    e.search_container("repair_locked")
    e.search_container("shelf_crate")
    c.state.inventory.medical_supply = 99
    var before: Dictionary = c.state.inventory.duplicate()
    if e.extract().ok or c.state.inventory != before or not e.is_active():
        return {"ok": false, "error": "背包满时出现部分入库"}
    c.inventory.spend("medical_supply", 1)
    return {"ok": e.extract().ok and not e.extract().ok and c.state.inventory.railway_map == 1 and c.state.inventory.mechanical_part == 12}

func _test_reward_flow() -> Dictionary:
    var c := _new_context()
    if c.train.install_module(1, "disassembly_bench").ok or c.quests.claim_reward("quest_departure").ok:
        return {"ok": false, "error": "提前领取或安装"}
    c = _extracted("scout_ren")
    var q = c.quests
    if q.unlock_red_relay().ok or c.travel.start_travel("red_relay").ok or q.get_quest_status("quest_red_relay").status != "locked":
        return {"ok": false, "error": "提前开放"}
    c.state.inventory.credit = 999999
    var before: Dictionary = c.state.duplicate(true)
    if q.claim_reward("quest_departure").ok or c.state != before:
        return {"ok": false, "error": "领取失败却修改状态"}
    c.state.inventory.credit = 300
    if not q.claim_reward("quest_departure").ok or not q.claim_reward("quest_departure").already_claimed or c.state.inventory.credit != 420 or q.unlock_red_relay().ok:
        return {"ok": false, "error": "首个奖励重复发放或跳过安装"}
    c.state.inventory.scrap = 0
    before = c.state.duplicate(true)
    if c.train.install_module(1, "disassembly_bench").ok or c.state != before:
        return {"ok": false, "error": "安装失败扣款"}
    c.state.inventory.scrap = 18
    c.train.install_module(1, "disassembly_bench")
    if c.travel.start_travel("red_relay").ok or not q.unlock_red_relay().ok or not q.unlock_red_relay().already_unlocked:
        return {"ok": false, "error": "独立开放操作错误"}
    c.train.remove_module(1, "disassembly_bench")
    before = c.state.duplicate(true)
    if c.travel.start_travel("red_relay").ok or c.state != before:
        return {"ok": false, "error": "拆台后仍可出发"}
    c.train.install_module(1, "disassembly_bench")
    c.state.train.fuel_amount = 0
    before = c.state.duplicate(true)
    if c.travel.start_travel("red_relay").ok or c.state != before:
        return {"ok": false, "error": "燃料不足仍出发"}
    c.state.train.fuel_amount = 25
    if not c.travel.start_travel("red_relay").ok or not q.claim_reward("quest_red_relay").ok:
        return {"ok": false, "error": "无法抵达或领取红沙奖励"}
    return {"ok": q.claim_reward("quest_red_relay").already_claimed and c.state.inventory.electronic_part == 6}

func _test_m4_save() -> Dictionary:
    var c := _extracted("medic_su")
    var save = SaveServiceScript.new(c.registry)
    var path := "user://m4_test_%d" % OS.get_process_id()
    var paths := [path, path + ".tmp", path + ".bak"]
    for stage in ["ready", "claimed"]:
        if not save.save_state_to_paths(c.state, paths[0], paths[1], paths[2]).ok:
            return {"ok": false, "error": "写入失败"}
        var loaded: Dictionary = save.load_state_from_paths(paths[0], paths[2])
        c = _new_context(loaded.state)
        if c.quests.get_quest_status("quest_departure").status != stage or c.state.player_health != 75 or not c.state.active_companions.has("medic_su"):
            return {"ok": false, "error": "进度或队伍未恢复"}
        if stage == "ready":
            c.quests.claim_reward("quest_departure")
            c.train.install_module(1, "disassembly_bench")
            c.quests.unlock_red_relay()
        elif not c.quests.claim_reward("quest_departure").already_claimed or c.state.inventory.credit != 380 or not c.travel.preview_route("red_relay").has_requirement:
            return {"ok": false, "error": "读档重复领取或路线丢失"}
    var old: Dictionary = c.registry.get_document("initial_state").state.duplicate(true)
    old.quests = {}
    old.content_version = 1
    old.unlocked_modules.append("disassembly_bench")
    old.train.cars[1].installed_modules.append("disassembly_bench")
    var file := FileAccess.open(path, FileAccess.WRITE)
    file.store_string(JSON.stringify({"save_structure_version": 1, "state": old}))
    file.close()
    var migrated: Dictionary = save.load_state_from_paths(path, paths[2]).state
    for item in paths:
        if FileAccess.file_exists(item):
            DirAccess.remove_absolute(ProjectSettings.globalize_path(item))
    return {"ok": migrated.content_version == 2 and migrated.inventory == old.inventory and migrated.train == old.train and not migrated.unlocked_modules.has("disassembly_bench") and migrated.quests.quest_departure.status == "active"}

func _test_bad_config() -> Dictionary:
    var registry = _new_context().registry
    var quest: Dictionary = registry.get_document("quests").quests.quest_departure
    quest.objectives[0].target_id = "missing"
    quest.objectives[1].amount = -1
    quest.rewards[0].type = "unknown"
    quest.rewards[1].target_id = "missing"
    quest.unlocks = ["missing"]
    registry.get_row("maps", "red_relay").required_module_id = "radio_terminal"
    registry.get_row("companions", "medic_su").job_bonus_value = "-1"
    registry._validate_m4_contract()
    var message := " / ".join(registry.get_errors())
    for key in ["quest_departure.objectives[0].target_id", "objectives[1].amount", "rewards[0].type", "rewards[1].target_id", "quest_departure.unlocks missing quest_red_relay", "maps.csv.red_relay.required_module_id", "medic_su.job_bonus_value"]:
        if not message.contains(key):
            return {"ok": false, "error": "未定位 " + key}
    return {"ok": true}
