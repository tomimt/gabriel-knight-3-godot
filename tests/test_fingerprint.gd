extends SceneTree

# Checks for scripts/fingerprint_screen.gd (gengine FingerprintScreen): object
# lookup, the brush/dust/tape/card state machine, uncovering prints by
# scrubbing, collecting (item, flag, score, ordered VO), the "no prints" line,
# and the dirty-glass topic choice. Game hooks are fakes.
# Run with: godot --headless --path <project> --script res://tests/test_fingerprint.gd

var _failures := 0
var _checks := 0

var flags := {}
var vars := {}
var items := []
var scores := []
var dialogues := []
var cursors := []
var topic_bars := []
var ego := "GABRIEL"
var screen: GK3FingerprintScreen

func _init() -> void:
	_test_lookup()
	_test_state_machine()
	_test_collect()
	_test_no_print()
	_test_grace_flag()
	_test_dirty_glass()
	print("fingerprint tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _new_screen() -> void:
	if screen != null:
		screen.free()
	flags.clear(); vars.clear(); items.clear(); scores.clear(); dialogues.clear(); cursors.clear(); topic_bars.clear()
	screen = GK3FingerprintScreen.new()
	root.add_child(screen)
	screen.image_loader = func(n: String) -> Image: return Image.create(20, 30, false, Image.FORMAT_RGB8)
	# Dialogue finishes at once.
	screen.run_dialogue = func(plate: String, _lines: int, done: Callable) -> void:
		dialogues.append(plate)
		if done.is_valid():
			done.call()
	screen.show_topic_bar = func(noun: String, cb: Callable) -> void: topic_bars.append([noun, cb])
	screen.set_cursor = func(c: String) -> void: cursors.append(c)
	screen.get_flag = func(f: String) -> bool: return flags.get(f.to_lower(), false)
	screen.set_flag = func(f: String) -> void: flags[f.to_lower()] = true
	screen.change_score = func(l: String) -> void: scores.append(l)
	screen.add_item = func(i: String) -> void: items.append(i)
	screen.get_var = func(n: String) -> int: return vars.get(n, 0)
	screen.set_var = func(n: String, v: int) -> void: vars[n] = v
	screen.ego_name = func() -> String: return ego

func _uncover(index: int) -> void:
	var r: Rect2 = screen.prints[index].rect
	for i in 200:
		screen.dust(r.get_center(), 50.0, 0.016)

func _test_lookup() -> void:
	_check(not GK3FingerprintScreen.find_object("hand_mirror", "210A").is_empty(), "noun lookup (case-insensitive)")
	_check(GK3FingerprintScreen.find_object("BLOODLINE_MANUSCRIPT", "312P").prints.size() == 3, "<noun>_<timeblock> fallback")
	_check(GK3FingerprintScreen.find_object("BLOODLINE_MANUSCRIPT", "110A").is_empty(), "no entry for other timeblocks")

func _test_state_machine() -> void:
	_new_screen()
	screen.show_object("HAND_MIRROR", "210A")
	var S := GK3FingerprintScreen.CursorState
	_check(screen.is_showing() and screen.cursor_state == S.NORMAL, "opens with the normal cursor")
	screen.on_dust_pressed()
	_check(screen.cursor_state == S.NORMAL, "dust without the brush does nothing")
	screen.on_brush_pressed()
	_check(screen.cursor_state == S.BRUSH and cursors.back() == "C_FPBRUSH", "pick up the brush (cursor)")
	screen.on_dust_pressed()
	_check(screen.cursor_state == S.DUSTED_BRUSH and cursors.back() == "C_FPBRUSH_WDUST", "dip in the dust")
	var r: Rect2 = screen.prints[0].rect
	screen.dust(r.get_center() + Vector2(500, 0), 100.0, 0.016)
	_check(screen.prints[0].alpha == 0.0, "scrubbing elsewhere uncovers nothing")
	screen.dust(r.get_center(), 100.0, 0.016)
	_check(is_equal_approx(float(screen.prints[0].alpha), 0.32), "alpha += moved * dt * 0.2 (got %s)" % screen.prints[0].alpha)
	_uncover(0)
	_check(screen.prints[0].alpha == 1.0 and dialogues == ["2O8A805PF1"], "fully uncovered plays its VO once")
	screen.on_tape_pressed()
	_check(screen.cursor_state == S.NORMAL, "tape while holding the brush puts the brush down")
	screen.on_tape_pressed()
	_check(screen.cursor_state == S.TAPE and cursors.back() == "C_FPTAPE_NOFP", "pick up the tape")
	screen.on_print_pressed(0)
	_check(screen.cursor_state == S.TAPE_WITH_PRINT and screen.tape_print == 0, "tape lifts the uncovered print")

func _test_collect() -> void:
	_new_screen()
	screen.show_object("GUN_IN_CASE", "210A")
	var S := GK3FingerprintScreen.CursorState
	screen.on_brush_pressed(); screen.on_dust_pressed()
	_uncover(0)
	screen.on_brush_pressed()   # put the brush down
	screen.on_tape_pressed()
	screen.on_print_pressed(0)
	var closed := [false]
	screen.closed.connect(func() -> void: closed[0] = true)
	screen.on_cloth_pressed()
	_check(items == ["BUTHANES_FINGERPRINT"] and flags.has("gotgunbuthaneprint") and scores == ["e_210a_r29_fingerprint_kit_on_gun"], "card grants item, flag, score")
	_check(dialogues.back() == "0A89N052H2", "collected VO plays")
	_check(closed[0] and not screen.is_showing(), "last print collected: screen closes")
	_check(cursors.back() == "", "cursor restored on close")
	# Re-open: the print is already collected (flag), so the card says so.
	screen.show_object("GUN_IN_CASE", "210A")
	_check(screen.collected_count == 1, "collected state from the flag")
	screen.on_brush_pressed(); screen.on_dust_pressed()
	_uncover(0)
	screen.on_brush_pressed(); screen.on_tape_pressed(); screen.on_print_pressed(0)
	screen.on_cloth_pressed()
	_check(dialogues.back() == GK3FingerprintScreen.ALREADY_COLLECTED_PLATE and screen.cursor_state == S.NORMAL and items.size() == 1, "already collected: line, nothing granted")

func _test_no_print() -> void:
	_new_screen()
	screen.show_object("GLASS", "202P")
	screen.on_brush_pressed(); screen.on_dust_pressed()
	var in_panel := GK3FingerprintScreen.PANEL.get_center()
	for i in 7:
		screen.dust(in_panel, 100.0, 0.016)
	_check(dialogues.is_empty(), "no line before 800 px")
	screen.dust(in_panel, 150.0, 0.016)
	_check(dialogues == ["1EPXH59291"] and not screen.is_showing(), "no-print line after 800 px, then close")

func _test_grace_flag() -> void:
	_new_screen()
	ego = "GRACE"
	screen.show_object("WATER_BOTTLE_ON_MOPED", "303P")
	screen.on_brush_pressed(); screen.on_dust_pressed(); _uncover(0)
	screen.on_brush_pressed(); screen.on_tape_pressed(); screen.on_print_pressed(0); screen.on_cloth_pressed()
	_check(flags.has("gotwaterbottleestelleprintgrace") and not flags.has("gotwaterbottleestelleprint"), "Grace gets her own flag")
	ego = "GABRIEL"

func _test_dirty_glass() -> void:
	_new_screen()
	screen.show_object("DIRTY_GLASS_WILKES", "202P")
	screen.on_brush_pressed(); screen.on_dust_pressed(); _uncover(0)
	screen.on_brush_pressed(); screen.on_tape_pressed(); screen.on_print_pressed(0); screen.on_cloth_pressed()
	_check(topic_bars.size() == 1 and topic_bars[0][0] == "Crow", "unknown owner: choose from the Crow topic bar")
	(topic_bars[0][1] as Callable).call("T_BUCHELLI")
	_check(vars.get("DirtyGlassPrint") == 4 and items == ["WILKES_FINGERPRINT_LABELED_BUCHELLI"], "wrong guess: mislabeled print")
	_check(dialogues.back() == "1EK0259292" and not screen.is_showing(), "closing line, screen closes")
	# Second glass after the first was mislabeled: both, mislabeled item.
	screen.show_object("DIRTY_GLASS_BUCHELLI", "202P")
	screen.on_brush_pressed(); screen.on_dust_pressed(); _uncover(0)
	screen.on_brush_pressed(); screen.on_tape_pressed(); screen.on_print_pressed(0); screen.on_cloth_pressed()
	_check(vars.get("DirtyGlassPrint") == 5 and items.back() == "BUCHELLIS_FINGERPRINT_LABELED_WILKES", "second glass after a mislabel")
	# With Buchelli's suitcase print the game knows: no topic bar.
	_new_screen()
	flags["gotsuitcasebuchelliprint"] = true
	screen.show_object("DIRTY_GLASS_WILKES", "202P")
	screen.on_brush_pressed(); screen.on_dust_pressed(); _uncover(0)
	screen.on_brush_pressed(); screen.on_tape_pressed(); screen.on_print_pressed(0); screen.on_cloth_pressed()
	_check(topic_bars.is_empty() and vars.get("DirtyGlassPrint") == 2 and items == ["WILKES_FINGERPRINT"], "known owner: Wilkes print granted")
	screen.free()
	screen = null
