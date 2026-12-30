extends RefCounted


static func treat(model, id: String, free: bool) -> String:
    if not model.editable() or not model.state.crew.has(id):
        return "请先停靠"
    var snapshot: Dictionary = model.state.crew.duplicate(true)
    var person: Dictionary = snapshot[id]
    var delta := {}
    if free:
        if person.injury != "heavy":
            return "仅重伤可包扎"
        person.injury = "light"
        person.health = ceili(model.maximum(id) * model.rules.bandage_hp)
    else:
        if person.injury == "well":
            return "无伤势或药品不足"
        delta.medical_supply = -int(
            model.rules.heavy_cost if person.injury == "heavy" else model.rules.light_cost
        )
        person.health = model.maximum(id)
        person.injury = "well"
    var inventory = preload("res://scripts/core/inventory_service.gd").new()
    inventory.setup(model.db, model.state)
    var calculated: Dictionary = inventory.calculate(model.state.inventory, delta)
    if not calculated.ok:
        return "无伤势或药品不足"
    var tx = preload("res://scripts/core/transaction_service.gd").new(model.state)
    var preview: Dictionary = tx.prepare(
        "treat",
        {"crew": model.state.crew, "inventory": model.state.inventory},
        {"crew": snapshot, "inventory": calculated.inventory}
    )
    var result: Dictionary = tx.commit(preview.id)
    return "" if result.ok else result.error
