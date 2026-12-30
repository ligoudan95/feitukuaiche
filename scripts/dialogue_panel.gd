extends ColorRect

const Panels = preload("res://scripts/train_panels.gd")
signal finished(view: Dictionary, skipped: bool)
var view: Dictionary = {}
var before: Control
var speaker: Label
var subtitle: Label
var skip: Button
var advance: Button

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	color = Color("08151aae")
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var frame := PanelContainer.new()
	frame.custom_minimum_size.x = 612
	frame.add_theme_stylebox_override("panel", Panels.box(Color("192e36"), 24))
	center.add_child(frame)
	var stack := Panels.column(frame)
	speaker = Panels.label(stack, "", 20, Panels.GOLD)
	subtitle = Panels.label(stack, "", 18)
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	subtitle.custom_minimum_size.y = 88
	var row := Panels.row(stack)
	row.alignment = BoxContainer.ALIGNMENT_END
	skip = Panels.button(row, "跳过对白", finish.bind(true))
	advance = Panels.button(row, "读完", finish.bind(false))
	App.device_changed.connect(_refresh_size)
	hide()

func _refresh_size() -> void:
	subtitle.add_theme_font_size_override("font_size", int(App.controls.values.subtitle_size))

func present(record: Dictionary) -> void:
	if record.is_empty() or visible:
		return
	before = get_viewport().gui_get_focus_owner()
	view = record
	speaker.text = view.name + ("  ·  车内无线电" if view.radio else "")
	subtitle.text = view.text
	_refresh_size()
	skip.visible = not view.replay
	advance.text = "返回记录" if view.replay else "读完"
	show()
	advance.grab_focus()

func finish(skipped: bool) -> void:
	if not visible:
		return
	hide()
	if is_instance_valid(before) and before.is_visible_in_tree():
		before.grab_focus()
	var record := view
	view = {}
	finished.emit(record, skipped)

func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		finish(true)
	elif event.is_action_pressed("ui_left") or event.is_action_pressed("ui_right") or event.is_action_pressed("ui_up") or event.is_action_pressed("ui_down") or event.is_action_pressed("ui_focus_next") or event.is_action_pressed("ui_focus_prev"):
		get_viewport().set_input_as_handled()
		if skip.visible and advance.has_focus():
			skip.grab_focus()
		else:
			advance.grab_focus()
