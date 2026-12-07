extends SceneTree

# CanvasLayer order in scripts/interpreter.gd: captions draw over the inventory,
# the inventory close-up, the fingerprint kit and the action bar, and under the
# timeblock screen (gengine CaptionsOverlay canvas 16 vs InventoryScreen 5,
# InventoryInspectScreen 6, FingerprintScreen 7, ActionBar 11, TimeblockScreen 20).
# Run with: godot --headless --path <project> --script res://tests/test_ui_layers.gd

var checks := 0
var failures := 0

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	var c: Dictionary = (load("res://scripts/interpreter.gd") as Script).get_script_constant_map()
	var caption := int(c.get("CAPTION_LAYER", -1))
	for name in ["INVENTORY_LAYER", "INVENTORY_INSPECT_LAYER", "FINGERPRINT_LAYER", "ACTION_BAR_LAYER"]:
		check(c.has(name) and caption > int(c[name]), "captions above %s" % name)
	check(caption < int(c.get("TIMEBLOCK_LAYER", -1)), "captions below the timeblock screen")
	check(int(c.get("INVENTORY_INSPECT_LAYER", 0)) > int(c.get("INVENTORY_LAYER", 0)), "close-up above the inventory")
	print("ui_layers tests: %d checks, %d failures" % [checks, failures])
	quit(failures)
