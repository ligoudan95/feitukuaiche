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


func skill_data(a: Dictionary) -> Dictionary:
    var s: Dictionary = ctx.crew.skills[a.skill].duplicate()
    if a.id == Crew.LAN and ctx.crew.upgraded():
        s.radius += ctx.crew.perks.gesture_m
    if a.id == Crew.MAI and ctx.crew.upgraded() and ctx.crew.state.growth.choice != "recycle":
        s.cast = ctx.crew.perks.fast_cast
    return s


func ability(point: Vector2, confirm = false) -> String:
    var a: Dictionary = ctx.battle.lead
    var s = ctx.skill_data(a)
    if a.cd > 0.000001 or a.job != "" or ctx.manual_busy or not ctx.battle.can_attack(a):
        return "冷却、读条或车门保护中"
    if a.id == Crew.SU and ctx.visit.charges <= 0:
        return "本次停靠急救已用完"
    if s.target != "self" and not confirm:
        ctx.preview = true
        return "指定目标 · 开火确认，取消键退出"
    if s.target == "enemy":
        var e = ctx.pointed(point)
        if e.is_empty():
            return "请指定已警戒的可见敌人"
        point = e.position
    if (
        s.target != "self"
        and (
            not point.is_finite()
            or a.position.distance_to(point) > s.range * ctx.ppm
            or not ctx.battle.sees(point)
            or not ctx.battle.space.legal(point, 0)
        )
    ):
        return "目标超距或被遮挡"
    match a.skill:
        "cover_signal":
            for u in ctx.team:
                if (
                    not u.defeated
                    and u.position.distance_to(a.position) <= s.radius * ctx.ppm
                    and ctx.battle.sees(u.position)
                ):
                    ctx.battle.effect(u, "cover", a.id, s.duration, s.armor)
        "deploy_turret":
            if not ctx.placement(a, point):
                return "需选择可达且无人占用的地面"
            a.point = point
            ctx.begin(a, "deploy", s.cast)
            ctx.preview = false
            return "架设中"
        "mark_targets":
            ctx.mark = ctx.pointed(point).id
            ctx.memory = point
            ctx.missing = 0
            ctx.marked_for = s.duration
        "field_heal":
            var gain = 0
            for u in ctx.team:
                if (
                    not u.defeated
                    and u.position.distance_to(point) <= s.radius * ctx.ppm
                    and ctx.battle.space.obstruction(point, u.position) == INF
                ):
                    var add = mini(s.hp, u.max_health - u.health)
                    u.health += add
                    gain += add
            if gain <= 0:
                return "范围内无人需要治疗"
            ctx.visit.charges -= 1
    ctx.preview = false
    a.cd = float(ctx.crew.row(a.id).skill_cooldown_seconds)
    ctx.run.player_health = a.health
    return s.label + " · 已施放"


func placement(a: Dictionary, p: Vector2) -> bool:
    if (
        a.defeated
        or a.id != ctx.battle.lead.id
        or not ctx.battle.can_attack(a)
        or not ctx.battle.sees(p)
        or a.position.distance_to(p) > ctx.crew.skills.deploy_turret.range * ctx.ppm
    ):
        return false
    if (
        ctx.battle.space.safe(p)
        or not ctx.battle.space.legal(p, a.radius)
        or ctx.battle.space.obstruction(a.position, p, a.radius) != INF
    ):
        return false
    for u in ctx.battle.actors.values():
        if not u.defeated and u.position.distance_to(p) < a.radius + u.radius:
            return false
    return true


func deploy(a: Dictionary) -> void:
    if not ctx.placement(a, a.point):
        ctx.notice = "部署位置已失效"
        return
    if not ctx.turret.is_empty():
        ctx.turret.defeated = true
    var s = ctx.skill_data(a)
    ctx.turret = ctx.battle.add_actor(
        "turret_" + str(ctx.battle.actors.size()), "turret", a.point, s.hp, a.id
    )
    ctx.turret.merge({"life": s.duration, "shots": s.shots, "gun_cd": 0.0, "face": Vector2.RIGHT})
    a.cd = float(ctx.crew.row(a.id).skill_cooldown_seconds)
    ctx.notice = "炮台就绪"


func turret_step(dt: float) -> void:
    if ctx.turret.is_empty() or ctx.turret.defeated:
        return
    ctx.turret.life -= dt
    ctx.turret.gun_cd -= dt
    if ctx.turret.life <= 0:
        ctx.turret.defeated = true
        return
    if ctx.turret.gun_cd > 0 or ctx.turret.shots <= 0 or ctx.silent or not ctx.battle.can_attack(ctx.turret):
        return
    var s: Dictionary = ctx.crew.skills.deploy_turret
    var enemy = ctx.choose(ctx.turret, s.reach)
    if enemy.is_empty():
        return
    ctx.turret.face = ctx.turret.position.direction_to(enemy.position)
    ctx.battle.launch(
        ctx.turret,
        ctx.turret.face,
        s.reach * ctx.ppm,
        s.damage,
        ctx.battle.settings.projectile_speed_mps * ctx.ppm
    )
    ctx.battle.sounds.append("shot")
    ctx.turret.shots -= 1
    ctx.turret.gun_cd = s.interval


func finish_deploy(a: Dictionary) -> bool:
    deploy(a)
    return true
