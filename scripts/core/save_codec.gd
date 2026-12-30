extends RefCounted
const Contracts = preload("res://scripts/core/contracts.gd")
const SAVE_STRUCTURE_VERSION = Contracts.SAVE_STRUCTURE_VERSION
const BUILD = Contracts.BUILD
var registry
var schema


func _init(data):
    registry = data
    schema = preload("res://scripts/core/state_schema.gd").new(data)


func decode(payload: Dictionary, slot: String) -> Dictionary:
    var version: Variant = payload.get("save_structure_version")
    if (
        not payload.get("state") is Dictionary
        or (version != 1 and version != 2 and version != SAVE_STRUCTURE_VERSION)
    ):
        return {}
    var loaded: Dictionary = payload.state
    if registry == null:
        return loaded if version == SAVE_STRUCTURE_VERSION else {}
    if payload.get("content_packs", []) != registry.content_lock:
        return {}
    if loaded.get("content_packs", []) != registry.content_lock:
        return {}
    var initial: Dictionary = registry.get_document("initial_state").state
    if not loaded.get("train") is Dictionary or not loaded.get("inventory") is Dictionary:
        return {}
    loaded = preload("res://scripts/core/legacy_save_migration.gd").migrate(payload, registry)
    if loaded.is_empty():
        return {}
    if not schema.validate(loaded, slot):
        return {}
    return loaded


func _whole(value: Variant) -> bool:
    return (
        typeof(value) in [TYPE_FLOAT, TYPE_INT] and is_finite(value) and value >= 0 and value == floor(value)
    )
