extends SceneTree

# Checks for scripts/sidney_map.gd (GK3SidneyMap; GK3.exe FUN_00637091 map
# analysis, FUN_006393d7 shape drag + snaps, FUN_0063b24f point entry,
# FUN_00635b1e menu commands / callbacks, FUN_00633d08 lat/long, FUN_0064a616
# LSRState) and the message-9999 shell exit (0x631935).
# Run with: godot --headless --path <project> --script res://tests/test_sidney_map.gd

var checks := 0
var failures := 0
var log: Array = []
var state := {}
var timeblock := "310P"
var items := {}

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test()
	print("sidney_map tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

const TEXT := {
	"MapLatLongText": "%d deg %d'%d\" long  %d deg %d'%d\" lat ",
	"MapEnterPointNote": "Point entered at %s.",
	"MapHoverPointNote": "Point at %s.",
	"MapCircleConfirmNote": "Circle center: %s.",
}

func _make() -> GK3SidneyScreen:
	var s := GK3SidneyScreen.new()
	s.files = GK3SidneyFiles.new()
	s.text_lookup = func(_section: String, key: String) -> String: return str(TEXT.get(key, key))
	s.run_sheep = func(src: String, done: Callable) -> void:
		log.append(src.replace("wait StartDialogue(\"", "").replace("\", 1)", "").replace("\", 2)", ""))
		if done.is_valid():
			done.call()
	s.play_sound = func(_n: String) -> void: pass
	s.ego_name = func() -> String: return "Grace"
	s.get_timeblock = func() -> String: return timeblock
	s.get_flag = func(n: String) -> bool: return bool(state.get("flag_" + n, false))
	var a := GK3SidneyAnalyze.new()
	a.get_flag = func(n: String) -> bool: return bool(state.get("flag_" + n, false))
	a.set_flag = func(n: String) -> void:
		state["flag_" + n] = true
		log.append("flag " + n)
	a.get_var = func(n: String) -> int: return int(state.get("var_" + n, 0))
	a.set_var = func(n: String, v: int) -> void: state["var_" + n] = v
	a.change_score = func(e: String) -> void: log.append("score " + e)
	a.set_item = func(i: String, has: bool) -> void: log.append(("has " if has else "not ") + i)
	a.has_item = func(i: String) -> bool: return items.has(i)
	a.noun_verb_count = func(_n: String, _v: String) -> int: return 0
	s.analyze = a
	get_root().add_child(s)
	s.open()
	return s

func _lsr() -> int:
	return int(state.get("var_LSRState", 0))

func _msg(a: GK3SidneyAnalyze) -> String:
	return a.popup.message.text if a.popup.is_open() else ""

func _points(m: GK3SidneyMap, positions: Array) -> void:
	for p in positions:
		m.enter_point(p + Vector2(3, -4))   # near, not exact

func _test() -> void:
	# Pure helpers.
	check(GK3SidneyMap.grid_point(0, 0) == Vector2(407, 39) and GK3SidneyMap.grid_point(8, 8) == Vector2(944, 1304)
		and GK3SidneyMap.grid_point(0, 8) == Vector2(1308, 403) and GK3SidneyMap.grid_point(8, 0) == Vector2(43, 940), "grid points from the static corners")
	check(GK3SidneyMap.lat_long_parts(Vector2(676, 672)) == [2, 18, 47, 42, 54, 56], "lat/long of the circle center")
	check(GK3SidneyMap.c_format("%d-%s", [3, "x"]) == "3-x", "printf-style format")

	var s := _make()
	var a := s.analyze
	var m := a.map
	s.files.add_file(GK3SidneyAnalyze.MAP)
	s.press_main("ANALYZE")
	a.open_file(GK3SidneyAnalyze.MAP)
	check(a.state == "pre" and not m.big_view.visible, "the map opens in pre-analyze")
	a.analyze()
	check(a.state == "map" and m.big_view.visible and m.little_view.visible and _msg(a) == "MapNoPrimitiveNote", "first analysis: maps + no-primitive note")
	check(not a._bar.choices(a._menus.graphic)[3].enabled, "USE SHAPE off without shape files")

	# ENTER POINTS needs the pamphlet and the LSR.
	log.clear()
	m.enter_points()
	check(log == ["02O8O2ZPI1"] and m.mode == GK3SidneyMap.MODE_NONE, "enter points refused without the items")
	items = { "Church_Pamphlet": true, "LSR": true }
	m.enter_points()
	check(m.mode == GK3SidneyMap.MODE_ENTER and m.status == "EnterPointsNote", "enter points mode")
	m.advance(5.1)
	check(m.status == "", "status clears after 5 s")

	# Aquarius.
	log.clear()
	_points(m, [GK3SidneyMap.RLC, GK3SidneyMap.CDB])
	check(m.status.begins_with("Point entered at ") and m.status.contains("deg"), "point entry status with lat/long")
	a.analyze()
	var rlc := m.find_any(GK3SidneyMap.POINT, GK3SidneyMap.RLC)
	check(_msg(a) == "MapLine1Note" and bool(rlc.locked) and rlc.pos == GK3SidneyMap.RLC, "sunrise line: note, RLC locked at the exact spot")
	check(log.has("02O3H2Z7F3") and log.has("score e_sidney_map_aquarius") and _lsr() == 1 and state.has("flag_PlacedSunriseLine"), "Aquarius: dialogue, score, LSRState 1")
	check(m.of_type(GK3SidneyMap.LINE).size() == 1 and m.mode == GK3SidneyMap.MODE_ANALYZED, "sunrise line drawn; entry mode off")
	m.enter_point(Vector2(100, 100))
	check(m.of_type(GK3SidneyMap.POINT).size() == 2, "no point entry outside ENTER POINTS")

	# Pisces: the three points then the circle.
	m.enter_points()
	_points(m, [GK3SidneyMap.COUSTAUSSA, GK3SidneyMap.BEZU, GK3SidneyMap.BUGARACH])
	a.analyze()
	check(_msg(a) == "MapSeveralPossNote", "three circle points: several possibilities")
	for id in [37, 38, 39, 40]:
		s.files.add_file(id)
	a.open_file(GK3SidneyAnalyze.MAP)
	check(a._bar.choices(a._menus.graphic)[3].enabled, "USE SHAPE on with shape files")
	log.clear()
	m.use_shape_named("ShapeTriangle")
	check(log == ["02O0I27NG1"], "triangle: not this one")
	m.use_shape_named("ShapeSquare")
	check(log.back() == "02O0I27NG1" and m.of_type(GK3SidneyMap.RECT).is_empty(), "square needs the circle first")
	m.use_shape_named("ShapeCircle")
	var circle: Dictionary = m.selected
	check(int(circle.type) == GK3SidneyMap.CIRCLE and circle.pos == Vector2(600, 600) and float(circle.size) == 200.0 and m.mode == GK3SidneyMap.MODE_SHAPE, "circle created and selected")
	# Drag: grab the edge (little map coords x4) and pull outward -> resize.
	m.press_little(Vector2(800, 600))
	check(m._drag == 1, "edge grab resizes")
	m.drag_little(Vector2(840, 600), Vector2(800, 600))
	check(float(circle.size) == 240.0, "resize scales by the distance ratio")
	m.release_little()
	m.press_little(Vector2(600, 600))
	check(m._drag == 2, "inside grab moves")
	m.drag_little(Vector2(676, 672), Vector2(600, 600))
	check(circle.pos == Vector2(676, 672) and not bool(circle.locked), "moved; wrong radius keeps it free")
	m.release_little()
	log.clear()
	circle.size = 470.0
	m.check_shape(circle)
	check(bool(circle.locked) and float(circle.size) == 485.0 and m.selected.is_empty(), "circle snaps: radius 485, locked")
	check(_msg(a).begins_with("Circle center: 2 deg 18'47\""), "circle confirm popup with the center coordinates")
	check(log.has("02OAG2ZJU2") and log.has("PlaySoundtrack(\"MidTimeBlockChange\")") and _lsr() == 2 and state.has("flag_LockedCircle")
		and log.has("score e_sidney_map_circle") and log.has("has Grace_Coordinate_Paper_1") and log.has("not Grace_Coordinate_Paper_2"), "Pisces: dialogue + soundtrack, LSRState 2, papers")
	check(bool(m.find_any(GK3SidneyMap.POINT, GK3SidneyMap.BEZU).locked) and m.of_type(GK3SidneyMap.POINT, 0).is_empty(), "circle points locked, loose points gone")
	m.use_shape_named("ShapeCircle")
	check(log.back() == "02O0I27731", "circle already locked")

	# Aries: size the square.
	m.use_shape_named("ShapeSquare")
	var sq: Dictionary = m.selected
	check(int(sq.type) == GK3SidneyMap.RECT and float(sq.size) == 400.0, "square created")
	sq.pos = Vector2(680, 670)
	sq.size = 950.0
	log.clear()
	m.check_shape(sq)
	check(bool(sq.size_locked) and not bool(sq.locked) and sq.pos == GK3SidneyMap.CENTER and float(sq.size) == 972.0, "Aries: size and position snap, rotation still free")
	check(log.has("02O7E2ZIS1") and _lsr() == 3 and log.has("score e_sidney_map_aries"), "Aries: dialogue, LSRState 3")
	check(m.shape_region(sq, GK3SidneyMap.CENTER) == 0 and m.shape_region(sq, Vector2(0, 0)) == 3, "sized square: no move / resize, rotate outside")
	sq.angle = 22.0
	m.check_shape(sq)
	check(not bool(sq.locked), "no Taurus before the meridian line")
	log.clear()
	m.erase_shape()
	check(log == ["02O0I27LN1"] and m.of_type(GK3SidneyMap.RECT).size() == 1, "sized square can't be erased")

	# Meridian line, then Taurus.
	m.enter_points()
	_points(m, [GK3SidneyMap.SERRES])
	a.analyze()
	check(_msg(a) != "MapLine2Note", "Serres alone: no line")
	m.enter_points()
	_points(m, [GK3SidneyMap.MERIDIAN])
	log.clear()
	a.analyze()
	check(_msg(a) == "MapLine2Note" and log.has("02O3H2ZQB2") and state.has("flag_PlacedMeridianLine") and log.has("score e_sidney_map_serres"), "meridian line")
	sq.angle = 200.0   # 200 mod 90 = 20
	m.selected = sq
	log.clear()
	m.check_shape(sq)
	check(bool(sq.locked) and float(sq.angle) == 22.0 and log.has("02O7E2ZQB1") and _lsr() == 4 and state.has("flag_LockedSquare"), "Taurus: square locked at 22 degrees, LSRState 4")

	# Grid: fill shape, 8x8 -> Gemini + Cancer, message 9999 -> HAL.
	log.clear()
	m.draw_grid()
	check(s.is_file_list_showing(), "grid list")
	m.grid_fill_chosen(1)
	var grid: Dictionary = m.of_type(GK3SidneyMap.GRID)[0]
	check(bool(grid.locked) and float(grid.angle) == 22.0, "fill-shape grid on the square")
	m.grid_size_chosen(1)
	check(int(grid.divisions) == 4 and not bool(grid.locked) and log.back() == "02OD32ZGW1", "4x4 on the shape: wrong, unlocked")
	m.erase_grid()
	check(m.of_type(GK3SidneyMap.GRID).is_empty(), "grid erased")
	m.draw_grid()
	m.grid_fill_chosen(1)
	m.grid_size_chosen(2)
	check(state.has("flag_PlacedGrid") and state.has("flag_Gemini") and state.has("flag_Cancer") and _lsr() == 6 and log.has("02OCL2ZJL1"), "8x8 on the shape: Gemini, Cancer, LSRState 6")
	check(not s.is_showing() and s.exit_location == "HAL", "message 9999 without LockedHexagram: Sidney closes to the hall")
	s.open()
	s.press_main("ANALYZE")
	a.open_file(GK3SidneyAnalyze.MAP)
	m.erase_grid()
	check(log.back() == "02OD32Z931", "the placed grid stays")
	m.draw_grid()
	check(log.back() == "02O0I27731", "grid already placed")

	# Tomb line (Leo), walls (Virgo).
	m.enter_points()
	_points(m, [GK3SidneyMap.LERMITAGE, GK3SidneyMap.POUSSIN_TOMB])
	log.clear()
	a.analyze()
	check(_msg(a) == "MapLine3Note" and log.has("02O3H2ZBY2") and state.has("flag_Leo") and _lsr() == 7, "tomb line: Leo, LSRState 7")
	m.use_shape_named("ShapeHexagram")
	check(log.back() == "02O0I27NG1" and m.of_type(GK3SidneyMap.HEXAGRAM).is_empty(), "hexagram needs LSRState 8")
	state["var_LSRState"] = 8
	m.use_shape_named("ShapeHexagram")
	check(log.back() == "02O1K2ZIM1" and m.of_type(GK3SidneyMap.HEXAGRAM).is_empty(), "hexagram needs the walls")
	state["var_LSRState"] = 7
	m.enter_points()
	_points(m, GK3SidneyMap.WALL_CORNERS)
	log.clear()
	a.analyze()
	check(_msg(a) == "MapRectNote" and log.has("02O3H2ZKI2") and state.has("flag_PlacedWalls") and _lsr() == 8, "walls: Virgo, LSRState 8")
	check(m.of_type(GK3SidneyMap.LINE).size() == 7, "four wall lines")

	# Grid points: unlocked lines join pointed grid points down columns / along rows.
	m.enter_points()
	m.enter_point(GK3SidneyMap.grid_point(2, 4) + Vector2(2, 2))
	m.enter_point(GK3SidneyMap.grid_point(6, 4) + Vector2(-2, 1))
	m.enter_point(GK3SidneyMap.grid_point(2, 7))
	a.analyze()
	check(_msg(a) == "MapGridPointsNote" and m.of_type(GK3SidneyMap.LINE, 0).size() == 2, "grid points connected")
	check(m.find_any(GK3SidneyMap.POINT, GK3SidneyMap.grid_point(2, 4)).pos == GK3SidneyMap.grid_point(2, 4), "points snap to grid points")
	m.clear_points()
	check(m.of_type(GK3SidneyMap.LINE, 0).is_empty() and m.of_type(GK3SidneyMap.POINT, 0).is_empty() and m.mode == GK3SidneyMap.MODE_NONE, "clear points")

	# Libra: the hexagram.
	m.use_shape_named("ShapeHexagram")
	var hex: Dictionary = m.selected
	check(int(hex.type) == GK3SidneyMap.HEXAGRAM and float(hex.size) == 100.0, "hexagram created")
	hex.pos = Vector2(670, 680)
	hex.size = 118.0
	hex.angle = 150.0   # 150 mod 60 = 30
	log.clear()
	m.check_shape(hex)
	check(bool(hex.locked) and float(hex.angle) == 27.0 and float(hex.size) == 121.0, "hexagram snaps")
	check(_msg(a) == "MapShapeLockNote" and log.has("02O1K2ZC73") and _lsr() == 9 and state.has("flag_LockedHexagram") and log.has("has Grace_Coordinate_Paper_2"), "Libra: lock note, dialogue, LSRState 9")

	# Temple divisions + the site (Scorpio), then the label.
	state["flag_OpenedTempleDiagram"] = true
	m.enter_points()
	_points(m, GK3SidneyMap.DIVISIONS)
	m.enter_point(GK3SidneyMap.SITE + Vector2(5, 5))
	log.clear()
	a.analyze()
	check(log.has("score e_sidney_map_temple") and state.has("flag_PlacedTempleDivisions") and log.has("02O3H2ZR82"), "temple divisions")
	check(log.has("02O3H2ZR84") and state.has("flag_MarkedTheSite") and _lsr() == 10 and log.has("has Grace_Coordinate_Paper_3"), "the site: Scorpio, LSRState 10")
	check(s.is_popup_showing(), "site label popup")
	for i in 80:
		s.advance(0.25)
		s._popup_ok.advance(0.25)   # the OK press animation runs in _process
	check(not s.is_popup_showing() and m.of_type(GK3SidneyMap.SITE_TEXT).size() == 1, "site label added after the popup")

	# Point entry blocks in late timeblocks.
	timeblock = "307A"
	m.enter_points()
	log.clear()
	m.enter_point(Vector2(50, 50))
	check(log == ["2G1SV621N1"] and m.mode == GK3SidneyMap.MODE_NONE and m.find_any(GK3SidneyMap.POINT, Vector2(50, 50)).is_empty(), "307A (index 12) with the hexagram: no more points")
	timeblock = "310P"

	# Serpent: needs LSRState 11.
	m.enter_points()
	_points(m, [GK3SidneyMap.SERPENT_HEAD, GK3SidneyMap.SERPENT_TAIL, GK3SidneyMap.SERPENT_POINTS[2]])
	log.clear()
	a.analyze()
	check(log == ["02O0I27NG1"] and m.of_type(GK3SidneyMap.POINT, 0).is_empty(), "serpent too early")
	a.lsr_flag("Ophiuchus")
	check(_lsr() == 11, "Ophiuchus -> LSRState 11")
	m.enter_points()
	_points(m, [GK3SidneyMap.SERPENT_HEAD, GK3SidneyMap.SERPENT_TAIL, GK3SidneyMap.SERPENT_POINTS[2]])
	log.clear()
	a.analyze()
	check(_msg(a) == "MapLine4Note" and m.of_type(GK3SidneyMap.SERPENT).size() == 1 and log.has("0273H2ZRS2") and _lsr() == 12
		and log.has("score e_sidney_map_saggittarius"), "serpent: Sagittarius, LSRState 12")
	timeblock = "312P"
	m.enter_points()
	log.clear()
	m.enter_point(Vector2(50, 50))
	check(log == ["1072W0LAX1"], "312P after the serpent: no more points")

	# Save / load, rebuild from flags.
	var saved := a.get_state()
	var m2 := GK3SidneyMap.new()
	m2.set_state(saved.map)
	check(m2.prims.size() == m.prims.size() and m2.of_type(GK3SidneyMap.HEXAGRAM)[0].pos == GK3SidneyMap.CENTER, "map state round trip")
	m2.analyze = a
	m2.prims.clear()
	m2.rebuild_from_flags()
	check(m2.of_type(GK3SidneyMap.CIRCLE, 1).size() == 1 and m2.of_type(GK3SidneyMap.SERPENT).size() == 1 and m2.of_type(GK3SidneyMap.SITE_TEXT).size() == 1, "features rebuilt from flags")

	# Message 9999 with LockedHexagram: the normal exit.
	s.exit_by_message()
	check(not s.is_showing() and s.exit_location == "", "message 9999 with LockedHexagram: back to R25")

	# Nothing found / indeterminate.
	var s2 := _make()
	state.clear()
	var a2 := s2.analyze
	s2.files.add_file(GK3SidneyAnalyze.MAP)
	s2.press_main("ANALYZE")
	a2.open_file(GK3SidneyAnalyze.MAP)
	a2.analyze()
	a2.map.enter_points()
	a2.map.enter_point(Vector2(100, 1200))
	a2.analyze()
	check(_msg(a2) == "MapIndeterminateNote", "indeterminate")
	a2.map.enter_points()
	_points(a2.map, [GK3SidneyMap.SERRES, GK3SidneyMap.MERIDIAN])
	a2.analyze()
	check(_msg(a2) == "MapLineDisallow", "meridian line before the circle: disallowed")
