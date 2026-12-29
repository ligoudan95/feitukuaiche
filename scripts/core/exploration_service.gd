extends RefCounted

var party = preload("res://scripts/core/companion_service.gd").new()
var registry
var inventory
var state: Dictionary

func setup(data_registry, inventory_service, game_state: Dictionary) -> void:
    registry = data_registry
    inventory = inventory_service
    state = game_state
    party.setup(registry, state)

func get_config(map_id: String) -> Dictionary:
    return registry.get_document("explorations").get("maps", {}).get(map_id, {})

func is_active() -> bool:
    return not state.get("exploration", {}).is_empty() and state.get("exploration", {}).get("status", "") == "active"

func start_exploration(map_id: String) -> Dictionary:
    if is_active():
        return {"ok": false, "error": "已有探索正在进行"}
    if String(state.get("current_node_id", "")) != map_id:
        return {"ok": false, "error": "当前火车不在该地点"}
    var config: Dictionary = get_config(map_id)
    if config.is_empty():
        return {"ok": false, "error": "探索地图不存在"}
    if not state.pending_travel.is_empty():
        return {"ok": false, "error": "请先完成旅行"}
    var has_objective: bool = inventory.get_amount(config.objective_resource_id) > 0
    for container in config.containers:
        if container.id == config.objective_container_id and not has_objective:
            var required: String = container.get("requires_companion_id", "")
            if not required.is_empty() and not state.active_companions.has(required):
                return {"ok": false, "error": "维修棚上锁，请先让%s出战" % registry.get_row("companions", required).display_name}
    var enemies: Array = []
    for enemy in config.get("enemies", []):
        var copy: Dictionary = enemy.duplicate(true)
        var enemy_config: Dictionary = registry.get_row("enemies", enemy.get("enemy_id", ""))
        copy["max_health"] = int(enemy_config.get("max_health", 1))
        copy["health"] = int(enemy_config.get("max_health", 1))
        copy["defeated"] = false
        enemies.append(copy)
    state["exploration"] = {
        "map_id": map_id,
        "status": "active",
        "temporary_inventory": {},
        "cleared_containers": [],
        "defeated_enemies": [],
        "objective_item_obtained": has_objective,
        "player_health": state.player_health,
        "enemies": enemies,
        "started_at_node": map_id
    }
    return {"ok": true, "map_id": map_id}

func get_exploration_state() -> Dictionary:
    return state.get("exploration", {})

func get_container(container_id: String) -> Dictionary:
    var config: Dictionary = get_config(String(state.get("exploration", {}).get("map_id", "")))
    for container in config.get("containers", []):
        if container.get("id", "") == container_id:
            return container
    return {}

func search_container(container_id: String) -> Dictionary:
    if not is_active():
        return {"ok": false, "error": "当前没有进行中的探索"}
    var exploration: Dictionary = state["exploration"]
    var container: Dictionary = get_container(container_id)
    if container.is_empty():
        return {"ok": false, "error": "搜刮点不存在"}
    if exploration.get("cleared_containers", []).has(container_id):
        return {"ok": false, "error": "搜刮点已经搜空"}
    var required_companion := String(container.get("requires_companion_id", ""))
    if not required_companion.is_empty() and not state.get("active_companions", []).has(required_companion):
        return {"ok": false, "error": "需要工程师在队伍中"}
    var temporary: Dictionary = exploration.get("temporary_inventory", {})
    var rewards: Dictionary = container.rewards.duplicate()
    var objective_id: String = get_config(exploration.map_id).objective_resource_id
    if exploration.objective_item_obtained:
        rewards.erase(objective_id)
    for resource_id in rewards:
        temporary[resource_id] = int(temporary.get(resource_id, 0)) + int(rewards[resource_id])
    exploration["temporary_inventory"] = temporary
    exploration["cleared_containers"].append(container_id)
    if container_id == String(get_config(exploration.get("map_id", "")).get("objective_container_id", "")):
        exploration["objective_item_obtained"] = true
    return {"ok": true, "container_id": container_id, "rewards": rewards}

func damage_enemy(enemy_instance_id: String, damage: int) -> Dictionary:
    if not is_active() or damage <= 0:
        return {"ok": false, "error": "当前无法攻击"}
    var enemies: Array = state["exploration"].get("enemies", [])
    for enemy in enemies:
        if enemy.get("id", "") != enemy_instance_id or enemy.get("defeated", false):
            continue
        enemy["health"] = max(0, int(enemy.get("health", 0)) - damage)
        if enemy["health"] <= 0:
            enemy["defeated"] = true
            state["exploration"]["defeated_enemies"].append(enemy_instance_id)
        return {"ok": true, "enemy_id": enemy_instance_id, "health": enemy["health"], "defeated": enemy["defeated"]}
    return {"ok": false, "error": "敌人不存在或已经被击败"}

func apply_player_damage(amount: int) -> Dictionary:
    if not is_active():
        return {"ok": false, "error": "当前没有进行中的探索"}
    state["exploration"]["player_health"] = max(0, int(state.exploration.player_health) - max(0, amount))
    if state["exploration"]["player_health"] <= 0:
        return fail_exploration()
    return {"ok": true, "health": state["exploration"]["player_health"]}

func extract() -> Dictionary:
    if not is_active():
        return {"ok": false, "error": "当前没有进行中的探索"}
    var exploration: Dictionary = state["exploration"]
    if not exploration.get("objective_item_obtained", false):
        return {"ok": false, "error": "还没有找到铁路图纸"}
    var deposited: Dictionary = exploration.temporary_inventory
    var result: Dictionary = inventory.deposit(deposited)
    if not result.ok:
        return result
    var recovery: Dictionary = party.recover(int(exploration.player_health))
    state.last_exploration_result = {"status": "extracted", "resources": deposited,
        "objective_item_obtained": true, "recovery": recovery}
    state.exploration = {}
    state.cleared_exploration_maps = state.get("cleared_exploration_maps", [])
    if not state.cleared_exploration_maps.has(exploration.map_id):
        state.cleared_exploration_maps.append(exploration.map_id)
    return {"ok": true, "resources": deposited, "recovery": recovery}

func fail_exploration() -> Dictionary:
    if not is_active():
        return {"ok": false, "error": "当前没有进行中的探索"}
    var exploration: Dictionary = state.exploration
    var kept := {}
    var objective_id: String = get_config(exploration.map_id).objective_resource_id
    if exploration.temporary_inventory.has(objective_id):
        kept[objective_id] = exploration.temporary_inventory[objective_id]
        var result: Dictionary = inventory.deposit(kept)
        if not result.ok:
            return result
    state.last_exploration_result = {"status": "failed", "resources": kept,
        "objective_item_obtained": exploration.objective_item_obtained}
    state.player_health = int(party.rules.max_health)
    state.exploration = {}
    return {"ok": true, "status": "failed", "kept": kept}
