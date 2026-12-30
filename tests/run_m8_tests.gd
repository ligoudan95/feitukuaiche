extends "res://tests/run_m1_tests.gd"

const Model = preload("res://scripts/core/crew_model.gd")
const DT := 1.0 / 60
var total := 0
var errors8 := 0


func verify(value: bool, message: String) -> void:
    total += 1
    if not value:
        errors8 += 1
        push_error(message)


func _init():
    migration()
    loadout()
    skills()
    assistance()
    sensing()
    recovery_and_growth()
    for pair in [[Model.MAI, Model.REN], [Model.MAI, Model.SU], [Model.REN, Model.SU]]:
        for side in [false, true]:
            var baseline := play(pair, side, false)
            var alternate := play(pair, side, true)
            verify(baseline == alternate, "编辑区块改变了游戏结果")
    print("M8 checks: %d, failures: %d" % [total, errors8])
    quit(int(errors8 > 0))


func setup8(pair: Array = [Model.MAI, Model.REN], ammo := 36, tool := false, regions := false):
    var c := _new_context()
    if regions:
        var level: Dictionary = c.registry.get_document("explorations").maps.old_yard
        level.encounter_groups = [
            {"id": "Q", "rect": [0, 0, 520, 320]}, {"id": "R", "rect": [200, 5, 299, 360]}
        ]
        level.risk_zones = {"Q": 999}
        for enemy in level.enemies:
            enemy.group = "bogus"
        var issues := []
        preload("res://scripts/core/yard_validation.gd").new().validate(c.registry, issues)
        verify(issues.is_empty(), "地图配置仍依赖区块")
    var x = c.exploration
    if tool:
        verify(x.crew.loan() == "", "开锁器借用")
    c.state.loadout.ammo = ammo
    verify(c.party.set_party(pair).ok, "换队")
    c.state.current_node_id = "old_yard"
    c.state.visited_nodes.append("old_yard")
    verify(x.start_exploration("old_yard").ok, "下车失败")
    verify(x.squad.team.size() == 3 and x.battle.lead.id == Model.LAN, "默认主控")
    return x


func migration():
    var c := _new_context()
    var source: Dictionary = JSON.parse_string(
        FileAccess.get_file_as_string("res://tests/fixtures/m5/departure.json")
    )
    source.state.active_companions = [Model.REN]
    source.state.player_health = 50
    var slot := "user://m8_upgrade_" + str(OS.get_process_id())
    var f := FileAccess.open(slot, FileAccess.WRITE)
    f.store_string(JSON.stringify(source))
    f.close()
    var save = SaveServiceScript.new(c.registry, slot)
    var loaded: Dictionary = save.load_state()
    verify(loaded.ok, "旧档无法迁移")
    if not loaded.ok:
        return
    var state: Dictionary = loaded.state
    verify(
        (
            state.crew.lead_lan.health == 55
            and state.gear.size() == 4
            and state.pending_travel.party == [Model.REN]
            and state.train.fuel_amount == source.state.train.fuel_amount
        ),
        "半血迁移或未决名单"
    )
    var before := state.duplicate(true)
    Model.new(c.registry, state).initialize()
    verify(before == state, "重复初始化改变进度")
    verify(save.save_state(state).ok, "候选档未写入")
    var again: Dictionary = save.load_state().state
    verify(JSON.parse_string(JSON.stringify(again)) == JSON.parse_string(JSON.stringify(state)), "重复迁移不同")
    var other := _new_context(state)
    verify(
        (
            not other.travel.resolve_pending_event("engineer_repair").ok
            and other.travel.resolve_pending_event("pay_parts").ok
        ),
        "待处理断轨名单"
    )
    verify(
        not other.exploration.check_entry("old_yard").ok and other.party.set_party([Model.REN, Model.SU]).ok,
        "旧档停靠补位"
    )
    for path in [slot, slot + ".bak"]:
        DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
    var legacy: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/m5/yard.json"))
    legacy.state.quests = {"quest_departure":{"status":"active"}}
    legacy.state.unlocked_modules.erase("disassembly_bench")
    legacy.state.unlocked_nodes.erase("red_relay")
    legacy.state.inventory.mechanical_part = 6
    var legacy_file := FileAccess.open(slot, FileAccess.WRITE)
    legacy_file.store_string(JSON.stringify(legacy))
    legacy_file.close()
    var repair := _new_context(save.load_state().state)
    var x = repair.exploration
    verify(x.start_exploration("old_yard").ok,"旧档缺件启动失败")
    verify(x.get_container("shelf_crate").rewards == {"mechanical_part":2},"补给应限缺口")
    verify(_open_box(x,"shelf_crate").ok and x.extract().ok and repair.state.inventory.mechanical_part==8,"补给结算失败")
    verify(not repair.state.visit.has("legacy_parts") and x.start_exploration("old_yard").ok and not _open_box(x,"shelf_crate").ok,"旧档重复补给")
    DirAccess.remove_absolute(ProjectSettings.globalize_path(slot))
    var m: Model = c.exploration.crew
    verify(m.assign(Model.LAN, "weapon", "starter_" + Model.REN) != "", "绑定武器转交")
    verify(m.loan() == "" and save.valid_state(c.state) and m.loan() == "", "借用后进度应可保存")
    c.state.gear["vest"] = {"type": "plate_vest", "source": "test", "bound": ""}
    verify(
        m.assign(Model.LAN, "armor", "vest") == "" and is_equal_approx(m.stats(Model.LAN).speed, 162.0),
        "背心速度"
    )
    verify(
        m.loan() == "" and m.can_unlock() and m.loan() == "" and not c.state.gear.has("loan_pick"), "借还不守恒"
    )
    c.state.crew.scout_ren.weapon = c.state.crew.lead_lan.weapon
    verify(not save.valid_state(c.state), "复制装备应拒绝")


func loadout():
    var x = setup8([Model.REN, Model.SU], 5)
    var s = x.squad
    verify(s.team.map(func(a): return a.mag.size()) == [2, 2, 1], "均分五发")
    verify(not x.crew.can_unlock() and not _open_box(x, "repair_locked").ok, "无麦无工具开箱")
    x.battle.enter(x.battle.space.door)
    verify(x.extract().ok, "缺工具提前撤离")
    for n in [5, 6, 7]:
        x = setup8([Model.MAI, Model.REN], 24 + n)
        s = x.squad
        var helper: Dictionary = s.team[1]
        s.reload_gun(helper)
        verify(helper.held.size() == maxi(0, n - 6) and s.reserve.size() == mini(n, 6), "AI 保留边界")
        s.cancel(helper)
        s.cancel(helper)
        verify(s.reserve.size() == n, "重复退还")
    x = setup8([Model.MAI, Model.REN], 30)
    s = x.squad
    var a: Dictionary = s.team[0]
    verify(s.reload_gun(a) and a.held.size() == 6 and not s.reload_gun(s.team[1]), "最后六发主控预留")
    s.switch_actor(1)
    s.tick_job(a, 2)
    verify(a.mag.size() == 12 and x.current_weapon().id == "smg_basic" and s.reserve.is_empty(), "切人装填")
    verify(_open_box(x, "entrance_crate").ok, "入口供给")
    var b: Dictionary = x.battle.lead
    verify(s.reload_gun(b) and b.held.size() == 12, "现场装弹")
    s.tick_job(b, 2)
    x.battle.enter(Vector2(200, 130))
    for i in 13:
        verify(x.fire(b.position, b.position + Vector2.RIGHT).ok, "混装射击")
        x.advance_projectiles(0.2)
    verify(s.used.ammo == 12 and x.battle.run.temporary_inventory.ammo == 11, "混合来源记账")
    x.battle.enter(x.battle.space.door)
    verify(x.extract().ok and x.state.inventory.ammo == 59 and not x.extract().ok, "结算来源守恒")


func skills():
    var x = setup8()
    var s = x.squad
    var b = x.battle
    b.enter(Vector2(200, 130))
    s.team[1].position = Vector2(235, 130)
    s.team[2].position = Vector2(340, 130)
    s.ability(Vector2.ZERO)
    verify(b.strength(s.team[1], "cover") == 0.25 and b.strength(s.team[2], "cover") == 0, "掩护范围")
    s.switch_actor(1)
    var a: Dictionary = b.lead
    s.ability(Vector2(300, 130), true)
    verify(a.job == "deploy", "架设未开始")
    s.switch_actor(1)
    verify(s.turret.is_empty() and a.cd == 0, "切人取消部署")
    s.switch_actor(-1)
    s.ability(Vector2(295, 130), true)
    s.tick_job(a, 1.0)
    verify(not s.turret.is_empty() and a.cd > 0, "炮台部署")
    var e: Dictionary = b.run.enemies[0]
    e.position = Vector2(400, 130)
    e.mode = "alert"
    s.switch_actor(1)
    s.ability(e.position, true)
    verify(s.mark == e.id and s.team[2].cd > 0, "任未标记")
    b.effect(e, "mark", Model.REN, 6)
    b.launch(b.lead, Vector2.RIGHT, 200, 12, 864)
    b.advance(0.15)
    verify(e.health == 48, "标记错误增伤")
    s.order("cease_fire", Vector2.ZERO)
    s.turret_step(0.2)
    verify(s.turret.shots == 10, "停火无效")
    s.order("cease_fire", Vector2.ZERO)
    for i in 11:
        s.turret_step(0.85)
    verify(s.turret.shots == 0 and s.reserve.size() == 12, "炮台耗弹错误")
    x = setup8([Model.MAI, Model.SU])
    s = x.squad
    b = x.battle
    s.switch_actor(-1)
    b.enter(Vector2(200, 130))
    s.ability(b.lead.position, true)
    verify(s.visit.charges == 2 and b.lead.cd == 0, "空疗")
    b.lead.health = 30
    s.ability(b.lead.position, true)
    verify(b.lead.health == 54 and s.visit.charges == 1, "治疗错误")
    b.enter(b.space.door)
    verify(x.extract().ok and x.start_exploration("old_yard").ok, "重入")
    verify(x.squad.visit.charges == 1 and x.squad.team[2].cd == 20, "重入刷新次数或冷却")
    var hp: int = x.squad.team[2].health
    x.extract()
    verify(x.state.crew.medic_su.health == hp, "重复恢复")


func assistance():
    var x = setup8()
    var b = x.battle
    var s = x.squad
    var a: Dictionary = b.lead
    a.health = 0
    a.defeated = true
    x.step(Vector2.ZERO, DT)
    verify(b.lead.id == Model.MAI, "倒地切换")
    b.lead.position = a.position + Vector2(20, 0)
    verify(s.rescue(b.lead, a), "手动救援")
    s.tick_job(b.lead, 2)
    verify(a.health == 28 and a.revived == 1 and b.lead.id == Model.MAI, "救起上限及控制权")
    a.defeated = true
    a.health = 0
    verify(not s.rescue(b.lead, a), "重复救起")
    for u in s.team:
        u.health = 0
        u.defeated = true
    x.step(Vector2.ZERO, DT)
    x.state.inventory.medical_supply = 0
    for id in x.crew.roster():
        verify(x.crew.treat(id, true) == "" and x.crew.treat(id, true) != "", "包扎次数")
    verify(x.crew.ready() and x.start_exploration("old_yard").ok, "无资源重组")
    x = setup8()
    b = x.battle
    s = x.squad
    s.team[2].defeated = true
    s.team[2].health = 0
    for i in 180:
        x.step(Vector2.ZERO, DT)
    verify(s.team[2].health == 23, "AI 自动救援")
    b.enter(Vector2(660, 396))
    b.run.enemies.map(func(u): u.defeated = true)
    for i in 390:
        x.step(Vector2.ZERO, DT)
    verify(s.team.slice(1).all(func(u): return u.position.distance_to(b.lead.position) < 100), "绕障追赶")


func sensing():
    for regions in [false, true]:
        var x = setup8([Model.MAI, Model.REN], 36, false, regions)
        var b = x.battle
        var s = x.squad
        var e: Dictionary = b.run.enemies[0]
        var far: Dictionary = b.run.enemies[1]
        far.position = Vector2(850, 400)
        e.position = Vector2(460, 130)
        b.enter(Vector2(400, 130))
        s.team[1].position = Vector2(385, 130)
        verify(s.choose(s.team[1], 14).is_empty(), "主动射击守卫")
        b.noise(b.lead.position)
        verify(
            e.mode == "alert" and far.mode == "guard" and s.choose(s.team[1], 14).get("id") == e.id,
            "实际声源与跨线目标"
        )
        s.switch_actor(1)
        s.ability(Vector2(426, 130), true)
        verify(b.lead.job == "deploy", "炮台受图纸边界限制")


func play(pair: Array, side: bool, regions: bool) -> Dictionary:
    var x = setup8(pair, 36, Model.MAI not in pair, regions)
    var b = x.battle
    var path := [Vector2(110, 388), Vector2(610, 388)]
    if side:
        path.append_array([Vector2(610, 150), Vector2(760, 150), Vector2(610, 150), Vector2(610, 388)])
    path.append_array(
        [Vector2(760, 388), Vector2(760, 360), Vector2(760, 388), Vector2(110, 388), Vector2(110, 270)]
    )
    for dest in path:
        for i in 300:
            if not x.is_active() or b.lead.position.distance_to(dest) < 1:
                break
            b.presented()
            var enemy: Dictionary = x.squad.choose(b.lead, float(b.lead.gun.range_meters))
            if not enemy.is_empty():
                x.fire(b.lead.position, enemy.position)
            x.step(b.lead.position.move_toward(dest, b.lead.speed * DT) - b.lead.position, DT)
        verify(b.lead.position.distance_to(dest) < 1, "路线阻塞 " + str([dest, b.lead.position, pair]))
        if dest in [Vector2(760, 150), Vector2(760, 360)]:
            for attempt in 4:
                if b.lead.job == "reload":
                    x.squad.cancel(b.lead)
                var result: Dictionary = x.interact(b.lead.position)
                if not result.get("pending", false):
                    break
                for i in 60:
                    b.presented()
                    x.step(Vector2.ZERO, DT)
                if b.run.objective_item_obtained:
                    break
    verify(
        (
            b.run.objective_item_obtained
            and (not side or b.run.temporary_inventory.get("electronic_part") == 2)
            and x.extract().ok
        ),
        "未完成搜刮与撤离 " + str([pair, side])
    )
    var save_path:="user://m8_route_%d_%d"%[OS.get_process_id(),Time.get_ticks_usec()]
    var save=SaveServiceScript.new(x.registry,save_path)
    var saved: Dictionary=save.save_state(x.state)
    verify(saved.ok,"路线存档写入失败 "+str(saved))
    if saved.ok:
        var loaded:Dictionary=save.load_state()
        verify(loaded.ok and loaded.state.inventory==JSON.parse_string(JSON.stringify(x.state.inventory)) and loaded.state.gear==JSON.parse_string(JSON.stringify(x.state.gear)),"路线重读库存或装备不同")
        var resumed:=_new_context(loaded.state)
        resumed.exploration.dismiss_report()
        verify(resumed.exploration.start_exploration("old_yard").ok and "repair_locked" in resumed.state.exploration.cleared_containers and resumed.exploration.crew.can_unlock(),"同站重进箱子或资格变化")
        DirAccess.remove_absolute(ProjectSettings.globalize_path(save_path))
    if not regions:
        print(
            "M8 route ",
            pair,
            " side=",
            side,
            " time=",
            snappedf(b.clock, 0.01),
            " ammo=",
            b.run.ammo_spent,
            " hp=",
            x.squad.team.map(func(a): return a.health)
        )
    return {
        "inventory": x.state.inventory,
        "crew": x.state.crew,
        "contacts": b.run.contacts,
        "ammo": b.run.ammo_spent,
        "time": b.clock,
        "enemies": x.state.visit.enemies,
        "positions": x.squad.team.map(func(a): return a.position)
    }


func recovery_and_growth():
    var x = setup8([Model.MAI, Model.SU])
    var s = x.squad
    var b = x.battle
    var a: Dictionary = b.lead
    a.health = 36
    verify(s.medicate() and s.medicine.is_empty(), "个人用药应先预留")
    s.cancel(a)
    verify(s.medicine.size() == 1 and s.used.medical_supply == 0, "取消用药丢失药品")
    verify(s.medicate(), "再次用药失败")
    s.tick_job(a, s.cfg.medicine_s)
    verify(a.health == 76 and s.used.medical_supply == 1, "个人用药实际效果")
    var patient: Dictionary = s.team[1]
    patient.defeated = true
    patient.health = 0
    verify(s.rescue(a, patient), "救援启动失败")
    a.hurt = b.clock
    s.tick_job(a, s.cfg.rescue_s)
    verify(a.job == "" and patient.defeated and patient.revived == 0, "受伤仍完成救援")
    a.hurt = -INF
    b.enter(Vector2(200, 130))
    s.team[2].position = Vector2(224, 130)
    s.switch_actor(-1)
    for i in 2:
        s.ability(b.lead.position, true)
        verify(s.visit.charges == 1 - i, "苏治疗次数异常")
        s.tick_job(b.lead, DT)
        s.tick(20)
    var hp: int = a.health
    s.ability(b.lead.position, true)
    verify(s.visit.charges == 0 and a.health == hp, "第三次治疗错误生效")
    b.enter(b.space.door)
    verify(x.extract().ok and x.state.inventory.medical_supply == 2, "用药未入账")
    var path := "user://m8_med_" + str(OS.get_process_id())
    var save = SaveServiceScript.new(x.registry, path)
    verify(save.save_state(x.state).ok and save.load_state().state.visit.charges == 0, "次数读档重置")
    DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
    var c := _extracted(Model.REN)
    verify(not c.state.growth.unlocked and c.quests.claim_reward("quest_departure").ok, "成长条件错误")
    var money: int = c.state.inventory.credit
    verify(
        c.quests.claim_reward("quest_departure").already_claimed and money == c.state.inventory.credit, "二次发钱"
    )
    c.exploration.dismiss_report()
    verify(c.exploration.start_exploration("old_yard").ok, "成长后重入")
    s = c.exploration.squad
    verify(
        s.skill_data(s.team[0]).radius == 5 and is_equal_approx(s.skill_data(s.team[1]).cast, 0.3), "专长未应用或叠加"
    )
    verify("repair_locked" in s.run.cleared_containers, "已开箱重置")
    var config = c.registry
    config.get_document("skills").field_heal.charges = -2
    var issues := []
    Model.validate_config(config, issues)
    verify("field_heal.charges" in issues, "配置错误未定位")
