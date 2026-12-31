extends RefCounted
const Crew = preload("res://scripts/core/crew_model.gd")
const SAVE_STRUCTURE_VERSION = preload("res://scripts/core/contracts.gd").SAVE_STRUCTURE_VERSION
const BUILD = preload("res://scripts/core/contracts.gd").BUILD


static func migrate(payload: Dictionary, registry) -> Dictionary:
    var version: Variant = payload.save_structure_version
    var loaded: Dictionary = payload.state.duplicate(true)
    var initial: Dictionary = registry.get_document("initial_state").state
    if version == 1:
        if payload.get("content_version", 1) != 1 or not loaded.get("unlocked_modules") is Array:
            return {}
        var defaults := initial.duplicate(true)
        loaded.merge(defaults, false)
        loaded.quests = defaults.quests
        loaded.unlocked_modules.erase(registry.get_row("maps", "red_relay").required_module_id)
        loaded.content_version = initial.content_version
    elif version == 2:
        if loaded.get("content_version") != 2 or payload.get("content_version") != 2:
            return {}
        loaded.content_version = initial.content_version
    elif (
        payload.get("build") != BUILD
        or payload.get("content_version") != initial.content_version
        or loaded.get("content_version") != initial.content_version
    ):
        return {}
    if version != SAVE_STRUCTURE_VERSION:
        if (
            loaded.has("crew")
            or not loaded.get("pending_travel") is Dictionary
            or not _whole(loaded.get("travel_counter"))
            or not loaded.get("active_companions") is Array
            or not loaded.get("quests") is Dictionary
            or not loaded.quests.get("quest_departure") is Dictionary
        ):
            return {}
        var old = loaded.get("player_health", registry.get_document("initial_state").party.max_health)
        if not _whole(old) or old <= 0 or old > registry.get_document("initial_state").party.max_health:
            return {}
        Crew.new(registry, loaded).initialize()
        if (
            loaded.get("current_node_id") == "old_yard"
            and loaded.get("cleared_exploration_maps") is Array
            and "old_yard" in loaded.cleared_exploration_maps
            and loaded.inventory.get("railway_map") == 1
        ):
            # Old saves had no per-box receipts. Close all original rewards and
            # expose only the outstanding quest quantity in the unlocked shelf.
            var yard: Dictionary = registry.get_document("explorations").maps.old_yard
            for box in yard.containers:
                loaded.visit.opened.append(box.id)
            if (
                loaded.quests.quest_departure.get("status") == "active"
                and _whole(loaded.inventory.get("mechanical_part"))
            ):
                for goal in registry.get_document("quests").quests.quest_departure.objectives:
                    if goal.target_id == "mechanical_part" and loaded.inventory.mechanical_part < goal.amount:
                        loaded.visit["legacy_parts"] = int(goal.amount - loaded.inventory.mechanical_part)
                        loaded.visit.opened.erase("shelf_crate")
    if not loaded.train.get("cars") is Array or not loaded.get("unlocked_nodes") is Array:
        return {}
    for car in loaded.train.cars:
        if not car is Dictionary or not car.get("installed_modules") is Array:
            return {}
    if loaded.has("economy") and not preload("res://scripts/core/economy_validator.gd").valid_state(registry,loaded):
        return {}
    preload("res://scripts/core/economy_policy.gd").initialize(registry, loaded)
    return loaded


static func _whole(value: Variant) -> bool:
    return (
        typeof(value) in [TYPE_FLOAT, TYPE_INT] and is_finite(value) and value >= 0 and value == floor(value)
    )
