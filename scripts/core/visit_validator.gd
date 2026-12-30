extends RefCounted


static func valid(db, state: Dictionary, ids: Array, cooldown: Callable, whole: Callable) -> bool:
    var skills: Dictionary = db.get_document("skills")
    var v: Dictionary = state.visit
    if (
        not whole.call(state.get("travel_counter"))
        or not whole.call(state.get("run_counter"))
        or v.get("id") != state.travel_counter
        or not whole.call(v.get("charges"))
        or v.charges > skills.field_heal.charges
        or not v.get("cooldowns") is Dictionary
        or not v.get("recovered") is Array
        or not v.get("opened") is Array
        or not v.get("enemies") is Dictionary
        or (v.has("container_rewards") and not v.container_rewards is Dictionary)
    ):
        return false
    var maps: Dictionary = db.get_document("explorations").maps
    var selected: String = str(state.get("current_node_id", ""))
    # M8 saves did not carry a map ID while travelling. Historical yard data uses
    # the last recorded exploration; new M9 records should persist map_id.
    var map_id: String = str(v.get("map_id", selected))
    if not maps.has(map_id):
        map_id = str(state.get("last_exploration_result", {}).get("report", {}).get("map_id", "old_yard"))
    if not maps.has(map_id):
        return false
    var map: Dictionary = maps[map_id]
    if v.has("legacy_parts"):
        if not whole.call(v.legacy_parts) or v.legacy_parts < 1 or "shelf_crate" in v.opened:
            return false
        var needed := 0
        for objective in db.get_document("quests").quests.quest_departure.objectives:
            if objective.target_id == "mechanical_part":
                needed = int(objective.amount)
        if not state.get("inventory") is Dictionary or not whole.call(state.inventory.get("mechanical_part")):
            return false
        if v.legacy_parts + state.inventory.mechanical_part > needed:
            return false
    for id in v.enemies:
        var index: Array = map.enemies.filter(func(e): return e.id == id)
        var enemy = v.enemies[id]
        if (
            index.is_empty()
            or not enemy is Dictionary
            or not whole.call(enemy.get("health"))
            or enemy.health < 1
            or not enemy.get("retreated") is bool
        ):
            return false
        if enemy.health > int(db.get_row("enemies", index[0].enemy_id).max_health):
            return false
    for id in v.opened:
        if not map.containers.any(func(box): return box.id == id) or v.opened.count(id) > 1:
            return false
    if v.has("container_rewards"):
        for id in v.container_rewards:
            if not map.containers.any(func(box): return box.id == id) and not map.enemies.any(func(enemy): return enemy.id == id):
                return false
            if not v.container_rewards[id] is Dictionary:
                return false
            for resource_id in v.container_rewards[id]:
                if not db.get_table("resources").has(resource_id) or not whole.call(v.container_rewards[id][resource_id]) or v.container_rewards[id][resource_id] <= 0:
                    return false
    for id in v.cooldowns:
        if (
            id not in ids
            or not (
                (
                    typeof(v.cooldowns[id]) in [TYPE_FLOAT, TYPE_INT]
                    and is_finite(v.cooldowns[id])
                    and v.cooldowns[id] > 0
                )
                or v.cooldowns[id] == 0
            )
            or v.cooldowns[id] > float(cooldown.call(id))
        ):
            return false
    for id in v.recovered:
        if id not in ids or v.recovered.count(id) > 1:
            return false
    return true
