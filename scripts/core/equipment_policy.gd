extends RefCounted
# Pure ownership transfer. No inventory, map, scene, task or file access.
const SLOTS = ["weapon", "armor", "tool"]


static func propose(
    people: Dictionary, gear: Dictionary, definitions: Dictionary, id: String, slot: String, key: String
) -> Dictionary:
    if not people.has(id) or slot not in SLOTS:
        return {"ok": false, "error": "角色或槽位不存在"}
    var next: Dictionary = people.duplicate(true)
    var old: String = next[id][slot]
    if old == key:
        return {"ok": true, "crew": next}
    if key != "":
        var instance: Dictionary = gear.get(key, {})
        var definition: Dictionary = definitions.get(instance.get("type"), {})
        if definition.get("slot") != slot or instance.get("bound") not in ["", id]:
            return {"ok": false, "error": "绑定物品不能转交"}
        for owner in next:
            if next[owner][slot] == key:
                next[owner][slot] = old if old != "" and gear[old].bound == "" else ""
    next[id][slot] = key
    return {"ok": true, "crew": next}
