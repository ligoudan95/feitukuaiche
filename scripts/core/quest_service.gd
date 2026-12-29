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
    var deposit: Dictionary = inventory.deposit(amounts)
    if not deposit.ok:
        return deposit
    state.unlocked_modules = modules
    state.quests[id] = {"status": "claimed", "claimed_at_node": state.current_node_id}
    for next_id in definitions[id].unlocks:
        if not state.quests.has(next_id):
            state.quests[next_id] = {"status": "active"}
    return {"ok": true, "rewards": quest.rewards}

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
