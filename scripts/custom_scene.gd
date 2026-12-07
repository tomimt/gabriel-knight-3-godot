class_name GK3CustomScene
extends RefCounted

# A scene's puzzle class, chosen by the SIF [GENERAL] "custom=" key (GK3.exe
# FUN_0050fad5 maps the name to a kind; each kind is a Scene subclass with
# its own vtable). Sheep CallSceneFunction(name) goes to the class's handler
# (vtable +0xe8); the base handler (FUN_00500fcd) just runs the callback.
#
# Kinds: Bridge (TE5), Chess (TE1), Circle (TE3), CoordinateDevice, Laser (CS2),
# Angels (CHU), Holy (TE6), Langolier.

# Hooks set by the interpreter.
var run_sheep := Callable()          # (source: String, done: Callable) -> void
var set_model_visible := Callable()  # (model: String, visible: bool) -> void
var get_nv_count := Callable()       # (noun: String, verb: String) -> int
var set_nv_count := Callable()       # (noun: String, verb: String, count: int) -> void
var inc_nv_count := Callable()       # (noun: String, verb: String) -> void
var ego_noun := Callable()           # () -> String ("GABRIEL" / "GRACE")
var get_var := Callable()            # (name: String) -> int
var set_var := Callable()            # (name: String, value: int) -> void
var get_flag := Callable()           # (name: String) -> bool

var kind := ""

static func create(custom_kind: String) -> GK3CustomScene:
	var scene: GK3CustomScene = null
	match custom_kind.to_lower():
		"angels":
			scene = GK3AngelsScene.new()
		"laser":
			scene = GK3LaserScene.new()
		"chess":
			scene = GK3ChessScene.new()
		"bridge":
			scene = GK3BridgeScene.new()
		"circle":
			scene = GK3CircleScene.new()
		"holy":
			scene = GK3HolyScene.new()
		_:
			scene = GK3CustomScene.new()
	scene.kind = custom_kind
	return scene

# The scene has loaded (models placed); vtable +0x104.
func scene_loaded() -> void:
	pass

# CallSceneFunction(name). done must be called once, when the class is done.
func scene_function(_function_name: String, done: Callable) -> void:
	_finish(done)

# A scene click, before the port's own handling (vtable +0x110; most classes
# return false). object_name is the clicked model or BSP object ("" if none).
func on_click(_object_name: String) -> bool:
	return false

# The scene class's hover (GK3.exe vtable +0x114): the cursor for the object under
# the mouse, or "" to leave it to the normal scene hover (GK3CursorHover).
func hover_cursor(_object_name: String) -> String:
	return ""

func advance(_delta: float) -> void:
	pass

func close() -> void:
	pass

# State saved with the game (the exe persists class fields in the save).
func get_state() -> Dictionary:
	return {}

func set_state(_state: Dictionary) -> void:
	pass

static func _finish(done: Callable) -> void:
	if done.is_valid():
		done.call()

func _show(model: String, on: bool) -> void:
	if set_model_visible.is_valid():
		set_model_visible.call(model, on)

func _nv_count(noun: String, verb: String) -> int:
	return int(get_nv_count.call(noun, verb)) if get_nv_count.is_valid() else 0

func _set_nv_count(noun: String, verb: String, count: int) -> void:
	if set_nv_count.is_valid():
		set_nv_count.call(noun, verb, count)

func _ego() -> String:
	return str(ego_noun.call()).to_upper() if ego_noun.is_valid() else ""

func _sheep(source: String, done := Callable()) -> void:
	if run_sheep.is_valid():
		run_sheep.call(source, done)
	else:
		_finish(done)
