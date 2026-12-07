extends SceneTree

# Checks for GK3DebugConsole (GK3.exe MiniConsole: FUN_004269db toggle,
# FUN_0046383b layout, FUN_00462f4e keys, FUN_00463044 execute/history,
# FUN_004ae3c5 location/time jump). Synthetic tables and config.
# Run with: godot --headless --path <project> --script res://tests/test_debug_console.gd

var checks := 0
var failures := 0

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test_config()
	_test_jump()
	_test_sheep_source()
	_test_history()
	_test_execute()
	_test_toggle_key()
	print("debug_console tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

const CFG := """
[Console]
Console Width           = 100
Command Max History     = 40
[MiniConsole]
Display Border          = 5                     // border
Command Caret Color     = 200/200/255
Command Max History     = 3
Console X Offset        = 5
Console Y Offset        = 10
Console Width           = 60
Console Transparent     = no
[Logic]
Max Score = 965
"""

func _test_config() -> void:
	var cfg := GK3DebugConsole.parse_config(CFG)
	check(GK3DebugConsole.config_int(cfg, "console width") == 60, "[MiniConsole] width, not [Console]'s")
	check(GK3DebugConsole.config_int(cfg, "command max history") == 3, "max history")
	check(str(cfg["console background"]) == "minisnaky", "exe default background")
	check(not GK3DebugConsole.config_bool(cfg, "console transparent"), "not transparent")
	check(GK3DebugConsole.config_color(cfg, "command caret color") == Color8(200, 200, 255), "caret color")
	var rect := GK3DebugConsole.console_rect(cfg, Vector2(640, 480), 10)
	check(rect.position == Vector2(32, 48) and is_equal_approx(rect.size.x, 384.0), "rect in percent: %s" % rect)
	check(is_equal_approx(rect.size.y, 10 + 10 + 10 + 10), "two lines plus borders: %s" % rect)
	var defaults := GK3DebugConsole.parse_config("")
	check(GK3DebugConsole.config_int(defaults, "console width") == 45 and GK3DebugConsole.config_int(defaults, "command max history") == 20, "exe defaults")

const LOCS := { "r25": 1, "lby": 2, "cs2": 3 }
const TBS := { "110a": 1, "205p": 2 }

func _jump(text: String) -> Dictionary:
	return GK3DebugConsole.parse_jump(text, LOCS, TBS)

func _test_jump() -> void:
	check(_jump("R25 110A") == { "location": "R25", "timeblock": "110A" }, "location then time")
	check(_jump("  lby") == { "location": "LBY", "timeblock": "" }, "location only")
	check(_jump("205p") == { "location": "", "timeblock": "205P" }, "time only")
	check(_jump("205P cs2") == { "location": "CS2", "timeblock": "205P" }, "digit first: time then location")
	check(_jump("r25110a") == { "location": "R25", "timeblock": "110A" }, "no space needed")
	check(_jump("R25 110Axyz") == { "location": "R25", "timeblock": "110A" }, "the rest is ignored")
	check(_jump("R25 xyz").is_empty(), "a bad second code: not a jump")
	check(_jump("R25 ").is_empty(), "trailing space: the exe looks up an empty code")
	check(_jump("SetFlag(\"X\")").is_empty(), "Sheep: not a jump")
	check(_jump("999").is_empty(), "unknown timeblock")
	check(_jump("{ x }").is_empty() and _jump("").is_empty(), "other first characters")

func _test_sheep_source() -> void:
	check(GK3DebugConsole.sheep_source("SetFlag(\"A\");") == "{ SetFlag(\"A\"); }", "braces added")
	check(GK3DebugConsole.sheep_source("{ SetFlag(\"A\"); }") == "{ SetFlag(\"A\"); }", "braces kept")

func _test_history() -> void:
	var c := GK3DebugConsole.new()
	c.max_history = 3
	for t in ["a", "b", "B", "c", "d"]:
		c.record_history(t)
	check(c.history == PackedStringArray(["d", "c", "b"]), "newest first, case-insensitive dedupe, trimmed: %s" % c.history)
	check(c.select_history(0) == "d" and c.history_index == 0, "Up from -1: newest")
	check(c.select_history(0) == "", "same index: no change")
	check(c.select_history(9) == "b" and c.history_index == 2, "clamped to the oldest")
	c.record_history("edited text")
	check(c.history == PackedStringArray(["b", "d", "c"]) and c.history_index == -1, "the browsed entry moves to the front: %s" % c.history)
	c.select_history(0)
	c.record_history("x")
	check(c.history == PackedStringArray(["b", "d", "c"]), "browsing the newest: unchanged")
	check(c.select_history(-2) == "b", "Down from -1 clamps to the newest")
	c.free()

func _test_execute() -> void:
	var c := GK3DebugConsole.new()
	c.locations = LOCS
	c.timeblocks = TBS
	var ran := []
	var jumps := []
	c.run_sheep = func(source: String, script_name: String) -> String:
		ran.append([source, script_name])
		return "" if source.find("bad") < 0 else "parse error"
	c.jump = func(location: String, timeblock: String) -> void: jumps.append([location, timeblock])
	check(not c.execute("   "), "empty line: nothing")
	check(c.execute("lby 205p") and jumps == [["LBY", "205P"]] and ran.is_empty(), "jump, no Sheep")
	check(c.execute("SetFlag(\"A\")") and ran[0] == ["{ SetFlag(\"A\") }", "`Console`:0"], "Sheep as `Console`:0: %s" % [ran])
	check(c.execute("bad") and ran[1][1] == "`Console`:1", "counter increments")
	check(c.history == PackedStringArray(["bad", "SetFlag(\"A\")", "lby 205p"]), "all lines go to history")
	c.free()

func _test_toggle_key() -> void:
	var e := InputEventKey.new()
	e.pressed = true
	e.physical_keycode = KEY_QUOTELEFT
	e.ctrl_pressed = true
	e.shift_pressed = true
	check(GK3DebugConsole.is_toggle_event(e), "Ctrl+Shift+`")
	e.alt_pressed = true
	check(not GK3DebugConsole.is_toggle_event(e), "Alt must be up (mask 0x38 == 0x18)")
	e.alt_pressed = false
	e.shift_pressed = false
	check(not GK3DebugConsole.is_toggle_event(e), "Ctrl alone isn't enough")
