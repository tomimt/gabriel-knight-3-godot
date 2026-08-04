extends Node

# Entry point for interpreter app
const INTERPRETER_SCENE = "res://scenes/interpreter.tscn"
const LAUNCH_SEQUENCE_SCRIPT = "res://scripts/launch_sequence.gd"
const STARTUP_CONFIG_FILE = "res://config/game_startup.cfg"
const DEFAULT_START_LOCATION = "R25"
const DEFAULT_START_TIMEBLOCK = "110A"

func _ready():
	await _run_launch_sequence()
	_start_interpreter()

func _run_launch_sequence() -> void:
	var launch_script = ResourceLoader.load(LAUNCH_SEQUENCE_SCRIPT)
	if not launch_script:
		push_warning("Could not load launch sequence script: %s" % LAUNCH_SEQUENCE_SCRIPT)
		return
	var launch_sequence = launch_script.new()
	if not launch_sequence:
		push_warning("Could not instantiate launch sequence: %s" % LAUNCH_SEQUENCE_SCRIPT)
		return
	add_child(launch_sequence)
	if launch_sequence.has_signal("launch_sequence_finished"):
		await launch_sequence.launch_sequence_finished

func _start_interpreter() -> void:
	var packed_scene = ResourceLoader.load(INTERPRETER_SCENE)
	if not packed_scene:
		push_error("Could not load interpreter scene: %s" % INTERPRETER_SCENE)
		return
	var scene = packed_scene.instantiate()
	var startup = _read_startup_config()
	scene.set("start_location", startup.get("start_location", DEFAULT_START_LOCATION))
	scene.set("start_timeblock", startup.get("start_timeblock", DEFAULT_START_TIMEBLOCK))
	add_child(scene)
	print("Gabriel Knight 3 Interpreter started at %s (%s/%s)" % [INTERPRETER_SCENE, startup.get("start_location", DEFAULT_START_LOCATION), startup.get("start_timeblock", DEFAULT_START_TIMEBLOCK)])

func _read_startup_config() -> Dictionary:
	var config = ConfigFile.new()
	if config.load(STARTUP_CONFIG_FILE) != OK:
		return {
			"start_location": DEFAULT_START_LOCATION,
			"start_timeblock": DEFAULT_START_TIMEBLOCK,
		}
	var location = str(config.get_value("startup", "StartLocation", DEFAULT_START_LOCATION)).strip_edges().to_upper()
	var timeblock = str(config.get_value("startup", "StartTimeblock", DEFAULT_START_TIMEBLOCK)).strip_edges().to_upper()
	if location == "":
		location = DEFAULT_START_LOCATION
	if timeblock == "":
		timeblock = DEFAULT_START_TIMEBLOCK
	return {
		"start_location": location,
		"start_timeblock": timeblock,
	}
