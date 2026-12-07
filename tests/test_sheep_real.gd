extends SceneTree

# Integration check: parse real GK3 .shp scripts from the BRN archives through
# asset_loader + sheep_script, and print a summary.
# Run with: godot --headless --path <project> --script res://tests/test_sheep_real.gd

const DATA_DIR := "D:/pelit/gog/Games/Gabriel Knight 3/Data"
const LZO_HELPER := "D:/godot/projects/gabriel-knight-3/native/bin/gk3_lzo_extract.exe"

func _init() -> void:
	var loader = load("res://scripts/asset_loader.gd").new()
	root.add_child(loader)
	loader.set_lzo_helper_path(LZO_HELPER)

	var game_data: Dictionary = loader.load_game_data(DATA_DIR)
	if game_data.is_empty():
		print("FAIL: load_game_data returned empty")
		quit(1)
		return

	# Find .shp assets across all BRN asset indexes (index keys are lowercase names).
	var shp_entries := []
	for brn_name in game_data.get("brn", {}):
		var archive: Dictionary = game_data["brn"][brn_name]
		for asset_name in archive.get("asset_index", {}):
			if String(asset_name).to_lower().ends_with(".shp"):
				var entry: Dictionary = archive["asset_index"][asset_name]
				entry = entry.duplicate()
				entry["archive_path"] = archive.get("path", "")
				shp_entries.append(entry)
	shp_entries.sort_custom(func(a, b): return String(a.get("name", "")) < String(b.get("name", "")))
	print("BRN index: %d .shp assets" % shp_entries.size())

	if shp_entries.is_empty():
		print("FAIL: no .shp assets found in BRN index")
		quit(1)
		return

	# Parse the first few and summarize.
	var parsed := 0
	var failed := 0
	for entry in shp_entries.slice(0, 8):
		var shp_name: String = entry.get("name", "?")
		print("  %s: compression=%d size=%d" % [shp_name, int(entry.get("compression", -1)), int(entry.get("data_size", 0))])
		var bytes: PackedByteArray
		if int(entry.get("compression", 0)) == 2:
			# Type-2 LZO: read via the bridge (decompresses to the raw .shp bytes)
			bytes = loader.read_asset(game_data, shp_name)
		else:
			bytes = loader.parse_brn_entry_data(entry.get("archive_path", ""), entry, entry.get("data_size", 0))
		if bytes.is_empty():
			print("  %s: read failed" % shp_name)
			failed += 1
			continue
		var script := SheepScript.new()
		if script.parse(bytes, shp_name):
			print("  %s: ok — %d sysimports, %d strings, %d vars, %d funcs, %d bytecode bytes" % [
				shp_name, script.sys_imports.size(), script.string_consts.size(),
				script.variables.size(), script.functions.size(), script.bytecode.size()])
			parsed += 1
		else:
			print("  %s: parse failed" % shp_name)
			failed += 1

	print("sheep_real: %d parsed, %d failed" % [parsed, failed])
	quit(0 if failed == 0 and parsed > 0 else 1)
