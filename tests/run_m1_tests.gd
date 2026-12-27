extends SceneTree

const DataRegistryScript = preload("res://scripts/core/data_registry.gd")
const InventoryServiceScript = preload("res://scripts/core/inventory_service.gd")
const TrainServiceScript = preload("res://scripts/core/train_service.gd")
const SaveServiceScript = preload("res://scripts/core/save_service.gd")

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
    if failures.is_empty():
        print("M1 headless tests passed: 8")
        quit(0)
        return
    for failure in failures:
        push_error(failure)
    print("M1 headless tests failed: %d" % failures.size())
    quit(1)

func _run_test(test_name: String, callback: Callable) -> void:
    var result: Dictionary = callback.call()
    if result.get("ok", false):
        print("PASS  " + test_name)
    else:
        failures.append("FAIL  %s  %s" % [test_name, result.get("error", "unknown error")])

func _new_context() -> Dictionary:
    var registry = DataRegistryScript.new()
    if not registry.load_all():
        return {"ok": false, "error": "配置加载失败: " + "; ".join(registry.get_errors())}
    var state: Dictionary = registry.get_document("initial_state").get("state", {}).duplicate(true)
    var inventory = InventoryServiceScript.new()
    inventory.setup(registry, state)
    var train = TrainServiceScript.new()
    train.setup(registry, inventory, state)
    return {"ok": true, "registry": registry, "state": state, "inventory": inventory, "train": train}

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
    var train = context.get("train")
    var result: Dictionary = train.install_module(0, "disassembly_bench")
    if result.get("ok", false):
        return {"ok": false, "error": "货运车厢错误地接受了工坊模块"}
    return {"ok": true}

func _test_remove_refund() -> Dictionary:
    var context: Dictionary = _new_context()
    if not context.get("ok", false):
        return context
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
