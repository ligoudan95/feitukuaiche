extends Node2D

var player_position := Vector2.ZERO
var mouse_position := Vector2.ZERO
var trigger_held := false
var movement_keys := {"move_left": 0.0, "move_right": 0.0, "move_up": 0.0, "move_down": 0.0}
var flash_time := 0.0
var flash_direction := Vector2.RIGHT
const IMPACT_LIFETIME := 0.15
var impacts: Array[Dictionary] = []
var status_label: Label
var objective_label: Label
var result_label: Label
var interaction_label: Label
var extraction_button: Button
var pause_button: Button
var scout_hint := ""
var enemies: Array = []
var containers: Array = []
var map_config: Dictionary = {}
var settings: Dictionary
var under_attack := false

func _ready() -> void:
	var exploration: Dictionary = App.exploration_service.get_exploration_state()
	settings = App.data_registry.get_document("explorations").settings
	map_config = App.exploration_service.get_config(exploration.get("map_id", "old_yard"))
	player_position = _vector_from_dict(map_config.get("spawn", {"x": 110, "y": 270}))
	enemies = exploration.get("enemies", [])
	containers = map_config.get("containers", [])
	scout_hint = App.companion_service.scout_hint(exploration.map_id)
	_build_ui()
	mouse_position = get_local_mouse_position()
	$Pause.paused.connect(_reset_input)
	queue_redraw()

func _process(delta: float) -> void:
	if not App.exploration_service.is_active():
		return
	var movement := Vector2(movement_keys.move_right - movement_keys.move_left, movement_keys.move_down - movement_keys.move_up).limit_length()
	var speed := _player_speed()
	player_position += movement * speed * delta
	player_position.x = clamp(player_position.x, 30.0, float(map_config.get("width", 960)) - 30.0)
	player_position.y = clamp(player_position.y, 70.0, float(map_config.get("height", 540)) - 30.0)
	_update_shots(delta)
	_update_enemy_pressure(delta)
	if not App.exploration_service.is_active():
		return
	status_label.text = App.data_registry.label("vitals") % [App.exploration_service.get_exploration_state().player_health, App.inventory_service.get_amount("ammo")]
	_update_interaction_hint()
	queue_redraw()

func _release_trigger() -> void:
	trigger_held = false

func _reset_input() -> void:
	_release_trigger()
	for action in movement_keys:
		movement_keys[action] = 0.0

func _input(event: InputEvent) -> void:
	# Only fresh presses in this scene can initiate movement after a pause.
	if event.is_echo():
		return
	for action in movement_keys:
		if event.is_action(action):
			movement_keys[action] = event.get_action_strength(action)
	if event is InputEventMouse:
		mouse_position = make_canvas_position_local(event.position)
	if event.is_action_released("fire"):
		_release_trigger()
	elif event.is_action_pressed("fire") and App.exploration_service.is_active():
		# Ignore presses originating on the HUD, even when dragged back into play.
		if event is InputEventMouse and (extraction_button.get_global_rect().has_point(event.position) or pause_button.get_global_rect().has_point(event.position)):
			return
		trigger_held = true
		_try_fire()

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
	objective_label.text = App.data_registry.label("objective")
	canvas.add_child(objective_label)
	if not scout_hint.is_empty():
		var intel := Label.new()
		intel.position = Vector2(370, 24)
		intel.text = scout_hint
		intel.modulate = Color("87e2ca")
		canvas.add_child(intel)
	interaction_label = Label.new()
	interaction_label.position = Vector2(20, 550)
	interaction_label.add_theme_font_size_override("font_size", 16)
	canvas.add_child(interaction_label)
	result_label = Label.new()
	result_label.position = Vector2(20, 583)
	result_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	result_label.size = Vector2(910, 32)
	canvas.add_child(result_label)
	extraction_button = Button.new()
	extraction_button.text = "撤离"
	extraction_button.position = Vector2(850, 12)
	extraction_button.size = Vector2(90, 38)
	extraction_button.pressed.connect(_try_extract)
	canvas.add_child(extraction_button)
	pause_button = Button.new()
	pause_button.text = "暂停"
	pause_button.position = Vector2(750, 12)
	pause_button.size = Vector2(90, 38)
	pause_button.pressed.connect($Pause.open_pause)
	canvas.add_child(pause_button)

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
	draw_string(ThemeDB.fallback_font, extraction + Vector2(-25, 69), App.data_registry.label("exit"), HORIZONTAL_ALIGNMENT_LEFT, -1, 16, Color("8de8bd"))
	if player_position.distance_to(extraction) > map_config.extraction.radius and App.exploration_service.get_exploration_state().get("objective_item_obtained", false):
		draw_dashed_line(player_position, extraction, Color("88edc2"), 2, 9)
	for container in containers:
		var container_id: String = container.get("id", "")
		if App.exploration_service.get_exploration_state().get("cleared_containers", []).has(container_id):
			continue
		var box_position := _vector_from_dict(container.get("position", {}))
		var is_objective := container_id == String(map_config.get("objective_container_id", ""))
		draw_string(ThemeDB.fallback_font, box_position + Vector2(-80, 45), container.display_name, HORIZONTAL_ALIGNMENT_CENTER, 160, 15, Color("ffdd95") if is_objective else Color("9ce5d8"))
		if is_objective and not scout_hint.is_empty():
			draw_arc(box_position, 29.0, 0, TAU, 32, Color("87e2ca"), 2.0)
		draw_rect(Rect2(box_position - Vector2(18, 14), Vector2(36, 28)), Color(0.88, 0.65, 0.18) if is_objective else Color(0.2, 0.75, 0.8))
	for enemy in enemies:
		if enemy.get("defeated", false):
			continue
		var enemy_position := _vector_from_dict(enemy.get("position", {}))
		if enemy.get("warning", false):
			var row: Dictionary = App.data_registry.get_row("enemies", enemy.enemy_id)
			var radius := float(row.attack_range_meters) * float(settings.pixels_per_meter)
			draw_arc(enemy_position, radius, 0, TAU, 80, Color("ed654f"), 2)
			draw_dashed_line(enemy_position, player_position, Color("ff8966"), 3, 7)
			draw_string(ThemeDB.fallback_font, enemy_position + Vector2(-5, -37), "!", HORIZONTAL_ALIGNMENT_LEFT, -1, 24, Color("ff9872"))
		draw_circle(enemy_position, settings.enemy_radius_px, Color(0.82, 0.22, 0.18))
		var health_ratio: float = float(enemy.get("health", 0)) / maxf(1.0, float(enemy.get("max_health", 1)))
		draw_rect(Rect2(enemy_position + Vector2(-20, -30), Vector2(40 * health_ratio, 4)), Color(0.95, 0.85, 0.3))
	draw_circle(player_position, 16.0, Color(0.95, 0.8, 0.3))
	_draw_shots()

func _try_fire() -> void:
	var result: Dictionary = App.exploration_service.fire(player_position, mouse_position)
	if result.ok:
		flash_time = 0.065
		flash_direction = player_position.direction_to(mouse_position)
		App.sounds.play("shot")
		result_label.text = ""
	elif result.has("error"):
		result_label.text = result.error
		_release_trigger()

func _update_shots(delta: float) -> void:
	flash_time = maxf(0.0, flash_time - delta)
	for impact in impacts:
		impact.life -= delta
	while not impacts.is_empty() and impacts.front().life <= 0.0:
		impacts.pop_front()
	for hit in App.exploration_service.advance_projectiles(delta):
		hit.life = IMPACT_LIFETIME
		impacts.append(hit)
		App.sounds.play("hit")
		if hit.defeated:
			result_label.text = App.data_registry.label("kill") % App.data_registry.get_row("enemies", hit.enemy_type).display_name
		else:
			result_label.text = App.data_registry.label("hit") % hit.damage
	var pointer := get_global_transform_with_canvas() * mouse_position
	if trigger_held and not extraction_button.get_global_rect().has_point(pointer):
		_try_fire()

func _draw_shots() -> void:
	var run: Dictionary = App.exploration_service.get_exploration_state()
	if run.is_empty():
		return
	var direction := player_position.direction_to(mouse_position)
	var weapon: Dictionary = App.exploration_service.current_weapon()
	var reach := float(weapon.range_meters) * float(settings.pixels_per_meter)
	var aimed_distance := player_position.distance_to(mouse_position)
	var guide := player_position + direction * minf(reach, aimed_distance)
	if aimed_distance > reach:
		var edge := direction.orthogonal() * 6.0
		draw_line(guide - edge, guide + edge, Color("ffb352"), 2.0)
		if trigger_held:
			draw_string(ThemeDB.fallback_font, player_position + Vector2(-75, -27), App.data_registry.label("out_of_range"), HORIZONTAL_ALIGNMENT_CENTER, 150, 14, Color("ffda91"))
	if player_position.distance_to(guide) > 24.0:
		draw_dashed_line(player_position + direction * 24.0, guide, Color("f5df9555"), 1.5, 6.0)
	draw_line(player_position, player_position + direction * 23.0, Color("483b2a"), 7.0)
	draw_line(player_position, player_position + direction * 23.0, Color("e8d3a8"), 3.0)
	if flash_time > 0.0:
		var muzzle := player_position + flash_direction * 25.0
		draw_circle(muzzle, 12.0, Color("ffa52788"))
		draw_circle(muzzle, 6.0, Color("fff7c4"))
	for bullet in run.projectiles:
		var tip: Vector2 = bullet.position
		var tail: Vector2 = tip - bullet.direction * 19.0
		var radius := float(settings.projectile_radius_px)
		draw_line(tail, tip, Color("ff8c24aa"), radius * 2.4, true)
		draw_line(tail.lerp(tip, 0.4), tip, Color("ffed79"), radius, true)
		draw_circle(tip, radius, Color.WHITE)
	for impact in impacts:
		var center: Vector2 = impact.position
		var fade := float(impact.life) / IMPACT_LIFETIME
		for i in 6:
			var ray := Vector2.RIGHT.rotated(i * TAU / 6)
			draw_line(center + ray * (16.0 - fade * 13.0), center + ray * 21.0, Color(1, 0.9, 0.53, fade), 2.5)

func _try_interact() -> void:
	if not App.exploration_service.is_active():
		return
	var closest_id := ""
	var closest_distance := float(settings.interaction_radius)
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
	if result.ok:
		App.sounds.play("loot")
		result_label.text = App.data_registry.label("found") % App.data_registry.describe_resources(result.rewards)
	else:
		result_label.text = result.error

func _try_extract() -> void:
	if not App.exploration_service.is_active():
		_retry_return()
		return
	var extraction := _vector_from_dict(map_config.get("extraction", {}))
	if player_position.distance_to(extraction) > float(map_config.get("extraction", {}).get("radius", 48)):
		result_label.text = "请返回入口撤离"
		return
	var result: Dictionary = App.exploration_service.extract()
	if result.get("ok", false):
		_finish_run()
	else:
		result_label.text = String(result.get("error", "撤离失败"))

func _finish_run() -> void:
	_reset_input()
	var saved := App.save_exploration_result()
	if not saved.ok and not App.in_debug():
		_return_error(saved.error, true)
		return
	_retry_return()

func _return_error(message: String, retry_save: bool) -> void:
	status_label.text = "本次探索已结束"
	objective_label.text = "结算已完成，无需再次撤离。"
	interaction_label.text = "请重试保存，退出会丢失未保存的进度。" if retry_save else "重试只切换场景，物资已入库。"
	result_label.text = message
	extraction_button.text = "重试保存" if retry_save else "重试回车"
	extraction_button.grab_focus()

func _retry_return() -> void:
	if not is_inside_tree():
		return
	var result := App.return_to_train()
	if not result.ok:
		_return_error(result.error, result.get("retry_save", false))

func _update_enemy_pressure(delta: float) -> void:
	under_attack = false
	for enemy in enemies:
		if enemy.defeated:
			continue
		var distance := player_position.distance_to(_vector_from_dict(enemy.position))
		var result: Dictionary = App.exploration_service.tick_attack(enemy, distance, delta)
		if result.get("alert", false):
			App.sounds.play("warning")
		under_attack = under_attack or enemy.get("warning", false)
		if result.get("status") == "failed":
			_finish_run()
			return

func _update_interaction_hint() -> void:
	var run: Dictionary = App.exploration_service.get_exploration_state()
	var distance := player_position.distance_to(_vector_from_dict(map_config.extraction))
	var text = App.data_registry
	var next: String = text.label("objective")
	if run.objective_item_obtained:
		next = text.label("return") % (distance / float(settings.pixels_per_meter))
		if App.exploration_service.needs_parts() and not run.cleared_containers.has("shelf_crate"):
			next = text.label("missing_parts")
		elif distance <= map_config.extraction.radius:
			next = text.label("extract")
	objective_label.text = next
	interaction_label.text = text.label("controls")
	for box in containers:
		if box.id not in run.cleared_containers and player_position.distance_to(_vector_from_dict(box.position)) <= settings.interaction_radius:
			var rewards: Dictionary = box.rewards.duplicate()
			if run.objective_item_obtained:
				rewards.erase(map_config.objective_resource_id)
			interaction_label.text = (text.label("search") % box.display_name) + "    " + text.describe_resources(rewards)
	if under_attack:
		interaction_label.text += "    /    " + text.label("danger")

func _player_speed() -> float:
	var companion_id := String(App.game_state.get("active_companions", ["engineer_mai"])[0])
	var companion: Dictionary = App.data_registry.get_row("companions", companion_id)
	return float(companion.get("move_speed", 90)) * float(settings.movement_scale)

func _vector_from_dict(value: Dictionary) -> Vector2:
	return Vector2(float(value.get("x", 0)), float(value.get("y", 0)))
