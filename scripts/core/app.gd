extends Node

const DataRegistryScript = preload("res://scripts/core/data_registry.gd")
const SaveServiceScript = preload("res://scripts/core/save_service.gd")
const InventoryServiceScript = preload("res://scripts/core/inventory_service.gd")
const TrainServiceScript = preload("res://scripts/core/train_service.gd")
const TravelServiceScript = preload("res://scripts/core/travel_service.gd")

var data_registry
var save_service
var inventory_service
var train_service
var travel_service
var game_state: Dictionary = {}
var startup_error := ""

func _ready() -> void:
    data_registry = DataRegistryScript.new()
    if not data_registry.load_all():
        startup_error = "配置加载失败\n" + "\n".join(data_registry.get_errors())
        return
    save_service = SaveServiceScript.new()
    var loaded: Dictionary = save_service.load_state()
    if loaded.get("ok", false):
        game_state = loaded.get("state", {})
    else:
        game_state = data_registry.get_document("initial_state").get("state", {}).duplicate(true)
    _rebuild_services()

func _rebuild_services() -> void:
    inventory_service = InventoryServiceScript.new()
    inventory_service.setup(data_registry, game_state)
    train_service = TrainServiceScript.new()
    train_service.setup(data_registry, inventory_service, game_state)
    travel_service = TravelServiceScript.new()
    travel_service.setup(data_registry, inventory_service, train_service, game_state)

func save_game() -> Dictionary:
    if save_service == null:
        return {"ok": false, "error": "存档服务未初始化"}
    return save_service.save_state(game_state)

func load_game() -> Dictionary:
    var loaded: Dictionary = save_service.load_state()
    if not loaded.get("ok", false):
        return loaded
    game_state = loaded.get("state", {})
    _rebuild_services()
    return {"ok": true, "source": loaded.get("source", "")}

func reset_game() -> Dictionary:
    game_state = data_registry.get_document("initial_state").get("state", {}).duplicate(true)
    _rebuild_services()
    return {"ok": true}
