extends RefCounted

# Redraw terrain masks only when the observer moves. Entity visibility uses exact rays.
const RAYS := 128
const SCALE := 4
var current: Image
var memory: Image
var observer := Vector2.INF
var contacts := {}
var tuning: Dictionary
var field
var dimensions: Vector2i

func _init(combat, vision: Dictionary) -> void:
    field = combat
    tuning = vision
    dimensions = Vector2i(ceili(field.level.width/float(SCALE)),ceili(field.level.height/float(SCALE)))
    current = Image.create(dimensions.x,dimensions.y,false,Image.FORMAT_R8)
    memory = Image.create(dimensions.x,dimensions.y,false,Image.FORMAT_R8)
    update(0.0)

func update(dt: float) -> bool:
    var moved: bool = observer != field.lead.position
    if moved:
        observer = field.lead.position
        _rasterize(_outline())
        _reveal_cover()
    for e in field.run.enemies:
        if e.defeated and field.sees(e.position):
            contacts.erase(e.id)
            continue
        var shown: bool = not e.defeated and field.sees(e.position)
        if shown:
            var alpha := 1.0 if dt == 0 else minf(1.0,contacts.get(e.id,{}).get("alpha",0.0) + dt/tuning.fade_in_seconds)
            contacts[e.id] = {"alpha":alpha,"visible":true,"position":e.position,"face":e.face,
                "enemy_id":e.enemy_id,"mode":e.mode,"moving":e.moving,"warning":e.warning,
                "flash":e.flash,"hurt":e.hurt,"time":field.clock}
        elif contacts.has(e.id):
            # Freeze the last observed pose. Never follow a hidden unit through cover.
            var last: Dictionary = contacts[e.id]
            last.visible = false
            last.flash = 0.0
            last.alpha = maxf(0.0,last.alpha - dt/tuning.fade_out_seconds)
            if last.alpha <= 0.00001:
                contacts.erase(e.id)
    return moved

# Rays stop on the near edge. Keep the obstacle readable without revealing behind it.
func _reveal_cover() -> void:
    for wall in field.space.walls:
        var closest: Vector2 = observer.clamp(wall.position,wall.end)
        if not field.sees(closest.move_toward(observer,0.1)):
            continue
        var start := Vector2i((wall.position/SCALE).floor())
        var end := Vector2i((wall.end/SCALE).ceil())
        var area := Rect2i(start,end-start)
        current.fill_rect(area,Color.WHITE)
        memory.fill_rect(area,Color.WHITE)

func _outline() -> PackedVector2Array:
    var angles := PackedFloat64Array()
    for i in RAYS:
        angles.append(TAU*i/RAYS - PI)
    for w in field.space.walls:
        # Bracket each corner so a narrow occluder casts a stable shadow.
        for corner in [w.position,w.end,Vector2(w.position.x,w.end.y),Vector2(w.end.x,w.position.y)]:
            var angle := observer.angle_to_point(corner)
            angles.append(wrapf(angle-0.0001,-PI,PI))
            angles.append(wrapf(angle+0.0001,-PI,PI))
    angles.sort()
    var polygon := PackedVector2Array()
    for angle in angles:
        var tip: Vector2 = observer+Vector2.from_angle(angle)*field.sight_radius
        var t: float = field.space.obstruction(observer,tip)
        polygon.append(observer.lerp(tip,minf(t,1.0))/SCALE)
    return polygon

func _rasterize(poly: PackedVector2Array) -> void:
    current.fill(Color.BLACK)
    var rows: Array = []
    for y in dimensions.y:
        rows.append([])
    for i in poly.size():
        var a := poly[i-1]
        var b := poly[i]
        var top := maxi(0,ceili(minf(a.y,b.y)-0.5))
        var bottom := mini(dimensions.y,ceili(maxf(a.y,b.y)-0.5))
        for y in range(top,bottom):
            var x := lerpf(a.x,b.x,(y+0.5-a.y)/(b.y-a.y))
            rows[y].append(clampi(ceili(x-0.5),0,dimensions.x))
    for y in dimensions.y:
        var row: Array = rows[y]
        row.sort()
        for i in range(1,row.size(),2):
            var width: int = row[i]-row[i-1]
            if width > 0:
                var span := Rect2i(row[i-1],y,width,1)
                current.fill_rect(span,Color.WHITE)
                memory.fill_rect(span,Color.WHITE)
