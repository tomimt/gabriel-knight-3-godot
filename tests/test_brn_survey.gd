extends SceneTree

# Survey: what asset name patterns exist in the GK3 BRN index?
# Run with: godot --headless --path <project> --script res://tests/test_brn_survey.gd

const DATA_DIR := "D:/pelit/gog/Games/Gabriel Knight 3/Data"

func _init() -> void:
	var loader = load("res://scripts/asset_loader.gd").new()
	root.add_child(loader)

	var game_data: Dictionary = loader.load_game_data(DATA_DIR)
	if game_data.is_empty():
		print("FAIL: load_game_data returned empty")
		quit(1)
		return

	var extensions := {}
	var sheep_like := []
	for brn_name in game_data.get("brn", {}):
		for asset_name in game_data["brn"][brn_name].get("asset_index", {}):
			var name := String(asset_name)
			var dot := name.rfind(".")
			var ext := name.substr(dot).to_lower() if dot >= 0 else "(none)"
			extensions[ext] = extensions.get(ext, 0) + 1
			if ext == "(none)" or ext == ".shp":
				sheep_like.append(name)

	var exts := extensions.keys()
	exts.sort()
	print("Extensions in BRN index:")
	for e in exts:
		print("  %s: %d" % [e, extensions[e]])

	print("\nExtensionless/.shp candidates (first 30):")
	for n in sheep_like.slice(0, 30):
		print("  %s" % n)
	print("total extensionless/.shp: %d" % sheep_like.size())
	quit(0)
