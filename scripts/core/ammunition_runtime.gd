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


func supply(key: String, count: int, source: String) -> void:
    if key not in ctx.used:
        return
    var pool = ctx.reserve if key == "ammo" else ctx.medicine
    for i in count:
        pool.append(source)


func weight() -> int:
    var total = ctx.crew.weight(ctx.run.temporary_inventory)
    for key in ctx.used:
        total += (int(ctx.carried[key]) - int(ctx.used[key])) * ctx.crew.grams(key)
    return total


func consume(key: String, source: String) -> void:
    if source == "train":
        ctx.used[key] += 1
    else:
        ctx.run.temporary_inventory[key] -= 1
        if ctx.run.temporary_inventory[key] <= 0:
            ctx.run.temporary_inventory.erase(key)


func cancel(a: Dictionary) -> void:
    if a.job == "reload":
        ctx.reserve.append_array(a.held)
        a.held.clear()
        ctx.reserve.sort_custom(func(x, y): return x == "train" and y != "train")
    elif a.job == "medicine":
        ctx.medicine.push_front(a.held.pop_front())
    a.job = ""
    a.time = 0.0
    a.target = ""


func begin(a: Dictionary, action: String, seconds: float) -> void:
    a.job = action
    a.time = seconds
    a.duration = seconds


func reload_gun(a: Dictionary) -> bool:
    if (
        a.defeated
        or a.stunned
        or a.job != ""
        or (a.id == ctx.battle.lead.id and (ctx.preview or ctx.manual_busy))
    ):
        return false
    var count = mini(
        int(a.gun.magazine_size) - a.mag.size(),
        ctx.reserve.size() - (0 if a.id == ctx.battle.lead.id else int(ctx.cfg.reserve))
    )
    if count <= 0:
        return false
    for i in count:
        a.held.append(ctx.reserve.pop_front())
    ctx.begin(a, "reload", float(a.gun.reload_seconds))
    return true


func fire(a: Dictionary, aim: Vector2) -> Dictionary:
    var auto: bool = a.id != ctx.battle.lead.id
    if (
        a.job != ""
        or a.gun_cd > 0.000001
        or not ctx.battle.can_attack(a)
        or (auto and ctx.silent)
        or (not auto and (ctx.preview or ctx.manual_busy))
        or aim == a.position
        or not aim.is_finite()
    ):
        return {"ok": false}
    var w: Dictionary = a.gun
    if a.mag.size() < int(w.ammo_cost_per_shot):
        return {"ok": false, "error": "装填中" if ctx.reload_gun(a) else "备弹不足"}
    a.face = a.position.direction_to(aim)
    ctx.battle.launch(
        a,
        a.face,
        float(w.range_meters) * ctx.ppm,
        int(w.damage),
        ctx.battle.settings.projectile_speed_mps * ctx.ppm,
        false,
        ctx.battle.rules.spread.get(w.id, [0])
    )
    for i in int(w.ammo_cost_per_shot):
        ctx.consume("ammo", a.mag.pop_front())
        ctx.run.ammo_spent += 1
        a.spent += 1
    a.gun_cd = float(w.fire_interval_seconds)
    if auto:
        ctx.battle.sounds.append("shot")
    if auto and w.fire_mode == "auto":
        a.burst += 1
        if a.burst >= ctx.cfg.burst:
            a.burst = 0
            a.gun_cd = maxf(a.gun_cd, ctx.cfg.burst_pause)
    return {"ok": true}


func finish_reload(a: Dictionary) -> bool:
    a.mag.append_array(a.held)
    a.held.clear()
    a.mag.sort_custom(func(x, y): return x == "train" and y != "train")
    return true
