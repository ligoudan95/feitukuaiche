extends RefCounted

const SAVE_PATH := "user://demo_save.json"
const TEMP_PATH := "user://demo_save.tmp"
const BACKUP_PATH := "user://demo_save.backup.json"
const SAVE_STRUCTURE_VERSION := 1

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
            if int(parsed.get("save_structure_version", 0)) == SAVE_STRUCTURE_VERSION and parsed.get("state", null) is Dictionary:
                return {"ok": true, "state": parsed.get("state", {}), "source": path}
    return {"ok": false, "error": "没有可用存档"}
