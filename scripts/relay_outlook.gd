extends Control

func _draw() -> void:
	draw_set_transform(Vector2.ZERO, 0, size / Vector2(750, 400))
	for i in 100:
		draw_rect(Rect2(0, i * 4, 750, 4), Color("342b39").lerp(Color("e18348"), i / 75.0))
	draw_circle(Vector2(510, 170), 86, Color("ffac6130"))
	draw_circle(Vector2(510, 170), 63, Color("ffd58b"))
	for layer in 3:
		var ridge := PackedVector2Array([Vector2(0, 410)])
		for i in 51:
			var y := 216 + layer * 55 + sin(i * 0.41 + layer) * 21 + cos(i * 0.87) * 7
			ridge.append(Vector2(i * 15, y))
		ridge.append(Vector2(750, 410))
		draw_colored_polygon(ridge, [Color("a25036"), Color("613435"), Color("20232d")][layer])
	var iron := Color("20232d")
	for x in [240, 654]:
		for side in [-1, 1]:
			draw_line(Vector2(x, 74), Vector2(x + side * 46, 350), iron, 6)
			for step in range(1, 7):
				draw_line(Vector2(x + step * 6 * side, 74 + step * 36), Vector2(x - (step + 1) * 6 * side, 110 + step * 36), iron, 3)
		draw_rect(Rect2(x - 25, 115, 50, 9), iron)
		draw_circle(Vector2(x, 74), 15, Color("ff623448"))
		draw_circle(Vector2(x, 74), 5, Color("ffcd85"))
	draw_rect(Rect2(262, 272, 130, 78), iron)
	for i in 4:
		draw_rect(Rect2(277 + 27 * i, 285, 16, 10), Color("ffb66b"))
	draw_string(get_theme_default_font(), Vector2(32, 373), "红沙中继站    /    远方的信号", HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color("ffe7ba"))
