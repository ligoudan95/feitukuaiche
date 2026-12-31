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
    var changes := {"crew":snapshot,"inventory":calculated.inventory}
    var expected := {"crew":model.state.crew,"inventory":model.state.inventory}
    if model.state.has("economy"):
        var economy: Dictionary = model.state.economy.duplicate(true)
        for key in delta:
            economy.new_goods[key] = maxi(0,int(economy.new_goods.get(key,0))+int(delta[key]))
            economy.restricted[key] = maxi(0,int(economy.restricted.get(key,0))+int(delta[key]))
        changes.economy = economy
        expected.economy = model.state.economy
    var preview: Dictionary = tx.prepare(
        "treat",
        expected,
        changes
    )
    var result: Dictionary = tx.commit(preview.id)
    return "" if result.ok else result.error
