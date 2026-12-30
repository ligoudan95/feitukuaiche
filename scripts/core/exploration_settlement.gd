extends RefCounted
const Crew = preload("res://scripts/core/crew_ids.gd")
const REPORT_VERSION = preload("res://scripts/core/contracts.gd").REPORT_VERSION


static func prepare(service, failed: bool) -> Dictionary:
    var state: Dictionary = service.state
    var battle = service.battle
    var squad = service.squad
    var registry = service.registry
    var inventory = service.inventory
    for root in [
        "crew", "gear", "growth", "active_companions", "travel_counter", "visit", "loadout"
    ]:
        if state.get(root) != squad.crew.state.get(root):
            return {"ok": false, "error": "探索期间永久状态发生变化，请恢复整备进度"}
    var run: Dictionary = state.exploration
    var status := "failed" if failed else "extracted"
    var kept: Dictionary = run.temporary_inventory.duplicate()
    if failed:
        var objective: String = battle.level.objective_resource_id
        kept = {}
        if run.temporary_inventory.has(objective):
            kept[objective] = run.temporary_inventory[objective]
        # Preserve needed parts until M9 adds partial losses and overflow selection.
        if (
            state.quests.quest_departure.status != "claimed"
            and run.temporary_inventory.has("mechanical_part")
        ):
            kept.mechanical_part = run.temporary_inventory.mechanical_part
    var delta: Dictionary = {}
    for key in squad.used:
        delta[key] = -int(squad.used[key])
    for key in kept:
        delta[key] = int(delta.get(key, 0)) + int(kept[key])
    var change: Dictionary = inventory.calculate(state.inventory, delta)
    if not change.ok:
        return {"ok": false, "error": "库存已变动，请重新检查"}
    var candidate: Dictionary = state.duplicate(true)
    candidate.inventory = change.inventory
    var summary: Dictionary = squad.settlement(failed)
    var recovery: Dictionary = summary.recovery
    if run.objective_item_obtained:
        candidate.cleared_exploration_maps = state.get("cleared_exploration_maps", []).duplicate()
        if not candidate.cleared_exploration_maps.has(run.map_id):
            candidate.cleared_exploration_maps.append(run.map_id)
    if not run.drops.is_empty():
        candidate.yard_corpses = {
            "version": 1, "map_id": run.map_id, "travel": state.travel_counter, "bodies": battle.body_record()
        }
    var lost: Dictionary = run.temporary_inventory.duplicate()
    for id in kept:
        lost.erase(id)
    var result := {
        "status": status,
        "resources": kept.duplicate(),
        "objective_item_obtained": run.objective_item_obtained,
        "report":
        {
            "version": REPORT_VERSION,
            "map_id": run.map_id,
            "unread": true,
            "ammo_spent": run.ammo_spent,
            "lost": lost,
            "health": summary.crew[Crew.LAN].health,
            "members": summary.stats,
            "settlement_id": run.run_id
        }
    }
    if not recovery.is_empty():
        result.recovery = recovery.duplicate()
    candidate.last_exploration_result = result
    candidate.crew = summary.crew
    candidate.visit = summary.visit
    candidate.run_counter = int(state.run_counter) + 1
    candidate.exploration = {}
    var keys := [
        "inventory",
        "crew",
        "visit",
        "run_counter",
        "exploration",
        "last_exploration_result",
        "cleared_exploration_maps",
        "yard_corpses"
    ]
    var expected := {}
    var changes := {}
    # Stable optional fields are materialized only in the candidate. The transaction
    # compares presence as well as values, so creation can be rolled back safely.
    for key in keys:
        if not candidate.has(key):
            continue
        expected[key] = {"present": state.has(key), "value": state.get(key)}
        changes[key] = candidate.get(key, state.get(key))
    for read_key in ["quests", "travel_counter", "active_companions", "protagonist_id", "growth"]:
        expected[read_key] = {"present": state.has(read_key), "value": state.get(read_key)}
    return {
        "ok": true,
        "expected": expected,
        "changes": changes,
        "result": {"ok": true, "status": status, "resources": kept, "recovery": recovery}
    }
