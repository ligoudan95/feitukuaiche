extends Control

# A cutaway view where the cargo rack, workshop equipment and damage are visible.
var summary: Dictionary
var selected := false

func _ready() -> void:
    mouse_filter = Control.MOUSE_FILTER_IGNORE
    custom_minimum_size.y = 62

func _draw() -> void:
    var w := size.x
    var accent := Color("f3bf68") if selected else Color("7c9998")
    var damaged: bool = summary.condition < 1.0
    var cargo: bool = summary.car_type_id == "cargo"
    var bench: bool = "disassembly_bench" in summary.installed_modules
    draw_rect(Rect2(0, 0, w, 62), Color("151e21"))
    for x in range(0, int(w), 15):
        draw_rect(Rect2(x, 56, 8, 4), Color("504639"))
    draw_line(Vector2(0, 55), Vector2(w, 55), Color("8a806b"), 2)
    var width := minf(180, w * 0.55)
    draw_rect(Rect2(9, 8, width, 36), Color("916446") if cargo else Color("45666b"))
    draw_rect(Rect2(6, 5, width + 6, 4), accent)
    draw_rect(Rect2(3, 43, width + 12, 5), Color("2f373b"))
    for x in [20, 36, width - 19, width - 3]:
        draw_circle(Vector2(x, 49), 6, Color("0c1115"))
        draw_circle(Vector2(x, 49), 3, Color("869598"))
    for i in 5:
        var x := 13 + (width - 12) * i / 4
        draw_rect(Rect2(x, 9, 3, 34), Color("263638"))
        draw_circle(Vector2(x + 1, 12), 1, accent)
    if cargo and "shelf_rack" in summary.installed_modules:
        for i in 4:
            draw_rect(Rect2(19 + i * (width - 12) / 4, 19, width / 6, 17), Color("503c2e"))
            draw_rect(Rect2(19 + i * (width - 12) / 4, 22, width / 6, 2), accent)
    if not cargo:
        draw_rect(Rect2(20, 14, width - 23, 27), Color("152e35"))
        for x in [25, 35, 45]:
            draw_rect(Rect2(x, 18, 6, 12), Color("9cd9cf"))
    if bench:
        var x := width * 0.57
        draw_rect(Rect2(x - 16, 28, 46, 4), Color("ffcc62"))
        for leg in [x - 14, x + 24]:
            draw_rect(Rect2(leg, 32, 4, 9), Color("bc813a"))
        draw_circle(Vector2(x + 8, 23), 9, Color("d7983c"))
        draw_circle(Vector2(x + 8, 23), 4, Color("223034"))
    if damaged:
        draw_polyline(PackedVector2Array([Vector2(60, 6), Vector2(68, 18), Vector2(58, 25), Vector2(71, 41)]), Color("ff8561"), 3)
    var left := width + 23
    var available := w - left - 8
    var color := Color("ff9774") if damaged else Color("8dd6be")
    var caption: String = App.data_registry.label("damaged" if damaged else "intact")
    draw_string(get_theme_default_font(), Vector2(left, 22), caption, HORIZONTAL_ALIGNMENT_LEFT, available, 14, color)
    draw_rect(Rect2(left, 29, available, 3), Color("45555b"))
    draw_rect(Rect2(left, 29, available * summary.condition, 3), color)
    if bench:
        draw_string(get_theme_default_font(), Vector2(left, 49), App.data_registry.label("workbench"), HORIZONTAL_ALIGNMENT_LEFT, available, 14, Color("ffcc62"))
