extends SceneTree

# GK3Paths.resolve_from: data folder / FFmpeg / Bink bridge lookup for the
# standalone build and development. Synthetic configs and file checks.

var _checks := 0
var _failures := 0

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: ", label)

func _files(existing: Array) -> Callable:
	return func(path: String) -> bool: return existing.has(path)

func _init() -> void:
	var exe := "E:/Games/GK3"
	var none := _files([])
	var install := _files([exe + "/Data/core.brn", exe + "/ffmpeg.exe"])

	# Standalone: exe in the install folder, nothing configured.
	var auto: Dictionary = GK3Paths.resolve_from(exe, {}, {}, {}, install)
	_check(str(auto.data_dir) == exe + "/Data", "Data next to the exe")
	_check(str(auto.source) == "auto", "auto source")
	_check(str(auto.install_dir) == exe, "install dir is Data's parent")
	_check(str(auto.ffmpeg) == exe + "/ffmpeg.exe", "ffmpeg.exe next to the exe")
	_check(str(auto.bink_bridge) == "", "no bridge standalone")

	# Nothing found.
	var empty: Dictionary = GK3Paths.resolve_from(exe, {}, {}, {}, none)
	_check(str(empty.data_dir) == "" and str(empty.source) == "", "no data found")
	_check(str(empty.ffmpeg) == "", "no ffmpeg found")
	_check(str(empty.install_dir) == exe, "install dir falls back to exe dir")

	# Precedence: local cfg > user cfg > dev cfg > auto.
	var local := { "datadir": "\"D:\\GOG\\GK3\\Data\\\"" }
	var user := { "datadir": "F:/user/Data" }
	var dev := { "datadir": "G:/dev/Data", "ffmpeg": "G:/tools/ffmpeg.exe", "binkbridge": "G:/bin/bridge.exe" }
	var r: Dictionary = GK3Paths.resolve_from(exe, local, user, dev, install)
	_check(str(r.data_dir) == "D:/GOG/GK3/Data", "local cfg wins, quotes/backslashes normalized")
	_check(str(r.source) == "local", "local source")
	r = GK3Paths.resolve_from(exe, {}, user, dev, install)
	_check(str(r.data_dir) == "F:/user/Data" and str(r.source) == "user", "user cfg next")
	r = GK3Paths.resolve_from(exe, {}, {}, dev, install)
	_check(str(r.data_dir) == "G:/dev/Data" and str(r.source) == "dev", "dev cfg before auto")
	_check(str(r.bink_bridge) == "G:/bin/bridge.exe", "dev bridge")

	# FFmpeg: local cfg > exe dir > dev cfg.
	_check(str(r.ffmpeg) == exe + "/ffmpeg.exe", "exe-dir ffmpeg beats dev cfg")
	r = GK3Paths.resolve_from(exe, {}, {}, dev, none)
	_check(str(r.ffmpeg) == "G:/tools/ffmpeg.exe", "dev ffmpeg as last resort")
	r = GK3Paths.resolve_from(exe, { "ffmpeg": "tools/ffmpeg.exe" }, {}, dev, install)
	_check(str(r.ffmpeg) == exe + "/tools/ffmpeg.exe", "relative local ffmpeg taken from exe dir")

	# PATH: after the exe folder and the configs; first folder holding ffmpeg.exe.
	var env := PackedStringArray(["C:/Windows", "C:/tools/ffmpeg/bin", "D:/other"])
	var on_path := _files([exe + "/Data/core.brn", "C:/tools/ffmpeg/bin/ffmpeg.exe", "D:/other/ffmpeg.exe"])
	r = GK3Paths.resolve_from(exe, {}, {}, {}, on_path, env)
	_check(str(r.ffmpeg) == "C:/tools/ffmpeg/bin/ffmpeg.exe", "ffmpeg found on PATH")
	r = GK3Paths.resolve_from(exe, {}, {}, {}, install, env)
	_check(str(r.ffmpeg) == exe + "/ffmpeg.exe", "exe-dir ffmpeg beats PATH")
	r = GK3Paths.resolve_from(exe, {}, {}, dev, on_path, env)
	_check(str(r.ffmpeg) == "G:/tools/ffmpeg.exe", "configured ffmpeg beats PATH")
	r = GK3Paths.resolve_from(exe, {}, {}, {}, none, env)
	_check(str(r.ffmpeg) == "", "nothing on PATH")

	# Relative DataDir and the legacy data_dir key.
	r = GK3Paths.resolve_from(exe, { "datadir": "../GK3/Data" }, {}, {}, none)
	_check(str(r.data_dir) == exe + "/../GK3/Data", "relative DataDir from exe dir")
	r = GK3Paths.resolve_from(exe, { "data_dir": "H:/Data" }, {}, {}, none)
	_check(str(r.data_dir) == "H:/Data", "data_dir key accepted")
	# An empty value falls through to the next source.
	r = GK3Paths.resolve_from(exe, { "datadir": "  " }, {}, {}, install)
	_check(str(r.source) == "auto", "blank DataDir ignored")

	_check(GK3Paths.normalize_dir(" C:\\A\\B\\ ") == "C:/A/B", "normalize_dir")

	print("game paths tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)
