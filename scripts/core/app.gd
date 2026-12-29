extends Node

const DataRegistryScript = preload("res://scripts/core/data_registry.gd")
const SaveServiceScript = preload("res://scripts/core/save_service.gd")
const InventoryServiceScript = preload("res://scripts/core/inventory_service.gd")
const TrainServiceScript = preload("res://scripts/core/train_service.gd")
const TravelServiceScript = preload("res://scripts/core/travel_service.gd")
const ExplorationServiceScript = preload("res://scripts/core/exploration_service.gd")
const QuestServiceScript = preload("res://scripts/core/quest_service.gd")

var sounds
var debug_snapshot: Dictionary = {}
var original_registry
var quest_service
var companion_service
var data_registry
var save_service
var inventory_service
var train_service
var travel_service
var exploration_service
var game_state: Dictionary = {}
var startup_error := ""
var save_notice := ""

func _ready() -> void:
	data_registry = DataRegistryScript.new()
	if not data_registry.load_all():
		startup_error = "配置加载失败\n" + "\n".join(data_registry.get_errors())
		return
	sounds = preload("res://scripts/feedback_audio.gd").new()
	add_child(sounds)
	_configure_input_actions()
	save_service = SaveServiceScript.new(data_registry)
	var loaded: Dictionary = save_service.load_state()
	if loaded.get("ok", false):
		game_state = loaded.get("state", {})
		save_notice = loaded.notice
	else:
		if loaded.get("damaged", false):
			save_notice = loaded.error
		game_state = data_registry.get_document("initial_state").get("state", {}).duplicate(true)
	_rebuild_services()

func _rebuild_services() -> void:
	inventory_service = InventoryServiceScript.new()
	inventory_service.setup(data_registry, game_state)
	train_service = TrainServiceScript.new()
	train_service.setup(data_registry, inventory_service, game_state)
	travel_service = TravelServiceScript.new()
	travel_service.setup(data_registry, inventory_service, train_service, game_state)
	exploration_service = ExplorationServiceScript.new()
	exploration_service.setup(data_registry, inventory_service, game_state)
	companion_service = exploration_service.party
	quest_service = QuestServiceScript.new()
	quest_service.setup(data_registry, inventory_service, game_state, travel_service)

func enter_exploration(map_id: String) -> Dictionary:
	if exploration_service == null:
		return {"ok": false, "error": "探索服务未初始化"}
	var result: Dictionary = exploration_service.start_exploration(map_id)
	if not result.get("ok", false):
		return result
	var scene_error: Error = get_tree().change_scene_to_file("res://scenes/Exploration.tscn")
	if scene_error != OK:
		game_state["exploration"] = {}
		return {"ok": false, "error": "探索场景切换失败: %s" % error_string(scene_error)}
	return result

func return_to_train() -> void:
	var scene_error: Error = get_tree().change_scene_to_file("res://scenes/Main.tscn")
	if scene_error != OK:
		push_error("返回火车界面失败: %s" % error_string(scene_error))

func _configure_input_actions() -> void:
	var actions: Dictionary = data_registry.get_document("input_actions").get("actions", {})
	var key_codes := {
		"W": KEY_W, "A": KEY_A, "S": KEY_S, "D": KEY_D,
		"Q": KEY_Q, "E": KEY_E, "F": KEY_F, "R": KEY_R,
		"SPACE": KEY_SPACE, "ESCAPE": KEY_ESCAPE
	}
	for action_name in actions:
		if not InputMap.has_action(action_name):
			InputMap.add_action(action_name)
		for binding in actions[action_name]:
			if not binding is String:
				continue
			if binding == "MOUSE_BUTTON_LEFT":
				var mouse_event := InputEventMouseButton.new()
				mouse_event.button_index = MOUSE_BUTTON_LEFT
				InputMap.action_add_event(action_name, mouse_event)
			elif key_codes.has(binding):
				var key_event := InputEventKey.new()
				var key_code: Key = int(key_codes[binding]) as Key
				key_event.physical_keycode = key_code
				InputMap.action_add_event(action_name, key_event)

func save_exploration_result() -> void:
	if in_debug():
		save_notice = data_registry.label("debug_active")
		return
	if save_service.autosave_blocked():
		save_notice = "已返回火车，异常存档尚未覆盖。请检查进度并手动保存。"
		return
	var result := save_game()
	if not result.ok:
		save_notice = "自动保存失败，进度仍在内存中。请手动重试。" + result.error

func save_game() -> Dictionary:
	if in_debug():
		return {"ok": false, "error": data_registry.label("debug_blocked")}
	if save_service == null:
		return {"ok": false, "error": "存档服务未初始化"}
	return save_service.save_state(game_state)

func load_game() -> Dictionary:
	if in_debug():
		return {"ok": false, "error": data_registry.label("debug_blocked")}
	var loaded: Dictionary = save_service.load_state()
	if not loaded.get("ok", false):
		return loaded
	game_state = loaded.get("state", {})
	_rebuild_services()
	return {"ok": true, "source": loaded.source, "notice": loaded.notice}

func reset_game() -> Dictionary:
	if in_debug():
		return {"ok": false, "error": data_registry.label("debug_blocked")}
	game_state = data_registry.get_document("initial_state").get("state", {}).duplicate(true)
	_rebuild_services()
	return {"ok": true}

func debug_available() -> bool:
	return OS.is_debug_build() and data_registry.get_document("debug").development_mode

func in_debug() -> bool:
	return not debug_snapshot.is_empty()

func toggle_debug() -> bool:
	if exploration_service.is_active():
		return false
	if in_debug():
		game_state = debug_snapshot
		data_registry = original_registry
		original_registry = null
		debug_snapshot = {}
	elif debug_available():
		original_registry = data_registry
		debug_snapshot = game_state
		game_state = game_state.duplicate(true)
	else:
		return false
	_rebuild_services()
	return true

func debug_command(command: String, resource_id := "") -> Dictionary:
	if not in_debug() or not debug_available() or exploration_service.is_active():
		return {"ok": false, "error": "调试未启用"}
	var options: Dictionary = data_registry.get_document("debug")
	match command:
		"debug_add":
			if data_registry.get_row("resources", resource_id).get("category") == "quest":
				return {"ok": false, "error": "任务物品请通过探索取得"}
			return inventory_service.add(resource_id, int(options.commands.add_resource_default_amount))
		"debug_repair":
			train_service.restore_condition(float(options.commands.restore_train_damage_rate))
		"debug_unlock":
			travel_service.debug_open_node("red_relay")
		"debug_reload":
			if not options.allow_reload_config:
				return {"ok": false, "error": "配置重载已禁用"}
			var candidate = DataRegistryScript.new()
			if not candidate.load_all():
				return {"ok": false, "error": "\n".join(candidate.get_errors())}
			return _apply_preview_config(candidate)
		_:
			return {"ok": false, "error": "未知调试操作"}
	return {"ok": true}

func _apply_preview_config(candidate) -> Dictionary:
	if not in_debug() or not candidate.get_errors().is_empty() or not SaveServiceScript.new(candidate).valid_state(debug_snapshot):
		return {"ok": false, "error": "新配置与原进度不兼容，已保留当前配置"}
	var check: Dictionary = game_state.duplicate(true)
	if check.quests.quest_departure.status != "claimed":
		check.unlocked_nodes.erase("red_relay")
	if not SaveServiceScript.new(candidate).valid_state(check):
		return {"ok": false, "error": "新配置与调试进度不兼容"}
	if candidate.get_document("input_actions") != original_registry.get_document("input_actions"):
		return {"ok": false, "error": "操作按键修改需要重启游戏"}
	data_registry = candidate
	_rebuild_services()
	return {"ok": true}
