extends RefCounted
const Policy = preload('res://scripts/core/economy_policy.gd')
const Tx = preload('res://scripts/core/transaction_service.gd')
var db
var state: Dictionary

func setup(data, current: Dictionary) -> void:
    db = data
    state = current
    Policy.initialize(db,state)

func preview(action: String, args: Dictionary = {}) -> Dictionary:
    var candidate: Dictionary = state.duplicate(true)
    var result := _apply(candidate,action,args)
    var delta := {}
    for id in state.inventory:
        var change := int(candidate.inventory[id])-int(state.inventory[id])
        if change != 0:
            delta[id] = change
    return {'ok':result.ok,'error':result.get('error',''),'action':action,'args':args.duplicate(true),'operation_id':'economy_%d' % (int(state.economy.sequence)+1),'expected':_snapshot(state),'delta':delta,'mass':Policy.mass(db,candidate),'result':result}

func commit(quote: Dictionary) -> Dictionary:
    if not quote.get('operation_id') is String or not quote.get('action') is String or not quote.get('args') is Dictionary:
        return _fail('经营报价无效')
    var id: String = quote.operation_id
    if state.economy.receipts.has(id):
        var receipt: Dictionary = state.economy.receipts[id]
        if receipt.action != quote.action or JSON.parse_string(JSON.stringify(receipt.args)) != JSON.parse_string(JSON.stringify(quote.args)):
            return _fail('操作编号已用于其他请求')
        return receipt.result.duplicate(true)
    if not quote.get('ok',false) or quote.get('expected') != _snapshot(state):
        return _fail('状态已变化，请重新报价')
    if quote != preview(quote.action,quote.args):
        return _fail('报价内容已变化，请重新报价')
    return Tx.execute(state,id,['economy','inventory','train','crew','growth','gear','current_node_id','visited_nodes','visit','yard_corpses','last_exploration_result'],func(candidate):
        var result := _apply(candidate,quote.action,quote.args)
        if result.ok:
            candidate.economy.sequence += 1
            result.operation_id = id
            candidate.economy.receipts[id] = {'action':quote.action,'args':quote.args.duplicate(true),'result':result.duplicate(true)}
        return result)

func _snapshot(s: Dictionary) -> Dictionary:
    var out := s.duplicate(true)
    out.erase('economy')
    out.economy = s.economy.duplicate(true)
    out.economy.erase('receipts')
    return out

func _fail(message: String) -> Dictionary:
    return {'ok':false,'error':message}

func _pay(s: Dictionary, costs: Dictionary, protect := true) -> String:
    for id in costs:
        if Policy.available(db,s,id,protect) < int(costs[id]):
            return '缺少可用%s，请检查主线预留及受限物资' % db.get_row('resources',id).get('display_name',id)
    for id in costs:
        s.inventory[id] -= int(costs[id])
        s.economy.new_goods[id] = maxi(0,int(s.economy.new_goods.get(id,0))-int(costs[id]))
    return ''

func _gain(s: Dictionary, amounts: Dictionary, enforce_capacity := true) -> String:
    for id in amounts:
        var row: Dictionary = db.get_row('resources',id)
        var count := int(s.inventory.get(id,0))+int(amounts[id])
        if row.is_empty() or count < 0 or count > int(row.stack_limit):
            return '产物或返料超过堆叠上限'
        s.inventory[id] = count
    return Policy.fits(db,s) if enforce_capacity else ''

func _apply(s: Dictionary, action: String, args: Dictionary) -> Dictionary:
    if not s.pending_travel.is_empty() or not s.get('exploration',{}).is_empty() or not s.get('pending_settlement',{}).is_empty() or s.get('last_exploration_result',{}).get('report',{}).get('unread',false):
        return _fail('请先完成行程、探索或查看结算')
    var rules: Dictionary = db.get_document('train_rules')
    var offers: Dictionary = db.get_document('station_offers')
    var station: bool = s.current_node_id == offers.station_id
    if action in ['buy','sell','fuel','equipment_buy','equipment_sell','car_buy','medical','loan','return_loan','rescue','mission_ticket'] and not station:
        return _fail('请返回灰烬站站台办理')
    if not args.get('amount',1) is int and not (args.get('amount',1) is float and args.get('amount') == floor(args.get('amount'))): return _fail('数量必须为整数')
    var amount := int(args.get('amount',1))
    if amount < 1 or amount > int(rules.max_batch):
        return _fail('数量超出可办理范围')
    var id := String(args.get('id',''))
    var error := ''
    var result := {'ok':true}
    match action:
        'buy':
            if not offers.resources.has(id): return _fail('站台没有该商品')
            error = _pay(s,{'credit':int(offers.resources[id])*amount})
            if error.is_empty(): error = _gain(s,{id:amount})
        'sell','discard':
            var row: Dictionary = db.get_row('resources',id)
            if row.is_empty() or row.get('category') in ['quest','currency'] or amount > Policy.available(db,s,id):
                return _fail('可用普通物资不足，任务或受限物资不能处理')
            error = _pay(s,{id:amount})
            if error.is_empty() and action == 'sell':
                error = _gain(s,{'credit':Policy.sale_income(s,int(row.base_sell_price)*amount)},false)
        'fuel':
            if int(s.train.fuel_amount)+amount > int(rules.fuel_capacity): return _fail('超过油箱容量')
            # Reserved fuel money may pay for fuel, while first-install money stays protected.
            var install_credit := 0
            if not _installed(s,'disassembly_bench'):
                install_credit = int(db.get_row('train_modules','disassembly_bench').install_cost_credit)
            if int(s.inventory.credit)-install_credit < int(offers.fuel_price)*amount: return _fail('购油余额不足')
            error = _pay(s,{'credit':int(offers.fuel_price)*amount},false)
            if error.is_empty(): s.train.fuel_amount += amount
        'equipment_buy':
            if not offers.equipment.has(id): return _fail('装备尚未出售')
            error = _pay(s,{'credit':int(offers.equipment[id].buy)})
            if error.is_empty():
                s.gear['shop_%d' % (int(s.economy.sequence)+1)] = {'type':id,'bound':'','source':'shop'}
                error = Policy.fits(db,s)
        'equipment_sell':
            var gear: Dictionary = s.gear.get(id,{})
            if gear.is_empty() or gear.bound != '' or gear.source != 'shop' or not offers.equipment.has(gear.type): return _fail('绑定、借用及测试装备不可卖')
            for person in s.crew.values():
                for slot in ['weapon','armor','tool']:
                    if person[slot] == id: return _fail('请先卸下装备')
            s.gear.erase(id)
            error = _gain(s,{'credit':Policy.sale_income(s,int(offers.equipment[gear.type].sell))},false)
        'car_buy':
            if s.train.cars.size() >= int(rules.max_cars): return _fail('追加货厢位已占用')
            var car_type: String = offers.car_type_id
            error = _pay(s,{'credit':int(db.get_row('train_car_types',car_type).base_cost_credit)})
            if error.is_empty():
                s.train.cars.append({'instance_id':'car_%d' % (s.train.cars.size()+1),'car_type_id':car_type,'condition':1.0,'installed_modules':[],'running':[],'paid':{},'fixed_batch':-1})
                error = Policy.fits(db,s)
        'medical':
            if not s.crew.has(id): return _fail('角色不存在')
            error = _pay(s,{'credit':int(offers.medical[s.crew[id].injury])})
            if error.is_empty():
                s.crew[id].injury = 'well'
                s.crew[id].health = int(db.get_row('protagonists' if id == s.protagonist_id else 'companions',id).max_health)
        'loan':
            if s.gear.has('loan_pick'): return _fail('借用工具已在车上')
            s.gear.loan_pick = {'type':'loan_pick','bound':s.protagonist_id,'source':'loan'}
            error = Policy.fits(db,s)
        'return_loan':
            if not s.gear.has('loan_pick'): return _fail('没有借用工具')
            for person in s.crew.values():
                if person.tool == 'loan_pick': person.tool = ''
            s.gear.erase('loan_pick')
        'specialty':
            if not s.growth.unlocked or id not in ['fast','recycle']: return _fail('专长尚未解锁或选项无效')
            s.growth.choice = id
        'job':
            var role := String(args.get('role',''))
            if not s.economy.jobs.has(role) or (id != '' and not s.crew.has(id)): return _fail('岗位或角色不存在')
            for old in s.economy.jobs:
                if s.economy.jobs[old] == id: s.economy.jobs[old] = ''
            s.economy.jobs[role] = id
        'workshop_aid':
            if s.economy.get('aid_used',false) or s.quests.quest_departure.status != 'claimed' or _installed(s,'disassembly_bench'):
                return _fail('工坊援助资格不足或已使用')
            var inventory = preload('res://scripts/core/inventory_service.gd').new()
            inventory.setup(db,s)
            var train = preload('res://scripts/core/train_service.gd').new()
            train.setup(db,inventory,s)
            var index := -1
            for i in s.train.cars.size():
                if s.train.cars[i].instance_id == args.get('car_id'): index = i
            if index < 0: return _fail('请选择工坊实例')
            var costs: Dictionary = train.get_module_cost('disassembly_bench')
            var supplied := {}
            for resource in costs:
                var available := int(s.inventory.get(resource,0))
                supplied[resource] = maxi(0,int(costs[resource])-available)
                s.inventory[resource] += int(supplied[resource])
            if supplied.values().all(func(value):return value == 0): return _fail('装台材料足够，无需援助')
            var installed: Dictionary = train.install_module(index,'disassembly_bench')
            if not installed.ok: return installed
            for resource in costs:
                s.train.cars[index].paid.disassembly_bench[resource] = maxi(0,int(s.train.cars[index].paid.disassembly_bench.get(resource,0))-int(supplied[resource]))
            s.economy.aid_used = true
            result.aid = supplied
        'refit':
            var inventory = preload('res://scripts/core/inventory_service.gd').new()
            inventory.setup(db,s)
            var train = preload('res://scripts/core/train_service.gd').new()
            train.setup(db,inventory,s)
            var index := -1
            for i in s.train.cars.size():
                if s.train.cars[i].instance_id == args.get('car_id'): index = i
            if index < 0: return _fail('车厢实例不存在')
            return train.remove_module(index,id) if args.get('removing',false) else train.install_module(index,id)
        'power','repair','station_repair','temporary','commission','trial','craft':
            return _workshop(s,action,args)
        'salvage_parts':
            if s.current_node_id != 'old_yard' or s.quests.quest_departure.status == 'claimed' or int(s.inventory.railway_map) <= 0: return _fail('当前没有寻图补救资格')
            var needed := 0
            for goal in db.get_document('quests').quests.quest_departure.objectives:
                if goal.target_id == 'mechanical_part': needed = maxi(0,int(goal.amount)-int(s.inventory.mechanical_part))
            if needed <= 0: return _fail('寻图零件已充足')
            for box in db.get_document('explorations').maps.old_yard.containers:
                var remaining: Dictionary = s.visit.get('container_rewards',{}).get(box.id,box.rewards)
                if box.id not in s.visit.opened and int(remaining.get('mechanical_part',0)) > 0: return _fail('货场仍有可取零件，请继续搜刮')
            error = _gain(s,{'mechanical_part':needed})
            if error.is_empty(): s.economy.restricted.mechanical_part = int(s.economy.restricted.get('mechanical_part',0))+needed
        'tow':
            if s.current_node_id != 'old_yard': return _fail('仅旧货场提供拖回')
            var back: Dictionary = db.get_document('routes').routes.old_yard_to_ash
            var settings: Dictionary = db.get_document('routes').settings
            var multiplier: float = 1.0+Policy.mass(db,s).transport/float(settings.weight_reference)*float(settings.weight_fuel_rate)
            if int(s.train.fuel_amount) >= ceili(float(back.base_fuel_cost)*multiplier) and _installed(s,'disassembly_bench'):
                return _fail('燃料充足且设备可用，请正常返站')
            var fee := int(rules.tow_fee)
            if not s.economy.voucher.is_empty(): fee += _close_voucher(s)
            _recover_fee(s,fee)
            s.current_node_id = offers.station_id
            s.last_exploration_result = {}
            if not s.visited_nodes.has(s.current_node_id): s.visited_nodes.append(s.current_node_id)
        'rescue','mission_ticket':
            if not s.economy.voucher.is_empty(): return _fail('已有未结清凭证')
            var mission: bool = action == 'mission_ticket'
            if mission and (s.quests.quest_departure.status != 'claimed' or not _installed(s,'disassembly_bench') or not s.economy.commissioned): return _fail('请先完成领奖、装台与调试')
            var settings: Dictionary = db.get_document('routes').settings
            var weight: float = Policy.mass(db,s).transport
            var multiplier: float = 1.0+weight/float(settings.weight_reference)*float(settings.weight_fuel_rate)
            var routes: Dictionary = db.get_document('routes').routes
            var onward_estimate := ceili(float(routes.old_yard_to_red_relay.base_fuel_cost if mission else routes.old_yard_to_ash.base_fuel_cost)*multiplier)
            var need := ceili(float(routes.ash_to_old_yard.base_fuel_cost)*multiplier)+onward_estimate
            var fuel_gap := maxi(0,need-int(s.train.fuel_amount))
            var ammo_gap := maxi(0,int(rules.rescue_ammo)-int(s.inventory.ammo)) if not mission else 0
            var install_reserve := int(db.get_row('train_modules','disassembly_bench').install_cost_credit) if not _installed(s,'disassembly_bench') else 0
            var spendable_credit := maxi(0,int(s.inventory.credit)-install_reserve)
            if spendable_credit >= fuel_gap*int(offers.fuel_price)+ammo_gap*int(offers.resources.ammo): return _fail('现有余额足以购买必要补给')
            if mission and fuel_gap <= 0: return _fail('任务燃料没有缺口')
            var given := 0
            if ammo_gap > 0:
                var copy: Dictionary = s.duplicate(true)
                if _gain(copy,{'ammo':ammo_gap}).is_empty():
                    s.inventory = copy.inventory
                    s.economy.restricted.ammo = int(s.economy.restricted.get('ammo',0))+ammo_gap
                    given = ammo_gap
            s.economy.voucher = {'kind':'mission' if mission else 'ordinary','fuel_left':fuel_gap,'fuel_used':0,'ammo_given':given,'ammo_left':given,'onward_estimate':onward_estimate}
            result.ticket_fuel = fuel_gap
            result.bound_ammo = given
        _:
            return _fail('未知经营操作')
    if not error.is_empty(): return _fail(error)
    for resource in s.inventory:
        if int(s.inventory[resource]) < 0 or int(s.inventory[resource]) > int(db.get_row('resources',resource).stack_limit):
            return _fail('结算后库存超过堆叠上限')
    return result

func _installed(s: Dictionary, id: String) -> bool:
    return s.train.cars.any(func(car):return car.installed_modules.has(id))

func _workshop(s: Dictionary, action: String, args: Dictionary) -> Dictionary:
    var rules: Dictionary = db.get_document('train_rules')
    var car: Dictionary = {}
    for current in s.train.cars:
        if current.instance_id == args.get('car_id'): car = current
    if car.is_empty(): return _fail('车厢实例不存在')
    var result := {'ok':true}
    var error := ''
    var module := String(args.get('id',''))
    match action:
        'repair','station_repair','temporary':
            var missing := 1.0-float(car.condition)
            if missing <= 0: return _fail('车况已满')
            var costs := {}
            var multiplier := 1.0
            var worker := Policy.job(db,s,'workshop')
            if action == 'repair' and worker == 'engineer_mai': multiplier = float(db.get_row('companions',worker).job_bonus_value)
            for resource in rules.repair:
                costs[resource] = ceili(float(rules.repair[resource])*missing*multiplier-0.000001)
            if action == 'temporary':
                if car.car_type_id != 'workshop' or float(car.condition) >= float(rules.condition.severe) or int(car.fixed_batch) == int(s.economy.batch): return _fail('本批次不可再次临时固定')
                var affordable := true
                for resource in costs:
                    affordable = affordable and Policy.available(db,s,resource) >= int(costs[resource])
                if affordable: return _fail('维修材料充足，请直接维修')
                car.condition = rules.condition.temporary
                car.fixed_batch = s.economy.batch
            else:
                if action == 'station_repair':
                    var offers: Dictionary = db.get_document('station_offers')
                    if s.current_node_id != offers.station_id: return _fail('请返回灰烬站代修')
                    var fee := 0
                    for resource in costs: fee += int(costs[resource])*int(offers.resources[resource])
                    costs = {'credit':fee}
                error = _pay(s,costs)
                if error.is_empty(): car.condition = 1.0
            result.costs = costs
        'power':
            if module not in car.installed_modules: return _fail('设备未安装')
            var target := '%s/%s' % [car.instance_id,module]
            s.economy['power_order'] = s.economy.get('power_order',[])
            s.economy.power_order.erase(target)
            if module in car.running:
                car.running.erase(module)
            else:
                if float(car.condition) < float(rules.condition.severe): return _fail('车厢严重受损，无法启动')
                car.running.append(module)
                var stopped: Array = []
                var supply := 0.0
                var used := 0.0
                for c in s.train.cars:
                    if float(c.condition) >= float(rules.condition.severe): supply += float(db.get_row('train_car_types',c.car_type_id).power_output)
                    for id in c.running: used += float(db.get_row('train_modules',id).power_draw)
                var order: Array = s.economy.power_order.duplicate()
                order.reverse()
                for c in s.train.cars:
                    for id in c.running:
                        var key := '%s/%s' % [c.instance_id,id]
                        if key != target and key not in order: order.append(key)
                for key in order:
                    if used <= supply: break
                    for c in s.train.cars:
                        for id in c.running.duplicate():
                            if '%s/%s' % [c.instance_id,id] == key:
                                c.running.erase(id)
                                used -= float(db.get_row('train_modules',id).power_draw)
                                stopped.append(key)
                if used > supply: return _fail('没有足够可用供电')
                s.economy.power_order.append(target)
                result.stopped = stopped
        'commission':
            if 'disassembly_bench' not in car.running or float(car.condition) < float(rules.condition.severe): return _fail('请先启动可运行的拆解台')
            if s.economy.commissioned: return _fail('拆解台已完成首次调试')
            s.economy.commissioned = true
        'trial':
            if s.economy.trial_used or not s.economy.commissioned or 'disassembly_bench' not in car.installed_modules or float(car.condition) < float(rules.condition.severe): return _fail('首次试制不可用')
            error = _pay(s,{'mechanical_part':int(rules.trial_parts)})
            if error.is_empty(): error = _gain(s,{'ammo':int(rules.trial_ammo)})
            if error.is_empty():
                s.economy.trial_used = true
                s.economy.restricted.ammo = int(s.economy.restricted.get('ammo',0))+int(rules.trial_ammo)
        'craft':
            var recipe: Dictionary = db.get_document('recipes').recipes.get(module,{})
            var amount := int(args.get('amount',1))
            if recipe.is_empty() or amount < 1 or amount > int(rules.max_batch): return _fail('配方或批量数量无效')
            if recipe.module_id not in car.running or float(car.condition) < float(rules.condition.severe): return _fail('设备未运行或工坊已停机')
            if not s.economy.commissioned: return _fail('请先调试拆解台')
            var costs := {}
            for resource in recipe.input: costs[resource] = int(recipe.input[resource])*amount
            if float(car.condition) < float(rules.condition.normal): costs.scrap = int(costs.get('scrap',0))+int(rules.damaged_scrap)
            var fresh_batches := 0
            for resource in recipe.input:
                var fresh := mini(int(costs.get(resource,0)),int(s.economy.new_goods.get(resource,0)))
                fresh_batches = maxi(fresh_batches,mini(amount,ceili(float(fresh)/float(recipe.input[resource]))))
            error = _pay(s,costs)
            var gains := {}
            for resource in recipe.output: gains[resource] = int(recipe.output[resource])*amount
            var perk: Dictionary = db.get_document('specialties').recycle
            if module == perk.recipe and s.growth.unlocked and s.growth.choice == 'recycle' and Policy.job(db,s,'workshop') == 'engineer_mai':
                gains[perk.refund] = int(gains.get(perk.refund,0))+floori(float(amount)/float(perk.batch))*int(perk.amount)
            if error.is_empty(): error = _gain(s,gains)
            if error.is_empty() and fresh_batches > 0:
                for resource in gains:
                    var new_output := ceili(float(gains[resource])*fresh_batches/amount)
                    s.economy.new_goods[resource] = int(s.economy.new_goods.get(resource,0))+new_output
            result.costs = costs
            result.output = gains
    if not error.is_empty(): return _fail(error)
    return result

func _recover_fee(s: Dictionary, fee: int) -> void:
    var ids: Array = s.economy.new_goods.keys()
    ids.sort_custom(func(a,b):return float(db.get_row('resources',a).base_sell_price)<float(db.get_row('resources',b).base_sell_price))
    for id in ids:
        if fee <= 0: break
        var row: Dictionary = db.get_row('resources',id)
        var price := int(row.base_sell_price)
        if price <= 0 or row.category in ['quest','currency']: continue
        var count := mini(int(s.economy.new_goods[id]),Policy.available(db,s,id))
        var take := mini(count,ceili(float(fee)/price))
        s.inventory[id] -= take
        s.economy.new_goods[id] -= take
        fee -= take*price
    if fee < 0: s.inventory.credit += -fee
    s.economy.debt = mini(int(db.get_document('train_rules').debt_cap),int(s.economy.debt)+maxi(0,fee))

func _close_voucher(s: Dictionary) -> int:
    var voucher: Dictionary = s.economy.voucher
    if voucher.is_empty(): return 0
    var left := mini(int(voucher.ammo_left),mini(int(s.inventory.ammo),int(s.economy.restricted.get('ammo',0))))
    s.inventory.ammo -= left
    s.economy.restricted.ammo = maxi(0,int(s.economy.restricted.get('ammo',0))-left)
    var offers: Dictionary = db.get_document('station_offers')
    var fee := int(voucher.fuel_used)*int(offers.fuel_price)+(int(voucher.ammo_given)-left)*int(offers.resources.ammo)
    s.economy.voucher = {}
    return fee

func close_rescue(s: Dictionary) -> void:
    _recover_fee(s,_close_voucher(s))
