extends RefCounted


static func valid(model) -> bool:
    var SLOTS: Array = model.SLOTS
    var db = model.db
    var state: Dictionary = model.state
    var perks: Dictionary = model.perks
    var IDS: Array = model.character_ids()
    var LAN: String = db.get_document("initial_state").state.protagonist_id
    if (
        state.get("protagonist_id") != LAN
        or not state.get("crew") is Dictionary
        or state.crew.size() != IDS.size()
        or not state.get("gear") is Dictionary
        or not state.get("visit") is Dictionary
        or not state.get("loadout") is Dictionary
        or not state.get("growth") is Dictionary
    ):
        return false
    if (
        not state.growth.get("unlocked") is bool
        or (
            state.growth.get("unlocked")
            != (state.get("quests", {}).get(perks.quest, {}).get("status") == "claimed")
        )
        or (state.growth.get("choice") not in ["fast","recycle"] if state.growth.unlocked else state.growth.get("choice") != "")
    ):
        return false
    for key in ["ammo", "medical_supply"]:
        if not model.whole(state.loadout.get(key)) or state.loadout.size() != 2:
            return false
    for key in state.gear:
        var gear = state.gear[key]
        if (
            not key is String
            or key.is_empty()
            or not gear is Dictionary
            or not db.get_table("equipment").has(gear.get("type"))
            or gear.get("bound") not in IDS + [""]
            or gear.get("source") not in ["starter", "loan", "test", "shop"]
        ):
            return false
        if (
            (gear.type == "loan_pick" or gear.source == "loan")
            and (key != "loan_pick" or gear.bound != LAN or gear.type != "loan_pick" or gear.source != "loan")
        ):
            return false
        if gear.source == "starter" and (gear.bound == "" or key != "starter_" + gear.bound):
            return false
    var used := {}
    for id in IDS:
        var p = state.crew.get(id)
        var initial = state.gear.get("starter_" + id, {})
        if (
            initial.get("bound") != id
            or initial.get("type") != model.row(id).starting_weapon_id
            or initial.get("source") != "starter"
            or not p is Dictionary
            or not model.whole(p.get("health"))
            or p.health < 1
            or p.health > model.maximum(id)
            or p.get("injury") not in ["well", "light", "heavy"]
            or p.get("job") != model.row(id).get("train_role", "")
            or (p.injury == "heavy" and p.health != 1)
        ):
            return false
        for slot in SLOTS:
            var key = p.get(slot)
            if key == "":
                continue
            if (
                not key is String
                or used.has(key)
                or model.item(key).get("slot") != slot
                or state.gear[key].bound not in ["", id]
            ):
                return false
            used[key] = true
    return true
