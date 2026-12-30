extends RefCounted
var service


func _init(exploration):
    service = exploration


func execute(action: String, args: Dictionary = {}) -> Dictionary:
    if not service.is_active():
        return {"ok": false, "error": "当前没有探索"}
    var squad = service.squad
    var battle = service.battle
    var actor: Dictionary = battle.lead
    var message := ""
    var success := true
    match action:
        "cancel":
            success = squad.preview or actor.job != "" or squad.manual_busy
            if success:
                squad.preview = false
                squad.cancel(actor)
                service.cancel_unlock()
                message = "已取消"
        "suspend":
            squad.preview = false
            service.cancel_unlock()
            if actor.job in ["medicine", "rescue"]:
                squad.cancel(actor)
        "switch":
            service.cancel_unlock()
            success = squad.switch_actor(int(args.get("direction", 1)))
            if success:
                service.selected_id = ""
                message = "主控 · " + battle.lead.label
        "skill":
            message = squad.ability(args.get("point", actor.position), args.get("confirm", false))
        "reload":
            success = squad.reload_gun(actor)
            message = "装填中" if success else "暂时无法装填"
        "medicine":
            success = squad.medicate()
            message = "持续按住用药" if success else "无需治疗、缺药或正在执行动作"
        "release_medicine":
            if actor.job == "medicine":
                squad.cancel(actor)
        "release_interact":
            if actor.job == "rescue":
                squad.cancel(actor)
            service.cancel_unlock()
        "cycle":
            if not squad.manual_busy:
                service.cycle_target()
        "order":
            message = squad.order(args.get("id", ""), args.get("point", actor.position))
        "observer":
            # Explicit movement adapter also used by editor/test repositioning.
            var point = args.get("point")
            success = point is Vector2 and point.is_finite() and battle.space.legal(point, actor.radius)
            if success:
                battle.enter(point)
        "presented":
            battle.presented()
        _:
            return {"ok": false, "error": "未知探索命令"}
    return {"ok": success, "message": message, "actor_id": battle.lead.id, "position": battle.lead.position}
