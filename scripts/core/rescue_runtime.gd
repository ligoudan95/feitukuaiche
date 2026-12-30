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


func medicate() -> bool:
    var a: Dictionary = ctx.battle.lead
    if (
        a.defeated
        or a.stunned
        or not a.job.is_empty()
        or a.health >= a.max_health
        or ctx.medicine.is_empty()
        or ctx.preview
        or ctx.manual_busy
    ):
        return false
    a.held.append(ctx.medicine.pop_front())
    ctx.begin(a, "medicine", ctx.cfg.medicine_s)
    return true


func fallen_near(a: Dictionary, r: float) -> Dictionary:
    var selected = {}
    for u in ctx.team:
        if (
            not u.defeated
            or u.revived >= ctx.cfg.revives
            or u.position.distance_to(a.position) > r * ctx.ppm
            or ctx.battle.space.obstruction(a.position, u.position) < INF
        ):
            continue
        if u.id == Crew.LAN:
            return u
        if selected.is_empty() or u.hurt < selected.hurt:
            selected = u
    return selected


func rescue(a: Dictionary, u: Dictionary) -> bool:
    if (
        u.is_empty()
        or a.position.distance_to(u.position) > ctx.cfg.rescue_m * ctx.ppm
        or ctx.battle.space.obstruction(a.position, u.position) != INF
        or not u.defeated
        or u.revived >= ctx.cfg.revives
        or a.defeated
        or a.stunned
        or a.job not in ["", "reload"]
        or ctx.preview and a.id == ctx.battle.lead.id
    ):
        return false
    for other in ctx.team:
        if other.job == "rescue" and other.target == u.id:
            if a.id != ctx.battle.lead.id:
                return false
            ctx.cancel(other)
    ctx.cancel(a)
    ctx.begin(a, "rescue", ctx.cfg.rescue_s)
    a.target = u.id
    return true


func finish_medicine(a: Dictionary) -> bool:
    if a.health >= a.max_health:
        ctx.cancel(a)
        return false
    ctx.consume("medical_supply", a.held.pop_front())
    a.health = mini(a.max_health, a.health + ctx.cfg.medicine_hp)
    return true


func finish_rescue(a: Dictionary) -> bool:
    var u: Dictionary = ctx.battle.actors[a.target]
    u.health = ceili(u.max_health * ctx.cfg.revive_hp)
    u.defeated = false
    u.revived += 1
    ctx.battle.effect(u, "protection", a.id, ctx.cfg.immune_s)
    ctx.notice = u.label + " 已获救"
    return true
