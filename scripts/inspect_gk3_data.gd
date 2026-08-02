extends SceneTree

func _initialize() -> void:
    var asset_loader_script = load("res://scripts/asset_loader.gd")
    var asset_loader = asset_loader_script.new()
    var data_dir = "D:/pelit/gog/Games/Gabriel Knight 3/Data"
    var result = await asset_loader.load_game_data_incremental(data_dir)
    print("LOADED ok=", result.get("ok"), "archives=", result.get("brn", {}).size())
    var wanted = ["CD1.SIF", "CD1102P.SIF", "CD1_A.SCN"]
    for name in wanted:
        var entry = asset_loader.find_asset(result, name)
        print("ENTRY ", name, "=>", entry.get("name", "<missing>"), "archive=", entry.get("archive_name", ""))
        if not entry.is_empty():
            var data = asset_loader.read_asset(result, name)
            print("SIZE", data.size())
            var text = data.get_string_from_utf8()
            print(text.substr(0, 800))
            print("---")
    var sif = asset_loader.decode_gk3_sif(asset_loader.read_asset(result, "CD1.SIF"))
    print("SIF actors=", sif.get("actors", []).size(), "models=", sif.get("models", []).size(), "positions=", sif.get("positions", {}).size(), "cameras=", sif.get("cameras", []).size())
    for cam in sif.get("cameras", []):
        print("CAM", cam)
    quit()
