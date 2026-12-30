extends RefCounted

const Actor = preload("res://scripts/yard_actor.gd")
const Space = preload("res://scripts/core/yard_space.gd")
const INK := Color("202324")
const MINT := Color("88e3c9")
const GOLD := Color("ffda85")
const RED := Color("ff6955")
const Sight = preload("res://scripts/yard_sight.gd")
var sight: Sight
var live_map: ImageTexture
var known_map: ImageTexture
var silhouettes := {}
var c: Node2D
var field
var art: Dictionary
var walk_time := 0.0
var stride := Vector2.ZERO
var muzzle := Vector2.ZERO

func _init(canvas: Node2D, combat, config: Dictionary) -> void:
    c = canvas
    field = combat
    art = config

func install_layers(vision: Dictionary) -> void:
    sight = Sight.new(field,vision)
    var floor_layer := Node2D.new()
    floor_layer.name = "YardGround"
    floor_layer.z_index = -3
    floor_layer.draw.connect(ground.bind(floor_layer))
    c.add_child(floor_layer)
    live_map = ImageTexture.create_from_image(sight.current)
    known_map = ImageTexture.create_from_image(sight.memory)
    var fog := Sprite2D.new()
    fog.name = "ExplorationFog"
    fog.centered = false
    fog.z_index = -2
    fog.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
    fog.texture = live_map
    fog.scale = Vector2.ONE * Sight.SCALE
    var shader := ShaderMaterial.new()
    shader.shader = preload("res://scripts/yard_fog.gdshader")
    shader.set_shader_parameter("visible_mask",live_map)
    shader.set_shader_parameter("explored",known_map)
    for key in ["blur_lod","memory_brightness","unknown_brightness"]:
        shader.set_shader_parameter(key,vision[key])
    fog.material = shader
    c.add_child(fog)
    for enemy in field.run.enemies:
        var layer := Node2D.new()
        layer.z_index = 1
        layer.name = enemy.id
        layer.draw.connect(draw_enemy.bind(layer,enemy.id))
        c.add_child(layer)
        silhouettes[enemy.id] = layer
    update_sight(0.0,false)

var reduced := false

func update_sight(delta: float, reduce_flash: bool) -> void:
    reduced = reduce_flash
    if sight.update(delta):
        live_map.update(sight.current)
        known_map.update(sight.memory)
    for id in silhouettes:
        var layer: Node2D = silhouettes[id]
        var contact: Dictionary = sight.contacts.get(id,{})
        layer.visible = not contact.is_empty()
        if layer.visible:
            layer.self_modulate = Color(1,1,1,contact.alpha)
            layer.queue_redraw()

func draw_enemy(layer: Node2D,id: String) -> void:
    var e: Dictionary = sight.contacts.get(id,{})
    if e.is_empty():
        return
    if e.enemy_id == "hound":
        Actor.hound(layer,e,e.time)
    else:
        var action := "walk" if e.moving else ("fire" if e.flash > 0 else "aim")
        var pose := Actor.pose(e.face,e.face,action,int(e.time*12)%int(art.frames[action]))
        Actor.human(layer,e.position,pose,true,false,not reduced and e.time-e.hurt<0.1)
        if e.flash > 0 and not reduced:
            layer.draw_circle(e.position+pose.muzzle,6,GOLD)

func label(p: Vector2, text: String, color: Color, size := 14) -> void:
    var at := p-Vector2(95,0)
    c.draw_string_outline(ThemeDB.fallback_font,at,text,HORIZONTAL_ALIGNMENT_CENTER,190,size,4,Color("1a1e20"))
    c.draw_string(ThemeDB.fallback_font,at,text,HORIZONTAL_ALIGNMENT_CENTER,190,size,color)

func plate(r: Rect2, color: Color, surface: Node2D = null) -> void:
    if surface == null:
        surface = c
    surface.draw_rect(Rect2(r.position+Vector2(3,5),r.size),Color("18130f77"))
    surface.draw_rect(r,INK)
    surface.draw_rect(r.grow(-2),color)
    surface.draw_line(r.position+Vector2(2,2),r.position+Vector2(r.size.x-2,2),color.lightened(0.27),2)
    for p in [r.position+Vector2(5,5),r.end-Vector2(5,5)]:
        surface.draw_circle(p,1.5,INK)

func ground(surface: Node2D) -> void:
    var bounds: Rect2 = field.space.bounds
    surface.draw_rect(Rect2(-2000,-100,5000,840),Color("171d20"))
    surface.draw_rect(bounds.grow(18),Color("463c32"))
    surface.draw_rect(bounds,Color("655444"))
    var rng := RandomNumberGenerator.new()
    rng.seed = 7291
    for i in 420:
        var p := Vector2(rng.randf_range(35,925),rng.randf_range(72,506))
        surface.draw_line(p,p+Vector2(rng.randf_range(2,14),rng.randf_range(-2,2)),Color("2e271f44") if i%2 else Color("dfb87933"),rng.randf_range(1,3))
    for y in [115,457]:
        for x in range(48,926,24):
            surface.draw_rect(Rect2(x,y-16,8,32),Color("3e342c99"))
        for dy in [-9,9]:
            surface.draw_line(Vector2(30,y+dy),Vector2(930,y+dy),Color("99846788"),3)
    for y in [374,403]:
        surface.draw_dashed_line(Vector2(112,y),Vector2(745,y),Color("dec59048"),5,17)
    for x in [205,440,665]:
        for j in [0,8]:
            surface.draw_polyline(PackedVector2Array([Vector2(x+j,380),Vector2(x+j+8,388),Vector2(x+j,396)]),Color("ffcf8666"),3)
    var door: Vector2 = field.space.door
    plate(Rect2(14,140,50,256),Color("425557"),surface)
    for y in [156,178,200,312,334,356]:
        surface.draw_rect(Rect2(22,y,34,14),Color("272c2c"))
        surface.draw_rect(Rect2(25,y+2,27,7),Color("b68c4e"))
    plate(Rect2(32,233,44,74),Color("273235"),surface)
    for x in [43,54,65]:
        surface.draw_line(Vector2(x,240),Vector2(x,300),Color("778784"),3)
    surface.draw_circle(door,field.space.radius,Color("36be9b38"))
    surface.draw_arc(door,field.space.radius,0,TAU,64,MINT,2,true)
    for i in field.space.walls.size():
        var wall: Rect2 = field.space.walls[i]
        var id: String = field.level.solids[i].id
        plate(wall,Color("804c35") if id == "wreck" else Color("545859"),surface)
        if id == "wreck":
            for j in [9,55]:
                plate(Rect2(wall.position+Vector2(5,j),Vector2(32,21)),Color("353e42"),surface)
        elif id == "shelves":
            for j in 4:
                plate(Rect2(wall.position+Vector2(j*22+4,6),Vector2(19,34)),Color("926339") if j%2 else Color("72614a"),surface)
        else:
            for j in range(6,int(wall.size.x)-12,17):
                surface.draw_line(wall.position+Vector2(j,wall.size.y-4),wall.position+Vector2(j+8,4),Color("c5954e"),6)

func boxes() -> void:
    field.refresh()
    label(field.space.door+Vector2(0,70),"车门  ·  撤离点",MINT)
    var mark := Space.point(field.level.claw_mark)
    if field.sees(mark):
        for i in 3:
            var p := mark+Vector2(i*6,0)
            c.draw_line(p-Vector2(8,-12),p+Vector2(3,-9),Color("492820"),5,true)
            c.draw_line(p-Vector2(8,-12),p+Vector2(3,-9),Color("ff9867"),2,true)
    for box in field.level.containers:
        var center := Space.point(box.position)
        var quest: bool = box.id == field.level.objective_container_id
        var empty: bool = box.id in field.run.cleared_containers
        if box.id not in field.run.seen:
            continue
        var color := GOLD if quest else MINT
        if empty:
            color = Color("908675")
        if not field.sees(center):
            c.draw_rect(Rect2(center-Vector2(7,5),Vector2(14,10)),Color(color,0.63),false,2)
            continue
        plate(Rect2(center-Vector2(18,12),Vector2(36,24)),color.darkened(0.52))
        for x in [-11,11]:
            c.draw_line(center+Vector2(x,-10),center+Vector2(x,10),color,3)
        c.draw_line(center+Vector2(-17,-3),center+Vector2(17,-3),INK,3)
        if empty:
            c.draw_rect(Rect2(center-Vector2(15,8),Vector2(30,14)),INK)
        else:
            c.draw_rect(Rect2(center-Vector2(4,5),Vector2(8,8)),color)
        label(center+Vector2(0,33),"已搜空" if empty else box.display_name,color,13)

func actors(aim: Vector2, progress: float, reduce_flash: bool) -> void:
    var time: float = field.clock
    var p: Vector2 = field.lead.position
    for body in field.run.drops.values():
        if not field.sees(body.position):
            continue
        Actor.corpse(c,body)
        var marker: Vector2 = body.position+Vector2.UP*24
        if body.searched:
            if p.distance_to(body.position) <= field.settings.interaction_radius:
                label(marker,"已搜空",Color("c0b4a2"),12)
        else:
            c.draw_circle(marker,8,INK)
            c.draw_rect(Rect2(marker-Vector2(5,3),Vector2(10,7)),MINT,false,1.5)
            c.draw_rect(Rect2(marker-Vector2(2,5),Vector2(4,2)),MINT,false,1.5)
            c.draw_line(marker-Vector2(4,0),marker+Vector2(4,0),MINT,1)
    var act := "idle" if stride.is_zero_approx() else "walk"
    if progress > 0:
        act = "search"
    elif field.lead.flash > 0:
        act = "fire"
    elif time-field.lead.hurt < 0.12:
        act = "hit"
    var frame := int(time*3)%4
    if act == "walk":
        frame = int(walk_time*12)%8
    elif act == "fire":
        frame = clampi(2-int(field.lead.flash*40),0,2)
    elif act == "search":
        frame = int(progress*6)%6
    elif act == "hit":
        frame = int((time-field.lead.hurt)*16)%2
    var pose := Actor.pose(aim,stride,act,frame)
    pose.id=field.lead.id
    muzzle = p+pose.muzzle
    c.draw_arc(p,18,0,TAU,48,Color.WHITE,2,true)
    Actor.human(c,p,pose,false,false,not reduce_flash and time-field.lead.hurt<0.1)
    if progress > 0:
        c.draw_arc(p,22,-PI/2,TAU*progress-PI/2,36,GOLD,4,true)
    if field.strength(field.lead,"protection") > 0:
        c.draw_polyline(PackedVector2Array([p+Vector2(-7,-35),p+Vector2(7,-35),p+Vector2(6,-26),p+Vector2(0,-22),p+Vector2(-6,-26),p+Vector2(-7,-35)]),MINT,2)

func warnings() -> void:
    field.refresh()
    for e in field.run.enemies:
        if e.defeated or not field.sees(e.position):
            continue
        var p: Vector2 = e.position
        c.draw_rect(Rect2(p+Vector2(-17,-28),Vector2(34,4)),INK)
        c.draw_rect(Rect2(p+Vector2(-17,-28),Vector2(34.0*e.health/e.max_health,4)),RED)
        if e.mode in ["search","alert"]:
            label(p+Vector2.UP*31,"?",GOLD,18)
        if e.mode == "recover" and e.rest > 0:
            label(p+Vector2.UP*31,"扑空",MINT)
        if not e.warning:
            continue
        var dog: bool = e.enemy_id == "hound"
        var end: Vector2 = p+e.face*e.attack_range
        if dog:
            end = field.space.limit(end)
        end = p.lerp(end,minf(1,field.space.obstruction(p,end,e.radius if dog else field.settings.projectile_radius_px,true)))
        if dog:
            c.draw_line(p,end,Color("fb423950"),e.radius*2)
            for s in [-1,1]:
                var off: Vector2 = e.face.orthogonal()*s*e.radius
                c.draw_line(p+off,end+off,RED,2)
        if e.locked:
            c.draw_line(p,end,RED,4,true)
            c.draw_line(p,end,Color("ffe8af"),1,true)
        else:
            c.draw_dashed_line(p,end,Color("ff9a73"),3,6)
        label(p+Vector2.UP*31,"!",RED,19)

func squad_overlay(squad,reduce: bool) -> void:
    field.refresh()
    squad.refresh()
    for a in squad.team:
        var p:Vector2=a.position
        var main:bool=a.id==field.lead.id
        if not main:
            var action:="fall" if a.defeated else ("search" if a.job!="" else ("fire" if a.flash>0 else ("walk" if a.moving else "idle")))
            var pose:=Actor.pose(a.face,a.face,action,5 if a.defeated else int(field.clock*10)%3)
            pose.id=a.id
            Actor.human(c,p,pose,false,false,not reduce and field.clock-a.hurt<0.1)
        var tint:=Color.WHITE if main else MINT
        if a.defeated:
            tint=RED
        label(p+Vector2.UP*39,a.label+(" ↓" if a.defeated else ""),tint,13)
        c.draw_rect(Rect2(p+Vector2(-15,-29),Vector2(30,3)),INK)
        c.draw_rect(Rect2(p+Vector2(-15,-29),Vector2(30.0*a.health/a.max_health,3)),tint)
        if field.strength(a,"cover")>0:
            c.draw_arc(p,21,0,TAU,36,MINT,2)
        if a.job!="":
            c.draw_arc(p,24,-PI/2,TAU*(1-a.time/a.duration)-PI/2,36,GOLD,3)
    var t:Dictionary=squad.turret
    if not t.is_empty() and not t.defeated:
        c.draw_circle(t.position,13,INK)
        c.draw_circle(t.position,9,GOLD)
        c.draw_line(t.position,t.position+t.face*22,MINT,5)
        label(t.position+Vector2.UP*23,"炮台 %d"%t.shots,GOLD,12)
    if squad.mark!="" and squad.missing<squad.mark_memory:
        c.draw_arc(squad.memory,25,0,TAU,42,GOLD,2)
        label(squad.memory+Vector2.UP*52,"标记" if squad.missing==0 else "最后位置",GOLD,13)
    if squad.focus!="" and field.sees(field.actors[squad.focus].position):
        label(field.actors[squad.focus].position+Vector2.DOWN*33,"集火",RED,14)
