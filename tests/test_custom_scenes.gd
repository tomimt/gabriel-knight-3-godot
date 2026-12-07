extends SceneTree

# Checks for the SIF custom= scene classes: GK3CustomScene, GK3AngelsScene
# (CHU, GK3.exe FUN_0041ea31 / FUN_0041eda3 / FUN_0041ef93 / FUN_0041e9fe) and
# GK3LaserScene (CS2, FUN_004c2912 / FUN_004c3023 / FUN_004c3197 /
# FUN_004c32b3 / FUN_004c2d6a / FUN_004c2f55 / FUN_004c349c).
# Synthetic head positions: a regular pentagon (not the exe's table).
# Run with: godot --headless --path <project> --script res://tests/test_custom_scenes.gd

var checks := 0
var failures := 0
var log: Array = []
var shown := {}
var nvc := {}
var vars := {}
var flags := {}
var xforms := {}
var ego := "GRACE"
var pending: Array = []   # Sheep "wait" callbacks held back

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test_base()
	_test_angels()
	_test_laser()
	_test_chess()
	_test_bridge()
	_test_circle()
	_test_holy()
	_test_scene_load()
	print("custom_scenes tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

func _hook(s: GK3CustomScene, hold := false) -> void:
	s.run_sheep = func(src: String, done: Callable) -> void:
		log.append(src)
		if hold and src.begins_with("wait"):
			pending.append(done)
		elif done.is_valid():
			done.call()
	s.set_model_visible = func(m: String, on: bool) -> void: shown[m] = on
	s.get_nv_count = func(n: String, v: String) -> int: return int(nvc.get((n + ":" + v).to_upper(), 0))
	s.set_nv_count = func(n: String, v: String, c: int) -> void: nvc[(n + ":" + v).to_upper()] = c
	s.inc_nv_count = func(n: String, v: String) -> void: nvc[(n + ":" + v).to_upper()] = int(nvc.get((n + ":" + v).to_upper(), 0)) + 1
	s.ego_noun = func() -> String: return ego
	s.get_var = func(n: String) -> int: return int(vars.get(n, 0))
	s.set_var = func(n: String, v: int) -> void: vars[n] = v
	s.get_flag = func(n: String) -> bool: return bool(flags.get(n, false))

func _test_base() -> void:
	check(GK3CustomScene.create("Angels") is GK3AngelsScene and GK3CustomScene.create("LASER") is GK3LaserScene, "kinds pick their classes")
	var other := GK3CustomScene.create("Holy")
	var called := [false]
	other.scene_function("anything", func() -> void: called[0] = true)
	check(called[0] and other.kind == "Holy", "base handler just runs the callback (FUN_00500fcd)")

func _dots() -> Array:
	var out := []
	for i in range(1, 5):
		if bool(shown.get("chu_laserdot0%d" % i, false)):
			out.append(i)
	return out

func _lines() -> Array:
	var out := []
	for i in range(1, 7):
		if bool(shown.get("chu_laser0%d" % i, false)):
			out.append(i)
	return out

func _test_angels() -> void:
	var a := GK3CustomScene.create("Angels") as GK3AngelsScene
	_hook(a)
	a.scene_loaded()
	var done := [0]
	var cb := func() -> void: done[0] += 1
	log.clear()
	a.scene_function("Angel1", cb)
	check(_dots() == [1] and a.current == 1 and int(nvc.get("FOUR_ANGELS:ERASE", 0)) == 1, "first dot: shown, ERASE = 1")
	check(log == ["wait StartDialogue(\"18P1F0M021\", 1);"] and done[0] == 1, "Grace's first-dot line, then the callback")
	log.clear()
	a.scene_function("Angel3", cb)
	check(_dots() == [3] and _lines() == [5] and a.current == 3 and done[0] == 2 and log.is_empty(), "1-3: diagonal chu_laser05, dot moves")
	a.scene_function("Angel3", cb)
	check(_lines() == [5] and done[0] == 3, "same dot again: no line")
	a.scene_function("Erase", cb)
	check(_dots().is_empty() and _lines().is_empty() and a.current == 0 and a.lines == 0 and int(nvc.get("FOUR_ANGELS:ERASE", 1)) == 0 and done[0] == 4, "Erase hides all, ERASE = 0")
	log.clear()
	a.scene_function("angel2", cb)
	check(log.is_empty() and done[0] == 5, "first-dot line only once a visit")
	# Edge numbering: 2-3 -> 3, 3-4 -> 4, 4-1 -> 1, 1-2 -> 2.
	a.scene_function("Angel3", cb)
	a.scene_function("Angel4", cb)
	a.scene_function("Angel1", cb)
	check(_lines() == [1, 3, 4] and done[0] == 8, "2-3, 3-4, 4-1 lines")
	log.clear()
	a.scene_function("Angel2", cb)
	check(a.lines == GK3AngelsScene.SOLVED and _lines() == [1, 2, 3, 4], "square: solved")
	check(log == ["StartDialogue(\"18P9M0MCE1\", 1);"] and int(nvc.get("FOUR_ANGELS:TRACE", 0)) == 1 and done[0] == 8, "Grace's solved line, TRACE counted, callback held")
	_run(a, 4.9)
	check(done[0] == 8 and _lines().size() == 4, "still waiting at 4.9 s")
	_run(a, 0.2)
	check(done[0] == 9 and _lines().is_empty() and _dots().is_empty(), "5 s: erased, callback")
	a.scene_function("Angel1", cb)
	check(done[0] == 10 and _dots().is_empty(), "traced: angels just return")
	# All six lines (Gabriel): line, then erase + callback.
	nvc.clear()
	ego = "GABRIEL"
	a.scene_loaded()
	log.clear()
	for n in [1, 3, 2, 4, 1, 2, 3]:
		a.scene_function("Angel%d" % n, cb)
	check(log.is_empty() and a.lines == 0x8 | 0x10 | 0x20 | 0x40 | 0x80 and _lines().size() == 5, "Gabriel: no first-dot line; five lines")
	a.scene_function("Angel4", cb)
	check(log == ["wait StartDialogue(\"18L9M0MZ82\", 1);"] and _lines().is_empty() and a.current == 0, "all six lines: line, then erased")
	ego = "GRACE"

func _test_chess() -> void:
	# Synthetic board: swords at (0,1) and (2,2), a skull at (1,3); the rest plain.
	var board := []
	board.resize(64)
	board.fill(0)
	board[0 * 8 + 1] = 2
	board[2 * 8 + 2] = 2
	board[1 * 8 + 3] = 3
	var c := GK3CustomScene.create("Chess") as GK3ChessScene
	c.board = board
	_hook(c)
	var textures := {}
	var actions := []
	c.set_scene_texture = func(m: String, t: String) -> void: textures[m] = t
	c.set_flag = func(n: String, on: bool) -> void: flags[n] = on
	c.execute_action = func(n: String, v: String) -> void: actions.append(n + ":" + v)
	vars.clear()
	nvc.clear()
	flags["AllSwords"] = true
	log.clear()
	c.scene_loaded()
	check(vars["Te1GabeRow"] == -1 and vars["Te1GabeColumn"] == -1 and vars["Te1SwordCount"] == 0 and flags["AllSwords"] == false, "load: off the board, no swords, AllSwords clear")
	check(int(nvc.get("FLOOR:WALK", 1)) == 0 and log == ["StartAnimation(\"Te1godoor\"); StopAnimation(\"Te1godoor\");"], "load: walk counts 0, door reset")
	check(GK3ChessScene.tile_model(0, 0) == "te1floora1" and GK3ChessScene.tile_model(7, 4) == "te1floore8", "tile names: column letter, row digit")
	var done := [0]
	var cb := func() -> void: done[0] += 1
	c.scene_function("reset", cb)
	check(c.cells[1] == 1 and c.cells[18] == 1 and c.cells[11] == 3 and done[0] == 1, "reset: swords lit (1)")
	check(textures["te1floorb1"] == "te1swordw_glow" and textures["te1floorc3"] == "te1swordb_glow", "lit swords glow (b on even squares)")
	c.scene_function("clearTiles", cb)
	check(c.cells[1] == 2 and textures["te1floorb1"] == "te1swordw" and done[0] == 2, "clearTiles: swords unlit (2)")
	c.scene_function("reset", cb)
	# Clicks: first move must be on row 0.
	check(not c.on_click("te1floorb1") and vars["Te1TileRow"] == 0 and vars["Te1TileColumn"] == 1 and vars["Te1MoveType"] == 1 and vars["Te1TileState"] == 1, "row 0 tile from off the board: valid first move")
	c.on_click("te1floorc3")
	check(vars["Te1MoveType"] == 0, "row 2 from off the board: no move")
	check(not c.on_click("anything") and actions.is_empty(), "off the board: floor clicks walk")
	# On b1: land on the lit sword.
	vars["Te1GabeRow"] = 0
	vars["Te1GabeColumn"] = 1
	log.clear()
	c.scene_function("landed", cb)
	check(c.cells[1] == 2 and vars["Te1SwordCount"] == 1 and textures["te1floorb1"] == "te1swordw" and log == ["PlaySound(\"te1swordoff\");"], "landed on a lit sword: unlit, count 1")
	c.on_click("te1floorc3")
	check(vars["Te1MoveType"] == 1 and vars["Te1MoveCode"] == 2 * 5 + 12 + 1, "knight move b1 -> c3: valid, code 23")
	c.on_click("te1floorc2")
	check(vars["Te1MoveType"] == 2 and vars["Te1MoveCode"] == 1 * 5 + 12 + 1, "b1 -> c2: invalid move, code 18")
	c.on_click("te1floorf1")
	check(vars["Te1MoveType"] == 0, "too far: no move")
	check(c.on_click("te1_hittestfloor") and actions == ["SCENE:JUMP"] and vars["Te1MoveType"] == 1, "floor click on row 0: SCENE:JUMP, jump off")
	log.clear()
	check(c.on_click("te1tilefloor") and log == ["StartDialogue(\"1SERM44V51\", 1);"], "te1tilefloor: 1SERM44V51")
	# Takeoff from the spent sword: nothing; from a plain tile: drops after 750 ms.
	c.scene_function("takeoff", cb)
	check(c.cells[1] == 2, "takeoff from a spent sword: stays")
	vars["Te1GabeRow"] = 1
	vars["Te1GabeColumn"] = 0
	shown.erase("te1floora2")
	c.scene_function("takeoff", cb)
	check(c.cells[8] == 4 and not shown.has("te1floora2"), "takeoff from plain: marked gone")
	_run(c, 0.8)
	check(shown.get("te1floora2", true) == false, "plain tile drops after 750 ms")
	# Landing on the skull drops it; on a spent sword too.
	vars["Te1GabeRow"] = 1
	vars["Te1GabeColumn"] = 3
	c.scene_function("landed", cb)
	check(c.cells[11] == 4 and shown["te1floord2"] == false, "skull: dropped")
	# All swords.
	vars["Te1GabeRow"] = 2
	vars["Te1GabeColumn"] = 2
	vars["Te1SwordCount"] = 15
	c.scene_function("landed", cb)
	check(vars["Te1SwordCount"] == 16 and flags["AllSwords"] == true, "16th sword: AllSwords")
	vars["Te1GabeRow"] = 7
	vars["Te1GabeColumn"] = 4
	c.scene_function("centerMe", cb)
	check(vars["Te1MoveCode"] == 1, "centerMe at the door with all swords: Te1MoveCode 1")
	c.scene_function("hidecurrenttile", cb)
	check(shown["te1floore8"] == false, "hidecurrenttile")
	var before: int = done[0]
	c.scene_function("restart", cb)
	check(done[0] == before and vars["Te1GabeRow"] == -1, "restart: init, no callback (as in the exe)")
	var exe := "D:/pelit/gog/Games/Gabriel Knight 3/GK3.exe"
	if FileAccess.file_exists(exe):
		var real := GK3ExeTables.load_chess_board(exe)
		check(real.size() == 64 and real.count(2) == 16 and int(real[3 * 8 + 0]) == 2 and int(real[3 * 8 + 1]) == 3, "GK3.exe board: 16 swords; a4 sword, b4 skull (matches TE1.SIF nouns)")

# Runs the held "wait" callbacks one at a time, as the animations end; returns
# the Sheep log since the last call.
func _drain(limit := 20) -> Array:
	var n := 0
	while not pending.is_empty() and n < limit:
		var cb: Callable = pending.pop_front()
		cb.call()
		n += 1
	var out := log.duplicate()
	log.clear()
	return out

func _test_bridge() -> void:
	var squares := []
	for i in 9:
		squares.append(Vector3(-80.0, 0.0, -180.0 + 45.0 * i))
	var b := GK3CustomScene.create("Bridge") as GK3BridgeScene
	b.squares = squares
	_hook(b, true)
	pending.clear()
	log.clear()
	shown.clear()
	flags.clear()
	ego = "GABRIEL"
	var placed := {}
	var ego_at: Array = [Vector3(500, 0, 500)]
	b.set_model_transform = func(m: String, xf: Transform3D) -> void: placed[m] = xf.origin
	b.set_flag = func(n: String, on: bool) -> void: flags[n] = on
	b.ego_position = func() -> Variant: return ego_at[0]
	b.position_of = func(n: String) -> Variant: return Vector3(-80, 0, -225) if n == "STARTPOINT" else null
	b.scene_loaded()
	check(placed.size() == 9 and placed["te5sq01"] == squares[0] and placed["te5sq09"] == squares[8] and shown["te5sq05"] == false, "load: squares placed at the table and hidden (FUN_004463d0)")
	check(GK3BridgeScene.turn_animation(12, false) == "GabTe1TurnC45" and GK3BridgeScene.turn_animation(12, true) == "GabTe1TurnCC45" and GK3BridgeScene.turn_animation(21, false) == "GabTe1TurnCC26" and GK3BridgeScene.turn_animation(10, false) == "", "turn names (FUN_00445d46)")
	# Far from STARTPOINT: nothing; near it: square 1 glints, PreFirstJump once.
	_run(b, 1.5)
	check(log.is_empty(), "away from STARTPOINT: no glint")
	ego_at[0] = Vector3(-70, 0, -230)
	_run(b, 1.1)
	check(log == ["wait StartAnimation(\"te5glint01\");", "CallSheep(\"te5\", \"PreFirstJump\");"] and shown["te5sq01"] == true, "near STARTPOINT: te5glint01 and PreFirstJump")
	_drain()
	check(shown["te5sq01"] == false, "glint over: square hidden (notify 10)")
	_run(b, 2.0)
	check(log.is_empty(), "next start glint waits 4 s")
	_run(b, 2.5)
	check(log == ["wait StartAnimation(\"te5glint01\");"], "start glint repeats, PreFirstJump only once")
	_drain()
	# Off the bridge: other squares and floor clicks are not taken.
	check(b.on_click("te5sq03") and log.is_empty() and not b.on_click("te5_floor"), "from the start only square 1 counts; floor clicks walk")
	# Step onto square 1: camera TILES, warp, no turn, 01sq jump, stand + glow, done.
	check(b.on_click("TE5SQ01") and b.busy and b.square == 0 and b.glimmer, "square 1 from the start: busy, on square 0, glimmer on")
	check(log == ["CutToCameraAngle(\"TILES\");", "SetActorPosition(\"GABRIEL\", \"STARTPOINT\");", "wait StartAnimation(\"GabTe5Jump01sq\");"], "code 0x44d: no turn, GabTe5Jump01sq")
	check(b.on_click("te5sq02") and b.square == 0, "busy: clicks swallowed")
	log.clear()
	pending.pop_front().call()   # jump done -> stand + glow
	check(log == ["wait StartAnimation(\"GabTe5Stand\");", "wait StartAnimation(\"te5glow01\");"] and shown["te5sq01"] == true, "3xxx: stand, square 1 glows")
	log.clear()
	pending.pop_front().call()   # stand done -> turn back (none) -> notify 1
	check(not b.busy and log.is_empty(), "turn back none: notify 1 clears busy")
	var glow: Callable = pending.pop_front()
	# Jump 0 -> 1 (diagonal 45) before the glow ends.
	check(b.on_click("te5sq02") and b.square == 1 and log == ["wait StartAnimation(\"GabTe1TurnC45\");"], "0 -> 1: code 0x462, turn C45")
	log.clear()
	glow.call()   # old glow ends while busy: hidden later, no fall
	check(b.pending_hide == 0 and log.is_empty(), "glow ends while jumping: pending hide, no fall")
	pending.pop_front().call()
	check(log == ["wait StartAnimation(\"GabTe5Jump45\");"], "then GabTe5Jump45")
	log.clear()
	pending.pop_front().call()
	check(log == ["wait StartAnimation(\"GabTe5Stand\");", "wait StartAnimation(\"te5glow02\");"], "stand, te5glow02")
	log.clear()
	pending.pop_front().call()
	check(log == ["wait StartAnimation(\"GabTe1TurnCC45\");"], "turn back CC45")
	pending.pop_back().call()   # the turn back ends before the glow
	check(not b.busy and shown["te5sq01"] == false and b.pending_hide == -1, "notify 1: busy clear, old square hidden")
	# The glow on square 2 ends with Gabriel still there: he falls.
	log.clear()
	pending.pop_front().call()
	check(b.square == -1 and b.busy and log == ["CallSheep(\"te5\", \"FallDie\");"], "glow ends under Gabriel: FallDie")
	# Death layer: restart.
	log.clear()
	b.scene_function("restart", Callable())
	check(log == ["wait StartAnimation(\"GabTe5Stand\");"] and not b.glimmer, "restart: GabTe5Stand, glimmer off")
	pending.pop_front().call()
	check(not b.busy, "restart: notify 1 clears busy")
	# A bad jump: BishopFallDie.
	b.square = 2
	log.clear()
	check(b.on_click("te5sq06") and b.square == -1 and log == ["CallSheep(\"te5\", \"BishopFallDie\");"], "2 -> 5: bad jump, BishopFallDie (0x1f)")
	b.busy = false
	b.square = 4
	log.clear()
	b.on_click("te5_hittest_floor")
	check(log == ["CallSheep(\"te5\", \"BishopFallDie\");"], "floor hit test from a square: BishopFallDie")
	# Glimmer: all squares but the current one glint once per 9 * 425 ms.
	b.busy = false
	b.square = 3
	b.glimmer = true
	b.reshuffle = true
	log.clear()
	pending.clear()
	_run(b, 9 * 0.425 - 0.06)
	var glints := log.filter(func(l: String) -> bool: return l.contains("te5glint"))
	check(glints.size() == 8 and not glints.has("wait StartAnimation(\"te5glint04\");") and b.order.duplicate().size() == 9, "glimmer: eight glints in random order, not the current square")
	var sorted_order := b.order.duplicate()
	sorted_order.sort()
	check(sorted_order == range(9), "glimmer order is a permutation of the nine squares")
	pending.clear()
	# Across: from square 8 the far end crosses, flag + GabeCrossedBridge$.
	b.glimmer = false
	b.busy = false
	b.square = 7
	log.clear()
	check(b.on_click("te5hittestend") and b.square == 9 and log == ["wait StartAnimation(\"GabTe1TurnC26\");"], "far end from square 8: code 0x459")
	log.clear()
	pending.pop_front().call()
	pending.pop_front().call()
	check(flags.get("CrossedBridge", false) and log.has("CallSheep(\"te5\", \"GabeCrossedBridge$\");"), "across: CrossedBridge, GabeCrossedBridge$")
	pending.clear()
	b.busy = false
	check(not b.on_click("te5_floor"), "across: clicks back to the port")
	# Back from square 1 to the floor.
	b.busy = false
	b.square = 0
	log.clear()
	check(b.on_click("te5_floor") and b.square == -1 and log == ["wait StartAnimation(\"GabTe1TurnC180\");"], "te5_floor from square 1: code 0x49d, back off the bridge")
	pending.clear()
	var exe := "D:/pelit/gog/Games/Gabriel Knight 3/GK3.exe"
	if FileAccess.file_exists(exe):
		var real := GK3ExeTables.load_bridge_squares(exe)
		check(real.size() == 9 and real[0] == Vector3(-80, 0, -180) and real[8] == Vector3(-80, 0, 270), "GK3.exe bridge squares: 9 on the floor, 1 near STARTPOINT")

func _test_circle() -> void:
	# Synthetic tuning in PENDULUM.TXT's format (not the shipped values).
	var text := "; // pendulum configuration\n\ncirclePeriod\t= 48\t\t//\tseconds per turn\npendulumCycle\t= 4\t//\tblocks\npendulumAngle\t= 20.0\nupdateTime\t\t= 20\t\t//  ms\nstartSafe\t\t= 12\nendSafe\t\t\t= 2\nlandDist\t= 2.5\n"
	var cfg := GK3CircleScene.parse_config(text)
	check(cfg.size() == 7 and cfg["circleperiod"] == 48.0 and cfg["landdist"] == 2.5 and cfg["updatetime"] == 20.0, "PENDULUM.TXT format parsed (comments, tabs)")
	var c := GK3CustomScene.create("Circle") as GK3CircleScene
	c.config = cfg
	_hook(c, true)
	c.run_sheep = func(src: String, done: Callable) -> void:
		log.append(src)
		if src.contains("wait "):
			pending.append(done)
		elif done.is_valid():
			done.call()
	pending.clear()
	log.clear()
	shown.clear()
	flags.clear()
	flags["Te3GabeAtAltar"] = true
	ego = "GABRIEL"
	var placed := {}
	var ego_turn := [0.0]
	var ego_at: Array = [Vector3(0, 27, 900), 0.0]
	c.set_model_transform = func(m: String, xf: Transform3D) -> void: placed[m] = xf
	c.set_flag = func(n: String, on: bool) -> void: flags[n] = on
	c.rotate_ego = func(a: float) -> void: ego_turn[0] += a
	c.place_ego = func(p: Vector3, h: float) -> void: ego_at[0] = p; ego_at[1] = h
	c.ego_position = func() -> Variant: return ego_at[0]
	c.position_of = func(n: String) -> Variant: return Vector3(-84, -150, -8) if n.to_lower() == "gabe_fall_reference" else (Vector3(0, -213, 0) if n.to_upper() == "ALTAR_STAND" else null)
	c.model_center = func(m: String) -> Variant: return Vector3(0, 0, -500) if m.begins_with("te3_r") else null
	c.scene_loaded()
	check(c.configured and c.state == 0 and flags["Te3GabeAtAltar"] == false and shown["te3__pendulum_gabe"] == false and shown["te3_pendulum_center_code"] == true, "load: state 0, Te3GabeAtAltar cleared, pendulum models reset")
	check(placed.size() == 26 and placed["te3_r24"] == Transform3D.IDENTITY and log.has("StartAnimation(\"te3_doorclose\");"), "load: 24 ring blocks at rest, pendulum and sound_bit placed, door shut")
	check(is_equal_approx(c.ring_speed, TAU / 48000.0) and is_equal_approx(c.pend_speed, TAU / (4.0 * 48000.0 / 24.0)), "ring and pendulum speeds from the config")
	check(absf(GK3CircleScene._jump_profile(800) - 800.0) < 1.0 and GK3CircleScene._jump_profile(66) == 66.0 * 0.32, "side-jump profile integrates to ~800 ms (one block)")
	check(c._zone(0.1) == [2, 1] and c._zone(PI - 0.2) == [1, 2] and c._zone(PI + 0.2) == [2, 2] and c._zone(TAU - 0.3) == [1, 1] and c._zone(PI / 2.0) == [0, 0], "strike zones (FUN_00458f70)")
	check(GK3CircleScene._block_for(1, 0) == 5 and GK3CircleScene._block_for(2, 3) == 14 and GK3CircleScene._block_for(0, 3) == -1, "strike blocks: (29 - k) % 24, (41 - k) % 24")
	# The ring turns; the pendulum swings.
	_run(c, 1.0)
	check(absf(c.ring_total - c.ring_speed * 950.0) < c.ring_speed * 60.0 and placed["te3_r01"] != Transform3D.IDENTITY, "ring turns at circlePeriod")
	check(ego_turn[0] == 0.0, "Gabriel on the floor: not carried")
	# Onto the ring.
	log.clear()
	check(not c.on_click("te3_floor") and c.on_click("te3_r05") and c.state == 7 and log == ["wait StartAnimation(\"GabTE3JumpFS\");"], "floor: a ring block click jumps on (GabTE3JumpFS)")
	log.clear()
	c.ring_angle = 0.0
	pending.pop_front().call()
	check(c.state == 8 and c.block == 23 and log.has("wait StartAnimation(\"GabTE3JumpFE\");") and log.has("CutToCameraAngle(\"JUMP_OUT\");"), "landing: block 23 - k, GabTE3JumpFE, JUMP_OUT")
	check((ego_at[0] as Vector3).is_equal_approx(Vector3(0, 27, -775)) and is_equal_approx(float(ego_at[1]), TAU), "placed 775 out toward the block, facing the centre")
	pending.pop_front().call()
	check(c.state == 1, "notify 7: on the ring")
	# A side jump to the next block.
	c.ahead_side = 0
	c.ahead_block = -1
	log.clear()
	check(c.on_click("te3_r01") and c.state == 9 and c.target == 0 and log == ["wait StartAnimation(\"GabTE3JumpLS\");"], "23 -> 0: left jump (GabTE3JumpLS)")
	check(not c.on_click("te3_r05"), "mid-jump: other blocks not taken")
	log.clear()
	pending.pop_front().call()
	check(c.jump_left == 800 and log == ["wait StartAnimation(\"GabTE3JumpLM\");"], "notify 9: GabTE3JumpLM, 800 ms slide")
	ego_turn[0] = 0.0
	var ring_before := c.ring_total
	c.pendulum_on = false
	_run(c, 0.85)
	check(c.jump_left == 0 and c.block == 0 and absf(ego_turn[0] - (c.ring_total - ring_before) - PI / 12.0) < 0.01, "slide: one block (pi / 12) plus the ring's turn")
	pending.pop_front().call()
	pending.pop_front().call()
	check(c.state == 1, "GabTE3JumpLE, back on the ring")
	# The blade: entering zone 1 on Gabriel's block kills him.
	c.pendulum_on = true
	c.ring_angle = 0.0
	c.block = 5
	c.target = 5
	c.side = 2
	c._start = 0.0
	log.clear()
	c._pendulum(deg_to_rad(340.0) / c.pend_speed)
	check(c.state == 5 and c.killed and log.size() == 2 and log[0] == "CutToCameraAngle(\"KILL_HIGH\");" and log[1].contains("GabTE3PnFtH"), "blade enters zone 1 over Gabriel's block: hit (GabTE3PnFt*)")
	log.clear()
	pending.pop_front().call()
	check(c.state == 6 and log.size() == 1 and log[0].begins_with("CutToCameraAngle(\"AFTERKILL_"), "notify 0: AFTERKILL camera")
	log.clear()
	_run(c, 2.1)
	check(log.has("CallSheep(\"te3\", \"die$\");"), "2 s later: te3 die$")
	# Restart (death layer) re-inits.
	c.scene_function("restart", Callable())
	check(c.state == 0 and not c.killed and c.block == -2, "restart: back to the floor")
	# Grab the pendulum: blade end at Gabriel's block 1 s ahead, leaving side.
	c.state = 1
	c.block = 7
	c.target = 7
	c.ahead_side = 2
	c.ahead_block = 7
	c.pend_angle = 0.2
	flags.erase("Te3FirstPendGrab")
	log.clear()
	check(c.on_click("te3_pendulum_center_code") and c.state == 2 and c.block == -3, "grab: on the pendulum (state 2)")
	check(shown["te3__pendulum_gabe"] == true and shown["te3_pendulum_center_code"] == false and log.has("ChangeScore(\"e_temple_grab_pendulum\");") and flags["Te3FirstPendGrab"] == true, "grab: riding model shown, score once")
	check(placed.has("te3__pendulum_gabe") and absf(c.amplitude - deg_to_rad(20.0) + deg_to_rad(2.0)) < 0.0001, "grab: two degrees less swing")
	# Drop: outside the window nothing; inside, GabJmpOffPen.
	c.pend_angle = deg_to_rad(15.0)
	c.pend_delta = -0.01
	log.clear()
	check(c.on_click("te3_hpaltar") and c.state == 2 and log.is_empty(), "outside the safe window: no jump")
	c.pend_angle = deg_to_rad(5.0)
	check(c.on_click("te3_hpaltar") and c.state == 10 and log.has("wait StartAnimation(\"GabJmpOffPen\");"), "safe window on the down swing: GabJmpOffPen")
	c.pend_angle = deg_to_rad(1.0)
	log.clear()
	pending.pop_back().call()
	check(c.state == 3 and flags["Te3GabeAtAltar"] == true and log.has("CallSheep(\"te3\", \"GabeOnPillar$\");") and log.has("ChangeScore(\"e_temple_drop_platform\");"), "landing within landDist: at the altar, GabeOnPillar$")
	c.scene_function("restart", Callable())
	check(c.state == 3, "restart at the altar: nothing (FUN_00459d83)")
	# Too far out: the fall.
	c.state = 10
	c.pend_angle = deg_to_rad(4.0)
	log.clear()
	c._notify(13)
	check(c.state == 4 and log.has("wait StartAnimation(\"GabeFallDeath\");") and log.has("CutToCameraAngle(\"FALL_DOWN\");"), "landing beyond landDist: GabeFallDeath")
	pending.clear()

func _test_holy() -> void:
	var h := GK3CustomScene.create("Holy") as GK3HolyScene
	_hook(h)
	log.clear()
	flags.clear()
	var snap := {}
	h.set_flag = func(n: String, on: bool) -> void: flags[n] = on
	h.set_actor_floor_snap = func(n: String, on: bool) -> void: snap[n] = on
	h.scene_loaded()
	check(h != null and snap.get("ASMODEUS", true) == false, "load: Asmodeus keeps his height (floor mode 5)")
	check(h.on_click("TE6_FLOOR") and flags.get("Te6ClickedOnFloor", false) and log.is_empty(), "te6_floor: Te6ClickedOnFloor, handled (no walk)")
	check(not h.on_click("dem") and not h.on_click("te6_tomblid") and not h.on_click("te6_sarc_walls") and log.is_empty(), "demon and sarcophagus: verb bar")
	check(h.on_click("te6_pillar") and log == ["StartDialogue(\"1SERM44V51\",1);"], "anything else: 1SERM44V51")
	check(not h.on_click(""), "nothing hit: not handled")
	var called := [false]
	h.scene_function("restart", func() -> void: called[0] = true)
	check(called[0], "scene functions: the base handler runs the callback")
	h.close()
	check(snap["ASMODEUS"] == true, "close: floor snap back")

func _run(s: GK3CustomScene, seconds: float) -> void:
	var t := 0.0
	while t < seconds - 0.0001:
		s.advance(0.05)
		t += 0.05

func _test_laser() -> void:
	var heads := []
	for i in 5:
		var ang := deg_to_rad(72.0 * i)
		heads.append(Vector3(4.0 + 128.0 * sin(ang), 52.0, 19.0 + 128.0 * cos(ang)))
	var l := GK3CustomScene.create("Laser") as GK3LaserScene
	l.heads = heads
	_hook(l, true)
	l.set_model_transform = func(m: String, xf: Transform3D) -> void: xforms[m] = xf
	l.set_flag = func(n: String, on: bool) -> void: flags[n] = on
	l.cast_ray = func(from: Vector3, to: Vector3, _models: Array, _ignore: String) -> float: return minf(from.distance_to(to), 150.0)
	vars.clear()
	log.clear()
	l.scene_loaded()
	check(l.turn == [2, 2, 2, 2, 2] and vars.get("InitHeads", 0) == 1 and vars.get("Cs2Head3", -1) == 2, "first visit: every head at index 2, InitHeads")
	check(log == ["StartAnimation(\"cs2lasersOff\");"] and not bool(shown.get("cs2laser_01", true)), "lasers off at load")
	var center := Vector3(4.0, 57.0, 19.0)
	var to_center: Vector3 = center - Vector3(heads[0].x, 57.0, heads[0].z)
	check(absf(angle_difference(float(l.headings[0][2]), atan2(to_center.x, to_center.z))) < 1e-4, "index 2 aims at the centre")
	var to_next: Vector3 = Vector3(heads[1].x, 57.0, heads[1].z) - Vector3(heads[0].x, 57.0, heads[0].z)
	check(is_equal_approx(float(l.headings[0][0]), atan2(to_next.x, to_next.z)), "index 0 aims at the next head")
	var head_xf: Transform3D = xforms["cs2head01"]
	check(head_xf.origin.is_equal_approx(heads[0]) and (head_xf.basis * Vector3.FORWARD * -1.0).normalized().is_equal_approx(to_center.normalized() * Vector3(1, 0, 1) / (to_center * Vector3(1, 0, 1)).normalized().length()), "head placed at its position, facing its heading")
	# Lasers on: beams 150 units, starting 3 along.
	log.clear()
	var done := [0]
	var cb := func() -> void: done[0] += 1
	l.scene_function("toggleLasers", cb)
	var beam: Transform3D = xforms["cs2laser_01"]
	check(l.lasers_on and bool(shown.get("cs2laser_05", false)) and done[0] == 1 and log == ["StartAnimation(\"cs2lasersOn\");"], "toggleLasers: on, cs2lasersOn")
	check(is_equal_approx(beam.basis.get_scale().z, 1.47) and is_equal_approx(beam.basis.get_scale().x, 0.2), "beam: length (150 - 3) / 100, width 0.2")
	# Turn head 1 left: animation, 450 ms, then 1333 ms of turning.
	flags["StaircaseOpen"] = true
	log.clear()
	l.scene_function("turnL1", cb)
	check(log == ["wait StartAnimation(\"GraCs2TrnHeadL3\");"] and flags["StaircaseOpen"] == false and done[0] == 1, "turnL1: GraCs2TrnHeadL3, staircase closes")
	_run(l, 0.4)
	check(l.curr_head == -1 and l.turn[0] == 2, "no turn before 450 ms")
	_run(l, 0.1)
	check(l.curr_head == 0 and l.turn[0] == 3 and vars["Cs2Head1"] == 3 and l.turn_rate > 0.0, "turning; Cs2Head1 = 3; left is positive")
	_run(l, 1.2)
	check(l.curr_head == 0, "still turning at 1.7 s")
	_run(l, 0.3)
	check(l.curr_head == -1 and is_equal_approx(l.curr_heading, GK3LaserScene._wrap(float(l.headings[0][3]))) and done[0] == 1, "turn done; callback waits for the animation")
	(pending.pop_back() as Callable).call()
	check(done[0] == 2, "animation done: callback")
	# Animation finishing first snaps the head and returns.
	l.scene_function("turnR1", cb)
	check(log.back() == "wait StartAnimation(\"GraCs2TrnHeadR2\");", "turnR1 from 3: GraCs2TrnHeadR2")
	_run(l, 0.6)
	(pending.pop_back() as Callable).call()
	check(done[0] == 3 and l.curr_head == -1 and l.turn[0] == 2, "early animation end: snapped, callback once")
	_run(l, 2.0)
	check(done[0] == 3, "no second callback")
	# Pentagram: every head at 1 -> StaircaseOpen.
	for i in range(1, 5):
		l.turn[i] = 1
	l.turn[0] = 2
	l.scene_function("turnR1", cb)
	check(l.turn_rate < 0.0 or l.curr_head == -1, "right turns are negative")
	_run(l, 2.0)
	(pending.pop_back() as Callable).call()
	check(l.turn == [1, 1, 1, 1, 1] and flags.get("StaircaseOpen", false) == true, "all heads at 1: StaircaseOpen")
	# Next visit keeps the turns.
	var l2 := GK3LaserScene.new(heads)
	_hook(l2)
	vars["Cs2Head2"] = 4
	l2.scene_loaded()
	check(l2.turn[1] == 4 and not l2.lasers_on, "saved turns restored; lasers off again")
	check(GK3LaserScene.new([]).heads.is_empty(), "no table: no heads")
	# With the user's GK3.exe: the angles match gengine's LaserHead table.
	var exe := "D:/pelit/gog/Games/Gabriel Knight 3/GK3.exe"
	if FileAccess.file_exists(exe):
		var l3 := GK3LaserScene.new(GK3ExeTables.load_laser_heads(exe))
		_hook(l3)
		vars.clear()
		l3.scene_loaded()
		var want := [160.57, -163.08, -145.32, -126.91, -90.95]
		var ok := l3.headings.size() == 5
		for j in 5:
			ok = ok and absf(angle_difference(float(l3.headings[0][j]), deg_to_rad(want[j]))) < deg_to_rad(0.02)
		check(ok, "GK3.exe heads: head 1 angles = gengine's table")

# Scene loading fixes found playing CHU 205P: the SIF section header with a stray
# ']' (CHU.SIF pamphlet section) and the scene ego taken from the SIFs.
func _test_scene_load() -> void:
	var loader: GDScript = load("res://scripts/asset_loader.gd")
	var cond := '[MODELS={IsCurrentTime("205p") && !DoesGraceHaveInvItem("church_pamphlet")}]]'
	check(loader._ini_section_header(cond) == 'MODELS={IsCurrentTime("205p") && !DoesGraceHaveInvItem("church_pamphlet")}', "stray ']' after a condition is dropped")
	check(loader._ini_section_header("[ACTORS]") == "ACTORS" and loader._ini_section_header("[POSITIONS") == "POSITIONS", "plain / unclosed headers")
	var interp: GDScript = load("res://scripts/interpreter.gd")
	var general := { "actors": [{ "noun": "GABRIEL", "ego": true }] }
	var specific := { "actors": [{ "noun": "MOSELY" }, { "noun": "GRACE", "ego": true }] }
	check(interp._sif_ego(specific, general) == "GRACE", "timeblock SIF ego wins")
	check(interp._sif_ego({ "actors": [] }, general) == "GABRIEL", "general SIF ego as fallback")
	check(interp._sif_ego({ "actors": [{ "noun": "A", "ego": true }, { "noun": "B", "ego": true }] }, {}) == "B", "last ego in a SIF wins")
