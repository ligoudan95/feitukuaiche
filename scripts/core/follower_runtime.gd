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


func move(a: Dictionary, dest: Vector2, dt: float, speed: float) -> void:
    var pos: Vector2 = a.position
    var next: Vector2 = ctx.battle.space.waypoint(pos, dest, a.radius)
    var motion = pos.move_toward(next, dt * speed) - pos
    a.position = ctx.battle.space.slide(pos, motion, a.radius, "", ctx.battle.blockers(a))
    var distance = pos.distance_to(a.position)
    a.moving = distance > 0.01
    if a.moving:
        a.face = pos.direction_to(a.position)
        a.stuck = 0.0
        a.stride += distance
        if a.stride >= ctx.battle.ai.step_stride_m * ctx.ppm:
            a.stride = 0.0
            ctx.battle.noise(a.position, ctx.battle.ai.step_m)
    elif pos.distance_to(dest) > a.radius:
        a.stuck += dt
        if a.stuck >= ctx.cfg.stuck_s:
            ctx.battle.space.grids.clear()
            a.stuck = 0.0
            ctx.notice = a.label + " 受阻 · 跟随指令重新集结"


func danger(a: Dictionary) -> Dictionary:
    for e in ctx.run.enemies:
        if e.defeated or not (e.warning or e.mode == "pounce"):
            continue
        var end: Vector2 = e.position + e.face * e.attack_range
        if (
            (
                Geometry2D.get_closest_point_to_segment(a.position, e.position, end).distance_to(a.position)
                <= a.radius + e.radius
            )
            and ctx.battle.space.obstruction(e.position, a.position) == INF
        ):
            return e
    return {}


func assist(a: Dictionary, dt: float) -> bool:
    var u = ctx.fallen_near(a, ctx.cfg.assist_m)
    if u.is_empty() or not ctx.danger(u).is_empty():
        return false
    for other in ctx.team:
        if other.job == "rescue" and other.target == u.id:
            return false
        if (
            other.id != ctx.battle.lead.id
            and not other.defeated
            and other.job == ""
            and other.position.distance_to(u.position) < a.position.distance_to(u.position)
            and ctx.battle.space.obstruction(other.position, u.position) == INF
            and ctx.danger(other).is_empty()
        ):
            return false
    for e in ctx.run.enemies:
        if e.defeated:
            continue
        if e.target == a.id and ctx.battle.sees(e.position):
            return false
        if (
            e.warning
            and (
                Geometry2D.segment_intersects_segment(
                    a.position, u.position, e.position, e.position + e.face * e.attack_range
                )
                != null
            )
        ):
            return false
    if a.position.distance_to(u.position) > ctx.cfg.rescue_m * ctx.ppm:
        ctx.move(a, u.position, dt, a.speed)
        return true
    return ctx.rescue(a, u)


func follow(a: Dictionary, side: int, dt: float) -> void:
    var lead: Dictionary = ctx.battle.lead
    a.moving = false
    if a.job == "rescue" or a.stunned:
        return
    var hazard = ctx.danger(a)
    if not hazard.is_empty():
        var dodge: Vector2 = hazard.face.orthogonal() * side * ctx.cfg.side_m * ctx.ppm
        if not ctx.battle.space.legal(a.position + dodge, a.radius):
            dodge = -dodge
        ctx.move(a, a.position + dodge, dt, a.speed)
        return
    if ctx.assist(a, dt):
        return
    if ctx.battle.engaged and a.health < a.max_health * ctx.cfg.low_hp:
        var retreat: Vector2 = lead.position
        var nearest = INF
        for e in ctx.run.enemies:
            if not ctx.eligible(e):
                continue
            for wall in ctx.battle.space.walls:
                var edge: Rect2 = wall.grow(a.radius + 1)
                for p in [
                    edge.position,
                    edge.end,
                    Vector2(edge.end.x, edge.position.y),
                    Vector2(edge.position.x, edge.end.y)
                ]:
                    var distance: float = a.position.distance_to(p)
                    if (
                        distance < nearest
                        and ctx.battle.space.legal(p, a.radius)
                        and ctx.battle.space.obstruction(e.position, p) < INF
                    ):
                        retreat = p
                        nearest = distance
        ctx.move(a, retreat, dt, a.speed)
        return
    var dest: Vector2 = (
        a.anchor
        if ctx.defend
        else (
            lead.position
            + (-ctx.formation + ctx.formation.orthogonal() * side).normalized() * ctx.cfg.follow_m * ctx.ppm
        )
    )
    if (
        not ctx.defend
        and (
            not ctx.battle.space.legal(dest, a.radius)
            or ctx.battle.space.obstruction(lead.position, dest, a.radius) < INF
        )
    ):
        dest = lead.position
    var distance: float = ctx.battle.space.path_distance(a.position, dest, a.radius)
    if not ctx.defend and distance > ctx.cfg.catch_m * ctx.ppm:
        a.catching = true
    elif distance <= ctx.cfg.release_m * ctx.ppm:
        a.catching = false
    var speed: float = a.speed
    if a.catching and not ctx.battle.engaged:
        speed = maxf(speed, lead.speed * ctx.cfg.catch_speed)
    a.think -= dt
    if a.think <= 0:
        a.think = ctx.battle.ai.sense_seconds
        a.aim_id = ctx.choose(a, float(a.gun.range_meters)).get("id", "")
        a.offset = Vector2.ZERO
        if a.aim_id == "" and not ctx.silent and not a.catching:
            for e in ctx.run.enemies:
                if not ctx.eligible(e):
                    continue
                for sign_value in [side, -side]:
                    var delta: Vector2 = (
                        a.position.direction_to(e.position).orthogonal()
                        * ctx.cfg.side_m
                        * ctx.ppm
                        * sign_value
                    )
                    var q: Vector2 = a.position + delta
                    if (
                        q.distance_to(dest) <= ctx.cfg.defend_m * ctx.ppm
                        and ctx.battle.space.legal(q, a.radius)
                        and ctx.battle.space.obstruction(q, e.position) == INF
                    ):
                        a.offset = q - dest
                        break
    if dest.distance_to(a.position) > a.radius or a.offset != Vector2.ZERO:
        ctx.move(a, dest + a.offset, dt, speed)
    if ctx.silent or a.catching or a.aim_id == "" or a.job != "":
        return
    var enemy: Dictionary = ctx.battle.actors.get(a.aim_id, {})
    if ctx.legal_target(a, enemy, float(a.gun.range_meters)):
        ctx.fire(a, enemy.position)
