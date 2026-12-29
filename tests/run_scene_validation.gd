extends Node

# Route automatic exploration saves and the UI save/load buttons away from player files.
class TestSave extends "res://scripts/core/save_service.gd":
    var path := "user://m4_scene_%d" % OS.get_process_id()

    func autosave_blocked() -> bool:
        return protect_autosave or (FileAccess.file_exists(path) and _read(path).is_empty())

    func save_state(state: Dictionary) -> Dictionary:
        return save_state_to_paths(state, path, path + ".tmp", path + ".bak")

    func load_state() -> Dictionary:
        return load_state_from_paths(path, path + ".bak")

    func cleanup() -> void:
        for file in [path, path + ".tmp", path + ".bak"]:
            if FileAccess.file_exists(file):
                DirAccess.remove_absolute(ProjectSettings.globalize_path(file))

var heard: Array[String] = []
var checks := 0
var failures: Array[String] = []
var scene_tree: SceneTree

func _ready() -> void:
    scene_tree = get_tree()
    call_deferred("_run")

func _run() -> void:
    reparent(App)
    scene_tree.current_scene = null
    await scene_tree.process_frame
    _check(App.startup_error.is_empty(), "App 启动配置错误: " + App.startup_error)
    if not App.startup_error.is_empty():
        push_error(App.startup_error)
        scene_tree.quit(1)
        return
    var saves := TestSave.new(App.data_registry)
    App.save_service = saves
    App.sounds.triggered.connect(func(id: String): heard.append(id))
    App.reset_game()
    scene_tree.change_scene_to_file("res://scenes/Main.tscn")
    await scene_tree.process_frame
    await scene_tree.process_frame
    var main_scene: Node = scene_tree.current_scene
    _check(main_scene != null, "Main 场景没有加载")
    _check(_find_button(main_scene, "拆解台") == null, "新游戏不应提前显示拆解台")
    _check(main_scene.guidance_label.text == App.data_registry.label("prepare"), "出发引导缺失")
    if App.debug_available():
        await _press("开发调试")
        _check(App.in_debug() and not App.save_game().ok and not App.load_game().ok, "调试期间未隔离存档")
        await _press("增加资源")
        _check(App.game_state.inventory.scrap == 68, "调试增加资源失败")
        await _press("开放红沙节点")
        _check(App.game_state.unlocked_nodes.has("red_relay"), "调试开放失败")
        var previous = App.data_registry
        var bad = App.DataRegistryScript.new()
        bad.load_all()
        bad.tables.resources.erase("scrap")
        _check(not App._apply_preview_config(bad).ok and App.data_registry == previous, "坏配置污染调试进度")
        if previous.get_document("debug").allow_reload_config:
            await _press("重载配置")
            _check(App.data_registry != previous, "调试重载失败")
        else:
            _check(not App.debug_command("debug_reload").ok, "禁用重载仍可操作")
        await _press("前往旧货场")
        await _press("寻找替代零件")
        var profile = main_scene.cars_container.get_child(0).get_child(0)
        _check(profile.summary.condition < 1.0, "损伤外观状态未更新")
        await _press("修复列车")
        _check(App.train_service.get_car_summary(0).condition == 1.0, "调试修复失败")
        await _press("退出调试并恢复原进度")
        _check(not App.in_debug() and App.data_registry == previous and App.game_state.inventory.scrap == 18 and not App.game_state.unlocked_nodes.has("red_relay") and App.game_state.current_node_id == "ash_station", "退出调试未还原")
        previous.documents.debug.development_mode = false
        _check(not App.toggle_debug() and not App.debug_command("debug_add", "scrap").ok, "关闭开发模式仍可调试")
        previous.documents.debug.development_mode = true
    else:
        _check(_find_button(main_scene, "开发调试") == null, "不应显示调试入口")
    await _press("出战中  ·  任")
    await _press("休整中  ·  苏")
    _check(App.game_state.active_companions == ["engineer_mai", "medic_su"], "通过界面替换队友失败")
    await _press("前往旧货场")
    await _press("派麦抢修")
    _check(App.travel_service.get_current_node_id() == "old_yard", "处理断轨后没有抵达旧货场")
    await _press("进入旧货场")
    var level: Node = scene_tree.current_scene
    _check(level != null and level.scene_file_path == "res://scenes/Exploration.tscn", "探索场景没有完成切换")
    _check(level != null and level.get_script() != null, "探索场景脚本没有加载")
    _check(App.exploration_service.is_active(), "探索场景加载后探索状态没有激活")
    if App.exploration_service.is_active() and level != null:
        _check(level.scout_hint.is_empty(), "未带任不应获得侦察提示")
        var raider: Dictionary = level.enemies[0]
        await _shooting_checks(level, raider)
        level.player_position = Vector2(raider.position.x, raider.position.y)
        level._update_enemy_pressure(0.7)
        _check(raider.warning and level.under_attack and App.game_state.exploration.player_health == 100, "预警时提前伤害")
        level.player_position = Vector2(level.map_config.spawn.x, level.map_config.spawn.y)
        level._update_enemy_pressure(1.0)
        _check(not raider.warning and raider.attack_timer == 0.0, "离开范围未取消预警")
        var box: Dictionary = App.exploration_service.get_container("repair_locked")
        level.player_position = Vector2(box.position.x, box.position.y)
        level._update_interaction_hint()
        _check(level.interaction_label.text.contains("机械零件"), "未显示箱子收益")
        level._try_interact()
        level._update_interaction_hint()
        _check(level.objective_label.text.contains("西侧入口") and level.result_label.text.contains("铁路图纸"), "未提示入包与撤离")
        _check(App.game_state.exploration.objective_item_obtained, "维修棚互动失败")
        App.exploration_service.apply_player_damage(50)
        var exit: Dictionary = level.map_config.extraction
        level.player_position = Vector2(exit.x, exit.y)
        await _press("撤离")
    _check(scene_tree.current_scene != null and scene_tree.current_scene.scene_file_path == "res://scenes/Main.tscn", "探索场景无法返回火车界面")
    _check(App.game_state.player_health == 75, "苏的治疗没有写入")
    await _press("读取")
    await _press("领取 · 旧货场寻图")
    _check(App.game_state.inventory.credit == 420, "旧货场奖励错误")
    await _press("2  工坊车厢")
    await _press("拆解台")
    await _press("安装已选择模块")
    _check(App.train_service.get_car(1).installed_modules.has("disassembly_bench"), "未安装拆解台")
    var installed = scene_tree.current_scene.cars_container.get_child(1).get_child(0)
    _check(installed.summary.installed_modules.has("disassembly_bench") and scene_tree.current_scene.guidance_label.text == App.data_registry.label("open"), "改造外观或引导未更新")
    _check(_find_button(scene_tree.current_scene, "前往红沙") == null, "不应自动开放红沙")
    await _press("开放红沙中继站")
    await _press("保存")
    await _press("新游戏")
    await _press("读取")
    _check(App.game_state.inventory.credit == 380 and _find_button(scene_tree.current_scene, "领取 · 旧货场寻图") == null, "读档后重复领取")
    await _press("前往红沙中继站")
    _check(App.travel_service.get_current_node_id() == "red_relay", "没有抵达红沙")
    await _press("领取 · 红沙来讯")
    _check(App.game_state.inventory.electronic_part == 6 and _find_button(scene_tree.current_scene, "领取 · 红沙来讯") == null, "红沙奖励结算异常")
    await _press("保存")
    await _press("读取")
    _check(App.quest_service.claim_reward("quest_red_relay").get("already_claimed", false) and App.game_state.inventory.electronic_part == 6, "红沙奖励读档后重复发放")
    await _press("新游戏")
    await _press("前往旧货场")
    await _press("派麦抢修")
    await _press("进入旧货场")
    level = scene_tree.current_scene
    if level != null and App.exploration_service.is_active():
        _check(not level.scout_hint.is_empty(), "带任未触发侦察提示")
        App.exploration_service.search_container("repair_locked")
        App.exploration_service.apply_player_damage(int(App.game_state.exploration.player_health) - 1)
        var enemy: Dictionary = level.enemies[0]
        level.player_position = Vector2(enemy.position.x, enemy.position.y)
        level._update_enemy_pressure(float(App.data_registry.get_row("enemies", enemy.enemy_id).attack_interval_seconds))
        await scene_tree.process_frame
        await scene_tree.process_frame
    _check(scene_tree.current_scene != null and scene_tree.current_scene.scene_file_path == "res://scenes/Main.tscn" and App.game_state.get("last_exploration_result", {}).get("status") == "failed", "倒地没有返回火车")
    _check(App.game_state.inventory.railway_map == 1 and App.game_state.inventory.mechanical_part == 4, "倒地保留物品异常")
    for id in ["shot", "hit", "loot", "warning", "install", "claim"]:
        _check(heard.has(id) and App.sounds.players[id].stream.data.size() > 0, "音效未触发 " + id)
    var memory: Dictionary = App.game_state.duplicate(true)
    for path in [saves.path, saves.path + ".bak"]:
        var bad_save := FileAccess.open(path, FileAccess.WRITE)
        bad_save.store_string("bad")
        bad_save.close()
    await _press("读取")
    _check(App.game_state == memory and scene_tree.current_scene.status_label.text.contains("损坏"), "坏档覆盖当前进度或缺提示")
    App.save_exploration_result()
    _check(FileAccess.get_file_as_string(saves.path) == "bad" and App.save_notice.contains("手动"), "自动保存覆盖坏档")
    saves.cleanup()
    await scene_tree.create_timer(0.8).timeout
    if failures.is_empty():
        print("Headless scene validation passed: %d" % checks)
        scene_tree.quit(0)
        return
    for failure in failures:
        push_error(failure)
    print("Headless scene validation failed: %d" % failures.size())
    scene_tree.quit(1)

func _press(caption: String) -> void:
    var button := _find_button(scene_tree.current_scene, caption)
    var enabled := button != null and button.is_visible_in_tree() and not button.disabled
    _check(enabled, "按钮不可用 " + caption)
    if enabled:
        button.pressed.emit()
    await scene_tree.process_frame
    await scene_tree.process_frame

func _find_button(node: Node, text_part: String) -> Button:
    if node == null or node.is_queued_for_deletion():
        return null
    if node is Button and String((node as Button).text).contains(text_part):
        return node as Button
    for child in node.get_children():
        var found: Button = _find_button(child, text_part)
        if found != null:
            return found
    return null

func _check(condition: bool, message: String) -> void:
    checks += 1
    if not condition:
        failures.append(message)

func _left_click_event(point: Vector2, pressed: bool) -> void:
    var event := InputEventMouseButton.new()
    event.button_index = MOUSE_BUTTON_LEFT
    event.pressed = pressed
    event.position = point
    event.global_position = point
    scene_tree.root.push_input(event, true)

func _shooting_checks(level, raider: Dictionary) -> void:
    var ammo: int = App.inventory_service.get_amount("ammo")
    var health: int = raider.health
    var target := Vector2(raider.position.x, raider.position.y)
    var run: Dictionary = App.game_state.exploration
    # Press and release before a process frame. No direct calls to the firing method.
    _left_click_event(target, true)
    _check(level.flash_time > 0.0, "缺少枪口反馈")
    _left_click_event(target, false)
    await scene_tree.process_frame
    _check(App.inventory_service.get_amount("ammo") == ammo - 1, "左键点射未扣一发弹药")
    _check(raider.health == health and run.get("projectiles", []).size() == 1, "缺少飞行子弹，或开枪瞬间已扣血")
    if run.get("projectiles", []).is_empty():
        return
    var bullet: Dictionary = run.projectiles[0]
    var first: Vector2 = bullet.position
    var motion := InputEventMouseMotion.new()
    motion.position = level.player_position + Vector2.DOWN * 150
    scene_tree.root.push_input(motion, true)
    await scene_tree.process_frame
    _check(bullet.direction == Vector2.RIGHT and level.mouse_position.is_equal_approx(motion.position), "移动准星改变了在途弹道")
    _check(bullet.position.x > first.x and is_equal_approx(bullet.position.y, target.y), "子弹没有向鼠标飞行")
    for frame in 120:
        if run.projectiles.is_empty():
            break
        await scene_tree.process_frame
    _check(run.projectiles.is_empty() and raider.health == health - 12 and not level.impacts.is_empty(), "命中或弹道清理错误")
    var away: Vector2 = level.player_position + Vector2.DOWN * 150
    _left_click_event(away, true)
    for frame in 90:
        if run.projectiles.size() == 2:
            break
        await scene_tree.process_frame
    _check(run.projectiles.size() == 2 and App.inventory_service.get_amount("ammo") == ammo - 3, "按住左键未按射速连发")
    _left_click_event(away, false)
    for frame in 120:
        if run.projectiles.is_empty():
            break
        await scene_tree.process_frame
    _check(run.projectiles.is_empty() and raider.health == health - 12 and App.inventory_service.get_amount("ammo") == ammo - 3, "松开后继续开火或空射命中")
    var button: Vector2 = level.extraction_button.get_global_rect().get_center()
    _left_click_event(button, true)
    _left_click_event(button, false)
    _check(App.inventory_service.get_amount("ammo") == ammo - 3 and not level.trigger_held, "点击撤离消耗弹药")
