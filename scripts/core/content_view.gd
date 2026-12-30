extends RefCounted
var _tables: Dictionary
var _documents: Dictionary


func _init(data):
    _tables = data.tables.duplicate(true)
    _documents = data.documents.duplicate(true)


func get_row(table: String, id: String) -> Dictionary:
    return _tables.get(table, {}).get(id, {}).duplicate(true)


func get_table(table: String) -> Dictionary:
    return _tables.get(table, {}).duplicate(true)


func get_document(id: String) -> Dictionary:
    return _documents.get(id, {}).duplicate(true)
