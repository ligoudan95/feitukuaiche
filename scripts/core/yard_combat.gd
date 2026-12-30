extends RefCounted

const Space = preload("res://scripts/core/yard_space.gd")
var space: Space
var run: Dictionary
var rules: Dictionary
var ai: Dictionary
var settings: Dictionary
var level: Dictionary
var actors := {}
var lead: Dictionary
var sounds: Array[String] = []
var serial := 0
var entry: int
var clock := 0.0
var engaged := false
var tracks := {}
var fallen := false
var last_group := ""
var heard_claws := false
var sight_radius: float
var stride_distance := 0.0
var corpse_rewards: Dictionary

func _init(registry, state: Dictionary, number: int) -> void:
    entry = number
    run = state
    settings = registry.get_document("explorations").settings
    sight_radius = settings.vision_m * settings.pixels_per_meter
    level = registry.get_document("explorations").maps[run.map_id]
    space = Space.new(level, settings)
    rules = registry.get_document("combat_rules")
    ai = registry.get_document("enemy_behaviors")
    corpse_rewards = registry.get_document("loot_tables").corpses
    run.merge({"groups":[], "cleared_groups":[], "drops":{}, "seen":[]})
    lead = add_actor("lead", "crew", Space.point(level.spawn_slots[0]), run.player_health)
    for e in run.enemies:
        var row: Dictionary = registry.get_row("enemies", e.enemy_id)
        var p := Space.point(e.position)
        e.merge(add_actor(e.id, "enemy", p, e.health), true)
        actors[e.id] = e
        e.merge({"home":p, "row":row, "behavior":ai.types[e.enemy_id], "face":Vector2.LEFT,
            "mode":"sleep", "target":"", "last":p, "cool":0.0, "think":0.0, "hold":0.0,
            "warning":false, "locked":false, "elapsed":0.0, "shown":false, "retreated":false,
            "alerted":false, "attack_range":float(row.attack_range_meters)*settings.pixels_per_meter,
            "stuck":0.0, "retries":0, "moving":false, "rest":0.0, "threat":{}})

func add_actor(id: String, kind: String, pos: Vector2, hp: int, owner := "") -> Dictionary:
    var unit := {"id":id, "kind":kind, "owner":id if owner.is_empty() else owner,
        "position":pos, "health":hp, "max_health":hp, "defeated":false, "effects":{},
        "radius":settings.enemy_radius_px if kind == "enemy" else settings.crew_radius_px,
        "armor":0.0, "cover":0.0, "hurt":-INF, "flash":0.0, "stunned":false}
    actors[id] = unit
    return unit

func hostile(a: Dictionary, b: Dictionary) -> bool:
    return rules.factions[a.kind] != rules.factions[b.kind]

func sees(p: Vector2) -> bool:
    return lead.position.distance_squared_to(p) <= sight_radius*sight_radius and space.obstruction(lead.position,p) == INF

func activate(zone: String) -> void:
    if zone != "" and zone not in run.groups:
        run.groups.append(zone)
        for e in run.enemies:
            if e.group == zone and not e.defeated:
                e.mode = "guard"
                e.think = 0.0

func register_body(e: Dictionary, source: String, owner: String, searched := false) -> void:
    e.health = 0
    e.defeated = true
    e.mode = "dead"
    e.moving = false
    e.warning = false
    e.target = ""
    run.defeated_enemies.append(e.id)
    run.drops[e.id] = {"id":e.id,"source":source,"owner":owner,"position":e.position,
        "corpse":true,"searched":searched,"enemy_id":e.enemy_id,"face":e.face,
        "display_name":e.row.display_name+"尸体","requires_companion_id":"",
        "rewards":{} if searched else corpse_rewards[e.enemy_id].duplicate()}
    if not run.enemies.any(func(other): return other.group == e.group and not other.defeated):
        run.cleared_groups.append(e.group)

func restore_bodies(record: Dictionary) -> void:
    for id in record:
        var e: Dictionary = actors[id]
        var saved: Dictionary = record[id]
        e.position = Vector2(saved.x,saved.y)
        e.face = Vector2.from_angle(saved.angle)
        register_body(e,saved.source,saved.owner,saved.searched)

func body_record() -> Dictionary:
    var result := {}
    for body in run.drops.values():
        result[body.id] = {"x":body.position.x,"y":body.position.y,"angle":body.face.angle(),
            "source":body.source,"owner":body.owner,"searched":body.searched}
    return result

func enter(p: Vector2) -> void:
    lead.position = p
    var zone := space.group(p)
    if zone != last_group:
        activate(zone)
    last_group = zone
    if not heard_claws and p.distance_to(Space.point(level.claw_mark)) <= level.claw_mark.radius:
        sounds.append("growl")
        heard_claws = true
    for box in level.containers:
        if box.id not in run.seen and sees(Space.point(box.position)):
            run.seen.append(box.id)

func switch_to(id: String) -> bool:
    if not actors.has(id) or actors[id].defeated or actors[id].kind != "crew":
        return false
    lead = actors[id]
    last_group = space.group(lead.position)
    run.player_health = lead.health
    return true

func blockers(unit: Dictionary) -> Array:
    var bodies := []
    for other in actors.values():
        if not other.defeated and other.kind != "turret" and hostile(unit,other) and other.get("mode") != "sleep":
            bodies.append({"pos":other.position,"radius":other.radius})
    return bodies

func move_lead(motion: Vector2) -> void:
    if lead.stunned or lead.defeated:
        return
    var steps := maxi(1,ceili(motion.length()/space.cell))
    for i in steps:
        var before: Vector2 = lead.position
        enter(space.slide(before,motion/steps,lead.radius,"",blockers(lead)))
        stride_distance += before.distance_to(lead.position)
        if stride_distance >= ai.step_stride_m * settings.pixels_per_meter:
            stride_distance -= ai.step_stride_m * settings.pixels_per_meter
            sounds.append("step")
            noise(lead.position,ai.step_m)

func effect(unit: Dictionary, type: String, source: String, seconds: float, value := 1.0, group := "") -> void:
    if not rules.effects.has(type) or seconds <= 0:
        return
    var key := type + "/" + group + "/" + source
    unit.effects[key] = {"type":type,"source":source,"target":unit.id,"group":group,"value":value,"time":seconds}
    if type == "stun":
        unit.stunned = true
        if unit.kind == "enemy":
            unit.mode = "guard"
            unit.warning = false
            unit.moving = false

func strength(unit: Dictionary, type: String) -> float:
    var groups := {}
    for fx in unit.effects.values():
        if fx.type == type:
            groups[fx.group] = maxf(groups.get(fx.group,0),fx.value)
    var ids := groups.keys()
    ids.sort()
    var factor := 1.0
    for id in ids:
        factor *= 1.0 + groups[id] * (-1 if type == "cover" else 1)
    return absf(factor-1)

func can_attack(unit: Dictionary) -> bool:
    return not (unit.defeated or unit.stunned or space.safe(unit.position) or (unit.kind != "enemy" and space.safe(lead.position)))

func launch(unit: Dictionary, direction: Vector2, distance: float, damage: int, speed: float, pounce := false, angles := [0]) -> void:
    if not can_attack(unit) or direction.is_zero_approx():
        return
    var group := space.group(unit.position)
    # Restrict automatic friendly shots only. Hearing is resolved independently.
    var direct: bool = unit.id == lead.id
    var legal := []
    for u in actors.values():
        if not hostile(unit,u) or u.defeated or space.safe(u.position):
            continue
        if direct or unit.kind == "enemy" or (space.group(u.position) == group and group in run.groups):
            legal.append(u.id)
    legal.sort()
    serial += 1
    var totals := {}
    for i in angles.size():
        var shot := {"position":unit.position, "direction":direction.normalized().rotated(deg_to_rad(angles[i])),
            "source":unit.id, "owner":unit.owner, "origin":unit.position, "entry":entry, "sequence":serial,
            "pellet":i, "legal":legal, "direct":direct, "speed":speed, "remaining":distance, "totals":totals,
            "power":unit.get("power",1.0), "pounce":pounce,
            "damage":floori(float(damage)/angles.size()) + int(i < damage % angles.size())}
        run.projectiles.append(shot)
    unit.flash = 0.065
    if unit.kind != "enemy":
        noise(unit.position)

func noise(pos: Vector2, meters := -1.0) -> void:
    if space.safe(pos):
        return
    var radius: float = (ai.noise_m if meters < 0 else meters)*settings.pixels_per_meter
    for e in run.enemies:
        if e.defeated or e.stunned or e.mode not in ["sleep","guard","return","search","alert","chase"]:
            continue
        if e.mode == "chase" and visible(e,actors.get(e.target,{}),false):
            continue
        var reach := radius
        if space.obstruction(e.position,pos) < INF:
            reach *= ai.occluded_noise
        if e.position.distance_to(pos) <= reach:
            activate(e.group)
            alert(e,pos)

func alert(e: Dictionary, pos: Vector2) -> void:
    e.last = pos
    e.search = ai.search_seconds
    if e.mode not in ["alert","search"]:
        e.mode = "alert"
        e.target = ""
        e.think = ai.sense_seconds
    if not e.alerted:
        e.alerted = true
        for ally in run.enemies:
            if ally.group == e.group and ally.mode == "guard":
                ally.last = pos
                ally.mode = "alert"
                ally.alerted = true
                ally.think = ai.sense_seconds
                ally.search = ai.search_seconds

func hurt(target: Dictionary, shot: Dictionary) -> Dictionary:
    var source: Dictionary = actors[shot.source]
    if target.defeated or not hostile(source,target) or space.safe(target.position) or strength(target,"protection") > 0:
        return {}
    if target.get("mode") == "sleep":
        if not shot.direct:
            return {}
        activate(target.group)
    if not shot.totals.has(target.id):
        var kept: float = (1.0-target.armor)*(1.0-target.cover)*(1.0-strength(target,"cover"))
        var scale: float = maxf(1.0-rules.reduction_cap,kept)*(1.0+strength(target,"mark"))*shot.power*rules.difficulty
        shot.totals[target.id] = {"scale":scale,"raw":0,"paid":0}
    var sum: Dictionary = shot.totals[target.id]
    sum.raw += shot.damage
    var total := maxi(1,roundi(sum.raw*sum.scale))
    var amount: int = total - sum.paid
    if amount <= 0 or shot.damage <= 0:
        return {}
    sum.paid = total
    target.health = maxi(0,target.health-amount)
    target.hurt = clock
    target.defeated = target.health == 0
    if target.kind == "crew":
        effect(target,"protection",source.id,rules.protection_seconds)
        if target.id == lead.id:
            run.player_health = target.health
    elif target.kind == "enemy":
        target.threat[source.id] = clock
        if target.defeated:
            register_body(target,source.id,source.owner)
        elif not target.retreated and target.behavior.attack == "shot" and target.health <= target.max_health*target.behavior.retreat_hp:
            target.retreated = true
            target.warning = false
            target.mode = "retreat"
            target.rest = target.behavior.retreat_seconds
            target.retreat = space.limit(target.position + shot.origin.direction_to(target.position)*target.behavior.retreat_px)
            target.last = shot.origin
        elif target.mode in ["guard","return","search","alert"]:
            alert(target,shot.origin)
    return {"damage":amount,"target":target.id,"source":source.id,"defeated":target.defeated,
        "enemy_id":target.id,"enemy_type":target.get("enemy_id",""),"position":target.position}

func _contact(shot: Dictionary, dt: float) -> Dictionary:
    var a: Vector2 = shot.position
    var step := minf(shot.remaining,shot.speed*dt)
    var b: Vector2 = a + shot.direction*step
    var src: Dictionary = actors[shot.source]
    var r: float = src.radius if shot.pounce else settings.projectile_radius_px
    if shot.pounce:
        b = space.limit(b)
    var first := space.obstruction(a,b,r,src.kind == "enemy")
    var id := ""
    for candidate in shot.legal:
        var unit: Dictionary = actors[candidate]
        if unit.defeated or space.safe(unit.position):
            continue
        var t := Space.circle(a,b,unit.position,r+unit.radius)
        if t < first:
            first = t
            id = candidate
    var end := a.lerp(b,minf(1,first))
    return {"time":a.distance_to(end)/shot.speed,"target":id,"shot":shot,"end":end,
        "stop":first < INF or step >= shot.remaining or b.distance_to(a)+0.001 < step}

func _earlier(a: Dictionary, b: Dictionary) -> bool:
    if a.time != b.time:
        return a.time < b.time
    if a.shot.source != b.shot.source:
        return a.shot.source < b.shot.source
    if a.shot.sequence != b.shot.sequence:
        return a.shot.sequence < b.shot.sequence
    return a.shot.pellet < b.shot.pellet

func advance(dt: float) -> Array[Dictionary]:
    var hits: Array[Dictionary] = []
    clock += dt
    run.fire_cooldown = maxf(0,run.fire_cooldown-dt)
    for unit in actors.values():
        unit.flash = maxf(0,unit.flash-dt)
        for key in unit.effects.keys():
            unit.effects[key].time -= dt
            if unit.effects[key].time <= 0.000001:
                unit.effects.erase(key)
        unit.stunned = strength(unit,"stun") > 0
    var pending := []
    for shot in run.projectiles:
        pending.append(_contact(shot,dt))
    run.projectiles = []
    pending.sort_custom(_earlier)
    while not pending.is_empty():
        var c: Dictionary = pending.pop_front()
        var shot: Dictionary = c.shot
        var src: Dictionary = actors[shot.source]
        if shot.pounce and src.mode != "pounce":
            continue
        if c.target != "" and actors[c.target].defeated:
            pending.append(_contact(shot,dt))
            pending.sort_custom(_earlier)
            continue
        if shot.pounce:
            src.position = c.end.move_toward(shot.position,0.01) if c.stop else c.end
            if c.stop:
                src.mode = "recover"
                src.rest = src.behavior.miss_seconds if c.target == "" else 0.0
        if c.target != "":
            var hit := hurt(actors[c.target],shot)
            if not hit.is_empty():
                hit.position = c.end
                hits.append(hit)
        if not c.stop:
            shot.remaining -= shot.position.distance_to(c.end)
            shot.position = c.end
            run.projectiles.append(shot)
    if lead.defeated:
        fallen = true
        for id in actors:
            if switch_to(id):
                fallen = false
                break
    return hits

func visible(e: Dictionary, u: Dictionary, cone := true) -> bool:
    if u.is_empty() or u.defeated or space.safe(u.position):
        return false
    var offset: Vector2 = u.position-e.position
    var meters: float = offset.length()/settings.pixels_per_meter
    if meters > e.behavior.sight_m or space.obstruction(e.position,u.position) < INF:
        return false
    return not cone or meters <= ai.near_m or e.face.dot(offset.normalized()) >= cos(deg_to_rad(e.behavior.angle*0.5))

func choose(e: Dictionary) -> String:
    if e.hold > 0 and visible(e,actors.get(e.target,{}),false):
        return e.target
    var best := ""
    var rank := 3
    var distance := INF
    for u in actors.values():
        if not hostile(e,u) or not visible(e,u,e.target != u.id):
            continue
        var priority := 0 if clock-e.threat.get(u.id,-INF) <= ai.revenge_seconds else (1 if u.kind == "crew" else 2)
        var d: float = e.position.distance_squared_to(u.position)
        if priority < rank or (priority == rank and (d < distance or (d == distance and u.id < best))):
            best = u.id
            rank = priority
            distance = d
    return best

func sense(e: Dictionary) -> void:
    e.think = ai.sense_seconds
    var id := choose(e)
    if id != "":
        if e.mode in ["guard","return"] and e.position.distance_to(actors[id].position) > ai.near_m * settings.pixels_per_meter:
            alert(e,actors[id].position)
            return
        if e.target != id:
            e.hold = ai.hold_seconds
        e.target = id
        e.last = actors[id].position
        e.mode = "chase"
    elif e.mode in ["alert","chase"]:
        var u: Dictionary = actors.get(e.target,{})
        e.mode = "search"
        if not u.is_empty() and (u.defeated or space.safe(u.position)):
            e.mode = "return"
        e.search = ai.search_seconds
        e.target = ""

func walk(e: Dictionary, dest: Vector2, dt: float) -> void:
    var start: Vector2 = e.position
    var next := space.waypoint(start,dest,e.radius,Space.PURSUIT)
    var motion: Vector2 = start.move_toward(next,float(e.row.move_speed)*settings.movement_scale*dt)-start
    e.position = space.slide(start,motion,e.radius,Space.PURSUIT,blockers(e))
    e.moving = start.distance_to(e.position) > 0.01
    if e.moving:
        e.stuck = 0.0
        if e.mode != "chase":
            e.face = start.direction_to(e.position)
    elif e.mode == "return":
        e.stuck += dt
        if e.stuck >= ai.stuck_seconds:
            e.stuck = 0.0
            e.retries += 1
            if e.retries >= 2:
                e.mode = "guard"
                e.alerted = false
            else:
                for axis in [Vector2.UP,Vector2.DOWN,Vector2.LEFT,Vector2.RIGHT]:
                    var q: Vector2 = dest+axis*space.cell
                    if space.legal(q,e.radius,Space.PURSUIT):
                        e.fallback = q
                        break

func wind_up(e: Dictionary, dt: float) -> void:
    var target: Dictionary = actors[e.target]
    var dog: bool = e.behavior.attack == "pounce"
    if not (dog and e.locked):
        if not visible(e,target,false) or e.position.distance_to(target.position) > e.attack_range:
            e.warning = false
            e.mode = "return" if space.safe(target.position) else "search"
            e.search = ai.search_seconds
            e.think = ai.sense_seconds
            e.target = ""
            return
        if not e.locked and target.position != e.position:
            e.face = e.position.direction_to(target.position)
            e.last = target.position
    if not e.shown:
        return
    e.elapsed += dt
    var duration := float(e.row.warning_seconds)
    if not e.locked and e.elapsed >= duration*e.behavior.lock:
        e.locked = true
        sounds.append("lock" if not dog else "growl")
    if e.elapsed + 0.000001 < duration:
        return
    e.warning = false
    e.mode = "pounce" if dog else "recover"
    e.rest = 0.0
    launch(e,e.face,e.attack_range,int(e.row.damage),e.behavior.speed_mps*settings.pixels_per_meter,dog)
    sounds.append("rush" if dog else "shot")

func think(e: Dictionary, dt: float) -> void:
    if e.defeated:
        return
    if e.mode == "sleep":
        e.think -= dt
        if e.think > 0 and e.position.distance_to(lead.position) > ai.near_m*settings.pixels_per_meter:
            return
        e.think = ai.sense_seconds
        if not visible(e,lead):
            return
        activate(e.group)
    e.moving = false
    e.cool = maxf(0,e.cool-dt)
    e.hold = maxf(0,e.hold-dt)
    e.think -= dt
    if e.stunned or e.mode == "pounce":
        return
    if e.warning:
        if not e.shown:
            e.cool = float(e.row.attack_interval_seconds)
        wind_up(e,dt)
        return
    if e.mode in ["return","retreat","search","guard"] and visible(e,lead) and e.position.distance_to(lead.position) <= ai.near_m*settings.pixels_per_meter:
        e.mode = "chase"
        e.target = lead.id
        e.think = 0.0
        e.rest = 0.0
    if e.mode == "retreat":
        e.rest -= dt
        walk(e,e.retreat,dt)
        if not e.moving or e.rest <= 0 or e.position.distance_to(e.retreat) < 1:
            e.mode = "return" if space.safe(lead.position) else "search"
            e.search = ai.search_seconds
            e.think = 0.0
            e.target = ""
        return
    if e.mode == "recover":
        e.rest -= dt
        if e.rest > 0:
            return
        e.mode = "chase"
        e.think = 0.0
    if e.think <= 0.000001:
        sense(e)
    match e.mode:
        "alert":
            if e.last != e.position:
                e.face = e.position.direction_to(e.last)
        "search":
            e.search -= dt
            walk(e,e.last,dt)
            if e.search <= 0:
                e.mode = "return"
        "return":
            var home: Vector2 = e.get("fallback",e.home)
            walk(e,home,dt)
            if e.position.distance_to(home) < 1:
                e.mode = "guard"
                e.erase("fallback")
                e.retries = 0
                e.alerted = false
                e.face = Vector2.LEFT
        "chase":
            var target: Dictionary = actors[e.target]
            if not visible(e,target,false):
                return
            var d: float = e.position.distance_to(target.position)
            if d > 0:
                e.face = e.position.direction_to(target.position)
            e.last = target.position
            if e.cool <= 0.000001 and d <= e.attack_range:
                e.mode = "warn"
                e.warning = true
                e.locked = false
                e.shown = false
                e.elapsed = 0.0
                e.cool = float(e.row.attack_interval_seconds)
                sounds.append("warning" if e.behavior.attack == "shot" else "growl")
            elif d > e.behavior.get("max_m",float(e.row.attack_range_meters))*settings.pixels_per_meter:
                walk(e,target.position,dt)
            elif d < e.behavior.get("min_m",0)*settings.pixels_per_meter:
                walk(e,space.limit(e.position-e.face*space.cell),dt)

# A render acknowledgement is required before a telegraph can consume time.
func presented() -> void:
    for e in run.enemies:
        if e.warning:
            e.shown = true

func update_ai(dt: float) -> void:
    if fallen:
        return
    tracks.clear()
    for e in run.enemies:
        think(e,dt)
        if e.mode in ["alert","chase","warn","pounce","retreat","recover","search"]:
            tracks[e.group] = true
    engaged = not tracks.is_empty() or run.projectiles.any(func(s): return actors[s.source].kind == "enemy")

func risk() -> int:
    return mini(3,int(level.risk_zones.get(last_group,0)) + int(tracks.size() > 1))
