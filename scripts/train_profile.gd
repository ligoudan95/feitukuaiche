extends Control

# All hit areas share the same vehicle coordinates as the replaceable artwork.
signal car_chosen(index: int)
signal slot_chosen(slot: int)
signal background_pressed
signal cab_chosen

const CAB := 640.0
const CAR := 768.0
const TRACK := 348.0
const COUPLER := 288.0
const STEEL := Color("18262b")
const GOLD := Color("ffcb72")
const MINT := Color("92e5ce")
const PAPER := Color("f6e6cd")
var cars: Array[Dictionary] = []
var focused := -1
var last_car := -1
var scroll := 0.0
var zoom := 1.0
var origin := Vector2.ZERO
var hover := -1
var hot_slot := -1
var selected_slot := -1
var down := false
var dragging := false
var start := Vector2.ZERO
var initial_scroll := 0.0
var blocked := false
var slot_names: Dictionary = {}
var track_motion := 0.0
var departure_progress := 1.0

func set_departure_progress(progress: float) -> void:
	departure_progress = progress
	track_motion = size.x * 0.44 * progress
	_layout()

func _ready() -> void:
	clip_contents = true
	resized.connect(_layout)
	mouse_exited.connect(_clear_hover)

func _clear_hover() -> void:
	hover = -1
	hot_slot = -1
	mouse_default_cursor_shape = CURSOR_ARROW
	queue_redraw()

func update_train(summaries: Array[Dictionary], names: Dictionary, in_transit: bool) -> void:
	cars = summaries
	slot_names = names
	blocked = in_transit
	if blocked or focused >= cars.size():
		focused = -1
	_layout()

func focus_car(index: int) -> void:
	cancel_drag()
	focused = index
	if index >= 0:
		last_car = index
	_layout()

func _layout() -> void:
	if size.x < 1 or size.y < 1:
		return
	if focused >= 0:
		zoom = minf(size.x / (CAR + 80), size.y / 440.0)
		origin.x = size.x * 0.5 + (CAB + CAR * (focused + 0.5)) * zoom
	else:
		# The origin is the right edge of the locomotive. The tail extends left.
		var lead := size.x * 0.13 * (1.0 - departure_progress)
		zoom = minf(size.x / 2290.0, size.y / 570.0)
		scroll = clampf(scroll, 0.0, max_scroll())
		origin.x = size.x - 28 + scroll - lead
	origin.y = (size.y - 400 * zoom) * 0.5 + 8
	queue_redraw()

func max_scroll() -> float:
	return maxf(0.0, (CAB + CAR * cars.size() + 470) * zoom + 56 - size.x)

func _car_origin(index: int) -> Vector2:
	return origin - Vector2(CAB + CAR * (index + 1), 0) * zoom

func cab_rect() -> Rect2:
	return Rect2(origin + Vector2(-CAB, 42) * zoom, Vector2(CAB, 300) * zoom)

func car_rect(index: int) -> Rect2:
	return Rect2(_car_origin(index) + Vector2(16, 36) * zoom, Vector2(CAR - 32, 308) * zoom)

func _slot_local(index: int) -> Rect2:
	var width: float = 640.0 / cars[focused].install_slots
	return Rect2(64 + index * width + 6, 100, width - 12, 161)

func slot_rect(index: int) -> Rect2:
	var rect := _slot_local(index)
	return Rect2(_car_origin(focused) + rect.position * zoom, rect.size * zoom)

func _car_at(point: Vector2) -> int:
	for index in cars.size():
		if car_rect(index).has_point(point):
			return index
	return -1

func cancel_drag() -> void:
	down = false
	dragging = false
	_clear_hover()

func _slot_at(point: Vector2) -> int:
	if focused >= 0:
		for slot in cars[focused].install_slots:
			if slot_rect(slot).has_point(point):
				return slot
	return -1

func _gui_input(event: InputEvent) -> void:
	if blocked:
		return
	if event is InputEventMouseMotion:
		if down and start.distance_to(event.position) > 7:
			dragging = true
		if dragging and focused < 0:
			scroll = initial_scroll + event.position.x - start.x
			_layout()
		hover = _car_at(event.position)
		hot_slot = _slot_at(event.position)
		mouse_default_cursor_shape = CURSOR_DRAG if dragging else (CURSOR_POINTING_HAND if hover >= 0 else CURSOR_ARROW)
		queue_redraw()
	if not event is InputEventMouseButton:
		return
	if event.pressed and focused < 0 and event.button_index in [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_UP]:
		scroll += size.x * (0.15 if event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -0.15)
		_layout()
		accept_event()
	elif event.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		if event.pressed:
			down = true
			dragging = false
			start = event.position
			initial_scroll = scroll
		else:
			var click: bool = down and not dragging and start.distance_to(event.position) <= 7
			cancel_drag()
			if click and Rect2(Vector2.ZERO, size).has_point(event.position):
				_pick(event.position)

func _pick(point: Vector2) -> void:
	var index := _car_at(point)
	var slot := _slot_at(point)
	if slot >= 0:
		slot_chosen.emit(slot)
	elif index >= 0 and index != focused:
		car_chosen.emit(index)
	elif focused < 0 and cab_rect().has_point(point):
		cab_chosen.emit()
	else:
		background_pressed.emit()

func _draw() -> void:
	if size.x < 1 or size.y < 1:
		return
	var rail := origin.y + TRACK * zoom
	_landscape(rail)
	# Reflect only the locomotive body. Labels and interior slots stay upright.
	draw_set_transform(origin, 0, Vector2(-zoom, zoom))
	_engine()
	draw_set_transform(origin - Vector2(CAB, 0) * zoom, 0, Vector2.ONE * zoom)
	_caption("车头", CAB - 380, 246, 280, 39, PAPER)
	for index in cars.size():
		draw_set_transform(_car_origin(index), 0, Vector2.ONE * zoom)
		_car(index, cars[index])
	if blocked:
		return
	var empty := origin - Vector2(CAB + CAR * cars.size() + 470, 0) * zoom
	draw_set_transform(empty, 0, Vector2.ONE * zoom)
	for y in [84, 309]:
		draw_dashed_line(Vector2(36, y), Vector2(426, y), PAPER, 4, 20)
	for x in [36, 426]:
		draw_dashed_line(Vector2(x, 84), Vector2(x, 309), PAPER, 4, 20)
	_caption("预留车位", 36, 213, 390, 38, PAPER)
	draw_set_transform(Vector2.ZERO)
	if focused < 0 and max_scroll() > 0:
		var width := size.x * 0.32
		var line := Vector2((size.x - width) * 0.5, size.y - 18)
		draw_rect(Rect2(line, Vector2(width, 3)), Color("476069"))
		var thumb := width * size.x / (size.x + max_scroll())
		draw_rect(Rect2(line + Vector2((width - thumb) * (1.0 - scroll / max_scroll()), 0), Vector2(thumb, 3)), MINT)

func _landscape(rail: float) -> void:
	for i in 80:
		var color := Color("344a52").lerp(Color("dfa46b"), float(i) / 79)
		draw_rect(Rect2(0, i * rail / 80, size.x, rail / 80 + 1), color)
	var offset := track_motion - scroll
	var sun := Vector2(size.x * 0.77 - offset * 0.08, rail * 0.32)
	draw_circle(sun, rail * 0.18, Color("ffbc6425"))
	draw_circle(sun, rail * 0.126, Color("ffda91"))
	for layer in 3:
		var ridge := PackedVector2Array([Vector2(0, rail + 5)])
		for i in 65:
			var x := i * size.x / 64.0
			var phase := x * 0.013 + layer * 2.3 + offset * 0.002 * (layer + 1)
			var y := rail * (0.53 + layer * 0.14 + sin(phase) * 0.08 + cos(phase * 2.7) * 0.036)
			ridge.append(Vector2(x, y))
		ridge.append(Vector2(size.x, rail + 5))
		draw_colored_polygon(ridge, [Color("986658"), Color("684948"), Color("43383a")][layer])
	for i in range(-1, 6):
		var x := size.x * (0.13 + i * 0.41) - offset * 0.4
		draw_rect(Rect2(x, rail * 0.29, 5, rail * 0.71), Color("322d30"))
		draw_rect(Rect2(x - 15, rail * 0.32, 35, 4), Color("322d30"))
		var wire := PackedVector2Array()
		for k in 17:
			wire.append(Vector2(x + size.x * 0.41 * k / 16, rail * (0.32 + 0.065 * sin(PI * k / 16))))
		draw_polyline(wire, Color("322d30"), 1.6)
	draw_rect(Rect2(0, rail, size.x, size.y - rail), Color("121e24"))
	for i in range(-1, ceili(size.x / 26) + 1):
		draw_rect(Rect2(i * 26 - fposmod(offset, 26), rail + 4, 15, 6), Color("665041"))
	draw_rect(Rect2(0, rail, size.x, 4), Color("b39978"))

func _caption(value: String, x: float, y: float, width: float, pixels: int, color: Color) -> void:
	draw_string(get_theme_default_font(), Vector2(x, y), value, HORIZONTAL_ALIGNMENT_CENTER, width, pixels, color)

func _chassis(width: int) -> void:
	draw_rect(Rect2(0, COUPLER - 9, width, 18), STEEL)
	draw_rect(Rect2(18, 265, width - 36, 36), Color("0e171b"))
	draw_rect(Rect2(12, 270, width - 24, 8), Color("b97349"))
	for x in [88, 165, width - 165, width - 88]:
		draw_circle(Vector2(x, TRACK - 33), 33, Color("0c1317"))
		draw_circle(Vector2(x, TRACK - 33), 24, Color("485960"))
		draw_circle(Vector2(x, TRACK - 33), 15, STEEL)
		draw_circle(Vector2(x, TRACK - 33), 7, Color("aa8461"))
	draw_rect(Rect2(215, 301, width - 430, 23), STEEL)

func _engine() -> void:
	_chassis(int(CAB))
	draw_colored_polygon(PackedVector2Array([Vector2(20, 263), Vector2(20, 179), Vector2(157, 149), Vector2(207, 51), Vector2(612, 51), Vector2(612, 265)]), STEEL)
	draw_rect(Rect2(193, 39, 425, 18), Color("b76b3e"))
	draw_rect(Rect2(38, 185, 559, 70), Color("9f4f33"))
	draw_rect(Rect2(38, 194, 559, 10), GOLD)
	for x in [215, 305]:
		draw_rect(Rect2(x, 72, 76, 78), Color("81b8ba"))
		draw_rect(Rect2(x, 72, 76, 10), Color("50747b"))
	for i in 9:
		draw_rect(Rect2(420 + i * 20, 85, 9, 65), Color("3e5153"))
	draw_circle(Vector2(48, 190), 32, Color("ffdc7e47"))
	draw_circle(Vector2(48, 190), 15, GOLD)

func _car(index: int, car: Dictionary) -> void:
	var inside := index == focused
	var workshop: bool = car.car_type_id == "workshop"
	var body := Color("376164") if workshop else Color("985a3c")
	var highlight := index == hover or index == last_car
	_chassis(int(CAR))
	draw_rect(Rect2(26, 56, 716, 211), body)
	draw_rect(Rect2(19, 42, 730, 17), MINT if highlight else STEEL)
	draw_rect(Rect2(36, 64, 696, 192), STEEL if inside else body.darkened(0.18))
	if inside:
		_inside(car)
	else:
		for i in range(51, 722, 53):
			draw_rect(Rect2(i, 67, 9, 188), body.lightened(0.08))
			draw_circle(Vector2(i + 4, 77), 3, STEEL)
		draw_rect(Rect2(195, 92, 378, 83), STEEL)
		_caption(car.display_name, 195, 151, 378, 49, PAPER)
		if "shelf_rack" in car.installed_modules:
			for x in [236, 344, 452]:
				_crate(x, 185, 86, 64)
		if "disassembly_bench" in car.installed_modules:
			_bench(384, 256, 0.82)
		elif workshop:
			draw_rect(Rect2(242, 194, 284, 46), STEEL)
			_caption("待安装拆解台", 242, 229, 284, 31, GOLD)
	if workshop:
		draw_circle(Vector2(669, 60), 42, Color("ffd67125"))
		draw_circle(Vector2(669, 60), 14, GOLD)
	if car.condition < 1.0:
		draw_polyline(PackedVector2Array([Vector2(86, 43), Vector2(114, 70), Vector2(103, 91), Vector2(121, 115)]), Color("ff8b66"), 8)
		_caption(car.get("condition_label","受损"), 16, 36, 240, 36, Color("ffbe98"))

func _inside(car: Dictionary) -> void:
	_caption("%s     /     车况 %d%%" % [car.display_name, roundi(car.condition * 100)], 96, 91, 576, 24, PAPER)
	for slot in car.install_slots:
		var rect := _slot_local(slot)
		var id: String = car.installed_modules[slot] if slot < car.installed_modules.size() else ""
		var x := rect.get_center().x
		var active: bool = slot == selected_slot or slot == hot_slot
		draw_rect(rect, Color("38535a") if active else Color("253a40"))
		var edge := MINT if id else Color("7c9b99")
		draw_rect(rect, GOLD if active else edge, false, 4 if active else 2)
		if id == "shelf_rack":
			for y in [117, 169]:
				for dx in [-54, 4]:
					_crate(x + dx, y, 50, 42)
				draw_rect(Rect2(x - 65, y + 42, 130, 6), PAPER)
		elif id == "disassembly_bench":
			_bench(x, 213, 1)
		elif id.is_empty():
			_caption("＋", rect.position.x, 183, rect.size.x, 52, MINT)
		else:
			draw_rect(Rect2(x - 49, 132, 98, 76), Color("91593d"))
			for i in 3:
				draw_rect(Rect2(x - 33, 145 + i * 16, 66, 7), GOLD)
		if not id.is_empty():
			_caption("运行" if id in car.get("running",[]) else "停机", rect.position.x, 273, rect.size.x, 18, MINT if id in car.get("running",[]) else GOLD)
		_caption(slot_names.get(id, "空位 %d" % (slot + 1)), rect.position.x, 247, rect.size.x, 25, MINT)

func _crate(x: float, y: float, w: float, h: float) -> void:
	draw_rect(Rect2(x, y, w, h), Color("c18954"))
	draw_rect(Rect2(x, y, w, h), STEEL, false, 5)
	draw_rect(Rect2(x + w * 0.42, y, w * 0.16, h), Color("72442f"))

func _bench(x: float, y: float, factor: float) -> void:
	draw_rect(Rect2(x - 75, y - 45 * factor, 150, 12), GOLD)
	for dx in [-67, 53]:
		draw_rect(Rect2(x + dx, y - 35 * factor, 14, 35 * factor), Color("c07c4b"))
	var axle := Vector2(x + 22, y - 61 * factor)
	draw_circle(axle, 29 * factor, Color("b0c9c3"))
	draw_circle(axle, 11 * factor, STEEL)
