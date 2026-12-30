extends CanvasLayer

@export var is_title := false
var panel: VBoxContainer
var previous_focus: Control
var confirming := false
var back_requested: Callable
var preferences: Control
var settings_host: CenterContainer
var battle_input: Callable
signal paused

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 20
	get_tree().auto_accept_quit = is_title
	var backdrop := ColorRect.new()
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color.TRANSPARENT if is_title else Color("081216eb")
	add_child(backdrop)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if is_title:
		center.anchor_right = 0.47
	backdrop.add_child(center)
	panel = VBoxContainer.new()
	panel.custom_minimum_size.x = 370
	panel.add_theme_constant_override("separation", 13)
	center.add_child(panel)
	settings_host = CenterContainer.new()
	settings_host.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	settings_host.hide()
	backdrop.add_child(settings_host)
	if is_title:
		_title_page()
	else:
		hide()
		get_window().focus_exited.connect(open_pause)
		get_window().close_requested.connect(_request_quit)

func _page(heading: String, message: String, warning := false) -> void:
	for old in panel.get_children():
		panel.remove_child(old)
		old.queue_free()
	var title := Label.new()
	title.text = heading
	title.add_theme_font_size_override("font_size", 46 if is_title and not confirming else 32)
	title.modulate = Color("ffe8c5")
	panel.add_child(title)
	var note := Label.new()
	note.text = message
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size.y = 59
	note.modulate = Color("ffbb82") if warning else Color("a5d7d0")
	panel.add_child(note)

func _button(caption: String, callback: Callable, primary := false, disabled := false) -> void:
	var button := Button.new()
	button.text = caption
	button.disabled = disabled
	button.custom_minimum_size.y = 46
	button.add_theme_font_size_override("font_size", 18)
	for state in ["normal", "hover", "pressed", "disabled"]:
		var style := StyleBoxFlat.new()
		style.bg_color = Color("f4bd71") if primary else Color("20333b")
		if state == "hover":
			style.bg_color = style.bg_color.lightened(0.17)
		elif state == "pressed" or state == "disabled":
			style.bg_color = style.bg_color.darkened(0.24)
		style.set_corner_radius_all(4)
		button.add_theme_stylebox_override(state, style)
	if primary:
		for state in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
			button.add_theme_color_override(state, Color("14232a"))
	button.pressed.connect(callback)
	panel.add_child(button)
	if primary:
		button.grab_focus()

func _title_page(error := "") -> void:
	confirming = false
	if not App.startup_error.is_empty():
		_page("配置加载失败", App.startup_error, true)
		_button("退出游戏", get_tree().quit, true)
		return
	var save := App.title_status()
	var caption := "继续游戏"
	var message := "从灰烬站出发，沿铁路前往红沙中继站。"
	if save.available:
		message = "%s    /    燃料 %d" % [save.location, save.fuel]
		if save.damaged:
			caption = "从%s恢复" % save.recovery
			message += "\n正式存档不可用。恢复后请检查进度并手动保存。"
	elif save.damaged:
		message = "存档损坏或版本不兼容，未找到可用备份。原文件已保留。"
	if not App.controls.notice.is_empty():
		message += "\n" + App.controls.notice
	_page("废土驾驶列车", message if error.is_empty() else error, not error.is_empty() or save.damaged)
	_button(caption, _start.bind(false), save.available, not save.available)
	_button("新游戏", _start.bind(true), not save.available)
	_button("设置", _open_settings)
	_button("退出游戏", get_tree().quit)

func _open_settings() -> void:
	panel.hide()
	settings_host.show()
	preferences = preload("res://scripts/settings_panel.gd").new()
	preferences.closed.connect(_close_settings)
	settings_host.add_child(preferences)

func _close_settings() -> void:
	settings_host.hide()
	preferences.queue_free()
	preferences = null
	panel.show()
	if is_title:
		_title_page()
	else:
		_pause_page()
	for child in panel.get_children():
		if child is Button and child.text == "设置":
			child.grab_focus()

func _start(new_game: bool, overwrite := false) -> void:
	var result := App.start_game(new_game, overwrite)
	if result.get("confirm", false):
		confirming = true
		_page("重新出发？", "新游戏将替换当前存档，进度会回到灰烬站。", true)
		_button("取消", _title_page, true)
		_button("确认覆盖并开始", _start.bind(true, true))
	elif not result.ok:
		_title_page(result.error)

func open_pause() -> void:
	if visible or not is_inside_tree():
		return
	previous_focus = get_viewport().gui_get_focus_owner()
	paused.emit()
	get_tree().paused = true
	show()
	_pause_page()

func _pause_page(error := "") -> void:
	confirming = false
	var message := "进度已保存，可从标题继续。"
	if App.in_debug():
		message = "调试进度不会写入存档。"
	elif App.exploration_service.is_active():
		message = "战斗已暂停。撤离后才能保存本次收获。"
	elif App.unsaved:
		message = "进度尚未保存。恢复后请重试保存，退出会丢失未保存的进度。"
	_page("已暂停", message if error.is_empty() else error, App.unsaved or not error.is_empty())
	_button("恢复游戏", _resume, true)
	_button("设置", _open_settings)
	_button("返回标题", _leave.bind(false))
	_button("退出游戏", _leave.bind(true))

func _resume() -> void:
	hide()
	get_tree().paused = false
	if is_instance_valid(previous_focus) and previous_focus.is_visible_in_tree():
		previous_focus.grab_focus()

func _request_quit() -> void:
	if preferences:
		_close_settings()
	open_pause()
	_leave(true)

func _leave(quit: bool, confirmed := false) -> void:
	if not confirmed and (App.exploration_service.is_active() or App.unsaved or App.in_debug()):
		confirming = true
		var warning := "未保存的进度将丢失。取消后可回到列车手动保存。"
		if App.in_debug():
			warning = "将放弃本次调试的全部改动。"
		elif App.exploration_service.is_active():
			warning = "本次探索尚未结算，离开将丢失本次收获。继续游戏会回到下车前的整备存档。"
		_page("退出游戏？" if quit else "返回标题？", warning, true)
		_button("取消", _pause_page, true)
		_button("确认退出" if quit else "确认返回标题", _leave.bind(quit, true))
	elif quit:
		get_tree().quit()
	else:
		var result := App.return_to_title()
		if not result.ok:
			_pause_page(result.error)

func _input(event: InputEvent) -> void:
	App.observe_device(event)
	var viewport := get_viewport()
	if battle_input.is_valid() and battle_input.call(event, visible):
		viewport.set_input_as_handled()
		return
	if preferences:
		if preferences.handle_input(event):
			viewport.set_input_as_handled()
		return
	if not (event.is_action_pressed("ui_cancel") or (InputMap.has_action("pause") and event.is_action_pressed("pause"))):
		return
	get_viewport().set_input_as_handled()
	if is_title:
		if confirming:
			_title_page()
	elif not visible:
		if event.is_action_pressed("ui_cancel") or event is InputEventKey:
			if back_requested.is_valid() and back_requested.call():
				return
		open_pause()
	elif confirming:
		_pause_page()
	else:
		_resume()
