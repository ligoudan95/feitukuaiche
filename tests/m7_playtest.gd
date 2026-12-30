extends Node

# Dedicated Godot F6 entry. Always start from the same pre-trip state.
func _ready() -> void:
    call_deferred("begin")

func begin() -> void:
    if not App.startup_error.is_empty():
        push_error(App.startup_error)
        get_tree().quit(1)
        return
    get_window().title = "废土快车 · M7 旧货场试玩（独立进度）"
    App.save_service = App.SaveServiceScript.new(App.data_registry,"user://m7_playtest.json")
    App.controls.path = "user://m7_playtest_settings.json"
    App.game_state = App.data_registry.get_document("initial_state").state.duplicate(true)
    App._rebuild_services()
    var result: Dictionary = App.travel_service.start_travel("old_yard")
    if result.ok:
        result = App.travel_service.resolve_pending_event("engineer_repair")
    if result.ok:
        result = App.enter_exploration("old_yard")
    if not result.ok:
        push_error(str(result))
        Engine.get_main_loop().quit(1)
        return
    print("M7 playtest ready: ",App.save_service.path)
