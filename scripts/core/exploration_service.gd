extends RefCounted

const REPORT_VERSION = preload("res://scripts/core/contracts.gd").REPORT_VERSION

var party = preload("res://scripts/core/companion_service.gd").new()
const Combat = preload("res://scripts/core/yard_combat.gd")
const Crew=preload("res://scripts/core/crew_model.gd")
const Squad=preload("res://scripts/core/squad.gd")
const LoadoutPolicy = preload("res://scripts/core/loadout_policy.gd")
var squad: Squad
var crew: Crew
var battle: Combat
var selected_id:=""
var sequence := 0
var unlocking := ""
var progress := 0.0
var registry
var inventory
var state: Dictionary

func setup(data_registry, inventory_service, game_state: Dictionary, party_service=null) -> void:
    registry = data_registry
    inventory = inventory_service
    state = game_state
    if party_service!=null:
        party=party_service
    else:
        party.setup(registry,state)
    crew=party.model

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
    if not crew.ready():
        return {"ok":false,"error":"请补齐两名同行，三人均须可行动并持枪"}
    if crew.weight(crew.carry())>crew.capacity():
        return {"ok":false,"error":"请先减少携行量"}
    return {"ok": true, "has_objective": has_objective}

func start_exploration(map_id: String) -> Dictionary:
    var entry := check_entry(map_id)
    if not entry.ok:
        return entry
    var config := get_config(map_id)
    if state.visit.id!=state.travel_counter:
        crew.reset_visit()
    selected_id=""
    var enemies: Array = []
    for enemy in config.get("enemies", []):
        var copy: Dictionary = enemy.duplicate(true)
        var enemy_config: Dictionary = registry.get_row("enemies", enemy.get("enemy_id", ""))
        copy["max_health"] = int(enemy_config.get("max_health", 1))
        copy["health"] = int(enemy_config.get("max_health", 1))
        copy["defeated"] = false
        enemies.append(copy)
    var containers: Array = []
    var saved_rewards: Dictionary = state.visit.get("container_rewards", {})
    for configured in config.get("containers", []):
        var box: Dictionary = configured.duplicate(true)
        if saved_rewards.get(box.id, {}) is Dictionary and not saved_rewards.get(box.id, {}).is_empty():
            box.rewards = saved_rewards[box.id].duplicate(true)
        containers.append(box)
    state["exploration"] = {
        "map_id": map_id,
        "status": "active",
        "version": 2,
        "temporary_inventory": {},
        "sources": {},
        "containers": containers,
        "cleared_containers":state.visit.opened.duplicate(),
        "defeated_enemies": [],
        "objective_item_obtained": entry.has_objective,
        "leader":Crew.LAN, "player_health": state.crew[Crew.LAN].health,
        "ammo_spent": 0,
        "enemies": enemies,
        "projectiles": [],
        "started_at_node": map_id,
        "visit_id": int(state.visit.id),
        "run_id": "%d:%d" % [int(state.visit.id), int(state.run_counter) + 1]
    }
    sequence += 1
    battle = Combat.new(preload("res://scripts/core/content_view.gd").new(registry), state.exploration, sequence)
    battle.level.containers = state.exploration.containers
    if state.visit.has("legacy_parts"):
        battle.level=battle.level.duplicate(true)
        for box in battle.level.containers:
            if box.id=="shelf_crate":
                box.rewards={"mechanical_part":state.visit.legacy_parts}
                box.display_name="货架箱 · 旧档缺件补给"
    squad=Squad.new(crew,battle)
    var record: Dictionary = state.get("yard_corpses",{})
    if record.get("map_id") == map_id and record.get("travel") == state.travel_counter:
        battle.restore_bodies(record.bodies)
    battle.enter(battle.lead.position)
    cancel_unlock()
    return {"ok": true, "map_id": map_id}

func get_exploration_state() -> Dictionary:
    return state.get("exploration", {})

func get_container(container_id: String) -> Dictionary:
    var config: Dictionary = battle.level if is_active() else {}
    for container in config.get("containers", []):
        if container.get("id", "") == container_id:
            return container
    return {}

func candidates(pos: Vector2) -> Array:
    var boxes: Array=[]
    for box in battle.level.containers+battle.run.drops.values():
        if box.id in battle.run.cleared_containers or box.get("searched",false):
            continue
        var p: Vector2=box.position if box.get("corpse",false) else Vector2(box.position.x,box.position.y)
        if pos.distance_to(p)<=battle.settings.interaction_radius and battle.space.obstruction(pos,p)==INF:
            boxes.append({"id":box.id,"distance":pos.distance_to(p),"box":box,"priority":0 if box.id==battle.level.objective_container_id else (2 if box.get("corpse",false) else 1)})
    boxes.sort_custom(func(a,b):return a.priority<b.priority if a.priority!=b.priority else (a.distance<b.distance if a.distance!=b.distance else a.id<b.id))
    return boxes

func cycle_target() -> void:
    var choices:=candidates(battle.lead.position)
    var ids:=choices.map(func(c):return c.id)
    if not squad.fallen_near(battle.lead,crew.rules.rescue_m).is_empty():
        ids.push_front("")
    if not ids.is_empty():
        selected_id=ids[(maxi(0,ids.find(selected_id))+1)%ids.size()]

func nearby_container(position: Vector2) -> Dictionary:
    if not is_active():
        return {}
    var options:=candidates(position)
    for choice in options:
        if choice.id==selected_id:
            return choice.box
    selected_id=""
    return {} if options.is_empty() else options[0].box

func cancel_unlock() -> void:
    if squad!=null:
        squad.manual_busy=false
    unlocking = ""
    progress = 0.0

func interact(pos: Vector2) -> Dictionary:
    cancel_unlock()
    if not is_active() or pos != battle.lead.position or battle.lead.defeated:
        return {"ok":false,"error":"当前无法搜刮"}
    var box := nearby_container(pos)
    var patient:=squad.fallen_near(battle.lead,crew.rules.rescue_m)
    if selected_id=="" and not patient.is_empty() and squad.rescue(battle.lead,patient):
        return {"ok":true,"rescue":true}
    if battle.lead.job!="" or squad.preview:
        return {"ok":false,"error":"正在执行其他动作"}
    if box.is_empty():
        return {"ok":false,"error":"附近没有可搜刮的物资"}
    var corpse: bool = box.get("corpse",false)
    var possible := _possible_rewards(box)
    if possible.is_empty():
        return {"ok":false,"error":"当前没有可携带的物资"}
    if box.requires_companion_id != "":
        if not crew.can_unlock(battle.actors):
            return {"ok":false,"error":"救起麦或装备开锁器，也可先回车换人"}
        battle.noise(pos,battle.ai.search_noise_m)
        squad.manual_busy=true
        selected_id=box.id
        unlocking = box.id
        return {"ok":true,"pending":true}
    battle.noise(pos,battle.ai.search_noise_m)
    return _commit_container(box.id,corpse)

func advance_unlock(dt: float) -> Dictionary:
    if unlocking.is_empty():
        return {}
    if not is_active() or battle.fallen or not crew.can_unlock(battle.actors) or battle.lead.hurt == battle.clock or nearby_container(battle.lead.position).get("id") != unlocking:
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
    if not required_companion.is_empty() and not crew.can_unlock(battle.actors):
        return {"ok": false, "error": "开锁资格已失效"}
    selected_id=""
    var temporary: Dictionary = exploration.get("temporary_inventory", {})
    var rewards: Dictionary = _possible_rewards(container)
    if rewards.is_empty():
        return {"ok":false,"error":"背包或仓库空间不足，物资留在原处"}
    var objective_id: String = get_config(exploration.map_id).objective_resource_id
    if exploration.objective_item_obtained:
        rewards.erase(objective_id)
    for resource_id in rewards:
        squad.supply(resource_id,int(rewards[resource_id]),container_id)
        temporary[resource_id] = int(temporary.get(resource_id, 0)) + int(rewards[resource_id])
        container.rewards[resource_id] = int(container.rewards.get(resource_id, 0)) - int(rewards[resource_id])
        if container.rewards[resource_id] <= 0:
            container.rewards.erase(resource_id)
    exploration["temporary_inventory"] = temporary
    if corpse:
        container.searched = container.rewards.is_empty()
    else:
        if container.rewards.is_empty() and container_id not in exploration["cleared_containers"]:
            exploration["cleared_containers"].append(container_id)
    if not corpse and container_id == get_config(exploration.map_id).objective_container_id:
        exploration["objective_item_obtained"] = true
    exploration.sources[container_id] = {
        "source_id": container_id,
        "kind": "corpse" if corpse else "container",
        "remaining": container.rewards.duplicate(true)
    }
    return {"ok": true, "container_id": container_id, "rewards": rewards}

func _possible_rewards(container: Dictionary) -> Dictionary:
    if not is_active():
        return {}
    var available_weight := crew.capacity() - squad.weight()
    var temporary: Dictionary = battle.run.get("temporary_inventory", {})
    var result := {}
    var objective_id := String(get_config(battle.run.map_id).get("objective_resource_id", ""))
    var ids: Array = container.rewards.keys()
    ids.sort_custom(func(a, b):
        if a == objective_id: return true
        if b == objective_id: return false
        return str(a) < str(b)
    )
    for id in ids:
        if id == objective_id and battle.run.objective_item_obtained:
            continue
        var row: Dictionary = registry.get_row("resources", id)
        if row.is_empty():
            continue
        var warehouse_room: int = int(row.stack_limit) - inventory.get_amount(id) - int(temporary.get(id, 0))
        var amount: int = mini(int(container.rewards[id]), maxi(0, warehouse_room))
        amount = mini(amount, LoadoutPolicy.max_amount_for_weight(row, available_weight))
        if amount > 0:
            result[id] = amount
            available_weight -= crew.grams(id) * amount
    return result

func current_weapon() -> Dictionary:
    return battle.lead.gun if is_active() else crew.weapon(Crew.LAN)

func fire(origin: Vector2,aim: Vector2) -> Dictionary:
    if not is_active() or origin!=battle.lead.position or unlocking!="":
        return {"ok":false}
    if battle.space.safe(origin):
        return {"ok":false,"error":"车门保护区内不能开火"}
    return squad.fire(battle.lead,aim)

func advance_projectiles(delta: float) -> Array[Dictionary]:
    if not is_active() or delta <= 0:
        return []
    return battle.advance(delta)

func step(motion: Vector2, dt: float) -> Dictionary:
    if not is_active() or dt <= 0:
        return {"hits":[],"interaction":{}}
    var old: String=battle.lead.id
    if motion.length_squared()>0:
        squad.formation=motion.normalized()
    battle.move_lead(motion)
    var hits := advance_projectiles(dt)
    if battle.fallen:
        cancel_unlock()
        return fail_exploration()
    if old!=battle.lead.id:
        cancel_unlock()
        squad.preview=false
        selected_id=""
    battle.update_ai(dt)
    squad.tick(dt)
    return {"hits":hits, "interaction":advance_unlock(dt)}

func extract() -> Dictionary:
    if not is_active():
        return {"ok": false, "error": "当前没有进行中的探索"}
    var exploration: Dictionary = state["exploration"]
    if battle.fallen or not battle.space.safe(battle.lead.position):
        return {"ok":false,"error":"请返回入口撤离"}
    return _commit_run(false)

func fail_exploration() -> Dictionary:
    if not is_active():
        return {"ok":false,"error":"探索已结算"}
    return _commit_run(true)

# Publish inventory and crew changes only after validating the entire transaction.
func _commit_run(failed:bool)->Dictionary:
    var result:Dictionary=preload("res://scripts/core/exploration_settlement.gd").prepare(self,failed)
    if not result.ok:
        return result
    var tx=preload("res://scripts/core/transaction_service.gd").new(state)
    var preview:Dictionary=tx.prepare(state.exploration.run_id,result.expected,result.changes,result.result,true)
    if not preview.ok:
        return preview
    var committed:Dictionary=tx.commit(preview.id,func(candidate):
        return Crew.new(registry,candidate).valid())
    if committed.ok:
        for actor in squad.team:
            squad.cancel(actor)
    return committed

func has_pending_settlement() -> bool:
    return state.get("pending_settlement", {}) is Dictionary and not state.get("pending_settlement", {}).is_empty()

func pending_settlement() -> Dictionary:
    return state.get("pending_settlement", {}).duplicate(true)

func resolve_pending_settlement(drop_overflow := true) -> Dictionary:
    var pending: Dictionary = state.get("pending_settlement", {})
    if pending.is_empty():
        return {"ok": false, "error": "没有待处理结算"}
    var candidate: Dictionary = pending.get("candidate", {}).duplicate(true)
    if candidate.is_empty():
        return {"ok": false, "error": "待处理结算损坏"}
    if drop_overflow:
        var overflow: Dictionary = pending.get("overflow", {})
        if candidate.get("last_exploration_result", {}).has("resources"):
            for resource_id in overflow:
                if candidate.has("economy"):
                    candidate.economy.new_goods[resource_id] = maxi(0,int(candidate.economy.new_goods.get(resource_id,0))-int(overflow[resource_id]))
                var held := int(candidate.last_exploration_result.resources.get(resource_id, 0))
                candidate.last_exploration_result.resources[resource_id] = maxi(0, held - int(overflow[resource_id]))
                if candidate.last_exploration_result.resources[resource_id] <= 0:
                    candidate.last_exploration_result.resources.erase(resource_id)
        candidate.pending_settlement = {}
        var expected := {}
        var changes := {}
        for key in ["inventory", "economy", "crew", "visit", "run_counter", "exploration", "last_exploration_result", "cleared_exploration_maps", "yard_corpses", "pending_settlement"]:
            if candidate.has(key) or state.has(key):
                expected[key] = {"present": state.has(key), "value": state.get(key)}
                changes[key] = candidate.get(key, {})
        var tx = preload("res://scripts/core/transaction_service.gd").new(state)
        var preview := tx.prepare(String(pending.settlement_id), expected, changes, {"ok": true, "status": "committed"}, true)
        return tx.commit(preview.id) if preview.ok else preview
    return {"ok": false, "error": "请先选择要保留的物资"}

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
    var ammo: int = crew.carry().ammo
    return {"ok": entry.ok, "error": entry.get("error", ""), "map_id": map_id,
        "members": state.active_companions.duplicate(), "weapon":weapon.get("display_name","未装备"),"layout":Squad.distribution(crew),"carry":crew.carry(),"unlock":crew.can_unlock(),"crew":state.crew.duplicate(true),
        "ammo": ammo, "can_fire": ammo >= int(weapon.get("ammo_cost_per_shot",1)),
        "health":state.crew[Crew.LAN].health,"max_health":crew.maximum(Crew.LAN),
        "scout_hint": party.scout_hint(map_id), "has_objective":inventory.get_amount(get_config(map_id).get("objective_resource_id",""))>0}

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
        if box.requires_companion_id.is_empty() or crew.can_unlock(battle.actors):
            return box.display_name
    return ""

func command(action:String,args:Dictionary={}) -> Dictionary:
    return preload("res://scripts/core/exploration_commands.gd").new(self).execute(action,args)

func display_snapshot()->Dictionary:
    if not is_active():return {}
    return {"leader":battle.lead.duplicate(true),"team":squad.team.duplicate(true),"reserve":squad.reserve.size(),"medicine":squad.medicine.size(),"visit":squad.visit.duplicate(true),"preview":squad.preview,"manual_busy":squad.manual_busy,"skill":squad.skill_data(battle.lead),"defend":squad.defend,"silent":squad.silent,"weight":squad.weight(),"notice":squad.notice}

func take_feedback()->Dictionary:
    var out={"sounds":battle.sounds.duplicate(),"notice":squad.notice}
    battle.sounds.clear()
    squad.notice=""
    return out
