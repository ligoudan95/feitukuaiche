extends Node

const DataRegistryScript = preload("res://scripts/core/data_registry.gd")
const SaveServiceScript = preload("res://scripts/core/save_service.gd")
const InventoryServiceScript = preload("res://scripts/core/inventory_service.gd")
const TrainServiceScript = preload("res://scripts/core/train_service.gd")
const TravelServiceScript = preload("res://scripts/core/travel_service.gd")
const ExplorationServiceScript = preload("res://scripts/core/exploration_service.gd")
const QuestServiceScript = preload("res://scripts/core/quest_service.gd")

const ControlSettings = preload("res://scripts/core/control_settings.gd")
const DisplaySettings = preload("res://scripts/core/display_settings.gd")
const DialogueService = preload("res://scripts/core/dialogue_service.gd")
var dialogue: DialogueService
signal device_changed

var sounds
var controls: ControlSettings
var display: DisplaySettings
var using_pad := false
var debug_snapshot: Dictionary = {}
var original_registry
var quest_service
var companion_service
var data_registry
var save_service
var inventory_service
var economy_service
var train_service
var travel_service
var exploration_service
var game_state: Dictionary = {}
var startup_error := ""
var save_notice := ""
var unsaved := false
var scene_loader: Callable

func _ready() -> void:
	scene_loader = get_tree().change_scene_to_file
	data_registry = DataRegistryScript.new()
	var enabled:Dictionary=preload("res://scripts/core/content_pack_loader.gd").enabled()
	if not enabled.ok:
		startup_error=enabled.error
		return
	if not data_registry.load_all(enabled.paths):
		startup_error = "配置加载失败\n" + "\n".join(data_registry.get_errors()+data_registry.pack_errors)
		return
	sounds = preload("res://scripts/feedback_audio.gd").new()
	add_child(sounds)
	controls = ControlSettings.new(data_registry.get_document("input_actions"))
	display = DisplaySettings.new(get_window())
	controls.load_local()
	apply_controls()
	save_service = SaveServiceScript.new(data_registry)

func start_game(new_game: bool, confirmed := false) -> Dictionary:
	if in_debug() or not startup_error.is_empty():
		return {"ok": false, "error": startup_error if not startup_error.is_empty() else data_registry.label("debug_blocked")}
	if new_game:
		var previous: Dictionary = save_service.load_state()
		if not confirmed and (previous.ok or previous.get("damaged", false)):
			return {"ok": false, "confirm": true}
		var fresh: Dictionary = data_registry.get_document("initial_state").state.duplicate(true)
		preload("res://scripts/core/crew_model.gd").new(data_registry,fresh).initialize()
		var saved: Dictionary = save_service.save_state(fresh)
		if not saved.ok:
			return saved
		game_state = fresh
		_rebuild_services()
		unsaved = false
		save_notice = ""
	else:
		var loaded := load_game()
		if not loaded.ok:
			return loaded
		save_notice = loaded.notice
	var result := _switch_scene("res://scenes/Main.tscn")
	if not result.ok:
		_clear_session()
	return result

func title_status() -> Dictionary:
	var save: Dictionary = save_service.load_state()
	if not save.ok:
		return {"available": false, "damaged": save.damaged}
	var state: Dictionary = save.state
	var location: String = data_registry.get_row("maps", state.current_node_id).display_name
	if not state.pending_travel.is_empty():
		location = "途中 · 断轨待处理"
	elif state.get("last_exploration_result", {}).get("report", {}).get("unread", false):
		location += " · 结算待查看"
	var recovery := ""
	if not save.notice.is_empty():
		recovery = "临时文件" if save.source == save_service.temporary else "备份"
	return {"available": true, "damaged": not recovery.is_empty(), "recovery": recovery,
		"location": location, "fuel": state.train.fuel_amount}

func _switch_scene(path: String) -> Dictionary:
	var error: Error = scene_loader.call(path)
	if error != OK:
		return {"ok": false, "error": "场景加载失败，请重试。" + error_string(error)}
	get_tree().paused = false
	return {"ok": true}

func return_to_title() -> Dictionary:
	var result := _switch_scene("res://scenes/Title.tscn")
	if result.ok:
		_clear_session()
	return result

func _clear_session() -> void:
	if in_debug():
		data_registry = original_registry
		original_registry = null
		debug_snapshot = {}
	game_state = {}
	inventory_service = null
	train_service = null
	economy_service = null
	travel_service = null
	exploration_service = null
	companion_service = null
	quest_service = null
	dialogue = null
	unsaved = false
	save_notice = ""

func _rebuild_services() -> void:
	inventory_service = InventoryServiceScript.new()
	inventory_service.setup(data_registry, game_state)
	train_service = TrainServiceScript.new()
	train_service.setup(data_registry, inventory_service, game_state)
	economy_service = preload("res://scripts/core/economy_service.gd").new()
	economy_service.setup(data_registry, game_state)
	travel_service = TravelServiceScript.new()
	travel_service.setup(data_registry, inventory_service, train_service, game_state)
	companion_service=preload("res://scripts/core/companion_service.gd").new()
	companion_service.setup(data_registry,game_state)
	exploration_service = ExplorationServiceScript.new()
	exploration_service.setup(data_registry, inventory_service, game_state,companion_service)
	quest_service = QuestServiceScript.new()
	quest_service.setup(data_registry, inventory_service, game_state, travel_service)
	dialogue = DialogueService.new(data_registry, game_state)

func enter_exploration(map_id: String, prepared: Dictionary = {}) -> Dictionary:
	if exploration_service == null:
		return {"ok": false, "error": "探索服务未初始化"}
	var allowed: Dictionary = exploration_service.check_entry(map_id)
	if not allowed.ok:
		return allowed
	if not prepared.is_empty() and prepared != exploration_service.preparation(map_id):
		return {"ok": false, "error": "出战情况已变化，请重新确认"}
	# Keep the last committed loadout intact while combat changes ammo and health.
	if not in_debug():
		var checkpoint := autosave()
		if not checkpoint.ok:
			return checkpoint
	var had_run_field := game_state.has("exploration")
	var result: Dictionary = exploration_service.start_exploration(map_id)
	if not result.get("ok", false):
		return result
	var switched := _switch_scene("res://scenes/Exploration.tscn")
	if not switched.ok:
		game_state["exploration"] = {}
		if not had_run_field:
			game_state.erase("exploration")
		return switched
	return result

func return_to_train() -> Dictionary:
	if exploration_service.is_active():
		return {"ok": false, "error": "探索尚未结算"}
	if unsaved and not in_debug():
		var saved := save_game()
		if not saved.ok:
			return {"ok": false, "error": saved.error, "retry_save": true}
		save_notice = ""
	return _switch_scene("res://scenes/Main.tscn")

func dismiss_report() -> Dictionary:
	if not exploration_service.dismiss_report() or in_debug():
		return {"ok": true}
	return autosave()

func resolve_pending_settlement() -> Dictionary:
	if exploration_service == null:
		return {"ok": false, "error": "探索服务未初始化"}
	var result: Dictionary = exploration_service.resolve_pending_settlement(true)
	if not result.ok:
		return result
	return save_game()

func apply_controls() -> void:
	controls.apply_bindings()
	display.apply(controls.values)
	sounds.apply_volume(controls.values)
	device_changed.emit()

func hint(id: String) -> String:
	return controls.hint(data_registry.label(id), using_pad)

func observe_device(event: InputEvent) -> void:
	if controls == null:
		return
	var pad := event is InputEventJoypadButton or event is InputEventJoypadMotion
	if event is InputEventJoypadMotion:
		var trigger: bool = event.axis in [JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT]
		var threshold: float = controls.config.limits.trigger_threshold if trigger else controls.values.deadzone / 100.0
		if absf(event.axis_value) <= threshold:
			return
	if not pad and not event is InputEventKey and not event is InputEventMouse:
		return
	if pad != using_pad:
		using_pad = pad
		device_changed.emit()

func save_exploration_result() -> Dictionary:
	var result := autosave()
	save_notice = "" if result.ok else result.error
	return result

func autosave() -> Dictionary:
	if in_debug():
		return {"ok": false, "error": data_registry.label("debug_active")}
	if save_service.autosave_blocked():
		unsaved = true
		return {"ok": false, "error": "异常存档尚未覆盖。请检查进度并手动保存。"}
	var result := save_game()
	if not result.ok:
		result.error = "自动保存失败，进度仍在内存中。请手动重试。" + result.error
	return result

func save_game() -> Dictionary:
	if in_debug():
		return {"ok": false, "error": data_registry.label("debug_blocked")}
	if save_service == null:
		return {"ok": false, "error": "存档服务未初始化"}
	var result: Dictionary = save_service.save_state(game_state)
	unsaved = not result.ok
	return result

func load_game() -> Dictionary:
	if in_debug():
		return {"ok": false, "error": data_registry.label("debug_blocked")}
	if unsaved:
		return {"ok": false, "error": "当前进度尚未保存。请先手动保存，或从暂停菜单返回标题并放弃更改。"}
	var loaded: Dictionary = save_service.load_state()
	if not loaded.get("ok", false):
		return loaded
	game_state = loaded.get("state", {})
	_rebuild_services()
	unsaved = not loaded.notice.is_empty()
	return {"ok": true, "source": loaded.source, "notice": loaded.notice}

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
