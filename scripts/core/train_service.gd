extends RefCounted

var registry
var inventory
var state: Dictionary

func setup(data_registry, inventory_service, game_state: Dictionary) -> void:
    registry = data_registry
    inventory = inventory_service
    state = game_state
    preload("res://scripts/core/economy_policy.gd").initialize(registry, state)

func get_cars() -> Array:
    return state.get("train", {}).get("cars", [])

func get_car(index: int) -> Dictionary:
    var cars: Array = get_cars()
    if index < 0 or index >= cars.size():
        return {}
    return cars[index]

func get_car_summary(index: int) -> Dictionary:
    return _summarize(get_car(index))

func _summarize(car: Dictionary) -> Dictionary:
    var config: Dictionary = registry.get_row("train_car_types", car.get("car_type_id", ""))
    var installed: Array = car.get("installed_modules", [])
    var structure := float(config.get("base_structure", 0))
    var weight := float(config.get("base_weight", 0))
    var capacity := float(config.get("base_capacity", 0))
    var power_output := float(config.get("power_output", 0))
    var power_used := 0.0
    for module_id in installed:
        var module: Dictionary = registry.get_row("train_modules", module_id)
        structure += float(module.get("structure_bonus", 0))
        weight += float(module.get("weight", 0))
        capacity += float(module.get("capacity_bonus", 0))
        if module_id in car.get("running", []):
            power_used += float(module.get("power_draw", 0))
    return {
        "instance_id": car.get("instance_id", ""),
        "running": car.get("running", []).duplicate(),
        "condition_label": condition_label(float(car.get("condition", 1.0))),
        "car_type_id": car.get("car_type_id", ""),
        "display_name": config.get("display_name", car.get("car_type_id", "")),
        "structure": structure,
        "weight": weight,
        "capacity": capacity,
        "install_slots": int(config.get("install_slots", 0)),
        "power_output": power_output if float(car.get("condition",1.0)) >= float(registry.get_document("train_rules").condition.severe) else 0,
        "power_used": power_used,
        "installed_modules": installed.duplicate(),
        "condition": float(car.get("condition", 1.0))
    }

func get_train_summary() -> Dictionary:
    var total_weight := 0.0
    var total_power_output := 0.0
    var total_power_used := 0.0
    var total_structure := 0.0
    for index in get_cars().size():
        var summary := get_car_summary(index)
        total_weight += summary.get("weight", 0.0)
        total_power_output += summary.get("power_output", 0.0)
        total_power_used += summary.get("power_used", 0.0)
        total_structure += summary.get("structure", 0.0)
    var mass: Dictionary = preload("res://scripts/core/economy_policy.gd").mass(registry,state)
    return {
        "mass": mass,
        "total_weight": mass.transport,
        "total_power_output": total_power_output,
        "total_power_used": total_power_used,
        "total_structure": total_structure,
        "fuel_amount": int(state.get("train", {}).get("fuel_amount", 0))
    }

func get_module_cost(module_id: String) -> Dictionary:
    var module: Dictionary = registry.get_row("train_modules", module_id)
    return {
        "credit": int(module.get("install_cost_credit", 0)),
        "scrap": int(module.get("install_cost_scrap", 0)),
        "mechanical_part": int(module.get("install_cost_parts", 0))
    }

func compatible_modules(index: int) -> Array[String]:
    var car_type: Dictionary = registry.get_row("train_car_types", get_car(index).get("car_type_id", ""))
    var slots := String(car_type.get("allowed_slot_types", "")).split(";", false)
    var result: Array[String] = []
    for id in registry.get_table("train_modules"):
        if registry.get_row("train_modules", id).slot_type in slots:
            result.append(id)
    return result

func _docked() -> bool:
    return state.get("pending_travel", {}).is_empty() and state.get("exploration", {}).is_empty() and state.get("pending_settlement", {}).is_empty() and not state.get("last_exploration_result",{}).get("report",{}).get("unread",false)

func can_install(index: int, module_id: String) -> Dictionary:
    if not _docked():
        return {"ok": false, "error": "请在列车停靠后改造"}
    var car := get_car(index)
    var car_config: Dictionary = registry.get_row("train_car_types", car.get("car_type_id", ""))
    var module: Dictionary = registry.get_row("train_modules", module_id)
    if car.is_empty() or car_config.is_empty() or module.is_empty():
        return {"ok": false, "error": "车厢或模块不存在"}
    if not state.get("unlocked_modules", []).has(module_id):
        return {"ok": false, "error": "模块尚未解锁"}
    if module_id not in registry.get_document("train_rules").available_modules:
        return {"ok":false,"error":"该设备为后续内容预告，暂不开放"}
    var installed: Array = car.get("installed_modules", [])
    if installed.size() >= int(car_config.get("install_slots", 0)):
        return {"ok": false, "error": "安装格已满"}
    if installed.has(module_id):
        return {"ok": false, "error": "同一车厢不能重复安装该模块"}
    if module_id not in compatible_modules(index):
        return {"ok": false, "error": "该车厢不支持此模块类型"}
    if car.car_type_id == "workshop" and module_id != "disassembly_bench" and not state.economy.commissioned and installed.size() >= int(car_config.install_slots)-1:
        return {"ok":false,"error":"请保留首装拆解台的工坊槽位"}
    var cost: Dictionary = get_module_cost(module_id)
    var candidate: Dictionary = state.duplicate(true)
    candidate.train.cars[index].installed_modules.append(module_id)
    for id in cost:
        candidate.inventory[id] = int(candidate.inventory[id])-int(cost[id])
        if module_id != "disassembly_bench" and preload("res://scripts/core/economy_policy.gd").available(registry,state,id) < int(cost[id]):
            return {"ok":false,"error":"请保留主线装台材料"}
    var mass_error: String = preload("res://scripts/core/economy_policy.gd").fits(registry,candidate)
    if not mass_error.is_empty(): return {"ok":false,"error":mass_error}
    if not inventory.can_afford(cost):
        return {"ok": false, "error": "资源不足", "cost": cost}
    return {"ok": true, "cost": cost}

func install_module(index:int,module_id:String)->Dictionary:
    return _atomic("install",func(worker):return worker._install_module(index,module_id))

func _install_module(index: int, module_id: String) -> Dictionary:
    var check := can_install(index, module_id)
    if not check.get("ok", false):
        return check
    var payment: Dictionary = inventory.spend_costs(check.get("cost", {}))
    if not payment.get("ok", false):
        return payment
    var cars: Array = state["train"]["cars"]
    var installed_modules: Array = cars[index].get("installed_modules", [])
    installed_modules.append(module_id)
    cars[index]["installed_modules"] = installed_modules
    cars[index].paid[module_id] = check.cost.duplicate(true)
    for id in check.cost:
        var restricted := mini(int(check.cost[id]),int(state.economy.restricted.get(id,0))) if module_id == "disassembly_bench" else 0
        state.economy.restricted[id] = int(state.economy.restricted.get(id,0))-restricted
        cars[index].paid[module_id][id] -= restricted
        state.economy.new_goods[id] = maxi(0,int(state.economy.new_goods.get(id,0))-int(check.cost[id]))
    if module_id == "disassembly_bench":
        var unused := int(state.economy.restricted.get("mechanical_part",0))
        state.inventory.mechanical_part -= unused
        state.economy.restricted.mechanical_part = 0
    if float(registry.get_row("train_modules",module_id).power_draw) == 0:
        cars[index].running.append(module_id)
    return {"ok": true, "car_index": index, "module_id": module_id, "cost": check.get("cost", {})}

func _refund(module_id: String) -> Dictionary:
    var refund := get_module_cost(module_id)
    for id in refund:
        refund[id] = floori(refund[id] * float(state.rules.module_remove_refund_rate))
    return refund

func can_remove(index: int, module_id: String) -> Dictionary:
    if not _docked():
        return {"ok": false, "error": "请在列车停靠后改造"}
    var car := get_car(index)
    var installed: Array = car.get("installed_modules", [])
    if module_id not in installed:
        return {"ok": false, "error": "车厢没有安装该模块"}
    if module_id == "disassembly_bench" and not state.economy.commissioned:
        return {"ok":false,"error":"请先完成首次调试"}
    var refund := _refund(module_id)
    var paid: Dictionary = car.get("paid",{}).get(module_id,get_module_cost(module_id))
    for id in refund: refund[id] = floori(float(paid.get(id,0))*float(state.rules.module_remove_refund_rate))
    var candidate: Dictionary = state.duplicate(true)
    candidate.train.cars[index].installed_modules.erase(module_id)
    for id in refund: candidate.inventory[id] += int(refund[id])
    if module_id == "disassembly_bench":
        var reserve: Dictionary = preload("res://scripts/core/economy_policy.gd").reserve(registry,candidate)
        for id in get_module_cost(module_id):
            if int(candidate.inventory[id]) < int(reserve.get(id,0)):
                return {"ok":false,"error":"拆除后无法保留重装材料及必要油费"}
    var capacity_error: String = preload("res://scripts/core/economy_policy.gd").fits(registry,candidate)
    if not capacity_error.is_empty(): return {"ok":false,"error":capacity_error}
    for resource_id in refund:
        if not inventory.can_change(resource_id, int(refund[resource_id])):
            return {"ok": false, "error": "返还资源超过堆叠上限"}
    return {"ok": true, "refund": refund}

func remove_module(index:int,module_id:String)->Dictionary:
    return _atomic("remove",func(worker):return worker._remove_module(index,module_id))

func _remove_module(index: int, module_id: String) -> Dictionary:
    var check := can_remove(index, module_id)
    if not check.ok:
        return check
    get_car(index).installed_modules.erase(module_id)
    get_car(index).running.erase(module_id)
    get_car(index).paid.erase(module_id)
    for id in check.refund:
        inventory.add(id, check.refund[id])
    return {"ok": true, "car_index": index, "module_id": module_id, "refund": check.refund}

func preview_change(index: int, module_id: String, removing: bool) -> Dictionary:
    var car := get_car(index).duplicate(true)
    var module: Dictionary = registry.get_row("train_modules", module_id)
    if car.is_empty() or module.is_empty():
        return {"ok": false, "error": "车厢或模块不存在"}
    var check := can_remove(index, module_id) if removing else can_install(index, module_id)
    var cost := get_module_cost(module_id)
    var change: Dictionary = check.get("refund",_refund(module_id)) if removing else cost
    var amounts := {}
    for id in change:
        var current: int = inventory.get_amount(id)
        var after: int = current + (change[id] if removing else -change[id])
        amounts[id] = {"before": current, "after": after, "missing": maxi(0, -after)}
    if removing:
        car.installed_modules.erase(module_id)
        car.running.erase(module_id)
    elif module_id not in car.installed_modules:
        car.installed_modules.append(module_id)
    return {"ok": check.ok, "error": check.get("error", ""), "index": index, "module_id": module_id,
        "removing": removing, "before": get_car_summary(index), "after": _summarize(car),
        "amounts": amounts, "cost": cost, "locked": module_id not in state.unlocked_modules}

func commit_change(preview: Dictionary) -> Dictionary:
    if not preview.get("ok", false):
        return {"ok": false, "error": "请选择可执行的改造"}
    if preview != preview_change(preview.index, preview.module_id, preview.removing):
        return {"ok": false, "error": "车厢或库存已变化，请重新预览"}
    if preview.removing:
        return remove_module(preview.index, preview.module_id)
    return install_module(preview.index, preview.module_id)

func restore_condition(rate: float) -> void:
    for car in get_cars():
        car.condition = clampf(float(car.condition) + rate, 0.0, 1.0)

func _atomic(id:String,operation:Callable)->Dictionary:
    return preload("res://scripts/core/transaction_service.gd").execute(state,"train/"+id,["train","inventory","economy"],func(candidate):
        var resources=inventory.get_script().new()
        resources.setup(registry,candidate)
        var worker=get_script().new()
        worker.setup(registry,resources,candidate)
        return operation.call(worker))
func condition_label(value: float) -> String:
    var levels: Dictionary = registry.get_document("train_rules").condition
    if value <= 0: return "停摆"
    if value < float(levels.severe): return "严重受损"
    if value < float(levels.normal): return "受损"
    return "正常"
