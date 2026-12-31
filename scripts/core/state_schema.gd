extends RefCounted
const Crew = preload("res://scripts/core/crew_model.gd")
const REPORT_VERSION = preload("res://scripts/core/contracts.gd").REPORT_VERSION
var registry


func _init(data):
    registry = data


func validate(loaded: Dictionary, slot: String) -> bool:
    if loaded.get("content_packs", []) != registry.content_lock:
        return false
    if (
        not loaded.get("quests") is Dictionary
        or not loaded.quests.get("quest_departure") is Dictionary
        or not Crew.new(registry, loaded).valid()
    ):
        return false
    if not preload("res://scripts/core/visit_validator.gd").valid(
        registry,
        loaded,
        Crew.new(registry, loaded).character_ids(),
        func(id): return Crew.new(registry, loaded).row(id).skill_cooldown_seconds,
        Crew.whole
    ):
        return false
    if (
        not loaded.get("train") is Dictionary
        or not loaded.get("inventory") is Dictionary
        or not loaded.get("active_companions") is Array
        or not _whole(loaded.get("travel_counter"))
    ):
        return false
    if (
        slot != "user://m8_playtest.json"
        and (loaded.has("playtest_growth") or loaded.gear.values().any(func(g): return g.source == "test"))
    ):
        return false
    if loaded.has("playtest_growth") and not loaded.playtest_growth is bool:
        return false
    if (
        loaded.has("dialogue_log")
        and not preload("res://scripts/core/dialogue_service.gd").valid_log(
            loaded.dialogue_log, registry.get_document("feedback").dialogue
        )
    ):
        return false
    if not registry.party_error(loaded.get("active_companions")).is_empty() or not _valid_progress(loaded):
        return false
    if not loaded.get("inventory") is Dictionary or not loaded.get("train") is Dictionary:
        return false
    for id in registry.get_document("initial_state").state.inventory:
        if not loaded.inventory.has(id):
            return false
    if not loaded.get("rules") is Dictionary or not _number(loaded.rules.get("module_remove_refund_rate")):
        return false
    if loaded.rules.module_remove_refund_rate < 0 or loaded.rules.module_remove_refund_rate > 1:
        return false
    for id in loaded.inventory:
        var row: Dictionary = registry.get_row("resources", id)
        var count: Variant = loaded.inventory[id]
        if row.is_empty() or not _whole(count) or count > int(row.stack_limit):
            return false
    if (
        not _whole(loaded.train.get("fuel_amount"))
        or not loaded.train.get("cars") is Array
        or loaded.train.cars.is_empty()
    ):
        return false
    for car in loaded.train.cars:
        if not car is Dictionary or not registry.get_table("train_car_types").has(car.get("car_type_id")):
            return false
        if (
            not car.get("installed_modules") is Array
            or not _number(car.get("condition"))
            or car.condition < 0
            or car.condition > 1
        ):
            return false
        for module_id in car.installed_modules:
            if not registry.get_table("train_modules").has(module_id):
                return false
    for id in loaded.unlocked_modules:
        if not registry.get_table("train_modules").has(id):
            return false
    if (
        not loaded.unlocked_nodes.has(loaded.get("current_node_id"))
        or not loaded.unlocked_nodes.has("old_yard")
    ):
        return false
    if (
        not loaded.get("visited_nodes") is Array
        or not loaded.visited_nodes.has(loaded.get("current_node_id"))
    ):
        return false
    for id in loaded.visited_nodes + loaded.unlocked_nodes:
        if not registry.get_table("maps").has(id):
            return false
    if (
        not loaded.get("pending_travel") is Dictionary
        or not loaded.get("travel_history") is Array
        or not _whole(loaded.get("travel_counter"))
    ):
        return false
    if loaded.has("yard_corpses") and not loaded.yard_corpses.is_empty() and not _valid_corpses(loaded.yard_corpses, loaded.travel_counter):
        return false
    var pending: Dictionary = loaded.pending_travel
    if not pending.is_empty():
        if pending.get("party") != loaded.active_companions:
            return false
        if not pending.get("travel_id") is String or pending.travel_id.is_empty():
            return false
        var route: Dictionary = registry.get_document("routes").routes.get(pending.get("route_id"), {})
        if (
            route.is_empty()
            or pending.get("status") != "event_pending"
            or pending.get("from_node") != loaded.current_node_id
        ):
            return false
        if (
            route.from_node != pending.from_node
            or route.to_node != pending.get("to_node")
            or route.event_id != pending.get("event_id")
            or route.event_id.is_empty()
            or not _whole(pending.get("fuel_cost"))
        ):
            return false
    if not loaded.get("exploration", {}) is Dictionary or not loaded.get("exploration", {}).is_empty():
        return false
    if (
        not loaded.get("last_exploration_result", {}) is Dictionary
        or not loaded.get("cleared_exploration_maps", []) is Array
        or not loaded.get("pending_settlement", {}) is Dictionary
    ):
        return false
    var pending_record: Dictionary = loaded.get("pending_settlement", {})
    if not pending_record.is_empty():
        if pending_record.get("version") != 1 or not pending_record.get("settlement_id") is String or pending_record.settlement_id.is_empty():
            return false
        if not pending_record.get("overflow") is Dictionary or not pending_record.get("candidate") is Dictionary:
            return false
        if not loaded.exploration.is_empty():
            return false
        for resource_id in pending_record.overflow:
            if not registry.get_table("resources").has(resource_id) or not _whole(pending_record.overflow[resource_id]) or pending_record.overflow[resource_id] <= 0:
                return false
    var last: Dictionary = loaded.get("last_exploration_result", {})
    if last.has("report"):
        var report: Variant = last.report
        if not report is Dictionary or report.get("version") != REPORT_VERSION:
            return false
        if last.get("status") not in ["extracted", "failed"] or not last.get("resources") is Dictionary:
            return false
        if (
            not report.get("unread") is bool
            or not registry.get_document("explorations").maps.has(report.get("map_id"))
        ):
            return false
        if report.unread and (not pending.is_empty() or loaded.current_node_id != report.map_id):
            return false
        if (
            not _whole(report.get("ammo_spent"))
            or not _whole(report.get("health"))
            or not report.get("lost") is Dictionary
        ):
            return false
        if report.has("settlement_id") and (not report.settlement_id is String or report.settlement_id.is_empty()):
            return false
        if report.has("run_id") and (not report.run_id is String or report.run_id.is_empty()):
            return false
        if (
            report.health <= 0
            or (
                report.health
                > maxi(
                    registry.get_document("initial_state").party.max_health,
                    Crew.new(registry, loaded).maximum(Crew.LAN)
                )
            )
        ):
            return false
        for id in report.lost:
            if (
                last.resources.has(id)
                or not registry.get_table("resources").has(id)
                or not _whole(report.lost[id])
            ):
                return false
    if not last.get("resources", {}) is Dictionary:
        return false
    for item in last.get("resources", {}):
        if not registry.get_table("resources").has(item) or not _whole(last.resources[item]):
            return false
    if last.has("recovery"):
        var heal: Variant = last.recovery
        if not heal is Dictionary or not heal.get("boosted") is bool:
            return false
        for key in ["before", "after", "healed"]:
            if not _whole(heal.get(key)):
                return false
    return preload("res://scripts/core/economy_validator.gd").valid_state(registry, loaded)


func _valid_corpses(record: Variant, travel: int) -> bool:
    if not record is Dictionary or record.get("version") != 1 or not record.get("bodies") is Dictionary:
        return false
    if not _whole(record.get("travel")) or record.travel > travel:
        return false
    var doc: Dictionary = registry.get_document("explorations")
    var level: Dictionary = doc.maps.get(record.get("map_id"), {})
    if level.is_empty():
        return false
    var space = preload("res://scripts/core/yard_space.gd").new(level, doc.settings)
    for id in record.bodies:
        var body = record.bodies[id]
        if not level.enemies.any(func(e): return e.id == id) or not body is Dictionary:
            return false
        if (
            not body.get("searched") is bool
            or not body.get("source") is String
            or not body.get("owner") is String
        ):
            return false
        if body.has("remaining"):
            if not body.remaining is Dictionary:
                return false
            for resource_id in body.remaining:
                if not registry.get_table("resources").has(resource_id) or not _whole(body.remaining[resource_id]) or body.remaining[resource_id] <= 0:
                    return false
        if not _number(body.get("x")) or not _number(body.get("y")) or not _number(body.get("angle")):
            return false
        var point := Vector2(body.x, body.y)
        if not space.legal(point, 0) or space.safe(point):
            return false
    return true


func _number(value: Variant) -> bool:
    return (value is int or value is float) and is_finite(value)


func _whole(value: Variant) -> bool:
    return _number(value) and value >= 0 and value == floor(value)


func _valid_progress(loaded: Dictionary) -> bool:
    if not loaded.get("quests") is Dictionary or not loaded.quests.has("quest_departure"):
        return false
    for id in loaded.quests:
        if not registry.get_document("quests").quests.has(id) or not loaded.quests[id] is Dictionary:
            return false
        if loaded.quests[id].get("status") not in ["active", "claimed"]:
            return false
    var claimed: bool = loaded.quests.quest_departure.status == "claimed"
    if not loaded.get("unlocked_modules") is Array or not loaded.get("unlocked_nodes") is Array:
        return false
    if (
        claimed != loaded.quests.has("quest_red_relay")
        or claimed != loaded.unlocked_modules.has(registry.get_row("maps", "red_relay").required_module_id)
    ):
        return false
    if not claimed and loaded.unlocked_nodes.has("red_relay"):
        return false
    return true
