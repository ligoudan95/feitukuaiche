extends RefCounted

const Crew=preload("res://scripts/core/crew_model.gd")
var model: Crew
var registry
var state: Dictionary
var rules: Dictionary

func setup(data_registry, game_state: Dictionary) -> void:
    registry = data_registry
    state = game_state
    rules = registry.get_document("initial_state").party
    model = Crew.new(registry,state)
    model.initialize()

func can_change_party() -> bool:
    return state.get("pending_travel", {}).is_empty() and state.get("exploration", {}).is_empty()

func set_party(ids: Array) -> Dictionary:
    if not can_change_party():
        return {"ok": false, "error": "请在停靠时调整队伍"}
    var error: String = registry.party_error(ids)
    if not error.is_empty():
        return {"ok": false, "error": error}
    var old: Array=state.active_companions
    state.active_companions = ids.duplicate()
    if model.weight(model.carry())>model.capacity() or not ids.all(func(id):return model.available(id)):
        state.active_companions=old
        return {"ok":false,"error":"请先包扎重伤员或减少携行量"}
    return {"ok": true}

func scout_hint(map_id: String) -> String:
    for id in state.active_companions:
        if registry.get_row("companions", id).combat_role == "scout":
            return registry.get_document("explorations").maps.get(map_id, {}).get("scout_hint", "")
    return ""
