extends RefCounted

var registry
var inventory
var train
var state: Dictionary

func setup(data_registry, inventory_service, train_service_value, game_state: Dictionary) -> void:
    registry = data_registry
    inventory = inventory_service
    train = train_service_value
    state = game_state

func get_current_node_id() -> String:
    return String(state.get("current_node_id", "ash_station"))

func get_route(route_id: String) -> Dictionary:
    return registry.get_document("routes").get("routes", {}).get(route_id, {})

func get_available_destinations() -> Array[Dictionary]:
    var result: Array[Dictionary] = []
    var current := get_current_node_id()
    var routes: Dictionary = registry.get_document("routes").get("routes", {})
    for route_id in routes:
        var route: Dictionary = routes[route_id]
        if route.get("from_node", "") != current:
            continue
        var destination_id := String(route.get("to_node", ""))
        if not state.get("unlocked_nodes", []).has(destination_id):
            continue
        var preview: Dictionary = preview_route(destination_id)
        preview["route_id"] = route_id
        result.append(preview)
    return result

func preview_route(destination_id: String) -> Dictionary:
    var destination: Dictionary = registry.get_row("maps", destination_id)
    if destination.is_empty():
        return {"ok": false, "error": "目的地不存在"}
    var route: Dictionary = _find_route(get_current_node_id(), destination_id)
    if route.is_empty():
        return {"ok": false, "error": "当前节点没有通往该目的地的路线"}
    if not state.unlocked_nodes.has(destination_id):
        return {"ok": false, "error": "路线尚未开放"}
    var requirement := String(destination.get("required_module_id", ""))
    var has_requirement := requirement.is_empty() or has_installed_module(requirement)
    var fuel_cost := _calculate_fuel_cost(route)
    var event_id := String(route.get("event_id", ""))
    if state.economy.rail_done: event_id = ""
    var fuel := int(state.train.fuel_amount)
    var voucher: Dictionary = state.economy.voucher
    var covered := 0
    var ticket_limit := int(voucher.get("fuel_left",0))
    if not voucher.is_empty() and get_current_node_id() == "old_yard" and voucher.has("onward_estimate"):
        ticket_limit = maxi(0,ticket_limit+fuel_cost-int(voucher.onward_estimate))
    if not voucher.is_empty() and (destination_id != "red_relay" or voucher.kind == "mission"):
        covered = mini(maxi(0,fuel_cost-fuel),ticket_limit)
    var actual_cost := fuel_cost-covered
    var reason := ""
    if not state.pending_travel.is_empty() or not state.get("exploration", {}).is_empty():
        reason = "请先完成当前行程或探索"
    elif state.has("crew") and (state.active_companions.size()!=2 or ([state.protagonist_id]+state.active_companions).any(func(id): return state.crew[id].injury=="heavy")):
        reason="请先包扎或补齐两名同行"
    elif not has_requirement:
        reason = "需要安装%s" % registry.get_row("train_modules", requirement).display_name
    elif not preload("res://scripts/core/economy_policy.gd").fits(registry,state).is_empty():
        reason = preload("res://scripts/core/economy_policy.gd").fits(registry,state)
    elif state.get("last_exploration_result",{}).get("report",{}).get("unread",false) or not state.get("pending_settlement",{}).is_empty():
        reason = "请先处理结算"
    elif destination_id == "red_relay" and not state.economy.commissioned:
        reason = "请先完成拆解台首次调试"
    elif fuel < actual_cost:
        reason = "燃料不足，还缺 %d" % (fuel_cost - fuel)
    var event: Dictionary = registry.get_document("events").events.get(event_id, {})
    var mass: Dictionary = preload("res://scripts/core/economy_policy.gd").mass(registry,state)
    var settings: Dictionary = registry.get_document("routes").settings
    var return_base: float = registry.get_document("routes").routes.old_yard_to_ash.base_fuel_cost
    var full_weight := minf(float(registry.get_document("train_rules").traction_capacity)+float(registry.get_document("train_rules").locomotive_weight),float(mass.transport)+maxf(0,float(mass.capacity)-float(mass.warehouse)))
    var return_current := ceili(return_base*(1.0+float(mass.transport)/float(settings.weight_reference)*float(settings.weight_fuel_rate)))
    var return_full := ceili(return_base*(1.0+full_weight/float(settings.weight_reference)*float(settings.weight_fuel_rate)))
    var observer: String = preload("res://scripts/core/economy_policy.gd").job(registry,state,"intel")
    var max_extra := 0
    for option in _option_views(event,fuel_cost,fuel-actual_cost):
        max_extra = maxi(max_extra,int(option.extra_fuel))
    return {
        "return_fuel_current": return_current,
        "return_fuel_full": return_full,
        "observer_id": observer,
        "max_extra_fuel": max_extra,
        "ok": true,
        "from_node": get_current_node_id(), "travel_counter": int(state.travel_counter),
        "blocked_reason": reason, "party": state.active_companions.duplicate(),
        "event_name": event.get("display_name", ""),
        "options": _option_views(event, fuel_cost, fuel - fuel_cost),
        "destination_id": destination_id,
        "display_name": destination.get("display_name", destination_id),
        "route_id": String(route.get("id", "")),
        "distance_km": float(destination.get("distance_km", 0)),
        "fuel_cost": fuel_cost,
        "ticket_limit": ticket_limit,
        "ticket_covered": covered,
        "tank_cost": actual_cost,
        "transport_weight": preload("res://scripts/core/economy_policy.gd").mass(registry,state).transport,
        "risk": float(destination.get("base_risk", 0)),
        "event_id": event_id,
        "required_module_id": requirement,
        "has_requirement": has_requirement,
        "can_afford_fuel": fuel >= actual_cost,
        "current_fuel": fuel
    }

func start_travel(destination_id:String,quote:Dictionary={})->Dictionary:
    return _atomic("depart",func(worker):return worker._start_travel(destination_id,quote))

func _start_travel(destination_id: String, quote: Dictionary = {}) -> Dictionary:
    var preview: Dictionary = preview_route(destination_id)
    if not preview.get("ok", false):
        return preview
    if not quote.is_empty() and preview != quote:
        return {"ok": false, "error": "路线或整备情况已变化，请重新确认"}
    if not preview.blocked_reason.is_empty():
        return {"ok": false, "error": preview.blocked_reason, "required_fuel": preview.fuel_cost}
    var fuel_cost := int(preview.get("fuel_cost", 0))
    state["train"]["fuel_amount"] = int(state["train"].get("fuel_amount", 0)) - int(preview.tank_cost)
    if int(preview.ticket_covered) > 0:
        state.economy.voucher.fuel_left = maxi(0,int(preview.ticket_limit)-int(preview.ticket_covered))
        state.economy.voucher.fuel_used += int(preview.ticket_covered)
    if destination_id == "red_relay" and state.economy.voucher.get("kind") == "ordinary":
        var rescue = preload("res://scripts/core/economy_service.gd").new()
        rescue.setup(registry,state)
        rescue.close_rescue(state)
    if get_current_node_id() == "ash_station" and destination_id == "old_yard":
        state.economy.batch += 1
        state.economy.new_goods = {}
        if state.has("yard_corpses"): state.yard_corpses = {}
    state["travel_counter"] = int(state.get("travel_counter", 0)) + 1
    var travel_id := "travel_%d" % int(state["travel_counter"])
    var event_id: String = preview.event_id
    state["pending_travel"] = {
        "party":state.active_companions.duplicate(),
        "travel_id": travel_id,
        "from_node": get_current_node_id(),
        "to_node": destination_id,
        "route_id": preview.route_id,
        "fuel_cost": fuel_cost,
        "event_id": event_id,
        "status": "event_pending" if not event_id.is_empty() else "arrived"
    }
    if state.has("crew"):
        preload("res://scripts/core/crew_model.gd").new(registry,state).reset_visit()
    if event_id.is_empty():
        _complete_travel({"option_id": "no_event", "time_seconds": 0, "damage_rate": 0.0})
        return {"ok": true, "status": "arrived", "travel_id": travel_id}
    return {"ok": true, "status": "event_pending", "travel_id": travel_id, "event_id": event_id}

func get_pending_event() -> Dictionary:
    var pending: Dictionary = state.get("pending_travel", {})
    if pending.is_empty() or pending.get("status", "") != "event_pending":
        return {}
    return registry.get_document("events").get("events", {}).get(pending.get("event_id", ""), {})

func get_event_options() -> Array[Dictionary]:
    return _option_views(get_pending_event(), int(state.pending_travel.get("fuel_cost", 0)), int(state.train.fuel_amount))

func _option_views(event: Dictionary, paid_fuel: int, available_fuel: int) -> Array[Dictionary]:
    var result: Array[Dictionary] = []
    for item in event.get("options", []):
        var costs := _costs_to_dictionary(item.costs)
        var extra := ceili(paid_fuel * (float(item.get("fuel_multiplier", 1.0)) - 1.0))
        var required: String = item.get("requires_companion_id", "")
        var member: String = registry.get_row("companions", required).get("display_name", "")
        var reasons: Array[String] = []
        if not required.is_empty() and required not in state.pending_travel.get("party",state.active_companions):
            reasons.append("需要%s出战" % member)
        for id in costs:
            var missing: int = costs[id] - inventory.get_amount(id)
            if missing > 0:
                reasons.append("缺%s ×%d" % [registry.get_row("resources", id).display_name, missing])
        if extra > maxi(0, available_fuel):
            reasons.append("缺燃料 ×%d" % (extra - maxi(0, available_fuel)))
        result.append({"id": item.id, "display_name": item.display_name, "costs": costs,
            "time_seconds": item.time_seconds, "damage_rate": item.get("damage_rate", 0.0),
            "extra_fuel": extra, "member": member, "blocked_reason": "，".join(reasons)})
    return result

func resolve_pending_event(option_id:String,travel_id:="")->Dictionary:
    return _atomic("event",func(worker):return worker._resolve_pending_event(option_id,travel_id))

func _resolve_pending_event(option_id: String, travel_id := "") -> Dictionary:
    var pending: Dictionary = state.get("pending_travel", {})
    if pending.is_empty() or pending.get("status", "") != "event_pending":
        return {"ok": false, "error": "没有待处理的铁路事件"}
    if not travel_id.is_empty() and pending.get("travel_id") != travel_id:
        return {"ok": false, "error": "行程已变化"}
    var selected: Dictionary = {}
    var options := get_event_options()
    var recorded: Dictionary = {}
    for i in options.size():
        var option := options[i]
        if option.get("id", "") == option_id:
            selected = option
            recorded = get_pending_event().options[i]
            break
    if selected.is_empty():
        return {"ok": false, "error": "铁路事件选项不存在"}
    if not selected.blocked_reason.is_empty():
        return {"ok": false, "error": selected.blocked_reason}
    var extra_fuel: int = selected.extra_fuel
    var payment: Dictionary = inventory.spend_costs(selected.costs)
    if not payment.get("ok", false):
        return payment
    state["train"]["fuel_amount"] = int(state["train"].get("fuel_amount", 0)) - extra_fuel
    _complete_travel(recorded, extra_fuel)
    return {"ok": true, "option_id": option_id, "extra_fuel": extra_fuel, "damage_rate": selected.get("damage_rate", 0.0)}

func _complete_travel(result: Dictionary, extra_fuel := 0) -> void:
    var pending: Dictionary = state.get("pending_travel", {})
    var damage_rate := float(result.get("damage_rate", 0.0))
    if pending.get("event_id") == "broken_rail": state.economy.rail_done = true
    if damage_rate > 0.0:
        for car in state.get("train", {}).get("cars", []):
            car["condition"] = max(0.0, float(car.get("condition", 1.0)) - damage_rate)
    state["current_node_id"] = pending.get("to_node", get_current_node_id())
    var visited_nodes: Array = state.get("visited_nodes", [])
    if not visited_nodes.has(state["current_node_id"]):
        visited_nodes.append(state["current_node_id"])
    state["visited_nodes"] = visited_nodes
    var history: Array = state.get("travel_history", [])
    history.append({
        "travel_id": pending.get("travel_id", ""),
        "from_node": pending.get("from_node", ""),
        "to_node": pending.get("to_node", ""),
        "option_id": result.get("id", result.get("option_id", "")),
        "fuel_cost": pending.get("fuel_cost", 0),
        "extra_fuel": extra_fuel,
        "damage_rate": damage_rate
    })
    state["travel_history"] = history
    preload("res://scripts/core/economy_policy.gd").reconcile_power(registry,state)
    if state.current_node_id == "ash_station" and not state.economy.voucher.is_empty():
        var rescue = preload("res://scripts/core/economy_service.gd").new()
        rescue.setup(registry,state)
        rescue.close_rescue(state)
    elif state.current_node_id == "red_relay" and state.economy.voucher.get("kind") == "mission":
        state.economy.voucher = {}
    state["last_travel_event"] = result.duplicate(true)
    state["pending_travel"] = {}

func unlock_check(destination_id: String) -> Dictionary:
    var destination: Dictionary = registry.get_row("maps", destination_id)
    if destination.is_empty() or _find_route(get_current_node_id(), destination_id).is_empty():
        return {"ok": false, "error": "请先抵达旧货场"}
    if not state.pending_travel.is_empty() or not state.get("exploration", {}).is_empty():
        return {"ok": false, "error": "请先返回火车"}
    var quest_id := String(destination.unlock_quest_id)
    if quest_id.is_empty() or state.quests.get(quest_id, {}).get("status") != "claimed":
        return {"ok": false, "error": "请先领取旧货场任务奖励"}
    var module_id := String(destination.required_module_id)
    if not module_id.is_empty() and not has_installed_module(module_id):
        return {"ok": false, "error": "请在工坊车厢安装%s" % registry.get_row("train_modules", module_id).display_name}
    if not state.economy.commissioned:
        return {"ok":false,"error":"请先在工坊完成拆解台调试"}
    return {"ok": true}

func _find_route(from_node: String, to_node: String) -> Dictionary:
    for route_id in registry.get_document("routes").get("routes", {}):
        var route: Dictionary = registry.get_document("routes")["routes"][route_id]
        if route.get("from_node", "") == from_node and route.get("to_node", "") == to_node:
            var result: Dictionary = route.duplicate(true)
            result["id"] = route_id
            return result
    return {}

func _calculate_fuel_cost(route: Dictionary) -> int:
    var settings: Dictionary = registry.get_document("routes").get("settings", {})
    var base_cost := float(route.get("base_fuel_cost", 0))
    var weight_reference: float = max(1.0, float(settings.get("weight_reference", 100.0)))
    var weight_rate: float = float(settings.get("weight_fuel_rate", 0.25))
    var priced: Dictionary = state
    if route.get("to_node") == "red_relay" and state.economy.voucher.get("kind") == "ordinary":
        priced = state.duplicate(true)
        priced.inventory.ammo -= mini(int(priced.inventory.ammo),int(priced.economy.voucher.ammo_left))
    var weight: float = preload("res://scripts/core/economy_policy.gd").mass(registry,priced).transport
    var weight_multiplier: float = 1.0 + weight / weight_reference * weight_rate
    return int(ceil(base_cost * weight_multiplier))

func has_installed_module(module_id: String) -> bool:
    for car in state.get("train", {}).get("cars", []):
        if car.get("installed_modules", []).has(module_id):
            return true
    return false

func _costs_to_dictionary(costs: Array) -> Dictionary:
    var result: Dictionary = {}
    for cost in costs:
        result[cost.get("resource_id", "")] = int(cost.get("amount", 0))
    return result

func debug_open_node(id: String) -> void:
    if not registry.get_row("maps", id).is_empty() and not state.unlocked_nodes.has(id):
        state.unlocked_nodes.append(id)

func _atomic(id:String,operation:Callable)->Dictionary:
    return preload("res://scripts/core/transaction_service.gd").execute(state,"travel/"+id,["inventory","train","travel_counter","pending_travel","current_node_id","visited_nodes","travel_history","last_travel_event","visit","economy","yard_corpses"],func(candidate):
        var resources=inventory.get_script().new()
        resources.setup(registry,candidate)
        var cars=train.get_script().new()
        cars.setup(registry,resources,candidate)
        var worker=get_script().new()
        worker.setup(registry,resources,cars,candidate)
        return operation.call(worker))
