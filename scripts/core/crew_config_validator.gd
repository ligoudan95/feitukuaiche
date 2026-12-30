extends RefCounted

const LAN = "lead_lan"
const MAI = "engineer_mai"
const REN = "scout_ren"
const SU = "medic_su"
const IDS = [LAN, MAI, REN, SU]
const SLOTS = ["weapon", "armor", "tool"]


static func validate(data, errors: Array) -> void:
    var abilities: Dictionary = data.get_document("skills")
    var items: Dictionary = data.get_table("equipment")
    var limits: Dictionary = data.get_document("party_rules")
    var specs: Dictionary = data.get_document("specialties")
    var required := {
        "cover_signal": ["radius", "armor", "duration"],
        "deploy_turret": ["range", "cast", "hp", "duration", "reach", "damage", "interval", "shots"],
        "mark_targets": ["range", "duration", "memory"],
        "field_heal": ["range", "radius", "hp", "charges"]
    }
    if (
        data.get_document("initial_state").state.get("protagonist_id") != LAN
        or data.get_table("protagonists").size() != 1
        or data.get_table("companions").size() != 3
        or data.get_document("initial_state").party.max_active != 2
    ):
        errors.append("initial_state.protagonist_id or companion slots")
    for doc in ["party_rules", "skills", "specialties"]:
        if data.get_document(doc).get("version") != 1:
            errors.append(doc + ".version")
    for id in IDS:
        var row: Dictionary = data.get_row("protagonists" if id == LAN else "companions", id)
        var skill: String = required.keys()[IDS.find(id)]
        if (
            row.get("skill_id") != skill
            or not items.has(row.get("starting_weapon_id"))
            or row.get("display_name", "") == ""
        ):
            errors.append(id + ".skill_id or starting_weapon_id")
        for key in ["max_health", "move_speed", "skill_cooldown_seconds"]:
            if not str(row.get(key)).is_valid_float() or float(row[key]) <= 0:
                errors.append(id + "." + key)
        if (
            not abilities.get(skill) is Dictionary
            or not abilities[skill].get("label") is String
            or abilities[skill].get("target") != ["self", "ground", "enemy", "ground"][IDS.find(id)]
        ):
            errors.append(skill + ".target")
            continue
        for key in required[skill]:
            if (
                not _positive(abilities[skill].get(key))
                or (
                    key in ["hp", "shots", "charges", "damage"]
                    and not data._positive_integer(abilities[skill][key])
                )
            ):
                errors.append(skill + "." + key)
    for id in items:
        var item: Dictionary = items.get(id, {})
        if (
            item.get("slot") not in SLOTS
            or item.get("binding") not in ["starter", "free", "loan"]
            or int(str(item.get("mass_grams"))) <= 0
            or float(str(item.get("speed"))) <= 0
            or not str(item.get("armor")).is_valid_float()
            or float(str(item.get("armor"))) < 0
            or float(str(item.get("armor"))) > 1
        ):
            errors.append("equipment." + id + ".slot/weight/modifiers")
        if (
            not str(item.get("capacity_g")).is_valid_int()
            or int(item.capacity_g) < 0
            or not str(item.get("mass_grams")).is_valid_int()
        ):
            errors.append("equipment." + id + ".mass_grams or capacity_g")
        if item.get("slot") == "weapon" and (not data.get_table("weapons").has(item.get("weapon_id"))):
            errors.append("equipment." + id + ".weapon_id")
    for gun in data.get_table("weapons").values():
        if (
            gun.get("fire_mode") not in ["auto", "single"]
            or not str(gun.get("magazine_size")).is_valid_int()
            or int(gun.magazine_size) < int(gun.ammo_cost_per_shot)
            or float(str(gun.get("reload_seconds"))) <= 0
            or float(str(gun.get("move_speed_multiplier"))) <= 0
        ):
            errors.append("weapons." + gun.id + ".fire_mode/magazine/reload/speed")
    for key in (
        "carry_ammo carry_med capacity_g reserve burst burst_pause follow_m defend_m side_m catch_m release_m catch_speed stuck_s focus_s low_hp rescue_m assist_m rescue_s revives revive_hp immune_s medicine_s medicine_hp bandage_hp injury_speed light_cost heavy_cost"
        . split(" ")
    ):
        if not _positive(limits.get(key)):
            errors.append("party_rules." + key)
    if not errors.is_empty():
        return
    for field in [
        "carry_ammo",
        "carry_med",
        "capacity_g",
        "reserve",
        "burst",
        "revives",
        "medicine_hp",
        "light_cost",
        "heavy_cost"
    ]:
        if not data._positive_integer(limits[field]):
            errors.append("party_rules." + field)
    if (
        limits.low_hp > 1
        or limits.release_m >= limits.catch_m
        or limits.catch_speed <= 1
        or limits.revive_hp > 1
        or limits.bandage_hp > 1
        or limits.injury_speed > 1
        or abilities.cover_signal.armor > 1
    ):
        errors.append("party_rules thresholds or skills.cover_signal.armor")
    if (
        not _positive(specs.get("fast_cast"))
        or not _positive(specs.get("gesture_m"))
        or not data.get_document("quests").quests.has(specs.get("quest"))
        or not specs.get("recycle") is Dictionary
    ):
        errors.append("specialties.quest or modifiers")


static func _positive(v: Variant) -> bool:
    return typeof(v) in [TYPE_FLOAT, TYPE_INT] and is_finite(v) and v > 0
