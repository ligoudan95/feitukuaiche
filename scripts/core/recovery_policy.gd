extends RefCounted
const Crew = preload("res://scripts/core/crew_ids.gd")


static func calculate(session, failed: bool) -> Dictionary:
    var crew = session.crew
    var team: Array = session.team
    var battle = session.battle
    var run: Dictionary = session.run
    var visit: Dictionary = session.visit.duplicate(true)
    var people: Dictionary = crew.state.crew.duplicate(true)
    var recovery := {}
    var stats := {}
    var boosted: bool = not failed and Crew.SU in crew.roster() and not battle.actors[Crew.SU].defeated
    var gain: float = crew.db.get_document("initial_state").party.extraction_heal
    if boosted:
        gain *= float(crew.row(Crew.SU).job_bonus_value)
    for a in team:
        var person: Dictionary = people[a.id]
        visit.cooldowns[a.id] = a.cd
        var before: int = a.health
        if a.defeated or failed:
            person.injury = "heavy"
            person.health = 1
        else:
            if a.down or a.revived > 0:
                person.injury = "light"
            person.health = before
            if a.id not in visit.recovered:
                person.health = mini(a.max_health, before + roundi(gain))
                visit.recovered.append(a.id)
        if a.id == Crew.LAN:
            recovery = {
                "before": before,
                "after": person.health,
                "healed": maxi(0, person.health - before),
                "boosted": boosted
            }
        stats[a.id] = {
            "health": person.health, "injury": person.injury, "spent": a.spent, "revived": a.revived
        }
    visit.opened = run.cleared_containers.duplicate()
    visit["map_id"] = run.map_id
    visit["container_rewards"] = {}
    for box in run.get("containers", []):
        if not box.get("rewards", {}).is_empty():
            visit.container_rewards[box.id] = box.rewards.duplicate(true)
    for id in run.get("drops", {}):
        var drop: Dictionary = run.drops[id]
        if not drop.get("rewards", {}).is_empty():
            visit.container_rewards[id] = drop.rewards.duplicate(true)
    if "shelf_crate" in visit.opened:
        visit.erase("legacy_parts")
    visit.enemies = {}
    for e in run.enemies:
        if not e.defeated:
            visit.enemies[e.id] = {"health": e.health, "retreated": e.retreated}
    return {"recovery": recovery, "stats": stats, "crew": people, "visit": visit}
