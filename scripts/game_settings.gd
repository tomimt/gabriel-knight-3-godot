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

signal changed            # font style / text scale
signal controls_changed   # mouse look / camera move speed

const PATH := "user://settings.cfg"
const FONT_ORIGINAL := "original"
const FONT_MODERN := "modern"
const TEXT_SCALES := [0.0, 1.0, 1.5, 2.0, 3.0, 4.0]
const SPEED_MIN := 0.1
const SPEED_MAX := 5.0

var font_style := FONT_ORIGINAL
var text_scale := 0.0
var mouse_look_speed := 1.0
var camera_move_speed := 1.0
var debug_free_camera := false
var path := PATH   # tests point this elsewhere


func _ready() -> void:
	load_settings()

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

func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.load(path)
	cfg.set_value("text", "font_style", font_style)
	cfg.set_value("text", "text_scale", text_scale)
	cfg.set_value("controls", "mouse_look_speed", mouse_look_speed)
	cfg.set_value("controls", "camera_move_speed", camera_move_speed)
	cfg.set_value("debug", "free_camera", debug_free_camera)
	cfg.save(path)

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

func is_original_font() -> bool:
	return font_style == FONT_ORIGINAL

# The scale to draw text at for a window of `view_height` pixels.
func effective_scale(view_height: float) -> float:
	var s := text_scale if text_scale > 0.0 else maxf(1.0, view_height / 480.0)
	return maxf(1.0, floorf(s)) if is_original_font() else s
