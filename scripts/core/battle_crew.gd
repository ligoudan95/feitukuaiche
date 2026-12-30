extends RefCounted
const Ids = preload("res://scripts/core/crew_ids.gd")
const LAN = Ids.LAN
const MAI = Ids.MAI
const REN = Ids.REN
const SU = Ids.SU
var state: Dictionary
var rules: Dictionary
var skills: Dictionary
var perks: Dictionary
var db
var character_ids:Array=[]
var cooldowns:Dictionary={}
var _rows: Dictionary = {}
var _stats: Dictionary = {}
var _carry: Dictionary
var _roster: Array
var _upgraded: bool


func _init(model):
    state = {}
    for key in [
        "crew",
        "visit",
        "growth",
        "gear",
        "active_companions",
        "travel_counter",
        "loadout",
        "inventory",
        "run_counter"
    ]:
        var value = model.state[key]
        state[key] = value.duplicate(true) if typeof(value) in [TYPE_ARRAY, TYPE_DICTIONARY] else value
    rules = model.rules.duplicate(true)
    skills = model.skills.duplicate(true)
    perks = model.perks.duplicate(true)
    db = preload("res://scripts/core/content_view.gd").new(model.db)
    _roster = model.roster().duplicate()
    _carry = model.carry().duplicate()
    character_ids=model.character_ids().duplicate()
    for id in character_ids:
        cooldowns[id]=model.row(id).skill_cooldown_seconds
    _upgraded = model.upgraded()
    for id in model.character_ids():
        _rows[id] = model.row(id).duplicate(true)
        _stats[id] = model.stats(id).duplicate(true)


func row(id: String) -> Dictionary:
    return _rows[id].duplicate(true)


func stats(id: String) -> Dictionary:
    return _stats[id].duplicate(true)


func weapon(id: String) -> Dictionary:
    return _stats[id].gun.duplicate(true)


func roster() -> Array:
    return _roster.duplicate()


func carry() -> Dictionary:
    return _carry.duplicate()


func upgraded() -> bool:
    return _upgraded


func grams(key: String) -> int:
    return preload("res://scripts/core/loadout_policy.gd").grams(db.get_row("resources", key))


func weight(cargo: Dictionary) -> int:
    return preload("res://scripts/core/loadout_policy.gd").weight(cargo, db.get_table("resources"))

func person(id:String)->Dictionary:
    return state.crew[id].duplicate(true)
func run_counter()->int:
    return int(state.run_counter)
func visit_snapshot()->Dictionary:
    return state.visit.duplicate(true)
func skill_memory()->float:
    return float(skills.mark_targets.memory)
