extends RefCounted

const CONFIG_ROOT := "res://config_demo/"
const CSV_FILES := ["protagonists", "equipment", "resources", "train_car_types", "train_modules", "companions", "weapons", "enemies", "maps"]
const JSON_FILES := ["party_rules", "skills", "specialties", "initial_state", "loot_tables", "quests", "events", "routes", "explorations", "input_actions", "debug", "feedback", "combat_rules", "enemy_behaviors", "presentation", "train_rules", "station_offers", "recipes"]

var tables: Dictionary = {}
var documents: Dictionary = {}
var errors: Array[String] = []
var content_lock:Array=[]
var pack_errors:Array=[]

func load_all(pack_paths:Array=[]) -> bool:
    if not pack_paths.is_empty():
        return load_packs(pack_paths)
    content_lock=[]
    tables.clear()
    documents.clear()
    errors.clear()
    for table_name in CSV_FILES:
        _load_csv(table_name)
    for document_name in JSON_FILES:
        _load_json(document_name)
    return validate_all()

func validate_all()->bool:
    _validate_m1_contract()
    _validate_refits()
    _validate_m4_contract()
    _validate_feedback()
    _validate_controls()
    if errors.is_empty():
        preload("res://scripts/core/yard_validation.gd").new().validate(self, errors)
    if errors.is_empty():
        preload("res://scripts/core/crew_config_validator.gd").validate(self,errors)
    if errors.is_empty():
        preload("res://scripts/core/economy_validator.gd").validate_config(self, errors)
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
    _validate_rail_events()
    if not documents.has("explorations"):
        errors.append("M3 required document explorations is missing")
    else:
        for map_id in documents["explorations"].get("maps", {}):
            var exploration_map: Dictionary = documents["explorations"]["maps"][map_id]
            if not tables.get("maps", {}).has(map_id):
                errors.append("explorations.%s references missing map %s" % [map_id, map_id])
            for container in exploration_map.get("containers", []):
                for resource_id in container.get("rewards", {}):
                    if not tables.get("resources", {}).has(resource_id):
                        errors.append("explorations.%s container %s references missing resource %s" % [map_id, container.get("id", ""), resource_id])
                var required_companion: String = container.get("requires_companion_id", "")
                if not required_companion.is_empty() and not tables.get("companions", {}).has(required_companion):
                    errors.append("explorations.%s container %s requires missing companion %s" % [map_id, container.get("id", ""), required_companion])
            for enemy in exploration_map.get("enemies", []):
                if not tables.get("enemies", {}).has(enemy.get("enemy_id", "")):
                    errors.append("explorations.%s enemy %s references missing enemy %s" % [map_id, enemy.get("id", ""), enemy.get("enemy_id", "")])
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

func _validate_rail_events() -> void:
    var events: Dictionary = get_document("events").get("events", {})
    var routes: Dictionary = get_document("routes").get("routes", {})
    for id in routes:
        var event_id: String = routes[id].get("event_id", "")
        if event_id.is_empty():
            continue
        var event: Dictionary = events.get(event_id, {})
        if not event.get("options") is Array or event.options.is_empty():
            errors.append("routes.%s.event_id missing events.%s.options" % [id, event_id])
            continue
        if not event.get("display_name") is String or not event.get("description_text") is String:
            errors.append("events.%s.display_name or description_text missing" % event_id)
        var seen := {}
        for i in event.options.size():
            var option: Variant = event.options[i]
            var key := "events.%s.options[%d]" % [event_id, i]
            if not option is Dictionary or not option.get("id") is String or option.id.is_empty() or seen.has(option.id):
                errors.append(key + ".id invalid or duplicate")
                continue
            seen[option.id] = true
            if not option.get("display_name") is String or option.display_name.is_empty():
                errors.append(key + ".display_name missing")
            var member: Variant = option.get("requires_companion_id", "")
            if member != "" and not get_table("companions").has(member):
                errors.append(key + ".requires_companion_id unknown")
            if not _positive_integer(option.get("time_seconds")):
                errors.append(key + ".time_seconds must be positive")
            var damage: Variant = option.get("damage_rate", 0)
            if not (damage is float or damage is int) or not is_finite(damage) or damage < 0 or damage > 1:
                errors.append(key + ".damage_rate must be in [0,1]")
            var multiplier: Variant = option.get("fuel_multiplier", 1)
            if not (multiplier is float or multiplier is int) or not is_finite(multiplier) or multiplier < 1:
                errors.append(key + ".fuel_multiplier must be at least 1")
            if not option.get("costs") is Array:
                errors.append(key + ".costs must be an array")
                continue
            var resources := {}
            for j in option.costs.size():
                var cost: Variant = option.costs[j]
                var path := key + ".costs[%d]" % j
                if not cost is Dictionary or not get_table("resources").has(cost.get("resource_id")) or resources.has(cost.resource_id):
                    errors.append(path + ".resource_id unknown or duplicate")
                    continue
                resources[cost.resource_id] = true
                if cost.get("amount") != 0 and not _positive_integer(cost.get("amount")):
                    errors.append(path + ".amount must be a nonnegative integer")

func _validate_refits() -> void:
    var initial: Dictionary = get_document("initial_state").get("state", {})
    var rules: Variant = initial.get("rules")
    var rate: Variant = rules.get("module_remove_refund_rate") if rules is Dictionary else null
    if not (rate is float or rate is int) or not is_finite(rate) or rate < 0 or rate > 1:
        errors.append("initial_state.state.rules.module_remove_refund_rate must be in [0,1]")
    var slot_types := {}
    for id in get_table("train_car_types"):
        var car := get_row("train_car_types", id)
        var count := str(car.get("install_slots", ""))
        if not count.is_valid_int() or int(count) <= 0:
            errors.append("train_car_types.%s.install_slots must be a positive integer" % id)
        var slots := str(car.get("allowed_slot_types", "")).split(";", false)
        if slots.is_empty():
            errors.append("train_car_types.%s.allowed_slot_types is empty" % id)
        for slot in slots:
            slot_types[slot] = true
    for id in get_table("train_modules"):
        var module := get_row("train_modules", id)
        if not slot_types.has(module.get("slot_type")):
            errors.append("train_modules.%s.slot_type has no compatible car" % id)
        for field in ["install_cost_credit", "install_cost_scrap", "install_cost_parts"]:
            var value := str(module.get(field, ""))
            if not value.is_valid_int() or int(value) < 0:
                errors.append("train_modules.%s.%s must be a nonnegative integer" % [id, field])

func _is_number(value: Variant) -> bool:
    if value is int or value is float:
        return true
    return value is String and not value.is_empty() and value.is_valid_float()

func party_error(ids: Variant) -> String:
    if not ids is Array or ids.is_empty():
        return "至少保留一名队友"
    var limit := int(get_document("initial_state").party.max_active)
    if ids.size() > limit:
        return "最多出战 %d 人，请先让一名队友休整" % limit
    var seen := {}
    for id in ids:
        if not get_table("companions").has(id) or seen.has(id):
            return "无效或重复的队友 %s" % str(id)
        seen[id] = true
    return ""

func _positive_integer(value: Variant) -> bool:
    return (value is int or value is float) and value > 0 and value == floor(value)

func _validate_m4_contract() -> void:
    var doc := get_document("initial_state")
    var initial: Dictionary = doc.get("state", {})
    if doc.get("version") != 3 or initial.get("content_version") != 3:
        errors.append("initial_state.json.version / state.content_version expected 3")
    if get_document("quests").get("version") != 2:
        errors.append("quests.json.version expected 2")
    if get_document("explorations").get("version") != 7:
        errors.append("explorations.json.version expected 7")
    if not doc.get("party") is Dictionary:
        errors.append("initial_state.json.party missing or invalid")
        return
    var party: Dictionary = doc.party
    for field in ["max_active", "max_health", "extraction_heal"]:
        if not _positive_integer(party.get(field)):
            errors.append("initial_state.json.party.%s must be a positive integer" % field)
    if _positive_integer(party.get("max_active")):
        var reason := party_error(initial.get("active_companions"))
        if not reason.is_empty():
            errors.append("initial_state.json.state.active_companions " + reason)
    for id in get_table("companions"):
        var row := get_row("companions", id)
        for field in ["display_name", "combat_role", "job_bonus_type"]:
            if row.get(field, "").is_empty():
                errors.append("companions.csv.%s.%s missing" % [id, field])
        for field in ["job_bonus_value", "move_speed", "max_health"]:
            if not _is_number(row.get(field)) or float(row[field]) <= 0:
                errors.append("companions.csv.%s.%s must be positive" % [id, field])
        if not get_table("weapons").has(row.get("starting_weapon_id")):
            errors.append("companions.csv.%s.starting_weapon_id invalid" % id)
    if not get_document("quests").get("quests") is Dictionary:
        errors.append("quests.json.quests missing or invalid")
        return
    var quests: Dictionary = get_document("quests").quests
    for id in ["quest_departure", "quest_red_relay"]:
        if not quests.has(id):
            errors.append("quests.json.quests.%s missing" % id)
    for id in quests:
        var prefix := "quests.json.quests.%s" % id
        if String(id).is_empty() or not quests[id] is Dictionary:
            errors.append(prefix + " invalid quest")
            continue
        var quest: Dictionary = quests[id]
        for key in ["display_name", "title_text_id"]:
            if not quest.get(key) is String or quest[key].strip_edges().is_empty():
                errors.append(prefix + "." + key + " missing")
        for key in ["objectives", "rewards"]:
            if not quest.get(key) is Array or quest[key].is_empty():
                errors.append(prefix + "." + key + " missing")
                continue
            for i in quest[key].size():
                _validate_quest_item(quest[key][i], key, "%s.%s[%d]" % [prefix, key, i])
        if not quest.get("unlocks") is Array:
            errors.append(prefix + ".unlocks missing")
            continue
        for target in quest.unlocks:
            if not quests.has(target) or target == id or quest.unlocks.count(target) != 1:
                errors.append("%s.unlocks invalid %s" % [prefix, target])
    var starting: Variant = initial.get("quests")
    if not starting is Dictionary or starting.get("quest_departure") != {"status": "active"} or starting.has("quest_red_relay"):
        errors.append("initial_state.json.state.quests expected active quest_departure")
    var relay := get_row("maps", "red_relay")
    if relay.get("unlock_quest_id") != "quest_departure":
        errors.append("maps.csv.red_relay.unlock_quest_id expected quest_departure")
    if initial.get("unlocked_nodes", []).has("red_relay") or initial.get("unlocked_modules", []).has(relay.get("required_module_id")):
        errors.append("initial_state.json.state.unlocked_nodes / unlocked_modules bypass quest_departure")
    if quests.get("quest_departure") is Dictionary:
        var departure: Dictionary = quests.quest_departure
        if not departure.get("unlocks") is Array or not departure.unlocks.has("quest_red_relay"):
            errors.append("quests.json.quests.quest_departure.unlocks missing quest_red_relay")
        var grants_bench := false
        if departure.get("rewards") is Array:
            for reward in departure.rewards:
                if reward is Dictionary and reward.get("type") == "unlock_module" and reward.get("target_id") == relay.get("required_module_id"):
                    grants_bench = true
        if not grants_bench:
            errors.append("quests.json.quests.quest_departure.rewards must grant maps.csv.red_relay.required_module_id")
    if starting is Dictionary:
        for id in starting:
            if not quests.has(id):
                errors.append("initial_state.json.state.quests.%s invalid" % id)
    for table in ["maps", "train_modules"]:
        for id in get_table(table):
            var row := get_row(table, id)
            if row.get("unlock_quest_id", "") != "" and not quests.has(row.unlock_quest_id):
                errors.append("%s.csv.%s.unlock_quest_id invalid" % [table, id])
            var module_id: String = row.get("required_module_id", "")
            if module_id != "" and not get_table("train_modules").has(module_id):
                errors.append("maps.csv.%s.required_module_id invalid" % id)
    for field in ["unlock_quest_id", "required_module_id"]:
        if get_row("maps", "red_relay").get(field, "").is_empty():
            errors.append("maps.csv.red_relay.%s missing" % field)
    for id in get_document("explorations").get("maps", {}):
        var info: Dictionary = get_document("explorations").maps[id]
        if not info.get("scout_hint") is String or info.scout_hint.strip_edges().is_empty():
            errors.append("explorations.json.maps.%s.scout_hint missing" % id)
        var objective: String = info.get("objective_resource_id", "")
        if get_row("resources", objective).get("category") != "quest":
            errors.append("explorations.json.maps.%s.objective_resource_id invalid" % id)
        var found := false
        var seen := {}
        for box in info.get("containers", []):
            var key: String = box.get("id", "")
            if key.is_empty() or seen.has(key):
                errors.append("explorations.json.maps.%s.containers.id invalid %s" % [id, key])
            seen[key] = true
            if key == info.get("objective_container_id") and _positive_integer(box.get("rewards", {}).get(objective)):
                found = true
        if not found:
            errors.append("explorations.json.maps.%s.objective_container_id invalid reward source" % id)

func _validate_quest_item(item: Variant, key: String, path: String) -> void:
    var types := {"travel_to_node": "maps", "obtain_resource": "resources"}
    if key == "rewards":
        types = {"resource": "resources", "unlock_module": "train_modules"}
    if not item is Dictionary or not types.has(item.get("type")):
        errors.append(path + ".type invalid")
        return
    var table: String = types[item.type]
    if not get_table(table).has(item.get("target_id")):
        errors.append(path + ".target_id invalid " + str(item.get("target_id")))
    elif item.type == "obtain_resource" and _positive_integer(item.get("amount")) and item.amount > int(get_row(table, item.target_id).stack_limit):
        errors.append(path + ".amount exceeds stack limit")
    if item.type != "unlock_module" and not _positive_integer(item.get("amount")):
        errors.append(path + ".amount must be a positive integer")
    elif item.type == "travel_to_node" and item.amount != 1:
        errors.append(path + ".amount must be 1 for a visited node")

func label(id: String) -> String:
    return get_document("feedback").get("text", {}).get(id, id)

func describe_resources(items: Dictionary) -> String:
    var result: Array[String] = []
    for id in items:
        result.append("%s ×%d" % [get_row("resources", id).get("display_name", id), items[id]])
    return "  ".join(result)

func _validate_controls() -> void:
    var doc := get_document("input_actions")
    const Controls = preload("res://scripts/core/control_settings.gd")
    if doc.get("version") != 4 or not doc.get("actions") is Dictionary or not doc.get("commands") is Dictionary or not doc.get("defaults") is Dictionary or not doc.get("limits") is Dictionary:
        errors.append("input_actions.json version or sections invalid")
        return
    var limit: Variant = doc.limits.get("max_deadzone")
    for key in ["min_scale", "max_scale", "confirm_seconds", "min_subtitle", "max_subtitle"]:
        if not _positive_integer(doc.limits.get(key)):
            errors.append("input_actions.limits.%s invalid" % key)
            return
    var threshold: Variant = doc.limits.get("trigger_threshold")
    if not _positive_integer(limit) or limit >= 100 or not (threshold is float or threshold is int) or not is_finite(threshold) or threshold <= 0 or threshold >= 1:
        errors.append("input_actions.limits.max_deadzone or trigger_threshold invalid")
        return
    var keys := {}
    var pads := {}
    for id in Controls.ORDERS:
        var combo: Variant = doc.commands.get(id)
        if not combo is Array or combo.size() != 2 or not combo[0] is String or Controls._key(combo[0]) == KEY_NONE or not Controls.BUTTONS.has(combo[1]) or keys.has(combo[0]) or pads.has(combo[1]):
            errors.append("input_actions.commands.%s invalid or duplicate" % id)
            return
        keys[combo[0]] = true
        pads[combo[1]] = true
    if doc.commands.size() != Controls.ORDERS.size():
        errors.append("input_actions.commands unknown action")
        return
    var required := Controls.NAMES.keys() + ["cancel_aim", "aim", "pause", "command_modifier", "use_skill", "switch_companion_previous", "switch_companion_next"]
    for id in required:
        var pair: Variant = doc.actions.get(id)
        var path := "input_actions.actions.%s" % id
        if not pair is Array or pair.size() != (1 if id == "command_modifier" else 2):
            errors.append(path + " missing or incomplete")
            return
        for token in pair:
            if not token is String or (token not in ["MOUSE_POSITION", "JOY_AXIS_RIGHT"] and Controls.binding_event(token) == null) or keys.has(token):
                errors.append(path + " invalid or duplicate binding")
                return
            keys[token] = true
        if id in Controls.NAMES and (not Controls._allowed(id, 0, pair[0]) or (not id.begins_with("move_") and not Controls._allowed(id, 1, pair[1]))):
            errors.append(path + " invalid device")
        if id.begins_with("move_") and not pair[1].begins_with("JOY_AXIS_LEFT_"):
            errors.append(path + " expected left stick")
    if doc.actions.size() != required.size() or doc.actions.pause != ["ESCAPE", "JOY_BUTTON_START"] or doc.actions.aim != ["MOUSE_POSITION", "JOY_AXIS_RIGHT"] or doc.actions.command_modifier != ["JOY_AXIS_TRIGGER_LEFT"]:
        errors.append("input_actions.actions invalid pause, aim or command_modifier")
    var controls := Controls.new(doc)
    if not controls.valid(controls.values):
        errors.append("input_actions.defaults invalid settings")

func _validate_feedback() -> void:
    if get_row("train_modules", "radio_terminal").get("display_name", "").is_empty():
        errors.append("train_modules.csv.radio_terminal.display_name missing for relay outlook")
    var feedback := get_document("feedback")
    if feedback.get("version") != 2 or not feedback.get("text") is Dictionary:
        errors.append("feedback.json.version / text invalid")
        return
    for key in "objective prepare need_engineer event enter parts claim install open travel relay finish car damaged intact workbench loot found exit return extract search controls no_ammo hit kill out_of_range danger vitals missing_parts debug debug_exit debug_active debug_add debug_repair debug_unlock debug_reload debug_ok debug_blocked".split(" "):
        if not feedback.text.get(key) is String or feedback.text[key].strip_edges().is_empty():
            errors.append("feedback.json.text.%s missing" % key)
    var hero: Variant = feedback.get("protagonist")
    if not hero is Dictionary or not hero.get("id") is String or hero.id.is_empty() or not hero.get("name") is String or hero.name.is_empty() or get_table("companions").has(hero.id):
        errors.append("feedback.protagonist.id or name invalid")
        return
    if not feedback.get("dialogue") is Dictionary:
        errors.append("feedback.dialogue missing")
        return
    for id in ["workshop_visit", "yard_route", "bench_installed"]:
        var record: Variant = feedback.dialogue.get(id)
        if not record is Dictionary or not record.get("line") is String or record.line.strip_edges().is_empty():
            errors.append("feedback.dialogue.%s.line invalid" % id)
        elif record.get("speaker") != hero.id and not get_table("companions").has(record.get("speaker")):
            errors.append("feedback.dialogue.%s.speaker invalid" % id)
    for key in ["parts_gap", "refit_gap", "fuel_gap", "reinstall", "unread", "no_parts_here"]:
        if not feedback.text.get(key) is String or feedback.text[key].is_empty():
            errors.append("feedback.text.%s missing" % key)
    if not get_document("explorations").get("settings") is Dictionary:
        errors.append("explorations.json.settings missing or invalid")
        return
    var settings: Dictionary = get_document("explorations").settings
    for key in ["pixels_per_meter", "interaction_radius", "movement_scale", "projectile_speed_mps", "enemy_radius_px", "projectile_radius_px"]:
        if not (settings.get(key) is int or settings.get(key) is float) or not is_finite(settings[key]) or settings[key] <= 0:
            errors.append("explorations.json.settings.%s must be positive" % key)
    for id in get_table("weapons"):
        var weapon := get_row("weapons", id)
        if weapon.get("display_name", "").is_empty():
            errors.append("weapons.csv.%s.display_name missing for preparation" % id)
        for key in ["damage", "ammo_cost_per_shot"]:
            if not weapon.get(key, "").is_valid_int() or int(weapon[key]) <= 0:
                errors.append("weapons.csv.%s.%s must be a positive integer" % [id, key])
        for key in ["range_meters", "fire_interval_seconds"]:
            if not _is_number(weapon.get(key)) or not is_finite(float(weapon[key])) or float(weapon[key]) <= 0:
                errors.append("weapons.csv.%s.%s must be positive" % [id, key])
    for id in get_table("enemies"):
        var row := get_row("enemies", id)
        for key in ["warning_seconds", "attack_interval_seconds", "attack_range_meters"]:
            if not _is_number(row.get(key)) or float(row[key]) <= 0:
                errors.append("enemies.csv.%s.%s must be positive" % [id, key])
        if float(row.get("warning_seconds", 0)) > float(row.get("attack_interval_seconds", 0)):
            errors.append("enemies.csv.%s.warning_seconds exceeds attack interval" % id)
    var debug := get_document("debug")
    for key in ["development_mode", "allow_reload_config"]:
        if not debug.get(key) is bool:
            errors.append("debug.json.%s must be boolean" % key)
    if not debug.get("commands") is Dictionary:
        errors.append("debug.json.commands missing or invalid")
        return
    var commands: Dictionary = debug.commands
    if not _positive_integer(commands.get("add_resource_default_amount")):
        errors.append("debug.json.commands.add_resource_default_amount invalid")
    var repair: Variant = commands.get("restore_train_damage_rate")
    if not _is_number(repair) or float(repair) <= 0 or float(repair) > 1:
        errors.append("debug.json.commands.restore_train_damage_rate invalid")

func load_packs(paths:Array)->bool:
    var candidate=get_script().new()
    if not candidate.load_all():
        pack_errors=candidate.errors.duplicate()
        return false
    var result:Dictionary=preload("res://scripts/core/content_pack_loader.gd").apply(candidate,paths)
    if not result.ok:
        pack_errors=[result.error]
        return false
    if not candidate.validate_all():
        pack_errors=candidate.errors.duplicate()
        return false
    tables=candidate.tables
    documents=candidate.documents
    content_lock=JSON.parse_string(JSON.stringify(result.lock))
    pack_errors=[]
    errors=[]
    return true

func content_snapshot()->Dictionary:
    return {"tables":tables.duplicate(true),"documents":documents.duplicate(true),"lock":content_lock.duplicate(true)}

func row_snapshot(table:String,id:String)->Dictionary:
    return get_row(table,id).duplicate(true)
