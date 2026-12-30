extends RefCounted

const GOLD := Color("ffca76")
const MINT := Color("91dfcc")
const PAPER := Color("eee8dc")

static func clear(parent: Node) -> void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.queue_free()

static func box(tint: Color, padding: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = tint
	style.set_corner_radius_all(5)
	style.set_content_margin_all(padding)
	return style

static func column(parent: Control) -> VBoxContainer:
	var stack := VBoxContainer.new()
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stack.add_theme_constant_override("separation", 10)
	parent.add_child(stack)
	return stack

static func row(parent: Control) -> HBoxContainer:
	var strip := HBoxContainer.new()
	strip.add_theme_constant_override("separation", 10)
	parent.add_child(strip)
	return strip

static func label(parent: Control, caption: String, pixels := 16, color := PAPER) -> Label:
	var text := Label.new()
	text.text = caption
	text.add_theme_font_size_override("font_size", pixels)
	text.add_theme_color_override("font_color", color)
	parent.add_child(text)
	return text

static func button(parent: Control, caption: String, action: Callable) -> Button:
	var item := Button.new()
	item.text = caption
	item.custom_minimum_size.y = 38
	item.add_theme_stylebox_override("normal", box(Color("263c46"), 9))
	item.add_theme_stylebox_override("hover", box(Color("36565e"), 9))
	item.add_theme_stylebox_override("pressed", box(Color("376e69"), 9))
	item.add_theme_color_override("font_pressed_color", GOLD)
	item.pressed.connect(action)
	parent.add_child(item)
	return item

static func stat(parent: Control, title: String, value: String, tint := MINT) -> void:
	var line := row(parent)
	label(line, title).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label(line, value, 16, tint)
