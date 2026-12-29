extends Node

# Route automatic exploration saves and the UI save/load buttons away from player files.
class TestSave extends "res://scripts/core/save_service.gd":
    var path := "user://m4_scene_%d" % OS.get_process_id()

    func save_state(state: Dictionary) -> Dictionary:
        return save_state_to_paths(state, path, path + ".tmp", path + ".bak")

    func load_state() -> Dictionary:
        return load_state_from_paths(path, path + ".bak")

    func cleanup() -> void:
        for file in [path, path + ".tmp", path + ".bak"]:
            if FileAccess.file_exists(file):
                DirAccess.remove_absolute(ProjectSettings.globalize_path(file))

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
    App.reset_game()
    scene_tree.change_scene_to_file("res://scenes/Main.tscn")
    await scene_tree.process_frame
    await scene_tree.process_frame
    var main_scene: Node = scene_tree.current_scene
    _check(main_scene != null, "Main 场景没有加载")
    _check(_find_button(main_scene, "拆解台") == null, "新游戏不应提前显示拆解台")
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
        var box: Dictionary = App.exploration_service.get_container("repair_locked")
        level.player_position = Vector2(box.position.x, box.position.y)
        level._try_interact()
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
    saves.cleanup()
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
