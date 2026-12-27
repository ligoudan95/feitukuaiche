extends RefCounted

const CONFIG_ROOT := "res://config_demo/"
const CSV_FILES := ["resources", "train_car_types", "train_modules", "companions", "weapons", "enemies", "maps"]
const JSON_FILES := ["initial_state", "loot_tables", "quests", "events", "routes", "input_actions", "debug"]

var tables: Dictionary = {}
var documents: Dictionary = {}
var errors: Array[String] = []

func load_all() -> bool:
    tables.clear()
    documents.clear()
    errors.clear()
    for table_name in CSV_FILES:
        _load_csv(table_name)
    for document_name in JSON_FILES:
        _load_json(document_name)
    _validate_m1_contract()
    return errors.is_empty()

func get_row(table_name: String, row_id: String) -> Dictionary:
    return tables.get(table_name, {}).get(row_id, {})

func get_table(table_name: String) -> Dictionary:
    return tables.get(table_name, {})

func get_document(document_name: String) -> Dictionary:
    return documents.get(document_name, {})

func get_errors() -> Array[String]:
    return errors.duplicate()

func _load_csv(table_name: String) -> void:
    var path := CONFIG_ROOT + table_name + ".csv"
    if not FileAccess.file_exists(path):
        errors.append("%s missing file" % path)
        return
    var file := FileAccess.open(path, FileAccess.READ)
    if file == null:
        errors.append("%s cannot open" % path)
        return
    var headers := _parse_csv_line(file.get_line())
    var table: Dictionary = {}
    var line_number := 1
    while not file.eof_reached():
        line_number += 1
        var line := file.get_line()
        if line.strip_edges().is_empty():
            continue
        var values := _parse_csv_line(line)
        if values.size() != headers.size():
            errors.append("%s line %d field count %d expected %d" % [path, line_number, values.size(), headers.size()])
            continue
        var row: Dictionary = {}
        for index in headers.size():
            row[headers[index]] = values[index]
        var row_id: String = row.get("id", "")
        if row_id.is_empty():
            errors.append("%s line %d missing id" % [path, line_number])
        elif table.has(row_id):
            errors.append("%s duplicate id %s at line %d" % [path, row_id, line_number])
        else:
            table[row_id] = row
    tables[table_name] = table

func _load_json(document_name: String) -> void:
    var path := CONFIG_ROOT + document_name + ".json"
    if not FileAccess.file_exists(path):
        errors.append("%s missing file" % path)
        return
    var file := FileAccess.open(path, FileAccess.READ)
    if file == null:
        errors.append("%s cannot open" % path)
        return
    var parsed = JSON.parse_string(file.get_as_text())
    if not (parsed is Dictionary):
        errors.append("%s invalid JSON object" % path)
        return
    documents[document_name] = parsed

func _parse_csv_line(line: String) -> Array[String]:
    var values: Array[String] = []
    var current := ""
    var quoted := false
    var index := 0
    while index < line.length():
        var character := line[index]
        if character == '"':
            if quoted and index + 1 < line.length() and line[index + 1] == '"':
                current += '"'
                index += 1
            else:
                quoted = not quoted
        elif character == ',' and not quoted:
            values.append(current.strip_edges())
            current = ""
        else:
            current += character
        index += 1
    values.append(current.strip_edges())
    return values

func _validate_m1_contract() -> void:
    for table_name in ["resources", "train_car_types", "train_modules"]:
        if not tables.has(table_name) or tables[table_name].is_empty():
            errors.append("M1 required table %s is empty" % table_name)
    if not documents.has("initial_state"):
        errors.append("M1 required document initial_state is missing")
    if not documents.has("routes"):
        errors.append("M2 required document routes is missing")
    else:
        for route_id in documents["routes"].get("routes", {}):
            var route: Dictionary = documents["routes"]["routes"][route_id]
            if not tables.get("maps", {}).has(route.get("from_node", "")):
                errors.append("routes.%s.from_node references missing map %s" % [route_id, route.get("from_node", "")])
            if not tables.get("maps", {}).has(route.get("to_node", "")):
                errors.append("routes.%s.to_node references missing map %s" % [route_id, route.get("to_node", "")])
            var event_id: String = route.get("event_id", "")
            if not event_id.is_empty() and not documents.get("events", {}).get("events", {}).has(event_id):
                errors.append("routes.%s.event_id references missing event %s" % [route_id, event_id])
    for event_id in documents.get("events", {}).get("events", {}):
        var event: Dictionary = documents["events"]["events"][event_id]
        for option in event.get("options", []):
            var companion_id: String = option.get("requires_companion_id", "")
            if not companion_id.is_empty() and not tables.get("companions", {}).has(companion_id):
                errors.append("events.%s option %s requires missing companion %s" % [event_id, option.get("id", ""), companion_id])
            for cost in option.get("costs", []):
                var resource_id: String = cost.get("resource_id", "")
                if not tables.get("resources", {}).has(resource_id):
                    errors.append("events.%s option %s references missing resource %s" % [event_id, option.get("id", ""), resource_id])
    for row_id in tables.get("train_car_types", {}):
        var row: Dictionary = tables["train_car_types"][row_id]
        for field in ["base_structure", "base_weight", "base_capacity", "install_slots", "power_output", "base_cost_credit"]:
            if not _is_number(row.get(field, "")):
                errors.append("train_car_types.%s.%s must be numeric" % [row_id, field])
    for row_id in tables.get("train_modules", {}):
        var row: Dictionary = tables["train_modules"][row_id]
        for field in ["weight", "power_draw", "structure_bonus", "capacity_bonus", "travel_fuel_multiplier", "repair_cost_scrap", "repair_cost_parts", "install_cost_credit", "install_cost_scrap", "install_cost_parts"]:
            if not _is_number(row.get(field, "")):
                errors.append("train_modules.%s.%s must be numeric" % [row_id, field])

func _is_number(value: Variant) -> bool:
    if value is int or value is float:
        return true
    return value is String and not value.is_empty() and value.is_valid_float()
