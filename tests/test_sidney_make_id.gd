extends SceneTree

# Checks for scripts/sidney_make_id.gd (GK3SidneyMakeId; GK3.exe FUN_0063355d /
# FUN_006338d9 / the 0x632c2b dispatcher): the job table and menus, header and
# preview names, character choice, and every PRINT outcome. Synthetic data.
# Run with: godot --headless --path <project> --script res://tests/test_sidney_make_id.gd

var checks := 0
var failures := 0

const TEXT := """
[Main Screen]
HomeButton		= MAIN MENU
[MakeID Screen]
ScreenName		= MAKE I.D.
Menu1Name 		= MEDICAL
Menu1Item1		= DOCTOR
Menu1Item2		= CORONER
Menu1Item3		= BLOOD DRIVE
Menu2Name 		= REPORTER
Menu2Item1		= N.Y. TIMES
Menu2Item2		= FREELANCE
Menu2Item3		= E. MONTHLY
Menu2Item4		= SPORTS ILL.
Menu3Name 		= REPAIR
Menu3Item1		= ELECTRICAL
Menu3Item2		= PLUMBING
Menu4Name 		= SALES
Menu4Item1		= ENCYCLOPEDIA
Menu4Item2		= SHOES
Menu4Item3		= AUTO SUPPLIES
Menu4Item4		= DIAPER SERVICE
Menu5Name 		= POLICE
Menu5Item1		= NEW ORLEANS
Menu5Item2		= SECURITY
Select			= SELECT:
Print			= PRINT IDENTIFICATION
"""

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test_tables()
	_test_screen()
	print("sidney_make_id tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

func _test_tables() -> void:
	check(GK3SidneyMakeId.JOBS.size() == 15 and GK3SidneyMakeId.JOBS[3] == "nytimes", "15 jobs, 4 = N.Y. Times")
	check(GK3SidneyMakeId.category_of(1) == 1 and GK3SidneyMakeId.category_of(4) == 2 and GK3SidneyMakeId.category_of(9) == 3 and GK3SidneyMakeId.category_of(13) == 4 and GK3SidneyMakeId.category_of(15) == 5, "job -> category")
	check(GK3SidneyMakeId.item_key(5) == "Menu2Item2" and GK3SidneyMakeId.item_key(14) == "Menu5Item1", "job -> menu item key")

func _test_screen() -> void:
	var t := GK3SidneyFiles.parse_text(TEXT)
	var log: Array = []
	var state := { "ego": "Gabriel", "tb": "202P", "items": {} }
	var s := GK3SidneyScreen.new()
	s.files = GK3SidneyFiles.new()
	s.text_lookup = func(section: String, key: String) -> String: return str(t.get(section.to_lower(), {}).get(key.to_lower(), ""))
	s.run_sheep = func(src: String, done: Callable) -> void:
		log.append(src.replace("wait StartDialogue(\"", "").replace("\", 1)", ""))
		if done.is_valid():
			done.call()
	s.play_sound = func(n: String) -> void: log.append("sfx " + n)
	s.ego_name = func() -> String: return str(state.ego)
	var m := GK3SidneyMakeId.new()
	m.ego_name = s.ego_name
	m.get_timeblock = func() -> String: return str(state.tb)
	m.has_item = func(item: String) -> bool: return state.items.has(item)
	m.add_item = func(item: String) -> void: state.items[item] = true
	m.change_score = func(e: String) -> void: log.append("score " + e)
	s.make_id = m
	get_root().add_child(s)
	s.open()
	s.press_main("MAKEID")
	check(m.is_showing(), "Make ID opens")
	check(m.header_text() == "MEDICAL ; DOCTOR" and m.image_name() == "gab_doc", "defaults: Gabriel, doctor")
	var bar: GK3SidneyScreen.SidMenuBar = m._root.get_meta("menu_bar")
	check(bar.dropdown_count() == 5 and bar.choices(1).size() == 4, "five category menus")
	# gengine SidneyMenuBar: choices hang below the bar, 14 apart (y up: -13, -27, ...).
	var ys: Array = bar.choices(1).map(func(c: Control) -> float: return c.position.y)
	check(ys == [13.0, 27.0, 41.0, 55.0], "dropdown choices stack downward (got %s)" % [ys])
	bar.choices(1)[0].activated.emit()
	check(m.job == 4 and m._header.text == "REPORTER ; N.Y. TIMES" and m.image_name() == "gab_nytimes", "menu choice selects N.Y. Times")
	m.select_character(GK3SidneyMakeId.GRACE)
	check(m.image_name() == "gra_nytimes", "Grace's picture")
	# Printing.
	log.clear()
	m.print_id()
	check(log == ["02O8G5F961"], "Gabriel with Grace's picture")
	m.select_character(GK3SidneyMakeId.GABRIEL)
	state.tb = "207A"
	log.clear()
	m.print_id()
	check(log == ["02o8g5fvu1"], "not at 202P")
	state.tb = "202P"
	log.clear()
	m.print_id()
	check(log == ["sfx SIDPRINTID.WAV", "02O8G5F772", "score e_sidney_makeid_print"] and state.items.has("FAKE_ID_NYT_REP"), "N.Y. Times ID printed")
	log.clear()
	m.print_id()
	check(log == ["0xf724xbl1"], "already have it, no score")
	m.select_job(12)
	log.clear()
	m.print_id()
	check(log == ["sfx SIDPRINTID.WAV", "02O8G5Fq21", "score e_sidney_makeid_print"] and state.items.has("FAKE_ID_CAR"), "auto supplies ID printed and scored")
	m.select_job(6)
	log.clear()
	m.print_id()
	check(log == ["02o8g5fnv1"], "E. Monthly: wrong magazine")
	m.select_job(1)
	log.clear()
	m.print_id()
	check(log == ["02o8g5f1k1"], "doctor: won't get me into a vineyard")
	state.ego = "Grace"
	log.clear()
	m.print_id()
	check(log == ["02O8G5FZ51"], "Grace doesn't need a fake ID")
	s.close()
	check(not m.is_showing(), "closing Sidney closes Make ID")
	s.queue_free()
