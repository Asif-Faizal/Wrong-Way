class_name RaceLink
extends Node
## The live connection to a room. It comes back by itself: the same ticket finds
## the same place again.

signal heard(m: Dictionary)
signal changed(up: bool)
signal ended(why: String)

const VERSION := 2
const PING := 3.0
const SILENCE := 8.0
const PATIENCE := 40.0

var up := false
var look := {}
var _url := ""
var _ticket := ""
var _ws: WebSocketPeer
var _asked := false
var _quiet := 0.0    # seconds since the server last said something
var _down := 0.0     # seconds without a connection
var _again := 0.0    # seconds until the next try
var _ping := 0.0
var _last := 0
var _bye := 0.0


func open(url: String, ticket: String) -> void:
	_url = url
	_ticket = ticket
	_last = Time.get_ticks_msec()
	_dial()


func _dial() -> void:
	_ws = WebSocketPeer.new()
	_ws.inbound_buffer_size = 1 << 18
	_asked = false
	_quiet = 0.0
	if _ws.connect_to_url(_url) != OK:
		_lose()


func say(m: Dictionary) -> void:
	if up:
		_ws.send_text(JSON.stringify(m))


## For good. Leaving tells the room, so nobody waits.
func close() -> void:
	if not up:
		queue_free()
		return
	say({"t": "leave"})
	_ws.close()
	_bye = 2.0
	for s in [heard, changed, ended]:
		for c in s.get_connections():
			s.disconnect(c.callable)
	reparent(get_tree().root)  # until the goodbye is out


func _lose() -> void:
	_ws = null
	_again = 1.0
	if up:
		up = false
		changed.emit(false)


func _process(_delta: float) -> void:
	# By the clock: the game stands still while the phone shows another app.
	var t := Time.get_ticks_msec()
	var delta := (t - _last) / 1000.0
	_last = t
	if _bye > 0.0:
		_bye -= delta
		_ws.poll()
		if _bye <= 0.0 or _ws.get_ready_state() == WebSocketPeer.STATE_CLOSED:
			queue_free()
		return
	if not up:
		_down += minf(delta, 1.0)
		if _down > PATIENCE:
			set_process(false)
			ended.emit("we could not reach the room.")
			return
	if _ws == null:
		_again -= delta
		if _again <= 0.0:
			_dial()
		return
	_ws.poll()
	match _ws.get_ready_state():
		WebSocketPeer.STATE_OPEN:
			if not _asked:
				_asked = true
				_ws.send_text(JSON.stringify({"t": "join", "v": VERSION, "ticket": _ticket, "look": look}))
			while _ws != null and _ws.get_available_packet_count() > 0:
				_quiet = 0.0
				_read(_ws.get_packet().get_string_from_utf8())
			_ping -= delta
			if up and _ping <= 0.0:
				_ping = PING
				say({"t": "ping", "at": t})
			_quiet += minf(delta, 1.0)
			if _quiet > SILENCE:
				_ws.close()
				_lose()
		WebSocketPeer.STATE_CLOSED:
			_lose()
		_:
			_quiet += minf(delta, 1.0)
			if _quiet > SILENCE:
				_lose()


func _read(text: String) -> void:
	var m: Variant = JSON.parse_string(text)
	if not m is Dictionary:
		return
	if m.get("t") == "no":
		set_process(false)
		up = false
		ended.emit(str(m.get("why", "")))
		return
	if not up:
		up = true
		_down = 0.0
		changed.emit(true)
	heard.emit(m)
