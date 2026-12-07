extends SceneTree

# Checks for scripts/driving_screen.gd (gengine DrivingScreen /
# DrivingScreenBlip): PATHDATA.TXT parsing, button enable rules, destinations
# and bike locations, follow / idle routes, blip movement along segments, the
# follow-done endings, button special cases, soundtracks and flashing.
# Synthetic data.
# Run with: godot --headless --path <project> --script res://tests/test_driving_screen.gd

var checks := 0
var failures := 0

# A tiny map: A -(S1, 3 points)-> B -(no segment)-> C; B -> A walks S1 backward.
const PATHS := """
// test paths
NodeBegin A
Location 10,20
LinksBegin
B S1 true
LinksEnd
NodeBegin B
Location 40,20
LinksBegin
A S1 false
C NONE true
LinksEnd
NodeBegin C
Location 40,60
LinksBegin
LinksEnd
SegmentBegin S1
Point 20,20
Point 30,20
Point 35,20
"""

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test_timeblock_order()
	_test_parse()
	_test_enable_rules()
	_test_destinations()
	_test_routes()
	_test_blip_path()
	_test_blip_loop_and_follow()
	_test_screen()
	_test_hover()
	print("driving_screen tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

# GK3.exe FUN_0047dedc: c_zoom over a button, c_point elsewhere; the swoosh
# only when the hovered button changes (+0x1cc).
func _test_hover() -> void:
	var D := GK3DrivingScreen
	check(D.hover_step("", "") == { "cursor": "C_POINT", "swoosh": false }, "nothing hovered: c_point")
	check(D.hover_step("", "LER") == { "cursor": "C_POINT", "swoosh": false }, "leaving a button: c_point, no sound")
	check(D.hover_step("LER", "") == { "cursor": "C_ZOOM", "swoosh": true }, "entering a button: c_zoom + swoosh")
	check(D.hover_step("LER", "LER") == { "cursor": "C_ZOOM", "swoosh": false }, "same button: no repeat swoosh")
	check(D.hover_step("CSD", "LER").swoosh, "moving between buttons swooshes")

func _test_timeblock_order() -> void:
	check(GK3DrivingScreen.timeblock_order("110A") == 110, "110A")
	check(GK3DrivingScreen.timeblock_order("102P") == 114, "102P = 14h")
	check(GK3DrivingScreen.timeblock_order("212P") == 212, "noon")
	check(GK3DrivingScreen.timeblock_order("202A") < GK3DrivingScreen.timeblock_order("207A"), "202A before 207A")

func _test_parse() -> void:
	var d := GK3DrivingScreen.parse_path_data(PATHS)
	check(d.nodes.size() == 3, "3 nodes")
	check(d.nodes.A.point == Vector2(10, 20), "A location")
	check(d.nodes.A.links.size() == 1 and d.nodes.A.links[0].to == "B" and d.nodes.A.links[0].forward, "A -> B forward")
	check(d.nodes.B.links.size() == 2 and not d.nodes.B.links[0].forward, "B -> A backward")
	check(d.segments.S1.size() == 3 and d.segments.S1[2] == Vector2(35, 20), "segment points")

func _state(tb: String, counts := {}, flags := {}, follow := 0) -> Dictionary:
	return { "timeblock": tb, "counts": counts, "flags": flags, "follow": follow }

func _test_enable_rules() -> void:
	var e := GK3DrivingScreen.enabled_buttons(_state("110A"))
	check(e.LHE and e.PLO and e.RL1 and e.RLC and e.TR1, "always-on buttons")
	check(not e.ARM and not e.CSE and not e.POU and not e.BEC and not e.MCB and not e.TRE and not e.BMB, "day 1 morning: later sites off")
	check(not e.CSD and not e.LHM and not e.LER and not e.WOD, "follow sites off before following")
	e = GK3DrivingScreen.enabled_buttons(_state("102P", { "BUTHANE:FOLLOW": 2 }))
	check(e.CSD and e.LHM and not e.LER, "after the Buthane chase (FOLLOW 2): CSD/LHM")
	e = GK3DrivingScreen.enabled_buttons(_state("102P", { "BUTHANE:FOLLOW": 1 }, {}, GK3DrivingScreen.FOLLOW_BUTHANE))
	check(not e.CSD, "FOLLOW 1 (chase not finished): CSD hidden")
	e = GK3DrivingScreen.enabled_buttons(_state("104P"))
	check(e.CSD and e.LHM and e.LER and not e.WOD, "104P opens CSD/LHM/LER")
	e = GK3DrivingScreen.enabled_buttons(_state("202A"))
	check(e.ARM and e.CSE and e.POU, "202A special case")
	e = GK3DrivingScreen.enabled_buttons(_state("207A"))
	check(e.POU and not e.ARM and not e.CSE, "207A: POU only")
	e = GK3DrivingScreen.enabled_buttons(_state("312P", {}, { "MARKEDTHESITE": true }))
	check(e.BEC and e.MCB and e.TRE and e.WOD and not e.BMB, "312P with the site marked (BMB opens at 303P, after noon)")
	e = GK3DrivingScreen.enabled_buttons(_state("303P"))
	check(e.BMB and not e.BEC, "303P: BMB, hexagram closed")
	e = GK3DrivingScreen.enabled_buttons(_state("312P"))
	check(not e.TRE, "TRE needs MarkedTheSite")
	e = GK3DrivingScreen.enabled_buttons(_state("207A", { "VIEW_OF_ORANGE_ROCK:BINOCULARS": 1 }))
	check(e.BMB, "BMB after spotting the rock")

func _test_destinations() -> void:
	var d := GK3DrivingScreen.destination_for("TRE", "312P")
	check(d.location == "PLO" and d.bike == 12, "TRE -> PLO")
	d = GK3DrivingScreen.destination_for("PL6", "110A")
	check(d.location == "PL6" and d.bike == 9, "PL6 outside the gate")
	d = GK3DrivingScreen.destination_for("PL6", "212P")
	check(d.location == "CSE" and d.bike == 15, "PL6 inside the gate at 212P")
	d = GK3DrivingScreen.destination_for("PL5", "110A")
	check(d.bike == 0, "PL5 bike 0")
	d = GK3DrivingScreen.destination_for("LHM", "110A")
	check(d.location == "LHM" and d.bike == -1, "unknown bike location untouched")

func _test_routes() -> void:
	var r := GK3DrivingScreen.follow_route(GK3DrivingScreen.FOLLOW_BUTHANE, "PL3")
	check(r.path.back() == "PL2" and r.color == GK3DrivingScreen.BUTHANE_COLOR, "Buthane ends at PL2")
	r = GK3DrivingScreen.follow_route(GK3DrivingScreen.FOLLOW_LADY_HOWARD, "PLO")
	check(r.path[0] == "PLO" and r.path.back() == "PLO" and r.path.size() == 12, "Lady Howard circuit from PLO")
	r = GK3DrivingScreen.follow_route(GK3DrivingScreen.FOLLOW_JAMES_MEN, "MOP")
	check(r.path[0] == "MOP" and r.path.back() == "LHE", "James' men from RLC")
	check(GK3DrivingScreen.follow_route(3, "PLO").is_empty(), "mode 3 (Mosely) unused")
	var idle := GK3DrivingScreen.idle_routes("102P", { "LHM": false, "LER": true }, false, false)
	check(idle.size() == 1 and idle[0].color == GK3DrivingScreen.BUTHANE_COLOR, "102P: Buthane loops until LHM")
	idle = GK3DrivingScreen.idle_routes("106P", {}, true, false)
	check(idle.is_empty(), "106P: men gone after following")
	idle = GK3DrivingScreen.idle_routes("202P", {}, false, true)
	check(idle.size() == 1, "202P: Estelle on the map")

func _test_blip_path() -> void:
	var d := GK3DrivingScreen.parse_path_data(PATHS)
	var b := GK3DrivingScreen.Blip.new(d)
	b.active = true
	b.add_path_node("A")
	b.add_path_node("B")
	b.add_path_node("C")
	check(b.position == Vector2(10, 20), "starts at the first node")
	var done := [0]
	b.on_complete = func() -> void: done[0] += 1
	b.update(0.1)
	check(b.position == Vector2(10, 20), "waits 0.2 s per point")
	b.update(0.1)
	check(b.position == Vector2(20, 20), "first segment point")
	b.update(0.2)
	b.update(0.2)
	check(b.position == Vector2(35, 20), "last segment point")
	b.update(0.2)
	check(b.position == Vector2(40, 20) and b.path_index == 1, "arrives at B")
	b.update(0.2)
	check(b.position == Vector2(40, 60) and b.path_index == 2, "no segment B -> C: jumps")
	b.update(0.2)
	check(done[0] == 1, "path complete callback")
	b.update(0.2)
	check(done[0] == 1, "callback runs once")
	# Backward segment.
	var back := GK3DrivingScreen.Blip.new(d)
	back.add_path_node("B")
	back.add_path_node("A")
	back.update(0.2)
	check(back.position == Vector2(35, 20), "reversed segment starts at its end")

func _test_blip_loop_and_follow() -> void:
	var d := GK3DrivingScreen.parse_path_data(PATHS)
	var npc := GK3DrivingScreen.Blip.new(d)
	npc.add_path_node("A")
	npc.add_path_node("B")
	npc.loop = true
	var ego := GK3DrivingScreen.Blip.new(d)
	ego.follow = npc
	for i in 4:
		npc.update(0.2)
		ego.update(0.2)
	check(npc.position == Vector2(40, 20), "npc at B")
	check(ego.position == Vector2(35, 20), "follower one point behind")
	npc.update(0.2)   # at the end: loops back (B -> A, reversed segment)
	check(npc.position == Vector2(35, 20), "loop walks B -> A")
	ego.blink = true
	ego.update(0.6)
	check(not ego.visible, "blinks")
	var s := GK3DrivingScreen.Blip.new(d)
	s.add_path_node("A")
	s.add_path_node("B")
	s.add_path_node("C")
	s.skip_to_path_node("b")
	check(s.path_index == 1 and s.position == Vector2(40, 20), "skip to node (case-insensitive)")

func _make_screen(tb: String, log: Array, counts := {}) -> GK3DrivingScreen:
	var screen := GK3DrivingScreen.new()
	screen.path_data = GK3DrivingScreen.parse_path_data("NodeBegin PLO\nLocation 5,5\nLinksBegin\nLinksEnd\nNodeBegin MOP\nLocation 1,1\nLinksBegin\nLinksEnd\nNodeBegin VGR\nLocation 2,2\nLinksBegin\nPL4 X true\nLinksEnd\nNodeBegin PL4\nLocation 9,9\nLinksBegin\nLinksEnd\n")
	screen.get_timeblock = func() -> String: return tb
	screen.get_nv_count = func(n: String, v: String) -> int: return int(counts.get(n + ":" + v, 0))
	screen.inc_nv_count = func(n: String, v: String) -> void: log.append("inc " + n + ":" + v)
	screen.play_soundtrack = func(n: String) -> void: log.append("stk " + n)
	screen.stop_soundtrack = func(n: String) -> void: log.append("stop " + n)
	screen.play_sound = func(n: String) -> void: log.append("sfx " + n)
	screen.run_sheep = func(src: String, done: Callable) -> void:
		log.append("sheep " + src)
		if done.is_valid():
			done.call()
	screen.set_game_variable = func(n: String, v: int) -> void: log.append("var %s=%d" % [n, v])
	screen.set_actor_location = func(a: String, l: String) -> void: log.append("actor %s@%s" % [a, l])
	screen.location_chosen.connect(func(l: String) -> void: log.append("go " + l))
	get_root().add_child(screen)
	return screen

func _test_screen() -> void:
	var log: Array = []
	var screen := _make_screen("110A", log)
	screen.open(0, "PLO")
	check(screen.is_showing() and not screen.is_following(), "open, not following")
	check(screen.driving_from == "PLO", "driving from PLO")
	check(screen.blip(GK3DrivingScreen.EGO).position == Vector2(5, 5) and screen.blip(GK3DrivingScreen.EGO).blink, "ego at PLO, blinking")
	check(log.has("stk MAPGABEGENDAY1") and log.has("stk MAPHARLEYAWAY"), "map music")
	check(screen.button_enabled("LHE") and not screen.button_enabled("ARM"), "buttons enabled per rules")
	screen.press_location("PL6")
	check(log.has("sfx MAPBUTTON.WAV") and log.has("var BikeLocation=9") and log.has("go PL6"), "button: sound, bike, exit")
	screen.close()
	check(not screen.is_showing() and log.has("stop MAPGABEGENDAY1") and log.has("stk MAPHARLEYARRIVE"), "close: music swap")
	# Unknown start -> MOP.
	screen.open(0, "XYZ")
	check(screen.blip(GK3DrivingScreen.EGO).position == Vector2(1, 1), "unknown start falls back to MOP")
	screen.close()
	screen.queue_free()

	# Larry's place refused at 106P; train station refused on day 3.
	log.clear()
	screen = _make_screen("106P", log)
	screen.open(0, "PLO")
	screen.press_location("LHE")
	check(log.has("sheep wait StartDialogue(\"21F4F625S1\", 1)") and not log.has("go LHE"), "106P: no Larry's")
	check(log.has("stk MAPGABEGENDAY1"), "106P music")
	screen.close()
	screen.queue_free()
	log.clear()
	screen = _make_screen("312P", log)
	screen.open(0, "PLO")
	screen.press_location("TR1")
	check(not log.has("sfx MAPBUTTON.WAV") and not log.has("go TR1"), "312P: no train station")
	screen.cancel()
	check(log.has("go PLO"), "cancel drives back")
	screen.close()
	screen.queue_free()

	# 202A: map theme + sedan line once.
	log.clear()
	screen = _make_screen("202A", log, { "CAR:FOLLOW": 1 })
	screen.open(0, "PLO")
	check(log.has("stk MAP302A") and log.has("inc CAR:FOLLOW") and log.has("sheep wait StartDialogue(\"2136L3W3K1\", 2)"), "202A sedan dialogue")
	screen.close()
	screen.queue_free()

	# Following Wilkes from VGR: route PLO..VGR, PL4 -> skip to VGR, then PL4.
	log.clear()
	screen = _make_screen("102P", log)
	screen.open(GK3DrivingScreen.FOLLOW_WILKES, "VGR")
	check(screen.is_following() and log.has("stk MAPFOLLOWGEN"), "following + follow music")
	check(not screen._interactive, "buttons inactive while following")
	press_ignored(screen, log)
	var npc := screen.blip(GK3DrivingScreen.NPC1)
	check(npc.position == Vector2(2, 2) and npc.color == GK3DrivingScreen.WILKES_COLOR, "Wilkes starts at VGR")
	for i in 3:
		screen.advance(0.2)
	check(npc.position == Vector2(9, 9), "Wilkes reaches PL4 (no segment points)")
	screen.advance(0.2)
	check(log.has("inc WILKES:FOLLOW"), "chase end increments WILKES FOLLOW")
	check(screen.button_enabled("LER") and log.has("actor WILKES@LER") and log.has("sheep wait StartDialogue(\"2196L3WLM1\", 1)"), "Wilkes ending")
	check(screen._interactive and screen.blip(GK3DrivingScreen.EGO).blink, "buttons back after following")
	screen.close()
	check(not screen.is_following(), "follow cleared on close")
	screen.queue_free()

	# Flashing a button: 10 flips at 0.2 s.
	log.clear()
	screen = _make_screen("110A", log)
	screen.open(0, "PLO")
	screen.flash_location("PLO")
	check(screen._flashing.size() == 1 and screen._flash_on, "flash starts")
	for i in 10:
		screen.advance(0.21)
	check(screen._flashing.is_empty() and not screen._flash_on, "flash ends")
	screen.close()
	screen.queue_free()

func press_ignored(screen: GK3DrivingScreen, log: Array) -> void:
	var before := log.size()
	screen.press_location("LHE")
	check(log.size() == before, "button press ignored while following")
