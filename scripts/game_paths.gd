extends RefCounted
class_name GK3Paths

# Where the original game data and the optional helper tools are, for both the
# standalone build and development.
#
# Standalone: the executable sits in the Gabriel Knight 3 folder, next to GK3.exe
# and Data/. Data is found at <exe dir>/Data and FFmpeg (optional, for movies)
# at <exe dir>/ffmpeg.exe.
#
# Lookup order for the data folder (first one set wins):
#   1. <exe dir>/gk3-godot.cfg  [paths] DataDir=...   (hand-written override)
#   2. user://paths.cfg         [paths] DataDir=...   (picked in the game)
#   3. res://config/gabriel_knight_3_paths.cfg        (editor builds only)
#   4. <exe dir>/Data, if it holds core.brn
# FFmpeg: FFmpeg= in (1), <exe dir>/ffmpeg.exe, FFmpeg= in (3), then the
# folders on the PATH environment variable.
# The Bink bridge (gk3_bink_to_ogv.exe) is a development tool: BinkBridge= in
# (1) or (3) only.

const LOCAL_CONFIG := "gk3-godot.cfg"
const USER_CONFIG := "user://paths.cfg"
const DEV_CONFIG := "res://config/gabriel_knight_3_paths.cfg"
const DATA_MARKER := "core.brn"

static func exe_dir() -> String:
	return OS.get_executable_path().get_base_dir().replace("\\", "/")

# Editor builds (the console/editor binary running the project) read the
# developer config; exported builds don't.
static func is_dev_build() -> bool:
	return OS.has_feature("editor")

# { data_dir, install_dir, ffmpeg, bink_bridge, source } for this run.
static func resolve() -> Dictionary:
	var dir := exe_dir()
	var dev := read_config(DEV_CONFIG) if is_dev_build() else {}
	return resolve_from(dir, read_config(dir.path_join(LOCAL_CONFIG)), read_config(USER_CONFIG), dev,
		func(path: String) -> bool: return FileAccess.file_exists(path), path_dirs())

# The folders listed in the PATH environment variable (Windows: ';'-separated).
static func path_dirs() -> PackedStringArray:
	var result := PackedStringArray()
	var separator := ";" if OS.get_name() == "Windows" else ":"
	for entry in OS.get_environment("PATH").split(separator, false):
		var d := normalize_dir(entry)
		if d != "":
			result.append(d)
	return result

# Pure lookup (tests pass their own configs and file check). Each config is its
# [paths] section with lower-case keys.
static func resolve_from(dir: String, local: Dictionary, user: Dictionary, dev: Dictionary, file_exists: Callable, env_path: PackedStringArray = PackedStringArray()) -> Dictionary:
	var data_dir := ""
	var source := ""
	for pair: Array in [[local, "local"], [user, "user"], [dev, "dev"]]:
		var value := normalize_dir(_absolute(str((pair[0] as Dictionary).get("datadir", (pair[0] as Dictionary).get("data_dir", ""))), dir))
		if value != "":
			data_dir = value
			source = pair[1]
			break
	if data_dir == "" and dir != "":
		var candidate := dir.path_join("Data")
		if bool(file_exists.call(candidate.path_join(DATA_MARKER))):
			data_dir = candidate
			source = "auto"
	var ffmpeg := _absolute(str(local.get("ffmpeg", "")), dir)
	if ffmpeg == "" and dir != "" and bool(file_exists.call(dir.path_join("ffmpeg.exe"))):
		ffmpeg = dir.path_join("ffmpeg.exe")
	if ffmpeg == "":
		ffmpeg = _absolute(str(dev.get("ffmpeg", "")), dir)
	if ffmpeg == "":
		for d in env_path:
			if bool(file_exists.call(d.path_join("ffmpeg.exe"))):
				ffmpeg = d.path_join("ffmpeg.exe")
				break
	var bridge := _absolute(str(local.get("binkbridge", dev.get("binkbridge", ""))), dir)
	return {
		"data_dir": data_dir,
		"install_dir": data_dir.get_base_dir() if data_dir != "" else dir,
		"ffmpeg": ffmpeg,
		"bink_bridge": bridge,
		"source": source,
	}

# True if `dir` looks like GK3's Data folder.
static func is_data_dir(dir: String) -> bool:
	return dir != "" and FileAccess.file_exists(normalize_dir(dir).path_join(DATA_MARKER))

# Accepts the install folder or its Data folder; returns the Data folder or "".
static func data_dir_for_pick(dir: String) -> String:
	var d := normalize_dir(dir)
	if is_data_dir(d):
		return d
	if is_data_dir(d.path_join("Data")):
		return d.path_join("Data")
	return ""

# Remembers a data folder chosen in the game (user://paths.cfg).
static func save_user_data_dir(data_dir: String) -> void:
	var config := ConfigFile.new()
	config.load(USER_CONFIG)
	config.set_value("paths", "DataDir", normalize_dir(data_dir))
	config.save(USER_CONFIG)

static func read_config(path: String) -> Dictionary:
	var result := {}
	if path == "" or not FileAccess.file_exists(path):
		return result
	var config := ConfigFile.new()
	if config.load(path) != OK or not config.has_section("paths"):
		return result
	for key in config.get_section_keys("paths"):
		result[key.to_lower()] = str(config.get_value("paths", key, "")).strip_edges()
	return result

static func normalize_dir(path: String) -> String:
	return path.strip_edges().trim_prefix("\"").trim_suffix("\"").replace("\\", "/").trim_suffix("/")

# res:// paths are globalized; relative paths are taken from the exe folder.
static func _absolute(path: String, dir: String) -> String:
	var p := normalize_dir(path)
	if p == "":
		return ""
	if p.begins_with("res://") or p.begins_with("user://"):
		return ProjectSettings.globalize_path(p)
	if p.is_absolute_path() or p.contains(":/"):
		return p
	return dir.path_join(p) if dir != "" else p
