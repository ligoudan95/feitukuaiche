extends RefCounted

static func number(v) -> bool:
    return (v is int or v is float) and is_finite(v)

static func whole(v) -> bool:
    return number(v) and v >= 0 and v == floor(v)

static func validate_config(db, errors: Array) -> void:
    var rules: Dictionary = db.get_document('train_rules')
    var offers: Dictionary = db.get_document('station_offers')
    var recipes: Dictionary = db.get_document('recipes')
    for name in ['train_rules','station_offers','recipes']:
        if db.get_document(name).get('version') != 1: errors.append(name+'.version must be 1')
    for key in ['locomotive_weight','fuel_capacity','traction_capacity','max_cars','damaged_scrap','tow_fee','debt_cap','rescue_ammo','trial_ammo','trial_parts','max_batch']:
        if not whole(rules.get(key)) or rules[key] <= 0: errors.append('train_rules.'+key+' must be positive integer')
    if not rules.get('condition') is Dictionary or not rules.get('repair') is Dictionary or not rules.get('available_modules') is Array:
        errors.append('train_rules.condition/repair/available_modules required')
        return
    for key in ['normal','severe','temporary']:
        if not number(rules.condition.get(key)) or rules.condition[key] <= 0 or rules.condition[key] > 1: errors.append('train_rules.condition.'+key+' out of range')
    if rules.condition.get('severe',1) >= rules.condition.get('normal',0): errors.append('train_rules.condition.severe must be below normal')
    for id in rules.repair:
        if db.get_row('resources',id).is_empty() or not whole(rules.repair[id]): errors.append('train_rules.repair.'+id+' invalid resource or amount')
    for id in rules.available_modules:
        if db.get_row('train_modules',id).is_empty(): errors.append('train_rules.available_modules.'+id+' missing')
    if db.get_row('maps',offers.get('station_id','')).is_empty(): errors.append('station_offers.station_id missing map')
    if db.get_row('train_car_types',offers.get('car_type_id','')).is_empty(): errors.append('station_offers.car_type_id missing car')
    if not whole(offers.get('fuel_price')) or offers.get('fuel_price',0) <= 0: errors.append('station_offers.fuel_price invalid')
    if not offers.get('medical') is Dictionary:
        errors.append('station_offers.medical required')
    else:
        for injury in ['well','light','heavy']:
            if not whole(offers.medical.get(injury)) or offers.medical.get(injury,0) <= 0: errors.append('station_offers.medical.'+injury+' invalid')
    for table in ['resources','equipment']:
        if not offers.get(table) is Dictionary:
            errors.append('station_offers.'+table+' required')
            continue
        for id in offers[table]:
            if db.get_row(table,id).is_empty(): errors.append('station_offers.'+table+'.'+id+' missing reference')
            if table == 'equipment' and not offers[table][id] is Dictionary:
                errors.append('station_offers.equipment.'+id+' must be object')
                continue
            var prices: Dictionary = offers[table][id] if table == 'equipment' else {'buy':offers[table][id],'sell':float(db.get_row(table,id).get('base_sell_price',0))}
            if not whole(prices.get('buy')) or not whole(prices.get('sell')) or prices.get('buy',0) <= prices.get('sell',0): errors.append('station_offers.'+table+'.'+id+' invalid price spread')
    if not recipes.get('recipes') is Dictionary or recipes.get('recipes',{}).is_empty():
        errors.append('recipes.recipes required')
        return
    for id in recipes.recipes:
        if not recipes.recipes[id] is Dictionary:
            errors.append('recipes.'+id+' must be object')
            continue
        var recipe: Dictionary = recipes.recipes[id]
        if db.get_row('train_modules',recipe.get('module_id','')).is_empty(): errors.append('recipes.'+id+'.module_id missing')
        for direction in ['input','output']:
            if not recipe.get(direction) is Dictionary or recipe[direction].is_empty():
                errors.append('recipes.'+id+'.'+direction+' required')
                continue
            for resource in recipe[direction]:
                if db.get_row('resources',resource).is_empty() or not whole(recipe[direction][resource]) or recipe[direction][resource] <= 0: errors.append('recipes.'+id+'.'+direction+'.'+resource+' invalid')
    for id in db.get_document('routes').routes:
        if not whole(db.get_document('routes').routes[id].get('base_fuel_cost')) or db.get_document('routes').routes[id].get('base_fuel_cost',0) <= 0: errors.append('routes.'+id+'.base_fuel_cost invalid')

static func valid_state(db, s: Dictionary) -> bool:
    if not s.has('economy'): return true
    var e = s.economy
    if not e is Dictionary or e.get('version') != 1: return false
    if not s.get('train') is Dictionary or not s.train.get('cars') is Array or not s.get('inventory') is Dictionary or not s.get('crew') is Dictionary: return false
    for key in ['sequence','debt','debt_half','batch']:
        if not whole(e.get(key)): return false
    if e.debt > db.get_document('train_rules').debt_cap or e.debt_half > 1: return false
    if e.has('aid_used') and not e.aid_used is bool: return false
    for key in ['commissioned','trial_used','rail_done']:
        if not e.get(key) is bool: return false
    for key in ['receipts','restricted','new_goods','voucher','jobs']:
        if not e.get(key) is Dictionary: return false
    for key in ['restricted','new_goods']:
        for id in e[key]:
            if db.get_row('resources',id).is_empty() or not whole(e[key][id]): return false
            if key == 'restricted' and e[key][id] > s.inventory.get(id,0): return false
    var assigned := []
    for role in ['workshop','intel','living']:
        if not e.jobs.get(role) is String: return false
        var worker: String = e.jobs[role]
        if worker != '' and (not s.crew.has(worker) or worker in assigned): return false
        if worker != '': assigned.append(worker)
    if e.has('power_order') and not e.power_order is Array: return false
    var ids := {}
    for car in s.train.cars:
        if not car.get('instance_id') is String or car.instance_id.is_empty() or ids.has(car.instance_id): return false
        ids[car.instance_id] = true
        if not car.get('running') is Array or not car.get('paid') is Dictionary or not number(car.get('fixed_batch')): return false
        if car.fixed_batch < -1 or car.fixed_batch != floor(car.fixed_batch): return false
        var config: Dictionary = db.get_row('train_car_types',car.get('car_type_id',''))
        if config.is_empty() or not car.get('installed_modules') is Array or car.installed_modules.size() > int(config.install_slots): return false
        for id in car.installed_modules:
            var definition: Dictionary = db.get_row('train_modules',id)
            if definition.is_empty() or definition.slot_type not in String(config.allowed_slot_types).split(';') or car.installed_modules.count(id) > 1: return false
        for id in car.paid:
            if id not in car.installed_modules or not car.paid[id] is Dictionary: return false
            for resource in car.paid[id]:
                if db.get_row('resources',resource).is_empty() or not whole(car.paid[id][resource]): return false
        for id in car.running:
            if id not in car.installed_modules or car.running.count(id) > 1: return false
    for id in e.receipts:
        var receipt = e.receipts[id]
        if not id is String or not id.begins_with('economy_') or not id.trim_prefix('economy_').is_valid_int() or int(id.trim_prefix('economy_')) < 1 or int(id.trim_prefix('economy_')) > e.sequence: return false
        if not receipt is Dictionary or not receipt.get('action') is String or not receipt.get('args') is Dictionary or not receipt.get('result') is Dictionary or receipt.result.get('ok') != true: return false
    if s.train.fuel_amount > db.get_document('train_rules').fuel_capacity: return false
    if not e.voucher.is_empty():
        if e.voucher.get('kind') not in ['ordinary','mission']: return false
        for key in ['fuel_left','fuel_used','ammo_given','ammo_left']:
            if not whole(e.voucher.get(key)): return false
        if e.voucher.ammo_left > e.voucher.ammo_given: return false
        if e.voucher.has('onward_estimate') and not whole(e.voucher.onward_estimate): return false
    return true
