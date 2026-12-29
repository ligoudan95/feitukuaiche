extends RefCounted

const SAVE_PATH := "user://demo_save.json"
const TEMP_PATH := "user://demo_save.tmp"
const BACKUP_PATH := "user://demo_save.backup.json"
const SAVE_STRUCTURE_VERSION := 2
var registry

func _init(data_registry = null) -> void:
    registry = data_registry

func save_state(state: Dictionary) -> Dictionary:
    return save_state_to_paths(state, SAVE_PATH, TEMP_PATH, BACKUP_PATH)

func save_state_to_paths(state: Dictionary, save_path: String, temp_path: String, backup_path: String) -> Dictionary:
    var payload := {
        "save_structure_version": SAVE_STRUCTURE_VERSION,
        "content_version": int(state.get("content_version", 1)),
        "state": state.duplicate(true)
    }
    var temp := FileAccess.open(temp_path, FileAccess.WRITE)
    if temp == null:
        return {"ok": false, "error": "无法创建临时存档"}
    temp.store_string(JSON.stringify(payload, "  "))
    temp.close()
    if FileAccess.file_exists(save_path):
        var old := FileAccess.open(save_path, FileAccess.READ)
        var backup := FileAccess.open(backup_path, FileAccess.WRITE)
        if old != null and backup != null:
            backup.store_string(old.get_as_text())
            backup.close()
        if old != null:
            old.close()
    var save_absolute := ProjectSettings.globalize_path(save_path)
    var temp_absolute := ProjectSettings.globalize_path(temp_path)
    if FileAccess.file_exists(save_path):
        var remove_error := DirAccess.remove_absolute(save_absolute)
        if remove_error != OK:
            return {"ok": false, "error": "无法替换旧存档，错误码 %d" % remove_error}
    var rename_error := DirAccess.rename_absolute(temp_absolute, save_absolute)
    if rename_error != OK:
        if FileAccess.file_exists(backup_path):
            DirAccess.rename_absolute(ProjectSettings.globalize_path(backup_path), save_absolute)
        return {"ok": false, "error": "无法替换正式存档，错误码 %d" % rename_error}
    return {"ok": true, "path": save_path}

func load_state() -> Dictionary:
    return load_state_from_paths(SAVE_PATH, BACKUP_PATH)

func load_state_from_paths(save_path: String, backup_path: String) -> Dictionary:
    for path in [save_path, backup_path]:
        if not FileAccess.file_exists(path):
            continue
        var file := FileAccess.open(path, FileAccess.READ)
        if file == null:
            continue
        var parser := JSON.new()
        var parse_error := parser.parse(file.get_as_text())
        if parse_error == OK and parser.data is Dictionary:
            var parsed: Dictionary = parser.data
            var version := int(parsed.get("save_structure_version", 0))
            if not parsed.get("state") is Dictionary or version not in [1, SAVE_STRUCTURE_VERSION]:
                continue
            var loaded: Dictionary = parsed.state
            if registry != null:
                var initial: Dictionary = registry.get_document("initial_state").state
                if version == 1:
                    # Old games started with the bench available. Keep paid installations.
                    var defaults := initial.duplicate(true)
                    loaded.merge(defaults, false)
                    loaded.quests = defaults.quests
                    loaded.unlocked_modules.erase(registry.get_row("maps", "red_relay").required_module_id)
                    loaded.content_version = initial.content_version
                elif parsed.get("content_version") != initial.content_version or loaded.get("content_version") != initial.content_version:
                    continue
                if not registry.party_error(loaded.get("active_companions", [])).is_empty():
                    continue
                if not _valid_progress(loaded):
                    continue
            elif version == 1:
                continue
            return {"ok": true, "state": loaded, "source": path}
    return {"ok": false, "error": "没有可用存档"}

func _valid_progress(loaded: Dictionary) -> bool:
    if not loaded.get("quests") is Dictionary or not loaded.quests.has("quest_departure"):
        return false
    for id in loaded.quests:
        if not registry.get_document("quests").quests.has(id) or not loaded.quests[id] is Dictionary:
            return false
        if loaded.quests[id].get("status") not in ["active", "claimed"]:
            return false
    var claimed: bool = loaded.quests.quest_departure.status == "claimed"
    if not loaded.get("unlocked_modules") is Array or not loaded.get("unlocked_nodes") is Array:
        return false
    if claimed != loaded.quests.has("quest_red_relay") or claimed != loaded.unlocked_modules.has(registry.get_row("maps", "red_relay").required_module_id):
        return false
    if not claimed and loaded.unlocked_nodes.has("red_relay"):
        return false
    var maximum: int = int(registry.get_document("initial_state").party.max_health)
    var health: Variant = loaded.get("player_health", maximum)
    return (health is float or health is int) and health > 0 and health <= maximum
