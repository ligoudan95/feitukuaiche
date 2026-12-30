extends Control

const Profile = preload("res://scripts/train_profile.gd")
const Panels = preload("res://scripts/train_panels.gd")
var profile: Profile
var guidance_label: Label
var status_label: Label
var resources_label: Label
var station_label: Label
var side: VBoxContainer
var side_scroll: ScrollContainer
var navigation: HBoxContainer
var car_buttons: HBoxContainer
var back_button: Button
var actions: HBoxContainer
var debug_box: VBoxContainer
var travel_container: VBoxContainer
var event_container: VBoxContainer
var party_box: VBoxContainer
var quest_box: VBoxContainer
var page := "route"
var preview: Dictionary = {}
var return_scroll := 0
var return_focus := ""
var car_scroll := 0
var car_focus := ""

func _ready() -> void:
	if App.game_state.is_empty():
		App.return_to_title.call_deferred()
		return
	_build_ui()
	status_label.text = App.save_notice
	App.save_notice = ""
	_refresh()

func _build_ui() -> void:
	var background := ColorRect.new()
	background.color = Color("101b21")
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(background)
	var root := VBoxContainer.new()
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT, Control.PRESET_MODE_MINSIZE, 16)
	root.add_theme_constant_override("separation", 9)
	add_child(root)
	var top := Panels.row(root)
	station_label = Panels.label(top, "", 23, Panels.GOLD)
	resources_label = Panels.label(top, "", 17, Panels.MINT)
	resources_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	resources_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_add_button(top, "保存", _on_save)
	_add_button(top, "读取", _on_load)
	_add_button(top, "暂停", $Pause.open_pause)
	var prompt := Panels.row(root)
	Panels.label(prompt, "当前目标", 17, Panels.GOLD)
	guidance_label = Panels.label(prompt, "", 17)
	guidance_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	guidance_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var body := Panels.row(root)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var left := Panels.column(body)
	profile = Profile.new()
	profile.name = "TrainProfile"
	profile.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(profile)
	profile.car_chosen.connect(_select_car)
	profile.slot_chosen.connect(_select_slot)
	profile.background_pressed.connect(_back)
	profile.cab_chosen.connect(_show_page.bind("cab"))
	$Pause.paused.connect(profile.cancel_drag)
	$Pause.back_requested = _back
	car_buttons = Panels.row(left)
	car_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	var right := Panels.column(body)
	right.custom_minimum_size.x = 360
	right.size_flags_horizontal = Control.SIZE_FILL
	var frame := PanelContainer.new()
	frame.add_theme_stylebox_override("panel", Panels.box(Color("1b2c34"), 14))
	frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(frame)
	side_scroll = ScrollContainer.new()
	side_scroll.follow_focus = true
	side_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	frame.add_child(side_scroll)
	side = Panels.column(side_scroll)
	actions = Panels.row(right)
	status_label = Panels.label(root, "", 16, Panels.GOLD)
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	navigation = Panels.row(root)
	for item in [["party", "队伍"], ["stock", "仓库"], ["quests", "任务"], ["route", "铁路图"]]:
		var button := Panels.button(navigation, item[1], _show_page.bind(item[0]))
		button.name = item[0]
		button.toggle_mode = true
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if App.debug_available():
		var debug := Panels.button(navigation, "调试面板", _show_page.bind("debug"))
		debug.name = "debug"
		debug.toggle_mode = true

func _refresh() -> void:
	var train: Dictionary = App.train_service.get_train_summary()
	var pending: bool = not App.game_state.pending_travel.is_empty()
	var station: Dictionary = App.data_registry.get_row("maps", App.game_state.current_node_id)
	station_label.text = "途中  /  断轨" if pending else station.display_name + "  /  停靠"
	resources_label.text = "燃料 %d     电力 %d / %d     货币 %d     废料 %d     零件 %d" % [train.fuel_amount, train.total_power_used, train.total_power_output, App.inventory_service.get_amount("credit"), App.inventory_service.get_amount("scrap"), App.inventory_service.get_amount("mechanical_part")]
	guidance_label.text = App.data_registry.label(App.quest_service.next_step())
	if App.in_debug():
		guidance_label.text = App.data_registry.label("debug_active") + "    /    " + guidance_label.text
	var cars: Array[Dictionary] = []
	var names := {}
	for id in App.data_registry.get_table("train_modules"):
		names[id] = App.data_registry.get_row("train_modules", id).display_name
	for i in App.train_service.get_cars().size():
		cars.append(App.train_service.get_car_summary(i))
	profile.update_train(cars, names, pending)
	if pending or (page == "car" and profile.focused < 0):
		page = "route"
		preview = {}
	Panels.clear(car_buttons)
	_add_button(car_buttons, "车头", _show_page.bind("cab"))
	for i in cars.size():
		var car := Panels.button(car_buttons, "%d  %s" % [i + 1, cars[i].display_name], _select_car.bind(i))
		car.toggle_mode = true
		car.button_pressed = profile.last_car == i
		car.tooltip_text = "%s  ·  车况 %d%%" % [_module_names(cars[i].installed_modules), roundi(cars[i].condition * 100)]
	if profile.focused >= 0:
		_add_button(car_buttons, "全景", _overview)
	else:
		Panels.label(car_buttons, "左右拖动查看", 14, Panels.MINT)
	for child in car_buttons.get_children():
		if child is Button:
			child.disabled = pending
	for button in navigation.get_children():
		button.disabled = pending
		button.set_pressed_no_signal(button.name == page)
	_refresh_panel()

func _refresh_panel() -> void:
	profile.selected_slot = -1
	if not preview.is_empty():
		var installed: Array = preview.before.installed_modules
		profile.selected_slot = installed.find(preview.module_id) if preview.removing else installed.size()
	profile.queue_redraw()
	Panels.clear(side)
	Panels.clear(actions)
	actions.visible = page != "route" or profile.focused >= 0
	back_button = Panels.button(actions, "返回", _back)
	back_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	back_button.text = "取消预览" if not preview.is_empty() else ("返回全景" if page == "car" else "返回")
	match page:
		"car":
			if preview.is_empty():
				_show_car()
			else:
				_show_preview()
		"cab", "stock":
			var train: Dictionary = App.train_service.get_train_summary()
			if page == "cab":
				_heading(side, "车头  /  驾驶室")
				_note(side, "列车总重 %.1f    结构 %.0f\n燃料 %d    电力 %.0f / %.0f" % [train.total_weight, train.total_structure, train.fuel_amount, train.total_power_used, train.total_power_output])
				_crew_link("intel", "观察位")
				_add_button(side, "查看铁路图", _show_page.bind("route"))
			else:
				_heading(side, "仓库  /  物资总重 %.1f" % App.inventory_service.get_total_weight())
				for id in App.game_state.inventory:
					Panels.stat(side, App.data_registry.get_row("resources", id).display_name, str(App.inventory_service.get_amount(id)))
		"party":
			party_box = side
			_refresh_party()
		"quests":
			quest_box = side
			_heading(side, "任务日志")
			_refresh_quests()
		"debug":
			debug_box = side
			_refresh_debug()
		_:
			_heading(side, "铁路图  /  行程")
			travel_container = Panels.column(side)
			event_container = Panels.column(side)
			_refresh_travel()
			if App.quest_service.next_step() in ["claim", "relay"]:
				_add_button(side, "前往任务领奖", _show_page.bind("quests"))
			if App.quest_service.next_step() == "prepare":
				_note(side, "麦  ·  “这儿还缺个拆解台。”", true)
				_note(side, "点击亮着黄灯的工坊车厢，查看设备与解锁条件。")

func _show_page(target: String) -> void:
	if not App.game_state.pending_travel.is_empty():
		return
	if page == "car" and target != "car":
		car_scroll = side_scroll.scroll_vertical if preview.is_empty() else return_scroll
		var current := get_viewport().gui_get_focus_owner()
		if not preview.is_empty():
			car_focus = return_focus
		elif current and current.get_parent() == side:
			car_focus = current.name
	preview = {}
	page = target
	side_scroll.scroll_vertical = 0
	_refresh()

func _overview() -> void:
	profile.focus_car(-1)
	_show_page("route")

func _back() -> bool:
	if not preview.is_empty():
		preview = {}
		_refresh_panel()
		_restore_selection.call_deferred(return_focus, return_scroll)
	elif page != "car" and profile.focused >= 0:
		_show_page("car")
		_restore_selection.call_deferred(car_focus, car_scroll)
	elif page != "route":
		_overview()
	else:
		return false
	return true

func _restore_selection(button_name: String, offset: int) -> void:
	if page != "car" or not preview.is_empty():
		return
	if not button_name.is_empty():
		var origin := side.get_node_or_null(NodePath(button_name)) as Button
		if origin:
			origin.grab_focus()
	side_scroll.set_deferred("scroll_vertical", offset)

func _select_car(index: int) -> void:
	if not App.game_state.pending_travel.is_empty() or index < 0 or index >= profile.cars.size():
		return
	car_scroll = 0
	car_focus = ""
	profile.focus_car(index)
	_show_page("car")

func _select_slot(index: int) -> void:
	var installed: Array = profile.cars[profile.focused].installed_modules
	_show_page("car")
	if index < installed.size():
		_select_module(installed[index], true)
	else:
		for item in side.get_children():
			if item is Button and item.name.begins_with("Install_"):
				item.grab_focus()
				return
		status_label.text = "本车厢没有其他兼容设备。"

func _crew_link(role: String, position_name: String) -> void:
	for id in App.data_registry.get_table("companions"):
		var member: Dictionary = App.data_registry.get_row("companions", id)
		if member.train_role == role:
			var duty := "出战中" if id in App.game_state.active_companions else "休整中"
			_add_button(side, "%s  ·  %s  /  %s" % [position_name, member.display_name, duty], _show_page.bind("party"))

func _refresh_travel() -> void:
	var current_id: String = App.travel_service.get_current_node_id()
	var current_map: Dictionary = App.data_registry.get_row("maps", current_id)
	var current_label := Label.new()
	current_label.text = "当前位置  %s" % current_map.get("display_name", current_id)
	travel_container.add_child(current_label)
	var pending: Dictionary = App.game_state.get("pending_travel", {})
	if not pending.is_empty():
		var pending_label := Label.new()
		pending_label.text = "处理中  %s → %s" % [App.data_registry.get_row("maps", pending.from_node).display_name, App.data_registry.get_row("maps", pending.to_node).display_name]
		travel_container.add_child(pending_label)
		_build_event_options()
		return
	var gate: Dictionary = App.quest_service.relay_status()
	if current_id == "red_relay":
		_note(travel_container, "红沙中继站  /  DEMO 终点\n沙暴逼近信号塔。下一段旅途将需要通讯终端。", true)
		return
	var condition := "拆解台已安装" if gate.installed else "拆解台未安装"
	if not gate.unlocked:
		_note(travel_container, "红沙中继站 · 锁定  /  " + condition)
		if current_id == "ash_station":
			_note(travel_container, "在旧货场领取奖励、安装拆解台后开放。")
		if current_id == "old_yard":
			if gate.ok:
				_add_button(travel_container, "开放红沙中继站", _open_relay)
			else:
				_note(travel_container, gate.error, true)
	else:
		_note(travel_container, "红沙中继站 · 已开放  /  " + condition)
		if not gate.installed:
			_note(travel_container, "请重新安装拆解台后出发", true)
	var destinations: Array[Dictionary] = App.travel_service.get_available_destinations()
	for route in destinations:
		var destination_button := Button.new()
		var event_text := "，断轨事件" if not String(route.get("event_id", "")).is_empty() else ""
		destination_button.text = "前往%s\n燃料 %d  风险 %.0f%%%s" % [route.get("display_name", ""), route.get("fuel_cost", 0), float(route.get("risk", 0)) * 100.0, event_text]
		destination_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		destination_button.custom_minimum_size = Vector2(0, 58)
		destination_button.add_theme_font_size_override("font_size", 16)
		destination_button.disabled = not route.can_afford_fuel or not route.has_requirement
		if not route.can_afford_fuel:
			_note(travel_container, "燃料不足", true)
		destination_button.pressed.connect(_start_travel.bind(route.get("destination_id", "")))
		travel_container.add_child(destination_button)
	_add_exploration_entry(current_id)

func _add_exploration_entry(current_id: String) -> void:
	if current_id != "old_yard" or not App.game_state.get("pending_travel", {}).is_empty() or App.exploration_service.is_active():
		return
	var hint: String = App.companion_service.scout_hint(current_id)
	if not hint.is_empty():
		_note(travel_container, hint, true)
	var explore_button := Button.new()
	explore_button.text = "进入旧货场\n搜寻铁路图纸和机械零件"
	explore_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	explore_button.custom_minimum_size = Vector2(0, 58)
	explore_button.add_theme_font_size_override("font_size", 16)
	explore_button.pressed.connect(_enter_exploration)
	travel_container.add_child(explore_button)

func _enter_exploration() -> void:
	var result: Dictionary = App.enter_exploration("old_yard")
	if not result.get("ok", false):
		status_label.text = "进入失败  %s" % result.get("error", "未知错误")

func _build_event_options() -> void:
	var event: Dictionary = App.travel_service.get_pending_event()
	if event.is_empty():
		return
	var title := Label.new()
	title.text = "铁路事件  %s" % event.get("display_name", "断轨事件")
	title.add_theme_font_size_override("font_size", 20)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	event_container.add_child(title)
	var description := Label.new()
	description.text = event.get("description_text", "请处理当前铁路故障。")
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	description.add_theme_font_size_override("font_size", 15)
	event_container.add_child(description)
	for option in event.get("options", []):
		var costs: Array = option.get("costs", [])
		var cost_text := _format_event_costs(costs)
		var required := String(option.get("requires_companion_id", ""))
		var companion_text := ""
		if not required.is_empty():
			companion_text = "，需要%s出战" % App.data_registry.get_row("companions", required).display_name
		var option_button := Button.new()
		var option_name: String = String(option.get("display_name", option.get("id", "")))
		var option_description: String = String(option.get("description_text", ""))
		option_button.text = "%s\n%s\n%s%s" % [option_name, option_description, cost_text, companion_text]
		option_button.disabled = not required.is_empty() and not App.game_state.active_companions.has(required)
		option_button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		option_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		option_button.custom_minimum_size = Vector2(0, 86)
		option_button.add_theme_font_size_override("font_size", 15)
		option_button.pressed.connect(_resolve_event.bind(option.get("id", "")))
		event_container.add_child(option_button)

func _format_event_costs(costs: Array) -> String:
	if costs.is_empty():
		return "无需材料"
	var parts: Array[String] = []
	for cost in costs:
		var resource_id := String(cost.get("resource_id", ""))
		var resource: Dictionary = App.data_registry.get_row("resources", resource_id)
		parts.append("%s %d" % [resource.get("display_name", resource_id), cost.get("amount", 0)])
	return "消耗 " + " / ".join(parts)

func _start_travel(destination_id: String) -> void:
	var result: Dictionary = App.travel_service.start_travel(destination_id)
	if result.get("ok", false):
		status_label.text = "已出发，等待处理铁路事件" if result.get("status", "") == "event_pending" else "已抵达目的地"
		_checkpoint()
	else:
		status_label.text = "出发失败  %s" % result.get("error", "未知错误")
	_refresh()

func _resolve_event(option_id: String) -> void:
	var result: Dictionary = App.travel_service.resolve_pending_event(option_id)
	if result.get("ok", false):
		status_label.text = "铁路事件已处理，已抵达目的地"
		_checkpoint()
	else:
		status_label.text = "事件处理失败  %s" % result.get("error", "未知错误")
	_refresh()

func _module_names(module_ids: Array) -> String:
	if module_ids.is_empty():
		return "无"
	var names: Array[String] = []
	for module_id in module_ids:
		names.append(App.data_registry.get_row("train_modules", module_id).get("display_name", module_id))
	return "、".join(names)

func _show_car() -> void:
	var car: Dictionary = profile.cars[profile.focused]
	_heading(side, "%s  /  改造" % car.display_name)
	_note(side, App.data_registry.label("car") % [roundi(car.condition * 100), car.installed_modules.size(), car.install_slots])
	_note(side, "结构 %.0f    重量 %.1f    容量 %.0f\n电力 %.0f / %.0f" % [car.structure, car.weight, car.capacity, car.power_used, car.power_output])
	if car.car_type_id == "workshop":
		_crew_link("workshop", "工坊技师")
	var compatible: Array = App.train_service.compatible_modules(profile.focused)
	for id in car.installed_modules:
		var button := Panels.button(side, "已装  ·  " + profile.slot_names[id] + "  /  查看拆除", _select_module.bind(id, true))
		button.name = "Remove_" + id
	var has_choices := false
	for id in compatible:
		if id in car.installed_modules:
			continue
		has_choices = true
		var locked: bool = id not in App.game_state.unlocked_modules
		var caption: String = profile.slot_names[id] + ("  ·  未解锁" if locked else "  ·  查看安装")
		var button := Panels.button(side, caption, _select_module.bind(id, false))
		button.name = "Install_" + id
		if locked:
			var quest_id: String = App.data_registry.get_row("train_modules", id).unlock_quest_id
			_note(side, _unlock_hint(quest_id), true)
	if not has_choices:
		_note(side, "本车厢的兼容设备已全部安装。")
	if car.car_type_id == "workshop" and App.quest_service.next_step() == "open":
		_add_button(side, "前往铁路图开放红沙", _show_page.bind("route"))

func _unlock_hint(id: String) -> String:
	var quest: Dictionary = App.quest_service.get_quest_status(id)
	if not quest.ok:
		return "此设备尚未开放。"
	var hint := "领取「%s」奖励后解锁。" % quest.display_name
	for goal in quest.objectives:
		if goal.current < goal.required and goal.type == "obtain_resource":
			hint += "  缺%s ×%d" % [App.data_registry.get_row("resources", goal.target_id).display_name, goal.required - goal.current]
	return hint

func _select_module(id: String, removing: bool) -> void:
	return_focus = ("Remove_" if removing else "Install_") + id
	return_scroll = side_scroll.scroll_vertical
	preview = App.train_service.preview_change(profile.focused, id, removing)
	side_scroll.scroll_vertical = 0
	_refresh_panel()
	back_button.grab_focus()

func _show_preview() -> void:
	var id: String = preview.module_id
	var module: Dictionary = App.data_registry.get_row("train_modules", id)
	var removing: bool = preview.removing
	_heading(side, ("拆除  /  " if removing else "安装  /  ") + module.display_name)
	if id == App.data_registry.get_row("maps", "red_relay").required_module_id:
		_note(side, "前往红沙中继站需要装有拆解台。", true)
	elif id == "shelf_rack":
		_note(side, "增加货运车厢容量。")
	elif id in ["ammo_bench", "repair_crane"]:
		_note(side, "制弹功能尚未开放。" if id == "ammo_bench" else "吊机维修功能尚未开放。")
	if not preview.ok:
		_note(side, _unlock_hint(module.unlock_quest_id) if preview.locked else preview.error, true)
	for resource_id in preview.amounts:
		var value: Dictionary = preview.amounts[resource_id]
		var caption := "%d  →  %d" % [value.before, value.after]
		if value.missing:
			caption = "%d  ·  缺 %d" % [value.before, value.missing]
		Panels.stat(side, App.data_registry.get_row("resources", resource_id).display_name, caption, Panels.GOLD if value.missing else Panels.MINT)
	side.add_child(HSeparator.new())
	var before: Dictionary = preview.before
	var after: Dictionary = preview.after
	Panels.stat(side, "已用安装格", "%d → %d  /  %d" % [before.installed_modules.size(), after.installed_modules.size(), before.install_slots])
	Panels.stat(side, "车厢用电", "%d → %d  /  %d" % [before.power_used, after.power_used, before.power_output])
	Panels.stat(side, "重量", "%.1f → %.1f" % [before.weight, after.weight])
	if before.capacity != after.capacity:
		Panels.stat(side, "容量", "%d → %d" % [before.capacity, after.capacity])
	if before.structure != after.structure:
		Panels.stat(side, "结构", "%d → %d" % [before.structure, after.structure])
	if removing:
		_note(side, "重装消耗  " + App.data_registry.describe_resources(preview.cost))
	elif after.power_used > after.power_output:
		_note(side, "额定用电超过车厢供电，当前版本仅记录安装。", true)
	if preview.locked and not removing:
		Panels.button(actions, "查看解锁任务", _show_page.bind("quests")).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	elif preview.ok:
		var confirm := Panels.button(actions, "确认拆除" if removing else "确认安装", _commit.bind(preview))
		confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		confirm.add_theme_color_override("font_color", Panels.GOLD if removing else Panels.MINT)

func _commit(quote: Dictionary) -> void:
	if preview.is_empty() or not is_same(quote, preview) or page != "car":
		return
	var result: Dictionary = App.train_service.commit_change(quote)
	preview = {}
	if result.ok:
		if not quote.removing:
			App.sounds.play("install")
		status_label.text = ("已拆除 " if quote.removing else "已安装 ") + profile.slot_names[quote.module_id]
		_checkpoint()
	else:
		status_label.text = result.error
	_refresh()
	var is_installed: bool = quote.module_id in profile.cars[profile.focused].installed_modules
	var next_button: String = ("Remove_" if is_installed else "Install_") + quote.module_id
	_restore_selection.call_deferred(next_button, return_scroll)

func _add_button(parent: Container, text: String, callback: Callable) -> void:
	Panels.button(parent, text, callback)

func _on_save() -> void:
	var result: Dictionary = App.save_game()
	status_label.text = "存档成功" if result.get("ok", false) else "存档失败  %s" % result.get("error", "未知错误")

func _on_load() -> void:
	var result: Dictionary = App.load_game()
	if result.ok:
		profile.focus_car(-1)
		profile.last_car = -1
		profile.scroll = 0
		page = "route"
		preview = {}
		status_label.text = "已读取存档" if result.notice.is_empty() else result.notice
	else:
		status_label.text = "读取失败  %s" % result.error
	_refresh()

func _checkpoint() -> void:
	if App.in_debug():
		return
	var result := App.autosave()
	if not result.ok:
		status_label.text += "  ·  " + result.error

func _heading(parent: Container, caption: String) -> void:
	var label := Label.new()
	label.text = caption
	label.add_theme_font_size_override("font_size", 18)
	parent.add_child(label)

func _note(parent: Container, message: String, highlight := false) -> void:
	var label := Label.new()
	label.text = message
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.modulate = Color("f4cb79") if highlight else Color("c6d4dc")
	parent.add_child(label)

func _refresh_party() -> void:
	var active: Array = App.game_state.active_companions
	var party = App.companion_service
	_heading(party_box, "出战 %d / %d    生命 %d / %d" % [active.size(), party.rules.max_active, App.game_state.player_health, party.rules.max_health])
	for id in App.data_registry.get_table("companions"):
		var member: Dictionary = App.data_registry.get_row("companions", id)
		var button := Button.new()
		var detail := "抢修断轨、开启维修棚"
		if member.combat_role == "scout":
			detail = "侦察入口、标记图纸"
		elif member.combat_role == "medic":
			detail = "撤离治疗 ×%.2f" % float(member.job_bonus_value)
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.name = "Party_" + id
		button.text = "%s  ·  %s    %s" % ["出战中" if id in active else "休整中", member.display_name, detail]
		button.toggle_mode = true
		button.button_pressed = id in active
		button.disabled = not party.can_change_party()
		button.pressed.connect(_toggle_member.bind(id))
		party_box.add_child(button)
	_note(party_box, "点击切换出战状态。第一位队友决定武器和移速。")

func _toggle_member(id: String) -> void:
	var next: Array = App.game_state.active_companions.duplicate()
	if id in next:
		next.erase(id)
	else:
		next.append(id)
	var result: Dictionary = App.companion_service.set_party(next)
	status_label.text = "队伍已调整" if result.ok else result.error
	if result.ok:
		_checkpoint()
	_refresh()

func _refresh_quests() -> void:
	var last: Dictionary = App.game_state.get("last_exploration_result", {})
	if App.travel_service.get_current_node_id() != "old_yard":
		last = {}
	if not last.get("resources", {}).is_empty():
		_note(quest_box, App.data_registry.label("loot") % App.data_registry.describe_resources(last.resources))
	if last.get("status") == "failed":
		_note(quest_box, "队伍倒地，已返回火车。保留任务物品，可再次探索。", true)
	elif last.has("recovery"):
		var heal: Dictionary = last.recovery
		_note(quest_box, "%s  +%d  ·  生命 %d → %d" % ["苏的救治" if heal.boosted else "撤离恢复", heal.healed, heal.before, heal.after], true)
	var captions := {"locked": "未开放", "active": "进行中", "ready": "可领取", "claimed": "已领取"}
	for quest in App.quest_service.get_all_statuses():
		_note(quest_box, "%s  /  %s" % [quest.display_name, captions[quest.status]], quest.status == "ready")
		if quest.status in ["locked", "claimed"]:
			continue
		for goal in quest.objectives:
			var table := "maps" if goal.type == "travel_to_node" else "resources"
			var title: String = App.data_registry.get_row(table, goal.target_id).display_name
			_note(quest_box, "%s    %d / %d" % [title, goal.current, goal.required])
		var items: Array[String] = []
		for reward in quest.rewards:
			if reward.type == "resource":
				items.append("%s +%d" % [App.data_registry.get_row("resources", reward.target_id).display_name, reward.amount])
			else:
				items.append("解锁" + _module_names([reward.target_id]))
		_note(quest_box, "奖励  " + "、".join(items))
		if quest.status == "ready":
			_add_button(quest_box, "领取 · " + quest.display_name, _claim.bind(quest.quest_id))
		elif quest.quest_id == "quest_departure":
			_note(quest_box, "带麦去维修棚找图纸。零件不够时搜货架箱。", true)
			_add_button(quest_box, "查看铁路图", _show_page.bind("route"))
	if App.quest_service.next_step() == "install":
		for index in profile.cars.size():
			if profile.cars[index].car_type_id == "workshop":
				_add_button(quest_box, "查看工坊", _select_car.bind(index))
				break
	quest_box.add_child(HSeparator.new())

func _claim(id: String) -> void:
	var result: Dictionary = App.quest_service.claim_reward(id)
	status_label.text = "任务奖励已领取" if result.ok else result.error
	if result.ok and not result.get("already_claimed", false):
		App.sounds.play("claim")
		_checkpoint()
	_refresh()

func _open_relay() -> void:
	var result: Dictionary = App.quest_service.unlock_red_relay()
	status_label.text = "红沙中继站已开放，可以出发" if result.ok else result.error
	if result.ok:
		_checkpoint()
	_refresh()

func _refresh_debug() -> void:
	if not App.debug_available() and not App.in_debug():
		return
	var config = App.data_registry
	_add_button(debug_box, config.label("debug_exit" if App.in_debug() else "debug"), _toggle_debug)
	if not App.in_debug():
		return
	if not App.debug_available():
		return
	var row := HBoxContainer.new()
	debug_box.add_child(row)
	var picker := OptionButton.new()
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(picker)
	for id in config.get_table("resources"):
		var resource: Dictionary = config.get_row("resources", id)
		if resource.category != "quest":
			picker.add_item(resource.display_name)
			picker.set_item_metadata(picker.item_count - 1, id)
	_add_button(row, config.label("debug_add"), func(): _debug("debug_add", picker.get_selected_metadata()))
	var debug_actions := HFlowContainer.new()
	debug_box.add_child(debug_actions)
	for key in ["debug_repair", "debug_unlock", "debug_reload"]:
		if key != "debug_reload" or config.get_document("debug").allow_reload_config:
			_add_button(debug_actions, config.label(key), _debug.bind(key))

func _toggle_debug() -> void:
	if App.toggle_debug():
		preview = {}
		profile.focus_car(-1)
		profile.last_car = -1
		profile.scroll = 0
		page = "debug"
		status_label.text = ""
		_refresh()

func _debug(command: String, resource_id := "") -> void:
	var result := App.debug_command(command, resource_id)
	status_label.text = App.data_registry.label("debug_ok") if result.ok else result.error
	_refresh()
