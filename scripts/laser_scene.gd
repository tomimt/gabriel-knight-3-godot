class_name GK3LaserScene
extends GK3CustomScene

# CS2 "custom=Laser": Montreaux's five turning heads and their lasers
# (GK3.exe LaserScene, vtable 0x67c218; registered by FUN_004c256b).
# Sheep calls CallSceneFunction("turnL<n>") / ("turnR<n>") (n = 1..5) and
# ("toggleLasers").
#
#   FUN_004c2912  scene load: head/beam positions, headings, saved turns
#   FUN_004c3023  scene function handler
#   FUN_004c3197  turn: Grace's GraCs2TrnHead<L|R><new index> animation, and a
#                 450 ms timer
#   FUN_004c32b3  timer: the head starts turning (1333 ms, any angle)
#   FUN_004c2d6a  update: beams follow the heads; the turning head moves
#   FUN_004c2f55  notify: animation done -> head snapped, Sheep callback
#   FUN_004c349c  beam: a ray from the head to the BSP / other heads / Grace
#
# Each head has five turn positions, aimed (index 0..4) at the head one along,
# the head two along, the centre, the head three along and the head four
# along. Index 2 is the default. Turning left adds one (mod 5), right adds 4.
# Turns persist in the game variables Cs2Head1..5 (InitHeads = set up). The
# staircase opens (flag StaircaseOpen) when a turn finishes with every head at
# index 1 or every head at index 3 (a pentagram); any turn clears the flag.

const TURN_DELAY_MS := 450.0             # FUN_004c3197 timer
const TURN_TIME_MS := 20.0 * 66.666664   # DAT_00700274 (static init 0x4c23d2)
const BEAM_HEIGHT := 57.0                # head position y replaced by 57.0
const BEAM_REACH := 1000.0
const BEAM_GAP := 3.0
const BEAM_WIDTH := 0.2
const EGO_MODEL := "gra"                 # 0x67c3d0: Grace blocks the beams too

# Hooks (besides GK3CustomScene's).
var set_model_transform := Callable()  # (model: String, xf: Transform3D) GK3 world space
var cast_ray := Callable()             # (from, to, models: Array, ignore: String) -> float distance
var set_flag := Callable()             # (name: String, on: bool) -> void

var heads: Array = []        # head positions (exe table 0x6eef6c)
var beam_start: Array = []
var headings: Array = []     # [head][index] radians, heading = atan2(x, z)
var turn: Array = [2, 2, 2, 2, 2]
var lasers_on := false
var turn_head := -1
var turn_left := false
var curr_head := -1
var curr_heading := 0.0
var tgt_heading := 0.0
var turn_rate := 0.0         # radians per ms
var anim_finished := false
var _last_update := -1.0
var _clock_ms := 0.0
var _turn_timer := -1.0
var _callback := Callable()

func _init(head_positions: Array = []) -> void:
	heads = head_positions

static func head_model(i: int) -> String:
	return "cs2head0%d" % (i + 1)

static func laser_model(i: int) -> String:
	return "cs2laser_0%d" % (i + 1)

func scene_loaded() -> void:
	curr_head = -1
	lasers_on = false
	_turn_timer = -1.0
	_callback = Callable()
	if heads.size() != 5:
		push_warning("GK3LaserScene: no head positions (GK3.exe table missing)")
		return
	beam_start.clear()
	var center := Vector3.ZERO
	for i in 5:
		var h: Vector3 = heads[i]
		beam_start.append(Vector3(h.x, BEAM_HEIGHT, h.z))
		center += beam_start[i]
		_show(laser_model(i), false)
	center *= 0.2
	if _var("InitHeads") == 0:
		for i in 5:
			turn[i] = 2
			_set_var("Cs2Head%d" % (i + 1), 2)
	else:
		for i in 5:
			turn[i] = posmod(_var("Cs2Head%d" % (i + 1)), 5)
	_set_var("InitHeads", 1)
	headings.clear()
	for i in 5:
		var row := []
		for j in 5:
			var target: Vector3 = center if j == 2 else beam_start[(i + [1, 2, 0, 3, 4][j]) % 5]
			var d: Vector3 = target - beam_start[i]
			row.append(atan2(d.x, d.z))
		headings.append(row)
	for i in 5:
		_place_head(i, float(headings[i][turn[i]]))
	_sheep("StartAnimation(\"cs2lasersOff\");")

func scene_function(function_name: String, done: Callable) -> void:
	var name := function_name.to_lower()
	if name.begins_with("turn") and name.length() > 5 and name[4] in ["l", "r"] and heads.size() == 5:
		var head := function_name.unicode_at(5) - 0x31
		if head >= 0 and head < 5:
			_turn(done, name[4] == "l", head)
			if get_flag.is_valid() and bool(get_flag.call("StaircaseOpen")):
				_flag("StaircaseOpen", false)
			return
	if name == "togglelasers" and heads.size() == 5:
		lasers_on = not lasers_on
		for i in 5:
			_update_beam(i)
			_show(laser_model(i), lasers_on)
		_sheep("StartAnimation(\"%s\");" % ("cs2lasersOn" if lasers_on else "cs2lasersOff"))
	_finish(done)

func _turn(done: Callable, left: bool, head: int) -> void:
	turn_left = left
	turn_head = head
	_callback = done
	_turn_timer = TURN_DELAY_MS
	var next := (int(turn[head]) + (1 if left else 4)) % 5
	anim_finished = false
	_sheep("wait StartAnimation(\"GraCs2TrnHead%s%d\");" % ["L" if left else "R", next], _on_animation_done)

# FUN_004c32b3
func _start_rotation() -> void:
	var h := turn_head
	curr_head = h
	curr_heading = float(headings[h][turn[h]])
	turn[h] = (int(turn[h]) + (1 if turn_left else 4)) % 5
	_set_var("Cs2Head%d" % (h + 1), int(turn[h]))
	tgt_heading = _wrap(float(headings[h][turn[h]]))
	curr_heading = _wrap(curr_heading)
	var diff := 0.0
	if not turn_left and curr_heading <= tgt_heading:
		diff = (tgt_heading - TAU) - curr_heading
	elif turn_left and tgt_heading <= curr_heading:
		diff = (TAU - curr_heading) + tgt_heading
	else:
		diff = tgt_heading - curr_heading
	turn_rate = diff / TURN_TIME_MS
	_last_update = -1.0

# FUN_004c2f55, 0x54d
func _on_animation_done() -> void:
	anim_finished = true
	if curr_head >= 0:
		_place_head(curr_head, float(headings[curr_head][turn[curr_head]]))
		curr_head = -1
	_notify_callback()

func advance(delta: float) -> void:
	_clock_ms += delta * 1000.0
	if _turn_timer >= 0.0:
		_turn_timer -= delta * 1000.0
		if _turn_timer <= 0.0:
			_turn_timer = -1.0
			_start_rotation()
	if lasers_on:
		for i in 5:
			_update_beam(i)
	if curr_head < 0:
		return
	_place_head(curr_head, curr_heading)
	var step := 0.0
	if _last_update >= 0.0:
		step = (_clock_ms - _last_update) * turn_rate
	_last_update = _clock_ms
	if absf(curr_heading - tgt_heading) <= absf(step):
		curr_head = -1
		curr_heading = tgt_heading
		var t0 := int(turn[0])
		if (t0 == 1 or t0 == 3) and turn.count(t0) == 5:
			_flag("StaircaseOpen", true)
		if anim_finished:
			_notify_callback()
	else:
		curr_heading = _wrap(curr_heading + step)

func _update_beam(i: int) -> void:
	var h := curr_heading if i == curr_head else float(headings[i][turn[i]])
	var dir := Vector3(sin(h), 0.0, cos(h))
	var start: Vector3 = beam_start[i]
	var end := start + dir * BEAM_REACH
	var dist := BEAM_REACH
	if cast_ray.is_valid():
		var models := []
		for k in 5:
			models.append(head_model(k))
		models.append(EGO_MODEL)
		dist = float(cast_ray.call(start, end, models, head_model(i)))
	var length := dist - BEAM_GAP
	var basis := Basis(Vector3.UP, h) * Basis.from_scale(Vector3(BEAM_WIDTH, BEAM_WIDTH, length * 0.01))
	_transform(laser_model(i), Transform3D(basis, start + dir * BEAM_GAP))

func _place_head(i: int, heading: float) -> void:
	_transform(head_model(i), Transform3D(Basis(Vector3.UP, heading), heads[i]))

func _transform(model: String, xf: Transform3D) -> void:
	if set_model_transform.is_valid():
		set_model_transform.call(model, xf)

func _notify_callback() -> void:
	var cb := _callback
	_callback = Callable()
	_finish(cb)

func _var(n: String) -> int:
	return int(get_var.call(n)) if get_var.is_valid() else 0

func _set_var(n: String, v: int) -> void:
	if set_var.is_valid():
		set_var.call(n, v)

func _flag(n: String, on: bool) -> void:
	if set_flag.is_valid():
		set_flag.call(n, on)

static func _wrap(a: float) -> float:
	while a < 0.0:
		a += TAU
	while a > TAU:
		a -= TAU
	return a

func close() -> void:
	_turn_timer = -1.0
	_callback = Callable()

func get_state() -> Dictionary:
	return { "lasers_on": lasers_on }

func set_state(state: Dictionary) -> void:
	lasers_on = bool(state.get("lasers_on", false))
	if heads.size() == 5 and not beam_start.is_empty():
		for i in 5:
			_update_beam(i)
			_show(laser_model(i), lasers_on)
