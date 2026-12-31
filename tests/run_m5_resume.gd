extends "res://tests/run_m1_tests.gd"

# One isolated slot, reopened by a fresh Godot process at each checkpoint.
func _init() -> void:
    var args := OS.get_cmdline_user_args()
    if args.size() != 2 or not args[1].is_valid_identifier():
        quit(1)
        return
    var base := "user://m5_resume_" + args[1]
    var c := _new_context()
    var saves = SaveServiceScript.new(c.registry)
    if args[0] != "departure":
        var loaded: Dictionary = saves.load_state_from_paths(base, base + ".bak", base + ".tmp")
        if not loaded.ok or not loaded.notice.is_empty():
            push_error("无法从正式测试存档恢复")
            quit(1)
            return
        c = _new_context(loaded.state)
    var ok := false
    match args[0]:
        "departure":
            ok = c.travel.start_travel("old_yard").ok and c.state.train.fuel_amount == 24
        "extraction":
            ok = c.state.train.fuel_amount == 24 and c.travel.resolve_pending_event("engineer_repair").ok
            ok = ok and c.exploration.start_exploration("old_yard").ok
            var battle = c.exploration.battle
            var box: Dictionary = c.exploration.get_container("repair_locked")
            battle.enter(Vector2(box.position.x,box.position.y))
            ok = ok and c.exploration.interact(battle.lead.position).get("pending",false)
            ok = ok and c.exploration.advance_unlock(battle.settings.unlock_seconds).ok
            battle.enter(battle.space.door)
            ok = ok and c.exploration.extract().ok and c.exploration.report_pending()
        "yard":
            ok = c.exploration.report_pending() and c.state.inventory.credit == 300 and c.state.inventory.mechanical_part == 8
            ok = ok and c.exploration.dismiss_report() and not c.exploration.dismiss_report()
            ok = ok and c.quests.claim_reward("quest_departure").ok
            ok = ok and c.train.install_module(1, "disassembly_bench").ok
            _commission(c)
            ok = ok and c.quests.unlock_red_relay().ok
        "relay":
            ok = not c.exploration.report_pending() and c.quests.claim_reward("quest_departure").get("already_claimed", false) and c.state.inventory.credit == 380
            ok = ok and c.travel.start_travel("red_relay").ok and c.quests.claim_reward("quest_red_relay").ok
        "finished":
            ok = c.quests.claim_reward("quest_red_relay").get("already_claimed", false) and c.state.train.fuel_amount == 15
            ok = ok and c.state.inventory.electronic_part == 6 and c.state.travel_history.size() == 2
            for suffix in ["", ".tmp", ".bak"]:
                if FileAccess.file_exists(base + suffix):
                    DirAccess.remove_absolute(ProjectSettings.globalize_path(base + suffix))
    if ok and args[0] != "finished":
        ok = saves.save_state_to_paths(c.state, base, base + ".tmp", base + ".bak").ok
    if ok:
        print("M5 resume passed: " + args[0])
    else:
        push_error("M5 resume failed: " + args[0])
    quit(0 if ok else 1)
