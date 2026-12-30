extends RefCounted

var window: Window
var current_mode := ""
var saved_rect := Rect2i()
var preview_rect := Rect2i()
var previous_mode := ""
var previous_scale := 1.0
var remaining := 0.0
var deadline_ms := 0

func _init(root: Window) -> void:
	window = root
	saved_rect = Rect2i(window.position, window.size)

func apply(values: Dictionary) -> void:
	_set_mode(values.mode)
	window.content_scale_factor = values.ui_scale / 100.0

func _set_mode(mode: String) -> void:
	if mode == current_mode:
		return
	var last := current_mode
	current_mode = mode
	# Headless verification exercises preview and rollback without desktop changes.
	if DisplayServer.get_name() == "headless":
		return
	if last == "windowed" and window.mode == Window.MODE_WINDOWED:
		saved_rect = Rect2i(window.position, window.size)
	if mode == "fullscreen":
		window.borderless = false
		window.mode = Window.MODE_EXCLUSIVE_FULLSCREEN
		return
	if last.is_empty() and mode == "windowed":
		return
	window.mode = Window.MODE_WINDOWED
	window.borderless = mode == "borderless"
	if window.borderless:
		var screen := window.current_screen
		window.position = DisplayServer.screen_get_position(screen)
		window.size = DisplayServer.screen_get_size(screen)
	else:
		window.size = saved_rect.size
		window.position = saved_rect.position

func begin(values: Dictionary, seconds: float) -> void:
	if remaining > 0:
		return
	preview_rect = Rect2i(window.position, window.size)
	previous_mode = current_mode
	previous_scale = window.content_scale_factor
	remaining = seconds
	deadline_ms = Time.get_ticks_msec() + roundi(seconds * 1000)
	apply(values)

func advance(now_ms: int) -> bool:
	if remaining <= 0:
		return false
	if now_ms >= deadline_ms:
		restore()
		return true
	remaining = (deadline_ms - now_ms) / 1000.0
	return false

func restore() -> void:
	if remaining <= 0:
		return
	remaining = 0.0
	_set_mode(previous_mode)
	window.content_scale_factor = previous_scale
	if previous_mode == "windowed" and DisplayServer.get_name() != "headless":
		window.size = preview_rect.size
		window.position = preview_rect.position

func keep() -> void:
	remaining = 0.0
