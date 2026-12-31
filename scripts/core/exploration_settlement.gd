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
    var settlement_id := "%s/%s" % [String(run.get("run_id", "%d:%d" % [int(state.visit.id), int(state.run_counter) + 1])), status]
    var kept: Dictionary = run.temporary_inventory.duplicate()
    if failed:
        var objective: String = battle.level.objective_resource_id
        kept = {}
        if run.temporary_inventory.has(objective):
            kept[objective] = run.temporary_inventory[objective]
        var protected_parts := 0
        if state.quests.quest_departure.status != "claimed":
            for goal in registry.get_document("quests").quests.quest_departure.objectives:
                if goal.target_id == "mechanical_part":
                    protected_parts = maxi(0, int(goal.amount) - inventory.get_amount("mechanical_part"))
        if run.temporary_inventory.has("mechanical_part"):
            kept.mechanical_part = mini(int(run.temporary_inventory.mechanical_part), protected_parts)
        for id in run.temporary_inventory:
            if id in [objective, "mechanical_part"]:
                continue
            var amount: int = int(run.temporary_inventory[id])
            kept[id] = amount - floori(float(amount) / 2.0)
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
    if candidate.has("economy"):
        for resource in squad.used:
            var count := mini(int(squad.used[resource]),int(candidate.economy.restricted.get(resource,0)))
            candidate.economy.restricted[resource] = int(candidate.economy.restricted.get(resource,0))-count
            candidate.economy.new_goods[resource] = maxi(0,int(candidate.economy.new_goods.get(resource,0))-int(squad.used[resource]))
            if resource == "ammo" and not candidate.economy.voucher.is_empty():
                candidate.economy.voucher.ammo_left = maxi(0,int(candidate.economy.voucher.ammo_left)-count)
        for resource in kept:
            if registry.get_row("resources",resource).get("category") != "quest":
                candidate.economy.new_goods[resource] = int(candidate.economy.new_goods.get(resource,0))+int(kept[resource])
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
            "settlement_id": settlement_id,
            "run_id": run.get("run_id", ""),
            "visit_id": int(run.get("visit_id", state.visit.id)),
            "sources": run.get("sources", {}).duplicate(true)
        }
    }
    if not recovery.is_empty():
        result.recovery = recovery.duplicate()
    candidate.last_exploration_result = result
    candidate.crew = summary.crew
    candidate.visit = summary.visit
    candidate.run_counter = int(state.run_counter) + 1
    candidate.exploration = {}
    var mass: Dictionary = preload("res://scripts/core/economy_policy.gd").mass(registry,candidate)
    var overflow := {}
    if mass.warehouse > mass.capacity or mass.towed > float(registry.get_document("train_rules").traction_capacity):
        var excess := maxf(mass.warehouse-mass.capacity,mass.towed-float(registry.get_document("train_rules").traction_capacity))
        var ids: Array = kept.keys()
        ids.reverse()
        for resource_id in ids:
            if excess <= 0.000001:
                break
            var row: Dictionary = registry.get_row("resources", resource_id)
            var unit := float(row.get("unit_weight", 0))
            if unit <= 0 or resource_id == battle.level.objective_resource_id:
                continue
            var take := mini(int(candidate.inventory[resource_id]), ceili(excess / unit))
            if take > 0:
                overflow[resource_id] = take
                candidate.inventory[resource_id] -= take
                excess -= take * unit
    if not overflow.is_empty():
        var pending := {
            "version": 1,
            "settlement_id": settlement_id,
            "run_id": run.get("run_id", ""),
            "overflow": overflow,
            "candidate": candidate.duplicate(true),
            "result": result.duplicate(true)
        }
        var pending_changes := {"exploration": {}, "pending_settlement": pending}
        var pending_expected := {}
        for key in ["exploration", "pending_settlement", "inventory", "crew", "visit", "run_counter", "last_exploration_result"]:
            pending_expected[key] = {"present": state.has(key), "value": state.get(key)}
        return {"ok": true, "pending": true, "expected": pending_expected, "changes": pending_changes,
            "result": {"ok": true, "pending": true, "settlement_id": settlement_id}}
    var keys := [
        "inventory",
        "economy",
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
