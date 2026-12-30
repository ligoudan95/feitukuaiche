extends RefCounted

# Data only. This loader never instantiates scripts or resources from a pack.
const API = 1
const TABLES = ["resources", "weapons", "equipment"]
const MAX_BYTES = 1048576


static func enabled(path := "user://mods/enabled.json") -> Dictionary:
    if not FileAccess.file_exists(path):
        return {"ok": true, "paths": []}
    var input := FileAccess.open(path, FileAccess.READ)
    if input == null or input.get_length() > MAX_BYTES:
        return fail("启用清单过大或不可读")
    var parser := JSON.new()
    if parser.parse(input.get_as_text()) != OK or not parser.data is Dictionary:
        return fail("enabled.json 无效")
    var ids = parser.data.get("enabled")
    if not ids is Array:
        return fail("enabled 必须是包 ID 列表")
    var paths := []
    for id in ids:
        if not id is String or not valid_name(id) or id == "core":
            return fail("启用包 ID 无效")
        var file = "user://mods/" + id + "/manifest.json"
        if file in paths:
            return fail("重复启用包 " + id)
        paths.append(file)
    return {"ok": true, "paths": paths}


static func valid_name(id: String) -> bool:
    var pattern := RegEx.new()
    pattern.compile("^[a-z][a-z0-9_]{0,47}$")
    return pattern.search(id) != null


static func version(value: Variant) -> bool:
    if not value is String:
        return false
    var pattern := RegEx.new()
    pattern.compile("^[0-9]+[.][0-9]+[.][0-9]+$")
    return pattern.search(value) != null


static func fail(message: String) -> Dictionary:
    return {"ok": false, "error": "内容包 · " + message}


static func apply(data, paths: Array) -> Dictionary:
    var manifests := {}
    for path in paths:
        if not path is String or not path.ends_with(".json") or not FileAccess.file_exists(path):
            return fail("清单不存在 " + str(path))
        var file := FileAccess.open(path, FileAccess.READ)
        if file == null or file.get_length() > MAX_BYTES:
            return fail("清单过大或无法读取")
        var parser := JSON.new()
        if parser.parse(file.get_as_text()) != OK or not parser.data is Dictionary:
            return fail("JSON 无效 " + path)
        var m: Dictionary = parser.data
        var id = m.get("id")
        if not id is String or not valid_name(id) or id == "core" or manifests.has(id):
            return fail("包 ID 无效或重复")
        if id.contains(".") or id.contains("..") or id.contains("/") or id.contains("\\") or id.contains(":"):
            return fail("包 ID 不能包含路径符号")
        if m.keys().any(
            func(k): return k not in ["schema", "api", "id", "version", "requires", "overrides", "tables"]
        ):
            return fail(id + " 存在未支持字段")
        if m.get("schema") != 1 or m.get("api") != API or not version(m.get("version")):
            return fail(id + " 版本不兼容")
        if (
            not m.get("requires", {}) is Dictionary
            or not m.get("overrides", []) is Array
            or not m.get("tables") is Dictionary
        ):
            return fail(id + " 段结构无效")
        manifests[id] = m
    var ordered := []
    var pending: Array = manifests.keys()
    pending.sort()
    while not pending.is_empty():
        var progress := false
        for id in pending.duplicate():
            var dependencies: Dictionary = manifests[id].get("requires", {})
            var ready := true
            for other in dependencies:
                if not manifests.has(other) or dependencies[other] != manifests[other].version:
                    return fail(id + " 缺少匹配依赖 " + str(other))
                if other not in ordered:
                    ready = false
            if ready:
                ordered.append(id)
                pending.erase(id)
                progress = true
        if not progress:
            return fail("依赖存在循环")
    var lock := []
    var writers := {}
    for id in ordered:
        var m: Dictionary = manifests[id]
        var declared: Array = m.get("overrides", [])
        var unique := {}
        for entry in declared:
            if not entry is String or unique.has(entry):
                return fail(id + " 覆盖声明无效")
            unique[entry] = true
        var used := []
        var seen := {}
        for table in m.tables:
            if table not in TABLES or not m.tables[table] is Array:
                return fail(id + " 不支持表 " + str(table))
            for entry in m.tables[table]:
                if (
                    not entry is Dictionary
                    or entry.keys().any(func(k): return k not in ["id", "extends", "fields"])
                ):
                    return fail(id + " 条目无效")
                var key = entry.get("id")
                var parent = entry.get("extends")
                var fields = entry.get("fields")
                if not key is String or not parent is String or not fields is Dictionary or fields.has("id"):
                    return fail(id + " 条目字段无效")
                if ":" in parent:
                    var parent_owner = parent.get_slice(":", 0)
                    if parent_owner != id and not m.get("requires", {}).has(parent_owner):
                        return fail(id + " 继承其他包须声明依赖")
                if not data.tables[table].has(parent):
                    return fail(id + " 继承对象不存在 " + parent)
                var target = table + "/" + key
                if seen.has(target):
                    return fail(id + " 重复定义 " + target)
                seen[target] = true
                if writers.has(target) and not m.get("requires", {}).has(writers[target]):
                    return fail(id + " 与 " + str(writers[target]) + " 修改同一对象，须声明依赖")
                var exists: bool = data.tables[table].has(key)
                if exists:
                    if target not in declared:
                        return fail(id + " 未声明覆盖 " + target)
                    var owner = key.get_slice(":", 0) if ":" in key else "core"
                    if owner not in [id, "core"] and not m.get("requires", {}).has(owner):
                        return fail(id + " 覆盖其他包须声明依赖")
                    used.append(target)
                elif not key.begins_with(id + ":") or not valid_name(key.trim_prefix(id + ":")):
                    return fail(id + " 新 ID 必须使用包命名空间")
                var row: Dictionary = data.tables[table][parent].duplicate(true)
                for field in fields:
                    var value = fields[field]
                    if not row.has(field) or typeof(value) not in [TYPE_STRING, TYPE_FLOAT, TYPE_INT]:
                        return fail(target + " 未知字段或类型 " + str(field))
                    if typeof(value) in [TYPE_FLOAT, TYPE_INT] and not is_finite(value):
                        return fail(target + " 非有限数值")
                    row[field] = (
                        str(int(value))
                        if typeof(value) in [TYPE_FLOAT, TYPE_INT] and value == floor(value)
                        else str(value)
                    )
                row.id = key
                var issue := check_row(table, row, data)
                if issue != "":
                    return fail(target + " " + issue)
                data.tables[table][key] = row
                writers[target] = id
        if used.size() != declared.size() or declared.any(func(k): return k not in used):
            return fail(id + " 覆盖声明未使用")
        lock.append({"id": id, "version": m.version, "api": API, "digest": canonical(m).sha256_text()})
    return {"ok": true, "lock": lock}


static func check_row(table: String, row: Dictionary, data) -> String:
    if row.get("display_name", "").strip_edges().is_empty():
        return "缺名称"
    var positive_fields = {
        "resources": ["stack_limit"],
        "weapons":
        [
            "damage",
            "fire_interval_seconds",
            "range_meters",
            "magazine_size",
            "reload_seconds",
            "ammo_cost_per_shot",
            "move_speed_multiplier"
        ],
        "equipment": ["mass_grams", "speed"]
    }
    for field in positive_fields[table]:
        if (
            not str(row.get(field)).is_valid_float()
            or not is_finite(float(row[field]))
            or float(row[field]) <= 0
        ):
            return field + " 必须是正有限数"
    if table == "resources":
        for field in ["unit_weight", "base_sell_price"]:
            if (
                not str(row.get(field)).is_valid_float()
                or not is_finite(float(row[field]))
                or float(row[field]) < 0
            ):
                return field + " 必须非负"
        if row.category not in ["material", "consumable", "quest", "currency"]:
            return "未知资源分类"
        if row.category in ["material", "consumable"] and float(row.unit_weight) <= 0:
            return "普通资源重量须大于零"
        if not str(row.stack_limit).is_valid_int():
            return "堆叠须为整数"
    if table == "weapons":
        for field in ["damage", "magazine_size", "ammo_cost_per_shot"]:
            if not str(row[field]).is_valid_int():
                return field + " 须为整数"
        if int(row.magazine_size) < int(row.ammo_cost_per_shot):
            return "单发费用超过弹匣"
    return ""


static func canonical(value) -> String:
    if value is Dictionary:
        var keys: Array = value.keys()
        keys.sort()
        var pairs := PackedStringArray()
        for key in keys:
            pairs.append(canonical(str(key)) + ":" + canonical(value[key]))
        return "{" + ",".join(pairs) + "}"
    if value is Array:
        var values := PackedStringArray()
        for item in value:
            values.append(canonical(item))
        return "[" + ",".join(values) + "]"
    if value is String:
        return JSON.stringify(value)
    if typeof(value) in [TYPE_INT, TYPE_FLOAT]:
        return str(int(value)) if float(value) == float(int(value)) else str(value)
    return JSON.stringify(value)
