extends Node3D

var asset_loader
var texture_replacer
const MAX_INITIAL_SCENE_TEXTURES = 256
const MAX_SCENE_LIGHTS = 64
const SCENE_LIGHT_INSET_FACTOR = 0.55
const LIGHT_COLOR_SAMPLE_GRID = 8
const ENABLE_SCENE_LIGHT_SHADOWS = false
const ENABLE_GENERATED_NORMAL_MAPS = true
const GENERATED_NORMAL_STRENGTH = 1.0
const OUTDOOR_SUN_ENERGY = 1.6
const OUTDOOR_AMBIENT_ENERGY = 0.7
const INDOOR_AMBIENT_ENERGY = 0.28
const DEFAULT_START_LOCATION = "R25"
const DEFAULT_START_TIMEBLOCK = "110A"
const CAMERA_WALK_SPEED = 2.0
const CAMERA_SPRINT_SPEED = 6.0
const CAMERA_MOUSE_SENSITIVITY = 0.0025
const CAMERA_PITCH_LIMIT = 1.5
const ENABLE_DEBUG_CAMERA_CONTROLS = true
const FLIP_SCENE_GEOMETRY_X = true
@export var start_location := DEFAULT_START_LOCATION
@export var start_timeblock := DEFAULT_START_TIMEBLOCK
var camera_yaw = 0.0
var camera_pitch = 0.0
var camera_captured = false
var ignore_next_mouse_motion = false
var sif_camera_index = 0
var sif_cameras = []
var camera_debug_label = null
var scene_preview_center = Vector3.ZERO
var scene_preview_size = Vector3.ONE
var scene_preview_bounds_center = Vector3.ZERO
var scene_selector = null
var available_scenes = []
var current_scene_key = ""
var current_result_data = {}
var current_report_label = null
var current_scene_is_interior = false
var cached_mul_textures = []
var cached_mul_asset_name = ""
var cached_surface_light_colors = {}

func _ready():
	print("Interpreter ready")
	var report = Label.new()
	report.name = "ArchiveReport"
	report.position = Vector2(24, 24)
	report.add_theme_font_size_override("font_size", 18)
	add_child(report)
	camera_debug_label = Label.new()
	camera_debug_label.name = "CameraDebug"
	camera_debug_label.position = Vector2(24, 56)
	camera_debug_label.add_theme_font_size_override("font_size", 16)
	camera_debug_label.modulate = Color(0.95, 0.95, 0.7)
	add_child(camera_debug_label)
	var ui_container = Control.new()
	ui_container.name = "SceneSelectorUI"
	ui_container.layout_mode = 1
	ui_container.anchor_right = 1.0
	ui_container.anchor_bottom = 0.0
	add_child(ui_container)
	scene_selector = OptionButton.new()
	scene_selector.name = "SceneSelector"
	scene_selector.position = Vector2(24, 96)
	scene_selector.custom_minimum_size = Vector2(220, 32)
	scene_selector.add_theme_font_size_override("font_size", 16)
	ui_container.add_child(scene_selector)
	set_process_input(true)
	set_process(true)
	_configure_scene_sun()

	var al_res = ResourceLoader.load("res://scripts/asset_loader.gd")
	if not al_res:
		push_error("Could not resolve script res://scripts/asset_loader.gd")
		return
	asset_loader = al_res.new()

	var tr_res = ResourceLoader.load("res://scripts/texture_replacer.gd")
	if not tr_res:
		push_error("Could not resolve script res://scripts/texture_replacer.gd")
		return
	texture_replacer = tr_res.new()

	var config = ConfigFile.new()
	var path_cfg = "res://config/gabriel_knight_3_paths.cfg"
	var err = config.load(path_cfg)
	if err != OK:
		push_error("Could not read config file (%s): %s" % [path_cfg, err])
		return

	print("Config sections: %s" % config.get_sections())
	var data_dir = ""
	var result_data: Dictionary = {}
	if not config.has_section("paths"):
		push_error("Config section [paths] missing in %s" % path_cfg)
		# Fallback path when config is not available
		var fallback = "D:/pelit/gog/Games/Gabriel Knight 3/Data"
		print("Using fallback DataDir: %s" % fallback)
		data_dir = fallback
		# skip section checks and continue with fallback
		data_dir = data_dir.strip_edges()
		data_dir = str(data_dir).replace("\\", "/")
		if data_dir.ends_with("/"):
			data_dir = data_dir.substr(0, data_dir.length() - 1)
		print("Loading game data from normalized: %s" % data_dir)
		result_data = await load_game_folder_incremental(data_dir)
		_print_data_summary(result_data)
	if result_data.get("ok", false):
		current_result_data = result_data
		_reset_scene_runtime_caches()
		current_report_label = report
		_show_archive_report(result_data, report)
		_build_scene_selector(result_data)
		_show_selected_scene(result_data, report)

	data_dir = config.get_value("paths", "DataDir", "")
	print("Config read DataDir raw: [%s]" % str(data_dir))
	if data_dir == "":
		# also support alternate key names
		data_dir = config.get_value("paths", "data_dir", "")
		print("Config read data_dir raw: [%s]" % str(data_dir))
	if data_dir == "":
		push_error("DataDir is not configured in config/gabriel_knight_3_paths.cfg")
		return
	var lzo_helper = config.get_value("paths", "LzoHelper", "res://native/bin/gk3_lzo_extract.exe")
	asset_loader.set_lzo_helper_path(ProjectSettings.globalize_path(str(lzo_helper)))
	var ffmpeg_helper = str(config.get_value("paths", "FFmpeg", "ffmpeg"))
	if ffmpeg_helper.begins_with("res://"):
		ffmpeg_helper = ProjectSettings.globalize_path(ffmpeg_helper)
	asset_loader.set_ffmpeg_path(ffmpeg_helper)
	data_dir = data_dir.strip_edges()
	data_dir = str(data_dir).replace("\\", "/")
	if data_dir.ends_with("/"):
		data_dir = data_dir.substr(0, data_dir.length() - 1)

	print("Loading game data from normalized: %s" % data_dir)
	result_data = await load_game_folder_incremental(data_dir)
	_print_data_summary(result_data)
	current_result_data = result_data
	_reset_scene_runtime_caches()
	current_report_label = report
	_show_archive_report(result_data, report)
	_build_scene_selector(result_data)
	_show_selected_scene(result_data, report)

func _reset_scene_runtime_caches() -> void:
	cached_mul_textures = []
	cached_mul_asset_name = ""
	cached_surface_light_colors.clear()


func load_game_folder(path: String) -> Dictionary:
	return asset_loader.load_game_data(path)

func load_game_folder_incremental(path: String) -> Dictionary:
	return await asset_loader.load_game_data_incremental(path)

func replace_texture(model_path: String, texture_path: String) -> void:
	texture_replacer.apply_texture(model_path, texture_path)

func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var keycode = event.keycode
		var physical_keycode = event.physical_keycode
		if keycode == KEY_ESCAPE or physical_keycode == KEY_ESCAPE:
			camera_captured = false
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
			return
		if keycode in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_SPACE, KEY_CTRL]:
			if ENABLE_DEBUG_CAMERA_CONTROLS:
				_capture_camera_mouse()
		elif keycode == KEY_ENTER:
			if ENABLE_DEBUG_CAMERA_CONTROLS:
				_capture_camera_mouse()
		elif keycode == KEY_TAB or physical_keycode == KEY_TAB:
			_cycle_sif_camera()
		return
	if event is InputEventMouseButton and event.pressed:
		if not ENABLE_DEBUG_CAMERA_CONTROLS:
			return
		var ui_control = get_node_or_null("SceneSelectorUI/SceneSelector") as Control
		if ui_control != null and ui_control.get_global_rect().has_point(get_viewport().get_mouse_position()):
			return
		_capture_camera_mouse()
		return
	if event is InputEventMouseMotion:
		if not camera_captured:
			return
		if ignore_next_mouse_motion:
			ignore_next_mouse_motion = false
			return
		camera_yaw -= event.relative.x * CAMERA_MOUSE_SENSITIVITY
		camera_pitch = clamp(camera_pitch - event.relative.y * CAMERA_MOUSE_SENSITIVITY, -CAMERA_PITCH_LIMIT, CAMERA_PITCH_LIMIT)
		_apply_camera_rotation()

func _unhandled_input(event: InputEvent) -> void:
	_input(event)

func _process(delta: float) -> void:
	if Input.is_key_pressed(KEY_TAB):
		_cycle_sif_camera()
		return

	var camera = get_node_or_null("Camera3D") as Camera3D
	if not camera or not camera_captured:
		return

	var movement = Vector3.ZERO
	var control_basis = Basis(Vector3.UP, camera_yaw)
	var forward = -control_basis.z
	var right = control_basis.x
	if Input.is_physical_key_pressed(KEY_W):
		movement += forward
	if Input.is_physical_key_pressed(KEY_S):
		movement -= forward
	if Input.is_physical_key_pressed(KEY_A):
		movement -= right
	if Input.is_physical_key_pressed(KEY_D):
		movement += right
	if Input.is_physical_key_pressed(KEY_SPACE):
		movement += Vector3.UP
	if Input.is_physical_key_pressed(KEY_CTRL):
		movement -= Vector3.UP
	if movement == Vector3.ZERO:
		return

	var speed = CAMERA_SPRINT_SPEED if Input.is_physical_key_pressed(KEY_SHIFT) else CAMERA_WALK_SPEED
	camera.position += movement.normalized() * speed * delta
	_apply_camera_rotation()

func _capture_camera_mouse() -> void:
	if camera_captured:
		return
	var camera = get_node_or_null("Camera3D") as Camera3D
	if camera:
		camera_yaw = camera.rotation.y
		camera_pitch = clamp(camera.rotation.x, -CAMERA_PITCH_LIMIT, CAMERA_PITCH_LIMIT)
		_apply_camera_rotation()
	camera_captured = true
	ignore_next_mouse_motion = true
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	print("Camera controls captured: WASD + mouse")

func _configure_scene_sun() -> void:
	var sun = get_node_or_null("DirectionalLight3D") as DirectionalLight3D
	if not sun:
		return
	sun.name = "SceneSun"
	sun.position = Vector3(18.0, 24.0, 18.0)
	sun.rotation_degrees = Vector3(-35.0, 45.0, 0.0)
	sun.light_color = Color(1.0, 0.96, 0.9)
	sun.light_energy = OUTDOOR_SUN_ENERGY
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 120.0
	sun.directional_shadow_fade_start = 0.6
	sun.shadow_normal_bias = 0.05
	sun.shadow_bias = 0.02
	sun.shadow_blur = 1.5
	sun.light_angular_distance = 0.25
	var world_environment = _get_scene_environment()
	if not world_environment:
		world_environment = WorldEnvironment.new()
		world_environment.name = "SceneEnvironment"
		add_child(world_environment)
	var environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.08, 0.1, 0.14)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.52, 0.58, 0.68)
	environment.ambient_light_energy = OUTDOOR_AMBIENT_ENERGY
	world_environment.environment = environment

func _get_scene_environment() -> WorldEnvironment:
	var world_environment = get_node_or_null("SceneEnvironment") as WorldEnvironment
	if world_environment:
		return world_environment
	return get_node_or_null("WorldEnvironment") as WorldEnvironment

func _scene_has_skybox(scene_info: Dictionary) -> bool:
	var skybox = scene_info.get("skybox", {})
	for key in skybox.keys():
		var value = str(skybox.get(key, "")).strip_edges()
		if value != "":
			return true
	return false

func _apply_scene_lighting_profile(scene_info: Dictionary) -> void:
	var sun = get_node_or_null("DirectionalLight3D") as DirectionalLight3D
	if not sun:
		return
	var world_environment = _get_scene_environment()
	if not world_environment:
		world_environment = WorldEnvironment.new()
		world_environment.name = "SceneEnvironment"
		add_child(world_environment)
	if world_environment.environment == null:
		world_environment.environment = Environment.new()
	var environment = world_environment.environment
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.08, 0.1, 0.14)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	current_scene_is_interior = not _scene_has_skybox(scene_info)
	if current_scene_is_interior:
		sun.visible = false
		sun.light_energy = 0.0
		environment.ambient_light_color = Color(0.38, 0.4, 0.45)
		environment.ambient_light_energy = INDOOR_AMBIENT_ENERGY
	else:
		sun.visible = true
		sun.light_energy = OUTDOOR_SUN_ENERGY
		environment.ambient_light_color = Color(0.52, 0.58, 0.68)
		environment.ambient_light_energy = OUTDOOR_AMBIENT_ENERGY
	print("Lighting profile: %s" % ("interior" if current_scene_is_interior else "exterior"))

func _apply_camera_rotation() -> void:
	var camera = get_node_or_null("Camera3D") as Camera3D
	if camera:
		camera.rotation = Vector3(camera_pitch, camera_yaw, 0.0)

func _print_data_summary(result_data: Dictionary) -> void:
	print("Game data summary: ok=%s files=%d archives=%d" % [
		result_data.get("ok", false),
		result_data.get("files", []).size(),
		result_data.get("brn", {}).size(),
	])

func _show_archive_report(result_data: Dictionary, report: Label) -> void:
	if not result_data.get("ok", false):
		report.text = "GK3 data folder could not be opened"
		return

	var lines = ["GK3 Barn archive index", "Data: %s" % result_data.get("data_dir", "")]
	lines.append("Scene geometry: loading...")
	for archive_name in result_data.get("brn", {}).keys():
		var archive = result_data["brn"][archive_name]
		var entries = archive.get("entries", [])
		lines.append("%s: %d entries" % [archive_name, entries.size()])

	report.text = "\n".join(lines)

func _canonical_scene_key(scene_name: String) -> String:
	var normalized = scene_name.strip_edges()
	if normalized.length() <= 2:
		return normalized
	var suffix = normalized.substr(normalized.length() - 2, 2)
	if suffix.begins_with("_") and (suffix[1] >= "A" and suffix[1] <= "Z" or suffix[1] >= "a" and suffix[1] <= "z" or suffix[1] >= "0" and suffix[1] <= "9"):
		return normalized.substr(0, normalized.length() - 2)
	return normalized

func _build_scene_selector(result_data: Dictionary) -> void:
	if scene_selector == null:
		return
	var scene_names = []
	var scene_keys = []
	for archive_name in result_data.get("brn", {}).keys():
		for entry in result_data["brn"][archive_name].get("entries", []):
			if entry.get("referenced_barn", "") != "":
				continue
			if not entry.get("valid_bounds", false):
				continue
			var entry_name = entry.get("name", "")
			if entry_name.to_upper().ends_with(".SCN"):
				if asset_loader.find_asset(result_data, entry_name).is_empty():
					continue
				var scene_key = _canonical_scene_key(entry_name.get_basename())
				if not scene_keys.has(scene_key):
					scene_keys.append(scene_key)
					scene_names.append(scene_key)
	if scene_names.is_empty():
		scene_names = [start_location]
		scene_keys = [start_location]
	scene_selector.clear()
	available_scenes = scene_keys
	for scene_name in scene_names:
		scene_selector.add_item(scene_name)
	var preferred_scene_key = _find_scene_key_for_start_location(available_scenes)
	if preferred_scene_key != "":
		current_scene_key = preferred_scene_key
	elif current_scene_key == "" and available_scenes.size() > 0:
		current_scene_key = available_scenes[0]
	var current_index = available_scenes.find(current_scene_key)
	if current_index >= 0:
		scene_selector.select(current_index)
	else:
		if available_scenes.size() > 0:
			current_scene_key = available_scenes[0]
			scene_selector.select(0)
	if not scene_selector.is_connected("item_selected", self._on_scene_selected):
		scene_selector.item_selected.connect(_on_scene_selected)

func _find_scene_key_for_start_location(scene_keys: Array) -> String:
	var wanted = start_location.strip_edges().to_upper()
	if wanted == "":
		return ""
	for scene_key in scene_keys:
		if str(scene_key).strip_edges().to_upper() == wanted:
			return scene_key
	return ""

func _resolve_scene_asset_name(result_data: Dictionary, scene_key: String) -> String:
	var candidates = [scene_key + ".SCN", scene_key + "_A.SCN", scene_key + "_B.SCN"]
	for candidate in candidates:
		if not asset_loader.find_asset(result_data, candidate).is_empty():
			return candidate
	var discovered = asset_loader.list_asset_names(result_data, scene_key, [".SCN"], 16)
	for candidate in discovered:
		if candidate.to_upper().ends_with(".SCN") and not asset_loader.find_asset(result_data, candidate).is_empty():
			return candidate
	return ""

func _on_scene_selected(index: int) -> void:
	if index < 0 or index >= available_scenes.size():
		return
	current_scene_key = available_scenes[index]
	if current_result_data.is_empty() or current_report_label == null:
		return
	_show_selected_scene(current_result_data, current_report_label)

func _free_node_now(node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()

func _clear_scene_preview_nodes() -> void:
	var stale_nodes: Array[Node] = []
	for child in get_children():
		if child.name == "BSPPreview" or child.name == "SceneAssetLabel":
			stale_nodes.append(child)
			continue
		if child is Node3D and child.name.begins_with("BSP"):
			stale_nodes.append(child)
			continue
		if child.name.begins_with("BSPAmbientLight"):
			stale_nodes.append(child)
			continue
		if child.name == "SkyboxRoot" or child.name == "SceneAudio" or child.name == "SceneMusic":
			stale_nodes.append(child)
			continue
		if child.name == "Player" or child.name == "SIFProxyRoot":
			stale_nodes.append(child)

	for node in stale_nodes:
		if node is AudioStreamPlayer:
			(node as AudioStreamPlayer).stop()
		_free_node_now(node)

	var camera = get_node_or_null("Camera3D") as Camera3D
	if camera:
		var old_skybox = camera.get_node_or_null("Skybox")
		if old_skybox:
			_free_node_now(old_skybox)

func _show_selected_scene(result_data: Dictionary, report: Label) -> void:
	_clear_scene_preview_nodes()
	current_scene_is_interior = false
	var active_location_key = _resolve_state_location_for_scene(result_data, current_scene_key)
	var selected_scene_asset = _resolve_scene_asset_name(result_data, current_scene_key)
	var scene_entry = asset_loader.find_asset(result_data, selected_scene_asset)
	if not scene_entry.is_empty():
		print("Selected scene asset: %s" % selected_scene_asset)
		var scene_info = asset_loader.decode_gk3_scene_asset(asset_loader.read_asset(result_data, selected_scene_asset))
		_apply_scene_lighting_profile(scene_info)
		var chosen_bsp = scene_info.get("bsp", "")
		if chosen_bsp != "":
			_show_first_bsp(result_data, report, chosen_bsp)
			show_scene_preview_for_asset(result_data, report, selected_scene_asset)
			_show_scene_playable_state(result_data, report, current_scene_key)
			_show_scene_skybox(result_data, report, selected_scene_asset)
			_show_scene_audio(result_data, report, active_location_key)
			return
	_apply_scene_lighting_profile({})
	_show_first_bsp(result_data, report, current_scene_key)
	_show_scene_playable_state(result_data, report, current_scene_key)
	_show_scene_skybox(result_data, report, _resolve_scene_asset_name(result_data, current_scene_key))
	_show_scene_audio(result_data, report, active_location_key)

func show_scene_preview_for_asset(result_data: Dictionary, _report: Label, scene_asset_name: String) -> void:
	var scene_entry = asset_loader.find_asset(result_data, scene_asset_name)
	if scene_entry.is_empty():
		return
	var scene_info = asset_loader.decode_gk3_scene_asset(asset_loader.read_asset(result_data, scene_asset_name))
	var bsp_name = scene_info.get("bsp", "")
	var bsp_entry = asset_loader.find_asset(result_data, bsp_name) if bsp_name != "" else {}
	if bsp_entry.is_empty():
		return
	print("Previewing scene asset %s -> BSP %s" % [scene_asset_name, bsp_name])
	var scene_label = Label.new()
	scene_label.name = "SceneAssetLabel"
	scene_label.text = scene_asset_name
	scene_label.position = Vector2(24, 140)
	scene_label.add_theme_font_size_override("font_size", 14)
	scene_label.modulate = Color(0.9, 0.9, 0.9)
	add_child(scene_label)

func _show_first_bsp(result_data: Dictionary, report: Label, scene_name: String = "") -> void:
	print("Scene geometry: searching BSP resources")
	var placeholder = get_node_or_null("Sphere")
	if placeholder:
		placeholder.visible = false

	var scene_bsp_name = scene_name if scene_name != "" else _resolve_scene_bsp_name(result_data)
	var entry = asset_loader.find_asset(result_data, scene_bsp_name) if scene_bsp_name != "" else {}
	if entry.is_empty():
		entry = asset_loader.find_first_asset_with_extension(result_data, ".BSP")
	if entry.is_empty():
		print("Scene geometry: no BSP resource found")
		report.text += "\nScene geometry: no BSP resource found"
		return
	print("Scene geometry candidate: %s compression=%d" % [entry.get("name", ""), entry.get("compression", 0)])
	var data = asset_loader.read_asset(result_data, entry.get("name", ""))
	if data.is_empty():
		print("Scene geometry blocked: could not load %s" % entry.get("name", ""))
		report.text += "\nScene geometry blocked: could not load %s" % entry.get("name", "")
		return
	var geometry = asset_loader.decode_gk3_bsp(data)
	if not geometry.get("ok", false):
		print("Scene geometry blocked: could not decode %s" % entry.get("name", ""))
		report.text += "\nScene geometry blocked: could not decode %s" % entry.get("name", "")
		return

	var mesh = ArrayMesh.new()
	var surface_materials = []
	var textured_surface_count = 0
	var attempted_texture_names = {}
	var texture_cache = {}
	var normal_texture_cache = {}
	var unresolved_texture_names = {}
	var mesh_surface_groups = {}
	for source_surface_index in geometry["surface_indices"].keys():
		var texture_name = ""
		if source_surface_index >= 0 and source_surface_index < geometry["surface_names"].size():
			texture_name = geometry["surface_names"][source_surface_index]
		var group_key = texture_name if texture_name != "" else "__surface_%d" % int(source_surface_index)
		if not mesh_surface_groups.has(group_key):
			mesh_surface_groups[group_key] = {
				"texture_name": texture_name,
				"indices": PackedInt32Array(),
			}
		var group = mesh_surface_groups[group_key]
		var combined_indices: PackedInt32Array = group["indices"]
		for index in geometry["surface_indices"][source_surface_index]:
			combined_indices.append(index)
		group["indices"] = combined_indices
		mesh_surface_groups[group_key] = group

	for group_key in mesh_surface_groups.keys():
		var group = mesh_surface_groups[group_key]
		var surface_arrays = []
		surface_arrays.resize(Mesh.ARRAY_MAX)
		surface_arrays[Mesh.ARRAY_VERTEX] = geometry["vertices"]
		surface_arrays[Mesh.ARRAY_TEX_UV] = geometry["uvs"]
		if geometry.has("normals") and geometry["normals"].size() == geometry["vertices"].size():
			surface_arrays[Mesh.ARRAY_NORMAL] = geometry["normals"]
		surface_arrays[Mesh.ARRAY_INDEX] = group["indices"]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface_arrays)
		var texture_name = group.get("texture_name", "")
		if texture_name != "" and _resolve_texture_asset_name(result_data, texture_name) == "":
			unresolved_texture_names[texture_name] = true
		var material = _create_surface_material(result_data, texture_name, attempted_texture_names, texture_cache, normal_texture_cache)
		if material.albedo_texture != null:
			textured_surface_count += 1
		surface_materials.append(material)
	var instance = MeshInstance3D.new()
	instance.name = "BSPPreview"
	instance.mesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var bounds_min = geometry["vertices"][0]
	var bounds_max = bounds_min
	for vertex in geometry["vertices"]:
		bounds_min = bounds_min.min(vertex)
		bounds_max = bounds_max.max(vertex)
	var bounds_center = (bounds_min + bounds_max) * 0.5
	var bounds_size = bounds_max - bounds_min
	var largest_extent = max(bounds_size.x, max(bounds_size.y, bounds_size.z))
	var preview_scale = 6.0 / max(largest_extent, 0.001)
	if FLIP_SCENE_GEOMETRY_X:
		instance.position = Vector3(bounds_center.x, -bounds_center.y, -bounds_center.z) * preview_scale
		instance.scale = Vector3(-preview_scale, preview_scale, preview_scale)
	else:
		instance.position = -bounds_center * preview_scale
		instance.scale = Vector3.ONE * preview_scale
	scene_preview_bounds_center = bounds_center
	scene_preview_center = Vector3.ZERO
	scene_preview_size = bounds_size * preview_scale
	for material_index in range(surface_materials.size()):
		instance.set_surface_override_material(material_index, surface_materials[material_index])
	add_child(instance)
	_create_scene_lights(result_data, geometry, preview_scale, instance.position, bounds_center, FLIP_SCENE_GEOMETRY_X)
	var camera = get_node_or_null("Camera3D") as Camera3D
	if camera:
		camera.position = Vector3(0, 0, 10)
		camera.look_at(Vector3.ZERO, Vector3.UP)
		camera.near = 0.01
		camera.far = 1000.0
	print("Scene geometry bounds: min=%s max=%s extent=%s" % [bounds_min, bounds_max, bounds_size])
	print("Scene textures applied: %d/%d surfaces" % [textured_surface_count, surface_materials.size()])
	if unresolved_texture_names.size() > 0:
		var unresolved_samples = unresolved_texture_names.keys().slice(0, 12)
		print("Scene unresolved textures: %d (samples: %s)" % [unresolved_texture_names.size(), ", ".join(unresolved_samples)])
	print("Scene ambient lights: %d/%d" % [min(geometry["lights"].size(), MAX_SCENE_LIGHTS), geometry["lights"].size()])
	print("Scene geometry opened: %s (%d vertices, %d triangles)" % [entry.get("name", ""), geometry["vertices"].size(), geometry["indices"].size() / 3])
	report.text += "\nScene geometry opened: %s (%d vertices, %d triangles)" % [entry.get("name", ""), geometry["vertices"].size(), geometry["indices"].size() / 3]
	report.text += "\nScene textures applied: %d/%d surfaces" % [textured_surface_count, surface_materials.size()]
	if unresolved_texture_names.size() > 0:
		report.text += "\nUnresolved textures: %d" % unresolved_texture_names.size()

func _show_scene_playable_state(result_data: Dictionary, report: Label, scene_key: String) -> void:
	var location_key = _resolve_state_location_for_scene(result_data, scene_key)
	var general_sif = asset_loader.find_asset(result_data, location_key + ".SIF")
	var timeblock_sif = asset_loader.find_asset(result_data, location_key + start_timeblock + ".SIF")
	var scene_asset_name = location_key + "_A.SCN"
	var scene_asset = asset_loader.find_asset(result_data, scene_asset_name)
	var general_info = {"actors": [], "models": [], "positions": {}, "cameras": []}
	var timeblock_info = {"actors": [], "models": [], "positions": {}, "cameras": []}
	var scene_bsp_name = ""
	var lines = ["Playable scene state: %s / %s" % [location_key, start_timeblock]]
	lines.append("General SIF: %s" % ("ready" if not general_sif.is_empty() else "missing"))
	lines.append("Timeblock SIF: %s" % ("ready" if not timeblock_sif.is_empty() else "missing"))
	lines.append("Scene asset: %s" % ("ready" if not scene_asset.is_empty() else "missing"))
	if not scene_asset.is_empty():
		var scene_info = asset_loader.decode_gk3_scene_asset(asset_loader.read_asset(result_data, scene_asset_name))
		scene_bsp_name = scene_info.get("bsp", "")
		lines.append("Resolved geometry: %s" % scene_bsp_name)
	if not general_sif.is_empty():
		general_info = asset_loader.decode_gk3_sif(asset_loader.read_asset(result_data, location_key + ".SIF"))
		lines.append("Scene actors/models: %d/%d" % [general_info.get("actors", []).size(), general_info.get("models", []).size()])
		print("General scene actors/models: %d/%d" % [general_info.get("actors", []).size(), general_info.get("models", []).size()])
	if not timeblock_sif.is_empty():
		timeblock_info = asset_loader.decode_gk3_sif(asset_loader.read_asset(result_data, location_key + start_timeblock + ".SIF"))
		lines.append("Timeblock actors/models: %d/%d" % [timeblock_info.get("actors", []).size(), timeblock_info.get("models", []).size()])
		print("Timeblock scene actors/models: %d/%d" % [timeblock_info.get("actors", []).size(), timeblock_info.get("models", []).size()])
	if general_sif.is_empty() or timeblock_sif.is_empty() or scene_asset.is_empty():
		var candidates = asset_loader.list_asset_names(result_data, location_key, [".SIF", ".SCN"], 16)
		print("Playable scene candidates: %s" % ", ".join(candidates))
		lines.append("Candidates: %s" % ", ".join(candidates))
	if not general_sif.is_empty() or not timeblock_sif.is_empty():
		print("Playable scene state ready: %s / %s" % [location_key, start_timeblock])
		print("Playable scene active: %s -> %s" % [scene_asset_name, scene_bsp_name if scene_bsp_name != "" else "<fallback BSP>"])
		_instantiate_sif_entities(general_info, timeblock_info)
		_apply_initial_scene_camera(general_info, timeblock_info)
		var parsed_room_cameras = general_info.get("room_cameras", []) + timeblock_info.get("room_cameras", [])
		print("SIF room camera diagnostics: general=%d timeblock=%d total=%d" % [general_info.get("room_cameras", []).size(), timeblock_info.get("room_cameras", []).size(), parsed_room_cameras.size()])
		for camera_entry in parsed_room_cameras:
			print("SIF room camera entry: %s -> pos=%s angle=%s default=%s" % [camera_entry.get("name", "<unnamed>"), camera_entry.get("pos", Vector3.ZERO), camera_entry.get("angle", ""), camera_entry.get("default", false)])
		var selected_room_camera = _select_initial_room_camera(general_info, timeblock_info)
		print("SIF initial room camera selected: %s -> preview-pos=%s fov=%s" % [selected_room_camera.get("name", "<unnamed>"), _transform_to_preview_space(selected_room_camera.get("pos", Vector3.ZERO)), selected_room_camera.get("fov", "")])
		report.text += "\n" + "\n".join(lines)
	else:
		print("Playable scene state incomplete: %s / %s" % [location_key, start_timeblock])
		report.text += "\n" + "\n".join(lines)

func _show_first_playable_scene(result_data: Dictionary, report: Label) -> void:
	_show_scene_playable_state(result_data, report, start_location)

func _resolve_state_location_for_scene(result_data: Dictionary, scene_key: String) -> String:
	var normalized_key = scene_key.strip_edges().to_upper()
	if normalized_key != "":
		var has_general = not asset_loader.find_asset(result_data, normalized_key + ".SIF").is_empty()
		var has_timeblock = not asset_loader.find_asset(result_data, normalized_key + start_timeblock + ".SIF").is_empty()
		if has_general or has_timeblock:
			return normalized_key
	return start_location.strip_edges().to_upper()

func _resolve_scene_bsp_name(result_data: Dictionary) -> String:
	var candidates = [start_location + "_A.SCN", start_location + ".SCN", start_location + "_B.SCN"]
	for scene_asset_name in candidates:
		var scene_entry = asset_loader.find_asset(result_data, scene_asset_name)
		if scene_entry.is_empty():
			continue
		var scene_info = asset_loader.decode_gk3_scene_asset(asset_loader.read_asset(result_data, scene_asset_name))
		var bsp_name = scene_info.get("bsp", "")
		if bsp_name != "":
			return bsp_name
	return ""

func _create_surface_material(result_data: Dictionary, texture_name: String, attempted_texture_names: Dictionary, texture_cache: Dictionary, normal_texture_cache: Dictionary) -> StandardMaterial3D:
	var material = StandardMaterial3D.new()
	material.albedo_color = Color(0.45, 0.62, 0.74)
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	material.alpha_scissor_threshold = 0.1
	material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	material.normal_enabled = true
	material.roughness = 0.9
	material.metallic = 0.0
	material.normal_scale = 2.0
	var resolved_texture_name = _resolve_texture_asset_name(result_data, texture_name)
	if texture_cache.has(resolved_texture_name):
		material.albedo_texture = texture_cache[resolved_texture_name]
		if normal_texture_cache.has(resolved_texture_name):
			material.normal_texture = normal_texture_cache[resolved_texture_name]
		return material
	if resolved_texture_name == "" or attempted_texture_names.size() >= MAX_INITIAL_SCENE_TEXTURES:
		return material
	attempted_texture_names[resolved_texture_name] = true
	var texture_data = asset_loader.read_asset(result_data, resolved_texture_name)
	var texture_image = asset_loader.decode_gk3_texture(texture_data)
	if texture_image != null:
		var texture = ImageTexture.create_from_image(texture_image)
		texture_cache[resolved_texture_name] = texture
		material.albedo_texture = texture
		if ENABLE_GENERATED_NORMAL_MAPS:
			var normal_image = _generate_normal_map_from_albedo(texture_image)
			if normal_image != null:
				var normal_texture = ImageTexture.create_from_image(normal_image)
				normal_texture_cache[resolved_texture_name] = normal_texture
				material.normal_texture = normal_texture
	return material

func _generate_normal_map_from_albedo(source_image: Image) -> Image:
	if source_image == null:
		return null

	var image = source_image.duplicate()
	if image.get_format() != Image.FORMAT_RGBA8:
		image.convert(Image.FORMAT_RGBA8)

	var width = image.get_width()
	var height = image.get_height()
	if width < 2 or height < 2:
		return null

	var normal_image = Image.create(width, height, false, Image.FORMAT_RGBA8)
	for y in range(height):
		for x in range(width):
			var center = image.get_pixel(x, y)
			if center.a <= 0.001:
				normal_image.set_pixel(x, y, Color(0.5, 0.5, 1.0, 0.0))
				continue

			var h_center = center.get_luminance()
			var h_l = image.get_pixel(max(x - 1, 0), y).get_luminance()
			var h_r = image.get_pixel(min(x + 1, width - 1), y).get_luminance()
			var h_u = image.get_pixel(x, max(y - 1, 0)).get_luminance()
			var h_d = image.get_pixel(x, min(y + 1, height - 1)).get_luminance()
			var h_ul = image.get_pixel(max(x - 1, 0), max(y - 1, 0)).get_luminance()
			var h_ur = image.get_pixel(min(x + 1, width - 1), max(y - 1, 0)).get_luminance()
			var h_dl = image.get_pixel(max(x - 1, 0), min(y + 1, height - 1)).get_luminance()
			var h_dr = image.get_pixel(min(x + 1, width - 1), min(y + 1, height - 1)).get_luminance()

			var dx = ((h_r - h_l) + 0.5 * ((h_ur + h_dr) - (h_ul + h_dl))) * GENERATED_NORMAL_STRENGTH
			var dy = ((h_d - h_u) + 0.5 * ((h_dl + h_dr) - (h_ul + h_ur))) * GENERATED_NORMAL_STRENGTH
			var detail = abs(h_center - 0.5) * 0.35
			var normal = Vector3(-dx, -dy, 1.0 - detail).normalized()
			normal_image.set_pixel(x, y, Color(normal.x * 0.5 + 0.5, normal.y * 0.5 + 0.5, normal.z * 0.5 + 0.5, center.a))

	return normal_image

func _instantiate_sif_entities(general_info: Dictionary, timeblock_info: Dictionary) -> void:
	var scene_instance = get_node_or_null("BSPPreview")
	if not scene_instance:
		return
	var old_entities = scene_instance.get_node_or_null("SIFEntities")
	if old_entities:
		old_entities.queue_free()
	var entity_root = Node3D.new()
	entity_root.name = "SIFEntities"
	scene_instance.add_child(entity_root)

	var positions = general_info.get("positions", {}).duplicate()
	positions.merge(timeblock_info.get("positions", {}), true)

	var actor_index = 0
	for actor in general_info.get("actors", []) + timeblock_info.get("actors", []):
		if actor.get("hidden", false):
			continue
		var fallback_position = Vector3(actor_index * 80.0, 30.0, 0.0)
		var entity_position = _resolve_sif_position(positions, actor, fallback_position)
		var label = actor.get("noun", actor.get("model", actor.get("label", "Actor")))
		var style = _build_proxy_style(actor, true)
		var proxy_name = "Player" if actor.get("ego", false) else "Actor_%d" % actor_index
		_create_entity_proxy(entity_root, proxy_name, label, entity_position, style)
		actor_index += 1

	var model_index = 0
	for model in general_info.get("models", []) + timeblock_info.get("models", []):
		var model_type = str(model.get("type", "scene")).to_lower()
		if not _should_show_model_proxy(model, model_type):
			continue
		var fallback_position = Vector3(model_index * 80.0, 15.0, 80.0)
		var entity_position = _resolve_sif_position(positions, model, fallback_position)
		var label = model.get("noun", model.get("model", model.get("label", "Prop")))
		if label == "":
			label = model.get("name", "Prop")
		var style = _build_proxy_style(model, false)
		_create_entity_proxy(entity_root, "Prop_%d" % model_index, label, entity_position, style)
		model_index += 1

func _apply_initial_scene_camera(general_info: Dictionary, timeblock_info: Dictionary) -> void:
	var camera = get_node_or_null("Camera3D") as Camera3D
	if not camera:
		return
	var room_cameras = []
	for camera_entry in general_info.get("room_cameras", []):
		room_cameras.append(camera_entry)
	for camera_entry in timeblock_info.get("room_cameras", []):
		room_cameras.append(camera_entry)
	sif_cameras = room_cameras
	sif_camera_index = 0
	if room_cameras.is_empty():
		camera.position = Vector3(0, 0, 10)
		camera.look_at(Vector3.ZERO, Vector3.UP)
		_update_camera_debug("No room cameras available")
		return

	var initial_camera = _select_initial_room_camera(general_info, timeblock_info)
	_apply_room_camera_view(camera, initial_camera)
	_update_camera_debug("Room camera: %s" % str(initial_camera.get("name", "camera")))

func _select_initial_room_camera(general_info: Dictionary, timeblock_info: Dictionary) -> Dictionary:
	var room_cameras = []
	for camera_entry in general_info.get("room_cameras", []):
		room_cameras.append(camera_entry)
	for camera_entry in timeblock_info.get("room_cameras", []):
		room_cameras.append(camera_entry)
	if room_cameras.is_empty():
		var fallback_position_camera = _resolve_initial_position_camera_name(general_info, timeblock_info)
		if fallback_position_camera != "":
			for candidate in general_info.get("cameras", []) + timeblock_info.get("cameras", []):
				if str(candidate.get("name", "")).to_lower() == fallback_position_camera.to_lower():
					print("No room cameras parsed; using start-position camera: %s" % fallback_position_camera)
					return candidate
		print("No room cameras parsed; using scene-centered fallback camera")
		return {"name": "fallback", "pos": Vector3(0, 0, 10), "angle": "0,0", "fov": 75.0}
	var override_camera_name = _resolve_initial_position_camera_name(general_info, timeblock_info)
	if override_camera_name != "":
		for candidate in room_cameras:
			if str(candidate.get("name", "")).to_lower() == override_camera_name.to_lower():
				print("Initial camera override from start position: %s" % override_camera_name)
				return candidate
	var default_camera = {}
	for candidate in room_cameras:
		if bool(candidate.get("default", false)):
			default_camera = candidate
	if not default_camera.is_empty():
		return default_camera
	return room_cameras[0]

func _resolve_initial_position_camera_name(general_info: Dictionary, timeblock_info: Dictionary) -> String:
	var actor_lists = [timeblock_info.get("actors", []), general_info.get("actors", [])]
	for actor_list in actor_lists:
		for actor in actor_list:
			if not bool(actor.get("ego", false)):
				continue
			var position_name = str(actor.get("pos", actor.get("position", actor.get("position_name", "")))).strip_edges()
			if position_name == "":
				continue
			var position_data = timeblock_info.get("positions", {}).get(position_name, null)
			if position_data == null:
				position_data = general_info.get("positions", {}).get(position_name, null)
			if position_data is Dictionary:
				var camera_name = str(position_data.get("camera", "")).strip_edges()
				if camera_name != "":
					return camera_name
	return ""

func _cycle_sif_camera() -> void:
	if sif_cameras.is_empty():
		_update_camera_debug("No SIF cameras available")
		return
	var camera = get_node_or_null("Camera3D") as Camera3D
	if not camera:
		return
	sif_camera_index = (sif_camera_index + 1) % sif_cameras.size()
	var next_camera = sif_cameras[sif_camera_index]
	print("SIF camera switched to %s" % str(next_camera.get("name", "camera")))
	_apply_room_camera_view(camera, next_camera)
	_update_camera_debug("SIF camera: %s" % str(next_camera.get("name", "camera")))

func _update_camera_debug(message: String) -> void:
	if camera_debug_label != null:
		camera_debug_label.text = message

func _apply_room_camera_view(camera: Camera3D, room_camera: Dictionary) -> void:
	var camera_position = _transform_to_preview_space(room_camera.get("pos", Vector3.ZERO))
	camera.position = camera_position
	var camera_fov = str(room_camera.get("fov", "")).strip_edges()
	if camera_fov != "":
		camera.fov = float(camera_fov)
	var look_target = camera.position + Vector3(0, 0, -32)
	var camera_angle = str(room_camera.get("angle", "")).strip_edges()
	camera_angle = camera_angle.replace("{", "").replace("}", "")
	camera_angle = camera_angle.replace("(", "").replace(")", "")
	if camera_angle != "" and camera_angle.find(",") >= 0:
		var angle_parts = camera_angle.split(",")
		if angle_parts.size() >= 2:
			var yaw = -deg_to_rad(float(angle_parts[0].strip_edges()))
			var pitch = deg_to_rad(float(angle_parts[1].strip_edges()))
			var direction = Vector3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw))
			camera_yaw = yaw
			camera_pitch = pitch
			_apply_camera_rotation()
			camera.look_at(camera.position + direction * 32.0, Vector3.UP)
			return
	camera_yaw = 0.0
	camera_pitch = -0.35
	_apply_camera_rotation()
	camera.look_at(look_target, Vector3.UP)

func _get_bsp_preview_scale() -> float:
	var preview_node = get_node_or_null("BSPPreview") as Node3D
	if not preview_node:
		return 1.0
	return max(preview_node.scale.x, max(preview_node.scale.y, preview_node.scale.z))

func _get_bsp_preview_origin() -> Vector3:
	return scene_preview_center

func _resolve_sif_position(positions: Dictionary, record: Dictionary, fallback_position: Vector3) -> Vector3:
	var position_name = record.get("pos", "")
	if position_name == "" and record.has("position"):
		position_name = record["position"]
	if position_name == "" and record.has("position_name"):
		position_name = record["position_name"]
	if position_name != "" and positions.has(position_name):
		return _transform_to_preview_space(positions[position_name].get("pos", fallback_position))
	return _transform_to_preview_space(fallback_position)

func _transform_to_preview_space(world_position: Vector3) -> Vector3:
	var preview_scale = _get_bsp_preview_scale()
	var relative_position = world_position - scene_preview_bounds_center
	return relative_position * preview_scale

func _should_show_model_proxy(model: Dictionary, model_type: String) -> bool:
	if model.get("hidden", false):
		return false
	return true

func _build_proxy_style(record: Dictionary, actor: bool) -> Dictionary:
	var style = {"shape": "prop", "color": Color(0.95, 0.65, 0.25), "size": Vector3(24.0, 24.0, 24.0)}
	if actor:
		style["shape"] = "actor"
		style["size"] = Vector3(18.0, 36.0, 18.0)
		style["color"] = Color(0.25, 0.85, 0.45)
		if record.get("ego", false):
			style["color"] = Color(0.95, 0.68, 0.25)
		return style

	var model_type = str(record.get("type", "prop")).to_lower()
	if model_type == "gasprop":
		style["color"] = Color(0.70, 0.42, 0.95)
		style["size"] = Vector3(20.0, 32.0, 20.0)
	elif model_type == "scene":
		style["color"] = Color(0.30, 0.75, 0.95)
		style["size"] = Vector3(28.0, 20.0, 14.0)
		style["shape"] = "interactable"
	elif model_type == "hittest":
		style["color"] = Color(0.95, 0.42, 0.32)
		style["size"] = Vector3(24.0, 24.0, 12.0)
		style["shape"] = "interactable"
	elif model_type == "prop":
		style["color"] = Color(0.95, 0.65, 0.25)
		style["size"] = Vector3(24.0, 24.0, 24.0)
	else:
		style["color"] = Color(0.72, 0.72, 0.72)
		style["size"] = Vector3(20.0, 20.0, 20.0)
	return style

func _create_entity_proxy(parent: Node3D, proxy_name: String, label: String, proxy_position: Vector3, style: Dictionary) -> void:
	var proxy_root = Node3D.new()
	proxy_root.name = proxy_name
	proxy_root.position = proxy_position
	parent.add_child(proxy_root)

	var material = StandardMaterial3D.new()
	material.albedo_color = style.get("color", Color(0.9, 0.6, 0.2))
	material.emission_enabled = true
	material.emission = material.albedo_color * 0.25
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	var body = MeshInstance3D.new()
	body.name = "Body"
	body.mesh = _build_proxy_mesh(style.get("shape", "prop"), style.get("size", Vector3(24.0, 24.0, 24.0)))
	body.material_override = material
	proxy_root.add_child(body)

	var base = MeshInstance3D.new()
	base.name = "Base"
	var base_mesh = CylinderMesh.new()
	base_mesh.top_radius = 12.0
	base_mesh.bottom_radius = 16.0
	base_mesh.height = 2.0
	base.mesh = base_mesh
	base.material_override = material
	base.position = Vector3(0.0, -18.0, 0.0)
	proxy_root.add_child(base)

	var name_label = Label3D.new()
	name_label.text = label
	name_label.position = Vector3(0, 36.0, 0)
	name_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	name_label.font_size = 24
	name_label.modulate = material.albedo_color
	proxy_root.add_child(name_label)

	if str(style.get("shape", "")) == "interactable":
		var interact_body = StaticBody3D.new()
		interact_body.name = "Interactable"
		interact_body.input_ray_pickable = true
		proxy_root.add_child(interact_body)

		var collider = CollisionShape3D.new()
		var shape = BoxShape3D.new()
		shape.size = style.get("size", Vector3(24.0, 24.0, 24.0))
		collider.shape = shape
		interact_body.add_child(collider)

		interact_body.input_event.connect(_on_interactable_input_event.bind(label))

func _build_proxy_mesh(shape: String, size: Vector3) -> Mesh:
	if shape == "actor":
		var capsule = CapsuleMesh.new()
		capsule.radius = max(size.x * 0.5, 8.0)
		capsule.height = max(size.y, 16.0)
		return capsule
	if shape == "interactable":
		var prism = BoxMesh.new()
		prism.size = size
		return prism
	var box = BoxMesh.new()
	box.size = size
	return box

func _on_interactable_input_event(_camera: Camera3D, event: InputEvent, _position: Vector3, _normal: Vector3, _shape_idx: int, noun_label: String) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		print("Interactable clicked: %s" % noun_label)
		_update_camera_debug("Interact: %s" % noun_label)

func _create_scene_lights(result_data: Dictionary, geometry: Dictionary, preview_scale: float, preview_position: Vector3, bounds_center: Vector3, mirror_x: bool = false) -> void:
	var mul_textures = _get_cached_mul_textures(result_data)
	var range_multiplier = 1.05 if current_scene_is_interior else 0.65
	var energy_scale = 3.0 if current_scene_is_interior else 2.0
	var energy_bias = 1.0 if current_scene_is_interior else 0.6
	var min_energy = 0.65 if current_scene_is_interior else 0.3
	var max_energy = 4.5 if current_scene_is_interior else 3.0
	for light_data in geometry.get("lights", []).slice(0, MAX_SCENE_LIGHTS):
		var light = OmniLight3D.new()
		var surface_index = int(light_data.get("surface", 0))
		light.name = "BSPAmbientLight_%d" % surface_index
		var source_position = light_data["position"]
		var inset_distance = light_data["radius"] * SCENE_LIGHT_INSET_FACTOR
		var inset_position = source_position.move_toward(bounds_center, inset_distance)
		var preview_light_position = inset_position * preview_scale
		if mirror_x:
			preview_light_position.x = -preview_light_position.x
		light.position = preview_light_position + preview_position
		light.omni_range = max(light_data["radius"] * preview_scale * range_multiplier, 0.45)
		var color = _surface_light_color(mul_textures, surface_index)
		light.light_color = color
		light.light_energy = clamp(color.get_luminance() * energy_scale + energy_bias, min_energy, max_energy)
		light.shadow_enabled = ENABLE_SCENE_LIGHT_SHADOWS
		light.shadow_normal_bias = 0.0
		light.shadow_bias = 0.0
		light.shadow_blur = 0.0
		light.light_specular = 0.0
		add_child(light)

func _get_cached_mul_textures(result_data: Dictionary) -> Array:
	if cached_mul_textures.size() > 0:
		return cached_mul_textures

	var mul_asset_name = ""
	for archive_name in result_data.get("brn", {}).keys():
		for entry in result_data["brn"][archive_name].get("entries", []):
			var entry_name = entry.get("name", "")
			if entry_name.to_upper().ends_with(".MUL"):
				mul_asset_name = entry_name
				break
		if mul_asset_name != "":
			break

	if mul_asset_name == "":
		return []

	cached_mul_asset_name = mul_asset_name
	var mul_entry = asset_loader.find_asset(result_data, mul_asset_name)
	if mul_entry.is_empty():
		return []

	var mul_data = asset_loader.read_asset(result_data, mul_asset_name)
	var mul_info = asset_loader.decode_gk3_mul(mul_data)
	if not mul_info.get("ok", false):
		return []

	cached_mul_textures = mul_info.get("textures", [])
	return cached_mul_textures

func _surface_light_color(mul_textures: Array, surface_index: int) -> Color:
	var default_color = Color(1.0, 0.82, 0.62)
	if mul_textures.is_empty() or surface_index < 0 or surface_index >= mul_textures.size():
		return default_color
	if cached_surface_light_colors.has(surface_index):
		return cached_surface_light_colors[surface_index]

	var texture = mul_textures[surface_index]
	if texture == null:
		cached_surface_light_colors[surface_index] = default_color
		return default_color

	var width = texture.get_width()
	var height = texture.get_height()
	if width <= 0 or height <= 0:
		cached_surface_light_colors[surface_index] = default_color
		return default_color

	var step_x = max(1, int(ceil(float(width) / float(LIGHT_COLOR_SAMPLE_GRID))))
	var step_y = max(1, int(ceil(float(height) / float(LIGHT_COLOR_SAMPLE_GRID))))
	var accum_r = 0.0
	var accum_g = 0.0
	var accum_b = 0.0
	var sample_count = 0
	for y in range(0, height, step_y):
		for x in range(0, width, step_x):
			var sample = texture.get_pixel(x, y)
			accum_r += sample.r
			accum_g += sample.g
			accum_b += sample.b
			sample_count += 1

	if sample_count <= 0:
		cached_surface_light_colors[surface_index] = default_color
		return default_color

	var color = Color(accum_r / sample_count, accum_g / sample_count, accum_b / sample_count, 1.0)
	cached_surface_light_colors[surface_index] = color
	return color

func _show_scene_skybox(result_data: Dictionary, report: Label, scene_asset_name: String = "") -> void:
	var resolved_scene_asset = scene_asset_name
	if resolved_scene_asset == "":
		resolved_scene_asset = _resolve_scene_asset_name(result_data, current_scene_key)
	if resolved_scene_asset == "":
		resolved_scene_asset = start_location + "_A.SCN"
	var scene_entry = asset_loader.find_asset(result_data, resolved_scene_asset)
	if scene_entry.is_empty():
		report.text += "\nSkybox: %s missing" % resolved_scene_asset
		return
	var scene_data = asset_loader.read_asset(result_data, resolved_scene_asset)
	var scene_info = asset_loader.decode_gk3_scene_asset(scene_data)
	var skybox_names = scene_info.get("skybox", {})
	if skybox_names.is_empty():
		report.text += "\nSkybox: no faces defined in %s" % resolved_scene_asset
		return
	var loaded_faces = _create_camera_skybox(result_data, skybox_names)
	print("Skybox loaded: %d/%d faces" % [loaded_faces, skybox_names.size()])
	report.text += "\nSkybox: %d/%d faces loaded" % [loaded_faces, skybox_names.size()]

func _create_camera_skybox(result_data: Dictionary, skybox_names: Dictionary) -> int:
	var camera = get_node_or_null("Camera3D") as Camera3D
	if not camera:
		return 0
	var old_skybox = camera.get_node_or_null("Skybox")
	if old_skybox:
		_free_node_now(old_skybox)
	var skybox = Node3D.new()
	skybox.name = "Skybox"
	camera.add_child(skybox)
	var corrected_names = skybox_names.duplicate()
	var original_front = corrected_names.get("front", "")
	corrected_names["front"] = corrected_names.get("back", "")
	corrected_names["back"] = original_front
	var faces = {
		"left": [Vector3(-50, 0, 0), Vector3(0, PI / 2.0, 0)],
		"right": [Vector3(50, 0, 0), Vector3(0, -PI / 2.0, 0)],
		"front": [Vector3(0, 0, -50), Vector3(0, 0, 0)],
		"back": [Vector3(0, 0, 50), Vector3(0, PI, 0)],
		"up": [Vector3(0, 50, 0), Vector3(PI / 2.0, 0, 0)],
		"down": [Vector3(0, -50, 0), Vector3(-PI / 2.0, 0, 0)],
	}
	var loaded_faces = 0
	for face_name in faces:
		if not corrected_names.has(face_name):
			continue
		var face_texture_name = str(corrected_names.get(face_name, "")).strip_edges()
		if face_texture_name == "":
			continue
		var image = _load_gk3_texture_image(result_data, face_texture_name)
		if image == null:
			continue
		if face_name == "up" or face_name == "down":
			image = _rotate_image_counterclockwise(image)
		var quad = MeshInstance3D.new()
		quad.name = "Skybox_%s" % face_name
		var mesh = QuadMesh.new()
		mesh.size = Vector2(100, 100)
		quad.mesh = mesh
		quad.position = faces[face_name][0]
		quad.rotation = faces[face_name][1]
		var material = StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
		material.albedo_texture = ImageTexture.create_from_image(image)
		quad.material_override = material
		skybox.add_child(quad)
		loaded_faces += 1
	return loaded_faces

func _resolve_texture_asset_name(result_data: Dictionary, texture_name: String) -> String:
	var candidate = texture_name.replace("\u0000", "").strip_edges().trim_prefix("\"").trim_suffix("\"")
	if candidate == "":
		return ""
	if not asset_loader.find_asset(result_data, candidate).is_empty():
		return candidate
	if not candidate.contains("."):
		for extension in [".BMP", ".bmp", ".ACT", ".act", ".TGA", ".tga", ".DDS", ".dds", ".PNG", ".png"]:
			var with_extension = candidate + extension
			if not asset_loader.find_asset(result_data, with_extension).is_empty():
				return with_extension
	return ""

func _load_gk3_texture_image(result_data: Dictionary, texture_name: String) -> Image:
	var resolved_name = _resolve_texture_asset_name(result_data, texture_name)
	if resolved_name == "":
		print("Skybox texture missing: %s" % texture_name)
		return null
	var texture_data = asset_loader.read_asset(result_data, resolved_name)
	return asset_loader.decode_gk3_texture(texture_data)

func _show_scene_audio(result_data: Dictionary, report: Label, location_key: String = "") -> void:
	var old_music = get_node_or_null("SceneMusic") as AudioStreamPlayer
	if old_music:
		old_music.stop()
		_free_node_now(old_music)

	var resolved_location = location_key.strip_edges().to_upper()
	if resolved_location == "":
		resolved_location = start_location.strip_edges().to_upper()

	var soundtrack_names = []
	for sif_name in [resolved_location + ".SIF", resolved_location + start_timeblock + ".SIF"]:
		if asset_loader.find_asset(result_data, sif_name).is_empty():
			continue
		var sif_data = asset_loader.read_asset(result_data, sif_name)
		var sif = asset_loader.decode_gk3_sif(sif_data)
		for soundtrack_name in sif.get("ambient", []):
			if not soundtrack_names.has(soundtrack_name):
				soundtrack_names.append(soundtrack_name)
	print("Scene audio soundtrack references: %d" % soundtrack_names.size())
	var sound_names = []
	for soundtrack_name in soundtrack_names:
		var resolved_soundtrack = _resolve_soundtrack_asset_name(result_data, str(soundtrack_name))
		if resolved_soundtrack == "":
			continue
		var soundtrack_data = asset_loader.read_asset(result_data, resolved_soundtrack)
		var soundtrack = asset_loader.decode_gk3_soundtrack(soundtrack_data)
		for sound_name in soundtrack.get("sounds", []):
			var resolved_audio = _resolve_soundtrack_audio_asset_name(result_data, str(sound_name))
			if resolved_audio != "" and not sound_names.has(resolved_audio):
				sound_names.append(resolved_audio)
	print("Scene audio WAV references: %d" % sound_names.size())
	var chosen_sound = ""
	for sound_name in sound_names:
		chosen_sound = sound_name
		break
	if chosen_sound == "":
		var fallback = asset_loader.find_first_asset_with_extension(result_data, ".WAV")
		chosen_sound = fallback.get("name", "")
	if chosen_sound == "":
		print("Scene audio: no playable WAV reference found")
		report.text += "\nAudio: no WAV soundtrack found"
		return
	var audio_data = asset_loader.read_asset(result_data, chosen_sound)
	var stream = asset_loader.decode_audio_stream(audio_data, chosen_sound)
	if stream == null:
		print("Scene audio: unsupported WAV encoding %s; searching fallback" % chosen_sound)
		var fallback_audio = _find_decodable_wav(result_data)
		if fallback_audio.is_empty():
			report.text += "\nAudio: no supported WAV encoding found"
			return
		chosen_sound = fallback_audio["name"]
		stream = fallback_audio["stream"]
	var player = AudioStreamPlayer.new()
	player.name = "SceneMusic"
	player.stream = stream
	player.volume_db = -8.0
	add_child(player)
	player.play()
	print("Scene audio playing: %s" % chosen_sound)
	report.text += "\nAudio playing: %s" % chosen_sound

func _resolve_soundtrack_asset_name(result_data: Dictionary, soundtrack_name: String) -> String:
	var candidate = soundtrack_name.strip_edges().trim_prefix("\"").trim_suffix("\"")
	if candidate == "":
		return ""
	if not asset_loader.find_asset(result_data, candidate).is_empty():
		return candidate
	if not candidate.contains("."):
		for extension in [".STK", ".stk"]:
			var with_extension = candidate + extension
			if not asset_loader.find_asset(result_data, with_extension).is_empty():
				return with_extension
	return ""

func _resolve_soundtrack_audio_asset_name(result_data: Dictionary, cue_name: String) -> String:
	var candidate = cue_name.strip_edges().trim_prefix("\"").trim_suffix("\"")
	if candidate == "":
		return ""
	if not asset_loader.find_asset(result_data, candidate).is_empty():
		return candidate
	if not candidate.contains("."):
		for extension in [".WAV", ".wav", ".VOX", ".vox"]:
			var with_extension = candidate + extension
			if not asset_loader.find_asset(result_data, with_extension).is_empty():
				return with_extension
	return ""

func _find_decodable_wav(result_data: Dictionary) -> Dictionary:
	var attempts = 0
	for archive_name in asset_loader._archive_priority():
		if not result_data.get("brn", {}).has(archive_name):
			continue
		for entry in result_data["brn"][archive_name].get("entries", []):
			if attempts >= 64:
				return {}
			if not entry.get("name", "").to_lower().ends_with(".wav"):
				continue
			attempts += 1
			var data = asset_loader.read_asset(result_data, entry.get("name", ""))
			var stream = asset_loader.decode_audio_stream(data, entry.get("name", ""))
			if stream != null:
				return {"name": entry.get("name", ""), "stream": stream}
	return {}

func _rotate_image_counterclockwise(source: Image) -> Image:
	var rotated = Image.create(source.get_height(), source.get_width(), false, source.get_format())
	for y in range(source.get_height()):
		for x in range(source.get_width()):
			rotated.set_pixel(y, source.get_width() - 1 - x, source.get_pixel(x, y))
	return rotated
