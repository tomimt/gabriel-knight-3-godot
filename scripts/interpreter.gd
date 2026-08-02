extends Node3D

var asset_loader
var texture_replacer
const MAX_INITIAL_SCENE_TEXTURES = 32
const MAX_SCENE_LIGHTS = 64
const SCENE_LIGHT_INSET_FACTOR = 0.25
const START_LOCATION = "CD1"
const START_TIMEBLOCK = "102P"
const CAMERA_WALK_SPEED = 4.0
const CAMERA_SPRINT_SPEED = 12.0
const CAMERA_MOUSE_SENSITIVITY = 0.0025
const CAMERA_PITCH_LIMIT = 1.5
var camera_yaw = 0.0
var camera_pitch = 0.0
var camera_captured = false
var sif_camera_index = 0
var sif_cameras = []
var camera_debug_label = null
var scene_preview_center = Vector3.ZERO
var scene_preview_size = Vector3.ONE
var scene_preview_bounds_center = Vector3.ZERO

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
	var result_data: Dictionary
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
		_show_archive_report(result_data, report)
		_show_first_bsp(result_data, report)
		_show_first_playable_scene(result_data, report)
		_show_scene_skybox(result_data, report)
		_show_scene_audio(result_data, report)
		return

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
	data_dir = data_dir.strip_edges()
	data_dir = str(data_dir).replace("\\", "/")
	if data_dir.ends_with("/"):
		data_dir = data_dir.substr(0, data_dir.length() - 1)

	print("Loading game data from normalized: %s" % data_dir)
	result_data = await load_game_folder_incremental(data_dir)
	_print_data_summary(result_data)
	_show_archive_report(result_data, report)
	_show_first_bsp(result_data, report)
	_show_first_playable_scene(result_data, report)
	_show_scene_skybox(result_data, report)
	_show_scene_audio(result_data, report)


func load_game_folder(path: String) -> Dictionary:
	return asset_loader.load_game_data(path)

func load_game_folder_incremental(path: String) -> Dictionary:
	return await asset_loader.load_game_data_incremental(path)

func replace_texture(model_path: String, texture_path: String) -> void:
	texture_replacer.apply_texture(model_path, texture_path)

func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		var keycode = event.keycode
		if keycode == KEY_ESCAPE:
			camera_captured = false
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		elif keycode in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_SPACE, KEY_CTRL]:
			_capture_camera_mouse()
		elif keycode == KEY_ENTER:
			_capture_camera_mouse()
		elif keycode == KEY_TAB:
			_cycle_sif_camera()
		elif event.physical_keycode == KEY_TAB:
			_cycle_sif_camera()
		return
	if event is InputEventMouseButton and event.pressed:
		_capture_camera_mouse()
		return
	if event is InputEventMouseMotion:
		if not camera_captured:
			_capture_camera_mouse()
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
	var control_basis = Basis(Vector3.UP, camera_yaw) * Basis(Vector3.RIGHT, camera_pitch)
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
	camera_captured = true
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	print("Camera controls captured: WASD + mouse")

func _configure_scene_sun() -> void:
	var sun = get_node_or_null("DirectionalLight3D") as DirectionalLight3D
	if not sun:
		return
	sun.name = "SceneSun"
	sun.position = Vector3(20.0, 30.0, 20.0)
	sun.look_at(Vector3.ZERO, Vector3.UP)
	sun.light_color = Color(1.0, 0.96, 0.9)
	sun.light_energy = 2.15
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 80.0
	sun.directional_shadow_fade_start = 0.8
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.light_angular_distance = 0.35
	var world_environment = get_node_or_null("WorldEnvironment") as WorldEnvironment
	if not world_environment:
		world_environment = WorldEnvironment.new()
		world_environment.name = "SceneEnvironment"
		add_child(world_environment)
	var environment = Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.08, 0.1, 0.14)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.52, 0.58, 0.68)
	environment.ambient_light_energy = 0.7
	world_environment.environment = environment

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

func _show_first_bsp(result_data: Dictionary, report: Label) -> void:
	print("Scene geometry: searching BSP resources")
	var placeholder = get_node_or_null("Sphere")
	if placeholder:
		placeholder.visible = false

	var scene_bsp_name = _resolve_scene_bsp_name(result_data)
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
	var mesh_surface_indices = {}
	for source_surface_index in geometry["surface_indices"].keys():
		var mesh_surface_index = min(int(source_surface_index), 255)
		if not mesh_surface_indices.has(mesh_surface_index):
			mesh_surface_indices[mesh_surface_index] = PackedInt32Array()
		var combined_indices = mesh_surface_indices[mesh_surface_index]
		for index in geometry["surface_indices"][source_surface_index]:
			combined_indices.append(index)
		mesh_surface_indices[mesh_surface_index] = combined_indices
	for surface_index in mesh_surface_indices.keys():
		var surface_arrays = []
		surface_arrays.resize(Mesh.ARRAY_MAX)
		surface_arrays[Mesh.ARRAY_VERTEX] = geometry["vertices"]
		surface_arrays[Mesh.ARRAY_TEX_UV] = geometry["uvs"]
		surface_arrays[Mesh.ARRAY_INDEX] = mesh_surface_indices[surface_index]
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface_arrays)
		var texture_name = ""
		if surface_index >= 0 and surface_index < geometry["surface_names"].size():
			texture_name = geometry["surface_names"][surface_index]
		var material = _create_surface_material(result_data, texture_name, attempted_texture_names, texture_cache)
		if material.albedo_texture != null:
			textured_surface_count += 1
		surface_materials.append(material)
	var instance = MeshInstance3D.new()
	instance.name = "BSPPreview"
	instance.mesh = mesh
	var bounds_min = geometry["vertices"][0]
	var bounds_max = bounds_min
	for vertex in geometry["vertices"]:
		bounds_min = bounds_min.min(vertex)
		bounds_max = bounds_max.max(vertex)
	var bounds_center = (bounds_min + bounds_max) * 0.5
	var bounds_size = bounds_max - bounds_min
	var largest_extent = max(bounds_size.x, max(bounds_size.y, bounds_size.z))
	var preview_scale = 6.0 / max(largest_extent, 0.001)
	instance.position = -bounds_center * preview_scale
	instance.scale = Vector3.ONE * preview_scale
	scene_preview_bounds_center = bounds_center
	scene_preview_center = Vector3.ZERO
	scene_preview_size = bounds_size * preview_scale
	for material_index in range(surface_materials.size()):
		instance.set_surface_override_material(material_index, surface_materials[material_index])
	add_child(instance)
	_create_scene_lights(geometry, preview_scale, instance.position, bounds_center)
	var camera = get_node_or_null("Camera3D") as Camera3D
	if camera:
		camera.position = Vector3(0, 0, 10)
		camera.look_at(Vector3.ZERO, Vector3.UP)
		camera.near = 0.01
		camera.far = 1000.0
	print("Scene geometry bounds: min=%s max=%s extent=%s" % [bounds_min, bounds_max, bounds_size])
	print("Scene textures applied: %d/%d surfaces" % [textured_surface_count, surface_materials.size()])
	print("Scene ambient lights: %d/%d" % [min(geometry["lights"].size(), MAX_SCENE_LIGHTS), geometry["lights"].size()])
	print("Scene geometry opened: %s (%d vertices, %d triangles)" % [entry.get("name", ""), geometry["vertices"].size(), geometry["indices"].size() / 3])
	report.text += "\nScene geometry opened: %s (%d vertices, %d triangles)" % [entry.get("name", ""), geometry["vertices"].size(), geometry["indices"].size() / 3]
	report.text += "\nScene textures applied: %d/%d surfaces" % [textured_surface_count, surface_materials.size()]

func _show_first_playable_scene(result_data: Dictionary, report: Label) -> void:
	var general_sif = asset_loader.find_asset(result_data, START_LOCATION + ".SIF")
	var timeblock_sif = asset_loader.find_asset(result_data, START_LOCATION + START_TIMEBLOCK + ".SIF")
	var scene_asset_name = START_LOCATION + "_A.SCN"
	var scene_asset = asset_loader.find_asset(result_data, scene_asset_name)
	var general_info = {"actors": [], "models": [], "positions": {}, "cameras": []}
	var timeblock_info = {"actors": [], "models": [], "positions": {}, "cameras": []}
	var scene_bsp_name = ""
	var lines = ["Playable scene state: %s / %s" % [START_LOCATION, START_TIMEBLOCK]]
	lines.append("General SIF: %s" % ("ready" if not general_sif.is_empty() else "missing"))
	lines.append("Timeblock SIF: %s" % ("ready" if not timeblock_sif.is_empty() else "missing"))
	lines.append("Scene asset: %s" % ("ready" if not scene_asset.is_empty() else "missing"))
	if not scene_asset.is_empty():
		var scene_info = asset_loader.decode_gk3_scene_asset(asset_loader.read_asset(result_data, scene_asset_name))
		scene_bsp_name = scene_info.get("bsp", "")
		lines.append("Resolved geometry: %s" % scene_bsp_name)
	if not general_sif.is_empty():
		general_info = asset_loader.decode_gk3_sif(asset_loader.read_asset(result_data, START_LOCATION + ".SIF"))
		lines.append("Scene actors/models: %d/%d" % [general_info.get("actors", []).size(), general_info.get("models", []).size()])
		print("General scene actors/models: %d/%d" % [general_info.get("actors", []).size(), general_info.get("models", []).size()])
	if not timeblock_sif.is_empty():
		timeblock_info = asset_loader.decode_gk3_sif(asset_loader.read_asset(result_data, START_LOCATION + START_TIMEBLOCK + ".SIF"))
		lines.append("Timeblock actors/models: %d/%d" % [timeblock_info.get("actors", []).size(), timeblock_info.get("models", []).size()])
		print("Timeblock scene actors/models: %d/%d" % [timeblock_info.get("actors", []).size(), timeblock_info.get("models", []).size()])
	if general_sif.is_empty() or timeblock_sif.is_empty() or scene_asset.is_empty():
		var candidates = asset_loader.list_asset_names(result_data, START_LOCATION, [".SIF", ".SCN"], 16)
		print("Playable scene candidates: %s" % ", ".join(candidates))
		lines.append("Candidates: %s" % ", ".join(candidates))
	if not general_sif.is_empty() and not timeblock_sif.is_empty():
		print("Playable scene state ready: %s / %s" % [START_LOCATION, START_TIMEBLOCK])
		print("Playable scene active: %s -> %s" % [scene_asset_name, scene_bsp_name if scene_bsp_name != "" else "<fallback BSP>"])
		_instantiate_sif_entities(general_info, timeblock_info)
		_apply_sif_camera_preview(general_info, timeblock_info)
		var parsed_cameras = general_info.get("cameras", []) + timeblock_info.get("cameras", [])
		print("SIF camera diagnostics: general=%d timeblock=%d total=%d" % [general_info.get("cameras", []).size(), timeblock_info.get("cameras", []).size(), parsed_cameras.size()])
		for camera_entry in parsed_cameras:
			print("SIF camera entry: %s -> pos=%s angle=%s" % [camera_entry.get("name", "<unnamed>"), camera_entry.get("pos", Vector3.ZERO), camera_entry.get("angle", "")])
		if not parsed_cameras.is_empty():
			print("SIF preview camera selected: %s" % parsed_cameras[0].get("name", "<unnamed>"))
		report.text += "\n" + "\n".join(lines)
	else:
		print("Playable scene state incomplete: %s / %s" % [START_LOCATION, START_TIMEBLOCK])
		report.text += "\n" + "\n".join(lines)

func _resolve_scene_bsp_name(result_data: Dictionary) -> String:
	var candidates = [START_LOCATION + "_A.SCN", START_LOCATION + ".SCN", START_LOCATION + "_B.SCN"]
	for scene_asset_name in candidates:
		var scene_entry = asset_loader.find_asset(result_data, scene_asset_name)
		if scene_entry.is_empty():
			continue
		var scene_info = asset_loader.decode_gk3_scene_asset(asset_loader.read_asset(result_data, scene_asset_name))
		var bsp_name = scene_info.get("bsp", "")
		if bsp_name != "":
			return bsp_name
	return ""

func _create_surface_material(result_data: Dictionary, texture_name: String, attempted_texture_names: Dictionary, texture_cache: Dictionary) -> StandardMaterial3D:
	var material = StandardMaterial3D.new()
	material.albedo_color = Color(0.45, 0.62, 0.74)
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
	material.alpha_scissor_threshold = 0.5
	if texture_cache.has(texture_name):
		material.albedo_texture = texture_cache[texture_name]
		return material
	if texture_name == "" or attempted_texture_names.size() >= MAX_INITIAL_SCENE_TEXTURES:
		return material
	attempted_texture_names[texture_name] = true
	var texture_data = asset_loader.read_asset(result_data, texture_name)
	var texture_image = asset_loader.decode_gk3_texture(texture_data)
	if texture_image != null:
		var texture = ImageTexture.create_from_image(texture_image)
		texture_cache[texture_name] = texture
		material.albedo_texture = texture
	return material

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
		var position = _resolve_sif_position(positions, actor, fallback_position)
		var label = actor.get("noun", actor.get("model", actor.get("label", "Actor")))
		var style = _build_proxy_style(actor, true)
		_create_entity_proxy(entity_root, "Actor_%d" % actor_index, label, position, style)
		actor_index += 1

	var model_index = 0
	for model in general_info.get("models", []) + timeblock_info.get("models", []):
		var model_type = str(model.get("type", "scene")).to_lower()
		if not _should_show_model_proxy(model, model_type):
			continue
		var fallback_position = Vector3(model_index * 80.0, 15.0, 80.0)
		var position = _resolve_sif_position(positions, model, fallback_position)
		var label = model.get("noun", model.get("model", model.get("label", "Prop")))
		if label == "":
			label = model.get("name", "Prop")
		var style = _build_proxy_style(model, false)
		_create_entity_proxy(entity_root, "Prop_%d" % model_index, label, position, style)
		model_index += 1

func _apply_sif_camera_preview(general_info: Dictionary, timeblock_info: Dictionary) -> void:
	var camera = get_node_or_null("Camera3D") as Camera3D
	if not camera:
		return
	var cameras = []
	for camera_entry in general_info.get("cameras", []) + timeblock_info.get("cameras", []):
		cameras.append(camera_entry)
	sif_cameras = cameras
	sif_camera_index = 0
	if cameras.is_empty():
		camera.position = Vector3(0, 0, 10)
		camera.look_at(Vector3.ZERO, Vector3.UP)
		return

	var preview_camera = _select_preferred_sif_camera(cameras)
	_apply_sif_camera_view(camera, preview_camera)

func _select_preferred_sif_camera(cameras: Array) -> Dictionary:
	for candidate in cameras:
		var marker = str(candidate.get("name", "")).to_lower()
		if marker.contains("initial") or marker.contains("default"):
			return candidate
	return cameras[0]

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
	_apply_sif_camera_view(camera, next_camera)
	_update_camera_debug("SIF camera: %s" % str(next_camera.get("name", "camera")))

func _update_camera_debug(message: String) -> void:
	if camera_debug_label != null:
		camera_debug_label.text = message

func _apply_sif_camera_view(camera: Camera3D, preview_camera: Dictionary) -> void:
	var preview_position = _get_safe_preview_camera_position(preview_camera)
	camera.position = preview_position
	var look_target = scene_preview_center
	var preview_angle = str(preview_camera.get("angle", "")).strip_edges()
	if preview_angle != "" and preview_angle.find(",") >= 0:
		var angle_parts = preview_angle.split(",")
		if angle_parts.size() >= 2:
			var yaw = deg_to_rad(float(angle_parts[0].strip_edges()))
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

func _transform_to_preview_space(position: Vector3) -> Vector3:
	var preview_scale = _get_bsp_preview_scale()
	return (position - scene_preview_bounds_center) * preview_scale

func _get_safe_preview_camera_position(preview_camera: Dictionary) -> Vector3:
	var raw_position = preview_camera.get("pos", Vector3.ZERO)
	if raw_position != Vector3.ZERO:
		return _transform_to_preview_space(raw_position)
	var preview_extent = scene_preview_size
	var scene_radius = max(preview_extent.x, max(preview_extent.y, preview_extent.z)) * 0.95
	return scene_preview_center + Vector3(0.0, scene_radius * 0.35, scene_radius * 1.15)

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
		return _transform_to_preview_space(positions[position_name])
	return _transform_to_preview_space(fallback_position)

func _should_show_model_proxy(model: Dictionary, model_type: String) -> bool:
	if model.get("hidden", false):
		return false
	if model_type in ["scene", "hittest"]:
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
	elif model_type == "prop":
		style["color"] = Color(0.95, 0.65, 0.25)
		style["size"] = Vector3(24.0, 24.0, 24.0)
	else:
		style["color"] = Color(0.72, 0.72, 0.72)
		style["size"] = Vector3(20.0, 20.0, 20.0)
	return style

func _create_entity_proxy(parent: Node3D, proxy_name: String, label: String, position: Vector3, style: Dictionary) -> void:
	var proxy_root = Node3D.new()
	proxy_root.name = proxy_name
	proxy_root.position = position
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

func _build_proxy_mesh(shape: String, size: Vector3) -> Mesh:
	if shape == "actor":
		var capsule = CapsuleMesh.new()
		capsule.radius = max(size.x * 0.5, 8.0)
		capsule.height = max(size.y, 16.0)
		return capsule
	var box = BoxMesh.new()
	box.size = size
	return box

func _create_scene_lights(geometry: Dictionary, preview_scale: float, preview_position: Vector3, bounds_center: Vector3) -> void:
	for light_data in geometry.get("lights", []).slice(0, MAX_SCENE_LIGHTS):
		var light = OmniLight3D.new()
		light.name = "BSPAmbientLight_%d" % light_data.get("surface", 0)
		var source_position = light_data["position"]
		var inset_distance = light_data["radius"] * SCENE_LIGHT_INSET_FACTOR
		var inset_position = source_position.move_toward(bounds_center, inset_distance)
		light.position = inset_position * preview_scale + preview_position
		light.omni_range = max(light_data["radius"] * preview_scale, 0.25)
		light.light_color = Color(1.0, 0.82, 0.62)
		light.light_energy = 1.5
		light.shadow_enabled = false
		add_child(light)

func _show_scene_skybox(result_data: Dictionary, report: Label) -> void:
	var scene_entry = asset_loader.find_asset(result_data, "CD1_A.SCN")
	if scene_entry.is_empty():
		report.text += "\nSkybox: CD1_A.SCN missing"
		return
	var scene_data = asset_loader.read_asset(result_data, "CD1_A.SCN")
	var scene_info = asset_loader.decode_gk3_scene_asset(scene_data)
	var skybox_names = scene_info.get("skybox", {})
	if skybox_names.is_empty():
		report.text += "\nSkybox: no faces defined in CD1_A.SCN"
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
		old_skybox.queue_free()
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
		var image = _load_gk3_texture_image(result_data, corrected_names[face_name])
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

func _load_gk3_texture_image(result_data: Dictionary, texture_name: String) -> Image:
	var texture_data = asset_loader.read_asset(result_data, texture_name)
	return asset_loader.decode_gk3_texture(texture_data)

func _show_scene_audio(result_data: Dictionary, report: Label) -> void:
	var soundtrack_names = []
	for sif_name in [START_LOCATION + ".SIF", START_LOCATION + START_TIMEBLOCK + ".SIF"]:
		var sif_data = asset_loader.read_asset(result_data, sif_name)
		var sif = asset_loader.decode_gk3_sif(sif_data)
		for soundtrack_name in sif.get("ambient", []):
			if not soundtrack_names.has(soundtrack_name):
				soundtrack_names.append(soundtrack_name)
	print("Scene audio soundtrack references: %d" % soundtrack_names.size())
	var sound_names = []
	for soundtrack_name in soundtrack_names:
		var soundtrack_data = asset_loader.read_asset(result_data, soundtrack_name)
		var soundtrack = asset_loader.decode_gk3_soundtrack(soundtrack_data)
		for sound_name in soundtrack.get("sounds", []):
			if not sound_names.has(sound_name):
				sound_names.append(sound_name)
	print("Scene audio WAV references: %d" % sound_names.size())
	var chosen_sound = ""
	for sound_name in sound_names:
		if not asset_loader.find_asset(result_data, sound_name).is_empty():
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
	var stream = asset_loader.decode_wav_stream(audio_data)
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
			var stream = asset_loader.decode_wav_stream(data)
			if stream != null:
				return {"name": entry.get("name", ""), "stream": stream}
	return {}

func _rotate_image_counterclockwise(source: Image) -> Image:
	var rotated = Image.create(source.get_height(), source.get_width(), false, source.get_format())
	for y in range(source.get_height()):
		for x in range(source.get_width()):
			rotated.set_pixel(y, source.get_width() - 1 - x, source.get_pixel(x, y))
	return rotated
