extends SceneTree

const Space = preload("res://scripts/core/yard_space.gd")
const Actor = preload("res://scripts/yard_actor.gd")
const DT := 1.0/60
var db = preload("res://scripts/core/data_registry.gd").new()
var failures := 0
var checks := 0
var service = preload("res://scripts/core/exploration_service.gd").new()
var battle
var run: Dictionary
var gun: Dictionary
var dog: Dictionary

func _init() -> void:
    if not db.load_all():
        push_error(str(db.errors))
        quit(1)
        return
    geometry()
    ranged_encounters()
    vision_checks()
    route(false)
    route(true)
    perception()
    pursuit_and_sound()
    corpse_loot()
    ballistics()
    attacks()
    canine()
    interaction()
    assets()
    config_checks()
    print("M7 checks: %d, failures: %d" % [checks,failures])
    quit(int(failures != 0))

func check(condition: bool, label: String) -> void:
    checks += 1
    if not condition:
        failures += 1
        push_error(label)

func start(p := Vector2(110,270)) -> void:
    var state: Dictionary = db.get_document("initial_state").state.duplicate(true)
    state.current_node_id = "old_yard"
    var inv = preload("res://scripts/core/inventory_service.gd").new()
    inv.setup(db,state)
    service.setup(db,inv,state)
    service.start_exploration("old_yard")
    battle = service.battle
    run = state.exploration
    gun = run.enemies[0]
    dog = run.enemies[4]
    # Preserve M7 single-shooter ballistics and enemy timing in isolation.
    for helper in service.squad.team.slice(1):
        battle.actors.erase(helper.id)
    service.squad.team.resize(1)
    service.squad.silent=true
    battle.lead.health=100
    battle.lead.gun=db.get_row("weapons","smg_basic")
    battle.lead.mag.resize(24)
    battle.lead.mag.fill("train")
    run.player_health=100
    battle.enter(p)

func frames(n: int, present := true) -> void:
    for i in n:
        if not service.is_active():
            return
        if present:
            battle.presented()
        service.step(Vector2.ZERO,DT)

func ranged_encounters() -> void:
    for pair in [[Vector2(260,345),2],[Vector2(470,150),4]]:
        start(pair[0])
        var target: Dictionary = run.enemies[pair[1]]
        check(service.fire(battle.lead.position,target.position).ok,"远射未发射")
        var audible: bool = pair[0].distance_to(target.position) <= battle.ai.noise_m * battle.settings.pixels_per_meter
        check((target.mode=="alert") == audible and target.health == 45,"枪声传播与弹道命中未分离")
        frames(23)
        check(target.health == 33 and run.projectiles.is_empty(),"远射穿过猎犬 "+target.id+" HP="+str(target.health))
        check(target.mode!="guard","远射命中未激活 "+target.id)

    start(Vector2(200,345))
    service.fire(battle.lead.position,Vector2(540,430))
    frames(30)
    check(run.enemies[2].health == 45,"空射提前激活货架")
    start(Vector2(360,150))
    service.fire(battle.lead.position,dog.position)
    frames(30)
    check(dog.health == 33,"射程内弹丸接触边缘漏判")
    start(Vector2(330,150))
    service.fire(battle.lead.position,dog.position)
    frames(30)
    check(dog.health == 45,"超射程误伤")
    start(Vector2(700,340))
    service.fire(battle.lead.position,dog.position)
    frames(22)
    check(dog.health == 45,"远射穿过侧门实墙")
    start(Vector2(260,345))
    var turret: Dictionary = battle.add_actor("turret","turret",battle.lead.position,30,"mai")
    check(service.squad.choose(turret,14).is_empty(),"不可主动选择未警戒的犬")
    frames(23)
    check(run.enemies[2].health == 45,"未警戒的犬不被主动攻击")
    start(Vector2(285,345))
    var runner: Dictionary = run.enemies[2]
    service.fire(battle.lead.position,runner.position)
    frames(21)
    var previous: Vector2 = runner.position
    service.fire(battle.lead.position,runner.position)
    frames(20)
    check(runner.position.x < previous.x and runner.health == 21,"移动猎犬再次中弹失败")

func vision_checks() -> void:
    var tuning: Dictionary = db.get_document("explorations").vision
    start()
    var sight = preload("res://scripts/yard_sight.gd").new(battle,tuning)
    check(sight.contacts.is_empty() and run.seen == ["entrance_crate"],"开局泄露了敌人或远端箱子")
    check(sight.current.get_pixel(27,67).r == 1 and sight.memory.get_pixel(175,37).r == 0,"出生点或远区遮罩错误")
    check(not battle.sees(gun.position) and sight.current.get_pixel(94,67).r == 0,"车体后方仍可见")
    check(sight.current.get_pixel(80,67).r == 1,"遮挡物本身被迷雾吞没")
    battle.enter(Vector2(380,170))
    sight.update(tuning.fade_in_seconds)
    check(sight.contacts.has(gun.id) and sight.current.get_pixel(94,67).r == 1,"绕过车体未显露枪手")
    var prior: Vector2 = gun.position
    battle.enter(Vector2(110,270))
    gun.position = Vector2(392,280)
    sight.update(tuning.fade_out_seconds*0.5)
    var ghost: Dictionary = sight.contacts.get(gun.id,{})
    check(not ghost.is_empty() and not ghost.visible and ghost.position == prior and is_equal_approx(ghost.alpha,0.5),"离开视野仍追踪目标或未淡出")
    check(sight.current.get_pixel(94,67).r == 0 and sight.memory.get_pixel(94,67).r == 1,"已探索区域未保留")
    check(not sight.update(tuning.fade_out_seconds) and not sight.contacts.has(gun.id),"遮挡后残留敌人")
    battle.enter(Vector2(380,170))
    sight.update(tuning.fade_in_seconds*0.5)
    check(sight.contacts[gun.id].position == gun.position and is_equal_approx(sight.contacts[gun.id].alpha,0.5),"再现位置或淡入错误")
    battle.enter(Vector2(470,150))
    sight.update(1.0)
    check(sight.contacts.has(dog.id) and "side_high_value" in run.seen,"侧门首次发现失败")
    battle.enter(Vector2(110,270))
    sight.update(1.0)
    check(not sight.contacts.has(dog.id) and "side_high_value" in run.seen,"离开视距丢失箱子记录或泄露敌人")
    start()
    var next = preload("res://scripts/yard_sight.gd").new(battle,tuning)
    check("side_high_value" not in run.seen and next.memory.get_pixel(175,37).r == 0,"新探索继承旧视野")

func geometry() -> void:
    start()
    var world: Space = battle.space
    check(world.safe(Vector2(150,270)) and world.safe(Vector2(158,270)) and not world.safe(Vector2(170,270)),"车门闭圆")
    check(not service.fire(Vector2(150,270),Vector2(250,270)).ok and run.ammo_spent == 0,"圈内扣弹")
    check(not world.has_method("group"),"地图仍依赖分区查询")
    var end := world.slide(Vector2(250,260),Vector2(260,32),12)
    check(absf(end.x-288)<0.1 and absf(end.y-292)<0.1,"长步穿墙或贴墙滑动失败")
    check(not world.legal(Vector2(320,240),12) and world.obstruction(Vector2(252,270),Vector2(390,270)) < INF,"实墙不挡设备或视野")
    check(service.nearby_container(Vector2(760,214)).id == "side_high_value" and service.nearby_container(Vector2(760,215)).is_empty(),"侧门交互边界")
    for slot in battle.level.spawn_slots:
        var p := Space.point(slot)
        var dest := Vector2(768,360)
        for i in 400:
            var next := world.waypoint(p,dest,12)
            p = world.slide(p,p.direction_to(next)*minf(4,p.distance_to(next)),12)
            if p.distance_to(dest)<1:
                break
        check(p.distance_to(dest)<1,"三席绕障："+slot.id+str(p))
    battle.move_lead(Vector2(0,118))
    battle.move_lead(Vector2(650,0))
    check(battle.lead.position.x>700 and not run.has("groups"),"长步连续移动")
    start(Vector2(400,140))
    var box: Dictionary = service.get_container("shelf_crate")
    var saved = box.position
    box.position = {"x":435,"y":140}
    check(service.nearby_container(battle.lead.position).get("id")==box.id,"旧边界不得阻挡互动")
    box.position = saved
    start(Vector2(240,180))
    battle.space.walls.append(Rect2(248,160,4,60))
    check(service.nearby_container(battle.lead.position).is_empty(),"隔墙搜刮")

func route(side: bool) -> void:
    start()
    var path := [Vector2(110,388),Vector2(610,388)]
    if side:
        path.append_array([Vector2(610,150),Vector2(710,150),Vector2(760,150),Vector2(610,150),Vector2(610,388)])
    path.append_array([Vector2(760,388),Vector2(760,360),Vector2(760,388),Vector2(110,388),Vector2(110,270)])
    for dest in path:
        for i in 360:
            if battle.lead.position.distance_to(dest) < 1 or not service.is_active():
                break
            battle.presented()
            if side and battle.sees(dog.position) and not dog.defeated:
                service.fire(battle.lead.position,dog.position)
            elif side:
                for threat in run.enemies:
                    if not threat.defeated and battle.sees(threat.position) and threat.mode not in ["guard","sleep"]:
                        service.fire(battle.lead.position,threat.position)
                        break
            var move: Vector2 = battle.lead.position.move_toward(dest,3)-battle.lead.position
            service.step(move,DT)
        check(battle.lead.position.distance_to(dest)<1,"路线阻塞 %s → %s" % [battle.lead.position,dest])
        if dest == Vector2(760,360) or dest == Vector2(760,150):
            var result: Dictionary = service.interact(battle.lead.position)
            if result.get("pending",false):
                frames(60)
                for retry in 4:
                    if run.objective_item_obtained or not service.is_active():
                        break
                    service.interact(battle.lead.position)
                    frames(60)
    check(not run.contacts.is_empty() and run.contacts.all(func(id):return battle.actors.has(id)),"个体接敌记录")
    if side:
        check(dog.defeated and "growl" in battle.sounds and run.temporary_inventory.get("electronic_part") == 2,"侧门低吼与拾取")
    print("route side=",side," seconds=",battle.clock," contacts=",run.contacts," hp=",run.player_health)
    check(run.objective_item_obtained and service.extract().ok and not service.extract().ok,"原路撤回与结算")

func perception() -> void:
    start(Vector2(280,270))
    frames(30)
    check(gun.mode == "guard","隔墙看到玩家")
    service.fire(battle.lead.position,gun.position)
    frames(15)
    check(gun.mode == "search" and gun.health == gun.max_health,"隔墙听声应仅搜索，实墙挡弹")
    battle.enter(Vector2(110,270))
    frames(320)
    check(gun.mode == "guard" and gun.position.distance_to(gun.home)<1,"搜索回位 "+gun.mode)
    start(Vector2(200,130))
    gun.position = Vector2(380,130)
    var helper: Dictionary = battle.add_actor("ren","crew",Vector2(205,180),90)
    var turret: Dictionary = battle.add_actor("turret","turret",Vector2(205,160),30,"mai")
    frames(17)
    check(gun.warning and gun.target == "lead_lan","枪手未进入预警")
    battle.switch_to(helper.id)
    battle.launch(turret,turret.position.direction_to(gun.position),300,5,864)
    frames(20)
    check(gun.target == "lead_lan" and gun.health == 55,"切人或受击转移预警")
    frames(66)
    check(gun.target == "turret" and gun.warning and gun.elapsed < 0.2,"炮台仇恨未生效 "+str([gun.mode,gun.target,gun.elapsed]))
    turret.defeated = true
    frames(1)
    check(not gun.warning,"目标死亡未取消")
    frames(90)
    check(gun.warning and gun.target != "turret" and gun.elapsed < 0.4,"换目标没有重新预警 "+str([gun.mode,gun.target,gun.elapsed,gun.position,gun.face]))
    start()
    battle.add_actor("ren","crew",Vector2(535,130),90)
    battle.switch_to("ren")
    check(run.contacts.is_empty(),"切换动作直接激活邻区")
    frames(2)
    check(not run.contacts.is_empty(),"切换后未进行正常视觉感知")

func pursuit_and_sound() -> void:
    start(Vector2(432,130))
    gun.position = Vector2(398,130)
    gun.face = Vector2.LEFT
    frames(1)
    check(gun.warning and gun.target == "lead_lan" and gun.position.x == 398,"枪手背后贴脸跨界未举枪")
    frames(54)
    check(run.player_health == 90,"近距离跨区射击没有判伤")
    start(Vector2(432,130))
    gun.position = Vector2(398,130)
    for mode in ["return","retreat"]:
        gun.mode = mode
        gun.warning = false
        gun.cool = 0.0
        gun.rest = 1.0
        gun.retreat = gun.home
        frames(1)
        check(gun.warning and gun.target == "lead_lan",mode+" 未响应近身玩家")
    start(Vector2(578,150))
    frames(42)
    check(dog.position.x < 640 and dog.warning,"猎犬追击被侧门边界截停")
    start(Vector2(620,150))
    dog.position = Vector2(660,150)
    frames(44)
    check(run.player_health == 82 and dog.position.x < 660,"猎犬跨区扑击未命中")
    start(Vector2(200,270))
    battle.noise(battle.lead.position)
    check(gun.mode == "guard","墙后枪声未衰减")
    battle.enter(Vector2(280,270))
    for i in 15:
        battle.noise(battle.lead.position)
        frames(1)
    check(gun.mode == "search" and not gun.warning,"连续隔墙枪声卡住警戒或导致穿墙开火")
    var heard: Vector2 = gun.last
    battle.enter(Vector2(245,270))
    frames(3)
    check(gun.last == heard,"声源持续跟踪隐藏玩家")
    start(Vector2(442,140))
    gun.position = Vector2(395,140)
    gun.face = Vector2.LEFT
    battle.move_lead(Vector2(0,60))
    check("step" in battle.sounds and gun.mode == "alert" and gun.last == battle.lead.position,"脚步未跨区引起背向枪手警戒")
    start(Vector2(260,180))
    gun.position = Vector2(360,180)
    gun.face = Vector2.RIGHT
    check(service.interact(battle.lead.position).ok and gun.mode == "alert","搜箱未产生可听声源")
    start(Vector2(110,270))
    gun.position = Vector2(173,270)
    battle.noise(battle.lead.position)
    frames(70)
    check(not battle.space.safe(gun.position) and run.player_health == 100 and not gun.warning,"追击闯入车门保护区")

func corpse_loot() -> void:
    start(Vector2(200,130))
    service.state.visited_nodes.append("old_yard")
    gun.position = Vector2(244,130)
    battle.launch(battle.lead,Vector2.RIGHT,200,99,864)
    frames(3)
    var ammo: int = service.state.inventory.ammo
    check(gun.defeated and not run.drops[gun.id].searched and run.temporary_inventory.is_empty(),"尸体生成或掉落时点错误")
    battle.space.walls.append(Rect2(220,120,5,20))
    check(not service.interact(battle.lead.position).ok,"隔墙搜身")
    battle.space.walls.pop_back()
    service.state.inventory.ammo = 999
    check(not service.interact(battle.lead.position).ok and not run.drops[gun.id].searched,"满仓消耗了尸体物资")
    service.state.inventory.ammo = ammo
    check(service.interact(battle.lead.position).ok and run.temporary_inventory.ammo == 2 and service.state.inventory.ammo == ammo,"搜身未暂存")
    check(not service.interact(battle.lead.position).ok and run.temporary_inventory.ammo == 2,"重复搜身")
    battle.enter(Vector2(660,150))
    battle.launch(battle.lead,Vector2.RIGHT,200,99,864)
    frames(3)
    check(dog.defeated and not run.drops[dog.id].searched,"猎犬未留下可搜尸体")
    battle.enter(battle.space.door)
    check(service.extract().ok and service.state.inventory.ammo == ammo+2,"尸体物资未随撤离结算")
    var slot := "user://m7_bodies_%d_%d" % [OS.get_process_id(),Time.get_ticks_usec()]
    var saves = preload("res://scripts/core/save_service.gd").new(db,slot)
    var written: Dictionary = saves.save_state(service.state)
    check(written.ok,"尸体档写盘失败 "+str(written))
    if not written.ok:
        return
    var loaded: Dictionary = saves.load_state()
    DirAccess.remove_absolute(ProjectSettings.globalize_path(slot))
    check(loaded.ok,"读取尸体档失败")
    if not loaded.ok:
        return
    var state: Dictionary = loaded.state
    var invalid := state.duplicate(true)
    invalid.yard_corpses.bodies[dog.id].searched = "yes"
    check(not saves.valid_state(invalid),"坏尸体记录被接受")
    service.inventory.setup(db,state)
    service.setup(db,service.inventory,state)
    service.dismiss_report()
    service.start_exploration("old_yard")
    battle = service.battle
    battle.enter(Vector2(200,130))
    check(battle.actors[gun.id].defeated and not service.interact(battle.lead.position).ok,"已搜尸体重进复活或重复领取")
    battle.enter(Vector2(660,150))
    check(battle.actors[dog.id].defeated and service.interact(battle.lead.position).ok and state.exploration.temporary_inventory.scrap == 1,"未搜尸体重进丢失")
    var scrap: int = state.inventory.scrap
    service.fail_exploration()
    check(state.inventory.scrap == scrap + 1 and state.last_exploration_result.report.lost.get("scrap", 0) == 0,"倒地物资按半数损失")
    for id in service.crew.roster():
        service.crew.treat(id,true)
    service.start_exploration("old_yard")
    check(state.exploration.drops[dog.id].searched,"倒地重进刷新尸体")
    service.extract()
    state.travel_counter += 1
    service.start_exploration("old_yard")
    check(state.exploration.drops.is_empty() and state.exploration.defeated_enemies.is_empty(),"新行程继承了旧尸体")

func ballistics() -> void:
    start(Vector2(200,130))
    gun.position = Vector2(378,130)
    var lead: Dictionary = battle.lead
    lead.armor = 0.2
    battle.effect(lead,"cover","lamp",2,0.25)
    battle.effect(lead,"cover","other",2,0.1)
    battle.launch(gun,Vector2.LEFT,300,10,1000)
    battle.advance(0.2)
    check(lead.health == 94,"护甲掩护叠加")
    battle.launch(gun,Vector2.LEFT,300,10,1000)
    battle.advance(0.3)
    check(lead.health == 94 and run.projectiles.is_empty(),"受击保护吞弹")
    lead.armor = 0.5
    lead.cover = 0.5
    battle.launch(gun,Vector2.LEFT,300,10,1000)
    battle.advance(0.2)
    check(lead.health == 90,"减伤上限")
    start(Vector2(200,130))
    gun.position = Vector2(378,130)
    battle.launch(gun,Vector2.LEFT,300,10,500)
    battle.enter(Vector2(170,130))
    battle.advance(1)
    check(run.player_health == 90,"离区原目标未受伤")
    start(Vector2(200,270))
    gun.position = Vector2(280,270)
    battle.launch(gun,Vector2.LEFT,300,10,500)
    battle.enter(Vector2(150,270))
    battle.advance(1)
    check(run.player_health == 100 and run.projectiles.is_empty(),"安全区未消弹")
    start(Vector2(400,130))
    run.enemies[1].position = Vector2(460,130)
    var ally: Dictionary = battle.add_actor("ally","crew",battle.lead.position,90)
    battle.launch(ally,Vector2.RIGHT,300,12,864)
    battle.enter(Vector2(422,130))
    check(battle.advance(1).size()==1 and run.enemies[1].health==48,"在途友军弹丸应按实体碰撞")
    start(Vector2(400,130))
    run.enemies[1].position = Vector2(460,130)
    service.fire(battle.lead.position,Vector2(500,130))
    battle.enter(Vector2(422,130))
    check(battle.advance(1).size() == 1 and run.enemies[1].health == 48,"主控跨区子弹未正常命中")
    start(Vector2(200,130))
    gun.position = Vector2(380,130)
    var turret: Dictionary = battle.add_actor("a_turret","turret",battle.lead.position,20,"mai")
    battle.launch(turret,Vector2.RIGHT,300,60,864)
    battle.launch(battle.lead,Vector2.RIGHT,300,60,864)
    battle.advance(0.5)
    check(run.drops.size() == 1 and run.drops[gun.id].owner == "mai" and run.defeated_enemies.size()==1,"同帧重复击杀或错误归属")
    start(Vector2(200,130))
    gun.position = Vector2(270,130)
    gun.armor = 0.2
    battle.launch(battle.lead,Vector2.RIGHT,300,40,864,false,[0,4,-4,8,-8])
    battle.advance(0.057)
    gun.armor = 0
    battle.advance(0.1)
    check(gun.health == 28,"霰弹跨步减伤快照 "+str(gun.health))

func attacks() -> void:
    start(Vector2(210,130))
    gun.position = Vector2(380,130)
    frames(40)
    check(gun.locked,"退入掩体前应已锁线")
    battle.enter(Vector2(286,305))
    frames(2)
    check(not gun.warning and run.projectiles.is_empty(),"预警期间掩体未取消射击")
    start(Vector2(200,130))
    gun.position = Vector2(378,130)
    frames(120,false)
    check(gun.warning and gun.elapsed == 0 and run.projectiles.is_empty(),"未显示预警提前出手")
    frames(26)
    check(gun.locked and "lock" in battle.sounds,"锁线未触发")
    battle.enter(Vector2(200,178))
    frames(55)
    check(run.player_health == 100 and "shot" in battle.sounds,"侧移未躲掉锁线")
    start(Vector2(200,130))
    gun.position = Vector2(378,130)
    frames(18)
    battle.launch(battle.lead,Vector2.RIGHT,300,46,864)
    frames(14)
    check(gun.retreated and gun.mode == "retreat" and not gun.warning,"低血中止蓄力")
    var hp: int = gun.health
    battle.enter(Vector2(110,270))
    frames(360)
    check(gun.health == hp and gun.mode == "guard","回位回血或卡死 "+str([gun.mode,gun.position,gun.last,gun.home]))
    start(Vector2(200,130))
    gun.position = Vector2(378,130)
    frames(60)
    battle.launch(battle.lead,Vector2.RIGHT,300,99,20000)
    frames(2)
    check(gun.defeated and not gun.warning and run.projectiles.is_empty(),"蓄力时死亡仍开火")
    start(Vector2(200,130))
    gun.position = Vector2(378,130)
    battle.launch(gun,Vector2.LEFT,300,10,384)
    battle.launch(battle.lead,Vector2.RIGHT,300,99,864)
    frames(32)
    check(gun.defeated and run.player_health == 90,"已发弹丸被死亡取消")

func canine() -> void:
    start(Vector2(870,150))
    frames(50)
    check(dog.position.x > 760 and dog.warning,"猎犬未到箱东 "+str(dog.position))
    start(Vector2(745,150))
    var other: Dictionary = battle.add_actor("ren","crew",battle.lead.position,100)
    frames(74)
    check(other.health+run.player_health == 182 and "rush" in battle.sounds,"重叠扑击重复判伤")
    start(Vector2(745,150))
    frames(34)
    check(dog.locked,"犬锁定")
    battle.enter(Vector2(745,204))
    frames(35)
    check(dog.mode == "recover" and dog.rest > 0 and run.player_health == 100,"扑空无恢复")
    start(Vector2(700,200))
    dog.position = Vector2(700,190)
    dog.mode = "pounce"
    battle.enter(Vector2(745,200))
    battle.launch(dog,Vector2.DOWN,48,18,216,true)
    battle.advance(0.5)
    check(dog.position.y < 214 and run.player_health == 100,"犬穿墙")
    start(Vector2(745,150))
    for i in 70:
        if dog.mode == "pounce":
            break
        frames(1)
    check(dog.mode == "pounce" and run.player_health == 100,"硬控测试未进入扑击")
    battle.effect(dog,"stun","test",1)
    frames(8)
    check(run.player_health == 100 and run.projectiles.is_empty(),"硬控未停扑")

func interaction() -> void:
    start(Vector2(760,150))
    check(service.interact(battle.lead.position).ok and dog.mode == "alert" and not dog.defeated,"侧门未击杀拾取及警戒")
    start(Vector2(520,180))
    service.state.inventory.medical_supply = 99
    var partial := service.interact(battle.lead.position)
    check(partial.ok and run.cleared_containers.is_empty() and run.temporary_inventory.get("mechanical_part", 0) > 0,"部分拾取未保留可用物资")
    battle.enter(Vector2(110,270))
    check(service.extract().ok,"满仓无法提前返回")
    start(Vector2(760,360))
    service.interact(battle.lead.position)
    frames(20)
    service.cancel_unlock()
    check(not run.objective_item_obtained and service.progress == 0,"松手未取消")
    service.interact(battle.lead.position)
    battle.enter(Vector2(610,360))
    frames(1)
    check(service.unlocking.is_empty(),"离开未取消")
    start(Vector2(760,360))
    service.interact(battle.lead.position)
    var e: Dictionary = run.enemies[3]
    battle.launch(e,e.position.direction_to(battle.lead.position),300,10,800)
    frames(10)
    check(service.unlocking.is_empty() and run.player_health==90,"受伤未中断")
    service.interact(battle.lead.position)
    frames(48)
    battle.launch(e,e.position.direction_to(battle.lead.position),300,200,20000)
    service.progress = 0.99
    frames(1)
    check(not service.is_active() and service.state.last_exploration_result.status == "failed" and not run.objective_item_obtained,"全倒优先开锁")
    start()
    check(service.extract().ok and not service.state.get("cleared_exploration_maps",[]).has("old_yard"),"提前撤离误完成地图")

func assets() -> void:
    var art: Dictionary = db.get_document("presentation")
    var total := 0
    for i in 8:
        var aim := Vector2.RIGHT.rotated(i*TAU/8)
        for action in art.frames:
            var valid := true
            for j in int(art.frames[action]):
                var pose := Actor.pose(aim,aim.orthogonal(),action,j)
                valid = valid and pose.direction == i and pose.muzzle.normalized().is_equal_approx(aim)
                for key in ["main","support","muzzle","tool","top"]:
                    var anchor: Vector2 = pose[key]*2 + Vector2(64,100)
                    valid = valid and Rect2(0,0,128,128).has_point(anchor)
                total += 1
            check(valid,"八方向挂点 %s %d" % [action,i])
    print("M7 sample poses: ",total)

func config_checks() -> void:
    var validator = preload("res://scripts/core/yard_validation.gd").new()
    var config: Dictionary = db.get_document("explorations")
    for change in [[config.settings,"vision_m",3],[config.vision,"fade_out_seconds",0],[config.vision,"unknown_brightness",1]]:
        var original = change[0][change[1]]
        change[0][change[1]] = change[2]
        var issues := []
        validator.validate(db,issues)
        check(not issues.is_empty(),"视野配置无效值未拒绝 "+change[1])
        change[0][change[1]] = original
    var m: Dictionary = db.get_document("explorations").maps.old_yard
    for pair in [[m.enemies[0],"position",{"x":320,"y":260}],[m.solids[0],"id","lead"],[db.get_document("enemy_behaviors").types.hound,"lock",1.2],[m.spawn_slots[1],"x",500],[m.containers[0],"position",{"x":321,"y":270}]]:
        var prior = pair[0][pair[1]]
        pair[0][pair[1]] = pair[2]
        var errors := []
        validator.validate(db,errors)
        check(not errors.is_empty(),"坏配置未拒绝 "+str(pair[1]))
        pair[0][pair[1]] = prior
