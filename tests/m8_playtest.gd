extends Node

const Panels = preload("res://scripts/train_panels.gd")
const Crew = preload("res://scripts/core/crew_model.gd")
const TEAMS = [[Crew.MAI, Crew.REN], [Crew.MAI, Crew.SU], [Crew.REN, Crew.SU]]
var choice: OptionButton
var grown: CheckBox
var info: Label
var starting := false


func _ready() -> void:
    get_window().title = "废土快车 · M8 小队试验 / 独立进度"
    App.save_service = App.SaveServiceScript.new(App.data_registry, "user://m8_playtest.json")
    App.controls.path = "user://m8_playtest_settings.json"
    var bg := ColorRect.new()
    bg.color = Color("101b21")
    bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    add_child(bg)
    var center := CenterContainer.new()
    center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    add_child(center)
    var panel := PanelContainer.new()
    panel.add_theme_stylebox_override("panel", Panels.box(Color("1b2b32"), 24))
    center.add_child(panel)
    var stack := Panels.column(panel)
    Panels.label(stack, "旧货场   /   三人小队试验", 24, Panels.GOLD)
    Panels.label(stack, "每次运行重新整备，独立存档。可先回车换装。", 16)
    choice = OptionButton.new()
    for caption in ["林岚 · 麦 · 任", "林岚 · 麦 · 苏", "林岚 · 任 · 苏（借用开锁器）"]:
        choice.add_item(caption)
    stack.add_child(choice)
    choice.grab_focus()
    grown = CheckBox.new()
    grown.text = "对照试用  /  调车手势与快速架设"
    stack.add_child(grown)
    info = Panels.label(stack, "", 16, Panels.MINT)
    var menu := Panels.row(stack)
    Panels.button(menu, "直接进入旧货场", start.bind(true))
    Panels.button(menu, "从列车整备开始", start.bind(false))
    if App.startup_error != "":
        info.text = App.startup_error
        return
    for arg in OS.get_cmdline_user_args():
        if arg.begins_with("--m8-team="):
            choice.select(clampi(int(arg.get_slice("=", 1)), 0, 2))
            grown.button_pressed = "--grown" in OS.get_cmdline_user_args()
            start.call_deferred(not "--train" in OS.get_cmdline_user_args())


func start(direct: bool) -> void:
    if starting or App.startup_error != "":
        return
    starting = true
    App.game_state = App.data_registry.get_document("initial_state").state.duplicate(true)
    App._rebuild_services()
    var crew: Crew = App.companion_service.model
    App.companion_service.set_party(TEAMS[choice.selected].duplicate())
    if choice.selected == 2:
        crew.loan()
    for key in ["plate_vest", "field_pouch", "shotgun_basic", "rifle_basic", "smg_basic"]:
        App.game_state.gear["sample_" + key] = {"type": key, "bound": "", "source": "test"}
    var result: Dictionary = App.travel_service.start_travel("old_yard")
    if result.ok:
        result = App.travel_service.resolve_pending_event(
            "pay_parts" if choice.selected == 2 else "engineer_repair"
        )
    if result.ok and grown.button_pressed:
        # Grant only the growth comparison in this sandbox, keeping the same quest and encounter.
        App.game_state.playtest_growth = true
    if result.ok:
        result = App.save_game()
    if result.ok:
        result = App.enter_exploration("old_yard") if direct else App.return_to_train()
    if not result.ok:
        push_error(str(result))
        info.text = result.error
        starting = false
    else:
        print("M8 playtest ready ", choice.selected, " grown=", grown.button_pressed, " direct=", direct)
