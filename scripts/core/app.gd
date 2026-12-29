extends Node

const DataRegistryScript = preload("res://scripts/core/data_registry.gd")
const SaveServiceScript = preload("res://scripts/core/save_service.gd")
const InventoryServiceScript = preload("res://scripts/core/inventory_service.gd")
const TrainServiceScript = preload("res://scripts/core/train_service.gd")
const TravelServiceScript = preload("res://scripts/core/travel_service.gd")
const ExplorationServiceScript = preload("res://scripts/core/exploration_service.gd")
const QuestServiceScript = preload("res://scripts/core/quest_service.gd")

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

func _ready() -> void:
	data_registry = DataRegistryScript.new()
	if not data_registry.load_all():
		startup_error = "配置加载失败\n" + "\n".join(data_registry.get_errors())
		return
	_configure_input_actions()
	save_service = SaveServiceScript.new(data_registry)
	var loaded: Dictionary = save_service.load_state()
	if loaded.get("ok", false):
		game_state = loaded.get("state", {})
	else:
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

func save_game() -> Dictionary:
	if save_service == null:
		return {"ok": false, "error": "存档服务未初始化"}
	return save_service.save_state(game_state)

func load_game() -> Dictionary:
	var loaded: Dictionary = save_service.load_state()
	if not loaded.get("ok", false):
		return loaded
	game_state = loaded.get("state", {})
	_rebuild_services()
	return {"ok": true, "source": loaded.get("source", "")}

func reset_game() -> Dictionary:
	game_state = data_registry.get_document("initial_state").get("state", {}).duplicate(true)
	_rebuild_services()
	return {"ok": true}
