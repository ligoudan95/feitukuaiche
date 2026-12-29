extends RefCounted

var registry
var state: Dictionary
var rules: Dictionary

func setup(data_registry, game_state: Dictionary) -> void:
    registry = data_registry
    state = game_state
    rules = registry.get_document("initial_state").party
    if not state.has("player_health"):
        state.player_health = int(rules.max_health)

func can_change_party() -> bool:
    return state.get("pending_travel", {}).is_empty() and state.get("exploration", {}).is_empty()

func set_party(ids: Array) -> Dictionary:
    if not can_change_party():
        return {"ok": false, "error": "请在停靠时调整队伍"}
    var error: String = registry.party_error(ids)
    if not error.is_empty():
        return {"ok": false, "error": error}
    state.active_companions = ids.duplicate()
    return {"ok": true}

func scout_hint(map_id: String) -> String:
    for id in state.active_companions:
        if registry.get_row("companions", id).combat_role == "scout":
            return registry.get_document("explorations").maps.get(map_id, {}).get("scout_hint", "")
    return ""

func recover(health: int) -> Dictionary:
    var multiplier := 1.0
    for id in state.active_companions:
        var row: Dictionary = registry.get_row("companions", id)
        if row.job_bonus_type == "heal_multiplier":
            multiplier *= float(row.job_bonus_value)
    state.player_health = mini(int(rules.max_health), health + roundi(float(rules.extraction_heal) * multiplier))
    return {"before": health, "after": state.player_health, "healed": state.player_health - health, "boosted": multiplier > 1.0}
