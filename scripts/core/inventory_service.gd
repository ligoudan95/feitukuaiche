extends RefCounted

var registry
var state: Dictionary

func setup(data_registry, game_state: Dictionary) -> void:
    registry = data_registry
    state = game_state

func get_amount(resource_id: String) -> int:
    return int(state.get("inventory", {}).get(resource_id, 0))

func get_total_weight() -> float:
    var total := 0.0
    for resource_id in state.get("inventory", {}):
        var resource: Dictionary = registry.get_row("resources", resource_id)
        total += get_amount(resource_id) * float(resource.get("unit_weight", 0))
    return total

func can_change(resource_id: String, delta: int) -> bool:
    var resource: Dictionary = registry.get_row("resources", resource_id)
    var next_amount := get_amount(resource_id) + delta
    return not resource.is_empty() and next_amount >= 0 and next_amount <= int(resource.get("stack_limit", 0))

func add(resource_id: String, amount: int) -> Dictionary:
    if amount < 0 or not can_change(resource_id, amount):
        return {"ok": false, "error": "资源不存在或超过堆叠上限"}
    state["inventory"][resource_id] = get_amount(resource_id) + amount
    return {"ok": true, "resource_id": resource_id, "amount": amount, "new_amount": get_amount(resource_id)}

func spend(resource_id: String, amount: int) -> Dictionary:
    if amount < 0 or not can_change(resource_id, -amount):
        return {"ok": false, "error": "资源不足", "resource_id": resource_id}
    state["inventory"][resource_id] = get_amount(resource_id) - amount
    return {"ok": true, "resource_id": resource_id, "amount": amount, "new_amount": get_amount(resource_id)}

func can_afford(costs: Dictionary) -> bool:
    for resource_id in costs:
        if get_amount(resource_id) < int(costs[resource_id]):
            return false
    return true

func spend_costs(costs: Dictionary) -> Dictionary:
    if not can_afford(costs):
        return {"ok": false, "error": "资源不足"}
    for resource_id in costs:
        spend(resource_id, int(costs[resource_id]))
    return {"ok": true, "costs": costs.duplicate()}
