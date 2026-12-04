extends Control
class_name GK3DrivingScreen

# GK3DrivingScreen — the driving map (gengine DrivingScreen / DrivingScreenBlip,
# Sheep ShowDrivingInterface / FollowOnDrivingMap). "MAP" is a UI location:
# showing the map changes the location to MAP, and a button exits to its
# location.
#
# - Map: DM_BASE.BMP fit to the window (aspect preserved) on black.
# - Buttons: DM_<id>_UL.BMP (up) / DM_<id>.BMP (hover), at fixed pixel
#   positions on the map. Hover (FUN_0047dedc): c_zoom over an enabled button,
#   c_point elsewhere; MAPSWOOSH.WAV when the hovered button changes. The tooltip is the
#   STRINGS key "dm_<id>". Which buttons are enabled depends on the timeblock,
#   flags and FOLLOW counts (enabled_buttons()).
# - Blips: 6x6 dots moving along PATHDATA.TXT (nodes linked by point
#   segments), one point every 0.2 s. Ego is green and blinks. Some timeblocks
#   show NPCs driving in loops. In follow mode, ego trails the NPC (one point
#   behind) until the NPC's route ends, and buttons are inactive until then.
#
# The location table, enable rules, NPC routes, follow endings, bike location
# codes and button special cases are hard-coded in GK3.exe. They are ported
# from gengine's reconstruction (DrivingScreen.cpp), per the project policy for
# exe-embedded tables. Checked against the exe (DrivingLayer FUN_0047eb61 /
# FUN_00480a1c): the CSD/LHM/LER rules and the FOLLOW increments at the end of
# the Buthane/Wilkes chases.

signal location_chosen(location: String)   # exit to a location (the host loads it, then close())
signal closed

# Follow modes (Sheep FollowOnDrivingMap state; gengine GK3UI::ShowDrivingScreen).
# 3 (Mosely, 102P) isn't in the final game.
const FOLLOW_NONE := 0
const FOLLOW_BUTHANE := 1
const FOLLOW_WILKES := 2
const FOLLOW_LADY_HOWARD := 4
const FOLLOW_JAMES_MEN := 5
const FOLLOW_ESTELLE := 6

const PATH_NODE_WAIT := 0.2   # DrivingScreenBlip kPathNodeWaitTime
const BLINK_INTERVAL := 0.5   # DrivingScreenBlip::SetBlinkEnabled
const FLASH_INTERVAL := 0.2   # DrivingScreen kFlashInterval
const FLASH_COUNT := 10

const EGO_COLOR := Color(0, 1, 0)
const BUTHANE_COLOR := Color8(198, 182, 255)
const WILKES_COLOR := Color8(247, 150, 57)
const ESTELLE_COLOR := Color8(33, 56, 140)
const JAMES_MEN_COLOR := Color8(24, 146, 49)

# [location code, button id, top-left position on DM_BASE] (gengine DrivingScreen ctor).
const LOCATIONS := [
	["VGR", "ARM", Vector2(458, 225)],   # Devil's Armchair
	["BEC", "BEC", Vector2(94, 400)],    # Southwest arm of the hexagram
	["PL3", "BMB", Vector2(499, 137)],   # Orange Rock
	["PL2", "CSD", Vector2(396, 187)],   # Coume Sourde
	["PL6", "CSE", Vector2(520, 4)],     # Chateau de Serres
	["PL4", "LER", Vector2(387, 258)],   # L'Ermitage
	["LHE", "LHE", Vector2(454, 65)],    # Larry's house
	["PL1", "LHM", Vector2(442, 155)],   # L'Homme Mort
	["MCB", "MCB", Vector2(555, 72)],    # Top of the hexagram
	["PLO", "PLO", Vector2(447, 91)],    # Chateau de Blanchefort
	["POU", "POU", Vector2(578, 22)],    # Poussin's tomb
	["RL1", "RL1", Vector2(487, 174)],   # Rennes-les-Bains
	["MOP", "RLC", Vector2(193, 119)],   # Rennes-le-Chateau
	["TR1", "TR1", Vector2(57, 131)],    # Train station
	["TRE", "TRE", Vector2(506, 89)],    # "The site"
	["PL5", "WOD", Vector2(44, 218)],    # Woods
]

# Idle NPC loops (PlaceBlips, FollowMode::None).
const LOOP_FROM_PL3 := ["PL3", "RL1", "IN4", "VGR", "PL4", "BEC", "PL5", "TR1", "IN1", "LHE", "PLO"]
const LOOP_FROM_LHE := ["LHE", "PLO", "PL3", "RL1", "IN4", "VGR", "PL4", "BEC", "PL5", "TR1", "IN1"]
const LOOP_FROM_PLO := ["PLO", "PL3", "RL1", "IN4", "VGR", "PL4", "BEC", "PL5", "TR1", "IN1", "LHE"]
const LOOP_CCW_FROM_LHE := ["LHE", "IN1", "TR1", "PL5", "BEC", "PL4", "VGR", "IN4", "RL1", "PL3", "PLO"]

# Bike location game variable per destination (OnLocationButtonPressed).
const BIKE_LOCATIONS := { "PL5": 0, "PL4": 1, "VGR": 2, "PL2": 3, "PL1": 4, "PL3": 5, "BEC": 6, "MCB": 7,
	"POU": 8, "PL6": 9, "MOP": 10, "LHE": 11, "PLO": 12, "RL1": 13, "TR1": 14 }

# ---- Host callbacks ----
var texture_loader := Callable()      # (name) -> Texture2D
var text_lookup := Callable()         # (key) -> String (STRINGS); "" if missing
var get_timeblock := Callable()       # () -> String ("110A")
var get_flag := Callable()            # (flag) -> bool
var get_nv_count := Callable()        # (noun, verb) -> int
var inc_nv_count := Callable()        # (noun, verb)
var is_actor_at := Callable()         # (actor, location) -> bool
var set_actor_location := Callable()  # (actor, location)
var set_game_variable := Callable()   # (name, value)
var run_sheep := Callable()           # (sheep source, done)
var play_soundtrack := Callable()     # (name)
var stop_soundtrack := Callable()     # (name)
var play_sound := Callable()          # (name)
var set_cursor := Callable()          # (cursor name; "" = default c_point)

var path_data := {}                   # parse_path_data() result
var driving_from := ""                # where we drove from (ego start / follow start)
var follow_mode := FOLLOW_NONE

var _map: TextureRect
var _buttons := {}                    # button id -> { button, code, up, hover, enabled }
var _blips: Array = []                # [npc1, npc2, ego]
var _blip_nodes: Array = []
var _showing := false
var _interactive := true
var _soundtracks: Array = []
var _flashing: Array = []
var _flash_timer := 0.0
var _flash_count := 0
var _flash_on := false
var _hovered := ""                    # +0x1cc: the hovered button id ("" = none)

const NPC1 := 0
const NPC2 := 1
const EGO := 2


# ---- Pure helpers (tested directly) ----

# GK3.exe FUN_0047dedc (DrivingLayer hover, per frame, when not busy +0x1c0):
# the hovered enabled button gets c_zoom, nothing hovered c_point. When the
# hovered button differs from the last one (+0x1cc), its highlight goes on
# (FUN_00481cd0(1)) and "MapSwoosh" plays (FUN_005ae090). +0x1cc is then set to
# the hovered index, so leaving to empty map and coming back swooshes again.
static func hover_step(hovered: String, last: String) -> Dictionary:
	if hovered == "":
		return { "cursor": "C_POINT", "swoosh": false }
	return { "cursor": "C_ZOOM", "swoosh": hovered != last }

# "110A" -> sortable day*100 + 24h hour (gengine Timeblock comparisons).
static func timeblock_order(timeblock: String) -> int:
	var tb := timeblock.strip_edges().to_upper()
	if tb.length() < 4:
		return -1
	var day := int(tb.substr(0, 1))
	var hour := int(tb.substr(1, 2))
	var pm := tb.ends_with("P")
	var h24 := hour % 12 + (12 if pm else 0)
	return day * 100 + h24

static func _tb_at_least(current: String, other: String) -> bool:
	return timeblock_order(current) >= timeblock_order(other)

static func _tb_is(current: String, other: String) -> bool:
	return timeblock_order(current) == timeblock_order(other)

# PATHDATA.TXT: NodeBegin <name> / Location x,y / LinksBegin, then
# "<to node> <segment> <forward bool>" lines / LinksEnd; SegmentBegin <name> /
# Point x,y. Returns { nodes: { NAME: { name, point, links: [{ to, segment, forward }] } },
# segments: { NAME: [Vector2...] } } (gengine DrivingScreen::LoadPaths;
# names compared case-insensitively here).
static func parse_path_data(text: String) -> Dictionary:
	var nodes := {}
	var segments := {}
	var order: Array = []
	var current_node := ""
	var current_segment := ""
	var link_node_index := 0
	var in_links := false
	var pending_links: Array = []   # [node index, to, segment, forward]
	for raw in text.split("\n"):
		var line := raw
		var comment := line.find("//")
		if comment >= 0:
			line = line.substr(0, comment)
		var tokens := line.strip_edges().split(" ", false)
		var parts: Array = []
		for t in tokens:
			for p in t.split("\t", false):
				parts.append(p)
		if parts.is_empty():
			continue
		var token := str(parts[0]).to_lower()
		var rest := " ".join(PackedStringArray(parts.slice(1)))
		match token:
			"nodebegin":
				current_node = str(parts[1]).to_upper() if parts.size() > 1 else ""
				nodes[current_node] = { "name": current_node, "point": Vector2.ZERO, "links": [] }
				order.append(current_node)
			"location":
				if nodes.has(current_node):
					nodes[current_node].point = _parse_vec2(rest)
			"segmentbegin":
				current_segment = str(parts[1]).to_upper() if parts.size() > 1 else ""
				segments[current_segment] = []
			"point":
				if segments.has(current_segment):
					segments[current_segment].append(_parse_vec2(rest))
			"linksbegin":
				in_links = true
			"linksend":
				in_links = false
				link_node_index += 1
			_:
				if in_links and parts.size() >= 2:
					var forward := parts.size() < 3 or _parse_bool(str(parts[2]))
					pending_links.append([link_node_index, str(parts[0]).to_upper(), str(parts[1]).to_upper(), forward])
	# Links belong to the n-th node block (gengine pass 2 counts LinksEnd).
	for link in pending_links:
		var index: int = link[0]
		if index < order.size():
			nodes[order[index]].links.append({ "to": link[1], "segment": link[2], "forward": link[3] })
	return { "nodes": nodes, "segments": segments }

static func _parse_vec2(text: String) -> Vector2:
	var cleaned := ""
	for c in text:
		if c in "0123456789-.,":
			cleaned += c
	var comma := cleaned.find(",")
	if comma < 0:
		return Vector2.ZERO
	return Vector2(cleaned.substr(0, comma).to_float(), cleaned.substr(comma + 1).to_float())

static func _parse_bool(text: String) -> bool:
	var t := text.strip_edges().to_lower()
	return t == "true" or t == "1" or t == "yes" or t == "on"

# Which buttons are enabled (gengine DrivingScreen::Show). state: { timeblock,
# flags: {}, counts: { "NOUN:VERB": n }, follow }.
static func enabled_buttons(state: Dictionary) -> Dictionary:
	var tb := str(state.get("timeblock", "110A"))
	var follow := int(state.get("follow", FOLLOW_NONE))
	var flags: Dictionary = state.get("flags", {})
	var counts: Dictionary = state.get("counts", {})
	var count := func(key: String) -> int: return int(counts.get(key, 0))
	var result := {}
	for entry in LOCATIONS:
		result[entry[1]] = true   # LHE, PLO, RL1, RLC, TR1 (and LHM etc. below) default on
	result["ARM"] = _tb_at_least(tb, "202P") or _tb_is(tb, "202A")
	result["CSE"] = _tb_at_least(tb, "212P") or _tb_is(tb, "202A")
	result["POU"] = _tb_at_least(tb, "207A") or _tb_is(tb, "202A")
	result["BEC"] = _tb_is(tb, "312P")
	result["MCB"] = _tb_is(tb, "312P")
	result["TRE"] = bool(flags.get("MARKEDTHESITE", false)) and _tb_is(tb, "312P")
	result["BMB"] = count.call("VIEW_OF_ORANGE_ROCK:BINOCULARS") > 0 or _tb_at_least(tb, "303P")
	# CSD/LHM and LER: FOLLOW > 1, i.e. the chase on the map was finished (GK3.exe
	# FUN_0047eb61 checks BUTHANE/WILKES FOLLOW > 1; the chase end increments it).
	var csd: bool = count.call("BUTHANE:FOLLOW") > 1 or _tb_at_least(tb, "104P")
	result["CSD"] = csd
	result["LHM"] = csd
	result["LER"] = count.call("WILKES:FOLLOW") > 1 or _tb_at_least(tb, "104P")
	result["WOD"] = (count.call("ESTELLE:FOLLOW") > 0 and follow != FOLLOW_ESTELLE) or _tb_at_least(tb, "205P")
	return result

# Where a button press goes: { location, bike } (bike -1 = unchanged).
# TRE goes to PLO; PL6 at 202P/212P parks inside the gate (CSE, 15).
static func destination_for(code: String, timeblock: String) -> Dictionary:
	var real := "PLO" if code == "TRE" else code
	var bike := int(BIKE_LOCATIONS.get(real, -1))
	if real == "PL6" and (_tb_is(timeblock, "202P") or _tb_is(timeblock, "212P")):
		real = "CSE"
		bike = 15
	return { "location": real, "bike": bike }

# The followed NPC's route: { color, path, from }; ends with
# _on_follow_done(mode) (gengine PlaceBlips follow cases).
static func follow_route(mode: int, from: String) -> Dictionary:
	var f := from.to_upper()
	match mode:
		FOLLOW_BUTHANE:
			return { "color": BUTHANE_COLOR, "path": ["VGR", "PL4", "BEC", "PL5", "TR1", "IN1", "LHE", "PLO", "PL3", "RL1", "IN4", "IN3", "PL2"] }
		FOLLOW_WILKES:
			return { "color": WILKES_COLOR, "path": ["PLO", "PL3", "RL1", "IN4", "VGR", "PL4"] }
		FOLLOW_LADY_HOWARD:
			if f == "PLO":
				return { "color": ESTELLE_COLOR, "path": LOOP_FROM_PLO + ["PLO"] }
			return { "color": ESTELLE_COLOR, "path": ["PL4", "BEC", "PL5", "TR1", "IN1", "LHE", "PLO", "PL3", "RL1", "IN4", "VGR", "PL4"] }
		FOLLOW_JAMES_MEN:
			if f == "PLO" or f == "LER":
				return { "color": JAMES_MEN_COLOR, "path": LOOP_CCW_FROM_LHE + ["LHE"] }
			return { "color": JAMES_MEN_COLOR, "path": ["MOP", "IN2", "IN1", "TR1", "PL5", "BEC", "PL4", "VGR", "IN4", "RL1", "PL3", "PLO", "LHE"] }
		FOLLOW_ESTELLE:
			return { "color": ESTELLE_COLOR, "path": ["TR1", "IN1", "LHE", "PLO", "PL3", "RL1", "IN4", "VGR", "PL4", "BEC", "PL5"] }
	return {}

# Idle NPC loops while not following: [{ color, path }] (gengine PlaceBlips).
static func idle_routes(timeblock: String, buttons: Dictionary, two_men_followed: bool, estelle_on_map: bool) -> Array:
	var routes: Array = []
	if _tb_is(timeblock, "102P"):
		if not bool(buttons.get("LHM", false)):
			routes.append({ "color": BUTHANE_COLOR, "path": LOOP_FROM_PL3 })
		if not bool(buttons.get("LER", false)):
			routes.append({ "color": WILKES_COLOR, "path": LOOP_FROM_LHE })
	elif _tb_is(timeblock, "104P"):
		routes.append({ "color": ESTELLE_COLOR, "path": LOOP_FROM_PLO })
	elif _tb_is(timeblock, "106P"):
		if not two_men_followed:
			routes.append({ "color": JAMES_MEN_COLOR, "path": LOOP_CCW_FROM_LHE })
	elif _tb_is(timeblock, "202P"):
		if estelle_on_map:
			routes.append({ "color": ESTELLE_COLOR, "path": LOOP_FROM_PL3 })
	return routes


# ---- Blip (gengine DrivingScreenBlip), map pixel coordinates ----

class Blip:
	extends RefCounted
	var data: Dictionary
	var active := false
	var color := Color.WHITE
	var position := Vector2.ZERO
	var follow_point := Vector2.ZERO   # where a follower draws: one point behind
	var visible := true
	var blink := false
	var path: Array = []               # node names
	var path_index := 0
	var loop := false
	var link: Dictionary = {}          # current link while on a segment
	var link_index := 0
	var timer := 0.0
	var blink_timer := 0.0
	var follow: Blip = null
	var on_complete := Callable()

	func _init(path_data: Dictionary) -> void:
		data = path_data

	func _node(node_name: String) -> Dictionary:
		return data.get("nodes", {}).get(node_name.to_upper(), {})

	func clear_path() -> void:
		path.clear()
		path_index = 0
		link = {}
		link_index = 0
		loop = false
		follow = null
		on_complete = Callable()
		timer = 0.0

	func set_map_position(p: Vector2) -> void:
		follow_point = position
		position = p

	func set_node_position(node_name: String) -> bool:
		var node := _node(node_name)
		if node.is_empty():
			return false
		set_map_position(node.point)
		return true

	func add_path_node(node_name: String) -> void:
		var node := _node(node_name)
		if node.is_empty():
			return
		path.append(node.name)
		if path.size() == 1:
			set_map_position(node.point)
			follow_point = position

	func skip_to_path_node(node_name: String) -> void:
		for i in path.size():
			if str(path[i]).nocasecmp_to(node_name) == 0:
				path_index = i
				set_map_position(_node(path[i]).point)
				follow_point = position
				return

	func _link_point(index: int) -> Vector2:
		var points: Array = data.get("segments", {}).get(link.segment, [])
		return points[index] if link.forward else points[points.size() - 1 - index]

	func _segment_size() -> int:
		return data.get("segments", {}).get(link.get("segment", ""), []).size()

	func update(delta: float) -> void:
		if blink:
			blink_timer += delta
			if blink_timer > BLINK_INTERVAL:
				visible = not visible
				blink_timer = 0.0
		else:
			visible = true
		_update_path(delta)
		if follow != null:
			position = follow.follow_point

	func _update_path(delta: float) -> void:
		if path.is_empty():
			return
		if path_index == path.size() - 1:
			if loop:
				path_index = -1
			else:
				follow_point = position
				if on_complete.is_valid():
					var callback := on_complete
					on_complete = Callable()
					callback.call()
				return
		timer += delta
		if timer < PATH_NODE_WAIT:
			return
		timer = 0.0
		if link.is_empty():
			var current := path.size() - 1 if path_index == -1 else path_index
			var next_name := str(path[path_index + 1])
			for candidate in _node(path[current]).get("links", []):
				if str(candidate.to) == next_name:
					link = candidate
					link_index = 0
					break
			if not link.is_empty() and _segment_size() > 0:
				set_map_position(_link_point(link_index))
			else:
				# Some nodes (IN3 -> PL2) have no segment between them: jump.
				link = {}
				path_index += 1
				set_map_position(_node(path[path_index]).point)
		else:
			link_index += 1
			if link_index < _segment_size():
				set_map_position(_link_point(link_index))
			else:
				path_index += 1
				set_map_position(_node(path[path_index]).point)
				link = {}


# ---- Screen ----

func _init() -> void:
	name = "DrivingScreen"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false

func _ready() -> void:
	var bg := ColorRect.new()
	bg.name = "Background"
	bg.color = Color.BLACK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	resized.connect(_layout)

func is_showing() -> bool:
	return _showing

func is_following() -> bool:
	return _showing and follow_mode != FOLLOW_NONE

func _texture(texture_name: String) -> Texture2D:
	return texture_loader.call(texture_name) as Texture2D if texture_loader.is_valid() else null

func _build() -> void:
	if _map != null:
		return
	_map = TextureRect.new()
	_map.name = "Map"
	_map.texture = _texture("DM_BASE")
	_map.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_map.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_map.stretch_mode = TextureRect.STRETCH_SCALE
	if _map.texture != null:
		_map.size = _map.texture.get_size()
	else:
		_map.size = Vector2(640, 480)
	add_child(_map)
	for entry in LOCATIONS:
		var id: String = entry[1]
		var up := _texture("DM_%s_UL" % id)
		var hover := _texture("DM_%s" % id)
		var button := TextureButton.new()
		button.name = id
		button.texture_normal = up
		button.texture_hover = hover
		button.texture_pressed = hover
		button.position = entry[2]
		if up != null:
			button.size = up.get_size()
		var tip := str(text_lookup.call("dm_" + id)) if text_lookup.is_valid() else ""
		button.tooltip_text = tip
		var code: String = entry[0]
		button.pressed.connect(func() -> void: press_location(code))
		_map.add_child(button)
		_buttons[id] = { "button": button, "code": code, "up": up, "hover": hover, "enabled": true }
	for i in 3:
		_blips.append(Blip.new(path_data))
		var dot := TextureRect.new()
		dot.name = "Blip%d" % i
		dot.texture = _blip_texture()
		dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		dot.size = Vector2(6, 6)
		dot.visible = false
		_map.add_child(dot)
		_blip_nodes.append(dot)

# 6x6 white dot with the corner pixels cleared (gengine CreateBlip).
static func _blip_texture() -> Texture2D:
	var image := Image.create(6, 6, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	for p in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(5, 0), Vector2i(4, 0), Vector2i(5, 1),
			Vector2i(5, 5), Vector2i(4, 5), Vector2i(5, 4), Vector2i(0, 5), Vector2i(1, 5), Vector2i(0, 4)]:
		image.set_pixelv(p, Color(0, 0, 0, 0))
	return ImageTexture.create_from_image(image)

# Map fit to the window, aspect preserved (gengine RefreshUIScaling, original logic).
func _layout() -> void:
	if _map == null:
		return
	var tex_size := _map.size
	var area := size if size.x > 0 and size.y > 0 else (get_viewport_rect().size if is_inside_tree() else Vector2(640, 480))
	var s := minf(area.x / tex_size.x, area.y / tex_size.y)
	if s <= 0.0:
		s = 1.0
	_map.scale = Vector2(s, s)
	_map.position = ((area - tex_size * s) * 0.5).floor()

func button_enabled(id: String) -> bool:
	return bool(_buttons.get(id, {}).get("enabled", false))

func _set_button_enabled(id: String, enabled: bool) -> void:
	if not _buttons.has(id):
		return
	_buttons[id].enabled = enabled
	var button: TextureButton = _buttons[id].button
	button.visible = enabled
	button.disabled = not enabled

func set_buttons_interactive(interactive: bool) -> void:
	_interactive = interactive
	for id in _buttons:
		var button: TextureButton = _buttons[id].button
		button.mouse_filter = Control.MOUSE_FILTER_STOP if interactive else Control.MOUSE_FILTER_IGNORE

func _state() -> Dictionary:
	var counts := {}
	for key in ["VIEW_OF_ORANGE_ROCK:BINOCULARS", "BUTHANE:FOLLOW", "WILKES:FOLLOW", "ESTELLE:FOLLOW"]:
		var p: PackedStringArray = key.split(":")
		counts[key] = int(get_nv_count.call(p[0], p[1])) if get_nv_count.is_valid() else 0
	return {
		"timeblock": _timeblock(),
		"flags": { "MARKEDTHESITE": bool(get_flag.call("MarkedTheSite")) if get_flag.is_valid() else false },
		"counts": counts,
		"follow": follow_mode,
	}

func _timeblock() -> String:
	return str(get_timeblock.call()) if get_timeblock.is_valid() else "110A"

# Shows the map (gengine DrivingScreen::Show, after the change to MAP).
func open(mode: int, from_location: String) -> void:
	_build()
	if from_location != "" and from_location.to_upper() != "MAP":
		driving_from = from_location.to_upper()
	follow_mode = mode
	var enabled := enabled_buttons(_state())
	for id in enabled:
		_set_button_enabled(id, bool(enabled[id]))
	set_buttons_interactive(true)
	_showing = true
	visible = true
	_layout()
	_place_blips()
	_sync_blips()
	_start_music()
	var tb := _timeblock()
	# 202A: Gabriel's line about the black sedan (hard-coded in the exe; gengine plays it here).
	if _tb_is(tb, "202A") and get_nv_count.is_valid() and int(get_nv_count.call("CAR", "FOLLOW")) == 1:
		if inc_nv_count.is_valid():
			inc_nv_count.call("CAR", "FOLLOW")
		_sheep("wait StartDialogue(\"2136L3W3K1\", 2)")

func _start_music() -> void:
	var tracks: Array = []
	if follow_mode == FOLLOW_NONE:
		tracks.append("MAP302A" if _tb_is(_timeblock(), "202A") else "MAPGABEGENDAY1")
	else:
		tracks.append("MAPFOLLOWGEN")
	tracks.append("MAPHARLEYAWAY")
	_soundtracks = tracks
	if play_soundtrack.is_valid():
		for t in tracks:
			play_soundtrack.call(t)

# Hides the map (gengine DrivingScreen::Hide).
func close() -> void:
	if not _showing:
		return
	_showing = false
	visible = false
	if stop_soundtrack.is_valid():
		for t in _soundtracks:
			stop_soundtrack.call(t)
	_soundtracks.clear()
	if play_soundtrack.is_valid():
		play_soundtrack.call("MAPHARLEYARRIVE")
	follow_mode = FOLLOW_NONE
	for entry in _flashing:
		(entry.button as TextureButton).texture_normal = entry.up
	_flashing.clear()
	_flash_timer = 0.0
	_flash_count = 0
	_flash_on = false
	closed.emit()

func blip(index: int) -> Blip:
	return _blips[index] if index < _blips.size() else null

func _place_blips() -> void:
	var ego: Blip = _blips[EGO]
	ego.clear_path()
	ego.active = true
	ego.color = EGO_COLOR
	ego.blink = true
	# Unknown start spots (debugging) fall back to MOP.
	ego.set_node_position("MOP")
	ego.set_node_position(driving_from)
	for i in [NPC1, NPC2]:
		_blips[i].active = false
		_blips[i].clear_path()
	if follow_mode == FOLLOW_NONE:
		var tb := _timeblock()
		var two_men := get_nv_count.is_valid() and int(get_nv_count.call("TWO_MEN", "FOLLOW")) > 0
		var estelle := is_actor_at.is_valid() and bool(is_actor_at.call("ESTELLE", "MAP"))
		var buttons := {}
		for id in _buttons:
			buttons[id] = _buttons[id].enabled
		var routes := idle_routes(tb, buttons, two_men, estelle)
		for i in mini(routes.size(), 2):
			var npc: Blip = _blips[i]
			npc.active = true
			npc.color = routes[i].color
			for n in routes[i].path:
				npc.add_path_node(n)
			npc.loop = true
		return
	var route := follow_route(follow_mode, driving_from)
	if route.is_empty():
		return
	set_buttons_interactive(false)
	ego.blink = false   # gengine's choice: no blinking while following
	var npc: Blip = _blips[NPC1]
	npc.active = true
	npc.color = route.color
	for n in route.path:
		npc.add_path_node(n)
	var mode := follow_mode
	npc.on_complete = func() -> void: _on_follow_done(mode)
	npc.skip_to_path_node(driving_from)
	ego.follow = npc

func _on_follow_done(mode: int) -> void:
	set_buttons_interactive(true)
	_blips[EGO].blink = true
	match mode:
		FOLLOW_BUTHANE:
			# GK3.exe FUN_00480a1c: IncNounVerbCount("Buthane", "Follow") at the chase end.
			if inc_nv_count.is_valid():
				inc_nv_count.call("BUTHANE", "FOLLOW")
			_set_button_enabled("CSD", true)
			_set_button_enabled("LHM", true)
			_sheep("wait StartDialogue(\"2196L3WL71\", 1)")
			if set_actor_location.is_valid():
				set_actor_location.call("BUTHANE", "CSD")
		FOLLOW_WILKES:
			if inc_nv_count.is_valid():
				inc_nv_count.call("WILKES", "FOLLOW")
			_set_button_enabled("LER", true)
			_sheep("wait StartDialogue(\"2196L3WLM1\", 1)")
			if set_actor_location.is_valid():
				set_actor_location.call("WILKES", "LER")
		FOLLOW_LADY_HOWARD:
			# "They're just driving around the valley": back where we started.
			var from := driving_from
			_sheep("wait StartDialogue(\"21A6L3WLX1\", 1)", func() -> void: exit_to(from))
		FOLLOW_JAMES_MEN:
			_sheep("wait StartDialogue(\"21F6L3WBH1\", 1)")
		FOLLOW_ESTELLE:
			_set_button_enabled("WOD", true)
			_sheep("wait StartDialogue(\"21K6L3WJI1\", 1)")
			if set_actor_location.is_valid():
				set_actor_location.call("ESTELLE", "WOD")

func _sheep(source: String, done := Callable()) -> void:
	if run_sheep.is_valid():
		run_sheep.call(source, done)
	elif done.is_valid():
		done.call()

# A location button (gengine OnLocationButtonPressed).
func press_location(code: String) -> void:
	if not _showing or not _interactive:
		return
	var tb := _timeblock()
	# Grace won't go to the train station on day 3.
	if code == "TR1" and (_tb_is(tb, "307A") or _tb_is(tb, "312P")):
		_sheep("wait StartDialogue(\"21LP362PF1\", 1)")
		return
	if play_sound.is_valid():
		play_sound.call("MAPBUTTON.WAV")
	# No going to Larry's at 106P / 202A.
	if code == "LHE" and (_tb_is(tb, "106P") or _tb_is(tb, "202A")):
		_sheep("wait StartDialogue(\"21F4F625S1\", 1)")
		return
	var dest := destination_for(code, tb)
	if int(dest.bike) >= 0 and set_game_variable.is_valid():
		set_game_variable.call("BikeLocation", int(dest.bike))
	exit_to(str(dest.location))

# Leave to a location; the host loads it and then calls close() (gengine ExitToLocation).
func exit_to(location: String) -> void:
	location_chosen.emit(location)

# Back to where we came from (gengine Cancel).
func cancel() -> void:
	if _showing and _interactive:
		exit_to(driving_from if driving_from != "" else "MOP")

# Blinks a location's button 10 times (gengine FlashLocation).
func flash_location(code: String) -> void:
	for id in _buttons:
		if id == code.to_upper() or str(_buttons[id].code) == code.to_upper():
			var first := _flashing.is_empty()
			_flashing.append(_buttons[id])
			if first:
				_flash_timer = FLASH_INTERVAL
				_flash_count = FLASH_COUNT
				_flash_on = true
			(_buttons[id].button as TextureButton).texture_normal = _buttons[id].hover if _flash_on else _buttons[id].up
			return

func advance(delta: float) -> void:
	if not _showing:
		return
	for b in _blips:
		if b.active:
			b.update(delta)
	if _flash_timer > 0.0:
		_flash_timer -= delta
		if _flash_timer <= 0.0:
			_flash_on = not _flash_on
			_flash_count -= 1
			if _flash_count <= 0:
				_flash_on = false
			else:
				_flash_timer = FLASH_INTERVAL
			for entry in _flashing:
				(entry.button as TextureButton).texture_normal = entry.hover if _flash_on else entry.up
			if _flash_count <= 0:
				_flashing.clear()
	_sync_blips()

func _process(delta: float) -> void:
	advance(delta)
	_update_hover()

# FUN_0047dedc. Only visible, enabled buttons count (btn[2]); while the map is
# busy (follow mode: buttons inactive) the exe leaves the cursor alone.
func _hovered_button() -> String:
	var control := get_viewport().gui_get_hovered_control()
	for id in _buttons:
		var entry: Dictionary = _buttons[id]
		if entry.button == control and bool(entry.enabled):
			return id
	return ""

func _update_hover() -> void:
	if not _showing or not _interactive:
		_hovered = ""
		return
	var hovered := _hovered_button()
	var step := hover_step(hovered, _hovered)
	_hovered = hovered
	if set_cursor.is_valid():
		set_cursor.call("" if step.cursor == "C_POINT" else str(step.cursor))
	if step.swoosh and play_sound.is_valid():
		play_sound.call("MAPSWOOSH.WAV")

func _sync_blips() -> void:
	for i in _blips.size():
		var b: Blip = _blips[i]
		var dot: TextureRect = _blip_nodes[i]
		dot.visible = b.active and b.visible
		dot.modulate = b.color
		# The blip's top-left sits on the point (gengine anchors blips at the map's top-left).
		dot.position = b.position

# Not in gengine (it never calls Cancel): Esc / right click drives back.
func _unhandled_input(event: InputEvent) -> void:
	if _showing and event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		cancel()

func _gui_input(event: InputEvent) -> void:
	if _showing and event is InputEventMouseButton and event.pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_RIGHT:
		accept_event()
		cancel()
