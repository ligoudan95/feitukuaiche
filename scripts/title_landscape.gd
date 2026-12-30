extends Control

# Keep the left third clear for the title and save information.
func _draw() -> void:
	draw_set_transform(Vector2.ZERO, 0.0, size / Vector2(1152, 648))
	for y in 120:
		var tint := Color("162b36").lerp(Color("ce764c"), pow(y / 119.0, 1.8))
		draw_rect(Rect2(0, y * 4, 1152, 4), tint)
	draw_circle(Vector2(876, 269), 99, Color("ffb05b22"))
	draw_circle(Vector2(876, 269), 79, Color("ffd483"))
	for i in 3:
		var ridge := PackedVector2Array([Vector2(0, 510)])
		for x in range(0, 1177, 24):
			var y := 330 + i * 43 + 31 * sin(x * 0.014 + i) + 13 * cos(x * 0.035 + i) + 5 * sin(x)
			ridge.append(Vector2(x, y))
		ridge.append(Vector2(1176, 510))
		draw_colored_polygon(ridge, [Color("94544a"), Color("603d3b"), Color("392a2c")][i])
	var iron := Color("131d22")
	for x in [581, 1033]:
		draw_rect(Rect2(x, 232, 6, 256), iron)
		for y in [238, 260]:
			draw_rect(Rect2(x - 21, y, 48, 5), iron)
	for y in [238, 260]:
		for span in [-1, 0, 1]:
			var line := PackedVector2Array()
			for k in 33:
				line.append(Vector2(584 + 452 * (span + k / 32.0), y + 34 * sin(PI * k / 32.0)))
			draw_polyline(line, iron, 2)
	draw_rect(Rect2(0, 475, 1152, 173), Color("10181d"))
	draw_rect(Rect2(0, 474, 1152, 3), Color("cb8b58"))
	for x in [465, 664, 863]:
		draw_rect(Rect2(x, 402, 190, 57), iron)
		draw_rect(Rect2(x - 3, 398, 196, 5), iron)
		draw_rect(Rect2(x - 6, 456, 203, 6), iron)
		for wheel in [19, 43, 145, 169]:
			draw_circle(Vector2(x + wheel, 463), 12, iron)
			draw_circle(Vector2(x + wheel, 463), 5, Color("3b4040"))
		for rib in range(7, 185, 16):
			draw_rect(Rect2(x + rib, 406, 4, 44), Color("253036"))
	draw_rect(Rect2(978, 375, 68, 76), iron)
	draw_rect(Rect2(973, 370, 78, 6), iron)
	for x in [988, 1017]:
		draw_rect(Rect2(x, 382, 22, 16), Color("f3b55e"))
	draw_colored_polygon(PackedVector2Array([Vector2(1051, 418), Vector2(1152, 405), Vector2(1152, 450)]), Color("ffde8b48"))
	draw_circle(Vector2(1051, 418), 5, Color("fff0ad"))
	for x in range(0, 820, 4):
		draw_rect(Rect2(x, 0, 4, 648), Color(0.04, 0.08, 0.1, (1.0 - smoothstep(260.0, 820.0, float(x))) * 0.97))
