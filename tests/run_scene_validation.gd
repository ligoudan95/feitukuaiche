extends Node

# Route automatic exploration saves and the UI save/load buttons away from player files.
class TestSave extends "res://scripts/core/save_service.gd":
    var fail_write := false

    func save_state(state: Dictionary) -> Dictionary:
        if fail_write:
            return {"ok": false, "error": "测试写入失败"}
        return super.save_state(state)

    func cleanup() -> void:
        var folder := DirAccess.open("user://")
        for file in folder.get_files():
            if file == path.get_file() or file.begins_with(path.get_file() + "."):
                folder.remove(file)

var heard: Array[String] = []
var checks := 0
var failures: Array[String] = []
var scene_tree: SceneTree

func _ready() -> void:
    process_mode = Node.PROCESS_MODE_ALWAYS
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
    var saves := TestSave.new(App.data_registry, "user://m6_scene_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
    App.save_service = saves
    App.controls = App.ControlSettings.new(App.data_registry.get_document("input_actions"), saves.path + ".settings")
    App.apply_controls()
    App.sounds.triggered.connect(func(id: String): heard.append(id))
    scene_tree.change_scene_to_file("res://scenes/Title.tscn")
    await scene_tree.process_frame
    await scene_tree.process_frame
    await _settings_checks(saves)
    await _title_checks(saves)
    # Play the full route from the original M5 starting state.
    var initial := FileAccess.open(saves.path, FileAccess.WRITE)
    initial.store_string(FileAccess.get_file_as_string("res://tests/fixtures/m5/new.json"))
    initial.close()
    scene_tree.reload_current_scene()
    await scene_tree.process_frame
    await scene_tree.process_frame
    await _press("继续游戏")
    var main_scene: Node = scene_tree.current_scene
    _check(main_scene != null, "Main 场景没有加载")
    _check(scene_tree.root.gui_get_focus_owner() != null, "列车页缺少初始操作焦点")
    _check(_find_button(main_scene, "拆解台") == null, "新游戏不应提前显示拆解台")
    _check(main_scene.guidance_label.text == App.data_registry.label("prepare"), "出发引导缺失")
    await _train_checks(main_scene, saves)
    await _economy_ui_checks(main_scene, saves)
    if App.debug_available():
        await _press("调试面板")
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
        await _press("铁路图")
        await _press("前往旧货场")
        await _press("跳过对白")
        await _press("确认发车")
        await _wait_for_arrival()
        await _press("寻找替代零件")
        _check(main_scene.profile.cars[0].condition < 1.0, "损伤外观状态未更新")
        await _press("调试面板")
        await _press("修复列车")
        _check(App.train_service.get_car_summary(0).condition == 1.0, "调试修复失败")
        await _press("退出调试并恢复原进度")
        _check(not App.in_debug() and App.data_registry == previous and App.game_state.inventory.scrap == 18 and not App.game_state.unlocked_nodes.has("red_relay") and App.game_state.current_node_id == "ash_station", "退出调试未还原")
        previous.documents.debug.development_mode = false
        _check(not App.toggle_debug() and not App.debug_command("debug_add", "scrap").ok, "关闭开发模式仍可调试")
        previous.documents.debug.development_mode = true
    else:
        _check(_find_button(main_scene, "开发调试") == null, "不应显示调试入口")
    await _press("队伍")
    await _press("出战中  ·  任")
    await _press("休整中  ·  苏")
    _check(App.game_state.active_companions == ["engineer_mai", "medic_su"], "通过界面替换队友失败")
    await _press("铁路图")
    await _departure_checks(scene_tree.current_scene, saves)
    _check(scene_tree.current_scene.profile.blocked and _find_button(scene_tree.current_scene, "工坊车厢").disabled, "断轨期间仍可改造")
    await _press("暂停")
    await _press("返回标题")
    await _press("继续游戏")
    _check(App.game_state.train.fuel_amount == 24 and not App.game_state.pending_travel.is_empty(), "断轨自动存档续玩异常")
    await _press("派麦抢修")
    _check(App.travel_service.get_current_node_id() == "old_yard", "处理断轨后没有抵达旧货场")
    await _pause_checks(saves)
    await _press("进入旧货场")
    await _press("确认下车")
    var level: Node = scene_tree.current_scene
    _check(level != null and level.scene_file_path == "res://scenes/Exploration.tscn", "探索场景没有完成切换")
    _check(level != null and level.get_script() != null, "探索场景脚本没有加载")
    _check(App.exploration_service.is_active(), "探索场景加载后探索状态没有激活")
    if App.exploration_service.is_active() and level != null:
        _check(level.scout_hint.is_empty(), "未带任不应获得侦察提示")
        var raider: Dictionary = App.exploration_service.battle.run.enemies[0]
        await _shooting_checks(level, raider)
        for i in 40:
            if raider.warning:
                break
            level._physics_process(1.0/60)
        _check(raider.warning and level.under_attack and App.game_state.exploration.player_health == 120, "预警时提前伤害")
        level.player_position = Vector2(level.map_config.spawn.x, level.map_config.spawn.y)
        level._physics_process(1.0/60)
        _check(not raider.warning and raider.mode == "return", "离开范围未取消预警")
        var box: Dictionary = App.exploration_service.get_container("repair_locked")
        level.player_position = Vector2(box.position.x, box.position.y)
        level._update_interaction_hint()
        _check(level.interaction_label.text.contains("机械零件"), "未显示箱子收益")
        level._try_interact()
        _check(not App.game_state.exploration.objective_item_obtained, "锁箱跳过读条")
        for i in 60:
            level._physics_process(1.0/60)
        level._update_interaction_hint()
        _check(level.objective_label.text.contains("西侧入口") and level.result_label.text.contains("铁路图纸"), "未提示入包与撤离")
        _check(App.game_state.exploration.objective_item_obtained, "维修棚互动失败")
        _key(KEY_Q)
        _key(KEY_Q,false)
        App.exploration_service.battle.lead.health = 50
        App.game_state.exploration.player_health = 50
        var exit: Dictionary = level.map_config.extraction
        level.player_position = Vector2(exit.x, exit.y)
        await _return_checks(level, saves)
    _check(scene_tree.current_scene != null and scene_tree.current_scene.scene_file_path == "res://scenes/Main.tscn", "探索场景无法返回火车界面")
    _check(App.game_state.crew.lead_lan.health == 75, "苏的治疗没有写入")
    await _summary_checks(saves)
    _check(App.game_state.inventory.credit == 420, "旧货场奖励错误")
    await _press("查看工坊")
    await _press("拆解台")
    var quote_scene = scene_tree.current_scene
    var before_install: Dictionary = App.game_state.duplicate(true)
    await _press("取消预览")
    _check(quote_scene.profile.focused == 1 and before_install == App.game_state, "取消安装扣料或丢失焦点")
    await _press("拆解台")
    var confirm := _find_button(quote_scene, "确认安装")
    _check(confirm != null and not confirm.disabled and confirm.is_visible_in_tree(), "安装确认不可用")
    confirm.pressed.emit()
    confirm.pressed.emit()
    await scene_tree.process_frame
    await scene_tree.process_frame
    _check(App.game_state.inventory.credit == 380 and App.game_state.inventory.scrap == 13 and App.game_state.inventory.mechanical_part == 5, "重复确认扣料或装台资源错误")
    _check(quote_scene.conversation.visible and quote_scene.conversation.view.speaker == "lin_lan", "首次装台未触发林岚对白")
    await _press("读完")
    _check(not App.dialogue.entries().bench_installed.skipped and App.game_state.inventory.credit == 380, "对白完成触发了额外扣款")
    await _click_train(quote_scene.profile, quote_scene.profile.slot_rect(0).get_center())
    _check(quote_scene.preview.removing and quote_scene.preview.module_id == "disassembly_bench", "安装后挂点未切换为拆除预览")
    await _press("取消预览")
    _check(App.train_service.get_car(1).installed_modules.has("disassembly_bench"), "未安装拆解台")
    var installed = scene_tree.current_scene.profile.cars[1]
    _check(installed.installed_modules.has("disassembly_bench") and App.quest_service.next_step() == "commission", "改造外观或引导未更新")
    await _commission_ui()
    await _press("前往铁路图开放红沙")
    _check(_find_button(scene_tree.current_scene, "前往红沙") == null, "不应自动开放红沙")
    await _press("开放红沙中继站")
    await _press("保存")
    await _press("暂停")
    await _press("返回标题")
    await _press("新游戏")
    await _press("取消")
    await _press("继续游戏")
    await _press("读取")
    _check(App.game_state.inventory.credit == 380 and _find_button(scene_tree.current_scene, "领取 · 旧货场寻图") == null, "读档后重复领取")
    await _press("前往红沙中继站")
    _check(App.game_state.current_node_id == "old_yard" and App.game_state.train.fuel_amount == 24, "红沙预览提前扣油")
    await _press("确认发车")
    await _wait_for_arrival()
    _check(App.travel_service.get_current_node_id() == "red_relay", "没有抵达红沙")
    await _press("前往任务领奖")
    _check(scene_tree.current_scene.page == "reward" and App.game_state.inventory.electronic_part == 0, "查看红沙奖励提前入账")
    saves.fail_write = true
    await _press("领取 · 红沙来讯")
    _check(App.unsaved and saves.load_state().state.inventory.electronic_part == 0, "领奖保存失败未保留原档")
    saves.fail_write = false
    await _press("保存")
    _check(not App.unsaved and saves.load_state().state.inventory.electronic_part == 6, "红沙奖励重试未保存")
    _check(App.game_state.inventory.electronic_part == 6 and _find_button(scene_tree.current_scene, "领取 · 红沙来讯") == null, "红沙奖励结算异常")
    _check(scene_tree.current_scene.page == "outlook" and scene_tree.current_scene.outlook.visible, "领奖未显示红沙预告")
    await _escape()
    await _press("回看红沙预告")
    _check(scene_tree.current_scene.page == "outlook" and App.game_state.inventory.electronic_part == 6, "重看预告重复领奖")
    await _press("保存")
    await _press("读取")
    _check(App.quest_service.claim_reward("quest_red_relay").get("already_claimed", false) and App.game_state.inventory.electronic_part == 6, "红沙奖励读档后重复发放")
    await _press("暂停")
    await _press("返回标题")
    await _press("新游戏")
    await _press("确认覆盖并开始")
    await _press("前往旧货场")
    await _press("读完")
    await _press("确认发车")
    _check(saves.load_state().state.pending_travel.fuel_cost == 6, "演出前未保存行程")
    await _press("暂停")
    await _press("返回标题")
    await _press("继续游戏")
    _check(scene_tree.current_scene.page == "event" and App.game_state.train.fuel_amount == 24, "途中退出后重放发车")
    await _press("派麦抢修")
    await _press("进入旧货场")
    await _press("确认下车")
    level = scene_tree.current_scene
    if level != null and App.exploration_service.is_active():
        _check(not level.scout_hint.is_empty(), "带任未触发侦察提示")
        level.player_position = Vector2(760,360)
        level._try_interact()
        for i in 60:
            level._physics_process(1.0/60)
        for helper in App.exploration_service.squad.team.slice(1):
            helper.defeated=true
            helper.health=0
        App.exploration_service.battle.lead.health = 1
        App.game_state.exploration.player_health = 1
        var enemy: Dictionary = App.exploration_service.battle.run.enemies[0]
        enemy.position = Vector2(378,130)
        level.player_position = Vector2(200,130)
        for i in 140:
            if not App.exploration_service.is_active():
                break
            App.exploration_service.battle.presented()
            level._physics_process(1.0/60)
        await scene_tree.process_frame
        await scene_tree.process_frame
    _check(scene_tree.current_scene != null and scene_tree.current_scene.scene_file_path == "res://scenes/Main.tscn" and App.game_state.get("last_exploration_result", {}).get("status") == "failed", "倒地没有返回火车")
    _check(App.game_state.inventory.railway_map == 1 and App.game_state.inventory.mechanical_part == 8, "倒地保留物品异常")
    _check(scene_tree.current_scene.page == "summary" and App.game_state.crew.lead_lan.injury=="heavy", "全倒后未重伤")
    await _press("返回列车")
    await _press("进入旧货场")
    _check(scene_tree.current_scene.page == "prepare" and scene_tree.current_scene.prepared.has_objective and not scene_tree.current_scene.prepared.ok,"重伤仍可直接出发")
    await _press("取消下车")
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

func _key(code: Key, pressed := true, echo := false) -> void:
    var event := InputEventKey.new()
    event.physical_keycode = code
    event.pressed = pressed
    event.echo = echo
    scene_tree.root.push_input(event, true)

func _escape() -> void:
    _key(KEY_ESCAPE)
    _key(KEY_ESCAPE, false)
    await scene_tree.process_frame

func _pad(button: JoyButton, down: bool) -> void:
    var event := InputEventJoypadButton.new()
    event.button_index = button
    event.pressed = down
    scene_tree.root.push_input(event, true)

func _axis(axis: JoyAxis, strength: float) -> void:
    var event := InputEventJoypadMotion.new()
    event.axis = axis
    event.axis_value = strength
    scene_tree.root.push_input(event, true)

func _settings_checks(saves: TestSave) -> void:
    _pad(JOY_BUTTON_DPAD_DOWN, true)
    _pad(JOY_BUTTON_DPAD_DOWN, false)
    await scene_tree.process_frame
    _check(scene_tree.root.gui_get_focus_owner() == _find_button(scene_tree.current_scene, "设置"), "手柄十字键无法定位设置")
    _pad(JOY_BUTTON_A, true)
    await scene_tree.process_frame
    _pad(JOY_BUTTON_A, false)
    await scene_tree.process_frame
    await scene_tree.process_frame
    var title = scene_tree.current_scene
    var panel = title.preferences
    _check(panel != null, "手柄 A 未能打开设置")
    if panel == null:
        await _press("设置")
        panel = title.preferences
    _check(panel.get_global_rect().end.y <= title.get_viewport().get_visible_rect().end.y, "设置页越界")
    panel.buttons.interact_0.pressed.emit()
    _key(KEY_R)
    _key(KEY_R, false)
    _check(panel.conflict == "R", "互动与撤离冲突未提示")
    await _press("取消交换")
    _check(panel.draft.bindings.interact[0] == "F", "取消交换改变了互动键")
    panel.buttons.interact_0.pressed.emit()
    _key(KEY_R)
    _key(KEY_R, false)
    await _press("交换按键")
    _check(panel.draft.bindings.extract[0] == "F" and panel.draft.bindings.interact[0] == "R", "未双向交换")
    await _press("取消更改")
    _check(App.controls.values.bindings.interact[0] == "F" and not FileAccess.file_exists(App.controls.path), "取消设置仍应用或写盘")
    await _press("设置")
    panel = title.preferences
    panel.buttons.interact_0.pressed.emit()
    _key(KEY_G)
    _key(KEY_G, false)
    panel.buttons.interact_1.pressed.emit()
    _pad(JOY_BUTTON_X, true)
    _pad(JOY_BUTTON_X, false)
    await _press("交换按键")
    panel.fields.find_child("master", true, false).value = 0
    await _press("应用并保存")
    var restored := App.ControlSettings.new(App.controls.config, App.controls.path)
    restored.load_local()
    _check(restored.values.bindings.interact == ["G", "JOY_BUTTON_X"] and restored.values.master == 0, "本地设置未持久化")
    _check(App.hint("enter").contains("X") and App.sounds.players.shot.volume_db < -80, "手柄提示或静音未应用")
    _key(KEY_G)
    _key(KEY_G, false)
    _check(App.hint("enter").contains("G") and not FileAccess.file_exists(saves.path), "切回键盘后提示错误或污染游戏存档")
    _check(App.ControlSettings.binding_event("G").is_action("interact") and not App.ControlSettings.binding_event("F").is_action("interact"), "InputMap 未替换旧键")
    await _press("设置")
    await _press("恢复默认")
    await _press("应用并保存")
    _check(App.controls.values == App.controls.defaults(), "恢复默认未生效")
    await _display_checks(title)

func _display_checks(title) -> void:
    var disk := FileAccess.get_file_as_string(App.controls.path)
    await _press("设置")
    var panel = title.preferences
    panel.mode_button.select(1)
    panel.mode_button.item_selected.emit(1)
    panel.fields.find_child("ui_scale", true, false).value = 130
    await _press("应用并保存")
    _check(App.display.current_mode == "borderless" and App.display.remaining > 0 and App.display.remaining <= 15, "无边框预览或倒计时失败")
    _check(is_equal_approx(scene_tree.root.content_scale_factor, 1.3) and FileAccess.get_file_as_string(App.controls.path) == disk, "预览未应用或提前写盘")
    App.display.deadline_ms = Time.get_ticks_msec()
    await scene_tree.process_frame
    await scene_tree.process_frame
    _check(App.display.current_mode == "windowed" and App.display.remaining == 0 and is_equal_approx(scene_tree.root.content_scale_factor, 1.0), "超时未恢复窗口和缩放")
    panel.mode_button.item_selected.emit(2)
    await _press("应用并保存")
    await _escape()
    _check(App.display.current_mode == "windowed" and FileAccess.get_file_as_string(App.controls.path) == disk, "取消全屏仍改动设置")
    panel.fields.find_child("ui_scale", true, false).value = 130
    await _press("应用并保存")
    await _press("保留显示并保存")
    _check(App.controls.values.ui_scale == 130 and App.display.remaining == 0, "显示确认未生效")
    await _press("设置")
    panel = title.preferences
    _check(panel.get_global_rect().end.y <= title.get_viewport().get_visible_rect().end.y, "130% 设置越界")
    await _press("恢复默认")
    await _press("应用并保存")
    await _press("保留显示并保存")

func _title_checks(saves: TestSave) -> void:
    _check(App.game_state.is_empty() and _find_button(scene_tree.current_scene, "继续游戏").disabled, "空档自动进入或继续可用")
    saves.fail_write = true
    await _press("新游戏")
    _check(App.game_state.is_empty() and not FileAccess.file_exists(saves.path), "建档失败仍然进入游戏")
    saves.fail_write = false
    var new_game := _find_button(scene_tree.current_scene, "新游戏")
    var point := new_game.get_global_rect().get_center()
    _left_click_event(point, true)
    _left_click_event(point, false)
    await scene_tree.process_frame
    await scene_tree.process_frame
    _check(App.game_state.current_node_id == "ash_station" and saves.load_state().ok, "无档新游戏未保存")
    _check(not App.enter_exploration("old_yard").ok and not FileAccess.file_exists(saves.backup), "无效下车请求轮换了存档备份")
    var focus := _find_button(scene_tree.current_scene, "保存")
    focus.grab_focus()
    var start := InputEventJoypadButton.new()
    start.button_index = JOY_BUTTON_START
    start.pressed = true
    scene_tree.root.push_input(start, true)
    start.pressed = false
    scene_tree.root.push_input(start, true)
    _check(scene_tree.paused, "手柄 Start 未暂停")
    await _escape()
    _check(not scene_tree.paused and focus.has_focus(), "暂停后未恢复原焦点")
    await _escape()
    await _press("返回标题")
    for fixture in ["new", "departure", "yard", "relay"]:
        var json := FileAccess.get_file_as_string("res://tests/fixtures/m5/" + fixture + ".json")
        var file := FileAccess.open(saves.path, FileAccess.WRITE)
        file.store_string(json)
        file.close()
        scene_tree.reload_current_scene()
        await scene_tree.process_frame
        await scene_tree.process_frame
        await _press("新游戏")
        await _escape()
        _check(App.game_state.is_empty() and FileAccess.get_file_as_string(saves.path) == json, "取消覆盖修改旧档 " + fixture)
        await _press("继续游戏")
        var old:Dictionary=JSON.parse_string(json).state
        _check(App.game_state.inventory==old.inventory and App.game_state.active_companions==old.active_companions and App.game_state.train.fuel_amount==old.train.fuel_amount and App.game_state.train.cars[0].car_type_id==old.train.cars[0].car_type_id and App.game_state.quests==old.quests and App.game_state.content_version==3 and App.game_state.gear.size()==4, "M5 读档状态差异 " + fixture)
        match fixture:
            "new":
                _check(_find_button(scene_tree.current_scene, "前往旧货场") != null, "初始档缺少旧货场")
            "departure":
                _check(App.game_state.train.fuel_amount == 25 and _find_button(scene_tree.current_scene, "派麦抢修") != null, "未恢复断轨选项")
                await _limited_trip_checks(scene_tree.current_scene, saves)
            "yard":
                _check(App.game_state.inventory.credit == 380 and _find_button(scene_tree.current_scene, "前往红沙") != null, "装台档无法前往红沙")
                await _refit_checks(scene_tree.current_scene, saves)
            "relay":
                _check(App.game_state.inventory.electronic_part == 6 and App.quest_service.next_step() == "finish", "红沙进度未保留")
                await _press("任务")
                await _press("回看上次结算")
                _check(scene_tree.current_scene.page == "summary" and FileAccess.get_file_as_string(saves.path) == json, "旧版结算回看改写存档")
                await _press("返回日志")
                await _escape()
        await _escape()
        await _press("返回标题")
    # The refit round trip created a valid backup. Start the no-recovery case clean.
    saves.cleanup()
    var broken := FileAccess.open(saves.path, FileAccess.WRITE)
    broken.store_string("broken")
    broken.close()
    scene_tree.reload_current_scene()
    await scene_tree.process_frame
    await scene_tree.process_frame
    _check(_find_button(scene_tree.current_scene, "继续游戏").disabled, "损坏存档可继续")
    await _press("新游戏")
    await _press("取消")
    _check(FileAccess.get_file_as_string(saves.path) == "broken", "取消覆盖仍改写坏档")
    var backup := FileAccess.open(saves.backup, FileAccess.WRITE)
    backup.store_string(FileAccess.get_file_as_string("res://tests/fixtures/m5/departure.json"))
    backup.close()
    var temp := FileAccess.open(saves.temporary, FileAccess.WRITE)
    temp.store_string(FileAccess.get_file_as_string("res://tests/fixtures/m5/yard.json"))
    temp.close()
    scene_tree.reload_current_scene()
    await scene_tree.process_frame
    await scene_tree.process_frame
    await _press("从临时文件恢复")
    _check(App.game_state.current_node_id == "old_yard" and App.unsaved, "临时文件未优先恢复")
    await _escape()
    await _press("返回标题")
    await _press("确认返回标题")
    _check(FileAccess.get_file_as_string(saves.path) == "broken" and FileAccess.file_exists(saves.temporary), "未确认保存就改写异常档")
    DirAccess.remove_absolute(ProjectSettings.globalize_path(saves.temporary))
    scene_tree.reload_current_scene()
    await scene_tree.process_frame
    await scene_tree.process_frame
    await _press("从备份恢复")
    await _press("派麦抢修")
    _check(FileAccess.get_file_as_string(saves.path) == "broken" and App.unsaved, "恢复后自动覆盖原件")
    await _press("读取")
    _check(App.game_state.current_node_id == "old_yard" and App.unsaved, "读取丢失尚未保存的进度")
    await _press("进入旧货场")
    await _press("确认下车")
    _check(not App.exploration_service.is_active(), "无整备档仍进入战斗")
    await _press("取消下车")
    await _press("保存")
    _check(not App.unsaved and saves.load_state().state.current_node_id == "old_yard", "手动保存没有解除异常保护")
    var originals := DirAccess.open("user://").get_files()
    var retained := false
    for item in originals:
        if item.begins_with(saves.path.get_file() + ".invalid-"):
            retained = FileAccess.get_file_as_string("user://" + item) == "broken"
    _check(retained, "手动修复未保留原始坏档")
    await _escape()
    await _press("返回标题")
    saves.fail_write = true
    await _press("新游戏")
    await _press("确认覆盖并开始")
    _check(App.game_state.is_empty() and saves.load_state().state.current_node_id == "old_yard", "覆盖失败丢失旧进度")
    saves.fail_write = false

func _limited_trip_checks(main, saves: TestSave) -> void:
    var limited: Dictionary = App.game_state.duplicate(true)
    limited.active_companions = ["scout_ren"]
    limited.pending_travel.party=limited.active_companions.duplicate()
    limited.inventory.mechanical_part = 0
    limited.train.fuel_amount = 2
    _check(saves.save_state(limited).ok, "断轨缺口样本保存失败")
    await _press("读取")
    _check(main.page == "event" and main.rail_map.visible, "旧档未直达事件")
    var reasons := {"派麦抢修": "需要麦出战", "直接支付材料": "缺机械零件", "绕路前进": "缺燃料 ×1"}
    for name_part in reasons:
        var option := _find_button(main, name_part)
        _check(option.disabled and option.text.contains(reasons[name_part]), "未显示断轨缺口 " + name_part)
    var alternative := _find_button(main, "寻找替代零件")
    var point := alternative.get_global_rect().get_center()
    _left_click_event(point, true)
    _left_click_event(point, false)
    alternative.pressed.emit()
    await scene_tree.process_frame
    await scene_tree.process_frame
    var stored: Dictionary = saves.load_state().state
    _check(main.profile.visible and not App.exploration_service.is_active() and main.page == "train", "处理后未停靠或自动下车")
    _check(stored.train.fuel_amount == 2 and stored.travel_history.size() == 1 and stored.travel_history[0].option_id == "search_parts", "断轨续玩重复扣费或记录错误")
    _check(is_equal_approx(stored.train.cars[0].condition, 0.95) and stored.pending_travel.is_empty(), "重复请求导致重复损伤")
    await _press("进入旧货场")
    _check(_find_button(main, "确认下车").disabled and main.prepared.error.contains("补齐"), "旧档单同行需先补齐")
    await _press("调整出战队伍")
    await _press("休整中  ·  麦")
    await _press("返回下车准备")
    _check(not _find_button(main, "确认下车").disabled and main.prepared.members.has("engineer_mai"), "换队后整备页未更新")
    await _press("取消下车")

func _wait_for_arrival() -> void:
    for frame in 180:
        if not scene_tree.current_scene.moving:
            break
        await scene_tree.process_frame
    await scene_tree.process_frame
    await scene_tree.process_frame
    _check(not scene_tree.current_scene.moving, "行车过渡超时")

func _departure_checks(main, saves: TestSave) -> void:
    var before: Dictionary = App.game_state.duplicate(true)
    var file := FileAccess.get_file_as_string(saves.path)
    _check(main.rail_map.visible and not main.profile.visible, "铁路图未单独显示")
    var original := scene_tree.root.size
    for viewport in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1080)]:
        scene_tree.root.size = viewport
        for percent in [90, 100, 130]:
            scene_tree.root.content_scale_factor = percent / 100.0
            for frame in 4:
                await scene_tree.process_frame
            for stop in main.rail_map.stops.values():
                _check(main.rail_map.get_global_rect().encloses(stop.get_global_rect()), "站点超出铁路图 " + str(viewport))
    scene_tree.root.content_scale_factor = 1.0
    scene_tree.root.size = original
    for frame in 4:
        await scene_tree.process_frame
    for stop in ["red_relay", "old_yard"]:
        var target: Vector2 = main.rail_map.stops[stop].get_global_rect().get_center()
        _left_click_event(target, true)
        _left_click_event(target, false)
        await scene_tree.process_frame
        await scene_tree.process_frame
        _check(main.destination == stop and _find_button(main, "确认发车") == null, "选站未生效或绕过预览")
        if stop == "red_relay":
            _check(_find_button(main, "前往红沙") == null, "跨站发车")
    await _press("前往旧货场")
    _check(main.conversation.visible and main.conversation.view.radio and main.conversation.view.speaker == "scout_ren", "未同行的任没有通过无线电提示")
    await _escape()
    _check(not main.conversation.visible and not scene_tree.paused and App.dialogue.entries().yard_route.skipped, "跳过选线对白穿透界面")
    _check(before.inventory == App.game_state.inventory and before.train == App.game_state.train and before.travel_counter == App.game_state.travel_counter, "选线对白改变业务进度")
    before = App.game_state.duplicate(true)
    file = FileAccess.get_file_as_string(saves.path)
    _check(main.route_quote.fuel_cost == 6 and main.route_quote.options.size() == 4, "发车报价或事件选项缺失")
    await _escape()
    _check(main.page == "route" and main.destination == "old_yard" and main.route_quote.is_empty(), "取消发车丢失选线")
    _check(before == App.game_state and FileAccess.get_file_as_string(saves.path) == file, "取消发车消耗或改档")
    await _press("前往旧货场")
    _check(not main.conversation.visible, "再次选线重复播放任的提示")
    var confirm := _find_button(main, "确认发车")
    saves.fail_write = true
    confirm.pressed.emit()
    confirm.pressed.emit()
    await scene_tree.process_frame
    await scene_tree.process_frame
    _check(main.moving and main.profile.visible and main.profile.track_motion > 0 and main.load_button.disabled, "发车过渡未锁定操作")
    var nose: float = main.profile.cab_rect().end.x
    var tail: float = main.profile.car_rect(1).position.x
    var scenery: float = main.profile.track_motion
    for frame in 6:
        await scene_tree.process_frame
    _check(main.profile.cab_rect().end.x > nose and main.profile.car_rect(1).position.x > tail, "列车应整列向右行驶")
    _check(main.profile.track_motion > scenery and main.profile.cab_rect().end.x <= main.profile.size.x, "行驶背景偏移或车头边界异常")
    await _escape()
    var offset: float = main.profile.track_motion
    await scene_tree.process_frame
    await scene_tree.process_frame
    _check(scene_tree.paused and is_equal_approx(offset, main.profile.track_motion), "暂停后列车继续移动")
    await _escape()
    await _wait_for_arrival()
    _check(main.page == "event" and main.rail_map.cards.get_child_count() == 4, "断轨四项未同时显示")
    _check(App.game_state.travel_counter == 1 and App.game_state.train.fuel_amount == 24, "重复发车扣油")
    _check(App.unsaved and main.status_label.text.contains("手动重试") and FileAccess.get_file_as_string(saves.path) == file, "写盘失败未保留内存和原档")
    saves.fail_write = false
    await _press("保存")
    _check(saves.load_state().state.pending_travel.fuel_cost == 6, "发车后未保存已付油耗")
    _check(_find_button(main, "绕路前进").text.contains("额外燃料 −3"), "绕路油耗不符")
    for option in main.rail_map.cards.get_children():
        _check(main.rail_map.get_global_rect().encloses(option.get_global_rect()), "断轨选项越界")

func _refit_checks(main, saves: TestSave) -> void:
    await _press("2  工坊车厢")
    await _click_train(main.profile, main.profile.slot_rect(0).get_center())
    var remove := _find_button(main, "确认拆除")
    _check(main.preview.amounts.credit.after == 400 and main.preview.amounts.scrap.after == 15, "拆解台返还预览错误")
    remove.pressed.emit()
    remove.pressed.emit()
    await scene_tree.process_frame
    await scene_tree.process_frame
    _check(App.game_state.inventory.credit == 400 and App.game_state.inventory.scrap == 15 and App.game_state.inventory.mechanical_part == 6, "重复拆除返还异常")
    # JSON numbers round-trip as floats. Compare both states in the on-disk format.
    _check(main.profile.cars[1].installed_modules.is_empty() and saves.load_state().state == JSON.parse_string(JSON.stringify(App.game_state)), "拆除后剖面或存档未更新")
    await _press("铁路图")
    _check(_find_button(main, "前往红沙").disabled, "拆除后仍可前往红沙")
    await _escape()
    await _press("拆解台")
    var install := _find_button(main, "确认安装").get_global_rect().get_center()
    _left_click_event(install, true)
    _left_click_event(install, false)
    await scene_tree.process_frame
    await scene_tree.process_frame
    _check(App.game_state.inventory.credit == 360 and main.profile.cars[1].installed_modules == ["disassembly_bench"], "重装失败或报价不符")
    if main.conversation.visible:
        await _press("读完")
    _check(saves.load_state().state == JSON.parse_string(JSON.stringify(App.game_state)) and App.game_state.inventory.mechanical_part == 3, "重装存档或耗材不符")
    await _press("读取")
    _check(main.profile.focused == -1 and main.preview.is_empty() and not _find_button(main, "前往红沙").disabled, "重装后读档未恢复路线")

func _click_train(profile: Control, point: Vector2) -> void:
    var target := profile.global_position + point
    _left_click_event(target, true)
    _left_click_event(target, false)
    await scene_tree.process_frame
    await scene_tree.process_frame

func _drag_train(profile: Control, start: Vector2, delta: Vector2) -> void:
    var target := profile.global_position + start
    _left_click_event(target, true)
    var motion := InputEventMouseMotion.new()
    motion.position = target + delta
    motion.relative = delta
    motion.button_mask = MOUSE_BUTTON_MASK_LEFT
    scene_tree.root.push_input(motion, true)
    _left_click_event(motion.position, false)
    await scene_tree.process_frame

func _train_checks(main, saves: TestSave) -> void:
    var profile = main.profile
    await _press("2  工坊车厢")
    _check(main.conversation.visible and main.conversation.view.speaker == "engineer_mai", "首次查看工坊缺少麦的对白")
    await _press("跳过对白")
    _check(App.dialogue.entries().workshop_visit.skipped and saves.load_state().state.dialogue_log.entries.workshop_visit.skipped, "跳过工坊对白没有保存")
    await _press("读取")
    await _press("2  工坊车厢")
    _check(not main.conversation.visible, "读档后重播已跳过对白")
    await _escape()
    await _press("任务")
    await _press("查看通讯记录")
    var journal_disk := FileAccess.get_file_as_string(saves.path)
    await _press("麦（已跳过）")
    _check(main.conversation.visible and main.conversation.view.replay, "日志未回看跳过的对白")
    await _press("返回记录")
    _check(FileAccess.get_file_as_string(saves.path) == journal_disk, "日志回看重复写档")
    await _press("返回任务日志")
    await _escape()
    var before: Dictionary = App.game_state.duplicate(true)
    var disk := FileAccess.get_file_as_string(saves.path)
    var window := scene_tree.root
    var original := window.size
    for sample in [[1280,720,90], [1280,720,130], [1920,1080,90], [1920,1080,130], [2560,1080,90], [2560,1080,130]]:
        var viewport := Vector2i(sample[0], sample[1])
        window.size = viewport
        window.content_scale_factor = sample[2] / 100.0
        for frame in 4:
            await scene_tree.process_frame
        var rect := Rect2(Vector2.ZERO, profile.size)
        print("Train layout ", window.size, " scale ", sample[2], " stage ", profile.size, " pan ", profile.max_scroll())
        _check(main.side_scroll.get_global_rect().end.x <= main.size.x and main.navigation.get_global_rect().end.y <= main.size.y, "面板越界 " + str(viewport))
        _check(profile.max_scroll() > 0 and rect.has_point(profile.car_rect(1).get_center()), "工坊或横向拖动不可用")
        _check(rect.encloses(profile.cab_rect()) and profile.car_rect(1).end.x < profile.car_rect(0).position.x and profile.car_rect(0).end.x < profile.cab_rect().position.x, "列车应从左至右排列工坊、货运、车头")
        _check(main.car_buttons.get_child(0).text.begins_with("2  工坊") and main.car_buttons.get_child(1).text.begins_with("1  货运") and main.car_buttons.get_child(2).text == "空车位  +" and main.car_buttons.get_child(3).text == "车头", "导航与列车顺序不一致")
        await _click_train(profile, profile.cab_rect().get_center())
        _check(main.page == "cab", "右侧车头点击未进入驾驶室")
        await _escape()
        await _drag_train(profile, profile.car_rect(1).get_center(), Vector2.RIGHT * profile.size.x * 0.5)
        _check(profile.focused == -1 and is_equal_approx(profile.scroll, profile.max_scroll()), "向右拖动误选或越界")
        var offset: float = profile.scroll
        await _click_train(profile, profile.car_rect(1).get_center())
        _check(profile.focused == 1 and main.page == "car" and rect.encloses(profile.car_rect(1)), "点击工坊未正确聚焦")
        for slot in profile.cars[1].install_slots:
            _check(rect.encloses(profile.slot_rect(slot)), "安装挂点不在视口内")
        await _click_train(profile, profile.slot_rect(0).get_center())
        _check(main.side.get_node("Install_disassembly_bench").has_focus(), "空位没有聚焦可选设备")
        await _press("拆解台")
        _check(main.preview.locked and profile.selected_slot == 0 and _find_button(main, "确认安装") == null, "锁定设备可提交或挂点未高亮")
        _check(main.actions.get_global_rect().end.x <= main.size.x and main.actions.get_global_rect().end.y <= main.size.y, "操作按钮越界")
        await _escape()
        await scene_tree.process_frame
        _check(not scene_tree.paused and main.preview.is_empty() and main.side.get_node("Install_disassembly_bench").has_focus(), "取消预览未还原焦点")
        main.side_scroll.scroll_vertical = 40
        var previous_scroll: int = main.side_scroll.scroll_vertical
        await _press("仓库")
        await _escape()
        await scene_tree.process_frame
        await scene_tree.process_frame
        _check(main.page == "car" and profile.focused == 1 and main.side_scroll.scroll_vertical == previous_scroll, "仓库关闭丢失工坊焦点或滚动位置")
        await _click_train(profile, Vector2(6, 6))
        _check(profile.focused == -1 and profile.last_car == 1 and is_equal_approx(profile.scroll, offset), "全景丢失车厢或拖动位置")
        await _drag_train(profile, profile.car_rect(0).get_center(), Vector2.LEFT * profile.size.x * 0.5)
        _check(profile.focused == -1 and is_zero_approx(profile.scroll), "向左拖动越界")
    window.size = original
    window.content_scale_factor = 1.0
    for frame in 4:
        await scene_tree.process_frame
    var start: Vector2 = profile.global_position + profile.car_rect(1).get_center()
    _left_click_event(start, true)
    window.focus_exited.emit()
    await _escape()
    _left_click_event(start, false)
    _check(profile.focused == -1 and not profile.down, "拖动失焦后触发选车")
    await _press("车头")
    await _press("观察位")
    _check(main.page == "economy_confirm" and main.economy_quote.action == "job", "车头观察位无法预览岗位变更")
    await _escape()
    await _press("工坊车厢")
    await _press("工坊技师")
    _check(main.page == "economy_confirm" and main.economy_quote.action == "job", "工坊岗位无法预览岗位变更")
    await _escape()
    await _press("拆解台")
    await _press("查看解锁任务")
    await _press("查看铁路图")
    _check(main.page == "route" and main.profile.focused == 1, "任务跳转丢失工坊")
    await _escape()
    _check(main.page == "car" and not scene_tree.paused, "铁路图无法返回工坊")
    await _escape()
    await _click_train(profile, profile.car_rect(0).get_center())
    await _click_train(profile, profile.slot_rect(0).get_center())
    _check(main.preview.removing and main.preview.module_id == "shelf_rack" and main.preview.amounts.credit.after == 310, "货架挂点或返还预览错误")
    await _press("取消预览")
    await _escape()
    _check(before == App.game_state and disk == FileAccess.get_file_as_string(saves.path), "预览取消改变资源或存档")

func _return_checks(level: Node, saves: TestSave) -> void:
    var prior := FileAccess.get_file_as_string(saves.path)
    saves.fail_write = true
    await _press("撤离")
    _check(scene_tree.current_scene == level and not App.exploration_service.is_active() and App.unsaved, "结算未写入时仍回车或仍可射击")
    _check(prior == FileAccess.get_file_as_string(saves.path), "写盘失败覆盖整备档")
    var committed: Dictionary = App.game_state.duplicate(true)
    _check(committed.inventory.railway_map == 1 and committed.inventory.mechanical_part == 8 and committed.inventory.credit == 300, "撤离未入库或提前领奖")
    _check(committed.last_exploration_result.report.ammo_spent == 3, "未记录实耗弹药")
    await _press("重试保存")
    _check(App.game_state == committed, "重复保存重新结算")
    saves.fail_write = false
    App.scene_loader = func(_path): return ERR_CANT_OPEN
    await _press("重试保存")
    var disk := FileAccess.get_file_as_string(saves.path)
    _check(not App.unsaved and saves.load_state().state.last_exploration_result.report.unread, "切换前未保存待查看摘要")
    await _press("重试回车")
    _check(scene_tree.current_scene == level and App.game_state == committed, "回车失败污染结算")
    App.scene_loader = scene_tree.change_scene_to_file
    await _press("重试回车")
    _check(App.game_state == committed and disk == FileAccess.get_file_as_string(saves.path), "回车重试重复写入或结算")

func _summary_checks(saves: TestSave) -> void:
    _check(scene_tree.current_scene.page == "summary" and App.exploration_service.report_pending(), "回车后未显示待查看摘要")
    await _press("暂停")
    await _press("返回标题")
    await _press("继续游戏")
    var main = scene_tree.current_scene
    _check(main.page == "summary" and App.game_state.inventory.credit == 300, "续玩跳过待查看摘要或提前领奖")
    await _press("返回列车")
    _check(not saves.load_state().state.last_exploration_result.report.unread, "已读状态未保存")
    await _press("读取")
    _check(main.page == "train", "已读摘要重启仍弹出")
    var before: Dictionary = App.game_state.duplicate(true)
    var file := FileAccess.get_file_as_string(saves.path)
    var log_button: Button = main.navigation.get_node("quests")
    var point := log_button.get_global_rect().get_center()
    _left_click_event(point, true)
    _left_click_event(point, false)
    await scene_tree.process_frame
    await scene_tree.process_frame
    _check(main.page == "quests", "任务导航未打开日志")
    for i in 2:
        await _press("回看上次结算")
        _check(main.page == "summary" and before == App.game_state, "重开摘要重复结算")
        await _press("返回日志")
    _check(file == FileAccess.get_file_as_string(saves.path), "回看摘要重复写盘")
    await _press("前往任务领奖")
    await _press("取消领取")
    _check(main.page == "quests" and before == App.game_state, "取消领奖改变库存")
    await _press("回看上次结算")
    await _press("前往任务领奖")
    await _press("取消领取")
    _check(main.page == "summary" and App.game_state == before, "取消领奖未回到摘要")
    await _press("返回日志")
    await _press("回看上次结算")
    await _press("前往任务领奖")
    var claim := _find_button(main, "领取 · 旧货场寻图")
    claim.pressed.emit()
    claim.pressed.emit()
    await scene_tree.process_frame
    await scene_tree.process_frame
    _check(saves.load_state().state.inventory.credit == 420 and heard.count("claim") == 1, "双击领取重复提交")

func _pause_checks(saves: TestSave) -> void:
    var memory: Dictionary = App.game_state.duplicate(true)
    var file := FileAccess.get_file_as_string(saves.path)
    await _press("进入旧货场")
    var main = scene_tree.current_scene
    _check(main.page == "prepare" and main.prepared.weapon == App.exploration_service.current_weapon().display_name, "下车准备未显示队首武器")
    _check(main.actions.get_global_rect().end.x <= main.size.x and main.actions.get_global_rect().end.y <= main.size.y, "下车准备按钮越界")
    await _press("取消下车")
    _check(memory == App.game_state and file == FileAccess.get_file_as_string(saves.path), "取消准备改动资源或存档")
    await _press("进入旧货场")
    App.scene_loader = func(_path): return ERR_CANT_OPEN
    await _press("确认下车")
    App.scene_loader = scene_tree.change_scene_to_file
    _check(main.page == "prepare" and App.game_state == memory and main.status_label.text.contains("加载失败"), "探索加载失败未回滚")
    saves.fail_write = true
    await _press("确认下车")
    _check(not App.exploration_service.is_active() and App.unsaved, "写盘失败未停留在整备页")
    await _press("取消下车")
    await _escape()
    await _press("返回标题")
    await _escape()
    _check(scene_tree.paused and App.unsaved, "关闭退出确认穿透暂停层")
    await _escape()
    saves.fail_write = false
    await _press("保存")
    await _press("进入旧货场")
    await _press("确认下车")
    var level = scene_tree.current_scene
    var before: Dictionary = saves.load_state().state
    var hud: Vector2 = level.pause_button.get_global_rect().get_center()
    _left_click_event(hud, true)
    _left_click_event(hud, false)
    await scene_tree.process_frame
    await scene_tree.process_frame
    _check(scene_tree.paused and App.game_state.inventory.ammo == before.inventory.ammo, "暂停按钮误射")
    var resume := _find_button(level, "恢复游戏").get_global_rect().get_center()
    _left_click_event(resume, true)
    _left_click_event(resume, false)
    _check(not scene_tree.paused and App.game_state.inventory.ammo == before.inventory.ammo, "恢复按钮穿透开火")
    scene_tree.root.close_requested.emit()
    _check(scene_tree.paused and _find_button(level, "确认退出") != null, "未结算关闭窗口缺少风险确认")
    await _escape()
    await _escape()
    var enemy: Dictionary = App.exploration_service.battle.run.enemies[0]
    var fog: Sprite2D = level.get_node("ExplorationFog")
    var silhouette: Node2D = level.view.silhouettes[enemy.id]
    _check(not silhouette.visible and fog.z_index < silhouette.z_index and fog.z_index > level.get_node("YardGround").z_index,"迷雾图层或开局遮挡错误")
    _check(fog.material.get_shader_parameter("explored") == level.view.known_map and fog.material.get_shader_parameter("visible_mask") == level.view.live_map,"视野遮罩未接入材质")
    level.player_position = Vector2(380,170)
    level.view.update_sight(0.2,false)
    _check(silhouette.visible and silhouette.self_modulate.a == 1,"进入视野未显示敌人")
    level.player_position = Vector2(110,270)
    level.view.update_sight(0.2,false)
    var opacity := silhouette.self_modulate.a
    _check(silhouette.visible and opacity > 0 and opacity < 1,"墙后敌人没有逐渐淡出")
    await _escape()
    await scene_tree.process_frame
    _check(scene_tree.paused and silhouette.self_modulate.a == opacity,"暂停未冻结敌人淡出")
    await _escape()
    level.view.update_sight(0.5,false)
    _check(not silhouette.visible,"淡出后仍显示敌人")
    _key(KEY_E)
    _key(KEY_E,false)
    level.player_position = Vector2(220,130)
    _key(KEY_D)
    _left_click_event(level.to_global(level.player_position + Vector2.DOWN * 100), true)
    _check(level.trigger_held and level.movement_keys.move_right > 0, "未开始持续射击和移动")
    var frozen: Dictionary = App.game_state.duplicate(true)
    var position: Vector2 = level.player_position
    await _escape()
    _key(KEY_R)
    _key(KEY_R, false)
    await scene_tree.process_frame
    await scene_tree.process_frame
    _check(scene_tree.paused and frozen == App.game_state and level.player_position == position, "暂停仍推进弹道、预警或移动")
    await _press("返回标题")
    await _press("取消")
    _check(scene_tree.paused and not level.trigger_held, "退出取消后丢失暂停或未清除扳机")
    await _escape()
    _key(KEY_D, true, true)
    await scene_tree.process_frame
    _check(not scene_tree.paused and not level.trigger_held and level.player_position == position and App.game_state.inventory.ammo == frozen.inventory.ammo, "恢复后漏射或移动")
    _left_click_event(level.to_global(position), false)
    _key(KEY_D, false)
    _key(KEY_D)
    await scene_tree.physics_frame
    await scene_tree.process_frame
    _check(level.player_position.x > position.x, "重新按下移动无效")
    _key(KEY_D, false)
    await _controller_checks(level)
    scene_tree.root.focus_exited.emit()
    _check(scene_tree.paused, "失焦未暂停")
    await _press("返回标题")
    await _press("确认返回标题")
    await _press("继续游戏")
    _check(not scene_tree.paused and App.game_state == before and not App.exploration_service.is_active(), "未结算退出污染整备档")

func _controller_checks(level) -> void:
    var run: Dictionary = App.game_state.exploration
    var box := App.exploration_service.get_container("repair_locked") as Dictionary
    level.player_position = Vector2(box.position.x, box.position.y)
    _axis(JOY_AXIS_TRIGGER_LEFT, 1.0)
    _pad(JOY_BUTTON_A, true)
    _pad(JOY_BUTTON_A, false)
    _pad(JOY_BUTTON_B, true)
    _pad(JOY_BUTTON_B, false)
    _axis(JOY_AXIS_TRIGGER_LEFT, 0.0)
    _check(not scene_tree.paused and not run.objective_item_obtained, "LT+A/B 误开箱或暂停")
    _key(KEY_4)
    _key(KEY_4, false)
    _check(level.result_label.text.contains("停火"), "键盘指令未分发")
    await _escape()
    await _press("设置")
    var prefs = level.get_node("Pause").preferences
    if "--wall-clock-display" in OS.get_cmdline_user_args():
        await _display_timeout_while_paused(prefs, level)
    prefs.buttons.interact_0.pressed.emit()
    _key(KEY_G)
    _key(KEY_G, false)
    await _press("应用并保存")
    _check(scene_tree.paused, "保存设置直接恢复战斗")
    await _escape()
    _key(KEY_F)
    _key(KEY_F, false)
    await scene_tree.process_frame
    _check(not run.objective_item_obtained and level.interaction_label.text.contains("G"), "旧互动键未清除或提示仍为旧键")
    var crate: Dictionary = App.exploration_service.get_container("entrance_crate")
    level.player_position = Vector2(crate.position.x, crate.position.y)
    _key(KEY_G)
    _key(KEY_G, false)
    _check(run.cleared_containers.has("entrance_crate"), "改键后 G 未实际搜刮")
    var dead: Dictionary = App.exploration_service.battle.run.enemies[0]
    dead.position = Vector2(296,180)
    App.exploration_service.battle.launch(App.exploration_service.battle.lead,Vector2.RIGHT,120,99,864)
    for i in 3:
        level._physics_process(1.0/60)
    await scene_tree.process_frame
    _check(dead.defeated and not level.view.silhouettes[dead.id].visible and level.interaction_label.text.contains("尸体"),"死亡未切换为可搜刮尸体")
    var carried: int = run.temporary_inventory.ammo
    _key(KEY_G)
    _key(KEY_G,false)
    _check(run.drops[dead.id].searched and run.temporary_inventory.ammo == carried+2,"改键后搜身未入临时背包")
    _pad(JOY_BUTTON_A,true)
    _pad(JOY_BUTTON_A,false)
    _check(run.temporary_inventory.ammo == carried+2,"重复搜身发放物资")
    level.player_position = Vector2(box.position.x, box.position.y)
    _pad(JOY_BUTTON_A, true)
    for i in 60:
        level._physics_process(1.0/60)
    _pad(JOY_BUTTON_A, false)
    _check(run.objective_item_obtained, "手柄 A 未开箱")
    level.player_position = Vector2(level.map_config.extraction.x, level.map_config.extraction.y)
    App.exploration_service.squad.silent=false
    _axis(JOY_AXIS_TRIGGER_LEFT, 1.0)
    _pad(JOY_BUTTON_Y, true)
    _axis(JOY_AXIS_TRIGGER_LEFT, 0.0)
    _pad(JOY_BUTTON_Y, true)
    _pad(JOY_BUTTON_Y, false)
    _check(App.exploration_service.is_active() and level.result_label.text.contains("停火"), "LT+Y 穿透导致误撤离")
    var pos: Vector2 = level.player_position
    _axis(JOY_AXIS_LEFT_X, 0.1)
    await scene_tree.process_frame
    _check(level.player_position == pos, "死区内角色漂移")
    _axis(JOY_AXIS_LEFT_X, 0.9)
    _axis(JOY_AXIS_RIGHT_Y, 0.9)
    await scene_tree.physics_frame
    await scene_tree.process_frame
    _check(level.player_position.x > pos.x and level.mouse_position.y > level.player_position.y, "双摇杆移动瞄准失败")
    for i in 100:
        if App.exploration_service.battle.lead.gun_cd <= 0:
            break
        await scene_tree.process_frame
    _check(App.exploration_service.battle.lead.id=="engineer_mai","主控应为麦")
    level.player_position=App.exploration_service.battle.space.door
    var ammo: int = App.game_state.inventory.ammo
    var loaded:int=App.exploration_service.battle.lead.mag.size()
    _axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)
    _check(not level.trigger_held and App.game_state.inventory.ammo == ammo, "车门圈内 RT 误射")
    _axis(JOY_AXIS_TRIGGER_RIGHT, 0.0)
    level.player_position = Vector2(230,160)
    _axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)
    _check(level.trigger_held and App.game_state.inventory.ammo == ammo and App.exploration_service.battle.lead.mag.size()==loaded-1, "RT 未开火")
    await _escape()
    await _press("设置")
    await _press("恢复默认")
    await _press("应用并保存")
    await _press("设置")
    _pad(JOY_BUTTON_Y, true)
    _pad(JOY_BUTTON_Y, false)
    _check(scene_tree.paused and App.exploration_service.is_active(), "设置页误撤离")
    _pad(JOY_BUTTON_B, true)
    _pad(JOY_BUTTON_B, false)
    await scene_tree.process_frame
    _check(scene_tree.paused and level.get_node("Pause").preferences == null, "设置返回穿透暂停")
    await _escape()
    _axis(JOY_AXIS_TRIGGER_RIGHT, 0.92)
    _axis(JOY_AXIS_LEFT_X, 0.8)
    _check(not level.trigger_held and level.stick_movement.move_right == 0.0, "恢复后摇杆或扳机未要求回中")
    _axis(JOY_AXIS_TRIGGER_RIGHT, 0.0)
    _axis(JOY_AXIS_LEFT_X, 0.0)
    _axis(JOY_AXIS_RIGHT_Y, 0.0)
    _axis(JOY_AXIS_TRIGGER_RIGHT, 1.0)
    _check(level.trigger_held, "扳机复位后未重新开火")
    _axis(JOY_AXIS_TRIGGER_RIGHT, 0.0)
    _check(not level.trigger_held, "松开 RT 仍持续开火")

func _display_timeout_while_paused(panel, level) -> void:
    var before: Dictionary = App.game_state.duplicate(true)
    var old_scale := scene_tree.root.content_scale_factor
    var old_mode: String = App.display.current_mode
    var start_pos: Vector2 = level.player_position
    panel.mode_button.item_selected.emit(1)
    panel.fields.find_child("ui_scale", true, false).value = 130
    var started := Time.get_ticks_msec()
    await _press("应用并保存")
    _check(scene_tree.paused and App.display.remaining > 0 and App.display.current_mode == "borderless", "暂停菜单未进入显示预览")
    while App.display.remaining > 0 and Time.get_ticks_msec() - started < 17000:
        await scene_tree.process_frame
    var elapsed := Time.get_ticks_msec() - started
    _check(elapsed >= 15000 and elapsed < 17000 and App.display.remaining == 0, "暂停中显示回退时间异常")
    _check(App.display.current_mode == old_mode and is_equal_approx(scene_tree.root.content_scale_factor, old_scale), "暂停中显示未还原")
    _check(scene_tree.paused and App.game_state == before and level.player_position == start_pos, "确认期间战场继续运行")
    print("Paused display rollback elapsed ms: ", elapsed)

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
    if node is CanvasLayer and not node.visible:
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
        print("SCENE FAIL ",message)

func _left_click_event(point: Vector2, pressed: bool) -> void:
    var event := InputEventMouseButton.new()
    event.button_index = MOUSE_BUTTON_LEFT
    event.pressed = pressed
    event.position = point
    event.global_position = point
    scene_tree.root.push_input(event, true)

func _shooting_checks(level, raider: Dictionary) -> void:
    var ammo: int = App.inventory_service.get_amount("ammo")
    App.exploration_service.squad.silent=true
    _key(KEY_E)
    _key(KEY_E,false)
    _check(App.exploration_service.battle.lead.id=="engineer_mai","未切换至冲锋枪")
    var health: int = raider.health
    var target := Vector2(378,130)
    raider.position = target
    var window := scene_tree.root
    var original := window.size
    for size in [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1080)]:
        window.size = size
        for percent in [90, 130]:
            window.content_scale_factor = percent / 100.0
            for frame in 4:
                await scene_tree.process_frame
            var bounds := window.get_visible_rect()
            for item in [level.interaction_label, level.result_label, level.pause_button, level.extraction_button]:
                _check(bounds.encloses(item.get_global_rect()), "探索 HUD 越界 " + str(size) + " / " + str(percent))
            var pointer := InputEventMouseMotion.new()
            pointer.position = level.to_global(target)
            scene_tree.root.push_input(pointer, true)
            _check(level.mouse_position.is_equal_approx(target), "缩放后瞄准偏移")
            _check(bounds.has_point(level.to_global(Vector2(level.map_config.width - 1, level.map_config.height - 1))), "探索区域超出视口")
    window.size = original
    window.content_scale_factor = 1.0
    for frame in 4:
        await scene_tree.process_frame
    var run: Dictionary = App.game_state.exploration
    _left_click_event(level.to_global(target), true)
    _left_click_event(level.to_global(target), false)
    _check(run.projectiles.is_empty() and App.inventory_service.get_amount("ammo") == ammo,"安全区射击扣弹")
    level.player_position = Vector2(181,130)
    # Press and release before a process frame. No direct calls to the firing method.
    _left_click_event(level.to_global(target), true)
    _check(level.flash_time > 0.0, "缺少枪口反馈")
    _left_click_event(level.to_global(target), false)
    await scene_tree.process_frame
    _check(App.inventory_service.get_amount("ammo") == ammo and run.ammo_spent==1, "左键点射未扣一发弹药")
    _check(raider.health == health and run.get("projectiles", []).size() == 1, "缺少飞行子弹，或开枪瞬间已扣血")
    if run.get("projectiles", []).is_empty():
        return
    var bullet: Dictionary = run.projectiles[0]
    var first: Vector2 = bullet.position
    var motion := InputEventMouseMotion.new()
    motion.position = level.to_global(level.player_position + Vector2.DOWN * 150)
    scene_tree.root.push_input(motion, true)
    await scene_tree.physics_frame
    await scene_tree.process_frame
    _check(bullet.direction.is_equal_approx(Vector2.RIGHT) and level.to_global(level.mouse_position).is_equal_approx(motion.position), "移动准星改变了在途弹道")
    _check(bullet.position.x > first.x and is_equal_approx(bullet.position.y, target.y), "子弹没有向鼠标飞行")
    for frame in 120:
        if run.projectiles.is_empty():
            break
        await scene_tree.physics_frame
    _check(run.projectiles.is_empty() and raider.health == health - 12 and not level.impacts.is_empty(), "命中或弹道清理错误")
    var away: Vector2 = level.to_global(level.player_position + Vector2.DOWN * 150)
    _left_click_event(away, true)
    for frame in 90:
        if run.projectiles.size() == 2:
            break
        await scene_tree.physics_frame
    _check(run.projectiles.size() == 2 and App.inventory_service.get_amount("ammo") == ammo and run.ammo_spent==3, "按住左键未按射速连发")
    _left_click_event(away, false)
    for frame in 120:
        if run.projectiles.is_empty():
            break
        await scene_tree.physics_frame
    _check(run.projectiles.is_empty() and raider.health == health - 12 and App.inventory_service.get_amount("ammo") == ammo and run.ammo_spent==3, "松开后继续开火或空射命中")
    var button: Vector2 = level.extraction_button.get_global_rect().get_center()
    _left_click_event(button, true)
    _left_click_event(button, false)
    _check(App.inventory_service.get_amount("ammo") == ammo and run.ammo_spent==3 and not level.trigger_held, "点击撤离消耗弹药")

func _commission_ui() -> void:
    if App.game_state.economy.commissioned: return
    await _press("启动 拆解台")
    await _press("确认办理")
    await _press("首次调试拆解台")
    await _press("确认办理")

func _economy_ui_checks(main, saves: TestSave) -> void:
    var baseline: Dictionary = App.game_state.duplicate(true)
    var original_disk := FileAccess.get_file_as_string(saves.path)
    await _press("站台")
    _check(main.page == "station" and main.side.get_node("EconomyAmount") != null,"M10 站台和数量入口")
    main.side.get_node("EconomyAmount").value = 3
    await _press("购买弹药")
    _check(main.page == "economy_confirm" and main.economy_quote.delta.ammo == 3 and main.economy_quote.delta.credit == -6,"M10 数量选择和报价")
    await _escape()
    _check(App.game_state == baseline,"M10 取消交易不扣费")
    await _press("购买弹药")
    saves.fail_write = true
    var confirm := _find_button(main,"确认办理")
    confirm.pressed.emit()
    confirm.pressed.emit()
    await scene_tree.process_frame
    await scene_tree.process_frame
    _check(App.game_state.inventory.ammo == 63 and App.game_state.inventory.credit == 294 and App.unsaved,"M10 连点交易仅成交一次")
    _check(FileAccess.get_file_as_string(saves.path) == original_disk,"M10 写盘失败保留原档")
    saves.fail_write = false
    await _press("保存")
    _check(not App.unsaved and saves.load_state().state.inventory.ammo == 63,"M10 只重试保存")
    await _press("读取")
    _check(App.game_state.inventory.ammo == 63,"M10 经营读档")
    await _press("空车位")
    var empty_slot: Dictionary = main.economy_quote.duplicate(true)
    await _escape()
    await _press("站台")
    await _press("加挂第三节")
    _check(main.economy_quote.delta == empty_slot.delta and main.economy_quote.args == empty_slot.args,"M10 两个购车入口同价")
    await _press("确认办理")
    _check(App.train_service.get_cars().size() == 3 and App.train_service.get_car(2).instance_id == "car_3","M10 第三车厢落地")
    await _press("3  货运")
    _check(main.profile.focused == 2 and main.profile.cars[2].installed_modules.is_empty(),"M10 同型车厢选择隔离")
    App.game_state = baseline
    App._rebuild_services()
    _check(saves.save_state(App.game_state).ok,"M10 测试档复原")
    main.profile.focus_car(-1)
    main._show_page("train")
    main.economy_amount = 1
    await scene_tree.process_frame
    await scene_tree.process_frame
