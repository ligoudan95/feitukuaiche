extends RefCounted

# A transaction owns private copies. Public previews can never alter the payload.
var _state: Dictionary
var _pending := {}
var _done := {}


func _init(state: Dictionary):
    _state = state


func prepare(
    id: String, expected: Dictionary, changes: Dictionary, result: Dictionary = {}, presence := false
) -> Dictionary:
    if id.is_empty() or changes.is_empty() or changes.keys().any(func(k): return not expected.has(k)):
        return {"ok": false, "error": "事务缺少编号、原值或改动"}
    for key in expected:
        if typeof(key) not in [TYPE_STRING, TYPE_STRING_NAME]:
            return {"ok": false, "error": "事务根名称无效"}
        if (
            presence
            and (
                not expected[key] is Dictionary
                or not expected[key].get("present") is bool
                or not expected[key].has("value")
            )
        ):
            return {"ok": false, "error": "事务原值格式无效"}
    var record = {
        "expected": expected.duplicate(true),
        "changes": changes.duplicate(true),
        "result": result.duplicate(true),
        "presence": presence
    }
    if _done.has(id):
        return {"ok": false, "error": "操作已提交"}
    if _pending.has(id) and _pending[id] != record:
        return {"ok": false, "error": "同一操作不能替换候选"}
    _pending[id] = record
    return {
        "ok": true,
        "id": id,
        "changes": changes.duplicate(true),
        "result": result.duplicate(true),
        "presence": presence
    }


func commit(id: String, validator: Callable = Callable()) -> Dictionary:
    if _done.has(id):
        return _done[id].duplicate(true)
    if not _pending.has(id):
        return {"ok": false, "error": "操作不存在"}
    var record: Dictionary = _pending[id]
    for key in record.expected:
        if (
            (
                record.presence
                and (
                    _state.has(key) != record.expected[key].present
                    or _state.get(key) != record.expected[key].value
                )
            )
            or (not record.presence and (not _state.has(key) or _state[key] != record.expected[key]))
        ):
            return {"ok": false, "error": "状态已变动，请重新预览"}
    var candidate: Dictionary = _state.duplicate(true)
    for key in record.changes:
        candidate[key] = (
            record.changes[key].duplicate(true)
            if typeof(record.changes[key]) in [TYPE_ARRAY, TYPE_DICTIONARY]
            else record.changes[key]
        )
    if validator.is_valid() and not validator.call(candidate.duplicate(true)):
        return {"ok": false, "error": "候选状态校验失败"}
    for key in record.expected:
        if (
            (
                record.presence
                and (
                    _state.has(key) != record.expected[key].present
                    or _state.get(key) != record.expected[key].value
                )
            )
            or (not record.presence and (not _state.has(key) or _state[key] != record.expected[key]))
        ):
            return {"ok": false, "error": "校验期间状态已变动"}
    # No callbacks or I/O between validation and publication.
    for key in record.changes:
        _state[key] = candidate[key]
    var answer: Dictionary = record.result.duplicate(true)
    answer.ok = true
    _done[id] = answer.duplicate(true)
    _pending.erase(id)
    return answer


func cancel(id: String) -> void:
    _pending.erase(id)


# Execute existing domain rules against a private working state, then publish only
# the declared roots. A domain failure discards the entire candidate.
static func execute(state: Dictionary, id: String, owners: Array, operation: Callable) -> Dictionary:
    var before: Dictionary = state.duplicate(true)
    var working: Dictionary = before.duplicate(true)
    var result = operation.call(working)
    if not result is Dictionary or not result.get("ok", false):
        return result if result is Dictionary else {"ok": false, "error": "领域操作未返回结果"}
    var expected := {}
    var changes := {}
    for key in before:
        expected[key] = {"present": true, "value": before[key]}
    for key in working:
        if not before.has(key):
            expected[key] = {"present": false, "value": null}
        if not before.has(key) or working[key] != before[key]:
            if str(key) not in owners:
                return {"ok": false, "error": "领域操作越权写入 " + str(key)}
            changes[key] = working[key]
    for key in before:
        if not working.has(key):
            return {"ok": false, "error": "领域操作不能移除根状态 " + str(key)}
    if changes.is_empty():
        if state!=before:return {"ok":false,"error":"领域操作期间原状态已变动"}
        var unchanged:Dictionary=result.duplicate(true)
        unchanged.ok=true
        return unchanged
    var tx = new(state)
    var preview: Dictionary = tx.prepare(id, expected, changes, result, true)
    return tx.commit(id) if preview.ok else preview
