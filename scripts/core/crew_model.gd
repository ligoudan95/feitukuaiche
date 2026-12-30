extends RefCounted

const LAN = "lead_lan"
const MAI = "engineer_mai"
const REN = "scout_ren"
const SU = "medic_su"
const IDS = [LAN, MAI, REN, SU]
const SLOTS = ["weapon", "armor", "tool"]
var db
var state: Dictionary
var rules: Dictionary
var skills: Dictionary
var perks: Dictionary


static func validate_config(data, errors: Array) -> void:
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
    for id in ["smg_basic", "rifle_basic", "shotgun_basic", "plate_vest", "loan_pick", "field_pouch"]:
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
        if (
            item.get("slot") == "weapon"
            and (item.get("weapon_id") != id or not data.get_table("weapons").has(id))
        ):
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


func _init(data, current: Dictionary):
    db = data
    state = current
    rules = db.get_document("party_rules")
    skills = db.get_document("skills")
    perks = db.get_document("specialties")


func row(id: String) -> Dictionary:
    return db.get_row("protagonists" if id == LAN else "companions", id)


func roster() -> Array:
    return [LAN] + state.active_companions


func initialize() -> void:
    if state.has("crew"):
        return
    state.protagonist_id = LAN
    state.crew = {}
    state.gear = {}
    state.run_counter = 0
    state.loadout = {"ammo": rules.carry_ammo, "medical_supply": rules.carry_med}
    state.growth = {"unlocked": false, "choice": ""}
    for id in IDS:
        var r := row(id)
        var gun: String = "starter_" + id
        state.gear[gun] = {"type": r.starting_weapon_id, "bound": id, "source": "starter"}
        state.crew[id] = {
            "health": int(r.max_health),
            "injury": "well",
            "weapon": gun,
            "armor": "",
            "tool": "",
            "job": r.get("train_role", "")
        }
    var old: int = db.get_document("initial_state").party.max_health
    state.crew[LAN].health = ceili(float(state.get("player_health", old)) * maximum(LAN) / old)
    state.erase("player_health")
    if not state.pending_travel.is_empty():
        state.pending_travel.party = state.active_companions.duplicate()
    reset_visit()
    unlock()


func reset_visit() -> void:
    state.visit = {
        "id": state.travel_counter,
        "cooldowns": {},
        "charges": skills.field_heal.charges,
        "recovered": [],
        "opened": [],
        "enemies": {}
    }


func upgraded() -> bool:
    return state.growth.unlocked or state.get("playtest_growth", false)


func unlock() -> void:
    if state.quests.get(perks.quest, {}).get("status") == "claimed" and not state.growth.unlocked:
        state.growth = {"unlocked": true, "choice": "fast"}


func item(key: String) -> Dictionary:
    return db.get_row("equipment", state.gear[key].type) if state.gear.has(key) else {}


func weapon(id: String) -> Dictionary:
    return db.get_row("weapons", item(state.crew[id].weapon).get("weapon_id", ""))


func maximum(id: String) -> int:
    return int(row(id).max_health)


func stats(id: String) -> Dictionary:
    var person: Dictionary = state.crew[id]
    var armor := item(person.armor)
    var speed := (
        float(row(id).move_speed)
        * float(weapon(id).get("move_speed_multiplier", 1))
        * float(armor.get("speed", 1))
    )
    if person.injury == "light":
        speed *= rules.injury_speed
    return {
        "speed": speed * db.get_document("explorations").settings.movement_scale,
        "max_health": maximum(id),
        "armor": float(armor.get("armor", 0)),
        "gun": weapon(id),
        "skill": row(id).skill_id
    }


func available(id: String) -> bool:
    return state.crew[id].injury != "heavy" and state.crew[id].health > 0


func ready() -> bool:
    return (
        state.active_companions.size() == 2
        and roster().all(func(id): return available(id) and not weapon(id).is_empty())
    )


func can_unlock(actors: Dictionary = {}) -> bool:
    for id in [MAI, LAN]:
        if id not in roster() or not available(id) or (actors.has(id) and actors[id].defeated):
            continue
        if id == MAI or state.crew[id].tool == "loan_pick":
            return true
    return false


func capacity() -> int:
    var bonus := 0
    for id in roster():
        bonus = maxi(bonus, int(item(state.crew[id].tool).get("capacity_g", 0)))
    return int(rules.capacity_g) + bonus


func grams(key: String) -> int:
    return 0 if key == "railway_map" else roundi(float(db.get_row("resources", key).unit_weight) * 1000)


func weight(cargo: Dictionary) -> int:
    var total := 0
    for key in cargo:
        total += grams(key) * int(cargo[key])
    return total


func carry() -> Dictionary:
    var out: Dictionary = state.loadout.duplicate()
    for key in out:
        out[key] = mini(out[key], state.inventory[key])
    return out


func assign(id: String, slot: String, key: String) -> String:
    if not editable() or not state.crew.has(id) or slot not in SLOTS:
        return "请先停靠"
    var old: String = state.crew[id][slot]
    if old == key:
        return ""
    var other: String = ""
    if key != "":
        if item(key).get("slot") != slot or state.gear[key].bound not in ["", id]:
            return "绑定物品不能转交"
        for who in IDS:
            if state.crew[who][slot] == key:
                other = who
        if other != "":
            state.crew[other][slot] = old if old != "" and state.gear[old].bound == "" else ""
    state.crew[id][slot] = key
    if weight(carry()) > capacity():
        state.crew[id][slot] = old
        if other != "":
            state.crew[other][slot] = key
        return "请先减少携行物资"
    return ""


func editable() -> bool:
    return state.pending_travel.is_empty() and state.get("exploration", {}).is_empty()


func loan() -> String:
    if not editable() or state.current_node_id != "ash_station":
        return "请在灰烬站办理借还"
    if state.gear.has("loan_pick"):
        if state.crew[LAN].tool == "loan_pick":
            state.crew[LAN].tool = ""
        state.gear.erase("loan_pick")
        return ""
    state.gear["loan_pick"] = {"type": "loan_pick", "source": "loan", "bound": LAN}
    var error := assign(LAN, "tool", "loan_pick")
    if error != "":
        state.gear.erase("loan_pick")
    return error


func treat(id: String, free: bool) -> String:
    if not editable() or not state.crew.has(id):
        return "请先停靠"
    var person: Dictionary = state.crew[id]
    if free:
        if person.injury != "heavy":
            return "仅重伤可包扎"
        person.injury = "light"
        person.health = ceili(maximum(id) * rules.bandage_hp)
    else:
        var cost: int = rules.heavy_cost if person.injury == "heavy" else rules.light_cost
        if person.injury == "well" or state.inventory.medical_supply < cost:
            return "无伤势或药品不足"
        state.inventory.medical_supply -= cost
        person.health = maximum(id)
        person.injury = "well"
    return ""


func valid() -> bool:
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
    var v: Dictionary = state.visit
    if (
        not whole(state.get("travel_counter"))
        or not whole(state.get("run_counter"))
        or v.get("id") != state.travel_counter
        or not whole(v.get("charges"))
        or v.charges > skills.field_heal.charges
        or not v.get("cooldowns") is Dictionary
        or not v.get("recovered") is Array
        or not v.get("opened") is Array
        or not v.get("enemies") is Dictionary
    ):
        return false
    var map: Dictionary = db.get_document("explorations").maps.old_yard
    if v.has("legacy_parts"):
        if not whole(v.legacy_parts) or v.legacy_parts < 1 or "shelf_crate" in v.opened:
            return false
        var needed := 0
        for objective in db.get_document("quests").quests.quest_departure.objectives:
            if objective.target_id == "mechanical_part":
                needed = int(objective.amount)
        if not state.get("inventory") is Dictionary or not whole(state.inventory.get("mechanical_part")):
            return false
        if v.legacy_parts + state.inventory.mechanical_part > needed:
            return false
    for id in v.enemies:
        var index: Array = map.enemies.filter(func(e): return e.id == id)
        var enemy = v.enemies[id]
        if (
            index.is_empty()
            or not enemy is Dictionary
            or not whole(enemy.get("health"))
            or enemy.health < 1
            or not enemy.get("retreated") is bool
        ):
            return false
        if enemy.health > int(db.get_row("enemies", index[0].enemy_id).max_health):
            return false
    for id in v.opened:
        if not map.containers.any(func(box): return box.id == id) or v.opened.count(id) > 1:
            return false
    for id in v.cooldowns:
        if (
            id not in IDS
            or not (_positive(v.cooldowns[id]) or v.cooldowns[id] == 0)
            or v.cooldowns[id] > float(row(id).skill_cooldown_seconds)
        ):
            return false
    for id in v.recovered:
        if id not in IDS or v.recovered.count(id) > 1:
            return false
    if (
        not state.growth.get("unlocked") is bool
        or (
            state.growth.get("unlocked")
            != (state.get("quests", {}).get(perks.quest, {}).get("status") == "claimed")
        )
        or state.growth.get("choice") != ("fast" if state.growth.unlocked else "")
    ):
        return false
    for key in ["ammo", "medical_supply"]:
        if not whole(state.loadout.get(key)) or state.loadout.size() != 2:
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
            or initial.get("type") != row(id).starting_weapon_id
            or initial.get("source") != "starter"
            or not p is Dictionary
            or not whole(p.get("health"))
            or p.health < 1
            or p.health > maximum(id)
            or p.get("injury") not in ["well", "light", "heavy"]
            or p.get("job") != row(id).get("train_role", "")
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
                or item(key).get("slot") != slot
                or state.gear[key].bound not in ["", id]
            ):
                return false
            used[key] = true
    return true


static func whole(value: Variant) -> bool:
    return (
        typeof(value) in [TYPE_FLOAT, TYPE_INT] and is_finite(value) and value >= 0 and floor(value) == value
    )


func adjust(key: String, delta: int) -> String:
    if not editable() or not state.loadout.has(key):
        return "当前无法调整"
    var old: int = state.loadout[key]
    state.loadout[key] = clampi(int(carry()[key]) + delta, 0, state.inventory[key])
    if weight(carry()) > capacity():
        state.loadout[key] = old
        return "超出携行上限"
    return ""


func preview(id: String, slot: String, key: String) -> Dictionary:
    var copy = get_script().new(db, state.duplicate(true))
    var error: String = copy.assign(id, slot, key)
    if error != "":
        return {"error": error}
    var result: Dictionary = copy.stats(id)
    result.capacity = copy.capacity()
    return result
