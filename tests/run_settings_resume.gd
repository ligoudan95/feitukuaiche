extends SceneTree

const Registry = preload("res://scripts/core/data_registry.gd")
const Settings = preload("res://scripts/core/control_settings.gd")

func _init() -> void:
    var args := OS.get_cmdline_user_args()
    var registry := Registry.new()
    if args.size() != 2 or not args[1].is_valid_identifier() or not registry.load_all():
        quit(1)
        return
    var prefs := Settings.new(registry.get_document("input_actions"), "user://m6_settings_" + args[1])
    prefs.load_local()
    var ok := false
    if args[0] == "write":
        var draft := prefs.defaults()
        draft.warning = 34
        draft.reduce_flash = true
        draft.mode = "borderless"
        draft.ui_scale = 120
        draft.subtitle_size = 24
        ok = prefs.rebind(draft, "interact", 0, "G").ok and prefs.rebind(draft, "extract", 1, "JOY_BUTTON_X",true).ok
        ok = ok and prefs.save_local(draft)
    elif args[0] == "read":
        prefs.apply_bindings()
        ok = prefs.notice.is_empty() and prefs.values.warning == 34 and prefs.values.reduce_flash
        ok = ok and prefs.values.mode == "borderless" and prefs.values.ui_scale == 120 and prefs.values.subtitle_size == 24
        ok = ok and Settings.binding_event("G").is_action("interact") and not Settings.binding_event("F").is_action("interact")
        ok = ok and Settings.binding_event("JOY_BUTTON_X").is_action("extract") and not Settings.binding_event("JOY_BUTTON_Y").is_action("extract")
        ok = ok and prefs.hint(registry.label("enter"), false).contains("G") and prefs.hint(registry.label("extract"), true).contains("X")
        DirAccess.remove_absolute(ProjectSettings.globalize_path(prefs.path))
    if ok:
        print("Settings passed: " + args[0])
    quit(0 if ok else 1)
