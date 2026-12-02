extends Control
class_name GK3BinocsOverlay

# GK3BinocsOverlay — the binocular view (gengine BinocsOverlay).
# BINOCMASK is a 640x480 frame with a see-through middle, centered, with black
# outside it. At the bottom are four arrow buttons (BINOCBTNAREA) that turn the
# view while held. Exit and "zoom 50x" (in/out) sit on either side of them.
#
# The interpreter owns the camera. It reads get_arrow_direction() every frame,
# enables zoom-in through set_can_zoom_in(), and reacts to the zoom_in /
# zoom_out / exit signals.
#
# BINOCS.TXT (parse_use_cases) lists, per location+timeblock (e.g. CD1102P),
# the locations you can zoom to. Each has its scene asset, camera position and
# angle, floor model, and BINOCS.SHP enter/exit functions, plus the anim that
# puts the binoculars away.
#
# Which view angles allow zooming to which location: gengine couldn't map
# BINOCS.TXT's ZOOMRECT to view angles, so it uses recorded angle ranges
# (BinocsOverlay.h mZoomAngles), copied here as ZOOM_ANGLES.

signal zoom_in_pressed
signal zoom_out_pressed
signal exit_pressed

const LAYOUT_SIZE := Vector2(640, 480)

# location -> zoom location code -> [min (yaw, pitch), max] in degrees, yaw 0-360.
const ZOOM_ANGLES := {
	"CD1": {
		"PL3": [Vector2(73, 0), Vector2(80, 5)],      # Red Rock
		"LHM": [Vector2(108, 11), Vector2(121, 14)],  # L'Homme Mort
		"CSD": [Vector2(108, 2), Vector2(120, 11)],   # Coume Sourde
		"MA3": [Vector2(174, 1), Vector2(190, 7)],    # Tour Magdala
	},
	"MA3": {
		"CD1": [Vector2(0, -5), Vector2(20, 0)],      # Chateau de Blanchefort
	},
}
# Zoomed out, the pitch stays within these (radians, gengine OnUpdate).
const PITCH_MIN := -0.16259
const PITCH_MAX := 0.239742
# Zoomed in, the view turns at most this far from the start angle (gengine's guess).
const ZOOMED_IN_RANGE := Vector2(0.5, 0.2)
const ZOOMED_IN_FOV := 30.0

var texture_loader := Callable()   # Callable(name) -> Texture2D
var zoomed_in := false

var _canvas: Control
var _mask: TextureRect
var _area: TextureRect
var _up: TextureButton
var _down: TextureButton
var _left: TextureButton
var _right: TextureButton
var _exit: TextureButton
var _zoom_in: TextureButton
var _zoom_out: TextureButton
var _borders: Array[ColorRect] = []


# BINOCS.TXT -> { "CD1102P": { anim, zooms: { "MA3": { scene, angle (deg),
# pos, floor, enter, exit } } } }. Each header's LOC entries name sections
# <header><scene> (case-insensitive); the location code is the scene's first 3
# characters, and Sheep function names get a trailing "$".
static func parse_use_cases(text: String) -> Dictionary:
	var sections := {}
	var current := ""
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		var comment := line.find("//")
		if comment >= 0:
			line = line.substr(0, comment).strip_edges()
		if line == "":
			continue
		if line.begins_with("[") and line.length() > 2:   # a missing ']' is accepted (gengine IniReader)
			current = line.substr(1, (line.rfind("]") if line.rfind("]") > 0 else line.length()) - 1).strip_edges().to_upper()
			sections[current] = {}
			continue
		var eq := line.find("=")
		if current == "" or eq <= 0:
			continue
		sections[current][line.substr(0, eq).strip_edges().to_upper()] = line.substr(eq + 1).strip_edges()
	var use_cases := {}
	for key: String in sections:
		var header: Dictionary = sections[key]
		if not header.has("LOC"):
			continue
		var zooms := {}
		for scene_name: String in str(header.LOC).split(",", false):
			var scene := scene_name.strip_edges()
			var entry: Dictionary = sections.get(key + scene.to_upper(), {})
			if entry.is_empty():
				continue
			zooms[scene.substr(0, 3).to_upper()] = {
				"scene": scene,
				"angle": _vec2(str(entry.get("CAMANGLE", "0,0"))),
				"pos": _vec3(str(entry.get("CAMPOS", "0,0,0"))),
				"floor": str(entry.get("FLOOR", "")),
				"enter": _sheep_function(str(entry.get("ENTERSHEEP", ""))),
				"exit": _sheep_function(str(entry.get("EXITSHEEP", ""))),
			}
		use_cases[key] = { "anim": str(header.get("ANIM", "")), "zooms": zooms }
	return use_cases

static func _sheep_function(name: String) -> String:
	return name if name == "" or name.ends_with("$") else name + "$"

static func _vec2(text: String) -> Vector2:
	var p := text.split(",")
	return Vector2(float(p[0]), float(p[1])) if p.size() >= 2 else Vector2.ZERO

static func _vec3(text: String) -> Vector3:
	var p := text.split(",")
	return Vector3(float(p[0]), float(p[1]), float(p[2])) if p.size() >= 3 else Vector3.ZERO

# The zoom location the (zoomed-out) view points at, or "" (gengine OnUpdate).
# `angle`: GK3 camera angle in radians (yaw, pitch). Only locations the use
# case lists count.
static func zoom_target(location: String, angle: Vector2, use_case: Dictionary) -> String:
	var yaw := fposmod(rad_to_deg(angle.x), 360.0)
	var pitch := rad_to_deg(angle.y)
	var found := ""
	var ranges: Dictionary = ZOOM_ANGLES.get(location.to_upper(), {})
	for code: String in ranges:
		var r: Array = ranges[code]
		if yaw >= r[0].x and yaw <= r[1].x and pitch >= r[0].y and pitch <= r[1].y:
			found = code
	return found if (use_case.get("zooms", {}) as Dictionary).has(found) else ""


func _init() -> void:
	name = "BinocsOverlay"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_canvas = Control.new()
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_canvas)
	for i in 4:
		var border := ColorRect.new()
		border.color = Color.BLACK
		border.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(border)
		_borders.append(border)
	_mask = TextureRect.new()
	_mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.add_child(_mask)
	_area = TextureRect.new()
	_area.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.add_child(_area)
	_up = _button(_area)
	_down = _button(_area)
	_left = _button(_area)
	_right = _button(_area)
	_exit = _button(_canvas)
	_exit.pressed.connect(func() -> void: exit_pressed.emit())
	_zoom_in = _button(_canvas)
	_zoom_in.pressed.connect(func() -> void: zoom_in_pressed.emit())
	_zoom_out = _button(_canvas)
	_zoom_out.pressed.connect(func() -> void: zoom_out_pressed.emit())
	resized.connect(_layout)

func _button(parent: Control) -> TextureButton:
	var b := TextureButton.new()
	b.focus_mode = Control.FOCUS_NONE
	parent.add_child(b)
	return b

func is_showing() -> bool:
	return visible

func open() -> void:
	_mask.texture = _tex("BINOCMASK")
	_area.texture = _tex("BINOCBTNAREA")
	_set_art(_up, "BINOCBTNUP", false)
	_set_art(_down, "BINOCBTNDOWN", false)
	_set_art(_left, "BINOCBTNLEFT", false)
	_set_art(_right, "BINOCBTNRIGHT", false)
	_set_art(_exit, "BINOCBTNEXIT", true)
	_set_art(_zoom_in, "BINOCBTNZOOMIN", true)
	_set_art(_zoom_out, "BINOCBTNZOOMOUT", true)
	_exit.tooltip_text = "Exit"
	_zoom_in.tooltip_text = "Zoom 50x"
	_zoom_out.tooltip_text = "Zoom 5x"
	set_zoomed_in(false)
	set_can_zoom_in(false)
	visible = true
	_layout()

func close() -> void:
	visible = false

# Up/down/left/right art: <base>U / <base>D. Exit/zoom: <base>U/D/HOV/DIS.
func _set_art(button: TextureButton, base: String, hover: bool) -> void:
	button.texture_normal = _tex(base + "U")
	button.texture_pressed = _tex(base + "D")
	if hover:
		button.texture_hover = _tex(base + "HOV")
		button.texture_disabled = _tex(base + "DIS")
	if button.texture_normal == null:
		button.custom_minimum_size = Vector2(32, 24)

func set_zoomed_in(value: bool) -> void:
	zoomed_in = value
	_zoom_in.visible = not value
	_zoom_out.visible = value
	_exit.disabled = value   # gengine: no exit while zoomed in

func set_can_zoom_in(value: bool) -> void:
	_zoom_in.disabled = not value

func can_zoom_in() -> bool:
	return not _zoom_in.disabled

# Held arrow buttons (and the arrow keys) -> (x: -1 left/+1 right, y: -1 up/+1 down).
func get_arrow_direction() -> Vector2:
	var dir := Vector2.ZERO
	if _up.button_pressed or Input.is_physical_key_pressed(KEY_UP):
		dir.y -= 1.0
	if _down.button_pressed or Input.is_physical_key_pressed(KEY_DOWN):
		dir.y += 1.0
	if _left.button_pressed or Input.is_physical_key_pressed(KEY_LEFT):
		dir.x -= 1.0
	if _right.button_pressed or Input.is_physical_key_pressed(KEY_RIGHT):
		dir.x += 1.0
	return dir

func _tex(texture_name: String) -> Texture2D:
	return texture_loader.call(texture_name) if texture_loader.is_valid() else null

func _size_of(control: Control) -> Vector2:
	if control is TextureButton and (control as TextureButton).texture_normal != null:
		return (control as TextureButton).texture_normal.get_size()
	if control is TextureRect and (control as TextureRect).texture != null:
		return (control as TextureRect).texture.get_size()
	return control.custom_minimum_size

# gengine RefreshUIScaling with the 640x480 frame (canvas auto-scaled).
func _layout() -> void:
	var view := size if size != Vector2.ZERO else LAYOUT_SIZE
	var scale_factor := maxf(1.0, minf(view.x / LAYOUT_SIZE.x, view.y / LAYOUT_SIZE.y))
	var frame_size := LAYOUT_SIZE * scale_factor
	var origin := ((view - frame_size) * 0.5).floor()
	_canvas.scale = Vector2(scale_factor, scale_factor)
	_canvas.position = origin
	_canvas.size = LAYOUT_SIZE
	# Black outside the frame: top, bottom, left, right.
	_borders[0].position = Vector2.ZERO
	_borders[0].size = Vector2(view.x, origin.y)
	_borders[1].position = Vector2(0, origin.y + frame_size.y)
	_borders[1].size = Vector2(view.x, view.y - origin.y - frame_size.y)
	_borders[2].position = Vector2(0, origin.y)
	_borders[2].size = Vector2(origin.x, frame_size.y)
	_borders[3].position = Vector2(origin.x + frame_size.x, origin.y)
	_borders[3].size = Vector2(view.x - origin.x - frame_size.x, frame_size.y)
	_mask.position = Vector2.ZERO
	_mask.size = LAYOUT_SIZE
	# Arrow area: bottom-center, 19 px up; buttons from its bottom-left corner.
	var area_size := _size_of(_area)
	_area.size = area_size
	_area.position = Vector2((LAYOUT_SIZE.x - area_size.x) * 0.5, LAYOUT_SIZE.y - 19.0 - area_size.y)
	for entry: Array in [[_up, Vector2(44, 67)], [_down, Vector2(44, 3)], [_right, Vector2(65, 46)], [_left, Vector2(2, 46)]]:
		var b: TextureButton = entry[0]
		var bs := _size_of(b)
		b.position = Vector2(entry[1].x, area_size.y - entry[1].y - bs.y)
	# Exit left of the arrows, zoom right of them: 30 px apart, top 63 px + height up.
	var button_size := _size_of(_exit)
	var top := LAYOUT_SIZE.y - 63.0 - button_size.y
	_exit.position = Vector2(LAYOUT_SIZE.x * 0.5 - area_size.x * 0.5 - 30.0 - button_size.x, top)
	_zoom_in.position = Vector2(LAYOUT_SIZE.x * 0.5 + area_size.x * 0.5 + 30.0, top)
	_zoom_out.position = _zoom_in.position
