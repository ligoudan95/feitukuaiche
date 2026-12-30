extends RefCounted

# The feet stay in world coordinates. Arms and muzzle follow continuous aim.
static func pose(facing: Vector2, stride: Vector2, action: String, frame: int) -> Dictionary:
    var aim := facing.normalized() if not facing.is_zero_approx() else Vector2.RIGHT
    var dir := posmod(roundi(aim.angle()*8/TAU),8)
    var body := Vector2.RIGHT.rotated(dir*TAU/8)
    var step := Vector2.RIGHT.rotated(roundf(stride.angle()*8/TAU)*TAU/8)
    var phase := sin(TAU*frame/8) if action == "walk" else 0.0
    var bob := absf(phase)*1.5 if action == "walk" else sin(TAU*frame/4)*0.65
    if action == "search":
        bob += 4.0+sin(TAU*frame/6)
    if action == "hit":
        bob += 2.0-frame
    var down := frame/5.0 if action == "fall" else (1-frame/3.0 if action == "rise" else 0.0)
    var head := Vector2(0,-11+bob)+body*2
    if down > 0:
        head = head.lerp(Vector2(17,-4),down)
        body = body.rotated(PI*0.5*down)
    var recoil := (3.0-frame) if action == "fire" else 0.0
    var length := minf(25,10.75/maxf(0.01,aim.y)) - recoil
    var hand := aim*length*0.32
    var support := aim*length*0.6
    if action == "search":
        hand = Vector2(-6,7)
        support = Vector2(6,4+3*sin(TAU*frame/6))
    var feet := step*phase*5+step.orthogonal()*4
    return {"direction":dir,"axis":body,"feet":feet,"head":head,"action":action,"down":down,
        "main":hand,"support":support,"tool":support if action == "search" else body*10,"muzzle":aim*length,"top":Vector2(0,-26)}

static func human(c, p: Vector2, pose_data: Dictionary, enemy: bool, dim: bool, hit: bool) -> void:
    var ink := Color("171d20")
    var coat := Color("b64d34") if enemy else Color("395482")
    var trim := Color("f79a63") if enemy else Color("f5cc67")
    if dim:
        coat = Color("3a3632")
        trim = Color("86755e")
    if hit:
        coat = Color.WHITE
    if not enemy and not hit:
        coat={"engineer_mai":Color("a2732b"),"scout_ren":Color("386855"),"medic_su":Color("bdc8bc")}.get(pose_data.get("id",""),coat)
        if pose_data.get("id")=="medic_su":
            trim=Color("cf4741")
    var side: Vector2 = pose_data.axis.orthogonal()
    var h: Vector2 = p+pose_data.head
    c.draw_circle(p+Vector2(2,1),12,Color("14131066"))
    for signum in [-1,1]:
        var foot: Vector2 = pose_data.feet*signum+Vector2(0,4)
        foot = foot.lerp(Vector2(-19,signum*5),pose_data.down)
        c.draw_line(p,p+foot,ink,6,true)
    var shoulders := h.lerp(p,0.45)
    c.draw_line(shoulders+side*8,shoulders-side*8,ink,12,true)
    c.draw_line(shoulders+side*8,shoulders-side*8,coat,9,true)
    c.draw_line(p+Vector2.UP*3,shoulders,ink,17,true)
    c.draw_line(p+Vector2.UP*3,shoulders,coat,14,true)
    c.draw_line(p+Vector2(-6,1),p+Vector2(6,1),Color("634635"),3,true)
    c.draw_line(h+side*8,p+pose_data.main,ink,5,true)
    c.draw_line(h-side*8,p+pose_data.support,coat.lightened(0.2),5,true)
    if pose_data.action == "search":
        c.draw_line(p+pose_data.main,p+pose_data.support,ink,6,true)
        c.draw_line(p+pose_data.main,p+pose_data.support,trim,3,true)
        c.draw_circle(p+pose_data.tool,3,Color("8be4cf"))
    elif pose_data.down < 0.4:
        c.draw_line(p+pose_data.main*0.4,p+pose_data.muzzle,ink,6,true)
        c.draw_line(p+pose_data.main,p+pose_data.muzzle,Color("b5afa0"),2,true)
        c.draw_circle(p+pose_data.support,2.5,Color("d9a577"))
    c.draw_circle(h,9,ink)
    c.draw_circle(h,7,coat.lightened(0.18))
    c.draw_line(h-side*6+pose_data.axis*4,h+side*6+pose_data.axis*4,trim,3,true)
    c.draw_circle(shoulders+side*9,3,trim)
    if pose_data.down > 0.65:
        c.draw_line(p+Vector2(-4,-3),p+Vector2(4,-3),Color.WHITE,2,true)
        c.draw_line(p+Vector2(0,-7),p+Vector2(0,1),Color.WHITE,2,true)

static func corpse(c, body: Dictionary) -> void:
    var p: Vector2 = body.position
    var axis: Vector2 = body.face.rotated(0.42)
    var side := axis.orthogonal()
    var ink := Color("241f1d")
    var cloth := Color("6e5141") if body.searched else Color("9f6243")
    c.draw_line(p-axis*14+Vector2.DOWN*3,p+axis*14+Vector2.DOWN*3,Color("1b161595"),19,true)
    if body.enemy_id == "hound":
        c.draw_line(p-axis*9,p-axis*20-side*6,ink,4,true)
        for s in [-1,1]:
            var joint: Vector2 = p+axis*7*s
            c.draw_line(joint,joint+side*10+axis*4*s,ink,5,true)
            c.draw_line(joint+side*10+axis*4*s,joint+side*12-axis*2,cloth,3,true)
        c.draw_line(p-axis*10,p+axis*8,ink,15,true)
        c.draw_line(p-axis*10,p+axis*8,cloth,11,true)
        c.draw_circle(p+axis*12-side*2,7,ink)
        c.draw_line(p+axis*12-side*2,p+axis*18+side*2,cloth,6,true)
        c.draw_line(p+axis*10-side*5,p+axis*6-side*10,ink,4,true)
    else:
        for s in [-1,1]:
            var foot: Vector2 = p-axis*18+side*s*5
            c.draw_line(p-axis*4,foot,ink,7,true)
            c.draw_line(p-axis*4,foot+axis*4,Color("494a48"),4,true)
            c.draw_line(p+axis*6,p+side*13*s+axis*4*s,ink,6,true)
        c.draw_line(p-axis*5,p+axis*8,ink,17,true)
        c.draw_line(p-axis*5,p+axis*8,cloth,13,true)
        c.draw_line(p-side*6,p+side*6,ink,3,true)
        c.draw_circle(p+axis*15,8,ink)
        c.draw_circle(p+axis*15,6,cloth.lightened(0.18))
        c.draw_line(p-axis*10-side*15,p+axis*12-side*12,ink,4,true)
        c.draw_line(p-axis*6-side*15,p+axis*6-side*13,Color("898071"),2,true)

static func hound(c, e: Dictionary, time: float) -> void:
    var dir: Vector2 = e.face
    var side := dir.orthogonal()
    var p: Vector2 = e.position
    var fur := Color("a96743")
    var ink := Color("251e1c")
    var run := sin(floor(time*15)*TAU/6)*4 if e.moving else 0.0
    var reach := 15 if e.mode == "pounce" else (7 if e.warning else 11)
    c.draw_circle(p,13,Color("211b1577"))
    for s in [-1,1]:
        c.draw_line(p+dir*6*s,p+dir*(s*reach+run)+side*9,ink,4,true)
        c.draw_line(p+dir*6*s,p+dir*(s*reach-run)-side*9,ink,4,true)
    c.draw_line(p-dir*7,p-dir*21+side*6,ink,4,true)
    c.draw_line(p-dir*9,p+dir*reach,ink,16,true)
    c.draw_line(p-dir*9,p+dir*reach,fur,11,true)
    var h := p+dir*reach
    c.draw_circle(h,8,ink)
    c.draw_line(h,h+dir*10,fur,7,true)
    for s in [-1,1]:
        c.draw_line(h,h+side*s*8-dir*6,ink,4,true)
        c.draw_circle(h+side*s*4+dir*3,1.6,Color("ffbe63"))
