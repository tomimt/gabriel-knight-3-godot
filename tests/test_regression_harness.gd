extends SceneTree

# Checks for GK3RegressionHarness scenario parsing and expectations, with
# synthetic game state (no game data; the real run is test_regression_real.gd).
# Run with: godot --headless --path <project> --script res://tests/test_regression_harness.gd

var checks := 0
var failures := 0

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	var h := GK3RegressionHarness.new()
	root.add_child(h)
	h.progress = load("res://scripts/game_progress.gd").new()
	h.inventory = load("res://scripts/inventory_manager.gd").new()
	h.add_child(h.progress)
	h.add_child(h.inventory)
	h.progress.set_score_table({ "e_test": 3 })
	h.progress.change_score("e_test")
	h.progress.set_flag("SomeFlag")
	h.progress.set_game_variable("Count", 2)
	h.progress.set_location("R25")
	h.progress.set_timeblock("110A")
	h.inventory.add_item_for("gabriel", "hanger")
	var r := h.run_scenario("""
# comment line
expect score 3
expect scored E_TEST
expect flag somEflag true
expect flag Unknown false      # unknown flags are false
expect var count 2
expect location r25
expect timeblock 110a
expect item GABRIEL HANGER true
expect item GRACE HANGER false
expect score 4
expect flag SomeFlag maybe
expect nonsense 1
dance now
""", "synthetic")
	check(int(r.checks) == 12, "expect lines counted: %d" % r.checks)
	var failed: PackedStringArray = r.failures
	check(failed.size() == 4, "four failures: %s" % failed)
	check(failed.size() > 0 and failed[0].begins_with("synthetic:12 (expect score 4): got 3, expected 4"), "score mismatch reported with line: %s" % (failed[0] if failed.size() > 0 else ""))
	check(failed.size() > 1 and failed[1].ends_with("bad expected value"), "bad boolean")
	check(failed.size() > 2 and failed[2].ends_with("unknown expectation 'nonsense'"), "unknown expectation")
	check(failed.size() > 3 and failed[3].ends_with("unknown command"), "unknown command")
	check(GK3RegressionHarness._compare(1, 1) == "" and GK3RegressionHarness._compare(true, null) != "", "_compare")
	print("regression_harness tests: %d checks, %d failures" % [checks, failures])
	quit(failures)
