class_name Protocol
extends RefCounted
## The versioned message format shared with the Flutter app.
## See docs/bridge.md. Envelope: {v, type, session, payload}.

const VERSION := 1
const COMMANDS := [
	"initialize_game", "load_level", "start_level", "pause_game", "resume_game",
	"restart_level", "update_game_settings", "set_debug_options", "suspend_runtime", "update_help",
	"open_race", "race_note", "race_friends", "race_back",
]
const NEEDS_SESSION := ["load_level", "start_level", "pause_game", "resume_game", "restart_level", "update_help", "open_race", "race_note", "race_friends", "race_back"]


## Returns {command} or {error: {code, message}}.
static func decode(text: String) -> Dictionary:
	var json := JSON.new()
	if json.parse(text) != OK or not json.data is Dictionary:
		return _error("bad_message", "not a JSON object")
	var m: Dictionary = json.data
	if m.get("v") != VERSION:
		return _error("bad_version", "expected protocol %d, got %s" % [VERSION, m.get("v")])
	var type := str(m.get("type", ""))
	if not type in COMMANDS:
		return _error("unknown_command", "unsupported command '%s'" % type)
	var payload: Variant = m.get("payload", {})
	if not payload is Dictionary:
		return _error("bad_payload", "payload of '%s' must be an object" % type)
	var session: Variant = m.get("session", "")
	if not session is String or (type in NEEDS_SESSION and session.is_empty()):
		return _error("missing_session", "'%s' needs a session id" % type)
	return {"command": {"type": type, "session": session, "payload": payload}}


static func encode(type: String, session: String, payload: Dictionary) -> String:
	return JSON.stringify({"v": VERSION, "type": type, "session": session, "payload": payload})


static func _error(code: String, message: String) -> Dictionary:
	return {"error": {"code": code, "message": message}}
