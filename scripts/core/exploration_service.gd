extends RefCounted

const REPORT_VERSION := 1

var party = preload("res://scripts/core/companion_service.gd").new()
const Combat = preload("res://scripts/core/yard_combat.gd")
var battle: Combat
var sequence := 0
var unlocking := ""
var progress := 0.0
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
    sequence += 1
    battle = Combat.new(registry, state.exploration, sequence)
    var record: Dictionary = state.get("yard_corpses",{})
    if record.get("map_id") == map_id and record.get("travel") == state.travel_counter:
        battle.restore_bodies(record.bodies)
    battle.enter(battle.lead.position)
    cancel_unlock()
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
        var center := Vector2(box.position.x,box.position.y)
        if battle.space.group(position) != battle.space.group(center) or battle.space.obstruction(position,center) < INF:
            continue
        var distance := position.distance_to(center)
        var objective: bool = not state.exploration.objective_item_obtained and box.id == config.objective_container_id
        if distance > limit or (priority and not objective):
            continue
        if not selected.is_empty() and priority == objective and (distance > best or (distance == best and box.id >= selected.id)):
            continue
        priority = objective
        best = distance
        selected = box
    if priority:
        return selected
    for body in state.exploration.drops.values():
        if body.searched or battle.space.obstruction(position,body.position) < INF:
            continue
        var distance := position.distance_to(body.position)
        if distance <= limit and distance < best:
            selected = body
            best = distance
    return selected

func cancel_unlock() -> void:
    unlocking = ""
    progress = 0.0

func interact(pos: Vector2) -> Dictionary:
    cancel_unlock()
    if not is_active() or pos != battle.lead.position or battle.lead.defeated:
        return {"ok":false,"error":"当前无法搜刮"}
    var box := nearby_container(pos)
    if box.is_empty():
        return {"ok":false,"error":"附近没有可搜刮的物资"}
    var corpse: bool = box.get("corpse",false)
    if not corpse and battle.space.group(pos) not in battle.run.groups:
        return {"ok":false,"error":"请先进入交战区"}
    for id in box.rewards:
        if id == battle.level.objective_resource_id and battle.run.objective_item_obtained:
            continue
        if not inventory.can_change(id,int(box.rewards[id]+battle.run.temporary_inventory.get(id,0))):
            return {"ok":false,"error":"%s 已达仓库上限，物资留在原处" % registry.get_row("resources",id).display_name}
    if box.requires_companion_id != "":
        if box.requires_companion_id not in state.active_companions:
            return {"ok":false,"error":"维修棚上锁，需要麦同行"}
        battle.noise(pos,battle.ai.search_noise_m)
        unlocking = box.id
        return {"ok":true,"pending":true}
    battle.noise(pos,battle.ai.search_noise_m)
    return _commit_container(box.id,corpse)

func advance_unlock(dt: float) -> Dictionary:
    if unlocking.is_empty():
        return {}
    if not is_active() or battle.fallen or battle.lead.hurt == battle.clock or nearby_container(battle.lead.position).get("id") != unlocking:
        cancel_unlock()
        return {"ok":false,"error":"开锁中断"}
    progress += dt / battle.settings.unlock_seconds
    if progress < 0.999999:
        return {}
    var id := unlocking
    cancel_unlock()
    return _commit_container(id)

func _commit_container(container_id: String, corpse := false) -> Dictionary:
    if not is_active():
        return {"ok": false, "error": "当前没有进行中的探索"}
    var exploration: Dictionary = state["exploration"]
    var container: Dictionary = exploration.drops.get(container_id,{}) if corpse else get_container(container_id)
    if container.is_empty():
        return {"ok": false, "error": "搜刮点不存在"}
    if container.get("searched",false) or exploration.get("cleared_containers", []).has(container_id):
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
    if corpse:
        container.searched = true
        container.rewards.clear()
    else:
        exploration["cleared_containers"].append(container_id)
    if not corpse and container_id == get_config(exploration.map_id).objective_container_id:
        exploration["objective_item_obtained"] = true
    return {"ok": true, "container_id": container_id, "rewards": rewards}

func current_weapon() -> Dictionary:
    var leader: Dictionary = registry.get_row("companions", state.active_companions[0])
    return registry.get_row("weapons", leader.starting_weapon_id)

func fire(origin: Vector2, aim: Vector2) -> Dictionary:
    if not is_active() or not origin.is_finite() or not aim.is_finite() or origin.is_equal_approx(aim):
        return {"ok": false}
    var run: Dictionary = state.exploration
    if battle.space.safe(origin):
        return {"ok":false,"error":"车门保护区内不能开火"}
    if not battle.space.legal(origin,battle.lead.radius) or not unlocking.is_empty():
        return {"ok":false}
    if origin != battle.lead.position:
        return {"ok":false}
    if not battle.can_attack(battle.lead) or run.fire_cooldown > 0.000001:
        return {"ok": false}
    var weapon := current_weapon()
    var settings: Dictionary = registry.get_document("explorations").settings
    var paid: Dictionary = inventory.spend("ammo", int(weapon.ammo_cost_per_shot))
    if not paid.ok:
        return {"ok": false, "error": registry.label("no_ammo")}
    run.ammo_spent += int(weapon.ammo_cost_per_shot)
    run.fire_cooldown = float(weapon.fire_interval_seconds)
    var angles: Array = battle.rules.spread.get(weapon.id,[0])
    battle.launch(battle.lead,origin.direction_to(aim),float(weapon.range_meters)*settings.pixels_per_meter,
        int(weapon.damage),settings.projectile_speed_mps*settings.pixels_per_meter,false,angles)
    return {"ok":true}

func advance_projectiles(delta: float) -> Array[Dictionary]:
    if not is_active() or delta <= 0:
        return []
    return battle.advance(delta)

func step(motion: Vector2, dt: float) -> Dictionary:
    if not is_active() or dt <= 0:
        return {"hits":[],"interaction":{}}
    battle.move_lead(motion)
    var hits := advance_projectiles(dt)
    if battle.fallen:
        cancel_unlock()
        return fail_exploration()
    battle.update_ai(dt)
    return {"hits":hits, "interaction":advance_unlock(dt)}

func extract() -> Dictionary:
    if not is_active():
        return {"ok": false, "error": "当前没有进行中的探索"}
    var exploration: Dictionary = state["exploration"]
    if battle.fallen or not battle.space.safe(battle.lead.position):
        return {"ok":false,"error":"请返回入口撤离"}
    var deposited: Dictionary = exploration.temporary_inventory
    var result: Dictionary = inventory.deposit(deposited)
    if not result.ok:
        return result
    var recovery: Dictionary = party.recover(int(exploration.player_health))
    _finish("extracted", deposited, recovery)
    state.cleared_exploration_maps = state.get("cleared_exploration_maps", [])
    if exploration.objective_item_obtained and not state.cleared_exploration_maps.has(exploration.map_id):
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
    if not run.drops.is_empty():
        state.yard_corpses = {"version":1,"map_id":run.map_id,"travel":state.travel_counter,"bodies":battle.body_record()}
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
