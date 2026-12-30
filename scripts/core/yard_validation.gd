extends RefCounted

const Space = preload("res://scripts/core/yard_space.gd")

func positive(data: Dictionary, keys: Array, path: String, errors: Array) -> void:
    for k in keys:
        if typeof(data.get(k)) not in [TYPE_FLOAT,TYPE_INT] or not data[k] > 0:
            errors.append(path+"."+k+" must be positive")

func validate(registry, errors: Array) -> void:
    var doc: Dictionary = registry.get_document("explorations")
    var ai: Dictionary = registry.get_document("enemy_behaviors")
    var rules: Dictionary = registry.get_document("combat_rules")
    var art: Dictionary = registry.get_document("presentation")
    for key in ["combat_rules","presentation"]:
        if registry.get_document(key).get("version") != 1:
            errors.append(key+".version expected 1")
    positive(doc.settings,["crew_radius_px","grid_px","unlock_seconds","vision_m"],"explorations.settings",errors)
    if not doc.get("vision") is Dictionary:
        errors.append("explorations.vision missing")
        return
    var vision: Dictionary = doc.vision
    positive(vision,["fade_out_seconds","fade_in_seconds","blur_lod","memory_brightness","unknown_brightness"],"explorations.vision",errors)
    positive(ai,["sense_seconds","noise_m","step_m","step_stride_m","search_noise_m","occluded_noise","near_m","hold_seconds","revenge_seconds","search_seconds","stuck_seconds"],"enemy_behaviors",errors)
    var loot: Dictionary = registry.get_document("loot_tables")
    if ai.get("version") != 2 or ai.get("occluded_noise",1.0) > 1:
        errors.append("enemy_behaviors.version or occluded_noise invalid")
    if loot.get("version") != 2 or not loot.get("corpses") is Dictionary:
        errors.append("loot_tables.version or corpses invalid")
        return
    for kind in loot.corpses:
        var items = loot.corpses[kind]
        if registry.get_row("enemies",kind).is_empty() or not items is Dictionary or items.is_empty():
            errors.append("loot_tables.corpses."+kind+" invalid")
            continue
        for id in items:
            var resource: Dictionary = registry.get_row("resources",id)
            if resource.get("category","") not in ["consumable","material"] or not registry._positive_integer(items[id]) or items[id] > int(resource.stack_limit):
                errors.append("loot_tables.corpses."+kind+"."+id+" invalid")
    positive(rules,["protection_seconds","difficulty","reduction_cap"],"combat_rules",errors)
    if not errors.is_empty():
        return
    if vision.unknown_brightness >= vision.memory_brightness or vision.memory_brightness > 1 or vision.blur_lod > 6:
        errors.append("explorations.vision brightness or blur_lod invalid")
    if doc.settings.vision_m < float(registry.get_row("enemies","raider").attack_range_meters):
        errors.append("explorations.settings.vision_m must cover raider warnings")
    if rules.reduction_cap > 1 or rules.get("factions",{}).get("crew") != rules.get("factions",{}).get("turret") or rules.factions.get("crew") == rules.factions.get("enemy"):
        errors.append("combat_rules.reduction_cap or factions invalid")
    for effect in ["mark","cover","protection","injury","stun"]:
        if not rules.get("effects",{}).has(effect):
            errors.append("combat_rules.effects."+effect)
    for id in rules.get("spread",{}):
        if registry.get_row("weapons",id).is_empty() or not rules.spread[id] is Array or rules.spread[id].is_empty():
            errors.append("combat_rules.spread."+id)
    for id in registry.get_table("enemies"):
        var row: Dictionary = registry.get_row("enemies",id)
        var path: String = "enemy_behaviors.types."+id
        var b: Dictionary = ai.get("types",{}).get(id,{})
        if b.get("attack") != "reserved" and not loot.corpses.has(id):
            errors.append("loot_tables.corpses."+id+" missing")
        positive(b,["angle","sight_m","lock"],path,errors)
        if b.get("lock",1) >= 1 or b.get("angle",361) > 360:
            errors.append(path+".lock or angle invalid")
        for key in ["move_speed","damage","max_health"]:
            if float(row.get(key,"0")) <= 0:
                errors.append("enemies."+id+"."+key)
        if not registry.get_document("loot_tables").tables.has(row.loot_table_id):
            errors.append("enemies."+id+".loot_table_id")
        match b.get("attack"):
            "shot":
                positive(b,["speed_mps","min_m","max_m","retreat_hp","retreat_seconds","retreat_px"],path,errors)
                if b.get("min_m",0) > b.get("max_m",0) or b.get("max_m",0) > float(row.attack_range_meters) or b.get("retreat_hp",0) > 1:
                    errors.append(path+".range or retreat_hp")
            "pounce": positive(b,["speed_mps","miss_seconds"],path,errors)
            "reserved": positive(b,["blast_m"],path,errors)
            _: errors.append(path+".attack invalid")
    if art.get("directions") != ["E","SE","S","SW","W","NW","N","NE"] or not FileAccess.file_exists(art.get("sample","")):
        errors.append("presentation.directions or sample")
    if art.get("feet") != [64.0,100.0] or art.get("frame") != [128.0,128.0]:
        errors.append("presentation.feet or frame")
    positive(art.get("frames",{}),["idle","walk","aim","fire","search","hit","fall","rise"],"presentation.frames",errors)
    for id in ["track","lock","growl","fire","hit","step","pounce"]:
        if not preload("res://scripts/feedback_audio.gd").DURATIONS.has(art.get("sounds",{}).get(id,"")):
            errors.append("presentation.sounds."+id)
    if not errors.is_empty():
        return
    if doc.settings.grid_px < 1 or int(doc.settings.grid_px) != doc.settings.grid_px:
        errors.append("explorations.settings.grid_px invalid")
        return
    for id in doc.maps:
        check_map(doc.maps[id],doc.settings,ai,errors)

func valid_rect(a: Variant) -> bool:
    return a is Array and a.size() == 4 and a.all(func(v): return typeof(v) in [TYPE_INT,TYPE_FLOAT]) and a[0] < a[2] and a[1] < a[3]

func check_map(m: Dictionary, settings: Dictionary, ai: Dictionary, errors: Array) -> void:
    var ids := {}
    if not valid_rect(m.get("bounds")) or m.get("spawn_slots",[]).size() != 3 or m.get("encounter_groups",[]).size() != 4:
        errors.append("old_yard.bounds, spawn_slots or encounter_groups invalid")
        return
    var bounds := Space.rect(m.bounds)
    if not Rect2(0,0,m.width,m.height).encloses(bounds):
        errors.append("old_yard.bounds outside map")
    for k in ["extraction","claw_mark","spawn"]:
        positive(m.get(k,{}),["x","y"] if k == "spawn" else ["x","y","radius"],k,errors)
    for kind in ["solids","encounter_groups","spawn_slots","containers","enemies"]:
        if not m.get(kind) is Array or m[kind].is_empty():
            errors.append("old_yard."+kind+" missing")
            return
        for obj in m[kind]:
            var id: String = obj.get("id","")
            if id.is_empty() or ids.has(id):
                errors.append(kind+".id duplicate or empty "+id)
            ids[id] = true
            if kind in ["solids","encounter_groups"]:
                if not valid_rect(obj.get("rect")) or not bounds.grow(1).encloses(Space.rect(obj.rect)):
                    errors.append(id+".rect invalid")
            else:
                positive(obj if kind == "spawn_slots" else obj.get("position",{}),["x","y"],id+".position",errors)
    if not errors.is_empty():
        return
    var space := Space.new(m,settings)
    var area := 0.0
    var left := bounds.end.x
    for g in m.encounter_groups:
        var rect: Rect2 = space.zones[g.id]
        if m.get("risk_zones",{}).get(g.id) not in [1.0,2.0,3.0] or g.get("label","") == "":
            errors.append(g.id+".risk_zones or label invalid")
        for id in space.zones:
            if id != g.id and rect.intersects(space.zones[id]):
                errors.append(g.id+".rect overlaps "+id)
        area += rect.get_area()
        left = minf(left,rect.position.x)
    if left <= space.door.x+space.radius or area != (bounds.end.x+1-left)*(bounds.size.y+1):
        errors.append("old_yard.encounter_groups gap or unsafe boundary")
    var start := Space.point(m.spawn)
    var r: float = settings.crew_radius_px
    if start != Space.point(m.spawn_slots[0]):
        errors.append("spawn_slots.lead mismatch")
    for slot in m.spawn_slots:
        var p := Space.point(slot)
        if not space.safe(p) or not space.legal(p,r) or space.waypoint(p,Space.point(m.containers[0].position),r) == p:
            errors.append(slot.id+".spawn_slots unreachable")
    for box in m.containers:
        var p := Space.point(box.position)
        if not space.legal(p,r) or space.group(p) == "" or space.waypoint(start,p,r) == start:
            errors.append(box.id+".position unreachable")
    for e in m.enemies:
        var p := Space.point(e.position)
        if not space.legal(p,settings.enemy_radius_px) or space.group(p) != e.get("group") or ai.types[e.enemy_id].attack == "reserved":
            errors.append(e.id+".position or group invalid")
