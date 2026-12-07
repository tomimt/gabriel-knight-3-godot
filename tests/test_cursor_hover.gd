extends SceneTree

# Checks for GK3CursorHover (GK3.exe scene hover FUN_00500b06 / FUN_00500e7d /
# FUN_004da433) and the custom scene hovers (TE5 FUN_00446260, TE3 FUN_0045850e).
# Run with: godot --headless --path <project> --script res://tests/test_cursor_hover.gd

var checks := 0
var failures := 0

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _test_wait_stack() -> void:
	var w := GK3CursorHover.WaitStack.new()
	check(w.set_normal("C_ZOOM") == "C_ZOOM", "no wait: the normal cursor applies")
	check(w.begin() == "C_WAIT", "first begin: c_wait")
	check(w.begin() == null, "nested begin: unchanged")
	check(w.set_normal("C_POINT") == null, "normal cursor during a wait is only stored")
	check(w.end() == null, "inner end: still waiting")
	check(w.end() == "C_POINT", "last end: the stored normal cursor")
	check(w.end() == null and w.count == 0, "unbalanced end is ignored")

func _init() -> void:
	_test_wait_stack()
	var h := GK3CursorHover.new()
	check(h.update("", "") == "C_POINT", "nothing under the mouse: c_point")
	check(h.update("hanger_model", "HANGER") == "C_ZOOM", "first object: c_zoom")
	check(h.update("hanger_model", "hanger") == "", "same noun (any case): keep the cursor")
	check(h.update("tape_model", "MASKING_TAPE") == "C_ZOOM_2", "straight onto another noun: c_zoom_2")
	check(h.update("hanger_model", "HANGER") == "C_ZOOM", "and back: c_zoom")
	check(h.update("wall", "") == "C_POINT", "an object without a noun: c_point")
	check(h.update("tape_model", "MASKING_TAPE") == "C_ZOOM", "after c_point the toggle restarts at c_zoom")
	check(h.update("door", "R25_DOOR", "", "C_EXIT") == "C_EXIT", "custom verb cursor")
	check(h.update("door", "R25_DOOR") == "C_ZOOM", "verb cursor clears the hover state")
	check(h.update("te5sq1", "", "C_ZOOM") == "C_ZOOM" and h.last_noun == "", "custom scene hover clears the state")
	check(GK3CursorHover.hover_verb("INSPECT", "PAINTING", "painting") == "INSPECT_UNDO", "inspected object: INSPECT_UNDO")
	check(GK3CursorHover.hover_verb("INSPECT", "PAINTING", "") == "INSPECT" and GK3CursorHover.hover_verb("EXIT", "PAINTING", "PAINTING") == "EXIT", "other verbs unchanged")

	var bridge := GK3BridgeScene.new()
	check(bridge.hover_cursor("TE5SQ12") == "C_ZOOM", "TE5: square -> c_zoom")
	bridge.busy = true
	check(bridge.hover_cursor("TE5SQ12") == "", "TE5: busy -> normal hover")
	check(bridge.hover_cursor("te5_hittest_floor") == "", "TE5: floor -> normal hover")

	var circle := GK3CircleScene.new()
	circle.state = 0
	check(circle.hover_cursor("te3_r05") == "C_ZOOM" and circle.hover_cursor("te3_r5") == "", "TE3 floor: te3_rNN only")
	circle.state = 1
	circle.block = 4
	circle.ahead_block = 5
	check(circle.hover_cursor("te3_pendulum") == "C_GRAB", "TE3 ring: blade due at the next block -> c_grab")
	circle.ahead_block = 9
	check(circle.hover_cursor("te3_pendulum") == "", "TE3 ring: blade elsewhere")
	check(circle.hover_cursor("te3_r06") == "C_ZOOM" and circle.hover_cursor("te3_r04") == "C_ZOOM", "TE3 ring: neighbour blocks (n - 1 = block +- 1)")
	check(circle.hover_cursor("te3_r05") == "", "TE3 ring: own block")
	circle.block = 23
	check(circle.hover_cursor("te3_r01") == "C_ZOOM", "TE3 ring: wraps at 24")
	circle.state = 3
	check(circle.hover_cursor("te3_r01") == "", "TE3 altar: nothing")
	print("cursor_hover tests: %d checks, %d failures" % [checks, failures])
	quit(failures)
