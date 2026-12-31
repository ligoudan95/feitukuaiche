extends Control

const Profile = preload("res://scripts/train_profile.gd")
const RailMap = preload("res://scripts/rail_map.gd")
const Panels = preload("res://scripts/train_panels.gd")
const TripPages = preload("res://scripts/trip_pages.gd")
var outlook: Control
var conversation: Control
var prepared: Dictionary = {}
var reward_id := ""
var return_page := "train"
var summary_origin := "train"
var profile: Profile
var guidance_label: Label
var status_label: Label
var resources_label: Label
var station_label: Label
var side: VBoxContainer
var selected_actor:="lead_lan"
var side_scroll: ScrollContainer
var navigation: HBoxContainer
var car_buttons: HBoxContainer
var back_button: Button
var actions: HBoxContainer
var debug_box: VBoxContainer
var travel_container: VBoxContainer
var rail_map: RailMap
var destination := ""
var route_quote: Dictionary = {}
var moving := false
var load_button: Button
var party_box: VBoxContainer
var quest_box: VBoxContainer
var page := "train"
var preview: Dictionary = {}
var economy_quote: Dictionary = {}
var economy_amount := 1
var return_scroll := 0
var return_focus := ""
var car_scroll := 0
var car_focus := ""

func _ready() -> void:
	if App.game_state.is_empty():
		App.return_to_title.call_deferred()
		return
	_build_ui()
	conversation = preload("res://scripts/dialogue_panel.gd").new()
	conversation.finished.connect(_finish_line)
	add_child(conversation)
	App.device_changed.connect(_update_guidance)
	status_label.text = App.save_notice
	App.save_notice = ""
	_restore_page()
	_refresh()

func _restore_page() -> void:
	return_page = "train"
	summary_origin = "train"
	prepared = {}
	reward_id = ""
	page = "settlement" if App.exploration_service.has_pending_settlement() else ("summary" if App.exploration_service.report_pending() else "train")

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
	load_button = Panels.button(top, "读取", _on_load)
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
	rail_map = RailMap.new()
	rail_map.name = "RailMap"
	rail_map.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(rail_map)
	outlook = preload("res://scripts/relay_outlook.gd").new()
	outlook.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(outlook)
	rail_map.selected.connect(_select_stop)
	rail_map.option_chosen.connect(_resolve_event)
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
	for item in [["station", "站台"], ["party", "队伍"], ["stock", "仓库"], ["quests", "任务"], ["route", "铁路图"]]:
		var button := Panels.button(navigation, item[1], _show_page.bind(item[0]))
		button.name = item[0]
		button.toggle_mode = true
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if App.debug_available():
		var debug := Panels.button(navigation, "调试面板", _show_page.bind("debug"))
		debug.name = "debug"
		debug.toggle_mode = true

func _update_guidance() -> void:
	if page in ["summary", "reward", "moving"]:
		return
	guidance_label.text = App.controls.hint(App.quest_service.guidance(), App.using_pad)
	if App.in_debug():
		guidance_label.text = App.data_registry.label("debug_active") + "    /    " + guidance_label.text

func _refresh() -> void:
	var train: Dictionary = App.train_service.get_train_summary()
	var pending: bool = not App.game_state.pending_travel.is_empty()
	var station: Dictionary = App.data_registry.get_row("maps", App.game_state.current_node_id)
	station_label.text = "途中  /  断轨" if pending else station.display_name + "  /  停靠"
	resources_label.text = "燃料 %d     电力 %d / %d     货币 %d     废料 %d     零件 %d" % [train.fuel_amount, train.total_power_used, train.total_power_output, App.inventory_service.get_amount("credit"), App.inventory_service.get_amount("scrap"), App.inventory_service.get_amount("mechanical_part")]
	_update_guidance()
	var cars: Array[Dictionary] = []
	var names := {}
	for id in App.data_registry.get_table("train_modules"):
		names[id] = App.data_registry.get_row("train_modules", id).display_name
	for i in App.train_service.get_cars().size():
		cars.append(App.train_service.get_car_summary(i))
	var locked: bool = pending or moving or App.exploration_service.report_pending() or App.exploration_service.has_pending_settlement()
	profile.update_train(cars, names, locked)
	if moving:
		page = "moving"
	elif pending or (page == "car" and profile.focused < 0):
		page = "event" if pending else "train"
		preview = {}
		route_quote = {}
	rail_map.visible = page in ["route", "event"]
	outlook.visible = page == "outlook"
	profile.visible = not rail_map.visible and not outlook.visible
	car_buttons.visible = profile.visible and not moving
	load_button.disabled = moving
	Panels.clear(car_buttons)
	for i in range(cars.size() - 1, -1, -1):
		var car := Panels.button(car_buttons, "%d  %s" % [i + 1, cars[i].display_name], _select_car.bind(i))
		car.toggle_mode = true
		car.button_pressed = profile.last_car == i
		car.tooltip_text = "%s  ·  车况 %d%%" % [_module_names(cars[i].installed_modules), roundi(cars[i].condition * 100)]
	if cars.size() < int(App.data_registry.get_document("train_rules").max_cars):
		Panels.button(car_buttons,"空车位  +",_economy_preview.bind("car_buy",{}))
	_add_button(car_buttons, "车头", _show_page.bind("cab"))
	if profile.focused >= 0:
		_add_button(car_buttons, "全景", _overview)
	else:
		Panels.label(car_buttons, "左右拖动查看", 14, Panels.MINT)
	for child in car_buttons.get_children():
		if child is Button:
			child.disabled = locked
	for button in navigation.get_children():
		button.disabled = locked
		button.set_pressed_no_signal(button.name == page)
	_refresh_panel()
	_focus_page.call_deferred()

func _focus_page() -> void:
	if not is_inside_tree() or get_tree().paused or moving or conversation.visible:
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus and focus.is_visible_in_tree() and not (focus is BaseButton and focus.disabled):
		return
	var candidates: Array = [rail_map.cards] if page == "event" else [side, actions, car_buttons, navigation]
	for group in candidates:
		for button in group.find_children("*", "Button", true, false):
			if button.is_visible_in_tree() and not button.disabled:
				button.grab_focus()
				return

func _refresh_panel() -> void:
	profile.selected_slot = -1
	if not preview.is_empty():
		var installed: Array = preview.before.installed_modules
		profile.selected_slot = installed.find(preview.module_id) if preview.removing else installed.size()
	profile.queue_redraw()
	Panels.clear(side)
	Panels.clear(actions)
	actions.visible = page not in ["train", "event", "moving"]
	back_button = Panels.button(actions, "返回", _back)
	back_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	back_button.text = "取消预览" if not preview.is_empty() else ("返回全景" if page == "car" else "返回")
	match page:
		"station":
			preload("res://scripts/economy_panels.gd").station(self)
		"economy_confirm":
			preload("res://scripts/economy_panels.gd").quote(self,economy_quote)
		"prepare":
			_show_preparation()
		"summary":
			_show_summary()
		"settlement":
			_show_pending_settlement()
		"reward":
			_show_reward()
		"outlook":
			TripPages.outlook(side)
			back_button.text = "返回列车"
		"moving":
			_heading(side, "列车行驶中")
			_note(side, "开往" + App.data_registry.get_row("maps", destination).display_name)
		"route":
			_show_map()
		"event":
			_show_event()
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
				_heading(side, "仓库  /  物资总重 %.1f" % train.mass.warehouse)
				Panels.stat(side,"仓容","%.2f / %.0f 千克" % [train.mass.warehouse,train.mass.capacity])
				for id in App.game_state.inventory:
					Panels.stat(side, App.data_registry.get_row("resources", id).display_name, str(App.inventory_service.get_amount(id)))
					if App.data_registry.get_row("resources",id).category not in ["quest","currency"]:
						preload("res://scripts/economy_panels.gd").operation(self,side,"丢弃一份 "+App.data_registry.get_row("resources",id).display_name,"discard",{"id":id})
		"party":
			party_box = side
			_refresh_party()
			if return_page == "prepare":
				back_button.text = "返回下车准备"
		"quests":
			quest_box = side
			_heading(side, "任务日志")
			_refresh_quests()
		"journal":
			_heading(side, "列车通讯记录")
			for id in App.dialogue.entries():
				var entry := App.dialogue.line(id, true)
				var suffix := "（已跳过）" if App.dialogue.entries()[id].skipped else ""
				var button := Panels.button(side, entry.name + suffix + "  ·  " + entry.text, conversation.present.bind(entry))
				button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			back_button.text = "返回任务日志"
		"debug":
			debug_box = side
			_refresh_debug()
		_:
			_heading(side, "停靠  /  列车整备")
			travel_container = Panels.column(side)
			_refresh_travel()
			if App.quest_service.next_step() in ["claim", "relay"]:
				_add_button(side, "前往任务领奖", _open_reward)
			if App.quest_service.next_step() == "prepare":
				_note(side, "点击亮着黄灯的工坊车厢，查看设备与解锁条件。")
			elif App.quest_service.next_step() == "install":
				_workshop_link(side)
			elif App.quest_service.next_step() == "need_engineer":
				_add_button(side, "调整出战队伍", _show_page.bind("party"))

func _finish_line(view: Dictionary, skipped: bool) -> void:
	if App.dialogue.finish(view, skipped):
		_checkpoint()
	if page == "car" and view.id == "bench_installed":
		_restore_selection.call_deferred("Remove_" + App.data_registry.get_row("maps", "red_relay").required_module_id, return_scroll)
	else:
		_focus_page.call_deferred()

func _show_page(target: String) -> void:
	if moving or not App.game_state.pending_travel.is_empty():
		return
	if page == "summary" and target != "summary":
		var result := App.dismiss_report()
		if not result.ok:
			status_label.text = result.error
	if target == "reward":
		return_page = page if page in ["quests", "summary"] else "train"
	elif target == "summary":
		if page != "reward":
			summary_origin = "quests" if page == "quests" else "train"
		return_page = summary_origin
	elif target == "party" and page != "party":
		return_page = "prepare" if page == "prepare" else "train"
	if target != "prepare":
		prepared = {}
	if target != "reward":
		reward_id = ""
	if page == "car" and target != "car":
		car_scroll = side_scroll.scroll_vertical if preview.is_empty() else return_scroll
		var current := get_viewport().gui_get_focus_owner()
		if not preview.is_empty():
			car_focus = return_focus
		elif current and current.get_parent() == side:
			car_focus = current.name
	preview = {}
	route_quote = {}
	page = target
	side_scroll.scroll_vertical = 0
	_refresh()

func _overview() -> void:
	profile.focus_car(-1)
	_show_page("train")

func _back() -> bool:
	if conversation.visible:
		conversation.finish(true)
		return true
	if page == "economy_confirm":
		economy_quote = {}
		_show_page(return_page)
		return true
	if page == "journal":
		_show_page("quests")
		return true
	if page in ["event", "moving"]:
		return false
	if page in ["party", "summary", "reward"] and return_page != "train":
		var target := return_page
		return_page = "train"
		_show_page(target)
		return true
	if page in ["prepare", "summary", "reward", "outlook"]:
		_overview()
		return true
	if not route_quote.is_empty():
		_show_page("route")
		rail_map.stops[destination].grab_focus()
	elif not preview.is_empty():
		preview = {}
		_refresh_panel()
		_restore_selection.call_deferred(return_focus, return_scroll)
	elif page != "car" and profile.focused >= 0:
		_show_page("car")
		_restore_selection.call_deferred(car_focus, car_scroll)
	elif page != "train":
		_overview()
	else:
		return false
	return true

func _restore_selection(button_name: String, offset: int) -> void:
	if conversation.visible or page != "car" or not preview.is_empty():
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
	var gate: Dictionary = App.quest_service.relay_status()
	if profile.cars[index].car_type_id == "workshop" and not gate.installed and not gate.unlocked:
		conversation.present(App.dialogue.line("workshop_visit"))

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
			var duty := "已指派" if App.game_state.economy.jobs.get(role) == id else "未指派"
			_add_button(side, "%s  ·  %s  /  %s" % [position_name, member.display_name, duty], _economy_preview.bind("job",{"id":"" if App.game_state.economy.jobs.get(role) == id else id,"role":role}))

func _refresh_travel() -> void:
	var current: String = App.travel_service.get_current_node_id()
	if current == "red_relay":
		_note(travel_container, "红沙中继站  /  DEMO 终点", true)
		if App.quest_service.next_step() == "finish":
			_add_button(travel_container, "回看红沙预告", _show_page.bind("outlook"))
		return
	if current == "old_yard":
		_show_relay_gate(travel_container)
	for route in App.travel_service.get_available_destinations():
		_route_button(travel_container, route)
	_add_exploration_entry(current)

func _show_relay_gate(parent: Container) -> void:
	var gate: Dictionary = App.quest_service.relay_status()
	if not gate.unlocked:
		if gate.ok:
			_add_button(parent, "开放红沙中继站", _open_relay)
		else:
			_note(parent, gate.error, true)

func _route_button(parent: Container, route: Dictionary) -> void:
	var caption := "前往%s  ·  查看路线" % route.display_name
	var button := Panels.button(parent, caption, _prepare_route.bind(route.destination_id))
	button.disabled = not route.blocked_reason.is_empty()
	if button.disabled:
		_note(parent, route.blocked_reason, true)

func _select_stop(id: String) -> void:
	if page != "route":
		return
	destination = id
	route_quote = {}
	side_scroll.scroll_vertical = 0
	_refresh_panel()

func _show_map() -> void:
	var current: String = App.travel_service.get_current_node_id()
	if destination.is_empty():
		var available: Array = App.travel_service.get_available_destinations()
		destination = available[0].destination_id if not available.is_empty() else current
		if current == "old_yard":
			destination = "red_relay"
	rail_map.show_map(destination, current, App.game_state.unlocked_nodes, App.data_registry.get_document("routes").routes)
	back_button.text = "返回列车" if route_quote.is_empty() else "取消发车"
	var stop: Dictionary = App.data_registry.get_row("maps", destination)
	if destination == current:
		_heading(side, stop.display_name + "  /  当前站")
		_note(side, "列车已停靠。请选相邻站点，或返回列车整备。")
		return
	var route: Dictionary = App.travel_service.preview_route(destination) if route_quote.is_empty() else route_quote
	_heading(side, ("线路  /  " if route_quote.is_empty() else "行车准备  /  ") + stop.display_name)
	if destination == "old_yard":
		_note(side, "搜刮点  ·  铁路图纸、机械零件与补给")
	elif destination == "red_relay":
		_note(side, "主线终点  ·  抵达后领取「红沙来讯」奖励")
	if not route.ok:
		if destination == "red_relay" and current == "old_yard":
			_show_relay_gate(side)
		elif destination == "red_relay":
			_note(side, "请先抵达旧货场，寻图领奖并安装拆解台。", true)
		else:
			_note(side, route.error, true)
		return
	Panels.stat(side, "距离", "%.1f 公里" % route.distance_km)
	Panels.stat(side, "路线风险", "%.0f%%" % (route.risk * 100))
	Panels.stat(side, "本段燃料", "消耗 %d" % route.fuel_cost)
	Panels.stat(side, "运输总重", "%.2f 千克" % route.transport_weight)
	if route.ticket_covered > 0:
		Panels.stat(side, "车票补差", str(route.ticket_covered))
	if current == "ash_station" and destination == "old_yard":
		_note(side,"旧货场返站估计 %d 油，满载上限 %d 油，到站按实际载重重新报价。" % [route.return_fuel_current,route.return_fuel_full])
	if route.can_afford_fuel:
		Panels.stat(side, "剩余燃料", "%d → %d" % [route.current_fuel, route.current_fuel - route.tank_cost])
	if not route.event_id.is_empty():
		_note(side, "必遇  ·  " + route.event_name, true)
		if route.observer_id == "scout_ren":
			_note(side,"任的观察岗报告  ·  额外燃料上限 %d" % route.max_extra_fuel)
	else:
		_note(side, "本段无铁路事件，确认后直接到站。")
	if route_quote.is_empty():
		_route_button(side, route)
		return
	var party: Array[String] = []
	for id in route.party:
		party.append(App.data_registry.get_row("companions", id).display_name)
	_note(side, "同行  ·  " + "、".join(party))
	for option in route.options:
		var text := "%s  ·  %s" % [option.display_name, RailMap.impact(option)]
		if not option.blocked_reason.is_empty():
			text += "  /  " + option.blocked_reason
		_note(side, text, not option.blocked_reason.is_empty())
	if not route.blocked_reason.is_empty():
		_note(side, route.blocked_reason, true)
		return
	var confirm := Panels.button(actions, "确认发车", _start_travel.bind(route_quote))
	confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	confirm.add_theme_color_override("font_color", Panels.GOLD)

func _prepare_route(id: String) -> void:
	if page not in ["train", "route"] or not App.game_state.pending_travel.is_empty():
		return
	destination = id
	var route: Dictionary = App.travel_service.preview_route(id)
	if not route.ok:
		status_label.text = route.error
		return
	page = "route"
	route_quote = route
	side_scroll.scroll_vertical = 0
	_refresh()
	back_button.grab_focus()
	if id == "old_yard":
		conversation.present(App.dialogue.line("yard_route"))

func _show_event() -> void:
	var travel: Dictionary = App.game_state.pending_travel
	var event: Dictionary = App.travel_service.get_pending_event()
	rail_map.show_event(travel, event.display_name, App.travel_service.get_event_options())
	_heading(side, event.display_name)
	_note(side, "%s → %s" % [App.data_registry.get_row("maps", travel.from_node).display_name, App.data_registry.get_row("maps", travel.to_node).display_name])
	_note(side, event.description_text)
	Panels.stat(side, "本段已扣燃料", str(travel.fuel_cost))
	Panels.stat(side, "可用燃料", str(App.game_state.train.fuel_amount))
	_note(side, "处理时间仅供参考。途中不能更换队员或改造列车。", true)

func _add_exploration_entry(current_id: String) -> void:
	if current_id != "old_yard" or not App.game_state.get("pending_travel", {}).is_empty() or App.exploration_service.is_active():
		return
	_add_button(travel_container, "进入旧货场  ·  下车准备", _show_page.bind("prepare"))

func _show_preparation() -> void:
	prepared = App.exploration_service.preparation(App.game_state.current_node_id)
	TripPages.preparation(side, prepared)
	var model=App.companion_service.model
	_note(side,"携行 %.2f / %.1f kg"%[model.weight(prepared.carry)/1000.0,model.capacity()/1000.0])
	for key in ["ammo","medical_supply"]:
		var line:=Panels.row(side)
		Panels.label(line,"%s × %d"%[App.data_registry.get_row("resources",key).display_name,prepared.carry[key]]).size_flags_horizontal=Control.SIZE_EXPAND_FILL
		for count in ([-10,-1,1,10] if key=="ammo" else [-1,1]):
			_add_button(line,"%+d"%count,_crew_op.bind(model.adjust.bind(key,count)))
	back_button.text = "取消下车"
	_add_button(actions, "调整出战队伍", _show_page.bind("party"))
	var enter := Panels.button(actions, "确认下车", _enter_exploration.bind(prepared))
	enter.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	enter.disabled = not prepared.ok

func _enter_exploration(plan: Dictionary) -> void:
	if not is_inside_tree() or page != "prepare" or not is_same(plan, prepared):
		return
	prepared = {}
	var result: Dictionary = App.enter_exploration(plan.map_id, plan)
	if not result.get("ok", false):
		status_label.text = "进入失败  %s" % result.get("error", "未知错误")
		_refresh_panel()

func _show_summary() -> void:
	TripPages.summary(side, App.game_state.last_exploration_result)
	guidance_label.text = "本次探索已结算，可在任务日志回看。"
	back_button.text = "返回日志" if return_page == "quests" else "返回列车"
	if App.game_state.current_node_id != "old_yard":
		return
	match App.quest_service.next_step():
		"claim":
			_add_button(actions, "前往任务领奖", _open_reward)
		"install":
			_workshop_link(actions)
		"open", "travel":
			_add_button(actions, "查看铁路图", _show_page.bind("route"))
		"parts":
			_add_button(actions, "继续找零件", _show_page.bind("prepare"))
		_:
			_add_button(actions, "继续寻图", _show_page.bind("prepare"))

func _show_pending_settlement() -> void:
	var pending: Dictionary = App.exploration_service.pending_settlement()
	_heading(side, "结算待选")
	_note(side, "本次结算超过列车仓容。请确认放弃超出的物资，确认后才会写入本次结果。")
	for id in pending.get("overflow", {}):
		var row: Dictionary = App.data_registry.get_row("resources", id)
		_note(side, "放弃 %s × %d" % [row.get("display_name", id), int(pending.overflow[id])])
	back_button.text = "返回结算待选"
	_add_button(actions, "确认结算并放弃超出物资", _resolve_pending_settlement)

func _resolve_pending_settlement() -> void:
	var result: Dictionary = App.resolve_pending_settlement()
	if result.ok:
		page = "summary"
		_refresh()
	else:
		status_label.text = result.get("error", "结算失败")

func _open_reward() -> void:
	for quest in App.quest_service.get_all_statuses():
		if quest.status == "ready":
			reward_id = quest.quest_id
			_show_page("reward")
			return

func _show_reward() -> void:
	var quest: Dictionary = App.quest_service.get_quest_status(reward_id)
	if not quest.ok or quest.status != "ready":
		_note(side, "本次奖励不可领取，请查看任务日志。", true)
		return
	TripPages.reward(side, quest)
	guidance_label.text = "核对奖励，确认领取后将自动保存。" if not App.in_debug() else App.data_registry.label("debug_active")
	back_button.text = "取消领取"
	_add_button(actions, "领取 · " + quest.display_name, _claim.bind(reward_id))

func _start_travel(quote: Dictionary) -> void:
	if page != "route" or route_quote.is_empty() or not is_same(quote, route_quote):
		return
	route_quote = {}
	var result: Dictionary = App.travel_service.start_travel(quote.destination_id, quote)
	if result.ok:
		# Save the committed trip first. Resuming never replays the departure tween.
		status_label.text = "已发车，本段消耗 %d 燃料" % quote.fuel_cost
		_checkpoint()
		moving = true
		profile.focus_car(-1)
		profile.scroll = 0
		_refresh()
		station_label.text = "行驶中"
		guidance_label.text = "前往" + quote.display_name
		var motion := create_tween().set_pause_mode(Tween.TWEEN_PAUSE_BOUND)
		profile.set_departure_progress(0.0)
		motion.tween_method(profile.set_departure_progress, 0.0, 1.0, 0.75).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		await motion.finished
		moving = false
		if not App.unsaved and not App.in_debug():
			status_label.text = "前方断轨，请选择处理方式" if result.status == "event_pending" else "列车抵达" + quote.display_name
		_arrive_or_stop()
	else:
		status_label.text = result.error
		_refresh()

func _resolve_event(option_id: String, travel_id: String) -> void:
	if page != "event":
		return
	var result: Dictionary = App.travel_service.resolve_pending_event(option_id, travel_id)
	if result.ok:
		status_label.text = "铁路已通，列车抵达" + App.data_registry.get_row("maps", App.game_state.current_node_id).display_name
		_checkpoint()
		_arrive_or_stop()
	else:
		status_label.text = result.error
		_refresh()

func _arrive_or_stop() -> void:
	destination = ""
	page = "train"
	profile.focus_car(-1)
	side_scroll.scroll_vertical = 0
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
	preload("res://scripts/economy_panels.gd").car(self,car)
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
	preview["transaction"] = App.economy_service.preview("refit",{"car_id":App.train_service.get_car(profile.focused).instance_id,"id":id,"removing":removing})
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
		_note(side, "安装后可切换供电并制造弹药。" if id == "ammo_bench" else "吊机维修功能尚未开放。")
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
		_note(side, "安装后保持停机，可通过启动预览确认分时供电。", true)
	if preview.locked and not removing:
		Panels.button(actions, "查看解锁任务", _show_page.bind("quests")).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	elif preview.ok:
		var confirm := Panels.button(actions, "确认拆除" if removing else "确认安装", _commit.bind(preview))
		confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		confirm.add_theme_color_override("font_color", Panels.GOLD if removing else Panels.MINT)

func _commit(quote: Dictionary) -> void:
	if preview.is_empty() or not is_same(quote, preview) or page != "car":
		return
	var result: Dictionary = App.economy_service.commit(quote.transaction)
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
	if result.ok and not quote.removing and not App.quest_service.relay_status().unlocked and quote.module_id == App.data_registry.get_row("maps", "red_relay").required_module_id:
		conversation.present(App.dialogue.line("bench_installed"))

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
		_restore_page()
		destination = ""
		route_quote = {}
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
	_heading(party_box, "出战 %d / %d    生命 %d / %d" % [active.size(), party.rules.max_active, App.game_state.crew.lead_lan.health, party.model.maximum("lead_lan")])
	for id in App.data_registry.get_table("companions"):
		var member: Dictionary = App.data_registry.get_row("companions", id)
		var button := Button.new()
		var detail := "抢修断轨、开启维修棚"
		if member.combat_role == "scout":
			detail = "侦察入口、标记敌人"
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
	_note(party_box, "点击切换出战状态。林岚固定出战，选择成员查看装备和伤势。")

	var model=party.model
	var names:=Panels.row(party_box)
	for who in model.IDS:
		var pick:=Panels.button(names,model.row(who).display_name,_select_actor.bind(who))
		pick.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		pick.disabled=selected_actor==who
	var id:=selected_actor
	var data: Dictionary=App.game_state.crew[id]
	var stats: Dictionary=model.stats(id)
	var skill: Dictionary=model.skills[stats.skill]
	var injury: String={"well":"健康","light":"轻伤","heavy":"重伤"}[data.injury]
	_heading(party_box,"%s   %d / %d    %s"%[model.row(id).display_name,data.health,stats.max_health,injury])
	_note(party_box,"%s · 冷却 %s 秒    %s"%[skill.label,model.row(id).skill_cooldown_seconds, _gear_text(stats,model.capacity())])
	var perks=model.perks
	var learned:bool=model.upgraded()
	match id:
		"lead_lan":
			_note(party_box,"掩护 %.0f → %.0f 米，降低 %.0f%% 伤害，受击仍会中断救援。%s"%[skill.radius,skill.radius+perks.gesture_m,skill.armor*100,"调车手势已解锁" if learned else "寻图领奖后扩大范围"])
		"engineer_mai":
			_note(party_box,"架设 %.1f → %.1f 秒 · %s，可在工坊重选专长。"%[skill.cast,perks.fast_cast if learned and App.game_state.growth.choice == "fast" else skill.cast,("材料回收已选择" if App.game_state.growth.choice == "recycle" else "快速架设已选择") if learned else "寻图领奖后解锁"])
		"scout_ren":
			_note(party_box,"标记保留最后观察点，作为默认集火目标。无增伤。")
		"medic_su":
			_note(party_box,"群体治疗 %d · 本次停靠剩余 %d 次，无法复活。"%[skill.hp,App.game_state.visit.charges])
	if data.injury!="well":
		if data.injury=="heavy":
			_add_button(party_box,"免费包扎 · 恢复行动",_crew_op.bind(model.treat.bind(id,true)))
		_add_button(party_box,"用药治愈 · %d 份"%[model.rules.heavy_cost if data.injury=="heavy" else model.rules.light_cost],_crew_op.bind(model.treat.bind(id,false)))
	if App.game_state.current_node_id=="ash_station" and id=="lead_lan":
		_add_button(party_box,"归还开锁器" if App.game_state.gear.has("loan_pick") else "免费借用并装备开锁器",_crew_op.bind(model.loan))
	for slot in model.SLOTS:
		var key:String=data[slot]
		var desc:String={"weapon":"武器","armor":"防具","tool":"工具"}[slot]
		var title:String=model.item(key).get("display_name","空")
		var line:=Panels.row(party_box)
		Panels.label(line,desc+"   "+title).size_flags_horizontal=Control.SIZE_EXPAND_FILL
		if key!="":
			_add_button(line,"卸下",_crew_op.bind(model.assign.bind(id,slot,"")))
		for uid in App.game_state.gear:
			var item:Dictionary=model.item(uid)
			if item.slot!=slot or key==uid or App.game_state.gear[uid].bound not in ["",id]:
				continue
			var preview_item:Dictionary=model.preview(id,slot,uid)
			var owner:="仓库"
			for member in model.IDS:
				if App.game_state.crew[member][slot]==uid:
					owner=model.row(member).display_name
			var candidate:=Panels.button(party_box,"装备 %s  ·  来自%s"%[item.display_name,owner],_crew_op.bind(model.assign.bind(id,slot,uid)))
			candidate.disabled=preview_item.has("error")
			_note(party_box,preview_item.error if candidate.disabled else _gear_text(preview_item,preview_item.capacity))
	if active.size()<party.rules.max_active:
		for who in model.IDS.slice(1):
			if who not in active and model.available(who):
				_add_button(party_box,"补齐队伍 · "+model.row(who).display_name,_toggle_member.bind(who))
				break
	else:
		for who in model.IDS.slice(1):
			if who not in active and model.available(who):
				for seat in active.size():
					var ids:=active.duplicate()
					ids[seat]=who
					_add_button(party_box,"用%s替换%s"%[model.row(who).display_name,model.row(active[seat]).display_name],_replace_members.bind(ids))

func _gear_text(stats:Dictionary,capacity:int)->String:
	var w:Dictionary=stats.gun
	var text:="%.2f 米/秒 · 减伤 %d%% · 背包 %.1f kg"%[stats.speed/App.data_registry.get_document("explorations").settings.pixels_per_meter,roundi(stats.armor*100),capacity/1000.0]
	if not w.is_empty():
		text+="\n%s  %s伤害 %s · 间隔 %ss · %sm · %s 发 · 换弹 %ss"%[w.display_name,"全片" if w.id=="shotgun_basic" else "",w.damage,w.fire_interval_seconds,w.range_meters,w.magazine_size,w.reload_seconds]
	return text

func _select_actor(id:String)->void:
	selected_actor=id
	_refresh_panel()

func _crew_op(action:Callable)->void:
	var message:String=action.call()
	var offset:=side_scroll.scroll_vertical
	status_label.text=message if message!="" else "整备已更新"
	if message=="":
		_checkpoint()
	_refresh()
	side_scroll.set_deferred("scroll_vertical",offset)

func _replace_members(ids:Array)->void:
	var result:Dictionary=App.companion_service.set_party(ids)
	status_label.text="队伍已调整" if result.ok else result.error
	if result.ok:
		_checkpoint()
	_refresh()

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

func _workshop_link(parent: Container) -> void:
	for index in profile.cars.size():
		if profile.cars[index].car_type_id == "workshop":
			_add_button(parent, "查看工坊", _select_car.bind(index))
			return

func _refresh_quests() -> void:
	if not App.dialogue.entries().is_empty():
		_add_button(quest_box, "查看通讯记录", _show_page.bind("journal"))
	if not App.game_state.get("last_exploration_result", {}).is_empty():
		_add_button(quest_box, "回看上次结算", _show_page.bind("summary"))
	var captions := {"locked": "未开放", "active": "进行中", "ready": "可领取", "claimed": "已领取"}
	for quest in App.quest_service.get_all_statuses():
		_note(quest_box, "%s  /  %s" % [quest.display_name, captions[quest.status]], quest.status == "ready")
		if quest.status in ["locked", "claimed"]:
			continue
		for goal in quest.objectives:
			var table := "maps" if goal.type == "travel_to_node" else "resources"
			var title: String = App.data_registry.get_row(table, goal.target_id).display_name
			_note(quest_box, "%s    %d / %d" % [title, goal.current, goal.required])
		_note(quest_box, "奖励  " + TripPages.reward_text(quest))
		if quest.status == "ready":
			_add_button(quest_box, "前往任务领奖", _open_reward)
		elif quest.quest_id == "quest_departure":
			var step: String = App.quest_service.next_step()
			if step == "need_engineer":
				_add_button(quest_box, "调整出战队伍", _show_page.bind("party"))
			elif step in ["enter", "parts"]:
				_add_button(quest_box, "下车准备", _show_page.bind("prepare"))
			else:
				_add_button(quest_box, "查看铁路图", _show_page.bind("route"))
	if App.quest_service.next_step() == "install":
		_workshop_link(quest_box)
	quest_box.add_child(HSeparator.new())

func _claim(id: String) -> void:
	if page != "reward" or reward_id != id:
		return
	var result: Dictionary = App.quest_service.claim_reward(id)
	if not result.ok:
		status_label.text = result.error
		return
	reward_id = ""
	status_label.text = "任务奖励已领取"+ (" · 调车手势与快速架设已解锁，可在队伍页预览，再下车试用。" if id=="quest_departure" else "")
	if not result.get("already_claimed", false):
		App.sounds.play("claim")
		_checkpoint()
	_show_page("outlook" if id == "quest_red_relay" else "quests")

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
		destination = ""
		status_label.text = ""
		_refresh()

func _debug(command: String, resource_id := "") -> void:
	var result := App.debug_command(command, resource_id)
	status_label.text = App.data_registry.label("debug_ok") if result.ok else result.error
	_refresh()

func _economy_preview(action: String, args: Dictionary = {}) -> void:
	return_page = page
	var selected: Dictionary = args.duplicate(true)
	if action in ["buy","sell","fuel"]: selected.amount = economy_amount
	economy_quote = App.economy_service.preview(action,selected)
	_show_page("economy_confirm")

func _economy_commit(quote: Dictionary) -> void:
	if page != "economy_confirm" or quote != economy_quote: return
	var result: Dictionary = App.economy_service.commit(quote)
	status_label.text = "办理完成" if result.ok else result.error
	if result.ok: _checkpoint()
	economy_quote = {}
	_show_page(return_page)
