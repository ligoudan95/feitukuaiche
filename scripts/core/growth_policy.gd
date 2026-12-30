extends RefCounted


static func apply(data, current: Dictionary) -> Dictionary:
    var result: Dictionary = current.growth.duplicate(true)
    var definition: Dictionary = data.get_document("specialties")
    if current.quests.get(definition.quest, {}).get("status") == "claimed" and not result.unlocked:
        result = {"unlocked": true, "choice": "fast"}
    return result
