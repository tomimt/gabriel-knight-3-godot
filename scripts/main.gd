extends Node

# Entry point for interpreter app
const INTERPRETER_SCENE = "res://scenes/interpreter.tscn"
const LAUNCH_SEQUENCE_SCENE = "res://scenes/launch_sequence.tscn"
const MAIN_MENU_SCENE = "res://scenes/main_menu.tscn"
const STARTUP_CONFIG_FILE = "res://config/game_startup.cfg"
const RESTORE_STATE_FILE = "user://restore_state.cfg"
const DEFAULT_START_LOCATION = "R25"
const DEFAULT_START_TIMEBLOCK = "110A"

func _ready():
	_configure_dynamic_resolution()
	await _run_launch_sequence()
	await _run_title_menu()

func _configure_dynamic_resolution() -> void:
	var root_window := get_tree().root
	root_window.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	root_window.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_IGNORE
	root_window.content_scale_factor = 1.0
	_sync_render_resolution_to_window_size()
	if not root_window.is_connected("size_changed", Callable(self, "_on_root_window_size_changed")):
		root_window.size_changed.connect(_on_root_window_size_changed)

func _on_root_window_size_changed() -> void:
	_sync_render_resolution_to_window_size()

func _sync_render_resolution_to_window_size() -> void:
	var root_window := get_tree().root
	var size := root_window.size
	if size.x > 0 and size.y > 0:
		root_window.content_scale_size = size

func _run_launch_sequence() -> void:
	var launch_packed_scene = ResourceLoader.load(LAUNCH_SEQUENCE_SCENE)
	if not launch_packed_scene:
		push_warning("Could not load launch sequence scene: %s" % LAUNCH_SEQUENCE_SCENE)
		return
	var launch_sequence = launch_packed_scene.instantiate()
	if not launch_sequence:
		push_warning("Could not instantiate launch sequence: %s" % LAUNCH_SEQUENCE_SCENE)
		return
	add_child(launch_sequence)
	if launch_sequence.has_signal("launch_sequence_finished"):
		await launch_sequence.launch_sequence_finished

func _run_title_menu() -> void:
	var menu_packed_scene = ResourceLoader.load(MAIN_MENU_SCENE)
	if not menu_packed_scene:
		push_error("Could not load main menu scene: %s" % MAIN_MENU_SCENE)
		_start_interpreter()
		return

	var menu = menu_packed_scene.instantiate()
	if not menu:
		push_error("Could not instantiate main menu scene: %s" % MAIN_MENU_SCENE)
		_start_interpreter()
		return

	add_child(menu)
	menu.show_status("Select an option")

	while is_instance_valid(menu):
		await menu.action_selected
		var action = String(menu.selected_action)
		if action == menu.ACTION_PLAY:
			menu.set_interaction_enabled(false)
			menu.show_status("Playing intro...")
			await _play_long_intro_video()
			menu.queue_free()
			_start_interpreter_with_state(DEFAULT_START_LOCATION, DEFAULT_START_TIMEBLOCK, true)
			return
		if action == menu.ACTION_INTRO:
			menu.set_interaction_enabled(false)
			menu.show_status("Playing intro...")
			await _play_long_intro_video()
			if is_instance_valid(menu):
				menu.show_status("Select an option")
				menu.set_interaction_enabled(true)
			continue
		if action == menu.ACTION_RESTORE:
			# Save games (GK3SaveManager): the interpreter opens its restore screen.
			if not GK3SaveManager.list_saves().is_empty():
				menu.queue_free()
				_start_interpreter_with_state(DEFAULT_START_LOCATION, DEFAULT_START_TIMEBLOCK, false, true)
				return
			if _restore_saved_game():
				menu.queue_free()
				return
			menu.show_status("No saved games found yet.")
			continue
		if action == menu.ACTION_QUIT:
			get_tree().quit()
			return

func _play_long_intro_video() -> void:
	var launch_packed_scene = ResourceLoader.load(LAUNCH_SEQUENCE_SCENE)
	if not launch_packed_scene:
		push_warning("Could not load launch sequence scene for intro playback")
		return
	var launch_sequence = launch_packed_scene.instantiate()
	if not launch_sequence:
		push_warning("Could not instantiate launch sequence scene for intro playback")
		return
	launch_sequence.clip_id_filter = "intro"
	launch_sequence.force_include_first_run = true
	launch_sequence.update_launch_run_state = false
	add_child(launch_sequence)
	if launch_sequence.has_signal("launch_sequence_finished"):
		await launch_sequence.launch_sequence_finished

func _start_interpreter() -> void:
	var startup = _read_startup_config()
	_start_interpreter_with_state(startup.get("start_location", DEFAULT_START_LOCATION), startup.get("start_timeblock", DEFAULT_START_TIMEBLOCK))

# `new_game`: show the timeblock card first (gengine GEngine::StartGame).
func _start_interpreter_with_state(location: String, timeblock: String, new_game := false, restore := false) -> void:
	var packed_scene = ResourceLoader.load(INTERPRETER_SCENE)
	if not packed_scene:
		push_error("Could not load interpreter scene: %s" % INTERPRETER_SCENE)
		return
	var scene = packed_scene.instantiate()
	var normalized_location = str(location).strip_edges().to_upper()
	var normalized_timeblock = str(timeblock).strip_edges().to_upper()
	if normalized_location == "":
		normalized_location = DEFAULT_START_LOCATION
	if normalized_timeblock == "":
		normalized_timeblock = DEFAULT_START_TIMEBLOCK
	scene.set("start_location", normalized_location)
	scene.set("start_timeblock", normalized_timeblock)
	scene.set("show_start_timeblock_card", new_game)
	scene.set("open_load_screen_on_start", restore)
	add_child(scene)
	var gp := get_tree().root.get_node_or_null("GameProgress")
	if gp != null:
		gp.set_timeblock(normalized_timeblock)
	_store_restore_state(normalized_location, normalized_timeblock)
	print("Gabriel Knight 3 Interpreter started at %s (%s/%s)" % [INTERPRETER_SCENE, normalized_location, normalized_timeblock])

func _restore_saved_game() -> bool:
	var state = _read_restore_state()
	if state.is_empty():
		return false
	var location = str(state.get("start_location", "")).strip_edges().to_upper()
	var timeblock = str(state.get("start_timeblock", "")).strip_edges().to_upper()
	if location == "" or timeblock == "":
		return false
	_start_interpreter_with_state(location, timeblock)
	return true

func _store_restore_state(location: String, timeblock: String) -> void:
	var cfg = ConfigFile.new()
	cfg.set_value("save", "StartLocation", location)
	cfg.set_value("save", "StartTimeblock", timeblock)
	var err = cfg.save(RESTORE_STATE_FILE)
	if err != OK:
		push_warning("Could not write restore save file %s (error %d)" % [RESTORE_STATE_FILE, err])

func _read_restore_state() -> Dictionary:
	var cfg = ConfigFile.new()
	if cfg.load(RESTORE_STATE_FILE) != OK:
		return {}
	return {
		"start_location": str(cfg.get_value("save", "StartLocation", "")).strip_edges().to_upper(),
		"start_timeblock": str(cfg.get_value("save", "StartTimeblock", "")).strip_edges().to_upper(),
	}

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
