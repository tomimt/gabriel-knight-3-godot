extends SceneTree

# Checks for scripts/sidney_files.gd and scripts/sidney_screen.gd (gengine
# SidneyFiles / Sidney / SidneyAddData / SidneyFakeInputPopup): the file table,
# adding files (score events, sorting, duplicates), DoesSidneyFileExist names,
# save state, ESIDNEY.TXT parsing, the main buttons (Gabriel's refusals),
# the file list and where a file leads, every Add Data outcome, the typed
# "input complete" popup, and Exit. Synthetic data.
# Run with: godot --headless --path <project> --script res://tests/test_sidney.gd

var checks := 0
var failures := 0

const TEXT := """
;// Sidney text
[Main Screen]
MenuItem9		= EXIT
ImageDir		= Images
FingerDir		= Fingerprints
AudioDir		= Audio
TextDir			= Text
LicenseDir		= Licenses
RootDir			= C:\\\\

[Analyze Screen]
FileList		= File List

[AddData Screen]
WaitForInput	= ** AWAITING INPUT **
AbortInput		= ** INPUT ABORTED **
ScanningItem	= ** SCANNING ITEM **
InputComplete	= ** INPUT COMPLETE **
InputPrompt		= FILE NAME:
OKButton		= OK
ScanItem1		= Abbe_Prnt
ScanItem20		= Map    // a comment
"""

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test_table()
	_test_files()
	_test_text()
	_test_screen()
	print("sidney tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

func _test_table() -> void:
	check(GK3SidneyFiles.max_id() == 40, "41 files")
	for id in 41:
		check(GK3SidneyFiles.FILES.has(id), "file %d defined" % id)
	check(GK3SidneyFiles.file_type(19) == GK3SidneyFiles.TYPE_IMAGE and GK3SidneyFiles.file_name(19) == "fileMap", "19 = the map")
	check(GK3SidneyFiles.inventory_item(9) == "BUCHELLIS_FINGERPRINT_LABELED_WILKES", "9 per INV_ALL.NVC (SidScanner 10)")
	check(GK3SidneyFiles.file_type(27) == GK3SidneyFiles.TYPE_AUDIO and GK3SidneyFiles.file_type(29) == GK3SidneyFiles.TYPE_TEXT, "audio / text ids")
	check(GK3SidneyFiles.file_type(34) == GK3SidneyFiles.TYPE_LICENSE and GK3SidneyFiles.file_type(40) == GK3SidneyFiles.TYPE_SHAPE, "license / shape ids")
	check(GK3SidneyScreen._subscreen_for(19) == "ANALYZE" and GK3SidneyScreen._subscreen_for(27) == "TRANSL" and GK3SidneyScreen._subscreen_for(2) == "SUSPT" and GK3SidneyScreen._subscreen_for(33) == "SUSPT", "file -> subscreen")

func _test_files() -> void:
	var f := GK3SidneyFiles.new()
	var scores: Array = []
	f.change_score = func(e: String) -> void: scores.append(e)
	check(f.is_empty(), "empty at start")
	check(f.add_file(21) and f.add_file(19), "add two images")
	check(f.files_of_type(GK3SidneyFiles.TYPE_IMAGE) == [19, 21], "sorted by id")
	check(scores == ["e_sidney_add_parch2", "e_sidney_add_map"], "score events")
	check(not f.add_file(19), "no duplicates")
	check(not f.add_file(99), "unknown id")
	f.add_file(7)
	check(scores.size() == 2, "no score event for Mosely's print")
	check(f.has_file_named("FILEMAP") and not f.has_file_named("fileParchment1") and f.has_file_named("fileParchment2"), "DoesSidneyFileExist names, case-insensitive")
	check(not f.has_file_named("nonsense"), "unknown name")
	check(f.has_file_of_type(GK3SidneyFiles.TYPE_FINGERPRINT) and not f.has_file_of_type(GK3SidneyFiles.TYPE_AUDIO), "has file of type")
	f.set_analyzed(19)
	var g := GK3SidneyFiles.new()
	g.set_state(f.get_state())
	check(g.has_file(19) and g.has_file(21) and g.has_file(7) and g.is_analyzed(19) and not g.is_analyzed(21), "state round trip")
	g.set_state({ "dirs": { "image": [19, 2, 500] } })
	check(g.has_file(19) and not g.has_file(2), "state: ids of the wrong type / unknown ignored")

func _test_text() -> void:
	var t := GK3SidneyFiles.parse_text(TEXT)
	check(t["main screen"]["imagedir"] == "Images", "section key value")
	check(t["adddata screen"]["scanitem20"] == "Map", "trailing comment stripped")
	check(t["main screen"]["rootdir"] == "C:\\", "escaped backslash")
	var f := GK3SidneyFiles.new()
	f.text_lookup = func(section: String, key: String) -> String: return str(t.get(section.to_lower(), {}).get(key.to_lower(), ""))
	check(f.display_name(19) == "Map" and f.display_name(0) == "Abbe_Prnt", "display names from ScanItem<id+1>")
	check(f.display_name(5) == "fileMontreauxPrint", "missing text falls back to the internal name")

func _make(log: Array, state: Dictionary) -> GK3SidneyScreen:
	var t := GK3SidneyFiles.parse_text(TEXT)
	var s := GK3SidneyScreen.new()
	s.files = GK3SidneyFiles.new()
	s.text_lookup = func(section: String, key: String) -> String: return str(t.get(section.to_lower(), {}).get(key.to_lower(), ""))
	s.files.text_lookup = s.text_lookup
	s.run_sheep = func(src: String, done: Callable) -> void:
		log.append("sheep " + src)
		if done.is_valid():
			done.call()
	s.play_sound = func(n: String) -> void: log.append("sfx " + n)
	s.ego_name = func() -> String: return str(state.get("ego", "Grace"))
	s.get_timeblock = func() -> String: return str(state.get("tb", "210A"))
	s.get_flag = func(n: String) -> bool: return bool(state.get("flag_" + n, false))
	s.set_flag = func(n: String, on: bool) -> void: state["flag_" + n] = on
	s.get_var = func(n: String) -> int: return int(state.get("var_" + n, 0))
	s.set_var = func(n: String, v: int) -> void: state["var_" + n] = v
	s.is_busy = func() -> bool: return bool(state.get("busy", false))
	s.random.seed = 1
	get_root().add_child(s)
	s.open()
	return s

func _test_screen() -> void:
	var log: Array = []
	var state := {}
	var s := _make(log, state)
	check(s.is_showing() and s._main_buttons.size() == 8, "open: 8 main buttons")
	check(s._main_buttons["ADDATA"].position == Vector2(5 + 79 * 5, 24), "button bar layout")
	# Gabriel refuses Search / E-Mail / Analyze; Grace gets the subscreen.
	state.ego = "Gabriel"
	var requested: Array = []
	s.subscreen_requested.connect(func(n: String, id: int) -> void: requested.append([n, id]))
	s.press_main("EMAIL")
	check(log.has("sheep wait StartDialogue(\"02O1E2ZQR1\", 1)") and requested.is_empty(), "Gabriel won't use e-mail")
	s.press_main("TRANSL")
	check(requested.back() == ["TRANSL", -1], "Gabriel can translate")
	state.ego = "Grace"
	s.press_main("SEARCH")
	check(requested.back() == ["SEARCH", -1], "Grace can search")
	# File list: Grace's one-time hint, directories, selecting a file.
	log.clear()
	s.press_main("FILES")
	check(s.is_file_list_showing() and log.has("sheep wait StartDialogue(\"026Y22Z291\", 1)"), "empty file list hint")
	check(state.get("flag_PlayedEmptyFilelistDialog", false), "hint only once")
	s.hide_file_windows()
	s.files.add_file(19)
	log.clear()
	s.press_main("FILES")
	check(not log.has("sheep wait StartDialogue(\"026Y22Z291\", 1)"), "hint not repeated")
	var texts: Array = []
	for row in s._file_list.get_children():
		if row.get_child_count() > 0 and row.get_child(0) is Label:
			texts.append((row.get_child(0) as Label).text)
	check(texts.has("-Images") and texts.has("  Map") and texts.has("-Licenses"), "directories and files listed")
	s.select_file(19)
	check(not s.is_file_list_showing() and requested.back() == ["ANALYZE", 19], "an image opens Analyze")

	# Add Data: 207A refusal.
	state.tb = "207A"
	log.clear()
	s.press_main("ADDATA")
	check(log.has("sheep wait StartDialogue(\"0264G2ZPF1\", 2)") and not s.is_adding_data(), "nothing to scan at 207A")
	state.tb = "210A"
	# Scanning a new file.
	log.clear()
	s.press_main("ADDATA")
	check(log.has("sheep wait SetTimerSeconds(2); ShowInventory();") and s.is_adding_data(), "awaiting input, inventory shown")
	check(state.get("flag_UsingScanner", false) and state.get("var_SidScanner", -1) == 0, "scanner flag / variable set")
	state.busy = true
	s.advance(0.1)
	check(s.is_adding_data(), "waits while the inventory is open")
	state.busy = false
	state["var_SidScanner"] = 21   # PARCHMENT_1 -> file 20
	s.advance(0.1)
	check(not s.is_adding_data() and not state.get("flag_UsingScanner", true), "scanner flag cleared")
	check(log.has("sfx SIDSCAN.WAV") and s.files.has_file(20), "file 20 scanned in")
	check(s.is_popup_showing() and s._popup_labels[0].text == "** INPUT COMPLETE **", "input complete popup")
	var done_typing := false
	for i in 60:
		s.advance(0.25)
		s._popup_ok.advance(0.25)   # its own _process doesn't run inside _init
		if not s.is_popup_showing():
			done_typing = true
			break
	check(done_typing and s._popup_labels[2].text == "fileParchment1", "types the file name, then presses OK")
	check(log.has("sfx COMPKEYSPACE.WAV"), "enter key sound")
	# Already scanned.
	log.clear()
	s.start_add_data()
	state["var_SidScanner"] = 21
	s.advance(0.1)
	check(log.has("sheep wait StartDialogue(\"02O4G716R1\", 1)") and not s.is_popup_showing(), "Grace: already scanned")
	# Nothing scanned.
	log.clear()
	s.start_add_data()
	s.advance(0.1)
	check(log.has("sheep wait SetTimerSeconds(2);") and not s.files.has_file(-1), "input aborted")
	check(s._add_label.text == "** INPUT ABORTED **", "abort text")
	# Exit.
	var closed := [false]
	s.closed.connect(func() -> void: closed[0] = true)
	s.close()
	check(closed[0] and not s.is_showing(), "exit closes and notifies")
	s.queue_free()
