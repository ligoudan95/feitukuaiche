extends RefCounted

# Shared economic state and pure mass/availability calculations.
static func initialize(db, s: Dictionary) -> void:
    var legacy := not s.has('economy')
    if legacy:
        s.economy = {'version':1, 'sequence':0, 'receipts':{}, 'commissioned':false, 'trial_used':false, 'restricted':{}, 'debt':0, 'debt_half':0, 'voucher':{}, 'batch':0, 'new_goods':{}, 'rail_done':not s.get('travel_history', []).is_empty(), 'aid_used':false, 'jobs':{'workshop':'engineer_mai','intel':'scout_ren','living':'medic_su'}}
    for i in s.train.cars.size():
        var car: Dictionary = s.train.cars[i]
        if not car.has('instance_id'):
            car.instance_id = 'car_%d' % (i+1)
            car.running = car.installed_modules.duplicate()
            car.paid = {}
            car.fixed_batch = -1
    if legacy and s.unlocked_nodes.has('red_relay'):
        s.economy.commissioned = true

static func mass(db, s: Dictionary) -> Dictionary:
    var capacity := 0.0
    var body := 0.0
    var stock := 0.0
    var worn := {}
    for person in s.get('crew', {}).values():
        for slot in ['weapon','armor','tool']:
            worn[person.get(slot, '')] = true
    for car in s.train.cars:
        var row: Dictionary = db.get_row('train_car_types',car.car_type_id)
        body += float(row.base_weight)
        capacity += float(row.base_capacity)
        for id in car.installed_modules:
            var module: Dictionary = db.get_row('train_modules',id)
            body += float(module.weight)
            capacity += float(module.capacity_bonus)
    for id in s.inventory:
        var row: Dictionary = db.get_row('resources',id)
        if row.get('category') != 'quest':
            stock += int(s.inventory[id]) * float(row.get('unit_weight',0))
    for key in s.get('gear', {}):
        var weight := float(db.get_row('equipment',s.gear[key].type).get('mass_grams',0))/1000.0
        if not worn.has(key):
            stock += weight
    var carried := 0.0
    for key in s.get('gear', {}):
        if worn.has(key):
            carried += float(db.get_row('equipment',s.gear[key].type).get('mass_grams',0))/1000.0
    return {'capacity':capacity,'warehouse':stock,'towed':body+stock+carried,'transport':body+stock+carried+float(db.get_document('train_rules').locomotive_weight)}

static func fits(db, s: Dictionary) -> String:
    var m := mass(db,s)
    if m.warehouse > m.capacity + 0.000001:
        return '仓容不足，请整理普通物资'
    if m.towed > float(db.get_document('train_rules').traction_capacity) + 0.000001:
        return '超过牵引上限，请减载'
    return ''

static func reserve(db, s: Dictionary) -> Dictionary:
    var out := {}
    var economy: Dictionary = s.get('economy', {})
    var installed := false
    for car in s.train.cars:
        installed = installed or car.installed_modules.has('disassembly_bench')
    if not installed:
        var row: Dictionary = db.get_row('train_modules','disassembly_bench')
        out = {'credit':int(row.install_cost_credit),'scrap':int(row.install_cost_scrap),'mechanical_part':int(row.install_cost_parts)}
    if s.quests.quest_departure.status != 'claimed':
        for goal in db.get_document('quests').quests.quest_departure.objectives:
            if goal.target_id == 'mechanical_part':
                out.mechanical_part = maxi(int(out.get('mechanical_part',0)),mini(int(s.inventory.mechanical_part),int(goal.amount)))
    elif s.current_node_id != 'red_relay':
        var settings: Dictionary = db.get_document('routes').settings
        var routes: Dictionary = db.get_document('routes').routes
        var multiplier: float = 1.0+mass(db,s).transport/float(settings.weight_reference)*float(settings.weight_fuel_rate)
        var needed := ceili(float(routes.old_yard_to_red_relay.base_fuel_cost)*multiplier)
        if s.current_node_id == 'ash_station': needed += ceili(float(routes.ash_to_old_yard.base_fuel_cost)*multiplier)
        var fuel_gap := maxi(0,needed-int(s.train.fuel_amount))
        if economy.get('voucher',{}).get('kind') == 'mission':
            fuel_gap = 0
        out.credit = int(out.get('credit',0))+fuel_gap*int(db.get_document('station_offers').fuel_price)
    return out

static func available(db, s: Dictionary, id: String, protect := true) -> int:
    var count := int(s.inventory.get(id,0))-int(s.get('economy',{}).get('restricted',{}).get(id,0))
    if protect:
        count -= int(reserve(db,s).get(id,0))
    return maxi(0,count)

static func job(db, s: Dictionary, role: String) -> String:
    var id: String = s.get('economy',{}).get('jobs',{}).get(role,'')
    if id.is_empty() or not s.get('crew',{}).has(id) or s.crew[id].injury == 'heavy' or not s.get('exploration',{}).is_empty():
        return ''
    if role == 'workshop':
        var works := false
        for car in s.train.cars:
            works = works or (car.car_type_id == 'workshop' and float(car.condition) >= float(db.get_document('train_rules').condition.severe))
        if not works:
            return ''
    return id

static func reconcile_power(db, s: Dictionary) -> void:
    var power := 0.0
    var targets: Array = []
    for car in s.train.cars:
        if float(car.condition) >= float(db.get_document('train_rules').condition.severe):
            power += float(db.get_row('train_car_types',car.car_type_id).power_output)
        for id in car.get('running',[]):
            targets.append({'car':car,'module':id})
    if s.economy.commissioned:
        targets.sort_custom(func(a,b):return a.module == 'disassembly_bench' and b.module != 'disassembly_bench')
    for item in targets:
        var cost := float(db.get_row('train_modules',item.module).power_draw)
        if float(item.car.condition) < float(db.get_document('train_rules').condition.severe) or cost > power:
            item.car.running.erase(item.module)
        else:
            power -= cost

static func sale_income(s: Dictionary, income: int) -> int:
    if int(s.economy.debt) <= 0:
        s.economy.debt_half = 0
        return income
    var halves := income+int(s.economy.debt_half)
    var payment := mini(int(s.economy.debt),floori(halves/2.0))
    s.economy.debt -= payment
    s.economy.debt_half = halves%2 if s.economy.debt > 0 else 0
    return income-payment
