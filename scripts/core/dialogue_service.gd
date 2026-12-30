extends RefCounted

const VERSION := 1
var registry
var state: Dictionary
var lines: Dictionary

func _init(data, progress: Dictionary) -> void:
	registry = data
	state = progress
	lines = registry.get_document("feedback").dialogue

static func valid_log(log: Variant, definitions: Dictionary) -> bool:
	if not log is Dictionary or log.get("version") != VERSION or not log.get("entries") is Dictionary:
		return false
	for id in log.entries:
		var entry: Variant = log.entries[id]
		if not definitions.has(id) or not entry is Dictionary or entry.get("speaker") != definitions[id].speaker:
			return false
		if not entry.get("skipped") is bool or not entry.get("radio") is bool:
			return false
	return true

func entries() -> Dictionary:
	return state.get("dialogue_log", {}).get("entries", {})

func line(id: String, replay := false) -> Dictionary:
	var seen := entries()
	if not lines.has(id) or seen.has(id) != replay:
		return {}
	var record: Dictionary = lines[id]
	var hero: Dictionary = registry.get_document("feedback").protagonist
	var speaker: String = record.speaker
	var via_radio: bool = speaker != hero.id and speaker not in state.active_companions
	var title: String = hero.name if speaker == hero.id else registry.get_row("companions", speaker).display_name
	return {"id": id, "speaker": speaker, "name": title, "text": record.line,
		"radio": seen[id].radio if replay else via_radio, "replay": replay}

func finish(view: Dictionary, skipped: bool) -> bool:
	if view.is_empty() or view.get("replay", true) or view != line(view.id):
		return false
	if not state.has("dialogue_log"):
		state.dialogue_log = {"version": VERSION, "entries": {}}
	state.dialogue_log.entries[view.id] = {"speaker": view.speaker, "radio": view.radio, "skipped": skipped}
	return true
