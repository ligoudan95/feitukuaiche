extends RefCounted

const SAVE_PATH := "user://demo_m8.json"
const TEMP_PATH := "user://demo_m8.tmp"
const BACKUP_PATH := "user://demo_m8.backup.json"
const SAVE_STRUCTURE_VERSION := 3
const BUILD := "M8-1"
const Crew=preload("res://scripts/core/crew_model.gd")
const REPORT_VERSION := preload("res://scripts/core/exploration_service.gd").REPORT_VERSION
var registry
var path := SAVE_PATH
var temporary := TEMP_PATH
var backup := BACKUP_PATH
var protect_autosave := false

func _init(data_registry = null, slot := "") -> void:
    registry = data_registry
    if not slot.is_empty():
        path = slot
        temporary = slot + ".tmp"
        backup = slot + ".bak"

func autosave_blocked() -> bool:
    return protect_autosave or (FileAccess.file_exists(path) and _read(path).is_empty())

func save_state(state: Dictionary) -> Dictionary:
    return save_state_to_paths(state, path, temporary, backup)

func save_state_to_paths(state: Dictionary, save_path: String, temp_path: String, backup_path: String) -> Dictionary:
    save_path = ProjectSettings.globalize_path(save_path)
    temp_path = ProjectSettings.globalize_path(temp_path)
    backup_path = ProjectSettings.globalize_path(backup_path)
    if registry != null and (state.get("content_version") != registry.get_document("initial_state").state.content_version or not valid_state(state)):
        return {"ok": false, "error": "当前进度无法保存，请检查状态或先撤离"}
    if not state.get("exploration", {}).is_empty():
        return {"ok": false, "error": "请先撤离再保存"}
    var payload := {
        "save_structure_version": SAVE_STRUCTURE_VERSION, "build": BUILD,
        "content_version": state.get("content_version"),
        "state": state
    }
    # A valid stranded temporary file may be the only surviving copy.
    if FileAccess.file_exists(temp_path) and _read(save_path).is_empty() and not _read(temp_path).is_empty():
        if not _copy_checked(temp_path, backup_path):
            return {"ok": false, "error": "无法保护上次临时存档"}
    var temp := FileAccess.open(temp_path, FileAccess.WRITE)
    if temp == null:
        return {"ok": false, "error": "无法创建临时存档"}
    temp.store_string(JSON.stringify(payload, "  "))
    temp.flush()
    var status := temp.get_error()
    temp.close()
    if status != OK or _read(temp_path).is_empty():
        return {"ok": false, "error": "临时存档校验失败，原存档已保留"}
    if FileAccess.file_exists(save_path):
        if not _read(save_path).is_empty():
            if not _copy_checked(save_path, backup_path):
                return {"ok": false, "error": "备份失败，原存档已保留"}
        else:
            var damaged := save_path + ".invalid-%d" % Time.get_unix_time_from_system()
            if FileAccess.file_exists(damaged) or DirAccess.copy_absolute(save_path, damaged) != OK:
                return {"ok": false, "error": "无法保留异常存档，取消保存"}
    if DirAccess.rename_absolute(temp_path, save_path) != OK:
        return {"ok": false, "error": "无法替换正式存档，临时文件已保留"}
    protect_autosave = false
    return {"ok": true, "path": ProjectSettings.localize_path(save_path)}

func _copy_checked(source: String, target: String) -> bool:
    var staged := target + ".tmp"
    if DirAccess.copy_absolute(source, staged) != OK or _read(staged).is_empty():
        return false
    return DirAccess.rename_absolute(staged, target) == OK

func load_state() -> Dictionary:
    var result:=load_state_from_paths(path, backup, temporary)
    if path==SAVE_PATH and not result.ok and not result.damaged:
        result=load_state_from_paths("user://demo_save.json","user://demo_save.backup.json","user://demo_save.tmp")
    return result

func load_state_from_paths(save_path: String, backup_path: String, temp_path := "") -> Dictionary:
    var found := false
    for candidate in [save_path, temp_path, backup_path]:
        if candidate.is_empty() or not FileAccess.file_exists(candidate):
            continue
        found = true
        var loaded := _read(candidate)
        if loaded.is_empty():
            continue
        var message := ""
        if candidate != save_path:
            message = "正式存档异常，已从%s恢复。请手动保存。" % ("临时文件" if candidate == temp_path else "备份")
        protect_autosave = candidate != save_path
        return {"ok": true, "state": loaded, "source": candidate, "notice": message}
    protect_autosave = found
    return {"ok": false, "damaged": found, "error": "存档损坏或版本不兼容，自动保存已暂停。请检查存档后手动保存。" if found else "没有可用存档"}

func _read(source: String) -> Dictionary:
    if not FileAccess.file_exists(source):
        return {}
    var parser := JSON.new()
    if parser.parse(FileAccess.get_file_as_string(source)) != OK or not parser.data is Dictionary:
        return {}
    var payload: Dictionary = parser.data
    var version: Variant = payload.get("save_structure_version")
    if not payload.get("state") is Dictionary or (version!=1 and version!=2 and version!=SAVE_STRUCTURE_VERSION):
        return {}
    var loaded: Dictionary = payload.state
    if registry == null:
        return loaded if version == SAVE_STRUCTURE_VERSION else {}
    var initial: Dictionary = registry.get_document("initial_state").state
    if not loaded.get("train") is Dictionary or not loaded.get("inventory") is Dictionary:
        return {}
    if version == 1:
        if payload.get("content_version", 1) != 1 or not loaded.get("unlocked_modules") is Array:
            return {}
        var defaults := initial.duplicate(true)
        loaded.merge(defaults, false)
        loaded.quests = defaults.quests
        loaded.unlocked_modules.erase(registry.get_row("maps", "red_relay").required_module_id)
        loaded.content_version = initial.content_version
    elif version==2:
        if loaded.get("content_version")!=2 or payload.get("content_version")!=2:
            return {}
        loaded.content_version=initial.content_version
    elif payload.get("build")!=BUILD or payload.get("content_version") != initial.content_version or loaded.get("content_version") != initial.content_version:
        return {}
    if version!=SAVE_STRUCTURE_VERSION:
        if loaded.has("crew") or not loaded.get("pending_travel") is Dictionary or not _whole(loaded.get("travel_counter")) or not loaded.get("active_companions") is Array or not loaded.get("quests") is Dictionary or not loaded.quests.get("quest_departure") is Dictionary:
            return {}
        var old=loaded.get("player_health",registry.get_document("initial_state").party.max_health)
        if not _whole(old) or old<=0 or old>registry.get_document("initial_state").party.max_health:
            return {}
        Crew.new(registry,loaded).initialize()
        if loaded.get("current_node_id")=="old_yard" and loaded.get("cleared_exploration_maps") is Array and "old_yard" in loaded.cleared_exploration_maps and loaded.inventory.get("railway_map")==1:
            # Old saves had no per-box receipts. Close all original rewards and
            # expose only the outstanding quest quantity in the unlocked shelf.
            var yard: Dictionary=registry.get_document("explorations").maps.old_yard
            for box in yard.containers:
                loaded.visit.opened.append(box.id)
            if loaded.quests.quest_departure.get("status")=="active" and _whole(loaded.inventory.get("mechanical_part")):
                for goal in registry.get_document("quests").quests.quest_departure.objectives:
                    if goal.target_id=="mechanical_part" and loaded.inventory.mechanical_part<goal.amount:
                        loaded.visit["legacy_parts"]=int(goal.amount-loaded.inventory.mechanical_part)
                        loaded.visit.opened.erase("shelf_crate")
    if not valid_state(loaded):
        return {}
    return loaded

func valid_state(loaded: Dictionary) -> bool:
    if not loaded.get("quests") is Dictionary or not loaded.quests.get("quest_departure") is Dictionary or not Crew.new(registry,loaded).valid():
        return false
    if not loaded.get("train") is Dictionary or not loaded.get("inventory") is Dictionary or not loaded.get("active_companions") is Array or not _whole(loaded.get("travel_counter")):
        return false
    if path!="user://m8_playtest.json" and (loaded.has("playtest_growth") or loaded.gear.values().any(func(g):return g.source=="test")):
        return false
    if loaded.has("playtest_growth") and not loaded.playtest_growth is bool:
        return false
    if loaded.has("dialogue_log") and not preload("res://scripts/core/dialogue_service.gd").valid_log(loaded.dialogue_log, registry.get_document("feedback").dialogue):
        return false
    if not registry.party_error(loaded.get("active_companions")).is_empty() or not _valid_progress(loaded):
        return false
    if not loaded.get("inventory") is Dictionary or not loaded.get("train") is Dictionary:
        return false
    for id in registry.get_document("initial_state").state.inventory:
        if not loaded.inventory.has(id):
            return false
    if not loaded.get("rules") is Dictionary or not _number(loaded.rules.get("module_remove_refund_rate")):
        return false
    if loaded.rules.module_remove_refund_rate < 0 or loaded.rules.module_remove_refund_rate > 1:
        return false
    for id in loaded.inventory:
        var row: Dictionary = registry.get_row("resources", id)
        var count: Variant = loaded.inventory[id]
        if row.is_empty() or not _whole(count) or count > int(row.stack_limit):
            return false
    if not _whole(loaded.train.get("fuel_amount")) or not loaded.train.get("cars") is Array or loaded.train.cars.is_empty():
        return false
    for car in loaded.train.cars:
        if not car is Dictionary or not registry.get_table("train_car_types").has(car.get("car_type_id")):
            return false
        if not car.get("installed_modules") is Array or not _number(car.get("condition")) or car.condition < 0 or car.condition > 1:
            return false
        for module_id in car.installed_modules:
            if not registry.get_table("train_modules").has(module_id):
                return false
    for id in loaded.unlocked_modules:
        if not registry.get_table("train_modules").has(id):
            return false
    if not loaded.unlocked_nodes.has(loaded.get("current_node_id")) or not loaded.unlocked_nodes.has("old_yard"):
        return false
    if not loaded.get("visited_nodes") is Array or not loaded.visited_nodes.has(loaded.get("current_node_id")):
        return false
    for id in loaded.visited_nodes + loaded.unlocked_nodes:
        if not registry.get_table("maps").has(id):
            return false
    if not loaded.get("pending_travel") is Dictionary or not loaded.get("travel_history") is Array or not _whole(loaded.get("travel_counter")):
        return false
    if loaded.has("yard_corpses") and not _valid_corpses(loaded.yard_corpses,loaded.travel_counter):
        return false
    var pending: Dictionary = loaded.pending_travel
    if not pending.is_empty():
        if pending.get("party")!=loaded.active_companions:
            return false
        if not pending.get("travel_id") is String or pending.travel_id.is_empty():
            return false
        var route: Dictionary = registry.get_document("routes").routes.get(pending.get("route_id"), {})
        if route.is_empty() or pending.get("status") != "event_pending" or pending.get("from_node") != loaded.current_node_id:
            return false
        if route.from_node != pending.from_node or route.to_node != pending.get("to_node") or route.event_id != pending.get("event_id") or route.event_id.is_empty() or not _whole(pending.get("fuel_cost")):
            return false
    if not loaded.get("exploration", {}) is Dictionary or not loaded.get("exploration", {}).is_empty():
        return false
    if not loaded.get("last_exploration_result", {}) is Dictionary or not loaded.get("cleared_exploration_maps", []) is Array:
        return false
    var last: Dictionary = loaded.get("last_exploration_result", {})
    if last.has("report"):
        var report: Variant = last.report
        if not report is Dictionary or report.get("version") != REPORT_VERSION:
            return false
        if last.get("status") not in ["extracted", "failed"] or not last.get("resources") is Dictionary:
            return false
        if not report.get("unread") is bool or not registry.get_document("explorations").maps.has(report.get("map_id")):
            return false
        if report.unread and (not pending.is_empty() or loaded.current_node_id != report.map_id):
            return false
        if not _whole(report.get("ammo_spent")) or not _whole(report.get("health")) or not report.get("lost") is Dictionary:
            return false
        if report.health <= 0 or report.health > maxi(registry.get_document("initial_state").party.max_health,Crew.new(registry,loaded).maximum(Crew.LAN)):
            return false
        for id in report.lost:
            if last.resources.has(id) or not registry.get_table("resources").has(id) or not _whole(report.lost[id]):
                return false
    if not last.get("resources", {}) is Dictionary:
        return false
    for item in last.get("resources", {}):
        if not registry.get_table("resources").has(item) or not _whole(last.resources[item]):
            return false
    if last.has("recovery"):
        var heal: Variant = last.recovery
        if not heal is Dictionary or not heal.get("boosted") is bool:
            return false
        for key in ["before", "after", "healed"]:
            if not _whole(heal.get(key)):
                return false
    return true

func _valid_corpses(record: Variant, travel: int) -> bool:
    if not record is Dictionary or record.get("version") != 1 or not record.get("bodies") is Dictionary:
        return false
    if not _whole(record.get("travel")) or record.travel > travel:
        return false
    var doc: Dictionary = registry.get_document("explorations")
    var level: Dictionary = doc.maps.get(record.get("map_id"),{})
    if level.is_empty():
        return false
    var space = preload("res://scripts/core/yard_space.gd").new(level,doc.settings)
    for id in record.bodies:
        var body = record.bodies[id]
        if not level.enemies.any(func(e): return e.id == id) or not body is Dictionary:
            return false
        if not body.get("searched") is bool or not body.get("source") is String or not body.get("owner") is String:
            return false
        if not _number(body.get("x")) or not _number(body.get("y")) or not _number(body.get("angle")):
            return false
        var point := Vector2(body.x,body.y)
        if not space.legal(point,0) or space.safe(point):
            return false
    return true

func _number(value: Variant) -> bool:
    return (value is int or value is float) and is_finite(value)

func _whole(value: Variant) -> bool:
    return _number(value) and value >= 0 and value == floor(value)

func _valid_progress(loaded: Dictionary) -> bool:
    if not loaded.get("quests") is Dictionary or not loaded.quests.has("quest_departure"):
        return false
    for id in loaded.quests:
        if not registry.get_document("quests").quests.has(id) or not loaded.quests[id] is Dictionary:
            return false
        if loaded.quests[id].get("status") not in ["active", "claimed"]:
            return false
    var claimed: bool = loaded.quests.quest_departure.status == "claimed"
    if not loaded.get("unlocked_modules") is Array or not loaded.get("unlocked_nodes") is Array:
        return false
    if claimed != loaded.quests.has("quest_red_relay") or claimed != loaded.unlocked_modules.has(registry.get_row("maps", "red_relay").required_module_id):
        return false
    if not claimed and loaded.unlocked_nodes.has("red_relay"):
        return false
    return true
