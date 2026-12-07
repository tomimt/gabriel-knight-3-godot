extends SceneTree
const DATA_DIR := "D:/pelit/gog/Games/Gabriel Knight 3/Data"
const LZO_HELPER := "D:/godot/projects/gabriel-knight-3/native/bin/gk3_lzo_extract.exe"
const OUT := "C:/Users/tomi/AppData/Local/Temp/claude/3b55ab5a210849e0/ea60441c-f187-47f5-a7e8-0cd50eada2f4/scratchpad/mech/"
func _init() -> void:
	var loader = load("res://scripts/asset_loader.gd").new()
	root.add_child(loader)
	loader.set_lzo_helper_path(LZO_HELPER)
	var gd: Dictionary = loader.load_game_data(DATA_DIR)
	var names := {}
	for brn in gd.get("brn", {}):
		for n in gd["brn"][brn].get("asset_index", {}):
			var u := String(n).to_upper()
			for p in ["CS2", "CHU", "TE1", "TE3", "TE5", "TE6"]:
				if u.begins_with(p) and (u.ends_with(".NVC") or u.ends_with(".SHP") or u.ends_with(".SIF") or u.ends_with(".SCN") or u.ends_with(".STK")):
					names[u] = true
	for n in names:
		var b: PackedByteArray = loader.read_asset(gd, n)
		var f := FileAccess.open(OUT + n, FileAccess.WRITE)
		f.store_buffer(b)
		f.close()
	print("dumped ", names.size())
	quit()
