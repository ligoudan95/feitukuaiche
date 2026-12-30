extends RefCounted
const Crew = preload("res://scripts/core/crew_ids.gd")
const Space = preload("res://scripts/core/yard_space.gd")
const Context = preload("res://scripts/core/battle_context.gd")
var _context: WeakRef
var ctx: Context:
    get:
        return _context.get_ref()


func _init(context):
    _context = weakref(context)


func eligible(e: Dictionary) -> bool:
    return (
        not e.is_empty()
        and not e.defeated
        and e.mode not in ["sleep", "guard", "return"]
        and ctx.battle.sees(e.position)
    )


func pointed(point: Vector2) -> Dictionary:
    var chosen = {}
    var best = INF
    for e in ctx.run.enemies:
        var d: float = point.distance_to(e.position)
        if ctx.eligible(e) and d <= e.radius + ctx.battle.settings.projectile_radius_px and d < best:
            best = d
            chosen = e
    return chosen


func legal_target(a: Dictionary, e: Dictionary, reach: float) -> bool:
    if (
        not ctx.eligible(e)
        or a.position.distance_to(e.position) > reach * ctx.ppm
        or (
            ctx.battle.space.obstruction(a.position, e.position, ctx.battle.settings.projectile_radius_px)
            < INF
        )
    ):
        return false
    for other in ctx.run.enemies:
        if (
            other.id != e.id
            and not other.defeated
            and (
                Space.circle(
                    a.position,
                    e.position,
                    other.position,
                    other.radius + ctx.battle.settings.projectile_radius_px
                )
                < INF
            )
        ):
            return false
    return true


func choose(a: Dictionary, reach: float) -> Dictionary:
    var best = {}
    var rank = 99
    var shortest = INF
    for e in ctx.run.enemies:
        if not ctx.legal_target(a, e, reach):
            continue
        var score = (
            0
            if e.id == ctx.focus
            else (1 if e.id == ctx.mark else (2 if e.behavior.attack == "pounce" and e.warning else 3))
        )
        var d: float = a.position.distance_to(e.position)
        if score < rank or (score == rank and (d < shortest or (d == shortest and e.id < best.id))):
            best = e
            shortest = d
            rank = score
    return best
