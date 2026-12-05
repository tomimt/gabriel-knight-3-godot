extends RefCounted
class_name GK3SidneySuspects

# GK3SidneySuspects — Sidney's Suspects subscreen. Ported from GK3.exe (analysis
# doc, "Sidney Suspects"); gengine SidneySuspects gave the structure.
#
# Files use the exe's 1-based numbers (file id + 1). Suspects 0-9: Buthane,
# Buchelli, Emilio, Arnaud, Lady Howard, Estelle, Wilkes, Larry, Montreaux,
# Mosely (ESIDNEY.TXT Name/Nationality/VehicleID 1-10).
#
# Linking the open file to the open suspect (FUN_00654192):
#   no suspect                    -> NoSuspect
#   file linked elsewhere         -> AlreadyLinked (the Lady Howard license and
#                                    both parchments may go to both Lady Howard
#                                    and Estelle: FUN_0065491a / FUN_00654972)
#   print (1-11), suspect has one -> ExistingFP
#   license (33-37), has vehicle  -> ExistingInfo (Buthane/Larry/Montreaux, whose
#                                    vehicle is known) or ExistingID
#   six links already             -> MaxLinks
#   otherwise linked: a print shows its image (table 0x729f84, even when wrong),
#   a license shows its plate (VehicleID<n>, FUN_00654cc8) and on the right
#   suspect sets IDed<X>Vehicle (FUN_00654cf8). Gabriel linking the map or a
#   parchment before 307A says 02tx54dpf1 once (GabeLinked*). A correct link
#   (FUN_006549d1) scores its event (FUN_00654b53).
# Un-linking (FUN_00654734): NoLinks without a selection; correct links refuse
#   (Gabriel 2fl8s27as1, otherwise 02o9h7z411); others are removed.
# Match analysis (FUN_0065279f and the 17-20 messages), Grace only (Gabriel:
#   02o7a2zqr1; the LSR print: 02ox660qr1): the match is the suspect whose linked
#   print is the owner's (Buchelli's blood: file 2, else the mislabeled 10;
#   Buthane: 3; Mosely: 8; Estelle's LSR print: 4). Matched<X> is set when that
#   is the right suspect. Each suspect with a print is shown 1.5 s; the result
#   opens the matched suspect and scores by suspect (0 Buthane, 1 Buchelli,
#   5 Estelle, 9 Mosely), or says "no match" (LSR: Grace's 02oX660SL1 once).
#   The scan video (EstLSRScan etc.) isn't played: the compare image shows.
# Opening a suspect before 205P plays the ego's first-visit line once
#   (GabeSawSuspects 02oc52zpf2 / GraceSawSuspects 02OC52ZPF1).
# The list adds Montreaux from 202P, and Mosely (with his print linked) from
#   205P once GotPMoselyPrint is set (FUN_00652437).

const SUSPECTS := 10
const FIXED_VEHICLE := [0, 7, 8]
const MAX_LINKS := 6
const LSR_PRINT := 19
# File icons (exe table 0x729eec; "<prefix>3").
const ICONS := ["", "Abbeprnt", "Buchprnt", "madprnt", "estprnt", "lhoprnt", "Montprnt", "wilkesprnt",
	"MoselyPrint_", "larprnt", "VitprntWilkesname", "wilkwbuchprnt", "Manu1Print_", "Manu2Print_",
	"Manu3Print_", "Manu4Print", "Manu5Print", "Manu6Print", "lsrprintgrace_", "lsrprintestelle_",
	"map", "Parch1_", "Parch2_", "poutomb", "tempstant", "Stastp", "Symbolnote", "Sumnote", "abbetape",
	"buchtape", "sidfile_", "sidfile_", "sidfile_", "BucLicPlate", "EmlLicPlate", "LahoEstLic",
	"MosLicPlate", "WilLicPlate"]
# Print images by file (exe table 0x729f84).
const PRINT_IMAGES := { 1: "s_abe_fprint", 2: "s_vit_fprint", 3: "s_mad_fprint", 4: "s_est_fprint",
	5: "s_lho_fprint", 6: "s_mon_fprint", 7: "s_wil_fprint", 8: "s_mos_fprint", 9: "s_lar_fprint",
	10: "s_vit_fprint", 11: "s_wil_fprint", 12: "buch_bld_print", 13: "buth_bld_print",
	14: "mos_bld_print", 19: "est_lsr_print" }
# Correct links (FUN_006549d1): file -> suspects (+ a flag that must be set).
const CORRECT := { 1: [3], 2: [1], 3: [0], 4: [5], 5: [4], 6: [8], 7: [6], 8: [9], 9: [7],
	33: [1], 34: [2], 35: [4, 5], 36: [9], 37: [6] }
const CORRECT_WITH_FLAG := { 12: [1, "MatchedBuchelli"], 13: [0, "MatchedButhane"],
	14: [9, "MatchedMosely"], 18: [5, "MatchedEstelle"] }
# Score per correct link (FUN_00654b53).
const LINK_SCORES := { 1: "e_sidney_suspect_link_fingerprint_abbe", 2: "e_sidney_suspect_link_fingerprint_buchelli",
	3: "e_sidney_suspect_link_fingerprint_buthane", 4: "e_sidney_suspect_link_fingerprint_estelle",
	5: "e_sidney_suspect_link_fingerprint_howard", 6: "e_sidney_suspect_link_fingerprint_montreaux",
	7: "e_sidney_suspect_link_fingerprint_wilkes", 9: "e_sidney_suspect_link_fingerprint_larry",
	12: "e_sidney_analysis_link_manuscript_prints_buchelli", 13: "e_sidney_analysis_link_manuscript_prints_buthane",
	14: "e_sidney_analysis_link_manuscript_prints_mosley", 19: "e_sidney_suspect_link_fingerprint_lsr_unknown",
	33: "e_sidney_suspect_link_license_buchelli", 34: "e_sidney_suspect_link_license_emilio",
	35: "e_sidney_suspect_link_license_howard", 36: "e_sidney_suspect_link_license_mosely",
	37: "e_sidney_suspect_link_license_wilkes" }
# License -> VehicleID<n> (FUN_00654cc8) and the flags set on the right suspect (FUN_00654cf8).
const LICENSE_VEHICLE := { 33: 2, 34: 3, 35: 5, 36: 10, 37: 7 }
const LICENSE_FLAGS := { 33: [[1], ["IDedBuchelliVehicle"]], 34: [[2], ["IDedEmilioVehicle"]],
	35: [[4, 5], ["IDedHowardVehicle", "IDedEstelleVehicle"]], 36: [[9], ["IDedMoselyVehicle"]],
	37: [[6], ["IDedWilkesVehicle"]] }
const GABE_LINK_FLAGS := { 20: "GabeLinkedMap", 21: "GabeLinkedParchment1", 22: "GabeLinkedParchment2" }
# Match analysis: file -> [owner's print file, fallback print file, owner, flag, compare image].
const MATCH := { 12: [2, 10, 1, "MatchedBuchelli", "buch_bld_compare"], 13: [3, -1, 0, "MatchedButhane", "buth_bld_compare"],
	14: [8, -1, 9, "MatchedMosely", "mos_bld_compare"], 19: [4, -1, 5, "MatchedEstelle", "est_lsr_compare"] }
const MATCH_RESULTS := { 0: ["e_sidney_analysis_link_manuscript_prints_buthane", "027x65q3L1"],
	1: ["e_sidney_analysis_link_manuscript_prints_buchelli", "027x65q3L2"],
	5: ["e_sidney_suspect_link_fingerprint_lsr_unknown", "02ox660sj1"],
	9: ["e_sidney_analysis_link_manuscript_prints_mosley", "027x65q3L3"] }
const MATCH_STEP := 1.5
# The matched print marked in red (exe table 0x729fac, by file).
const RED_PRINTS := { 12: "buch_red_bld_print", 13: "buth_red_bld_print", 14: "mos_red_bld_print", 19: "est_red_lsr_print" }

var screen: GK3SidneyScreen
var files: GK3SidneyFiles
var get_flag := Callable()        # (name) -> bool
var set_flag := Callable()        # (name)
var change_score := Callable()    # (event)
var ego_name := Callable()        # () -> String
var get_timeblock := Callable()   # () -> String

# State (saved).
var suspect := -1                 # open suspect
var file := 0                     # open file (1-based, 0 = none)
var links: Array = []             # per suspect: [files]
var selected: Array = []          # per suspect: selected link index or -1
var notes: Array = []
var list_size := 8                # suspects in the list

var _root: Control
var _bar: GK3SidneyScreen.SidMenuBar
var _list_menu := -1
var _window: Control
var _fields := {}
var _print: TextureRect
var _notes: TextEdit
var _slots: Array = []
var _preview: Control
var _preview_label: Label
var _preview_icon: TextureRect
var popup: GK3SidneyScreen.SidPopup
var _match: Control
var _match_print: TextureRect
var _match_status: Label
var _match_name: Label
var _match_link: GK3SidneyScreen.SidButton
var _match_close: GK3SidneyScreen.SidButton
var _match_target := -1
var _match_index := 0
var _match_lsr := false
var _match_timer := -1.0
var _match_stage := ""


func _init() -> void:
	links = []
	selected = []
	notes = []
	for i in SUSPECTS:
		links.append([])
		selected.append(-1)
		notes.append("")

func _t(key: String) -> String:
	return screen.text("Suspects Screen", key)

func _flag(name: String) -> bool:
	return get_flag.is_valid() and bool(get_flag.call(name))

func _set_on(name: String) -> void:
	if set_flag.is_valid():
		set_flag.call(name)

func _score(event: String) -> void:
	if change_score.is_valid():
		change_score.call(event)

func _ego() -> String:
	return str(ego_name.call()) if ego_name.is_valid() else "Grace"

func _gabriel() -> bool:
	return _ego().nocasecmp_to("Gabriel") == 0

func _tb() -> int:
	return GK3TimeblockRules.order_of(str(get_timeblock.call())) if get_timeblock.is_valid() else 0

static func is_print(f: int) -> bool:
	return f >= 1 and f <= 11

static func is_license(f: int) -> bool:
	return f >= 33 and f <= 37

func linked_to(f: int) -> Array:
	var who: Array = []
	for i in SUSPECTS:
		if (links[i] as Array).has(f):
			who.append(i)
	return who

func has_print(s: int) -> bool:
	for f in links[s]:
		if is_print(int(f)):
			return true
	return false

func has_vehicle(s: int) -> bool:
	if FIXED_VEHICLE.has(s):
		return true
	for f in links[s]:
		if is_license(int(f)):
			return true
	return false

# FUN_006549d1.
func is_correct(f: int, s: int) -> bool:
	if CORRECT.has(f):
		return (CORRECT[f] as Array).has(s)
	if CORRECT_WITH_FLAG.has(f):
		return int(CORRECT_WITH_FLAG[f][0]) == s and _flag(str(CORRECT_WITH_FLAG[f][1]))
	return false

func vehicle_text(s: int) -> String:
	if FIXED_VEHICLE.has(s):
		return _t("VehicleID%d" % (s + 1))
	for f in links[s]:
		if is_license(int(f)):
			return _t("VehicleID%d" % LICENSE_VEHICLE[int(f)])
	return ""

func print_image(s: int) -> String:
	for f in links[s]:
		if is_print(int(f)):
			return str(PRINT_IMAGES.get(int(f), ""))
	return ""

# The suspect whose linked print is file f (FUN_006528f2).
func suspect_with_print(f: int) -> int:
	for i in SUSPECTS:
		if i < list_size and (links[i] as Array).has(f):
			return i
	return -1


# ---- Linking ----

func link() -> void:
	if suspect < 0:
		_popup("NoSuspect")
		return
	if file <= 0:
		return
	var s := suspect
	var f := file
	var others := linked_to(f)
	if not others.is_empty() and not _shared_ok(f, s):
		_popup("AlreadyLinked")
	elif is_print(f) and has_print(s):
		_popup("ExistingFP")
	elif is_license(f) and has_vehicle(s):
		_popup("ExistingInfo" if FIXED_VEHICLE.has(s) else "ExistingID")
	elif (links[s] as Array).size() >= MAX_LINKS:
		_popup("MaxLinks")
	else:
		(links[s] as Array).append(f)
		selected[s] = (links[s] as Array).size() - 1
		if is_license(f) and LICENSE_FLAGS.has(f) and (LICENSE_FLAGS[f][0] as Array).has(s):
			for flag in LICENSE_FLAGS[f][1]:
				_set_on(flag)
		if _gabriel() and _tb() < GK3TimeblockRules.order_of("307A") and GABE_LINK_FLAGS.has(f) and not _flag(GABE_LINK_FLAGS[f]):
			_set_on(GABE_LINK_FLAGS[f])
			screen.run_dialogue("02tx54dpf1", 1)
		if is_correct(f, s) and LINK_SCORES.has(f):
			_score(LINK_SCORES[f])
		_refresh()
		if _match != null:
			_match.visible = false

# The Lady Howard license (35) and parchments (21, 22) may go to both Lady
# Howard (4) and Estelle (5): allowed when the other one holds it and no one else.
func _shared_ok(f: int, s: int) -> bool:
	if not (f == 35 or f == 21 or f == 22) or (s != 4 and s != 5):
		return false
	var other := 5 if s == 4 else 4
	var who := linked_to(f)
	return who.size() == 1 and int(who[0]) == other

func unlink() -> void:
	if suspect < 0 or int(selected[suspect]) < 0:
		_popup("NoLinks")
		return
	var s := suspect
	var f := int(links[s][selected[s]])
	if is_correct(f, s):
		screen.run_dialogue("2fl8s27as1" if _gabriel() else "02o9h7z411", 1)
		return
	(links[s] as Array).remove_at(int(selected[s]))
	selected[s] = (links[s] as Array).size() - 1
	_refresh()

func select_link(index: int) -> void:
	if suspect >= 0 and index < (links[suspect] as Array).size():
		selected[suspect] = index
		_refresh()

func _popup(key: String) -> void:
	popup.reset()
	popup.set_text(_t(key), HORIZONTAL_ALIGNMENT_CENTER)
	popup.show_ok()


# ---- Match analysis ----

func start_match() -> void:
	if _gabriel():
		screen.run_dialogue("02o7a2zqr1", 1)
		return
	_match_target = -1
	_match_lsr = false
	if MATCH.has(file):
		var m: Array = MATCH[file]
		if file == LSR_PRINT:
			_match_lsr = true
		_match_target = suspect_with_print(int(m[0]))
		if _match_target == int(m[2]):
			_set_on(m[3])
		elif _match_target == -1 and int(m[1]) > 0:
			_match_target = suspect_with_print(int(m[1]))
	_match_print.texture = screen.texture(str(PRINT_IMAGES.get(file, "")))
	_match_status.text = _t("MatchAnalyze")
	_match_name.text = ""
	_match_link.set_enabled(false)
	_match_close.set_enabled(false)
	_match.visible = true
	screen.sound("WORKING3.WAV")
	_match_stage = "compare"
	_match_timer = MATCH_STEP

func _match_compare() -> void:
	if MATCH.has(file):
		_match_print.texture = screen.texture(str(MATCH[file][4]))
	_match_status.text = _t("MatchCompare")
	_match_index = 0
	_match_next()

func _match_next() -> void:
	while _match_index < SUSPECTS:
		var i := _match_index
		if i < list_size and has_print(i):
			_match_name.text = _t("Name%d" % (i + 1))
			_match_print.texture = screen.texture(print_image(i))
			_match_stage = "result" if i == _match_target else "next"
			if _match_stage == "next":
				_match_index += 1
			_match_timer = MATCH_STEP
			return
		_match_index += 1
	_match_result()

func _match_result() -> void:
	_match_stage = ""
	if _match_target == -1:
		_match_status.text = _t("MatchNone")
		_match_name.text = ""
		_match_close.set_enabled(true)
		if _match_lsr and not _flag("PlayedEstelleFPDialog"):
			_set_on("PlayedEstelleFPDialog")
			screen.run_dialogue("02oX660SL1", 1)
		return
	_match_status.text = _t("MatchFound")
	_match_name.text = _t("Name%d" % (_match_target + 1))
	if RED_PRINTS.has(file):
		_match_print.texture = screen.texture(RED_PRINTS[file])
	_match_link.set_enabled(true)
	_match_close.set_enabled(true)
	show_suspect(_match_target)
	if MATCH_RESULTS.has(_match_target):
		_score(MATCH_RESULTS[_match_target][0])
		screen.run_dialogue(MATCH_RESULTS[_match_target][1], 1)

func is_matching() -> bool:
	return _match_stage != ""


# ---- UI ----

func is_showing() -> bool:
	return _root != null and _root.visible

func build() -> void:
	if _root != null:
		return
	_root = screen.make_subscreen("Suspects")
	screen.make_main_menu_button(_root, hide)
	_bar = GK3SidneyScreen.SidMenuBar.new(screen, _t("ScreenName"))
	screen.add_menu_bar(_root, _bar)
	var open_menu := _bar.add_dropdown(_t("Menu1Name"))
	_bar.add_choice(open_menu, _t("MenuItem1"), func() -> void:
		screen.show_files(func(id: int) -> void: open_file(id + 1)))
	_list_menu = _bar.add_dropdown(_t("Menu2Name"))
	var link_menu := _bar.add_dropdown(_t("Menu3Name"))
	_bar.add_choice(link_menu, _t("Menu3Item1"), link)
	_bar.add_choice(link_menu, _t("Menu3Item2"), unlink)
	_bar.add_separator(link_menu)
	_bar.add_choice(link_menu, _t("Menu3Item4"), start_match)
	_build_window()
	_build_preview()
	_build_match()
	popup = screen.make_popup(_root)

# The suspect window: 432x325 at (181, 92) (FUN_00652603); inner layout from gengine.
func _build_window() -> void:
	_window = screen.make_window(_root, Vector2(432, 325), Vector2(181, 92))
	(_window.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 128.0 / 255.0)
	_window.visible = false
	screen.make_divider(_window, 76)
	var print_box := screen.make_window(_window, Vector2(70, 77), Vector2.ZERO)
	(print_box.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 0)
	_print = TextureRect.new()
	_print.position = Vector2(14, 13)
	_print.mouse_filter = Control.MOUSE_FILTER_IGNORE
	print_box.add_child(_print)
	for f in [["Name", 12], ["Nationality", 32], ["Vehicle", 52]]:
		screen.make_label(_window, _t(f[0]), "SID_TEXT_14", Vector2(78, f[1]), Vector2(100, 16))
		var box := screen.make_window(_window, Vector2(245, 18), Vector2(178, f[1] - 2))
		box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_fields[f[0]] = screen.make_label(box, "", "SID_TEXT_14", Vector2(4, 1), Vector2(237, 15))
	var notes_head := screen.make_window(_window, Vector2(57, 18), Vector2(0, 76))
	(notes_head.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 0)
	screen.make_label(notes_head, _t("Notes"), "SID_TEXT_14", Vector2(8, 2), Vector2(48, 14))
	_notes = TextEdit.new()
	_notes.position = Vector2(9, 98)
	_notes.size = Vector2(406, 134)
	_notes.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_notes.add_theme_font_override("font", screen._font("SID_TEXT_14").font)
	_notes.add_theme_font_size_override("font_size", int(screen._font("SID_TEXT_14").size))
	_notes.add_theme_color_override("font_color", screen._font("SID_TEXT_14").color)
	_notes.add_theme_color_override("caret_color", Color8(198, 170, 41))
	for style in ["normal", "focus", "read_only"]:
		_notes.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	_notes.text_changed.connect(func() -> void:
		if suspect >= 0:
			notes[suspect] = _notes.text.substr(0, 500))
	_window.add_child(_notes)
	screen.make_divider(_window, 250)
	# Six evidence slots, 70x57 at y 251 (FUN_00654192).
	for i in MAX_LINKS:
		var slot := screen.make_window(_window, Vector2(70, 57), Vector2(i * 70, 251))
		(slot.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 0)
		var head := GK3SidneyScreen.Box.new(screen)
		head.size = Vector2(70, 18)
		slot.add_child(head)
		var label := screen.make_label(slot, "", "SID_TEXT_14", Vector2(4, 2), Vector2(62, 14))
		var icon := TextureRect.new()
		icon.position = Vector2(19, 22)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		slot.add_child(icon)
		var index := i
		slot.gui_input.connect(func(event: InputEvent) -> void:
			if event is InputEventMouseButton and event.pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
				select_link(index))
		slot.visible = false
		_slots.append({ "root": slot, "head": head, "label": label, "icon": icon })

# The open file (gengine SidneyUtil::CreateFilePreviewWindow), at (13, 92).
func _build_preview() -> void:
	_preview = screen.make_window(_root, Vector2(153, 167), Vector2(13, 92))
	(_preview.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 128.0 / 255.0)
	screen.make_divider(_preview, 17)
	_preview_label = screen.make_label(_preview, "", "SID_TEXT_14", Vector2(8, 2), Vector2(137, 14))
	_preview_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_preview_icon = TextureRect.new()
	_preview_icon.position = Vector2(29, 44)
	_preview_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview.add_child(_preview_icon)
	_preview.visible = false

# Match window from ESIDNEY.TXT's layout values (kMatchWindowWidth 268 ...).
func _build_match() -> void:
	var size := Vector2(_k("kMatchWindowWidth", 268), _k("kMatchWindowHeight", 158))
	_match = screen.make_window(_root, size, ((GK3SidneyScreen.DESKTOP_SIZE - size) / 2.0 + Vector2(0, 15)).floor())
	_match.visible = false
	screen.make_divider(_match, 18)
	var title := screen.make_label(_match, _t("MatchTitle"), "SID_TEXT_14", Vector2(0, 1), Vector2(size.x, 16))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var print_box := screen.make_window(_match, Vector2(49, 59), Vector2(_k("kMatchPrintBoxX", 18), 18.0 + _k("kMatchPrintBoxY", 14)))
	(print_box.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 0)
	_match_print = TextureRect.new()
	_match_print.position = Vector2(4, 4)
	_match_print.mouse_filter = Control.MOUSE_FILTER_IGNORE
	print_box.add_child(_match_print)
	var status_w := _k("kMatchStatusTextWidth", 170)
	var status_box := screen.make_window(_match, Vector2(status_w, 18), Vector2(_k("kMatchStatusTextX", 85), 18.0 + _k("kMatchStatusTextY", 29) - 14.0))
	(status_box.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 0)
	_match_status = screen.make_label(status_box, "", "SID_TEXT_14_GRN", Vector2(0, 1), Vector2(status_w, 16))
	_match_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_match_name = screen.make_label(_match, "", "SID_TEXT_14", Vector2(_k("kMatchStatusTextX", 85), 18.0 + _k("kMatchStatusTextY", 29) + 12.0), Vector2(status_w, 18))
	_match_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var bw := _k("kMatchButtonWidth", 112)
	var gap := _k("kMatchButtonSpace", 20)
	var bx := (size.x - bw * 2 - gap) / 2.0
	_match_link = GK3SidneyScreen.SidButton.new(screen, _t("MatchLink"))
	_match_link.size = Vector2(bw, 13)
	_match_link.position = Vector2(bx, _k("kMatchCloseButtonY", 133))
	_match_link.activated.connect(link)
	_match.add_child(_match_link)
	_match_close = GK3SidneyScreen.SidButton.new(screen, _t("MatchClose"))
	_match_close.size = Vector2(bw, 13)
	_match_close.position = Vector2(bx + bw + gap, _k("kMatchCloseButtonY", 133))
	_match_close.activated.connect(func() -> void: _match.visible = false)
	_match.add_child(_match_close)

func _k(key: String, fallback: float) -> float:
	var value := _t(key)
	return float(value) if value.is_valid_float() else fallback

func show() -> void:
	build()
	_update_list()
	_root.visible = true
	_refresh()

func hide() -> void:
	if _root != null:
		_root.visible = false
		if popup != null:
			popup.hide_popup()
		screen.hide_file_windows()

# FUN_00652437: Montreaux from 202P; Mosely (his print auto-linked) from 205P
# with GotPMoselyPrint.
func _update_list() -> void:
	var tb := _tb()
	while _bar.choices(_list_menu).size() < list_size:
		_add_list_entry(_bar.choices(_list_menu).size())
	if tb >= GK3TimeblockRules.order_of("202P") and list_size < 9:
		list_size = 9
		_add_list_entry(8)
	if _flag("GotPMoselyPrint") and tb >= GK3TimeblockRules.order_of("205P") and list_size < 10:
		list_size = 10
		_add_list_entry(9)
		show_suspect(9)
		file = 8
		link()

func _add_list_entry(i: int) -> void:
	_bar.add_choice(_list_menu, _t("Menu2Item%d" % (i + 1)), func() -> void: show_suspect(i))

func open_file(f: int) -> void:
	file = f
	_refresh()

func show_suspect(i: int) -> void:
	if i < 0 or i >= SUSPECTS:
		return
	suspect = i
	_refresh()
	# First visit before 205P: the ego's line, once per ego.
	if _tb() < GK3TimeblockRules.order_of("205P"):
		if not _gabriel() and not _flag("GraceSawSuspects"):
			_set_on("GraceSawSuspects")
			screen.run_dialogue("02OC52ZPF1", 1)
		elif _gabriel() and not _flag("GabeSawSuspects"):
			_set_on("GabeSawSuspects")
			screen.run_dialogue("02oc52zpf2", 1)

func _refresh() -> void:
	if _root == null:
		return
	_preview.visible = file > 0
	if file > 0:
		_preview_label.text = files.display_name(file - 1) if files != null else str(file)
		var icon := screen.texture(ICONS[file] + "9") if file < ICONS.size() else null
		if icon == null and file < ICONS.size():
			icon = screen.texture(ICONS[file] + "3")
		_preview_icon.texture = icon
		if icon != null:
			_preview_icon.size = icon.get_size()
			_preview_icon.position = ((Vector2(153, 150) - icon.get_size()) / 2.0 + Vector2(0, 17)).floor()
	_window.visible = suspect >= 0
	if suspect < 0:
		return
	(_fields["Name"] as Label).text = _t("Name%d" % (suspect + 1))
	(_fields["Nationality"] as Label).text = _t("Nationality%d" % (suspect + 1))
	(_fields["Vehicle"] as Label).text = vehicle_text(suspect)
	var image := print_image(suspect)
	_print.texture = screen.texture(image) if image != "" else null
	if _notes.text != str(notes[suspect]):
		_notes.text = str(notes[suspect])
	var list: Array = links[suspect]
	for i in MAX_LINKS:
		var slot: Dictionary = _slots[i]
		(slot.root as Control).visible = i < list.size()
		if i < list.size():
			var f := int(list[i])
			(slot.label as Label).text = files.display_name(f - 1) if files != null else str(f)
			(slot.icon as TextureRect).texture = screen.texture(ICONS[f] + "3") if f < ICONS.size() else null
			(slot.head as GK3SidneyScreen.Box).set_gold(i == int(selected[suspect]))

func get_state() -> Dictionary:
	return { "suspect": suspect, "file": file, "links": links.duplicate(true), "selected": selected.duplicate(),
		"notes": notes.duplicate(), "list": list_size }

func set_state(state: Dictionary) -> void:
	_init()
	suspect = int(state.get("suspect", -1))
	file = int(state.get("file", 0))
	var l: Array = state.get("links", [])
	for i in mini(l.size(), SUSPECTS):
		for f in l[i]:
			(links[i] as Array).append(int(f))
	var sel: Array = state.get("selected", [])
	for i in mini(sel.size(), SUSPECTS):
		selected[i] = int(sel[i])
	var n: Array = state.get("notes", [])
	for i in mini(n.size(), SUSPECTS):
		notes[i] = str(n[i])
	list_size = int(state.get("list", 8))

func advance(delta: float) -> void:
	if _match_timer > 0.0:
		_match_timer -= delta
		if _match_timer <= 0.0:
			match _match_stage:
				"compare":
					_match_compare()
				"next":
					_match_next()
				"result":
					_match_result()
