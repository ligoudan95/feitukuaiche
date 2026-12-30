extends RefCounted

const Panels = preload("res://scripts/train_panels.gd")

static func note(parent: Container, message: String, highlight := false) -> void:
	var label := Panels.label(parent, message, 16, Panels.GOLD if highlight else Panels.PAPER)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

static func preparation(side: Container, plan: Dictionary) -> void:
	Panels.label(side, "旧货场  /  下车准备", 21, Panels.GOLD)
	var names: Array[String] = ["林岚"]
	for id in plan.members:
		names.append(App.data_registry.get_row("companions", id).display_name)
	Panels.stat(side, "出战顺序", "、".join(names))
	Panels.stat(side, "林岚武器", plan.weapon)
	Panels.stat(side, "生命", "%d / %d" % [plan.health, plan.max_health])
	Panels.stat(side, "可用弹药", str(plan.ammo))
	var info:=PackedStringArray()
	for id in plan.layout.magazines:
		info.append("%s %d"%[App.companion_service.model.row(id).display_name,plan.layout.magazines[id]])
	note(side,"弹匣  "+" · ".join(info)+"  /  共享 %d"%plan.layout.reserve)
	if not plan.unlock and not plan.has_objective:
		note(side,"缺开锁资格，可先普通搜刮。回车换麦，或在灰烬站借开锁器。",true)
	side.add_child(HSeparator.new())
	if not plan.can_fire:
		note(side, App.data_registry.label("no_ammo"), true)
	if not plan.ok:
		note(side, plan.error, true)
	elif plan.has_objective:
		note(side, "铁路图纸已带回。可搜集补给后从西侧入口撤离。")
	else:
		note(side, "前往东南维修棚，按住互动键开启金色锁箱。可从西侧车门提前撤离。")
	if not plan.scout_hint.is_empty() and not plan.has_objective:
		note(side, plan.scout_hint, true)
	note(side,App.hint("controls"))
	var orders:=PackedStringArray()
	for key in App.controls.config.commands:
		var token:String=App.controls.config.commands[key][int(App.using_pad)]
		orders.append(App.ControlSettings.caption(token)+" "+App.ControlSettings.ORDERS[key])
	note(side,"小队指令   "+("LT + " if App.using_pad else "")+" / ".join(orders))
	if App.in_debug():
		note(side, App.data_registry.label("debug_active"))
	else:
		note(side, "确认后保存整备进度。未结算时退出，将回到下车前。")

static func summary(side: Container, result: Dictionary) -> void:
	var failed: bool = result.get("status") == "failed"
	var report: Dictionary = result.get("report", {})
	var location: String = App.data_registry.get_row("maps", report.get("map_id", "old_yard")).display_name
	Panels.label(side, location + ("  /  倒地回车" if failed else "  /  撤离成功"), 21, Panels.GOLD)
	var kept: Dictionary = result.get("resources", {})
	if kept.is_empty():
		note(side, "本次没有新增入库物资。")
	else:
		note(side, "已入库  ·  " + App.data_registry.describe_resources(kept))
	for id in report.get("members",{}):
		var a:Dictionary=report.members[id]
		Panels.stat(side,App.companion_service.model.row(id).display_name,"生命 %d · %s · 耗弹 %d"%[a.health,{"well":"健康","light":"轻伤","heavy":"重伤，需包扎"}[a.injury],a.spent])
	if not report.is_empty():
		if not report.lost.is_empty():
			note(side, "未带回  ·  " + App.data_registry.describe_resources(report.lost), true)
		Panels.stat(side, "消耗弹药", "%d 发" % report.ammo_spent)
		if failed:
			Panels.stat(side, "回车生命", str(report.health))
	if result.has("recovery"):
		var heal: Dictionary = result.recovery
		Panels.stat(side, "苏的救治" if heal.boosted else "撤离恢复", "%d → %d  (+%d)" % [heal.before, heal.after, heal.healed])
	side.add_child(HSeparator.new())
	var quest: Dictionary = App.quest_service.get_quest_status("quest_departure")
	if quest.status == "ready":
		note(side, "寻图目标已达成。领取任务奖励后解锁拆解台。", true)
	elif quest.status == "active":
		for goal in quest.objectives:
			if goal.type == "obtain_resource" and goal.required > goal.current:
				var resource: String = App.data_registry.get_row("resources", goal.target_id).display_name
				Panels.stat(side, resource, "还缺 %d" % (goal.required - goal.current), Panels.GOLD)
	else:
		note(side, "寻图奖励已领取。")

static func reward_text(quest: Dictionary) -> String:
	var items: Array[String] = []
	for reward in quest.rewards:
		if reward.type == "resource":
			items.append("%s +%d" % [App.data_registry.get_row("resources", reward.target_id).display_name, reward.amount])
		else:
			items.append("解锁" + App.data_registry.get_row("train_modules", reward.target_id).display_name)
	return "、".join(items)

static func reward(side: Container, quest: Dictionary) -> void:
	Panels.label(side, "任务奖励  /  " + quest.display_name, 20, Panels.GOLD)
	note(side, "目标已完成，确认后奖励将存入列车。")
	side.add_child(HSeparator.new())
	for item in quest.rewards:
		if item.type == "resource":
			var amount: int = App.inventory_service.get_amount(item.target_id)
			Panels.stat(side, App.data_registry.get_row("resources", item.target_id).display_name, "%d → %d" % [amount, amount + item.amount])
		else:
			Panels.stat(side, "解锁设备", App.data_registry.get_row("train_modules", item.target_id).display_name)

static func outlook(side: Container) -> void:
	Panels.label(side, "红沙来讯  /  下一段旅程", 21, Panels.GOLD)
	note(side, "红沙中继站收到了远方的呼叫。山口另一侧，信号塔的灯还亮着。")
	side.add_child(HSeparator.new())
	Panels.stat(side, "前方风险", "沙暴干扰信号", Panels.GOLD)
	Panels.stat(side, "车厢升级预告", App.data_registry.get_row("train_modules", "radio_terminal").display_name)
	note(side, "本次 DEMO 到此结束。返回列车后仍可查看任务记录。")
