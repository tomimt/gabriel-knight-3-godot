extends SceneTree

# Checks for scripts/sidney_suspects.gd (GK3SidneySuspects; GK3.exe
# FUN_00654192 link, FUN_00654734 unlink, FUN_006549d1 correct links,
# FUN_00654b53 scores, FUN_00654cc8/cf8 licenses, FUN_0065279f + 17-20 match
# analysis, FUN_00652437 list, first-visit lines). Synthetic data.
# Run with: godot --headless --path <project> --script res://tests/test_sidney_suspects.gd

var checks := 0
var failures := 0

const TEXT := """
[Main Screen]
HomeButton		= MAIN MENU
[Suspects Screen]
ScreenName		= SUSPECTS
Menu1Name 		= OPEN
MenuItem1		= OPEN FILE
Menu2Name		= SUSPECT LIST
Menu2Item1		= MADELINE BUTHANE
Menu2Item2		= VITTORIO BUCHELLI
Menu2Item3		= EMILIO BAZA
Menu2Item4		= ABBE ARNAUD
Menu2Item5		= LADY HOWARD
Menu2Item6		= ESTELLE STILES
Menu2Item7		= JOHN WILKES
Menu2Item8		= LARRY CHESTER
Menu2Item9		= EXCELSIOR MONTREAUX
Menu2Item10		= FRANKLIN MOSELY
Menu3Name 		= LINKS
Menu3Item1		= LINK TO SUSPECT
Menu3Item2		= UN-LINK FILE
Menu3Item4		= MATCH ANALYSIS
Name			= Name:
Nationality		= Nationality:
Vehicle			= Vehicle I.D.:
Notes			= Notes:
Name1			= Madeline Buthane
Name2			= Vittorio Buchelli
Name5			= Lady Howard
Name6			= Estelle Stiles
Name7			= John Wilkes
Name10			= Franklin Mosely
Nationality2	= Italian
VehicleID1		= Van
VehicleID2		= VDG945F
VehicleID5		= FKS427G
VehicleID7		= FED039A
MatchTitle		= Fingerprint Matching Analysis
MatchAnalyze	= Analyzing...
MatchCompare	= Comparing with:
MatchNone		= ** No Match Found **
MatchFound		= ** Match Found **
MatchLink		= LINK TO SUSPECT
MatchClose		= CLOSE
AlreadyLinked	= Already linked.
NoSuspect		= No suspect.
MaxLinks		= Max links.
NoLinks			= No links.
ExistingFP		= Existing FP.
ExistingID		= Existing ID.
ExistingInfo	= Existing info.
kMatchWindowWidth		= 268
kMatchWindowHeight		= 158
"""

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test()
	print("sidney_suspects tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

var log: Array = []
var state := {}

func _make() -> GK3SidneyScreen:
	var t := GK3SidneyFiles.parse_text(TEXT)
	var s := GK3SidneyScreen.new()
	s.files = GK3SidneyFiles.new()
	s.text_lookup = func(section: String, key: String) -> String: return str(t.get(section.to_lower(), {}).get(key.to_lower(), ""))
	s.files.text_lookup = s.text_lookup
	s.run_sheep = func(src: String, done: Callable) -> void:
		log.append(src.replace("wait StartDialogue(\"", "").replace("\", 1)", ""))
		if done.is_valid():
			done.call()
	s.play_sound = func(n: String) -> void: log.append("sfx " + n)
	s.ego_name = func() -> String: return str(state.get("ego", "Grace"))
	s.get_flag = func(n: String) -> bool: return bool(state.get("flag_" + n, false))
	s.set_flag = func(n: String, on: bool) -> void: state["flag_" + n] = on
	s.get_timeblock = func() -> String: return str(state.get("tb", "110A"))
	var u := GK3SidneySuspects.new()
	u.get_flag = s.get_flag
	u.set_flag = func(n: String) -> void:
		state["flag_" + n] = true
		log.append("flag " + n)
	u.change_score = func(e: String) -> void: log.append("score " + e)
	u.ego_name = s.ego_name
	u.get_timeblock = s.get_timeblock
	s.suspects = u
	get_root().add_child(s)
	s.open()
	return s

# Tree order (child indices from the root down): later = drawn and picked on top.
func _order(n: Node) -> Array:
	var path: Array = []
	while n.get_parent() != null:
		path.push_front(n.get_index())
		n = n.get_parent()
	return path

func _above(a: Node, b: Node) -> bool:
	var pa := _order(a)
	var pb := _order(b)
	for i in mini(pa.size(), pb.size()):
		if pa[i] != pb[i]:
			return pa[i] > pb[i]
	return pa.size() > pb.size()

# Visible up to the Sidney screen (the test runs before the tree is live).
func _shown(n: Node, top: Node) -> bool:
	while n != null and n != top:
		if n is CanvasItem and not (n as CanvasItem).visible:
			return false
		n = n.get_parent()
	return true

func _link(u: GK3SidneySuspects, who: int, f: int) -> void:
	u.show_suspect(who)
	u.open_file(f)
	u.link()

func _popup_text(u: GK3SidneySuspects) -> String:
	var text := u.popup.message.text if u.popup.is_open() else ""
	u.popup.hide_popup()
	return text

func _test() -> void:
	state = { "ego": "Grace", "tb": "112P" }
	var s := _make()
	var u := s.suspects
	s.press_main("SUSPT")
	check(u.is_showing() and u.list_size == 8, "Suspects opens with 8 suspects")
	# gengine canvas order: subscreen < file list (2) < menu bar (3) < popup (4).
	# Godot picks GUI input by tree order, so later in the tree = on top.
	check(_above(u._bar, u._window) and _above(u._bar, u._preview), "menu bar above the suspect and file windows")
	check(_above(u._bar, s._file_window), "menu bar above the file list")
	check(_above(u.popup, u._bar), "popup above the menu bar")
	check(_shown(u._bar, s), "menu bar shown with Suspects")
	# First visit line (Grace), once.
	u.show_suspect(1)
	check(log.has("02OC52ZPF1") and state.get("flag_GraceSawSuspects", false), "Grace's first-visit line")
	log.clear()
	u.show_suspect(2)
	check(not log.has("02OC52ZPF1"), "only once")
	# Linking without a suspect.
	var fresh := GK3SidneySuspects.new()
	fresh.screen = s
	fresh.build()
	fresh.open_file(2)
	fresh.link()
	check(_popup_text(fresh) == "No suspect.", "no suspect open")
	# Correct print: scores, shows the print, can't be unlinked.
	log.clear()
	_link(u, 1, 2)
	check(log.has("score e_sidney_suspect_link_fingerprint_buchelli") and u.print_image(1) == "s_vit_fprint", "Buchelli's print linked + scored")
	check(_popup_text(u) == "", "no popup")
	log.clear()
	u.unlink()
	check(log.has("02o9h7z411") and (u.links[1] as Array).has(2), "correct link can't be unlinked")
	# Second print on the same suspect.
	_link(u, 1, 7)
	check(_popup_text(u) == "Existing FP.", "one print per suspect")
	# A wrong (mislabeled) print: shows its image, no score, can be unlinked.
	log.clear()
	_link(u, 6, 10)
	check(u.print_image(6) == "s_vit_fprint" and not str(log).contains("score"), "mislabeled print: wrong image, no score")
	u.unlink()
	check(not (u.links[6] as Array).has(10) and u.print_image(6) == "", "wrong link removed")
	# A file can only go to one suspect.
	_link(u, 6, 2)
	check(_popup_text(u) == "Already linked.", "file already linked")
	# Licenses.
	log.clear()
	_link(u, 1, 33)
	check(u.vehicle_text(1) == "VDG945F" and log.has("flag IDedBuchelliVehicle") and log.has("score e_sidney_suspect_link_license_buchelli"), "Buchelli's license")
	_link(u, 0, 37)
	check(_popup_text(u) == "Existing info.", "Buthane's vehicle is known (Van)")
	check(u.vehicle_text(0) == "Van", "fixed vehicle shown")
	log.clear()
	_link(u, 6, 35)
	check(u.vehicle_text(6) == "FKS427G" and not log.has("flag IDedHowardVehicle") and not str(log).contains("score"), "wrong license: its plate, no flag/score")
	u.unlink()
	# Shared Lady Howard / Estelle license.
	log.clear()
	_link(u, 4, 35)
	check(log.has("flag IDedHowardVehicle") and log.has("flag IDedEstelleVehicle") and log.has("score e_sidney_suspect_link_license_howard"), "LH license sets both vehicle flags")
	_link(u, 5, 35)
	check(_popup_text(u) == "" and (u.links[5] as Array).has(35), "and may also go to Estelle")
	_link(u, 7, 35)
	check(_popup_text(u) == "Already linked.", "but not to anyone else")
	_link(u, 2, 35)
	check(_popup_text(u) == "Already linked.", "not to a third suspect either")
	_link(u, 5, 34)
	check(_popup_text(u) == "Existing ID.", "one license per suspect")
	# Max six links.
	for f in [20, 23, 24, 25, 26]:
		_link(u, 3, f)
	check((u.links[3] as Array).size() == 5, "five links")
	_link(u, 3, 27)
	_link(u, 3, 28)
	check((u.links[3] as Array).size() == 6 and _popup_text(u) == "Max links.", "six at most")
	# Gabriel linking the parchment before 307A.
	state.ego = "Gabriel"
	log.clear()
	_link(u, 2, 21)
	check(log.has("02tx54dpf1") and log.has("flag GabeLinkedParchment1"), "Gabriel's parchment remark")
	check(log.has("02oc52zpf2"), "Gabriel's own first-visit line")
	state.ego = "Grace"
	# Unlink with nothing selected.
	u.show_suspect(8)
	u.unlink()
	check(_popup_text(u) == "No links.", "no links")
	# Match analysis: Buchelli's blood (file 12), his print is linked to him.
	state.tb = "307A"
	_link(u, 0, 3)   # Buthane's print
	log.clear()
	u.open_file(12)
	u.start_match()
	check(u._match.visible and log.has("sfx WORKING3.WAV") and log.has("flag MatchedBuchelli"), "match started, flag set at start")
	for i in 30:
		u.advance(0.5)
		if not u.is_matching():
			break
	check(u._match_status.text == "** Match Found **" and u.suspect == 1, "match found: Buchelli opened")
	check(log.has("score e_sidney_analysis_link_manuscript_prints_buchelli") and log.has("027x65q3L2"), "match score + line")
	check(u._match_link.enabled and u._match_close.enabled, "buttons enabled")
	log.clear()
	u._match_link.activated.emit()
	check((u.links[1] as Array).has(12) and log.has("score e_sidney_analysis_link_manuscript_prints_buchelli") and not u._match.visible, "linking the blood print now counts as correct")
	# LSR print, Estelle's print not linked: no match, Grace's line once.
	log.clear()
	u.open_file(19)
	u.start_match()
	for i in 40:
		u.advance(0.5)
		if not u.is_matching():
			break
	check(u._match_status.text == "** No Match Found **" and log.has("02oX660SL1"), "LSR print: no match + line")
	log.clear()
	u.start_match()
	for i in 40:
		u.advance(0.5)
	check(not log.has("02oX660SL1"), "line only once")
	state.ego = "Gabriel"
	log.clear()
	u.start_match()
	check(log == ["02o7a2zqr1"], "Gabriel doesn't do match analysis")
	state.ego = "Grace"
	# List growth: Montreaux at 202P, Mosely at 205P with his print.
	u.hide()
	check(not _shown(u._bar, s) and not _shown(u.popup.get_parent(), s), "menu bar and popup hide with Suspects")
	s.close()
	state.tb = "202P"
	s.open()
	s.press_main("SUSPT")
	check(u.list_size == 9, "Montreaux added at 202P")
	s.close()
	state.tb = "205P"
	state["flag_GotPMoselyPrint"] = true
	s.open()
	check(s.is_popup_showing(), "opening Sidney adds Mosely's print file first (input popup)")
	s._popup.visible = false   # let the typed popup finish
	s.press_main("SUSPT")
	check(u.list_size == 10 and u.suspect == 9 and (u.links[9] as Array).has(8) and u.print_image(9) == "s_mos_fprint", "Mosely added with his print linked")
	# State.
	var other := GK3SidneySuspects.new()
	other.set_state(u.get_state())
	check(other.links[1] == u.links[1] and other.list_size == 10 and other.suspect == 9, "state round trip")
	s.queue_free()
