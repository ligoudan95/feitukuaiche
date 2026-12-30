extends RefCounted

const VERSION := 2
const MODES := {"windowed": "窗口", "borderless": "无边框", "fullscreen": "全屏"}
const NAMES := {"move_up": "向上", "move_left": "向左", "move_down": "向下", "move_right": "向右",
	"fire": "开火", "interact": "互动", "extract": "撤离", "medicine":"用药", "reload":"装填", "cycle_target":"换目标"}
const ORDERS := {"follow": "跟随", "defend": "防守", "focus_fire": "集火", "cease_fire": "停火"}
const BUTTONS := {"JOY_BUTTON_A": JOY_BUTTON_A, "JOY_BUTTON_B": JOY_BUTTON_B,
	"JOY_BUTTON_X": JOY_BUTTON_X, "JOY_BUTTON_Y": JOY_BUTTON_Y,
	"JOY_BUTTON_RB": JOY_BUTTON_RIGHT_SHOULDER, "JOY_BUTTON_LB": JOY_BUTTON_LEFT_SHOULDER,
	"JOY_BUTTON_START": JOY_BUTTON_START, "JOY_BUTTON_DPAD_RIGHT": JOY_BUTTON_DPAD_RIGHT,
	"JOY_BUTTON_DPAD_UP": JOY_BUTTON_DPAD_UP, "JOY_BUTTON_DPAD_DOWN": JOY_BUTTON_DPAD_DOWN,
	"JOY_BUTTON_DPAD_LEFT": JOY_BUTTON_DPAD_LEFT, "JOY_BUTTON_LS": JOY_BUTTON_LEFT_STICK,
	"JOY_BUTTON_RS": JOY_BUTTON_RIGHT_STICK}
const MOUSE := {"MOUSE_BUTTON_LEFT": MOUSE_BUTTON_LEFT, "MOUSE_BUTTON_RIGHT": MOUSE_BUTTON_RIGHT,
	"MOUSE_BUTTON_MIDDLE": MOUSE_BUTTON_MIDDLE, "MOUSE_BUTTON_X1": MOUSE_BUTTON_XBUTTON1, "MOUSE_BUTTON_X2": MOUSE_BUTTON_XBUTTON2}
const AXES := {"JOY_AXIS_LEFT_X_NEGATIVE": [JOY_AXIS_LEFT_X, -1], "JOY_AXIS_LEFT_X_POSITIVE": [JOY_AXIS_LEFT_X, 1],
	"JOY_AXIS_LEFT_Y_NEGATIVE": [JOY_AXIS_LEFT_Y, -1], "JOY_AXIS_LEFT_Y_POSITIVE": [JOY_AXIS_LEFT_Y, 1],
	"JOY_AXIS_TRIGGER_LEFT": [JOY_AXIS_TRIGGER_LEFT, 1], "JOY_AXIS_TRIGGER_RIGHT": [JOY_AXIS_TRIGGER_RIGHT, 1]}
const SPECIAL := {"ESCAPE": KEY_ESCAPE, "SPACE": KEY_SPACE, "TAB": KEY_TAB, "SHIFT": KEY_SHIFT,
	"CTRL": KEY_CTRL, "ALT": KEY_ALT, "UP": KEY_UP, "DOWN": KEY_DOWN, "LEFT": KEY_LEFT, "RIGHT": KEY_RIGHT}
const LABELS := {"MOUSE_BUTTON_LEFT": "左键", "MOUSE_BUTTON_RIGHT": "右键", "MOUSE_BUTTON_MIDDLE": "中键",
	"MOUSE_BUTTON_X1": "侧键 1", "MOUSE_BUTTON_X2": "侧键 2", "MOUSE_POSITION": "鼠标", "JOY_AXIS_RIGHT": "右杆",
	"JOY_AXIS_TRIGGER_RIGHT": "RT", "JOY_AXIS_TRIGGER_LEFT": "LT", "SPACE": "空格", "ESCAPE": "Esc"}
var path: String
var config: Dictionary
var values: Dictionary
var notice := ""

func _init(document: Dictionary, file := "user://settings.json") -> void:
	config = document
	path = file
	values = defaults()

func defaults() -> Dictionary:
	var result: Dictionary = config.defaults.duplicate()
	result.version = VERSION
	result.bindings = config.actions.duplicate(true)
	return result

static func _key(token: String) -> int:
	if SPECIAL.has(token):
		return SPECIAL[token]
	if token.length() == 1 and "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".contains(token):
		return token.unicode_at(0)
	return KEY_NONE

static func caption(token: String) -> String:
	return LABELS.get(token, token.trim_prefix("JOY_BUTTON_").replace("DPAD_", "十字 "))

static func token_for(event: InputEvent) -> String:
	if event is InputEventJoypadButton:
		return BUTTONS.find_key(event.button_index) if event.button_index in BUTTONS.values() else ""
	if event is InputEventMouseButton:
		return MOUSE.find_key(event.button_index) if event.button_index in MOUSE.values() else ""
	if event is InputEventKey:
		var code: int = event.physical_keycode if event.physical_keycode else event.keycode
		if code in SPECIAL.values():
			return SPECIAL.find_key(code)
		var key := OS.get_keycode_string(code as Key).to_upper()
		return key if _key(key) != KEY_NONE else ""
	return ""

static func _allowed(action: String, slot: int, token: String) -> bool:
	if slot == 0:
		return (_key(token) != KEY_NONE and token != "ESCAPE") or MOUSE.has(token)
	return action in NAMES and not action.begins_with("move_") and ((BUTTONS.has(token) and token not in ["JOY_BUTTON_START", "JOY_BUTTON_B"]) or token == "JOY_AXIS_TRIGGER_RIGHT")

func valid(data: Dictionary) -> bool:
	if data.get("version") != VERSION or not data.get("bindings") is Dictionary or not data.get("reduce_flash") is bool:
		return false
	for field in ["master", "interaction", "warning", "deadzone"]:
		var value: Variant = data.get(field)
		var maximum: int = config.limits.max_deadzone if field == "deadzone" else 100
		if not (value is float or value is int) or not is_finite(value) or value < 0 or value > maximum or value != floor(value):
			return false
	if not MODES.has(data.get("mode")):
		return false
	for key in ["ui_scale", "subtitle_size"]:
		var value: Variant = data.get(key)
		var suffix := "scale" if key == "ui_scale" else "subtitle"
		if not (value is int or value is float) or not is_finite(value) or value != floor(value):
			return false
		if value < config.limits["min_" + suffix] or value > config.limits["max_" + suffix]:
			return false
	var bindings: Dictionary = data.bindings
	if bindings.size() != config.actions.size():
		return false
	var seen := {}
	for order in config.commands.values():
		seen[order[0]] = true
	for action in config.actions:
		var pair: Variant = bindings.get(action)
		if not pair is Array or pair.size() != config.actions[action].size():
			return false
		for slot in pair.size():
			var token: Variant = pair[slot]
			if not token is String or seen.has(token):
				return false
			if token != config.actions[action][slot] and (not NAMES.has(action) or not _allowed(action, slot, token)):
				return false
			seen[token] = true
	return true

func rebind(draft: Dictionary, action: String, slot: int, token: String, swap := false) -> Dictionary:
	if not NAMES.has(action) or slot not in [0, 1] or not _allowed(action, slot, token):
		return {"ok": false, "error": "请使用同类设备的可用按键。"}
	var old: String = draft.bindings[action][slot]
	for other in draft.bindings:
		if other == action or token not in draft.bindings[other]:
			continue
		if not NAMES.has(other) or draft.bindings[other].find(token) != slot or not _allowed(other, slot, old):
			return {"ok": false, "error": "此按键已保留，请换一个。"}
		if not swap:
			return {"ok": false, "conflict": other}
		draft.bindings[other][slot] = old
		break
	for order in config.commands.values():
		if order[0] == token:
			return {"ok": false, "error": "此按键已保留给小队指令。"}
	draft.bindings[action][slot] = token
	return {"ok": true}

func load_local() -> void:
	values = defaults()
	notice = ""
	if not FileAccess.file_exists(path):
		return
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) == OK and json.data is Dictionary:
		var loaded: Dictionary = json.data
		if loaded.get("version") == 1:
			for key in ["mode", "ui_scale", "subtitle_size"]:
				loaded[key] = config.defaults[key]
			loaded.version = VERSION
		if loaded.get("bindings") is Dictionary:
			for action in ["medicine","reload","cycle_target","cancel_aim"]:
				if not loaded.bindings.has(action):
					loaded.bindings[action] = config.actions[action].duplicate()
		if valid(loaded):
			values = loaded
			return
	notice = "设置损坏或版本不兼容，已使用默认设置。游戏存档不受影响。"

func save_local(draft: Dictionary) -> bool:
	if not valid(draft):
		notice = "设置无效，请恢复默认后重试。"
		return false
	values = draft.duplicate(true)
	notice = "本次设置已生效，写入失败，请重试保存。"
	var temp := path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return false
	var payload := JSON.stringify(values, "  ")
	file.store_string(payload)
	file.flush()
	var status := file.get_error()
	file.close()
	if status != OK or FileAccess.get_file_as_string(temp) != payload:
		return false
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(temp), ProjectSettings.globalize_path(path)) != OK:
		return false
	notice = ""
	return true

static func binding_event(token: String) -> InputEvent:
	if BUTTONS.has(token):
		var pad := InputEventJoypadButton.new()
		pad.button_index = BUTTONS[token] as JoyButton
		return pad
	if AXES.has(token):
		var axis := InputEventJoypadMotion.new()
		axis.axis = AXES[token][0] as JoyAxis
		axis.axis_value = AXES[token][1]
		return axis
	if MOUSE.has(token):
		var mouse := InputEventMouseButton.new()
		mouse.button_index = MOUSE[token] as MouseButton
		return mouse
	if _key(token) != KEY_NONE:
		var key := InputEventKey.new()
		key.physical_keycode = _key(token) as Key
		return key
	return null

func apply_bindings() -> void:
	# Some platforms omit controller events from the built-in navigation actions.
	var menu := {"ui_accept": JOY_BUTTON_A, "ui_cancel": JOY_BUTTON_B,
		"ui_up": JOY_BUTTON_DPAD_UP, "ui_down": JOY_BUTTON_DPAD_DOWN,
		"ui_left": JOY_BUTTON_DPAD_LEFT, "ui_right": JOY_BUTTON_DPAD_RIGHT}
	for action in menu:
		var pad := InputEventJoypadButton.new()
		pad.button_index = menu[action] as JoyButton
		if not InputMap.action_has_event(action, pad):
			InputMap.action_add_event(action, pad)
	for action in values.bindings:
		if not InputMap.has_action(action):
			InputMap.add_action(action)
		InputMap.action_erase_events(action)
		for token in values.bindings[action]:
			var event := binding_event(token)
			if event:
				InputMap.action_add_event(action, event)
		InputMap.action_set_deadzone(action, config.limits.trigger_threshold if action in ["command_modifier", "interact", "extract", "fire"] else values.deadzone / 100.0)

func hint(text: String, pad: bool) -> String:
	var labels := {}
	var bindings: Dictionary = values.bindings
	for action in ["interact", "extract", "aim", "fire", "reload", "medicine", "cycle_target", "switch_companion_previous", "switch_companion_next", "use_skill", "cancel_aim"]:
		labels[action] = caption(bindings[action][int(pad)])
	labels.move = "左杆" if pad else " / ".join([caption(bindings.move_up[0]), caption(bindings.move_left[0]), caption(bindings.move_down[0]), caption(bindings.move_right[0])])
	return text.format(labels)
