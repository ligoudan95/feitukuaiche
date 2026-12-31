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
    preload("res://scripts/core/crew_config_validator.gd").validate(data, errors)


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
    if not db.content_lock.is_empty():
        state.content_packs = db.content_lock.duplicate(true)
        for resource in db.get_table("resources"):
            if not state.inventory.has(resource):
                state.inventory[resource] = 0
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
    state.growth = preload("res://scripts/core/growth_policy.gd").apply(db, state)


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
    return preload("res://scripts/core/loadout_policy.gd").capacity(
        state.crew, roster(), state.gear, db.get_table("equipment"), int(rules.capacity_g)
    )


func grams(key: String) -> int:
    return preload("res://scripts/core/loadout_policy.gd").grams(db.get_row("resources", key))


func weight(cargo: Dictionary) -> int:
    return preload("res://scripts/core/loadout_policy.gd").weight(cargo, db.get_table("resources"))


func carry() -> Dictionary:
    return preload("res://scripts/core/loadout_policy.gd").carry(state.loadout, state.inventory)


func assign(id: String, slot: String, key: String) -> String:
    var result: Dictionary = preload("res://scripts/core/transaction_service.gd").execute(
        state,
        "gear/assign",
        ["crew"],
        func(candidate):
            var owner = get_script().new(db, candidate)
            var error: String = owner._assign(id, slot, key)
            return {"ok": error == "", "error": error}
    )
    return "" if result.ok else result.error


func _assign(id: String, slot: String, key: String) -> String:
    if not editable() or not state.crew.has(id) or slot not in SLOTS:
        return "请先停靠"
    var result: Dictionary = preload("res://scripts/core/equipment_policy.gd").propose(
        state.crew, state.gear, db.get_table("equipment"), id, slot, key
    )
    if not result.ok:
        return result.error
    state.crew = result.crew
    var storage_error: String = preload("res://scripts/core/economy_policy.gd").fits(db,state)
    if not storage_error.is_empty(): return storage_error
    return "" if weight(carry()) <= capacity() else "请先减少携行物资"


func editable() -> bool:
    return state.pending_travel.is_empty() and state.get("exploration", {}).is_empty() and state.get("pending_settlement",{}).is_empty()


func loan() -> String:
    var result: Dictionary = preload("res://scripts/core/transaction_service.gd").execute(
        state,
        "gear/loan",
        ["crew", "gear"],
        func(candidate):
            var owner = get_script().new(db, candidate)
            var message: String = owner._loan()
            return {"ok": message == "", "error": message}
    )
    return "" if result.ok else result.error


func _loan() -> String:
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
    return preload("res://scripts/core/medical_service.gd").treat(self, id, free)


func person(id:String)->Dictionary:
    return state.crew[id].duplicate(true)
func run_counter()->int:
    return int(state.run_counter)
func visit_snapshot()->Dictionary:
    return state.visit.duplicate(true)

func character_ids() -> Array:
    return db.get_table("protagonists").keys() + db.get_table("companions").keys()


func valid() -> bool:
    return preload("res://scripts/core/crew_state_validator.gd").valid(self)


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
