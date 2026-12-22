class_name Bridge
extends Node
## Moves protocol text between this runtime and whoever hosts it.
## Android: the "WrongWayBridge" plugin. Web: window.wrongWayBridge.
## Neither present: standalone development run.

signal received(text: String)

var hosted := false
var _plugin: Object
var _js: JavaScriptObject
var _js_callback: JavaScriptObject


func _ready() -> void:
	if Engine.has_singleton("WrongWayBridge"):
		_plugin = Engine.get_singleton("WrongWayBridge")
		_plugin.connect("command", func(text: String) -> void: received.emit(text))
		hosted = true
	elif OS.has_feature("web"):
		_js = JavaScriptBridge.get_interface("wrongWayBridge")
		if _js != null and _js.hosted:
			_js_callback = JavaScriptBridge.create_callback(
				func(args: Array) -> void: received.emit(str(args[0])))
			_js.attach(_js_callback)
			hosted = true


func send(text: String) -> void:
	if _plugin != null:
		_plugin.call("emitEvent", text)
	elif _js != null and hosted:
		_js.send(text)
	elif OS.is_debug_build() and not hosted:
		print(text)
