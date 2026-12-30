extends "res://tests/run_m1_tests.gd"

const Tx = preload("res://scripts/core/transaction_service.gd")
const Loader = preload("res://scripts/core/content_pack_loader.gd")
var checks85 := 0
var errors85 := 0


func test(value: bool, label: String) -> void:
    checks85 += 1
    if not value:
        errors85 += 1
        push_error(label)


func _init() -> void:
    transactions()
    boundaries()
    packs()
    isolated_components()
    print("M8.5 checks: %d, failures: %d" % [checks85, errors85])
    quit(int(errors85 > 0))


func transactions() -> void:
    var state = {"inventory": {"ammo": 10}, "crew": {"health": 5}}
    var tx = Tx.new(state)
    var preview: Dictionary = tx.prepare(
        "one", state.duplicate(true), {"inventory": {"ammo": 8}, "crew": {"health": 7}}, {"value": 1}
    )
    preview.changes.inventory.ammo = 900
    test(
        (
            not tx.commit("one", func(_s): return false).ok
            and state.inventory.ammo == 10
            and state.crew.health == 5
        ),
        "失败事务发生部分写入"
    )
    test(tx.commit("one").ok and state.inventory.ammo == 8 and state.crew.health == 7, "修改外部预览污染候选")
    state.inventory.ammo = 6
    test(tx.commit("one").ok and state.inventory.ammo == 6, "重复提交再次扣费")
    test(not tx.prepare("one", state.duplicate(true), {"crew": {"health": 9}}).ok, "已提交 ID 被替换")
    tx.prepare("stale", state.duplicate(true), {"crew": {"health": 9}})
    state.inventory.ammo = 7
    test(not tx.commit("stale").ok and state.crew.health == 7, "过期候选仍提交")
    test(not tx.prepare("missing", {}, {"unknown": 1}).ok, "事务缺原值未拒绝")
    test(not tx.prepare("invalid", {"crew": {}}, {"crew": {}}, {}, true).ok, "无效存在标记未拒绝")
    var valid_state = {"value": 1}
    var checker = Tx.new(valid_state)
    checker.prepare("validation", valid_state.duplicate(true), {"value": 2})
    var checked: Dictionary = checker.commit(
        "validation",
        func(candidate):
            candidate.value = 999
            return true
    )
    test(checked.ok and valid_state.value == 2, "校验器写入影响事务内容")
    var atomic = {"inventory": {"ammo": 5}, "crew": {"health": 3}}
    var failed: Dictionary = Tx.execute(
        atomic,
        "bad",
        ["crew"],
        func(working):
            working.crew.health = 8
            working.inventory.ammo = 0
            return {"ok": true}
    )
    test(not failed.ok and atomic.crew.health == 3 and atomic.inventory.ammo == 5, "越权候选发布")
    var aborted: Dictionary = Tx.execute(
        atomic,
        "abort",
        ["crew"],
        func(working):
            working.crew.health = 9
            return {"ok": false}
    )
    test(not aborted.ok and atomic.crew.health == 3, "领域失败仍发布")
    var ctx = _new_context()
    var model = ctx.exploration.crew
    ctx.state.crew.lead_lan.injury = "light"
    ctx.state.crew.lead_lan.health = 40
    ctx.state.inventory.medical_supply = 0
    var before: Dictionary = ctx.state.duplicate(true)
    test(model.treat("lead_lan", false) != "" and before == ctx.state, "治疗失败改动生命或物资")


func boundaries() -> void:
    var c = _new_context()
    c.state.current_node_id = "old_yard"
    var before: Dictionary = c.state.duplicate(true)
    var x = c.exploration
    test(x.start_exploration("old_yard").ok, "架构样本无法入场")
    var snapshot: Dictionary = x.display_snapshot()
    snapshot.team[0].health = 1
    snapshot.skill.radius = 999
    test(x.battle.lead.health == 110 and x.squad.skill_data(x.battle.lead).radius == 4, "显示快照可修改领域")
    x.squad.crew.state.inventory.ammo = 999
    test(c.state.inventory.ammo == before.inventory.ammo, "战场持有永久可写库存")
    var read_model = preload("res://scripts/core/exploration_read_model.gd").new(x)
    var squad_model = preload("res://scripts/core/squad_read_model.gd").new(x)
    read_model.lead.health = 1
    squad_model.team[0].mag.clear()
    test(x.battle.lead.health == 110 and not x.battle.lead.mag.is_empty(), "渲染模型可写回战斗")
    var original: int = x.battle.lead.health
    x.command("cancel")
    test(x.battle.lead.health == original, "取消命令误改生命")
    var service := preload("res://scripts/core/save_service.gd").new(c.registry)
    var text := FileAccess.get_file_as_string("res://scripts/core/save_service.gd")
    test(
        (
            not text.contains("exploration_service.gd")
            and not text.contains("crew_model.gd")
            and not text.contains("old_yard")
        ),
        "存档文件服务仍绑定战斗与角色"
    )
    var crew_text := FileAccess.get_file_as_string("res://scripts/core/crew_model.gd")
    test(not crew_text.contains("old_yard") and not crew_text.contains("shelf_crate"), "角色仍绑定地图")
    for file in [
        "ammunition_runtime",
        "targeting_runtime",
        "skill_runtime",
        "rescue_runtime",
        "follower_runtime",
        "action_runtime"
    ]:
        var source := FileAccess.get_file_as_string("res://scripts/core/" + file + ".gd")
        test(
            (
                not source.contains("App.")
                and not source.contains("crew_model.gd")
                and not source.contains("save_service.gd")
                and not source.contains("ctx.crew.state.inventory")
            ),
            "战场组件依赖永久系统 " + file
        )
    test(x.command("switch", {"direction": 1}).ok and x.battle.lead.id == "engineer_mai", "命令切人")
    test(x.command("order", {"id": "cease_fire"}).ok and x.squad.silent, "命令停火")
    test(not x.command("unregistered").ok, "未知命令未拒绝")
    var candidate_before: Dictionary = c.state.duplicate(true)
    x.squad.crew.state.inventory = c.state.inventory.duplicate(true)
    var request: Dictionary = preload("res://scripts/core/exploration_settlement.gd").prepare(x, false)
    test(request.ok and c.state == candidate_before, "生成结算候选修改永久状态")
    x.state.crew.lead_lan.health -= 1
    var rejected: Dictionary = x.extract()
    test(
        (
            not rejected.ok
            and x.is_active()
            and x.state.crew.lead_lan.health == candidate_before.crew.lead_lan.health - 1
        ),
        "探索中永久状态变化未拒绝结算"
    )
    x.state.crew.lead_lan.health += 1
    # Snapshot input isolation also applies to rows modified by config previews.
    c.registry.get_row("weapons", "smg_basic").damage = "999"
    test(x.battle.lead.gun.damage == "12", "战斗武器引用可变注册表")


func write_pack(id: String, manifest: Dictionary) -> String:
    var path := "user://refpack_" + str(OS.get_process_id()) + "_" + id + ".json"
    var out := FileAccess.open(path, FileAccess.WRITE)
    out.store_string(JSON.stringify(manifest))
    out.close()
    return path


func packs() -> void:
    var c = _new_context()
    var data = c.registry
    var path := "res://mods/examples/fieldkit/manifest.json"
    var m: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(path))
    test(data.load_packs([path]), "示例包未加载 " + str(data.pack_errors))
    if data.content_lock.is_empty():
        return
    test(
        (
            data.get_row("resources", "fieldkit:wire").display_name == "绝缘线材"
            and data.get_row("weapons", "fieldkit:carbine").damage == "18"
        ),
        "继承与字段覆盖失败"
    )
    var clone: Dictionary = data.row_snapshot("weapons", "fieldkit:carbine")
    clone.damage = "99"
    test(data.get_row("weapons", "fieldkit:carbine").damage == "18", "扩展查询返回可写引用")
    var same_fingerprint: Dictionary = m.duplicate(true)
    same_fingerprint.tables.weapons[0].fields = {
        "damage": 18.0, "range_meters": 16.0, "fire_interval_seconds": 0.32, "display_name": "短卡宾枪"
    }
    var equivalent_path := write_pack("equivalent", same_fingerprint)
    var canonical_ok: bool = data.load_packs([equivalent_path])
    var digest_before: String = data.content_lock[0].digest
    var digest_equivalent: String = Loader.canonical(same_fingerprint).sha256_text()
    var digest_source: String = Loader.canonical(m).sha256_text()

    test(
        (
            canonical_ok
            and digest_before == digest_equivalent
            and digest_before == Loader.canonical(m).sha256_text()
        ),
        "对象键顺序与整数浮点等价未规范化"
    )
    var whitespace_path := write_pack("whitespace", same_fingerprint)
    test(
        data.load_packs([whitespace_path]) and data.content_lock[0].digest == digest_before,
        "清单 JSON 字段空白改变了内容摘要"
    )
    var original: Dictionary = data.content_snapshot()
    var bad: Dictionary = m.duplicate(true)
    bad.tables.weapons[0].id = "smg_basic"
    var wrong := write_pack("bad", bad)
    test(not data.load_packs([wrong]) and data.content_snapshot() == original, "未声明覆盖仍发布")
    bad = m.duplicate(true)
    bad.tables.weapons[0].fields.reload_seconds = -1
    var broken := write_pack("broken", bad)
    test(not data.load_packs([broken]) and data.content_snapshot() == original, "坏数值污染配置")
    bad = m.duplicate(true)
    bad.tables.equipment[0].fields.weapon_id = "missing:gun"
    var reference := write_pack("reference", bad)
    test(not data.load_packs([reference]) and data.content_snapshot() == original, "坏引用未拒绝")
    bad = m.duplicate(true)
    bad.script = "evil.gd"
    var script := write_pack("script", bad)
    test(not data.load_packs([script]), "脚本字段未拒绝")
    bad = m.duplicate(true)
    bad.requires = {"absent": "1.0.0"}
    var missing := write_pack("missing", bad)
    test(not data.load_packs([missing]), "缺依赖未拒绝")
    bad = m.duplicate(true)
    bad.tables.resources[0].id = "foreign:wire"
    var foreign := write_pack("foreign", bad)
    test(not data.load_packs([foreign]), "外部命名空间未拒绝")
    bad = m.duplicate(true)
    bad.api = 999
    var unsupported := write_pack("api", bad)
    test(not data.load_packs([unsupported]), "未来 API 未拒绝")
    test(not data.load_packs([path, path]), "重复启用包未拒绝")
    bad = m.duplicate(true)
    bad.tables.resources[0].fields.unit_weight = 0
    var weight_bad := write_pack("weight", bad)
    test(not data.load_packs([weight_bad]), "零重普通物资未拒绝")
    var a = {
        "schema": 1, "api": 1, "id": "alpha", "version": "1.0.0", "requires": {"beta": "1.0.0"}, "tables": {}
    }
    var b = {
        "schema": 1, "api": 1, "id": "beta", "version": "1.0.0", "requires": {"alpha": "1.0.0"}, "tables": {}
    }
    var cycle_a := write_pack("alpha", a)
    var cycle_b := write_pack("beta", b)
    test(not data.load_packs([cycle_a, cycle_b]), "循环依赖未拒绝")
    var patch = {
        "schema": 1,
        "api": 1,
        "id": "balance",
        "version": "1.0.0",
        "requires": {"fieldkit": "1.0.0"},
        "overrides": ["weapons/fieldkit:carbine"],
        "tables":
        {"weapons": [{"id": "fieldkit:carbine", "extends": "fieldkit:carbine", "fields": {"damage": 19}}]}
    }
    var patch_path := write_pack("patch", patch)
    test(
        (
            data.load_packs([patch_path, path])
            and data.content_lock[0].id == "fieldkit"
            and data.get_row("weapons", "fieldkit:carbine").damage == "19"
        ),
        "显式覆盖或依赖排序失败"
    )
    var deterministic: Array = data.content_lock.duplicate(true)
    test(data.load_packs([path, patch_path]) and deterministic == data.content_lock, "输入顺序改变依赖加载结果")
    test(data.load_packs([path]), "恢复示例包")
    var modslot = SaveServiceScript.new(data)
    var baseslot = SaveServiceScript.new(_new_context().registry)
    test(modslot.path != baseslot.path and modslot.path.begins_with("user://demo_mod_"), "MOD 默认档与基础档未隔离")
    var patch_a = {
        "schema": 1,
        "api": 1,
        "id": "patch_a",
        "version": "1.0.0",
        "requires": {},
        "overrides": ["weapons/rifle_basic"],
        "tables": {"weapons": [{"id": "rifle_basic", "extends": "rifle_basic", "fields": {"damage": 23}}]}
    }
    var patch_b = patch_a.duplicate(true)
    patch_b.id = "patch_b"
    var path_a := write_pack("patch_a", patch_a)
    var path_b := write_pack("patch_b", patch_b)
    var base_lock: Array = data.content_lock.duplicate(true)
    test(not data.load_packs([path_a, path_b]) and base_lock == data.content_lock, "独立包冲突未拒绝或改变锁")
    patch_b.requires = {"patch_a": "1.0.0"}
    var path_b_ordered := write_pack("patch_b_ordered", patch_b)
    test(
        data.load_packs([path_b_ordered, path_a]) and data.get_row("weapons", "rifle_basic").damage == "23",
        "显式依赖的覆盖无法组合"
    )
    test(data.load_packs([path]), "冲突测试后无法恢复示例包")
    var enable_file := write_pack("enabled", {"enabled": ["../escape"]})
    test(not Loader.enabled(enable_file).ok, "路径形式的启用包未拒绝")
    var repeated_enable := write_pack("repeat_enable", {"enabled": ["fieldkit", "fieldkit"]})
    test(not Loader.enabled(repeated_enable).ok, "重复启用包未拒绝")
    for extra in [equivalent_path, path_a, path_b, path_b_ordered, enable_file, repeated_enable]:
        DirAccess.remove_absolute(ProjectSettings.globalize_path(extra))
    var state: Dictionary = data.get_document("initial_state").state.duplicate(true)
    var model = preload("res://scripts/core/crew_model.gd").new(data, state)
    model.initialize()
    state.gear["custom_carbine"] = {"type": "fieldkit:carbine", "source": "shop", "bound": ""}
    test(model.assign("lead_lan", "weapon", "custom_carbine") == "", "MOD 武器未能装备")
    var inv = InventoryServiceScript.new()
    inv.setup(data, state)
    test(inv.add("fieldkit:wire", 2).ok and inv.get_amount("fieldkit:wire") == 2, "MOD 资源无法入库")
    state.current_node_id = "old_yard"
    state.visited_nodes.append("old_yard")
    var x = ExplorationServiceScript.new()
    x.setup(data, inv, state)
    test(x.start_exploration("old_yard").ok, "MOD 探索无法开始")
    x.battle.enter(Vector2(200, 130))
    test(
        x.current_weapon().id == "fieldkit:carbine" and x.fire(x.battle.lead.position, Vector2(300, 130)).ok,
        "MOD 武器无法开火"
    )
    x.battle.enter(x.battle.space.door)
    test(x.extract().ok, "MOD 无法撤离")
    var slot := "user://refmod_" + str(OS.get_process_id())
    var save = SaveServiceScript.new(data, slot)
    var written: Dictionary = save.save_state(state)
    test(written.ok and save.load_state().ok, "MOD 存档无法保存或继续 " + str(written))
    var core = _new_context().registry
    var absent = SaveServiceScript.new(core, slot)
    test(not absent.load_state().ok and absent.last_error.contains("内容包"), "缺 MOD 仍加载进度或未解释原因")
    test(data.load_packs([patch_path, path]), "加载变更组合失败")
    test(not save.load_state().ok, "MOD 组合变化仍加载进度")
    bad = m.duplicate(true)
    bad.tables.weapons[0].fields.damage = 20
    var changed := write_pack("changed", bad)
    test(data.load_packs([changed]) and not save.load_state().ok, "同版本内容变化未拒绝存档")
    test(data.load_packs([path]) and save.load_state().ok, "恢复匹配内容后无法继续")
    for p in [
        wrong,
        broken,
        reference,
        script,
        missing,
        foreign,
        unsupported,
        weight_bad,
        changed,
        cycle_a,
        cycle_b,
        patch_path,
        slot,
        slot + ".bak",
        slot + ".tmp"
    ]:
        if FileAccess.file_exists(p):
            DirAccess.remove_absolute(ProjectSettings.globalize_path(p))


func isolated_components() -> void:
    var loadout = preload("res://scripts/core/loadout_policy.gd")
    test(
        loadout.weight({"wire": 3}, {"wire": {"category": "material", "unit_weight": "0.1"}}) == 300,
        "独立负重规则异常"
    )
    var people = {
        "one": {"weapon": "a", "armor": "", "tool": ""}, "two": {"weapon": "b", "armor": "", "tool": ""}
    }
    var equipment = preload("res://scripts/core/equipment_policy.gd")
    var swap: Dictionary = equipment.propose(
        people,
        {"a": {"type": "gun", "bound": ""}, "b": {"type": "gun", "bound": ""}},
        {"gun": {"slot": "weapon"}},
        "one",
        "weapon",
        "b"
    )
    test(
        swap.ok and swap.crew.one.weapon == "b" and swap.crew.two.weapon == "a" and people.one.weapon == "a",
        "装备转移不纯或丢失原件"
    )
    # A component can run with an in-memory session and explicit completion ports.
    # No App, permanent save, map or scene is required by reload rules.
    var context = preload("res://scripts/core/battle_context.gd").new()
    var ammunition = preload("res://scripts/core/ammunition_runtime.gd").new(context)
    context.reserve = ["train", "train", "crate", "crate"]
    context.cfg = {"reserve": 2}
    var actor = {
        "id": "actor",
        "defeated": false,
        "stunned": false,
        "job": "",
        "gun": {"magazine_size": "6", "reload_seconds": "1"},
        "mag": ["train"],
        "held": [],
        "time": 0.0,
        "duration": 0.0,
        "target": ""
    }
    context.battle = {"lead": actor}
    context.ports["begin"] = ammunition.begin
    test(ammunition.reload_gun(actor) and actor.held.size() == 4 and context.reserve.is_empty(), "独立弹药模块无法运行")
    test(ammunition.finish_reload(actor) and actor.mag.size() == 5 and actor.held.is_empty(), "独立装填完成规则异常")
    ammunition.cancel(actor)
    var actions = preload("res://scripts/core/action_runtime.gd").new(context)
    var completed := {"value": 0}
    context.battle = {"clock": 1.0}
    context.ports["cancel"] = ammunition.cancel
    context.completions["custom_action"] = func(_actor):
        completed.value += 1
        return true
    actor.hurt = 0.0
    ammunition.begin(actor, "custom_action", 0.5)
    actions.tick_job(actor, 0.6)
    test(completed.value == 1 and actor.job == "", "动作调度未通过注册端口执行")
    actions.tick_job(actor, 0.6)
    test(completed.value == 1, "动作完成重复执行")
