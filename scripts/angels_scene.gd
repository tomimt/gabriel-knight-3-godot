class_name GK3AngelsScene
extends GK3CustomScene

# CHU "custom=Angels": tracing the Four Angels square with laser dots
# (GK3.exe vtable 0x666474). Sheep calls CallSceneFunction("Angel<n>")
# (n = 1..4: chu_laserdot0<n>) and CallSceneFunction("Erase").
#
#   FUN_0041e97a  scene load: no dot, no lines, first-dot line armed
#   FUN_0041ea31  scene function handler
#   FUN_0041eda3  after a line is drawn: solved / all six lines / next dot
#   FUN_0041ef93  erase: dots and lines hidden, FOUR_ANGELS:ERASE = 0
#   FUN_0041e9fe  notify (dialogue end, 5 s timer): param < 2 erases, then
#                 the Sheep callback runs
#
# A line between dots a and b is chu_laser0<k>, k from a + b (2-3 counts as
# 2): 2 -> 3, 3 -> 2, 4 -> 5, 5 -> 1, 6 -> 6, 7 -> 4. The square 1-2, 2-3,
# 3-4, 4-1 is the solution (line bits 0x158); all six lines are 0x1f8.

const NOUN := "FOUR_ANGELS"
const SOLVED := 0x158
const ALL_LINES := 0x1f8
const SOLVED_WAIT := 5.0   # FUN_0041eda3: timer 5000 ms, then erase + callback
const LINE_FOR_SUM := { 2: 3, 3: 2, 4: 5, 5: 1, 6: 6, 7: 4 }

var current := 0            # lastAngelNum (+0xec): the dot shown, 0 = none
var lines := 0              # angelLineFlags (+0xe8): bit (2 << sum) per line
var spoke_all_lines := false  # +0xf0 (never set by the exe)
var very_first := true      # +0xf1: the first dot of this visit
var completed := false      # +0xf2: solved line spoken this visit
var _callback := Callable() # mExternalNotify (+0xdc)
var _timer := -1.0

func scene_loaded() -> void:
	current = 0
	lines = 0
	spoke_all_lines = false
	very_first = true
	completed = false
	_timer = -1.0

func scene_function(function_name: String, done: Callable) -> void:
	if done.is_valid():
		_callback = done
	var traced := _nv_count(NOUN, "TRACE") != 0
	if done.is_valid() and (lines == SOLVED or traced):
		_notify_callback()
		return
	var name := function_name.to_lower()
	if name.begins_with("angel") and name.length() > 5:
		_angel(function_name.unicode_at(5) - 0x30)
	elif name.begins_with("erase"):
		erase()
		_notify_callback()
	else:
		_notify_callback()

func _angel(n: int) -> void:
	if current == 0:
		_set_nv_count(NOUN, "ERASE", 1)
		_show("chu_laserdot0%d" % n, true)
		current = n
		if very_first:
			very_first = false
			# 0x211 is Grace's actor id.
			if _ego() == "GRACE":
				_sheep("wait StartDialogue(\"18P1F0M021\", 1);", _notify.bind(2))
			else:
				_notify_callback()
			return
		_notify_callback()
		return
	_show("chu_laserdot0%d" % current, false)
	_show("chu_laserdot0%d" % n, true)
	if current == n:
		_notify_callback()
		return
	var sum := current + n
	if sum == 5 and absi(current - n) == 1:
		sum = 2
	_show("chu_laser0%d" % int(LINE_FOR_SUM.get(sum, 0)), true)
	lines |= 2 << sum
	_line_drawn(n)

func _line_drawn(n: int) -> void:
	if lines == SOLVED:
		_timer = SOLVED_WAIT
		if not completed:
			completed = true
			# 0x1fb is Gabriel's actor id. No callback: the timer returns to Sheep.
			_sheep("StartDialogue(\"%s\", 1);" % ("18L9M0MZ81" if _ego() == "GABRIEL" else "18P9M0MCE1"))
			if inc_nv_count.is_valid():
				inc_nv_count.call(NOUN, "TRACE")
	elif lines == ALL_LINES:
		if not spoke_all_lines:
			_sheep("wait StartDialogue(\"%s\", 1);" % ("18L9M0MZ82" if _ego() == "GABRIEL" else "18P9M0MTB1"), _notify.bind(1))
	else:
		current = n
		_notify_callback()

func erase() -> void:
	for i in range(1, 5):
		_show("chu_laserdot0%d" % i, false)
	for i in range(1, 7):
		_show("chu_laser0%d" % i, false)
	_set_nv_count(NOUN, "ERASE", 0)
	lines = 0
	current = 0

func _notify(param: int) -> void:
	if param < 2:
		erase()
	_notify_callback()

func _notify_callback() -> void:
	var cb := _callback
	_callback = Callable()
	_finish(cb)

func advance(delta: float) -> void:
	if _timer < 0.0:
		return
	_timer -= delta
	if _timer <= 0.0:
		_timer = -1.0
		_notify(1)

func close() -> void:
	_timer = -1.0
	_callback = Callable()

func get_state() -> Dictionary:
	return { "current": current, "lines": lines, "very_first": very_first, "completed": completed }

func set_state(state: Dictionary) -> void:
	current = int(state.get("current", 0))
	lines = int(state.get("lines", 0))
	very_first = bool(state.get("very_first", true))
	completed = bool(state.get("completed", false))
