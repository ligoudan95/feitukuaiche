extends RefCounted
const Crew = preload("res://scripts/core/crew_ids.gd")
const Ids = preload("res://scripts/core/crew_ids.gd")
const BattleCrew = preload("res://scripts/core/battle_crew.gd")
const CharacterModel = preload("res://scripts/core/crew_model.gd")
const Space = preload("res://scripts/core/yard_space.gd")
const Context = preload("res://scripts/core/battle_context.gd")
var context: Context
var systems: Dictionary = {}
var mark_memory:
    get:
        return crew.skill_memory
var crew:
    get:
        return context.crew
    set(value):
        context.crew = value
var battle:
    get:
        return context.battle
    set(value):
        context.battle = value
var run:
    get:
        return context.run
    set(value):
        context.run = value
var cfg:
    get:
        return context.cfg
    set(value):
        context.cfg = value
var team:
    get:
        return context.team
    set(value):
        context.team = value
var ppm:
    get:
        return context.ppm
    set(value):
        context.ppm = value
var reserve:
    get:
        return context.reserve
    set(value):
        context.reserve = value
var medicine:
    get:
        return context.medicine
    set(value):
        context.medicine = value
var carried:
    get:
        return context.carried
    set(value):
        context.carried = value
var used:
    get:
        return context.used
    set(value):
        context.used = value
var visit:
    get:
        return context.visit
    set(value):
        context.visit = value
var defend:
    get:
        return context.defend
    set(value):
        context.defend = value
var silent:
    get:
        return context.silent
    set(value):
        context.silent = value
var focus:
    get:
        return context.focus
    set(value):
        context.focus = value
var lost:
    get:
        return context.lost
    set(value):
        context.lost = value
var mark:
    get:
        return context.mark
    set(value):
        context.mark = value
var memory:
    get:
        return context.memory
    set(value):
        context.memory = value
var missing:
    get:
        return context.missing
    set(value):
        context.missing = value
var marked_for:
    get:
        return context.marked_for
    set(value):
        context.marked_for = value
var turret:
    get:
        return context.turret
    set(value):
        context.turret = value
var preview:
    get:
        return context.preview
    set(value):
        context.preview = value
var notice:
    get:
        return context.notice
    set(value):
        context.notice = value
var formation:
    get:
        return context.formation
    set(value):
        context.formation = value
var manual_busy:
    get:
        return context.manual_busy
    set(value):
        context.manual_busy = value


static func distribution(model)->Dictionary:
    var left:int=model.carry().ammo
    var out:Dictionary={}
    for id in model.roster():out[id]=0
    while left>0:
        var before:=left
        for id in model.roster():
            if left>0 and out[id]<ceili(float(model.weapon(id).get("magazine_size",0))/2):
                out[id]+=1
                left-=1
        if left==before:break
    return {"magazines":out,"reserve":left}



func _init(model: CharacterModel, field):
    context = Context.new()
    crew = preload("res://scripts/core/battle_crew.gd").new(model)
    battle = field
    run = battle.run
    cfg = crew.rules
    ppm = battle.settings.pixels_per_meter
    visit = crew.visit_snapshot().duplicate(true)
    systems = {
        "ammunition": preload("res://scripts/core/ammunition_runtime.gd").new(context),
        "targeting": preload("res://scripts/core/targeting_runtime.gd").new(context),
        "skills": preload("res://scripts/core/skill_runtime.gd").new(context),
        "rescue": preload("res://scripts/core/rescue_runtime.gd").new(context),
        "actions": preload("res://scripts/core/action_runtime.gd").new(context),
        "followers": preload("res://scripts/core/follower_runtime.gd").new(context)
    }
    carried = model.carry()
    context.ports["supply"] = systems["ammunition"].supply
    context.ports["weight"] = systems["ammunition"].weight
    context.ports["consume"] = systems["ammunition"].consume
    context.ports["cancel"] = systems["ammunition"].cancel
    context.ports["begin"] = systems["ammunition"].begin
    context.ports["reload_gun"] = systems["ammunition"].reload_gun
    context.ports["fire"] = systems["ammunition"].fire
    context.ports["eligible"] = systems["targeting"].eligible
    context.ports["pointed"] = systems["targeting"].pointed
    context.ports["legal_target"] = systems["targeting"].legal_target
    context.ports["choose"] = systems["targeting"].choose
    context.ports["skill_data"] = systems["skills"].skill_data
    context.ports["ability"] = systems["skills"].ability
    context.ports["placement"] = systems["skills"].placement
    context.ports["deploy"] = systems["skills"].deploy
    context.ports["turret_step"] = systems["skills"].turret_step
    context.ports["medicate"] = systems["rescue"].medicate
    context.ports["fallen_near"] = systems["rescue"].fallen_near
    context.ports["rescue"] = systems["rescue"].rescue
    context.ports["tick_job"] = systems["actions"].tick_job
    context.completions = {
        "reload": systems.ammunition.finish_reload,
        "deploy": systems.skills.finish_deploy,
        "medicine": systems.rescue.finish_medicine,
        "rescue": systems.rescue.finish_rescue
    }
    context.ports["move"] = systems["followers"].move
    context.ports["danger"] = systems["followers"].danger
    context.ports["assist"] = systems["followers"].assist
    context.ports["follow"] = systems["followers"].follow
    var layout := distribution(model)
    supply("ammo", layout.reserve, "train")
    supply("medical_supply", carried.medical_supply, "train")
    for id in model.roster():
        var pose: Dictionary = battle.level.spawn_slots[team.size()]
        var person: Dictionary = model.person(id)
        var a: Dictionary = (
            battle.lead if id == Ids.LAN else battle.add_actor(id, "crew", Space.point(pose), person.health)
        )
        a.merge(crew.stats(id), true)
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
    run.run_id = "%d:%d" % [visit.id, crew.run_counter() + 1]
    for enemy in run.enemies:
        if visit.enemies.has(enemy.id):
            enemy.health = visit.enemies[enemy.id].health
            enemy.retreated = visit.enemies[enemy.id].retreated


func supply(key: String, count: int, source: String) -> void:
    systems["ammunition"].supply(key, count, source)


func weight() -> int:
    return systems["ammunition"].weight()


func consume(key: String, source: String) -> void:
    systems["ammunition"].consume(key, source)


func cancel(a: Dictionary) -> void:
    systems["ammunition"].cancel(a)


func begin(a: Dictionary, action: String, seconds: float) -> void:
    systems["ammunition"].begin(a, action, seconds)


func reload_gun(a: Dictionary) -> bool:
    return systems["ammunition"].reload_gun(a)


func fire(a: Dictionary, aim: Vector2) -> Dictionary:
    return systems["ammunition"].fire(a, aim)


func eligible(e: Dictionary) -> bool:
    return systems["targeting"].eligible(e)


func pointed(point: Vector2) -> Dictionary:
    return systems["targeting"].pointed(point)


func legal_target(a: Dictionary, e: Dictionary, reach: float) -> bool:
    return systems["targeting"].legal_target(a, e, reach)


func choose(a: Dictionary, reach: float) -> Dictionary:
    return systems["targeting"].choose(a, reach)


func skill_data(a: Dictionary) -> Dictionary:
    return systems["skills"].skill_data(a)


func ability(point: Vector2, confirm := false) -> String:
    return systems["skills"].ability(point, confirm)


func placement(a: Dictionary, p: Vector2) -> bool:
    return systems["skills"].placement(a, p)


func deploy(a: Dictionary) -> void:
    systems["skills"].deploy(a)


func turret_step(dt: float) -> void:
    systems["skills"].turret_step(dt)


func medicate() -> bool:
    return systems["rescue"].medicate()


func fallen_near(a: Dictionary, r: float) -> Dictionary:
    return systems["rescue"].fallen_near(a, r)


func rescue(a: Dictionary, u: Dictionary) -> bool:
    return systems["rescue"].rescue(a, u)


func tick_job(a: Dictionary, dt: float) -> void:
    systems["actions"].tick_job(a, dt)


func move(a: Dictionary, dest: Vector2, dt: float, speed: float) -> void:
    systems["followers"].move(a, dest, dt, speed)


func danger(a: Dictionary) -> Dictionary:
    return systems["followers"].danger(a)


func assist(a: Dictionary, dt: float) -> bool:
    return systems["followers"].assist(a, dt)


func follow(a: Dictionary, side: int, dt: float) -> void:
    systems["followers"].follow(a, side, dt)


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
        if e.defeated or marked_for <= 0 or missing >= crew.skill_memory:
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


func settlement(failed: bool) -> Dictionary:
    return preload("res://scripts/core/recovery_policy.gd").calculate(self, failed)


# Legacy adapter for callers that explicitly request settlement.


func settle(failed: bool) -> Dictionary:
    return settlement(failed)
