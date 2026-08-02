extends Node

# Entry point for interpreter app
const INTERPRETER_SCENE = "res://scenes/interpreter.tscn"

func _ready():
	var packed_scene = ResourceLoader.load(INTERPRETER_SCENE)
	if not packed_scene:
		push_error("Could not load interpreter scene: %s" % INTERPRETER_SCENE)
		return
	var scene = packed_scene.instantiate()
	add_child(scene)
	print("Gabriel Knight 3 Interpreter started at %s" % INTERPRETER_SCENE)
