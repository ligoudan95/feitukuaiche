extends RefCounted
const Context = preload("res://scripts/core/battle_context.gd")
var _context: WeakRef
var ctx: Context:
    get:
        return _context.get_ref()


func _init(context):
    _context = weakref(context)


func tick_job(a: Dictionary, dt: float) -> void:
    if a.job == "":
        return
    if a.defeated or a.stunned or (a.hurt == ctx.battle.clock and a.job != "reload"):
        ctx.cancel(a)
        return
    if a.job == "rescue":
        var patient: Dictionary = ctx.battle.actors[a.target]
        if (
            not patient.defeated
            or a.position.distance_to(patient.position) > ctx.cfg.rescue_m * ctx.ppm
            or ctx.battle.space.obstruction(a.position, patient.position) != INF
        ):
            ctx.cancel(a)
            return
    a.time -= dt
    if a.time > 0.000001:
        return
    if ctx.completions.has(a.job):
        if not ctx.completions[a.job].call(a):
            return
    a.job = ""
    a.target = ""
    a.time = 0.0
