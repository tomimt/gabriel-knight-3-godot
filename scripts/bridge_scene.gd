class_name GK3BridgeScene
extends GK3CustomScene

# TE5 "custom=Bridge": the invisible bridge over the chasm (GK3.exe BridgeScene,
# vtable 0x668afc, notify object at +0xd0 with vtable [0x446ca2, 0x44594d]).
# Nine hidden stepping squares te5sq01..09 sit at an exe table of positions.
# Near STARTPOINT, square 1 glints every 4 s. Once Gabriel is on the bridge,
# all squares glint in a random order, one every 425 ms. A click on a square
# one legal jump away makes him turn, jump, stand, and turn back. The square
# he lands on glows, and when the glow ends he falls unless he has already
# jumped on. From square 8 or 9, a click on the far end (te5hittestend /
# cs5_far_floor_bad_) crosses the bridge.
#
#   FUN_00445633  scene load: FUN_004463d0 places te5sq01..09 at the table at
#                 0x6ec920 and hides them; square -1, timers 0
#   FUN_00445e13  scene functions: "restart" -> FUN_0044635f (GabTe5Stand, then
#                 notify 1; glimmer off); "BridgeStart" keeps the callback and
#                 never runs it; anything else runs it
#   FUN_00445e86  click hook (+0x110): the jump table below, then notify(code)
#   FUN_00445688  update (+0x20): the start glint and the glimmer cycle
#   FUN_0044594d  notify: the turn / jump / stand / turn-back chain and glows
#   FUN_00445d46  turn animation names (GabTe1TurnC[C]<angle>)
#   FUN_00446260  hover (+0x114): c_zoom over a square, c_point over the
#                 floor hit test (hover_cursor)
#   FUN_004d5b85  the death layer calls the class handler with "restart"
#
# A notify code 1TJ: T is the turn ((code - 1000) / 10, 10 = none; the tens
# digit picks the direction, the units digit the angle), J the jump
# (1 "01sq", 2 "45", 3 "26Knight", 4 "02sq"). The chain then goes 1TJ (turn),
# 2TJ (jump), 3TJ (stand and glow), 4TJ (turn back), and finally notify 1,
# which clears the busy flag. Codes 10+i and 20+i come back when the glint or
# glow on square i ends. 0x1f is a bad jump (BishopFallDie).

const SQUARE_COUNT := 9
const BAD_JUMP := 0x1f
const START_GLINT_MS := 4000     # FUN_00445688: square 1 glints this often near STARTPOINT
const START_CHECK_MS := 1000     # how often the distance to STARTPOINT is checked
const START_RADIUS := 30         # |dx| + |dz| in whole units
const GLIMMER_STEP_MS := 425     # 0x1a9 ms per glint in the random cycle

# FUN_00445e86: from square -> { clicked square: notify code }. These are code
# immediates in the switch (the exe has no table for them). Any other square
# is a bad jump (0x1f).
const JUMPS := {
	0: { 1: 0x462, 2: 0x4bd },
	1: { 0: 0x4ee, 2: 0x4d1 },
	2: { 1: 0x481, 3: 0x450 },
	3: { 2: 0x4a0, 4: 0x462 },
	4: { 3: 0x4ee, 5: 0x459 },
	5: { 4: 0x4f9, 6: 0x4d1 },
	6: { 5: 0x481, 7: 0x44d, 8: 0x459 },
	7: { 6: 0x49d, 8: 0x462 },
	8: { 6: 0x4f9, 7: 0x4ee },
}
const TURN_ANGLES := { 1: "26", 2: "45", 3: "63", 4: "90", 5: "116", 6: "135", 7: "153", 8: "180" }
const JUMP_SUFFIXES := { 1: "01sq", 2: "45", 3: "26Knight", 4: "02sq" }

# Hooks (besides GK3CustomScene's).
var set_model_transform := Callable()  # (model: String, xf: Transform3D in GK3 world) -> void
var set_flag := Callable()             # (name: String, on: bool) -> void
var ego_position := Callable()         # () -> Variant (Vector3 feet in GK3 world, or null)
var position_of := Callable()          # (name: String) -> Variant (SIF [POSITIONS] Vector3, or null)

var squares: Array = []   # exe table 0x6ec920

var square := -1          # +0x13c (9 = across)
var busy := false         # +0x11c
var glimmer := false      # +0x11e: Gabriel is on the bridge, random glints run
var reshuffle := false    # +0x11f: a new random order is due
var pre_jump_done := false  # +0x120: PreFirstJump$ has played
var pending_hide := -1    # +0x138: a glow that ended while busy
var glint_step := 10      # +0x134
var order: Array = []     # +0x140: the random square order
var _time_ms := 0.0
var _cycle_start := 0.0   # +0x124
var _last_glint := -1.0e9  # +0x128
var _last_check := -1.0e9  # +0x12c
var _callback := Callable()  # +0x104 ("BridgeStart")

func _init(square_table: Array = []) -> void:
	squares = square_table

static func square_model(index: int) -> String:
	return "te5sq%02d" % (index + 1)

# FUN_00445d46. reverse = the turn back after the jump.
static func turn_animation(turn: int, reverse: bool) -> String:
	if turn == 10:
		return ""
	var anim := "GabTe1TurnC"
	if (turn > 19) != reverse:
		anim += "C"
	return anim + str(TURN_ANGLES.get(turn % 10, ""))

func scene_loaded() -> void:
	# FUN_004463d0: identity rotation, translated to the table entry, hidden.
	for i in mini(squares.size(), SQUARE_COUNT):
		if set_model_transform.is_valid():
			set_model_transform.call(square_model(i), Transform3D(Basis.IDENTITY, squares[i]))
		_show(square_model(i), false)
	square = -1
	pending_hide = -1
	glint_step = 10
	busy = false
	glimmer = false
	reshuffle = false
	pre_jump_done = false
	_cycle_start = 0.0
	_last_glint = -1.0e9
	_last_check = -1.0e9

func scene_function(function_name: String, done: Callable) -> void:
	match function_name.to_lower():
		"restart":
			# FUN_0044635f: no callback.
			_play("GabTe5Stand", 1)
			glimmer = false
			reshuffle = false
		"bridgestart":
			_callback = done
		_:
			_finish(done)

# FUN_00445e86.
# FUN_00446260: c_zoom over a bridge square (TE5SQ*) unless a jump is under way.
# Anything else is left to the normal hover (the exe sets c_point first, which
# the normal hover then replaces or keeps).
func hover_cursor(object_name: String) -> String:
	if object_name.begins_with("TE5SQ") and not busy:
		return "C_ZOOM"
	return ""

func on_click(object_name: String) -> bool:
	if busy:
		return true
	var name := object_name.to_lower()
	var code := BAD_JUMP
	if name.begins_with("te5sq"):
		var target := name.substr(5).to_int() - 1
		if square == -1:
			if target != 0:
				return true
			_sheep("CutToCameraAngle(\"TILES\");")
			if _ego() != "":
				_sheep("SetActorPosition(\"%s\", \"STARTPOINT\");" % _ego())
			code = 0x44d
			glimmer = true
			reshuffle = true
		elif square >= 0 and square < SQUARE_COUNT:
			code = int((JUMPS[square] as Dictionary).get(target, BAD_JUMP))
		else:
			return true
		busy = true
		square = target
		_notify(code)
		return true
	if square < 0 or square >= SQUARE_COUNT:
		return false
	if name == "te5_hittest_floor":
		busy = true
		_notify(BAD_JUMP)
		return true
	if name == "te5hittestend" or name == "cs5_far_floor_bad_":
		if square == 7 or square == 8:
			code = 0x459 if square == 7 else 0x44d
			glimmer = false
			reshuffle = false
			square = 9
		busy = true
		_notify(code)
		return true
	if name != "te5_floor":
		return true
	if square == 0:
		code = 0x49d
	elif square == 1:
		code = 0x4f9
	else:
		return true
	square = -1
	glimmer = false
	reshuffle = false
	busy = true
	_notify(code)
	return true

# FUN_00445688 (time in ms).
func advance(delta: float) -> void:
	_time_ms += delta * 1000.0
	var t := _time_ms
	if not glimmer:
		if square != -1 or t - _last_check <= START_CHECK_MS:
			return
		var ego: Variant = ego_position.call() if ego_position.is_valid() else null
		var start: Variant = position_of.call("STARTPOINT") if position_of.is_valid() else null
		if not (ego is Vector3) or not (start is Vector3):
			return
		_last_check = t
		var e: Vector3 = ego
		var s: Vector3 = start
		if absi(int(e.x) - int(s.x)) + absi(int(e.z) - int(s.z)) >= START_RADIUS:
			return
		if t - _last_glint <= START_GLINT_MS:
			return
		_last_glint = t
		_show(square_model(0), true)
		_play("te5glint01", 10)
		if not pre_jump_done:
			_sheep("CallSheep(\"te5\", \"PreFirstJump\");")
			pre_jump_done = true
		return
	if reshuffle:
		# A random order of the nine squares (rand() * (k + 1) / (RAND_MAX + 1)).
		var left := range(SQUARE_COUNT)
		order.clear()
		for k in range(SQUARE_COUNT - 1, -1, -1):
			order.append(left.pop_at(randi_range(0, k)))
		reshuffle = false
		_cycle_start = t
	var step := int((t - _cycle_start) / GLIMMER_STEP_MS)
	if step >= SQUARE_COUNT:
		reshuffle = true
		return
	if step == glint_step:
		return
	var s2: int = order[step] if step < order.size() else -1
	if s2 >= 0 and s2 != square:
		_show(square_model(s2), true)
		_play("te5glint%02d" % (s2 + 1), s2 + 10)
	glint_step = step

# FUN_0044594d.
func _notify(code: int) -> void:
	if code == 1:
		busy = false
		if pending_hide != -1:
			_show(square_model(pending_hide), false)
			pending_hide = -1
	elif code >= 10 and code < 20:
		if code - 10 != square:
			_show(square_model(code - 10), false)
	elif code >= 20 and code < 30:
		var i := code - 20
		if busy:
			pending_hide = i
		else:
			_show(square_model(i), false)
			if square == i:
				square = -1
				_sheep("CallSheep(\"te5\", \"FallDie\");")
				busy = true
	elif code == BAD_JUMP:
		square = -1
		_sheep("CallSheep(\"te5\", \"BishopFallDie\");")
	elif code < 2000:
		var turn := turn_animation((code - 1000) / 10, false)
		if turn == "":
			_notify(code + 1000)
		else:
			_play(turn, code + 1000)
	elif code < 3000:
		_play("GabTe5Jump" + str(JUMP_SUFFIXES.get((code - 2000) % 10, "")), code + 1000)
	elif code < 4000:
		_play("GabTe5Stand", code + 1000)
		if square < 0:
			return
		if square >= SQUARE_COUNT:
			# Flag 0xb9.
			if set_flag.is_valid():
				set_flag.call("CrossedBridge", true)
			_sheep("CallSheep(\"te5\", \"GabeCrossedBridge$\");")
			return
		_show(square_model(square), true)
		_play("te5glow%02d" % (square + 1), square + 20)
	elif code < 5000:
		var back := turn_animation((code - 4000) / 10, true)
		if back == "":
			_notify(1)
		else:
			_play(back, 1)

# StartAnimation with a notify when it ends (FUN_0041f074 + FUN_00420ab6).
func _play(anim: String, code: int) -> void:
	_sheep("wait StartAnimation(\"%s\");" % anim, func() -> void: _notify(code))

func close() -> void:
	_callback = Callable()
