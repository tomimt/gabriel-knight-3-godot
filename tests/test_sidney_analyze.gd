extends SceneTree

# Checks for scripts/sidney_analyze.gd (GK3SidneyAnalyze; GK3.exe FUN_0061edd2
# analyze button, FUN_0062201b geometry, FUN_0061f79d shapes, FUN_0061febd /
# FUN_0061fd52 language choices, FUN_0062282a / FUN_006225ab rotate / zoom,
# FUN_0061f640 anagram gate). No clips here: the result step runs directly.
# Run with: godot --headless --path <project> --script res://tests/test_sidney_analyze.gd

var checks := 0
var failures := 0
var log: Array = []
var state := {}

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test()
	print("sidney_analyze tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

func _make() -> GK3SidneyScreen:
	var s := GK3SidneyScreen.new()
	s.files = GK3SidneyFiles.new()
	s.text_lookup = func(_section: String, key: String) -> String: return key   # keys as text
	s.run_sheep = func(src: String, done: Callable) -> void:
		log.append(src.replace("wait StartDialogue(\"", "").replace("\", 1)", "").replace("\", 2)", ""))
		if done.is_valid():
			done.call()
	s.play_sound = func(_n: String) -> void: pass
	s.ego_name = func() -> String: return "Grace"
	var a := GK3SidneyAnalyze.new()
	a.get_flag = func(n: String) -> bool: return bool(state.get("flag_" + n, false))
	a.set_flag = func(n: String) -> void:
		state["flag_" + n] = true
		log.append("flag " + n)
	a.get_var = func(n: String) -> int: return int(state.get("var_" + n, 0))
	a.set_var = func(n: String, v: int) -> void: state["var_" + n] = v
	a.change_score = func(e: String) -> void: log.append("score " + e)
	a.add_item = func(i: String) -> void: log.append("item " + i)
	s.analyze = a
	get_root().add_child(s)
	s.open()
	return s

func _run(a: GK3SidneyAnalyze, seconds: float) -> void:
	var t := 0.0
	while t < seconds:
		a.advance(0.25)
		t += 0.25

func _msg(a: GK3SidneyAnalyze) -> String:
	return a.popup.message.text if a.popup.is_open() else ""

func _test() -> void:
	var s := _make()
	var a := s.analyze
	for id in [1, 13, 19, 20, 21, 22, 23, 24, 25, 26, 27, 29, 32]:
		s.files.add_file(id)
	s.press_main("ANALYZE")
	check(a.is_showing() and a.state == "empty" and not a._analyze_button.enabled, "Analyze opens empty")
	# Prints / licenses / tapes.
	a.open_file(1)
	check(a.state == "pre" and a._analyze_button.enabled, "a print opens in pre-analyze")
	a.analyze()
	check(_msg(a) == "AnalyzeKPrint" and a.analyzed_bit(1) and (int(state.var_SidAnalyzed) & (1 << 2)) != 0, "known print; SidAnalyzed bit 2")
	a.open_file(13)
	a.analyze()
	check(_msg(a) == "AnalyzeUPrint", "unknown (blood) print")
	a.open_file(32)
	a.analyze()
	check(_msg(a) == "AnalyzeLicense", "license")
	a.open_file(27)
	a.analyze()
	check(_msg(a) == "AnalyzeTape" and a.state == "audio", "tape")
	# Hermetic note: score.
	log.clear()
	a.open_file(25)
	a.analyze()
	check(_msg(a) == "AnalyzeHermNote" and log.has("score e_sidney_analysis_symbols_from_serres") and a.analyzed_bit(25), "symbols from Serres (bit 26 for EMail5)")
	# Teniers: first time line + flag.
	log.clear()
	a.open_file(24)
	a.analyze()
	check(_msg(a) == "AnalyzePous" and log.has("02o3h2zq32") and log.has("flag AnalyzedBasePainting3"), "Teniers first time")
	log.clear()
	a.analyze()
	check(not log.has("02o3h2zq32"), "only the first time")
	check(a.state == "image" and a._image.visible, "Teniers image shown")
	# Parchment 1: geometry adds the triangle with the typing popup.
	a.open_file(20)
	check(a.state == "pre", "unanalyzed parchment: preview")
	a.analyze()
	check(_msg(a) == "AnalyzeParch1" and a.state == "image", "parchment 1 analyzed")
	log.clear()
	a.view_geometry()
	check(a.busy, "geometry running")
	_run(a, 1.0)
	check(not a.busy and s.files.has_file(37) and s.is_popup_showing() and s._typing == "ShapeTriangle", "triangle shape added (input popup)")
	check(log.has("score e_sidney_analysis_gemoetry_parch1") and log.has("flag AnalyzedGeomParchment1") and _msg(a) == "GeometryParch1", "parchment 1 geometry")
	s._popup.visible = false
	# Extract anomalies: French once.
	log.clear()
	a.extract_anomalies()
	check(a.popup2.is_open() and a.popup2.buttons.left.visible, "language choice")
	a.popup2.buttons.center.activated.emit()
	check(_msg(a) == "ParchEnglish" and a.popup2.is_open(), "English: can't decipher, choice stays")
	a.popup2.buttons.left.activated.emit()
	check(_msg(a) == "Parch1French" and log.has("flag PlayedParch1FrenchMsg") and log.has("score e_sidney_analysis_anomalies_parch1") and log.has("02ocr2zmx3"), "French: flag, score, line")
	log.clear()
	a.extract_anomalies()
	a.popup2.buttons.left.activated.emit()
	check(not log.has("02ocr2zmx3"), "French line once")
	# Parchment 2: analyze text -> apples; geometry -> circle + square; rotate.
	a.open_file(21)
	a.analyze()
	log.clear()
	a.analyze_text()
	check(_msg(a) == "Text1Parch2", "text analysis started")
	_run(a, 6.5)
	check(_msg(a) == "Text3Parch2", "remote host messages")
	_run(a, 3.5)
	check(a.popup2.is_open(), "then the language choice")
	a.popup2.buttons.left.activated.emit()
	check(log.has("item BLUE_APPLES_RIDDLE") and log.has("flag GotThemApples") and log.has("score e_sidney_analysis_anomalies_parch2"), "blue apples riddle")
	a.view_geometry()
	_run(a, 1.0)
	check(s.files.has_file(38) and s.files.has_file(39) and log.has("flag AnalyzedGeomParchment2"), "circle + square shapes")
	s._popup.visible = false
	log.clear()
	a.rotate_shape()
	_run(a, 1.0)
	check(_msg(a) == "RotateParch2" and log.has("score e_sidney_analysis_view_rotation_parch2") and log.has("02oev2z4L1"), "rotate")
	# Poussin: geometry -> hexagram; zoom -> Arcadia text file.
	a.open_file(22)
	a.analyze()
	log.clear()
	a.view_geometry()
	_run(a, 1.0)
	check(s.files.has_file(40) and log.has("flag SavedHexagram") and log.has("flag AnalyzedGeomPainting1") and log.has("score e_sidney_analysis_gemoetry_poussin"), "Poussin geometry")
	s._popup.visible = false
	a.zoom_clarify()
	_run(a, 1.0)
	check(_msg(a) == "SaveArcadia" and log.has("score e_sidney_analysis_view_words_poussin"), "zoom: save the text?")
	a.popup.buttons.yes.activated.emit()
	check(s.files.has_file(29) and log.has("flag SavedArcadiaText") and _msg(a) == "SavingArcadia", "Arcadia text saved")
	# Teniers geometry sequence.
	a.open_file(24)
	log.clear()
	a.view_geometry()
	_run(a, 16.0)
	check(_msg(a) == "GeometryTenier5" and log.has("02o2f2zq37") and log.has("flag AnalyzedGeomPainting3"), "Teniers geometry sequence")
	# Arcadia text: anagram gate.
	a.open_file(29)
	a.analyze()
	check(a.state == "text" and a._text_label.text == "ArcadiaText2", "Arcadia text shown")
	log.clear()
	a.anagram_parser()
	check(log.has("02o3h2z951"), "anagram parser: not before LSR step 10")
	var other := GK3SidneyAnalyze.new()
	other.set_state(a.get_state())
	check(other.file_id == 29 and other.state == "text", "state round trip")
	s.queue_free()
