extends RefCounted

const Crew = preload("res://scripts/core/crew_model.gd")
const Space = preload("res://scripts/core/yard_space.gd")
var crew: Crew
var battle
var run: Dictionary
var cfg: Dictionary
var team: Array = []
var ppm: float
var reserve: Array = []
var medicine: Array = []
var carried: Dictionary
var used := {"ammo": 0, "medical_supply": 0}
var visit: Dictionary
var defend := false
var silent := false
var focus := ""
var lost := 0.0
var mark := ""
var memory := Vector2.ZERO
var missing := 0.0
var marked_for := 0.0
var turret: Dictionary = {}
var preview := false
var notice := ""
var formation := Vector2.RIGHT
var manual_busy := false


static func distribution(model: Crew) -> Dictionary:
    var left: int = model.carry().ammo
    var out := {}
    var seats := model.roster()
    for id in seats:
        out[id] = 0
    while left > 0:
        var previous := left
        for id in seats:
            if left > 0 and out[id] < ceili(float(model.weapon(id).get("magazine_size", 0)) / 2):
                out[id] += 1
                left -= 1
        if previous == left:
            break
    return {"magazines": out, "reserve": left}


func _init(model: Crew, field):
    crew = model
    battle = field
    run = battle.run
    cfg = model.rules
    ppm = battle.settings.pixels_per_meter
    visit = crew.state.visit.duplicate(true)
    carried = model.carry()
    var layout := distribution(model)
    supply("ammo", layout.reserve, "train")
    supply("medical_supply", carried.medical_supply, "train")
    for id in model.roster():
        var pose: Dictionary = battle.level.spawn_slots[team.size()]
        var person: Dictionary = model.state.crew[id]
        var a: Dictionary = (
            battle.lead if id == Crew.LAN else battle.add_actor(id, "crew", Space.point(pose), person.health)
        )
        a.merge(model.stats(id), true)
        a.merge(
            {
                "label": model.row(id).display_name,
                "face": Vector2.RIGHT,
                "cd": visit.cooldowns.get(id, 0.0),
                "gun_cd": 0.0,
                "mag": [],
                "held": [],
                "job": "",
                "time": 0.0,
                "duration": 0.0,
                "target": "",
                "point": Vector2.ZERO,
                "spent": 0,
                "burst": 0,
                "revived": 0,
                "down": false,
                "anchor": a.position,
                "catching": false,
                "stuck": 0.0,
                "stride": 0.0,
                "moving": false,
                "think": 0.0,
                "aim_id": "",
                "offset": Vector2.ZERO
            }
        )
        for i in int(layout.magazines[id]):
            a.mag.append("train")
        team.append(a)
    run.run_id = "%d:%d" % [visit.id, int(crew.state.run_counter) + 1]
    for enemy in run.enemies:
        if visit.enemies.has(enemy.id):
            enemy.health = visit.enemies[enemy.id].health
            enemy.retreated = visit.enemies[enemy.id].retreated


func supply(key: String, count: int, source: String) -> void:
    if key not in used:
        return
    var pool := reserve if key == "ammo" else medicine
    for i in count:
        pool.append(source)


func weight() -> int:
    var total := crew.weight(run.temporary_inventory)
    for key in used:
        total += (int(carried[key]) - int(used[key])) * crew.grams(key)
    return total


func consume(key: String, source: String) -> void:
    if source == "train":
        used[key] += 1
    else:
        run.temporary_inventory[key] -= 1
        if run.temporary_inventory[key] <= 0:
            run.temporary_inventory.erase(key)


func cancel(a: Dictionary) -> void:
    if a.job == "reload":
        reserve.append_array(a.held)
        a.held.clear()
        reserve.sort_custom(func(x, y): return x == "train" and y != "train")
    elif a.job == "medicine":
        medicine.push_front(a.held.pop_front())
    a.job = ""
    a.time = 0.0
    a.target = ""


func begin(a: Dictionary, action: String, seconds: float) -> void:
    a.job = action
    a.time = seconds
    a.duration = seconds


func reload_gun(a: Dictionary) -> bool:
    if a.defeated or a.stunned or a.job != "" or (a.id == battle.lead.id and (preview or manual_busy)):
        return false
    var count := mini(
        int(a.gun.magazine_size) - a.mag.size(),
        reserve.size() - (0 if a.id == battle.lead.id else int(cfg.reserve))
    )
    if count <= 0:
        return false
    for i in count:
        a.held.append(reserve.pop_front())
    begin(a, "reload", float(a.gun.reload_seconds))
    return true


func fire(a: Dictionary, aim: Vector2) -> Dictionary:
    var auto: bool = a.id != battle.lead.id
    if (
        a.job != ""
        or a.gun_cd > 0.000001
        or not battle.can_attack(a)
        or (auto and silent)
        or (not auto and (preview or manual_busy))
        or aim == a.position
        or not aim.is_finite()
    ):
        return {"ok": false}
    var w: Dictionary = a.gun
    if a.mag.size() < int(w.ammo_cost_per_shot):
        return {"ok": false, "error": "装填中" if reload_gun(a) else "备弹不足"}
    a.face = a.position.direction_to(aim)
    battle.launch(
        a,
        a.face,
        float(w.range_meters) * ppm,
        int(w.damage),
        battle.settings.projectile_speed_mps * ppm,
        false,
        battle.rules.spread.get(w.id, [0])
    )
    for i in int(w.ammo_cost_per_shot):
        consume("ammo", a.mag.pop_front())
        run.ammo_spent += 1
        a.spent += 1
    a.gun_cd = float(w.fire_interval_seconds)
    if auto:
        battle.sounds.append("shot")
    if auto and w.fire_mode == "auto":
        a.burst += 1
        if a.burst >= cfg.burst:
            a.burst = 0
            a.gun_cd = maxf(a.gun_cd, cfg.burst_pause)
    return {"ok": true}


func switch_actor(direction: int) -> bool:
    var prior: Dictionary = battle.lead
    for step in range(1, team.size()):
        var next: Dictionary = team[posmod(team.find(prior) + direction * step, team.size())]
        if next.defeated:
            continue
        if prior.job != "reload":
            cancel(prior)
        prior.anchor = prior.position
        prior.aim_id = ""
        preview = false
        next.catching = false
        if next.job == "rescue":
            cancel(next)
        return battle.switch_to(next.id)
    return false


func eligible(e: Dictionary) -> bool:
    return (
        not e.is_empty()
        and not e.defeated
        and e.mode not in ["sleep", "guard", "return"]
        and battle.sees(e.position)
    )


func pointed(point: Vector2) -> Dictionary:
    var chosen := {}
    var best := INF
    for e in run.enemies:
        var d: float = point.distance_to(e.position)
        if eligible(e) and d <= e.radius + battle.settings.projectile_radius_px and d < best:
            best = d
            chosen = e
    return chosen


func order(id: String, point: Vector2) -> String:
    match id:
        "follow", "defend":
            defend = id == "defend"
            for a in team:
                a.anchor = a.position
                a.catching = false
                a.stuck = 0.0
        "cease_fire":
            silent = not silent
            return "全队停火 · 可手射" if silent else "恢复自动射击"
        "focus_fire":
            var e := pointed(point)
            if e.is_empty():
                return "请指定可见且已警戒的敌人"
            focus = e.id
            lost = 0
    return ""


func skill_data(a: Dictionary) -> Dictionary:
    var s: Dictionary = crew.skills[a.skill].duplicate()
    if a.id == Crew.LAN and crew.upgraded():
        s.radius += crew.perks.gesture_m
    if a.id == Crew.MAI and crew.upgraded():
        s.cast = crew.perks.fast_cast
    return s


func ability(point: Vector2, confirm := false) -> String:
    var a: Dictionary = battle.lead
    var s := skill_data(a)
    if a.cd > 0.000001 or a.job != "" or manual_busy or not battle.can_attack(a):
        return "冷却、读条或车门保护中"
    if a.id == Crew.SU and visit.charges <= 0:
        return "本次停靠急救已用完"
    if s.target != "self" and not confirm:
        preview = true
        return "指定目标 · 开火确认，取消键退出"
    if s.target == "enemy":
        var e := pointed(point)
        if e.is_empty():
            return "请指定已警戒的可见敌人"
        point = e.position
    if (
        s.target != "self"
        and (
            not point.is_finite()
            or a.position.distance_to(point) > s.range * ppm
            or not battle.sees(point)
            or not battle.space.legal(point, 0)
        )
    ):
        return "目标超距或被遮挡"
    match a.id:
        Crew.LAN:
            for u in team:
                if (
                    not u.defeated
                    and u.position.distance_to(a.position) <= s.radius * ppm
                    and battle.sees(u.position)
                ):
                    battle.effect(u, "cover", a.id, s.duration, s.armor)
        Crew.MAI:
            if not placement(a, point):
                return "需选择可达且无人占用的地面"
            a.point = point
            begin(a, "deploy", s.cast)
            preview = false
            return "架设中"
        Crew.REN:
            mark = pointed(point).id
            memory = point
            missing = 0
            marked_for = s.duration
        Crew.SU:
            var gain := 0
            for u in team:
                if (
                    not u.defeated
                    and u.position.distance_to(point) <= s.radius * ppm
                    and battle.space.obstruction(point, u.position) == INF
                ):
                    var add := mini(s.hp, u.max_health - u.health)
                    u.health += add
                    gain += add
            if gain <= 0:
                return "范围内无人需要治疗"
            visit.charges -= 1
    preview = false
    a.cd = float(crew.row(a.id).skill_cooldown_seconds)
    run.player_health = a.health
    return s.label + " · 已施放"


func placement(a: Dictionary, p: Vector2) -> bool:
    if (
        a.defeated
        or a.id != battle.lead.id
        or not battle.can_attack(a)
        or not battle.sees(p)
        or a.position.distance_to(p) > crew.skills.deploy_turret.range * ppm
    ):
        return false
    if (
        battle.space.safe(p)
        or not battle.space.legal(p, a.radius)
        or battle.space.obstruction(a.position, p, a.radius) != INF
    ):
        return false
    for u in battle.actors.values():
        if not u.defeated and u.position.distance_to(p) < a.radius + u.radius:
            return false
    return true


func deploy(a: Dictionary) -> void:
    if not placement(a, a.point):
        notice = "部署位置已失效"
        return
    if not turret.is_empty():
        turret.defeated = true
    var s := skill_data(a)
    turret = battle.add_actor("turret_" + str(battle.actors.size()), "turret", a.point, s.hp, a.id)
    turret.merge({"life": s.duration, "shots": s.shots, "gun_cd": 0.0, "face": Vector2.RIGHT})
    a.cd = float(crew.row(a.id).skill_cooldown_seconds)
    notice = "炮台就绪"


func medicate() -> bool:
    var a: Dictionary = battle.lead
    if (
        a.defeated
        or a.stunned
        or not a.job.is_empty()
        or a.health >= a.max_health
        or medicine.is_empty()
        or preview
        or manual_busy
    ):
        return false
    a.held.append(medicine.pop_front())
    begin(a, "medicine", cfg.medicine_s)
    return true


func fallen_near(a: Dictionary, r: float) -> Dictionary:
    var selected := {}
    for u in team:
        if (
            not u.defeated
            or u.revived >= cfg.revives
            or u.position.distance_to(a.position) > r * ppm
            or battle.space.obstruction(a.position, u.position) < INF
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
        or a.position.distance_to(u.position) > cfg.rescue_m * ppm
        or battle.space.obstruction(a.position, u.position) != INF
        or not u.defeated
        or u.revived >= cfg.revives
        or a.defeated
        or a.stunned
        or a.job not in ["", "reload"]
        or preview and a.id == battle.lead.id
    ):
        return false
    for other in team:
        if other.job == "rescue" and other.target == u.id:
            if a.id != battle.lead.id:
                return false
            cancel(other)
    cancel(a)
    begin(a, "rescue", cfg.rescue_s)
    a.target = u.id
    return true


func tick_job(a: Dictionary, dt: float) -> void:
    if a.job == "":
        return
    if a.defeated or a.stunned or (a.hurt == battle.clock and a.job != "reload"):
        cancel(a)
        return
    if a.job == "rescue":
        var patient: Dictionary = battle.actors[a.target]
        if (
            not patient.defeated
            or a.position.distance_to(patient.position) > cfg.rescue_m * ppm
            or battle.space.obstruction(a.position, patient.position) != INF
        ):
            cancel(a)
            return
    a.time -= dt
    if a.time > 0.000001:
        return
    match a.job:
        "reload":
            a.mag.append_array(a.held)
            a.held.clear()
            a.mag.sort_custom(func(x, y): return x == "train" and y != "train")
        "deploy":
            deploy(a)
        "medicine":
            if a.health >= a.max_health:
                cancel(a)
                return
            consume("medical_supply", a.held.pop_front())
            a.health = mini(a.max_health, a.health + cfg.medicine_hp)
        "rescue":
            var u: Dictionary = battle.actors[a.target]
            u.health = ceili(u.max_health * cfg.revive_hp)
            u.defeated = false
            u.revived += 1
            battle.effect(u, "protection", a.id, cfg.immune_s)
            notice = u.label + " 已获救"
    a.job = ""
    a.target = ""
    a.time = 0.0


func legal_target(a: Dictionary, e: Dictionary, reach: float) -> bool:
    if (
        not eligible(e)
        or a.position.distance_to(e.position) > reach * ppm
        or battle.space.obstruction(a.position, e.position, battle.settings.projectile_radius_px) < INF
    ):
        return false
    for other in run.enemies:
        if (
            other.id != e.id
            and not other.defeated
            and (
                Space.circle(
                    a.position,
                    e.position,
                    other.position,
                    other.radius + battle.settings.projectile_radius_px
                )
                < INF
            )
        ):
            return false
    return true


func choose(a: Dictionary, reach: float) -> Dictionary:
    var best := {}
    var rank := 99
    var shortest := INF
    for e in run.enemies:
        if not legal_target(a, e, reach):
            continue
        var score := (
            0
            if e.id == focus
            else (1 if e.id == mark else (2 if e.behavior.attack == "pounce" and e.warning else 3))
        )
        var d: float = a.position.distance_to(e.position)
        if score < rank or (score == rank and (d < shortest or (d == shortest and e.id < best.id))):
            best = e
            shortest = d
            rank = score
    return best


func turret_step(dt: float) -> void:
    if turret.is_empty() or turret.defeated:
        return
    turret.life -= dt
    turret.gun_cd -= dt
    if turret.life <= 0:
        turret.defeated = true
        return
    if turret.gun_cd > 0 or turret.shots <= 0 or silent or not battle.can_attack(turret):
        return
    var s: Dictionary = crew.skills.deploy_turret
    var enemy := choose(turret, s.reach)
    if enemy.is_empty():
        return
    turret.face = turret.position.direction_to(enemy.position)
    battle.launch(turret, turret.face, s.reach * ppm, s.damage, battle.settings.projectile_speed_mps * ppm)
    battle.sounds.append("shot")
    turret.shots -= 1
    turret.gun_cd = s.interval


func move(a: Dictionary, dest: Vector2, dt: float, speed: float) -> void:
    var pos: Vector2 = a.position
    var next: Vector2 = battle.space.waypoint(pos, dest, a.radius)
    var motion := pos.move_toward(next, dt * speed) - pos
    a.position = battle.space.slide(pos, motion, a.radius, "", battle.blockers(a))
    var distance := pos.distance_to(a.position)
    a.moving = distance > 0.01
    if a.moving:
        a.face = pos.direction_to(a.position)
        a.stuck = 0.0
        a.stride += distance
        if a.stride >= battle.ai.step_stride_m * ppm:
            a.stride = 0.0
            battle.noise(a.position, battle.ai.step_m)
    elif pos.distance_to(dest) > a.radius:
        a.stuck += dt
        if a.stuck >= cfg.stuck_s:
            battle.space.grids.clear()
            a.stuck = 0.0
            notice = a.label + " 受阻 · 跟随指令重新集结"


func danger(a: Dictionary) -> Dictionary:
    for e in run.enemies:
        if e.defeated or not (e.warning or e.mode == "pounce"):
            continue
        var end: Vector2 = e.position + e.face * e.attack_range
        if (
            (
                Geometry2D.get_closest_point_to_segment(a.position, e.position, end).distance_to(a.position)
                <= a.radius + e.radius
            )
            and battle.space.obstruction(e.position, a.position) == INF
        ):
            return e
    return {}


func assist(a: Dictionary, dt: float) -> bool:
    var u := fallen_near(a, cfg.assist_m)
    if u.is_empty() or not danger(u).is_empty():
        return false
    for other in team:
        if other.job == "rescue" and other.target == u.id:
            return false
        if (
            other.id != battle.lead.id
            and not other.defeated
            and other.job == ""
            and other.position.distance_to(u.position) < a.position.distance_to(u.position)
            and battle.space.obstruction(other.position, u.position) == INF
            and danger(other).is_empty()
        ):
            return false
    for e in run.enemies:
        if e.defeated:
            continue
        if e.target == a.id and battle.sees(e.position):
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
    if a.position.distance_to(u.position) > cfg.rescue_m * ppm:
        move(a, u.position, dt, a.speed)
        return true
    return rescue(a, u)


func follow(a: Dictionary, side: int, dt: float) -> void:
    var lead: Dictionary = battle.lead
    a.moving = false
    if a.job == "rescue" or a.stunned:
        return
    var hazard := danger(a)
    if not hazard.is_empty():
        var dodge: Vector2 = hazard.face.orthogonal() * side * cfg.side_m * ppm
        if not battle.space.legal(a.position + dodge, a.radius):
            dodge = -dodge
        move(a, a.position + dodge, dt, a.speed)
        return
    if assist(a, dt):
        return
    if battle.engaged and a.health < a.max_health * cfg.low_hp:
        var retreat: Vector2 = lead.position
        var nearest := INF
        for e in run.enemies:
            if not eligible(e):
                continue
            for wall in battle.space.walls:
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
                        and battle.space.legal(p, a.radius)
                        and battle.space.obstruction(e.position, p) < INF
                    ):
                        retreat = p
                        nearest = distance
        move(a, retreat, dt, a.speed)
        return
    var dest: Vector2 = (
        a.anchor
        if defend
        else lead.position + (-formation + formation.orthogonal() * side).normalized() * cfg.follow_m * ppm
    )
    if (
        not defend
        and (
            not battle.space.legal(dest, a.radius)
            or battle.space.obstruction(lead.position, dest, a.radius) < INF
        )
    ):
        dest = lead.position
    var distance: float = battle.space.path_distance(a.position, dest, a.radius)
    if not defend and distance > cfg.catch_m * ppm:
        a.catching = true
    elif distance <= cfg.release_m * ppm:
        a.catching = false
    var speed: float = a.speed
    if a.catching and not battle.engaged:
        speed = maxf(speed, lead.speed * cfg.catch_speed)
    a.think -= dt
    if a.think <= 0:
        a.think = battle.ai.sense_seconds
        a.aim_id = choose(a, float(a.gun.range_meters)).get("id", "")
        a.offset = Vector2.ZERO
        if a.aim_id == "" and not silent and not a.catching:
            for e in run.enemies:
                if not eligible(e):
                    continue
                for sign_value in [side, -side]:
                    var delta: Vector2 = (
                        a.position.direction_to(e.position).orthogonal() * cfg.side_m * ppm * sign_value
                    )
                    var q: Vector2 = a.position + delta
                    if (
                        q.distance_to(dest) <= cfg.defend_m * ppm
                        and battle.space.legal(q, a.radius)
                        and battle.space.obstruction(q, e.position) == INF
                    ):
                        a.offset = q - dest
                        break
    if dest.distance_to(a.position) > a.radius or a.offset != Vector2.ZERO:
        move(a, dest + a.offset, dt, speed)
    if silent or a.catching or a.aim_id == "" or a.job != "":
        return
    var enemy: Dictionary = battle.actors.get(a.aim_id, {})
    if legal_target(a, enemy, float(a.gun.range_meters)):
        fire(a, enemy.position)


func tick(dt: float) -> void:
    if focus != "":
        var e: Dictionary = battle.actors[focus]
        lost = 0.0 if battle.sees(e.position) else lost + dt
        if e.defeated or lost >= cfg.focus_s:
            focus = ""
    if mark != "":
        var e: Dictionary = battle.actors[mark]
        marked_for -= dt
        if battle.sees(e.position):
            memory = e.position
            missing = 0
        else:
            missing += dt
        if e.defeated or marked_for <= 0 or missing >= crew.skills.mark_targets.memory:
            mark = ""
    for a in team:
        if a.defeated:
            cancel(a)
            a.down = true
            a.effects.clear()
            continue
        a.cd = maxf(0, a.cd - dt)
        tick_job(a, dt)
    var side := -1
    for a in team:
        if a.id != battle.lead.id and not a.defeated:
            follow(a, side, dt)
            side = 1
    turret_step(dt)
    run.player_health = battle.lead.health


func settle(failed: bool) -> Dictionary:
    var recovery := {}
    var stats := {}
    var boosted: bool = not failed and Crew.SU in crew.roster() and not battle.actors[Crew.SU].defeated
    var gain: float = crew.db.get_document("initial_state").party.extraction_heal
    if boosted:
        gain *= float(crew.row(Crew.SU).job_bonus_value)
    for a in team:
        cancel(a)
        var person: Dictionary = crew.state.crew[a.id]
        visit.cooldowns[a.id] = a.cd
        var before: int = a.health
        if a.defeated or failed:
            person.injury = "heavy"
            person.health = 1
        else:
            if a.down or a.revived > 0:
                person.injury = "light"
            person.health = before
            if a.id not in visit.recovered:
                person.health = mini(a.max_health, before + roundi(gain))
                visit.recovered.append(a.id)
        if a.id == Crew.LAN:
            recovery = {
                "before": before,
                "after": person.health,
                "healed": maxi(0, person.health - before),
                "boosted": boosted
            }
        stats[a.id] = {
            "health": person.health, "injury": person.injury, "spent": a.spent, "revived": a.revived
        }
    visit.opened = run.cleared_containers.duplicate()
    if "shelf_crate" in visit.opened:
        visit.erase("legacy_parts")
    visit.enemies = {}
    for e in run.enemies:
        if not e.defeated:
            visit.enemies[e.id] = {"health": e.health, "retreated": e.retreated}
    crew.state.visit = visit
    crew.state.run_counter += 1
    return {"recovery": recovery, "stats": stats}
