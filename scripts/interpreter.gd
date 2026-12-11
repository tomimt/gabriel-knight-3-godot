extends Node3D

var asset_loader
var texture_replacer
const MAX_INITIAL_SCENE_TEXTURES = 256
const MAX_SCENE_LIGHTS = 64
const SCENE_LIGHT_INSET_FACTOR = 0.55
const LIGHT_COLOR_SAMPLE_GRID = 8
const ENABLE_SCENE_LIGHT_SHADOWS = false
const GENERATED_NORMAL_STRENGTH = 1.0
const OUTDOOR_SUN_ENERGY = 1.6
const DIRECTIONAL_SHADOW_ATLAS_SIZE = 8192   # default; GameSettings.shadow_resolution
const GameSettingsScript = preload("res://scripts/game_settings.gd")   # static audio bus helpers
const SSAO_SHADER = preload("res://shaders/gk3_ssao.gdshader")
# Directional shadow biases. Godot scales normal bias by the shadow texel size
# (default 2.0); without it flat props shadow themselves in diagonal stripes.
const SHADOW_BIAS = 0.1
const SHADOW_NORMAL_BIAS = 1.5
# CharacterShadowLight / CharacterShadowMask. The BSP casts into both, and its
# self-shadowing acne differs between the two maps (different casters, so a
# different depth fit). Where only the mask had it, shallow ground (in front of
# the hotel, LHE; the DIN buffet table) showed bright bands, and the exterior
# came out ~4% too bright. 3x the normal bias removes it (LHE 0.486 = original).
const CHARACTER_SHADOW_NORMAL_BIAS = 4.5
# CharacterShadowLight's minimum angle below the horizon (degrees).
const CHARACTER_LIGHT_MIN_ELEVATION = 35.0
const OUTDOOR_AMBIENT_ENERGY = 0.7
const INDOOR_AMBIENT_ENERGY = 0.28
const DEFAULT_START_LOCATION = "R25"
const DEFAULT_START_TIMEBLOCK = "110A"
# Free camera speed in GK3 world units/s (gengine GameCamera.h kSpeed = 500,
# kFastSpeedMultiplier = 2 with Shift). Scaled to preview units per scene: each
# BSP is normalized to 6 preview units, so a fixed preview speed ran at a
# different real speed in every room.
const CAMERA_WALK_SPEED = 500.0
const CAMERA_SPRINT_MULTIPLIER = 2.0
const CAMERA_PITCH_LIMIT = 1.5
const FLIP_SCENE_GEOMETRY_X = true
const LIGHTMAPPED_SHADER = preload("res://shaders/gk3_lightmapped.gdshader")
const SKYBOX_SHADER = preload("res://shaders/gk3_skybox.gdshader")
const GK3_DEFAULT_CAMERA_FOV = 60.0   # degrees, vertical (gengine SceneCamera / Camera mFovAngleRad)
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
const MOUSE_LOOK_SENSITIVITY = 0.0035   # radians per pixel of mouse movement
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
var scene_floor_model := ""   # SIF [GENERAL] floor= (BSP object floor heights come from)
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
var _character_light_key := ""   # BSP + light node the shadow light was last placed for
var _character_light_scene := ""   # BSP the omni/directional choice was made for
var _character_light_scene_frame := 0
var _character_light_omni := false   # point light (under a ceiling) or directional
var cached_mul_textures = []
var cached_mul_asset_name = ""
var current_lightmap_asset_name = ""
var current_data_dir = ""
# Sheep runtime for SIF conditions, NVC actions and scene enter (scene_logic.gd).
var scene_logic: GK3SceneLogic = null
var action_bar: GK3ActionBar = null
var _verb_icon_cache = {}
var ui_fonts: GK3UIFonts = null   # font style/scale for UI text (GameSettings)
var _caption_speaker = ""
var _ui_theme: Theme = null      # GK3UIFonts.make_theme, given to every UI root
var camera_bounds_enabled = true   # Sheep Enable/DisableCameraBoundaries (reset per scene)
var _camera_has_bounds_model = false
var _camera_collider: CharacterBody3D = null
var _camera_block_models = {}       # CameraBoundaryBlockModel name (lower) -> GK3 world faces
var _camera_bounds_faces := PackedVector3Array()   # SIF cameraBounds models, GK3 world
var _camera_collision := GK3CameraCollision.new()   # bounds + block models (gengine mBoundsModels)
var _ambient_lights = []          # [{ pos (world), radius, color }] BSP lights for actor ambient
var _global_light_world = Vector3(0, 1000, 0)   # SIF globalLight
var _timeblock_rules: GK3TimeblockRules = null   # when a timeblock is complete (timeblock_rules.gd)
var _timeblock_change_pending = false        # Sheep SetTime seen, flow not started yet
var _driving_follow = 0                      # follow mode for the next driving map open
var _strings = {}                            # STRINGS.TXT key (lower) -> text, loaded on first use
var _movies_playing := 0                     # full-screen movies running (_play_movie)
var _held_movie_layer: CanvasLayer = null    # last frame of a PlayFullScreenMovieX(name, 0) movie
var _movie_paused_audio: Array = []          # scene sounds the movie layer paused (resumed on close)
var _action_skipping := false                # Esc action skip fast-forward running (_skip_current_action)
var mouse_look = false
var _ego_skip_walk_start = false   # set by an off-screen skip: next walk has no start anim   # M / middle click: the mouse turns the camera instead of interacting
var _cursor_cache = {}            # .CUR name -> { texture, hotspot } or null
var _current_cursor = ""          # .CUR name shown now
var _cursor_hover := GK3CursorHover.new()
var _wait_cursor := GK3CursorHover.WaitStack.new()
var _hover_mouse := Vector2(-1, -1)
var _hover_timer := 0.0
var _topic_choice_callback = Callable()   # a screen picks from a topic bar (fingerprint glasses)
var _binocs = {}                  # binocular view state while it is up (see show_binocs)
var _binocs_use_case_cache = {}   # parsed BINOCS.TXT
var _scene_override = {}   # the scene's own BSP while SetScene/binoculars show another
var _inventory_texture_cache = {}   # "<kind>:<ITEM>" -> Texture2D (inventory screens)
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
var _timeblock_flow_id = 0       # bumped by load_game to cancel an in-flight timeblock flow
var forced_camera_cuts = false   # Sheep SetForcedCameraCuts (cinematic cuts are always on here)
var show_start_timeblock_card = false   # new game: timeblock card before the first scene (main.gd)
var _blink_timers = {}           # actor noun -> seconds until the next blink
var _eye_grids = {}              # eye bitmap -> GK3FaceEyes subpixel grid
var _eye_rng = RandomNumberGenerator.new()
var _head_turns = {}             # noun -> head turn state ({} = actor has none)
var _looks = {}                  # noun -> running Lookit (eyes / head)
var _body_turns = {}             # NPC noun -> heading (radians) of a look body turn
var _pending_restore = {}        # save state to apply once the scene has loaded
var open_load_screen_on_start = false   # main menu "Restore"
var _moods = {}                  # actor noun -> mood "off" anim (ClearMood)
var _movie_skip = false
var _fidgets_by_model = {}       # model key -> GK3FidgetController
var _gas_cache = {}
# BSP objects + props/actors of the current scene (visibility, picking, collision).
var scene_objects: GK3SceneObjects = null
var skybox_mask := GK3SkyboxMask.new()   # skybox hit-test masks (see _pick_scene_object)
# The scene's puzzle class (SIF custom=; GK3CustomScene) and its kind.
var custom_scene: GK3CustomScene = null
var soundtracks: GK3SoundtrackPlayer = null
var _soundtrack_cache = {}       # upper name -> parsed .STK
var _scene_soundtracks = []      # the scene's SIF [AMBIENT] soundtracks
var current_custom_kind := ""
var scene_triggers: Array = []   # SIF [TRIGGERS]: { noun, rect } on the X/Z plane
var _laser_heads: Variant = null   # GK3.exe CS2 head table, read once
var _chess_board: Variant = null   # GK3.exe TE1 board table, read once
var _bridge_squares: Variant = null   # GK3.exe TE5 square positions, read once
var _pendulum_config: Variant = null  # TE3 PENDULUM.TXT, read once
var _entity_nodes := {}               # lower model name -> SceneEntities node (custom scenes)
var _billboards: Array = []   # [node, pivot (model space), anchor (parent space), normal (model space), materials]; see _update_billboards
var _dirty_model_geometry := {}       # models moved without updating their picking geometry
var _actors_without_floor_snap := {}  # UPPER noun -> true: walks keep the actor's height (TE6 Asmodeus)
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
	RenderingServer.frame_pre_draw.connect(_update_billboards)
	# Real-time shadows (sun on actors/props, modern character shadows): the
	# directional shadow atlas size is the Options shadow resolution.
	_apply_shadow_resolution()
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
	if game_hud != null and game_hud.has_signal("inventory_pressed"):
		game_hud.item_icon_loader = func(item: String) -> Texture2D: return _inventory_item_texture(item, "icon")
		game_hud.inventory_pressed.connect(func() -> void:
			if is_inventory_showing():
				hide_inventory()
			elif _can_open_inventory():
				show_inventory())
		# gengine OptionBar "currInv": close-up of the active item, or close it.
		game_hud.active_item_pressed.connect(func() -> void:
			if is_inventory_inspect_showing():
				inventory_uninspect()
			elif scene_logic != null and scene_logic.is_ready():
				inventory_inspect(""))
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

	# GK3Paths: <exe dir>/Data for the standalone build, the dev config in the editor.
	var paths = GK3Paths.resolve()
	var data_dir = str(paths.data_dir)
	var result_data: Dictionary = {}
	print("Game paths: %s" % paths)
	if data_dir == "":
		push_error("Gabriel Knight 3 data not found. Place the executable in the game folder (next to GK3.exe and Data).")
		report.text = "Gabriel Knight 3 data not found.\nPlace this program in the Gabriel Knight 3 folder (next to GK3.exe and Data)."
		return
	asset_loader.set_ffmpeg_path(str(paths.ffmpeg))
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
	await _show_first_scene(result_data, report)

# gengine GEngine::StartGame: a new game shows the timeblock card (continuing by
# itself after 5 s) before loading the first scene.
func _show_first_scene(result_data: Dictionary, report: Label) -> void:
	if open_load_screen_on_start and not GK3SaveManager.list_saves().is_empty():
		# Main menu Restore: pick a save (load_game does the rest); cancel starts
		# the default scene. Scene logic must exist to restore into.
		_ensure_scene_logic(result_data)
		var screen = _get_save_load_screen()
		var choice = [""]
		var on_close = func() -> void: choice[0] = "cancel"
		var on_load = func(_path: String) -> void: choice[0] = "load"
		screen.closed.connect(on_close, CONNECT_ONE_SHOT)
		screen.load_requested.connect(on_load, CONNECT_ONE_SHOT)
		screen.open(GK3SaveLoadScreen.MODE_LOAD)
		while choice[0] == "":
			await get_tree().process_frame
		if screen.closed.is_connected(on_close):
			screen.closed.disconnect(on_close)
		if screen.load_requested.is_connected(on_load):
			screen.load_requested.disconnect(on_load)
		if choice[0] == "load":
			return
	if show_start_timeblock_card:
		var screen = _get_timeblock_screen()
		screen.show_timeblock(start_timeblock, false, 5.0)
		await screen.continued
	_show_selected_scene(result_data, report)

func _reset_scene_runtime_caches() -> void:
	cached_mul_textures = []
	cached_mul_asset_name = ""
	cached_surface_light_colors.clear()
	unresolved_position_labels.clear()
	scene_floor_faces = PackedVector3Array()
	scene_floor_model = ""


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
	if GK3DebugConsole.is_toggle_event(event):
		toggle_debug_console()
		get_viewport().set_input_as_handled()
		return
	var console = get_node_or_null("DebugConsoleLayer/DebugConsole") as GK3DebugConsole
	if console != null and console.is_open() and event is InputEventKey:
		return   # typing goes to the console's edit box
	if _movies_playing > 0:
		# The movie layer takes all input (gengine VideoPlayer locks the mouse; Esc
		# stops the movie, GameCamera gives it priority over action skipping). A
		# click skips too, as on the timeblock movies.
		if (event is InputEventMouseButton and event.pressed) or (event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_ESCAPE):
			_movie_skip = true
		get_viewport().set_input_as_handled()
		return
	# Right click opens the option bar over the scene and most screens
	# (gengine GameCamera / OptionBar::CanShow). While it shows, it handles its
	# own input (any key or click outside closes it).
	if event is InputEventMouseButton and event.pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_RIGHT 			and not _option_bar_visible() and _can_show_option_bar():
		open_option_bar()
		get_viewport().set_input_as_handled()
		return
	if mouse_look and event is InputEventMouseMotion:
		_mouse_look_rotate((event as InputEventMouseMotion).relative)
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo:
		if action_bar != null and action_bar.is_showing():
			# Any key dismisses the action bar (gengine ActionBar::OnUpdate / GameCamera ESC).
			action_bar.dismiss()
			get_viewport().set_input_as_handled()
			return
		var keycode = event.keycode
		var physical_keycode = event.physical_keycode
		if is_hint_panel_showing():
			# The hint window is modal: Esc closes it, other keys do nothing.
			if keycode == KEY_ESCAPE or physical_keycode == KEY_ESCAPE:
				_get_hint_panel().close_panel()
			get_viewport().set_input_as_handled()
			return
		if is_driving_screen_showing() and physical_keycode in [KEY_M, KEY_TAB, KEY_I]:
			return
		if keycode == KEY_ESCAPE or physical_keycode == KEY_ESCAPE:
			if mouse_look:
				set_mouse_look(false)
				get_viewport().set_input_as_handled()
				return
			# gengine GameCamera ESC: the option bar first, else skip.
			if _option_bar_visible():
				_close_option_bar()
			elif not _ui_screen_showing():
				_on_escape_skip()
			return
		if physical_keycode == KEY_M:
			set_mouse_look(not mouse_look)
		if keycode == KEY_TAB or physical_keycode == KEY_TAB:
			_cycle_sif_camera()
		if physical_keycode == KEY_P:
			_set_debug_overlay_visible(not debug_overlay_visible)
		if physical_keycode == KEY_I:
			if is_inventory_showing() and not is_inventory_inspect_showing():
				if _can_exit_inventory_screens():
					hide_inventory()
			elif _can_open_inventory():
				show_inventory()
		if physical_keycode == KEY_F1 and not is_help_showing() and _can_show_option_bar():
			show_help_screen()
		if physical_keycode == KEY_F5:
			quick_save()
		if physical_keycode == KEY_F6:
			quick_load()
		return

func _unhandled_input(event: InputEvent) -> void:
	if changing_timeblock:
		if (event is InputEventMouseButton and event.pressed) or (event is InputEventKey and event.pressed and event.physical_keycode == KEY_ESCAPE):
			_movie_skip = true
		return
	if event is InputEventMouseButton and event.pressed:
		if _option_bar_visible():
			return
		var ui_control = get_node_or_null("SceneSelectorUI/SceneSelector") as Control
		if ui_control != null and ui_control.is_visible_in_tree() and ui_control.get_global_rect().has_point(get_viewport().get_mouse_position()):
			return
		if event.button_index == MOUSE_BUTTON_MIDDLE:
			set_mouse_look(not mouse_look)
		elif event.button_index == MOUSE_BUTTON_LEFT:
			# In mouse-look mode the mouse only turns the camera.
			if not mouse_look:
				_handle_scene_left_click()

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
	var result = _click_solid_hit(ray_origin, ray_end - ray_origin)
	# No scene interaction while an action plays (gengine GameCamera::CanInteract).
	if scene_logic != null and scene_logic.is_ready() and scene_logic.actions.is_action_playing():
		if game_hud != null:
			game_hud.show_interaction_prompt("Busy: %s" % GK3ActionManager.describe(scene_logic.actions.current_action))
		return
	# Models a custom scene moved this frame get their picking geometry now.
	_refresh_dirty_model_geometry()
	# Objects first (GK3: click an object -> verb bar, click the floor -> walk).
	var picked = _pick_scene_object(ray_origin, ray_end - ray_origin, result)
	# GK3.exe: the scene's custom class sees the click first (vtable +0x110).
	if custom_scene != null:
		var clicked_name = str(picked.name) if not picked.is_empty() else _scene_object_name_under_ray(ray_origin, ray_end - ray_origin)
		if custom_scene.on_click(clicked_name):
			return
	if not picked.is_empty():
		print("Picked %s (noun %s, verb %s)" % [picked.name, picked.noun, picked.verb])
		_interact_with_object(str(picked.noun), str(picked.verb), str(picked.name))
		return
	var floor_target: Variant = _floor_click_target(ray_origin, ray_end - ray_origin, result)
	if floor_target == null:
		return
	print("[MovementDebug] Click-to-move target=%s" % _format_vec3(floor_target))
	# A plain walk replaces any pending approach (its action no longer runs).
	# gengine Scene::Interact: walk to the nearest walkable spot on the boundary.
	if get_node_or_null("BSPPreview") != null:
		var world_target: Vector3 = floor_target
		if walker_boundary != null:
			world_target = walker_boundary.find_nearest_walkable_position(world_target)
		_walk_ego(world_target)
	else:
		player_body.collide = true
		player_body.walk_to(floor_target)

# First solid thing a click/hover ray (preview space, `ray` is the full segment)
# meets: { position } in preview space, or {}. The BSP part only counts front
# faces (gengine BSP::RaycastPolygon; GK3.exe's scene raycast FUN_0052a0e2 →
# FUN_00548320 is the same BSP ray), because the physics shape is double-sided
# for walking: TE6's fight cameras sit behind te6_walls, whose unrendered back
# faces swallowed every click, so Gabriel only said "I don't have time for that
# now!" instead of retreating (GK3HolyScene.on_click). Other colliders on layer
# 1 still come from physics.
func _click_solid_hit(ray_origin: Vector3, ray: Vector3) -> Dictionary:
	var space_state = get_world_3d().direct_space_state
	if space_state == null:
		return {}
	var query = PhysicsRayQueryParameters3D.create(ray_origin, ray_origin + ray)
	query.collision_mask = 1
	var exclude: Array[RID] = []
	if player_body != null and is_instance_valid(player_body):
		exclude.append(player_body.get_rid())
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	var collision = get_node_or_null("BSPPreview/BSPCollision") as CollisionObject3D
	if bsp_node == null or collision == null or scene_objects == null:
		query.exclude = exclude
		return space_state.intersect_ray(query)
	exclude.append(collision.get_rid())
	query.exclude = exclude
	var hit: Dictionary = space_state.intersect_ray(query)
	var best_t := INF
	if not hit.is_empty():
		best_t = ((hit.position as Vector3) - ray_origin).dot(ray) / ray.length_squared()
	var to_world: Transform3D = bsp_node.global_transform.affine_inverse()
	var bsp_t: float = scene_objects.solid_hit_t(to_world * ray_origin, to_world.basis * ray, minf(best_t, 1.0))
	if bsp_t < best_t:
		return { "position": ray_origin + ray * bsp_t }
	return hit

# Where a click that picked nothing walks to (GK3 world space), or null for no
# walk. gengine Scene::Interact walks only when the nearest BSP hit
# (BSP::RaycastNearest with forWalk) belongs to the SIF floor model; the floor
# model's surfaces are hit even when it is hidden (BSP::SetFloorObjectName flags
# them walkHitTest). Any other surface swallows the click: TE3's floor model
# te3_floor02 is only the altar top, so clicking the pit floor or a wall walked
# Gabriel off the entry ledge into the air, and clicking the stone door
# (te3_stonedoor, no noun) walked him through it. Without a floor model, any
# solid surface walks, as before.
func _floor_click_target(ray_origin: Vector3, ray: Vector3, solid_hit: Dictionary) -> Variant:
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if bsp_node == null:
		return null if solid_hit.is_empty() else solid_hit.position
	var to_world: Transform3D = bsp_node.global_transform.affine_inverse()
	if not _has_floor_model():
		return null if solid_hit.is_empty() else to_world * solid_hit.position
	var origin: Vector3 = to_world * ray_origin
	var direction: Vector3 = to_world.basis * ray
	var solid_t := INF
	if not solid_hit.is_empty():
		solid_t = (solid_hit.position - ray_origin).dot(ray) / ray.length_squared()
	var best_t := INF
	var faces := scene_floor_faces
	for i in range(0, faces.size() - 2, 3):
		if not GK3SceneObjects.faces_ray(faces[i], faces[i + 1], faces[i + 2], direction):
			continue
		var hit: Variant = Geometry3D.ray_intersects_triangle(origin, direction, faces[i], faces[i + 1], faces[i + 2])
		if hit != null:
			var t: float = ((hit as Vector3) - origin).dot(direction) / direction.length_squared()
			if t > 0.0 and t < best_t:
				best_t = t
	# Same tolerance as _pick_scene_object: the visible floor is also the solid hit.
	if best_t == INF or best_t > solid_t + 0.01:
		return null
	return origin + direction * best_t

func _has_floor_model() -> bool:
	if scene_floor_model == "" or scene_objects == null:
		return false
	var id = int(scene_objects._index_by_name.get(scene_floor_model.to_lower(), -1))
	return id >= 0 and scene_objects._triangles.has(id)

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
	var picked = scene_objects.pick(to_world * ray_origin, to_world.basis * ray, max_t)
	# gengine Scene::Raycast: only a ray that hits nothing else reaches the
	# skybox, whose mask pixel names a SIF "skybox_<index>" hit test.
	if picked.is_empty() and solid_hit.is_empty() and scene_objects.has_sky_hit_tests() and not skybox_mask.is_empty() 			and _scene_object_name_under_ray(ray_origin, ray) == "":
		picked = scene_objects.pick_sky(skybox_mask.palette_index(ray))
	# The ego is clickable too: gengine's GameCamera raycast (Scene::Raycast with
	# no ignore list) includes every actor, so an inventory item can be used on
	# Gabriel/Grace (LER307A.NVC GRACE/COORDINATE_FIXING_DEVICE: the GPS).
	var ego_hit := _pick_ego(ray_origin, ray, float(picked.get("t", max_t)))
	return ego_hit if not ego_hit.is_empty() else picked

# The ego's mesh under a preview-space ray, nearer than max_t (the same ray
# parameter scene_objects.pick uses: the BSP transform is affine, so t carries
# over). {} if it isn't hit.
func _pick_ego(ray_origin: Vector3, ray: Vector3, max_t: float) -> Dictionary:
	if player_body == null or not is_instance_valid(player_body) or not player_body.is_visible_in_tree() or ego_noun == "":
		return {}
	var body_mesh := player_body.get_node_or_null("Body") as MeshInstance3D
	if body_mesh == null or body_mesh.mesh == null:
		return {}
	var xform := body_mesh.global_transform
	if (xform * body_mesh.get_aabb()).intersects_ray(ray_origin, ray) == null:
		return {}
	var faces := body_mesh.mesh.get_faces()
	var best_t := max_t
	for i in range(0, faces.size(), 3):
		var hit: Variant = Geometry3D.ray_intersects_triangle(ray_origin, ray, xform * faces[i], xform * faces[i + 1], xform * faces[i + 2])
		if hit != null:
			var t: float = ((hit as Vector3) - ray_origin).dot(ray) / ray.length_squared()
			if t > 0.0 and t < best_t:
				best_t = t
	if best_t >= max_t:
		return {}
	return { "name": ego_model_name, "noun": ego_noun, "verb": "", "t": best_t }

# Name of the visible BSP object under a preview-space ray ("" if none).
func _scene_object_name_under_ray(ray_origin: Vector3, ray: Vector3) -> String:
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if scene_objects == null or bsp_node == null:
		return ""
	var to_world = bsp_node.global_transform.affine_inverse()
	# TE5's stepping squares are noun-less props (GK3BridgeScene.on_click).
	var include_props = custom_scene != null and (custom_scene is GK3BridgeScene or custom_scene is GK3CircleScene)
	return scene_objects.pick_any(to_world * ray_origin, to_world.basis * ray, INF, include_props)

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

# ---- Camera bounds (gengine GameCamera::ResolveCollisions, SIF cameraBounds) ----
# The player-moved camera (WASD/Space/Ctrl) is a 16-unit sphere swept against
# the scene's cameraBounds models, sliding along what it hits (two passes,
# like gengine), and it keeps its height above the floor as it moves. Scenes
# without a bounds model use the room geometry (BSP collision) instead.
# Scripted cameras (SIF cameras, cuts, glides, inspect) aren't constrained.
# Sheep: Enable/DisableCameraBoundaries (until the next scene),
# CameraBoundaryBlock/UnblockModel (a scene model becomes a camera obstacle).

const CAMERA_COLLIDER_RADIUS = 16.0   # world units (gengine kCameraColliderRadius)
const CAMERA_NEAR_WORLD = 8.0         # world units, near clip plane (gengine Camera.h mNearClipPlane)
const CAMERA_BOUNDS_LAYER = 8         # physics layer bit for bounds/block bodies

func _load_camera_bounds(general_info: Dictionary, timeblock_info: Dictionary) -> void:
	camera_bounds_enabled = true
	# Each gengine Scene creates its own GameCamera (Scene.cpp, mCamera = new
	# GameCamera()), so SetForcedCameraCuts lasts only until the location changes.
	# DU1_ALL PlaceEgo turns it on and never off: leaving the dumbwaiter for R27
	# kept the player camera locked.
	forced_camera_cuts = false
	_camera_block_models.clear()
	_camera_bounds_faces = PackedVector3Array()
	_rebuild_camera_collision()
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if bsp_node == null:
		return
	for child in bsp_node.get_children():
		if child.name == "CameraBounds" or str(child.name).begins_with("CameraBlock_"):
			child.free()
	var names: Array = general_info.get("camera_bounds", []) + timeblock_info.get("camera_bounds", [])
	var faces = PackedVector3Array()
	for model_name in names:
		var asset = str(model_name) if str(model_name).get_extension() != "" else str(model_name) + ".MOD"
		if asset_loader.find_asset(current_result_data, asset).is_empty():
			push_warning("Camera bounds model %s not found" % asset)
			continue
		var model = asset_loader.decode_gk3_model(asset_loader.read_asset(current_result_data, asset))
		for mesh_block in model.get("meshes", []):
			for sub in mesh_block.get("submeshes", []):
				var vertices: PackedVector3Array = sub.vertices
				var indices: PackedInt32Array = sub.indices
				for i in indices.size():
					faces.append(vertices[indices[i]])
	_camera_has_bounds_model = not faces.is_empty()
	_camera_bounds_faces = faces
	_rebuild_camera_collision()
	if _camera_has_bounds_model:
		bsp_node.add_child(_make_camera_blocker("CameraBounds", faces))
		print("Camera bounds: %s (%d triangles)" % [", ".join(names), faces.size() / 3])
	_ensure_camera_collider()

func _make_camera_blocker(node_name: String, faces: PackedVector3Array) -> StaticBody3D:
	var body = StaticBody3D.new()
	body.name = node_name
	body.collision_layer = CAMERA_BOUNDS_LAYER
	body.collision_mask = 0
	var shape = ConcavePolygonShape3D.new()
	shape.backface_collision = true
	shape.set_faces(faces)
	var collider = CollisionShape3D.new()
	collider.shape = shape
	body.add_child(collider)
	return body

func _ensure_camera_collider() -> void:
	if _camera_collider == null or not is_instance_valid(_camera_collider):
		_camera_collider = CharacterBody3D.new()
		_camera_collider.name = "CameraCollider"
		_camera_collider.collision_layer = 0
		var shape = CollisionShape3D.new()
		shape.shape = SphereShape3D.new()
		_camera_collider.add_child(shape)
		add_child(_camera_collider)
	var sphere = (_camera_collider.get_child(0) as CollisionShape3D).shape as SphereShape3D
	sphere.radius = CAMERA_COLLIDER_RADIUS * _get_bsp_preview_scale()
	_camera_collider.safe_margin = sphere.radius * 0.05
	# Bounds models when the scene has them, else the room itself; block models always.
	_camera_collider.collision_mask = CAMERA_BOUNDS_LAYER | (0 if _camera_has_bounds_model else 1)

# Floor height (preview space) below a preview-space point, or null.
func _camera_floor_y(preview_pos: Vector3) -> Variant:
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if bsp_node == null:
		return null
	var world = bsp_node.transform.affine_inverse() * preview_pos
	var floor_y = _raycast_floor_height(world.x, world.z, world.y)
	if floor_y == null:
		return null
	return (bsp_node.transform * Vector3(world.x, float(floor_y), world.z)).y

# Moves the player camera by `motion` (preview space), honoring the bounds.
func _move_camera(camera: Camera3D, motion: Vector3) -> void:
	var start = camera.position
	# Options debug setting: fly freely (no bounds, no floor following).
	var settings = _settings()
	if settings != null and bool(settings.debug_free_camera):
		camera.position = start + motion
		return
	# Keep the height above the floor when moving over steps/slopes (gengine mHeight).
	var flat = Vector3(motion.x, 0.0, motion.z)
	if flat.length_squared() > 0.0:
		var floor_now = _camera_floor_y(start)
		var floor_next = _camera_floor_y(start + flat)
		if floor_now != null and floor_next != null:
			motion.y += float(floor_next) - float(floor_now)
	if not camera_bounds_enabled or _camera_collider == null or not is_instance_valid(_camera_collider):
		camera.position = start + motion
		return
	# With bounds models: gengine's one-sided swept-sphere collision in GK3
	# world space (GK3CameraCollision, GameCamera::ResolveCollisions).
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if not _camera_collision.is_empty() and bsp_node != null:
		var to_world: Transform3D = bsp_node.transform.affine_inverse()
		var world_start: Vector3 = to_world * start
		var world_end: Vector3 = to_world * (start + motion)
		camera.position = bsp_node.transform * _camera_collision.resolve(world_start, world_end - world_start)
		return
	# No bounds model (gengine: no collision): the room itself stops the camera here.
	_camera_collider.position = start
	# The camera passes through characters (only the room/bounds stop it).
	if player_body != null and is_instance_valid(player_body):
		_camera_collider.add_collision_exception_with(player_body)
	var remaining = motion
	for _pass in 2:
		var hit = _camera_collider.move_and_collide(remaining)
		if hit == null:
			break
		remaining = hit.get_remainder().slide(hit.get_normal())
		if remaining.length_squared() < 1e-12:
			break
	camera.position = _camera_collider.position

# World-space faces of a scene model: a BSP object, or a prop/actor mesh.
func _scene_model_world_faces(model_name: String) -> PackedVector3Array:
	if scene_objects != null:
		var id = int(scene_objects._index_by_name.get(model_name.to_lower(), -1))
		if id >= 0 and scene_objects._triangles.has(id):
			return scene_objects._triangles[id]
	var mesh_instance = _model_mesh_instance(model_name)
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if mesh_instance == null or mesh_instance.mesh == null or bsp_node == null:
		return PackedVector3Array()
	var to_world = bsp_node.global_transform.affine_inverse() * mesh_instance.global_transform
	var faces = mesh_instance.mesh.get_faces()
	for i in faces.size():
		faces[i] = to_world * faces[i]
	return faces

func _set_camera_block_model(model_name: String, blocked: bool) -> void:
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if bsp_node == null:
		return
	var node_name = "CameraBlock_" + model_name.to_lower()
	var existing = bsp_node.get_node_or_null(node_name)
	if existing != null:
		existing.free()
	_camera_block_models.erase(model_name.to_lower())
	if blocked:
		var faces = _scene_model_world_faces(model_name)
		if faces.is_empty():
			return
		bsp_node.add_child(_make_camera_blocker(node_name, faces))
		_camera_block_models[model_name.to_lower()] = faces
	_rebuild_camera_collision()
	_ensure_camera_collider()

# gengine GameCamera::AddBounds: the SIF bounds models and the Sheep block
# models are all bounds models.
func _rebuild_camera_collision() -> void:
	var faces := _camera_bounds_faces.duplicate()
	for key in _camera_block_models:
		faces.append_array(_camera_block_models[key])
	_camera_collision.set_faces(faces)

# gengine GameCamera::SceneUpdateMovement: no player camera movement (WASD,
# arrows, mouse look) while an action/cutscene plays or in forced cinematic
# mode (Sheep SetForcedCameraCuts), so the shots the scripts cut/glide to stay
# as authored; with cinematics off (option bar) actions don't lock it. The
# debug free-camera option doesn't override this.
func is_camera_locked() -> bool:
	if forced_camera_cuts or changing_timeblock:
		return true
	# With cinematics off, the player may move the camera during actions.
	return cinematics_enabled() and scene_logic != null and scene_logic.is_ready() and scene_logic.actions.is_action_playing()

# ---- Actor lighting (gengine Scene::ApplyAmbientLightColorToActors, Uber.glsl) ----
# Actors aren't lit by Godot lights: the GL Compatibility renderer picks at
# most 8 lights per object, and as an actor walked past clusters of BSP lights
# the chosen set kept changing, so the model flickered. Instead, like gengine:
#   ambient = sum of BSP lights whose sphere contains the floor point, each
#             fading linearly to black at its radius (BSP::CalculateAmbientLightColor)
#   direct  = 0.6 grey * max(0, N.L) toward the SIF globalLight position
# baked per vertex by GK3ModelRig into an unshaded, vertex-colored material.

const ACTOR_LIGHT_COLOR = Color(0.6, 0.6, 0.6)   # gengine uLightColor default

func _ambient_light_at(world_pos: Vector3) -> Color:
	var color = Color(0, 0, 0)
	for light in _ambient_lights:
		var dist_sq = world_pos.distance_squared_to(light.pos)
		var radius_sq = float(light.radius) * float(light.radius)
		if dist_sq <= radius_sq:
			var c: Color = (light.color as Color).lerp(Color.BLACK, dist_sq / radius_sq)
			color = Color(minf(color.r + c.r, 1.0), minf(color.g + c.g, 1.0), minf(color.b + c.b, 1.0))   # Color32 += saturates
	return color

# Switches an actor model to baked lighting (unshaded, vertex colors as albedo).
func _enable_actor_lighting(model: GK3AnimatedModel) -> void:
	for material in model.rig.materials:
		if material is StandardMaterial3D:
			material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			material.vertex_color_use_as_albedo = true
	model.rig.lighting = true
	model.rig.light_color = ACTOR_LIGHT_COLOR
	model.rig.dirty = true

# Animated props (a scene prop or gasprop that an ANM/GAS drives, e.g. R25
# 207A's sleeping Gabriel "glb") are lit like gengine props (GKProp::Init:
# LitTexture with uAmbientColor 126 grey, uLightPos = the SIF globalLight; no
# BSP ambient, see Scene::ApplyAmbientLightColorToActors's "TODO: props").
# Under Godot lights an animated prop flickered: R25 has 39 BSP ambient
# OmniLights within reach of the sofa, GL Compatibility draws at most 8 per
# object, and every vertex-anim frame gives the mesh a new AABB, so Godot kept
# picking a different 8. Static props keep Godot lighting.
const PROP_AMBIENT = Color(126.0 / 255.0, 126.0 / 255.0, 126.0 / 255.0)

func _wants_prop_lighting(model: GK3AnimatedModel) -> bool:
	return model.kind == GK3AnimatedModel.KIND_PROP and model.has_meta("prop_lighting")

func _update_actor_lighting() -> void:
	_aim_character_light()
	if animator == null:
		return
	for key in animator._models:
		var model = animator._models[key]
		if model == null or not (model.kind == GK3AnimatedModel.KIND_ACTOR or _wants_prop_lighting(model)) or not model.rig.lighting or model.has_meta("fixed_lighting"):
			continue
		var ambient := PROP_AMBIENT
		if model.kind == GK3AnimatedModel.KIND_ACTOR:
			var floor_local = model.rig.floor_point(model.config) if not model.config.is_empty() else null
			var floor_world: Vector3 = model.model_world * (floor_local as Vector3) if floor_local != null else model.model_world.origin
			ambient = _ambient_light_at(floor_world)
		var light_local = model.model_world.affine_inverse() * _global_light_world
		if not ambient.is_equal_approx(model.rig.ambient) or light_local.distance_to(model.rig.light_local) > 1.0:
			model.rig.ambient = ambient
			model.rig.light_local = light_local
			model.rig.dirty = true
			if model.apply_mesh.is_valid():
				model.apply_mesh.call(model.rig.build_mesh())

# ---- Experimental modern lighting / shadows (Options; GameSettings [graphics]) ----
# Visual layers: BSP = 4 (bit 3), characters = 2 (bit 2), props = 8 (bit 4),
# the rest = 1.
#  - modern lighting: actor materials are per-pixel lit by the scene's Godot
#    lights (+ the key light below) instead of the baked original lighting.
#  - modern shadows: a directional "CharacterShadowLight" aimed from the SIF
#    globalLight casts the characters' shadows. The BSP switches to
#    gk3_lightmapped_shadowed (lit, but only that light's shadow darkens it),
#    and scene point lights and the sun stay off the BSP layer.

const LAYER_DEFAULT = 1
const LAYER_ACTORS = 2
const LAYER_BSP = 4
const LAYER_PROPS = 8   # scene models (_spawn_world_model); cast with GameSettings.prop_shadows
# CharacterShadowMask's colour: gk3_lightmapped_shadowed tells it from
# CharacterShadowLight (grey) by blue > 2 x red.
const SHADOW_MASK_LIGHT_COLOR = Color(0.0, 0.0, 1.0)
const LIGHTMAPPED_SHADOWED_SHADER = preload("res://shaders/gk3_lightmapped_shadowed.gdshader")
const WATER_SHADER = preload("res://shaders/gk3_water.gdshader")
# Experimental modern water: the shipped water textures (found by scanning every
# BSP/MOD texture name) and how they move: 0 = surface, 1 = falling.
#   FOUNTAIN.MOD (RC1/RC4/CSE/MA3/... village fountains): WATER basin, WATERFTN
#   and WATERRUNOFF the falling water; CDB.BSP creek and the PLO_STREAM* models:
#   PLOCRKWTR, swapped to PLOWATERMOVE1-5 by PLOWATERMOVE*.ANM (MTEXTURES).
const WATER_TEXTURES = {
	"WATER": 0, "PLOCRKWTR": 0,
	"PLOWATERMOVE1": 0, "PLOWATERMOVE2": 0, "PLOWATERMOVE3": 0, "PLOWATERMOVE4": 0, "PLOWATERMOVE5": 0,
	"WATERFTN": 1, "WATERRUNOFF": 1,
}

func _graphics_setting(name: String) -> bool:
	var settings = _settings()
	return settings != null and bool(settings.get(name))

# A GameSettings bool, or `fallback` without the autoload (headless tests).
func _setting_bool(name: String, fallback: bool) -> bool:
	var settings = _settings()
	if settings == null or settings.get(name) == null:
		return fallback
	return bool(settings.get(name))

func _apply_graphics_settings() -> void:
	var modern_lighting = _graphics_setting("modern_lighting")
	var shadows = _graphics_setting("modern_shadows")
	var prop_shadows = shadows and _graphics_setting("prop_shadows")
	var bsp = get_node_or_null("BSPPreview") as MeshInstance3D
	if bsp != null:
		bsp.layers = LAYER_BSP
		# The BSP casts so it occludes character shadows; its own shadows are in
		# the lightmaps and cancel out (see CharacterShadowMask below).
		bsp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		var shader = LIGHTMAPPED_SHADOWED_SHADER if shadows else LIGHTMAPPED_SHADER
		for i in bsp.get_surface_override_material_count():
			var material = bsp.get_surface_override_material(i) as ShaderMaterial
			if material != null and material.shader != shader and not material.get_meta("translucent", false):
				material.shader = shader
		# STEXTURES overlays (_on_scene_texture) stay on the unlit shader.
		for child in bsp.get_children():
			if child is MeshInstance3D and child.has_meta("stex_object"):
				child.layers = LAYER_BSP
	# Characters on their own layer; scene lights and the sun never touch the BSP.
	for mesh in _character_meshes():
		mesh.layers = LAYER_ACTORS
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for child in get_children():
		if child is Light3D:
			(child as Light3D).light_cull_mask = 0xFFFFF & ~LAYER_BSP
	if animator != null:
		for key in animator._models:
			var model = animator._models[key]
			if model != null and (model.kind == GK3AnimatedModel.KIND_ACTOR or (_wants_prop_lighting(model) and not model.has_meta("fixed_lighting"))):
				_set_actor_lighting_mode(model, modern_lighting)
	# Under a ceiling, a point light inside the room (gengine's uLightPos is a
	# point light too). A directional light acts like a sun outside the BSP: the
	# roof, the storey above and other upward-facing geometry over the room
	# shadowed the whole floor, so the mask cancelled every character shadow
	# (LBY, R25). In the open, the directional light from the globalLight.
	# (Not current_scene_is_interior: rooms with windows have a skybox. Decided
	# in _aim_character_light, once the scene's collision mesh is in place.)
	var omni: bool = _character_light_omni
	var light := _character_shadow_light("CharacterShadowLight", omni, shadows or modern_lighting)
	if light != null:
		light.visible = shadows or modern_lighting
		light.shadow_enabled = shadows
		light.light_cull_mask = LAYER_BSP | LAYER_ACTORS if shadows else LAYER_ACTORS
		# Casters: characters and the BSP, plus props with the prop shadows option
		# (Godot 4.3+ picks casters by shadow_caster_mask, all layers by default,
		# not by the cull mask). The BSP cancels out in the shader (see
		# CharacterShadowMask), so whatever else casts is what shows.
		light.shadow_caster_mask = LAYER_ACTORS | LAYER_BSP | (LAYER_PROPS if prop_shadows else 0)
		light.light_color = ACTOR_LIGHT_COLOR
		light.light_energy = 1.0 if modern_lighting else 0.0001   # shadow only with the original lighting
		light.light_specular = 0.0
		light.shadow_bias = SHADOW_BIAS
		light.shadow_normal_bias = CHARACTER_SHADOW_NORMAL_BIAS
		light.shadow_blur = 1.0
		_configure_character_light_shape(light)
	# A second, identical shadow light that only the BSP casts into (and only
	# the BSP receives; its blue colour marks it in gk3_lightmapped_shadowed).
	# The shader shows a character shadow where CharacterShadowLight is blocked
	# and this one isn't: only a character is in the way. Without it, character
	# shadows went through walls and furniture (the BSP doesn't occlude a
	# shadow it doesn't cast), and the room's own shadows can't double the
	# lightmaps' either.
	var mask := _character_shadow_light("CharacterShadowMask", omni, shadows)
	if mask != null:
		mask.visible = shadows
		mask.shadow_enabled = shadows
		mask.light_cull_mask = LAYER_BSP
		mask.shadow_caster_mask = LAYER_BSP
		mask.light_color = SHADOW_MASK_LIGHT_COLOR
		mask.light_energy = 1.0
		mask.light_specular = 0.0
		mask.shadow_bias = SHADOW_BIAS
		mask.shadow_normal_bias = CHARACTER_SHADOW_NORMAL_BIAS
		mask.shadow_blur = 1.0
		_configure_character_light_shape(mask)
	if light != null:
		_aim_character_light()
	_fit_sun_shadows()
	_apply_shadow_resolution()
	_apply_ambient_occlusion()
	_apply_modern_water()
	_apply_normal_maps()

func _apply_shadow_resolution() -> void:
	var settings = _settings()
	var size := int(settings.get("shadow_resolution")) if settings != null else DIRECTIONAL_SHADOW_ATLAS_SIZE
	if size <= 0:
		size = DIRECTIONAL_SHADOW_ATLAS_SIZE
	RenderingServer.directional_shadow_atlas_set_size(size, true)

# ---- Experimental ambient occlusion (GameSettings.ambient_occlusion) ----
# A full-screen quad on the camera with gk3_ssao.gdshader (multiply blend),
# drawn first in the transparent pass so water passes and labels stay unshaded.
const SSAO_RENDER_PRIORITY = -100
const ACTOR_STENCIL_REF = 1   # gk3_ssao.gdshader skips pixels with this stencil value

func _apply_ambient_occlusion() -> void:
	var camera = get_node_or_null("Camera3D") as Camera3D
	if camera == null:
		return
	var quad = camera.get_node_or_null("AmbientOcclusion") as MeshInstance3D
	_mark_actor_stencil(_graphics_setting("ambient_occlusion"))
	if not _graphics_setting("ambient_occlusion"):
		if quad != null:
			quad.queue_free()
		return
	if quad == null:
		quad = MeshInstance3D.new()
		quad.name = "AmbientOcclusion"
		var mesh := QuadMesh.new()
		mesh.size = Vector2(2.0, 2.0)
		quad.mesh = mesh
		quad.extra_cull_margin = 16384.0   # never frustum-culled (the vertex shader fills the screen)
		quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var material := ShaderMaterial.new()
		material.shader = SSAO_SHADER
		material.render_priority = SSAO_RENDER_PRIORITY
		quad.material_override = material
		camera.add_child(quad)
	var radius := ssao_radius()
	(quad.material_override as ShaderMaterial).set_shader_parameter("radius", radius)
	(quad.material_override as ShaderMaterial).set_shader_parameter("bias", radius * 0.05)

# SSAO rebuilds normals from depth, so the low-poly character meshes facet
# under it (each triangle occludes its neighbours). Characters write stencil
# ACTOR_STENCIL_REF and the AO pass skips those pixels: actors get no AO of
# their own but still occlude the room around them (feet on the floor).
func _mark_actor_stencil(enabled: bool) -> void:
	for mesh in _character_meshes():
		var mesh_instance := mesh as MeshInstance3D
		if mesh_instance.mesh == null:
			continue
		for i in mesh_instance.mesh.get_surface_count():
			_set_actor_stencil(mesh_instance.get_active_material(i), enabled)

static func _set_actor_stencil(material: Material, enabled: bool) -> void:
	var base := material as BaseMaterial3D
	if base == null or (base.stencil_mode == BaseMaterial3D.STENCIL_MODE_CUSTOM) == enabled:
		return
	if enabled:
		base.stencil_mode = BaseMaterial3D.STENCIL_MODE_CUSTOM
		base.stencil_flags = BaseMaterial3D.STENCIL_FLAG_WRITE
		base.stencil_compare = BaseMaterial3D.STENCIL_COMPARE_ALWAYS
		base.stencil_reference = ACTOR_STENCIL_REF
	else:
		base.stencil_mode = BaseMaterial3D.STENCIL_MODE_DISABLED

# Sample radius in preview units: half the ego's height (the scene scale differs
# per location; tuned in R25: corners and contact shadows read, low-poly
# characters don't facet), or a fraction of the scene size without one.
func ssao_radius() -> float:
	if player_body != null and is_instance_valid(player_body):
		for child in player_body.get_children():
			if child is CollisionShape3D and (child as CollisionShape3D).shape is CapsuleShape3D:
				return clampf(((child as CollisionShape3D).shape as CapsuleShape3D).height * 0.5, 0.01, 1.0)
	return clampf(scene_preview_size.length() * 0.03, 0.01, 1.0)

# The sun's shadow splits cover only the scene (a few preview units across), not
# 120 units: the whole shadow map's resolution goes to what can be seen.
func _fit_sun_shadows() -> void:
	var sun = get_node_or_null("SceneSun") as DirectionalLight3D
	if sun == null:
		return
	sun.directional_shadow_max_distance = clampf(scene_preview_size.length() * 1.25, 2.0, 120.0)
	sun.shadow_bias = SHADOW_BIAS
	sun.shadow_normal_bias = SHADOW_NORMAL_BIAS

# ---- Experimental modern water (GameSettings.modern_water) ----

static func water_mode(texture_name: String) -> int:
	var key := texture_name.get_file().get_basename().to_upper() if texture_name.get_extension() != "" else texture_name.get_file().to_upper()
	return int(WATER_TEXTURES.get(key, -1))

# BSP surfaces cull back faces (gk3_lightmapped), models draw both sides, so the
# water pass needs the BSP's culling there: same shader, cull_back.
static var _water_shader_bsp: Shader

static func water_shader_for_bsp() -> Shader:
	if _water_shader_bsp == null:
		_water_shader_bsp = Shader.new()
		_water_shader_bsp.code = WATER_SHADER.code.replace("cull_disabled", "cull_back")
	return _water_shader_bsp

# The water pass drawn over a water surface's own material (see gk3_water.gdshader).
func _water_pass_for(material: Material, mode: int) -> ShaderMaterial:
	var water := ShaderMaterial.new()
	water.shader = water_shader_for_bsp() if material is ShaderMaterial else WATER_SHADER
	water.set_meta("modern_water", true)
	water.set_shader_parameter("mode", mode)
	var sun = get_node_or_null("SceneSun") as DirectionalLight3D
	if sun != null:
		water.set_shader_parameter("sun_direction", sun.global_transform.basis.z.normalized())
	if material is ShaderMaterial:   # BSP lightmapped surface
		var bsp_material := material as ShaderMaterial
		water.set_shader_parameter("baked_lighting", true)
		water.set_shader_parameter("albedo_texture", bsp_material.get_shader_parameter("albedo_texture"))
		water.set_shader_parameter("lightmap_texture", bsp_material.get_shader_parameter("lightmap_texture"))
		water.set_shader_parameter("brightness", bsp_material.get_shader_parameter("brightness"))
		water.set_shader_parameter("object_hidden_mask", bsp_material.get_shader_parameter("object_hidden_mask"))
		# Unset parameters read back as null, not their default.
		water.set_shader_parameter("use_object_mask", bsp_material.get_shader_parameter("use_object_mask") == true)
	elif material is StandardMaterial3D:
		var model_material := material as StandardMaterial3D
		water.set_shader_parameter("albedo_texture", model_material.albedo_texture)
		var c := model_material.albedo_color
		water.set_shader_parameter("tint", Vector3(c.r, c.g, c.b))
	return water

# Adds or removes the water pass on one material (by its texture name meta).
func _refresh_water_pass(material: Material, enabled: bool) -> void:
	if material == null:
		return
	var mode := water_mode(str(material.get_meta("texture_name", "")))
	var has_pass := material.next_pass != null and material.next_pass.has_meta("modern_water")
	if enabled and mode >= 0:
		material.next_pass = _water_pass_for(material, mode)
	elif has_pass:
		material.next_pass = null

# Every scene material that can show water: BSP surfaces, STEXTURES overlays,
# props/actors (mesh overrides) and animated models.
func _apply_modern_water() -> void:
	var enabled := _graphics_setting("modern_water")
	for material in _scene_materials():
		_refresh_water_pass(material, enabled)

# Every material in the scene once: BSP, props/actors (SIFProxyRoot) and the
# animated models' rig materials.
func _scene_materials() -> Array:
	var seen := {}
	var materials: Array = []
	var bsp = get_node_or_null("BSPPreview") as MeshInstance3D
	var roots: Array = []
	if bsp != null:
		roots.append(bsp)
	var proxies = get_node_or_null("SIFProxyRoot")
	if proxies != null:
		roots.append(proxies)
	while not roots.is_empty():
		var node: Node = roots.pop_back()
		if node is MeshInstance3D:
			var mi := node as MeshInstance3D
			materials.append(mi.material_override)
			for i in mi.get_surface_override_material_count():
				materials.append(mi.get_surface_override_material(i))
			if mi.mesh != null:
				for i in mi.mesh.get_surface_count():
					materials.append(mi.mesh.surface_get_material(i))
		for child in node.get_children():
			roots.append(child)
	if animator != null:
		for key in animator._models:
			var model = animator._models[key]
			if model != null:
				materials.append_array(model.rig.materials)
	var unique: Array = []
	for material in materials:
		if material == null or seen.has(material):
			continue
		seen[material] = true
		unique.append(material)
	return unique

# Experimental generated normal maps (GameSettings.generated_normal_maps): a
# normal map derived from each model texture's brightness (asset_loader
# generate_normal_map_image). Not in the original. Only lit materials show it:
# props, and actors under modern lighting; BSP surfaces are lightmapped.
func _apply_normal_maps() -> void:
	var enabled := _graphics_setting("generated_normal_maps")
	for material in _scene_materials():
		if material is StandardMaterial3D:
			_refresh_normal_map(material as StandardMaterial3D, enabled)

func _refresh_normal_map(material: StandardMaterial3D, enabled: bool) -> void:
	if not enabled:
		material.normal_enabled = false
		return
	if material.albedo_texture == null:
		return
	if material.normal_texture == null:
		var key := str(material.get_meta("texture_name", ""))
		var image := material.albedo_texture.get_image()
		if key == "" or image == null:
			return
		# Same cache key as _create_surface_material (the resolved asset name).
		var resolved := str(_resolve_texture_asset_name(current_result_data, key))
		var normal_image: Image = asset_loader.get_cached_normal_map_image(resolved if resolved != "" else key, image, GENERATED_NORMAL_STRENGTH)
		if normal_image == null:
			return
		material.normal_texture = ImageTexture.create_from_image(normal_image)
	material.normal_enabled = true

func _character_meshes() -> Array:
	var meshes = []
	if player_body != null and is_instance_valid(player_body):
		var body = player_body.get_node_or_null("Body") as MeshInstance3D
		if body != null:
			meshes.append(body)
	for node in scene_actor_nodes.values():
		if node != null and is_instance_valid(node):
			var mesh = node.get_node_or_null("Mesh") as MeshInstance3D
			if mesh != null:
				meshes.append(mesh)
	return meshes

# Original baked lighting (unshaded + vertex colors) or modern per-pixel lighting.
func _set_actor_lighting_mode(model: GK3AnimatedModel, modern: bool) -> void:
	if modern == not model.rig.lighting and not model.rig.dirty:
		return
	if modern:
		for material in model.rig.materials:
			if material is StandardMaterial3D:
				material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
				material.vertex_color_use_as_albedo = false
		model.rig.lighting = false
		model.rig.dirty = true
		if model.apply_mesh.is_valid():
			model.apply_mesh.call(model.rig.build_mesh())
	elif not model.rig.lighting:
		_enable_actor_lighting(model)
		model.rig.ambient = Color(-1, -1, -1)   # force the next lighting update to rebuild

# CharacterShadowLight / CharacterShadowMask as an OmniLight3D (interiors) or a
# DirectionalLight3D (exteriors); swaps the node when the kind changes. Null
# when it doesn't exist and isn't wanted.
func _character_shadow_light(node_name: String, omni: bool, wanted: bool) -> Light3D:
	var light = get_node_or_null(node_name) as Light3D
	if light != null and (light is OmniLight3D) != omni:
		remove_child(light)
		light.queue_free()
		light = null
	if light == null and wanted:
		light = OmniLight3D.new() if omni else DirectionalLight3D.new()
		light.name = node_name
		add_child(light)
	return light

func _configure_character_light_shape(light: Light3D) -> void:
	var span := maxf(scene_preview_size.length(), 4.0)
	if light is OmniLight3D:
		var omni_light := light as OmniLight3D
		# Far beyond the room and no falloff: ATTENUATION stays the shadow term
		# (Godot's range window, (1 - (d/r)^4)^2, is >= 0.99 at d <= r/4).
		omni_light.omni_range = span * 4.0
		omni_light.omni_attenuation = 0.0
		omni_light.omni_shadow_mode = OmniLight3D.SHADOW_CUBE
	elif light is DirectionalLight3D:
		var sun := light as DirectionalLight3D
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
		sun.directional_shadow_max_distance = span * 1.5

# Places the key/shadow light once per scene (gengine uLightPos is a fixed
# point light). It must not follow ego: aimed at him, it swung as he walked and
# every shadow in the room moved with him.
#  - Interior (omni): from ego's floor point at the time, up to 80% of the way
#    to the ceiling, then toward the SIF globalLight (horizontally, at most
#    halfway to the nearest wall), so it hangs inside the room like a lamp.
#  - Exterior (directional): from the globalLight toward the scene centre, at
#    least CHARACTER_LIGHT_MIN_ELEVATION below the horizon.
func _aim_character_light() -> void:
	var light = get_node_or_null("CharacterShadowLight") as Light3D
	var bsp = get_node_or_null("BSPPreview") as Node3D
	if light == null or not light.visible or bsp == null:
		return
	var scene_key := str(bsp.get_instance_id())
	if scene_key != _character_light_scene:
		_character_light_scene = scene_key
		_character_light_scene_frame = Engine.get_physics_frames()
		_character_light_key = ""
	if _character_light_key == "" and Engine.get_physics_frames() < _character_light_scene_frame + 2:
		return   # the new BSP collision isn't in the physics space yet
	if _character_light_key == "":
		var omni := _under_ceiling()
		if omni != _character_light_omni:
			_character_light_omni = omni
			_apply_graphics_settings()   # swaps the light kind, then places it
			return
	var key := "%s:%d" % [scene_key, light.get_instance_id()]
	if key == _character_light_key:
		return
	var placed: Transform3D
	if light is OmniLight3D:
		if player_body == null or not is_instance_valid(player_body):
			return
		placed = Transform3D(Basis(), _interior_light_position(bsp))
	else:
		var from_preview = bsp.global_transform * _global_light_world
		var to_preview = bsp.global_transform * scene_preview_bounds_center
		var direction = (to_preview - from_preview)
		if direction.length_squared() < 0.000001:
			return
		direction = direction.normalized()
		var min_down := sin(deg_to_rad(CHARACTER_LIGHT_MIN_ELEVATION))
		if direction.y > -min_down:
			var flat := Vector3(direction.x, 0.0, direction.z)
			flat = flat.normalized() if flat.length_squared() > 0.000001 else Vector3.FORWARD
			direction = flat * sqrt(1.0 - min_down * min_down) + Vector3.DOWN * min_down
		placed = Transform3D(Basis.looking_at(direction, Vector3.UP if absf(direction.y) < 0.99 else Vector3.FORWARD), to_preview)
	_character_light_key = key
	light.global_transform = placed
	var mask = get_node_or_null("CharacterShadowMask") as Light3D
	if mask != null:
		mask.global_transform = placed

# Whether ego (or the scene centre without him) is under a ceiling.
func _under_ceiling() -> bool:
	var bsp = get_node_or_null("BSPPreview") as Node3D
	if bsp == null:
		return false
	var feet: Vector3 = bsp.global_transform * (_player_world_feet() if player_body != null and is_instance_valid(player_body) else scene_preview_bounds_center)
	# Five rays from head height, ego's spot and a body height around it: at
	# least four must hit (a sign or an arch over him outdoors isn't a ceiling;
	# RC1).
	var head := _character_head_height(bsp)
	var up := Vector3.UP * maxf(scene_preview_size.length(), 4.0)
	var hits := 0
	for offset in [Vector3.ZERO, Vector3(head, 0, 0), Vector3(-head, 0, 0), Vector3(0, 0, head), Vector3(0, 0, -head)]:
		var from: Vector3 = feet + offset + Vector3.UP * head
		if not _bsp_ray(from, from + up).is_empty():
			hits += 1
	return hits >= 4

# About a character's height in preview units (GK3 world units are ~inches;
# Gabriel's model is ~72 tall).
func _character_head_height(bsp: Node3D) -> float:
	return 72.0 * absf(bsp.global_transform.basis.get_scale().y)

# Preview-space point inside the room for the interior shadow light (see
# _aim_character_light), found with rays against the BSP collision mesh.
func _interior_light_position(bsp: Node3D) -> Vector3:
	var feet: Vector3 = bsp.global_transform * _player_world_feet()
	var span := maxf(scene_preview_size.length(), 4.0)
	# Search from head height: rugs, steps and tables near the floor aren't the
	# ceiling (LBY put the light on the floor).
	var head := feet + Vector3.UP * _character_head_height(bsp)
	var ceiling := span * 0.25   # no ceiling found: a quarter of the scene up
	var hit := _bsp_ray(head, head + Vector3.UP * span)
	if not hit.is_empty():
		ceiling = (hit["position"] as Vector3).y - feet.y
	var point := feet + Vector3.UP * (ceiling * 0.8)
	var toward = bsp.global_transform * _global_light_world - point
	toward.y = 0.0
	if toward.length_squared() > 0.000001:
		var reach: float = toward.length()
		var dir: Vector3 = toward / reach
		var wall := _bsp_ray(point, point + dir * reach)
		if not wall.is_empty():
			reach = point.distance_to(wall["position"])
		point += dir * (reach * 0.5)
	return point

# First hit on the BSP collision mesh between two preview-space points
# (other colliders are skipped); {} if none.
func _bsp_ray(from: Vector3, to: Vector3) -> Dictionary:
	var collision = get_node_or_null("BSPPreview/BSPCollision") as CollisionObject3D
	var space_state = get_world_3d().direct_space_state
	if collision == null or space_state == null:
		return {}
	var query = PhysicsRayQueryParameters3D.create(from, to)
	query.collision_mask = collision.collision_layer
	query.hit_back_faces = true
	var exclude: Array[RID] = []
	if player_body != null and is_instance_valid(player_body):
		exclude.append(player_body.get_rid())
	for _i in 16:
		query.exclude = exclude
		var hit: Dictionary = space_state.intersect_ray(query)
		if hit.is_empty() or hit.get("collider") == collision:
			return hit
		exclude.append(hit["rid"])
	return {}

# ---- Mouse look (M / middle mouse button) ----
# Two mouse modes: the default point-and-click interaction, and mouse look,
# where the captured mouse turns the camera (yaw/pitch, like the arrow keys).

func _can_mouse_look() -> bool:
	if changing_timeblock or _ui_screen_showing():
		return false
	if action_bar != null and action_bar.is_showing():
		return false
	return get_node_or_null("Camera3D") != null

func set_mouse_look(enabled: bool) -> void:
	if enabled and not _can_mouse_look():
		return
	if enabled == mouse_look:
		return
	mouse_look = enabled
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if enabled else Input.MOUSE_MODE_VISIBLE
	if game_hud != null:
		if enabled:
			game_hud.show_interaction_prompt("Mouse look (M or middle click to return)")
		else:
			game_hud.clear_interaction_prompt()

func _mouse_look_rotate(relative: Vector2) -> void:
	# Scripted camera glides and cutscenes own the camera while they run.
	if not _glide.is_empty() or is_camera_locked():
		return
	var settings = _settings()
	var sensitivity = MOUSE_LOOK_SENSITIVITY * (float(settings.mouse_look_speed) if settings != null else 1.0)
	camera_yaw -= relative.x * sensitivity
	camera_pitch = clamp(camera_pitch - relative.y * sensitivity, -CAMERA_PITCH_LIMIT, CAMERA_PITCH_LIMIT)
	_apply_camera_rotation()

# (The right-click menu is the option bar: see "Option bar" below.)

func _process(delta: float) -> void:
	if game_hud != null and game_hud.visible and is_sidney_showing():
		game_hud.visible = false
	if player_body != null and is_instance_valid(player_body):
		_ground_player_body()
		_update_ego_walk_animation()
	_update_fidgets(delta)
	_update_npc_walks(delta)
	_update_actor_lighting()
	# Something else took over the mouse (menu, screen, action bar, timeblock).
	if mouse_look and not _can_mouse_look():
		set_mouse_look(false)
	if player_body != null and is_instance_valid(player_body):
		var gps = get_node_or_null("GPSLayer/GPSOverlay")
		if gps != null and gps.visible:
			gps.set_ego_position(_player_world_feet())
	_update_blinks(delta)
	_update_eyes(delta)
	_update_heads(delta)
	_update_hover_cursor(delta)
	if custom_scene != null:
		custom_scene.advance(delta)
	if soundtracks != null and not _is_movie_audio_paused():
		soundtracks.advance(delta)
	_check_scene_triggers()
	# A background script starting an action hides the bar (gengine ActionBar::OnUpdate).
	if action_bar != null and action_bar.is_showing() and scene_logic != null and scene_logic.actions.is_action_playing():
		action_bar.hide_bar(false)

	if Input.is_key_pressed(KEY_TAB):
		_cycle_sif_camera()
		return

	var camera = get_node_or_null("Camera3D") as Camera3D
	if not camera:
		return
	if is_binocs_showing():
		_update_binocs(delta)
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

	if _ui_screen_showing() or is_camera_locked():
		return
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

	# (No BSP loaded: ~R25's scale.)
	var preview_scale := _get_bsp_preview_scale() if has_node("BSPPreview") else 0.004
	var speed := camera_move_speed(preview_scale, Input.is_physical_key_pressed(KEY_SHIFT))
	var settings = _settings()
	if settings != null:
		speed *= float(settings.camera_move_speed)   # Options: camera move speed
	_move_camera(camera, movement.normalized() * speed * delta)

# Free camera speed in preview units/s for a scene's preview scale (preview
# units per world unit).
static func camera_move_speed(preview_scale: float, fast: bool) -> float:
	return CAMERA_WALK_SPEED * (CAMERA_SPRINT_MULTIPLIER if fast else 1.0) * preview_scale

# The game has no gravity; re-sample the floor every frame instead so the
# player rides the room's height (steps, ramps) without ever falling through.
# Not while the ego stands where an anim left her feet (GK3.exe FUN_0041838e:
# the floor raycast FUN_00417e56(1) runs in the walker loop; idle, the height
# comes from the feet, FUN_00417e56(0)). Walking or a placement snaps again.
var _ego_height_from_anim := false

func _ground_player_body() -> void:
	if scene_floor_faces.is_empty():
		return
	if _ego_height_from_anim:
		if player_body.get("_target_position") == null:
			return   # idle or turning in place: the feet keep their height
		_ego_height_from_anim = false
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
	sun.directional_shadow_max_distance = 120.0   # fitted to the scene in _fit_sun_shadows
	sun.directional_shadow_fade_start = 0.6
	sun.shadow_normal_bias = SHADOW_NORMAL_BIAS
	sun.shadow_bias = SHADOW_BIAS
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
	_scene_override = {}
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

# Scene changes and restores run under the wait cursor (GK3.exe FUN_00520b49 /
# FUN_0049a145 hold the FUN_00476d9f guard).
func _show_selected_scene(result_data: Dictionary, report: Label) -> void:
	_begin_wait_cursor()
	_load_selected_scene(result_data, report)
	_end_wait_cursor()

func _load_selected_scene(result_data: Dictionary, report: Label) -> void:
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
		var scene_info = asset_loader.decode_gk3_scene_asset(asset_loader.read_asset(result_data, selected_scene_asset), selected_scene_asset)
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
	var scene_info = asset_loader.decode_gk3_scene_asset(asset_loader.read_asset(result_data, scene_asset_name), scene_asset_name)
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
	scene_objects.visibility_changed.connect(_sync_scene_texture_overlays)
	scene_objects.surface_image = _surface_image_lookup(result_data, mesh_bundle)
	scene_floor_faces = mesh.get_faces()
	_floor_grid_faces_size = -1
	var built = _build_bsp_materials(result_data, mesh_bundle, scene_objects)
	var surface_materials: Array = built.materials
	var textured_surface_count: int = built.textured
	var unresolved_texture_names: Dictionary = built.unresolved
	var lightmap_atlas: Image = mesh_bundle.get("lightmap_atlas", null)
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
		# Near clip plane, 8 world units (gengine Camera.h mNearClipPlane; its
		# comment guesses GK3 uses 12, "but 12.0f doesn't look great"). The shipped
		# data needs less than 12: LER307A's inspect camera for the cave note
		# (lernote) is 8.6-9 units from it, and at 12 the note and the cave wall
		# behind it were clipped away, showing the outdoors through the wall.
		# A fixed 0.01 preview units (~0.5 world units)
		# spent the depth buffer's precision near the lens: almost coplanar
		# surfaces z-fought (R27's stationery sheets on the desk). The player
		# camera keeps 16 units (kCameraColliderRadius) from the camera bounds,
		# so the plane can't cut into walls it collides with.
		camera.near = CAMERA_NEAR_WORLD * preview_scale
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

# Surface materials for a BSP mesh bundle: textures, plus the baked lightmap from
# <scene>.MUL when there is one (otherwise dynamic lights), masked by `objects`.
# (BSP mesh surface) -> its texture image (magenta keyed to alpha), for hit-test
# transparency in GK3SceneObjects.pick.
func _surface_image_lookup(result_data: Dictionary, mesh_bundle: Dictionary) -> Callable:
	var names: Array = mesh_bundle.get("surface_texture_names", [])
	return func(surface: int) -> Image:
		if surface < 0 or surface >= names.size() or str(names[surface]) == "":
			return null
		var resolved: String = _resolve_texture_asset_name(result_data, str(names[surface]))
		return asset_loader.get_cached_texture_image(result_data, resolved) if resolved != "" else null

func _build_bsp_materials(result_data: Dictionary, mesh_bundle: Dictionary, objects: GK3SceneObjects) -> Dictionary:
	var surface_materials = []
	var textured_surface_count = 0
	var attempted_texture_names = {}
	var texture_cache = {}
	var normal_texture_cache = {}
	var unresolved_texture_names = {}
	var lightmap_atlas: Image = mesh_bundle.get("lightmap_atlas", null)
	var lightmap_texture: ImageTexture = ImageTexture.create_from_image(lightmap_atlas) if lightmap_atlas != null else null
	var translucent_flags: Array = mesh_bundle.get("surface_translucent", [])
	for surface_index in mesh_bundle["surface_texture_names"].size():
		var texture_name: String = mesh_bundle["surface_texture_names"][surface_index]
		var translucent: bool = surface_index < translucent_flags.size() and int(translucent_flags[surface_index]) != 0
		if texture_name != "" and _resolve_texture_asset_name(result_data, texture_name) == "":
			unresolved_texture_names[texture_name] = true
		var material = _create_surface_material(result_data, texture_name, attempted_texture_names, texture_cache, normal_texture_cache)
		if material.albedo_texture != null:
			textured_surface_count += 1
		if lightmap_texture != null:
			var lightmapped = _create_lightmapped_material(material.albedo_texture, lightmap_texture)
			if translucent:
				lightmapped.shader = lightmapped_translucent_shader()
				lightmapped.set_meta("translucent", true)
			elif _graphics_setting("modern_shadows"):
				lightmapped.shader = LIGHTMAPPED_SHADOWED_SHADER
			lightmapped.set_shader_parameter("object_hidden_mask", objects.mask_texture)
			lightmapped.set_shader_parameter("use_object_mask", true)
			lightmapped.set_meta("texture_name", texture_name)
			surface_materials.append(lightmapped)
		else:
			surface_materials.append(material)
	return { "materials": surface_materials, "textured": textured_surface_count, "unresolved": unresolved_texture_names }

# BSP shadow/decal surfaces (asset_loader BSP_SHADOW_TEXTURE_FLAG): the same
# lightmapped shader (their lightmap is the neutral texel, x2 = 1), multiplied
# onto what's behind, two-sided, not writing depth (gengine Renderer::Render
# translucent world pass: BlendMode::Multiply, no depth write, CullMode::None).
static var _lightmapped_translucent_shader: Shader

static func lightmapped_translucent_shader() -> Shader:
	if _lightmapped_translucent_shader == null:
		_lightmapped_translucent_shader = Shader.new()
		_lightmapped_translucent_shader.code = LIGHTMAPPED_SHADER.code.replace("render_mode unshaded, cull_back;", "render_mode unshaded, blend_mul, depth_draw_never, cull_disabled, shadows_disabled;")
	return _lightmapped_translucent_shader

# ---- Scene BSP override (gengine Scene::OverrideSceneAsset; Sheep SetScene, binoculars) ----
# Only the geometry changes: actors, positions and the camera stay, and the
# BSPPreview transform is kept so world coordinates still line up.

# `floor_model`: the override BSP's floor object (BINOCS.TXT FLOOR=); "" keeps
# the scene's (gengine Scene::OverrideSceneAsset).
func _override_scene_asset(scene_asset_name: String, floor_model := "") -> bool:
	var instance = get_node_or_null("BSPPreview") as MeshInstance3D
	var collider = get_node_or_null("BSPPreview/BSPCollision")
	if instance == null or collider == null or collider.get_child_count() == 0:
		return false
	var asset = scene_asset_name if scene_asset_name.get_extension() != "" else scene_asset_name + ".SCN"
	if asset_loader.find_asset(current_result_data, asset).is_empty():
		push_warning("SetScene: no scene asset %s" % asset)
		return false
	var info = asset_loader.decode_gk3_scene_asset(asset_loader.read_asset(current_result_data, asset), asset)
	var bsp_name = str(info.get("bsp", ""))
	if bsp_name == "":
		return false
	if bsp_name.get_extension() == "":
		bsp_name += ".BSP"
	var bundle = asset_loader.get_or_build_scene_mesh(current_result_data, bsp_name, asset)
	if not bundle.get("ok", false):
		push_warning("SetScene: can't build %s" % bsp_name)
		return false
	if _scene_override.is_empty():
		var materials = []
		for i in instance.get_surface_override_material_count():
			materials.append(instance.get_surface_override_material(i))
		_scene_override = { "mesh": instance.mesh, "materials": materials, "objects": scene_objects,
			"shape": (collider.get_child(0) as CollisionShape3D).shape, "faces": scene_floor_faces,
			"ambient_lights": _ambient_lights.duplicate(), "lightmap": current_lightmap_asset_name,
			"floor_model": scene_floor_model }
	scene_floor_model = floor_model if floor_model != "" else str(_scene_override.floor_model)
	var original: GK3SceneObjects = _scene_override.objects
	var mesh: ArrayMesh = bundle.mesh
	var objects = GK3SceneObjects.new()
	objects.setup(mesh, bundle.get("object_names", PackedStringArray()))
	objects.surface_image = _surface_image_lookup(current_result_data, bundle)
	# Props/actors, scene models and hit tests stay pickable in the new BSP by
	# name (gengine: e.g. CEM on day 1, 6 PM, or GRI's lit gri_b, is a variant of
	# the same scene).
	objects.adopt_states(original)
	var built = _build_bsp_materials(current_result_data, bundle, objects)
	instance.mesh = mesh
	for i in built.materials.size():
		instance.set_surface_override_material(i, built.materials[i])
	scene_objects = objects
	scene_objects.visibility_changed.connect(_sync_scene_texture_overlays)
	_sync_scene_texture_overlays()
	# gengine Scene::GetBSP returns the override BSP, so actor ambient
	# (ApplyAmbientLightColorToActors) comes from its lights: e.g. Mosely and
	# Buthane seen at LHM through the binoculars from CD1.
	current_lightmap_asset_name = asset.get_basename() + ".MUL"
	_set_ambient_lights(current_result_data, bundle.get("lights", []))
	_scene_override["name"] = asset.get_basename().to_upper()
	_rebuild_bsp_collision()
	print("SetScene: %s (BSP %s)" % [asset, bsp_name])
	return true

func _clear_scene_override() -> void:
	if _scene_override.is_empty():
		return
	var instance = get_node_or_null("BSPPreview") as MeshInstance3D
	var collider = get_node_or_null("BSPPreview/BSPCollision")
	if instance != null:
		instance.mesh = _scene_override.mesh
		for i in (_scene_override.materials as Array).size():
			instance.set_surface_override_material(i, _scene_override.materials[i])
	if collider != null and collider.get_child_count() > 0:
		(collider.get_child(0) as CollisionShape3D).shape = _scene_override.shape
	scene_objects = _scene_override.objects
	scene_floor_faces = _scene_override.faces
	_floor_grid_faces_size = -1
	_ambient_lights = _scene_override.ambient_lights
	current_lightmap_asset_name = _scene_override.lightmap
	scene_floor_model = _scene_override.floor_model
	_scene_override = {}
	_sync_scene_texture_overlays()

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
		var scene_info = asset_loader.decode_gk3_scene_asset(asset_loader.read_asset(result_data, scene_asset_name), scene_asset_name)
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
	# The scene's ego comes from its SIFs and is set before the rest of the scene
	# loads, since SIF conditions and NVC cases ask IsCurrentEgo (gengine
	# Scene::Load -> SceneData::DetermineWhoEgoWillBe). If the ego changed, decode
	# again so ego-dependent sections are picked for the right ego.
	var sif_ego := _sif_ego(timeblock_info, general_info)
	if sif_ego != "" and scene_logic != null and scene_logic.progress != null and not scene_logic.progress.is_ego(sif_ego):
		scene_logic.progress.set_ego(sif_ego)
		print("Scene ego: %s" % sif_ego)
		if not general_sif.is_empty():
			general_info = asset_loader.decode_gk3_sif(asset_loader.read_asset(result_data, location_key + ".SIF"))
		if not timeblock_sif.is_empty():
			timeblock_info = asset_loader.decode_gk3_sif(asset_loader.read_asset(result_data, location_key + start_timeblock + ".SIF"))
	if general_sif.is_empty() or timeblock_sif.is_empty() or scene_asset.is_empty():
		var candidates = asset_loader.list_asset_names(result_data, location_key, [".SIF", ".SCN"], 16)
		print("Playable scene candidates: %s" % ", ".join(candidates))
		lines.append("Candidates: %s" % ", ".join(candidates))
	if not general_sif.is_empty() or not timeblock_sif.is_empty():
		print("Playable scene state ready: %s / %s" % [location_key, start_timeblock])
		print("Playable scene active: %s -> %s" % [scene_asset_name, scene_bsp_name if scene_bsp_name != "" else "<fallback BSP>"])
		var selected_room_camera = _select_initial_room_camera(general_info, timeblock_info)
		proxy_rotation_pivot = _transform_to_preview_space(selected_room_camera.get("pos", Vector3.ZERO))
		current_custom_kind = str(timeblock_info.get("custom", general_info.get("custom", "")))
		scene_triggers = general_info.get("triggers", []) + timeblock_info.get("triggers", [])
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
		var scene_info = asset_loader.decode_gk3_scene_asset(asset_loader.read_asset(result_data, scene_asset_name), scene_asset_name)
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
	material.normal_enabled = false   # set with the normal map (generated_normal_maps)
	material.roughness = 0.9
	material.metallic = 0.0
	material.normal_scale = 2.0
	var resolved_texture_name = _resolve_texture_asset_name(result_data, texture_name)
	if texture_cache.has(resolved_texture_name):
		material.albedo_color = Color.WHITE
		material.albedo_texture = texture_cache[resolved_texture_name]
		if normal_texture_cache.has(resolved_texture_name):
			material.normal_texture = normal_texture_cache[resolved_texture_name]
			material.normal_enabled = true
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
		if _graphics_setting("generated_normal_maps"):
			var normal_image = asset_loader.get_cached_normal_map_image(resolved_texture_name, texture_image, GENERATED_NORMAL_STRENGTH)
			if normal_image != null:
				var normal_texture = ImageTexture.create_from_image(normal_image)
				normal_texture_cache[resolved_texture_name] = normal_texture
				material.normal_texture = normal_texture
				material.normal_enabled = true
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
static func _sif_ego(timeblock_info: Dictionary, general_info: Dictionary) -> String:
	return GK3SceneLogic.sif_ego(timeblock_info, general_info)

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
	_load_camera_bounds(general_info, timeblock_info)
	_global_light_world = timeblock_info.get("global_light", general_info.get("global_light", scene_preview_bounds_center + Vector3(0, 1000, 0)))
	inspect_noun = ""
	_inspect_start = {}
	_glide = {}
	_get_animator().reset()
	ego_model_name = ""
	scene_conversations = general_info.get("conversations", []) + timeblock_info.get("conversations", [])
	_conversation_saved.clear()
	_face_states.clear()
	_head_turns.clear()
	_looks.clear()
	_body_turns.clear()
	_npc_walks.clear()
	_fidget_interrupts.clear()
	_walk_anim_overrides.clear()
	_moods.clear()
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
			push_warning("Actor %s: model %s could not be loaded" % [noun, actor.get("model", "")])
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
	_apply_clothes()
	_setup_scene_fidgets(general_info, timeblock_info)
	call_deferred("_apply_graphics_settings")
	_blink_timers.clear()

# gengine GKActor::Init: each actor wears the CHARACTERS.TXT "Clothes<tb>" anim
# (MTEXTURES swapping shirt/trousers textures) of the latest timeblock at or
# before the current one, else "ClothesDefault". E.g. Mosely's MOS_SHRT is a
# 2x2 white placeholder that MOSCLOTHES110A turns into MOS_RED.
func _apply_clothes() -> void:
	var models = []
	if ego_model_name != "":
		models.append(ego_model_name)
	for node in scene_actor_nodes.values():
		if node != null and is_instance_valid(node):
			models.append(_model_name_of(node))
	var now = _timeblock_order(start_timeblock)
	for model_name in models:
		var anim = _clothes_anim_for(_character_config(model_name).get("clothes", []), now)
		if anim != "":
			_get_animator().start(anim, {})

# Pick from [[timeblock or "Default", anim], ...] (gengine: later entries win).
static func _clothes_anim_for(clothes: Array, now: int) -> String:
	var chosen = ""
	for entry in clothes:
		var when = str(entry[0])
		if when.nocasecmp_to("Default") == 0:
			if chosen == "":
				chosen = str(entry[1])
		elif now >= _timeblock_order(when):
			chosen = str(entry[1])
	return chosen

# "110A" -> sortable (day, 24h hour): day*100 + hour; 12P is noon, 12A midnight.
static func _timeblock_order(timeblock: String) -> int:
	var tb = timeblock.strip_edges().to_upper()
	if tb.length() < 4:
		return 0
	var day = tb.substr(0, 1).to_int()
	var hour = tb.substr(1, 2).to_int() % 12
	if tb.substr(3, 1) == "P":
		hour += 12
	return day * 100 + hour

# Submesh colors of a .MOD in surface order (submeshes with geometry, like
# get_or_build_actor_mesh / GK3ModelRig). gengine MeshRenderer: each submesh
# material is its texture (or white) times this color.
func _model_surface_colors(model_asset: String) -> Array:
	return _model_surface_colors_of(asset_loader.decode_gk3_model(asset_loader.read_asset(current_result_data, model_asset)))

func _model_surface_colors_of(decoded: Dictionary) -> Array:
	var colors = []
	for mesh_block in decoded.get("meshes", []):
		for sub in mesh_block.get("submeshes", []):
			if (sub.vertices as PackedVector3Array).is_empty() or (sub.indices as PackedInt32Array).is_empty():
				continue
			colors.append(sub.get("color", Color.WHITE))
	return colors

# Applies a submesh color: untextured submeshes show it, textured ones are tinted by it.
static func _apply_submesh_color(material: StandardMaterial3D, color: Color) -> void:
	if material == null:
		return
	material.albedo_color = color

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
	if not is_actor:
		mesh_instance.layers = LAYER_PROPS   # actors get LAYER_ACTORS in _apply_graphics_settings
	var attempted = {}
	var texture_cache = {}
	var normal_cache = {}
	var surface_names: Array = bundle["surface_texture_names"]
	var decoded: Dictionary = asset_loader.decode_gk3_model(asset_loader.read_asset(current_result_data, resolved))
	var colors = _model_surface_colors_of(decoded)
	for i in range(surface_names.size()):
		var material = _create_surface_material(current_result_data, surface_names[i], attempted, texture_cache, normal_cache)
		if i < colors.size():
			_apply_submesh_color(material, colors[i])
		mesh_instance.set_surface_override_material(i, material)
	node.add_child(mesh_instance)
	node.visible = visible
	var pivot: Variant = null if is_actor else asset_loader.billboard_pivot(decoded)
	if pivot != null:
		var materials: Array = []
		for i in range(mesh_instance.get_surface_override_material_count()):
			var material := mesh_instance.get_surface_override_material(i) as StandardMaterial3D
			if material != null:
				material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				material.set_meta("base_color", material.albedo_color)
				materials.append(material)
		_billboards.append([node, pivot, node.transform * (pivot as Vector3), billboard_normal(decoded), materials])
		_update_billboard(_billboards[-1], get_viewport().get_camera_3d())
		_light_billboard(_billboards[-1])
	if scene_objects != null:
		scene_objects.register_box(model_name, node, _world_aabb(mesh_instance), noun, verb, visible, _world_faces(mesh_instance))
	return node

# Billboard models (MOD flags & 2: trees, the church's saint statues) turn
# about the vertical axis to face the camera every frame, keeping their pivot
# in place (gengine Billboard::OnLateUpdate: the model's +Z follows the camera's
# forward on the floor plane). Runs just before drawing, after the camera moved.
func _update_billboards() -> void:
	if _billboards.is_empty():
		return
	var camera := get_viewport().get_camera_3d()
	var kept: Array = []
	for entry in _billboards:
		var node = entry[0]
		if node == null or not is_instance_valid(node) or not node.is_inside_tree():
			continue
		kept.append(entry)
		if _update_billboard(entry, camera):
			_dirty_model_geometry[str(node.get_meta("model_name", "")).to_lower()] = node
			_light_billboard(entry)
	_billboards = kept

# A billboard's transform in its parent's space: turned about +Y so the model's
# +Z points along the camera's forward (in the parent's space, flattened), with
# the model-space pivot kept at anchor.
static func billboard_transform(pivot: Vector3, anchor: Vector3, camera_forward: Vector3) -> Transform3D:
	var turn := Basis(Vector3.UP, atan2(camera_forward.x, camera_forward.z))
	return Transform3D(turn, anchor - turn * pivot)

# Returns true when the billboard turned (its picking geometry is stale).
func _update_billboard(entry: Array, camera: Camera3D) -> bool:
	var node := entry[0] as Node3D
	var parent := node.get_parent() as Node3D
	if camera == null or parent == null:
		return false
	var forward: Vector3 = parent.global_transform.basis.inverse() * -camera.global_transform.basis.z
	if Vector2(forward.x, forward.z).length_squared() < 0.000001:
		return false
	var placed := billboard_transform(entry[1], entry[2], forward)
	if node.transform.is_equal_approx(placed):
		return false
	node.transform = placed
	return true

# Billboards are lit like gengine props (GKProp: LitTexture, uAmbientColor
# 126 grey; Uber.glsl: texel * (ambient + 0.6 * max(0, N.L)) toward the SIF
# globalLight), not by the Godot sun: their quad always faces the camera, so
# with the sun behind the viewer the sun (1.6) plus ambient washed them out
# white (PL4's PL4_BIGTREEFF*). gengine's light tops out near 1.1x the texture.
# Unshaded, recomputed whenever the billboard turns.
const BILLBOARD_AMBIENT = 126.0 / 255.0

# The model-space normal its lighting uses: the mean of its vertex normals in
# model space (gengine lights per vertex in mesh space). A double-sided model
# averages out, so it falls back to -Z, the side that faces the camera.
static func billboard_normal(model: Dictionary) -> Vector3:
	var sum := Vector3.ZERO
	for mesh_block in model.get("meshes", []):
		for sub in mesh_block.get("submeshes", []):
			var basis: Basis = sub.get("mesh_basis", Basis())
			for n in sub.get("normals", PackedVector3Array()):
				sum += basis * (n as Vector3)
	return sum.normalized() if sum.length() > 0.001 else Vector3(0, 0, -1)

# gengine's light factor for a surface normal and the direction to the light.
static func billboard_light_factor(normal: Vector3, to_light: Vector3) -> float:
	var n := normal.normalized()
	var l := to_light.normalized()
	return BILLBOARD_AMBIENT + ACTOR_LIGHT_COLOR.r * maxf(0.0, n.dot(l))

func _light_billboard(entry: Array) -> void:
	var node := entry[0] as Node3D
	if node.has_meta("fixed_lighting"):
		return   # SetModelLighting owns its colour
	var normal: Vector3 = node.transform.basis * (entry[3] as Vector3)
	var f := billboard_light_factor(normal, _global_light_world - (entry[2] as Vector3))
	for material in entry[4]:
		var base: Color = (material as StandardMaterial3D).get_meta("base_color", Color.WHITE)
		(material as StandardMaterial3D).albedo_color = Color(base.r * f, base.g * f, base.b * f, base.a)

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
	scene_floor_model = str(timeblock_info.get("floor", general_info.get("floor", "")))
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
	scene_floor_faces = _floor_model_faces(faces)
	_floor_grid_faces_size = -1

# Floor heights (walkers, ego, camera) come from the SIF floor model alone
# (gengine BSP::GetFloorInfo: only polygons of mFloorObjectIndex), so actors
# never step onto chairs or tables in their way (DIN 106P: Buchelli walking to
# Wilkes's table). Without a floor model, every solid face counts.
func _floor_model_faces(fallback: PackedVector3Array) -> PackedVector3Array:
	if scene_floor_model == "" or scene_objects == null:
		return fallback
	var id = int(scene_objects._index_by_name.get(scene_floor_model.to_lower(), -1))
	if id < 0 or not scene_objects._triangles.has(id):
		return fallback
	return scene_objects._triangles[id]

# Sheep InitEgoPosition / SetActorPosition (gengine Scene::InitEgoPosition).
func _on_sheep_actor_position(actor_noun: String, position_name: String, init_ego: bool) -> void:
	var entry = scene_positions.get(_normalize_position_label(position_name), {})
	if entry.is_empty():
		push_warning("Sheep position '%s' not found in this scene" % position_name)
		return
	var noun = actor_noun.to_upper()
	# gengine Scene::GetActorByNoun: an actor with its own node is moved itself.
	# SetEgo swaps the new ego into the player body (_switch_ego_actor), so
	# MOP102P RentBike$ (SetEgo GABRIEL_DISGUISED, then SetActorPosition on it)
	# moves the player body; the scene's ego name ("Gabriel", progress.is_ego)
	# then has its own world node and is moved as that.
	var own_node = scene_actor_nodes.get(noun) if not init_ego and noun != ego_noun else null
	if own_node == null and (init_ego or noun == ego_noun or (scene_logic != null and scene_logic.progress.is_ego(actor_noun))):
		if player_body == null or not is_instance_valid(player_body):
			return
		var ground = float(player_body.get("ground_offset")) if player_body.get("ground_offset") != null else 0.0
		player_body.position = _transform_entity_to_preview_space(entry.get("pos", Vector3.ZERO)) + Vector3(0.0, ground, 0.0)
		_ego_height_from_anim = false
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
		# gengine SetActorPosition: "If the actor is walking, force-setting their
		# position causes the walk to cancel. This matches the behavior observed in
		# the original game." (Walker::StopWalk). TE6 Sarc_BackGround$ puts
		# Asmodeus at Demon_4 while DemWalk_Background$'s WalkTo is still under
		# way; the walk went on and dragged him off his DemTe6AprGabe/KillGabe2 mark.
		_stop_npc_walk(noun)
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
	if _is_ego_model(model_name):
		return player_body.visible
	return scene_objects.is_visible(model_name)

func _is_ego_model(model_name: String) -> bool:
	return ego_model_name != "" and GK3Animator.model_key(model_name) == ego_model_name \
		and player_body != null and is_instance_valid(player_body)

# Sheep ShowModel/HideModel/ShowSceneModel/HideSceneModel. The ego's model has
# no scene-object box, so it is hidden through the player body (TE4 GetGold$:
# HideModel("gab") before SetEgo("Gabriel_Disguised")).
func _on_sheep_model_visibility(model_name: String, visible: bool) -> void:
	if _is_ego_model(model_name):
		player_body.visible = visible
		return
	if scene_objects != null and scene_objects.set_model_visible(model_name, visible):
		if scene_objects.has_object(model_name):
			_rebuild_bsp_collision()

# Sheep SetEgo: another actor of the scene becomes the one the player controls
# (gengine Scene::SetEgo: mEgo = GetActorByNoun(actor); unknown actors are
# ignored). Only TE4 does it mid-scene: picking up a glove hides "gab" and
# makes the gloved "gag" (Gabriel_Disguised) the ego, PutGold$/PutLeather$
# swap back. Here the ego is the player body, so the two swap places: the
# new ego's mesh moves into the player body at its actor's spot, and the old
# ego's mesh gets a world actor node where the player stood. The meshes and
# their animated models are kept (poses, clothes textures and a running anim
# carry over); only the actor bindings change.
func _switch_ego_actor(actor: String) -> void:
	var noun = actor.to_upper()
	if noun == ego_noun or player_body == null or not is_instance_valid(player_body):
		return
	var new_node = scene_actor_nodes.get(noun) as Node3D
	if new_node == null or not is_instance_valid(new_node):
		push_warning("SetEgo: actor %s is not in this scene" % actor)
		return
	var new_mesh = new_node.get_node_or_null("Mesh") as MeshInstance3D
	var old_mesh = player_body.get_node_or_null("Body") as MeshInstance3D
	if new_mesh == null or old_mesh == null:
		return
	var world_root = new_node.get_parent() as Node3D
	var old_noun = ego_noun
	var old_model = ego_model_name
	var new_model = GK3Animator.model_key(_model_name_of(new_node))
	if player_body.has_method("stop_walking"):
		player_body.stop_walking()
	# A walk cycle still running belongs to the old ego: end it on its own anims
	# (the ego walk update would otherwise stop the new ego's).
	if _ego_walking_anim and animator != null:
		_ego_walking_anim = false
		var old_anims = _walk_anims_for(old_noun, old_model)
		for key in ["start", "turn_left", "turn_right", "walk", "stop"]:
			if str(old_anims[key]) != "":
				animator.stop(str(old_anims[key]))
	# The ego walks at its own walk cycle's stride (recomputed on the next walk).
	ego_walk_speed = 0.0
	# The old ego stays where the player stood, as a world actor.
	var old_node = Node3D.new()
	old_node.name = "Actor_" + old_noun
	old_node.set_meta("model_name", old_model)
	world_root.add_child(old_node)
	old_node.position = _player_world_feet()
	old_node.rotation = Vector3(0.0, -player_body.rotation.y, 0.0)
	old_node.visible = player_body.visible
	# The player body takes the new ego's place (its feet and heading).
	player_body.position = _transform_entity_to_preview_space(new_node.position, false) + Vector3(0.0, player_body.ground_offset, 0.0)
	_set_player_heading(rad_to_deg(new_node.rotation.y))
	player_body.visible = new_node.visible
	# Swap the meshes, keeping them where they are drawn.
	old_mesh.name = "OldBody"
	old_mesh.reparent(old_node, true)
	old_mesh.name = "Mesh"
	new_mesh.reparent(player_body, true)
	new_mesh.name = "Body"
	scene_actor_nodes.erase(noun)
	scene_actor_nodes[old_noun] = old_node
	new_node.queue_free()
	ego_noun = noun
	ego_model_name = new_model
	if scene_objects != null:
		scene_objects.unregister_box(new_model)
		scene_objects.register_box(old_model, old_node, _world_aabb(old_mesh), old_noun, "", old_node.visible, _world_faces(old_mesh))
	if animator != null:
		var old_anim = animator._models.get(old_model) as GK3AnimatedModel
		if old_anim != null:
			_bind_actor_callbacks(old_anim, old_model, old_mesh, old_node, false)
		var new_anim = animator._models.get(new_model) as GK3AnimatedModel
		if new_anim != null:
			_bind_actor_callbacks(new_anim, new_model, new_mesh, null, true)
	print("Ego is now %s (was %s)" % [noun, old_noun])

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
	var normalized = str(raw_label).strip_edges().trim_prefix("\"").trim_suffix("\"")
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
	var position_text = str(raw_value).strip_edges().trim_prefix("\"").trim_suffix("\"")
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
		return {"name": "fallback", "pos": Vector3(0, 0, 10), "angle": "0,0", "fov": GK3_DEFAULT_CAMERA_FOV}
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

# A cut to a SIF camera also sets its FOV: the entry's fov=, else 60 degrees
# (gengine Scene::SetCameraPosition / SetCameraPositionForConversation; SceneCamera
# defaults fov to 60). Before, an entry without fov kept the previous camera's,
# so after a 20-30 degree dialogue close-up every later view stayed zoomed in.
# The FOV is vertical (gengine RenderTransforms::MakePerspective; Godot keeps the
# height), so a wide window shows more at the sides, not less at the top.
# Glides (inspect, GlideToCameraAngle) keep the current FOV, as in gengine.
func _apply_room_camera_view(camera: Camera3D, room_camera: Dictionary, apply_fov := true) -> void:
	var camera_position = _transform_to_preview_space(room_camera.get("pos", Vector3.ZERO))
	camera.position = camera_position
	print("[MovementDebug] Initial SIF room camera '%s': raw_pos=%s -> camera_pos=%s" % [room_camera.get("name", ""), _format_vec3(room_camera.get("pos", Vector3.ZERO)), _format_vec3(camera_position)])
	if apply_fov:
		camera.keep_aspect = Camera3D.KEEP_HEIGHT
		camera.fov = GK3_DEFAULT_CAMERA_FOV
		var camera_fov = str(room_camera.get("fov", "")).strip_edges()
		if camera_fov != "" and float(camera_fov) > 0.0:
			camera.fov = clamp(float(camera_fov), 1.0, 179.0)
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

	position_name = position_name.strip_edges().trim_prefix("\"").trim_suffix("\"").trim_suffix(",").trim_suffix(":")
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

func _transform_entity_to_preview_space(world_position: Vector3, snap_to_floor := true) -> Vector3:
	var snapped_position = _snap_world_position_to_floor(world_position) if snap_to_floor else world_position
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
	var colors = _model_surface_colors(resolved_name)
	for texture_name in mesh_bundle["surface_texture_names"]:
		var material = _create_surface_material(current_result_data, texture_name, attempted_texture_names, texture_cache, normal_texture_cache)
		if materials.size() < colors.size():
			_apply_submesh_color(material, colors[materials.size()])
		materials.append(material)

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
	var candidate = model_name.strip_edges().trim_prefix("\"").trim_suffix("\"")
	if candidate == "":
		return ""
	# A bare name means a .MOD: look that up first. find_asset's extension
	# fallback would otherwise match another asset with the same base name
	# (e.g. "mos" -> MOS.BMP, so Mosely was never spawned).
	if candidate.get_extension() == "":
		var with_extension = candidate + ".MOD"
		if not asset_loader.find_asset(result_data, with_extension).is_empty():
			return with_extension
	if not asset_loader.find_asset(result_data, candidate).is_empty():
		return candidate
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
	bar.set_meta("context", "")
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
	bar.set_meta("context", "")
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
	layer.layer = ACTION_BAR_LAYER
	add_child(layer)
	action_bar = GK3ActionBar.new()
	action_bar.icon_loader = _load_verb_icon
	layer.add_child(action_bar)
	action_bar.entry_chosen.connect(_on_action_bar_entry)
	action_bar.canceled.connect(func() -> void:
		_topic_choice_callback = Callable()
		if game_hud != null:
			game_hud.clear_interaction_prompt()
		# gengine OnActionBarCanceled: any dismissed bar ends the conversation.
		if scene_logic != null and scene_logic.is_ready():
			scene_logic.actions.end_conversation())
	return action_bar

func _on_action_bar_entry(entry: Dictionary) -> void:
	if _on_inventory_bar_entry(entry):
		return
	if action_bar.get_meta("topic_bar", false) and _topic_choice_callback.is_valid():
		var on_choice = _topic_choice_callback
		_topic_choice_callback = Callable()
		if game_hud != null:
			game_hud.clear_interaction_prompt()
		if entry.kind != GK3ActionBar.KIND_CANCEL:
			on_choice.call(str(entry.verb))
		return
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
	# Camera glide off (option bar game options): the glide ends at once
	# (gengine GameCamera::SceneUpdate, IsCameraGlideEnabled).
	if not _setting_bool("camera_glide", true):
		t = 1.0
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
# `allow_skip`: off-screen path skipping (false for walks from ego's own GAS).
func _walk_ego(world_target: Vector3, finish := Callable(), final_yaw := NAN, exact := false, stop_check := Callable(), allow_skip := true, interrupt_fidget := true) -> void:
	if player_body == null or not is_instance_valid(player_body):
		return
	if interrupt_fidget and _interrupt_fidget_then(ego_noun, func() -> void:
			_walk_ego(world_target, finish, final_yaw, exact, stop_check, allow_skip, false)):
		return
	# World-space nodes after the start (where ego already stands).
	var nodes = []
	if walker_boundary != null:
		var path = walker_boundary.find_path(_player_world_feet(), world_target, _walker_obstacles(ego_noun))
		var world_points: PackedVector3Array = path.points
		for i in range(1, world_points.size()):
			nodes.append(Vector3(world_points[i].x, world_target.y, world_points[i].z))
		if exact:
			# Exact walks always end on the requested spot, even off the walkable
			# map (gengine WalkToInternal mustReachDestination appends it): anim
			# start poses often stand right against furniture.
			if path.reached and not nodes.is_empty():
				nodes[nodes.size() - 1] = world_target
			else:
				nodes.append(world_target)
		if not path.reached:
			print("Walker boundary: no full path to %s, walking as close as possible" % _format_vec3(world_target))
	else:
		nodes.append(world_target)
	if allow_skip:
		nodes = _skip_offscreen_path(nodes, final_yaw)
	var points = []
	for node in nodes:
		points.append(_world_to_player_space(node))
	player_body.collide = walker_boundary == null
	player_body.walk_path(points, finish, final_yaw, exact, stop_check)

# gengine Walker::SkipPathNodesOutsideFrustum: when ego starts off-screen, he
# skips the part of the path the camera can't see. He warps to the node right
# before the first visible one (facing along the path), or straight to the
# destination when no node is visible, so a click doesn't mean a long walk in
# from off-screen. A node counts as visible if any point from the floor to the
# head (CHARACTERS.TXT walker height + shoe thickness) is in the view frustum.
# The walk-start anim is skipped too. Returns the remaining world nodes.
func _skip_offscreen_path(nodes: Array, final_yaw: float) -> Array:
	var camera = get_node_or_null("Camera3D") as Camera3D
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if camera == null or bsp_node == null or nodes.is_empty():
		return nodes
	var cfg = _character_config(ego_model_name)
	var height = float(cfg.get("walker_height", 70.0)) + float(cfg.get("shoe_thickness", 0.0))
	var start = _player_world_feet()
	var all_nodes = [start] + nodes
	var visible = func(p: Vector3) -> bool:
		for k in 5:
			var point = p + Vector3(0.0, height * k / 4.0, 0.0)
			if camera.is_position_in_frustum(bsp_node.global_transform * point):
				return true
		return false
	var first_visible = -1
	for i in all_nodes.size():
		if visible.call(all_nodes[i]):
			first_visible = i
			break
	if first_visible == 0:
		return nodes   # ego is on screen: walk normally
	var warp: Vector3
	var heading: float
	var remaining: Array
	if first_visible == -1:
		# Nothing visible: straight to the destination.
		warp = all_nodes[all_nodes.size() - 1]
		var from: Vector3 = all_nodes[all_nodes.size() - 2] if all_nodes.size() >= 2 else start
		heading = rad_to_deg(-final_yaw) if not is_nan(final_yaw) else GK3ApproachPlanner.heading_from_direction(warp - from)
		remaining = [warp]
	else:
		warp = all_nodes[first_visible - 1]
		heading = GK3ApproachPlanner.heading_from_direction(all_nodes[first_visible] - warp)
		remaining = all_nodes.slice(first_visible)
	print("Walker: SkipToView from %s to %s (heading %.1f)" % [_format_vec3(start), _format_vec3(warp), heading])
	player_body.position = _world_to_player_space(warp)
	_set_player_heading(heading)
	_notify_animated_actor_moved(ego_model_name)
	_ego_skip_walk_start = true
	return remaining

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
	var candidate: String = asset_loader.sound_asset_name(sound_name)
	if not asset_loader.find_asset(current_result_data, candidate).is_empty():
		stream = asset_loader.decode_audio_stream(asset_loader.read_asset(current_result_data, candidate), candidate)
	if stream == null:
		push_warning("Sound %s not found or not decodable" % sound_name)
	_sound_streams[key] = stream
	return stream

# Plays a sound; 3D when `world_position` is set (GK3 world coordinates,
# min/max distance in GK3 units). `done` fires when it ends (or right away).
# kind picks the audio bus (GameSettings.bus_for): "sfx", "dialogue" or "music".
func _play_sound(sound_name: String, volume := 100, world_position: Variant = null, min_distance := 0.0, max_distance := 0.0, done := Callable(), kind := "sfx") -> Node:
	# No new sounds during an action skip (gengine SoundAnimNode::Play; the
	# skip stops the rest with AudioManager::StopOnOrAfterFrame).
	var stream = null if _action_skipping else _sound_stream(sound_name)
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
		p3.bus = GameSettingsScript.bus_for(kind)
		world_root.add_child(p3)
		player = p3
		p3.play()
	else:
		var p2 = AudioStreamPlayer.new()
		p2.stream = stream
		p2.volume_db = linear_to_db(clamp(volume / 100.0, 0.001, 1.0))
		p2.bus = GameSettingsScript.bus_for(kind)
		add_child(p2)
		player = p2
		p2.play()
	player.set_meta("sound_name", sound_name.to_upper())
	player.set_meta("started_msec", Time.get_ticks_msec())
	player.set_meta("done", done)   # an action skip stops the sound and calls it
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
	# YAK sounds are the dialogue (VO) lines.
	var player = _play_sound(str(node.sound), int(node.get("volume", 100)), position, min_d, max_d, Callable(), "dialogue" if bool(node.get("is_yak", false)) else "sfx")
	if player != null:
		player.set_meta("anim", str(node.get("anim", "")).to_upper())   # a skipped YAK stops its VO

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

# CanvasLayer order of the screens captions must clear (tests/test_ui_layers.gd).
const INVENTORY_LAYER = 15
const INVENTORY_INSPECT_LAYER = 16
const FINGERPRINT_LAYER = 17
const ACTION_BAR_LAYER = 20
const CAPTION_LAYER = 21
const TIMEBLOCK_LAYER = 30

func _caption_label() -> Label:
	var label = get_node_or_null("CaptionLayer/Caption") as Label
	if label != null:
		return label
	var layer = CanvasLayer.new()
	layer.name = "CaptionLayer"
	# Over the inventory (15), the close-up (16), the fingerprint kit (17) and the
	# action bar (20), below the timeblock screen (30): gengine CaptionsOverlay
	# uses canvas order 16, above InventoryScreen 5, InventoryInspectScreen 6,
	# FingerprintScreen 7 and ActionBar 11 (UI::AddCanvas calls).
	layer.layer = CAPTION_LAYER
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
	if ui_fonts != null:
		ui_fonts.apply(label, GK3UIFonts.ROLE_CAPTION, _view_height(), _caption_speaker)
	return label

# The speaker picks the caption font/color (gengine CaptionsOverlay, FONTCOLOR.TXT).
func _show_caption(text: String, speaker := "") -> void:
	# Captions off (option bar game options; gengine CaptionsOverlay::AddCaption).
	if not _setting_bool("captions", true) or _action_skipping:
		return
	_caption_serial += 1
	var label = _caption_label()
	if speaker.to_upper() != _caption_speaker and ui_fonts != null:
		_caption_speaker = speaker.to_upper()
		ui_fonts.apply(label, GK3UIFonts.ROLE_CAPTION, _view_height(), _caption_speaker)
	label.text = text

# gengine FinishCaption: the caption stays briefly after its line ends.
func _finish_caption(delay := 0.4) -> void:
	_caption_serial += 1
	var serial = _caption_serial
	get_tree().create_timer(delay).timeout.connect(func() -> void:
		if serial == _caption_serial:
			_caption_label().text = "")


# SPEAKERCAPTION lines: each stays for its own frame span; lines that overlap
# stack, newest at the bottom (gengine CaptionsOverlay stacking). Drawn above
# full-screen movies (their captions come from <movie>.YAK).
func _show_timed_caption(text: String, speaker: String, seconds: float, anim := "") -> void:
	if not _setting_bool("captions", true) or _action_skipping:
		return
	var box = get_node_or_null("TimedCaptionLayer/Lines") as VBoxContainer
	if box == null:
		var layer = CanvasLayer.new()
		layer.name = "TimedCaptionLayer"
		layer.layer = 41
		add_child(layer)
		box = VBoxContainer.new()
		box.name = "Lines"
		box.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		box.offset_left = 80
		box.offset_right = -80
		box.offset_bottom = -40
		box.grow_vertical = Control.GROW_DIRECTION_BEGIN
		box.alignment = BoxContainer.ALIGNMENT_END
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.add_child(box)
	var label = Label.new()
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 20)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 6)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var who = ego_noun if speaker.to_upper() == "UNKNOWN" else speaker.to_upper()
	if ui_fonts != null:
		ui_fonts.apply(label, GK3UIFonts.ROLE_CAPTION, _view_height(), who)
	label.text = text.replace("   ", " ").replace("  ", " ")
	label.set_meta("anim", anim.to_upper())
	box.add_child(label)
	get_tree().create_timer(seconds).timeout.connect(func() -> void:
		if is_instance_valid(label):
			label.queue_free())

# Removes the timed lines an animation added ("" = all).
func _clear_timed_captions(anim := "") -> void:
	var box = get_node_or_null("TimedCaptionLayer/Lines")
	if box == null:
		return
	for label in box.get_children():
		if anim == "" or str(label.get_meta("anim", "")) == anim.to_upper():
			label.queue_free()


# ---- Lip sync (gengine FaceController: mouth bitmaps blended onto the face) ----

func _face_configs() -> Dictionary:
	if _faces_txt.is_empty() and not current_result_data.is_empty() and not asset_loader.find_asset(current_result_data, "FACES.TXT").is_empty():
		_faces_txt = GK3FaceEyes.parse_faces(asset_loader.read_asset(current_result_data, "FACES.TXT").get_string_from_ascii())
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
	# CHARACTERS.TXT MouthName picks the face (gengine CharacterManager: LH2 -> LHO),
	# else the model's own code.
	_character_config(model_name)   # parses CHARACTERS.TXT once
	var character: Dictionary = character_configs.get(model_name.get_basename().to_upper(), {})
	var face_id = str(character.get("mouth_name", model_name.get_basename())).to_upper()
	var config = GK3FaceEyes.resolve(_face_configs(), face_id)
	if mesh_instance != null and mesh_instance.mesh != null and not config.is_empty():
		var offset_parts = str(config.get("mouth offset", "0,0")).split(",")
		# Every surface using <face>_FACE shares the composited texture: faces are
		# often split over several submeshes (Jean's has two), and gengine updates
		# the one face Texture they all reference.
		var face_materials = []
		# FACES.TXT "Face Name" overrides <face>_FACE (gengine CharacterManager).
		var face_texture = str(config.get("face name", face_id + "_FACE")).get_basename().to_upper()
		for i in range(mesh_instance.mesh.get_surface_count()):
			var material = mesh_instance.get_surface_override_material(i) if i < mesh_instance.get_surface_override_material_count() else null
			if material == null:
				material = mesh_instance.mesh.surface_get_material(i)
			if material is StandardMaterial3D and str(material.get_meta("texture_name", "")).get_basename().to_upper() == face_texture and material.albedo_texture != null:
				face_materials.append(material)
		if not face_materials.is_empty():
			var base: Image = face_materials[0].albedo_texture.get_image()
			if base != null:
				base = base.duplicate()
				base.convert(Image.FORMAT_RGBA8)
				var texture = ImageTexture.create_from_image(base)
				for material in face_materials:
					material.albedo_texture = texture
				state = { "material": face_materials[0], "materials": face_materials, "base": base, "texture": texture, "id": face_id,
					"offset": Vector2i(int(offset_parts[0].to_int()), int(offset_parts[1].to_int()) if offset_parts.size() > 1 else 0),
					"config": config, "layers": {} }
				_setup_face_eyes(state)
				if state.has("eyes"):
					_compose_face(state)
	_face_states[key] = state
	return state

# FACES.TXT eyes and base eyelids (GK3FaceEyes; GK3.exe FUN_00454196 /
# FUN_004546a2 / FUN_004b1e85).
func _setup_face_eyes(face: Dictionary) -> void:
	var config: Dictionary = face.config
	var eyelids_name = str(config.get("eyelids name", face.id + "_EYELIDS")).get_basename().to_upper()
	var eyelids = asset_loader.get_cached_texture_image(current_result_data, eyelids_name + ".BMP")
	if eyelids != null:
		var alpha: Image = null
		if config.has("eyelids alpha channel"):
			alpha = asset_loader.get_cached_texture_image(current_result_data, str(config["eyelids alpha channel"]).get_basename().to_upper() + ".BMP")
		face["eyelids"] = GK3FaceEyes.apply_alpha(eyelids, alpha)
		var opening = GK3FaceEyes.eye_opening(alpha)
		if opening != null:
			face["eye_opening"] = opening
	var left = _eye_grid(str(config.get("left eye name", "")))
	var right = _eye_grid(str(config.get("right eye name", "")))
	if left.is_empty() and right.is_empty():
		return
	face["eyes"] = {
		"left": left, "right": right,
		"left_offset": GK3FaceEyes.vec2(config, "left eye offset"),
		"right_offset": GK3FaceEyes.vec2(config, "right eye offset"),
		"left_bias": GK3FaceEyes.vec2(config, "left eye bias"),
		"right_bias": GK3FaceEyes.vec2(config, "right eye bias"),
		"max_look": GK3FaceEyes.vec2(config, "max look distance"),
		"max_jitter": GK3FaceEyes.vec2(config, "max jitter distance"),
		"jitter_frequency": GK3FaceEyes.vec2(config, "jitter frequency"),
		"jitter": Vector2i.ZERO, "jitter_enabled": true, "jitter_timer": -1.0,
		"look": Vector2.ZERO, "glance_timer": 0.0, "glance_done": Callable(),
		"target_look": {},    # Lookit eyes: { left, right } looks (pixels), {} = none
	}

func _eye_grid(bitmap: String) -> Dictionary:
	if bitmap == "":
		return {}
	var key = bitmap.get_basename().to_upper()
	if not _eye_grids.has(key):
		var grid = {}
		var image = asset_loader.get_cached_texture_image(current_result_data, key + ".BMP")
		if image != null:
			var format = GK3FaceEyes.eye_format(_face_configs(), key)
			grid = GK3FaceEyes.build_grid(image, int(format.a), int(format.b), bool(format.downsample_only))
		_eye_grids[key] = grid
	return _eye_grids[key]

# LIPSYNCH: the mouth layer is "<face>_<MOUTHnn>" (gengine LipSyncAnimNode).
func _lip_sync(noun: String, mouth: String) -> void:
	var face = _face_for(noun)
	if not face.is_empty():
		_set_face_layer(noun, "M", "%s_%s" % [face.id, mouth.to_upper()])


# ---- Model / scene textures (ANM MTEXTURES / STEXTURES) ----

func _texture_by_name(texture_name: String) -> Texture2D:
	var asset = texture_name if asset_loader.has_asset_extension(texture_name) else texture_name + ".BMP"
	if asset_loader.find_asset(current_result_data, asset).is_empty():
		return null
	var image = asset_loader.get_cached_texture_image(current_result_data, asset)
	return ImageTexture.create_from_image(image) if image != null else null

# gengine ModelTextureAnimNode: a submesh's texture on a model. The swap
# reaches every submesh of that mesh that shows the same texture: the mesh's
# submeshes share one material per texture. TE4's mirrors need it:
# GabTe4ToMirrorL swaps "MirrorL,0,0" to MirrorGabeBad (Gabriel's reflection),
# but submesh 0 is a side of the frame; all five submeshes use MIRRORLEFT1 and
# the glass is submesh 4 (gengine applies the same workaround there).
func _on_model_texture(model_name: String, mesh: int, submesh: int, texture_name: String) -> void:
	var model = _get_animator()._model(model_name)
	if model == null or mesh < 0 or mesh >= model.rig.meshes.size():
		return
	var subs: Array = model.rig.meshes[mesh].submeshes
	if submesh < 0 or submesh >= subs.size() or int(subs[submesh].surface) < 0:
		return
	var target = int(subs[submesh].surface)
	var texture = _texture_by_name(texture_name)
	if texture == null or target >= model.rig.materials.size() or model.rig.materials[target] == null:
		return
	var old_name = str(model.rig.materials[target].get_meta("texture_name", "")).to_upper()
	var surfaces = [target]
	if old_name != "":
		for sub in subs:
			var s = int(sub.surface)
			if s >= 0 and s != target and s < model.rig.materials.size() and model.rig.materials[s] != null \
					and str(model.rig.materials[s].get_meta("texture_name", "")).to_upper() == old_name:
				surfaces.append(s)
	var material = model.rig.materials[target].duplicate()
	material.albedo_texture = texture
	material.set_meta("texture_name", texture_name)
	if material is StandardMaterial3D:
		# The old texture's normal map doesn't fit the new one.
		(material as StandardMaterial3D).normal_texture = null
		_refresh_normal_map(material as StandardMaterial3D, _graphics_setting("generated_normal_maps"))
	_refresh_water_pass(material, _graphics_setting("modern_water"))
	for s in surfaces:
		model.rig.materials[s] = material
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
		# Out of the tree now, not at frame end: a node added under the same name
		# while the old one is still a child gets renamed (@MeshInstance3D@N), so
		# it's never found again and keeps drawing over later swaps. TE1 calls
		# clearTiles twice in one frame (Restart$, SceneEnterDialogue$), which left
		# unlit sword overlays covering the lit ones from LightTiles$ ("reset").
		bsp.remove_child(old)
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
		# Always the unlit lightmapped shader (the original's look). The modern
		# shadows variant emits only (1 - shadow_strength) and relies on the
		# CharacterShadowLight/Mask passes to add the rest; on an overlay coplanar
		# with its masked BSP object those passes don't cancel (shadow acne, or a
		# dark layer: TE1's lit sword tiles). Character shadows skip overlays.
		if material.shader == LIGHTMAPPED_SHADOWED_SHADER:
			material.shader = LIGHTMAPPED_SHADER
		material.set_shader_parameter("albedo_texture", texture)
		material.set_shader_parameter("has_albedo_texture", true)
		material.set_shader_parameter("use_object_mask", false)
		material.set_meta("texture_name", texture_name)
		_refresh_water_pass(material, _graphics_setting("modern_water"))
	else:
		var plain = StandardMaterial3D.new()
		plain.albedo_texture = texture
		material = plain
	var overlay = MeshInstance3D.new()
	overlay.name = overlay_name
	overlay.mesh = mesh
	overlay.material_override = material
	# The BSP's layer, so scene lights (culled off LAYER_BSP) leave it alone too.
	overlay.layers = bsp.layers
	overlay.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	overlay.set_meta("stex_object", model_name.to_lower())
	bsp.add_child(overlay)
	scene_objects.set_object_drawn(model_name, false)
	_sync_scene_texture_overlays()

# An STEXTURES overlay stands in for its BSP object, so it follows the object's
# HideSceneModel/ShowSceneModel state (R25 Window_Open$ hides R25BACKGROUND, whose
# texture an ANM animates; left drawn, it blocks the Look_out_window camera). It
# also hides while a SetScene override replaces the BSP it was cut from.
func _sync_scene_texture_overlays() -> void:
	var bsp = get_node_or_null("BSPPreview")
	if bsp == null or scene_objects == null:
		return
	for child in bsp.get_children():
		if child is MeshInstance3D and child.has_meta("stex_object"):
			var object_name = str(child.get_meta("stex_object"))
			child.visible = _scene_override.is_empty() and scene_objects.has_object(object_name) and scene_objects.is_visible(object_name)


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
	dialogue_manager.show_timed_caption = _show_timed_caption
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
		"FACETEX":
			# frame, FACETEX, actor, texture, element (H/E/M) (gengine FaceTexAnimNode)
			if args.size() >= 3:
				_set_face_layer(args[0], args[2].substr(0, 1).to_upper(), args[1])
		"UNFACETEX":
			if args.size() >= 2:
				_set_face_layer(args[0], args[1].substr(0, 1).to_upper(), "")
		"SPEAKER", "CAPTION", "SPEAKERCAPTION", "DIALOGUECUE", "DIALOGUE":
			_get_dialogue_manager().on_gk3_event(keyword, args, params)
		# frame, PLAYSOUNDTRACK[TBS] name / STOPSOUNDTRACK name / STOPALLSOUNDTRACKS
		# (gengine Animation.cpp; TBS = non-looping).
		"PLAYSOUNDTRACK", "PLAYSOUNDTRACKTBS":
			if args.size() >= 1:
				_play_soundtrack(args[0], keyword == "PLAYSOUNDTRACKTBS")
		"STOPSOUNDTRACK":
			if args.size() >= 1:
				_stop_soundtracks(args[0])
		"STOPALLSOUNDTRACKS":
			_stop_soundtracks()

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
	if not face.is_empty() and face.get("layers", {}).has("M"):
		_set_face_layer(noun, "M", "")

# gengine DialogueManager::SetConversation / EndConversation: participants
# (SIF [LISTENERS]) switch to the conversation's talk/listen fidgets; ending
# restores them and idles the participants. The Sheep caller waits (`done`).
# The order matters (DIN 106P, Wilkes pouring a drink while Buchelli talks): a
# fidget only (re)starts after the participant's enter/exit anim, and entering
# first interrupts the running fidget (GasPlayer::Interrupt: a pour finishes
# and its USE CLEANUP anim plays). Otherwise the GAS anim starts beside the
# scripted one: the actor's half is refused, the prop's half (the bottle) plays.
func _on_conversation_changed(conversation: String, done := Callable()) -> void:
	var entering = conversation != ""
	var lookup = conversation if entering else _active_conversation
	var entries = []
	for entry in scene_conversations:
		if lookup != "" and str(entry.get("dialogue", "")).nocasecmp_to(lookup) == 0:
			entries.append(entry)
	# One wait per participant; `done` once all of them are through.
	var remaining = [entries.size() + 1]
	var finish_one = func() -> void:
		remaining[0] -= 1
		if remaining[0] == 0 and done.is_valid():
			done.call()
	if entering:
		_active_conversation = conversation
		_conversation_camera(conversation, true)
		for entry in entries:
			_enter_conversation_participant(entry, finish_one)
	else:
		if _active_conversation != "":
			_conversation_camera(_active_conversation, false)
		_active_conversation = ""
		# EndConversation: fidget slots are restored at once...
		for noun in _conversation_saved:
			var controller = fidgets.get(noun)
			if controller == null:
				continue
			controller.slots[GK3FidgetController.TALK] = _conversation_saved[noun][0]
			controller.slots[GK3FidgetController.LISTEN] = _conversation_saved[noun][1]
			_face_reset(noun)
		_conversation_saved.clear()
		# ...and each participant idles after its exit anim.
		for entry in entries:
			var controller = fidgets.get(str(entry.get("actor", "")).to_upper())
			_play_conversation_anim(str(entry.get("exit", "")), func() -> void:
				if controller != null:
					_start_idle_when_free(controller)
				finish_one.call())
	finish_one.call()

# gengine SetConversation, per participant: with a talk or listen fidget for the
# conversation, interrupt the current fidget (for talk), switch the slots, play
# the enter anim, then start listen (else talk; neither = keep idling).
func _enter_conversation_participant(entry: Dictionary, finished: Callable) -> void:
	var noun = str(entry.get("actor", "")).to_upper()
	var controller = fidgets.get(noun)
	var talk = str(entry.get("talk", ""))
	var listen = str(entry.get("listen", ""))
	if controller == null or (talk == "" and listen == ""):
		_play_conversation_anim(str(entry.get("enter", "")), finished)
		return
	controller.player.interrupt(true, func() -> void:
		# The fidget is replaced once the enter anim is over; until then the old
		# one must not start anything new.
		controller.active = GK3FidgetController.NONE
		controller.player.play(null)
		if not _conversation_saved.has(noun):
			_conversation_saved[noun] = [controller.slots[GK3FidgetController.TALK], controller.slots[GK3FidgetController.LISTEN]]
		if talk != "":
			controller.slots[GK3FidgetController.TALK] = talk
		if listen != "":
			controller.slots[GK3FidgetController.LISTEN] = listen
		var fidget_type = GK3FidgetController.LISTEN if listen != "" else GK3FidgetController.TALK
		_play_conversation_anim(str(entry.get("enter", "")), func() -> void:
			controller.start(fidget_type)
			finished.call()))

# Starts the idle fidget once the actor's scripted vertex anim is over.
# Deviation (timing): an ANM finishes when its last frame executes, one frame
# before its vertex anims end (gengine Animator vs VertexAnimator); an idle GAS
# started then has its first anim refused on the still-busy actor (gengine
# GKActor::StartAnimation fromAutoScript) while its props play: DIN 106P,
# Wilkes's idle pours right away (wi2Din106pIdle.gas), so the bottle poured alone.
func _start_idle_when_free(controller: GK3FidgetController) -> void:
	var model: GK3AnimatedModel = null
	for key in _fidgets_by_model:
		if _fidgets_by_model[key] == controller and animator != null:
			model = animator._models.get(key)
	for _i in 30:   # at most half a second at 60 fps
		if model == null or not is_instance_valid(self) or not model.is_playing() or model._from_autoscript:
			break
		await get_tree().process_frame
	controller.start(GK3FidgetController.IDLE)

# A conversation enter/exit anim (a missing one finishes at once, GK3Animator.start).
func _play_conversation_anim(anim: String, finished: Callable) -> void:
	if anim == "":
		finished.call()
	else:
		_get_animator().start(anim, { "finish": finished })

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
# `from_gas`: a walk started by the actor's own GAS (WALKTO); its walk anims
# count as autoscript anims, so they don't stop that GAS.
func _begin_walk_anims(anims: Dictionary, start_anim: String, still_walking: Callable, from_gas := false) -> void:
	var anim_player = _get_animator()
	if anims.stop != "":
		anim_player.stop(anims.stop)
	var start_loop = func() -> void:
		if still_walking.call() and anims.walk != "":
			anim_player.start(anims.walk, { "loop": true, "anchor": true, "from_autoscript": from_gas })
	if start_anim != "" and anim_player.load_animation(start_anim) != null:
		anim_player.start(start_anim, { "anchor": true, "finish": start_loop, "from_autoscript": from_gas })
	else:
		start_loop.call()

func _end_walk_anims(anims: Dictionary, finish := Callable(), from_gas := false) -> void:
	var anim_player = _get_animator()
	for key in ["start", "turn_left", "turn_right", "walk"]:
		if anims[key] != "":
			anim_player.stop(anims[key])
	if anims.stop != "" and anim_player.load_animation(anims.stop) != null:
		anim_player.start(anims.stop, { "anchor": true, "finish": finish, "from_autoscript": from_gas })
	elif finish.is_valid():
		finish.call()

# gengine GKActor::WalkTo*/TurnTo -> InterruptFidget(false): before a walk that
# isn't the fidget's own (GAS WALKTO), the actor's fidget plays its cleanups
# (e.g. Grace's GraCs2GetsOffchr after standing on the CS2 chair), walks to its
# interrupt position, applies CLEARFLAG/NEWIDLE, then the walk starts. Returns
# true if the walk was deferred until then; a newer walk request replaces the
# deferred one (several clicks while she climbs down).
var _fidget_interrupts := {}   # noun -> the deferred walk (Callable)

func _interrupt_fidget_then(noun: String, walk: Callable) -> bool:
	var key := noun.to_upper()
	if _fidget_interrupts.has(key):
		_fidget_interrupts[key] = walk
		return true
	var controller = fidgets.get(key)
	if controller == null or not controller.player.is_playing():
		return false
	_fidget_interrupts[key] = walk
	controller.player.interrupt(false, func() -> void:
		var deferred: Callable = _fidget_interrupts.get(key, Callable())
		_fidget_interrupts.erase(key)
		if deferred.is_valid():
			deferred.call())
	return true

# Walks an actor (ego or NPC) to a GK3 world position along the boundary.
func _walk_actor(noun: String, world_target: Vector3, done := Callable(), heading := NAN, exact := true, from_gas := false) -> void:
	var key = noun.to_upper()
	if key == ego_noun:
		_walk_ego(world_target, done, NAN if is_nan(heading) else _heading_to_player_yaw(heading), exact)
		return
	if not from_gas and _interrupt_fidget_then(key, func() -> void:
			_walk_actor(noun, world_target, done, heading, exact, true)):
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
		var path = walker_boundary.find_path(node.position, world_target, _walker_obstacles(key))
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
	var walk = { "node": node, "points": points, "speed": speed if speed > 0.0 else 37.0, "done": done, "heading": heading, "anims": anims, "model": model_name, "from_gas": from_gas }
	var previous = _npc_walks.get(key)
	_npc_walks[key] = walk   # a new walk replaces the old one (its callback is dropped)
	if previous == null and not points.is_empty():
		var goal: Vector3 = points[points.size() - 1]
		_begin_walk_anims(anims, _walk_start_anim(anims, node.position, rad_to_deg(node.rotation.y), goal), func() -> bool: return _npc_walks.has(key), from_gas)

# gengine Walker::StopWalk: the walk ends now. Path and finish callback are
# dropped (a Sheep thread waiting on it stays blocked, as in gengine) and the
# walk anims stop without the walk-stop anim.
func _stop_npc_walk(noun: String) -> void:
	var key := noun.to_upper()
	_fidget_interrupts.erase(key)
	var walk = _npc_walks.get(key)
	if walk == null:
		return
	_npc_walks.erase(key)
	var anim_player = _get_animator()
	var anims: Dictionary = walk.anims
	for anim_key in ["start", "turn_left", "turn_right", "walk", "stop"]:
		if str(anims.get(anim_key, "")) != "":
			anim_player.stop(anims[anim_key])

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
		if floor_y != null and not _actors_without_floor_snap.has(str(key).to_upper()):
			node.position.y = floor_y
		if points.is_empty():
			_npc_walks.erase(key)
			if not is_nan(float(walk.heading)):
				node.rotation.y = deg_to_rad(float(walk.heading))
			var walk_from_gas = bool(walk.get("from_gas", false))
			var walker_noun = str(key).to_upper()
			var walk_anims: Dictionary = walk.anims
			_end_walk_anims(walk_anims, func() -> void:
				if not walk_from_gas:
					_restart_idle_after_walk(walker_noun, str(walk_anims.get("stop", ""))), walk_from_gas)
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
	_timeblock_flow_id += 1
	var flow = _timeblock_flow_id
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
	_unload_scene_soundtracks()
	await _play_movie(old_timeblock + "end")
	if flow != _timeblock_flow_id:
		return
	# gengine GameProgress::StartTimeblock hides the video player (a held
	# PlayFullScreenMovieX(name, 0) frame when the timeblock has no end movie).
	_release_held_movie()
	# New timeblock now (the card shows it); still "changing" until Continue, so a
	# save made on the card reloads to the card (gengine LoadInternal).
	if scene_logic.progress != null:
		scene_logic.progress.set_timeblock(new_timeblock.to_upper())
	var screen = _get_timeblock_screen()
	screen.show_timeblock(new_timeblock)
	await screen.continued
	if flow != _timeblock_flow_id:
		return   # a save was loaded from the card
	if scene_logic.progress != null:
		scene_logic.progress.end_timeblock_change(new_timeblock.to_upper())
	await _play_movie(new_timeblock + "begin")
	if flow != _timeblock_flow_id:
		return
	changing_timeblock = false
	_change_scene(location.to_upper(), new_timeblock.to_upper(), done)

func _get_timeblock_screen() -> GK3TimeblockScreen:
	var screen = get_node_or_null("TimeblockLayer/TimeblockScreen") as GK3TimeblockScreen
	if screen != null:
		return screen
	var layer = CanvasLayer.new()
	layer.name = "TimeblockLayer"
	layer.layer = TIMEBLOCK_LAYER
	add_child(layer)
	screen = GK3TimeblockScreen.new()
	screen.texture_loader = func(texture_name: String) -> Texture2D: return _texture_by_name(texture_name)
	screen.text_loader = func(asset: String) -> String:
		if asset_loader.find_asset(current_result_data, asset).is_empty():
			return ""
		return asset_loader.read_asset(current_result_data, asset).get_string_from_ascii()
	screen.play_sound = func(sound: String) -> void: _play_sound(sound)
	screen.save_available = true
	screen.save_pressed.connect(open_save_screen)
	layer.add_child(screen)
	return screen

# Sheep / timeblock movie name -> the base name of its Data file. The shipped
# scripts pass names both with and without the extension ("DAY2-1.bik",
# "DAY3-1"); GK3.exe strips it the same way for the caption YAK (FUN_004d8021),
# gengine VideoHelper maps both forms to one file.
static func movie_base_name(movie_name: String) -> String:
	if movie_name.get_extension().to_lower() in ["bik", "avi"]:
		return movie_name.get_basename()
	return movie_name

# Where a movie is drawn in an area (gengine VideoPlayer::RefreshUI, letterbox on):
# fullscreen fits the area keeping the aspect ratio, but never above 2x the
# movie's size (the original engine's limit); not fullscreen (PlayMovie) is the
# movie's own size. Centred either way.
static func movie_rect(area: Vector2, video: Vector2, fullscreen: bool) -> Rect2:
	if video.x <= 0.0 or video.y <= 0.0:
		return Rect2(Vector2.ZERO, area)
	var s := 1.0
	if fullscreen:
		var box := Vector2(minf(area.x, video.x * 2.0), minf(area.y, video.y * 2.0))
		s = minf(box.x / video.x, box.y / video.y)
	var size := video * s
	return Rect2((area - size) * 0.5, size)

# Plays a GK3 movie (Bink/AVI in DataDir, converted to Ogg Theora with the launch
# sequence's bridge/FFmpeg helpers); Esc or a click skips. Returns at once if the
# movie doesn't exist (most timeblocks have none).
# - fullscreen=false is Sheep PlayMovie: native size over a translucent black
#   backdrop (gengine VideoPlayer::Play, alpha 160).
# - autoclose=false (PlayFullScreenMovieX(name, 0)) keeps the movie layer with its
#   last frame after the movie (gengine VideoPlayer mAutoclose). The shipped
#   scripts always follow those with SetLocation or another movie, so the frame
#   covers the change. It goes when the next movie starts, the next scene loads or
#   the timeblock flow hides it (`_release_held_movie`).
# - The movie layer pauses the scene's sounds and soundtracks and resumes them when
#   it closes (gengine VideoPlayer: mLayer.OverrideAudioState(true), Layer::Pushed).
func _play_movie(movie_name: String, autoclose := true, fullscreen := true) -> void:
	# An action skip doesn't play movies (gengine SheepAPI_Rendering
	# PlayFullScreenMovie: `if(!gActionManager.IsSkippingCurrentAction())`).
	# The timeblock flow's own movies still play (GameProgress uses VideoHelper).
	if _action_skipping and not changing_timeblock:
		return
	var base_name := movie_base_name(movie_name)
	var helper = load("res://scripts/launch_sequence.gd").new()
	var paths: Dictionary = helper._read_path_config()
	var data_dir = str(paths.get("data_dir", ""))
	var source = ""
	if data_dir != "":
		var dir = DirAccess.open(data_dir)
		if dir != null:
			for file_name in dir.get_files():
				if file_name.get_basename().nocasecmp_to(base_name) == 0 and file_name.get_extension().to_lower() in ["bik", "avi"]:
					source = file_name
					break
	if source == "":
		helper.free()
		return
	print("Movie: %s" % source)
	var video_path = helper._resolve_clip_video_path(paths, source, base_name.to_lower() + ".ogv")
	var stream = helper._load_video_stream_for_path(video_path) if video_path != "" else null
	if helper.ffmpeg_missing:
		_show_timed_notice(helper.FFMPEG_NOTICE, helper.FFMPEG_NOTICE_SECONDS)
	helper.free()
	if stream == null:
		push_warning("Movie %s could not be converted/loaded" % source)
		return
	var layer = CanvasLayer.new()
	layer.layer = 40
	add_child(layer)
	var backdrop = ColorRect.new()
	backdrop.color = Color.BLACK if fullscreen else Color(0, 0, 0, 160.0 / 255.0)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE   # clicks reach _unhandled_input (skip)
	layer.add_child(backdrop)
	var player = VideoStreamPlayer.new()
	player.mouse_filter = Control.MOUSE_FILTER_IGNORE
	player.expand = true
	player.stream = stream
	backdrop.add_child(player)
	var relayout = func() -> void:
		var texture: Texture2D = player.get_video_texture()
		var rect := movie_rect(backdrop.size, texture.get_size() if texture != null else Vector2.ZERO, fullscreen)
		player.position = rect.position
		player.size = rect.size
	backdrop.resized.connect(relayout)
	_pause_scene_audio()
	player.play()
	relayout.call()
	# The new movie covers a previous one's held frame; the audio stays paused.
	_release_held_movie(false)
	_movies_playing += 1
	# Captions: <movie>.YAK runs as an animation from the movie's start and
	# stops with it (GK3.exe FUN_004d8021 loads it, FUN_004d8378 starts it).
	var caption_yak = base_name.to_upper() + ".YAK"
	var has_captions = not asset_loader.find_asset(current_result_data, caption_yak).is_empty()
	if has_captions:
		_get_animator().start(caption_yak, { "is_yak": true })
	_movie_skip = false
	while player.is_playing() and not _movie_skip:
		relayout.call()   # the frame size is known once the first frame decodes
		await get_tree().process_frame
	if has_captions:
		_get_animator().stop(caption_yak)
		_clear_timed_captions(caption_yak)
	_movies_playing -= 1
	if not is_instance_valid(layer):
		return
	if autoclose:
		player.stop()
		layer.queue_free()
		_resume_scene_audio()
	else:
		player.paused = true   # the current (last) frame stays up
		_held_movie_layer = layer

# Closes a held PlayFullScreenMovieX(name, 0) layer (gengine VideoPlayer::Hide).
func _release_held_movie(resume_audio := true) -> void:
	if _held_movie_layer != null and is_instance_valid(_held_movie_layer):
		_held_movie_layer.queue_free()
	_held_movie_layer = null
	if resume_audio:
		_resume_scene_audio()

func _is_movie_audio_paused() -> bool:
	return _movies_playing > 0 or _held_movie_layer != null

# gengine AudioManager::SaveAudioState(sfx, vo, ambient): pauses every playing
# sound (Sheep/ANM/YAK sounds and soundtrack sounds); soundtracks don't advance
# while a movie layer is up (`_process`).
func _pause_scene_audio() -> void:
	for group in ["gk3_sounds", "gk3_soundtrack_sounds"]:
		for player in get_tree().get_nodes_in_group(group):
			if player.has_method("is_playing") and player.is_playing() and not player.stream_paused:
				player.stream_paused = true
				_movie_paused_audio.append(player)

# gengine AudioManager::RestoreAudioState (Layer::Popped).
func _resume_scene_audio() -> void:
	for player in _movie_paused_audio:
		if is_instance_valid(player):
			player.stream_paused = false
	_movie_paused_audio.clear()

# ---- Esc skip (gengine GameCamera ESC -> Scene::SkipCurrentAction) ----

const ACTION_SKIP_STEP := 0.1              # gengine PerformPendingActionSkip: UpdateGameWorld(0.1f)
const ACTION_SKIP_STEPS_PER_FRAME := 100   # 10 s of game time per rendered frame
const ACTION_SKIP_MAX_SECONDS := 900.0     # give up on an action that never ends

# Esc in the scene (no screen, action bar or option bar up). GameSettings
# esc_skip "action" (original): skip the current action. "line" (port
# addition): end the dialogue line being spoken. With no action, both skip
# walks (gengine Scene::SkipCurrentAction).
func _on_escape_skip() -> void:
	if scene_logic == null or not scene_logic.is_ready() or _action_skipping or changing_timeblock:
		return
	var acting: bool = scene_logic.actions.is_action_playing()
	var settings = _settings()
	var mode = str(settings.get("esc_skip")) if settings != null and settings.get("esc_skip") != null else "action"
	if mode == "line":
		if not _skip_dialogue_line() and not acting:
			_skip_walks()
	elif acting:
		_skip_current_action()
	else:
		_skip_walks()

# One-line skip: the newest YAK ends now (GK3Animator.skip_yak runs its cue, so
# the next line starts or the dialogue finishes); its VO and timed captions go.
func _skip_dialogue_line() -> bool:
	var yak := _get_animator().skip_yak()
	if yak == "":
		return false
	var key := yak.to_upper()
	for player in get_tree().get_nodes_in_group("gk3_sounds"):
		if str(player.get_meta("anim", "")) == key:
			player.stop()
			player.remove_from_group("gk3_sounds")
			player.queue_free()
	_clear_timed_captions(key)
	if dialogue_manager == null or not dialogue_manager.is_playing():
		_finish_caption(0.0)
	return true

# Every walking actor (ego or not) jumps to the end of its walk (gengine
# Walker::SkipToEnd; Scene::SkipCurrentAction skips all walkers).
func _skip_walks() -> void:
	if player_body != null and is_instance_valid(player_body) and player_body.is_walking():
		player_body.skip_to_end()
	if not _npc_walks.is_empty():
		_update_npc_walks(1.0e6)

# gengine ActionManager::PerformPendingActionSkip: stop the sounds that started
# with the action, run the game world in 0.1 s steps (no sounds, captions or
# movies; walks jump to their ends) until the action is over, stop the sounds
# again and clear the captions. gengine does it within one update; here up to
# ACTION_SKIP_STEPS_PER_FRAME steps run per frame, so anything waiting on a
# frame or signal can still resolve (most actions end within the first frame).
func _skip_current_action() -> void:
	var actions = scene_logic.actions
	var since: int = actions.action_started_msec
	print("Action skip: %s" % GK3ActionManager.describe(actions.current_action))
	_action_skipping = true
	_stop_sounds_since(since)
	var elapsed := 0.0
	while actions.is_action_playing() and elapsed < ACTION_SKIP_MAX_SECONDS and not changing_timeblock:
		for _i in ACTION_SKIP_STEPS_PER_FRAME:
			_advance_game_world(ACTION_SKIP_STEP)
			elapsed += ACTION_SKIP_STEP
			if not actions.is_action_playing() or changing_timeblock:
				break
		if actions.is_action_playing() and not changing_timeblock:
			await get_tree().process_frame
			if not is_instance_valid(self) or scene_logic == null:
				return
	if actions.is_action_playing() and not changing_timeblock:
		push_warning("Action skip: %s still running after %.0f s" % [GK3ActionManager.describe(actions.current_action), elapsed])
	_stop_sounds_since(since)
	_finish_caption(0.0)
	_clear_timed_captions()
	_action_skipping = false

# Stops the scene sounds started at or after `since_msec` and calls their
# `done`, so a Sheep PlaySound wait carries on (gengine StopOnOrAfterFrame).
func _stop_sounds_since(since_msec: int) -> void:
	for player in get_tree().get_nodes_in_group("gk3_sounds"):
		if not player.has_meta("started_msec") or int(player.get_meta("started_msec")) < since_msec:
			continue
		var done: Callable = player.get_meta("done", Callable())
		player.stop()
		player.remove_from_group("gk3_sounds")
		player.queue_free()
		if done.is_valid():
			done.call()

# One step of game time for the action skip: the time-driven parts of
# `_process`, the animator and the Sheep timers/VM.
func _advance_game_world(delta: float) -> void:
	_skip_walks()
	var camera = get_node_or_null("Camera3D") as Camera3D
	if camera != null:
		_update_camera_glide(camera, CAMERA_GLIDE_DURATION)
	_update_fidgets(delta)
	_update_heads(delta)
	if custom_scene != null:
		custom_scene.advance(delta)
	_get_animator().advance(delta)
	if player_body != null and is_instance_valid(player_body):
		_ground_player_body()
		_update_ego_walk_animation()
	if scene_logic != null and scene_logic.api != null:
		scene_logic.api.advance_time(delta)
		scene_logic.api.vm.tick()

# ---- Remaining scene sysfuncs (queries, moods, soundtracks, screens, ...) ----

# Sheep scene queries (gengine SheepAPI_Scene: DoesActorExist, DoesModelExist,
# IsActorNear, IsWalkingActorNear).
func _scene_query(kind: String, args: Array) -> Variant:
	match kind:
		"actor_exists":
			var noun = str(args[0]).to_upper()
			return noun == ego_noun or scene_actor_nodes.has(noun)
		"model_exists":
			var model = str(args[0])
			if scene_objects != null and (scene_objects.has_object(model) or scene_objects._boxes.has(model.to_lower())):
				return true
			return ego_model_name != "" and GK3Animator.model_key(model) == ego_model_name
		"actor_near", "walking_actor_near":
			var entry = scene_positions.get(_normalize_position_label(str(args[1])), {})
			if entry.is_empty():
				return false
			var noun = str(args[0]).to_upper()
			var position = _noun_world_position(noun)
			if kind == "walking_actor_near":
				# gengine uses the walk destination (where the actor will end up).
				if noun == ego_noun and player_body != null and player_body.is_walking():
					var goal = player_body._waypoints.back() if not player_body._waypoints.is_empty() else player_body._target_position
					var bsp_node = get_node_or_null("BSPPreview") as Node3D
					if goal != null and bsp_node != null:
						position = bsp_node.transform.affine_inverse() * (goal as Vector3)
				elif _npc_walks.has(noun) and not (_npc_walks[noun].points as Array).is_empty():
					position = _npc_walks[noun].points.back()
			if position == null:
				return false
			var d = Vector2((position as Vector3).x - entry.pos.x, (position as Vector3).z - entry.pos.z).length()
			return d < float(args[2])
	return false

func _on_scene_request(kind: String, args: Array, done: Callable) -> void:
	match kind:
		"eye_jitter":
			_eye_jitter_request(str(args[0]), str(args[1]))
		"glance":
			_glance(str(args[0]), args[1], args[2], int(args[3]), done)
			return
		"turn_head":
			_turn_head(str(args[0]), int(args[1]), int(args[2]), int(args[3]), done)
			return
		"lookit":
			_lookit(str(args[0]), args[1], str(args[2]), float(args[3]), bool(args[4]))
		"lookit_cancel":
			_lookit_cancel(str(args[0]))
		"set_mood":
			_set_mood(str(args[0]), str(args[1]))
		"clear_mood":
			_clear_mood(str(args[0]))
		"forced_camera_cuts":
			# Cinematic cuts are always on here; the flag only matters with cinematics off.
			forced_camera_cuts = bool(args[0])
		"camera_boundaries":
			camera_bounds_enabled = bool(args[0])
		"camera_boundary_model":
			_set_camera_block_model(str(args[0]), bool(args[1]))
		"camera_cut_x":
			# yaw/pitch in degrees + GK3 world position, like a SIF camera entry.
			var camera_node = get_node_or_null("Camera3D") as Camera3D
			if camera_node != null:
				_apply_room_camera_view(camera_node, { "name": "X", "pos": Vector3(float(args[2]), float(args[3]), float(args[4])), "angle": "{%f, %f}" % [float(args[0]), float(args[1])] }, false)
		"camera_fov":
			var camera_node = get_node_or_null("Camera3D") as Camera3D
			if camera_node != null:
				camera_node.fov = clamp(float(args[0]), 1.0, 179.0)
		"model_lighting":
			_set_model_lighting(str(args[0]), Color8(int(args[2]), int(args[3]), int(args[4])))
		"model_shadow":
			var mesh_instance = _model_mesh_instance(str(args[0]))
			if mesh_instance != null:
				mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if bool(args[1]) else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		"play_soundtrack":
			_play_soundtrack(str(args[0]))
		"stop_soundtrack":
			_stop_soundtracks(str(args[0]))
		"stop_all_soundtracks":
			_stop_soundtracks()
		"clear_region":
			_clear_region(str(args[0]), int(args[1]), str(args[3]), done)
			return
		"movie":
			# [name, autoclose, fullscreen]: PlayFullScreenMovie = autoclose 1,
			# PlayFullScreenMovieX passes its own, PlayMovie is not fullscreen.
			await _play_movie(str(args[0]), int(args[1]) != 0, args.size() < 3 or bool(args[2]))
		"death_screen":
			_show_death_screen()
		"finished_screen":
			_show_finished_screen()
		"binocs":
			show_binocs()
		"sidney":
			show_sidney()
		"driving":
			# gengine ShowDrivingInterface / FollowOnDrivingMap: returns at once.
			show_driving_screen(int(args[0]))
		"fingerprint":
			show_fingerprint(str(args[0]))
		"set_scene":
			# SetScene(<current scene>) goes back to the scene's own BSP.
			var target = str(args[0]).get_basename().to_upper()
			if target == _resolve_scene_asset_name(current_result_data, current_scene_key).get_basename().to_upper():
				_clear_scene_override()
			else:
				_override_scene_asset(str(args[0]))
		"boundary_map":
			if not current_result_data.is_empty():
				_load_walker_boundary({ "boundary": { "texture": str(args[0]), "size": Vector2(float(args[1]), float(args[2])), "offset": Vector2(float(args[3]), float(args[4])) } }, {})
		"unsupported_ui":
			push_warning("%s is not implemented yet" % args[0])
			if game_hud != null:
				game_hud.show_interaction_prompt("(%s not available yet)" % args[0])
	if done.is_valid():
		done.call()

func _model_mesh_instance(model_name: String) -> MeshInstance3D:
	if ego_model_name != "" and GK3Animator.model_key(model_name) == ego_model_name and player_body != null:
		return player_body.get_node_or_null("Body") as MeshInstance3D
	var world_root = get_node_or_null("BSPPreview/SceneEntities")
	if world_root != null:
		for child in world_root.get_children():
			if str(child.get_meta("model_name", "")).nocasecmp_to(model_name) == 0:
				return child.get_node_or_null("Mesh") as MeshInstance3D
	return null

# gengine SetModelLighting / GKObject::SetFixedLightingColor: the model is lit
# with a fixed color instead of the scene's lights.
func _set_model_lighting(model_name: String, color: Color) -> void:
	var mesh_instance = _model_mesh_instance(model_name)
	if mesh_instance == null or mesh_instance.mesh == null:
		return
	var model = animator._models.get(GK3Animator.model_key(model_name)) if animator != null else null
	if model != null and model.rig.lighting:
		model.set_meta("fixed_lighting", true)
		model.rig.ambient = color
		model.rig.light_color = Color.BLACK
		model.rig.dirty = true
		if model.apply_mesh.is_valid():
			model.apply_mesh.call(model.rig.build_mesh())
		return
	for i in range(mesh_instance.mesh.get_surface_count()):
		var material = mesh_instance.get_surface_override_material(i) if i < mesh_instance.get_surface_override_material_count() else null
		if material == null:
			material = mesh_instance.mesh.surface_get_material(i)
		if material is StandardMaterial3D:
			material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			material.albedo_color = Color(min(color.r * 2.0, 1.0), min(color.g * 2.0, 1.0), min(color.b * 2.0, 1.0))
	var prop_node := mesh_instance.get_parent()
	if prop_node != null:
		prop_node.set_meta("fixed_lighting", true)   # billboards stop relighting it
	if model != null:
		for material in model.rig.materials:
			if material is StandardMaterial3D:
				material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
				material.albedo_color = Color(min(color.r * 2.0, 1.0), min(color.g * 2.0, 1.0), min(color.b * 2.0, 1.0))

# gengine Walker::WalkOutOfRegion: if the actor stands in the boundary region,
# walk to the exit position; done once outside (or right away).
func _clear_region(actor: String, region: int, exit_position: String, done: Callable) -> void:
	var noun = actor.to_upper()
	var position = _noun_world_position(noun)
	if walker_boundary == null or position == null or walker_boundary.get_region_index(position) != region:
		if done.is_valid():
			done.call()
		return
	var entry = scene_positions.get(_normalize_position_label(exit_position), {})
	if entry.is_empty():
		if done.is_valid():
			done.call()
		return
	_walk_actor(noun, entry.pos, done, _parse_heading(entry.get("heading", "")), true)


# ---- Face moods and face textures (gengine FaceController) ----

# SetMood: play "<face><mood>on" (and remember "...off" for ClearMood).
func _set_mood(actor: String, mood: String) -> void:
	var face_id = _face_id_for(actor)
	if face_id == "":
		return
	var on_anim = face_id + mood + "on"
	var off_anim = face_id + mood + "off"
	var anim_player = _get_animator()
	if anim_player.load_animation(on_anim) == null or anim_player.load_animation(off_anim) == null:
		return
	_moods[actor.to_upper()] = off_anim
	anim_player.start(on_anim)

func _clear_mood(actor: String) -> void:
	var off_anim = str(_moods.get(actor.to_upper(), ""))
	if off_anim == "":
		return
	_moods.erase(actor.to_upper())
	_get_animator().start(off_anim)

func _face_id_for(actor: String) -> String:
	var key = actor.to_upper()
	if key == ego_noun:
		return ego_model_name.get_basename().to_upper()
	var node = scene_actor_nodes.get(key)
	return _model_name_of(node).get_basename().to_upper() if node != null and is_instance_valid(node) else ""

# Face layers: M = mouth (lip sync, FACETEX ... M), E = eyelids, H = forehead,
# blended onto the base face at the FACES.TXT offsets (gengine
# FaceController::UpdateFaceTexture).
func _set_face_layer(noun: String, element: String, texture_name: String) -> void:
	var face = _face_for(noun)
	if face.is_empty():
		return
	var layers: Dictionary = face.get("layers", {})
	if texture_name == "":
		layers.erase(element)
	else:
		# "tex/alpha" names: the first part is the texture (alpha comes from magenta keying).
		var image: Image = asset_loader.get_cached_texture_image(current_result_data, "%s.BMP" % texture_name.split("/")[0].to_upper())
		if image == null:
			image = asset_loader.get_cached_texture_image(current_result_data, "%s_%s.BMP" % [face.id, texture_name.split("/")[0].to_upper()])
		if image == null:
			return
		var copy = image.duplicate()
		copy.convert(Image.FORMAT_RGBA8)
		layers[element] = copy
	face["layers"] = layers
	_compose_face(face)

# Rebuilds the face texture: base, mouth, eyes, eyelids (a FACETEX one or the base
# eyelids with their alpha channel), forehead (gengine
# FaceController::UpdateFaceTexture order).
func _compose_face(face: Dictionary) -> void:
	var composed: Image = (face.base as Image).duplicate()
	var config: Dictionary = face.get("config", {})
	var layers: Dictionary = face.get("layers", {})
	if layers.has("M"):
		_blend_face_layer(composed, layers["M"], GK3FaceEyes.vec2(config, "mouth offset"))
	var eyes: Dictionary = face.get("eyes", {})
	if not eyes.is_empty():
		for side in ["left", "right"]:
			var grid: Dictionary = eyes[side]
			if grid.is_empty():
				continue
			# A glance wins over a look-at target while it runs.
			var look: Vector2 = eyes.look
			if float(eyes.glance_timer) <= 0.0 and not (eyes.target_look as Dictionary).is_empty():
				look = eyes.target_look[side]
			var position = GK3FaceEyes.eye_position(eyes[side + "_bias"], look, eyes.max_look)
			var placed = GK3FaceEyes.place(position, eyes.jitter, int(grid.a), int(grid.b))
			var cell: Image = grid.cells[placed.cell.y * int(grid.a) + placed.cell.x]
			var at = Vector2i(eyes[side + "_offset"]) + placed.pixel
			if face.has("eye_opening"):
				# Only through the eyelid opening (GK3FaceEyes.eye_opening).
				var shown = GK3FaceEyes.masked_cell(cell, at, face.eye_opening, Vector2i(GK3FaceEyes.vec2(config, "eyelids offset")))
				composed.blend_rect(shown, Rect2i(Vector2i.ZERO, shown.get_size()), at)
			else:
				composed.blit_rect(cell, Rect2i(Vector2i.ZERO, cell.get_size()), at)
	if layers.has("E"):
		_blend_face_layer(composed, layers["E"], GK3FaceEyes.vec2(config, "eyelids offset"))
	elif face.has("eyelids"):
		_blend_face_layer(composed, face.eyelids, GK3FaceEyes.vec2(config, "eyelids offset"))
	if layers.has("H"):
		_blend_face_layer(composed, layers["H"], GK3FaceEyes.vec2(config, "forehead offset"))
	(face.texture as ImageTexture).update(composed)

func _blend_face_layer(target: Image, layer: Image, offset: Vector2) -> void:
	target.blend_rect(layer, Rect2i(Vector2i.ZERO, layer.get_size()), Vector2i(offset))

# Eye jitter and glances (GK3.exe FUN_0040d955 / FUN_0040c94b / FUN_0040ca3d).
func _update_eyes(delta: float) -> void:
	var nouns = scene_actor_nodes.keys()
	if ego_noun != "":
		nouns.append(ego_noun)
	for noun in nouns:
		if noun != ego_noun:
			var node = scene_actor_nodes.get(noun)
			if node == null or not is_instance_valid(node) or not node.visible:
				continue
		var face = _face_for(noun)
		if face.is_empty() or not face.has("eyes"):
			continue
		var eyes: Dictionary = face.eyes
		var changed = false
		if float(eyes.glance_timer) > 0.0:
			eyes.glance_timer = float(eyes.glance_timer) - delta
			if float(eyes.glance_timer) <= 0.0:
				eyes.look = Vector2.ZERO
				changed = true
				var waiter: Callable = eyes.glance_done
				eyes.glance_done = Callable()
				if waiter.is_valid():
					waiter.call()
		eyes.jitter_timer = float(eyes.jitter_timer) - delta
		if float(eyes.jitter_timer) <= 0.0:
			# The first expiry only starts the clock (FUN_0040d955 checks the time is set).
			if float(eyes.jitter_timer) > -1.0 and bool(eyes.jitter_enabled):
				var jitter = GK3FaceEyes.roll_jitter(eyes.max_jitter, _eye_rng)
				if jitter != eyes.jitter:
					eyes.jitter = jitter
					changed = true
			eyes.jitter_timer = GK3FaceEyes.roll_jitter_interval(eyes.jitter_frequency, _eye_rng)
		if changed:
			_compose_face(face)

# Enable/DisableEyeJitter, EyeJitter (FUN_0040c926 / FUN_0040c94b).
func _eye_jitter_request(actor: String, mode: String) -> void:
	var face = _face_for(actor)
	if face.is_empty() or not face.has("eyes"):
		return
	var eyes: Dictionary = face.eyes
	match mode:
		"enable", "disable":
			var on = mode == "enable"
			if bool(eyes.jitter_enabled) != on:
				eyes.jitter_enabled = on
				if not on:
					eyes.jitter = Vector2i.ZERO
		"jitter":
			eyes.jitter = GK3FaceEyes.roll_jitter(eyes.max_jitter, _eye_rng)
	_compose_face(face)

# Glance / GlanceX: both eyes look -percent * Max Look Distance / 100 for ms,
# then back (FUN_004a8a2b checks -100..100 and ms > 0; FUN_0040ca3d). A new
# glance replaces a running one.
func _glance(actor: String, left: Vector2i, right: Vector2i, ms: int, done: Callable) -> void:
	var face = _face_for(actor)
	if face.is_empty() or not face.has("eyes") or ms <= 0 or absi(left.x) > 100 or absi(left.y) > 100 or absi(right.x) > 100 or absi(right.y) > 100:
		if done.is_valid():
			done.call()
		return
	var eyes: Dictionary = face.eyes
	var previous: Callable = eyes.glance_done
	# The look is one offset for both eyes here; GlanceX's separate eyes are averaged.
	var percent = Vector2(left + right) / 2.0
	eyes.look = Vector2(-percent.x * eyes.max_look.x, -percent.y * eyes.max_look.y) * 0.01
	eyes.glance_timer = ms / 1000.0
	eyes.glance_done = done
	_compose_face(face)
	if previous.is_valid():
		previous.call()


# ---- Head turning and look-at (GK3HeadTurn) ----

# The actor's head turn state, built on first use: { head, model, config, look,
# hold, done }, or {} when the actor can't turn its head (no HeadFOV or no
# <model>TurnHeadL/R/Up/Down anims).
func _head_for(noun: String) -> Dictionary:
	var key = noun.to_upper()
	if _head_turns.has(key):
		return _head_turns[key]
	var state = {}
	var model_name = ""
	if key == ego_noun and player_body != null:
		model_name = ego_model_name
	else:
		var node = scene_actor_nodes.get(key)
		if node != null and is_instance_valid(node):
			model_name = _model_name_of(node)
	var code = model_name.get_basename().to_upper()
	_character_config(code)    # parses CHARACTERS.TXT once
	var config: Dictionary = character_configs.get(code, {})
	if code != "" and config.get("head_fov") is Vector4:
		var anims = {}
		var fps = 15
		for suffix in GK3HeadTurn.ANIMS:
			var anim = _get_animator().load_animation(code + "TURNHEAD" + suffix)
			if anim == null:
				break
			fps = anim.frames_per_second
			for node in anim.vertex_nodes:
				var act = _get_animator().load_vertex_animation(str(node.act))
				if act != null and act.model_name.get_basename().to_upper() == code:
					anims[suffix] = act
					break
		var head = GK3HeadTurn.new()
		var model = _get_animator()._model(model_name) if anims.size() == 4 else null
		if model != null and head.setup(anims, config.head_fov, config.get("head_comfortable_fov"), fps):
			state = { "head": head, "model": model, "config": config, "hold": 0.0, "done": Callable() }
	_head_turns[key] = state
	return state

# TurnHead(actor, percentX, percentY, ms): GK3.exe FUN_004a9b94 checks the actor
# exists, -100 <= percent <= 100 and ms > 0; FUN_004b4c97 turns the
# head and holds it for ms, then it goes back to center (FUN_004b52f6 ->
# FUN_004b4e93). The wait ends with the hold.
func _turn_head(actor: String, percent_x: int, percent_y: int, ms: int, done: Callable) -> void:
	var state = _head_for(actor)
	if state.is_empty() or absi(percent_x) > 100 or absi(percent_y) > 100 or ms <= 0:
		if done.is_valid():
			done.call()
		return
	var head: GK3HeadTurn = state.head
	var previous: Callable = state.done
	_end_look(actor.to_upper())
	head.set_angles(head.turn_head_angles(percent_x, percent_y))
	state.hold = ms / 1000.0
	state.done = done
	if previous.is_valid():
		previous.call()

# Lookit*(actor, target, components, seconds[, quick]): FUN_004a94b5 parses the
# components (FUN_004a8df3) and starts a look for seconds * 1000 ms
# (FUN_00415a76; under 1 ms = no time limit). target: { actor } / { model } /
# { noun } / { point: Vector3 }. A new look replaces the actor's current one.
func _lookit(actor: String, target: Dictionary, components: String, seconds: float, quick: bool) -> void:
	var parts = GK3HeadTurn.parse_components(components)
	var key = actor.to_upper()
	var face = _face_for(key)
	var eyes = bool(parts.eyes) and face.has("eyes")
	var head_state = _head_for(key) if bool(parts.head) else {}
	if not eyes and head_state.is_empty() and not (bool(parts.body) and _noun_world_position(key) != null):
		return
	_end_look(key)
	var ms = int(seconds * 1000.0)
	_looks[key] = { "target": target, "remaining": ms / 1000.0, "forever": ms < 1, "quick": quick,
		"eyes": eyes, "head": not head_state.is_empty(), "body": bool(parts.body) }
	if not head_state.is_empty():
		head_state.hold = 0.0

# LookitCancel: ends the look (FUN_00409b6b -> FUN_00415d9b).
func _lookit_cancel(actor: String) -> void:
	_end_look(actor.to_upper())

# A look ends: the eyes and head go back to center (FUN_004b52f6 -> FUN_004b4e93).
func _end_look(key: String) -> void:
	var look: Dictionary = _looks.get(key, {})
	if look.is_empty():
		return
	_looks.erase(key)
	if bool(look.eyes):
		var face = _face_for(key)
		if face.has("eyes") and not (face.eyes.target_look as Dictionary).is_empty():
			face.eyes.target_look = {}
			_compose_face(face)
	if bool(look.head):
		var head_state = _head_for(key)
		if not head_state.is_empty():
			(head_state.head as GK3HeadTurn).center()

# A look target's position in world (BSP) space, or null.
func _look_target_position(target: Dictionary) -> Variant:
	if target.has("point"):
		return target.point
	if target.has("actor"):
		var other = _head_position(str(target.actor))
		if other != null:
			return other
		return _noun_world_position(str(target.actor))
	if scene_objects != null:
		var names = [str(target.model)] if target.has("model") else scene_objects.names_for_noun(str(target.get("noun", "")))
		for n in names:
			var box = scene_objects.get_world_aabb(n)
			if box.size != Vector3.ZERO:
				return box.get_center()
	return null

# An actor's head center in world space: the head mesh (CHARACTERS.TXT
# HeadMeshIndex), else the floor point raised by WalkerHeight - 5 (FUN_00409601).
func _head_position(noun: String) -> Variant:
	var key = noun.to_upper()
	var model_name = ego_model_name if key == ego_noun else ""
	if model_name == "":
		var node = scene_actor_nodes.get(key)
		if node == null or not is_instance_valid(node):
			return null
		model_name = _model_name_of(node)
	_character_config(model_name)
	var config: Dictionary = character_configs.get(model_name.get_basename().to_upper(), {})
	var model = _get_animator()._model(model_name)
	if model != null:
		var center = model.rig.mesh_center(int(config.get("head_mesh", -1)))
		if center != null:
			return model.model_world * (center as Vector3)
	var feet = _noun_world_position(key)
	if feet == null:
		return null
	return (feet as Vector3) + Vector3(0.0, float(config.get("walker_height", 0.0)) - 5.0, 0.0)

# World facing (flat) of an actor from its GK3 heading (0 = +Z, atan2(x, z)).
func _actor_forward(noun: String) -> Vector3:
	var key = noun.to_upper()
	var heading = 0.0
	if key == ego_noun and player_body != null and is_instance_valid(player_body):
		heading = -player_body.rotation.y
	else:
		var node = scene_actor_nodes.get(key)
		if node != null and is_instance_valid(node):
			heading = node.rotation.y
	return Vector3(sin(heading), 0.0, cos(heading))

# A world-space target in the actor's head frame (FUN_00409601): from the head
# center, turned by -(heading + head yaw) and the head pitch, minus Head Center
# Offset. Also returns the body frame (heading only). null without a head position.
func _look_frames(key: String, world_target: Vector3, head_angles: Vector2, face_config: Dictionary) -> Variant:
	var origin = _head_position(key)
	if origin == null:
		return null
	var v = world_target - (origin as Vector3)
	var forward = _actor_forward(key)
	var right = Vector3.UP.cross(forward)
	var body = Vector3(v.dot(right), v.y, v.dot(forward))
	var cy = cos(head_angles.x)
	var sy = sin(head_angles.x)
	var turned = Vector3(body.x * cy - body.z * sy, body.y, body.x * sy + body.z * cy)
	var cp = cos(head_angles.y)
	var sp = sin(head_angles.y)
	var head = Vector3(turned.x, turned.y * cp + turned.z * sp, -turned.y * sp + turned.z * cp)
	var offset_parts = str(face_config.get("head center offset", "0,0,0")).split(",")
	if offset_parts.size() >= 3:
		head -= Vector3(offset_parts[0].to_float(), offset_parts[1].to_float(), offset_parts[2].to_float())
	return { "body": body, "head": head }

# Per-frame look (FUN_0041607b) and the eye look action (FUN_0040dec3).
func _update_looks(delta: float) -> void:
	for key in _looks.keys():
		var look: Dictionary = _looks[key]
		var target = _look_target_position(look.target)
		var face = _face_for(key)
		var config: Dictionary = face.get("config", {})
		var head_state = _head_for(key) if bool(look.head) else {}
		var head: GK3HeadTurn = head_state.head if not head_state.is_empty() else null
		if target != null:
			var frames = _look_frames(key, target, head.current_angles() if head != null else Vector2.ZERO, config)
			if frames != null:
				var radius = float(str(config.get("head radius", "4.0")).to_float())
				var centers = GK3FaceEyes.eye_centers(float(str(config.get("eye separation", "2.5")).to_float()), radius)
				var fov = GK3FaceEyes.fov_radians(config, "eye field of view", Vector2(deg_to_rad(120), deg_to_rad(90)))
				var eyes_handle = false
				if bool(look.eyes):
					# Eyes first: a non-quick look that may turn the head uses the short FOV.
					var check_fov = fov if bool(look.quick) or head == null else GK3FaceEyes.fov_radians(config, "eye short field of view", fov * 0.75)
					eyes_handle = GK3FaceEyes.eyes_reach(GK3FaceEyes.eye_angles(frames.head, centers, radius), check_fov)
				# FUN_0041607b: the body may turn when the look has 'b' and the actor stands
				# idle (walker state 5); then the head's yaw is clamped (FUN_004b50e9).
				var body_free = bool(look.body) and not _actor_turning_or_walking(key)
				var head_fits = false
				if head != null and not eyes_handle:
					head_fits = head.track(frames.body, bool(look.quick), body_free)
				# The body turns only if neither the eyes nor the head reach the target.
				if body_free and not eyes_handle and not head_fits:
					_look_body_turn(key, target)
				if bool(look.eyes):
					# The eyes follow from where the head is now.
					var now = _look_frames(key, target, head.current_angles() if head != null else Vector2.ZERO, config)
					if now == null:
						now = frames
					var result = GK3FaceEyes.look_for_angles(GK3FaceEyes.eye_angles(now.head, centers, radius), fov, face.eyes.max_look)
					var wanted = { "left": result.left, "right": result.right } if bool(result.reached) else {}
					if wanted != face.eyes.target_look:
						face.eyes.target_look = wanted
						_compose_face(face)
			elif bool(look.body) and not _actor_turning_or_walking(key):
				_look_body_turn(key, target)    # no head position: the body alone turns
		if not bool(look.forever):
			look.remaining = float(look.remaining) - delta
			if float(look.remaining) <= 0.0:
				_end_look(key)

# Turns the actor in place to face the look target if it's more than 6 degrees off
# (GK3HeadTurn.body_turn_heading). The exe sends the walker a turn at the actor's
# own position (FUN_0041d29c); the ego uses its walker turn (turn_to), NPCs turn
# at the same rate here. Turn animations aren't played.
func _look_body_turn(key: String, target: Vector3) -> void:
	var feet = _noun_world_position(key)
	if feet == null:
		return
	var forward = _actor_forward(key)
	var heading = GK3HeadTurn.body_turn_heading(feet as Vector3, atan2(forward.x, forward.z), target)
	if heading == null:
		return
	if key == ego_noun and player_body != null and is_instance_valid(player_body):
		player_body.turn_to(_heading_to_player_yaw(rad_to_deg(float(heading))))
	elif scene_actor_nodes.has(key):
		_body_turns[key] = float(heading)

func _actor_turning_or_walking(key: String) -> bool:
	if key == ego_noun and player_body != null and is_instance_valid(player_body):
		return player_body.is_walking()
	return _npc_walks.has(key) or _body_turns.has(key)

# NPC body turns: rotate toward the heading at the ego walker's rate
# (player_character ROTATION_SPEED / TURN_DONE_ANGLE).
func _update_body_turns(delta: float) -> void:
	for key in _body_turns.keys():
		var node = scene_actor_nodes.get(key)
		if node == null or not is_instance_valid(node):
			_body_turns.erase(key)
			continue
		var want: float = _body_turns[key]
		node.rotation.y = lerp_angle(node.rotation.y, want, clampf(10.0 * delta, 0.0, 1.0))
		if absf(angle_difference(node.rotation.y, want)) <= 0.05:
			node.rotation.y = want
			_body_turns.erase(key)

func _update_heads(delta: float) -> void:
	_update_body_turns(delta)
	_update_looks(delta)
	for noun in _head_turns:
		var state: Dictionary = _head_turns[noun]
		if state.is_empty():
			continue
		var head: GK3HeadTurn = state.head
		if float(state.hold) > 0.0:
			state.hold = float(state.hold) - delta
			if float(state.hold) <= 0.0:
				state.hold = 0.0
				head.center()
				var waiter: Callable = state.done
				state.done = Callable()
				if waiter.is_valid():
					waiter.call()
		head.advance(delta)
		if head.dirty:
			head.dirty = false
			var model: GK3AnimatedModel = state.model
			model.rig.set_mesh_deltas(head.mesh_deltas())
			model._commit()


# ---- Soundtracks (.STK; GK3SoundtrackPlayer) ----

func _get_soundtrack_player() -> GK3SoundtrackPlayer:
	if soundtracks == null:
		soundtracks = GK3SoundtrackPlayer.new()
		soundtracks.start_sound = _start_soundtrack_sound
		soundtracks.stop_sound = _stop_soundtrack_sound
		soundtracks.update_sound = _follow_soundtrack_sound
	return soundtracks

# Parsed soundtrack by name ({} if missing), cached per name.
func _load_soundtrack(soundtrack_name: String) -> Dictionary:
	var key = soundtrack_name.get_basename().to_upper()
	if _soundtrack_cache.has(key):
		return _soundtrack_cache[key]
	var asset = soundtrack_name if soundtrack_name.get_extension() != "" else soundtrack_name + ".STK"
	var parsed = {}
	if asset_loader.find_asset(current_result_data, asset).is_empty():
		push_warning("Soundtrack %s not found" % asset)
	else:
		var data = asset_loader.read_asset(current_result_data, asset)
		parsed = GK3SoundtrackPlayer.parse(data.get_string_from_ascii())
	_soundtrack_cache[key] = parsed
	return parsed

# Sheep PlaySoundTrack, ANM PLAYSOUNDTRACK / PLAYSOUNDTRACKTBS (non_looping).
func _play_soundtrack(soundtrack_name: String, non_looping := false) -> void:
	var parsed = _load_soundtrack(soundtrack_name)
	if parsed.is_empty():
		return
	_get_soundtrack_player().play(soundtrack_name, parsed, non_looping)

# StopSoundTrack / StopAllSoundTracks: the current sound ends by its node's
# stop method; force also cuts play-to-end sounds.
func _stop_soundtracks(soundtrack_name := "", force := false) -> void:
	if soundtracks == null:
		return
	if soundtrack_name == "":
		soundtracks.stop_all(force)
	else:
		soundtracks.stop(soundtrack_name, force)

# Scene unload (gengine Scene::Unload + the SoundtrackPlayer's destructor): the
# SIF [AMBIENT] soundtracks stop forced, the rest by their stop methods.
func _unload_scene_soundtracks() -> void:
	for soundtrack_name in _scene_soundtracks:
		_stop_soundtracks(str(soundtrack_name), true)
	_scene_soundtracks.clear()
	_stop_soundtracks()

# The STK SoundType picks the bus: Music -> Music, anything else (SFX, Ambient) -> SFX.
func _start_soundtrack_sound(node: Dictionary, sound_type: String, from_seconds: float) -> Dictionary:
	var bus := GameSettingsScript.bus_for("music" if sound_type.to_lower().contains("music") else "sfx")
	var stream = _sound_stream(str(node.name))
	if stream == null:
		return {}
	var volume_db = linear_to_db(clamp(float(node.volume) / 100.0, 0.001, 1.0))
	var player: Node
	var world_root = get_node_or_null("BSPPreview/SceneEntities") as Node3D
	if bool(node.is_3d) and world_root != null:
		var p3 = AudioStreamPlayer3D.new()
		var preview_scale = _get_bsp_preview_scale()
		p3.position = _soundtrack_follow_position(str(node.follow), node.position)
		p3.unit_size = max(float(node.min_dist), 30.0) * preview_scale
		p3.max_distance = float(node.max_dist) * preview_scale
		p3.stream = stream
		p3.volume_db = volume_db
		p3.bus = bus
		world_root.add_child(p3)
		player = p3
	else:
		var p2 = AudioStreamPlayer.new()
		p2.stream = stream
		p2.volume_db = volume_db
		p2.bus = bus
		add_child(p2)
		player = p2
	player.add_to_group("gk3_soundtrack_sounds")
	var fade_in = float(node.fade_in_ms) / 1000.0
	if fade_in > 0.0 and from_seconds <= 0.0:
		player.volume_db = -80.0
		create_tween().tween_property(player, "volume_db", volume_db, fade_in)
	player.call("play", from_seconds)
	if bool(node.loop):
		player.finished.connect(func() -> void: player.call("play"))
	else:
		player.finished.connect(player.queue_free)
	return { "handle": player, "duration": stream.get_length() }

func _stop_soundtrack_sound(handle: Variant, fade_seconds: float) -> void:
	var player = handle as Node
	if player == null or not is_instance_valid(player):
		return
	if fade_seconds <= 0.0:
		player.call("stop")
		player.queue_free()
		return
	var tween = create_tween()
	tween.tween_property(player, "volume_db", -80.0, fade_seconds)
	tween.tween_callback(player.queue_free)

func _follow_soundtrack_sound(handle: Variant, follow: String) -> void:
	var player = handle as Node3D
	if player != null and is_instance_valid(player):
		player.position = _soundtrack_follow_position(follow, player.position)

# A Follow sound plays at its model's bounding-box centre (gengine
# GKObject::GetAudioPosition); fallback = the node's X/Y/Z.
func _soundtrack_follow_position(follow: String, fallback: Vector3) -> Vector3:
	if follow == "":
		return fallback
	if scene_objects != null:
		var box = scene_objects.get_world_aabb(follow)
		if box.size != Vector3.ZERO:
			return box.get_center()
	var noun_position = _noun_world_position(follow)
	return noun_position if noun_position != null else fallback


# ---- Death / finished screens (gengine DeathScreen / FinishedScreen) ----

# A 640x480 image screen scaled to fit; buttons = [{ prefix, x (from bottom
# center), callback, disabled }].
func _image_screen(screen_name: String, background: String, buttons: Array) -> Control:
	var layer = CanvasLayer.new()
	layer.name = screen_name
	layer.layer = 35
	add_child(layer)
	var root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	layer.add_child(root)
	var black = ColorRect.new()
	black.color = Color.BLACK
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(black)
	var canvas = Control.new()
	canvas.size = Vector2(640, 480)
	canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(canvas)
	var bg = TextureRect.new()
	bg.texture = _texture_by_name(background)
	bg.size = Vector2(640, 480)
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(bg)
	for spec in buttons:
		var button = TextureButton.new()
		button.texture_normal = _texture_by_name(spec.prefix + "_N")
		button.texture_hover = _texture_by_name(spec.prefix + "_H")
		button.texture_pressed = _texture_by_name(spec.prefix + "_D")
		button.texture_disabled = _texture_by_name(spec.prefix + "_X")
		var s = button.texture_normal.get_size() if button.texture_normal != null else Vector2(80, 30)
		button.size = s
		button.position = Vector2(320 + float(spec.x) - s.x * 0.5, 480 - 24 - s.y)
		button.disabled = spec.get("disabled", false)
		button.pressed.connect(spec.callback)
		canvas.add_child(button)
	var fit = func() -> void:
		var view = get_viewport().get_visible_rect().size
		var sc = min(view.x / 640.0, view.y / 480.0)
		canvas.scale = Vector2(sc, sc)
		canvas.position = (view - Vector2(640, 480) * sc) * 0.5
	fit.call()
	get_viewport().size_changed.connect(fit)
	return root

func _show_death_screen() -> void:
	if get_node_or_null("DeathScreen") != null:
		return
	_play_sound("TEMPLEDEATHTAG.WAV")
	# GK3.exe FUN_004d5b85 (death layer shown): the scene class gets "restart"
	# (no callback). Only Bridge/Chess/Circle handle that name.
	if custom_scene != null and custom_scene.kind.to_lower() in ["bridge", "chess", "circle"]:
		custom_scene.scene_function("restart", Callable())
	var location = str(scene_logic.progress.get_location()) if scene_logic != null and scene_logic.progress != null else current_scene_key
	_image_screen("DeathScreen", "DEATHSCREEN", [
		{ "prefix": "DS_RTRY", "x": -98, "callback": func() -> void:
			var screen = get_node_or_null("DeathScreen")
			if screen != null:
				screen.queue_free()
			# Scenes can react to Retry with "<location>:PostDeath$" (gengine DeathScreen).
			scene_logic.actions.execute_custom_action("SHEEP_COMMAND", "NONE", "NONE", "wait CallSheep(\"%s\", \"PostDeath$\")" % location) },
		{ "prefix": "DS_REST", "x": 0, "callback": open_load_screen, "disabled": GK3SaveManager.list_saves().is_empty() },
		{ "prefix": "DS_QUIT", "x": 98, "callback": func() -> void: get_tree().quit() },
	])

func _show_finished_screen() -> void:
	var root = _image_screen("FinishedScreen", "FINISHED", [])
	# Any input quits (gengine FinishedScreen).
	root.gui_input.connect(func(event: InputEvent) -> void:
		if (event is InputEventMouseButton or event is InputEventKey) and event.is_pressed():
			get_tree().quit())

# ---- Inventory screens (gengine InventoryManager, InventoryScreen, InventoryInspectScreen) ----

func _inventory_node() -> Node:
	if scene_logic != null and scene_logic.inventory != null:
		return scene_logic.inventory
	return get_node_or_null("/root/InventoryManager")

func _ego_name() -> String:
	return str(scene_logic.progress.get_ego()) if scene_logic != null and scene_logic.progress != null else "GABRIEL"

func _ui_image(asset: String) -> Image:
	if asset_loader == null or asset_loader.find_asset(current_result_data, asset).is_empty():
		return null
	return asset_loader.get_cached_texture_image(current_result_data, asset)

# An item's texture by kind (gengine GetInventoryItem*Texture). Kinds:
# - "list": <prefix>9 or <prefix>_9, with alpha taken from the red channel
#   of <prefix>9_OP (Texture::ApplyAlphaChannel on a palettized mask).
# - "icon": <prefix>3 or <prefix>_3.
# - "closeup": <prefix>6, <prefix>6_ALPHA or <prefix>_6_ALPHA.
func _inventory_item_texture(item: String, kind: String) -> Texture2D:
	var key = kind + ":" + item.to_upper()
	if _inventory_texture_cache.has(key):
		return _inventory_texture_cache[key]
	var inventory = _inventory_node()
	var prefix = (str(inventory.get_texture_prefix(item)) if inventory != null and inventory.has_method("get_texture_prefix") else item).to_upper()
	var suffixes = { "list": ["9", "_9"], "icon": ["3", "_3"], "closeup": ["6", "6_ALPHA", "_6_ALPHA"] }.get(kind, [])
	var image: Image = null
	for suffix in suffixes:
		image = _ui_image(prefix + suffix + ".BMP")
		if image != null:
			break
	if image != null and kind == "list":
		for mask_name in [prefix + "9_OP.BMP", prefix + "_9_OP.BMP"]:
			var mask = _ui_image(mask_name)
			if mask == null or mask.get_size() != image.get_size():
				continue
			image = image.duplicate()
			image.convert(Image.FORMAT_RGBA8)
			for y in image.get_height():
				for x in image.get_width():
					var c = image.get_pixel(x, y)
					c.a = mask.get_pixel(x, y).r
					image.set_pixel(x, y, c)
			break
	var texture: Texture2D = ImageTexture.create_from_image(image) if image != null else null
	_inventory_texture_cache[key] = texture
	return texture

func _get_inventory_screen() -> GK3InventoryScreen:
	var screen = get_node_or_null("InventoryLayer/InventoryScreen") as GK3InventoryScreen
	if screen != null:
		return screen
	var layer = CanvasLayer.new()
	layer.name = "InventoryLayer"
	layer.layer = INVENTORY_LAYER   # below the action bar (20)
	add_child(layer)
	screen = GK3InventoryScreen.new()
	screen.item_texture_loader = func(item: String) -> Texture2D: return _inventory_item_texture(item, "list")
	screen.texture_loader = _texture_by_name
	screen.can_exit = func() -> bool: return _can_exit_inventory_screens() and not _get_inventory_inspect_screen().is_showing()
	screen.item_clicked.connect(func(item: String) -> void: _show_inventory_bar(item, false))
	screen.closed.connect(_on_inventory_screens_changed)
	layer.add_child(screen)
	return screen

func _get_inventory_inspect_screen() -> GK3InventoryInspectScreen:
	var screen = get_node_or_null("InventoryInspectLayer/InventoryInspectScreen") as GK3InventoryInspectScreen
	if screen != null:
		return screen
	var layer = CanvasLayer.new()
	layer.name = "InventoryInspectLayer"
	layer.layer = INVENTORY_INSPECT_LAYER
	add_child(layer)
	screen = GK3InventoryInspectScreen.new()
	screen.texture_loader = _texture_by_name
	screen.can_exit = _can_exit_inventory_screens
	screen.clicked.connect(func(noun: String) -> void: _show_inventory_bar(noun, true))
	screen.closed.connect(_on_inventory_screens_changed)
	layer.add_child(screen)
	return screen

# gengine GK3UI::CanExitScreen: not while an action plays or a bar is up.
func _can_exit_inventory_screens() -> bool:
	if scene_logic != null and scene_logic.is_ready() and scene_logic.actions.is_action_playing():
		return false
	return action_bar == null or not action_bar.is_showing()

func is_inventory_showing() -> bool:
	var screen = get_node_or_null("InventoryLayer/InventoryScreen")
	return screen != null and screen.is_showing()

func is_inventory_inspect_showing() -> bool:
	var screen = get_node_or_null("InventoryInspectLayer/InventoryInspectScreen")
	return screen != null and screen.is_showing()

func show_inventory() -> void:
	var inventory = _inventory_node()
	if inventory == null:
		return
	var ego = _ego_name()
	_get_inventory_screen().show_inventory(ego, inventory.get_items_for(ego), str(inventory.get_active_item_for(ego)))
	_on_inventory_screens_changed()

# gengine SheepAPI HideInventory: a close-up above the inventory closes first.
func hide_inventory() -> void:
	if is_inventory_showing() and is_inventory_inspect_showing():
		_get_inventory_inspect_screen().hide_inspect()
	if is_inventory_showing():
		_get_inventory_screen().hide_inventory()

# "" = the ego's active item (gengine InventoryManager::InventoryInspect()).
func inventory_inspect(item: String) -> void:
	var inventory = _inventory_node()
	if inventory == null:
		return
	var ego = _ego_name()
	if item == "":
		item = str(inventory.get_active_item_for(ego))
	if item == "":
		return
	var get_flag = func(flag: String) -> bool: return scene_logic != null and scene_logic.progress != null and bool(scene_logic.progress.get_flag(flag))
	_get_inventory_inspect_screen().show_item(item, _inventory_item_texture(item, "closeup"), inventory.has_item_for(ego, item), get_flag)
	_on_inventory_screens_changed()

func inventory_uninspect() -> void:
	if is_inventory_inspect_showing():
		_get_inventory_inspect_screen().hide_inspect()

# Sheep IsTopLayerInventory and the action bar's PICKUP filtering follow this.
func _on_inventory_screens_changed() -> void:
	if scene_logic != null and scene_logic.api != null:
		scene_logic.api.inventory_showing = is_inventory_showing() or is_inventory_inspect_showing()
	var showing = is_inventory_showing() or is_inventory_inspect_showing()
	if showing:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	# The full-screen layers replace the HUD (the original has none there).
	if game_hud != null:
		game_hud.visible = not showing

# Items can come and go while the grid is up (combining, eating the candy).
func _on_inventory_contents_changed() -> void:
	if is_inventory_showing():
		var inventory = _inventory_node()
		var ego = _ego_name()
		_get_inventory_screen().refresh(inventory.get_items_for(ego), str(inventory.get_active_item_for(ego)))
	if game_hud != null and game_hud.has_method("refresh_active_item"):
		game_hud.refresh_active_item()

# An inventory item's action bar (grid or close-up): the item's NVC verbs, the
# active item, CANCEL, plus PICKUP/INSPECT/INSPECT_UNDO (with_inventory_verbs).
func _show_inventory_bar(noun: String, closeup: bool) -> void:
	if scene_logic == null or not scene_logic.is_ready():
		return
	var inventory = _inventory_node()
	var ego = _ego_name()
	var active_item = str(inventory.get_active_item_for(ego)) if inventory != null else ""
	var inventory_action = {}
	if active_item != "":
		inventory_action = scene_logic.actions.get_action(noun, GK3ActionBar.INVENTORY_VERB_OVERRIDES.get(active_item.to_upper(), active_item))
	var grid_showing = is_inventory_showing()
	var entries = GK3ActionBar.build_entries(scene_logic.actions.get_actions(noun), noun, grid_showing, active_item, inventory_action, scene_logic.api.verb_cancel_allowed)
	# PICKUP makes the inspected item active (for LSR stanzas, the book itself).
	var pickup_item = _get_inventory_inspect_screen().item if closeup else noun
	entries = GK3ActionBar.with_inventory_verbs(entries, closeup, inventory != null and inventory.has_item_for(ego, pickup_item), grid_showing)
	var icons = []
	for entry in entries:
		if entry.kind == GK3ActionBar.KIND_INVENTORY:
			icons.append(scene_logic.verbs.get_inventory_icon(entry.verb))
		else:
			icons.append(scene_logic.verbs.get_verb_icon(entry.verb))
	var bar = _get_action_bar()
	bar.set_meta("model_name", "")
	bar.set_meta("topic_bar", false)
	bar.set_meta("context", "closeup" if closeup else "inventory")
	bar.set_meta("noun", noun)
	bar.set_meta("pickup_item", pickup_item)
	bar.allow_dismiss = not scene_logic.api.verb_modal
	bar.show_entries(entries, icons, get_viewport().get_mouse_position())
	if game_hud != null:
		game_hud.show_interaction_prompt(noun.capitalize())

# Handles a chosen inventory/close-up bar entry; false if it isn't one.
func _on_inventory_bar_entry(entry: Dictionary) -> bool:
	var context = str(action_bar.get_meta("context", "")) if action_bar.has_meta("context") else ""
	if context != "inventory" and context != "closeup":
		return false
	if game_hud != null:
		game_hud.clear_interaction_prompt()
	var noun = str(action_bar.get_meta("noun", ""))
	match entry.kind:
		GK3ActionBar.KIND_PICKUP:
			_inventory_node().set_active_item_for(_ego_name(), str(action_bar.get_meta("pickup_item", noun)))
			return true
		GK3ActionBar.KIND_INV_INSPECT:
			inventory_inspect(noun)
			return true
		GK3ActionBar.KIND_INV_UNINSPECT:
			inventory_uninspect()
			return true
	var action: Dictionary = entry.get("action", {})
	if action.is_empty():
		return true
	# Inventory actions run directly, without an approach (gengine ActionBar::Show
	# with no execute callback).
	var inspect_screen = _get_inventory_inspect_screen()
	var inspected = inspect_screen.item
	var from_inventory = inspect_screen.from_inventory
	print("Inventory action: %s" % GK3ActionManager.describe(action))
	scene_logic.actions.execute(action, func(_finished: Dictionary) -> void:
		# The item may be gone afterwards (eating the candy): close its close-up.
		if context == "closeup" and noun.nocasecmp_to(inspected) == 0 and is_inventory_showing() and from_inventory \
				and not _inventory_node().has_item_for(_ego_name(), inspected):
			inventory_uninspect())
	return true

# Some screen (other than the action bar) is on top of the scene.
func _ui_screen_showing() -> bool:
	var options = get_node_or_null("OptionsLayer/OptionsPanel")
	if options != null and options.visible:
		return true
	if is_help_showing() or is_hint_panel_showing():
		return true
	if is_inventory_showing() or is_inventory_inspect_showing() or _option_bar_visible() or is_binocs_showing() or is_fingerprint_showing() or is_driving_screen_showing() or is_sidney_showing():
		return true
	var save_screen = get_node_or_null("SaveLoadLayer/SaveLoadScreen")
	return save_screen != null and save_screen.visible

# ---- Driving map (gengine DrivingScreen; Sheep ShowDrivingInterface / FollowOnDrivingMap) ----
# "MAP" is a UI location. Showing the map changes the location to MAP (which
# runs CheckTimeblockComplete$, see _change_location); if that starts a
# timeblock change, the map opens after the timeblock card (the timeblock flow
# "loads" MAP). A button changes the location again; the map closes once the
# new scene starts loading. The 3D scene behind it stays loaded but covered.

func _get_driving_screen() -> GK3DrivingScreen:
	var screen = get_node_or_null("DrivingLayer/DrivingScreen") as GK3DrivingScreen
	if screen != null:
		return screen
	var layer = CanvasLayer.new()
	layer.name = "DrivingLayer"
	layer.layer = 13   # below captions (21) and the menus
	add_child(layer)
	screen = GK3DrivingScreen.new()
	if not asset_loader.find_asset(current_result_data, "PATHDATA.TXT").is_empty():
		screen.path_data = GK3DrivingScreen.parse_path_data(asset_loader.read_asset(current_result_data, "PATHDATA.TXT").get_string_from_ascii())
	screen.texture_loader = _texture_by_name
	screen.text_lookup = _localized_string
	screen.set_cursor = _set_game_cursor
	var progress = scene_logic.progress
	screen.get_timeblock = func() -> String: return str(progress.get_timeblock())
	screen.get_flag = func(flag: String) -> bool: return bool(progress.get_flag(flag))
	screen.get_nv_count = func(noun: String, verb: String) -> int: return int(progress.get_noun_verb_count(noun, verb))
	screen.inc_nv_count = func(noun: String, verb: String) -> void: progress.inc_noun_verb_count(noun, verb)
	screen.is_actor_at = func(actor: String, location: String) -> bool: return bool(progress.is_actor_at_location(actor, location))
	screen.set_actor_location = func(actor: String, location: String) -> void: progress.set_actor_location(actor, location)
	screen.set_game_variable = func(var_name: String, value: int) -> void: progress.set_game_variable(var_name, value)
	screen.run_sheep = func(source: String, done: Callable) -> void:
		scene_logic.actions.execute_custom_action("", "", "", source, func(_a: Dictionary) -> void:
			if done.is_valid():
				done.call())
	screen.play_soundtrack = _play_soundtrack
	screen.stop_soundtrack = func(soundtrack_name: String) -> void: _stop_soundtracks(soundtrack_name)
	screen.play_sound = func(sound_name: String) -> void: _play_sound(sound_name)
	screen.location_chosen.connect(func(location: String) -> void: _change_location(location.to_upper()))
	screen.closed.connect(func() -> void:
		if game_hud != null:
			game_hud.visible = true)
	layer.add_child(screen)
	return screen

func is_driving_screen_showing() -> bool:
	var screen = get_node_or_null("DrivingLayer/DrivingScreen")
	return screen != null and screen.is_showing()

# gengine GK3UI::FollowingOnDrivingScreen.
func is_driving_following() -> bool:
	var screen = get_node_or_null("DrivingLayer/DrivingScreen")
	return screen != null and screen.is_following()

# gengine DrivingScreen::Show: remember where we drive from, then change to MAP.
func show_driving_screen(follow_mode: int) -> void:
	if scene_logic == null:
		return
	var location = str(scene_logic.progress.get_location()).to_upper()
	var screen = _get_driving_screen()
	if location != "MAP" and location != "":
		screen.driving_from = location
	_driving_follow = follow_mode
	_change_location("MAP")

func _open_driving_screen(follow_mode: int) -> void:
	set_mouse_look(false)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if action_bar != null and action_bar.is_showing():
		action_bar.dismiss()
	if player_body != null and is_instance_valid(player_body):
		player_body.stop_walking()
	# The scene is "unloaded": its soundtracks stop (the map plays its own).
	_unload_scene_soundtracks()
	if game_hud != null:
		game_hud.visible = false
	var screen = _get_driving_screen()
	screen.open(follow_mode, screen.driving_from)

# STRINGS.TXT (gengine Localizer; locale prefix E = ESTRINGS.TXT first).
func _localized_string(key: String) -> String:
	if _strings.is_empty():
		_strings["#loaded"] = ""
		for asset in ["ESTRINGS.TXT", "STRINGS.TXT"]:
			if asset_loader.find_asset(current_result_data, asset).is_empty():
				continue
			for raw in asset_loader.read_asset(current_result_data, asset).get_string_from_ascii().split("\n"):
				var line = raw.strip_edges()
				if line == "" or line.begins_with(";") or line.begins_with("//") or line.begins_with("["):
					continue
				var eq = line.find("=")
				if eq > 0:
					_strings[line.substr(0, eq).strip_edges().to_lower()] = line.substr(eq + 1).strip_edges().replace("\\n", "\n")
			break
	return str(_strings.get(key.to_lower(), ""))

# ---- Sidney (gengine Sidney; Sheep ShowSidney / DoesSidneyFileExist) ----
# The computer in R25. Its file system (GK3SidneyFiles) lives as long as the
# game and is saved with it; the screen is built on first use. Exiting returns
# to R25 and runs R25_ALL ExitSidney$ (gengine Sidney::Hide).

var _sidney_files: GK3SidneyFiles = null
var _sidney_email: GK3SidneyEmail = null
var _sidney_translate: GK3SidneyTranslate = null
var _sidney_make_id: GK3SidneyMakeId = null
var _sidney_suspects: GK3SidneySuspects = null
var _sidney_search: GK3SidneySearch = null
var _sidney_analyze: GK3SidneyAnalyze = null
var _sidney_text = {}

func _sidney_file_system() -> GK3SidneyFiles:
	if _sidney_files == null:
		_sidney_files = GK3SidneyFiles.new()
		_sidney_files.text_lookup = _sidney_string
		_sidney_files.change_score = func(event: String) -> void:
			if scene_logic != null:
				scene_logic.progress.change_score(event)
	return _sidney_files

func _sidney_mail() -> GK3SidneyEmail:
	if _sidney_email == null:
		_sidney_email = GK3SidneyEmail.new()
		if not asset_loader.find_asset(current_result_data, "ESIDNEYEMAIL.TXT").is_empty():
			_sidney_email.emails = GK3SidneyEmail.parse_emails(asset_loader.read_asset(current_result_data, "ESIDNEYEMAIL.TXT").get_string_from_ascii())
		var progress = scene_logic.progress
		_sidney_email.get_flag = func(flag: String) -> bool: return bool(progress.get_flag(flag))
		_sidney_email.set_flag = func(flag: String) -> void: progress.set_flag(flag)
		_sidney_email.get_var = func(var_name: String) -> int: return int(progress.get_game_variable(var_name))
		_sidney_email.change_score = func(event: String) -> void: progress.change_score(event)
		_sidney_email.timeblock_order = func() -> int: return GK3TimeblockRules.order_of(str(progress.get_timeblock()))
		_sidney_email.is_grace = func() -> bool: return _ego_name().nocasecmp_to("Grace") == 0
	return _sidney_email

func _sidney_translator() -> GK3SidneyTranslate:
	if _sidney_translate == null:
		_sidney_translate = GK3SidneyTranslate.new()
		var progress = scene_logic.progress
		_sidney_translate.files = _sidney_file_system()
		_sidney_translate.get_flag = func(flag: String) -> bool: return bool(progress.get_flag(flag))
		_sidney_translate.set_flag = func(flag: String) -> void: progress.set_flag(flag)
		_sidney_translate.change_score = func(event: String) -> void: progress.change_score(event)
		_sidney_translate.ego_name = _ego_name
	return _sidney_translate

func _sidney_id_maker() -> GK3SidneyMakeId:
	if _sidney_make_id == null:
		_sidney_make_id = GK3SidneyMakeId.new()
		var progress = scene_logic.progress
		_sidney_make_id.ego_name = _ego_name
		_sidney_make_id.get_timeblock = func() -> String: return str(progress.get_timeblock())
		_sidney_make_id.has_item = func(item: String) -> bool:
			return scene_logic.inventory != null and scene_logic.inventory.has_item_for(_ego_name(), item)
		_sidney_make_id.add_item = func(item: String) -> void:
			if scene_logic.inventory != null:
				scene_logic.inventory.add_item_for(_ego_name(), item)
		_sidney_make_id.change_score = func(event: String) -> void: progress.change_score(event)
	return _sidney_make_id

func _sidney_suspect_list() -> GK3SidneySuspects:
	if _sidney_suspects == null:
		_sidney_suspects = GK3SidneySuspects.new()
		var progress = scene_logic.progress
		_sidney_suspects.files = _sidney_file_system()
		_sidney_suspects.get_flag = func(flag: String) -> bool: return bool(progress.get_flag(flag))
		_sidney_suspects.set_flag = func(flag: String) -> void: progress.set_flag(flag)
		_sidney_suspects.change_score = func(event: String) -> void: progress.change_score(event)
		_sidney_suspects.ego_name = _ego_name
		_sidney_suspects.get_timeblock = func() -> String: return str(progress.get_timeblock())
	return _sidney_suspects

func _sidney_text_asset(asset_name: String) -> String:
	if asset_loader.find_asset(current_result_data, asset_name).is_empty():
		return ""
	return asset_loader.read_asset(current_result_data, asset_name).get_string_from_ascii()

# An AVI from the data folder as a playable stream (converted once to .ogv by
# the launch sequence's clip converter).
func _sidney_video(avi: String) -> VideoStream:
	var helper = load("res://scripts/launch_sequence.gd").new()
	var paths: Dictionary = helper._read_path_config()
	var video_path = helper._resolve_clip_video_path(paths, avi, avi.get_basename().to_lower() + ".ogv")
	var stream = helper._load_video_stream_for_path(video_path) if video_path != "" else null
	if helper.ffmpeg_missing:
		_show_timed_notice(helper.FFMPEG_NOTICE, helper.FFMPEG_NOTICE_SECONDS)
	helper.free()
	return stream

# A centred message over everything that fades out after `seconds` (the game
# carries on underneath; used for the missing-FFmpeg notice).
func _show_timed_notice(text: String, seconds: float) -> void:
	var layer := CanvasLayer.new()
	layer.layer = 60
	add_child(layer)
	var label := Label.new()
	label.text = text
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", 24)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 6)
	layer.add_child(label)
	var tween := label.create_tween()
	tween.tween_interval(maxf(0.0, seconds - 0.5))
	tween.tween_property(label, "modulate:a", 0.0, 0.5)
	tween.tween_callback(layer.queue_free)

func _sidney_analyzer() -> GK3SidneyAnalyze:
	if _sidney_analyze == null:
		_sidney_analyze = GK3SidneyAnalyze.new()
		var progress = scene_logic.progress
		_sidney_analyze.files = _sidney_file_system()
		_sidney_analyze.get_flag = func(flag: String) -> bool: return bool(progress.get_flag(flag))
		_sidney_analyze.set_flag = func(flag: String) -> void: progress.set_flag(flag)
		_sidney_analyze.get_var = func(var_name: String) -> int: return int(progress.get_game_variable(var_name))
		_sidney_analyze.set_var = func(var_name: String, value: int) -> void: progress.set_game_variable(var_name, value)
		_sidney_analyze.change_score = func(event: String) -> void: progress.change_score(event)
		_sidney_analyze.add_item = func(item: String) -> void:
			if scene_logic.inventory != null:
				scene_logic.inventory.add_item_for(_ego_name(), item)
		_sidney_analyze.ego_name = _ego_name
		_sidney_analyze.load_video = _sidney_video
		_sidney_analyze.set_item = func(item: String, has: bool) -> void:
			if scene_logic.inventory == null:
				return
			if has:
				scene_logic.inventory.add_item_for("Grace", item)
			else:
				scene_logic.inventory.remove_item_for("Grace", item)
		_sidney_analyze.has_item = func(item: String) -> bool:
			return scene_logic.inventory != null and scene_logic.inventory.has_item_for(_ego_name(), item)
		_sidney_analyze.noun_verb_count = func(noun: String, verb: String) -> int: return int(progress.get_noun_verb_count(noun, verb))
		_sidney_analyze.open_translate = func(id: int) -> void:
			var screen = _get_sidney_screen()
			screen.open_subscreen("TRANSL", id)
	return _sidney_analyze

func _sidney_search_screen() -> GK3SidneySearch:
	if _sidney_search == null:
		_sidney_search = GK3SidneySearch.new()
		var progress = scene_logic.progress
		_sidney_search.terms = GK3SidneySearch.parse_terms(_sidney_text_asset("SIDSEARCH.TXT"))
		_sidney_search.triggers = GK3SidneySearch.parse_triggers(_sidney_text_asset("SIDNEYDIALOG.TXT"))
		_sidney_search.html_loader = _sidney_text_asset
		for flag_name in GK3ExeTables.load_flag_names(scene_logic.exe_path):
			_sidney_search.flag_names[flag_name] = true
		_sidney_search.get_flag = func(flag: String) -> bool: return bool(progress.get_flag(flag))
		_sidney_search.set_flag = func(flag: String) -> void: progress.set_flag(flag)
		_sidney_search.get_var = func(var_name: String) -> int: return int(progress.get_game_variable(var_name))
		_sidney_search.has_item = func(item: String) -> bool:
			return scene_logic.inventory != null and scene_logic.inventory.has_item_for(_ego_name(), item)
		_sidney_search.change_score = func(event: String) -> void: progress.change_score(event)
		_sidney_search.noun_verb_count = func(noun: String, verb: String) -> int: return int(progress.get_noun_verb_count(noun, verb))
	return _sidney_search

# ESIDNEY.TXT (gengine SidneyUtil localizers; the E prefix is always used).
func _sidney_string(section: String, key: String) -> String:
	if _sidney_text.is_empty():
		_sidney_text = {"#": {}}
		if not asset_loader.find_asset(current_result_data, "ESIDNEY.TXT").is_empty():
			_sidney_text.merge(GK3SidneyFiles.parse_text(asset_loader.read_asset(current_result_data, "ESIDNEY.TXT").get_string_from_ascii()))
			GK3DataFixups.fix_text("ESIDNEY.TXT", _sidney_text)   # shipped typos
	return str(_sidney_text.get(section.to_lower(), {}).get(key.to_lower(), ""))

# A Sidney .FON in the current font style: the bitmap font itself, or the
# modern font in that font's color.
func _sidney_font(font_name: String) -> Dictionary:
	if ui_fonts == null:
		return {}
	if ui_fonts.original_style():
		var font = ui_fonts.bitmap_font(font_name)
		if font != null:
			return { "font": font, "size": GK3BitmapFont.glyph_height(font), "height": GK3BitmapFont.glyph_height(font), "color": Color.WHITE }
	var parsed = ui_fonts.fon(font_name)
	var height = 12
	var bitmap = ui_fonts.bitmap_font(font_name)
	if bitmap != null:
		height = GK3BitmapFont.glyph_height(bitmap)
	# Layout keeps the original glyph height ("height"); the text is a bit smaller.
	return { "font": ui_fonts._modern(), "size": maxi(8, int(round(height * 0.85))), "height": height, "color": parsed.get("color", Color(1, 0.85, 0.3)) }

func _get_sidney_screen() -> GK3SidneyScreen:
	var screen = get_node_or_null("SidneyLayer/SidneyScreen") as GK3SidneyScreen
	if screen != null:
		return screen
	var layer = CanvasLayer.new()
	layer.name = "SidneyLayer"
	layer.layer = 11   # below the inventory (15), the action bar (20) and captions (21)
	add_child(layer)
	screen = GK3SidneyScreen.new()
	screen.files = _sidney_file_system()
	screen.email = _sidney_mail()
	screen.translate = _sidney_translator()
	screen.make_id = _sidney_id_maker()
	screen.suspects = _sidney_suspect_list()
	screen.search = _sidney_search_screen()
	screen.analyze = _sidney_analyzer()
	screen.texture_loader = _texture_by_name
	screen.font_info = _sidney_font
	screen.text_lookup = _sidney_string
	var progress = scene_logic.progress
	screen.run_sheep = func(source: String, done: Callable) -> void:
		scene_logic.actions.execute_custom_action("", "", "", source, func(_a: Dictionary) -> void:
			if done.is_valid():
				done.call())
	screen.play_sound = func(sound_name: String) -> void: _play_sound(sound_name)
	screen.loop_sound = func(sound_name: String) -> void:
		_stop_sounds(sound_name)
		var stream = _sound_stream(sound_name)
		if stream == null:
			return
		var player = AudioStreamPlayer.new()
		player.stream = stream
		player.set_meta("sound_name", sound_name.to_upper())
		player.add_to_group("gk3_sounds")
		player.finished.connect(player.play)
		add_child(player)
		player.play()
	screen.stop_sound = func(sound_name: String) -> void: _stop_sounds(sound_name)
	screen.ego_name = _ego_name
	screen.get_timeblock = func() -> String: return str(progress.get_timeblock())
	screen.get_flag = func(flag: String) -> bool: return bool(progress.get_flag(flag))
	screen.set_flag = func(flag: String, on: bool) -> void:
		if on:
			progress.set_flag(flag)
		else:
			progress.clear_flag(flag)
	screen.get_var = func(var_name: String) -> int: return int(progress.get_game_variable(var_name))
	screen.set_var = func(var_name: String, value: int) -> void: progress.set_game_variable(var_name, value)
	screen.is_busy = func() -> bool:
		return is_inventory_showing() or is_inventory_inspect_showing() or scene_logic.actions.is_action_playing()
	screen.closed.connect(_on_sidney_closed)
	screen.subscreen_requested.connect(func(subscreen: String, _file_id: int) -> void:
		if subscreen != "":
			screen.show_notice("(%s is not available yet)" % subscreen))
	layer.add_child(screen)
	return screen

func is_sidney_showing() -> bool:
	var screen = get_node_or_null("SidneyLayer/SidneyScreen")
	return screen != null and screen.is_showing()

func show_sidney() -> void:
	if scene_logic == null:
		return
	set_mouse_look(false)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if action_bar != null and action_bar.is_showing():
		action_bar.dismiss()
	if game_hud != null:
		game_hud.visible = false
	_get_sidney_screen().open()

# gengine Sidney::Hide: back to R25, then R25_ALL ExitSidney$ (stand up from
# the desk; some timeblock logic runs there too).
func _on_sidney_closed() -> void:
	if game_hud != null:
		game_hud.visible = true
	# Message 9999 (GK3.exe 0x631935) without LockedHexagram: SetLocation("hal").
	var screen = _get_sidney_screen()
	if screen.exit_location != "":
		var target: String = screen.exit_location
		screen.exit_location = ""
		_change_location(target)
		return
	_change_location("R25", func() -> void:
		scene_logic.actions.execute_custom_action("", "", "", "wait CallSheep(\"R25_ALL\", \"ExitSidney$\")", Callable()))

# ---- Fingerprint kit (gengine FingerprintScreen; Sheep ShowFingerprintInterface) ----

func _get_fingerprint_screen() -> GK3FingerprintScreen:
	var screen = get_node_or_null("FingerprintLayer/FingerprintScreen") as GK3FingerprintScreen
	if screen != null:
		return screen
	var layer = CanvasLayer.new()
	layer.name = "FingerprintLayer"
	layer.layer = FINGERPRINT_LAYER
	add_child(layer)
	screen = GK3FingerprintScreen.new()
	screen.image_loader = func(texture_name: String) -> Image: return _ui_image(texture_name if texture_name.get_extension() != "" else texture_name + ".BMP")
	screen.run_dialogue = func(plate: String, lines: int, done: Callable) -> void:
		scene_logic.actions.execute_custom_action("", "", "", "wait StartDialogue(\"%s\", %d)" % [plate, lines], func(_a: Dictionary) -> void:
			if done.is_valid():
				done.call())
	screen.show_topic_bar = func(noun: String, on_choice: Callable) -> void:
		_topic_choice_callback = on_choice
		_show_topic_bar(noun)
	screen.set_cursor = _set_game_cursor
	screen.get_flag = func(flag: String) -> bool: return bool(scene_logic.progress.get_flag(flag))
	screen.set_flag = func(flag: String) -> void: scene_logic.progress.set_flag(flag)
	screen.change_score = func(label: String) -> void: scene_logic.progress.change_score(label)
	screen.add_item = func(item: String) -> void: _inventory_node().add_item_for(_ego_name(), item)
	screen.get_var = func(var_name: String) -> int: return int(scene_logic.progress.get_game_variable(var_name))
	screen.set_var = func(var_name: String, value: int) -> void: scene_logic.progress.set_game_variable(var_name, value)
	screen.ego_name = _ego_name
	screen.can_exit = _can_exit_inventory_screens
	screen.closed.connect(func() -> void:
		if game_hud != null:
			game_hud.visible = true)
	layer.add_child(screen)
	return screen

func is_fingerprint_showing() -> bool:
	var screen = get_node_or_null("FingerprintLayer/FingerprintScreen")
	return screen != null and screen.is_showing()

func show_fingerprint(noun: String) -> void:
	if scene_logic == null:
		return
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if game_hud != null:
		game_hud.visible = false
	_get_fingerprint_screen().show_object(noun, str(scene_logic.progress.get_timeblock()))

# Mouse cursor from a GK3 .CUR file ("Hotspot=x,y", "Sprite Name=<bmp>",
# "Frame Count=n": frames side by side); "" is the default cursor, c_point
# (GK3.exe FUN_00476200(NULL)).
func _set_game_cursor(cursor_name: String) -> void:
	var apply: Variant = _wait_cursor.set_normal(cursor_name)
	if apply != null:
		_apply_game_cursor(str(apply))

# The wait cursor around blocking work (GK3CursorHover.WaitStack; GK3.exe
# FUN_00476d9f / FUN_00476dea). The OS cursor changes at once, so it shows while
# the main thread is busy.
func _begin_wait_cursor() -> void:
	var apply: Variant = _wait_cursor.begin()
	if apply != null:
		_apply_game_cursor(str(apply))

func _end_wait_cursor() -> void:
	var apply: Variant = _wait_cursor.end()
	if apply != null:
		_apply_game_cursor(str(apply))

func _apply_game_cursor(cursor_name: String) -> void:
	if asset_loader == null or current_result_data.is_empty():
		return
	if cursor_name == "":
		cursor_name = GK3CursorHover.DEFAULT
	var ui_factor = maxi(1, int(round(get_tree().root.content_scale_factor)))
	var key = "%s@%d" % [cursor_name.to_upper(), ui_factor]
	if not _cursor_cache.has(key):
		var entry = null
		var cur_asset = cursor_name.to_upper() + ".CUR"
		if not asset_loader.find_asset(current_result_data, cur_asset).is_empty():
			var fields = {}
			for line in asset_loader.read_asset(current_result_data, cur_asset).get_string_from_ascii().split("\n"):
				var eq = line.find("=")
				if eq > 0 and not line.strip_edges().begins_with(";"):
					fields[line.substr(0, eq).strip_edges().to_lower()] = line.substr(eq + 1).strip_edges()
			var image = _ui_image(str(fields.get("sprite name", cursor_name)).to_upper() + ".BMP")
			if image != null:
				var frames = maxi(1, int(fields.get("frame count", "1")))
				if frames > 1:
					image = image.get_region(Rect2i(0, 0, image.get_width() / frames, image.get_height()))
				var hotspot_parts = str(fields.get("hotspot", "0,0")).split(",")
				var hotspot = Vector2(float(hotspot_parts[0]), float(hotspot_parts[1]) if hotspot_parts.size() > 1 else 0.0)
				if ui_factor > 1 and image.get_width() * ui_factor <= 256 and image.get_height() * ui_factor <= 256:
					image = image.duplicate()
					image.resize(image.get_width() * ui_factor, image.get_height() * ui_factor, Image.INTERPOLATE_NEAREST)
					hotspot *= ui_factor
				entry = { "texture": ImageTexture.create_from_image(image), "hotspot": hotspot }
		_cursor_cache[key] = entry
	if key == _current_cursor:
		return
	_current_cursor = key
	var cursor = _cursor_cache[key]
	if cursor == null:
		Input.set_custom_mouse_cursor(null)
	else:
		Input.set_custom_mouse_cursor(cursor.texture, Input.CURSOR_ARROW, cursor.hotspot)

# The scene hover cursor (GK3CursorHover; GK3.exe FUN_00500b06), run while the
# scene takes mouse input. Re-picked when the mouse moves, else every 0.1 s
# (objects move too).
func _update_hover_cursor(delta: float) -> void:
	if asset_loader == null or current_result_data.is_empty():
		return
	var camera = get_node_or_null("Camera3D") as Camera3D
	var scene_input = camera != null and not mouse_look and not changing_timeblock and not _ui_screen_showing() 			and not _option_bar_visible() and (action_bar == null or not action_bar.is_showing())
	if not scene_input:
		_cursor_hover.reset()
		_hover_mouse = Vector2(-1, -1)
		# Leaving the scene: drop a scene highlight (screens set their own cursors).
		if not _current_cursor.begins_with(GK3CursorHover.DEFAULT + "@") and not is_fingerprint_showing() and not is_driving_screen_showing():
			_set_game_cursor("")
		return
	# No scene interaction while an action plays (gengine GameCamera::SceneUpdateInteract
	# leaves the cursor as it is).
	if scene_logic != null and scene_logic.is_ready() and scene_logic.actions.is_action_playing():
		_cursor_hover.reset()
		return
	var mouse = get_viewport().get_mouse_position()
	if get_viewport().gui_get_hovered_control() != null:
		_cursor_hover.reset()
		_set_game_cursor("")
		return
	_hover_timer -= delta
	if mouse == _hover_mouse and _hover_timer > 0.0:
		return
	_hover_mouse = mouse
	_hover_timer = 0.1
	var ray_origin = camera.project_ray_origin(mouse)
	var ray = camera.project_ray_normal(mouse) * 200.0
	var solid_hit := _click_solid_hit(ray_origin, ray)
	var picked = _pick_scene_object(ray_origin, ray, solid_hit)
	var object_name = str(picked.name) if not picked.is_empty() else _scene_object_name_under_ray(ray_origin, ray)
	var noun = str(picked.get("noun", "")) if not picked.is_empty() else ""
	var custom_cursor = custom_scene.hover_cursor(object_name) if custom_scene != null and object_name != "" else ""
	var verb_cursor = ""
	var verb = GK3CursorHover.hover_verb(str(picked.get("verb", "")), noun, inspect_noun) if not picked.is_empty() else ""
	if verb != "" and scene_logic != null:
		verb_cursor = str(scene_logic.verbs.get_verb_icon(verb).get("cursor", ""))
	var cursor = _cursor_hover.update(object_name, noun, custom_cursor, verb_cursor)
	if cursor != "":
		_set_game_cursor(cursor)

# ---- Text fonts and scaling (GameSettings; GK3UIFonts) ----

func _settings() -> Node:
	return get_node_or_null("/root/GameSettings")

func _setup_ui_fonts(result_data: Dictionary) -> void:
	if ui_fonts != null:
		return
	ui_fonts = GK3UIFonts.new()
	ui_fonts.settings = _settings()
	ui_fonts.fon_loader = func(asset: String) -> PackedByteArray:
		return asset_loader.read_asset(result_data, asset) if not asset_loader.find_asset(result_data, asset).is_empty() else PackedByteArray()
	ui_fonts.image_loader = func(asset: String) -> Image: return asset_loader.get_raw_texture_image(result_data, asset)
	ui_fonts.text_loader = func(asset: String) -> String:
		return asset_loader.read_asset(result_data, asset).get_string_from_ascii() if not asset_loader.find_asset(result_data, asset).is_empty() else ""
	var settings = _settings()
	if settings != null:
		settings.changed.connect(_apply_text_settings)
		settings.display_changed.connect(func() -> void: call_deferred("_apply_text_settings"))
		settings.graphics_changed.connect(_apply_graphics_settings)
	get_viewport().size_changed.connect(_apply_text_settings)
	get_tree().node_added.connect(_on_ui_node_added)
	_apply_text_settings()

# Themes don't pass through Node3D/CanvasLayer parents, so each UI root (a
# Control directly under the interpreter or one of its CanvasLayers) gets it.
func _is_ui_root(node: Node) -> bool:
	var parent = node.get_parent()
	return node is Control and (parent == self or (parent is CanvasLayer and parent.get_parent() == self))

func _on_ui_node_added(node: Node) -> void:
	if _ui_theme != null and _is_ui_root(node):
		(node as Control).theme = _ui_theme

func _view_height() -> float:
	return get_viewport().get_visible_rect().size.y

# Applies the font style and text scale everywhere (also on window resize).
func _apply_text_settings() -> void:
	if ui_fonts == null:
		return
	var h = _view_height()
	_ui_theme = ui_fonts.make_theme(h)
	get_tree().root.theme = _ui_theme
	for child in get_children():
		var roots = child.get_children() if child is CanvasLayer else [child]
		for node in roots:
			if node is Control:
				(node as Control).theme = _ui_theme
	var caption = get_node_or_null("CaptionLayer/Caption") as Label
	if caption != null:
		ui_fonts.apply(caption, GK3UIFonts.ROLE_CAPTION, h, _caption_speaker)
	var gps = get_node_or_null("GPSLayer/GPSOverlay")
	if gps != null:
		gps.refresh_style()
	# Bitmap fonts stay crisp with nearest filtering.
	var filter = CanvasItem.TEXTURE_FILTER_NEAREST if ui_fonts.original_style() else CanvasItem.TEXTURE_FILTER_PARENT_NODE
	for path in ["GameHUD", "SaveLoadLayer/SaveLoadScreen", "OptionsLayer/OptionsPanel"]:
		var node = get_node_or_null(path) as CanvasItem
		if node != null:
			node.texture_filter = filter
	var options = get_node_or_null("OptionsLayer/OptionsPanel")
	if options != null:
		options.refresh_preview()

func _get_options_panel() -> GK3OptionsPanel:
	var panel = get_node_or_null("OptionsLayer/OptionsPanel") as GK3OptionsPanel
	if panel != null:
		return panel
	var layer = CanvasLayer.new()
	layer.name = "OptionsLayer"
	layer.layer = 51
	add_child(layer)
	panel = GK3OptionsPanel.new()
	panel.settings = _settings()
	panel.texture_loader = _texture_by_name
	panel.font_style = _fixed_layout_font
	panel.style_preview = func(label: Label) -> void:
		if ui_fonts != null:
			ui_fonts.apply(label, GK3UIFonts.ROLE_CAPTION, _view_height(), "MOSELY")
	layer.add_child(panel)
	_apply_text_settings()
	return panel

func open_options() -> void:
	_close_option_bar()
	_get_options_panel().open()

# ---- Option bar (gengine OptionBar; right click) ----
# The original right-click bar, built from RC_LAYOUT.TXT (GK3OptionBar): score,
# day/time, active item, inventory, hint/radio, room cameras, cinematics on/off,
# help, and options (volume, save/restore, sound/graphics/game options, quit).

func _get_option_bar() -> GK3OptionBar:
	var bar = get_node_or_null("OptionBarLayer/OptionBar") as GK3OptionBar
	if bar != null:
		return bar
	var layer = CanvasLayer.new()
	layer.name = "OptionBarLayer"
	layer.layer = 45   # over the inventory (15/16), driving map and movies' captions
	add_child(layer)
	bar = GK3OptionBar.new()
	bar.texture_loader = _texture_by_name
	bar.text_lookup = _localized_string
	bar.settings = _settings()
	if asset_loader != null and not asset_loader.find_asset(current_result_data, "RC_LAYOUT.TXT").is_empty():
		bar.set_layout_text(asset_loader.read_asset(current_result_data, "RC_LAYOUT.TXT").get_string_from_ascii())
	if ui_fonts != null:
		var font_name = str(bar.layout.get("statusfont", "RC_GOUDY12"))
		var font = ui_fonts.bitmap_font(font_name)
		if font != null:
			bar.status_font = GK3BitmapFont.without_fallbacks(font)
			bar.status_font_size = GK3BitmapFont.glyph_height(font)
	bar.state_provider = _option_bar_live_state
	bar.camera_thumbnails = _room_camera_thumbnails
	bar.inventory_requested.connect(func() -> void:
		if _can_open_inventory():
			show_inventory())
	bar.inventory_exit_requested.connect(func() -> void:
		if _can_exit_inventory_screens():
			hide_inventory())
	bar.screen_exit_requested.connect(_exit_current_screen)
	bar.active_item_requested.connect(func() -> void:
		# gengine: inspects the active item, or closes the close-up if one is up.
		if is_inventory_inspect_showing():
			inventory_uninspect()
		else:
			inventory_inspect(""))
	bar.hint_requested.connect(show_hint)
	# Radio: wait CallSheep(<location>, "RadioButton$") (GK3.exe FUN_004ed2c6, gengine OnRadioButtonPressed).
	bar.radio_requested.connect(func() -> void:
		var location = str(scene_logic.progress.get_location()) if scene_logic != null and scene_logic.progress != null else current_scene_key
		if scene_logic != null and scene_logic.is_ready():
			scene_logic.actions.execute_custom_action("SHEEP_COMMAND", "NONE", "NONE", "wait CallSheep(\"%s\", \"RadioButton$\")" % location))
	bar.cinematics_changed.connect(func(enabled: bool) -> void:
		var settings = _settings()
		if settings != null and settings.has_method("set_cinematics"):
			settings.set_cinematics(enabled))
	bar.help_requested.connect(show_help_screen)
	bar.controls_requested.connect(show_help_screen)
	bar.camera_requested.connect(select_room_camera)
	bar.save_requested.connect(open_save_screen)
	bar.restore_requested.connect(open_load_screen)
	bar.quit_requested.connect(func() -> void: get_tree().quit())
	bar.graphics_requested.connect(open_options)
	layer.add_child(bar)
	return bar

func _option_bar_visible() -> bool:
	var bar = get_node_or_null("OptionBarLayer/OptionBar") as GK3OptionBar
	return bar != null and bar.is_showing()

func _close_option_bar() -> void:
	var bar = get_node_or_null("OptionBarLayer/OptionBar") as GK3OptionBar
	if bar != null:
		bar.close()

func _toggle_option_bar() -> void:
	if _option_bar_visible():
		_close_option_bar()
	elif _can_show_option_bar():
		open_option_bar()

# gengine OptionBar::CanShow (not over pause/quit/help/save/load/death/binocs),
# plus this port's own full-screen UIs (options panel, Sidney, movies, the
# timeblock card, the MiniConsole).
func _can_show_option_bar() -> bool:
	if scene_logic == null or not scene_logic.is_ready() or changing_timeblock or _movies_playing > 0:
		return false
	if is_help_showing() or is_binocs_showing() or is_sidney_showing() or is_hint_panel_showing():
		return false
	if action_bar != null and action_bar.is_showing():
		return false
	for path in ["SaveLoadLayer/SaveLoadScreen", "OptionsLayer/OptionsPanel", "DebugConsoleLayer/DebugConsole"]:
		var node = get_node_or_null(path) as Control
		if node != null and node.visible:
			return false
	for screen_name in ["DeathScreen", "FinishedScreen"]:
		if get_node_or_null(screen_name) != null:
			return false
	return true

func open_option_bar() -> void:
	var bar = _get_option_bar()
	if mouse_look:
		set_mouse_look(false)
	bar.open(_option_bar_state(), bar.get_local_mouse_position())

func cinematics_enabled() -> bool:
	return _setting_bool("cinematics", true)

# Day/time: the localized "Day<timeblock>" string (gengine
# GameProgress::GetTimeblockDisplayName), e.g. "Day 1, 10:00 AM".
func _timeblock_display_name() -> String:
	var timeblock = str(scene_logic.progress.get_timeblock()) if scene_logic != null and scene_logic.progress != null else ""
	var text = _localized_string("Day" + timeblock)
	if text == "" and scene_logic != null and scene_logic.progress != null:
		text = str(scene_logic.progress.get_timeblock_display_name())
	return text

func _option_bar_state() -> Dictionary:
	var progress = scene_logic.progress if scene_logic != null else null
	var inventory = _inventory_node()
	var active = str(inventory.get_active_item_for(_ego_name())) if inventory != null else ""
	return {
		"score": int(progress.get_score()) if progress != null else 0,
		"max_score": int(progress.get_max_score()) if progress != null else 0,
		"timeblock_name": _timeblock_display_name(),
		"active_item_texture": _inventory_item_texture(active, "icon") if active != "" else null,
		"inventory_showing": is_inventory_showing(),
		"exitable_screen": is_inventory_inspect_showing() or is_fingerprint_showing() or is_driving_screen_showing(),
		# The radio replaces the hint button in Day 3, 9 PM (gengine OptionBar::Show).
		"radio": progress != null and str(progress.get_timeblock()).to_upper() == "309P",
		"cinematics": cinematics_enabled(),
	}

func _option_bar_live_state() -> Dictionary:
	return {
		"action_playing": scene_logic != null and scene_logic.is_ready() and scene_logic.actions.is_action_playing(),
		"driving_screen": is_driving_screen_showing(),
		"hint_available": is_hint_available(),
	}

# gengine GK3UI::ExitCurrentScreen: close-up, fingerprint kit, or driving map.
func _exit_current_screen() -> void:
	if is_inventory_inspect_showing():
		inventory_uninspect()
	elif is_fingerprint_showing():
		_get_fingerprint_screen().hide_screen()
	elif is_driving_screen_showing():
		_get_driving_screen().cancel()

# ---- Room cameras (option bar camera dropdown) ----
# The scene's [ROOM_CAMERAS] (the views Tab cycles), each drawn into an 80x60
# thumbnail. Picking one cuts to it.

var _room_camera_views: Array = []   # [SubViewport] for the current scene

func _room_camera_thumbnails() -> Array:
	for view in _room_camera_views:
		if is_instance_valid(view):
			view.queue_free()
	_room_camera_views.clear()
	var textures: Array = []
	var bsp = get_node_or_null("BSPPreview") as Node3D
	if bsp == null:
		return textures
	var cell := Vector2(80, 60)
	var bar = get_node_or_null("OptionBarLayer/OptionBar") as GK3OptionBar
	if bar != null:
		cell = GK3OptionBar.layout_vec2(bar.layout, "camSize")
		if cell == Vector2.ZERO:
			cell = Vector2(80, 60)
	# Render at the window's pixel density so the thumbnails stay sharp.
	var density := maxf(1.0, get_tree().root.content_scale_factor)
	for i in mini(sif_cameras.size(), GK3OptionBar.MAX_CAMERAS):
		var entry: Dictionary = sif_cameras[i]
		var view := SubViewport.new()
		view.size = Vector2i(cell * density)
		view.world_3d = get_viewport().world_3d
		view.render_target_update_mode = SubViewport.UPDATE_ONCE
		view.msaa_3d = get_viewport().msaa_3d
		var cam := Camera3D.new()
		cam.current = true
		cam.keep_aspect = Camera3D.KEEP_HEIGHT
		cam.fov = GK3_DEFAULT_CAMERA_FOV
		var fov_text = str(entry.get("fov", "")).strip_edges()
		if fov_text != "" and float(fov_text) > 0.0:
			cam.fov = clamp(float(fov_text), 1.0, 179.0)
		var main_cam = get_node_or_null("Camera3D") as Camera3D
		if main_cam != null:
			cam.near = main_cam.near
			cam.far = main_cam.far
			cam.environment = main_cam.environment
			cam.cull_mask = main_cam.cull_mask
		cam.transform = room_camera_transform(_transform_to_preview_space(entry.get("pos", Vector3.ZERO)), entry.get("angle", ""))
		view.add_child(cam)
		add_child(view)
		_room_camera_views.append(view)
		textures.append(view.get_texture())
	return textures

# A SIF camera's view: angle {yaw, pitch} in degrees (see _apply_room_camera_view);
# without an angle it looks down -Z, pitched 0.35 rad down.
static func room_camera_transform(position: Vector3, raw_angle: Variant) -> Transform3D:
	var angle := _parse_sif_angle(raw_angle)
	var has_angle := str(raw_angle).find(",") >= 0
	var yaw := PI - angle.x if has_angle else 0.0
	var pitch := -angle.y if has_angle else -0.35
	return Transform3D(Basis.from_euler(Vector3(pitch, yaw, 0.0)), position)

func select_room_camera(index: int) -> void:
	var camera = get_node_or_null("Camera3D") as Camera3D
	if camera == null or index < 0 or index >= sif_cameras.size():
		return
	_glide = {}
	inspect_noun = ""
	sif_camera_index = index
	_apply_room_camera_view(camera, sif_cameras[index])

# ---- Hints (gengine HintManager; option bar hint button) ----
# Hints exist only on the driving map (its saved state has a hintUnBlink timer,
# GK3.exe FUN_0047d573): the button flashes the locations where
# there is still something to do this timeblock. GK3.exe hard-codes this per
# timeblock (it holds the TwoMenState / FiveMinTimer202p / UseCoordLER names);
# the rules are gengine's reconstruction (HintManager::ShowHint).

func is_hint_available() -> bool:
	return is_driving_screen_showing() or _setting_bool("extended_hints", false)

func show_hint() -> void:
	if not is_hint_available() or scene_logic == null:
		return
	if not is_driving_screen_showing():
		_show_extended_hints()
		return
	var progress = scene_logic.progress
	var inventory = _inventory_node()
	var ego = _ego_name()
	var codes := GK3HintRules.hint_locations(str(progress.get_timeblock()), {
		"nv": func(noun: String, verb: String) -> int: return int(progress.get_noun_verb_count(noun, verb)),
		"topic": func(noun: String, topic: String) -> int: return int(progress.get_topic_count(noun, topic)),
		"var": func(name: String) -> int: return int(progress.get_game_variable(name)),
		"flag": func(name: String) -> bool: return bool(progress.get_flag(name)),
		"has_item": func(item: String) -> bool: return inventory != null and bool(inventory.has_item_for(ego, item)),
		"actor_at": func(actor: String, location: String) -> bool: return bool(progress.is_actor_at_location(actor, location)),
		"location_count": func(actor: String, location: String) -> int: return int(progress.get_location_count(actor, location)),
	})
	var screen = _get_driving_screen()
	for code in codes:
		screen.flash_location(code)

# ---- "Hints everywhere" (port addition; GameSettings.extended_hints) ----
# Outside the driving map the hint button opens GK3HintPanel with tiered hints
# (vague, direct, solution) for the steps still open this timeblock: the
# authored config/hints.cfg, filtered by GK3.exe's score events (GK3HintBook).

const HINTS_FILE = "res://config/hints.cfg"
var _hint_book: GK3HintBook = null

func _get_hint_book() -> GK3HintBook:
	if _hint_book == null:
		_hint_book = GK3HintBook.new()
		var text := FileAccess.get_file_as_string(HINTS_FILE)
		if text == "":
			push_warning("Hints: %s not found" % HINTS_FILE)
		elif not _hint_book.load_text(text):
			push_warning("; ".join(_hint_book.errors))
	return _hint_book

func open_hint_steps() -> Array:
	var progress = scene_logic.progress
	return _get_hint_book().relevant(str(progress.get_timeblock()), _ego_name(), str(progress.get_location()), {
		"scored": func(label: String) -> bool: return bool(progress.has_score_event(label)),
		"condition": func(text: String) -> bool: return scene_logic.evaluate_condition(text),
	})

func _get_hint_panel() -> GK3HintPanel:
	var panel = get_node_or_null("HintLayer/HintPanel") as GK3HintPanel
	if panel != null:
		return panel
	var layer = CanvasLayer.new()
	layer.name = "HintLayer"
	layer.layer = 50
	add_child(layer)
	panel = GK3HintPanel.new()
	panel.texture_loader = _texture_by_name
	panel.font_style = _fixed_layout_font
	layer.add_child(panel)
	return panel

func is_hint_panel_showing() -> bool:
	var panel = get_node_or_null("HintLayer/HintPanel") as GK3HintPanel
	return panel != null and panel.is_showing()

func _show_extended_hints() -> void:
	_close_option_bar()
	var panel := _get_hint_panel()
	panel.tiers = scene_logic.progress.hint_tiers   # shared: reveals are saved with the game
	panel.open(open_hint_steps())

# ---- Help screen (gengine HelpScreen; HELPSCREEN.TXT) ----

func _get_help_screen() -> GK3HelpScreen:
	var screen = get_node_or_null("HelpLayer/HelpScreen") as GK3HelpScreen
	if screen != null:
		return screen
	var layer = CanvasLayer.new()
	layer.name = "HelpLayer"
	layer.layer = 46
	add_child(layer)
	screen = GK3HelpScreen.new()
	screen.texture_loader = _texture_by_name
	screen.text_lookup = _localized_string
	screen.font_loader = func(font_name: String) -> Font: return GK3BitmapFont.without_fallbacks(ui_fonts.bitmap_font(font_name)) if ui_fonts != null else null
	layer.add_child(screen)
	if asset_loader != null and not asset_loader.find_asset(current_result_data, "HELPSCREEN.TXT").is_empty():
		screen.set_config_text(asset_loader.read_asset(current_result_data, "HELPSCREEN.TXT").get_string_from_ascii())
	return screen

func is_help_showing() -> bool:
	var screen = get_node_or_null("HelpLayer/HelpScreen") as GK3HelpScreen
	return screen != null and screen.is_showing()

func show_help_screen() -> void:
	_close_option_bar()
	if mouse_look:
		set_mouse_look(false)
	_get_help_screen().open()

# ---- GPS (gengine GPSOverlay; scene functions LER/MCF/BEC on/off) ----

# GK3.exe's MiniConsole (Ctrl+Shift+`): one Sheep line or a location/time jump.
func _get_debug_console() -> GK3DebugConsole:
	var console = get_node_or_null("DebugConsoleLayer/DebugConsole") as GK3DebugConsole
	if console != null:
		return console
	var layer = CanvasLayer.new()
	layer.name = "DebugConsoleLayer"
	layer.layer = 100
	add_child(layer)
	console = GK3DebugConsole.new()
	console.texture_loader = _texture_by_name
	console.font_for = func(font_name: String) -> Dictionary:
		var st = _sidney_font(font_name)
		if st.is_empty():
			return {}
		var s = maxi(1, int(ui_fonts.scale_for(_view_height())))
		return { "font": st.font, "size": int(st.size) * s, "height": int(st.height), "color": st.color }
	console.run_sheep = _run_console_sheep
	console.jump = func(location: String, timeblock: String) -> void:
		var call = "SetLocationTime(\"%s\", \"%s\")" % [location, timeblock]
		if timeblock == "":
			call = "SetLocation(\"%s\")" % location
		elif location == "":
			call = "SetTime(\"%s\")" % timeblock
		_run_console_sheep("{ %s; }" % call, "`Console`:jump")
	layer.add_child(console)
	var cfg = ""
	if asset_loader != null and not asset_loader.find_asset(current_result_data, "GAME.CFG").is_empty():
		cfg = asset_loader.read_asset(current_result_data, "GAME.CFG").get_string_from_ascii()
	console.setup(cfg)
	return console

# Compiles and runs console Sheep untagged, so a scene change doesn't kill it
# (FUN_00509bba runs it as a normal async call). Returns the compile error or "".
func _run_console_sheep(source: String, script_name: String) -> String:
	if scene_logic == null or not scene_logic.is_ready():
		return "no scene loaded"
	var script = scene_logic.compiler.compile(source, script_name)
	if script == null:
		push_warning("Console: %s" % "; ".join(scene_logic.compiler.errors))
		return scene_logic.compiler.errors[0] if not scene_logic.compiler.errors.is_empty() else "compile failed"
	print("Console: %s" % source)
	scene_logic.api.vm.execute(script, "", Callable(), "")
	return ""

func toggle_debug_console() -> void:
	var console = _get_debug_console()
	if scene_logic != null and scene_logic.api != null:
		console.locations = scene_logic.api.valid_locations
		console.timeblocks = scene_logic.api.valid_timeblocks
	var s = maxi(1, int(ui_fonts.scale_for(_view_height()))) if ui_fonts != null else 1
	console.layout(get_viewport().get_visible_rect().size, s)
	console.toggle()

func _get_gps_overlay() -> GK3GPSOverlay:
	var overlay = get_node_or_null("GPSLayer/GPSOverlay") as GK3GPSOverlay
	if overlay != null:
		return overlay
	var layer = CanvasLayer.new()
	layer.name = "GPSLayer"
	layer.layer = 12
	add_child(layer)
	overlay = GK3GPSOverlay.new()
	overlay.texture_loader = _texture_by_name
	overlay.style_label = func(label: Label, size_suffix: String) -> void:
		if ui_fonts != null:
			ui_fonts.apply(label, GK3UIFonts.ROLE_GPS, _view_height(), "", size_suffix)
	if not asset_loader.find_asset(current_result_data, "GPS.TXT").is_empty():
		overlay.data = GK3GPSOverlay.parse_gps(asset_loader.read_asset(current_result_data, "GPS.TXT").get_string_from_ascii())
	layer.add_child(overlay)
	return overlay

func show_gps(location: String) -> void:
	var overlay = _get_gps_overlay()
	if not overlay.is_powered_on():
		overlay.power_on(location)

func hide_gps() -> void:
	var overlay = get_node_or_null("GPSLayer/GPSOverlay")
	if overlay != null:
		overlay.power_off()

func is_gps_on() -> bool:
	var overlay = get_node_or_null("GPSLayer/GPSOverlay")
	return overlay != null and overlay.is_powered_on()

# ---- Binoculars (gengine BinocsOverlay; Sheep ShowBinocs) ----
# The binoculars use the game camera. It rises 10000 units so only the sky
# shows. The arrows turn the view (1 rad/s), and zooming in swaps in the
# target's BSP (scene override) with its camera position and angle at 30 deg
# FOV. BINOCS.SHP functions show/hide the actors there; the current scene's SIF
# has already loaded them, hidden.

const BINOCS_RAISE := 10000.0

func _get_binocs_overlay() -> GK3BinocsOverlay:
	var overlay = get_node_or_null("BinocsLayer/BinocsOverlay") as GK3BinocsOverlay
	if overlay != null:
		return overlay
	var layer = CanvasLayer.new()
	layer.name = "BinocsLayer"
	layer.layer = 14
	add_child(layer)
	overlay = GK3BinocsOverlay.new()
	overlay.texture_loader = _texture_by_name
	overlay.zoom_in_pressed.connect(_binocs_zoom_in)
	overlay.zoom_out_pressed.connect(_binocs_zoom_out)
	overlay.exit_pressed.connect(hide_binocs)
	layer.add_child(overlay)
	return overlay

func is_binocs_showing() -> bool:
	return not _binocs.is_empty()

func _binocs_use_cases() -> Dictionary:
	if _binocs_use_case_cache.is_empty() and not asset_loader.find_asset(current_result_data, "BINOCS.TXT").is_empty():
		_binocs_use_case_cache = GK3BinocsOverlay.parse_use_cases(asset_loader.read_asset(current_result_data, "BINOCS.TXT").get_string_from_ascii())
	return _binocs_use_case_cache

# gengine BinocsOverlay::Show: the view starts at the camera's current angle,
# whichever way the ego faces.
func show_binocs() -> void:
	if is_binocs_showing():
		return
	var camera_node = get_node_or_null("Camera3D") as Camera3D
	if camera_node == null or scene_logic == null:
		return
	var location = str(scene_logic.progress.get_location()).to_upper()
	var key = location + str(scene_logic.progress.get_timeblock()).to_upper()
	var use_case: Dictionary = _binocs_use_cases().get(key, {})
	if use_case.is_empty():
		push_error("ShowBinocs: no BINOCS.TXT use case for %s" % key)
		return
	camera_node.position.y += BINOCS_RAISE * _get_bsp_preview_scale()
	_binocs = {
		"location": location, "use_case": use_case,
		"angle": Vector2(PI - camera_yaw, -camera_pitch),   # GK3 camera angle (yaw, pitch)
		"out_pos": Vector3.ZERO, "fov": camera_node.fov, "zoom": "", "limits": [Vector2.ZERO, Vector2.ZERO],
	}
	_get_binocs_overlay().open()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if game_hud != null:
		game_hud.visible = false

# gengine BinocsOverlay::Hide: back down; the camera keeps the binoculars' angle.
# The put-away anim plays as a (skippable) action.
func hide_binocs(play_anim := true) -> void:
	if not is_binocs_showing():
		return
	if _get_binocs_overlay().zoomed_in:
		_binocs_zoom_out()
	var camera_node = get_node_or_null("Camera3D") as Camera3D
	if camera_node != null:
		camera_node.position.y -= BINOCS_RAISE * _get_bsp_preview_scale()
	var anim = str(_binocs.use_case.get("anim", ""))
	_binocs = {}
	_get_binocs_overlay().close()
	if game_hud != null:
		game_hud.visible = true
	if play_anim and anim != "" and scene_logic != null:
		scene_logic.actions.execute_custom_action("", "", "", "wait StartAnimation(\"%s\")" % anim)

func _update_binocs(delta: float) -> void:
	var overlay = _get_binocs_overlay()
	var angle: Vector2 = _binocs.angle + overlay.get_arrow_direction() * delta
	if overlay.zoomed_in:
		angle = angle.clamp(_binocs.limits[0], _binocs.limits[1])
	else:
		angle.y = clampf(angle.y, GK3BinocsOverlay.PITCH_MIN, GK3BinocsOverlay.PITCH_MAX)
		_binocs.zoom = GK3BinocsOverlay.zoom_target(_binocs.location, angle, _binocs.use_case)
		overlay.set_can_zoom_in(_binocs.zoom != "")
	_binocs.angle = angle
	camera_yaw = PI - angle.x
	camera_pitch = -angle.y
	_apply_camera_rotation()

func _binocs_zoom_in() -> void:
	if not is_binocs_showing() or str(_binocs.zoom) == "":
		return
	var code = str(_binocs.zoom)
	var entry: Dictionary = _binocs.use_case.zooms.get(code, {})
	var camera_node = get_node_or_null("Camera3D") as Camera3D
	if entry.is_empty() or camera_node == null:
		return
	_binocs.out_angle = _binocs.angle
	_binocs.out_pos = camera_node.position
	_override_scene_asset(str(entry.scene), str(entry.get("floor", "")))
	camera_node.position = _transform_to_preview_space(entry.pos)
	var angle = Vector2(deg_to_rad(entry.angle.x), deg_to_rad(entry.angle.y))
	_binocs.angle = angle
	_binocs.limits = [angle - GK3BinocsOverlay.ZOOMED_IN_RANGE, angle + GK3BinocsOverlay.ZOOMED_IN_RANGE]
	_binocs.fov = camera_node.fov
	camera_node.fov = GK3BinocsOverlay.ZOOMED_IN_FOV
	camera_yaw = PI - angle.x
	camera_pitch = -angle.y
	_apply_camera_rotation()
	_get_binocs_overlay().set_zoomed_in(true)
	# A previous zoom's enter script still running finishes first (gengine
	# fast-forwards it); then "<loc>all<code>ent$" if BINOCS.SHP has it, then ENTERSHEEP.
	var vm = scene_logic.api.vm
	var script = scene_logic.api.load_script("BINOCS.SHP")
	if script == null:
		return
	var enter = str(entry.enter)
	var run_enter = func() -> void:
		if enter != "" and vm._resolve_function_name(script, enter) != "":
			vm.execute(script, enter)
	var all_function = "%sall%sent$" % [_binocs.location, code]
	if vm._resolve_function_name(script, all_function) != "":
		vm.execute(script, all_function, run_enter)
	else:
		run_enter.call()

func _binocs_zoom_out() -> void:
	if not is_binocs_showing() or not _get_binocs_overlay().zoomed_in:
		return
	var code = str(_binocs.zoom)
	var entry: Dictionary = _binocs.use_case.zooms.get(code, {})
	_clear_scene_override()
	var camera_node = get_node_or_null("Camera3D") as Camera3D
	if camera_node != null:
		camera_node.position = _binocs.out_pos
		camera_node.fov = float(_binocs.fov)
	_binocs.angle = _binocs.get("out_angle", _binocs.angle)
	camera_yaw = PI - _binocs.angle.x
	camera_pitch = -_binocs.angle.y
	_apply_camera_rotation()
	_get_binocs_overlay().set_zoomed_in(false)
	var script = scene_logic.api.load_script("BINOCS.SHP")
	var exit_function = str(entry.get("exit", ""))
	if script != null and exit_function != "" and scene_logic.api.vm._resolve_function_name(script, exit_function) != "":
		scene_logic.api.vm.execute(script, exit_function)

# ---- Save / load (gengine SaveManager + Scene::OnPersist + SheepVM::OnPersist) ----

func can_save_now() -> bool:
	# gengine: no saving during actions or with the action bar up; the
	# timeblock card is the one screen with a Save button.
	if scene_logic == null or not scene_logic.is_ready():
		return false
	if changing_timeblock:
		return _get_timeblock_screen().is_showing()
	if is_binocs_showing() or is_fingerprint_showing():
		return false
	if scene_logic.actions.is_action_playing() or (action_bar != null and action_bar.is_showing()):
		return false
	return player_body != null

var _save_screenshot: Image = null   # taken when the save screen opened

func save_game(path: String, description: String, quick := false) -> bool:
	if not can_save_now():
		_hud_prompt("Can't save right now")
		return false
	var state = {
		"progress": scene_logic.progress.get_state(),
		"inventory": scene_logic.inventory.get_state() if scene_logic.inventory != null else {},
		"sidney": _sidney_file_system().get_state(),   # gengine Sidney::OnPersist (files)
		"sidney_email": _sidney_mail().get_state(),
		"sidney_translate": _sidney_translator().get_state(),
		"sidney_suspects": _sidney_suspect_list().get_state(),
		"sidney_search": _sidney_search_screen().get_state(),
		"sidney_analyze": _sidney_analyzer().get_state(),
		"actions": scene_logic.actions.get_state(),
		"sheep": scene_logic.api.get_state(),
		"scene": _capture_scene_state() if not changing_timeblock else {},
	}
	var screenshot: Image = _save_screenshot if _save_screenshot != null else get_viewport().get_texture().get_image()
	_save_screenshot = null
	var header = GK3SaveManager.make_header(description, state.progress, screenshot, quick, scene_logic.progress.get_max_score())
	if not GK3SaveManager.write(path, header, state):
		_hud_prompt("Saving failed")
		return false
	print("Saved %s (%s, %s %s)" % [path, description, header.location, header.timeblock])
	_hud_prompt("Game saved")
	return true

func _hud_prompt(text: String) -> void:
	if game_hud != null:
		game_hud.show_interaction_prompt(text)

func _capture_scene_state() -> Dictionary:
	var actors = {}
	for noun in scene_actor_nodes:
		var node = scene_actor_nodes[noun]
		if node != null and is_instance_valid(node):
			actors[noun] = { "pos": node.position, "yaw": node.rotation.y, "visible": node.visible }
	var boxes = {}
	if scene_objects != null:
		for key in scene_objects._boxes:
			boxes[key] = bool(scene_objects._boxes[key].visible)
	var fidget_state = {}
	for noun in fidgets:
		fidget_state[noun] = { "slots": fidgets[noun].slots.duplicate(), "active": fidgets[noun].active }
	var models = {}
	if animator != null:
		for key in animator._models:
			var model = animator._models[key]
			if model == null:
				continue
			var meshes = []
			for mesh_block in model.rig.meshes:
				var subs = []
				for sub in mesh_block.submeshes:
					subs.append(sub.positions)
				meshes.append({ "transform": mesh_block.transform, "positions": subs })
			models[key] = { "model_world": model.model_world, "meshes": meshes }
	var camera_node = get_node_or_null("Camera3D") as Camera3D
	return {
		"location": current_scene_key, "timeblock": start_timeblock,
		# noun: the controlled actor, which SetEgo may have changed (gengine Scene::OnPersist egoNoun).
		"ego": { "noun": ego_noun, "visible": player_body.visible, "pos": _player_world_feet(), "heading": rad_to_deg(-player_body.rotation.y), "height_from_anim": _ego_height_from_anim } if player_body != null else {},
		"actors": actors,
		"objects": { "states": scene_objects._states.duplicate(true) if scene_objects != null else {}, "undrawn": scene_objects._undrawn.duplicate() if scene_objects != null else {}, "boxes": boxes },
		"boundary": { "regions": walker_boundary.unwalkable_regions.duplicate(), "rects": walker_boundary.unwalkable_rects.duplicate() } if walker_boundary != null else {},
		"fidgets": fidget_state, "walk_anims": _walk_anim_overrides.duplicate(true), "moods": _moods.duplicate(),
		"conversation": { "active": _active_conversation, "saved": _conversation_saved.duplicate(true) },
		"models": models,
		"camera": { "pos": camera_node.position, "yaw": camera_yaw, "pitch": camera_pitch, "fov": camera_node.fov } if camera_node != null else {},
		"soundtracks": soundtracks.get_state() if soundtracks != null else [],
		"scene_soundtracks": _scene_soundtracks.duplicate(),
		"scene_override": str(_scene_override.get("name", "")),
		"gps": is_gps_on(),   # gengine GPSOverlay::OnPersist
		"camera_bounds": { "enabled": camera_bounds_enabled, "blocks": _camera_block_models.keys(), "forced_cuts": forced_camera_cuts },   # GameCamera::OnPersist
		"custom": custom_scene.get_state() if custom_scene != null else {},   # the custom class's persisted fields
	}

# gengine SaveManager::LoadInternal: restore progress, (timeblock card if saved
# there,) reload the location without SCENE:ENTER, apply the scene state, then
# restart blocked Sheep threads.
func load_game(path: String) -> bool:
	var state = GK3SaveManager.read_state(path)
	if state.is_empty() or scene_logic == null or not scene_logic.is_ready():
		_hud_prompt("Loading failed")
		return false
	print("Loading %s" % path)
	# Cancel a timeblock flow in progress (loading from the card).
	_timeblock_flow_id += 1
	var flow = _timeblock_flow_id
	changing_timeblock = false
	var card = get_node_or_null("TimeblockLayer/TimeblockScreen")
	if card != null:
		card.visible = false
	scene_logic.api.vm.stop_all()
	hide_binocs(false)
	if is_fingerprint_showing():
		_get_fingerprint_screen().hide_screen()
	inventory_uninspect()
	hide_inventory()
	_get_animator().reset()
	_stop_sounds()
	_stop_soundtracks("", true)
	_npc_walks.clear()
	if action_bar != null:
		action_bar.hide_bar(false)
	for screen_name in ["DeathScreen", "FinishedScreen"]:
		var screen = get_node_or_null(screen_name)
		if screen != null:
			screen.queue_free()
	if player_body != null and is_instance_valid(player_body):
		player_body.stop_walking()
	scene_logic.progress.set_state(state.get("progress", {}))
	if scene_logic.inventory != null:
		scene_logic.inventory.set_state(state.get("inventory", {}))
	_sidney_file_system().set_state(state.get("sidney", {}))
	_sidney_mail().set_state(state.get("sidney_email", {}))
	_sidney_translator().set_state(state.get("sidney_translate", {}))
	_sidney_suspect_list().set_state(state.get("sidney_suspects", {}))
	_sidney_search_screen().set_state(state.get("sidney_search", {}))
	_sidney_analyzer().set_state(state.get("sidney_analyze", {}))
	if is_sidney_showing():
		_get_sidney_screen().visible = false
		_get_sidney_screen()._showing = false
	scene_logic.actions.set_state(state.get("actions", {}))
	scene_logic.api.set_state(state.get("sheep", {}))
	var location = str(scene_logic.progress.get_location()).to_upper()
	var timeblock = str(scene_logic.progress.get_timeblock()).to_upper()
	if scene_logic.progress.is_changing_timeblock():
		# Saved on the timeblock card: show it again, then start the timeblock.
		changing_timeblock = true
		var screen = _get_timeblock_screen()
		screen.show_timeblock(timeblock, true)
		await screen.continued
		if flow != _timeblock_flow_id:
			return true
		await _play_movie(timeblock + "begin")
		if flow != _timeblock_flow_id:
			return true
		changing_timeblock = false
		scene_logic.progress.end_timeblock_change(timeblock)
		_change_scene(location, timeblock, Callable())
		return true
	if location == "MAP":
		start_timeblock = timeblock
		_open_driving_screen(0)
		return true
	if is_driving_screen_showing():
		_get_driving_screen().close()
	_pending_restore = state
	start_timeblock = timeblock
	current_scene_key = location
	if scene_selector != null:
		var index = available_scenes.find(location)
		if index >= 0:
			scene_selector.select(index)
	_show_selected_scene(current_result_data, current_report_label)
	return true

# Called after the restored scene loaded (from _enter_scene_logic).
func _apply_pending_restore() -> void:
	var state = _pending_restore
	_pending_restore = {}
	var scene: Dictionary = state.get("scene", {})
	# The scene load touched location state; put the saved progress back.
	scene_logic.progress.set_state(state.get("progress", {}))
	scene_logic.actions.set_state(state.get("actions", {}))
	if not scene.is_empty():
		_apply_scene_state(scene)
	var threads = scene_logic.api.restore_threads(state.get("sheep", {}), func(source: String, script_name: String) -> SheepScript:
		return scene_logic.compiler.compile(source, script_name))
	print("Restored scene state (%d Sheep threads)" % threads)
	_hud_prompt("Game restored")

func _apply_scene_state(scene: Dictionary) -> void:
	# Fidgets started by scene init must not fight the restored state.
	for controller in fidgets.values():
		controller.player.stop()
	var ego: Dictionary = scene.get("ego", {})
	# Swap first, so the saved positions land on the right bodies.
	if str(ego.get("noun", "")) != "":
		_switch_ego_actor(str(ego.noun))
	if not ego.is_empty() and player_body != null:
		player_body.visible = bool(ego.get("visible", true))
		# Standing on something an anim climbed onto (the CS2 chair) stays there.
		_ego_height_from_anim = bool(ego.get("height_from_anim", false))
		player_body.position = _transform_entity_to_preview_space(ego.pos, not _ego_height_from_anim) + Vector3(0.0, player_body.ground_offset, 0.0)
		_set_player_heading(float(ego.heading))
		player_body.stop_walking()
	for noun in scene.get("actors", {}):
		var node = scene_actor_nodes.get(noun)
		if node != null and is_instance_valid(node):
			var a = scene.actors[noun]
			node.position = a.pos
			node.rotation = Vector3(0.0, float(a.yaw), 0.0)
			node.visible = bool(a.visible)
	# SetScene first: the saved object states belong to the BSP shown then.
	if str(scene.get("scene_override", "")) != "":
		_override_scene_asset(str(scene.scene_override))
	var objects: Dictionary = scene.get("objects", {})
	if scene_objects != null and not objects.is_empty():
		for id in objects.get("states", {}):
			scene_objects._states[id] = objects.states[id]
		scene_objects._undrawn = (objects.get("undrawn", {}) as Dictionary).duplicate()
		for key in objects.get("boxes", {}):
			if scene_objects._boxes.has(key):
				scene_objects.set_model_visible(key, bool(objects.boxes[key]))
		scene_objects._update_mask()
		_rebuild_bsp_collision()
	var boundary: Dictionary = scene.get("boundary", {})
	if walker_boundary != null and not boundary.is_empty():
		walker_boundary.unwalkable_regions = (boundary.regions as Dictionary).duplicate()
		walker_boundary.unwalkable_rects = (boundary.rects as Dictionary).duplicate()
	_walk_anim_overrides = (scene.get("walk_anims", {}) as Dictionary).duplicate(true)
	_moods = (scene.get("moods", {}) as Dictionary).duplicate()
	var conversation: Dictionary = scene.get("conversation", {})
	_active_conversation = str(conversation.get("active", ""))
	_conversation_saved = (conversation.get("saved", {}) as Dictionary).duplicate(true)
	# Model poses (gengine GKObject::OnPersist saves mesh transforms + vertices).
	var anim_player = _get_animator()
	for key in scene.get("models", {}):
		var model = anim_player._model(key)
		if model == null:
			continue
		var saved = scene.models[key]
		var meshes: Array = saved.meshes
		if meshes.size() == model.rig.meshes.size():
			for m in meshes.size():
				model.rig.meshes[m].transform = meshes[m].transform
				var subs: Array = meshes[m].positions
				if subs.size() == model.rig.meshes[m].submeshes.size():
					for s in subs.size():
						if (subs[s] as PackedVector3Array).size() == (model.rig.meshes[m].submeshes[s].positions as PackedVector3Array).size():
							model.rig.meshes[m].submeshes[s].positions = subs[s]
			model.rig.dirty = true
		model.model_world = saved.model_world
		model._commit()
	for noun in scene.get("fidgets", {}):
		var controller = fidgets.get(noun)
		if controller == null:
			continue
		var f = scene.fidgets[noun]
		controller.slots = (f.slots as Dictionary).duplicate()
		controller.active = ""
		if str(f.active) != "":
			controller.start(str(f.active))
	if custom_scene != null:
		custom_scene.set_state(scene.get("custom", {}))
	var cam: Dictionary = scene.get("camera", {})
	var camera_node = get_node_or_null("Camera3D") as Camera3D
	if camera_node != null and not cam.is_empty():
		camera_node.position = cam.pos
		camera_yaw = float(cam.yaw)
		camera_pitch = float(cam.pitch)
		camera_node.fov = float(cam.fov)
		_apply_camera_rotation()
	# Soundtracks resume where they were (the exe saves each one's node and
	# position, FUN_0051c235); older saves only have names.
	var saved_tracks = scene.get("soundtracks", [])
	var parsed_tracks = {}
	var track_states = []
	for entry in saved_tracks:
		var track_state = entry if entry is Dictionary else { "name": str(entry), "index": -1 }
		var parsed = _load_soundtrack(str(track_state.get("name", "")))
		if not parsed.is_empty():
			parsed_tracks[str(track_state.name).to_upper()] = parsed
			track_states.append(track_state)
	# (A name-only entry restores at index -1: it starts from the top next frame.)
	_get_soundtrack_player().set_state(track_states, parsed_tracks)
	_scene_soundtracks = scene.get("scene_soundtracks", _scene_soundtracks)
	var bounds: Dictionary = scene.get("camera_bounds", {})
	if not bounds.is_empty():
		camera_bounds_enabled = bool(bounds.get("enabled", true))
		forced_camera_cuts = bool(bounds.get("forced_cuts", false))   # GameCamera mForcedCinematicMode
		for model_name in bounds.get("blocks", []):
			_set_camera_block_model(str(model_name), true)
	if bool(scene.get("gps", false)):
		show_gps(str(scene.get("location", current_scene_key)))

func _get_save_load_screen() -> GK3SaveLoadScreen:
	var screen = get_node_or_null("SaveLoadLayer/SaveLoadScreen") as GK3SaveLoadScreen
	if screen != null:
		return screen
	var layer = CanvasLayer.new()
	layer.name = "SaveLoadLayer"
	layer.layer = 50
	add_child(layer)
	screen = GK3SaveLoadScreen.new()
	screen.texture_loader = _texture_by_name
	screen.text_lookup = _localized_string
	screen.font_style = _fixed_layout_font
	screen.play_sound = func(sound_name: String) -> void: _play_sound(sound_name)
	if asset_loader != null and not asset_loader.find_asset(current_result_data, "MSGBOX.TXT").is_empty():
		screen.msgbox_text = asset_loader.read_asset(current_result_data, "MSGBOX.TXT").get_string_from_ascii()
	layer.add_child(screen)
	screen.save_requested.connect(func(path: String, description: String) -> void: save_game(path, description))
	screen.load_requested.connect(func(path: String) -> void: load_game(path))
	return screen

# A font for text in the original 640x480 layouts (save/load screen, message
# box): the .FON at its own size in the original style, otherwise the modern
# font at the UI size in the .FON's color. The layout's canvas does the scaling.
func _fixed_layout_font(font_name: String) -> Dictionary:
	if ui_fonts == null:
		return {}
	if ui_fonts.original_style():
		var font = GK3BitmapFont.without_fallbacks(ui_fonts.bitmap_font(font_name))
		if font is FontFile:
			return { "font": font, "size": GK3BitmapFont.glyph_height(font as FontFile), "color": Color.WHITE }
	var parsed: Dictionary = ui_fonts.fon(font_name)
	return { "font": ui_fonts.modern_font if ui_fonts.modern_font != null else ThemeDB.fallback_font,
		"size": int(GK3UIFonts.MODERN_SIZES[GK3UIFonts.ROLE_UI]), "color": parsed.get("color", Color.WHITE) }

func open_save_screen() -> void:
	if not can_save_now():
		_hud_prompt("Can't save right now")
		return
	# The thumbnail is the game view, so grab it before the menu/save UI cover it.
	_save_screenshot = await _capture_game_view()
	_close_option_bar()
	_get_save_load_screen().open(GK3SaveLoadScreen.MODE_SAVE)

# The current frame without the in-game menu or the HUD strip: the menu closes,
# the HUD hides for one drawn frame.
func _capture_game_view() -> Image:
	_close_option_bar()
	var hud_visible = game_hud != null and game_hud.visible
	if hud_visible:
		game_hud.visible = false
	await RenderingServer.frame_post_draw
	var image = get_viewport().get_texture().get_image()
	if hud_visible and is_instance_valid(game_hud):
		game_hud.visible = true
	return image

func open_load_screen() -> void:
	_close_option_bar()
	_get_save_load_screen().open(GK3SaveLoadScreen.MODE_LOAD)

# gengine SaveManager::HandleQuickSaveQuickLoad: F5 quick save, F6 quick load.
func quick_save() -> void:
	if changing_timeblock:
		return
	_save_screenshot = await _capture_game_view()   # thumbnail without the HUD
	save_game(GK3SaveManager.quick_save_path(), "(Quick Save)", true)

func quick_load() -> void:
	if scene_logic != null and (scene_logic.actions.is_action_playing() or (action_bar != null and action_bar.is_showing())):
		return
	if FileAccess.file_exists(GK3SaveManager.quick_save_path()):
		load_game(GK3SaveManager.quick_save_path())

# ---- Scene functions, walker obstacles, blinks ----

# Positions of every walker except `noun` (gengine paths around other walkers).
func _walker_obstacles(noun: String) -> PackedVector3Array:
	var out = PackedVector3Array()
	if noun != ego_noun and player_body != null and is_instance_valid(player_body):
		out.append(_player_world_feet())
	for key in scene_actor_nodes:
		var node = scene_actor_nodes[key]
		if key != noun and node != null and is_instance_valid(node) and node.visible:
			out.append(node.position)
	return out

# Sheep CallSceneFunction and each scene's "init" (gengine SceneFunctions: keyed
# "<location>-<name>"). In GK3.exe CallSceneFunction goes to the scene's SIF
# custom= class (GK3CustomScene); the "init" keys are gengine's own data
# workarounds, and the GPS keys stand in for the GPS overlay's own hooks.
func _on_scene_function(function_name: String, done: Callable, location_override := "") -> void:
	if custom_scene != null and location_override == "" and custom_scene.kind.to_lower() in ["angels", "laser", "chess", "bridge", "circle", "holy"]:
		custom_scene.scene_function(function_name, done)
		return
	var location = location_override if location_override != "" else (str(scene_logic.progress.get_location()) if scene_logic != null and scene_logic.progress != null else current_scene_key)
	var key = ("%s-%s" % [location, function_name]).to_lower()
	var timeblock = start_timeblock.to_upper()
	match key:
		"ms3-init":
			# Clears a flag the original can leave set, soft-locking the eavesdrop scene.
			scene_logic.progress.clear_flag("TE6Topics")
		"cse-init":
			# A one-pixel boundary gap lets Montreaux walk through a door.
			if (timeblock == "202P" or timeblock == "303P") and walker_boundary != null:
				walker_boundary.set_region_blocked(6, 6, true)
		"lby-init":
			# Buchelli's wine glass on the table after he left for the dining room.
			if timeblock == "205P" and scene_logic.progress.get_game_variable("LSRState") > 2:
				var anim = _get_animator().load_animation("VITLBYSTANDWBRB")
				if anim != null:
					for model_name in ["bglass", "bourbon"]:
						var node = anim.first_vertex_node_for_model(model_name, func(act: String) -> String:
							var a = animator.load_vertex_animation(act)
							return GK3Animator.model_key(a.model_name) if a != null else "")
						var act = animator.load_vertex_animation(node.act) if not node.is_empty() else null
						var model = animator._model(model_name) if act != null else null
						if model != null:
							model.sample(act, act.frame_count - 1, bool(node.absolute), GK3Animation.absolute_transform(node) if node.absolute else Transform3D.IDENTITY)
		"cd1-init":
			# Emilio's seat at Chateau de Blanchfort in 104P (gengine's measured spot).
			if timeblock == "104P":
				var emilio = scene_actor_nodes.get("EMILIO")
				if emilio != null and is_instance_valid(emilio):
					emilio.position = Vector3(1272.0, 723.0, -616.0)
					_notify_animated_actor_moved(_model_name_of(emilio))
		# gengine SceneFunctions GPS_On/GPS_Off: the GPS has no Sheep call of its own.
		"ler-on", "mcf-on", "bec-on":
			show_gps(location)
		"ler-off", "mcf-off", "bec-off":
			hide_gps()
	if done.is_valid():
		done.call()

# gengine Scene::Update: with no action playing, the ego standing inside a
# trigger rect runs <noun>:WALK. Walker::FindEarliestPathNodeInsideActiveTriggerRegion
# stops a free walk where it enters a trigger with a WALK action; stopping the
# walk when the action starts has the same effect.
func _check_scene_triggers() -> void:
	if scene_triggers.is_empty() or player_body == null or not is_instance_valid(player_body):
		return
	if scene_logic == null or not scene_logic.is_ready() or scene_logic.actions.is_action_playing() or changing_timeblock:
		return
	var feet = _player_world_feet()
	var xz = Vector2(feet.x, feet.z)
	for trigger in scene_triggers:
		if (trigger.rect as Rect2).has_point(xz) and scene_logic.actions.has_action(str(trigger.noun), "WALK"):
			# Stop first: stop_walking() drops the pending walk callback, so stopping
			# after the action started would orphan a walk/turn the action's Sheep
			# began synchronously (LBY 110A FRONT_DESK:WALK -> SetConversation /
			# WalkTo hung forever, blocking every later click). The approach that
			# was under way (e.g. FRONT_DOOR:OPEN) is abandoned, as in gengine.
			player_body.stop_walking()
			scene_logic.actions.execute_action(str(trigger.noun), "WALK")
			return

# Creates the SIF custom= class for the scene just loaded (GK3.exe
# FUN_0050fad5 picks the class; its load handler runs once the models exist).
func _create_custom_scene() -> void:
	if custom_scene != null:
		custom_scene.close()
	custom_scene = null
	_entity_nodes.clear()
	_dirty_model_geometry.clear()
	_actors_without_floor_snap.clear()
	if current_custom_kind == "":
		return
	var progress = scene_logic.progress
	if current_custom_kind.to_lower() == "laser":
		if _laser_heads == null:
			_laser_heads = GK3ExeTables.load_laser_heads(scene_logic.exe_path)
		var laser = GK3LaserScene.new(_laser_heads)
		laser.set_model_transform = _set_world_model_transform
		laser.cast_ray = _custom_scene_ray
		laser.set_flag = func(flag: String, on: bool) -> void:
			if on:
				progress.set_flag(flag)
			else:
				progress.clear_flag(flag)
		laser.kind = current_custom_kind
		custom_scene = laser
	elif current_custom_kind.to_lower() == "chess":
		if _chess_board == null:
			_chess_board = GK3ExeTables.load_chess_board(scene_logic.exe_path)
		var chess = GK3ChessScene.new(_chess_board)
		chess.set_scene_texture = func(model_name: String, texture: String) -> void: _on_scene_texture("", model_name, texture)
		chess.set_flag = func(flag: String, on: bool) -> void:
			if on:
				progress.set_flag(flag)
			else:
				progress.clear_flag(flag)
		chess.execute_action = func(noun: String, verb: String) -> void: scene_logic.actions.execute_action(noun, verb)
		chess.kind = current_custom_kind
		custom_scene = chess
	elif current_custom_kind.to_lower() == "bridge":
		if _bridge_squares == null:
			_bridge_squares = GK3ExeTables.load_bridge_squares(scene_logic.exe_path)
		var bridge = GK3BridgeScene.new(_bridge_squares)
		bridge.set_model_transform = _set_world_model_transform
		bridge.set_flag = func(flag: String, on: bool) -> void:
			if on:
				progress.set_flag(flag)
			else:
				progress.clear_flag(flag)
		bridge.ego_position = func() -> Variant:
			return _player_world_feet() if player_body != null and is_instance_valid(player_body) else null
		bridge.position_of = func(position_name: String) -> Variant:
			var entry = scene_positions.get(_normalize_position_label(position_name), {})
			return entry.get("pos") if entry is Dictionary and entry.get("pos") is Vector3 else null
		bridge.kind = current_custom_kind
		custom_scene = bridge
	elif current_custom_kind.to_lower() == "circle":
		if _pendulum_config == null:
			var text = asset_loader.read_asset(current_result_data, "PENDULUM.TXT").get_string_from_ascii() if asset_loader != null else ""
			_pendulum_config = GK3CircleScene.parse_config(text)
			if (_pendulum_config as Dictionary).is_empty():
				push_warning("TE3: PENDULUM.TXT not found; the ring and pendulum stay still")
		var circle = GK3CircleScene.new(_pendulum_config)
		# The ring moves every frame: transforms only; picking geometry is
		# refreshed when a click needs it (_refresh_dirty_model_geometry).
		circle.set_model_transform = func(model_name: String, xf: Transform3D) -> void: _set_world_model_transform(model_name, xf, false)
		circle.set_flag = func(flag: String, on: bool) -> void:
			if on:
				progress.set_flag(flag)
			else:
				progress.clear_flag(flag)
		circle.ego_position = func() -> Variant:
			return _player_world_feet() if player_body != null and is_instance_valid(player_body) else null
		circle.position_of = func(position_name: String) -> Variant:
			var entry = scene_positions.get(_normalize_position_label(position_name), {})
			return entry.get("pos") if entry is Dictionary and entry.get("pos") is Vector3 else null
		circle.rotate_ego = _rotate_ego_about_world_y
		circle.place_ego = _place_ego_world
		circle.model_center = func(model_name: String) -> Variant:
			_refresh_dirty_model_geometry()
			var box = scene_objects.get_world_aabb(model_name) if scene_objects != null else AABB()
			return box.get_center() if box.size != Vector3.ZERO else null
		circle.kind = current_custom_kind
		custom_scene = circle
	elif current_custom_kind.to_lower() == "holy":
		var holy = GK3HolyScene.new()
		holy.set_flag = func(flag: String, on: bool) -> void:
			if on:
				progress.set_flag(flag)
			else:
				progress.clear_flag(flag)
		holy.set_actor_floor_snap = func(noun: String, snap: bool) -> void:
			if snap:
				_actors_without_floor_snap.erase(noun.to_upper())
			else:
				_actors_without_floor_snap[noun.to_upper()] = true
		holy.kind = current_custom_kind
		custom_scene = holy
	else:
		custom_scene = GK3CustomScene.create(current_custom_kind)
	custom_scene.run_sheep = func(source: String, done: Callable) -> void:
		var script = scene_logic.compiler.compile("{ %s }" % source, "custom scene %s" % current_custom_kind)
		scene_logic.api.vm.execute(script, "", done, scene_logic.api.top_layer_tag)
	custom_scene.set_model_visible = func(model_name: String, on: bool) -> void:
		if scene_objects != null:
			scene_objects.set_model_visible(model_name, on)
		# A texture-swapped BSP object is drawn by its overlay (_on_scene_texture).
		var bsp = get_node_or_null("BSPPreview")
		var overlay = bsp.get_node_or_null("STex_" + model_name.to_lower()) if bsp != null else null
		if overlay != null:
			overlay.visible = on
	custom_scene.get_nv_count = func(noun: String, verb: String) -> int: return int(progress.get_noun_verb_count(noun, verb))
	custom_scene.set_nv_count = func(noun: String, verb: String, count: int) -> void: progress.set_noun_verb_count(noun, verb, count)
	custom_scene.inc_nv_count = func(noun: String, verb: String) -> void: progress.inc_noun_verb_count(noun, verb)
	custom_scene.ego_noun = func() -> String: return ego_noun
	custom_scene.get_var = func(var_name: String) -> int: return int(progress.get_game_variable(var_name))
	custom_scene.set_var = func(var_name: String, value: int) -> void: progress.set_game_variable(var_name, value)
	custom_scene.get_flag = func(flag: String) -> bool: return bool(progress.get_flag(flag))
	custom_scene.scene_loaded()

# Places a scene model (GK3 world space; the exe's model matrix) and keeps its
# picking geometry in step.
func _set_world_model_transform(model_name: String, xf: Transform3D, update_geometry := true) -> void:
	var key = model_name.to_lower()
	var node = _entity_nodes.get(key)
	if node == null or not is_instance_valid(node):
		node = null
		var world_root = get_node_or_null("BSPPreview/SceneEntities")
		if world_root == null:
			return
		for child in world_root.get_children():
			if str(child.get_meta("model_name", "")).to_lower() == key:
				node = child
				_entity_nodes[key] = child
				break
		if node == null:
			return
	node.transform = xf
	if update_geometry:
		_update_model_geometry(key, node)
	else:
		_dirty_model_geometry[key] = node

func _update_model_geometry(model_name: String, node: Node3D) -> void:
	_dirty_model_geometry.erase(model_name)
	var mesh_instance = node.get_node_or_null("Mesh") as MeshInstance3D
	if mesh_instance != null and scene_objects != null:
		scene_objects.set_box_geometry(model_name, _world_aabb(mesh_instance), _world_faces(mesh_instance))

func _refresh_dirty_model_geometry() -> void:
	for key in _dirty_model_geometry.keys():
		var node = _dirty_model_geometry[key]
		if node != null and is_instance_valid(node):
			_update_model_geometry(key, node)
	_dirty_model_geometry.clear()

# TE3: Gabriel rides the ring (GK3CircleScene). GK3 headings grow with the
# same rotation, and the player's yaw is -heading.
func _rotate_ego_about_world_y(angle: float) -> void:
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if player_body == null or not is_instance_valid(player_body) or bsp_node == null:
		return
	var feet = Basis(Vector3.UP, angle) * _player_world_feet()
	player_body.position = bsp_node.transform * feet + Vector3(0.0, player_body.ground_offset, 0.0)
	player_body.rotation.y -= angle
	_notify_animated_actor_moved(ego_model_name)

func _place_ego_world(world_position: Vector3, heading_radians: float) -> void:
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if player_body == null or not is_instance_valid(player_body) or bsp_node == null:
		return
	if player_body.has_method("stop_walking"):
		player_body.stop_walking()
	player_body.position = bsp_node.transform * world_position + Vector3(0.0, player_body.ground_offset, 0.0)
	_ego_height_from_anim = false
	_set_player_heading(rad_to_deg(heading_radians))
	_notify_animated_actor_moved(ego_model_name)

# Distance along a GK3-world ray to the BSP (and the player) or the first of
# `models` (other than `ignore`); the full length if nothing is hit
# (GK3.exe FUN_004c349c: BSP ray FUN_00548350, model rays FUN_00547c60).
func _custom_scene_ray(from: Vector3, to: Vector3, models: Array, ignore: String) -> float:
	var dist = from.distance_to(to)
	var bsp_node = get_node_or_null("BSPPreview") as Node3D
	if bsp_node != null:
		var a = bsp_node.transform * from
		var b = bsp_node.transform * to
		var query = PhysicsRayQueryParameters3D.create(a, b)
		query.collision_mask = 1
		var hit = get_world_3d().direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			dist = minf(dist, from.distance_to(bsp_node.transform.affine_inverse() * hit.position))
	if scene_objects != null:
		var dir = (to - from).normalized()
		for model_name in models:
			if str(model_name).nocasecmp_to(ignore) == 0 or not scene_objects.is_visible(str(model_name)):
				continue
			var box: Dictionary = scene_objects._boxes.get(str(model_name).to_lower(), {})
			var tris: PackedVector3Array = box.get("faces", PackedVector3Array())
			for i in range(0, tris.size() - 2, 3):
				var p: Variant = Geometry3D.ray_intersects_triangle(from, dir, tris[i], tris[i + 1], tris[i + 2])
				if p != null:
					dist = minf(dist, from.distance_to(p))
	return dist

# gengine FaceController blinks: every Blink Frequency (ms, FACES.TXT, default
# section as fallback) an actor plays one of its Blink Anims (weighted).
func _update_blinks(delta: float) -> void:
	if animator == null or _face_configs().is_empty():
		return
	var nouns = scene_actor_nodes.keys()
	if ego_noun != "":
		nouns.append(ego_noun)
	for noun in nouns:
		var face_id = _face_id_for(noun)
		var config = _face_configs().get(face_id, {})
		var anims_text = str(config.get("blink anims", ""))
		if anims_text == "":
			continue
		if noun != ego_noun:
			var node = scene_actor_nodes.get(noun)
			if node == null or not is_instance_valid(node) or not node.visible:
				continue
		var t = float(_blink_timers.get(noun, -1.0))
		if t < 0.0:
			_blink_timers[noun] = _roll_blink_time(config)
			continue
		t -= delta
		if t > 0.0:
			_blink_timers[noun] = t
			continue
		_blink_timers[noun] = _roll_blink_time(config)
		var parts = anims_text.split(",")
		var choices = []
		var total = 0
		for i in range(0, parts.size() - 1, 2):
			var weight = parts[i + 1].strip_edges().to_int()
			choices.append([parts[i].strip_edges(), weight])
			total += weight
		if total <= 0:
			continue
		var roll = randi_range(1, total)
		for choice in choices:
			roll -= int(choice[1])
			if roll <= 0:
				if animator.load_animation(choice[0]) != null:
					animator.start(choice[0])
				break

func _roll_blink_time(config: Dictionary) -> float:
	var text = str(config.get("blink frequency", _face_configs().get("DEFAULT", {}).get("blink frequency", "5000,12000")))
	var parts = text.split(",")
	var lo = parts[0].strip_edges().to_float()
	var hi = parts[1].strip_edges().to_float() if parts.size() > 1 else lo
	return randf_range(lo, max(lo, hi)) / 1000.0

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
		var is_ego = controller.noun == ego_noun
		if (is_ego and player_body == null) or (not is_ego and not scene_actor_nodes.has(controller.noun)):
			return false
		var target = position
		var heading = NAN
		if position_name != "":
			var entry = scene_positions.get(_normalize_position_label(position_name), {})
			if entry.is_empty():
				push_warning("GAS WALKTO %s: position %s not found" % [controller.noun, position_name])
				return false
			target = entry.pos
			if str(entry.get("heading", "")) != "":
				heading = _parse_heading(entry.get("heading", ""))
		if is_ego:
			_walk_ego(target, done, NAN, false, Callable(), false, false)
		else:
			_walk_actor(controller.noun, target, done, heading, true, true)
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
	player.look_at = func(target: String, components: String, seconds: float) -> void:
		_lookit(controller.noun, { "actor": target }, components, seconds, false)
	player.stop_look_at = func() -> void:
		_lookit_cancel(controller.noun)
	# GAS DLG: a localized YAK line (gengine DialogueGasNode).
	player.play_dialogue = func(yak: String, done: Callable) -> bool:
		var anim_player = _get_animator()
		var name = GK3DialogueManager.LOCALE_PREFIX + yak + ".YAK"
		if anim_player.load_animation(name) == null:
			name = yak + ".YAK"
			if anim_player.load_animation(name) == null:
				return false
		return anim_player.start(name, { "is_yak": true, "finish": done })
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
		if str(actor.get("model", "")).to_upper() != "JAM" and not actor.get("hidden", false):
			if str(actor.get("initanim", "")) == "":
				controller.start(GK3FidgetController.IDLE)
			else:
				# gengine GKActor::OnLateUpdate: the idle starts on the first update,
				# after the init anim has posed the actor.
				controller.call_deferred("start", GK3FidgetController.IDLE)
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

# gengine Walker (path done, not a GAS walk): the walker's idle fidget restarts.
# A scripted anim otherwise only stops a fidget; it stays stopped until a walk,
# a conversation end or a script restarts it (R25 106P: Mosely stands for the
# handshake, and his sitting idle must not bring him back to the couch after
# each choice). Runs once the walk's stop anim is over; if a script already
# started another anim on the actor (WalkToAnimation then the anim), gengine
# would have stopped the fidget again at once, so it stays off.
func _restart_idle_after_walk(noun: String, stop_anim: String) -> void:
	var controller = fidgets.get(noun.to_upper())
	if controller == null:
		return
	var model: GK3AnimatedModel = null
	for key in _fidgets_by_model:
		if _fidgets_by_model[key] == controller and animator != null:
			model = animator._models.get(key)
	var stop_acts = {}
	var stop = _get_animator().load_animation(stop_anim) if stop_anim != "" else null
	if stop != null:
		for node in stop.vertex_nodes:
			stop_acts[str(node.act).to_upper()] = true
	for _i in 30:   # the stop anim's last frame (an ANM finishes one frame early)
		if model == null or not is_instance_valid(self) or not model.is_playing() or model._from_autoscript:
			break
		if not stop_acts.has(str(model.playing_animation().name).to_upper()):
			return   # a scripted anim took over
		await get_tree().process_frame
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
	if model_name.to_upper().begins_with("DOR_"):
		return _make_facing_helper(model_name)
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
	if is_actor:
		_enable_actor_lighting(model)
		if _graphics_setting("modern_lighting"):
			_set_actor_lighting_mode(model, true)
		var ao := _graphics_setting("ambient_occlusion")
		for material in model.rig.materials:
			_set_actor_stencil(material, ao)
	elif actor_node != null and not actor_node.has_meta("fixed_lighting") and not _billboards.any(func(e: Array) -> bool: return e[0] == actor_node):
		model.set_meta("prop_lighting", true)   # see PROP_AMBIENT
		if not _graphics_setting("modern_lighting"):
			_enable_actor_lighting(model)
			model.rig.ambient = PROP_AMBIENT
	if is_actor and animator != null:
		# gengine Scene: DOR_<model> is loaded for each actor that has one.
		model.facing_helper = animator._model("DOR_" + model_name)
		model.facing_helper_reversed = model_name.to_upper() in ["MOS", "DEM"]
	model.scripted_anim_started = func() -> void: _on_scripted_anim(model_name)
	model.model_world = bsp_node.global_transform.affine_inverse() * mesh_instance.global_transform
	model.model_world.basis = model.model_world.basis.orthonormalized()
	model.apply_mesh = func(mesh: ArrayMesh) -> void:
		mesh_instance.mesh = mesh
	model.apply_transform = func(world: Transform3D) -> void:
		mesh_instance.global_transform = bsp_node.global_transform * world
	if is_ego or is_actor:
		_bind_actor_callbacks(model, model_name, mesh_instance, actor_node, is_ego)
	elif actor_node != null:
		model.pose_changed = _box_pose_updater(model_name, mesh_instance)
	print("Animated model ready: %s (%s%s)" % [model_name, model.kind, ", CHARACTERS.TXT axes" if not model.config.is_empty() else ""])
	return model

# Binds an actor's animated model to the player body (the ego) or to its world
# actor node. Also used when SetEgo swaps the two (_switch_ego_actor).
func _bind_actor_callbacks(model: GK3AnimatedModel, model_name: String, mesh_instance: MeshInstance3D, actor_node: Node3D, is_ego: bool) -> void:
	if is_ego:
		model.actor_state = func() -> Dictionary:
			return { "pos": _player_world_feet(), "heading": rad_to_deg(-player_body.rotation.y) }
		model.move_actor = func(pos: Vector3, heading: float) -> void:
			# Exactly where the feet are, not floor-snapped: an anim may end with
			# the ego standing on something (CS2 GraCs2StndOnChr: the chair seat).
			player_body.position = _transform_entity_to_preview_space(pos, false) + Vector3(0.0, player_body.ground_offset, 0.0)
			_set_player_heading(heading)
			_ego_height_from_anim = true
		model.pose_changed = Callable()
		return
	model.actor_state = func() -> Dictionary:
		return { "pos": actor_node.position, "heading": rad_to_deg(actor_node.rotation.y) }
	model.move_actor = func(pos: Vector3, heading: float) -> void:
		actor_node.position = pos
		actor_node.rotation = Vector3(0.0, deg_to_rad(heading), 0.0)
	model.pose_changed = _box_pose_updater(model_name, mesh_instance)

func _box_pose_updater(model_name: String, mesh_instance: MeshInstance3D) -> Callable:
	if scene_objects == null:
		return Callable()
	return func() -> void:
		if scene_objects != null:
			scene_objects.set_box_geometry(model_name, _world_aabb(mesh_instance), _world_faces(mesh_instance))

# An actor's facing helper DOR_<model>: an invisible model the walk anims
# animate next to the body (gengine Scene creates it as a hidden GKProp).
func _make_facing_helper(model_name: String) -> GK3AnimatedModel:
	# Ask for the .MOD explicitly: the bare name would also match DOR_<model>.ACT files.
	var resolved = model_name.to_upper().get_basename() + ".MOD"
	if asset_loader.find_asset(current_result_data, resolved).is_empty():
		return null
	var decoded = asset_loader.decode_gk3_model(asset_loader.read_asset(current_result_data, resolved))
	if not decoded.get("ok", false):
		return null
	var helper = GK3AnimatedModel.new()
	helper.rig = GK3ModelRig.from_model(decoded, resolved)
	helper.kind = GK3AnimatedModel.KIND_PROP
	return helper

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
		if _ego_skip_walk_start:
			# Warped on screen (SkipToView): no start anim (gengine skips it).
			_ego_skip_walk_start = false
			start_anim = ""
			goal_preview = null
		if goal_preview != null:
			var bsp_node = get_node_or_null("BSPPreview") as Node3D
			var goal_world = bsp_node.transform.affine_inverse() * (goal_preview as Vector3) if bsp_node != null else (goal_preview as Vector3)
			start_anim = _walk_start_anim(anims, _player_world_feet(), rad_to_deg(-player_body.rotation.y), goal_world)
		_ego_walking_anim = true
		_begin_walk_anims(anims, start_anim, func() -> bool: return _ego_walking_anim)
	elif not moving and _ego_walking_anim:
		_ego_walking_anim = false
		# The walk ended a frame ago (in the player's physics step) and its done
		# callback may already have started a scripted anim (CS2 Chair$:
		# WalkToAnimation, then StartAnimation GraCs2StndOnChr). The stop anim
		# must not replace it: walker anims never override a scripted anim
		# (NPC walks start theirs before the callback). gengine's Walker plays no
		# walk-end anim at all ("never seem to actually be used" in the original).
		var model = animator._model(ego_model_name)
		if model != null and model.is_playing() and not model._from_autoscript 				and not _walk_anim_acts(anims).has(str(model.playing_animation().name).to_upper()):
			for key in ["start", "turn_left", "turn_right", "walk"]:
				if anims[key] != "":
					animator.stop(anims[key])
			return
		_end_walk_anims(anims, func() -> void: _restart_idle_after_walk(ego_noun, str(anims.get("stop", ""))))

# The ACT names a walker's anims (start, turns, loop, stop) play.
func _walk_anim_acts(anims: Dictionary) -> Dictionary:
	var acts := {}
	for key in ["start", "turn_left", "turn_right", "walk", "stop"]:
		var anim = animator.load_animation(str(anims.get(key, ""))) if str(anims.get(key, "")) != "" else null
		if anim != null:
			for node in anim.vertex_nodes:
				acts[str(node.act).to_upper()] = true
	return acts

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

# Sheep CutToCameraAngle / ForceCutToCameraAngle / GlideToCameraAngle (gengine
# Scene::SetCameraPosition / GlideToCameraPosition). CutToCameraAngle only cuts
# with cinematics on or in forced cinematic mode (gengine SheepAPI_Camera
# CutToCameraAngle); ForceCutToCameraAngle always does.
func _on_sheep_camera_angle(kind: String, camera_name: String, done: Callable) -> void:
	if kind == "cut" and not cinematics_enabled() and not forced_camera_cuts:
		_call_if_valid(done)
		return
	_on_animation_camera(camera_name, kind == "glide", done)

# gengine SetCameraPositionForConversation: a conversation's initial/final
# dialogue camera when it starts/ends.
func _conversation_camera(conversation: String, initial: bool) -> void:
	# Only with cinematics on (gengine DialogueManager SetConversation / EndConversation).
	if not cinematics_enabled():
		return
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
	_set_ambient_lights(result_data, lights)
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

# Actor ambient uses every BSP light (gengine BSP::CalculateAmbientLightColor),
# not just the ones turned into Godot lights; colors come from the lightmaps
# named by current_lightmap_asset_name.
func _set_ambient_lights(result_data: Dictionary, lights: Array) -> void:
	var mul_textures = _get_cached_mul_textures(result_data)
	_ambient_lights.clear()
	for light_data in lights:
		_ambient_lights.append({ "pos": light_data["position"], "radius": float(light_data["radius"]), "color": _surface_light_color(mul_textures, int(light_data.get("surface", 0))) })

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
	skybox_mask = GK3SkyboxMask.new()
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
	var scene_info = asset_loader.decode_gk3_scene_asset(scene_data, resolved_scene_asset)
	var skybox_names = scene_info.get("skybox", {})
	if skybox_names.is_empty():
		report.text += "\nSkybox: no faces defined in %s" % resolved_scene_asset
		return
	var loaded_faces = _create_camera_skybox(result_data, skybox_names, float(scene_info.get("skybox_azimuth", 0.0)))
	print("Skybox loaded: %d/%d faces" % [loaded_faces, skybox_names.size()])
	report.text += "\nSkybox: %d/%d faces loaded" % [loaded_faces, skybox_names.size()]

# The scene skybox as the environment's sky (shaders/gk3_skybox.gdshader, after
# gengine Skybox): sampled by view direction, so it stays put in the world while
# the camera turns. Missing faces reuse another face (gengine CreateMeshAndCubemap).
func _create_camera_skybox(result_data: Dictionary, skybox_names: Dictionary, azimuth_degrees := 0.0) -> int:
	var world_environment = _get_scene_environment()
	if world_environment == null or world_environment.environment == null:
		return 0
	# SCN key -> cubemap face (SceneAsset::FixGK3SkyboxTextures swaps front/back).
	var face_keys = { "right": "pos_x", "left": "neg_x", "up": "pos_y", "down": "neg_y", "back": "pos_z", "front": "neg_z" }
	var textures = {}
	for key in face_keys:
		var face_texture_name = str(skybox_names.get(key, "")).strip_edges()
		if face_texture_name == "":
			continue
		var image = _load_gk3_texture_image(result_data, face_texture_name)
		if image == null:
			continue
		if key == "up" or key == "down":
			image = _rotate_image_counterclockwise(image)
		textures[face_keys[key]] = ImageTexture.create_from_image(image)
		# gengine Skybox: an optional "<face>_MASK" palettized bitmap for hit tests.
		var mask_name = _resolve_texture_asset_name(result_data, face_texture_name + "_MASK")
		if mask_name != "":
			var mask = GK3SkyboxMask.decode_bmp8_indices(asset_loader.read_asset(result_data, mask_name))
			if not mask.is_empty():
				skybox_mask.faces[face_keys[key]] = GK3SkyboxMask.rotate_counterclockwise(mask) if key == "up" or key == "down" else mask
	if textures.is_empty():
		return 0
	var fallback: Texture2D = textures.values()[0]
	var material = ShaderMaterial.new()
	material.shader = SKYBOX_SHADER
	for key in face_keys:
		material.set_shader_parameter(face_keys[key], textures.get(face_keys[key], fallback))
	material.set_shader_parameter("azimuth", deg_to_rad(azimuth_degrees))
	material.set_shader_parameter("flip_x", -1.0 if FLIP_SCENE_GEOMETRY_X else 1.0)
	skybox_mask.azimuth = deg_to_rad(azimuth_degrees)
	skybox_mask.flip_x = -1.0 if FLIP_SCENE_GEOMETRY_X else 1.0
	var sky = Sky.new()
	sky.sky_material = material
	var environment = world_environment.environment
	environment.sky = sky
	environment.background_mode = Environment.BG_SKY
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	return textures.size()

func _resolve_texture_asset_name(result_data: Dictionary, texture_name: String) -> String:
	var candidate = texture_name.strip_edges().trim_prefix("\"").trim_suffix("\"")
	if candidate == "":
		return ""
	if not asset_loader.find_asset(result_data, candidate).is_empty():
		return candidate
	if not asset_loader.has_asset_extension(candidate):   # gengine: "PREP.HTOP" -> PREP.HTOP.BMP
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

# Scene soundtracks: the general and the timeblock SIF's [AMBIENT] entries
# (sections can carry conditions) start with the scene (gengine Scene::Init;
# the previous scene's stop in _unload_scene_soundtracks).
func _show_scene_audio(result_data: Dictionary, report: Label, location_key: String = "") -> void:
	_unload_scene_soundtracks()
	var resolved_location = location_key.strip_edges().to_upper()
	if resolved_location == "":
		resolved_location = start_location.strip_edges().to_upper()
	var soundtrack_names = []
	for sif_name in [resolved_location + ".SIF", resolved_location + start_timeblock + ".SIF"]:
		if asset_loader.find_asset(result_data, sif_name).is_empty():
			continue
		var sif = asset_loader.decode_gk3_sif(asset_loader.read_asset(result_data, sif_name))
		for soundtrack_name in sif.get("ambient", []):
			if not soundtrack_names.has(soundtrack_name):
				soundtrack_names.append(soundtrack_name)
	print("Scene soundtracks: %s" % [soundtrack_names])
	for soundtrack_name in soundtrack_names:
		_scene_soundtracks.append(str(soundtrack_name))
		_play_soundtrack(str(soundtrack_name))
	if report != null and not soundtrack_names.is_empty():
		report.text += "\nSoundtracks: %s" % ", ".join(PackedStringArray(soundtrack_names))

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
	scene_logic.api.ego_actor_requested.connect(_switch_ego_actor)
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
	scene_logic.api.scene_request.connect(_on_scene_request)
	scene_logic.api.scene_function_requested.connect(_on_scene_function)
	scene_logic.api.scene_query = _scene_query
	_setup_inventory(result_data)
	_setup_ui_fonts(result_data)

func _setup_inventory(result_data: Dictionary) -> void:
	var inventory = _inventory_node()
	if inventory == null:
		return
	if inventory.has_method("load_sprite_table") and not asset_loader.find_asset(result_data, "INVENTORYSPRITES.TXT").is_empty():
		inventory.load_sprite_table(asset_loader.read_asset(result_data, "INVENTORYSPRITES.TXT").get_string_from_ascii())
	# gengine InventoryManager::Init gives the starting items; a loaded save replaces them.
	if inventory.has_method("give_starting_items") and inventory.is_empty():
		inventory.give_starting_items()
	for sig in ["item_added", "item_removed", "active_item_changed"]:
		inventory.connect(sig, func(_actor: String, _item: String) -> void: _on_inventory_contents_changed())
	scene_logic.api.sidney_file_exists = func(file: String) -> bool: return _sidney_file_system().has_file_named(file)
	scene_logic.api.inventory_requested.connect(func(show: bool) -> void:
		if show:
			show_inventory()
		else:
			hide_inventory())
	scene_logic.api.inventory_inspect_requested.connect(func(item: String) -> void:
		if item == "":
			inventory_uninspect()
		else:
			inventory_inspect(item))
	scene_logic.api.lsr_page_turn_requested.connect(func(direction: int) -> void:
		if is_inventory_inspect_showing():
			_get_inventory_inspect_screen().turn_lsr_page(direction))
	_on_inventory_contents_changed()

# The scene is active: no action, bar or other screen in the way.
func _can_open_inventory() -> bool:
	if scene_logic == null or not scene_logic.is_ready() or changing_timeblock or _ui_screen_showing():
		return false
	return not scene_logic.actions.is_action_playing()

# Sheep SetLocation("HAL") / SetTime("102P"): change scene once the calling
# script yields control (deferred), then release its wait.
func _on_sheep_location_change(location: String, done: Callable) -> void:
	call_deferred("_change_location", location.to_upper(), done)

func _on_sheep_timeblock_change(timeblock: String, done: Callable) -> void:
	# Seen at once, so a location change waiting on CheckTimeblockComplete knows.
	_timeblock_change_pending = true
	# Deferred: the calling script yields first (gengine waits on the whole
	# end-of-timeblock flow).
	call_deferred("_run_timeblock_change", timeblock.to_upper(), done)

# gengine LocationManager::ChangeLocationInternal: set the location, run the
# timeblock completion check (GK3TimeblockRules). If that
# started a timeblock change, the timeblock flow loads the location; otherwise
# load it (unless already there). Following on the driving map skips the check
# (gengine HACK: no premature 102P completion).
func _change_location(location: String, done := Callable()) -> void:
	var progress = scene_logic.progress
	var same = str(progress.get_location()).nocasecmp_to(location) == 0 and location != "MAP"
	progress.set_location(location)
	if is_driving_following():
		_change_scene(location, start_timeblock, done)
		return
	_timeblock_change_pending = false
	_run_timeblock_check(func() -> void:
		if _timeblock_change_pending or changing_timeblock or progress.is_changing_timeblock():
			if done.is_valid():
				done.call()
			return
		if same:
			_release_held_movie()   # no scene load would close it
			if done.is_valid():
				done.call()
			return
		_change_scene(location, start_timeblock, done))

func _run_timeblock_check(finish: Callable) -> void:
	if _timeblock_rules == null:
		_timeblock_rules = GK3TimeblockRules.new()
		_timeblock_rules.progress = scene_logic.progress
		_timeblock_rules.has_item = func(item: String) -> bool:
			return scene_logic.inventory != null and scene_logic.inventory.has_item_for(_ego_name(), item)
	var result = _timeblock_rules.check()
	if not result.is_empty():
		# Like Sheep SetLocationTime / SetTime: the timeblock flow loads the location.
		print("Timeblock complete: %s -> %s" % [scene_logic.progress.get_timeblock(), result.timeblock])
		if str(result.location) != "":
			scene_logic.progress.set_location(str(result.location))
		_timeblock_change_pending = true
		call_deferred("_run_timeblock_change", str(result.timeblock), Callable())
	finish.call()

func _change_scene(location: String, timeblock: String, done: Callable) -> void:
	if location == "MAP":
		# The driving map is a UI location (gengine DrivingScreen::Show); also when a
		# timeblock change happened on the way to it (TimeblockScreen::Hide).
		start_timeblock = timeblock
		_open_driving_screen(_driving_follow)
		_driving_follow = 0
		if done.is_valid():
			done.call()
		return
	if is_driving_screen_showing():
		_get_driving_screen().close()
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
	# The new scene is built: a held movie frame (PlayFullScreenMovieX(name, 0)
	# followed by SetLocation) has covered the change and can go.
	_release_held_movie()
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
	# gengine Scene::Init runs SceneFunctions "Init" before SCENE:ENTER.
	_on_scene_function("Init", Callable(), location_key)
	# GK3.exe: the SIF custom= class sets itself up when the scene loads.
	_create_custom_scene()
	if not _pending_restore.is_empty():
		# Loading a save: no location count / SCENE:ENTER (gengine LoadScene(..., false)).
		_apply_pending_restore()
		return
	var enter = scene_logic.enter_scene(location_key)
	var enter_text = GK3ActionManager.describe(enter) if not enter.is_empty() else "none"
	print("Scene actions: %d NVC sets (%s); SCENE:ENTER -> %s" % [loaded_sets.size(), ", ".join(loaded_sets), enter_text])
	report.text += "
Scene actions: %d NVC sets; enter: %s" % [loaded_sets.size(), enter_text]
