extends RefCounted
var _source: WeakRef
var team: Array = []
var reserve: Array = []
var medicine: Array = []
var cfg: Dictionary = {}
var visit: Dictionary = {}
var preview := false
var manual_busy := false
var defend := false
var silent := false
var turret: Dictionary = {}
var mark := ""
var focus := ""
var memory := Vector2.ZERO
var missing := 0.0
var mark_memory := 0.0
var selected_id := ""
var unlock := false
var _weight := 0
var _skill: Dictionary = {}
var _leader := ""
var _rescuable: Dictionary = {}


func _init(service):
    _source = weakref(service)
    refresh()


func refresh() -> void:
    var service = _source.get_ref()
    if service == null or not service.is_active():
        return
    var s = service.squad
    var data: Dictionary = service.display_snapshot()
    team = data.team
    reserve = s.reserve.duplicate()
    medicine = s.medicine.duplicate()
    cfg = s.cfg.duplicate(true)
    visit = data.visit
    preview = data.preview
    manual_busy = data.manual_busy
    defend = data.defend
    silent = data.silent
    _weight = data.weight
    _skill = data.skill
    _leader = data.leader.id
    turret = s.turret.duplicate(true)
    mark = s.mark
    focus = s.focus
    missing = s.missing
    memory = s.memory
    mark_memory = s.crew.skills.mark_targets.memory
    selected_id = service.selected_id
    unlock = service.crew.can_unlock(service.battle.actors)
    _rescuable = s.fallen_near(service.battle.lead, cfg.rescue_m).duplicate(true)


func skill_data(actor: Dictionary) -> Dictionary:
    refresh()
    return _skill.duplicate(true)


func eligible(enemy: Dictionary) -> bool:
    return not enemy.is_empty() and not enemy.defeated and enemy.mode not in ["guard", "sleep", "return"]


func weight() -> int:
    return _weight


func fallen_near(_actor: Dictionary, _range: float) -> Dictionary:
    refresh()
    return _rescuable.duplicate(true)
