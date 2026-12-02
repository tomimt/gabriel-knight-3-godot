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
const CAMERA_PITCH_LIMIT = 1.5
const FLIP_SCENE_GEOMETRY_X = true
const LIGHTMAPPED_SHADER = preload("res://shaders/gk3_lightmapped.gdshader")
# Multiplier on top of GK3's own 2x lightmap brightness; 1.0 = original look.
const LIGHTMAP_BRIGHTNESS = 1.0
const SIF_PROXY_YAW_DEGREES = 0.0
const PLAYER_CHARACTER_SCRIPT = "res://scripts/player_character.gd"
const GAME_HUD_SCENE = "res://scenes/game_hud.tscn"
const PLAYER_WALK_SPEED = 1.8
const PLAYER_RUN_SPEED = 3.6
# Fraction of the player's height kept free of collision at the feet (steps/floor).
const PLAYER_FLOOR_CLEARANCE = 0.3
const CAMERA_KEY_LOOK_SPEED = 1.6
const DEBUG_MOVEMENT_LOG_INTERVAL = 15
# GABRIEL_BED_LEFT_OFFSET = Vector3(-0.96, 0.0, 0.20)
#const DRESSER_CORNER_OFFSET_FROM_BED = Vector3(0.70, 0.0, -1.10)
@export var start_location := DEFAULT_START_LOCATION
@export var start_timeblock := DEFAULT_START_TIMEBLOCK
var camera_yaw = 0.0
var camera_pitch = 0.0
var sif_camera_index = 0
var sif_cameras = []
var camera_debug_label = null
var game_hud = null
var player_body: CharacterBody3D = null
var scene_preview_center = Vector3.ZERO
var scene_preview_size = Vector3.ONE
var scene_preview_bounds_center = Vector3.ZERO
var scene_floor_faces: PackedVector3Array = PackedVector3Array()
# X/Z grid over scene_floor_faces (cell -> triangle start indices) so floor
# queries test a handful of triangles instead of the whole room every frame.
const FLOOR_GRID_CELL = 32.0
var _floor_grid = {}
var _floor_grid_faces_size = -1
var _debug_movement_active := false
var _debug_movement_frame_counter := 0
var scene_selector = null
var available_scenes = []
var current_scene_key = ""
var current_result_data = {}
var current_report_label = null
var current_scene_is_interior = false
var cached_mul_textures = []
var cached_mul_asset_name = ""
var current_lightmap_asset_name = ""
var current_data_dir = ""
# Sheep runtime for SIF conditions, NVC actions and scene enter (scene_logic.gd).
var scene_logic: GK3SceneLogic = null
var action_bar: GK3ActionBar = null
var _verb_icon_cache = {}
var _active_noun = ""            # last clicked object (gengine Scene::mActiveObject)
var _active_model = ""
var inspect_noun = ""            # noun being inspected ("" = none; gengine GameCamera)
var _inspect_start = {}          # camera pos/yaw/pitch to glide back to
var _glide = {}                  # running camera glide
var scene_inspect_cameras = []   # SIF [INSPECT_CAMERAS], general SIF first
var animator: GK3Animator = null
var character_configs = {}       # CHARACTERS.TXT by 3-letter code
var ego_model_name = ""          # ego's .MOD name (normalized, e.g. "gab")
var _ego_walking_anim = false    # walk loop (CHARACTERS.TXT ContAnim) running on ego
var ego_walk_speed = 0.0         # preview units/s from the walk anim's stride (0 = default)
var walker_boundary: GK3WalkerBoundary = null   # SIF boundary= map (null = walk anywhere)
var fidgets = {}                 # noun (upper) -> GK3FidgetController
var dialogue_manager: GK3DialogueManager = null
var scene_conversations = []     # SIF [LISTENERS] entries
var _conversation_saved = {}     # noun -> [talk, listen] before the conversation
var _active_conversation = ""
var _sound_streams = {}
var _caption_serial = 0
var _faces_txt = {}
var _face_states = {}            # noun -> lip sync face state
var _walk_anim_overrides = {}    # noun -> SetWalkAnim anims
var _npc_walks = {}              # noun -> active NPC walk
var changing_timeblock = false   # end-of-timeblock flow running (movies, timeblock screen)
var _movie_skip = false
var _fidgets_by_model = {}       # model key -> GK3FidgetController
var _gas_cache = {}
# BSP objects + props/actors of the current scene (visibility, picking, collision).
var scene_objects: GK3SceneObjects = null
# SIF positions of the current scene: UPPER label -> { pos (world), heading, camera }.
var scene_positions = {}
# Non-ego actors by UPPER noun -> Node3D under BSPPreview (GK3 world space).
var scene_actor_nodes = {}
var ego_noun = ""
# SIF cameras of the current scene by UPPER name (positions refer to them).
var scene_cameras_by_name = {}
var cached_surface_light_colors = {}
var unresolved_position_labels = {}
var proxy_rotation_pivot = Vector3.ZERO
# Debug overlays (archive report, camera/scene labels, scene selector, 3D name
# labels) are hidden by default; P toggles them.
const DEBUG_OVERLAY_GROUP = "debug_overlay"
var debug_overlay_visible = false

func _ready():
	print("Interpreter ready")
	var report = get_node_or_null("ArchiveReport") as Label
	if report == null:
		report = Label.new()
		report.name = "ArchiveReport"
		report.position = Vector2(24, 24)
		report.add_theme_font_size_override("font_size", 18)
		add_child(report)
	camera_debug_label = get_node_or_null("CameraDebug") as Label
	if camera_debug_label == null:
		camera_debug_label = Label.new()
		camera_debug_label.name = "CameraDebug"
		camera_debug_label.position = Vector2(24, 56)
		camera_debug_label.add_theme_font_size_override("font_size", 16)
		camera_debug_label.modulate = Color(0.95, 0.95, 0.7)
		add_child(camera_debug_label)
	var ui_container = get_node_or_null("SceneSelectorUI") as Control
	if ui_container == null:
		ui_container = Control.new()
		ui_container.name = "SceneSelectorUI"
		ui_container.layout_mode = 1
		ui_container.anchor_right = 1.0
		ui_container.anchor_bottom = 0.0
		add_child(ui_container)
	scene_selector = ui_container.get_node_or_null("SceneSelector") as OptionButton
	if scene_selector == null:
		scene_selector = OptionButton.new()
		scene_selector.name = "SceneSelector"
		scene_selector.position = Vector2(24, 96)
		scene_selector.custom_minimum_size = Vector2(220, 32)
		scene_selector.add_theme_font_size_override("font_size", 16)
		ui_container.add_child(scene_selector)
	for debug_node in [report, camera_debug_label, ui_container]:
		_mark_debug_overlay(debug_node)
	game_hud = get_node_or_null("GameHUD")
	if game_hud == null:
		var hud_scene = ResourceLoader.load(GAME_HUD_SCENE)
		if hud_scene:
			game_hud = hud_scene.instantiate()
			add_child(game_hud)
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
		current_data_dir = data_dir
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
	current_data_dir = data_dir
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
	unresolved_position_labels.clear()
	scene_floor_faces = PackedVector3Array()


func load_game_folder(path: String) -> Dictionary:
	return asset_loader.load_game_data(path)

func load_game_folder_incremental(path: String) -> Dictionary:
	return await asset_loader.load_game_data_incremental(path)

func replace_texture(model_path: String, texture_path: String) -> void:
	texture_replacer.apply_texture(model_path, texture_path)

# Keys here; mouse clicks in _unhandled_input, i.e. only after the GUI (action
# bar, HUD) had its chance, so a click that opens the action bar isn't also seen
# by the bar's own click-outside-to-cancel blocker.
func _input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if action_bar != null and action_bar.is_showing():
			# Any key dismisses the action bar (gengine ActionBar::OnUpdate / GameCamera ESC).
			action_bar.dismiss()
			get_viewport().set_input_as_handled()
			return
		var keycode = event.keycode
		var physical_keycode = event.physical_keycode
		if keycode == KEY_ESCAPE or physical_keycode == KEY_ESCAPE:
			_close_ingame_menu()
			return
		if keycode == KEY_TAB or physical_keycode == KEY_TAB:
			_cycle_sif_camera()
		if physical_keycode == KEY_P:
			_set_debug_overlay_visible(not debug_overlay_visible)
		return

func _unhandled_input(event: InputEvent) -> void:
	if changing_timeblock:
		if (event is InputEventMouseButton and event.pressed) or (event is InputEventKey and event.pressed and event.physical_keycode == KEY_ESCAPE):
			_movie_skip = true
		return
	if event is InputEventMouseButton and event.pressed:
		if _ingame_menu_visible():
			return
		var ui_control = get_node_or_null("SceneSelectorUI/SceneSelector") as Control
		if ui_control != null and ui_control.is_visible_in_tree() and ui_control.get_global_rect().has_point(get_viewport().get_mouse_position()):
			return
		if event.button_index == MOUSE_BUTTON_LEFT:
			_handle_scene_left_click()
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			_toggle_ingame_menu()

# Raycasts the click into the room (floor/walls only, layer 1) and walks
# Gabriel there; this is GK3's actual control scheme, not WASD.
func _handle_scene_left_click() -> void:
	if player_body == null or not is_instance_valid(player_body):
		return
	var camera = get_node_or_null("Camera3D") as Camera3D
	if not camera:
		return
	var space_state = get_world_3d().direct_space_state
	if space_state == null:
		return
	var mouse_pos = get_viewport().get_mouse_position()
	var ray_origin = camera.project_ray_origin(mouse_pos)
	var ray_end = ray_origin + camera.project_ray_normal(mouse_pos) * 200.0
	var query = PhysicsRayQueryParameters3D.create(ray_origin, ray_end)
	query.collision_mask = 1
	query.exclude = [player_body.get_rid()]
	var result = space_state.intersect_ray(query)
	# No scene interaction while an action plays (gengine GameCamera::CanInteract).
	if scene_logic != null and scene_logic.is_ready() and scene_logic.actions.is_action_playing():
		if game_hud != null:
			game_hud.show_interaction_prompt("Busy: %s" % GK3ActionManager.describe(scene_logic.actions.current_action))
		return
	# Objects first (GK3: click an object -> verb bar, click the floor -> walk).
	var picked = _pick_scene_object(ray_origin, ray_end - ray_origin, result)
	if not picked.is_empty():
		print("Picked %s (noun %s, verb %s)" % [picked.name, picked.noun, picked.verb])
		_interact_with_object(str(picked.noun), str(picked.verb), str(picked.name))
		return
	if result.is_empty():
		return
	var target: Vector3 = result.get("position", Vector3.ZERO)
	print("[MovementDebug] Click-to-move target=%s" % _format_vec3(target))
	# A plain walk replaces any pending approach (its action no longer runs).
	# gengine Scene::Interact: walk to the nearest walkable spot on the boundary.
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if bsp_node != null:
		var world_target = bsp_node.transform.affine_inverse() * target
		if walker_boundary != null:
			world_target = walker_boundary.find_nearest_walkable_position(world_target)
		_walk_ego(world_target)
	else:
		player_body.walk_to(target)

# Ray (preview space, parametric over `ray`) -> nearest clickable scene object,
# not hidden behind the first solid hit. GK3SceneObjects works in world space.
func _pick_scene_object(ray_origin: Vector3, ray: Vector3, solid_hit: Dictionary) -> Dictionary:
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if scene_objects == null or bsp_node == null:
		return {}
	var max_t = INF
	if not solid_hit.is_empty():
		# Small tolerance: a visible object is both the solid hit and the pick.
		max_t = (solid_hit.position - ray_origin).dot(ray) / ray.length_squared() + 0.01
	var to_world = bsp_node.global_transform.affine_inverse()
	return scene_objects.pick(to_world * ray_origin, to_world.basis * ray, max_t)

func _mark_debug_overlay(node: Node) -> void:
	if node == null:
		return
	node.add_to_group(DEBUG_OVERLAY_GROUP)
	if node is CanvasItem or node is Node3D:
		node.visible = debug_overlay_visible

func _set_debug_overlay_visible(visible: bool) -> void:
	debug_overlay_visible = visible
	for node in get_tree().get_nodes_in_group(DEBUG_OVERLAY_GROUP):
		if node is CanvasItem or node is Node3D:
			node.visible = visible
	print("Debug overlay %s (P)" % ("on" if visible else "off"))

func _ingame_menu_visible() -> bool:
	var menu = get_node_or_null("IngameMenu") as Control
	return menu != null and menu.visible

func _toggle_ingame_menu() -> void:
	if _ingame_menu_visible():
		_close_ingame_menu()
	else:
		_open_ingame_menu()

func _open_ingame_menu() -> void:
	_get_or_create_ingame_menu().visible = true

func _close_ingame_menu() -> void:
	var menu = get_node_or_null("IngameMenu") as Control
	if menu != null:
		menu.visible = false

func _get_or_create_ingame_menu() -> Control:
	var menu = get_node_or_null("IngameMenu") as Control
	if menu != null:
		return menu

	menu = Control.new()
	menu.name = "IngameMenu"
	menu.set_anchors_preset(Control.PRESET_FULL_RECT)
	menu.mouse_filter = Control.MOUSE_FILTER_STOP
	menu.visible = false
	add_child(menu)

	var backdrop = ColorRect.new()
	backdrop.color = Color(0, 0, 0, 0.55)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	menu.add_child(backdrop)

	var center = CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	menu.add_child(center)

	var panel = PanelContainer.new()
	panel.custom_minimum_size = Vector2(280, 200)
	center.add_child(panel)

	var content = VBoxContainer.new()
	content.add_theme_constant_override("separation", 10)
	panel.add_child(content)

	var title = Label.new()
	title.text = "Menu"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 24)
	content.add_child(title)

	var resume_button = Button.new()
	resume_button.text = "Resume"
	resume_button.pressed.connect(_close_ingame_menu)
	content.add_child(resume_button)

	var quit_button = Button.new()
	quit_button.text = "Quit to Desktop"
	quit_button.pressed.connect(func() -> void: get_tree().quit())
	content.add_child(quit_button)

	return menu

func _process(delta: float) -> void:
	if player_body != null and is_instance_valid(player_body):
		_ground_player_body()
		_update_ego_walk_animation()
	_update_fidgets(delta)
	_update_npc_walks(delta)
	# A background script starting an action hides the bar (gengine ActionBar::OnUpdate).
	if action_bar != null and action_bar.is_showing() and scene_logic != null and scene_logic.actions.is_action_playing():
		action_bar.hide_bar(false)

	if Input.is_key_pressed(KEY_TAB):
		_cycle_sif_camera()
		return

	var camera = get_node_or_null("Camera3D") as Camera3D
	if not camera:
		return
	if _update_camera_glide(camera, delta):
		return

	if player_body != null and is_instance_valid(player_body):
		var is_moving = player_body.is_walking()
		if is_moving and not _debug_movement_active:
			_debug_movement_active = true
			print("[MovementDebug] Walk started. player=%s camera=%s" % [_format_vec3(player_body.global_position), _format_vec3(camera.global_position)])
			_debug_snapshot_sif_positions("before movement")
		elif not is_moving and _debug_movement_active:
			_debug_movement_active = false
			print("[MovementDebug] Walk finished. player=%s camera=%s" % [_format_vec3(player_body.global_position), _format_vec3(camera.global_position)])
			_debug_snapshot_sif_positions("after movement")
		var walk_speed = ego_walk_speed if ego_walk_speed > 0.0 else PLAYER_WALK_SPEED
		player_body.move_speed = walk_speed * (PLAYER_RUN_SPEED / PLAYER_WALK_SPEED) if Input.is_physical_key_pressed(KEY_SHIFT) else walk_speed
		if is_moving:
			_debug_movement_frame_counter += 1
			if _debug_movement_frame_counter % DEBUG_MOVEMENT_LOG_INTERVAL == 0:
				print("[MovementDebug] player @ %s" % _format_vec3(player_body.global_position))
			_update_camera_debug("player %s | camera %s" % [_format_vec3(player_body.global_position), _format_vec3(camera.global_position)])

	# The camera is always free-fly via WASD/arrows; it is never locked to
	# or auto-oriented behind the player character.
	if Input.is_physical_key_pressed(KEY_LEFT):
		camera_yaw += CAMERA_KEY_LOOK_SPEED * delta
	if Input.is_physical_key_pressed(KEY_RIGHT):
		camera_yaw -= CAMERA_KEY_LOOK_SPEED * delta
	if Input.is_physical_key_pressed(KEY_UP):
		camera_pitch = clamp(camera_pitch + CAMERA_KEY_LOOK_SPEED * delta, -CAMERA_PITCH_LIMIT, CAMERA_PITCH_LIMIT)
	if Input.is_physical_key_pressed(KEY_DOWN):
		camera_pitch = clamp(camera_pitch - CAMERA_KEY_LOOK_SPEED * delta, -CAMERA_PITCH_LIMIT, CAMERA_PITCH_LIMIT)
	_apply_camera_rotation()

	var control_basis = Basis(Vector3.UP, camera_yaw)
	var forward = -control_basis.z
	var right = control_basis.x
	var movement = Vector3.ZERO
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

# The game has no gravity; re-sample the floor every frame instead so the
# player rides the room's height (steps, ramps) without ever falling through.
func _ground_player_body() -> void:
	if scene_floor_faces.is_empty():
		return
	var world_xz = _preview_to_world_xz(player_body.position)
	# Cast from just above the feet: from far above it would land on the ceiling/roof.
	var from_y = 100000.0
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if bsp_node != null:
		var feet_world = bsp_node.transform.affine_inverse() * (player_body.position - Vector3(0.0, player_body.ground_offset, 0.0))
		from_y = feet_world.y + FLOOR_SNAP_ABOVE
	var floor_y_world = _raycast_floor_height(world_xz.x, world_xz.y, from_y)
	if floor_y_world == null:
		return
	var floor_y_preview = _world_floor_height_to_preview(floor_y_world)
	player_body.position.y = floor_y_preview + player_body.ground_offset

func _preview_to_world_xz(preview_position: Vector3) -> Vector2:
	var preview_scale = _get_bsp_preview_scale()
	if preview_scale <= 0.0001:
		return Vector2(preview_position.x, preview_position.z)
	var relative_x = preview_position.x / preview_scale
	if FLIP_SCENE_GEOMETRY_X:
		relative_x = -relative_x
	var relative_z = preview_position.z / preview_scale
	return Vector2(relative_x + scene_preview_bounds_center.x, relative_z + scene_preview_bounds_center.z)

func _world_floor_height_to_preview(world_floor_y: float) -> float:
	var preview_scale = _get_bsp_preview_scale()
	return (world_floor_y - scene_preview_bounds_center.y) * preview_scale

func _format_vec3(v: Vector3) -> String:
	return "(%.2f, %.2f, %.2f)" % [v.x, v.y, v.z]

# Dumps every SIF proxy's live position (and floor status under it) so
# placement can be diffed before/after the player starts moving.
func _debug_snapshot_sif_positions(tag: String) -> void:
	var entity_root = get_node_or_null("SIFProxyRoot")
	if entity_root == null:
		print("[MovementDebug] SIF snapshot (%s): no SIFProxyRoot in scene" % tag)
		return
	print("[MovementDebug] SIF snapshot (%s):" % tag)
	for child in entity_root.get_children():
		if not (child is Node3D):
			continue
		var node3d = child as Node3D
		var world_xz = _preview_to_world_xz(node3d.global_position)
		var floor_y = _raycast_floor_height(world_xz.x, world_xz.y)
		var floor_text = "%.2f" % floor_y if floor_y != null else "none"
		print("  - %s @ %s (floor_under=%s)" % [node3d.name, _format_vec3(node3d.global_position), floor_text])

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
	# The SIFs choose the scene variant (and so its lightmaps): R25 at 110A is
	# scene=r25_m. The timeblock SIF overrides the general one.
	var location_key = _resolve_state_location_for_scene(result_data, scene_key)
	for sif_name in [location_key + start_timeblock + ".SIF", location_key + ".SIF"]:
		if asset_loader.find_asset(result_data, sif_name).is_empty():
			continue
		var sif_scene = str(asset_loader.decode_gk3_sif(asset_loader.read_asset(result_data, sif_name)).get("scene", "")).strip_edges()
		if sif_scene != "":
			var sif_scene_asset = sif_scene.get_basename().to_upper() + ".SCN"
			if not asset_loader.find_asset(result_data, sif_scene_asset).is_empty():
				return sif_scene_asset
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
	# Time and location must be set before SIFs are read: their conditions query them.
	_ensure_scene_logic(result_data)
	if scene_logic != null:
		scene_logic.begin_scene(active_location_key, start_timeblock)
	var selected_scene_asset = _resolve_scene_asset_name(result_data, current_scene_key)
	var scene_entry = asset_loader.find_asset(result_data, selected_scene_asset)
	if not scene_entry.is_empty():
		print("Selected scene asset: %s" % selected_scene_asset)
		var scene_info = asset_loader.decode_gk3_scene_asset(asset_loader.read_asset(result_data, selected_scene_asset))
		_apply_scene_lighting_profile(scene_info)
		var chosen_bsp = scene_info.get("bsp", "")
		if chosen_bsp != "":
			_show_first_bsp(result_data, report, chosen_bsp, selected_scene_asset)
			show_scene_preview_for_asset(result_data, report, selected_scene_asset)
			_show_scene_playable_state(result_data, report, current_scene_key)
			_show_scene_skybox(result_data, report, selected_scene_asset)
			_show_scene_audio(result_data, report, active_location_key)
			_enter_scene_logic(result_data, report, active_location_key)
			return
	_apply_scene_lighting_profile({})
	_show_first_bsp(result_data, report, current_scene_key, _resolve_scene_asset_name(result_data, current_scene_key))
	_show_scene_playable_state(result_data, report, current_scene_key)
	_show_scene_skybox(result_data, report, _resolve_scene_asset_name(result_data, current_scene_key))
	_show_scene_audio(result_data, report, active_location_key)
	_enter_scene_logic(result_data, report, active_location_key)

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
	_mark_debug_overlay(scene_label)

# scene_asset_name (e.g. R25_A.SCN) selects the lightmap variant (R25_A.MUL).
func _show_first_bsp(result_data: Dictionary, report: Label, scene_name: String = "", scene_asset_name: String = "") -> void:
	print("Scene geometry: searching BSP resources")
	var placeholder = get_node_or_null("Sphere")
	if placeholder:
		placeholder.visible = false

	var scene_bsp_name = scene_name if scene_name != "" else _resolve_scene_bsp_name(result_data)
	# SCN files name the BSP without an extension ("hal"); find_asset's extension
	# fallback would match HAL.MUL (the lightmaps) before HAL.BSP, leaving an empty scene.
	if scene_bsp_name != "" and scene_bsp_name.get_extension() == "":
		scene_bsp_name += ".BSP"
	var entry = asset_loader.find_asset(result_data, scene_bsp_name) if scene_bsp_name != "" else {}
	if entry.is_empty():
		entry = asset_loader.find_first_asset_with_extension(result_data, ".BSP")
	if entry.is_empty():
		print("Scene geometry: no BSP resource found")
		report.text += "\nScene geometry: no BSP resource found"
		return
	print("Scene geometry candidate: %s compression=%d" % [entry.get("name", ""), entry.get("compression", 0)])
	var mesh_bundle = asset_loader.get_or_build_scene_mesh(result_data, entry.get("name", ""), scene_asset_name)
	if not mesh_bundle.get("ok", false):
		print("Scene geometry blocked: could not decode %s" % entry.get("name", ""))
		report.text += "\nScene geometry blocked: could not decode %s" % entry.get("name", "")
		return

	current_lightmap_asset_name = scene_asset_name.get_basename() + ".MUL" if scene_asset_name != "" else ""
	var mesh: ArrayMesh = mesh_bundle["mesh"]
	# Named BSP objects (beds, doors, hit tests): visibility mask + picking.
	scene_objects = GK3SceneObjects.new()
	scene_objects.setup(mesh, mesh_bundle.get("object_names", PackedStringArray()))
	var surface_texture_names: Array = mesh_bundle["surface_texture_names"]
	scene_floor_faces = mesh.get_faces()
	_floor_grid_faces_size = -1
	var surface_materials = []
	var textured_surface_count = 0
	var attempted_texture_names = {}
	var texture_cache = {}
	var normal_texture_cache = {}
	var unresolved_texture_names = {}
	# Baked GK3 lightmaps (from <scene>.MUL) when available; otherwise dynamic lights.
	var lightmap_atlas: Image = mesh_bundle.get("lightmap_atlas", null)
	var lightmap_texture: ImageTexture = ImageTexture.create_from_image(lightmap_atlas) if lightmap_atlas != null else null
	for texture_name in surface_texture_names:
		if texture_name != "" and _resolve_texture_asset_name(result_data, texture_name) == "":
			unresolved_texture_names[texture_name] = true
		var material = _create_surface_material(result_data, texture_name, attempted_texture_names, texture_cache, normal_texture_cache)
		if material.albedo_texture != null:
			textured_surface_count += 1
		if lightmap_texture != null:
			var lightmapped = _create_lightmapped_material(material.albedo_texture, lightmap_texture)
			lightmapped.set_shader_parameter("object_hidden_mask", scene_objects.mask_texture)
			lightmapped.set_shader_parameter("use_object_mask", true)
			surface_materials.append(lightmapped)
		else:
			surface_materials.append(material)
	var instance = MeshInstance3D.new()
	instance.name = "BSPPreview"
	instance.mesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var mesh_aabb = mesh.get_aabb()
	var bounds_min = mesh_aabb.position
	var bounds_max = mesh_aabb.position + mesh_aabb.size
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
	print("[MovementDebug] Floor faces cached: %d triangles, raw_bounds=%s..%s bounds_center=%s preview_scale=%.4f preview_size=%s" % [scene_floor_faces.size() / 3, _format_vec3(bounds_min), _format_vec3(bounds_max), _format_vec3(bounds_center), preview_scale, _format_vec3(scene_preview_size)])
	for material_index in range(surface_materials.size()):
		instance.set_surface_override_material(material_index, surface_materials[material_index])
	add_child(instance)
	var static_body = StaticBody3D.new()
	static_body.name = "BSPCollision"
	var collider = CollisionShape3D.new()
	var trimesh_shape = mesh.create_trimesh_shape()
	# Wall triangle winding doesn't reliably match "faces the player"; without
	# this the CharacterBody3D could walk straight through from the inside.
	if trimesh_shape is ConcavePolygonShape3D:
		trimesh_shape.backface_collision = true
	collider.shape = trimesh_shape
	static_body.add_child(collider)
	instance.add_child(static_body)
	var scene_lights: Array = mesh_bundle.get("lights", [])
	_create_scene_lights(result_data, scene_lights, preview_scale, instance.position, bounds_center, FLIP_SCENE_GEOMETRY_X)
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
	print("Scene ambient lights: %d/%d" % [min(scene_lights.size(), MAX_SCENE_LIGHTS), scene_lights.size()])
	var cache_suffix = " [cached]" if mesh_bundle.get("from_cache", false) else " [converted]"
	print("Scene geometry opened: %s (%d vertices, %d triangles)%s" % [entry.get("name", ""), mesh_bundle.get("vertex_count", 0), mesh_bundle.get("triangle_count", 0), cache_suffix])
	report.text += "\nScene geometry opened: %s (%d vertices, %d triangles)%s" % [entry.get("name", ""), mesh_bundle.get("vertex_count", 0), mesh_bundle.get("triangle_count", 0), cache_suffix]
	report.text += "\nScene textures applied: %d/%d surfaces" % [textured_surface_count, surface_materials.size()]
	var lightmap_status = "baked %dx%d atlas" % [lightmap_atlas.get_width(), lightmap_atlas.get_height()] if lightmap_atlas != null else "none (dynamic lights)"
	print("Scene lightmaps: %s" % lightmap_status)
	report.text += "\nScene lightmaps: %s" % lightmap_status
	if unresolved_texture_names.size() > 0:
		report.text += "\nUnresolved textures: %d" % unresolved_texture_names.size()

func _show_scene_playable_state(result_data: Dictionary, report: Label, scene_key: String) -> void:
	var location_key = _resolve_state_location_for_scene(result_data, scene_key)
	var general_sif = asset_loader.find_asset(result_data, location_key + ".SIF")
	var timeblock_sif = asset_loader.find_asset(result_data, location_key + start_timeblock + ".SIF")
	var scene_asset_name = _resolve_scene_asset_name(result_data, location_key)
	var scene_asset = asset_loader.find_asset(result_data, scene_asset_name)
	var general_info = {"actors": [], "models": [], "positions": {}, "cameras": []}
	var timeblock_info = {"actors": [], "models": [], "positions": {}, "cameras": []}
	var scene_bsp_name = ""
	if game_hud != null:
		game_hud.set_location_text("%s / %s" % [location_key, start_timeblock])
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
		var selected_room_camera = _select_initial_room_camera(general_info, timeblock_info)
		proxy_rotation_pivot = _transform_to_preview_space(selected_room_camera.get("pos", Vector3.ZERO))
		_apply_scene_object_states(general_info, timeblock_info)
		_instantiate_sif_entities(general_info, timeblock_info)
		_apply_initial_scene_camera(general_info, timeblock_info)
		var parsed_room_cameras = general_info.get("room_cameras", []) + timeblock_info.get("room_cameras", [])
		print("SIF room camera diagnostics: general=%d timeblock=%d total=%d" % [general_info.get("room_cameras", []).size(), timeblock_info.get("room_cameras", []).size(), parsed_room_cameras.size()])
		for camera_entry in parsed_room_cameras:
			print("SIF room camera entry: %s -> pos=%s angle=%s default=%s" % [camera_entry.get("name", "<unnamed>"), camera_entry.get("pos", Vector3.ZERO), camera_entry.get("angle", ""), camera_entry.get("default", false)])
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

# BSP surface material reproducing GK3's baked lighting: diffuse x lightmap x 2, unlit.
func _create_lightmapped_material(albedo_texture: Texture2D, lightmap_texture: Texture2D) -> ShaderMaterial:
	var material = ShaderMaterial.new()
	material.shader = LIGHTMAPPED_SHADER
	material.set_shader_parameter("lightmap_texture", lightmap_texture)
	material.set_shader_parameter("brightness", LIGHTMAP_BRIGHTNESS)
	if albedo_texture != null:
		material.set_shader_parameter("albedo_texture", albedo_texture)
	else:
		material.set_shader_parameter("has_albedo_texture", false)
	return material

func _create_surface_material(result_data: Dictionary, texture_name: String, attempted_texture_names: Dictionary, texture_cache: Dictionary, normal_texture_cache: Dictionary) -> StandardMaterial3D:
	var material = StandardMaterial3D.new()
	# Remembered for MTEXTURES and lip sync (finding a model's face material).
	material.set_meta("texture_name", texture_name)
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
		material.albedo_color = Color.WHITE
		material.albedo_texture = texture_cache[resolved_texture_name]
		if normal_texture_cache.has(resolved_texture_name):
			material.normal_texture = normal_texture_cache[resolved_texture_name]
		return material
	if resolved_texture_name == "" or attempted_texture_names.size() >= MAX_INITIAL_SCENE_TEXTURES:
		return material
	attempted_texture_names[resolved_texture_name] = true
	var texture_image = asset_loader.get_cached_texture_image(result_data, resolved_texture_name)
	if texture_image != null:
		var texture = ImageTexture.create_from_image(texture_image)
		texture_cache[resolved_texture_name] = texture
		# albedo_color multiplies the texture: the placeholder tint must not stay.
		material.albedo_color = Color.WHITE
		material.albedo_texture = texture
		if ENABLE_GENERATED_NORMAL_MAPS:
			var normal_image = asset_loader.get_cached_normal_map_image(resolved_texture_name, texture_image, GENERATED_NORMAL_STRENGTH)
			if normal_image != null:
				var normal_texture = ImageTexture.create_from_image(normal_image)
				normal_texture_cache[resolved_texture_name] = normal_texture
				material.normal_texture = normal_texture
	return material

# Spawns the scene's actors and props where GK3 puts them (gengine Scene::Load,
# GKActor::Init, GKProp):
#   - actors stand at their SIF pos= position with its heading; the ego is the
#     physics-driven player, other actors are meshes in GK3 world space,
#   - props/gas props render their own .MOD geometry, which is authored in world
#     space (no position needed),
#   - scene/HitTest models are BSP objects (see _apply_scene_object_states), so
#     they get no proxy: clicks on them are resolved by GK3SceneObjects.pick().
# World-space nodes are children of BSPPreview, whose transform maps GK3 world
# coordinates to preview space (offset, scale, X mirror).
func _instantiate_sif_entities(general_info: Dictionary, timeblock_info: Dictionary) -> void:
	var old_entities = get_node_or_null("SIFProxyRoot")
	if old_entities:
		old_entities.queue_free()
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if bsp_node != null:
		var old_world = bsp_node.get_node_or_null("SceneEntities")
		if old_world != null:
			old_world.free()
	player_body = null
	scene_actor_nodes.clear()
	ego_noun = ""
	var entity_root = Node3D.new()
	entity_root.name = "SIFProxyRoot"
	add_child(entity_root)
	var world_root = Node3D.new()
	world_root.name = "SceneEntities"
	if bsp_node != null:
		bsp_node.add_child(world_root)

	var positions = general_info.get("positions", {}).duplicate()
	positions.merge(timeblock_info.get("positions", {}), true)
	scene_positions.clear()
	for label in positions:
		scene_positions[_normalize_position_label(label)] = positions[label]
	scene_cameras_by_name.clear()
	scene_inspect_cameras = general_info.get("inspect_cameras", []) + timeblock_info.get("inspect_cameras", [])
	_load_walker_boundary(general_info, timeblock_info)
	inspect_noun = ""
	_inspect_start = {}
	_glide = {}
	_get_animator().reset()
	ego_model_name = ""
	scene_conversations = general_info.get("conversations", []) + timeblock_info.get("conversations", [])
	_conversation_saved.clear()
	_face_states.clear()
	_npc_walks.clear()
	_walk_anim_overrides.clear()
	_ego_walking_anim = false
	_active_noun = ""
	_active_model = ""
	for camera_entry in general_info.get("cameras", []) + general_info.get("room_cameras", []) + timeblock_info.get("cameras", []) + timeblock_info.get("room_cameras", []):
		scene_cameras_by_name[str(camera_entry.get("name", "")).to_upper()] = camera_entry
	var positions_lookup = _build_position_lookup(positions)

	var ego_spawned = false
	var spawned_actors = 0
	# Timeblock actors are the current-state override; process them first.
	for actor in timeblock_info.get("actors", []) + general_info.get("actors", []):
		var is_ego = actor.get("ego", false)
		var noun = str(actor.get("noun", actor.get("model", "Actor")))
		if is_ego:
			if ego_spawned:
				continue
			ego_spawned = true
			ego_noun = noun.to_upper()
			var fallback_position = scene_preview_bounds_center
			var entity_position = _resolve_sif_position(positions, positions_lookup, actor, fallback_position)
			player_body = _create_player_character(entity_root, noun, entity_position, _build_proxy_style(actor, true), str(actor.get("model", "")))
			ego_model_name = GK3Animator.model_key(str(actor.get("model", "")))
			var ego_position = scene_positions.get(_normalize_position_label(actor.get("pos", "")), {})
			if not ego_position.is_empty():
				_set_player_heading(_parse_heading(ego_position.get("heading", "")))
			continue
		if scene_actor_nodes.has(noun.to_upper()):
			continue
		var node = _spawn_world_model(world_root, str(actor.get("model", "")), "Actor_" + noun, noun, "", not actor.get("hidden", false), true)
		if node == null:
			continue
		scene_actor_nodes[noun.to_upper()] = node
		var actor_position = scene_positions.get(_normalize_position_label(actor.get("pos", "")), {})
		if not actor_position.is_empty():
			_place_world_actor(node, actor_position)
		spawned_actors += 1

	var spawned_props = 0
	var missing_props = []
	for model in general_info.get("models", []) + timeblock_info.get("models", []):
		var model_type = str(model.get("type", "scene")).to_lower()
		if model_type != "prop" and model_type != "gasprop":
			continue
		var model_name = str(model.get("model", ""))
		if world_root.get_node_or_null("Prop_" + model_name) != null:
			# A later SIF record for the same prop overrides its visibility.
			scene_objects.set_model_visible(model_name, not model.get("hidden", false))
			continue
		var node = _spawn_world_model(world_root, model_name, "Prop_" + model_name, str(model.get("noun", "")), str(model.get("verb", "")), not model.get("hidden", false), false)
		if node == null:
			missing_props.append(model_name)
			continue
		spawned_props += 1
	print("Scene entities: ego=%s actors=%d props=%d (missing models: %s)" % [ego_noun, spawned_actors, spawned_props, ", ".join(missing_props)])
	_apply_init_anims(general_info, timeblock_info)
	_setup_scene_fidgets(general_info, timeblock_info)

# Builds a .MOD mesh as a child of the world-space root and registers it with
# GK3SceneObjects for ShowModel/HideModel and picking. Actors get their mesh
# lifted so its lowest point sits on the actor's floor position.
func _spawn_world_model(world_root: Node3D, model_name: String, node_name: String, noun: String, verb: String, visible: bool, is_actor: bool) -> Node3D:
	var resolved = _resolve_model_asset_name(current_result_data, model_name)
	if resolved == "":
		return null
	var bundle = asset_loader.get_or_build_actor_mesh(current_result_data, resolved)
	if not bundle.get("ok", false):
		return null
	var mesh: ArrayMesh = bundle["mesh"]
	var node = Node3D.new()
	node.name = node_name
	node.set_meta("model_name", model_name)
	world_root.add_child(node)
	var mesh_instance = MeshInstance3D.new()
	mesh_instance.name = "Mesh"
	mesh_instance.mesh = mesh
	mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var attempted = {}
	var texture_cache = {}
	var normal_cache = {}
	var surface_names: Array = bundle["surface_texture_names"]
	for i in range(surface_names.size()):
		mesh_instance.set_surface_override_material(i, _create_surface_material(current_result_data, surface_names[i], attempted, texture_cache, normal_cache))
	node.add_child(mesh_instance)
	node.visible = visible
	if scene_objects != null:
		scene_objects.register_box(model_name, node, _world_aabb(mesh_instance), noun, verb, visible, _world_faces(mesh_instance))
	return node

func _world_faces(mesh_instance: MeshInstance3D) -> PackedVector3Array:
	var to_world = mesh_instance.get_parent().transform * mesh_instance.transform
	var faces = mesh_instance.mesh.get_faces()
	for i in range(faces.size()):
		faces[i] = to_world * faces[i]
	return faces

# Bounds of what a .MOD actually draws. Actor meshes carry a few vertices no
# triangle uses (the origin and 60-unit axis tips of each mesh: the hip/shoe
# "axes" points gengine's CharacterConfig indexes), and Mesh.get_aabb() includes
# them: Gabriel measured 131 units tall instead of ~75, poking through R25's
# 99-unit ceiling and wedging his collision capsule into it.
func _drawn_aabb(mesh: Mesh) -> AABB:
	if mesh.has_meta("drawn_aabb"):
		return mesh.get_meta("drawn_aabb")
	var faces = mesh.get_faces()
	var box = mesh.get_aabb()
	if not faces.is_empty():
		box = AABB(faces[0], Vector3.ZERO)
		for p in faces:
			box = box.expand(p)
	mesh.set_meta("drawn_aabb", box)
	return box

func _world_aabb(mesh_instance: MeshInstance3D) -> AABB:
	# Transform relative to BSPPreview (= GK3 world space).
	var to_world = mesh_instance.get_parent().transform * mesh_instance.transform
	return to_world * _drawn_aabb(mesh_instance.mesh)

static func _parse_heading(raw: Variant) -> float:
	var text = str(raw).replace("{", "").replace("}", "").strip_edges()
	return text.to_float() if text.is_valid_float() else 0.0

# Puts an actor at a SIF position: node at the floor point with the GK3 heading
# (inside the mirrored world root). An actor without a position keeps its .MOD
# pose as authored, which is already in world space (e.g. LBY Emilio seated in
# his lobby chair); only placed actors get the model-frame correction below.
func _place_world_actor(node: Node3D, position_entry: Dictionary) -> void:
	node.position = position_entry.get("pos", Vector3.ZERO)
	node.rotation = Vector3(0.0, deg_to_rad(_parse_heading(position_entry.get("heading", ""))), 0.0)
	var mesh_instance = node.get_node_or_null("Mesh") as MeshInstance3D
	if mesh_instance != null:
		# Feet on the floor point; GK3 models face -Z while heading 0 is +Z
		# (gengine GKActor: "actors face +Z, but their models face -Z").
		mesh_instance.position = Vector3(0.0, -_drawn_aabb(mesh_instance.mesh).position.y, 0.0)
		mesh_instance.rotation.y = PI
	if scene_objects != null and mesh_instance != null:
		for key in scene_actor_nodes:
			if scene_actor_nodes[key] == node:
				scene_objects.set_box_geometry(_model_name_of(node), _world_aabb(mesh_instance), _world_faces(mesh_instance))

func _model_name_of(node: Node3D) -> String:
	return str(node.get_meta("model_name", ""))

func _set_player_heading(heading_degrees: float) -> void:
	if player_body != null and is_instance_valid(player_body):
		player_body.rotation.y = _heading_to_player_yaw(heading_degrees)

# Applies SIF [MODELS] to the BSP objects (visibility, nouns, hit tests) and
# rebuilds the walk collision from what is now solid.
func _apply_scene_object_states(general_info: Dictionary, timeblock_info: Dictionary) -> void:
	if scene_objects == null:
		return
	scene_objects.apply_sif_models(general_info.get("models", []) + timeblock_info.get("models", []))
	_rebuild_bsp_collision()

func _rebuild_bsp_collision() -> void:
	var collision_body = get_node_or_null("BSPPreview/BSPCollision")
	if collision_body == null or collision_body.get_child_count() == 0 or scene_objects == null:
		return
	var collider = collision_body.get_child(0) as CollisionShape3D
	var faces = scene_objects.solid_faces()
	var shape = ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	collider.shape = shape
	scene_floor_faces = faces
	_floor_grid_faces_size = -1

# Sheep InitEgoPosition / SetActorPosition (gengine Scene::InitEgoPosition).
func _on_sheep_actor_position(actor_noun: String, position_name: String, init_ego: bool) -> void:
	var entry = scene_positions.get(_normalize_position_label(position_name), {})
	if entry.is_empty():
		push_warning("Sheep position '%s' not found in this scene" % position_name)
		return
	var noun = actor_noun.to_upper()
	if init_ego or noun == ego_noun or (scene_logic != null and scene_logic.progress.is_ego(actor_noun)):
		if player_body == null or not is_instance_valid(player_body):
			return
		var ground = float(player_body.get("ground_offset")) if player_body.get("ground_offset") != null else 0.0
		player_body.position = _transform_entity_to_preview_space(entry.get("pos", Vector3.ZERO)) + Vector3(0.0, ground, 0.0)
		if player_body.has_method("stop_walking"):
			player_body.stop_walking()
		_set_player_heading(_parse_heading(entry.get("heading", "")))
		_notify_animated_actor_moved(ego_model_name)
		# InitEgoPosition also cuts to the position's camera (gengine Scene::InitEgoPosition).
		var camera_name = str(entry.get("camera", "")).to_upper()
		var camera_node = get_node_or_null("Camera3D") as Camera3D
		if init_ego and camera_name != "" and scene_cameras_by_name.has(camera_name) and camera_node != null:
			_apply_room_camera_view(camera_node, scene_cameras_by_name[camera_name])
		print("Ego placed at %s (heading %s, camera %s)" % [position_name, entry.get("heading", ""), camera_name])
		return
	var node = scene_actor_nodes.get(noun)
	if node != null and is_instance_valid(node):
		_place_world_actor(node, entry)
		_notify_animated_actor_moved(_model_name_of(node))

# An actor placed by Sheep takes its animated model along (see GK3AnimatedModel.actor_repositioned).
func _notify_animated_actor_moved(model_name: String) -> void:
	if animator == null or model_name == "":
		return
	var model = animator._models.get(GK3Animator.model_key(model_name))
	if model != null:
		model.actor_repositioned()

func _query_scene_model(what: String, model_name: String) -> bool:
	if scene_objects == null:
		return false
	if what == "exists":
		return scene_objects.has_object(model_name)
	return scene_objects.is_visible(model_name)

# Sheep ShowModel/HideModel/ShowSceneModel/HideSceneModel.
func _on_sheep_model_visibility(model_name: String, visible: bool) -> void:
	if scene_objects != null and scene_objects.set_model_visible(model_name, visible):
		if scene_objects.has_object(model_name):
			_rebuild_bsp_collision()

func _build_position_lookup(positions: Dictionary) -> Dictionary:
	var lookup = {}
	for key in positions.keys():
		var normalized_key = _normalize_position_label(key)
		if normalized_key == "":
			continue
		var value = positions.get(key, null)
		if value is Dictionary:
			lookup[normalized_key] = value
	return lookup

func _normalize_position_label(raw_label: Variant) -> String:
	var normalized = str(raw_label).replace("\u0000", "").strip_edges().trim_prefix("\"").trim_suffix("\"")
	normalized = normalized.trim_suffix(",").trim_suffix(":")
	return normalized.to_upper()

func _lookup_position_entry(positions_lookup: Dictionary, raw_label: Variant) -> Dictionary:
	var normalized_key = _normalize_position_label(raw_label)
	if normalized_key == "":
		return {}
	if positions_lookup.has(normalized_key):
		var entry = positions_lookup[normalized_key]
		if entry is Dictionary:
			return entry
	return {}

func _parse_inline_position_vector(raw_value: Variant) -> Variant:
	var position_text = str(raw_value).replace("\u0000", "").strip_edges().trim_prefix("\"").trim_suffix("\"")
	if position_text == "":
		return null
	if position_text.find(",") < 0:
		return null
	var cleaned = position_text.replace("{", "").replace("}", "").replace("(", "").replace(")", "")
	var parts = cleaned.split(",")
	if parts.size() < 3:
		return null
	return Vector3(float(parts[0].strip_edges()), float(parts[1].strip_edges()), float(parts[2].strip_edges()))

func _try_resolve_model_proxy_position(positions: Dictionary, positions_lookup: Dictionary, model: Dictionary) -> Variant:
	var explicit_position_keys = ["pos", "position", "position_name", "positionname", "startpos", "start_pos", "at"]
	for key_name in explicit_position_keys:
		if not model.has(key_name):
			continue
		var raw_position = model.get(key_name, "")
		if str(raw_position).strip_edges() == "":
			continue
		var position_entry = _lookup_position_entry(positions_lookup, raw_position)
		if not position_entry.is_empty():
			return _transform_entity_to_preview_space(position_entry.get("pos", Vector3.ZERO))
		var inline_vector = _parse_inline_position_vector(raw_position)
		if inline_vector is Vector3:
			return _transform_entity_to_preview_space(inline_vector)
		return null

	for hint_key in ["noun", "model", "name", "label"]:
		if not model.has(hint_key):
			continue
		var hint = str(model.get(hint_key, "")).strip_edges().to_upper()
		if hint != "" and positions_lookup.has(hint):
			return _transform_entity_to_preview_space(positions_lookup[hint].get("pos", Vector3.ZERO))

	return null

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
	print("[MovementDebug] Initial SIF room camera '%s': raw_pos=%s -> camera_pos=%s" % [room_camera.get("name", ""), _format_vec3(room_camera.get("pos", Vector3.ZERO)), _format_vec3(camera_position)])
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
			# GK3 angle = {yaw, pitch} in degrees; yaw 0 looks along +Z and positive
			# pitch looks down (left-handed). With the X mirror into preview space the
			# view direction (sin y, cos y) becomes (-sin y, cos y), which a Godot
			# camera (forward -Z) reaches with rotation.y = PI - y.
			camera_yaw = PI - deg_to_rad(float(angle_parts[0].strip_edges()))
			camera_pitch = -deg_to_rad(float(angle_parts[1].strip_edges()))
			_apply_camera_rotation()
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

func _resolve_sif_position(positions: Dictionary, positions_lookup: Dictionary, record: Dictionary, fallback_position: Vector3) -> Vector3:
	var position_name = ""
	for key_name in ["pos", "position", "position_name", "positionname", "startpos", "start_pos", "at"]:
		if record.has(key_name):
			position_name = str(record.get(key_name, ""))
			if position_name != "":
				break

	position_name = position_name.replace("\u0000", "").strip_edges().trim_prefix("\"").trim_suffix("\"").trim_suffix(",").trim_suffix(":")
	if position_name != "":
		var position_entry = _lookup_position_entry(positions_lookup, position_name)
		if not position_entry.is_empty():
			return _transform_entity_to_preview_space(position_entry.get("pos", fallback_position))

		# Some SIF variants inline world coordinates instead of a position label.
		var inline_vec = _parse_inline_position_vector(position_name)
		if inline_vec is Vector3:
			return _transform_entity_to_preview_space(inline_vec)

		var normalized_name = _normalize_position_label(position_name)
		if not unresolved_position_labels.has(normalized_name):
			unresolved_position_labels[normalized_name] = true
			print("Unresolved SIF position label: %s record=%s" % [position_name, record])
	return _transform_entity_to_preview_space(fallback_position)

func _transform_to_preview_space(world_position: Vector3) -> Vector3:
	var preview_scale = _get_bsp_preview_scale()
	var relative_position = world_position - scene_preview_bounds_center
	if FLIP_SCENE_GEOMETRY_X:
		relative_position.x = -relative_position.x
	return relative_position * preview_scale

func _transform_entity_to_preview_space(world_position: Vector3) -> Vector3:
	var snapped_position = _snap_world_position_to_floor(world_position)
	var preview_position = _transform_to_preview_space(snapped_position)
	if is_zero_approx(SIF_PROXY_YAW_DEGREES):
		return preview_position
	var local = preview_position - proxy_rotation_pivot
	return proxy_rotation_pivot + local.rotated(Vector3.UP, deg_to_rad(SIF_PROXY_YAW_DEGREES))

# GK3 positions carry the floor height, so look for the first surface just below
# the position (starting a little above it). Casting from far above would land
# on the ceiling or roof of interiors.
const FLOOR_SNAP_ABOVE = 60.0

func _snap_world_position_to_floor(world_position: Vector3) -> Vector3:
	if scene_floor_faces.is_empty():
		return world_position
	var floor_y = _raycast_floor_height(world_position.x, world_position.z, world_position.y + FLOOR_SNAP_ABOVE)
	if floor_y != null:
		return Vector3(world_position.x, floor_y, world_position.z)
	# No floor under this X/Z at all means the resolved SIF position isn't
	# actually inside this room (stale/mismatched data); fall back to the
	# room's own center instead of leaving an entity stranded outside it.
	var center_floor_y = _raycast_floor_height(scene_preview_bounds_center.x, scene_preview_bounds_center.z, world_position.y + FLOOR_SNAP_ABOVE)
	if center_floor_y != null:
		print("[MovementDebug] SIF position %s has no floor in this room; using room center instead" % _format_vec3(world_position))
		return Vector3(scene_preview_bounds_center.x, center_floor_y, scene_preview_bounds_center.z)
	return world_position

func _raycast_floor_height(x: float, z: float, from_y: float = 100000.0) -> Variant:
	# Highest room triangle under (x, from_y, z), i.e. the first floor below from_y.
	if _floor_grid_faces_size != scene_floor_faces.size():
		_build_floor_grid()
	var best_y = null
	var origin = Vector3(x, from_y, z)
	var faces = scene_floor_faces
	for i in _floor_grid.get(Vector2i(floori(x / FLOOR_GRID_CELL), floori(z / FLOOR_GRID_CELL)), PackedInt32Array()):
		var a = faces[i]
		var b = faces[i + 1]
		var c = faces[i + 2]
		if x < min(a.x, min(b.x, c.x)) or x > max(a.x, max(b.x, c.x)):
			continue
		if z < min(a.z, min(b.z, c.z)) or z > max(a.z, max(b.z, c.z)):
			continue
		var hit = Geometry3D.ray_intersects_triangle(origin, Vector3.DOWN, a, b, c)
		if hit == null:
			continue
		if best_y == null or hit.y > best_y:
			best_y = hit.y
	return best_y

func _build_floor_grid() -> void:
	_floor_grid = {}
	var faces = scene_floor_faces
	var i = 0
	while i + 2 < faces.size():
		var a = faces[i]
		var b = faces[i + 1]
		var c = faces[i + 2]
		var x0 = floori(min(a.x, min(b.x, c.x)) / FLOOR_GRID_CELL)
		var x1 = floori(max(a.x, max(b.x, c.x)) / FLOOR_GRID_CELL)
		var z0 = floori(min(a.z, min(b.z, c.z)) / FLOOR_GRID_CELL)
		var z1 = floori(max(a.z, max(b.z, c.z)) / FLOOR_GRID_CELL)
		for gx in range(x0, x1 + 1):
			for gz in range(z0, z1 + 1):
				var key = Vector2i(gx, gz)
				if not _floor_grid.has(key):
					_floor_grid[key] = PackedInt32Array()
				_floor_grid[key].append(i)
		i += 3
	_floor_grid_faces_size = faces.size()

func _should_show_model_proxy(model: Dictionary, model_type: String) -> bool:
	if model.get("hidden", false):
		return false
	return true

func _build_proxy_style(record: Dictionary, actor: bool) -> Dictionary:
	var style = {"shape": "prop", "color": Color(0.95, 0.65, 0.25), "size": Vector3(0.28, 0.28, 0.28)}
	if actor:
		style["shape"] = "actor"
		style["size"] = Vector3(0.22, 0.48, 0.22)
		style["color"] = Color(0.25, 0.85, 0.45)
		if record.get("ego", false):
			style["color"] = Color(0.95, 0.68, 0.25)
		return style

	var model_type = str(record.get("type", "prop")).to_lower()
	if model_type == "gasprop":
		style["color"] = Color(0.70, 0.42, 0.95)
		style["size"] = Vector3(0.24, 0.42, 0.24)
	elif model_type == "scene":
		style["color"] = Color(0.30, 0.75, 0.95)
		style["size"] = Vector3(0.36, 0.22, 0.18)
		style["shape"] = "interactable"
	elif model_type == "hittest":
		style["color"] = Color(0.95, 0.42, 0.32)
		style["size"] = Vector3(0.30, 0.30, 0.16)
		style["shape"] = "interactable"
	elif model_type == "prop":
		style["color"] = Color(0.95, 0.65, 0.25)
		style["size"] = Vector3(0.28, 0.28, 0.28)
	else:
		style["color"] = Color(0.72, 0.72, 0.72)
		style["size"] = Vector3(0.24, 0.24, 0.24)
	return style

func _create_entity_proxy(parent: Node3D, proxy_name: String, label: String, proxy_position: Vector3, style: Dictionary) -> Node3D:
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
	base_mesh.top_radius = 0.08
	base_mesh.bottom_radius = 0.11
	base_mesh.height = 0.03
	base.mesh = base_mesh
	base.material_override = material
	base.position = Vector3(0.0, -0.24, 0.0)
	proxy_root.add_child(base)

	var name_label = Label3D.new()
	name_label.text = label
	name_label.position = Vector3(0, 0.38, 0)
	name_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	name_label.font_size = 36
	name_label.modulate = material.albedo_color
	proxy_root.add_child(name_label)
	_mark_debug_overlay(name_label)

	if str(style.get("shape", "")) == "interactable":
		var interact_body = StaticBody3D.new()
		interact_body.name = "Interactable"
		interact_body.input_ray_pickable = true
		# Placeholder proxy positions are approximate and can overlap the
		# player at spawn; keep them off the player's collision layer so a
		# deep overlap doesn't violently shove the character (and camera)
		# away the instant physics starts resolving it.
		interact_body.collision_layer = 4
		interact_body.collision_mask = 0
		proxy_root.add_child(interact_body)

		var collider = CollisionShape3D.new()
		var shape = BoxShape3D.new()
		shape.size = style.get("size", Vector3(24.0, 24.0, 24.0))
		collider.shape = shape
		interact_body.add_child(collider)

		interact_body.input_event.connect(_on_interactable_input_event.bind(label))
	else:
		# Non-interactable actors/props had no collider at all, so the player
		# could walk straight through NPCs and furniture; block them too, but
		# on a layer the player doesn't collide with (see comment above).
		var block_body = StaticBody3D.new()
		block_body.name = "Collision"
		block_body.input_ray_pickable = false
		block_body.collision_layer = 4
		block_body.collision_mask = 0
		proxy_root.add_child(block_body)

		var block_collider = CollisionShape3D.new()
		var block_shape = BoxShape3D.new()
		block_shape.size = style.get("size", Vector3(24.0, 24.0, 24.0))
		block_collider.shape = block_shape
		block_body.add_child(block_collider)

	return proxy_root

func _create_player_character(parent: Node3D, label: String, proxy_position: Vector3, style: Dictionary, model_name: String = "") -> CharacterBody3D:
	var body = CharacterBody3D.new()
	body.name = "Player"
	var player_script = ResourceLoader.load(PLAYER_CHARACTER_SCRIPT)
	if player_script:
		body.set_script(player_script)

	var size: Vector3 = style.get("size", Vector3(0.22, 0.48, 0.22))
	var capsule_shape = CapsuleShape3D.new()
	capsule_shape.radius = max(size.x * 0.5, 0.08)
	capsule_shape.height = max(size.y, 0.2)
	var ground_offset = capsule_shape.height * 0.5

	var real_mesh_info = _try_build_actor_mesh(model_name)

	# SIF positions are floor-contact points, not the capsule center; the
	# player has no gravity, so place it directly on the floor at spawn.
	if real_mesh_info != null:
		capsule_shape.radius = real_mesh_info["radius"]
		capsule_shape.height = real_mesh_info["height"]
		ground_offset = real_mesh_info["ground_offset"]
	body.position = proxy_position + Vector3(0.0, ground_offset, 0.0)
	if player_script:
		body.ground_offset = ground_offset
	print("[MovementDebug] Player spawn: raw_pos=%s -> body_pos=%s ground_offset=%.2f real_model=%s" % [_format_vec3(proxy_position), _format_vec3(body.position), ground_offset, real_mesh_info != null])
	parent.add_child(body)

	# Height comes from _ground_player_body, so the capsule only has to stop
	# walls. Keep its bottom clear of the floor (and low steps): touching the floor
	# trimesh makes move_and_slide's depenetration shove the idle player sideways
	# every frame.
	var full_height: float = capsule_shape.height
	capsule_shape.height = max(full_height * (1.0 - PLAYER_FLOOR_CLEARANCE), capsule_shape.radius * 2.0)
	var collider = CollisionShape3D.new()
	collider.shape = capsule_shape
	collider.position.y = (full_height - capsule_shape.height) * 0.5
	body.add_child(collider)

	if real_mesh_info != null:
		var mesh_instance = MeshInstance3D.new()
		mesh_instance.name = "Body"
		mesh_instance.mesh = real_mesh_info["mesh"]
		# Mirrored like the BSP so GK3 headings map to yaw -h (see _set_player_heading).
		var mesh_scale = real_mesh_info["preview_scale"]
		mesh_instance.scale = Vector3(-mesh_scale if FLIP_SCENE_GEOMETRY_X else mesh_scale, mesh_scale, mesh_scale)
		mesh_instance.position = Vector3(0.0, real_mesh_info["mesh_offset_y"], 0.0)
		# GK3 models face -Z; turn the mesh so the body's +Z (walk direction) is its front.
		mesh_instance.rotation.y = PI
		mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		for surface_index in range(real_mesh_info["materials"].size()):
			mesh_instance.set_surface_override_material(surface_index, real_mesh_info["materials"][surface_index])
		body.add_child(mesh_instance)
	else:
		var material = StandardMaterial3D.new()
		material.albedo_color = style.get("color", Color(0.95, 0.68, 0.25))
		material.emission_enabled = true
		material.emission = material.albedo_color * 0.25
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

		var mesh_instance = MeshInstance3D.new()
		mesh_instance.name = "Body"
		var capsule_mesh = CapsuleMesh.new()
		capsule_mesh.radius = capsule_shape.radius
		capsule_mesh.height = capsule_shape.height
		mesh_instance.mesh = capsule_mesh
		mesh_instance.material_override = material
		body.add_child(mesh_instance)

	var name_label = Label3D.new()
	name_label.text = label
	name_label.position = Vector3(0, capsule_shape.height * 0.5 + 0.16, 0)
	name_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	name_label.font_size = 36
	name_label.modulate = Color(0.95, 0.68, 0.25) if real_mesh_info != null else style.get("color", Color(0.95, 0.68, 0.25))
	body.add_child(name_label)
	_mark_debug_overlay(name_label)

	return body

# Attempts to load the actor's real .MOD geometry (e.g. GAB.MOD for Gabriel)
# and build materials for it; returns null to fall back to the capsule proxy.
func _try_build_actor_mesh(model_name: String) -> Variant:
	var resolved_name = _resolve_model_asset_name(current_result_data, model_name)
	if resolved_name == "":
		return null
	var mesh_bundle = asset_loader.get_or_build_actor_mesh(current_result_data, resolved_name)
	if not mesh_bundle.get("ok", false):
		return null

	var mesh: ArrayMesh = mesh_bundle["mesh"]
	var preview_scale = _get_bsp_preview_scale()
	var model_aabb = _drawn_aabb(mesh)
	var scaled_size = model_aabb.size * preview_scale
	if scaled_size.y <= 0.001:
		return null
	# The body origin is the capsule centre, half the model's height above the
	# floor; the mesh is shifted down so its lowest point touches the floor.
	var ground_offset = scaled_size.y * 0.5
	var mesh_offset_y = -ground_offset - model_aabb.position.y * preview_scale

	var attempted_texture_names = {}
	var texture_cache = {}
	var normal_texture_cache = {}
	var materials = []
	for texture_name in mesh_bundle["surface_texture_names"]:
		materials.append(_create_surface_material(current_result_data, texture_name, attempted_texture_names, texture_cache, normal_texture_cache))

	return {
		"mesh": mesh,
		"materials": materials,
		"preview_scale": preview_scale,
		# Not the AABB width: bind poses hold the arms out, which made the capsule
		# about as wide as the actor is tall and wedged it into nearby walls and
		# furniture. A person's half shoulder width is ~1/8 of their height.
		"radius": clamp(min(scaled_size.x, scaled_size.z) * 0.5, 0.04, scaled_size.y * 0.125),
		"height": max(scaled_size.y, 0.2),
		"ground_offset": ground_offset,
		"mesh_offset_y": mesh_offset_y,
	}

func _resolve_model_asset_name(result_data: Dictionary, model_name: String) -> String:
	var candidate = model_name.replace("\u0000", "").strip_edges().trim_prefix("\"").trim_suffix("\"")
	if candidate == "":
		return ""
	if not asset_loader.find_asset(result_data, candidate).is_empty():
		return candidate
	if not candidate.contains("."):
		for extension in [".MOD", ".mod"]:
			var with_extension = candidate + extension
			if not asset_loader.find_asset(result_data, with_extension).is_empty():
				return with_extension
	return ""

func _build_proxy_mesh(shape: String, size: Vector3) -> Mesh:
	if shape == "actor":
		var capsule = CapsuleMesh.new()
		capsule.radius = max(size.x * 0.5, 0.08)
		capsule.height = max(size.y, 0.2)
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
		_interact_with_object(noun_label, "", "")

# ---- Interaction: action bar and approaches ----

# Clicking an object (gengine Scene::Interact): a SIF model's predefined verb runs
# its action straight away; otherwise the action bar offers the noun's verbs.
func _interact_with_object(noun: String, verb: String, model_name: String) -> void:
	_update_camera_debug("Interact: %s" % noun)
	_active_noun = noun
	_active_model = model_name
	if scene_logic == null or not scene_logic.is_ready():
		if game_hud != null:
			game_hud.show_interaction_prompt("Look at: %s" % noun)
		return
	if verb != "":
		var direct = scene_logic.actions.get_action(noun, verb)
		if not direct.is_empty():
			_execute_scene_action(direct, model_name)
			return
	_show_action_bar(noun, model_name)

# gengine ActionManager::ShowActionBar + ActionBar::Show: one button per valid
# verb, the active inventory item, and CANCEL; centered on the pointer, with
# INSPECT (INSPECT_UNDO while this noun is inspected) in front.
func _show_action_bar(noun: String, model_name: String) -> void:
	var actions = scene_logic.actions.get_actions(noun)
	var ego = str(scene_logic.progress.get_ego()) if scene_logic.progress != null else "GABRIEL"
	var active_item = ""
	if scene_logic.inventory != null:
		active_item = str(scene_logic.inventory.get_active_item_for(ego))
	var inventory_action = {}
	if active_item != "":
		inventory_action = scene_logic.actions.get_action(noun, GK3ActionBar.INVENTORY_VERB_OVERRIDES.get(active_item.to_upper(), active_item))
	var entries = GK3ActionBar.build_entries(actions, noun, scene_logic.api.inventory_showing, active_item, inventory_action, scene_logic.api.verb_cancel_allowed)
	entries = GK3ActionBar.with_inspect(entries, inspect_noun != "" and inspect_noun.nocasecmp_to(noun) == 0)
	var icons = []
	for entry in entries:
		if entry.kind == GK3ActionBar.KIND_INVENTORY:
			icons.append(scene_logic.verbs.get_inventory_icon(entry.verb))
		else:
			icons.append(scene_logic.verbs.get_verb_icon(entry.verb))
	var bar = _get_action_bar()
	bar.set_meta("model_name", model_name)
	bar.set_meta("topic_bar", false)
	bar.allow_dismiss = not scene_logic.api.verb_modal
	# The camera captures the mouse; release it so the bar can be used.
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	bar.show_entries(entries, icons, get_viewport().get_mouse_position())
	if game_hud != null:
		game_hud.show_interaction_prompt(noun.capitalize())

# gengine ActionManager::ShowTopicBar: after TALK / a topic / talkTo, offer the
# noun's remaining topics (VERBS.TXT topic icons) where the last bar was; with
# nothing left the conversation ends instead.
func _show_topic_bar(noun: String) -> void:
	if scene_logic == null or not scene_logic.is_ready():
		return
	var topics = scene_logic.actions.get_topic_bar_actions(noun)
	if topics.is_empty():
		print("Topic bar: %s has nothing left to discuss" % noun)
		scene_logic.actions.end_conversation()
		return
	var entries = GK3ActionBar.build_entries(topics, noun, false, "", {}, scene_logic.api.verb_cancel_allowed)
	var icons = []
	for entry in entries:
		if entry.kind == GK3ActionBar.KIND_ACTION:
			icons.append(scene_logic.verbs.get_topic_icon(entry.verb))
		else:
			icons.append(scene_logic.verbs.get_verb_icon(entry.verb))
	var bar = _get_action_bar()
	bar.set_meta("model_name", "")
	bar.set_meta("topic_bar", true)
	bar.allow_dismiss = not scene_logic.api.verb_modal
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	bar.show_entries(entries, icons)
	var verbs = []
	for entry in entries:
		verbs.append(entry.verb)
	print("Topic bar for %s: %s" % [noun, verbs])
	if game_hud != null:
		game_hud.show_interaction_prompt("Talk to %s" % noun.capitalize())

func _get_action_bar() -> GK3ActionBar:
	if action_bar != null and is_instance_valid(action_bar):
		return action_bar
	var layer = CanvasLayer.new()
	layer.name = "ActionBarLayer"
	layer.layer = 20
	add_child(layer)
	action_bar = GK3ActionBar.new()
	action_bar.icon_loader = _load_verb_icon
	layer.add_child(action_bar)
	action_bar.entry_chosen.connect(_on_action_bar_entry)
	action_bar.canceled.connect(func() -> void:
		if game_hud != null:
			game_hud.clear_interaction_prompt()
		# gengine OnActionBarCanceled: any dismissed bar ends the conversation.
		if scene_logic != null and scene_logic.is_ready():
			scene_logic.actions.end_conversation())
	return action_bar

func _on_action_bar_entry(entry: Dictionary) -> void:
	if entry.kind == GK3ActionBar.KIND_INSPECT:
		# Built-in buttons run as custom actions (gengine Scene::Interact).
		var script_text = "wait UnInspect()" if entry.verb == "INSPECT_UNDO" else "wait InspectObject()"
		scene_logic.actions.execute_custom_action(_active_noun, entry.verb, "ALL", script_text, func(_finished: Dictionary) -> void:
			if game_hud != null:
				game_hud.clear_interaction_prompt())
		return
	var action: Dictionary = entry.get("action", {})
	if action.is_empty():
		if game_hud != null:
			game_hud.clear_interaction_prompt()
		return
	if entry.kind == GK3ActionBar.KIND_CANCEL or action_bar.get_meta("topic_bar", false):
		# A custom CANCEL and topics run without an approach (gengine ActionBar::Show
		# executes them through ActionManager::ExecuteAction directly).
		if game_hud != null:
			game_hud.show_interaction_prompt("%s: %s" % [str(action.get("noun", "")).capitalize(), str(action.get("verb", "")).trim_prefix("T_").capitalize()])
		print("Topic: %s" % GK3ActionManager.describe(action))
		scene_logic.actions.execute(action, func(_finished: Dictionary) -> void:
			if game_hud != null:
				game_hud.clear_interaction_prompt())
		return
	_execute_scene_action(action, str(action_bar.get_meta("model_name", "")))

# VERBS.TXT icon name (e.g. "i_look_std") -> texture, cached.
func _load_verb_icon(texture_name: String) -> Texture2D:
	var key = texture_name.to_upper()
	if _verb_icon_cache.has(key):
		return _verb_icon_cache[key]
	var texture: Texture2D = null
	for candidate in [key, key + ".BMP"]:
		if asset_loader.find_asset(current_result_data, candidate).is_empty():
			continue
		var image = asset_loader.get_cached_texture_image(current_result_data, candidate)
		if image != null:
			texture = ImageTexture.create_from_image(image)
			break
	_verb_icon_cache[key] = texture
	return texture

# Runs an NVC action after its approach (gengine Scene::ExecuteAction): walk to a
# SIF position, walk near / turn to a model, or walk until a model is in view.
func _execute_scene_action(action: Dictionary, clicked_model := "") -> void:
	if action.is_empty() or scene_logic == null:
		return
	var run = func() -> void:
		# gengine: if another action bar was opened meanwhile, the action is dropped.
		if action_bar != null and action_bar.is_showing():
			return
		print("Action: %s" % GK3ActionManager.describe(action))
		scene_logic.actions.execute(action, func(_finished: Dictionary) -> void:
			if game_hud != null:
				game_hud.clear_interaction_prompt())
	if game_hud != null:
		game_hud.show_interaction_prompt("%s: %s" % [str(action.get("noun", "")).capitalize(), str(action.get("verb", "")).capitalize()])
	if player_body == null or not is_instance_valid(player_body) or str(action.get("approach", "")) == "":
		run.call()
		return
	var plan = GK3ApproachPlanner.plan(action, {
		"ego_position": _player_world_feet(),
		"position_lookup": func(position_name: String) -> Dictionary: return scene_positions.get(_normalize_position_label(position_name), {}),
		"model_aabb": func(model: String) -> AABB: return scene_objects.get_world_aabb(model) if scene_objects != null else AABB(),
		"clicked_model": clicked_model,
		"anim_start_pose": _anim_start_pose,
		"nearest_walkable": func(world: Vector3) -> Vector3: return walker_boundary.find_nearest_walkable_position(world) if walker_boundary != null else world,
	})
	print("Approach %s %s -> %s" % [action.get("approach", ""), action.get("target", ""), plan])
	match str(plan.kind):
		GK3ApproachPlanner.KIND_WALK:
			var heading: float = plan.heading
			var yaw = NAN if is_nan(heading) else _heading_to_player_yaw(heading)
			_walk_ego(plan.position, run, yaw, plan.exact)
		GK3ApproachPlanner.KIND_TURN:
			player_body.turn_to(_heading_to_player_yaw(plan.heading), run)
		GK3ApproachPlanner.KIND_WALK_TO_SEE:
			_walk_to_see(plan.aabb, run)
		_:
			run.call()

# gengine Walker::WalkToSee: if the target is already in view just turn to it
# (only when not roughly facing it); otherwise walk toward it and stop as soon as
# it comes into view, then turn to face it.
func _walk_to_see(aabb: AABB, run: Callable) -> void:
	var center = aabb.get_center()
	var face_then_run = func() -> void:
		player_body.turn_to(_heading_to_player_yaw(GK3ApproachPlanner.heading_from_direction(center - _player_world_feet())), run)
	var yaw = _walk_to_see_yaw(aabb)
	if yaw != null:
		var facing = Vector2(sin(player_body.rotation.y), cos(player_body.rotation.y))
		var wanted = Vector2(sin(float(yaw)), cos(float(yaw)))
		if facing.dot(wanted) < GK3ApproachPlanner.WALK_TO_SEE_TURN_DOT:
			player_body.turn_to(float(yaw), run)
		else:
			player_body.stop_walking()
			run.call()
		return
	var goal = Vector3(center.x, _player_world_feet().y, center.z)
	_walk_ego(goal, face_then_run, NAN, false, func() -> Variant: return _walk_to_see_yaw(aabb))

# Player yaw that faces the target if it is visible from ego's head right now,
# else null (gengine IsWalkToSeeTargetInView: within 200 units, and a ray from
# the head reaches one of the AABB's face centers unobstructed).
func _walk_to_see_yaw(aabb: AABB) -> Variant:
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if bsp_node == null or player_body == null:
		return null
	var feet = _player_world_feet()
	var head = feet + Vector3(0.0, _player_world_height() * 0.9, 0.0)
	var center = aabb.get_center()
	if head.distance_to(center) > GK3ApproachPlanner.WALK_TO_SEE_MAX_DISTANCE:
		return null
	var space_state = get_world_3d().direct_space_state
	var from = bsp_node.transform * head
	for point in GK3ApproachPlanner.view_probe_points(aabb):
		var to = bsp_node.transform * point
		var query = PhysicsRayQueryParameters3D.create(from, to)
		query.collision_mask = 1
		query.exclude = [player_body.get_rid()]
		var hit = space_state.intersect_ray(query)
		if hit.is_empty() or from.distance_to(hit.position) >= from.distance_to(to) - 0.01:
			return _heading_to_player_yaw(GK3ApproachPlanner.heading_from_direction(center - feet))
	return null

func _player_world_feet() -> Vector3:
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	var feet = player_body.position - Vector3(0.0, player_body.ground_offset, 0.0)
	return bsp_node.transform.affine_inverse() * feet if bsp_node != null else feet

func _player_world_height() -> float:
	var preview_scale = _get_bsp_preview_scale()
	return player_body.ground_offset * 2.0 / preview_scale if preview_scale > 0.0001 else 0.0

# GK3 world position -> player (preview) space, at the player's centre height.
func _world_to_player_space(world_position: Vector3) -> Vector3:
	return _transform_entity_to_preview_space(world_position) + Vector3(0.0, player_body.ground_offset, 0.0)

# The player lives in (unmirrored) preview space, so a world heading h is yaw -h.
func _heading_to_player_yaw(heading_degrees: float) -> float:
	return -deg_to_rad(heading_degrees)

# ---- Camera inspect (INSPECT / INSPECT_UNDO, Sheep InspectObject/Uninspect) ----

const CAMERA_GLIDE_DURATION = 0.25        # gengine GameCamera kGlideDuration
const INSPECT_ACTOR_DISTANCE = 50.0       # gengine Scene::InspectObject kInspectPositionDistance

# gengine Scene::InspectObject: the noun's SIF inspect camera (by noun, then by
# the model names carrying that noun), a named camera if one is given, else a
# view computed on the fly (actors: 50 units in front of the face; objects: far
# enough back along the current view line to fit the whole object).
func _inspect_object(noun: String, camera_name: String, done: Callable) -> void:
	if noun == "":
		noun = _active_noun
	var camera_node = get_node_or_null("Camera3D") as Camera3D
	if noun == "" or camera_node == null:
		_call_if_valid(done)
		return
	var camera_entry = {}
	if camera_name != "":
		camera_entry = scene_cameras_by_name.get(camera_name.to_upper(), {})
	else:
		camera_entry = _find_inspect_camera(noun)
	var view = {}
	if not camera_entry.is_empty():
		var angle = _parse_sif_angle(camera_entry.get("angle", ""))
		view = { "pos": camera_entry.get("pos", Vector3.ZERO), "yaw": angle.x, "pitch": angle.y }
	else:
		view = _computed_inspect_view(noun, camera_node)
	if view.is_empty():
		_call_if_valid(done)
		return
	print("Inspect %s -> %s" % [noun, view])
	# Remember where we were, then glide (gengine GameCamera::Inspect).
	_inspect_start = { "pos": camera_node.position, "yaw": camera_yaw, "pitch": camera_pitch }
	_start_camera_glide(_transform_to_preview_space(view.pos), PI - view.yaw, -view.pitch, done)
	inspect_noun = noun.to_upper()

func _uninspect(done: Callable) -> void:
	if inspect_noun == "" or _inspect_start.is_empty():
		_call_if_valid(done)
		return
	inspect_noun = ""
	_start_camera_glide(_inspect_start.pos, _inspect_start.yaw, _inspect_start.pitch, done)

func _find_inspect_camera(noun: String) -> Dictionary:
	var labels = [noun]
	if scene_objects != null:
		labels.append_array(scene_objects.names_for_noun(noun))
	# First match wins, general SIF before the timeblock SIF (gengine SceneData).
	for label in labels:
		for entry in scene_inspect_cameras:
			if str(entry.get("name", "")).nocasecmp_to(label) == 0:
				return entry
	return {}

# GK3 view {pos, yaw, pitch} (world space, radians) for a noun without an
# inspect camera, or {} if nothing in the scene carries that noun.
func _computed_inspect_view(noun: String, camera_node: Camera3D) -> Dictionary:
	var actor = scene_actor_nodes.get(noun.to_upper())
	if actor != null and is_instance_valid(actor):
		var mesh_instance = actor.get_node_or_null("Mesh") as MeshInstance3D
		if mesh_instance != null:
			var box = _world_aabb(mesh_instance)
			var heading = actor.rotation.y
			var facing = Vector3(sin(heading), 0.0, cos(heading))
			# Head ~ the top of the model (no head mesh index without the character config).
			var head = Vector3(box.get_center().x, box.end.y - 5.0, box.get_center().z)
			return { "pos": head + facing * INSPECT_ACTOR_DISTANCE, "yaw": deg_to_rad(GK3ApproachPlanner.heading_from_direction(-facing)), "pitch": 0.0 }
	if scene_objects == null:
		return {}
	var names = scene_objects.names_for_noun(noun)
	if names.is_empty():
		return {}
	var aabb = scene_objects.get_world_aabb(names[0])
	if aabb.size == Vector3.ZERO:
		return {}
	var largest = max(aabb.size.x, max(aabb.size.y, aabb.size.z))
	var distance = abs(largest / sin(deg_to_rad(camera_node.fov)))
	var to_camera = (_preview_to_world(camera_node.position) - aabb.get_center()).normalized()
	return {
		"pos": aabb.get_center() + to_camera * distance,
		"yaw": deg_to_rad(GK3ApproachPlanner.heading_from_direction(-to_camera)),
		"pitch": asin(clamp(to_camera.y, -1.0, 1.0)),
	}

# "{yaw, pitch}" in degrees -> Vector2 in radians.
static func _parse_sif_angle(raw: Variant) -> Vector2:
	var text = str(raw).replace("{", "").replace("}", "").replace("(", "").replace(")", "")
	var parts = text.split(",")
	if parts.size() < 2:
		return Vector2.ZERO
	return Vector2(deg_to_rad(parts[0].strip_edges().to_float()), deg_to_rad(parts[1].strip_edges().to_float()))

func _preview_to_world(preview_position: Vector3) -> Vector3:
	var preview_scale = _get_bsp_preview_scale()
	var relative = preview_position / preview_scale if preview_scale > 0.0001 else preview_position
	if FLIP_SCENE_GEOMETRY_X:
		relative.x = -relative.x
	return relative + scene_preview_bounds_center

# gengine GameCamera::Glide: 0.25 s linear move + rotation blend, then callback.
func _start_camera_glide(to_position: Vector3, to_yaw: float, to_pitch: float, done: Callable) -> void:
	var camera_node = get_node_or_null("Camera3D") as Camera3D
	if camera_node == null:
		_call_if_valid(done)
		return
	_glide = {
		"from_pos": camera_node.position, "from_yaw": camera_yaw, "from_pitch": camera_pitch,
		"to_pos": to_position, "to_yaw": to_yaw, "to_pitch": to_pitch, "t": 0.0, "done": done,
	}

# Advances a glide; true while one is running (free-fly input is ignored then).
func _update_camera_glide(camera_node: Camera3D, delta: float) -> bool:
	if _glide.is_empty():
		return false
	var t = clamp(_glide.t / CAMERA_GLIDE_DURATION, 0.0, 1.0)
	camera_node.position = _glide.from_pos.lerp(_glide.to_pos, t)
	camera_yaw = lerp_angle(_glide.from_yaw, _glide.to_yaw, t)
	camera_pitch = lerp(_glide.from_pitch, _glide.to_pitch, t)
	_apply_camera_rotation()
	_glide.t += delta
	if t >= 1.0:
		var done: Callable = _glide.done
		_glide = {}
		_call_if_valid(done)
	return true

static func _call_if_valid(callback: Callable) -> void:
	if callback.is_valid():
		callback.call()

# ---- Walker boundary (gengine WalkerBoundary) ----

# SIF boundary=<texture>, size, offset (a timeblock SIF may override it).
func _load_walker_boundary(general_info: Dictionary, timeblock_info: Dictionary) -> void:
	walker_boundary = null
	var info: Dictionary = general_info.get("boundary", {})
	if not timeblock_info.get("boundary", {}).is_empty():
		info = timeblock_info.boundary
	if info.is_empty():
		print("Walker boundary: none in SIF")
		return
	var texture_name = str(info.get("texture", ""))
	var asset = texture_name if texture_name.get_extension() != "" else texture_name + ".BMP"
	if asset_loader.find_asset(current_result_data, asset).is_empty():
		push_warning("Walker boundary texture %s not found" % asset)
		return
	walker_boundary = GK3WalkerBoundary.from_bmp(asset_loader.read_asset(current_result_data, asset), info.get("size", Vector2.ZERO), info.get("offset", Vector2.ZERO))
	if walker_boundary == null:
		push_warning("Walker boundary %s could not be read" % asset)
		return
	print("Walker boundary: %s %dx%d size=%s offset=%s" % [asset, walker_boundary.width, walker_boundary.height, info.get("size"), info.get("offset")])

# Walks ego to a GK3 world position along the walker boundary (straight if the
# scene has none). Same options as player_character.walk_path.
func _walk_ego(world_target: Vector3, finish := Callable(), final_yaw := NAN, exact := false, stop_check := Callable()) -> void:
	if player_body == null or not is_instance_valid(player_body):
		return
	var points = []
	if walker_boundary != null:
		var path = walker_boundary.find_path(_player_world_feet(), world_target)
		var world_points: PackedVector3Array = path.points
		# The first node is where ego already stands.
		for i in range(1, world_points.size()):
			points.append(_world_to_player_space(Vector3(world_points[i].x, world_target.y, world_points[i].z)))
		if exact:
			# Exact walks always end on the requested spot, even off the walkable
			# map (gengine WalkToInternal mustReachDestination appends it): anim
			# start poses often stand right against furniture.
			var exact_point = _world_to_player_space(world_target)
			if path.reached and not points.is_empty():
				points[points.size() - 1] = exact_point
			else:
				points.append(exact_point)
		if not path.reached:
			print("Walker boundary: no full path to %s, walking as close as possible" % _format_vec3(world_target))
	else:
		points.append(_world_to_player_space(world_target))
	player_body.walk_path(points, finish, final_yaw, exact, stop_check)

# Sheep WalkerBoundaryBlockModel/UnblockModel/BlockRegion/UnblockRegion.
func _on_sheep_walker_boundary(kind: String, model_name: String, region: int, boundary_region: int) -> void:
	if walker_boundary == null:
		return
	match kind:
		"block_model":
			var aabb = scene_objects.get_world_aabb(model_name) if scene_objects != null else AABB()
			if aabb.size == Vector3.ZERO:
				push_warning("WalkerBoundaryBlockModel: model %s not found" % model_name)
				return
			walker_boundary.set_unwalkable_rect(model_name, Vector2(aabb.position.x, aabb.position.z), Vector2(aabb.end.x, aabb.end.z))
		"unblock_model":
			walker_boundary.clear_unwalkable_rect(model_name)
		"block_region":
			walker_boundary.set_region_blocked(region, boundary_region, true)
		"unblock_region":
			walker_boundary.set_region_blocked(region, boundary_region, false)

# ---- Sounds (ANM [SOUNDS], Sheep PlaySound; gengine SoundAnimNode / AudioManager) ----

func _sound_stream(sound_name: String) -> AudioStream:
	var key = sound_name.to_upper()
	if _sound_streams.has(key):
		return _sound_streams[key]
	var stream: AudioStream = null
	for candidate in [sound_name, sound_name + ".WAV"]:
		if asset_loader.find_asset(current_result_data, candidate).is_empty():
			continue
		stream = asset_loader.decode_audio_stream(asset_loader.read_asset(current_result_data, candidate), candidate)
		break
	if stream == null:
		push_warning("Sound %s not found or not decodable" % sound_name)
	_sound_streams[key] = stream
	return stream

# Plays a sound; 3D when `world_position` is set (GK3 world coordinates,
# min/max distance in GK3 units). `done` fires when it ends (or right away).
func _play_sound(sound_name: String, volume := 100, world_position: Variant = null, min_distance := 0.0, max_distance := 0.0, done := Callable()) -> Node:
	var stream = _sound_stream(sound_name)
	if stream == null:
		if done.is_valid():
			done.call()
		return null
	var player: Node
	var world_root = get_node_or_null("BSPPreview/SceneEntities") as Node3D
	if world_position != null and world_root != null:
		var p3 = AudioStreamPlayer3D.new()
		var preview_scale = _get_bsp_preview_scale()
		p3.position = world_position
		p3.unit_size = max(min_distance, 30.0) * preview_scale
		if max_distance > 0.0:
			p3.max_distance = max_distance * preview_scale
		p3.stream = stream
		p3.volume_db = linear_to_db(clamp(volume / 100.0, 0.001, 1.0))
		world_root.add_child(p3)
		player = p3
		p3.play()
	else:
		var p2 = AudioStreamPlayer.new()
		p2.stream = stream
		p2.volume_db = linear_to_db(clamp(volume / 100.0, 0.001, 1.0))
		add_child(p2)
		player = p2
		p2.play()
	player.set_meta("sound_name", sound_name.to_upper())
	player.add_to_group("gk3_sounds")
	player.finished.connect(func() -> void:
		player.queue_free()
		if done.is_valid():
			done.call())
	return player

func _stop_sounds(sound_name := "") -> void:
	for player in get_tree().get_nodes_in_group("gk3_sounds"):
		if sound_name == "" or str(player.get_meta("sound_name", "")) == sound_name.to_upper():
			player.stop()
			player.queue_free()

# ANM [SOUNDS]: frame, sound, volume[, model | x, y, z][, min, max]
func _on_animation_sound(node: Dictionary) -> void:
	var args: PackedStringArray = node.get("args", PackedStringArray())
	var position = null
	var dist_index = 0
	if args.size() >= 3 and args[0].is_valid_float() and args[1].is_valid_float() and args[2].is_valid_float():
		position = Vector3(args[0].to_float(), args[1].to_float(), args[2].to_float())
		dist_index = 3
	elif args.size() >= 1 and not args[0].is_valid_float():
		var model_name = args[0]
		dist_index = 1
		if scene_objects != null:
			var box = scene_objects.get_world_aabb(model_name)
			if box.size != Vector3.ZERO:
				position = box.get_center()
		if position == null:
			position = _noun_world_position(model_name)
	var min_d = args[dist_index].to_float() if args.size() > dist_index else 0.0
	var max_d = args[dist_index + 1].to_float() if args.size() > dist_index + 1 else 0.0
	_play_sound(str(node.sound), int(node.get("volume", 100)), position, min_d, max_d)

func _on_sheep_sound(kind: String, sound_name: String, done: Callable) -> void:
	match kind:
		"play":
			_play_sound(sound_name, 100, null, 0.0, 0.0, done)
			return
		"stop":
			_stop_sounds(sound_name)
		"stop_all":
			_stop_sounds()
	if done.is_valid():
		done.call()


# ---- Captions (gengine CaptionsOverlay) ----

func _caption_label() -> Label:
	var label = get_node_or_null("CaptionLayer/Caption") as Label
	if label != null:
		return label
	var layer = CanvasLayer.new()
	layer.name = "CaptionLayer"
	layer.layer = 15
	add_child(layer)
	label = Label.new()
	label.name = "Caption"
	label.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	label.offset_top = -150
	label.offset_bottom = -70
	label.offset_left = 80
	label.offset_right = -80
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 20)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 6)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(label)
	return label

func _show_caption(text: String, _speaker := "") -> void:
	_caption_serial += 1
	_caption_label().text = text

# gengine FinishCaption: the caption stays briefly after its line ends.
func _finish_caption(delay := 0.4) -> void:
	_caption_serial += 1
	var serial = _caption_serial
	get_tree().create_timer(delay).timeout.connect(func() -> void:
		if serial == _caption_serial:
			_caption_label().text = "")


# ---- Lip sync (gengine FaceController: mouth bitmaps blended onto the face) ----

func _face_configs() -> Dictionary:
	if _faces_txt.is_empty() and not current_result_data.is_empty() and not asset_loader.find_asset(current_result_data, "FACES.TXT").is_empty():
		var section = ""
		for raw in asset_loader.read_asset(current_result_data, "FACES.TXT").get_string_from_ascii().split("\n"):
			var line = raw.strip_edges()
			var c = line.find("//")
			if c >= 0:
				line = line.substr(0, c).strip_edges()
			if line.begins_with("["):
				section = line.substr(1, line.find("]") - 1).strip_edges().to_upper()
				_faces_txt[section] = {}
			elif section != "" and line.find("=") > 0:
				_faces_txt[section][line.substr(0, line.find("=")).strip_edges().to_lower()] = line.substr(line.find("=") + 1).strip_edges()
	return _faces_txt

# Actor noun -> { material, base (Image), texture, offset, id } or {}.
func _face_for(noun: String) -> Dictionary:
	var key = noun.to_upper()
	if _face_states.has(key):
		return _face_states[key]
	var state = {}
	var model_name = ""
	var mesh_instance: MeshInstance3D = null
	if key == ego_noun and player_body != null:
		model_name = ego_model_name
		mesh_instance = player_body.get_node_or_null("Body") as MeshInstance3D
	else:
		var node = scene_actor_nodes.get(key)
		if node != null and is_instance_valid(node):
			model_name = _model_name_of(node)
			mesh_instance = node.get_node_or_null("Mesh") as MeshInstance3D
	var face_id = model_name.get_basename().to_upper()
	var config = _face_configs().get(face_id, {})
	if mesh_instance != null and mesh_instance.mesh != null and not config.is_empty():
		var offset_parts = str(config.get("mouth offset", "0,0")).split(",")
		for i in range(mesh_instance.mesh.get_surface_count()):
			var material = mesh_instance.get_surface_override_material(i) if i < mesh_instance.get_surface_override_material_count() else null
			if material == null:
				material = mesh_instance.mesh.surface_get_material(i)
			if material is StandardMaterial3D and str(material.get_meta("texture_name", "")).get_basename().to_upper() == face_id + "_FACE" and material.albedo_texture != null:
				var base: Image = material.albedo_texture.get_image()
				if base == null:
					break
				base = base.duplicate()
				base.convert(Image.FORMAT_RGBA8)
				var texture = ImageTexture.create_from_image(base)
				material.albedo_texture = texture
				state = { "material": material, "base": base, "texture": texture, "id": face_id,
					"offset": Vector2i(int(offset_parts[0].to_int()), int(offset_parts[1].to_int()) if offset_parts.size() > 1 else 0) }
				break
	_face_states[key] = state
	return state

func _lip_sync(noun: String, mouth: String) -> void:
	var face = _face_for(noun)
	if face.is_empty():
		return
	var mouth_image: Image = asset_loader.get_cached_texture_image(current_result_data, "%s_%s.BMP" % [face.id, mouth.to_upper()])
	if mouth_image == null:
		return
	var image: Image = (face.base as Image).duplicate()
	var m = mouth_image.duplicate()
	m.convert(Image.FORMAT_RGBA8)
	image.blend_rect(m, Rect2i(Vector2i.ZERO, m.get_size()), face.offset)
	(face.texture as ImageTexture).update(image)


# ---- Model / scene textures (ANM MTEXTURES / STEXTURES) ----

func _texture_by_name(texture_name: String) -> Texture2D:
	var asset = texture_name if texture_name.get_extension() != "" else texture_name + ".BMP"
	if asset_loader.find_asset(current_result_data, asset).is_empty():
		return null
	var image = asset_loader.get_cached_texture_image(current_result_data, asset)
	return ImageTexture.create_from_image(image) if image != null else null

# gengine ModelTextureAnimNode: a submesh's texture on a model.
func _on_model_texture(model_name: String, mesh: int, submesh: int, texture_name: String) -> void:
	var model = _get_animator()._model(model_name)
	if model == null or mesh < 0 or mesh >= model.rig.meshes.size():
		return
	var subs: Array = model.rig.meshes[mesh].submeshes
	if submesh < 0 or submesh >= subs.size() or int(subs[submesh].surface) < 0:
		return
	var surface = int(subs[submesh].surface)
	var texture = _texture_by_name(texture_name)
	if texture == null or surface >= model.rig.materials.size() or model.rig.materials[surface] == null:
		return
	var material = model.rig.materials[surface].duplicate()
	material.albedo_texture = texture
	material.set_meta("texture_name", texture_name)
	model.rig.materials[surface] = material
	model.rig.dirty = true
	model._commit()

# gengine SceneTextureAnimNode: a BSP object's texture. The BSP mesh groups
# triangles by texture, so the object is redrawn as an overlay with the new
# texture (same lightmap) and the original is masked out.
func _on_scene_texture(_scene: String, model_name: String, texture_name: String) -> void:
	var bsp = get_node_or_null("BSPPreview") as MeshInstance3D
	if bsp == null or scene_objects == null or not scene_objects.has_object(model_name):
		return
	var texture = _texture_by_name(texture_name)
	if texture == null:
		return
	var object_id: int = scene_objects._index_by_name[model_name.to_lower()]
	var overlay_name = "STex_" + model_name.to_lower()
	var old = bsp.get_node_or_null(overlay_name)
	if old != null:
		old.queue_free()
	var verts = PackedVector3Array()
	var uvs = PackedVector2Array()
	var uv2s = PackedVector2Array()
	var template: Material = null
	for s in range(bsp.mesh.get_surface_count()):
		var arrays = bsp.mesh.surface_get_arrays(s)
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray()
		if colors.is_empty():
			continue
		var sv: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var suv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
		var suv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2] if arrays[Mesh.ARRAY_TEX_UV2] != null else PackedVector2Array()
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for t in range(0, idx.size() - 2, 3):
			if GK3SceneObjects.object_id_from_color(colors[idx[t]]) != object_id:
				continue
			if template == null:
				template = bsp.get_surface_override_material(s) if s < bsp.get_surface_override_material_count() else null
			for k in 3:
				verts.append(sv[idx[t + k]])
				uvs.append(suv[idx[t + k]] if idx[t + k] < suv.size() else Vector2.ZERO)
				uv2s.append(suv2[idx[t + k]] if idx[t + k] < suv2.size() else Vector2.ZERO)
	if verts.is_empty():
		return
	var arrays_out = []
	arrays_out.resize(Mesh.ARRAY_MAX)
	arrays_out[Mesh.ARRAY_VERTEX] = verts
	arrays_out[Mesh.ARRAY_TEX_UV] = uvs
	arrays_out[Mesh.ARRAY_TEX_UV2] = uv2s
	var mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays_out)
	var material: Material
	if template is ShaderMaterial:
		material = template.duplicate()
		material.set_shader_parameter("albedo_texture", texture)
		material.set_shader_parameter("has_albedo_texture", true)
		material.set_shader_parameter("use_object_mask", false)
	else:
		var plain = StandardMaterial3D.new()
		plain.albedo_texture = texture
		material = plain
	var overlay = MeshInstance3D.new()
	overlay.name = overlay_name
	overlay.mesh = mesh
	overlay.material_override = material
	bsp.add_child(overlay)
	scene_objects.set_object_drawn(model_name, false)


# ---- Dialogue (YAK lines, captions, speaker fidgets, conversations) ----

func _get_dialogue_manager() -> GK3DialogueManager:
	if dialogue_manager != null:
		return dialogue_manager
	dialogue_manager = GK3DialogueManager.new()
	dialogue_manager.start_yak = func(yak: String) -> bool:
		var anim_player = _get_animator()
		if anim_player.load_animation(yak + ".YAK") == null:
			return false
		print("Dialogue: %s" % yak)
		return anim_player.start(yak + ".YAK", { "is_yak": true })
	dialogue_manager.show_caption = _show_caption
	dialogue_manager.finish_caption = func() -> void: _finish_caption()
	dialogue_manager.speaker_changed = _on_speaker_changed
	return dialogue_manager

func _on_sheep_dialogue(kind: String, name: String, lines: int, done: Callable) -> void:
	var dm = _get_dialogue_manager()
	match kind:
		"start":
			dm.start_dialogue(name, lines, true, done)
		"start_no_fidgets", "voice_over":
			dm.start_dialogue(name, lines, false, done)
		"continue":
			dm.continue_dialogue(lines, true, done)
		"continue_no_fidgets":
			dm.continue_dialogue(lines, false, done)
		"yak":
			# Missing YAKs call `done` right away (GK3Animator.start).
			_get_animator().start(name if name.get_extension() != "" else name + ".YAK", { "is_yak": true, "finish": done })
		"mom":
			# MOM anims are localized: "E" + name, else the plain name (gengine StartMom).
			var anim_player = _get_animator()
			var mom = GK3DialogueManager.LOCALE_PREFIX + name + ".MOM"
			if anim_player.load_animation(mom) == null:
				mom = name + ".MOM"
			anim_player.start(mom, { "finish": done })
		"caption":
			if name == "":
				_finish_caption(0.0)
			else:
				_show_caption(name)

# YAK keywords: dialogue cues/captions/speakers go to the dialogue manager,
# LIPSYNCH to the face.
func _on_animation_gk3_event(keyword: String, args: PackedStringArray, params: Dictionary) -> void:
	match keyword:
		"LIPSYNCH":
			if args.size() >= 2:
				_lip_sync(args[0], args[1])
		"SPEAKER", "CAPTION", "SPEAKERCAPTION", "DIALOGUECUE", "DIALOGUE":
			_get_dialogue_manager().on_gk3_event(keyword, args, params)

# gengine DialogueManager::SetSpeaker: the old speaker listens, the new one talks.
func _on_speaker_changed(old_speaker: String, new_speaker: String, uses_fidgets: bool) -> void:
	if not uses_fidgets:
		return
	var old_controller = fidgets.get(old_speaker.to_upper())
	if old_controller != null and old_controller.active == GK3FidgetController.TALK:
		old_controller.start(GK3FidgetController.LISTEN)
	var new_controller = fidgets.get(new_speaker.to_upper())
	if new_controller != null and new_controller.active == GK3FidgetController.LISTEN:
		new_controller.start(GK3FidgetController.TALK)
	_face_reset(old_speaker)

func _face_reset(noun: String) -> void:
	var face = _face_states.get(noun.to_upper(), {})
	if not face.is_empty():
		(face.texture as ImageTexture).update(face.base)

# gengine DialogueManager::SetConversation / EndConversation: participants
# (SIF [LISTENERS]) switch to the conversation's talk/listen fidgets and listen;
# ending restores their fidgets and idles them.
func _on_conversation_changed(conversation: String) -> void:
	if conversation == "":
		if _active_conversation != "":
			_conversation_camera(_active_conversation, false)
		_active_conversation = ""
		for noun in _conversation_saved:
			var controller = fidgets.get(noun)
			if controller == null:
				continue
			controller.slots[GK3FidgetController.TALK] = _conversation_saved[noun][0]
			controller.slots[GK3FidgetController.LISTEN] = _conversation_saved[noun][1]
			controller.start(GK3FidgetController.IDLE)
			_face_reset(noun)
		_conversation_saved.clear()
		return
	_active_conversation = conversation
	_conversation_camera(conversation, true)
	for entry in scene_conversations:
		if str(entry.get("dialogue", "")).nocasecmp_to(conversation) != 0:
			continue
		var noun = str(entry.get("actor", "")).to_upper()
		var controller = fidgets.get(noun)
		if controller == null:
			continue
		if not _conversation_saved.has(noun):
			_conversation_saved[noun] = [controller.slots[GK3FidgetController.TALK], controller.slots[GK3FidgetController.LISTEN]]
		if str(entry.get("talk", "")) != "":
			controller.slots[GK3FidgetController.TALK] = str(entry.talk)
		if str(entry.get("listen", "")) != "":
			controller.slots[GK3FidgetController.LISTEN] = str(entry.listen)
		controller.start(GK3FidgetController.LISTEN)

# ---- Walking for any actor (gengine Walker / WalkTo sysfuncs) ----

# Walk anims for an actor: CHARACTERS.TXT, overridden by Sheep SetWalkAnim.
func _walk_anims_for(noun: String, model_name: String) -> Dictionary:
	var cfg = _character_config(model_name)
	var anims = {
		"start": str(cfg.get("start_anim", "")), "walk": str(cfg.get("walk_anim", "")), "stop": str(cfg.get("stop_anim", "")),
		"turn_left": str(cfg.get("turn_left_anim", "")), "turn_right": str(cfg.get("turn_right_anim", "")),
	}
	var override = _walk_anim_overrides.get(noun.to_upper(), {})
	for key in override:
		anims[key] = override[key]
	return anims

func _on_sheep_walk_anims(actor: String, start: String, cont: String, turn_left: String, turn_right: String) -> void:
	_walk_anim_overrides[actor.to_upper()] = { "start": start, "walk": cont, "turn_left": turn_left, "turn_right": turn_right }

# Stride speed (GK3 units/s) of a walk loop for a model: hip travel over the anim.
func _walk_stride_speed(walk_anim: String, model_name: String) -> float:
	var cfg = _character_config(model_name)
	var anim = _get_animator().load_animation(walk_anim) if walk_anim != "" else null
	if anim == null or cfg.is_empty():
		return 0.0
	for node in anim.vertex_nodes:
		var act = animator.load_vertex_animation(node.act)
		if act == null or GK3Animator.model_key(act.model_name) != GK3Animator.model_key(model_name) or act.frame_count < 2:
			continue
		var hip_mesh = int(cfg.get("hip_mesh", -1))
		var points = []
		for frame in [0, act.frame_count - 1]:
			var t = act.sample_transform(frame, hip_mesh)
			var v = act.sample_position(frame, hip_mesh, int(cfg.get("hip_group", -1)), int(cfg.get("hip_point", -1)))
			if t == null or v == null:
				return 0.0
			points.append((t as Transform3D) * (v as Vector3))
		var seconds = float(act.frame_count - 1) / float(anim.frames_per_second)
		return Vector2(points[1].x - points[0].x, points[1].z - points[0].z).length() / seconds if seconds > 0.0 else 0.0
	return 0.0

# gengine Walker start op: a start-turn anim when the goal is behind (and more
# than 30 units away), else the plain start anim. Returns the anim name ("" = none).
func _walk_start_anim(anims: Dictionary, position: Vector3, heading_degrees: float, goal: Vector3) -> String:
	var to_goal = Vector3(goal.x - position.x, 0.0, goal.z - position.z)
	if anims.turn_left != "" and anims.turn_right != "" and to_goal.length() > 30.0:
		var forward = Vector3(sin(deg_to_rad(heading_degrees)), 0.0, cos(deg_to_rad(heading_degrees)))
		var dir = to_goal.normalized()
		if forward.dot(dir) <= 0.0:
			return anims.turn_right if forward.cross(dir).y > 0.0 else anims.turn_left
	return anims.start

# Plays start/turn anim then the walk loop (anchored) on an actor's model.
func _begin_walk_anims(anims: Dictionary, start_anim: String, still_walking: Callable) -> void:
	var anim_player = _get_animator()
	if anims.stop != "":
		anim_player.stop(anims.stop)
	var start_loop = func() -> void:
		if still_walking.call() and anims.walk != "":
			anim_player.start(anims.walk, { "loop": true, "anchor": true })
	if start_anim != "" and anim_player.load_animation(start_anim) != null:
		anim_player.start(start_anim, { "anchor": true, "finish": start_loop })
	else:
		start_loop.call()

func _end_walk_anims(anims: Dictionary, finish := Callable()) -> void:
	var anim_player = _get_animator()
	for key in ["start", "turn_left", "turn_right", "walk"]:
		if anims[key] != "":
			anim_player.stop(anims[key])
	if anims.stop != "" and anim_player.load_animation(anims.stop) != null:
		anim_player.start(anims.stop, { "anchor": true, "finish": finish })
	elif finish.is_valid():
		finish.call()

# Walks an actor (ego or NPC) to a GK3 world position along the boundary.
func _walk_actor(noun: String, world_target: Vector3, done := Callable(), heading := NAN, exact := true) -> void:
	var key = noun.to_upper()
	if key == ego_noun:
		_walk_ego(world_target, done, NAN if is_nan(heading) else _heading_to_player_yaw(heading), exact)
		return
	var node = scene_actor_nodes.get(key)
	if node == null or not is_instance_valid(node):
		push_warning("Walk: no actor %s" % noun)
		if done.is_valid():
			done.call()
		return
	var model_name = _model_name_of(node)
	var points = []
	if walker_boundary != null:
		var path = walker_boundary.find_path(node.position, world_target)
		var world_points: PackedVector3Array = path.points
		for i in range(1, world_points.size()):
			points.append(Vector3(world_points[i].x, node.position.y, world_points[i].z))
		if exact:
			if path.reached and not points.is_empty():
				points[points.size() - 1] = world_target
			else:
				points.append(world_target)
	else:
		points.append(world_target)
	var anims = _walk_anims_for(key, model_name)
	var speed = _walk_stride_speed(anims.walk, model_name)
	var walk = { "node": node, "points": points, "speed": speed if speed > 0.0 else 37.0, "done": done, "heading": heading, "anims": anims, "model": model_name }
	var previous = _npc_walks.get(key)
	_npc_walks[key] = walk   # a new walk replaces the old one (its callback is dropped)
	if previous == null and not points.is_empty():
		var goal: Vector3 = points[points.size() - 1]
		_begin_walk_anims(anims, _walk_start_anim(anims, node.position, rad_to_deg(node.rotation.y), goal), func() -> bool: return _npc_walks.has(key))

func _update_npc_walks(delta: float) -> void:
	for key in _npc_walks.keys():
		var walk = _npc_walks.get(key)
		if walk == null:
			continue
		var node: Node3D = walk.node
		if not is_instance_valid(node):
			_npc_walks.erase(key)
			continue
		var points: Array = walk.points
		var step = float(walk.speed) * delta
		while step > 0.0 and not points.is_empty():
			var target: Vector3 = points[0]
			var to = Vector3(target.x - node.position.x, 0.0, target.z - node.position.z)
			var dist = to.length()
			if dist <= step:
				node.position = Vector3(target.x, node.position.y, target.z)
				points.pop_front()
				step -= dist
			else:
				node.position += to / dist * step
				node.rotation.y = lerp_angle(node.rotation.y, atan2(to.x, to.z), clamp(10.0 * delta, 0.0, 1.0))
				step = 0.0
		var floor_y = _raycast_floor_height(node.position.x, node.position.z, node.position.y + FLOOR_SNAP_ABOVE)
		if floor_y != null:
			node.position.y = floor_y
		if points.is_empty():
			_npc_walks.erase(key)
			if not is_nan(float(walk.heading)):
				node.rotation.y = deg_to_rad(float(walk.heading))
			_end_walk_anims(walk.anims, func() -> void: call_deferred("_resume_idle_fidgets"))
			var done: Callable = walk.done
			if done.is_valid():
				done.call()

# Sheep WalkTo / WalkNear / WalkNearModel / WalkToSeeModel / WalkToAnimation.
func _on_sheep_walk(kind: String, actor: String, target: String, done: Callable) -> void:
	var noun = actor.to_upper()
	match kind:
		"walk_to", "walk_near":
			var entry = scene_positions.get(_normalize_position_label(target), {})
			if entry.is_empty():
				push_warning("%s: position %s not found" % [kind, target])
				done.call() if done.is_valid() else null
				return
			_walk_actor(noun, entry.pos, done, _parse_heading(entry.get("heading", "")) if kind == "walk_to" else NAN, kind == "walk_to")
		"walk_near_model", "walk_to_see_model":
			var box = scene_objects.get_world_aabb(target) if scene_objects != null else AABB()
			if box.size == Vector3.ZERO:
				done.call() if done.is_valid() else null
				return
			if kind == "walk_to_see_model" and noun == ego_noun:
				_walk_to_see(box, done)
				return
			var goal = box.get_center()
			if walker_boundary != null:
				goal = walker_boundary.find_nearest_walkable_position(goal)
			_walk_actor(noun, goal, done, NAN, false)
		"walk_to_animation":
			var model_name = ego_model_name if noun == ego_noun else _model_name_of(scene_actor_nodes.get(noun)) if scene_actor_nodes.has(noun) else ""
			var pose = _anim_start_pose_for(model_name, target)
			if pose.is_empty():
				done.call() if done.is_valid() else null
				return
			_walk_actor(noun, pose.pos, done, float(pose.heading), true)

# ---- Timeblocks (gengine GameProgress::EndCurrentTimeblock / StartTimeblock) ----

# Sheep SetTime("102P"): end the current timeblock (stop the scene, play its
# "<tb>end" movie), show the timeblock screen, play "<new>begin", then reload
# the current location in the new timeblock and release the caller.
func _run_timeblock_change(new_timeblock: String, done: Callable) -> void:
	if changing_timeblock:
		return
	changing_timeblock = true
	var old_timeblock = start_timeblock
	var location = str(scene_logic.progress.get_location()) if scene_logic.progress != null else current_scene_key
	if location == "":
		location = current_scene_key
	print("Timeblock change: %s -> %s (location %s)" % [old_timeblock, new_timeblock, location])
	scene_logic.api.vm.stop_execution(scene_logic.api.top_layer_tag)
	if scene_logic.progress != null:
		scene_logic.progress.begin_timeblock_change()
	if action_bar != null:
		action_bar.hide_bar(false)
	_stop_sounds()
	var music = get_node_or_null("SceneMusic") as AudioStreamPlayer
	if music != null:
		music.stop()
	await _play_movie(old_timeblock + "end")
	if scene_logic.progress != null:
		scene_logic.progress.end_timeblock_change(new_timeblock.to_upper())
	var screen = _get_timeblock_screen()
	screen.show_timeblock(new_timeblock)
	await screen.continued
	await _play_movie(new_timeblock + "begin")
	changing_timeblock = false
	_change_scene(location.to_upper(), new_timeblock.to_upper(), done)

func _get_timeblock_screen() -> GK3TimeblockScreen:
	var screen = get_node_or_null("TimeblockLayer/TimeblockScreen") as GK3TimeblockScreen
	if screen != null:
		return screen
	var layer = CanvasLayer.new()
	layer.name = "TimeblockLayer"
	layer.layer = 30
	add_child(layer)
	screen = GK3TimeblockScreen.new()
	screen.texture_loader = func(texture_name: String) -> Texture2D: return _texture_by_name(texture_name)
	screen.text_loader = func(asset: String) -> String:
		if asset_loader.find_asset(current_result_data, asset).is_empty():
			return ""
		return asset_loader.read_asset(current_result_data, asset).get_string_from_ascii()
	screen.play_sound = func(sound: String) -> void: _play_sound(sound)
	layer.add_child(screen)
	return screen

# Plays a GK3 movie (Bink in DataDir, converted to Ogg Theora with the launch
# sequence's bridge/FFmpeg helpers) fullscreen; click or Esc skips. Returns at
# once if the movie doesn't exist (most timeblocks have none).
func _play_movie(movie_name: String) -> void:
	var helper = load("res://scripts/launch_sequence.gd").new()
	var paths: Dictionary = helper._read_path_config()
	var data_dir = str(paths.get("data_dir", ""))
	var source = ""
	if data_dir != "":
		var dir = DirAccess.open(data_dir)
		if dir != null:
			for file_name in dir.get_files():
				if file_name.get_basename().nocasecmp_to(movie_name) == 0 and file_name.get_extension().to_lower() in ["bik", "avi"]:
					source = file_name
					break
	if source == "":
		helper.free()
		return
	print("Movie: %s" % source)
	var video_path = helper._resolve_clip_video_path(paths, source, movie_name.to_lower() + ".ogv")
	var stream = helper._load_video_stream_for_path(video_path) if video_path != "" else null
	helper.free()
	if stream == null:
		push_warning("Movie %s could not be converted/loaded" % source)
		return
	var layer = CanvasLayer.new()
	layer.layer = 40
	add_child(layer)
	var black = ColorRect.new()
	black.color = Color.BLACK
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE   # clicks reach _unhandled_input (skip)
	layer.add_child(black)
	var player = VideoStreamPlayer.new()
	player.mouse_filter = Control.MOUSE_FILTER_IGNORE
	player.set_anchors_preset(Control.PRESET_FULL_RECT)
	player.expand = true
	player.stream = stream
	layer.add_child(player)
	player.play()
	_movie_skip = false
	while player.is_playing() and not _movie_skip:
		await get_tree().process_frame
	player.stop()
	layer.queue_free()

# ---- Fidgets (GAS autoscripts; gengine GasPlayer / GKActor fidgets) ----

func _load_gas(gas_name: String) -> GK3GasScript:
	var asset = gas_name if gas_name.get_extension() != "" else gas_name + ".GAS"
	var key = asset.to_upper()
	if _gas_cache.has(key):
		return _gas_cache[key]
	var gas: GK3GasScript = null
	if not asset_loader.find_asset(current_result_data, asset).is_empty():
		gas = GK3GasScript.parse(asset_loader.read_asset(current_result_data, asset).get_string_from_ascii(), asset.get_basename())
	else:
		push_warning("GAS %s not found" % asset)
	_gas_cache[key] = gas
	return gas

# A fidget controller for an actor (noun) or prop (model); `model_name` is the
# model its anims play on (for "scripted anim stops the fidget").
func _create_fidget_controller(noun: String, model_name: String) -> GK3FidgetController:
	var controller = GK3FidgetController.new()
	controller.noun = noun.to_upper()
	controller.load_gas = _load_gas
	var player = GK3GasPlayer.new()
	player.owner_name = controller.noun
	player.load_gas = _load_gas
	player.start_animation = func(anim: String, moving: bool, done: Callable) -> bool:
		var anim_player = _get_animator()
		if anim_player.load_animation(anim) == null:
			return false
		return anim_player.start(anim, { "from_autoscript": true, "allow_move": moving, "finish": done })
	player.walk_to = func(position_name: String, position: Vector3, done: Callable) -> bool:
		# Only ego can walk so far (NPC walking is not implemented).
		if controller.noun != ego_noun or player_body == null:
			return false
		var target = position
		if position_name != "":
			var entry = scene_positions.get(_normalize_position_label(position_name), {})
			if entry.is_empty():
				return false
			target = entry.pos
		_walk_ego(target, done)
		return true
	player.distance = func(noun_a: String, noun_b: String) -> float:
		var a = _noun_world_position(noun_a)
		var b = _noun_world_position(noun_b if noun_b != "" else controller.noun)
		if a == null or b == null:
			return -1.0
		return (a as Vector3).distance_to(b as Vector3)
	player.clear_flag = func(flag: String) -> void:
		if scene_logic != null and scene_logic.progress != null:
			scene_logic.progress.clear_flag(flag)
	player.set_location = func(location: String) -> void:
		if scene_logic != null and scene_logic.progress != null:
			scene_logic.progress.set_actor_location(controller.noun, location)
	player.set_idle = func(gas_name: String) -> void:
		controller.set_slot(GK3FidgetController.IDLE, gas_name)
	controller.player = player
	fidgets[controller.noun] = controller
	if model_name != "":
		_fidgets_by_model[GK3Animator.model_key(model_name)] = controller
	return controller

# World position of an actor/prop by noun (WHENNEAR distances).
func _noun_world_position(noun: String) -> Variant:
	var key = noun.to_upper()
	if key == ego_noun and player_body != null and is_instance_valid(player_body):
		return _player_world_feet()
	var node = scene_actor_nodes.get(key)
	if node != null and is_instance_valid(node):
		return node.position
	if scene_objects != null:
		var names = scene_objects.names_for_noun(noun)
		if not names.is_empty():
			var box = scene_objects.get_world_aabb(names[0])
			if box.size != Vector3.ZERO:
				return box.get_center()
	return null

# SIF actors (idle=/talk=/listen=) and gas props (gas=); actors without an init
# anim start idling (gengine GKActor::Init; JAM never does), gas props start
# their fidget (gengine GKProp::Init).
func _setup_scene_fidgets(general_info: Dictionary, timeblock_info: Dictionary) -> void:
	for controller in fidgets.values():
		controller.player.stop()
	fidgets.clear()
	_fidgets_by_model.clear()
	_gas_cache.clear()
	var seen = {}
	for actor in timeblock_info.get("actors", []) + general_info.get("actors", []):
		var noun = str(actor.get("noun", "")).to_upper()
		if noun == "" or seen.has(noun):
			continue
		seen[noun] = true
		var controller = _create_fidget_controller(noun, str(actor.get("model", "")))
		for slot in [GK3FidgetController.IDLE, GK3FidgetController.TALK, GK3FidgetController.LISTEN]:
			controller.slots[slot] = str(actor.get(slot, ""))
		if str(actor.get("initanim", "")) == "" and str(actor.get("model", "")).to_upper() != "JAM" and not actor.get("hidden", false):
			controller.start(GK3FidgetController.IDLE)
	for model in general_info.get("models", []) + timeblock_info.get("models", []):
		if str(model.get("type", "")).to_lower() != "gasprop" or str(model.get("gas", "")) == "":
			continue
		var model_name = str(model.get("model", ""))
		var controller = _create_fidget_controller(str(model.get("noun", model_name)) if str(model.get("noun", "")) != "" else model_name, model_name)
		controller.slots[GK3FidgetController.IDLE] = str(model.gas)
		if not model.get("hidden", false):
			controller.start(GK3FidgetController.IDLE)
	var running = []
	for controller in fidgets.values():
		if controller.active != GK3FidgetController.NONE:
			running.append("%s:%s" % [controller.noun, controller.slots[controller.active]])
	print("Fidgets: %s" % ", ".join(running))

func _fidget_for(target: String) -> GK3FidgetController:
	var controller = fidgets.get(target.to_upper())
	if controller == null:
		controller = _fidgets_by_model.get(GK3Animator.model_key(target))
	return controller

func _update_fidgets(delta: float) -> void:
	for controller in fidgets.values():
		controller.player.update(delta)

# A scripted (non-GAS) anim on this model stops its fidget (gengine
# GKActor::StartAnimation -> StopFidget).
func _on_scripted_anim(model_name: String) -> void:
	var controller = _fidgets_by_model.get(GK3Animator.model_key(model_name))
	if controller != null and controller.active != GK3FidgetController.NONE:
		controller.stop()
		controller.stopped_by_script = true

# Deviation: gengine only restarts fidgets from scripts/dialogue, which would
# leave actors frozen after every walk or action; restart the idle fidget of
# actors whose fidget a scripted anim stopped, once nothing is animating them
# and no action is playing.
func _resume_idle_fidgets() -> void:
	if scene_logic != null and scene_logic.is_ready() and scene_logic.actions.is_action_playing():
		return
	for model_key in _fidgets_by_model:
		var controller = _fidgets_by_model[model_key]
		if not controller.stopped_by_script or controller.active != GK3FidgetController.NONE:
			continue
		if controller.noun == ego_noun and (_ego_walking_anim or (player_body != null and player_body.is_walking())):
			continue
		var model = animator._models.get(model_key) if animator != null else null
		if model != null and model.is_playing():
			continue
		controller.start(GK3FidgetController.IDLE)

# Sheep fidget sysfuncs (SheepAPI_Actors.cpp).
func _on_sheep_fidget(kind: String, target: String, gas_name: String, done: Callable) -> void:
	var controller = _fidget_for(target)
	if controller == null:
		push_warning("Fidget %s: no actor/prop '%s'" % [kind, target])
		if done.is_valid():
			done.call()
		return
	match kind:
		"set_idle":
			controller.set_slot(GK3FidgetController.IDLE, gas_name)
		"set_talk":
			controller.set_slot(GK3FidgetController.TALK, gas_name)
		"set_listen":
			controller.set_slot(GK3FidgetController.LISTEN, gas_name)
		"start_idle", "start_prop":
			controller.start(GK3FidgetController.IDLE)
		"start_talk":
			controller.start(GK3FidgetController.TALK)
		"start_listen":
			controller.start(GK3FidgetController.LISTEN)
		"stop", "stop_prop":
			controller.stopped_by_script = false
			controller.stop(done)
			return
	if done.is_valid():
		done.call()

# ---- Animation (GK3Animator: .ANM/.ACT on props, actors and ego) ----

func _get_animator() -> GK3Animator:
	if animator != null and is_instance_valid(animator):
		return animator
	animator = GK3Animator.new()
	animator.name = "Animator"
	add_child(animator)
	animator.animation_loader = func(anim_name: String) -> GK3Animation:
		var asset = anim_name if anim_name.get_extension() in ["YAK", "MOM", "yak", "mom"] else anim_name + ".ANM"
		if asset_loader.find_asset(current_result_data, asset).is_empty():
			return null
		return GK3Animation.parse(asset_loader.read_asset(current_result_data, asset).get_string_from_ascii(), anim_name)
	animator.vertex_animation_loader = func(act_name: String) -> GK3VertexAnimation:
		var asset = act_name + ".ACT"
		if asset_loader.find_asset(current_result_data, asset).is_empty():
			return null
		return GK3VertexAnimation.parse(asset_loader.read_asset(current_result_data, asset), act_name)
	animator.model_resolver = _resolve_animated_model
	animator.scene_model_visibility.connect(_on_sheep_model_visibility)
	animator.model_visibility.connect(_on_sheep_model_visibility)
	animator.camera_requested.connect(_on_animation_camera)
	animator.sound_requested.connect(_on_animation_sound)
	animator.model_texture_requested.connect(_on_model_texture)
	animator.scene_texture_requested.connect(_on_scene_texture)
	animator.gk3_event.connect(_on_animation_gk3_event)
	return animator

func _character_config(model_name: String) -> Dictionary:
	if character_configs.is_empty() and not current_result_data.is_empty():
		if not asset_loader.find_asset(current_result_data, "CHARACTERS.TXT").is_empty():
			character_configs = GK3CharacterConfig.parse(asset_loader.read_asset(current_result_data, "CHARACTERS.TXT").get_string_from_ascii())
	var cfg: Dictionary = character_configs.get(model_name.get_basename().to_upper(), {})
	return cfg if GK3CharacterConfig.has_axes(cfg) else {}

# Model name (from an .ACT) -> animated model bound to its scene node, created
# on first use: the static mesh is replaced by a rig-built one from then on.
func _resolve_animated_model(model_name: String) -> GK3AnimatedModel:
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	var world_root = get_node_or_null("BSPPreview/SceneEntities") as Node3D
	if bsp_node == null or world_root == null:
		return null
	var mesh_instance: MeshInstance3D = null
	var actor_node: Node3D = null
	var is_ego = false
	if ego_model_name != "" and model_name.nocasecmp_to(ego_model_name) == 0 and player_body != null and is_instance_valid(player_body):
		mesh_instance = player_body.get_node_or_null("Body") as MeshInstance3D
		is_ego = true
	else:
		for child in world_root.get_children():
			if str(child.get_meta("model_name", "")).nocasecmp_to(model_name) == 0:
				actor_node = child
				mesh_instance = child.get_node_or_null("Mesh") as MeshInstance3D
				break
	if mesh_instance == null:
		return null
	var resolved = _resolve_model_asset_name(current_result_data, model_name)
	if resolved == "":
		return null
	var decoded = asset_loader.decode_gk3_model(asset_loader.read_asset(current_result_data, resolved))
	if not decoded.get("ok", false):
		return null
	var model = GK3AnimatedModel.new()
	model.rig = GK3ModelRig.from_model(decoded, resolved)
	for i in range(model.rig.surface_count):
		var material = mesh_instance.get_surface_override_material(i) if i < mesh_instance.get_surface_override_material_count() else null
		if material == null and mesh_instance.mesh != null and i < mesh_instance.mesh.get_surface_count():
			material = mesh_instance.mesh.surface_get_material(i)
		model.rig.materials.append(material)
	for i in range(mesh_instance.get_surface_override_material_count()):
		mesh_instance.set_surface_override_material(i, null)
	var is_actor = is_ego or (actor_node != null and actor_node.name.begins_with("Actor_"))
	model.kind = GK3AnimatedModel.KIND_ACTOR if is_actor else GK3AnimatedModel.KIND_PROP
	model.config = _character_config(model_name) if is_actor else {}
	model.scripted_anim_started = func() -> void: _on_scripted_anim(model_name)
	model.anim_stopped = func() -> void: call_deferred("_resume_idle_fidgets")
	model.model_world = bsp_node.global_transform.affine_inverse() * mesh_instance.global_transform
	model.model_world.basis = model.model_world.basis.orthonormalized()
	model.apply_mesh = func(mesh: ArrayMesh) -> void:
		mesh_instance.mesh = mesh
	model.apply_transform = func(world: Transform3D) -> void:
		mesh_instance.global_transform = bsp_node.global_transform * world
	if is_ego:
		model.actor_state = func() -> Dictionary:
			return { "pos": _player_world_feet(), "heading": rad_to_deg(-player_body.rotation.y) }
		model.move_actor = func(pos: Vector3, heading: float) -> void:
			player_body.position = _world_to_player_space(pos)
			_set_player_heading(heading)
	elif is_actor:
		model.actor_state = func() -> Dictionary:
			return { "pos": actor_node.position, "heading": rad_to_deg(actor_node.rotation.y) }
		model.move_actor = func(pos: Vector3, heading: float) -> void:
			actor_node.position = pos
			actor_node.rotation = Vector3(0.0, deg_to_rad(heading), 0.0)
	if actor_node != null and scene_objects != null:
		model.pose_changed = func() -> void:
			scene_objects.set_box_geometry(model_name, _world_aabb(mesh_instance), _world_faces(mesh_instance))
	print("Animated model ready: %s (%s%s)" % [model_name, model.kind, ", CHARACTERS.TXT axes" if not model.config.is_empty() else ""])
	return model

# Ego walk cycle (gengine Walker: StartAnim/ContAnim/StopAnim from
# CHARACTERS.TXT). Played anchored to the moving body, at a walk speed derived
# from the anim's stride so the feet don't slide much. Scripted (non-walk)
# animations on ego take precedence.
func _update_ego_walk_animation() -> void:
	if ego_model_name == "" or animator == null:
		return
	var cfg = _character_config(ego_model_name)
	var walk_anim = str(cfg.get("walk_anim", ""))
	if walk_anim == "":
		return
	# Walking = has a walk target (not velocity: it dips for a frame at every
	# waypoint, which restarted the start/stop anims). Turning in place isn't walking.
	var moving = player_body._target_position != null
	var anims = _walk_anims_for(ego_noun, ego_model_name)
	if moving and not _ego_walking_anim:
		var model = animator._model(ego_model_name)
		if model == null:
			return
		var own_anims = [anims.walk, anims.stop, anims.start, anims.turn_left, anims.turn_right]
		# Only a scripted anim keeps the walk cycle off; an idle fidget (GAS) doesn't,
		# and the walk anim then stops it (gengine GKActor::StartAnimation). Letting
		# the fidget win pinned the model where each fidget anim started, so Gabriel
		# popped from waypoint to waypoint.
		var busy = model.is_playing() and not model._from_autoscript
		for own in own_anims:
			if own != "" and animator.is_playing(own):
				busy = false
		if busy:
			return
		if ego_walk_speed <= 0.0:
			ego_walk_speed = _walk_speed_from_anim(walk_anim, cfg)
		var goal_preview = player_body._waypoints.back() if not player_body._waypoints.is_empty() else player_body._target_position
		var start_anim = anims.start
		if goal_preview != null:
			var bsp_node = get_node_or_null("BSPPreview") as Node3D
			var goal_world = bsp_node.transform.affine_inverse() * (goal_preview as Vector3) if bsp_node != null else (goal_preview as Vector3)
			start_anim = _walk_start_anim(anims, _player_world_feet(), rad_to_deg(-player_body.rotation.y), goal_world)
		_ego_walking_anim = true
		_begin_walk_anims(anims, start_anim, func() -> bool: return _ego_walking_anim)
	elif not moving and _ego_walking_anim:
		_ego_walking_anim = false
		_end_walk_anims(anims, _resume_idle_fidgets)

# Stride speed of a walk loop: hip travel over the anim, in preview units/s.
func _walk_speed_from_anim(walk_anim: String, cfg: Dictionary) -> float:
	var anim = animator.load_animation(walk_anim)
	if anim == null:
		return 0.0
	for node in anim.vertex_nodes:
		var act = animator.load_vertex_animation(node.act)
		if act == null or GK3Animator.model_key(act.model_name) != ego_model_name or act.frame_count < 2:
			continue
		var hip_mesh = int(cfg.get("hip_mesh", -1))
		var points = []
		for frame in [0, act.frame_count - 1]:
			var t = act.sample_transform(frame, hip_mesh)
			var v = act.sample_position(frame, hip_mesh, int(cfg.get("hip_group", -1)), int(cfg.get("hip_point", -1)))
			if t == null or v == null:
				return 0.0
			points.append((t as Transform3D) * (v as Vector3))
		var stride = Vector2(points[1].x - points[0].x, points[1].z - points[0].z).length()
		var seconds = float(act.frame_count - 1) / float(anim.frames_per_second)
		var speed = stride / seconds * _get_bsp_preview_scale() if seconds > 0.0 else 0.0
		print("Walk speed from %s: %.1f units in %.2fs -> %.2f preview u/s" % [walk_anim, stride, seconds, speed])
		return speed
	return 0.0

# SIF init anims (gengine Scene::Init + GKActor::Init): frame 0 of the anim,
# applied to that model only, puts props (R25's chair, dresser doors) in place.
func _apply_init_anims(general_info: Dictionary, timeblock_info: Dictionary) -> void:
	var anim_player = _get_animator()
	var applied = []
	for record in general_info.get("models", []) + timeblock_info.get("models", []) + general_info.get("actors", []) + timeblock_info.get("actors", []):
		var init_anim = str(record.get("initanim", "")).strip_edges()
		var model_name = str(record.get("model", "")).strip_edges()
		if init_anim == "" or model_name == "":
			continue
		var model_type = str(record.get("type", "prop")).to_lower()
		if record.has("type") and model_type != "prop" and model_type != "gasprop":
			continue
		anim_player.sample(init_anim, 0, model_name)
		applied.append("%s<-%s" % [model_name, init_anim])
	if not applied.is_empty():
		print("Init anims: %s" % ", ".join(applied))
	# Ego walks at its walk cycle's stride speed (CHARACTERS.TXT ContAnim).
	ego_walk_speed = 0.0
	if ego_model_name != "":
		var cfg = _character_config(ego_model_name)
		if str(cfg.get("walk_anim", "")) != "":
			ego_walk_speed = _walk_speed_from_anim(str(cfg.walk_anim), cfg)

# Sheep StartAnimation / StartMoveAnimation / LoopAnimation / StopAnimation.
func _on_sheep_animation(anim_name: String, mode: String, done: Callable) -> void:
	var anim_player = _get_animator()
	match mode:
		"start", "move":
			print("Animation %s (%s)" % [anim_name, mode])
			anim_player.start(anim_name, { "allow_move": mode == "move", "finish": done })
		"loop":
			anim_player.start(anim_name, { "loop": true })
		"stop":
			anim_player.stop(anim_name)
		"stop_all":
			anim_player.stop_all()
	if (mode == "loop" or mode == "stop" or mode == "stop_all") and done.is_valid():
		done.call()

# ANM [GK3] CAMERA nodes: cut (or glide) to a named scene camera.
func _on_animation_camera(camera_name: String, glide: bool, done := Callable()) -> void:
	var entry = scene_cameras_by_name.get(camera_name.to_upper(), {})
	var camera_node = get_node_or_null("Camera3D") as Camera3D
	if entry.is_empty() or camera_node == null:
		if not entry.is_empty() or camera_name != "":
			push_warning("Camera angle %s not found" % camera_name)
		if done.is_valid():
			done.call()
		return
	# Leaving the inspect view (a cut cancels it, gengine GameCamera).
	inspect_noun = ""
	if glide:
		var angle = _parse_sif_angle(entry.get("angle", ""))
		_start_camera_glide(_transform_to_preview_space(entry.get("pos", Vector3.ZERO)), PI - angle.x, -angle.y, done)
	else:
		_glide = {}
		_apply_room_camera_view(camera_node, entry)
		if done.is_valid():
			done.call()

# Sheep CutToCameraAngle / GlideToCameraAngle (gengine Scene::SetCameraPosition / GlideToCameraPosition).
func _on_sheep_camera_angle(kind: String, camera_name: String, done: Callable) -> void:
	_on_animation_camera(camera_name, kind == "glide", done)

# gengine SetCameraPositionForConversation: a conversation's initial/final
# dialogue camera when it starts/ends.
func _conversation_camera(conversation: String, initial: bool) -> void:
	for entry in scene_cameras_by_name.values():
		if str(entry.get("dialogue", "")).nocasecmp_to(conversation) == 0 and bool(entry.get("initial" if initial else "final", false)):
			_on_animation_camera(str(entry.name), false)
			return

# Anim approach: where ego must stand for `anim_name` to start seamlessly
# (gengine GKActor::WalkToAnimationStart), or {} if unknown.
func _anim_start_pose(anim_name: String) -> Dictionary:
	return _anim_start_pose_for(ego_model_name, anim_name)

func _anim_start_pose_for(model_name: String, anim_name: String) -> Dictionary:
	if model_name == "":
		return {}
	var anim_player = _get_animator()
	var anim = anim_player.load_animation(anim_name)
	if anim == null:
		return {}
	for node in anim.vertex_nodes:
		var act = anim_player.load_vertex_animation(node.act)
		if act == null or GK3Animator.model_key(act.model_name) != GK3Animator.model_key(model_name):
			continue
		var model = anim_player._model(model_name)
		if model == null:
			return {}
		return model.animation_start_pose(act, node)
	return {}

func _create_scene_lights(result_data: Dictionary, lights: Array, preview_scale: float, preview_position: Vector3, bounds_center: Vector3, mirror_x: bool = false) -> void:
	var mul_textures = _get_cached_mul_textures(result_data)
	var range_multiplier = 1.05 if current_scene_is_interior else 0.65
	var energy_scale = 3.0 if current_scene_is_interior else 2.0
	var energy_bias = 1.0 if current_scene_is_interior else 0.6
	var min_energy = 0.65 if current_scene_is_interior else 0.3
	var max_energy = 4.5 if current_scene_is_interior else 3.0
	for light_data in lights.slice(0, MAX_SCENE_LIGHTS):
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
	# The scene's lightmaps are <scene asset>.MUL, e.g. R25_A.MUL (not just any .MUL).
	if current_lightmap_asset_name == "":
		return []
	var mul_asset_name = current_lightmap_asset_name
	if mul_asset_name == cached_mul_asset_name:
		return cached_mul_textures

	# Per-surface colors belong to the previous scene's lightmaps.
	cached_surface_light_colors.clear()
	cached_mul_textures = []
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


# ---- Scene logic (Sheep) ----

func _ensure_scene_logic(result_data: Dictionary) -> void:
	if scene_logic != null or result_data.is_empty() or current_data_dir == "":
		return
	scene_logic = GK3SceneLogic.new()
	scene_logic.name = "SceneLogic"
	add_child(scene_logic)
	scene_logic.setup(asset_loader, result_data, current_data_dir)
	asset_loader.sif_condition_evaluator = scene_logic.evaluate_condition
	scene_logic.api.location_change_requested.connect(_on_sheep_location_change)
	scene_logic.api.timeblock_change_requested.connect(_on_sheep_timeblock_change)
	scene_logic.api.actor_position_requested.connect(_on_sheep_actor_position)
	scene_logic.api.model_visibility_requested.connect(_on_sheep_model_visibility)
	scene_logic.api.hit_test_enable_requested.connect(func(model: String, enabled: bool) -> void:
		if scene_objects != null:
			scene_objects.set_hit_test_enabled(model, enabled))
	scene_logic.api.scene_model_query = _query_scene_model
	scene_logic.api.inspect_requested.connect(_inspect_object)
	scene_logic.api.uninspect_requested.connect(_uninspect)
	scene_logic.api.animation_requested.connect(_on_sheep_animation)
	scene_logic.actions.topic_bar_requested.connect(_show_topic_bar)
	scene_logic.api.walker_boundary_requested.connect(_on_sheep_walker_boundary)
	scene_logic.api.fidget_requested.connect(_on_sheep_fidget)
	scene_logic.api.dialogue_requested.connect(_on_sheep_dialogue)
	scene_logic.api.sound_requested.connect(_on_sheep_sound)
	scene_logic.api.walk_requested.connect(_on_sheep_walk)
	scene_logic.api.walk_anims_requested.connect(_on_sheep_walk_anims)
	scene_logic.api.conversation_changed.connect(_on_conversation_changed)
	scene_logic.api.camera_angle_requested.connect(_on_sheep_camera_angle)
	scene_logic.actions.action_finished.connect(func(_action: Dictionary) -> void: call_deferred("_resume_idle_fidgets"))

# Sheep SetLocation("HAL") / SetTime("102P"): change scene once the calling
# script yields control (deferred), then release its wait.
func _on_sheep_location_change(location: String, done: Callable) -> void:
	call_deferred("_change_scene", location.to_upper(), start_timeblock, done)

func _on_sheep_timeblock_change(timeblock: String, done: Callable) -> void:
	# Deferred: the calling script yields first (gengine waits on the whole
	# end-of-timeblock flow).
	call_deferred("_run_timeblock_change", timeblock.to_upper(), done)

func _change_scene(location: String, timeblock: String, done: Callable) -> void:
	print("Scene change requested by Sheep: %s / %s" % [location, timeblock])
	# Scene-layer threads end with the scene (gengine stops the layer's Sheep).
	scene_logic.api.vm.stop_execution(scene_logic.api.top_layer_tag)
	start_timeblock = timeblock
	current_scene_key = location
	if scene_selector != null:
		var index = available_scenes.find(location)
		if index >= 0:
			scene_selector.select(index)
	_show_selected_scene(current_result_data, current_report_label)
	if done.is_valid():
		done.call()

# Loads the scene's NVC action sets and runs SCENE:ENTER (gengine Scene::Enter).
func _enter_scene_logic(result_data: Dictionary, report: Label, location_key: String) -> void:
	if scene_logic == null:
		return
	var general_actions = []
	var timeblock_actions = []
	var general_sif = location_key + ".SIF"
	var timeblock_sif = location_key + start_timeblock + ".SIF"
	if not asset_loader.find_asset(result_data, general_sif).is_empty():
		general_actions = asset_loader.decode_gk3_sif(asset_loader.read_asset(result_data, general_sif)).get("actions", [])
	if not asset_loader.find_asset(result_data, timeblock_sif).is_empty():
		timeblock_actions = asset_loader.decode_gk3_sif(asset_loader.read_asset(result_data, timeblock_sif)).get("actions", [])
	scene_logic.load_actions(general_actions, timeblock_actions, start_timeblock)
	var loaded_sets = scene_logic.actions.get_loaded_action_sets()
	var enter = scene_logic.enter_scene(location_key)
	var enter_text = GK3ActionManager.describe(enter) if not enter.is_empty() else "none"
	print("Scene actions: %d NVC sets (%s); SCENE:ENTER -> %s" % [loaded_sets.size(), ", ".join(loaded_sets), enter_text])
	report.text += "
Scene actions: %d NVC sets; enter: %s" % [loaded_sets.size(), enter_text]
