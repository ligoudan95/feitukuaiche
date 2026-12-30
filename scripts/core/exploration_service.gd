extends RefCounted

const REPORT_VERSION := 1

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

func check_entry(map_id: String) -> Dictionary:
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
    return {"ok": true, "has_objective": has_objective}

func start_exploration(map_id: String) -> Dictionary:
    var entry := check_entry(map_id)
    if not entry.ok:
        return entry
    var config := get_config(map_id)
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
        "objective_item_obtained": entry.has_objective,
        "player_health": state.player_health,
        "ammo_spent": 0,
        "enemies": enemies,
        "projectiles": [],
        "fire_cooldown": 0.0,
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

func nearby_container(position: Vector2) -> Dictionary:
    if not is_active():
        return {}
    var selected := {}
    var limit: float = registry.get_document("explorations").settings.interaction_radius
    var config := get_config(state.exploration.map_id)
    var best := INF
    var priority := false
    for box in config.containers:
        if box.id in state.exploration.cleared_containers:
            continue
        var distance := position.distance_to(Vector2(box.position.x, box.position.y))
        var objective: bool = not state.exploration.objective_item_obtained and box.id == config.objective_container_id
        if distance > limit or (priority and not objective):
            continue
        if not selected.is_empty() and priority == objective and (distance > best or (distance == best and box.id >= selected.id)):
            continue
        priority = objective
        best = distance
        selected = box
    return selected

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

func current_weapon() -> Dictionary:
    var leader: Dictionary = registry.get_row("companions", state.active_companions[0])
    return registry.get_row("weapons", leader.starting_weapon_id)

func fire(origin: Vector2, aim: Vector2) -> Dictionary:
    if not is_active() or not origin.is_finite() or not aim.is_finite() or origin.is_equal_approx(aim):
        return {"ok": false}
    var run: Dictionary = state.exploration
    if run.fire_cooldown > 0.0:
        return {"ok": false}
    var weapon := current_weapon()
    var settings: Dictionary = registry.get_document("explorations").settings
    var paid: Dictionary = inventory.spend("ammo", int(weapon.ammo_cost_per_shot))
    if not paid.ok:
        return {"ok": false, "error": registry.label("no_ammo")}
    run.ammo_spent += int(weapon.ammo_cost_per_shot)
    run.fire_cooldown = float(weapon.fire_interval_seconds)
    run.projectiles.append({
        "position": origin, "direction": origin.direction_to(aim),
        "remaining": float(weapon.range_meters) * settings.pixels_per_meter,
        "damage": int(weapon.damage)
    })
    return {"ok": true}

func advance_projectiles(delta: float) -> Array[Dictionary]:
    var impacts: Array[Dictionary] = []
    if not is_active() or delta <= 0.0:
        return impacts
    var run: Dictionary = state.exploration
    run.fire_cooldown = maxf(0.0, run.fire_cooldown - delta)
    if run.projectiles.is_empty():
        return impacts
    var settings: Dictionary = registry.get_document("explorations").settings
    var travel: float = settings.projectile_speed_mps * settings.pixels_per_meter * delta
    var radius: float = settings.enemy_radius_px + settings.projectile_radius_px
    var airborne: Array[Dictionary] = []
    for bullet in run.projectiles:
        var start: Vector2 = bullet.position
        var step := minf(travel, bullet.remaining)
        var end: Vector2 = start + bullet.direction * step
        var first := INF
        var target: Dictionary = {}
        # Sweep the entire step so a long frame cannot skip a close target.
        for enemy in run.enemies:
            if enemy.defeated:
                continue
            var center := Vector2(enemy.position.x, enemy.position.y)
            var t := 0.0
            if start.distance_squared_to(center) > radius * radius:
                t = Geometry2D.segment_intersects_circle(start, end, center, radius)
            if t >= 0.0 and t <= 1.0 and t < first:
                first = t
                target = enemy
        if not target.is_empty():
            var hit := damage_enemy(target.id, bullet.damage)
            hit.position = start.lerp(end, first)
            hit.damage = bullet.damage
            hit.enemy_type = target.enemy_id
            impacts.append(hit)
        elif bullet.remaining > step:
            bullet.position = end
            bullet.remaining -= step
            airborne.append(bullet)
    run.projectiles = airborne
    return impacts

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
    _finish("extracted", deposited, recovery)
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
    state.player_health = int(party.rules.max_health)
    _finish("failed", kept)
    return {"ok": true, "status": "failed", "kept": kept}

func _finish(status: String, kept: Dictionary, recovery := {}) -> void:
    var run: Dictionary = state.exploration
    var lost: Dictionary = run.temporary_inventory.duplicate()
    for id in kept:
        lost.erase(id)
    var result := {"status": status, "resources": kept.duplicate(),
        "objective_item_obtained": run.objective_item_obtained,
        "report": {"version": REPORT_VERSION, "map_id": run.map_id, "unread": true,
            "ammo_spent": run.ammo_spent, "lost": lost, "health": state.player_health}}
    if not recovery.is_empty():
        result.recovery = recovery.duplicate()
    state.last_exploration_result = result
    state.exploration = {}

func report_pending() -> bool:
    return state.get("last_exploration_result", {}).get("report", {}).get("unread", false)

func dismiss_report() -> bool:
    if not report_pending():
        return false
    state.last_exploration_result.report.unread = false
    return true

func preparation(map_id: String) -> Dictionary:
    var entry := check_entry(map_id)
    var weapon := current_weapon()
    var ammo: int = inventory.get_amount("ammo")
    return {"ok": entry.ok, "error": entry.get("error", ""), "map_id": map_id,
        "members": state.active_companions.duplicate(), "weapon": weapon.display_name,
        "ammo": ammo, "can_fire": ammo >= int(weapon.ammo_cost_per_shot),
        "health": state.player_health, "max_health": party.rules.max_health,
        "scout_hint": party.scout_hint(map_id), "has_objective": entry.get("has_objective", false)}

# The HUD and damage use the same attack timer. Leaving range cancels the wind-up.
func tick_attack(enemy: Dictionary, distance: float, delta: float) -> Dictionary:
    if not is_active() or enemy.defeated:
        return {}
    var row: Dictionary = registry.get_row("enemies", enemy.enemy_id)
    var interval := float(row.attack_interval_seconds)
    var warning := float(row.warning_seconds)
    var radius := float(row.attack_range_meters) * float(registry.get_document("explorations").settings.pixels_per_meter)
    if distance >= radius:
        enemy.attack_timer = 0.0
        enemy.warning = false
        return {}
    var elapsed := float(enemy.get("attack_timer", 0.0)) + delta
    var was_warning: bool = enemy.get("warning", false)
    enemy.warning = elapsed >= interval - warning and elapsed < interval
    enemy.attack_timer = elapsed
    if elapsed >= interval:
        enemy.attack_timer = 0.0
        return apply_player_damage(int(row.damage))
    return {"alert": enemy.warning and not was_warning}

func missing_parts() -> int:
    if not is_active() or state.quests.quest_departure.status == "claimed":
        return 0
    for goal in registry.get_document("quests").quests.quest_departure.objectives:
        if goal.target_id == "mechanical_part":
            return maxi(0, int(goal.amount) - inventory.get_amount(goal.target_id) - int(state.exploration.temporary_inventory.get(goal.target_id, 0)))
    return 0

func parts_source() -> String:
    if not is_active():
        return ""
    for box in get_config(state.exploration.map_id).containers:
        if box.id in state.exploration.cleared_containers or box.rewards.get("mechanical_part", 0) <= 0:
            continue
        if box.requires_companion_id.is_empty() or box.requires_companion_id in state.active_companions:
            return box.display_name
    return ""
