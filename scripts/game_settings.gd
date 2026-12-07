extends Node

# GameSettings — player options kept in user://settings.cfg (autoload
# "GameSettings"). Not game state: they aren't part of save games.
#
#   font_style  "original" (GK3's bitmap fonts) or "modern" (a scalable vector font)
#   text_scale  0 = auto (follows the window height, 480 px = 1x), or a fixed
#               factor relative to the original 640x480 size (1, 1.5, 2, 3, 4).
#               Original fonts scale by whole multiples only, to stay crisp.
#   mouse_look_speed   multiplier for mouse-look turning (M / middle click)
#   camera_move_speed  multiplier for WASD/Space/Ctrl camera movement
#   debug_free_camera  debug: camera movement ignores the scene's camera bounds
#   modern_lighting  experimental: characters lit by Godot's real-time lights
#                    (per pixel) instead of the original baked ambient + key light
#   modern_shadows   experimental: characters cast real-time shadows on the room
#   prop_shadows     experimental, with modern_shadows: scene models (furniture,
#                    trees, ...) cast those shadows too
#   shadow_resolution  real-time shadow map size (directional shadow atlas):
#                      2048 / 4096 / 8192
#   ambient_occlusion  experimental: screen-space ambient occlusion (contact
#                      darkening in corners and under characters/props)
#   modern_water     experimental: water textures (fountains, streams) drawn with
#                    an animated water shader (ripples, reflections, highlights)
#   generated_normal_maps  experimental: normal maps derived from the model
#                    textures (bumpy props, and actors under modern lighting)
#   window_mode  "windowed" (maximized, native pixels) or "fullscreen" (borderless at
#                the desktop resolution); F11 / Alt+Enter toggles
#   ui_scale     0 = auto, or a fixed factor for all 2D UI (verb icons, HUD,
#                screens, menus) over the native-resolution 3D view. Auto follows
#                gengine UI::GetScaleFactor: floor(window height / 480), so the
#                640x480-authored art keeps its proportions and stays pixel-exact.
#   aspect_ratio 0 = the display's own, or a fixed width/height (4:3 = the
#                original 640x480 game, 16:10, 16:9, 21:9). A fixed ratio shows
#                the game in the largest rect of that shape, with black bars (no
#                stretching).
#   volumes / mutes  per kind ("master", "sfx", "dialogue", "music"), 0..1, set
#                by the option bar's sound section (gengine AudioManager; the
#                SFX setting covers ambient sounds too). Applied to the audio
#                buses SFX / Dialogue / Music (created here) and Master.
#   cinematics   cinematic cameras (option bar cine/cineoff; gengine
#                GameCamera::AreCinematicsEnabled, default on)
#   camera_glide camera glides (inspect / GlideToCameraAngle) animate, or cut
#                when off (gengine GameCamera::IsCameraGlideEnabled, default on)
#   captions     dialogue captions (gengine CaptionsOverlay::CaptionsEnabled;
#                on by default here, as this port always showed them)
#   extended_hints  port addition, off by default: the option bar's hint button
#                works everywhere, not only on the driving map, and opens tiered
#                hints for what is left this timeblock (GK3HintBook, config/hints.cfg)
#   esc_skip     what Esc skips in the scene: "action" (original, default) fast-
#                forwards the whole current action (gengine GameCamera ESC ->
#                Scene::SkipCurrentAction); "line" (port addition) ends only the
#                dialogue line being spoken. With no action, both skip walks.

signal changed            # font style / text scale
signal controls_changed   # mouse look / camera move speed
signal display_changed    # window mode / UI scale
signal graphics_changed   # modern lighting / shadows / water / AO / normal maps / shadow resolution
signal audio_changed      # volumes / mutes
signal gameplay_changed   # cinematics / camera glide / captions

const PATH := "user://settings.cfg"
const FONT_ORIGINAL := "original"
const FONT_MODERN := "modern"
const ESC_SKIP_ACTION := "action"
const ESC_SKIP_LINE := "line"
const TEXT_SCALES := [0.0, 1.0, 1.5, 2.0, 3.0, 4.0]
const SPEED_MIN := 0.1
const SPEED_MAX := 5.0
const WINDOWED := "windowed"
const FULLSCREEN := "fullscreen"
const UI_SCALES := [0.0, 1.0, 1.5, 2.0, 3.0, 4.0]
const SHADOW_RESOLUTIONS := [2048, 4096, 8192]
const ASPECT_RATIOS := [0.0, 4.0 / 3.0, 16.0 / 10.0, 16.0 / 9.0, 21.0 / 9.0]
const AUDIO_KINDS := ["master", "sfx", "dialogue", "music"]
# Audio bus per kind (Master is Godot's own bus 0).
const AUDIO_BUSES := { "master": "Master", "sfx": "SFX", "dialogue": "Dialogue", "music": "Music" }

var font_style := FONT_ORIGINAL
var text_scale := 0.0
var mouse_look_speed := 1.0
var camera_move_speed := 1.0
var debug_free_camera := false
var window_mode := WINDOWED
var modern_lighting := false
var modern_shadows := false
var prop_shadows := false
var modern_water := false
var shadow_resolution := 8192
var ambient_occlusion := false
var generated_normal_maps := false
var ui_scale := 0.0
var aspect_ratio := 0.0
var volumes := { "master": 1.0, "sfx": 1.0, "dialogue": 1.0, "music": 1.0 }
var mutes := { "master": false, "sfx": false, "dialogue": false, "music": false }
var cinematics := true
var camera_glide := true
var captions := true
var extended_hints := false
var esc_skip := ESC_SKIP_ACTION
var path := PATH   # tests point this elsewhere


func _ready() -> void:
	load_settings()
	apply_audio()
	var root_window := get_tree().root
	# The 3D view renders at the window's native resolution; all 2D (CanvasItems:
	# verb bar, HUD, screens, menus) is scaled by the UI scale (canvas_items
	# stretch with base size = window size and factor = UI scale).
	root_window.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	root_window.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_IGNORE
	root_window.size_changed.connect(sync_content_scale)
	display_changed.connect(sync_content_scale)
	sync_content_scale()
	apply_window_mode.call_deferred()

func sync_content_scale() -> void:
	if not is_inside_tree():
		return
	var root_window := get_tree().root
	var size := root_window.size
	if size.x <= 0 or size.y <= 0:
		return
	var view := view_size_for(size, aspect_ratio)
	# KEEP with the content size = the fitted rect: Godot draws the view there at
	# 1:1 and fills the rest with black bars; IGNORE fills the window.
	root_window.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_IGNORE if view == size else Window.CONTENT_SCALE_ASPECT_KEEP
	root_window.content_scale_size = view
	root_window.content_scale_factor = effective_ui_scale(view.y)

# The game view for a `window` of pixels: the window itself (aspect 0), or the
# largest rect of `aspect` (width / height) that fits in it.
static func view_size_for(window: Vector2i, aspect: float) -> Vector2i:
	if aspect <= 0.0 or window.x <= 0 or window.y <= 0:
		return window
	var w := int(round(window.y * aspect))
	if w <= window.x:
		return Vector2i(w, window.y)
	return Vector2i(window.x, mini(window.y, int(round(window.x / aspect))))

# F11 / Alt+Enter toggle fullscreen anywhere.
func _input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if key.physical_keycode == KEY_F11 or (key.physical_keycode == KEY_ENTER and key.alt_pressed):
		set_window_mode(WINDOWED if window_mode == FULLSCREEN else FULLSCREEN)
		get_viewport().set_input_as_handled()

func load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return
	var style := str(cfg.get_value("text", "font_style", FONT_ORIGINAL))
	font_style = style if style in [FONT_ORIGINAL, FONT_MODERN] else FONT_ORIGINAL
	text_scale = maxf(0.0, float(cfg.get_value("text", "text_scale", 0.0)))
	mouse_look_speed = clampf(float(cfg.get_value("controls", "mouse_look_speed", 1.0)), SPEED_MIN, SPEED_MAX)
	camera_move_speed = clampf(float(cfg.get_value("controls", "camera_move_speed", 1.0)), SPEED_MIN, SPEED_MAX)
	debug_free_camera = bool(cfg.get_value("debug", "free_camera", false))
	var mode := str(cfg.get_value("display", "window_mode", WINDOWED))
	window_mode = mode if mode in [WINDOWED, FULLSCREEN] else WINDOWED
	ui_scale = maxf(0.0, float(cfg.get_value("display", "ui_scale", 0.0)))
	aspect_ratio = _known_aspect(float(cfg.get_value("display", "aspect_ratio", 0.0)))
	modern_lighting = bool(cfg.get_value("graphics", "modern_lighting", false))
	modern_shadows = bool(cfg.get_value("graphics", "modern_shadows", false))
	prop_shadows = bool(cfg.get_value("graphics", "prop_shadows", false))
	modern_water = bool(cfg.get_value("graphics", "modern_water", false))
	var res := int(cfg.get_value("graphics", "shadow_resolution", 8192))
	shadow_resolution = res if res in SHADOW_RESOLUTIONS else 8192
	ambient_occlusion = bool(cfg.get_value("graphics", "ambient_occlusion", false))
	generated_normal_maps = bool(cfg.get_value("graphics", "generated_normal_maps", false))
	for kind: String in AUDIO_KINDS:
		volumes[kind] = clampf(float(cfg.get_value("audio", kind + "_volume", 1.0)), 0.0, 1.0)
		mutes[kind] = bool(cfg.get_value("audio", kind + "_muted", false))
	cinematics = bool(cfg.get_value("game", "cinematics", true))
	camera_glide = bool(cfg.get_value("game", "camera_glide", true))
	captions = bool(cfg.get_value("game", "captions", true))
	extended_hints = bool(cfg.get_value("game", "extended_hints", false))
	var skip := str(cfg.get_value("game", "esc_skip", ESC_SKIP_ACTION))
	esc_skip = skip if skip in [ESC_SKIP_ACTION, ESC_SKIP_LINE] else ESC_SKIP_ACTION

func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.load(path)
	cfg.set_value("text", "font_style", font_style)
	cfg.set_value("text", "text_scale", text_scale)
	cfg.set_value("controls", "mouse_look_speed", mouse_look_speed)
	cfg.set_value("controls", "camera_move_speed", camera_move_speed)
	cfg.set_value("debug", "free_camera", debug_free_camera)
	cfg.set_value("display", "window_mode", window_mode)
	cfg.set_value("display", "ui_scale", ui_scale)
	cfg.set_value("display", "aspect_ratio", aspect_ratio)
	cfg.set_value("graphics", "modern_lighting", modern_lighting)
	cfg.set_value("graphics", "modern_shadows", modern_shadows)
	cfg.set_value("graphics", "prop_shadows", prop_shadows)
	cfg.set_value("graphics", "modern_water", modern_water)
	cfg.set_value("graphics", "shadow_resolution", shadow_resolution)
	cfg.set_value("graphics", "ambient_occlusion", ambient_occlusion)
	cfg.set_value("graphics", "generated_normal_maps", generated_normal_maps)
	for kind: String in AUDIO_KINDS:
		cfg.set_value("audio", kind + "_volume", volumes[kind])
		cfg.set_value("audio", kind + "_muted", mutes[kind])
	cfg.set_value("game", "cinematics", cinematics)
	cfg.set_value("game", "camera_glide", camera_glide)
	cfg.set_value("game", "captions", captions)
	cfg.set_value("game", "extended_hints", extended_hints)
	cfg.set_value("game", "esc_skip", esc_skip)
	cfg.save(path)

# ---- Audio (option bar sound section) ----

func get_volume(kind: String) -> float:
	return float(volumes.get(kind.to_lower(), 1.0))

func is_muted(kind: String) -> bool:
	return bool(mutes.get(kind.to_lower(), false))

func set_volume(kind: String, value: float) -> void:
	var key := kind.to_lower()
	if not key in AUDIO_KINDS:
		return
	volumes[key] = clampf(value, 0.0, 1.0)
	save_settings()
	apply_audio()
	audio_changed.emit()

func set_muted(kind: String, muted: bool) -> void:
	var key := kind.to_lower()
	if not key in AUDIO_KINDS:
		return
	mutes[key] = muted
	save_settings()
	apply_audio()
	audio_changed.emit()

# The bus a sound of `kind` plays on ("sfx", "dialogue", "music").
static func bus_for(kind: String) -> StringName:
	return StringName(AUDIO_BUSES.get(kind.to_lower(), "SFX"))

# Creates the SFX / Dialogue / Music buses (sending to Master) if missing and
# applies the volumes and mutes.
static func ensure_buses() -> void:
	for kind: String in AUDIO_KINDS:
		var bus_name: String = AUDIO_BUSES[kind]
		if AudioServer.get_bus_index(bus_name) < 0:
			AudioServer.add_bus()
			var index := AudioServer.bus_count - 1
			AudioServer.set_bus_name(index, bus_name)
			AudioServer.set_bus_send(index, &"Master")

func apply_audio() -> void:
	ensure_buses()
	for kind: String in AUDIO_KINDS:
		var index := AudioServer.get_bus_index(AUDIO_BUSES[kind])
		var volume := get_volume(kind)
		AudioServer.set_bus_volume_db(index, linear_to_db(volume) if volume > 0.0 else -80.0)
		AudioServer.set_bus_mute(index, is_muted(kind) or volume <= 0.0)

# ---- Gameplay (option bar cinematics / game section) ----

func set_cinematics(enabled: bool) -> void:
	if enabled == cinematics:
		return
	cinematics = enabled
	save_settings()
	gameplay_changed.emit()

func set_camera_glide(enabled: bool) -> void:
	if enabled == camera_glide:
		return
	camera_glide = enabled
	save_settings()
	gameplay_changed.emit()

func set_extended_hints(enabled: bool) -> void:
	if enabled == extended_hints:
		return
	extended_hints = enabled
	save_settings()
	gameplay_changed.emit()

func set_esc_skip(mode: String) -> void:
	if mode == esc_skip or not mode in [ESC_SKIP_ACTION, ESC_SKIP_LINE]:
		return
	esc_skip = mode
	save_settings()
	gameplay_changed.emit()

func set_captions(enabled: bool) -> void:
	if enabled == captions:
		return
	captions = enabled
	save_settings()
	gameplay_changed.emit()

func set_font_style(style: String) -> void:
	if style == font_style or not style in [FONT_ORIGINAL, FONT_MODERN]:
		return
	font_style = style
	save_settings()
	changed.emit()

func set_text_scale(value: float) -> void:
	value = maxf(0.0, value)
	if is_equal_approx(value, text_scale):
		return
	text_scale = value
	save_settings()
	changed.emit()

func set_mouse_look_speed(value: float) -> void:
	value = clampf(value, SPEED_MIN, SPEED_MAX)
	if is_equal_approx(value, mouse_look_speed):
		return
	mouse_look_speed = value
	save_settings()
	controls_changed.emit()

func set_camera_move_speed(value: float) -> void:
	value = clampf(value, SPEED_MIN, SPEED_MAX)
	if is_equal_approx(value, camera_move_speed):
		return
	camera_move_speed = value
	save_settings()
	controls_changed.emit()

func set_debug_free_camera(enabled: bool) -> void:
	if enabled == debug_free_camera:
		return
	debug_free_camera = enabled
	save_settings()
	controls_changed.emit()

func set_modern_lighting(enabled: bool) -> void:
	if enabled == modern_lighting:
		return
	modern_lighting = enabled
	save_settings()
	graphics_changed.emit()

func set_modern_shadows(enabled: bool) -> void:
	if enabled == modern_shadows:
		return
	modern_shadows = enabled
	save_settings()
	graphics_changed.emit()

func set_prop_shadows(enabled: bool) -> void:
	if enabled == prop_shadows:
		return
	prop_shadows = enabled
	save_settings()
	graphics_changed.emit()

func set_modern_water(enabled: bool) -> void:
	if enabled == modern_water:
		return
	modern_water = enabled
	save_settings()
	graphics_changed.emit()

func set_shadow_resolution(size: int) -> void:
	if size == shadow_resolution or not size in SHADOW_RESOLUTIONS:
		return
	shadow_resolution = size
	save_settings()
	graphics_changed.emit()

func set_ambient_occlusion(enabled: bool) -> void:
	if enabled == ambient_occlusion:
		return
	ambient_occlusion = enabled
	save_settings()
	graphics_changed.emit()

func set_generated_normal_maps(enabled: bool) -> void:
	if enabled == generated_normal_maps:
		return
	generated_normal_maps = enabled
	save_settings()
	graphics_changed.emit()

func set_window_mode(mode: String) -> void:
	if mode == window_mode or not mode in [WINDOWED, FULLSCREEN]:
		return
	window_mode = mode
	save_settings()
	apply_window_mode()
	display_changed.emit()

func set_ui_scale(value: float) -> void:
	value = maxf(0.0, value)
	if is_equal_approx(value, ui_scale):
		return
	ui_scale = value
	save_settings()
	display_changed.emit()

func set_aspect_ratio(value: float) -> void:
	value = _known_aspect(value)
	if is_equal_approx(value, aspect_ratio):
		return
	aspect_ratio = value
	save_settings()
	display_changed.emit()

# One of ASPECT_RATIOS (0 = the display's own) for a stored/requested value.
static func _known_aspect(value: float) -> float:
	for known in ASPECT_RATIOS:
		if absf(float(known) - value) < 0.001:
			return float(known)
	return 0.0

# The 2D UI scale for a window `window_height` pixels tall.
func effective_ui_scale(window_height: float) -> float:
	if ui_scale > 0.0:
		return ui_scale
	return maxf(1.0, floorf(window_height / 480.0))

# Native pixels either way: a maximized window, or borderless fullscreen at the
# desktop resolution (no exclusive mode switch).
func apply_window_mode() -> void:
	if DisplayServer.get_name() == "headless":
		return
	if window_mode == FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	else:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MAXIMIZED)

func is_original_font() -> bool:
	return font_style == FONT_ORIGINAL

# The scale to draw text at for a window of `view_height` pixels.
func effective_scale(view_height: float) -> float:
	var s := text_scale if text_scale > 0.0 else maxf(1.0, view_height / 480.0)
	return maxf(1.0, floorf(s)) if is_original_font() else s
