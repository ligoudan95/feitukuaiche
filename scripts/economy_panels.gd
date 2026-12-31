extends RefCounted
const P = preload('res://scripts/train_panels.gd')

static func operation(ui, parent, caption: String, action: String, args: Dictionary = {}) -> void:
    var button = P.button(parent,caption,ui._economy_preview.bind(action,args))
    button.name = 'Economy_'+action+'_'+String(args.get('id',''))
    button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    button.size_flags_horizontal = Control.SIZE_EXPAND_FILL

static func station(ui) -> void:
    var parent = ui.side
    var app = ui.get_node('/root/App')
    var offers: Dictionary = app.data_registry.get_document('station_offers')
    ui._heading(parent,'灰烬站站台')
    ui._note(parent,'交易前会显示账单与主线预留。欠费 %d 信用' % app.game_state.economy.debt)
    if app.game_state.current_node_id != offers.station_id:
        ui._note(parent,'站台服务需返回灰烬站办理',true)
        operation(ui,parent,'拆取废旧道钉补足寻图零件','salvage_parts')
        operation(ui,parent,'缺油拖回灰烬站','tow')
        return
    var count := SpinBox.new()
    count.name = 'EconomyAmount'
    count.min_value = 1
    count.max_value = app.data_registry.get_document('train_rules').max_batch
    count.value = ui.economy_amount
    count.value_changed.connect(func(value):ui.economy_amount = int(value))
    ui._note(parent,'选择数量后点击商品，确认页显示实际数量及总价。')
    parent.add_child(count)
    operation(ui,parent,'购买燃料  ·  每单位 %d 信用' % offers.fuel_price,'fuel',{'amount':ui.economy_amount})
    for id in offers.resources:
        var row: Dictionary = app.data_registry.get_row('resources',id)
        operation(ui,parent,'购买%s  ·  单价 %d' % [row.display_name,offers.resources[id]],'buy',{'id':id,'amount':ui.economy_amount})
        operation(ui,parent,'出售%s  ·  单价 %s' % [row.display_name,row.base_sell_price],'sell',{'id':id,'amount':ui.economy_amount})
    for id in offers.equipment:
        operation(ui,parent,'购买%s  ·  %d 信用' % [app.data_registry.get_row('equipment',id).display_name,offers.equipment[id].buy],'equipment_buy',{'id':id})
    for key in app.game_state.gear:
        var gear: Dictionary = app.game_state.gear[key]
        if gear.bound == '' and gear.source == 'shop':
            operation(ui,parent,'出售备用装备  ·  '+app.data_registry.get_row('equipment',gear.type).display_name,'equipment_sell',{'id':key})
    var car_type: Dictionary = app.data_registry.get_row('train_car_types',offers.car_type_id)
    operation(ui,parent,'加挂第三节%s  ·  %s 信用' % [car_type.display_name,car_type.base_cost_credit],'car_buy')
    for id in app.game_state.crew:
        var person: Dictionary = app.game_state.crew[id]
        if person.injury != 'well':
            var row: Dictionary = app.data_registry.get_row('protagonists' if id == app.game_state.protagonist_id else 'companions',id)
            operation(ui,parent,'站台治疗  ·  '+row.display_name,'medical',{'id':id})
    operation(ui,parent,'借用开锁器','loan')
    operation(ui,parent,'归还开锁器','return_loan')
    operation(ui,parent,'申请往返救援凭证','rescue')
    operation(ui,parent,'申请红沙任务车票','mission_ticket')

static func car(ui, summary: Dictionary) -> void:
    var app = ui.get_node('/root/App')
    var args := {'car_id':summary.instance_id}
    ui._note(ui.side,summary.condition_label+'  ·  '+summary.instance_id)
    operation(ui,ui.side,'手动维修至满','repair',args)
    if app.game_state.current_node_id == 'ash_station': operation(ui,ui.side,'站台代修至满','station_repair',args)
    if summary.car_type_id == 'workshop':
        if app.game_state.growth.unlocked:
            ui._note(ui.side,'麦的专长  '+('材料回收' if app.game_state.growth.choice == 'recycle' else '快速架设'))
            operation(ui,ui.side,'选择材料回收专长','specialty',{'id':'recycle'})
            operation(ui,ui.side,'选择快速架设专长','specialty',{'id':'fast'})
        operation(ui,ui.side,'应急临时固定','temporary',args)
        if 'disassembly_bench' not in summary.installed_modules and not app.game_state.economy.get('aid_used',false) and app.game_state.quests.quest_departure.status == 'claimed':
            operation(ui,ui.side,'申请一次工坊援助并装台','workshop_aid',args)
        if 'disassembly_bench' in summary.installed_modules and not app.game_state.economy.commissioned:
            operation(ui,ui.side,'首次调试拆解台','commission',args)
        if 'disassembly_bench' in summary.installed_modules and app.game_state.economy.commissioned and not app.game_state.economy.trial_used:
            operation(ui,ui.side,'首次试制绑定弹药','trial',args)
    for id in summary.installed_modules:
        if float(app.data_registry.get_row('train_modules',id).power_draw) > 0:
            operation(ui,ui.side,('暂停 ' if id in summary.running else '启动 ')+app.data_registry.get_row('train_modules',id).display_name,'power',{'car_id':summary.instance_id,'id':id})
    for id in app.data_registry.get_document('recipes').recipes:
        var recipe: Dictionary = app.data_registry.get_document('recipes').recipes[id]
        if recipe.module_id in summary.installed_modules:
            for amount in [1,3,10,100]:
                operation(ui,ui.side,'%s ×%d' % [recipe.display_name,amount],'craft',{'car_id':summary.instance_id,'id':id,'amount':amount})

static func quote(ui, q: Dictionary) -> void:
    ui._heading(ui.side,'经营确认')
    if q.args.has('amount'): ui._note(ui.side,'数量  %d' % int(q.args.amount))
    if not q.ok: ui._note(ui.side,q.error,true)
    var app = ui.get_node('/root/App')
    for id in q.delta:
        P.stat(ui.side,app.data_registry.get_row('resources',id).display_name,'%+d' % q.delta[id])
    ui._note(ui.side,'仓重 %.2f / %.0f 千克\n牵引 %.2f 千克  ·  运输总重 %.2f 千克' % [q.mass.warehouse,q.mass.capacity,q.mass.towed,q.mass.transport])
    if not q.result.get('stopped',[]).is_empty(): ui._note(ui.side,'确认后暂停  '+', '.join(q.result.stopped),true)
    if q.result.has('costs'): ui._note(ui.side,'所需  '+app.data_registry.describe_resources(q.result.costs))
    if q.result.has('output'): ui._note(ui.side,'产出  '+app.data_registry.describe_resources(q.result.output))
    if q.result.has('aid'): ui._note(ui.side,'直接抵扣装台缺额  '+app.data_registry.describe_resources(q.result.aid))
    if q.result.has('ticket_fuel'): ui._note(ui.side,'车票补差 %d 油  ·  绑定补弹 %d 发' % [q.result.ticket_fuel,q.result.bound_ammo])
    if q.ok: P.button(ui.actions,'确认办理',ui._economy_commit.bind(q)).name = 'EconomyConfirm'
