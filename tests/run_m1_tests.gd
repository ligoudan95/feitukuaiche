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
    _run_test("输入设备、按键冲突与保留键", _test_binding_rules)
    _run_test("设置损坏回退与写入重试", _test_settings_recovery)
    _run_test("输入配置错误定位", _test_input_contract)
    _run_test("显示设置升级和越界拒绝", _test_display_contract)
    _run_test("对白去重、无线电与日志校验", _test_dialogue_contract)
    _run_test("材料缺口、目标优先与空箱过滤", _test_guidance)
    _run_test("安装和重复安装", _test_install_and_duplicate)
    _run_test("车厢兼容性", _test_car_compatibility)
    _run_test("拆除返还", _test_remove_refund)
    _run_test("返还失败不改变车厢", _test_remove_refund_capacity_failure)
    _run_test("改造报价、缺口与重复提交", _test_refit_preview)
    _run_test("改造在途限制、库存变化与返还上限", _test_refit_invalidation)
    _run_test("改造配置错误定位", _test_refit_config)
    _run_test("临时存档读写", _test_save_round_trip)
    _run_test("连续存档备份", _test_save_backup)
    _run_test("损坏正式存档回退备份", _test_corrupt_save_fallback)
    _run_test("路线预览与燃料计算", _test_route_preview)
    _run_test("发车报价复核与事件缺口", _test_route_quote)
    _run_test("断轨四项报价与行程记录", _test_rail_outcomes)
    _run_test("断轨配置错误定位", _test_rail_config)
    _run_test("麦的断轨抢修", _test_engineer_rail_repair)
    _run_test("断轨失败恢复", _test_search_parts_damage_recovery)
    _run_test("旅行重复请求拒绝", _test_duplicate_travel_rejected)
    _run_test("旅行中断存档恢复", _test_pending_travel_save_restore)
    _run_test("旧货场探索搜刮撤离", _test_exploration_extract)
    _run_test("整备、耗弹与摘要只读回看", _test_expedition_report)
    _run_test("结算摘要兼容与异常档校验", _test_report_validation)
    _run_test("探索倒地保留任务物品", _test_exploration_failure_keeps_objective)
    _run_test("编队校验、停靠和入口限制", _test_party)
    _run_test("任的侦察与苏的恢复", _test_support)
    _run_test("倒地重进与撤离原子性", _test_retry)
    _run_test("主线奖励与红沙门槛", _test_reward_flow)
    _run_test("领取前后读档与旧版迁移", _test_m4_save)
    _run_test("M4 配置错误定位", _test_bad_config)
    _run_test("异常档与临时文件恢复", _test_recovery)
    _run_test("低中高物资固定路线", _test_presets)
    _run_test("三把武器的弹耗、射程和伤害", _test_weapon_fire)
    _run_test("弹道扫掠、前后遮挡与击败", _test_projectile_collision)
    _run_test("无弹、冷却、离场和错误配置", _test_projectile_guards)
    if failures.is_empty():
        print("M1/M2/M3/M4/M5 headless tests passed: %d" % passed)
        quit(0)
        return
    for failure in failures:
        push_error(failure)
    print("M1/M2/M3/M4/M5 headless tests failed: %d" % failures.size())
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

const SettingsScript = preload("res://scripts/core/control_settings.gd")

func _test_binding_rules() -> Dictionary:
    var prefs = SettingsScript.new(_new_context().registry.get_document("input_actions"))
    var draft: Dictionary = prefs.defaults()
    for reserved in ["ESCAPE", "1", "SPACE", "JOY_BUTTON_A", ""]:
        if prefs.rebind(draft, "interact", 0, reserved).ok or draft != prefs.defaults():
            return {"ok": false, "error": "允许覆盖保留绑定 " + reserved}
    if prefs.rebind(draft, "interact", 1, "JOY_BUTTON_B").ok or prefs.rebind(draft, "pause", 0, "K").ok:
        return {"ok": false, "error": "丢失菜单返回或暂停入口"}
    if prefs.rebind(draft, "fire", 1, "JOY_BUTTON_Y").get("conflict") != "extract" or draft != prefs.defaults():
        return {"ok": false, "error": "手柄冲突未拦截"}
    prefs.rebind(draft, "fire", 1, "JOY_BUTTON_Y", true)
    if not prefs.valid(draft) or draft.bindings.extract[1] != "JOY_AXIS_TRIGGER_RIGHT":
        return {"ok": false, "error": "手柄换键结果不合法"}
    draft.bindings.interact[1] = "JOY_BUTTON_Y"
    return {"ok": not prefs.valid(draft)}

func _test_settings_recovery() -> Dictionary:
    var file := "user://control_test_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
    var prefs = SettingsScript.new(_new_context().registry.get_document("input_actions"), file)
    var broken := FileAccess.open(file, FileAccess.WRITE)
    broken.store_string("broken")
    broken.close()
    prefs.load_local()
    if prefs.notice.is_empty() or prefs.values != prefs.defaults() or FileAccess.get_file_as_string(file) != "broken":
        return {"ok": false, "error": "坏设置未回退或被覆盖"}
    var draft: Dictionary = prefs.defaults()
    draft.master = 37
    prefs.path = file + "/unwritable.json"
    if prefs.save_local(draft) or prefs.notice.is_empty() or prefs.values.master != 37:
        return {"ok": false, "error": "写入失败未保留会话值"}
    prefs.path = file
    if not prefs.save_local(prefs.values):
        return {"ok": false, "error": "重试保存失败"}
    prefs.load_local()
    DirAccess.remove_absolute(ProjectSettings.globalize_path(file))
    if prefs.values.master != 37 or not prefs.notice.is_empty():
        return {"ok": false, "error": "重试后的设置无法读回"}
    for change in [{"deadzone": 100}, {"version": 87}, {"master": -1}, {"warning": 101}, {"bindings": null}]:
        var bad: Dictionary = prefs.defaults()
        bad.merge(change, true)
        if prefs.valid(bad):
            return {"ok": false, "error": "接受无效设置 " + str(change)}
    return {"ok": true}

func _test_display_contract() -> Dictionary:
    var registry = _new_context().registry
    var file := "user://display_test_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
    var prefs := SettingsScript.new(registry.get_document("input_actions"), file)
    var old := prefs.defaults()
    old.version = 1
    old.master = 37
    old.bindings.interact[0] = "G"
    for key in ["ui_scale", "mode", "subtitle_size"]:
        old.erase(key)
    var stream := FileAccess.open(file, FileAccess.WRITE)
    stream.store_string(JSON.stringify(old))
    stream.close()
    prefs.load_local()
    DirAccess.remove_absolute(ProjectSettings.globalize_path(file))
    if not prefs.notice.is_empty() or prefs.values.master != 37 or prefs.values.bindings.interact[0] != "G" or prefs.values.ui_scale != 100:
        return {"ok": false, "error": "旧设置丢失"}
    for change in [{"ui_scale": 89}, {"ui_scale": 131}, {"mode": "bad"}, {"subtitle_size": -1}]:
        var invalid := prefs.defaults()
        invalid.merge(change, true)
        if prefs.valid(invalid):
            return {"ok": false, "error": "接受异常显示值"}
    return {"ok": true}

func _test_dialogue_contract() -> Dictionary:
    var c := _new_context()
    var service := preload("res://scripts/core/dialogue_service.gd").new(c.registry, c.state)
    var save := SaveServiceScript.new(c.registry)
    c.party.set_party(["medic_su"])
    var before: Dictionary = c.state.duplicate(true)
    var view := service.line("yard_route")
    if not view.radio or not service.finish(view, true) or service.finish(view, true):
        return {"ok": false, "error": "重复记录或无线电错误"}
    if not save.valid_state(c.state) or not service.line("yard_route").is_empty() or service.finish(service.line("yard_route", true), false):
        return {"ok": false, "error": "对白日志重播改变状态"}
    c.state.dialogue_log.entries.yard_route.speaker = "unknown"
    if save.valid_state(c.state):
        return {"ok": false, "error": "接受错误角色"}
    c.state.erase("dialogue_log")
    return {"ok": c.state == before and save.valid_state(c.state)}

func _test_guidance() -> Dictionary:
    var c := _new_context()
    c.state.train.fuel_amount = 3
    if not c.quests.guidance().contains("还缺 3"):
        return {"ok": false, "error": "油耗缺口不符"}
    c.state.train.fuel_amount = 30
    c.travel.start_travel("old_yard")
    c.travel.resolve_pending_event("pay_parts")
    var e = c.exploration
    e.start_exploration("old_yard")
    var shelf: Dictionary = e.get_container("shelf_crate")
    var objective: Dictionary = e.get_container("repair_locked")
    var point := Vector2(shelf.position.x, shelf.position.y)
    objective.position = shelf.position.duplicate()
    if e.nearby_container(point).id != objective.id:
        return {"ok": false, "error": "交互未优先图纸"}
    _open_box(e,objective.id)
    if e.missing_parts() != 2 or e.parts_source() != shelf.display_name or e.nearby_container(point).id != shelf.id:
        return {"ok": false, "error": "缺件提示未更新"}
    _open_box(e,shelf.id)
    if not e.nearby_container(point).is_empty() or not e.parts_source().is_empty() or e.missing_parts() != 0:
        return {"ok": false, "error": "已空箱仍被提示"}
    e.fail_exploration()
    e.dismiss_report()
    return {"ok": c.quests.next_step()=="claim" and c.state.inventory.mechanical_part>=8}

func _test_input_contract() -> Dictionary:
    var registry = _new_context().registry
    var doc: Dictionary = registry.get_document("input_actions")
    doc.actions.interact[0] = "W"
    registry._validate_controls()
    if not " / ".join(registry.get_errors()).contains("actions.interact"):
        return {"ok": false, "error": "重复动作未定位"}
    doc.commands.cease_fire[1] = "JOY_BUTTON_A"
    registry._validate_controls()
    return {"ok": " / ".join(registry.get_errors()).contains("commands.cease_fire")}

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
    _commission(context)
    var remove_result: Dictionary = train.remove_module(1, "disassembly_bench")
    if not remove_result.get("ok", false):
        return {"ok": false, "error": "拆解台拆除失败"}
    if inventory.get_amount("credit") != 280 or inventory.get_amount("scrap") != 15 or inventory.get_amount("mechanical_part") != 4:
        return {"ok": false, "error": "拆除返还计算错误"}
    return {"ok": true}

func _test_refit_preview() -> Dictionary:
    var c := _new_context()
    var train = c.train
    var bench := "disassembly_bench"
    var before: Dictionary = c.state.duplicate(true)
    var locked: Dictionary = train.preview_change(1, bench, false)
    if locked.ok or not locked.locked or train.commit_change(locked).ok or before != c.state:
        return {"ok": false, "error": "锁定报价改变了进度"}
    if bench in train.compatible_modules(0) or bench not in train.compatible_modules(1):
        return {"ok": false, "error": "车厢候选错位"}
    c.state.unlocked_modules.append(bench)
    c.state.inventory.scrap = 2
    var missing: Dictionary = train.preview_change(1, bench, false)
    if missing.ok or missing.amounts.scrap.missing != 3 or c.state.inventory.scrap != 2:
        return {"ok": false, "error": "缺料报价错误"}
    c.state.inventory.scrap = 18
    var quote: Dictionary = train.preview_change(1, bench, false)
    if not quote.ok or quote.after.power_used != 0 or quote.after.weight != 36 or quote.amounts.credit.after != 260:
        return {"ok": false, "error": "预览结果错误"}
    if not train.commit_change(quote).ok or train.get_car_summary(1) != quote.after:
        return {"ok": false, "error": "提交与报价不一致"}
    _commission(c)
    before = c.state.duplicate(true)
    if train.commit_change(quote).ok or c.state != before:
        return {"ok": false, "error": "重复安装扣款"}
    var remove: Dictionary = train.preview_change(1, bench, true)
    if remove.amounts.credit.after != 280 or remove.after.power_used != 0 or c.state != before:
        return {"ok": false, "error": "拆除返还预览异常"}
    if not train.commit_change(remove).ok or train.commit_change(remove).ok:
        return {"ok": false, "error": "重复拆除"}
    return {"ok": c.state.inventory.credit == 280 and train.get_car_summary(1) == remove.after}

func _test_refit_invalidation() -> Dictionary:
    var c := _new_context()
    var train = c.train
    var quote: Dictionary = train.preview_change(0, "shelf_rack", true)
    if not quote.ok or quote.after.capacity != 80 or quote.before.capacity != 110:
        return {"ok": false, "error": "货架容量变化错误"}
    c.state.inventory.scrap += 1
    var before: Dictionary = c.state.duplicate(true)
    if train.commit_change(quote).ok or before != c.state:
        return {"ok": false, "error": "过期报价生效"}
    c.state.inventory.scrap = int(c.registry.get_row("resources", "scrap").stack_limit)
    if train.preview_change(0, "shelf_rack", true).ok:
        return {"ok": false, "error": "仓库已满仍允许返还"}
    c.state.inventory.scrap = 18
    c.travel.start_travel("old_yard")
    before = c.state.duplicate(true)
    return {"ok": not train.commit_change(quote).ok and not train.install_module(1, "ammo_bench").ok and before == c.state}

func _test_refit_config() -> Dictionary:
    var registry = _new_context().registry
    registry.get_row("train_car_types", "workshop").install_slots = "0"
    registry.get_row("train_modules", "shelf_rack").slot_type = "missing"
    registry.get_row("train_modules", "disassembly_bench").install_cost_scrap = "-1"
    registry.get_document("initial_state").state.rules.module_remove_refund_rate = 2
    registry._validate_refits()
    var errors := " / ".join(registry.get_errors())
    for field in ["workshop.install_slots", "shelf_rack.slot_type", "disassembly_bench.install_cost_scrap", "rules.module_remove_refund_rate"]:
        if not errors.contains(field):
            return {"ok": false, "error": "未定位 " + field}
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

func _test_route_quote() -> Dictionary:
    var c := _new_context()
    var original: Dictionary = c.state.duplicate(true)
    var quote: Dictionary = c.travel.preview_route("old_yard")
    if not quote.ok or quote.options.size() != 4 or original != c.state:
        return {"ok": false, "error": "预览改变起始状态或缺选项"}
    c.state.active_companions = ["scout_ren","medic_su"]
    var changed: Dictionary = c.state.duplicate(true)
    if c.travel.start_travel("old_yard", quote).ok or c.state != changed:
        return {"ok": false, "error": "出战名单变更后旧报价仍能发车"}
    c.state.train.fuel_amount = 4
    quote = c.travel.preview_route("old_yard")
    if quote.blocked_reason.is_empty() or c.travel.start_travel("old_yard", quote).ok:
        return {"ok": false, "error": "油耗不足未拦截"}
    c.state.train.fuel_amount = 6
    c.state.inventory.mechanical_part = 0
    quote = c.travel.preview_route("old_yard")
    if not c.travel.start_travel("old_yard", quote).ok or c.travel.get_event_options() != quote.options:
        return {"ok": false, "error": "预览与实际事件缺口不符"}
    changed = c.state.duplicate(true)
    var missing_id := changed.duplicate(true)
    missing_id.pending_travel.erase("travel_id")
    if SaveServiceScript.new(c.registry).valid_state(missing_id):
        return {"ok": false, "error": "缺失行程编号仍能载入"}
    for item in quote.options:
        if item.id == "search_parts":
            continue
        if item.blocked_reason.is_empty() or c.travel.resolve_pending_event(item.id).ok or changed != c.state:
            return {"ok": false, "error": "不可用选项未阻止 " + item.id}
    return {"ok": c.travel.resolve_pending_event("search_parts").ok and c.state.current_node_id == "old_yard"}

func _test_rail_outcomes() -> Dictionary:
    var expected := {"pay_parts": [2, 24, 1.0], "engineer_repair": [4, 24, 1.0],
        "search_parts": [6, 24, 0.95], "detour": [6, 21, 1.0]}
    for id in expected:
        var c := _new_context()
        var quote: Dictionary = c.travel.preview_route("old_yard")
        var start: Dictionary = c.travel.start_travel("old_yard", quote)
        if not start.ok or c.travel.resolve_pending_event(id, "other_trip").ok:
            return {"ok": false, "error": "未核对行程"}
        var result: Dictionary = c.travel.resolve_pending_event(id, start.travel_id)
        if not result.ok or c.state.travel_history.size() != 1:
            return {"ok": false, "error": "未完成行程 " + id}
        var record: Dictionary = c.state.travel_history[0]
        if record.option_id != id or record.extra_fuel != 24 - expected[id][1] or record.fuel_cost != quote.fuel_cost:
            return {"ok": false, "error": "历史费用或选项错误 " + id}
        if c.state.inventory.mechanical_part != expected[id][0] or c.state.train.fuel_amount != expected[id][1]:
            return {"ok": false, "error": "材料或油耗不符 " + id}
        for car in c.state.train.cars:
            if not is_equal_approx(car.condition, expected[id][2]):
                return {"ok": false, "error": "车况变化不符 " + id}
        var after: Dictionary = c.state.duplicate(true)
        if c.travel.resolve_pending_event(id, start.travel_id).ok or c.state != after:
            return {"ok": false, "error": "重复处理 " + id}
    return {"ok": true}

func _test_rail_config() -> Dictionary:
    var registry = _new_context().registry
    var options: Array = registry.get_document("events").events.broken_rail.options
    options[0].costs[0].amount = -1
    options[1].requires_companion_id = "unknown"
    options[2].damage_rate = 2
    options[3].fuel_multiplier = -1
    options.append(options[0].duplicate(true))
    registry._validate_rail_events()
    var errors := " / ".join(registry.get_errors())
    for field in ["[0].costs[0].amount", "[1].requires_companion_id", "[2].damage_rate", "[3].fuel_multiplier", "[4].id"]:
        if not errors.contains("events.broken_rail.options" + field):
            return {"ok": false, "error": "未定位铁路配置错误 " + field}
    return {"ok": true}

func _test_route_preview() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    var travel = context.get("travel")
    var preview: Dictionary = travel.preview_route("old_yard")
    if not preview.get("ok", false):
        return {"ok": false, "error": "旧货场路线预览失败"}
    if int(preview.get("fuel_cost", 0)) != 6:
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

# Settlement fixtures can bypass movement, but still exercise pickup, lock and exit rules.
func _open_box(service, id: String) -> Dictionary:
    var box: Dictionary = service.get_container(id)
    var pos := Vector2(box.position.x,box.position.y)
    service.battle.enter(pos)
    var result: Dictionary = service.interact(pos)
    if result.get("pending",false):
        result = service.advance_unlock(service.battle.settings.unlock_seconds)
    service.battle.enter(service.battle.space.door)
    return result

func _test_exploration_extract() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    var state: Dictionary = context.get("state", {})
    state["current_node_id"] = "old_yard"
    var exploration = context.get("exploration")
    if not exploration.start_exploration("old_yard").get("ok", false):
        return {"ok": false, "error": "无法进入旧货场"}
    if not _open_box(exploration,"entrance_crate").get("ok", false):
        return {"ok": false, "error": "入口箱搜刮失败"}
    var locked: Dictionary = _open_box(exploration,"repair_locked")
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

func _test_expedition_report() -> Dictionary:
    var c := _new_context()
    c.travel.start_travel("old_yard")
    c.travel.resolve_pending_event("engineer_repair")
    var before: Dictionary = c.state.duplicate(true)
    var plan: Dictionary = c.exploration.preparation("old_yard")
    if not plan.ok or plan.has_objective or plan.scout_hint.is_empty() or before != c.state:
        return {"ok": false, "error": "整备预览改变状态或丢失提示"}
    var e = c.exploration
    if not e.start_exploration("old_yard").ok:
        return {"ok":false}
    e.battle.enter(Vector2(200,130))
    if not e.fire(Vector2(200,130), Vector2(300,130)).ok:
        return {"ok": false, "error": "入场或射击失败"}
    if e.fire(Vector2(200,130), Vector2(300,130)).ok or not _open_box(e,"entrance_crate").ok:
        return {"ok": false, "error": "冷却或搜刮异常"}
    _open_box(e,"repair_locked")
    if not e.extract().ok or not e.report_pending():
        return {"ok": false, "error": "撤离没有待查看摘要"}
    var last: Dictionary = c.state.last_exploration_result
    if last.report.ammo_spent != 1 or last.resources.ammo != 12 or c.inventory.get_amount("ammo") != before.inventory.ammo + 11:
        return {"ok": false, "error": "拾取弹药与耗弹混算"}
    var kept: Dictionary = c.state.inventory.duplicate()
    if not e.dismiss_report() or e.dismiss_report() or e.extract().ok or c.state.inventory != kept:
        return {"ok": false, "error": "重复查看改变入库结果"}
    return {"ok": not e.report_pending() and e.preparation("old_yard").has_objective}

func _test_report_validation() -> Dictionary:
    var c := _extracted("medic_su")
    var save = SaveServiceScript.new(c.registry)
    if not save.valid_state(c.state):
        return {"ok": false, "error": "合法摘要未通过"}
    for change in [{"version": 99}, {"unread": "yes"}, {"health": 0}, {"ammo_spent": -1}, {"map_id": "unknown"}, {"lost": {"railway_map": 1}}]:
        var bad: Dictionary = c.state.duplicate(true)
        bad.last_exploration_result.report.merge(change, true)
        if save.valid_state(bad):
            return {"ok": false, "error": "无效摘要被接受 " + str(change)}
    var pending := _new_context()
    pending.travel.start_travel("old_yard")
    pending.state.last_exploration_result = c.state.last_exploration_result
    if save.valid_state(pending.state):
        return {"ok": false, "error": "同时接受未读结算与行程待办"}
    c.state.last_exploration_result.erase("report")
    return {"ok": save.valid_state(c.state) and not c.exploration.report_pending()}

func _test_exploration_failure_keeps_objective() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
    var state: Dictionary = context.get("state", {})
    state["current_node_id"] = "old_yard"
    var exploration = context.get("exploration")
    if not exploration.start_exploration("old_yard").get("ok", false):
        return {"ok": false, "error": "倒地测试无法进入旧货场"}
    if not _open_box(exploration,"repair_locked").get("ok", false):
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
    if not c.exploration.start_exploration("old_yard").ok or c.exploration.crew.can_unlock() or not c.exploration.extract().ok:
        return {"ok":false,"error":"无工具应允许进入并提前撤离"}
    c.party.set_party(before)
    if not c.exploration.start_exploration("old_yard").ok or c.party.set_party(before).ok:
        return {"ok": false, "error": "停靠换人或探索锁定失败"}
    _open_box(c.exploration,"repair_locked")
    _open_box(c.exploration,"shelf_crate")
    c.exploration.extract()
    return {"ok": c.quests.get_quest_status("quest_departure").status == "ready"}

func _extracted(second: String) -> Dictionary:
    var c := _new_context()
    c.party.set_party(["engineer_mai", second])
    c.travel.start_travel("old_yard")
    c.travel.resolve_pending_event("engineer_repair")
    c.exploration.start_exploration("old_yard")
    c.state.exploration.player_health = 50
    c.exploration.battle.lead.health = 50
    _open_box(c.exploration,"repair_locked")
    c.exploration.extract()
    return c

func _test_support() -> Dictionary:
    var ren := _extracted("scout_ren")
    var su := _extracted("medic_su")
    if ren.party.scout_hint("old_yard").is_empty() or not su.party.scout_hint("old_yard").is_empty():
        return {"ok": false, "error": "侦察提示未随编队改变"}
    if ren.state.crew.lead_lan.health != 70 or su.state.crew.lead_lan.health != 75:
        return {"ok": false, "error": "恢复量不符"}
    su.exploration.start_exploration("old_yard")
    return {"ok": su.state.exploration.player_health == 75 and su.exploration.extract().recovery.after == 75}

func _test_retry() -> Dictionary:
    var c := _new_context()
    var e = c.exploration
    c.travel.start_travel("old_yard")
    c.travel.resolve_pending_event("engineer_repair")
    e.start_exploration("old_yard")
    _open_box(e,"repair_locked")
    if c.quests.claim_reward("quest_departure").ok or _open_box(e,"repair_locked").ok:
        return {"ok": false, "error": "临时库存提前结算或重复搜刮"}
    e.battle.enter(Vector2(200,130))
    var source: Dictionary = e.battle.run.enemies[0]
    source.position = Vector2(378,130)
    for a in e.squad.team.slice(1):
        a.health=0
        a.defeated=true
    e.battle.launch(source,Vector2.LEFT,300,999,864)
    e.step(Vector2.ZERO,0.25)
    if e.fail_exploration().ok or c.state.inventory.railway_map != 1:
        return {"ok": false, "error": "倒地结算异常"}
    for id in e.crew.roster():
        e.crew.treat(id,true)
    e.start_exploration("old_yard")
    _open_box(e,"repair_locked")
    _open_box(e,"shelf_crate")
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
    c.exploration.dismiss_report()
    c.train.install_module(1, "disassembly_bench")
    _commission(c)
    if c.travel.start_travel("red_relay").ok or not q.unlock_red_relay().ok or not q.unlock_red_relay().already_unlocked:
        return {"ok": false, "error": "独立开放操作错误"}
    c.train.remove_module(1, "disassembly_bench")
    before = c.state.duplicate(true)
    if c.travel.start_travel("red_relay").ok or c.state != before:
        return {"ok": false, "error": "拆台后仍可出发"}
    c.exploration.dismiss_report()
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
        if c.quests.get_quest_status("quest_departure").status != stage or c.state.crew.lead_lan.health != 75 or not c.state.active_companions.has("medic_su"):
            return {"ok": false, "error": "进度或队伍未恢复"}
        if stage == "ready":
            c.quests.claim_reward("quest_departure")
            c.exploration.dismiss_report()
            c.train.install_module(1, "disassembly_bench")
            _commission(c)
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
    return {"ok": migrated.content_version == 3 and migrated.inventory == old.inventory and migrated.train.fuel_amount == old.train.fuel_amount and migrated.train.cars[0].car_type_id == old.train.cars[0].car_type_id and not migrated.unlocked_modules.has("disassembly_bench") and migrated.quests.quest_departure.status == "active"}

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

func _test_recovery() -> Dictionary:
    var c := _new_context()
    var service = SaveServiceScript.new(c.registry)
    var base := "user://m5_recovery_%d" % OS.get_process_id()
    var tmp := base + ".tmp"
    var backup := base + ".bak"
    if not service.save_state_to_paths(c.state, base, tmp, backup).ok:
        return {"ok": false, "error": "初次写入失败"}
    c.state.inventory.credit = 230
    if not service.save_state_to_paths(c.state, base, tmp, backup).ok:
        return {"ok": false, "error": "备份失败"}
    var file := FileAccess.open(base, FileAccess.WRITE)
    file.store_string('{"save_structure_version":2,"content_version":2,"state":{"inventory":null}}')
    file.close()
    var recovered: Dictionary = service.load_state_from_paths(base, backup, tmp)
    if not recovered.ok or recovered.source != backup or recovered.notice.is_empty() or not service.protect_autosave:
        return {"ok": false, "error": "无效结构未回退"}
    if not service.save_state_to_paths(c.state, base, tmp, backup).ok or service.protect_autosave:
        return {"ok": false, "error": "手动修复失败"}
    if service._read(backup).inventory.credit != 300:
        return {"ok": false, "error": "损坏正式档覆盖了有效备份"}
    DirAccess.rename_absolute(ProjectSettings.globalize_path(base), ProjectSettings.globalize_path(tmp))
    recovered = service.load_state_from_paths(base, backup, tmp)
    if not recovered.ok or recovered.source != tmp or recovered.state.inventory.credit != 230:
        return {"ok": false, "error": "临时存档未恢复"}
    for path in [tmp, backup]:
        file = FileAccess.open(path, FileAccess.WRITE)
        file.store_string("broken")
        file.close()
    recovered = service.load_state_from_paths(base, backup, tmp)
    var folder := DirAccess.open("user://")
    for name in folder.get_files():
        if name.begins_with(base.get_file() + "."):
            folder.remove(name)
    return {"ok": not recovered.ok and recovered.damaged and service.protect_autosave}

func _test_presets() -> Dictionary:
    for scale in [0.5, 1.0, 1.5]:
        var c := _new_context()
        for id in ["credit", "mechanical_part", "medical_supply", "scrap", "ammo"]:
            c.state.inventory[id] = floori(c.state.inventory[id] * scale)
        c.travel.start_travel("old_yard")
        c.travel.resolve_pending_event("engineer_repair")
        c.exploration.start_exploration("old_yard")
        _open_box(c.exploration,"repair_locked")
        _open_box(c.exploration,"shelf_crate")
        c.exploration.extract()
        c.quests.claim_reward("quest_departure")
        c.exploration.dismiss_report()
        c.train.install_module(1, "disassembly_bench")
        _commission(c)
        c.quests.unlock_red_relay()
        if not c.travel.start_travel("red_relay").ok or not c.quests.claim_reward("quest_red_relay").ok:
            return {"ok": false, "error": "无法完成路线 %s" % scale}
        print("M5 balance ", scale, " fuel=", c.state.train.fuel_amount, " ", c.state.inventory)
        if c.state.inventory.medical_supply < 1 or c.state.inventory.ammo < 1:
            return {"ok": false, "error": "补给不足"}
    return {"ok": true}

func _shooting_context(leader := "engineer_mai") -> Dictionary:
    var c := _new_context()
    if not c.ok:
        return c
    c.state.current_node_id = "old_yard"
    var team := [leader]
    if leader=="engineer_mai":
        team.append("scout_ren")
    if leader != "engineer_mai":
        team.append("engineer_mai")
    if not c.party.set_party(team).ok or not c.exploration.start_exploration("old_yard").ok:
        return {"ok": false, "error": "战斗初始化失败"}
    c.exploration.battle.switch_to(leader)
    return c

func _test_weapon_fire() -> Dictionary:
    for leader in ["engineer_mai", "scout_ren", "medic_su"]:
        var c := _shooting_context(leader)
        if not c.ok:
            return c
        var service = c.exploration
        var run: Dictionary = c.state.exploration
        var row: Dictionary = c.registry.get_row("weapons", c.registry.get_row("companions", leader).starting_weapon_id)
        var settings: Dictionary = c.registry.get_document("explorations").settings
        var origin := Vector2(181, 130)
        var target := Vector2(419, 130)
        run.enemies[0].position = target
        var ammo: int = c.inventory.get_amount("ammo")
        service.battle.enter(origin)
        if not service.fire(origin, target).ok or c.inventory.get_amount("ammo") != ammo or run.ammo_spent!=int(row.ammo_cost_per_shot):
            return {"ok": false, "error": "弹耗错误 " + leader}
        var bullet: Dictionary = run.projectiles[0]
        if not is_equal_approx(bullet.remaining, float(row.range_meters) * settings.pixels_per_meter):
            return {"ok": false, "error": "射程未按配置换算 " + leader}
        service.advance_projectiles(0.05)
        if not bullet.position.is_equal_approx(origin + Vector2.RIGHT * settings.projectile_speed_mps * settings.pixels_per_meter * 0.05):
            return {"ok": false, "error": "飞行速度错误 " + leader}
        var hits: Array = service.advance_projectiles(1.0)
        if not run.projectiles.is_empty() or hits.size() != (0 if leader == "medic_su" else 1):
            return {"ok": false, "error": "超程或漏判 " + leader}
        var raider: Dictionary = run.enemies[0]
        var expected := int(raider.max_health) - hits.size() * int(row.damage)
        if raider.health != expected:
            return {"ok": false, "error": "伤害错误 " + leader}
        service.battle.enter(Vector2(330,130))
        service.fire(Vector2(330, 130), target)
        if service.advance_projectiles(1.0).is_empty() or raider.health != expected - int(row.damage):
            return {"ok": false, "error": "近距离未命中 " + leader}
    return {"ok": true}

func _test_projectile_collision() -> Dictionary:
    var c := _shooting_context()
    if not c.ok:
        return c
    var run: Dictionary = c.state.exploration
    var far: Dictionary = run.enemies[0]
    var near: Dictionary = run.enemies[1]
    far.position = Vector2(378,130)
    near.position = Vector2(260,130)
    var origin := Vector2(181, 130)
    var target := Vector2(410, 130)
    var service = c.exploration
    # A nearer enemy outside the line of fire must never steal the shot.
    run.enemies[2].position = Vector2(220,160)
    service.battle.enter(origin)
    near.health = 1
    service.fire(origin, target)
    var hits: Array = service.advance_projectiles(1.0)
    if hits.size() != 1 or hits[0].enemy_id != near.id or not near.defeated or far.health != far.max_health:
        return {"ok": false, "error": "长帧穿透或命中顺序错误"}
    service.fire(origin, target)
    hits = service.advance_projectiles(1.0)
    if hits.size() != 1 or hits[0].enemy_id != far.id or run.defeated_enemies != [near.id]:
        return {"ok": false, "error": "已击败敌人重复拦截"}
    service.fire(origin, Vector2(110, 120))
    return {"ok": service.advance_projectiles(1.0).is_empty() and run.enemies[2].health == run.enemies[2].max_health}

func _test_projectile_guards() -> Dictionary:
    var c := _shooting_context()
    if not c.ok:
        return c
    var service = c.exploration
    var origin := Vector2(181, 130)
    var target := Vector2(410, 130)
    var run: Dictionary = c.state.exploration
    service.battle.lead.mag=["train","train"]
    service.squad.reserve.clear()
    service.battle.enter(origin)
    if service.fire(origin, origin).ok or not service.fire(origin, target).ok or service.fire(origin, target).ok or service.battle.lead.mag.size()!=1:
        return {"ok": false, "error": "无效瞄准或冷却扣弹"}
    service.advance_projectiles(float(service.current_weapon().fire_interval_seconds))
    if not service.fire(origin, target).ok or not service.battle.lead.mag.is_empty():
        return {"ok": false, "error": "冷却结束无法射击"}
    service.advance_projectiles(1.0)
    if service.fire(origin, target).ok or not run.projectiles.is_empty() or not service.battle.lead.mag.is_empty():
        return {"ok": false, "error": "无弹仍生成子弹"}
    service.battle.lead.mag.append("train")
    service.fire(origin, target)
    service.fail_exploration()
    if service.fire(origin, target).ok or not service.advance_projectiles(1.0).is_empty():
        return {"ok": false, "error": "离开战场仍可射击"}
    for id in service.crew.roster():
        service.crew.treat(id,true)
    service.start_exploration("old_yard")
    service.battle.enter(origin)
    if not c.state.exploration.projectiles.is_empty() or not service.fire(origin, target).ok:
        return {"ok": false, "error": "新探索继承旧弹道或冷却"}
    c.registry.get_document("explorations").settings.projectile_speed_mps = 0
    c.registry.get_row("weapons", "smg_basic").ammo_cost_per_shot = "-1"
    c.registry._validate_feedback()
    var errors := " / ".join(c.registry.get_errors())
    return {"ok": errors.contains("settings.projectile_speed_mps") and errors.contains("weapons.csv.smg_basic.ammo_cost_per_shot")}

# Current baseline requires a deliberate power and commissioning action.
func _commission(c: Dictionary) -> void:
    if c.state.get("last_exploration_result",{}).get("report",{}).get("unread",false):
        c.exploration.dismiss_report()
    if c.state.economy.commissioned: return
    var service = preload("res://scripts/core/economy_service.gd").new()
    service.setup(c.registry,c.state)
    service.commit(service.preview("power",{"car_id":"car_2","id":"disassembly_bench"}))
    service.commit(service.preview("commission",{"car_id":"car_2"}))
