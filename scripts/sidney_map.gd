extends RefCounted
class_name GK3SidneyMap

# GK3SidneyMap — the Analyze screen's map of the Rennes-le-Chateau region: the
# Le Serpent Rouge (LSR) chain from Aquarius to Sagittarius, ending at the site
# (MarkedTheSite). Ported from GK3.exe (analysis doc, "Sidney Analyze map"):
#
# - FUN_006384c0 shows the maps; FUN_00637091 runs START ANALYSIS on the points
#   (the sunrise line, the meridian and tomb lines, the temple walls, grid points
#   and divisions, the site, the serpent).
# - FUN_006393d7 is the drag handler of the little map (move / resize / rotate
#   the selected shape, or pan the big view); after every update the circle,
#   square and hexagram are checked against the solution and lock in place.
# - FUN_00639154 hover (point coordinates, cursors), FUN_0063b24f point entry
#   on the big map, FUN_00635b1e menu commands and dialogue callbacks
#   (0x33 MidTimeBlockChange soundtrack, 0x34 the site label, 9999 the shell).
# - FUN_00633d08 latitude/longitude, FUN_00639000 / FUN_0063908c "primitive of
#   a type near a position" (integer distance < 30).
#
# Positions are in big-map pixels (1368x1368, y down; the little map is a 1/4
# scale copy). gengine SidneyAnalyze_Map uses y up, so its constants are flipped.
# A circle's size is its radius, a square's its side length, both in big-map
# pixels; the exe keeps a hexagram's radius in little-map pixels. Angles are in
# degrees, clockwise on screen.

const MAP_SIZE := 1368.0
const NEAR := 30                       # FUN_00639000: (int) distance < 30
const SNAP := 29.0                     # shape centers: distance <= 29
const VIEW_SIZE := Vector2(271, 324)   # big map view
const BIG_POS := Vector2(9, 84)        # FUN_006384c0: window + (9, 84) / (289, 84)
const LITTLE_POS := Vector2(289, 84)
const EDGE := 10.0                     # shape edge pick distance (2.5 little-map px, gengine)
const HOVER := 4.0                     # point hover distance (gengine kHoverPointDist)

# Primitive types (exe order).
const GRID := 0
const RECT := 1
const CIRCLE := 2
const HEXAGRAM := 3
const LINE := 4
const SERPENT := 5
const SITE_TEXT := 6
const POINT := 7

# Map mode (FUN_00637091 / FUN_00635b1e).
const MODE_NONE := 0
const MODE_SHAPE := 2
const MODE_ANALYZED := 3
const MODE_ENTER := 4

# Solution points (exe immediates; gengine has them y-flipped).
const RLC := Vector2(267, 415)               # Rennes-le-Chateau
const CDB := Vector2(652, 307)               # Coume del Bray
const SUN_END := Vector2(1336, 120)          # sunrise line end
const COUSTAUSSA := Vector2(403, 273)
const BEZU := Vector2(300, 982)
const BUGARACH := Vector2(990, 1042)
const CENTER := Vector2(676, 672)            # circle / square / hexagram center
const CIRCLE_RADIUS := 485.0
const SQUARE_SIZE := 972.0
const SQUARE_ANGLE := 22.0
const HEXAGRAM_RADIUS := 121.0               # little-map pixels
const HEXAGRAM_ANGLE := 27.0
const SERRES := Vector2(808, 200)
const MERIDIAN := Vector2(896, 238)
const LERMITAGE := Vector2(676, 672)
const POUSSIN_TOMB := Vector2(936, 160)
const WALL_CORNERS := [Vector2(745, 174), Vector2(970, 266), Vector2(381, 1077), Vector2(606, 1168)]
const DIVISIONS := [Vector2(654, 401), Vector2(880, 491), Vector2(470, 852), Vector2(696, 944)]
const SITE := Vector2(812, 332)
const SERPENT_HEAD := Vector2(734, 2)
const SERPENT_TAIL := Vector2(875, 206)
const SERPENT_POINTS := [Vector2(766, 66), Vector2(801, 101), Vector2(838, 130), Vector2(876, 162), Vector2(898, 187)]
const SERPENT_POS := Vector2(723, 0)
const NEW_SHAPE_POS := Vector2(600, 600)

# Dialogue callbacks (FUN_00635b1e message ids).
const MSG_SOUNDTRACK := 0x33
const MSG_SITE := 0x34
const MSG_SHELL := 9999

const SHAPE_FILES := [[37, "ShapeTriangle"], [38, "ShapeCircle"], [39, "ShapeSquare"], [40, "ShapeHexagram"]]

var analyze: GK3SidneyAnalyze
var prims: Array = []          # { type, pos, size, angle, locked, size_locked, end, divisions }
var mode := MODE_NONE
var selected: Dictionary = {}  # a prim in prims (unlocked shape) or {}
var view_offset := Vector2(548, 522)   # big view top-left (map pixels)
var status := ""
var _status_timer := 0.0
var _grid_shape := false       # the pending grid fills the square
var _drag := 0                 # 0 none, 1 resize, 2 move, 3 rotate, 4 pan
var _drag_offset := Vector2.ZERO

var big_view: MapView
var little_view: MapView
var status_label: Label


# ---- Hooks through the Analyze screen ----

func _flag(name: String) -> bool:
	return analyze._flag(name)

func _set_on(name: String) -> void:
	analyze._set_on(name)

func _score(event: String) -> void:
	analyze._score(event)

func _t(key: String) -> String:
	return analyze._t(key)

func _note(key: String) -> void:
	analyze._message(key)

func _note_text(value: String) -> void:
	analyze.popup.reset()
	analyze.popup.set_text(value)
	analyze.popup.show_ok()

func _lsr() -> int:
	return int(analyze.get_var.call("LSRState")) if analyze.get_var.is_valid() else 0

func _grace_item(item: String, has: bool) -> void:
	if analyze.set_item.is_valid():
		analyze.set_item.call(item, has)

func _timeblock_index() -> int:
	var screen := analyze.screen
	if screen == null or not screen.get_timeblock.is_valid():
		return 0
	return GK3TimeblockRules.order_of(str(screen.get_timeblock.call())) + 1

# FUN_00649efd with a callback message (FUN_00635b1e handles 0x33 / 0x34; the
# shell handles 9999).
func _dialogue(id: String, lines := 1, message := 0) -> void:
	analyze.screen.run_dialogue(id, lines, func() -> void: _on_message(message))

func _on_message(message: int) -> void:
	match message:
		MSG_SOUNDTRACK:
			analyze.screen._sheep("PlaySoundtrack(\"MidTimeBlockChange\")")
		MSG_SITE:
			_site_text_popup()
		MSG_SHELL:
			analyze.screen.exit_by_message()

func set_status(value: String, seconds := 0.0) -> void:
	status = value
	_status_timer = seconds
	if status_label != null:
		status_label.text = value

func advance(delta: float) -> void:
	if _status_timer > 0.0:
		_status_timer -= delta
		if _status_timer <= 0.0:
			set_status("")


# ---- Primitives ----

func add(type: int, pos: Vector2, size := 0.0, angle := 0.0, locked := false) -> Dictionary:
	var p := { "type": type, "pos": pos, "size": size, "angle": angle, "locked": locked,
		"size_locked": false, "end": Vector2.ZERO, "divisions": 0 }
	prims.append(p)
	_redraw()
	return p

func add_line(a: Vector2, b: Vector2, locked := true) -> Dictionary:
	var p := add(LINE, a, 0.0, 0.0, locked)
	p.end = b
	return p

func remove(p: Dictionary) -> void:
	prims.erase(p)
	if p == selected:
		selected = {}
	_redraw()

func remove_unlocked(type: int) -> void:
	for p in prims.duplicate():
		if int(p.type) == type and not bool(p.locked):
			remove(p)

func of_type(type: int, locked := -1) -> Array:
	var out: Array = []
	for p in prims:
		if int(p.type) == type and (locked < 0 or bool(p.locked) == (locked == 1)):
			out.append(p)
	return out

static func _near(a: Vector2, b: Vector2) -> bool:
	return int(a.distance_to(b)) < NEAR

# FUN_00639000: the first primitive of a type and lock state near a position.
func find(type: int, locked: bool, pos: Vector2) -> Dictionary:
	for p in prims:
		if int(p.type) == type and bool(p.locked) == locked and _near(p.pos, pos):
			return p
	return {}

# FUN_0063908c: the same, either lock state.
func find_any(type: int, pos: Vector2) -> Dictionary:
	for p in prims:
		if int(p.type) == type and _near(p.pos, pos):
			return p
	return {}

func _lock_at(p: Dictionary, pos: Vector2) -> void:
	p.pos = pos
	p.locked = true
	_redraw()

func _redraw() -> void:
	if big_view != null:
		big_view.queue_redraw()
	if little_view != null:
		little_view.queue_redraw()

# The 81 points of the 8x8 grid on the square (static table built from the
# corners (407, 39), (1308, 403), (43, 940), step 1/8; [row i][column j]).
static func grid_point(i: int, j: int) -> Vector2:
	return Vector2(407 + int(j * 112.625 + i * -45.5), 39 + int(j * 45.5 + i * 112.625))


# ---- Latitude / longitude (FUN_00633d08) ----

static func lat_long_parts(pos: Vector2) -> Array:
	var lon := _f32(pos.x * 0.00010599415 + 2.241667)
	var lat := _f32(pos.y * -5.72617e-05 + 42.954166)
	var out: Array = []
	for v in [lon, lat]:
		var d := int(v)
		var m := int((v - d) * 60.0)
		var s := int(((v - d) * 60.0 - m) * 60.0)
		out.append_array([d, m, s])
	return out

static func _f32(v: float) -> float:
	var b := PackedFloat32Array([v])
	return b[0]

func lat_long_text(pos: Vector2) -> String:
	var fmt := _t("MapLatLongText").strip_edges()
	return GK3SidneyMap.c_format(fmt, lat_long_parts(pos))

# printf-style %d / %s substitution (ESIDNEY formats use C conventions).
static func c_format(fmt: String, args: Array) -> String:
	var out := ""
	var i := 0
	var n := 0
	while i < fmt.length():
		var c := fmt[i]
		if c == "%" and i + 1 < fmt.length() and fmt[i + 1] in ["d", "s"]:
			out += str(args[n]) if n < args.size() else ""
			n += 1
			i += 2
			continue
		out += c
		i += 1
	return out


# ---- Analyze (FUN_00637091) ----

func analyze_points() -> void:
	if mode == MODE_ENTER:
		mode = MODE_ANALYZED
	if mode == MODE_NONE:
		_note("MapNoPrimitiveNote")
		return
	# 1. Aquarius: Rennes-le-Chateau to Coume del Bray, the sunrise line.
	var rlc := find(POINT, false, RLC)
	var cdb := find(POINT, false, CDB)
	if not rlc.is_empty() and not cdb.is_empty():
		_note("MapLine1Note")
		_lock_at(rlc, RLC)
		_lock_at(cdb, CDB)
		add_line(SUN_END, RLC)
		if not _flag("PlacedSunriseLine"):
			_dialogue("02O3H2Z7F3")
		analyze.lsr_flag("Aquarius")
		_set_on("PlacedSunriseLine")
		_score("e_sidney_map_aquarius")
		return
	# 2. The three points of the circle without it.
	if not find_any(POINT, RLC).is_empty() and not find(POINT, false, COUSTAUSSA).is_empty() \
			and not find(POINT, false, BEZU).is_empty() and not find(POINT, false, BUGARACH).is_empty():
		_note("MapSeveralPossNote")
		return
	# 3. Serres to the meridian.
	var serres := find(POINT, false, SERRES)
	if not serres.is_empty():
		var meridian := find(POINT, false, MERIDIAN)
		if not meridian.is_empty():
			if _flag("PlacedSunriseLine") and _flag("LockedCircle"):
				_note("MapLine2Note")
				add_line(MERIDIAN, SERRES)
				_lock_at(serres, SERRES)
				_lock_at(meridian, MERIDIAN)
				if not _flag("PlacedMeridianLine"):
					_dialogue("02O3H2ZQB2")
				_set_on("PlacedMeridianLine")
				_score("e_sidney_map_serres")
			else:
				_note("MapLineDisallow")
			return
	# 4. L'Ermitage to Poussin's tomb.
	var lermitage := find(POINT, false, LERMITAGE)
	var tomb := find(POINT, false, POUSSIN_TOMB)
	if not lermitage.is_empty() and not tomb.is_empty():
		if _flag("PlacedSunriseLine") and _flag("LockedCircle"):
			_note("MapLine3Note")
			add_line(LERMITAGE, POUSSIN_TOMB)
			_lock_at(lermitage, LERMITAGE)
			_lock_at(tomb, POUSSIN_TOMB)
			if not _flag("PlacedTombLine"):
				_dialogue("02O3H2ZBY2", 1, MSG_SOUNDTRACK if _flag("UseCoordMCF") else 0)
			analyze.lsr_flag("Leo")
			_set_on("PlacedTombLine")
			_score("e_sidney_map_poussin")
		else:
			_note("MapLineDisallow")
		return
	# 5. On the grid: the temple walls, then its divisions and the site.
	if _flag("PlacedGrid") and not _flag("PlacedTempleDivisions"):
		if _temple_step():
			return
	# 6. The serpent.
	var head := find(POINT, false, SERPENT_HEAD)
	var tail := find(POINT, false, SERPENT_TAIL)
	if not head.is_empty() and not tail.is_empty():
		var body: Array = []
		for pos in SERPENT_POINTS:
			var p := find(POINT, false, pos)
			if not p.is_empty():
				body.append(p)
		if not body.is_empty():
			if _lsr() < 11:
				_dialogue("02O0I27NG1")
				mode = MODE_NONE
				remove_unlocked(POINT)
				return
			_note("MapLine4Note")
			add(SERPENT, SERPENT_POS, 0.0, 0.0, true)
			for p in [head, tail] + body:
				p.locked = true
			remove_unlocked(POINT)
			if not _flag("PlacedSerpent"):
				_dialogue("0273H2ZRS2")
			analyze.lsr_flag("Sagittarius")
			_set_on("PlacedSerpent")
			_score("e_sidney_map_saggittarius")
			return
	# 7. Nothing found.
	if not of_type(CIRCLE, 0).is_empty():
		_note("CirclePointsNote")
	else:
		_note("MapIndeterminateNote")

# Step 5 of FUN_00637091; true when it handled the analysis.
func _temple_step() -> bool:
	if not _flag("PlacedWalls"):
		var corners: Array = []
		for pos in WALL_CORNERS:
			var p := find(POINT, false, pos)
			if p.is_empty():
				return _connect_grid_points()
			corners.append(p)
		_note("MapRectNote")
		for k in 4:
			_lock_at(corners[k], WALL_CORNERS[k])
		for pair in [[0, 1], [1, 3], [3, 2], [2, 0]]:
			add_line(WALL_CORNERS[pair[0]], WALL_CORNERS[pair[1]])
		_dialogue("02O3H2ZKI2")
		analyze.lsr_flag("Virgo")
		_set_on("PlacedWalls")
		_score("e_sidney_map_virgo")
		return true
	if _flag("OpenedTempleDiagram"):
		for i in 9:
			for j in 9:
				if find(POINT, false, grid_point(i, j)).is_empty():
					continue
				if not _flag("LockedHexagram"):
					_dialogue("0213H2ZR81")
					mode = MODE_NONE
					remove_unlocked(POINT)
					return true
				var divisions: Array = []
				for pos in DIVISIONS:
					var d := find(POINT, false, pos)
					if not d.is_empty():
						divisions.append(d)
				if divisions.size() == 4:
					for k in 4:
						_lock_at(divisions[k], DIVISIONS[k])
					add_line(DIVISIONS[0], DIVISIONS[1])
					add_line(DIVISIONS[2], DIVISIONS[3])
					_score("e_sidney_map_temple")
					if not _flag("PlacedTempleDivisions"):
						_set_on("PlacedTempleDivisions")
						_dialogue("02O3H2ZR82")
					var site := find(POINT, false, SITE)
					if not site.is_empty():
						_mark_site(site, "02O3H2ZR84", 1)
					return true
				return _connect_grid_points()
	return _connect_grid_points()

# LAB_006377e8: unlocked lines go; free points on grid points snap to them and
# join the next such grid point down the column and along the row.
func _connect_grid_points() -> bool:
	remove_unlocked(LINE)
	var on: Dictionary = {}
	for i in 9:
		for j in 9:
			var p := find(POINT, false, grid_point(i, j))
			if not p.is_empty():
				p.pos = grid_point(i, j)
				on[Vector2i(i, j)] = true
	var drew := false
	for i in 9:
		for j in 9:
			if not on.has(Vector2i(i, j)):
				continue
			for i2 in range(i + 1, 9):
				if on.has(Vector2i(i2, j)):
					add_line(grid_point(i, j), grid_point(i2, j), false)
					drew = true
					break
			for j2 in range(j + 1, 9):
				if on.has(Vector2i(i, j2)):
					add_line(grid_point(i, j), grid_point(i, j2), false)
					drew = true
					break
	if drew:
		_note("MapGridPointsNote")
	return drew

# Scorpio: the site point (from the analysis or point entry).
func _mark_site(p: Dictionary, dialogue_id: String, lines: int) -> void:
	_dialogue(dialogue_id, lines, MSG_SITE)
	_lock_at(p, SITE)
	_grace_item("Grace_Coordinate_Paper_1", false)
	_grace_item("Grace_Coordinate_Paper_2", false)
	_grace_item("Grace_Coordinate_Paper_3", true)
	_set_on("MarkedTheSite")
	_score("e_sidney_map_scorpio")
	analyze.lsr_flag("Scorpio")

# Message 0x34: the "add text label" popup types SiteText; OK (0x35) adds the
# label at the site.
func _site_text_popup() -> void:
	analyze.screen.show_input_popup(_t("SiteTextTitle"), _t("SiteTextPrompt"), _t("SiteText"), func() -> void:
		if of_type(SITE_TEXT).is_empty():
			add(SITE_TEXT, SITE, 0.0, 0.0, true))


# ---- Point entry (FUN_0063b24f) and hover (FUN_00639154) ----

func enter_point(pos: Vector2) -> void:
	if mode != MODE_ENTER:
		return
	var tb := _timeblock_index()
	if tb == 12 and _flag("LockedHexagram"):
		_reset_entry("2G1SV621N1")
		return
	if tb == 14 and _lsr() > 11:
		_reset_entry("1072W0LAX1")
		return
	var p := add(POINT, pos.floor())
	set_status(GK3SidneyMap.c_format(_t("MapEnterPointNote"), [lat_long_text(p.pos)]))
	if _flag("PlacedTempleDivisions") and not _flag("MarkedTheSite") and _near(p.pos, SITE):
		_mark_site(p, "02O8O2ZRA1", 2)

func _reset_entry(dialogue_id: String) -> void:
	_dialogue(dialogue_id)
	mode = MODE_NONE
	remove_unlocked(POINT)

func hover_big(pos: Vector2) -> void:
	for p in prims:
		if int(p.type) == POINT and (p.pos as Vector2).distance_to(pos) < HOVER:
			set_status(GK3SidneyMap.c_format(_t("MapHoverPointNote"), [lat_long_text(p.pos)]))
			return


# ---- Shapes on the little map (FUN_006393d7 drag handler) ----

# 0 none, 1 resize, 2 move, 3 rotate: what dragging at pos does to a shape.
func shape_region(p: Dictionary, pos: Vector2) -> int:
	var c: Vector2 = p.pos
	match int(p.type):
		CIRCLE:
			var d := c.distance_to(pos)
			if absf(d - float(p.size)) < EDGE:
				return 1
			return 2 if d < float(p.size) else 0
		RECT:
			var local := (pos - c).rotated(-deg_to_rad(float(p.angle)))
			var half := float(p.size) / 2.0
			var m := maxf(absf(local.x), absf(local.y))
			if absf(m - half) < EDGE:
				return 0 if bool(p.size_locked) else 1
			if m < half:
				return 0 if bool(p.size_locked) else 2
			return 3
		HEXAGRAM:
			for seg in hexagram_segments(p):
				if Geometry2D.get_closest_point_to_segment(pos, seg[0], seg[1]).distance_to(pos) < EDGE:
					return 1
			return 2 if c.distance_to(pos) < float(p.size) * 4.0 else 3
	return 0

func _shape_hit(p: Dictionary, pos: Vector2) -> bool:
	var c: Vector2 = p.pos
	match int(p.type):
		CIRCLE:
			return absf(c.distance_to(pos) - float(p.size)) < EDGE
		RECT:
			var local := (pos - c).rotated(-deg_to_rad(float(p.angle)))
			return absf(maxf(absf(local.x), absf(local.y)) - float(p.size) / 2.0) < EDGE
		HEXAGRAM:
			for seg in hexagram_segments(p):
				if Geometry2D.get_closest_point_to_segment(pos, seg[0], seg[1]).distance_to(pos) < EDGE:
					return true
	return false

func press_little(pos: Vector2) -> void:
	_drag = 0
	if not selected.is_empty():
		_drag = shape_region(selected, pos)
		if _drag == 2:
			_drag_offset = (selected.pos as Vector2) - pos
	if _drag == 0:
		for p in prims:
			if int(p.type) in [CIRCLE, RECT, HEXAGRAM] and not bool(p.locked) and _shape_hit(p, pos):
				if p != selected:
					selected = p
					_redraw()
					return
		_drag = 4
		pan_to(pos)

func drag_little(pos: Vector2, prev: Vector2) -> void:
	if _drag == 4:
		pan_to(pos)
		return
	if selected.is_empty() or bool(selected.locked) or _drag == 0:
		return
	var p := selected
	var c: Vector2 = p.pos
	match _drag:
		2:
			p.pos = (pos + _drag_offset).floor()
		1:
			var ratio := c.distance_to(pos) / maxf(c.distance_to(prev), 1.0)
			match int(p.type):
				CIRCLE:
					p.size = float(_clamp_size(int(float(p.size) * ratio), 684))
				HEXAGRAM:
					p.size = float(_clamp_size(int(float(p.size) * ratio), 171))
				RECT:
					if not bool(p.size_locked):
						p.size = float(_clamp_size(int(float(p.size) * ratio), 1368))
		3:
			if int(p.type) != CIRCLE:
				var delta := rad_to_deg(wrapf((pos - c).angle() - (prev - c).angle(), -PI, PI))
				p.angle = fposmod(float(p.angle) + delta, 360.0)
	_redraw()
	check_shape(p)

static func _clamp_size(v: int, max_size: int) -> int:
	return 1 if v < 2 else mini(v, max_size)

func release_little() -> void:
	_drag = 0

# FUN_0063b169: center the big view on a map position.
func pan_to(pos: Vector2) -> void:
	view_offset = (pos - VIEW_SIZE / 2.0).floor().clamp(Vector2.ZERO, Vector2(MAP_SIZE, MAP_SIZE) - VIEW_SIZE)
	_redraw()

# The snap checks after each drag update (FUN_006393d7).
func check_shape(p: Dictionary) -> void:
	if bool(p.locked):
		return
	var c: Vector2 = p.pos
	match int(p.type):
		RECT:
			if absf(float(p.size) - SQUARE_SIZE) > 39.0 or c.distance_to(CENTER) > SNAP:
				return
			if _flag("PlacedMeridianLine"):
				var a := fmod(float(p.angle), 90.0)
				if a <= 0.0:
					a += 90.0
				if absf(a - SQUARE_ANGLE) < 5.0:
					p.pos = CENTER
					p.size = SQUARE_SIZE
					p.angle = SQUARE_ANGLE
					p.locked = true
					_deselect()
					_dialogue("02O7E2ZQB1", 1, MSG_SOUNDTRACK)
					analyze.lsr_flag("Taurus")
					_set_on("LockedSquare")
					_score("e_sidney_map_taurus")
					return
			if not _flag("SizedSquare"):
				_dialogue("02O7E2ZIS1")
				p.pos = CENTER
				p.size = SQUARE_SIZE
				p.size_locked = true
				_drag = 0
				analyze.lsr_flag("Aries")
				_set_on("SizedSquare")
				_score("e_sidney_map_aries")
				for other in of_type(RECT, 0):
					if other != p:
						remove(other)
				_redraw()
		CIRCLE:
			if find_any(POINT, RLC).is_empty() or c.distance_to(CENTER) > SNAP or absf(float(p.size) - CIRCLE_RADIUS) > 39.0:
				return
			var points: Array = []
			for pos in [COUSTAUSSA, BEZU, BUGARACH]:
				var q := find(POINT, false, pos)
				if q.is_empty():
					return
				points.append(q)
			_note_text(GK3SidneyMap.c_format(_t("MapCircleConfirmNote"), [lat_long_text(CENTER)]))
			p.pos = CENTER
			p.size = CIRCLE_RADIUS
			p.locked = true
			_deselect()
			var targets := [COUSTAUSSA, BEZU, BUGARACH]
			for k in 3:
				_lock_at(points[k], targets[k])
			remove_unlocked(POINT)
			_dialogue("02OAG2ZJU2", 2, MSG_SOUNDTRACK)
			analyze.lsr_flag("Pisces")
			_set_on("LockedCircle")
			_score("e_sidney_map_circle")
			_grace_item("Grace_Coordinate_Paper_1", true)
			_grace_item("Grace_Coordinate_Paper_2", false)
			_grace_item("Grace_Coordinate_Paper_3", false)
			remove_unlocked(CIRCLE)
		HEXAGRAM:
			if c.distance_to(CENTER) > SNAP or absf(fmod(float(p.angle), 60.0) - HEXAGRAM_ANGLE) > 4.0 \
					or absf(float(p.size) - HEXAGRAM_RADIUS) > 4.0:
				return
			p.pos = CENTER
			p.size = HEXAGRAM_RADIUS
			p.angle = HEXAGRAM_ANGLE
			p.locked = true
			_deselect()
			if _flag("TempleFloorplan") and analyze.noun_verb_count.is_valid() \
					and int(analyze.noun_verb_count.call("GRACE", "COORDINATE_FIXING_DEVICE")) > 0:
				_dialogue("02O1K2ZC73", 2, MSG_SHELL)
			else:
				_note("MapShapeLockNote")
				_dialogue("02O1K2ZC73", 2)
			analyze.lsr_flag("Libra")
			_set_on("LockedHexagram")
			_score("e_sidney_map_libra")
			_grace_item("Grace_Coordinate_Paper_1", false)
			_grace_item("Grace_Coordinate_Paper_2", true)
			remove_unlocked(HEXAGRAM)
	_redraw()

func _deselect() -> void:
	selected = {}
	_drag = 0

func hexagram_segments(p: Dictionary) -> Array:
	var segs: Array = []
	var r := float(p.size) * 4.0
	for t in 2:
		var pts: Array = []
		for k in 3:
			pts.append((p.pos as Vector2) + Vector2.RIGHT.rotated(deg_to_rad(float(p.angle) + t * 60.0 + k * 120.0)) * r)
		for k in 3:
			segs.append([pts[k], pts[(k + 1) % 3]])
	return segs

static func square_corners(center: Vector2, size: float, angle: float) -> PackedVector2Array:
	var h := size / 2.0
	var out := PackedVector2Array()
	for v in [Vector2(-h, -h), Vector2(h, -h), Vector2(h, h), Vector2(-h, h)]:
		out.append(center + (v as Vector2).rotated(deg_to_rad(angle)))
	return out


# ---- Menu commands (FUN_00635b1e) ----

func has_shapes() -> bool:
	var files := analyze.files
	if files == null:
		return false
	for s in SHAPE_FILES:
		if files.has_file(int(s[0])):
			return true
	return false

func use_shape() -> void:
	var names: Array = []
	var keys: Array = []
	for s in SHAPE_FILES:
		if analyze.files != null and analyze.files.has_file(int(s[0])):
			names.append(_t(str(s[1])))
			keys.append(str(s[1]))
	if names.is_empty():
		return
	analyze.screen.show_list(_t("ShapeList"), names, func(i: int) -> void: use_shape_named(keys[i]))

func use_shape_named(key: String) -> void:
	match key:
		"ShapeCircle":
			if not _flag("PlacedSunriseLine"):
				_dialogue("02O0I27NG1")
				return
			if _flag("LockedCircle"):
				_dialogue("02O0I27731")
				return
			selected = add(CIRCLE, NEW_SHAPE_POS, 200.0)
			if of_type(POINT, 0).is_empty():
				_note("CirclePointsNote")
		"ShapeSquare":
			if not _flag("LockedCircle"):
				_dialogue("02O0I27NG1")
				return
			if _flag("SizedSquare"):
				_dialogue("02O0I27731")
				return
			selected = add(RECT, NEW_SHAPE_POS, 400.0)
		"ShapeHexagram":
			if _lsr() <= 7:
				_dialogue("02O0I27NG1")
				return
			if not _flag("PlacedWalls"):
				_dialogue("02O1K2ZIM1")
				return
			if _flag("LockedHexagram"):
				_dialogue("02O0I27731")
				return
			selected = add(HEXAGRAM, NEW_SHAPE_POS, 100.0)
		_:
			_dialogue("02O0I27NG1")
			return
	mode = MODE_SHAPE
	_redraw()

func erase_shape() -> void:
	if selected.is_empty():
		_note("NoShapeNote")
		return
	if int(selected.type) == RECT and _flag("SizedSquare"):
		_dialogue("02O0I27LN1")
		return
	remove(selected)
	_note("ShapeErasedNote")

func enter_points() -> void:
	if analyze.has_item.is_valid() and bool(analyze.has_item.call("Church_Pamphlet")) and bool(analyze.has_item.call("LSR")):
		mode = MODE_ENTER
		set_status(_t("EnterPointsNote"), 5.0)
	else:
		_dialogue("02O8O2ZPI1")

func clear_points() -> void:
	mode = MODE_NONE
	remove_unlocked(POINT)
	remove_unlocked(LINE)

func draw_grid() -> void:
	if _flag("PlacedGrid"):
		_dialogue("02O0I27731")
		return
	if not of_type(GRID).is_empty():
		_note("GridDispNote")
		return
	analyze.screen.show_list(_t("GridList"), [_t("GridFillScreen"), _t("GridFillShape"), _t("GridCancel")], grid_fill_chosen)

func grid_fill_chosen(i: int) -> void:
	if i == 0:
		_grid_shape = false
		add(GRID, Vector2(684, 684), MAP_SIZE)
	elif i == 1:
		if not _flag("LockedSquare"):
			_dialogue("02OD32ZNF1")
			return
		_grid_shape = true
		add(GRID, CENTER, SQUARE_SIZE, SQUARE_ANGLE, true)
	else:
		return
	var sizes: Array = []
	for key in ["Grid2", "Grid4", "Grid8", "Grid12", "Grid16", "GridCancel"]:
		sizes.append(_t(key))
	analyze.screen.show_list(_t("GridList"), sizes, grid_size_chosen)

func grid_size_chosen(i: int) -> void:
	var grids := of_type(GRID)
	if grids.is_empty():
		return
	var g: Dictionary = grids[0]
	if i < 0 or i >= 5:
		remove(g)
		return
	g.divisions = [2, 4, 8, 12, 16][i]
	if _grid_shape and int(g.divisions) == 8:
		_dialogue("02OCL2ZJL1", 1, MSG_SHELL)
		analyze.lsr_flag("Gemini")
		analyze.lsr_flag("Cancer")
		_set_on("PlacedGrid")
		_score("e_sidney_map_gemini")
	elif not _grid_shape:
		_dialogue("02O0I27GT1")
	else:
		g.locked = false
		_dialogue("02OD32ZGW1")
	_redraw()

func erase_grid() -> void:
	if _flag("PlacedGrid"):
		_dialogue("02OD32Z931")
		return
	var grids := of_type(GRID)
	if grids.is_empty():
		_note("NoGridEraseNote")
	else:
		for g in grids:
			remove(g)


# ---- State ----

func get_state() -> Dictionary:
	var out: Array = []
	for p in prims:
		out.append({ "type": p.type, "pos": [p.pos.x, p.pos.y], "size": p.size, "angle": p.angle,
			"locked": p.locked, "size_locked": p.size_locked, "end": [p.end.x, p.end.y], "divisions": p.divisions })
	return { "prims": out, "mode": mode, "view": [view_offset.x, view_offset.y] }

func set_state(saved: Dictionary) -> void:
	prims.clear()
	selected = {}
	for d in saved.get("prims", []):
		var pos: Array = d.get("pos", [0, 0])
		var end: Array = d.get("end", [0, 0])
		prims.append({ "type": int(d.get("type", POINT)), "pos": Vector2(float(pos[0]), float(pos[1])),
			"size": float(d.get("size", 0.0)), "angle": float(d.get("angle", 0.0)), "locked": bool(d.get("locked", false)),
			"size_locked": bool(d.get("size_locked", false)), "end": Vector2(float(end[0]), float(end[1])),
			"divisions": int(d.get("divisions", 0)) })
	mode = int(saved.get("mode", MODE_NONE))
	var v: Array = saved.get("view", [548, 522])
	view_offset = Vector2(float(v[0]), float(v[1]))
	_redraw()

# Saves from before the map existed: rebuild the locked features from the flags.
func rebuild_from_flags() -> void:
	if not prims.is_empty():
		return
	if _flag("PlacedSunriseLine"):
		add(POINT, RLC, 0.0, 0.0, true)
		add(POINT, CDB, 0.0, 0.0, true)
		add_line(SUN_END, RLC)
	if _flag("LockedCircle"):
		add(CIRCLE, CENTER, CIRCLE_RADIUS, 0.0, true)
		for pos in [COUSTAUSSA, BEZU, BUGARACH]:
			add(POINT, pos, 0.0, 0.0, true)
	if _flag("SizedSquare"):
		var sq := add(RECT, CENTER, SQUARE_SIZE, SQUARE_ANGLE if _flag("LockedSquare") else 0.0, _flag("LockedSquare"))
		sq.size_locked = true
	if _flag("PlacedMeridianLine"):
		add(POINT, SERRES, 0.0, 0.0, true)
		add(POINT, MERIDIAN, 0.0, 0.0, true)
		add_line(MERIDIAN, SERRES)
	if _flag("PlacedTombLine"):
		add(POINT, LERMITAGE, 0.0, 0.0, true)
		add(POINT, POUSSIN_TOMB, 0.0, 0.0, true)
		add_line(LERMITAGE, POUSSIN_TOMB)
	if _flag("PlacedGrid"):
		var g := add(GRID, CENTER, SQUARE_SIZE, SQUARE_ANGLE, true)
		g.divisions = 8
	if _flag("PlacedWalls"):
		for k in 4:
			add(POINT, WALL_CORNERS[k], 0.0, 0.0, true)
		for pair in [[0, 1], [1, 3], [3, 2], [2, 0]]:
			add_line(WALL_CORNERS[pair[0]], WALL_CORNERS[pair[1]])
	if _flag("LockedHexagram"):
		add(HEXAGRAM, CENTER, HEXAGRAM_RADIUS, HEXAGRAM_ANGLE, true)
	if _flag("PlacedTempleDivisions"):
		for pos in DIVISIONS:
			add(POINT, pos, 0.0, 0.0, true)
		add_line(DIVISIONS[0], DIVISIONS[1])
		add_line(DIVISIONS[2], DIVISIONS[3])
	if _flag("MarkedTheSite"):
		add(POINT, SITE, 0.0, 0.0, true)
		add(SITE_TEXT, SITE, 0.0, 0.0, true)
	if _flag("PlacedSerpent"):
		add(SERPENT, SERPENT_POS, 0.0, 0.0, true)
		for pos in [SERPENT_HEAD, SERPENT_TAIL] + SERPENT_POINTS:
			add(POINT, pos, 0.0, 0.0, true)


# ---- Views ----

func build(parent: Control) -> void:
	if big_view != null:
		return
	big_view = MapView.new(self, true)
	big_view.position = BIG_POS
	big_view.size = VIEW_SIZE
	parent.add_child(big_view)
	little_view = MapView.new(self, false)
	little_view.position = LITTLE_POS
	little_view.size = Vector2(MAP_SIZE, MAP_SIZE) / 4.0
	parent.add_child(little_view)
	status_label = analyze.screen.make_label(parent, status, "SID_TEXT_14", Vector2(BIG_POS.x, LITTLE_POS.y + MAP_SIZE / 4.0 + 4.0), Vector2(560, 16))
	set_visible(false)

func set_visible(on: bool) -> void:
	for c in [big_view, little_view, status_label]:
		if c != null:
			(c as CanvasItem).visible = on
	if on:
		_redraw()

# The big map (a 271x324 window on the 1368x1368 map) or the little map (all
# of it at 1/4). Colors after gengine MapView: shapes green, locked blue, lines
# black, grids gray when locked, the selected shape black on the little map.
class MapView:
	extends Control
	var map: GK3SidneyMap
	var zoomed_in := true
	var _pressed := false
	var _last := Vector2.ZERO

	func _init(owner_map: GK3SidneyMap, big: bool) -> void:
		map = owner_map
		zoomed_in = big
		clip_contents = true
		mouse_filter = Control.MOUSE_FILTER_STOP

	func to_map(local: Vector2) -> Vector2:
		return local + map.view_offset if zoomed_in else local * 4.0

	func _from_map(pos: Vector2) -> Vector2:
		return pos - map.view_offset if zoomed_in else pos / 4.0

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			var pos := to_map((event as InputEventMouseButton).position)
			if event.pressed:
				accept_event()
				if zoomed_in:
					map.enter_point(pos)
				else:
					_pressed = true
					_last = pos
					map.press_little(pos)
			elif not zoomed_in:
				_pressed = false
				map.release_little()
		elif event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_RIGHT and event.pressed:
			if not zoomed_in and not map.selected.is_empty():
				map._deselect()
				map._redraw()
		elif event is InputEventMouseMotion:
			var pos := to_map((event as InputEventMouseMotion).position)
			if zoomed_in:
				map.hover_big(pos)
			elif _pressed:
				map.drag_little(pos, _last)
				_last = pos
			_update_cursor(pos)

	func _update_cursor(pos: Vector2) -> void:
		var shape := Control.CURSOR_ARROW
		if not zoomed_in and not map.selected.is_empty():
			var region := map._drag if _pressed else map.shape_region(map.selected, pos)
			match region:
				1:
					shape = Control.CURSOR_FDIAGSIZE
				2:
					shape = Control.CURSOR_MOVE
				3:
					shape = Control.CURSOR_CROSS
		mouse_default_cursor_shape = shape

	func _draw() -> void:
		var screen := map.analyze.screen
		var tex := screen.texture("SIDNEYBIGMAP" if zoomed_in else "SIDNEYLITTLEMAP") if screen != null else null
		if tex != null:
			if zoomed_in:
				draw_texture_rect_region(tex, Rect2(Vector2.ZERO, size), Rect2(map.view_offset, size))
			else:
				draw_texture_rect(tex, Rect2(Vector2.ZERO, size), false)
		else:
			draw_rect(Rect2(Vector2.ZERO, size), Color(0.1, 0.1, 0.1))
		var s := 1.0 if zoomed_in else 0.25
		var alpha := 192.0 / 255.0 if zoomed_in else 1.0
		var green := Color(0, 1, 0, alpha)
		var blue := Color(0, 0, 1, alpha)
		var black := Color(0, 0, 0, alpha)
		var gray := Color(0.5, 0.5, 0.5, alpha)
		for p in map.prims:
			var color := blue if bool(p.locked) else green
			if not zoomed_in and p == map.selected:
				color = black
			var c := _from_map(p.pos)
			match int(p.type):
				GK3SidneyMap.POINT:
					var r := 2.0 if zoomed_in else 1.0
					draw_rect(Rect2(c - Vector2(r, r), Vector2(r, r) * 2.0), color)
				GK3SidneyMap.LINE:
					draw_line(c, _from_map(p.end), black, 1.0)
				GK3SidneyMap.CIRCLE:
					draw_arc(c, float(p.size) * s, 0.0, TAU, 96 if zoomed_in else 48, color, 1.0)
				GK3SidneyMap.RECT:
					var pts := GK3SidneyMap.square_corners(c, float(p.size) * s, float(p.angle))
					pts.append(pts[0])
					draw_polyline(pts, color, 1.0)
				GK3SidneyMap.HEXAGRAM:
					for seg in map.hexagram_segments(p):
						draw_line(_from_map(seg[0]), _from_map(seg[1]), color, 1.0)
				GK3SidneyMap.GRID:
					_draw_grid(p, c, s, gray if bool(p.locked) else green)
				GK3SidneyMap.SERPENT:
					var serpent := screen.texture("SERPENT" if zoomed_in else "SERPLITMAP") if screen != null else null
					if serpent != null:
						draw_texture(serpent, c.floor())
				GK3SidneyMap.SITE_TEXT:
					if screen != null:
						var the := screen.texture("MAPLG_THE" if zoomed_in else "MAPSM_THE")
						var site := screen.texture("MAPLG_SITE" if zoomed_in else "MAPSM_SITE")
						var label_alpha := Color(1, 1, 1, 0.5 if zoomed_in else 1.0)
						if the != null:
							draw_texture(the, c + (Vector2(-8, -39) if zoomed_in else Vector2(-5, -14)), label_alpha)
						if site != null:
							draw_texture(site, c + (Vector2(-35, 15) if zoomed_in else Vector2(-12, 4)), label_alpha)

	func _draw_grid(p: Dictionary, c: Vector2, s: float, color: Color) -> void:
		var n := maxi(1, int(p.divisions))
		var corners := GK3SidneyMap.square_corners(c, float(p.size) * s, float(p.angle))
		for k in n + 1:
			var t := float(k) / n
			draw_line(corners[0].lerp(corners[3], t), corners[1].lerp(corners[2], t), color, 1.0)
			draw_line(corners[0].lerp(corners[1], t), corners[3].lerp(corners[2], t), color, 1.0)
