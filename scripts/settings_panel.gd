extends PanelContainer

signal closed
const Settings = preload("res://scripts/core/control_settings.gd")
const Panels = preload("res://scripts/train_panels.gd")
var draft: Dictionary
var info: Label
var fields: VBoxContainer
var capture := ""
var device := 0
var conflict := ""
var buttons: Dictionary = {}
var footer: HBoxContainer
var scroll: ScrollContainer
var mode_button: OptionButton

func _ready() -> void:
	draft = App.controls.values.duplicate(true)
	add_theme_stylebox_override("panel", Panels.box(Color("14252d"), 18))
	get_viewport().size_changed.connect(_fit)
	_fit()
	var layout := Panels.column(self)
	Panels.label(layout, "设置  /  显示、声音与操作", 23, Panels.GOLD)
	info = Panels.label(layout, "", 15, Panels.MINT)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.custom_minimum_size.y = 44
	scroll = ScrollContainer.new()
	scroll.follow_focus = true
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(scroll)
	fields = Panels.column(scroll)
	footer = Panels.row(layout)
	_build_fields()
	_regular_footer()
	if not App.controls.notice.is_empty():
		info.text = App.controls.notice

func _build_fields() -> void:
	Panels.clear(fields)
	buttons.clear()
	var display_row := Panels.row(fields)
	Panels.label(display_row, "显示模式").custom_minimum_size.x = 115
	mode_button = OptionButton.new()
	mode_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for mode in Settings.MODES:
		mode_button.add_item(Settings.MODES[mode])
	mode_button.select(Settings.MODES.keys().find(draft.mode))
	mode_button.item_selected.connect(func(index: int): draft.mode = Settings.MODES.keys()[index])
	display_row.add_child(mode_button)
	var headings := {"ui_scale": "界面缩放", "subtitle_size": "对白字号", "master": "总音量", "interaction": "交互音量", "warning": "警报音量", "deadzone": "摇杆死区"}
	var limits: Dictionary = App.controls.config.limits
	for key in headings:
		var row := Panels.row(fields)
		Panels.label(row, headings[key]).custom_minimum_size.x = 115
		var slider := HSlider.new()
		slider.name = key
		slider.max_value = limits.max_deadzone if key == "deadzone" else 100
		if key in ["ui_scale", "subtitle_size"]:
			var suffix := "scale" if key == "ui_scale" else "subtitle"
			slider.max_value = limits["max_" + suffix]
			slider.min_value = limits["min_" + suffix]
		slider.value = draft[key]
		slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slider.custom_minimum_size.y = 30
		row.add_child(slider)
		var amount := Panels.label(row, "%d%%" % slider.value, 16, Panels.MINT)
		if key == "subtitle_size":
			amount.text = "%d px" % slider.value
		amount.custom_minimum_size.x = 56
		slider.value_changed.connect(_set_value.bind(key, amount))
	var flash := CheckButton.new()
	flash.text = "减弱枪口闪光"
	flash.button_pressed = draft.reduce_flash
	flash.toggled.connect(func(on: bool): draft.reduce_flash = on)
	fields.add_child(flash)
	fields.add_child(HSeparator.new())
	Panels.label(fields, "战斗按键     /     键鼠与手柄", 17, Panels.GOLD)
	for action in Settings.NAMES:
		var row := Panels.row(fields)
		Panels.label(row, Settings.NAMES[action]).custom_minimum_size.x = 115
		for slot in 2:
			if slot == 1 and action.begins_with("move_"):
				var stick := Panels.label(row, "左摇杆", 16, Panels.MINT)
				stick.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
				stick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				continue
			var key := "%s_%d" % [action, slot]
			var button := Panels.button(row, Settings.caption(draft.bindings[action][slot]), _listen.bind(action, slot))
			button.name = key
			button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			buttons[key] = button
	Panels.label(fields, "菜单确认  Enter / A     返回  Esc / B     暂停  Esc / Start", 15, Panels.MINT)
	var commands: Array[String] = []
	for id in Settings.ORDERS:
		var pair: Array = App.controls.config.commands[id]
		commands.append("%s · %s / LT+%s" % [Settings.ORDERS[id], pair[0], Settings.caption(pair[1])])
	var orders := Panels.label(fields, "    ".join(commands), 14)
	orders.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	fields.get_child(0).get_child(1).grab_focus()

func _set_value(value: float, key: String, amount: Label) -> void:
	draft[key] = int(value)
	amount.text = ("%d px" if key == "subtitle_size" else "%d%%") % value

func _regular_footer() -> void:
	Panels.clear(footer)
	info.text = "选择要更改的按键。修改后选择「应用并保存」，取消会放弃未应用的更改。"
	for item in [["恢复默认", _defaults], ["取消更改", closed.emit], ["应用并保存", _apply]]:
		Panels.button(footer, item[0], item[1]).size_flags_horizontal = Control.SIZE_EXPAND_FILL

func _defaults() -> void:
	draft = App.controls.defaults()
	_build_fields()
	scroll.scroll_vertical = 0
	info.text = "已载入默认值，应用后生效。"

func _apply() -> void:
	if draft.mode != App.controls.values.mode or draft.ui_scale != App.controls.values.ui_scale:
		App.display.begin(draft, App.controls.config.limits.confirm_seconds)
		scroll.hide()
		Panels.clear(footer)
		Panels.button(footer, "恢复原显示", _restore).grab_focus()
		Panels.button(footer, "保留显示并保存", _save)
		_countdown()
		return
	_save()

func _fit() -> void:
	custom_minimum_size = Vector2(620, minf(554, get_viewport().get_visible_rect().size.y - 32))

func _exit_tree() -> void:
	App.display.restore()

func _process(_delta: float) -> void:
	if App.display.remaining <= 0:
		return
	if App.display.advance(Time.get_ticks_msec()):
		_restore()
	else:
		_countdown()

func _countdown() -> void:
	info.text = "保留新的显示设置？%d 秒后自动恢复。" % ceili(App.display.remaining)

func _restore() -> void:
	App.display.restore()
	draft.mode = App.controls.values.mode
	draft.ui_scale = App.controls.values.ui_scale
	scroll.show()
	_build_fields()
	_regular_footer()
	info.text = "已恢复原显示设置。"

func _save() -> void:
	if App.display.advance(Time.get_ticks_msec()):
		_restore()
		return
	App.display.keep()
	var ok := App.controls.save_local(draft)
	App.apply_controls()
	if ok:
		closed.emit()
	else:
		scroll.show()
		_regular_footer()
		info.text = App.controls.notice

func _listen(action: String, slot: int) -> void:
	capture = action
	device = slot
	info.text = "请按下新的%s按键来绑定「%s」。按 Esc 或手柄 B 取消。" % ["键鼠" if slot == 0 else "手柄", Settings.NAMES[action]]
	buttons["%s_%d" % [action, slot]].text = "等待输入…"
	Panels.clear(footer)
	Panels.button(footer, "取消绑定", _cancel_binding)

func _cancel_binding() -> void:
	var origin := "%s_%d" % [capture, device]
	capture = ""
	conflict = ""
	for action in Settings.NAMES:
		for slot in 2:
			var id := "%s_%d" % [action, slot]
			if buttons.has(id):
				buttons[id].text = Settings.caption(draft.bindings[action][slot])
	_regular_footer()
	buttons[origin].grab_focus()

func _swap() -> void:
	App.controls.rebind(draft, capture, device, conflict, true)
	_cancel_binding()

func handle_input(event: InputEvent) -> bool:
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("pause"):
		if App.display.remaining > 0:
			_restore()
		elif capture.is_empty():
			closed.emit()
		else:
			_cancel_binding()
		return true
	if capture.is_empty():
		return false
	if event is InputEventMouse and footer.get_global_rect().has_point(event.position):
		return false
	if not conflict.is_empty():
		if event.is_action_pressed("ui_left") or event.is_action_pressed("ui_right"):
			footer.get_child(0 if event.is_action_pressed("ui_left") else 1).grab_focus()
		return not event.is_action("ui_accept")
	if event.is_echo() or event is InputEventMouseMotion:
		return true
	var token := Settings.token_for(event)
	if event is InputEventJoypadMotion:
		if event.axis != JOY_AXIS_TRIGGER_RIGHT or event.axis_value < App.controls.config.limits.trigger_threshold:
			return true
		token = "JOY_AXIS_TRIGGER_RIGHT"
	elif not event.is_pressed():
		return true
	var result := App.controls.rebind(draft, capture, device, token)
	if result.ok:
		_cancel_binding()
	elif result.has("conflict"):
		conflict = token
		info.text = "%s 已绑定「%s」。要与「%s」交换吗？" % [Settings.caption(token), Settings.NAMES[result.conflict], Settings.NAMES[capture]]
		Panels.clear(footer)
		Panels.button(footer, "取消交换", _cancel_binding).grab_focus()
		Panels.button(footer, "交换按键", _swap)
	else:
		info.text = result.error + "  按 Esc 或手柄 B 取消。"
	return true
