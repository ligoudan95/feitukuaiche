extends SceneTree
const Registry = preload('res://scripts/core/data_registry.gd')
const Inventory = preload('res://scripts/core/inventory_service.gd')
const Train = preload('res://scripts/core/train_service.gd')
const Travel = preload('res://scripts/core/travel_service.gd')
const Economy = preload('res://scripts/core/economy_service.gd')
const Policy = preload('res://scripts/core/economy_policy.gd')
const Crew = preload('res://scripts/core/crew_model.gd')
const Save = preload('res://scripts/core/save_service.gd')
var checks := 0
var failures := 0

func _init() -> void:
    test_mass_and_quotes()
    test_power_and_crafting()
    test_repair_and_jobs()
    test_station_and_debt()
    test_round_trips_and_rescue()
    test_saving_and_validation()
    test_aid_and_restricted_parts()
    test_capacity_damage_and_reinstall()
    test_twelve_routes()
    test_recovery_and_specialty_edges()
    test_voucher_does_not_pay_detour()
    print('M10 checks: %d, failures: %d' % [checks,failures])
    quit(int(failures > 0))

func check(value: bool, label: String) -> void:
    checks += 1
    if not value:
        failures += 1
        push_error(label)

func context() -> Dictionary:
    var db = Registry.new()
    check(db.load_all(),'经营配置加载')
    var s: Dictionary = db.get_document('initial_state').state.duplicate(true)
    Crew.new(db,s).initialize()
    var inventory = Inventory.new()
    inventory.setup(db,s)
    var train = Train.new()
    train.setup(db,inventory,s)
    var travel = Travel.new()
    travel.setup(db,inventory,train,s)
    var economy = Economy.new()
    economy.setup(db,s)
    return {'db':db,'s':s,'inventory':inventory,'train':train,'travel':travel,'economy':economy}

func op(c: Dictionary, action: String, args: Dictionary = {}) -> Dictionary:
    var quote: Dictionary = c.economy.preview(action,args)
    var answer: Dictionary = c.economy.commit(quote)
    check(answer.ok,action+' '+str(args)+' '+str(answer.get('error','')))
    return answer

func ready_workshop(c: Dictionary) -> void:
    c.s.quests.quest_departure.status = 'claimed'
    c.s.quests.quest_red_relay = {'status':'active'}
    c.s.growth = {'unlocked':true,'choice':'recycle'}
    c.s.inventory.credit = 2000
    c.s.inventory.scrap = 100
    c.s.inventory.mechanical_part = 100
    c.s.unlocked_modules.append('disassembly_bench')
    check(c.train.install_module(1,'disassembly_bench').ok,'安装拆解台')
    op(c,'power',{'car_id':'car_2','id':'disassembly_bench'})
    op(c,'commission',{'car_id':'car_2'})

func test_mass_and_quotes() -> void:
    var c := context()
    check(is_equal_approx(Policy.mass(c.db,c.s).transport,103.9),'运输总重 103.9')
    check(c.travel.preview_route('old_yard').fuel_cost == 6,'首段 6 油')
    var before: Dictionary = c.s.duplicate(true)
    var quote: Dictionary = c.economy.preview('buy',{'id':'ammo','amount':10})
    check(quote.ok and c.s == before,'报价无副作用')
    c.s.inventory.credit += 1
    check(not c.economy.commit(quote).ok,'陈旧报价拒绝')
    quote = c.economy.preview('buy',{'id':'ammo','amount':10})
    check(c.economy.commit(quote).ok,'交易提交')
    before = c.s.duplicate(true)
    check(c.economy.commit(quote).ok and c.s == before,'重复交易返回原收据')
    quote.args.id = 'scrap'
    check(not c.economy.commit(quote).ok,'操作编号参数冲突')
    check(not c.economy.preview('sell',{'id':'railway_map'}).ok,'图纸不可出售')
    check(not c.economy.preview('sell',{'id':'mechanical_part'}).ok,'寻图零件受保护')
    c.s.inventory.credit = 40
    check(not c.economy.preview('buy',{'id':'ammo'}).ok,'安装费用保留')

func test_power_and_crafting() -> void:
    var c := context()
    ready_workshop(c)
    check(c.train.install_module(1,'ammo_bench').ok,'安装弹药台')
    var before: Dictionary = c.s.duplicate(true)
    var quote: Dictionary = c.economy.preview('power',{'car_id':'car_2','id':'ammo_bench'})
    check(quote.ok and quote.result.stopped == ['car_2/disassembly_bench'] and c.s == before,'供电预览取消不变')
    check(c.economy.commit(quote).ok and c.s.train.cars[1].running == ['ammo_bench'],'确认供电切换')
    check(not c.economy.preview('craft',{'car_id':'car_2','id':'disassembly'}).ok,'停机禁止加工')
    op(c,'craft',{'car_id':'car_2','id':'ammunition','amount':3})
    op(c,'power',{'car_id':'car_2','id':'disassembly_bench'})
    var old_weight: float = Policy.mass(c.db,c.s).warehouse
    op(c,'craft',{'car_id':'car_2','id':'disassembly'})
    check(is_equal_approx(Policy.mass(c.db,c.s).warehouse,old_weight-0.5),'4 废料转 1 零件净减 0.5')
    var old_scrap: int = c.s.inventory.scrap
    op(c,'craft',{'car_id':'car_2','id':'disassembly','amount':3})
    check(c.s.inventory.scrap == old_scrap-11,'麦三份回收一废料')
    op(c,'trial',{'car_id':'car_2'})
    check(c.s.economy.restricted.ammo == 8 and not c.economy.preview('trial',{'car_id':'car_2'}).ok,'试用一次且受限')
    c.s.inventory.ammo = 8
    check(not c.economy.preview('sell',{'id':'ammo'}).ok,'试用弹不可卖')
    c.s.inventory.mechanical_part = 999
    before = c.s.duplicate(true)
    check(not c.economy.preview('craft',{'car_id':'car_2','id':'disassembly'}).ok and c.s == before,'产物超堆叠不扣料')
    c.s.inventory.mechanical_part = 0
    c.s.inventory.scrap = 500
    var q: Dictionary = c.economy.preview('craft',{'car_id':'car_2','id':'disassembly','amount':100})
    check(q.ok and q.result.output.scrap == 33,'百份批量返料')

func test_repair_and_jobs() -> void:
    var c := context()
    c.s.inventory.mechanical_part = 20
    c.s.train.cars[0].condition = 0.5
    var quote: Dictionary = c.economy.preview('repair',{'car_id':'car_1'})
    check(quote.ok and quote.result.costs == {'scrap':4,'mechanical_part':2},'麦岗位手修八折')
    op(c,'job',{'role':'workshop','id':''})
    quote = c.economy.preview('repair',{'car_id':'car_1'})
    check(quote.result.costs == {'scrap':5,'mechanical_part':2},'解除岗位取消折扣')
    op(c,'repair',{'car_id':'car_1'})
    check(c.s.train.cars[0].condition == 1 and c.s.train.cars[1].condition == 1,'只修目标实例')
    c.s.train.cars[1].condition = 0
    c.s.inventory.scrap = 0
    c.s.inventory.mechanical_part = 0
    op(c,'temporary',{'car_id':'car_2'})
    check(c.s.train.cars[1].condition == 0.5,'临时固定恢复至严重档边界')
    c.s.train.cars[1].condition = 0
    check(not c.economy.preview('temporary',{'car_id':'car_2'}).ok,'批次临时固定不重复')
    check(c.train.condition_label(1)=='正常' and c.train.condition_label(0.89)=='受损' and c.train.condition_label(0.49)=='严重受损' and c.train.condition_label(0)=='停摆','四档车况')

func test_station_and_debt() -> void:
    var c := context()
    op(c,'car_buy')
    check(c.s.train.cars[0].instance_id != c.s.train.cars[2].instance_id and c.s.train.cars[2].car_type_id == 'cargo','同型车厢实例分离')
    check(not c.economy.preview('car_buy').ok,'仅开放第三车位')
    c.s.inventory.credit = 1000
    op(c,'equipment_buy',{'id':'plate_vest'})
    var key := 'shop_%d' % c.s.economy.sequence
    check(c.s.gear.has(key),'购买创建装备实例')
    op(c,'equipment_sell',{'id':key})
    op(c,'loan')
    check(not c.economy.preview('equipment_sell',{'id':'loan_pick'}).ok,'借用不可转售')
    op(c,'return_loan')
    c.s.economy.debt = 18
    for i in 6: op(c,'sell',{'id':'ammo'})
    var debt: int = c.s.economy.debt
    c.s.economy.debt = 18
    c.s.economy.debt_half = 0
    op(c,'sell',{'id':'ammo','amount':6})
    check(c.s.economy.debt == debt and debt == 15,'欠费拆单合单一致')
    c.s.train.fuel_amount = 40
    check(not c.economy.preview('fuel').ok,'油箱容量校验')

func test_round_trips_and_rescue() -> void:
    var c := context()
    check(c.travel.start_travel('old_yard').ok,'首次发车')
    check(c.travel.resolve_pending_event('engineer_repair').ok,'首次断轨')
    check(c.s.economy.rail_done and c.s.economy.batch == 1,'教学完成和批次')
    check(c.travel.preview_route('ash_station').fuel_cost > 0,'返程非零')
    check(c.travel.start_travel('ash_station').ok,'正常返站')
    check(c.travel.start_travel('old_yard').ok and c.s.pending_travel.is_empty() and c.s.economy.batch == 2,'新批次只建一次且不重复教学')
    c.s.train.fuel_amount = 0
    c.s.inventory.credit = 0
    c.s.economy.new_goods = {'electronic_part':2}
    c.s.inventory.electronic_part = 2
    op(c,'tow')
    check(c.s.current_node_id == 'ash_station' and c.s.inventory.credit == 6 and c.s.train.fuel_amount == 0,'本趟新货拖回抵扣找零')
    c.s.inventory.credit = 0
    c.s.inventory.ammo = 0
    op(c,'rescue')
    check(c.s.economy.restricted.ammo == 18 and not c.economy.preview('rescue').ok,'救援绑定补弹不叠领')
    check(c.travel.start_travel('old_yard').ok and c.s.train.fuel_amount == 0,'车票补差不进油箱')
    check(c.travel.start_travel('ash_station').ok and c.s.economy.voucher.is_empty(),'车票返站结清')
    check(c.s.inventory.ammo == 0 and c.s.economy.debt <= 36,'收回未用补弹与欠费封顶')
    ready_workshop(c)
    c.s.train.fuel_amount = 0
    c.s.inventory.credit = 0
    c.s.unlocked_nodes.append('red_relay')
    op(c,'mission_ticket')
    check(c.travel.start_travel('old_yard').ok and c.travel.start_travel('red_relay').ok,'空钱空油任务车票到红沙')
    check(c.s.economy.voucher.is_empty(),'任务车票到站注销')

func test_saving_and_validation() -> void:
    var c := context()
    var q: Dictionary = c.economy.preview('buy',{'id':'ammo','amount':2})
    check(c.economy.commit(q).ok,'持久化前提交')
    var path := 'user://m10_test_%d' % OS.get_process_id()
    var save = Save.new(c.db,path)
    check(save.save_state(c.s).ok,'经营存档保存')
    var loaded: Dictionary = save.load_state()
    check(loaded.ok,'经营存档读回')
    if loaded.ok:
        var service = Economy.new()
        service.setup(c.db,loaded.state)
        var before: Dictionary = loaded.state.duplicate(true)
        var repeated: Dictionary = service.commit(q)
        check(repeated.ok and loaded.state == before,'读档后原报价防重')
        loaded.state.economy.debt = -1
        check(not save.valid_state(loaded.state),'坏欠费拒绝')
    for suffix in ['', '.tmp', '.bak']:
        DirAccess.remove_absolute(ProjectSettings.globalize_path(path+suffix))
    var errors: Array = []
    c.db.get_document('recipes').recipes.disassembly.input.scrap = -1
    preload('res://scripts/core/economy_validator.gd').validate_config(c.db,errors)
    check(str(errors).contains('recipes.disassembly.input.scrap'),'错误定位配方字段')

func test_aid_and_restricted_parts() -> void:
    var c := context()
    c.s.quests.quest_departure.status = 'claimed'
    c.s.quests.quest_red_relay = {'status':'active'}
    c.s.growth = {'unlocked':true,'choice':'fast'}
    c.s.unlocked_modules.append('disassembly_bench')
    c.s.inventory.credit = 0
    c.s.inventory.scrap = 0
    c.s.inventory.mechanical_part = 0
    op(c,'workshop_aid',{'car_id':'car_2'})
    check(c.s.train.cars[1].paid.disassembly_bench == {'credit':0,'scrap':0,'mechanical_part':0},'援助投入不计退款基数')
    check(not c.economy.preview('workshop_aid',{'car_id':'car_2'}).ok,'工坊援助一次')
    check(not c.train.can_remove(1,'disassembly_bench').ok,'未调试唯一台不可拆')
    op(c,'power',{'car_id':'car_2','id':'disassembly_bench'})
    op(c,'commission',{'car_id':'car_2'})
    c.s.inventory.credit = 200
    c.s.inventory.scrap = 20
    c.s.inventory.mechanical_part = 20
    check(c.train.can_remove(1,'disassembly_bench').refund == {'credit':0,'scrap':0,'mechanical_part':0},'援助拆台零返还')
    c = context()
    c.s.current_node_id = 'old_yard'
    c.s.visited_nodes.append('old_yard')
    c.s.inventory.railway_map = 1
    c.s.inventory.mechanical_part = 0
    c.s.visit.opened = []
    for box in c.db.get_document('explorations').maps.old_yard.containers: c.s.visit.opened.append(box.id)
    op(c,'salvage_parts')
    check(c.s.inventory.mechanical_part == 8 and c.s.economy.restricted.mechanical_part == 8,'补救只补寻图缺口')
    c.s.quests.quest_departure.status = 'claimed'
    c.s.unlocked_modules.append('disassembly_bench')
    check(c.train.install_module(1,'disassembly_bench').ok,'绑定零件可首装')
    check(c.s.inventory.mechanical_part == 0 and c.s.economy.restricted.mechanical_part == 0 and c.s.train.cars[1].paid.disassembly_bench.mechanical_part == 0,'首装注销剩余绑定并排除返还')

func test_capacity_damage_and_reinstall() -> void:
    var c := context()
    ready_workshop(c)
    # Isolate the 140 kg warehouse from towing. No extra game balance is stored.
    c.db.get_document('train_rules').traction_capacity = 1000
    c.s.inventory.scrap = 650
    c.s.inventory.mechanical_part = 0
    c.s.inventory.ammo = 0
    c.s.inventory.medical_supply = 0
    check(Policy.mass(c.db,c.s).warehouse <= Policy.mass(c.db,c.s).capacity,'满仓样本有效')
    op(c,'craft',{'car_id':'car_2','id':'disassembly'})
    c.s.train.cars[1].condition = 0.8
    var q: Dictionary = c.economy.preview('craft',{'car_id':'car_2','id':'disassembly','amount':3})
    check(q.ok and q.result.costs.scrap == 13 and q.result.output.scrap == 1,'受损每笔额外废料不返料')
    c.s.train.cars[1].condition = 0.4
    Policy.reconcile_power(c.db,c.s)
    check(c.s.train.cars[1].running.is_empty() and c.train.get_train_summary().total_power_output == 0,'严重受损停机停发电')
    c.s.train.cars[1].condition = 1
    Policy.reconcile_power(c.db,c.s)
    check(c.s.train.cars[1].running.is_empty(),'恢复供电不自动唤醒')
    c.s.inventory.scrap = 100
    c.s.inventory.mechanical_part = 100
    c.s.train.cars[1].condition = 0.5
    var repair: Dictionary = c.economy.preview('station_repair',{'car_id':'car_2'})
    check(repair.ok and repair.result.costs.credit == 39,'站修不打岗位折扣')
    c.s.train.cars[1].condition = 1
    c.s.inventory.scrap = 650
    var before: Dictionary = c.s.duplicate(true)
    check(not c.train.remove_module(0,'shelf_rack').ok and c.s == before,'拆货架返还后超载拒绝')
    c.s.inventory.scrap = 100
    var refit: Dictionary = c.economy.preview('refit',{'car_id':'car_2','id':'disassembly_bench','removing':true})
    check(c.economy.commit(refit).ok,'调试后拆台')
    before = c.s.duplicate(true)
    check(c.economy.commit(refit).ok and c.s == before,'改造重复提交只返一次')
    op(c,'refit',{'car_id':'car_2','id':'disassembly_bench','removing':false})
    check(c.s.economy.commissioned,'重装保留调试记录')
    op(c,'trial',{'car_id':'car_2'})
    op(c,'refit',{'car_id':'car_2','id':'disassembly_bench','removing':true})
    op(c,'refit',{'car_id':'car_2','id':'disassembly_bench','removing':false})
    check(not c.economy.preview('trial',{'car_id':'car_2'}).ok,'重装不重置试制')
    var q_before: Dictionary = c.s.duplicate(true)
    check(not c.economy.preview('buy',{'id':'ammo','amount':1.5}).ok and c.s == q_before,'拒绝非整数数量')

func test_twelve_routes() -> void:
    for option in ['pay_parts','engineer_repair','search_parts','detour']:
        for plan in ['direct','return','tow']:
            var c := context()
            check(c.travel.start_travel('old_yard').ok and c.travel.resolve_pending_event(option).ok,'矩阵首发 '+option+'/'+plan)
            # Reproduce the repair-shed route through the real exploration service.
            var exploration = preload('res://scripts/core/exploration_service.gd').new()
            exploration.setup(c.db,c.inventory,c.s)
            check(exploration.start_exploration('old_yard').ok,'矩阵下车')
            for box_id in ['repair_locked','shelf_crate']:
                var box: Dictionary = exploration.get_container(box_id)
                exploration.battle.enter(Vector2(box.position.x,box.position.y))
                var opened: Dictionary = exploration.interact(exploration.battle.lead.position)
                if opened.get('pending',false): opened = exploration.advance_unlock(exploration.battle.settings.unlock_seconds)
                check(opened.ok,'矩阵搜刮 '+box_id)
            exploration.battle.enter(exploration.battle.space.door)
            check(exploration.extract().ok,'矩阵撤离')
            check(exploration.dismiss_report(),'矩阵查看结算')
            var quests = preload('res://scripts/core/quest_service.gd').new()
            quests.setup(c.db,c.inventory,c.s,c.travel)
            check(quests.claim_reward('quest_departure').ok,'矩阵寻图领奖')
            check(c.train.install_module(1,'disassembly_bench').ok,'矩阵装台')
            op(c,'power',{'car_id':'car_2','id':'disassembly_bench'})
            op(c,'commission',{'car_id':'car_2'})
            check(quests.unlock_red_relay().ok,'矩阵开路')
            if plan != 'direct':
                if plan == 'tow':
                    c.s.train.fuel_amount = 0
                    op(c,'tow')
                    op(c,'fuel',{'amount':30})
                else:
                    check(c.travel.start_travel('ash_station').ok,'矩阵返站')
                check(c.travel.start_travel('old_yard').ok and c.s.pending_travel.is_empty(),'矩阵再出发无重复断轨')
                check(c.s.economy.batch == 2,'矩阵普通资源新批次')
            check(c.travel.start_travel('red_relay').ok,'矩阵红沙抵达')
            check(quests.claim_reward('quest_red_relay').ok and quests.claim_reward('quest_red_relay').already_claimed,'矩阵红沙只领奖一次')
            check(Save.new(c.db).valid_state(c.s),'矩阵终点存档有效')

func test_recovery_and_specialty_edges() -> void:
    var c := context()
    c.s.inventory.scrap = 999
    var before: float = Policy.mass(c.db,c.s).warehouse
    op(c,'sell',{'id':'scrap','amount':1})
    check(Policy.mass(c.db,c.s).warehouse < before,'超仓旧档可逐笔售货减载')
    c = context()
    c.s.train.fuel_amount = 0
    c.s.inventory.ammo = 0
    c.s.inventory.credit = int(c.db.get_row('train_modules','disassembly_bench').install_cost_credit)
    op(c,'rescue')
    check(c.s.economy.voucher.kind == 'ordinary','首装预留不会阻断必要救援')
    c.s.economy.rail_done = true
    check(c.travel.start_travel('old_yard').ok,'救援实际耗弹测试到站')
    var exploration = preload('res://scripts/core/exploration_service.gd').new()
    exploration.setup(c.db,c.inventory,c.s)
    check(exploration.start_exploration('old_yard').ok,'救援实际耗弹进入')
    exploration.squad.consume('ammo','train')
    exploration.battle.enter(exploration.battle.space.door)
    check(exploration.extract().ok,'救援实际耗弹结算')
    exploration.dismiss_report()
    check(c.s.economy.voucher.ammo_left == 17 and c.s.economy.restricted.ammo == 17,'消耗先扣受限来源')
    check(c.travel.start_travel('ash_station').ok and c.s.inventory.ammo == 0,'实际用量结清剩余回收')
    c = context()
    ready_workshop(c)
    var q: Dictionary = c.economy.preview('craft',{'car_id':'car_2','id':'disassembly','amount':3})
    op(c,'specialty',{'id':'fast'})
    check(not c.economy.commit(q).ok,'重选专长使旧加工报价失效')
    q = c.economy.preview('craft',{'car_id':'car_2','id':'disassembly','amount':3})
    check(not q.result.output.has('scrap'),'快速架设不叠加材料回收')
    c.s.crew.engineer_mai.injury = 'heavy'
    c.s.crew.engineer_mai.health = 1
    check(Policy.job(c.db,c.s,'workshop') == '','重伤暂停工坊岗位')
    c.s.current_node_id = 'old_yard'
    c.s.visited_nodes.append('old_yard')
    c.s.train.fuel_amount = 0
    c.s.economy.new_goods = {'electronic_part':1}
    c.s.inventory.electronic_part = 10
    var quote: Dictionary = c.economy.preview('tow')
    check(quote.ok and quote.delta.electronic_part == -1,'拖回只动本趟新货不动历史库存')
    op(c,'tow')
    check(c.s.inventory.electronic_part == 9,'历史库存保留')
    c.s.inventory.credit = 0
    c.s.train.fuel_amount = 0
    c.s.crew.engineer_mai.injury = 'light'
    c.s.unlocked_nodes.append('red_relay')
    op(c,'mission_ticket')
    c.s.economy.rail_done = true
    check(c.travel.start_travel('old_yard').ok and c.travel.start_travel('ash_station').ok,'任务车票可中途返站')
    check(c.s.economy.voucher.is_empty(),'中途返站注销任务票')
    op(c,'mission_ticket')
    check(c.s.economy.voucher.kind == 'mission','仍缺油可重新核定任务票')
    # Corrupt economic state must be rejected before migration touches nested keys.
    var payload := {'save_structure_version':3,'build':Save.BUILD,'content_version':3,'state':c.s.duplicate(true)}
    payload.state.economy.jobs = []
    var codec = preload('res://scripts/core/save_codec.gd').new(c.db)
    check(codec.decode(payload,'user://m10_bad').is_empty(),'坏经济嵌套字段拒绝')

func test_voucher_does_not_pay_detour() -> void:
    var c := context()
    c.s.inventory.credit = 0
    c.s.inventory.ammo = 0
    c.s.train.fuel_amount = 12
    op(c,'rescue')
    check(c.s.economy.voucher.fuel_left == 0,'有往返油仅补弹不补票油')
    check(c.travel.start_travel('old_yard').ok,'救援绕行测试出发')
    check(c.travel.resolve_pending_event('detour').ok and c.s.train.fuel_amount == 3,'绕行自付三油')
    check(not c.travel.start_travel('ash_station').ok,'普通车票不得为绕行超支补差')
