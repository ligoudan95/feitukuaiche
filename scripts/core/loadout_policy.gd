extends RefCounted


# Pure quantity/weight math. Equipment and inventory storage remain with owners.
static func capacity(
    people: Dictionary, seats: Array, gear: Dictionary, definitions: Dictionary, base: int
) -> int:
    var extra := 0
    for id in seats:
        var instance: Dictionary = gear.get(people[id].tool, {})
        var item: Dictionary = definitions.get(instance.get("type"), {})
        extra = maxi(extra, int(item.get("capacity_g", 0)))
    return base + extra


static func grams(resource: Dictionary) -> int:
    return 0 if resource.get("category") == "quest" else roundi(float(resource.get("unit_weight", 0)) * 1000)


static func weight(cargo: Dictionary, resources: Dictionary) -> int:
    var result := 0
    for id in cargo:
        result += int(cargo[id]) * grams(resources.get(id, {}))
    return result


static func available_capacity(current_weight: int, capacity: int) -> int:
    return maxi(0, capacity - current_weight)


static func max_amount_for_weight(resource: Dictionary, available_grams: int) -> int:
    var grams_per_unit := grams(resource)
    if grams_per_unit <= 0:
        return 2147483647
    return maxi(0, floori(float(available_grams) / grams_per_unit))


static func carry(requested: Dictionary, available: Dictionary) -> Dictionary:
    var out: Dictionary = requested.duplicate()
    for id in out:
        out[id] = mini(int(out[id]), int(available.get(id, 0)))
    return out
