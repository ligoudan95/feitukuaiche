extends Control

signal selected(id: String)
signal option_chosen(id: String, travel_id: String)

const Panels = preload("res://scripts/train_panels.gd")
# Normalized positions for the three stops on the demo line.
const STOPS := {"ash_station": Vector2(0.17, 0.61), "old_yard": Vector2(0.5, 0.32), "red_relay": Vector2(0.83, 0.58)}
var active := ""
var current := ""
var pending := ""
var incident := ""
var links: Dictionary
var stops: Dictionary = {}
var cards: GridContainer

func _ready() -> void:
	clip_contents = true
	resized.connect(queue_redraw)
	for id in STOPS:
		var button := Panels.button(self, "", selected.emit.bind(id))
		button.name = id
		button.set_anchors_preset(Control.PRESET_TOP_LEFT)
		button.anchor_left = STOPS[id].x
		button.anchor_top = STOPS[id].y
		button.anchor_right = button.anchor_left
		button.anchor_bottom = button.anchor_top
		button.offset_left = -78
		button.offset_right = 78
		button.offset_top = 17
		button.offset_bottom = 83
		stops[id] = button
	cards = GridContainer.new()
	cards.columns = 2
	cards.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 18)
	cards.offset_top = 74
	cards.add_theme_constant_override("h_separation", 12)
	cards.add_theme_constant_override("v_separation", 12)
	add_child(cards)

func show_map(destination: String, location: String, unlocked: Array, routes: Dictionary) -> void:
	active = destination
	current = location
	links = routes
	pending = ""
	cards.hide()
	Panels.clear(cards)
	for id in stops:
		var button: Button = stops[id]
		var marker := "可选线路" if id in unlocked else "未开放"
		if id == current:
			marker = "列车停靠"
		elif id in unlocked:
			var quote: Dictionary = App.travel_service.preview_route(id)
			if not quote.ok:
				marker = "无直达线路"
			elif not quote.blocked_reason.is_empty():
				marker = "条件不足"
		button.text = App.data_registry.get_row("maps", id).display_name + "\n" + marker
		button.add_theme_color_override("font_color", Panels.GOLD if active == id else Panels.PAPER)
		button.show()
	queue_redraw()

func show_event(travel: Dictionary, title: String, options: Array) -> void:
	pending = travel.travel_id
	incident = title
	for button in stops.values():
		button.hide()
	Panels.clear(cards)
	cards.show()
	for item in options:
		var button := Panels.button(cards, "", option_chosen.emit.bind(item.id, pending))
		button.name = item.id
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.size_flags_vertical = Control.SIZE_EXPAND_FILL
		button.disabled = not item.blocked_reason.is_empty()
		button.text = "%s    /    %d 秒\n%s" % [item.display_name, item.time_seconds, impact(item)]
		if button.disabled:
			button.text += "\n" + item.blocked_reason
			button.add_theme_color_override("font_disabled_color", Color("f1b798"))
		elif not item.member.is_empty():
			button.text += "\n%s已出战" % item.member
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	queue_redraw()

static func impact(option: Dictionary) -> String:
	var parts: Array[String] = []
	for id in option.costs:
		if option.costs[id] > 0:
			parts.append("%s −%d" % [App.data_registry.get_row("resources", id).display_name, option.costs[id]])
	if option.damage_rate > 0:
		parts.append("各车厢车况 −%.0f%%" % (option.damage_rate * 100))
	if option.extra_fuel > 0:
		parts.append("额外燃料 −%d" % option.extra_fuel)
	return "  ".join(parts) if not parts.is_empty() else "无额外消耗"

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("15282d"))
	for x in range(0, int(size.x), 32):
		draw_line(Vector2(x, 0), Vector2(x, size.y), Color("294044"))
	for y in range(0, int(size.y), 32):
		draw_line(Vector2(0, y), Vector2(size.x, y), Color("294044"))
	var heading := "铁路网    /    选择站点查看线路" if pending.is_empty() else incident + "    /    选择一项处理，立即执行"
	draw_string(get_theme_default_font(), Vector2(22, 39), heading, HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Panels.GOLD)
	if not pending.is_empty():
		return
	for link in links.values():
		if not STOPS.has(link.from_node) or not STOPS.has(link.to_node):
			continue
		var a: Vector2 = size * STOPS[link.from_node]
		var b: Vector2 = size * STOPS[link.to_node]
		var forward := a.direction_to(b)
		var cross := forward.orthogonal()
		var color := Panels.GOLD if link.from_node == current and link.to_node == active else Color("719395")
		for i in range(0, int(a.distance_to(b)), 12):
			var center := a + forward * i
			draw_line(center - cross * 8, center + cross * 8, color.darkened(0.22), 4, true)
		for sign_value in [-1, 1]:
			var shift: Vector2 = cross * 4 * sign_value
			draw_line(a + shift, b + shift, color, 2, true)
		var middle := (a + b) / 2
		draw_colored_polygon(PackedVector2Array([middle + forward * 14, middle - forward * 7 + cross * 12, middle - forward * 7 - cross * 12]), color)
	for id in STOPS:
		var center: Vector2 = STOPS[id] * size
		var tint := Panels.MINT if current == id else Panels.GOLD if active == id else Color("b9caca")
		draw_circle(center, 15, tint)
		draw_circle(center, 10, Color("16232a"))
		if current == id or active == id:
			draw_circle(center, 6, tint)
	if not current.is_empty():
		var marker: Vector2 = STOPS[current] * size
		draw_string(get_theme_default_font(), marker - Vector2(50, 25), "当前位置", HORIZONTAL_ALIGNMENT_CENTER, 100, 16, Panels.MINT)
