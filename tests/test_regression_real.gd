extends SceneTree

# Regression scenarios against the real GOG install (GK3RegressionHarness): each
# tests/regression/*.txt loads scenes, runs noun/verb actions through the real
# action manager and Sheep VM, and checks score/flags/inventory/location.
# Run with: godot --headless --path <project> --script res://tests/test_regression_real.gd
# Optional: -- <scenario name> to run one scenario, -- -v to print the action log.

const DATA_DIR := "D:/pelit/gog/Games/Gabriel Knight 3/Data"
const LZO_HELPER := "D:/godot/projects/gabriel-knight-3/native/bin/gk3_lzo_extract.exe"
const SCENARIO_DIR := "res://tests/regression"

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var verbose := args.has("-v")
	var only := ""
	for a in args:
		if a != "-v":
			only = a.to_lower().trim_suffix(".txt")
	var loader = load("res://scripts/asset_loader.gd").new()
	root.add_child(loader)
	loader.set_lzo_helper_path(LZO_HELPER)
	var game_data: Dictionary = loader.load_game_data(DATA_DIR)
	if game_data.is_empty():
		print("regression tests: 0 checks, 1 failures (no game data)")
		quit(1)
		return
	var harness := GK3RegressionHarness.new()
	root.add_child(harness)
	harness.setup(loader, game_data, DATA_DIR)
	var checks := 0
	var failures := 0
	var files := Array(DirAccess.get_files_at(SCENARIO_DIR)).filter(func(f: String) -> bool: return f.ends_with(".txt"))
	files.sort()
	for file: String in files:
		if only != "" and file.to_lower().trim_suffix(".txt") != only:
			continue
		var result := harness.run_scenario(FileAccess.get_file_as_string(SCENARIO_DIR + "/" + file), file)
		checks += int(result.checks)
		var failed: PackedStringArray = result.failures
		failures += failed.size()
		print("%s: %d checks, %d failures" % [file, result.checks, failed.size()])
		for f in failed:
			print("FAIL: " + f)
		if verbose or not failed.is_empty():
			for line: String in result.log:
				print("    " + line)
	print("regression tests: %d checks, %d failures" % [checks, failures])
	quit(failures)
