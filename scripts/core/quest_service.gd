extends RefCounted

var registry
var definitions: Dictionary
var inventory
var state: Dictionary
var travel

func setup(data_registry, inventory_service, game_state: Dictionary, travel_service) -> void:
    registry = data_registry
    definitions = registry.get_document("quests").quests
    inventory = inventory_service
    state = game_state
    travel = travel_service

# Only activation and claims are permanent. Recompute readiness after any spend or load.
func get_quest_status(id: String) -> Dictionary:
    if not definitions.has(id):
        return {"ok": false, "error": "任务不存在"}
    var definition: Dictionary = definitions[id]
    var status: String = state.quests.get(id, {}).get("status", "locked")
    var progress: Array[Dictionary] = []
    if status == "active":
        status = "ready"
        for goal in definition.objectives:
            var current := 0
            if goal.type == "travel_to_node":
                current = int(state.visited_nodes.has(goal.target_id))
            else:
                current = inventory.get_amount(goal.target_id)
            if current < int(goal.amount):
                status = "active"
            progress.append({"type": goal.type, "target_id": goal.target_id,
                "current": mini(current, int(goal.amount)), "required": int(goal.amount)})
    return {"ok": true, "quest_id": id, "display_name": definition.display_name,
        "status": status, "objectives": progress, "rewards": definition.rewards.duplicate(true)}

func get_all_statuses() -> Array[Dictionary]:
    var results: Array[Dictionary] = []
    for id in definitions:
        results.append(get_quest_status(id))
    return results

func claim_reward(id: String) -> Dictionary:
    var quest := get_quest_status(id)
    if not quest.ok:
        return quest
    if quest.status == "claimed":
        return {"ok": true, "already_claimed": true}
    if quest.status != "ready":
        return {"ok": false, "error": "任务目标尚未完成"}
    if not state.get("exploration", {}).is_empty() or not state.pending_travel.is_empty():
        return {"ok": false, "error": "请先返回火车"}
    var amounts := {}
    var modules: Array = state.unlocked_modules.duplicate()
    for reward in quest.rewards:
        var target: String = reward.target_id
        match reward.type:
            "resource":
                amounts[target] = int(amounts.get(target, 0)) + int(reward.amount)
            "unlock_module":
                if registry.get_row("train_modules", target).is_empty():
                    return {"ok": false, "error": "奖励模块不存在"}
                if not modules.has(target):
                    modules.append(target)
            _:
                return {"ok": false, "error": "奖励类型无效"}
    var change:Dictionary=inventory.calculate(state.inventory,amounts)
    if not change.ok:return change
    var candidate:Dictionary=state.duplicate(true)
    candidate.inventory=change.inventory
    var mass_error: String = preload("res://scripts/core/economy_policy.gd").fits(registry,candidate)
    if not mass_error.is_empty(): return {"ok":false,"error":mass_error}
    candidate.unlocked_modules=modules
    candidate.quests[id]={"status":"claimed","claimed_at_node":state.current_node_id}
    for next_id in definitions[id].unlocks:
        if not candidate.quests.has(next_id):candidate.quests[next_id]={"status":"active"}
    if state.has("crew"):
        candidate.growth=preload("res://scripts/core/growth_policy.gd").apply(registry,candidate)
    var expected:={"inventory":state.inventory,"unlocked_modules":state.unlocked_modules,"quests":state.quests,"growth":state.growth}
    var changes:={"inventory":candidate.inventory,"unlocked_modules":candidate.unlocked_modules,"quests":candidate.quests,"growth":candidate.growth}
    var tx=preload("res://scripts/core/transaction_service.gd").new(state)
    var request:Dictionary=tx.prepare("quest/"+id,expected,changes,{"rewards":quest.rewards})
    if not request.ok:return request
    return tx.commit(request.id)

func unlock_red_relay() -> Dictionary:
    if state.unlocked_nodes.has("red_relay"):
        return {"ok": true, "already_unlocked": true}
    var check: Dictionary = travel.unlock_check("red_relay")
    if not check.ok:
        return check
    state.unlocked_nodes.append("red_relay")
    return {"ok": true}

func relay_status() -> Dictionary:
    var result: Dictionary = travel.unlock_check("red_relay")
    var module_id: String = registry.get_row("maps", "red_relay").required_module_id
    result.installed = travel.has_installed_module(module_id)
    result.unlocked = state.unlocked_nodes.has("red_relay")
    return result

func guidance() -> String:
    var step := next_step()
    if step == "commission": return "在工坊启动拆解台，并完成首次调试后开放红沙"
    if step == "event":
        return registry.label(step)
    if state.get("last_exploration_result", {}).get("report", {}).get("unread", false):
        return registry.label("unread")
    if step in ["prepare", "travel"] or (step == "need_engineer" and travel.get_current_node_id() == "ash_station"):
        var route: Dictionary = travel.preview_route("red_relay" if step == "travel" else "old_yard")
        if route.ok and not route.can_afford_fuel:
            return registry.label("fuel_gap").format({"station": route.display_name, "count": route.fuel_cost - route.current_fuel})
    if step in ["prepare","enter"] and state.has("crew") and not preload("res://scripts/core/crew_model.gd").new(registry,state).can_unlock():
        return registry.label("need_engineer")
    if step == "install":
        var module: String = registry.get_row("maps", "red_relay").required_module_id
        var costs: Dictionary = travel.train.get_module_cost(module)
        var shortfall := {}
        for id in costs:
            var gap: int = costs[id] - inventory.get_amount(id)
            if gap > 0:
                shortfall[id] = gap
        if not shortfall.is_empty():
            return registry.label("refit_gap").format({"items": registry.describe_resources(shortfall)})
        if state.unlocked_nodes.has("red_relay"):
            return registry.label("reinstall")
    if step == "parts":
        for goal in get_quest_status("quest_departure").objectives:
            if goal.target_id != "mechanical_part" or goal.current >= goal.required:
                continue
            var yard: Dictionary = registry.get_document("explorations").maps.old_yard
            for box in yard.containers:
                if box.id not in state.get("visit",{}).get("opened",[]) and box.rewards.get(goal.target_id, 0) > 0 and box.requires_companion_id.is_empty():
                    return registry.label("parts_gap").format({"box": box.display_name, "count": goal.required - goal.current})
    return registry.label(step)

func next_step() -> String:
    if not state.pending_travel.is_empty():
        return "event"
    if travel.get_current_node_id() == "red_relay":
        return "finish" if get_quest_status("quest_red_relay").status == "claimed" else "relay"
    var departure := get_quest_status("quest_departure")
    if departure.status == "ready":
        return "claim"
    if departure.status == "claimed":
        var gate := relay_status()
        if not gate.installed:
            return "install"
        if not state.economy.commissioned: return "commission"
        return "travel" if gate.unlocked else "open"
    var yard: Dictionary = registry.get_document("explorations").maps.old_yard
    if travel.get_current_node_id() == "ash_station":
        return "prepare"
    return "parts" if inventory.get_amount(yard.objective_resource_id) > 0 else "enter"
