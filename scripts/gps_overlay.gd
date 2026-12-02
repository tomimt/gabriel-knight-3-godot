extends Control
class_name GK3GPSOverlay

# GK3GPSOverlay — the GPS device in the top-left corner (gengine GPSOverlay).
# It's shown by scene functions <loc>-on / <loc>-off (LER, MCF, BEC), not a
# Sheep call, and it doesn't block the scene. The map is GPS.TXT's "name" plus
# the layout suffix (_S/_M/_L). After a 1 s power-on delay, a reticle tracks the
# ego with latitude/longitude below the map. The power button turns it off
# (after 1 s).
#
# GPS.TXT sections:
# - per location: name, angXtoN, worldWidth, mapOriginX/YPct, sig* = a reference
#   point and its coordinates
# - small/medium/large: textures, corner size, mapWidth, text and power button
#   positions
# world_to_map / lat_long port gengine's math as is (including its use of
# 1 - mapOriginYPct and the x offset driving the longitude).

signal powered_off

const POWER_DELAY := 1.0
const METERS_PER_LAT_SECOND := 30.715
const METERS_PER_LNG_SECOND := 30.92

var texture_loader := Callable()   # (name) -> Texture2D
var style_label := Callable()      # (label, layout suffix "S"/"M"/"L"): font for the readout
var data: Dictionary = {}          # parse_gps() result
var location := ""
var layout_name := "large"

var _map: TextureRect
var _target: TextureRect
var _vline: TextureRect
var _hline: TextureRect
var _lat: Label
var _lng: Label
var _power: TextureButton
var _timer := 0.0
var _powering_on := false
var _ego_pos := Vector3.ZERO


static func parse_gps(text: String) -> Dictionary:
	var sections := {}
	var current := ""
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		var comment := line.find("//")
		if comment >= 0:
			line = line.substr(0, comment).strip_edges()
		if line == "" or line.begins_with(";"):
			continue
		if line.begins_with("[") and line.length() > 2:   # a missing ']' is accepted (gengine IniReader)
			current = line.substr(1, (line.rfind("]") if line.rfind("]") > 0 else line.length()) - 1).strip_edges().to_lower()
			sections[current] = {}
			continue
		var eq := line.find("=")
		if current != "" and eq > 0:
			sections[current][line.substr(0, eq).strip_edges().to_lower()] = line.substr(eq + 1).strip_edges()
	var layouts := {}
	var locations := {}
	for key: String in sections:
		var s: Dictionary = sections[key]
		if key in ["small", "medium", "large"]:
			var power := str(s.get("powerbtnpos", "0,0")).split(",")
			layouts[key] = {
				"suffix": str(s.get("nameext", "")), "vline": str(s.get("vlinefile", "")), "hline": str(s.get("hlinefile", "")),
				"target": str(s.get("targetfile", "")),
				"corner": Vector2(float(s.get("cornerwidth", "0")), float(s.get("cornerheight", "0"))),
				"map_width": float(s.get("mapwidth", "0")), "target_width": float(s.get("targetwidth", "0")),
				"text_x": float(s.get("textstartwidth", "0")), "lat_y": float(s.get("latheight", "0")), "lng_y": float(s.get("lngheight", "0")),
				"power_pos": Vector2(float(power[0]), float(power[1]) if power.size() > 1 else 0.0),
				"power_up": str(s.get("powerbtnupsprite", "")), "power_down": str(s.get("powerbtndownsprite", "")),
				"power_hover": str(s.get("powerbtnhoversprite", "")), "power_disabled": str(s.get("powerbtndisabledsprite", "")),
			}
		else:
			locations[key.to_upper()] = {
				"map": str(s.get("name", "")),
				"angle": deg_to_rad(float(s.get("angxton", "0"))),
				"world_width": float(s.get("worldwidth", "1")),
				"origin_pct": Vector2(float(s.get("maporiginxpct", "0")), 1.0 - float(s.get("maporiginypct", "0"))),
				"ref_pos": Vector3(float(s.get("sigx", "0")), 0.0, float(s.get("sigz", "0"))),
				"ref_lat": [int(s.get("siglatdeg", "0")), int(s.get("siglatmin", "0")), float(s.get("siglatsec", "0"))],
				"ref_lng": [int(s.get("siglngdeg", "0")), int(s.get("siglngmin", "0")), float(s.get("siglngsec", "0"))],
			}
	return { "layouts": layouts, "locations": locations }

# gengine WorldPosToGPSTexturePos: world position -> map pixel (y down).
static func world_to_map(world: Vector3, loc: Dictionary, layout: Dictionary) -> Vector2:
	var map_width: float = layout.map_width
	var origin: Vector2 = (loc.origin_pct as Vector2) * map_width
	origin = Vector2(roundf(origin.x), roundf(origin.y))
	var v := Vector2(world.x, -world.z) * (map_width / float(loc.world_width))
	var a := -float(loc.angle)
	var rotated := Vector2(v.x * cos(a) - v.y * sin(a), v.x * sin(a) + v.y * cos(a))
	var result := origin + rotated
	return Vector2(int(result.x), int(result.y))

# gengine SetLatLongFromTexturePos -> [latitude text, longitude text].
static func lat_long(map_pos: Vector2, loc: Dictionary, layout: Dictionary) -> Array:
	var ref := world_to_map(loc.ref_pos, loc, layout)
	var meters_per_pixel := (float(loc.world_width) * 0.0254) / float(layout.map_width)
	var offset := (map_pos - ref) * meters_per_pixel
	var seconds := Vector2(offset.x / METERS_PER_LAT_SECOND, offset.y / METERS_PER_LNG_SECOND)
	var minutes_x := int(seconds.x / 60.0)
	var minutes_y := int(seconds.y / 60.0)
	seconds.x -= minutes_x * 60.0
	seconds.y -= minutes_y * 60.0
	var lat: Array = loc.ref_lat
	var lng: Array = loc.ref_lng
	var lat_text := _format_axis(int(lat[0]), int(lat[1]) + minutes_y, float(lat[2]) + seconds.y)
	var lng_text := _format_axis(int(lng[0]), int(lng[1]) + minutes_x, float(lng[2]) + seconds.x)
	return [lat_text, lng_text]

static func _format_axis(degree: int, minute: int, second: float) -> String:
	return "%02d°%02d'%05.2f\"" % [degree, minute, second]

# gengine RefreshLayout: large above 800 px wide, medium up to 800, small at 640.
static func layout_for_width(width: float) -> String:
	if width <= 640.0:
		return "small"
	if width <= 800.0:
		return "medium"
	return "large"


func _init() -> void:
	name = "GPSOverlay"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	position = Vector2(2, 2)
	visible = false
	_map = _rect(self)
	_vline = _rect(_map)
	_hline = _rect(_map)
	_target = _rect(_map)
	_lat = _label()
	_lng = _label()
	_power = TextureButton.new()
	_power.focus_mode = Control.FOCUS_NONE
	_power.pressed.connect(power_off)
	_map.add_child(_power)

func _rect(parent: Control) -> TextureRect:
	var r := TextureRect.new()
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(r)
	return r

func _label() -> Label:
	var l := Label.new()
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_color_override("font_color", Color(0.55, 1.0, 0.55))
	l.add_theme_font_size_override("font_size", 12)
	_map.add_child(l)
	return l

func is_showing() -> bool:
	return visible

func is_powered_on() -> bool:
	return visible and _powering_on

func power_on(location_code: String) -> void:
	var locations: Dictionary = data.get("locations", {})
	location = location_code.to_upper()
	if not locations.has(location) and not locations.is_empty():
		location = str(locations.keys()[0])
	visible = true
	_powering_on = true
	_timer = POWER_DELAY
	_apply_layout()
	_set_powered_ui(false)

func power_off() -> void:
	if not visible:
		return
	_powering_on = false
	_timer = POWER_DELAY
	_set_powered_ui(false)

func set_ego_position(world: Vector3) -> void:
	_ego_pos = world

func _layout_data() -> Dictionary:
	return (data.get("layouts", {}) as Dictionary).get(layout_name, {})

func _tex(texture_name: String) -> Texture2D:
	return texture_loader.call(texture_name) if texture_name != "" and texture_loader.is_valid() else null

func _apply_layout() -> void:
	var layout := _layout_data()
	var loc: Dictionary = (data.get("locations", {}) as Dictionary).get(location, {})
	if layout.is_empty():
		return
	_map.texture = _tex(str(loc.get("map", "")) + str(layout.suffix))
	_vline.texture = _tex(str(layout.vline))
	_hline.texture = _tex(str(layout.hline))
	_target.texture = _tex(str(layout.target))
	_lat.position = Vector2(float(layout.text_x), float(layout.lat_y))
	_lng.position = Vector2(float(layout.text_x), float(layout.lng_y))
	_power.position = layout.power_pos
	_power.texture_normal = _tex(str(layout.power_up))
	_power.texture_pressed = _tex(str(layout.power_down))
	_power.texture_hover = _tex(str(layout.power_hover))
	_power.texture_disabled = _tex(str(layout.power_disabled))
	if style_label.is_valid():
		for label: Label in [_lat, _lng]:
			style_label.call(label, str(layout.suffix).trim_prefix("_"))

# Re-applies fonts/art (text settings changed).
func refresh_style() -> void:
	if visible:
		_apply_layout()

func _set_powered_ui(on: bool) -> void:
	for node: Control in [_lat, _lng, _vline, _hline, _target]:
		node.visible = on
	_power.disabled = not on

func _process(delta: float) -> void:
	if not visible:
		return
	var wanted := layout_for_width(get_viewport_rect().size.x)
	if wanted != layout_name and (data.get("layouts", {}) as Dictionary).has(wanted):
		layout_name = wanted
		_apply_layout()
	if _timer > 0.0:
		_timer -= delta
		if _timer <= 0.0:
			if _powering_on:
				_set_powered_ui(true)
			else:
				visible = false
				powered_off.emit()
				return
	var layout := _layout_data()
	var loc: Dictionary = (data.get("locations", {}) as Dictionary).get(location, {})
	if layout.is_empty() or loc.is_empty():
		return
	var map_pos := world_to_map(_ego_pos, loc, layout)
	_place_reticle(map_pos, layout)
	var texts := lat_long(map_pos, loc, layout)
	_lat.text = texts[0]
	_lng.text = texts[1]

# gengine SetTargetReticuleTexturePos (the target image has an empty top row).
func _place_reticle(map_pos: Vector2, layout: Dictionary) -> void:
	var border: Vector2 = (layout.corner as Vector2) - Vector2(2, 2)
	var actual := map_pos + border
	var half := float(layout.target_width) * 0.5
	_target.position = actual - Vector2(half, half) - Vector2(0, 1)
	_vline.position = Vector2(actual.x - 1, border.y)
	_hline.position = Vector2(border.x, actual.y - 1)
