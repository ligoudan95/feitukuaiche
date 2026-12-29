extends Node2D

var player_position := Vector2.ZERO
var mouse_position := Vector2.ZERO
var last_shot_time := -100.0
var status_label: Label
var objective_label: Label
var result_label: Label
var interaction_label: Label
var extraction_button: Button
var scout_hint := ""
var enemies: Array = []
var containers: Array = []
var map_config: Dictionary = {}

func _ready() -> void:
	var exploration: Dictionary = App.exploration_service.get_exploration_state()
	map_config = App.exploration_service.get_config(exploration.get("map_id", "old_yard"))
	player_position = _vector_from_dict(map_config.get("spawn", {"x": 110, "y": 270}))
	enemies = exploration.get("enemies", [])
	containers = map_config.get("containers", [])
	scout_hint = App.companion_service.scout_hint(exploration.map_id)
	_build_ui()
	queue_redraw()

func _process(delta: float) -> void:
	if not App.exploration_service.is_active():
		return
	var movement := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	var speed := _player_speed()
	player_position += movement * speed * delta
	player_position.x = clamp(player_position.x, 30.0, float(map_config.get("width", 960)) - 30.0)
	player_position.y = clamp(player_position.y, 70.0, float(map_config.get("height", 540)) - 30.0)
	mouse_position = get_viewport().get_mouse_position()
	if Input.is_action_pressed("fire"):
		_try_fire()
	_update_enemy_pressure(delta)
	if not App.exploration_service.is_active():
		return
	status_label.text = "旧货场  /  生命 %d" % App.exploration_service.get_exploration_state().player_health
	_update_interaction_hint()
	queue_redraw()

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("interact"):
		_try_interact()
	elif event.is_action_pressed("extract"):
		_try_extract()

func _build_ui() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)
	var top := ColorRect.new()
	top.color = Color(0.03, 0.04, 0.045, 0.92)
	top.position = Vector2(0, 0)
	top.size = Vector2(960, 62)
	canvas.add_child(top)
	status_label = Label.new()
	status_label.position = Vector2(20, 12)
	status_label.text = "旧货场  /  探索中"
	status_label.add_theme_font_size_override("font_size", 22)
	canvas.add_child(status_label)
	objective_label = Label.new()
	objective_label.position = Vector2(20, 38)
	objective_label.text = "目标  找到铁路图纸，然后返回入口撤离"
	canvas.add_child(objective_label)
	if not scout_hint.is_empty():
		var intel := Label.new()
		intel.position = Vector2(370, 24)
		intel.text = scout_hint
		intel.modulate = Color("87e2ca")
		canvas.add_child(intel)
	interaction_label = Label.new()
	interaction_label.position = Vector2(20, 575)
	interaction_label.add_theme_font_size_override("font_size", 16)
	canvas.add_child(interaction_label)
	result_label = Label.new()
	result_label.position = Vector2(560, 575)
	result_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	result_label.size = Vector2(380, 40)
	canvas.add_child(result_label)
	extraction_button = Button.new()
	extraction_button.text = "撤离"
	extraction_button.position = Vector2(850, 12)
	extraction_button.size = Vector2(90, 38)
	extraction_button.pressed.connect(_try_extract)
	canvas.add_child(extraction_button)

func _draw() -> void:
	var width := float(map_config.get("width", 960))
	var height := float(map_config.get("height", 540))
	draw_rect(Rect2(0, 0, width, height), Color(0.14, 0.16, 0.13))
	draw_rect(Rect2(35, 90, width - 70, height - 125), Color(0.2, 0.19, 0.15), false, 4.0)
	draw_rect(Rect2(150, 120, 220, 120), Color(0.23, 0.22, 0.18))
	draw_rect(Rect2(420, 110, 190, 150), Color(0.18, 0.2, 0.18))
	draw_rect(Rect2(650, 290, 180, 150), Color(0.24, 0.2, 0.16))
	var extraction := _vector_from_dict(map_config.get("extraction", {"x": 110, "y": 270}))
	draw_circle(extraction, float(map_config.get("extraction", {}).get("radius", 48)), Color(0.2, 0.65, 0.45, 0.35))
	draw_arc(extraction, float(map_config.get("extraction", {}).get("radius", 48)), 0, TAU, 32, Color(0.35, 1.0, 0.65), 3.0)
	for container in containers:
		var container_id: String = container.get("id", "")
		if App.exploration_service.get_exploration_state().get("cleared_containers", []).has(container_id):
			continue
		var position := _vector_from_dict(container.get("position", {}))
		var is_objective := container_id == String(map_config.get("objective_container_id", ""))
		if is_objective and not scout_hint.is_empty():
			draw_arc(position, 29.0, 0, TAU, 32, Color("87e2ca"), 2.0)
		draw_rect(Rect2(position - Vector2(18, 14), Vector2(36, 28)), Color(0.88, 0.65, 0.18) if is_objective else Color(0.2, 0.75, 0.8))
	for enemy in enemies:
		if enemy.get("defeated", false):
			continue
		var enemy_position := _vector_from_dict(enemy.get("position", {}))
		draw_circle(enemy_position, 18.0, Color(0.82, 0.22, 0.18))
		var health_ratio: float = float(enemy.get("health", 0)) / maxf(1.0, float(enemy.get("max_health", 1)))
		draw_rect(Rect2(enemy_position + Vector2(-20, -30), Vector2(40 * health_ratio, 4)), Color(0.95, 0.85, 0.3))
	draw_circle(player_position, 16.0, Color(0.95, 0.8, 0.3))
	draw_line(player_position, mouse_position, Color(1, 0.9, 0.5, 0.45), 2.0)

func _try_fire() -> void:
	var weapon_id := _player_weapon_id()
	var weapon: Dictionary = App.data_registry.get_row("weapons", weapon_id)
	var now := Time.get_ticks_msec() / 1000.0
	if now - last_shot_time < float(weapon.get("fire_interval_seconds", 0.2)):
		return
	if App.inventory_service.get_amount("ammo") < int(weapon.get("ammo_cost_per_shot", 1)):
		result_label.text = "弹药不足"
		return
	App.inventory_service.spend("ammo", int(weapon.get("ammo_cost_per_shot", 1)))
	last_shot_time = now
	var closest_id := ""
	var closest_distance := float(weapon.get("range_meters", 14)) * 24.0
	for enemy in enemies:
		if enemy.get("defeated", false):
			continue
		var distance := player_position.distance_to(_vector_from_dict(enemy.get("position", {})))
		if distance <= closest_distance:
			closest_distance = distance
			closest_id = enemy.get("id", "")
	if not closest_id.is_empty():
		var result: Dictionary = App.exploration_service.damage_enemy(closest_id, int(weapon.get("damage", 1)))
		result_label.text = "命中" if result.get("ok", false) else "未命中"

func _try_interact() -> void:
	var closest_id := ""
	var closest_distance := 64.0
	for container in containers:
		var container_id: String = container.get("id", "")
		if App.exploration_service.get_exploration_state().get("cleared_containers", []).has(container_id):
			continue
		var distance := player_position.distance_to(_vector_from_dict(container.get("position", {})))
		if distance <= closest_distance:
			closest_distance = distance
			closest_id = container_id
	if closest_id.is_empty():
		result_label.text = "附近没有可搜刮容器"
		return
	var result: Dictionary = App.exploration_service.search_container(closest_id)
	result_label.text = "搜刮成功" if result.get("ok", false) else String(result.get("error", "搜刮失败"))

func _try_extract() -> void:
	var extraction := _vector_from_dict(map_config.get("extraction", {}))
	if player_position.distance_to(extraction) > float(map_config.get("extraction", {}).get("radius", 48)):
		result_label.text = "请返回入口撤离"
		return
	var result: Dictionary = App.exploration_service.extract()
	if result.get("ok", false):
		result_label.text = "已带出资源，返回火车"
		App.save_game()
		App.return_to_train()
	else:
		result_label.text = String(result.get("error", "撤离失败"))

func _update_enemy_pressure(delta: float) -> void:
	for enemy in enemies:
		if enemy.get("defeated", false):
			continue
		var enemy_config: Dictionary = App.data_registry.get_row("enemies", enemy.get("enemy_id", ""))
		var enemy_position := _vector_from_dict(enemy.get("position", {}))
		var distance := player_position.distance_to(enemy_position)
		if distance < float(enemy_config.get("attack_range_meters", 2.0)) * 24.0:
			enemy["attack_timer"] = float(enemy.get("attack_timer", 0.0)) + delta
			if float(enemy.get("attack_timer", 0.0)) >= float(enemy_config.get("attack_interval_seconds", 1.5)):
				enemy["attack_timer"] = 0.0
				var damage_result: Dictionary = App.exploration_service.apply_player_damage(int(enemy_config.get("damage", 1)))
				if damage_result.get("status") == "failed":
					result_label.text = "队伍倒地，已返回火车"
					App.save_game()
					App.return_to_train()
					return

func _update_interaction_hint() -> void:
	var obtained: bool = App.exploration_service.get_exploration_state().objective_item_obtained
	objective_label.text = "图纸已取得，可返回入口撤离" if obtained else "目标  找到铁路图纸，然后返回入口撤离"
	var objective := "已找到铁路图纸" if obtained else "先找到维修棚锁定容器"
	interaction_label.text = "WASD 移动  鼠标左键射击  F 搜刮  R 撤离  /  " + objective

func _player_weapon_id() -> String:
	var companions: Array = App.game_state.get("active_companions", [])
	if companions.is_empty():
		return "smg_basic"
	var companion: Dictionary = App.data_registry.get_row("companions", companions[0])
	return String(companion.get("starting_weapon_id", "smg_basic"))

func _player_speed() -> float:
	var companion_id := String(App.game_state.get("active_companions", ["engineer_mai"])[0])
	var companion: Dictionary = App.data_registry.get_row("companions", companion_id)
	return float(companion.get("move_speed", 90)) * 2.0

func _vector_from_dict(value: Dictionary) -> Vector2:
	return Vector2(float(value.get("x", 0)), float(value.get("y", 0)))
