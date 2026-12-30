extends RefCounted

const SAVE_PATH := "user://demo_m8.json"
const TEMP_PATH := "user://demo_m8.tmp"
const BACKUP_PATH := "user://demo_m8.backup.json"
const SAVE_STRUCTURE_VERSION = preload("res://scripts/core/contracts.gd").SAVE_STRUCTURE_VERSION
const BUILD = preload("res://scripts/core/contracts.gd").BUILD
const REPORT_VERSION := preload("res://scripts/core/contracts.gd").REPORT_VERSION
var registry
var last_error:=""
var path := SAVE_PATH
var temporary := TEMP_PATH
var backup := BACKUP_PATH
var protect_autosave := false

func _init(data_registry = null, slot := "") -> void:
    registry = data_registry
    if slot.is_empty() and registry!=null and not registry.content_lock.is_empty():
        var profile:String=JSON.stringify(registry.content_lock,"",true).sha256_text().substr(0,16)
        path="user://demo_mod_"+profile+".json"
        temporary=path+".tmp"
        backup=path+".bak"
    if not slot.is_empty():
        path = slot
        temporary = slot + ".tmp"
        backup = slot + ".bak"

func autosave_blocked() -> bool:
    return protect_autosave or (FileAccess.file_exists(path) and _read(path).is_empty())

func save_state(state: Dictionary) -> Dictionary:
    return save_state_to_paths(state, path, temporary, backup)

func save_state_to_paths(state: Dictionary, save_path: String, temp_path: String, backup_path: String) -> Dictionary:
    save_path = ProjectSettings.globalize_path(save_path)
    temp_path = ProjectSettings.globalize_path(temp_path)
    backup_path = ProjectSettings.globalize_path(backup_path)
    if registry != null and (state.get("content_packs",[])!=registry.content_lock or state.get("content_version") != registry.get_document("initial_state").state.content_version or not valid_state(state)):
        return {"ok": false, "error": "当前进度无法保存，请检查状态或先撤离"}
    if not state.get("exploration", {}).is_empty():
        return {"ok": false, "error": "请先撤离再保存"}
    var payload := {
        "save_structure_version": SAVE_STRUCTURE_VERSION, "build": BUILD,
        "content_version": state.get("content_version"),
        "state": state, "content_packs":registry.content_lock.duplicate(true) if registry!=null else []
    }
    # A valid stranded temporary file may be the only surviving copy.
    if FileAccess.file_exists(temp_path) and _read(save_path).is_empty() and not _read(temp_path).is_empty():
        if not _copy_checked(temp_path, backup_path):
            return {"ok": false, "error": "无法保护上次临时存档"}
    var temp := FileAccess.open(temp_path, FileAccess.WRITE)
    if temp == null:
        return {"ok": false, "error": "无法创建临时存档"}
    temp.store_string(JSON.stringify(payload, "  "))
    temp.flush()
    var status := temp.get_error()
    temp.close()
    if status != OK or _read(temp_path).is_empty():
        return {"ok": false, "error": "临时存档校验失败，原存档已保留"}
    if FileAccess.file_exists(save_path):
        if not _read(save_path).is_empty():
            if not _copy_checked(save_path, backup_path):
                return {"ok": false, "error": "备份失败，原存档已保留"}
        else:
            var damaged := save_path + ".invalid-%d" % Time.get_unix_time_from_system()
            if FileAccess.file_exists(damaged) or DirAccess.copy_absolute(save_path, damaged) != OK:
                return {"ok": false, "error": "无法保留异常存档，取消保存"}
    if DirAccess.rename_absolute(temp_path, save_path) != OK:
        return {"ok": false, "error": "无法替换正式存档，临时文件已保留"}
    protect_autosave = false
    return {"ok": true, "path": ProjectSettings.localize_path(save_path)}

func _copy_checked(source: String, target: String) -> bool:
    var staged := target + ".tmp"
    if DirAccess.copy_absolute(source, staged) != OK or _read(staged).is_empty():
        return false
    return DirAccess.rename_absolute(staged, target) == OK

func load_state() -> Dictionary:
    var result:=load_state_from_paths(path, backup, temporary)
    if path==SAVE_PATH and not result.ok and not result.damaged:
        result=load_state_from_paths("user://demo_save.json","user://demo_save.backup.json","user://demo_save.tmp")
    return result

func load_state_from_paths(save_path: String, backup_path: String, temp_path := "") -> Dictionary:
    last_error=""
    var found := false
    for candidate in [save_path, temp_path, backup_path]:
        if candidate.is_empty() or not FileAccess.file_exists(candidate):
            continue
        found = true
        var loaded := _read(candidate)
        if loaded.is_empty():
            continue
        var message := ""
        if candidate != save_path:
            message = "正式存档异常，已从%s恢复。请手动保存。" % ("临时文件" if candidate == temp_path else "备份")
        protect_autosave = candidate != save_path
        return {"ok": true, "state": loaded, "source": candidate, "notice": message}
    protect_autosave = found
    return {"ok": false, "damaged": found, "error": (last_error if last_error!="" else "存档损坏或版本不兼容，自动保存已暂停。请检查存档后手动保存。") if found else "没有可用存档"}

func _read(source:String)->Dictionary:
    if not FileAccess.file_exists(source):
        return {}
    var parser:=JSON.new()
    if parser.parse(FileAccess.get_file_as_string(source))!=OK or not parser.data is Dictionary:
        return {}
    if registry!=null and (parser.data.get("content_packs",[])!=registry.content_lock or (parser.data.get("state") is Dictionary and parser.data.state.get("content_packs",[])!=registry.content_lock)):
        last_error="存档内容包缺失或不兼容，请恢复匹配的包及版本后继续。原存档已保留。"
        return {}
    return preload("res://scripts/core/save_codec.gd").new(registry).decode(parser.data,path)

func valid_state(loaded:Dictionary)->bool:
    return preload("res://scripts/core/state_schema.gd").new(registry).validate(loaded,path)
