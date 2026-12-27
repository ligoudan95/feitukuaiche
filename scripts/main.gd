extends Control

var status_label: Label
var inventory_label: Label
var train_label: Label
var cars_container: VBoxContainer
var modules_container: VBoxContainer
var selected_car_index := 0
var selected_module_id := ""

func _ready() -> void:
    _build_ui()
    _refresh()

func _build_ui() -> void:
    var background := ColorRect.new()
    background.color = Color(0.055, 0.065, 0.075)
    background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    add_child(background)
    var margin := MarginContainer.new()
    margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    margin.add_theme_constant_override("margin_left", 28)
    margin.add_theme_constant_override("margin_top", 24)
    margin.add_theme_constant_override("margin_right", 28)
    margin.add_theme_constant_override("margin_bottom", 24)
    add_child(margin)
    var root := VBoxContainer.new()
    root.add_theme_constant_override("separation", 14)
    margin.add_child(root)
    var title := Label.new()
    title.text = "废土驾驶列车  /  火车整备"
    title.add_theme_font_size_override("font_size", 26)
    root.add_child(title)
    status_label = Label.new()
    status_label.modulate = Color(0.85, 0.75, 0.45)
    root.add_child(status_label)
    var columns := HBoxContainer.new()
    columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
    columns.add_theme_constant_override("separation", 18)
    root.add_child(columns)
    var left := VBoxContainer.new()
    left.custom_minimum_size = Vector2(300, 0)
    columns.add_child(left)
    var inventory_title := Label.new()
    inventory_title.text = "库存"
    inventory_title.add_theme_font_size_override("font_size", 18)
    left.add_child(inventory_title)
    inventory_label = Label.new()
    inventory_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    left.add_child(inventory_label)
    var train_title := Label.new()
    train_title.text = "火车总览"
    train_title.add_theme_font_size_override("font_size", 18)
    left.add_child(train_title)
    train_label = Label.new()
    train_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    left.add_child(train_label)
    var action_row := HBoxContainer.new()
    left.add_child(action_row)
    _add_button(action_row, "保存", _on_save)
    _add_button(action_row, "读取", _on_load)
    _add_button(action_row, "新游戏", _on_reset)
    var middle := VBoxContainer.new()
    middle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    columns.add_child(middle)
    var cars_title := Label.new()
    cars_title.text = "车厢"
    cars_title.add_theme_font_size_override("font_size", 18)
    middle.add_child(cars_title)
    var cars_scroll := ScrollContainer.new()
    cars_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    middle.add_child(cars_scroll)
    cars_container = VBoxContainer.new()
    cars_container.add_theme_constant_override("separation", 8)
    cars_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    cars_scroll.add_child(cars_container)
    var right := VBoxContainer.new()
    right.custom_minimum_size = Vector2(330, 0)
    columns.add_child(right)
    var modules_title := Label.new()
    modules_title.text = "可安装模块"
    modules_title.add_theme_font_size_override("font_size", 18)
    right.add_child(modules_title)
    var modules_scroll := ScrollContainer.new()
    modules_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    right.add_child(modules_scroll)
    modules_container = VBoxContainer.new()
    modules_container.add_theme_constant_override("separation", 6)
    modules_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    modules_scroll.add_child(modules_container)
    var confirm_button := Button.new()
    confirm_button.name = "InstallSelectedModuleButton"
    confirm_button.text = "安装已选择模块"
    confirm_button.pressed.connect(_confirm_install)
    right.add_child(confirm_button)

func _refresh() -> void:
    if App.startup_error != "":
        status_label.text = App.startup_error
        return
    var inventory_lines: Array[String] = ["总重量 %.1f" % App.inventory_service.get_total_weight()]
    for resource_id in App.game_state.get("inventory", {}):
        var resource: Dictionary = App.data_registry.get_row("resources", resource_id)
        inventory_lines.append("%s  %d" % [resource.get("display_name", resource_id), App.inventory_service.get_amount(resource_id)])
    inventory_label.text = "\n".join(inventory_lines)
    var train_summary: Dictionary = App.train_service.get_train_summary()
    train_label.text = "重量 %.1f\n结构 %.1f\n电力 %.1f / %.1f\n燃料 %d" % [train_summary.get("total_weight", 0.0), train_summary.get("total_structure", 0.0), train_summary.get("total_power_used", 0.0), train_summary.get("total_power_output", 0.0), train_summary.get("fuel_amount", 0)]
    for child in cars_container.get_children():
        child.queue_free()
    for index in App.train_service.get_cars().size():
        var summary: Dictionary = App.train_service.get_car_summary(index)
        var card := VBoxContainer.new()
        cars_container.add_child(card)
        var button := Button.new()
        button.text = "%d  %s\n结构 %.0f  重量 %.1f  电力 %.0f/%.0f\n模块 %s" % [index + 1, summary.get("display_name", ""), summary.get("structure", 0.0), summary.get("weight", 0.0), summary.get("power_used", 0.0), summary.get("power_output", 0.0), _module_names(summary.get("installed_modules", []))]
        button.alignment = HORIZONTAL_ALIGNMENT_LEFT
        button.toggle_mode = true
        button.button_pressed = index == selected_car_index
        button.pressed.connect(_select_car.bind(index))
        card.add_child(button)
        var remove_row := HBoxContainer.new()
        card.add_child(remove_row)
        for module_id in summary.get("installed_modules", []):
            var remove_button := Button.new()
            remove_button.text = "拆除 %s" % App.data_registry.get_row("train_modules", module_id).get("display_name", module_id)
            remove_button.pressed.connect(_remove_module.bind(index, module_id))
            remove_row.add_child(remove_button)
    for child in modules_container.get_children():
        child.queue_free()
    for module_id in App.data_registry.get_table("train_modules"):
        if not App.game_state.get("unlocked_modules", []).has(module_id):
            continue
        var module: Dictionary = App.data_registry.get_row("train_modules", module_id)
        var cost: Dictionary = App.train_service.get_module_cost(module_id)
        var button := Button.new()
        button.text = "%s\n成本 货币%d / 废料%d / 零件%d" % [module.get("display_name", module_id), cost.get("credit", 0), cost.get("scrap", 0), cost.get("mechanical_part", 0)]
        button.alignment = HORIZONTAL_ALIGNMENT_LEFT
        button.pressed.connect(_select_module.bind(module_id))
        modules_container.add_child(button)

func _module_names(module_ids: Array) -> String:
    if module_ids.is_empty():
        return "无"
    var names: Array[String] = []
    for module_id in module_ids:
        names.append(App.data_registry.get_row("train_modules", module_id).get("display_name", module_id))
    return "、".join(names)

func _select_car(index: int) -> void:
    selected_car_index = index
    status_label.text = "已选择第 %d 节车厢" % (index + 1)
    _refresh()

func _select_module(module_id: String) -> void:
    selected_module_id = module_id
    var module: Dictionary = App.data_registry.get_row("train_modules", module_id)
    var cost: Dictionary = App.train_service.get_module_cost(module_id)
    status_label.text = "已选择 %s，成本 货币%d / 废料%d / 零件%d。点击安装确认" % [module.get("display_name", module_id), cost.get("credit", 0), cost.get("scrap", 0), cost.get("mechanical_part", 0)]

func _confirm_install() -> void:
    if selected_module_id.is_empty():
        status_label.text = "请先选择模块"
        return
    var result: Dictionary = App.train_service.install_module(selected_car_index, selected_module_id)
    if result.get("ok", false):
        status_label.text = "已安装 %s" % App.data_registry.get_row("train_modules", selected_module_id).get("display_name", selected_module_id)
        selected_module_id = ""
    else:
        status_label.text = "安装失败  %s" % result.get("error", "未知错误")
    _refresh()

func _remove_module(car_index: int, module_id: String) -> void:
    var result: Dictionary = App.train_service.remove_module(car_index, module_id)
    if result.get("ok", false):
        status_label.text = "已拆除 %s" % App.data_registry.get_row("train_modules", module_id).get("display_name", module_id)
    else:
        status_label.text = "拆除失败  %s" % result.get("error", "未知错误")
    _refresh()

func _add_button(parent: Container, text: String, callback: Callable) -> void:
    var button := Button.new()
    button.text = text
    button.pressed.connect(callback)
    parent.add_child(button)

func _on_save() -> void:
    var result: Dictionary = App.save_game()
    status_label.text = "存档成功" if result.get("ok", false) else "存档失败  %s" % result.get("error", "未知错误")

func _on_load() -> void:
    var result: Dictionary = App.load_game()
    status_label.text = "已读取存档" if result.get("ok", false) else "读取失败  %s" % result.get("error", "未知错误")
    _refresh()

func _on_reset() -> void:
    App.reset_game()
    selected_car_index = 0
    selected_module_id = ""
    status_label.text = "已恢复初始火车状态"
    _refresh()
