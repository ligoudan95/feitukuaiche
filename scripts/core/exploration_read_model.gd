extends RefCounted
# Presentation owns these copies. It has no write port back to the session.
const Space = preload("res://scripts/core/yard_space.gd")
var _source: WeakRef
var lead: Dictionary = {}
var run: Dictionary = {}
var level: Dictionary = {}
var settings: Dictionary = {}
var rules: Dictionary = {}
var actors: Dictionary = {}
var space
var clock := 0.0
var sight_radius := 0.0
var _risk := 0


func _init(service):
    _source = weakref(service)
    refresh()


func refresh() -> void:
    var source = _source.get_ref()
    if source == null or source.battle == null:
        return
    var b = source.battle
    run = b.run.duplicate(true)
    actors = b.actors.duplicate(true)
    lead = actors[b.lead.id]
    settings = b.settings.duplicate(true)
    rules = b.rules.duplicate(true)
    if level != b.level:
        level = b.level.duplicate(true)
        space = Space.new(level, settings)
    clock = b.clock
    sight_radius = b.sight_radius
    _risk = b.risk()


func sees(p: Vector2) -> bool:
    return (
        lead.position.distance_squared_to(p) <= sight_radius * sight_radius
        and space.obstruction(lead.position, p) == INF
    )


func risk() -> int:
    return _risk


func strength(unit: Dictionary, type: String) -> float:
    var groups := {}
    for fx in unit.effects.values():
        if fx.type == type:
            groups[fx.group] = maxf(groups.get(fx.group, 0), fx.value)
    var keys = groups.keys()
    keys.sort()
    var factor := 1.0
    for key in keys:
        factor *= 1.0 + groups[key] * (-1 if type == "cover" else 1)
    return absf(factor - 1)
