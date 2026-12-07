class_name GK3CircleScene
extends GK3CustomScene

# TE3 "custom=Circle": the rotating ring and the pendulum (GK3.exe CircleScene,
# vtable 0x673fcc, notify object at +0xd0 with vtable [0x45a5aa, 0x458c48]).
# The 24 ring blocks te3_r01..24 turn about the room's Y axis once every
# circlePeriod seconds. The pendulum swings in the X/Y plane about a pivot
# 2009.5 units up, and its blade hits a ring block at each end of the swing.
# Gabriel jumps onto the ring and hops from block to block. He grabs the
# pendulum near the end of a swing on his side, rides it (the
# te3__pendulum_gabe model), and drops onto the altar (te3_hpaltar) inside
# the safe angle window. The scale puzzle at the altar is plain Sheep.
#
#   FUN_00457e4a  scene load: state 0, FUN_00459d83, flag Te3GabeAtAltar cleared
#   FUN_00459d83  init (also "restart", unless at the altar): PENDULUM.TXT
#                 (circlePeriod, pendulumCycle, pendulumAngle, updateTime,
#                 startSafe, endSafe, landDist), ring and pendulum reset, door shut
#   FUN_00457eed  update (+0x20): fixed updateTime steps; ring, Gabriel on the ring
#                 (with the 800 ms side-jump speed profile), FUN_00459abc
#   FUN_00459abc  pendulum: angle = cos(phase) * amplitude; strike zones and the
#                 block under each end now and 1 s ahead
#   FUN_0045848e  click hook, by state: FUN_0045906d (floor: onto the ring),
#                 FUN_004593d6 (ring: side jumps, grab), FUN_00459736 (pendulum:
#                 drop to the altar)
#   FUN_00458c48  notify: animation chain, kill and grab follow-ups
#   FUN_0045858e  hit by the blade; FUN_0045871d grab; FUN_0045898f landing
#   FUN_0045850e  hover cursors (hover_cursor)
#
# States (+0xdc): 0 floor, 7 jumping on, 8 landing on the ring, 1 on the ring,
# 9 side jump, 2 on the pendulum, 10 jumping off, 3 at the altar, 4 fell,
# 5 hit, 6 after the hit.

const BLOCKS := 24
const PIVOT_HEIGHT := 2009.5        # +0x1b4 (0x44fb3052)
const RING_RADIUS := 775.0          # FUN_00459117
const JUMP_MS := 800                # FUN_004592d7: side-jump length
const ZONE_HALF := PI / 6.0         # strike zones: 30 degrees of phase
const LOOKAHEAD_MS := 1000.0        # +0x1d0 / +0x17c look 1 s ahead
const KILL_TIMER_MS := 2000         # +0xec timer

# Hooks (besides GK3CustomScene's).
var set_model_transform := Callable()  # (model: String, xf: Transform3D in GK3 world) -> void
var set_flag := Callable()             # (name: String, on: bool) -> void
var rotate_ego := Callable()           # (angle: float) -> void: about the world Y axis through the origin
var place_ego := Callable()            # (pos: Vector3, heading: float radians) -> void
var ego_position := Callable()         # () -> Variant (Vector3 feet in GK3 world, or null)
var position_of := Callable()          # (name: String) -> Variant (SIF position Vector3, or null)
var model_center := Callable()         # (model: String) -> Variant (world AABB centre, or null)

var config := {}           # PENDULUM.TXT
var configured := false

var state := 0             # +0xdc
var block := -2            # +0x188: Gabriel's block (-2 floor, -3 pendulum)
var target := -2           # +0x180
var strike_block := -1     # +0x178: block under the blade end now
var ahead_block := -1      # +0x17c: the same 1 s ahead
var side := 2              # +0xe4 (+0xe0 = previous)
var ahead_side := 0        # +0xe8
var ring_angle := 0.0      # +0x1b8 (wrapped)
var ring_ahead := 0.0      # +0x1d0
var ring_total := 0.0      # the models' rotation (the exe accumulates matrices)
var pend_angle := 0.0      # +0x1ac
var pend_delta := 0.0      # +0x1b0
var amplitude := 0.0       # +0x1c8 (+0x1c4 = initial)
var ring_speed := 0.0      # +0x1bc rad/ms
var pend_speed := 0.0      # +0x1c0 rad/ms
var jump_left := 0         # +0x19c ms
var jump_speed := 0.0      # +0x208 rad/ms
var kill_on_land := false  # +0x195
var grab_on_land := false  # +0x196
var killed := false        # +0x197
var flipped := true        # +0x198: false = the riding model is turned half round
var pendulum_on := true    # +0x194
var pendulum_model := "te3_pendulum_center_code"  # +0x15c
var _zones := {}
var _now := 0.0            # update time (ms)
var _last := 0.0           # +0x16c (0 = first update)
var _start := 0.0          # +0x170
var _timer := -1.0         # +0xec
var _timer_code := 0
var _ego_turn := 0.0

static func ring_model(index: int) -> String:
	return "te3_r%02d" % (index + 1)

# PENDULUM.TXT: "key = value  // comment" lines; ";" comments.
static func parse_config(text: String) -> Dictionary:
	var out := {}
	for raw in text.split("\n"):
		var line := raw.strip_edges()
		var cut := line.find("//")
		if cut >= 0:
			line = line.substr(0, cut)
		if line.begins_with(";") or not line.contains("="):
			continue
		var key := line.get_slice("=", 0).strip_edges().to_lower()
		var value := line.get_slice("=", 1).strip_edges()
		if key != "" and value.is_valid_float():
			out[key] = value.to_float()
	return out

func _init(pendulum_config: Dictionary = {}) -> void:
	config = pendulum_config

func _cfg(key: String) -> float:
	return float(config.get(key.to_lower(), 0.0))

# FUN_00457e4a.
func scene_loaded() -> void:
	state = 0
	_init_scene()
	if set_flag.is_valid():
		set_flag.call("Te3GabeAtAltar", false)

# FUN_0045846c: "restart" re-inits; the callback never runs (the TE3 Sheep
# never calls CallSceneFunction).
func scene_function(function_name: String, _done: Callable) -> void:
	if function_name.to_lower() == "restart":
		_init_scene()

# FUN_00459d83.
func _init_scene() -> void:
	if state == 3:
		return
	configured = not config.is_empty()
	if not configured:
		return
	var period_ms := _cfg("circlePeriod") * 1000.0
	var cycle_ms := _cfg("pendulumCycle") * period_ms / 24.0
	amplitude = deg_to_rad(_cfg("pendulumAngle"))
	ring_speed = TAU / period_ms if period_ms > 0.0 else 0.0
	pend_speed = TAU / cycle_ms if cycle_ms > 0.0 else 0.0
	# Phase zones (radians, wrapped as FUN_00541c00 does).
	var d8 := _wrap(6.1959)                  # 0x40c644f8, 355 degrees
	var e4 := _wrap(3.0543)                  # 0x40437a15, 175 degrees
	_zones = {
		"d8": d8, "dc": _wrap(d8 + ZONE_HALF),
		"e0": _wrap(e4 - ZONE_HALF), "e4": e4,
		"e8": e4, "ec": _wrap(e4 + ZONE_HALF),
		"f0": _wrap(d8 + TAU - ZONE_HALF), "f4": d8,
	}
	kill_on_land = false
	grab_on_land = false
	killed = false
	flipped = true
	pendulum_on = true
	jump_left = 0
	ring_angle = 0.0
	ring_total = 0.0
	ring_ahead = ring_speed * LOOKAHEAD_MS
	# The exe stores pendulumAngle in radians times pi/180 here (+0x1ac); the
	# first update replaces it.
	pend_angle = amplitude * 0.017453292
	pend_delta = 0.0
	pendulum_model = "te3_pendulum_center_code"
	_show("te3__pendulum_gabe", false)
	_show("te3_pendulum_center_code", true)
	_show("te3_pendulum_center", false)
	state = 0
	block = -2
	target = -2
	side = 2
	ahead_side = 0
	_last = 0.0
	_timer = -1.0
	_apply_ring()
	_apply_pendulum()
	_sheep("StartAnimation(\"te3_doorclose\");")

static func _wrap(a: float) -> float:
	while a < -TAU:
		a += TAU
	while a > TAU:
		a -= TAU
	return a

# FUN_0045848e.
func on_click(object_name: String) -> bool:
	if not configured:
		return false
	var name := object_name.to_lower()
	match state:
		0:
			# FUN_0045906d.
			if name.begins_with("te3_r") and name.length() == 7:
				state = 7
				_play("GabTE3JumpFS", 6)
				return true
			return false
		1:
			return _click_ring(name)
		2:
			return _click_pendulum(name)
	return false

# FUN_004593d6.
func _click_ring(name: String) -> bool:
	var can_grab := (ahead_side == 1 and (block + 1) % BLOCKS == ahead_block) \
			or (ahead_block == block and (ahead_side == 2 or ahead_side == 0))
	if name.begins_with("te3_pend") and can_grab:
		_sheep("StartAnimation(\"GabJmpPndulm\");")
		_grab()
		return true
	if (block + 23) % BLOCKS == ahead_block:
		return true
	if name.begins_with("te3_r") and name.length() == 7:
		var n := name.substr(5).to_int() - 1
		if jump_left != 0 or ((block + 1) % BLOCKS != n and (block + 23) % BLOCKS != n):
			return false
		if ahead_side == 0 or ahead_block != target:
			kill_on_land = false
			grab_on_land = false
			if (n == 0 and block == 23) or (block <= n and not (n == 23 and block == 0)):
				_play("GabTE3JumpLS", 9)
				jump_speed = PI / 12.0
			else:
				_play("GabTE3JumpRS", 8)
				jump_speed = -PI / 12.0
			state = 9
			target = n
		else:
			_camera("KILL_LOW" if pend_angle <= 0.0 else "KILL_HIGH")
			if ahead_side == 2 and target == (block + 1) % BLOCKS:
				kill_on_land = false
				grab_on_land = true
			else:
				kill_on_land = true
				grab_on_land = false
		return true
	if name == "te3_pendulum_center_code":
		if (ahead_side == 2 or ahead_side == 0) and (ahead_block == block or (block + 1) % BLOCKS == ahead_block):
			_sheep("StartAnimation(\"GabJmpPndulm\");")
			_grab()
		return true
	if name in ["te3_cieling", "te3_innerwalls", "te3_outer_walls", "te3_wallslots"]:
		return false
	_sheep("StartDialogue(\"1SERM44V51\",1);")
	return true

# FUN_0045850e: the hover cursor by state.
# - Floor (0), FUN_0045989d: c_zoom over a ring block (te3_rNN, 7 chars).
# - On the ring (1), FUN_004598f4: c_grab over the pendulum when the blade is due
#   at Gabriel's block or the next one (+0x17c == +0x188 or +0x188 + 1); c_zoom over
#   the blocks either side (block number - 1 == +0x188 +- 1, mod 24).
# - On the pendulum (2), FUN_004599d8: c_grab over te3_hpaltar inside the safe
#   window. Unlike the click, the angle here is degrees + the swing delta (+0x1b0).
# - Altar (3), FUN_00459ab7: nothing.
func hover_cursor(object_name: String) -> String:
	var lower := object_name.to_lower()
	match state:
		0:
			if lower.begins_with("te3_r") and lower.length() == 7:
				return "C_ZOOM"
		1:
			if lower.begins_with("te3_pend") and (ahead_block == block or (block + 1) % BLOCKS == ahead_block):
				return "C_GRAB"
			if lower.begins_with("te3_r") and lower.length() == 7:
				var n := lower.substr(5).to_int()
				if (block + 1) % BLOCKS == n - 1 or (block + BLOCKS - 1) % BLOCKS == n - 1:
					return "C_ZOOM"
		2:
			if lower == "te3_hpaltar" and block == -3:
				var deg := rad_to_deg(pend_angle) + pend_delta
				var start_safe := _cfg("startSafe")
				var end_safe := _cfg("endSafe")
				if (-start_safe < deg and deg < -end_safe and pend_delta > 0.0) 						or (end_safe < deg and deg < start_safe and pend_delta < 0.0):
					return "C_GRAB"
	return ""

# FUN_00459736: drop onto the altar inside the safe window, on the down swing.
func _click_pendulum(name: String) -> bool:
	if name == "te3_hpaltar":
		var deg := rad_to_deg(pend_angle)
		var start_safe := _cfg("startSafe")
		var end_safe := _cfg("endSafe")
		if (-start_safe < deg and deg < -end_safe and pend_delta > 0.0) \
				or (end_safe < deg and deg < start_safe and pend_delta < 0.0):
			_camera("LONG_ALTAR")
			state = 10
			_play("GabJmpOffPen", 13)
		return true
	if name in ["te3_cieling", "te3_innerwalls", "te3_outer_walls", "te3_wallslots"]:
		return false
	_sheep("StartDialogue(\"1SERM44V51\",1);")
	return true

# FUN_00457eed (delta in seconds; the exe gets the time in ms).
func advance(delta: float) -> void:
	if not configured:
		return
	_now += delta * 1000.0
	if _timer >= 0.0:
		_timer -= delta * 1000.0
		if _timer < 0.0:
			_notify(_timer_code)
	if _last == 0.0:
		_last = maxf(_now, 1.0)
		_start = _last
		_apply_pendulum()
		return
	var step := maxf(_cfg("updateTime"), 1.0)
	_ego_turn = 0.0
	var moved := false
	while _last + 0.0001 < _now:
		var dt := minf(step, _now - _last)
		_last += dt
		_step(dt)
		moved = true
	if moved:
		_apply_ring()
		_apply_pendulum()
		if _ego_turn != 0.0 and rotate_ego.is_valid():
			rotate_ego.call(_ego_turn)

func _step(dt: float) -> void:
	var turn := dt * ring_speed
	ring_angle += turn
	ring_ahead += turn
	ring_total += turn
	if ring_angle > TAU:
		ring_angle -= TAU
	if ring_ahead > TAU:
		ring_ahead -= TAU
	if state == 1 or state == 6 or state == 8 or state == 9:
		var extra := 0.0
		if jump_left != 0:
			var chunk := mini(int(dt), jump_left)
			var before := JUMP_MS - jump_left
			extra = (_jump_profile(before + chunk) - _jump_profile(before)) * jump_speed
			jump_left -= chunk
			if jump_left == 0:
				block = target
				if kill_on_land:
					_hit()
				elif grab_on_land:
					_grab()
		_ego_turn += turn + extra
	_pendulum(_last)

# The side jump's speed profile (FUN_00457eed): 0.32 for the first 66 ms,
# 0.8 to 198 ms, then 1.12; integrated, about one block (pi / 12) in 800 ms.
static func _jump_profile(ms: int) -> float:
	var m := float(clampi(ms, 0, JUMP_MS))
	return minf(m, 66.0) * 0.32 + clampf(m - 66.0, 0.0, 132.0) * 0.8 + maxf(m - 198.0, 0.0) * 1.12

# FUN_00459abc.
func _pendulum(t: float) -> void:
	if not pendulum_on:
		return
	var phase := _wrap((t - _start) * pend_speed)
	var a := cos(phase) * amplitude
	pend_delta = a - pend_angle
	pend_angle = a
	if state != 1:
		return
	var prev := side
	var zone := _zone(phase)
	side = zone[0]
	var k := int(ring_angle * 3.8197186)   # 24 / 2pi, truncated (_ftol)
	strike_block = _block_for(zone[1], k)
	if side == 2:
		strike_block = (strike_block + 23) % BLOCKS
		if prev != 2:
			_strike(strike_block)
	elif side == 1 and prev != 1:
		_strike(strike_block)
	var ahead := _zone(_wrap(phase + pend_speed * LOOKAHEAD_MS))
	ahead_side = ahead[0]
	ahead_block = _block_for(ahead[1], int(ring_ahead * 3.8197186))

static func _block_for(zone: int, k: int) -> int:
	if zone == 1:
		return posmod(29 - k, BLOCKS)
	if zone == 2:
		return posmod(41 - k, BLOCKS)
	return -1

# FUN_00458f70: [side, zone] for a pendulum phase.
func _zone(p: float) -> Array:
	var z := _zones
	if float(z.d8) <= float(z.dc):
		if p < float(z.dc) and float(z.d8) < p:
			return [2, 1]
	elif p < float(z.dc) or float(z.d8) < p:
		return [2, 1]
	if float(z.e0) < p and p < float(z.e4):
		return [1, 2]
	if float(z.e8) < p and p < float(z.ec):
		return [2, 2]
	if p <= float(z.f0) or float(z.f4) <= p:
		return [0, 0]
	return [1, 1]

# FUN_00458f26 / FUN_00458f4b.
func _strike(at: int) -> void:
	if not killed and block == target and block == at:
		_hit()

# FUN_0045858e: the blade hits Gabriel.
func _hit() -> void:
	_camera("KILL_LOW" if pend_angle <= 0.0 else "KILL_HIGH")
	jump_left = 0
	kill_on_land = false
	grab_on_land = false
	killed = true
	state = 5
	_show(pendulum_model, false)
	_show("te3_pendulum_center", true)
	var front := side == 1
	var anim := ("GabTE3PnFtL" if front else "GabTE3PnBkL") if pend_angle <= 0.0 else ("GabTE3PnFtH" if front else "GabTE3PnBkH")
	_sheep("StartDialogue(\"1regj67q81\",1); wait StartAnimation(\"%s\");" % anim, func() -> void: _notify(0))

# FUN_0045871d: Gabriel grabs the pendulum.
func _grab() -> void:
	_camera("KILL_LOW" if pend_angle <= 0.0 else "KILL_HIGH")
	jump_left = 0
	kill_on_land = false
	grab_on_land = false
	state = 2
	block = -3
	target = -3
	amplitude -= 0.034906585   # 2 degrees less swing with Gabriel on it
	_show("te3_pendulum_center_code", false)
	_show("te3__pendulum_gabe", true)
	_sheep("HideModel(\"gab\"); HideModel(\"gabmic\");")
	if get_flag.is_valid() and not bool(get_flag.call("Te3FirstPendGrab")):
		_sheep("ChangeScore(\"e_temple_grab_pendulum\");")
		if set_flag.is_valid():
			set_flag.call("Te3FirstPendGrab", true)
	pendulum_model = "te3__pendulum_gabe"
	# The riding model is turned half round when it is on the other side.
	if (pend_angle < 0.0 and flipped) or (pend_angle > 0.0 and not flipped):
		flipped = not flipped
	_apply_pendulum()
	_timer = KILL_TIMER_MS
	_timer_code = 2

# FUN_0045898f: off the pendulum: onto the altar or down the shaft.
func _land() -> void:
	_show("te3__pendulum_gabe", false)
	_show("te3_pendulum_center_code", true)
	_sheep("ShowModel(\"gab\"); ShowModel(\"gabmic\");")
	pendulum_model = "te3_pendulum_center_code"
	_apply_pendulum()
	var deg := rad_to_deg(pend_angle)
	var land_dist := _cfg("landDist")
	var ref: Variant = position_of.call("gabe_fall_reference") if position_of.is_valid() else null
	var bob := Vector3(PIVOT_HEIGHT * sin(pend_angle), 0.0, 0.0)
	if ref is Vector3:
		bob.y = (ref as Vector3).y
	if place_ego.is_valid():
		place_ego.call(bob, 1.3 if pend_delta > 0.0 else -1.3)
	if deg < -land_dist or land_dist < deg:
		_camera("FALL_DOWN")
		_play("GabeFallDeath", 1)
		state = 4
		return
	var stand: Variant = position_of.call("ALTAR_STAND") if position_of.is_valid() else null
	if stand is Vector3:
		_sheep("SetActorPosition(\"%s\", \"ALTAR_STAND\");" % (_ego() if _ego() != "" else "GABRIEL"))
	_camera("ALTAR_UP")
	pendulum_on = false
	state = 3
	jump_left = 0
	amplitude = 0.0
	if get_flag.is_valid() and not bool(get_flag.call("Te3FirstPendDrop")):
		_sheep("ChangeScore(\"e_temple_drop_platform\");")
		if set_flag.is_valid():
			set_flag.call("Te3FirstPendDrop", true)
	if set_flag.is_valid():
		set_flag.call("Te3GabeAtAltar", true)
	_sheep("CallSheep(\"te3\", \"GabeOnPillar$\");")

# FUN_00459117: Gabriel lands on the ring block in front of the door.
func _land_on_ring() -> void:
	var k := int(ring_angle * 3.8197186)
	var b := 23 - k
	_play("GabTE3JumpFE", 7)
	_sheep("StartAnimation(\"te3_doorclose\");")
	state = 8
	block = b
	target = b
	var center: Variant = model_center.call(ring_model(posmod(b, BLOCKS))) if model_center.is_valid() else null
	var ego: Variant = ego_position.call() if ego_position.is_valid() else null
	if center is Vector3 and place_ego.is_valid():
		var dir := (center as Vector3).normalized() * RING_RADIUS
		var pos := Vector3(dir.x, (ego as Vector3).y if ego is Vector3 else 0.0, dir.z)
		place_ego.call(pos, atan2(dir.x, dir.z) + PI)
	_camera("JUMP_OUT")

# FUN_004592d7: the middle of a side jump; the 800 ms slide starts.
func _side_jump(left: bool) -> void:
	_play("GabTE3JumpLM" if left else "GabTE3JumpRM", 11 if left else 10)
	jump_left = JUMP_MS
	jump_speed /= float(JUMP_MS)

# FUN_00458c48.
func _notify(code: int) -> void:
	match code:
		0:
			state = 6
			_show(pendulum_model, true)
			_show("te3_pendulum_center", false)
			_camera("AFTERKILL_LOW" if pend_angle <= 0.0 else "AFTERKILL_HIGH")
			_timer = KILL_TIMER_MS
			_timer_code = 1
		1:
			_timer = -1.0
			_sheep("CallSheep(\"te3\", \"die$\");")
		2:
			_timer = -1.0
			_camera("LONG_ALTAR")
		6:
			_land_on_ring()
		7:
			state = 1
		8:
			_side_jump(false)
		9:
			_side_jump(true)
		10:
			_play("GabTE3JumpRE", 7)
		11:
			_play("GabTE3JumpLE", 7)
		13:
			_land()

func _play(anim: String, code: int) -> void:
	_sheep("wait StartAnimation(\"%s\");" % anim, func() -> void: _notify(code))

func _camera(angle: String) -> void:
	_sheep("CutToCameraAngle(\"%s\");" % angle)

func _apply_ring() -> void:
	if not set_model_transform.is_valid():
		return
	var xf := Transform3D(Basis(Vector3.UP, ring_total), Vector3.ZERO)
	for i in BLOCKS:
		set_model_transform.call(ring_model(i), xf)

# The pendulum turns about (0, PIVOT_HEIGHT, 0) on Z; sound_bit rides the bob.
func _apply_pendulum() -> void:
	# State 5 (hit): the exe stops placing the model (te3_pendulum_center shows).
	if not set_model_transform.is_valid() or state == 5:
		return
	var pivot := Vector3(0.0, PIVOT_HEIGHT, 0.0)
	var basis := Basis(Vector3(0, 0, 1), pend_angle)
	if pendulum_model == "te3__pendulum_gabe" and not flipped:
		basis = basis * Basis(Vector3.UP, PI)
	set_model_transform.call(pendulum_model, Transform3D(basis, pivot - basis * pivot))
	var bob := Vector3(PIVOT_HEIGHT * sin(pend_angle), PIVOT_HEIGHT * (1.0 - cos(pend_angle)), 0.0)
	set_model_transform.call("sound_bit", Transform3D(Basis.IDENTITY, bob))

func close() -> void:
	_timer = -1.0
