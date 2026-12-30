extends Node2D

const View = preload("res://scripts/yard_view.gd")
var view: View
var battle
var squad
var player_position := Vector2.ZERO:
	set(value):
		player_position = value
		if battle != null and value != battle.lead.position:
			App.exploration_service.command("observer",{"point":value})
			battle.refresh()
			if squad!=null:squad.refresh()
var mouse_position := Vector2.ZERO
var trigger_held := false
var movement_keys := {"move_left": 0.0, "move_right": 0.0, "move_up": 0.0, "move_down": 0.0}
var stick_movement := movement_keys.duplicate()
var stick_aim := Vector2.ZERO
var aim_direction := Vector2.RIGHT
var modifier := false
var swallowed := {}
var held_axes := {}
var await_neutral := {}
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
var hud_top: ColorRect
var intel: Label
var scout_hint := ""
var enemies: Array = []
var containers: Array = []
var map_config: Dictionary = {}
var settings: Dictionary
var under_attack := false

func _ready() -> void:
	var exploration: Dictionary = App.exploration_service.get_exploration_state().duplicate(true)
	squad=preload("res://scripts/core/squad_read_model.gd").new(App.exploration_service)
	battle = preload("res://scripts/core/exploration_read_model.gd").new(App.exploration_service)
	view = View.new(self,battle,App.data_registry.get_document("presentation"))
	view.install_layers(App.data_registry.get_document("explorations").vision)
	settings = App.data_registry.get_document("explorations").settings.duplicate(true)
	map_config = App.exploration_service.get_config(exploration.get("map_id", "old_yard")).duplicate(true)
	player_position = _vector_from_dict(map_config.get("spawn", {"x": 110, "y": 270}))
	enemies = exploration.get("enemies", [])
	containers = map_config.get("containers", [])
	scout_hint = App.companion_service.scout_hint(exploration.map_id)
	_build_ui()
	get_viewport().size_changed.connect(_layout_hud)
	_layout_hud()
	mouse_position = get_local_mouse_position()
	$Pause.paused.connect(_reset_input)
	$Pause.battle_input = _battle_input
	queue_redraw()

func _physics_process(delta: float) -> void:
	if not App.exploration_service.is_active():
		return
	var keyboard := Vector2(movement_keys.move_right - movement_keys.move_left, movement_keys.move_down - movement_keys.move_up)
	var stick := Vector2(stick_movement.move_right - stick_movement.move_left, stick_movement.move_down - stick_movement.move_up)
	var movement := (keyboard + stick).limit_length()
	var before := player_position
	battle.refresh()
	squad.refresh()
	var actor_id:String=battle.lead.id
	var result: Dictionary = App.exploration_service.step(movement * _player_speed() * delta,delta)
	if result.get("status") == "failed":
		_finish_run()
		return
	battle.refresh()
	squad.refresh()
	enemies=battle.run.enemies
	player_position = battle.lead.position
	if actor_id!=battle.lead.id:
		_release_trigger()
		flash_time=0
	view.stride = player_position-before
	if not view.stride.is_zero_approx():
		view.walk_time += delta
	if App.using_pad:
		_aim_pad()
	view.update_sight(delta,App.controls.values.reduce_flash)
	_update_shots(delta,result.hits)
	var feedback:Dictionary=App.exploration_service.take_feedback()
	for sound in feedback.sounds:
		App.sounds.play(sound)
	under_attack = enemies.any(func(e): return (e.warning or e.mode == "pounce") and battle.sees(e.position))
	_loot_feedback(result.interaction)
	var snapshot:Dictionary=App.exploration_service.display_snapshot()
	var a:Dictionary=snapshot.leader
	var names:=PackedStringArray()
	for u in snapshot.team:
		names.append(("▶" if u.id==a.id else "")+u.label+" "+("倒地" if u.defeated else "%d/%d"%[u.health,u.max_health]))
	var skill:Dictionary=snapshot.skill
	var job:String={"reload":"装填","deploy":"架设","medicine":"用药","rescue":"救援","":""}[a.job]
	status_label.text="   ".join(names)+"    %s %d/%s   备 %d%s   药 %d    %s %s%s  %s"%[a.gun.display_name,a.mag.size(),a.gun.magazine_size,squad.reserve.size()," 保留" if squad.reserve.size()<=squad.cfg.reserve else "",squad.medicine.size(),skill.label,"%.1fs"%a.cd if a.cd>0 else "就绪",(" ×%d"%squad.visit.charges) if a.id=="medic_su" else "",job]
	if feedback.notice!="":
		result_label.text=feedback.notice
	_update_interaction_hint()
	queue_redraw()

func _release_trigger() -> void:
	trigger_held = false

func _reset_input() -> void:
	_release_trigger()
	App.exploration_service.cancel_unlock()
	await_neutral.merge(held_axes)
	held_axes.clear()
	modifier = false
	App.exploration_service.command("suspend")
	stick_aim = Vector2.ZERO
	for action in movement_keys:
		movement_keys[action] = 0.0
		stick_movement[action] = 0.0

func _battle_input(event: InputEvent, suspended: bool) -> bool:
	if event is InputEventJoypadMotion:
		return _analog(event, suspended)
	if not App.exploration_service.is_active():
		return false
	if event.is_echo():
		return not suspended
	var token := App.ControlSettings.token_for(event)
	if event is InputEventJoypadButton and swallowed.has(token):
		if not event.pressed:
			swallowed.erase(token)
		return true
	if suspended:
		return false
	if event is InputEventMouse:
		mouse_position = make_canvas_position_local(event.position)
		if event is InputEventMouseButton and _on_hud(event.position):
			if not event.pressed:
				_action(event)
				for action in movement_keys:
					if event.is_action_released(action):
						movement_keys[action] = 0.0
			return false
	if event.is_pressed() and not token.is_empty():
		for order in App.controls.config.commands:
			var pair: Array = App.controls.config.commands[order]
			if token == pair[0] or ((modifier or await_neutral.has(JOY_AXIS_TRIGGER_LEFT)) and token == pair[1]):
				if event is InputEventJoypadButton:
					swallowed[token] = true
				var message:String=App.exploration_service.command("order",{"id":order,"point":_target_point(true)}).message
				result_label.text=message if message!="" else "小队指令 · "+App.ControlSettings.ORDERS[order]
				return true
	for action in movement_keys:
		if event.is_action(action):
			movement_keys[action] = event.get_action_strength(action)
			return true
	return _action(event)

func _on_hud(point: Vector2) -> bool:
	return point.y < hud_top.size.y or point.y >= interaction_label.position.y or extraction_button.get_global_rect().has_point(point) or pause_button.get_global_rect().has_point(point)

func _target_point(enemy:=false)->Vector2:
	if not App.using_pad:
		return mouse_position
	if enemy:
		var best:=0.75
		var p:=mouse_position
		for e in battle.run.enemies:
			var score:=aim_direction.dot(player_position.direction_to(e.position))
			if squad.eligible(e) and score>best:
				p=e.position
				best=score
		return p
	var skill:Dictionary=squad.skill_data(battle.lead)
	return player_position+aim_direction*float(skill.get("range",0))*float(settings.pixels_per_meter)*clampf(stick_aim.length(),0.25,0.99)

func _action(event: InputEvent) -> bool:
	battle.refresh()
	squad.refresh()
	var a:Dictionary=battle.lead
	if event.is_action_pressed("cancel_aim") or event.is_action_pressed("pause"):
		if App.exploration_service.command("cancel").ok:
			_release_trigger()
			result_label.text="已取消"
			return true
		return false
	if event.is_action_pressed("switch_companion_previous") or event.is_action_pressed("switch_companion_next"):
		_release_trigger()
		App.exploration_service.cancel_unlock()
		if App.exploration_service.command("switch",{"direction":-1 if event.is_action_pressed("switch_companion_previous") else 1}).ok:
			battle.refresh()
			squad.refresh()
			player_position=battle.lead.position
			flash_time=0
			result_label.text="主控 · "+battle.lead.label
		return true
	if event.is_action_pressed("use_skill"):
		_release_trigger()
		result_label.text=App.exploration_service.command("skill",{"point":mouse_position}).message
		return true
	if event.is_action_pressed("reload"):
		result_label.text=App.exploration_service.command("reload").message
		return true
	if event.is_action_pressed("medicine"):
		result_label.text=App.exploration_service.command("medicine").message
		return true
	if event.is_action_released("medicine") and a.job=="medicine":
		App.exploration_service.command("release_medicine")
		return true
	if event.is_action_pressed("cycle_target"):
		App.exploration_service.command("cycle")
		return true
	if event.is_action_released("fire"):
		_release_trigger()
	elif event.is_action_pressed("fire"):
		if App.using_pad:
			_aim_pad()
		if squad.preview:
			result_label.text=App.exploration_service.command("skill",{"point":_target_point(a.id=="scout_ren"),"confirm":true}).message
			return true
		trigger_held = a.gun.fire_mode=="auto"
		_try_fire()
	elif event.is_action_released("interact"):
		App.exploration_service.command("release_interact")
		if not App.exploration_service.unlocking.is_empty():
			result_label.text = "开锁中断"
		App.exploration_service.cancel_unlock()
	elif event.is_action_pressed("interact"):
		_try_interact()
	elif event.is_action_pressed("extract"):
		_try_extract()
	else:
		return false
	return true

func _analog(event: InputEventJoypadMotion, suspended: bool) -> bool:
	var axis := event.axis
	var trigger := axis in [JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT]
	var threshold: float = App.controls.config.limits.trigger_threshold if trigger else App.controls.values.deadzone / 100.0
	var engaged := absf(event.axis_value) > threshold
	if suspended:
		if engaged:
			await_neutral[axis] = true
		else:
			await_neutral.erase(axis)
		return false
	if await_neutral.has(axis):
		if not engaged:
			await_neutral.erase(axis)
		return true
	if not App.exploration_service.is_active():
		return false
	var held := held_axes.has(axis)
	if engaged:
		held_axes[axis] = true
	else:
		held_axes.erase(axis)
	if axis == JOY_AXIS_TRIGGER_LEFT:
		modifier = engaged
	elif axis == JOY_AXIS_TRIGGER_RIGHT:
		if held != engaged:
			for action in ["fire", "interact", "extract","reload","medicine","cycle_target"]:
				if App.controls.values.bindings[action][1] == "JOY_AXIS_TRIGGER_RIGHT":
					var edge := InputEventAction.new()
					edge.action = action
					edge.pressed = engaged
					_action(edge)
					break
	elif axis == JOY_AXIS_RIGHT_X or axis == JOY_AXIS_RIGHT_Y:
		stick_aim[0 if axis == JOY_AXIS_RIGHT_X else 1] = event.axis_value if engaged else 0.0
		if not stick_aim.is_zero_approx():
			aim_direction = stick_aim.normalized()
			_aim_pad()
	else:
		for action in movement_keys:
			var binding: Array = App.ControlSettings.AXES[App.controls.values.bindings[action][1]]
			if axis == binding[0]:
				stick_movement[action] = maxf(0.0, (event.axis_value * binding[1] - threshold) / (1.0 - threshold))
	return true

func _aim_pad() -> void:
	var reach := float(App.exploration_service.current_weapon().range_meters) * float(settings.pixels_per_meter)
	mouse_position = player_position + aim_direction * reach

func _layout_hud() -> void:
	var area := get_viewport_rect().size
	var field := Vector2(map_config.width, map_config.height)
	# Fit world coordinates between HUD bands without changing game distances.
	var top := 68.0
	var bottom := area.y - 74.0
	var factor := minf(area.x / field.x, (bottom - top) / field.y)
	scale = Vector2.ONE * factor
	position = Vector2((area.x - field.x * factor) * 0.5, top + (bottom - top - field.y * factor) * 0.5)
	status_label.size=Vector2(area.x-235,30)
	hud_top.size = Vector2(area.x, top)
	extraction_button.position = Vector2(area.x - 110, 14)
	pause_button.position = Vector2(area.x - 210, 14)
	interaction_label.position = Vector2(16, bottom + 3)
	result_label.position = Vector2(16, area.y - 32)
	for label in [interaction_label, result_label]:
		label.size = Vector2(area.x - 32, 29)
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	objective_label.size.x = area.x - 240
	objective_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if intel:
		intel.size = Vector2(area.x - 530, 30)
		intel.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	if not App.using_pad:
		mouse_position = get_local_mouse_position()

func _build_ui() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)
	hud_top = ColorRect.new()
	hud_top.color = Color(0.03, 0.04, 0.045, 0.92)
	canvas.add_child(hud_top)
	status_label = Label.new()
	status_label.position = Vector2(20, 4)
	status_label.text = "旧货场  /  探索中"
	status_label.add_theme_font_size_override("font_size", 16)
	status_label.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	canvas.add_child(status_label)
	objective_label = Label.new()
	objective_label.position = Vector2(20, 38)
	objective_label.text = App.data_registry.label("objective")
	canvas.add_child(objective_label)
	if not scout_hint.is_empty():
		intel = Label.new()
		intel.position = Vector2(20, 4)
		intel.visible=false
		intel.text = scout_hint
		intel.modulate = Color("87e2ca")
		canvas.add_child(intel)
	interaction_label = Label.new()
	interaction_label.add_theme_font_size_override("font_size", 16)
	canvas.add_child(interaction_label)
	result_label = Label.new()
	result_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	canvas.add_child(result_label)
	extraction_button = Button.new()
	extraction_button.text = "撤离"
	extraction_button.focus_mode = Control.FOCUS_NONE
	extraction_button.size = Vector2(90, 38)
	extraction_button.pressed.connect(_try_extract)
	canvas.add_child(extraction_button)
	pause_button = Button.new()
	pause_button.text = "暂停"
	pause_button.focus_mode = Control.FOCUS_NONE
	pause_button.size = Vector2(90, 38)
	pause_button.pressed.connect($Pause.open_pause)
	canvas.add_child(pause_button)

func _draw() -> void:
	if view == null or not App.exploration_service.is_active():
		return
	battle.refresh()
	squad.refresh()
	view.boxes()
	var aim := flash_direction if flash_time > 0 else player_position.direction_to(mouse_position)
	view.actors(aim,App.exploration_service.progress,App.controls.values.reduce_flash)
	view.squad_overlay(squad,App.controls.values.reduce_flash)
	if squad.preview:
		var skill:Dictionary=squad.skill_data(battle.lead)
		var point:=_target_point(skill.target=="enemy")
		draw_arc(player_position,skill.range*settings.pixels_per_meter,0,TAU,64,View.GOLD,1.5)
		draw_arc(point,skill.get("radius",1)*settings.pixels_per_meter,0,TAU,48,View.MINT,2)
	_draw_shots()
	view.warnings()
	App.exploration_service.command("presented")

func _try_fire() -> void:
	var result: Dictionary = App.exploration_service.fire(player_position, mouse_position)
	battle.refresh()
	squad.refresh()
	if result.ok:
		flash_time = 0.065
		flash_direction = player_position.direction_to(mouse_position)
		App.sounds.play("shot")
		result_label.text = ""
	elif result.has("error"):
		result_label.text = result.error
		_release_trigger()

func _update_shots(delta: float, hits: Array) -> void:
	flash_time = maxf(0.0, flash_time - delta)
	for impact in impacts:
		impact.life -= delta
	while not impacts.is_empty() and impacts.front().life <= 0.0:
		impacts.pop_front()
	for hit in hits:
		if not hit.enemy_type.is_empty() and not battle.sees(hit.position):
			continue
		hit.life = IMPACT_LIFETIME
		impacts.append(hit)
		App.sounds.play("hit")
		if hit.enemy_type.is_empty():
			result_label.text = "受伤  −%d" % hit.damage
		elif hit.defeated:
			result_label.text = App.data_registry.label("kill") % App.data_registry.get_row("enemies", hit.enemy_type).display_name
		else:
			result_label.text = App.data_registry.label("hit") % hit.damage
	var pointer := get_global_transform_with_canvas() * mouse_position
	if trigger_held and (App.using_pad or not _on_hud(pointer)):
		_try_fire()

func _draw_shots() -> void:
	var run: Dictionary = App.exploration_service.get_exploration_state().duplicate(true)
	if run.is_empty():
		return
	var direction := player_position.direction_to(mouse_position)
	var weapon: Dictionary = App.exploration_service.current_weapon()
	var reach := float(weapon.range_meters) * float(settings.pixels_per_meter)
	var aimed_distance := player_position.distance_to(mouse_position)
	var guide := player_position + direction * minf(battle.sight_radius,minf(reach, aimed_distance))
	for angle in battle.rules.spread.get(weapon.id,[]):
		var end:=player_position+direction.rotated(deg_to_rad(angle))*reach
		var fraction:float=battle.space.obstruction(player_position,end,settings.projectile_radius_px)
		draw_dashed_line(player_position,player_position.lerp(end,minf(1,fraction)),Color("ffdb8566"),1,5)
	var blocked: float = battle.space.obstruction(player_position,guide,settings.projectile_radius_px)
	if blocked <= 1.0:
		guide = player_position.lerp(guide,blocked)
		draw_circle(guide,3,Color("ff8855"))
	elif aimed_distance > reach and reach <= battle.sight_radius:
		var edge := direction.orthogonal() * 6.0
		draw_line(guide - edge, guide + edge, Color("ffb352"), 2.0)
		if trigger_held:
			draw_string(ThemeDB.fallback_font, player_position + Vector2(-75, -27), App.data_registry.label("out_of_range"), HORIZONTAL_ALIGNMENT_CENTER, 150, 14, Color("ffda91"))
	if player_position.distance_to(guide) > 24.0:
		draw_dashed_line(player_position + direction * 24.0, guide, Color("f5df9555"), 1.5, 6.0)
	if flash_time > 0.0 and not App.controls.values.reduce_flash:
		var muzzle := view.muzzle
		draw_circle(muzzle, 12.0, Color("ffa52788"))
		draw_circle(muzzle, 6.0, Color("fff7c4"))
	for bullet in run.projectiles:
		if bullet.pounce or not battle.sees(bullet.position):
			continue
		var tip: Vector2 = bullet.position
		var tail: Vector2 = tip - bullet.direction * 19.0
		var radius := float(settings.projectile_radius_px)
		var hostile: bool = battle.actors[bullet.source].kind == "enemy"
		draw_line(tail, tip, Color("ff4837") if hostile else Color("ff8c24aa"), radius * 2.4, true)
		draw_line(tail.lerp(tip, 0.4), tip, Color("ffed79"), radius, true)
		draw_circle(tip, radius, Color.WHITE)
	for impact in impacts:
		var center: Vector2 = impact.position
		if not battle.sees(center):
			continue
		var fade := float(impact.life) / IMPACT_LIFETIME
		for i in 6:
			var ray := Vector2.RIGHT.rotated(i * TAU / 6)
			draw_line(center + ray * (16.0 - fade * 13.0), center + ray * 21.0, Color(1, 0.9, 0.53, fade), 2.5)

func _try_interact() -> void:
	if not App.exploration_service.is_active():
		return
	_loot_feedback(App.exploration_service.interact(player_position))

func _loot_feedback(result: Dictionary) -> void:
	if result.is_empty():
		return
	if result.get("rescue",false):
		result_label.text="持续按住救援"
	elif result.get("pending",false):
		result_label.text = "开锁中，持续按住互动键"
	elif result.ok:
		App.sounds.play("loot")
		result_label.text = App.data_registry.label("found") % App.data_registry.describe_resources(result.rewards)
	else:
		result_label.text = result.error

func _try_extract() -> void:
	if not App.exploration_service.is_active():
		_retry_return()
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
	extraction_button.focus_mode = Control.FOCUS_ALL
	extraction_button.grab_focus()

func _retry_return() -> void:
	if not is_inside_tree():
		return
	var result := App.return_to_train()
	if not result.ok:
		_return_error(result.error, result.get("retry_save", false))

func _update_interaction_hint() -> void:
	battle.refresh()
	squad.refresh()
	var run: Dictionary = App.exploration_service.get_exploration_state().duplicate(true)
	var distance := player_position.distance_to(_vector_from_dict(map_config.extraction))
	var text = App.data_registry
	var next: String = text.label("objective")
	if run.objective_item_obtained:
		next = text.label("return") % (distance / float(settings.pixels_per_meter))
		var gap: int = App.exploration_service.missing_parts()
		if distance <= map_config.extraction.radius:
			next = App.hint("extract")
		elif gap > 0:
			var source: String = App.exploration_service.parts_source()
			next = text.label("no_parts_here") if source.is_empty() else text.label("missing_parts").format({"count": gap, "box": source})
	var risk: String = ["暂无警戒","低风险","中风险","高风险"][battle.risk()]
	if battle.space.safe(player_position):
		risk = "车门保护区 · 禁射"
	objective_label.text = risk + "    /    " + next+"     ·     "+("原地防守" if squad.defend else "跟随")+("  停火" if squad.silent else "  自动射击")+"   %.2f kg"%(squad.weight()/1000.0)
	interaction_label.text = App.controls.hint(App.data_registry.label("controls"),App.using_pad)
	var box: Dictionary = App.exploration_service.nearby_container(player_position).duplicate(true)
	if not box.is_empty():
		var rewards: Dictionary = box.rewards.duplicate()
		if run.objective_item_obtained:
			rewards.erase(map_config.objective_resource_id)
		var weight := 0.0
		var full := false
		for id in rewards:
			weight += float(text.get_row("resources",id).unit_weight)*rewards[id]
			full = full or not App.inventory_service.can_change(id,int(rewards[id]+run.temporary_inventory.get(id,0)))
		var action: String = App.hint("search") % box.display_name
		if box.requires_companion_id != "":
			action = "按住 " + action + "  %.1f 秒" % settings.unlock_seconds
		interaction_label.text = action + "    " + text.describe_resources(rewards) + "  %.2f kg" % weight + ("  仓库不足" if full else "")
		if box.get("display_name", "") == "货架箱 · 旧档缺件补给":
			var shortage := maxi(0, int(box.rewards.get("mechanical_part", 0)) - int(run.temporary_inventory.get("mechanical_part", 0)))
			interaction_label.text += "  旧存档补齐任务缺口 ×%d" % shortage

		if box.requires_companion_id!="" and not squad.unlock:
			interaction_label.text="维修棚上锁 · 需要可行动的麦或林岚装备开锁器"
	var patient:Dictionary=squad.fallen_near(battle.lead,squad.cfg.rescue_m)
	if not patient.is_empty() and squad.selected_id=="":
		interaction_label.text=App.controls.hint("按住 {interact} 救援 ",App.using_pad)+patient.label
	if under_attack:
		interaction_label.text = text.label("danger") + "    /    " + interaction_label.text

func _player_speed() -> float:
	return battle.lead.speed

func _vector_from_dict(value: Dictionary) -> Vector2:
	return Vector2(float(value.get("x", 0)), float(value.get("y", 0)))
