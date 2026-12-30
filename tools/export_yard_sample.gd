extends SceneTree

const Actor = preload("res://scripts/yard_actor.gd")

# Software rasterization of the actor's drawing commands, usable on headless builds.
class Sheet:
    var image: Image
    var origin: Vector2
    var size: Vector2i
    var clipped := false

    func _init(w: int, h: int, frame: Vector2i) -> void:
        size = frame
        image = Image.create(w*frame.x,h*frame.y,false,Image.FORMAT_RGBA8)

    func draw_circle(p: Vector2, radius: float, color: Color) -> void:
        draw_line(p,p,color,radius*2)

    func draw_line(a: Vector2,b: Vector2,color: Color,width: float,_aa := false) -> void:
        a *= 2
        b *= 2
        var lo := (a.min(b)-Vector2.ONE*width).floor()
        var hi := (a.max(b)+Vector2.ONE*width).ceil()
        for x in range(int(lo.x),int(hi.x)):
            for y in range(int(lo.y),int(hi.y)):
                var pixel := Vector2(x+0.5,y+0.5)
                var closest := a if a == b else Geometry2D.get_closest_point_to_segment(pixel,a,b)
                var coverage := clampf(width+0.5-pixel.distance_to(closest),0,1)
                if coverage <= 0:
                    continue
                if x < 0 or y < 0 or x >= size.x or y >= size.y:
                    if not clipped:
                        print("First clipped pixel ",Vector2i(x,y)," frame ",origin/Vector2(size))
                    clipped = true
                    continue
                var at := Vector2i(origin)+Vector2i(x,y)
                image.set_pixelv(at,image.get_pixelv(at).blend(Color(color,color.a*coverage)))

func _init() -> void:
    var args := OS.get_cmdline_user_args()
    if args.size() != 1 or not DirAccess.dir_exists_absolute(args[0]):
        push_error("Supply an existing output directory after --")
        quit(1)
        return
    var art: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://config_demo/presentation.json"))
    var size := Vector2i(art.frame[0],art.frame[1])
    var feet := Vector2(art.feet[0],art.feet[1])
    var count := 0
    for n in art.frames.values():
        count += int(n)
    var sheet := Sheet.new(count,art.directions.size(),size)
    var frames := []
    for i in art.directions.size():
        var aim := Vector2.RIGHT.rotated(i*TAU/8)
        var col := 0
        for action in art.frames:
            for j in int(art.frames[action]):
                var pose := Actor.pose(aim,aim,action,j)
                sheet.origin = Vector2(col*size.x,i*size.y)
                Actor.human(sheet,feet/2,pose,false,false,action == "hit" and j == 0)
                var frame := {"direction":art.directions[i],"action":action,"frame":j,"column":col,"row":i,"feet":art.feet}
                for key in ["main","support","muzzle","tool","top"]:
                    var anchor: Vector2 = feet+pose[key]*2
                    frame[key] = [anchor.x,anchor.y]
                frames.append(frame)
                col += 1
    if sheet.clipped:
        push_error("Actor clipped at frame boundary")
        quit(1)
        return
    var err := sheet.image.save_png(args[0].path_join("M7_actor.png"))
    var file := FileAccess.open(args[0].path_join("M7_anchors.json"),FileAccess.WRITE)
    if not file or err != OK:
        quit(1)
        return
    file.store_string(JSON.stringify({"version":1,"frame":art.frame,"frames":frames},"  "))
    file.close()
    print("Exported ",frames.size()," frames and anchors")
    quit(0)
