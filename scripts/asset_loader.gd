extends Node

# Simple GK3 data loader + basic BRN index and file list support.
var lzo_helper_path = ""
var ffmpeg_path = ""
const FFMPEG_FALLBACK_PATHS = [   # editor builds only
	"C:/ffmpeg/bin/ffmpeg.exe",
	"C:/Program Files/ffmpeg/bin/ffmpeg.exe",
	"C:/Program Files (x86)/ffmpeg/bin/ffmpeg.exe",
]
const CACHE_ROOT_DIR = "user://gk3_cache"
const SCENE_MESH_CACHE_SCRIPT = "res://scripts/gk3_scene_mesh_cache.gd"

func _ready():
	print("AssetLoader ready")

# Unused since LZO is decoded in GDScript (GK3Lzo); kept so callers still work.
func set_lzo_helper_path(path: String) -> void:
	lzo_helper_path = path

func set_ffmpeg_path(path: String) -> void:
	ffmpeg_path = path

func _byte_array_to_safe_ascii(data: PackedByteArray) -> String:
	var s = ""
	for b in data:
		if b >= 0x20 and b < 0x7f:
			var pb = PackedByteArray([b])
			s += pb.get_string_from_ascii()
		elif b == 0x09 or b == 0x0a or b == 0x0d:
			var pb = PackedByteArray([b])
			s += pb.get_string_from_ascii()
		else:
			s += "?"
	return s

func _is_printable_ascii(value: String) -> bool:
	if value == "":
		return false
	# Only treat ASCII filename-safe chars as printable for our BRN names
	var result = value.match("^[-A-Za-z0-9_.]+$")
	return result != null

func _normalize_entry_name(raw_name: String) -> String:
	# Replace non-filename-safe chars with '?', preserve readable names
	var result = ""
	for i in range(raw_name.length()):
		var c = raw_name.substr(i, 1)
		if c.match("^[A-Za-z0-9_.-]$") != null:
			result += c
		else:
			result += "?"
	return result

func _guess_brn_entry_type(entry_name: String) -> String:
	var lower = entry_name.to_lower()
	if lower.ends_with(".bmp"):
		return "bmp"
	if lower.ends_with(".act"):
		return "act"
	if lower.ends_with(".anm"):
		return "anm"
	if lower.ends_with(".gas"):
		return "gas"
	if lower.ends_with(".vf") or lower.ends_with(".vox"):
		return "vox"
	if lower.ends_with(".mul"):
		return "mul"
	if lower.ends_with(".qs1"):
		return "qs1"
	return "unknown"

func _safe_file_name(asset_name: String) -> String:
	var safe = ""
	for i in range(asset_name.length()):
		var c = asset_name.substr(i, 1)
		if c.match("^[A-Za-z0-9_.-]$") != null:
			safe += c
		else:
			safe += "_"
	return safe

func parse_brn_entry_data(brn_path: String, entry: Dictionary, max_bytes: int = 1048576) -> PackedByteArray:
	var data = PackedByteArray()
	var f = FileAccess.open(brn_path, FileAccess.READ)
	if not f:
		push_error("Cannot open BRN file to read entry data: %s" % brn_path)
		return data

	if not entry.has("data_offset") or not entry.has("data_size"):
		f.close()
		return data

	var off = entry.data_offset
	var sz = entry.data_size
	var file_size = f.get_length()
	if off < 0 or sz <= 0 or off + sz > file_size:
		f.close()
		return data

	var read_size = min(sz, max_bytes)
	f.seek(off)
	data = f.get_buffer(read_size)
	f.close()
	return data

func dump_brn_entry(brn_path: String, entry: Dictionary, output_path: String) -> bool:
	if not entry.has("data_offset") or not entry.has("data_size"):
		push_error("Invalid BRN entry metadata for dump")
		return false

	var f = FileAccess.open(brn_path, FileAccess.READ)
	if not f:
		push_error("Cannot open BRN file to dump entry: %s" % brn_path)
		return false

	var off = entry.data_offset
	var sz = entry.data_size
	var file_size = f.get_length()
	if off < 0 or sz <= 0 or off + sz > file_size:
		f.close()
		push_error("BRN entry bounds invalid; not dumping: %s" % entry.get("name", ""))
		return false

	f.seek(off)
	var raw = f.get_buffer(sz)
	f.close()

	var out_f = FileAccess.open(output_path, FileAccess.WRITE)
	if not out_f:
		push_error("Cannot create output file %s" % output_path)
		return false
	out_f.store_buffer(raw)
	out_f.close()
	return true

func extract_brn_assets(brn_info: Dictionary, output_dir: String, max_extract: int = 128) -> int:
	if not brn_info.has("path") or not brn_info.has("entries"):
		push_error("Invalid BRN info for extraction")
		return 0

	var brn_path = brn_info.path
	var count = 0
	var output_dir_access = DirAccess.open(output_dir)
	if not output_dir_access:
		var err = DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output_dir))
		if err != OK:
			push_error("Cannot create output directory: %s" % output_dir)
			return 0
		output_dir_access = DirAccess.open(output_dir)
		if not output_dir_access:
			push_error("Cannot open output directory after create: %s" % output_dir)
			return 0

	for entry in brn_info.entries:
		if count >= max_extract:
			break

		var entry_name = entry.get("name", "unnamed")
		var asset_type = _guess_brn_entry_type(entry_name)
		if asset_type == "unknown":
			# only extract known types by default
			continue

		var safe_name = _safe_file_name(entry_name)
		var out_path = output_dir.path_join(safe_name)
		if dump_brn_entry(brn_path, entry, out_path):
			count += 1
			print("Extracted %s -> %s" % [entry_name, out_path])

	return count

func load_game_data(data_dir: String) -> Dictionary:
	var result = {
		"ok": false,
		"data_dir": data_dir,
		"files": [],
		"brn": {},
	}

	var d = DirAccess.open(data_dir)
	if not d:
		push_error("Game data path not found or cannot open: %s" % data_dir)
		return result

	d.list_dir_begin()
	var fname = d.get_next()
	while fname != "":
		if fname.begins_with("."):
			fname = d.get_next()
			continue
		result["files"].append(fname)
		if fname.to_lower().ends_with(".brn"):
			var brn_path = data_dir
			if !brn_path.ends_with("/") and !brn_path.ends_with("\\"):
				brn_path += "/"
			brn_path += fname
			result["brn"][fname] = parse_brn_index(brn_path)
		fname = d.get_next()
	d.list_dir_end()

	result["ok"] = true
	print("Loaded game folder: %s" % data_dir)
	print("Total files: %d" % result["files"].size())
	print("BRN archives: %d" % result["brn"].size())
	return result

func load_game_data_incremental(data_dir: String) -> Dictionary:
	var result = {
		"ok": false,
		"data_dir": data_dir,
		"files": [],
		"brn": {},
	}

	var d = DirAccess.open(data_dir)
	if not d:
		push_error("Game data path not found or cannot open: %s" % data_dir)
		return result

	d.list_dir_begin()
	var fname = d.get_next()
	while fname != "":
		if not fname.begins_with("."):
			result["files"].append(fname)
			if fname.to_lower().ends_with(".brn"):
				var brn_path = data_dir.path_join(fname)
				result["brn"][fname] = parse_brn_index(brn_path)
				print("Indexed archive %s (%d entries)" % [fname, result["brn"][fname].get("entries", []).size()])
				await Engine.get_main_loop().process_frame
		fname = d.get_next()
	d.list_dir_end()

	result["ok"] = true
	print("Loaded game folder incrementally: %s" % data_dir)
	print("Total files: %d" % result["files"].size())
	print("BRN archives: %d" % result["brn"].size())
	return result

func _archive_priority() -> Array:
	return ["override.brn", "ambient.brn", "common.brn", "core.brn", "day1.brn", "day2.brn", "day3.brn", "day23.brn", "day123.brn"]

# gengine GEngine.cpp asset name resolver: a name "has an extension" only if it
# ends in a dot and three characters. MOD texture names may contain other dots
# (B31_BUTTCREAM's "PREP.HTOP", "PREP.HTUBE"), and those still get ".BMP".
static func has_asset_extension(asset_name: String) -> bool:
	var last := asset_name.length() - 1
	return last > 3 and asset_name[last - 3] == "."

# The asset a sound name refers to. Audio is typed by .WAV (gengine GEngine.cpp
# assetNameResolver.AddTypeExtension<Audio>(".WAV")), so a bare name means
# <name>.WAV. It must not go through find_asset's extension guessing: "TE4Fire"
# would find TE4FIRE.GAS before TE4Fire.WAV.
static func sound_asset_name(sound_name: String) -> String:
	return sound_name if has_asset_extension(sound_name) else sound_name + ".WAV"

func find_asset(game_data: Dictionary, asset_name: String) -> Dictionary:
	var wanted = asset_name.to_lower()
	var archives = game_data.get("brn", {})
	for archive_name in _archive_priority():
		if not archives.has(archive_name):
			continue
		var archive = archives[archive_name]
		var asset_index = archive.get("asset_index", {})
		if asset_index.has(wanted):
			var indexed_entry = asset_index[wanted]
			var result = indexed_entry.duplicate()
			result["archive_name"] = archive_name
			result["archive_path"] = archive.get("path", "")
			return result
	if not has_asset_extension(wanted):
		for extension in [".bmp", ".act", ".anm", ".gas", ".mul", ".bsp", ".shp"]:
			var with_extension = find_asset(game_data, asset_name + extension)
			if not with_extension.is_empty():
				return with_extension
	return {}

func find_first_asset_with_extension(game_data: Dictionary, extension: String) -> Dictionary:
	var wanted_extension = extension.to_lower()
	var archives = game_data.get("brn", {})
	var compressed_fallback = {}
	for archive_name in _archive_priority():
		if not archives.has(archive_name):
			continue
		for entry in archives[archive_name].get("entries", []):
			if entry.get("referenced_barn", "") == "":
				var entry_name = entry.get("name", "")
				if entry_name.to_lower().ends_with(wanted_extension) and entry.get("valid_bounds", false):
					var result = entry.duplicate()
					result["archive_name"] = archive_name
					result["archive_path"] = archives[archive_name].get("path", "")
					if result.get("compression", 0) == 0:
						return result
					if compressed_fallback.is_empty():
						compressed_fallback = result
	return compressed_fallback

func find_asset_with_prefix_and_extension(game_data: Dictionary, prefix: String, extension: String) -> Dictionary:
	var wanted_prefix = prefix.to_lower()
	var wanted_extension = extension.to_lower()
	var archives = game_data.get("brn", {})
	for archive_name in _archive_priority():
		if not archives.has(archive_name):
			continue
		for entry in archives[archive_name].get("entries", []):
			var entry_name = entry.get("name", "")
			if entry_name.to_lower().begins_with(wanted_prefix) and entry_name.to_lower().ends_with(wanted_extension) and entry.get("valid_bounds", false):
				var result = entry.duplicate()
				result["archive_name"] = archive_name
				result["archive_path"] = archives[archive_name].get("path", "")
				return result
	return {}

func list_asset_names(game_data: Dictionary, prefix: String, extensions: Array, limit: int = 24) -> Array:
	var names = []
	var wanted_prefix = prefix.to_lower()
	var archives = game_data.get("brn", {})
	for archive_name in _archive_priority():
		if not archives.has(archive_name):
			continue
		for entry in archives[archive_name].get("entries", []):
			if entry.get("referenced_barn", "") != "":
				continue
			if not entry.get("valid_bounds", false):
				continue
			var entry_name = entry.get("name", "")
			var matches_extension = false
			for extension in extensions:
				if entry_name.to_lower().ends_with(str(extension).to_lower()):
					matches_extension = true
			if entry_name.to_lower().begins_with(wanted_prefix) and matches_extension:
				names.append(entry_name)
				if names.size() >= limit:
					return names
	return names

# `asset_name`: the SCN's own name. Without a BSP= line the BSP is named after
# it (gengine SceneAsset: "default to the asset name with no extension"), e.g.
# DIN_106P(C)_207A-202P_205P(B).SCN -> its own BSP, with that variant's chairs.
func decode_gk3_scene_asset(data: PackedByteArray, asset_name := "") -> Dictionary:
	var result = {"ok": false, "bsp": "", "skybox": {}, "skybox_azimuth": 0.0}
	if data.is_empty():
		return result
	var section = ""
	for raw_line in _byte_array_to_safe_ascii(data).split("\n"):
		var line = raw_line.strip_edges()
		if line == "" or line.begins_with(";") or line.begins_with("#"):
			continue
		if line.begins_with("[") and line.length() > 2:
			section = _ini_section_header(line).strip_edges().to_lower()
			continue
		var separator = line.find("=")
		if separator < 0:
			continue
		var key = line.substr(0, separator).strip_edges().to_lower()
		var value = line.substr(separator + 1).strip_edges().trim_prefix("\"").trim_suffix("\"")
		if section == "" and key == "bsp":
			result["bsp"] = value
		elif section == "skybox" and key == "azimuth":
			result["skybox_azimuth"] = float(value)   # degrees (gengine SceneAsset)
		elif section == "skybox":
			result["skybox"][key] = value
	if str(result["bsp"]) == "" and asset_name != "":
		result["bsp"] = asset_name.get_file().get_basename()
	result["ok"] = true
	return result

# Evaluates SIF section conditions ("{IsCurrentTime(\"110a\")}") -> bool. Set by
# the scene logic once the Sheep runtime is up; without it every section counts
# as active.
var sif_condition_evaluator := Callable()

# Sections may be conditional: [MODELS={IsCurrentTime("202p")}]. Lines in a section
# whose condition is false are skipped, so later met [GENERAL] blocks override
# earlier ones (e.g. scene=r25_m at 110A). [ACTIONS] lines list NVC files.
func decode_gk3_sif(data: PackedByteArray) -> Dictionary:
	var result = {"ok": false, "scene": "", "ambient": [], "actors": [], "models": [], "positions": {}, "cameras": [], "room_cameras": [], "inspect_cameras": [], "conversations": [], "default_room_camera": "", "actions": [], "triggers": []}
	if data.is_empty():
		return result

	var text = _byte_array_to_safe_ascii(data)
	var lines = text.split("\n")
	var section = ""
	var section_active = true

	for raw_line in lines:
		var line = _strip_sif_comment(raw_line).strip_edges()
		if line == "" or line.begins_with(";") or line.begins_with("#"):
			continue
		if line.begins_with("[") and line.length() > 2:
			# GK3 sometimes forgets the closing ']' (CD1.SIF; gengine IniReader accepts it).
			var header = _ini_section_header(line)
			var condition = ""
			var condition_at = header.find("={")
			if condition_at >= 0:
				condition = header.substr(condition_at + 1).strip_edges()
				header = header.substr(0, condition_at)
			section = _canonical_sif_section_name(header)
			if condition != "":
				condition = GK3DataFixups.fix_condition(section, condition)   # shipped-data bug fixes
			section_active = condition == "" or not sif_condition_evaluator.is_valid() or bool(sif_condition_evaluator.call(condition))
			continue
		if not section_active:
			continue
		if section == "actions":
			var nvc_name = line.split(",", false)[0].strip_edges()
			if nvc_name != "" and not result["actions"].has(nvc_name.to_upper()):
				result["actions"].append(nvc_name.to_upper())
			continue
		if section == "ambient":
			# One .STK per line, no "=" (gengine SceneInitFile [AMBIENT]).
			var ambient_name = line.split("=", false, 1)[0].strip_edges()
			if ambient_name != "" and not result["ambient"].has(ambient_name):
				result["ambient"].append(ambient_name)
			continue

		var separator = line.find("=")
		if separator < 0:
			continue

		if section == "actors":
			var record = _parse_gk3_sif_record(line)
			if record.is_empty():
				continue
			if record.has("model"):
				record["model"] = _strip_gk3_sif_quotes(record["model"])
			if record.has("noun"):
				record["noun"] = _strip_gk3_sif_quotes(record["noun"])
			if record.has("pos"):
				record["pos"] = _strip_gk3_sif_quotes(record["pos"])
			if record.has("hidden"):
				record["hidden"] = _parse_gk3_sif_bool(record["hidden"])
			if record.has("ego"):
				record["ego"] = _parse_gk3_sif_bool(record["ego"])
			result["actors"].append(record)
		elif section == "models":
			var record = _parse_gk3_sif_record(line)
			if record.is_empty():
				continue
			if record.has("model"):
				record["model"] = _strip_gk3_sif_quotes(record["model"])
			if record.has("noun"):
				record["noun"] = _strip_gk3_sif_quotes(record["noun"])
			if record.has("type"):
				record["type"] = _strip_gk3_sif_quotes(record["type"]).to_lower()
			if record.has("pos"):
				record["pos"] = _strip_gk3_sif_quotes(record["pos"])
			if record.has("hidden"):
				record["hidden"] = _parse_gk3_sif_bool(record["hidden"])
			result["models"].append(record)
		elif section == "positions":
			var record = _parse_gk3_sif_record(line)
			if record.is_empty():
				continue
			var position_label = record.get("label", record.get("name", ""))
			if position_label != "" and record.has("pos"):
				result["positions"][position_label] = {"pos": _parse_gk3_sif_vector3_text(record["pos"]), "heading": record.get("heading", ""), "camera": record.get("camera", record.get("cameraname", ""))}
		elif section == "cameras" or section == "cinematic_cameras" or section == "dialogue_cameras":
			# Named cameras for CutToCameraAngle / GlideToCameraAngle / ANM CAMERA;
			# dialogue cameras also carry dialogue=, initial=, final= (gengine
			# SceneInitFile, SetCameraPositionForConversation).
			var record = _parse_gk3_sif_record(line)
			if record.is_empty():
				continue
			var camera_name = record.get("label", record.get("name", ""))
			if camera_name != "" and record.has("pos"):
				result["cameras"].append({"name": camera_name, "pos": _parse_gk3_sif_vector3_text(record["pos"]), "angle": record.get("angle", ""), "fov": record.get("fov", ""),
					"dialogue": record.get("dialogue", ""), "initial": _sif_has_flag(line, "initial"), "final": _sif_has_flag(line, "final"),
					"kind": section})
		elif section == "room_cameras":
			var record = _parse_gk3_sif_record(line)
			if record.is_empty():
				continue
			var room_camera_name = record.get("label", record.get("name", ""))
			if room_camera_name != "" and record.has("pos"):
				var room_camera = {"name": room_camera_name, "pos": _parse_gk3_sif_vector3_text(record["pos"]), "angle": record.get("angle", ""), "fov": record.get("fov", ""), "default": _parse_gk3_sif_bool(record.get("default", "false"))}
				result["room_cameras"].append(room_camera)
				if room_camera["default"]:
					result["default_room_camera"] = room_camera_name
		elif section == "triggers":
			# noun=<noun>, rect={x1, z1, x2, z2}: the ego standing in the X/Z rect runs
			# <noun>:WALK (gengine SceneInitFile [TRIGGERS], Scene::Update).
			var trigger_record = _parse_gk3_sif_record(line)
			var nums = str(trigger_record.get("rect", "")).replace("{", "").replace("}", "").split(",")
			if trigger_record.has("noun") and nums.size() >= 4:
				var a = Vector2(nums[0].strip_edges().to_float(), nums[1].strip_edges().to_float())
				var b = Vector2(nums[2].strip_edges().to_float(), nums[3].strip_edges().to_float())
				result["triggers"].append({"noun": str(trigger_record.noun), "rect": Rect2(a.min(b), (b - a).abs())})
		elif section == "listeners":
			# dialogue=<conversation>, actor=<noun>, talk=<gas>, listen=<gas>
			# (gengine SceneInitFile [LISTENERS] -> SceneConversation).
			var conversation_record = _parse_gk3_sif_record(line)
			if conversation_record.has("dialogue") and conversation_record.has("actor"):
				result["conversations"].append(conversation_record)
		elif section == "inspect_cameras":
			var record = _parse_gk3_sif_record(line)
			if record.is_empty():
				continue
			# Labelled by noun= or model= (gengine SceneInitFile); kept apart from
			# the named cameras, like gengine's SceneData::GetInspectCamera.
			var camera_label = str(record.get("noun", record.get("model", record.get("label", record.get("name", "")))))
			if camera_label != "" and record.has("pos"):
				result["inspect_cameras"].append({"name": camera_label, "pos": _parse_gk3_sif_vector3_text(record["pos"]), "angle": record.get("angle", "")})
		else:
			var separator2 = line.find("=")
			if separator2 >= 0 and line.substr(0, separator2).strip_edges().to_lower() == "scene":
				result["scene"] = _strip_gk3_sif_quotes(line.substr(separator2 + 1).strip_edges())
			elif line.to_lower().begins_with("globallight"):
				# globalLight, pos={x, y, z}: the point light actors are shaded
				# toward (gengine SceneInitFile -> uLightPos).
				var light_record = _parse_gk3_sif_record(line)
				if light_record.has("pos"):
					result["global_light"] = _parse_gk3_sif_vector3_text(str(light_record.pos))
			elif separator2 >= 0 and line.substr(0, separator2).strip_edges().to_lower() == "camerabounds":
				# cameraBounds=<model>[, type=...]: geometry the player camera can't pass
				# (gengine SceneInitFile [GENERAL] "cameraBounds"; several allowed).
				var bounds_model = _strip_gk3_sif_quotes(line.substr(separator2 + 1).split(",")[0].strip_edges())
				if bounds_model != "":
					if not result.has("camera_bounds"):
						result["camera_bounds"] = []
					result["camera_bounds"].append(bounds_model)
			elif separator2 >= 0 and line.substr(0, separator2).strip_edges().to_lower() == "floor":
				# floor=<BSP object>: the only geometry floor heights come from
				# (gengine SceneInitFile [GENERAL] "floor" -> BSP::SetFloorObjectName).
				result["floor"] = _strip_gk3_sif_quotes(line.substr(separator2 + 1).split(",")[0].strip_edges())
			elif separator2 >= 0 and line.substr(0, separator2).strip_edges().to_lower() == "custom":
				# custom=<kind>: the scene's puzzle class (GK3.exe FUN_0050fad5: Bridge,
				# Chess, Circle, CoordinateDevice, Laser, Angels, Holy, Langolier).
				result["custom"] = _strip_gk3_sif_quotes(line.substr(separator2 + 1).strip_edges())
			elif separator2 >= 0 and line.substr(0, separator2).strip_edges().to_lower() == "boundary":
				# boundary=<texture>, size={w, h}, offset={x, z}: the walker boundary map
				# laid over the X/Z plane (gengine SceneInitFile [GENERAL] "boundary").
				var boundary_record = _parse_gk3_sif_record(line)
				var texture_name = line.substr(separator2 + 1).split(",")[0].strip_edges()
				result["boundary"] = {
					"texture": _strip_gk3_sif_quotes(texture_name),
					"size": _parse_gk3_sif_vector2_text(str(boundary_record.get("size", ""))),
					"offset": _parse_gk3_sif_vector2_text(str(boundary_record.get("offset", ""))),
				}

	result["ok"] = true
	return result

# "[NAME]" or "[NAME={cond}]" -> inner text. A missing ']' is accepted (gengine
# IniReader: "GK3 sometimes forgets to put a ']'"), and so is text after the first
# ']' (CHU.SIF's pamphlet section ends "}]]"; gengine cuts at the first ']'). The
# search starts after a condition's last '}'.
static func _ini_section_header(line: String) -> String:
	var end = line.find("]", maxi(1, line.rfind("}")))
	if end <= 0:
		return line.substr(1)
	return line.substr(1, end - 1)

static func _parse_gk3_sif_vector2_text(text: String) -> Vector2:
	var parts = text.replace("{", "").replace("}", "").split(",")
	if parts.size() < 2:
		return Vector2.ZERO
	return Vector2(parts[0].strip_edges().to_float(), parts[1].strip_edges().to_float())

static func _strip_sif_comment(line: String) -> String:
	var in_string = false
	for i in range(line.length() - 1):
		if line[i] == "\"":
			in_string = not in_string
		elif not in_string and line[i] == "/" and line[i + 1] == "/":
			return line.substr(0, i)
	return line

func _canonical_sif_section_name(raw_section: String) -> String:
	var section_name = raw_section.strip_edges().to_lower()
	if section_name == "":
		return ""
	var conditional_index = section_name.find("(")
	if conditional_index > 0:
		section_name = section_name.substr(0, conditional_index).strip_edges()
	var space_index = section_name.find(" ")
	if space_index > 0:
		section_name = section_name.substr(0, space_index).strip_edges()
	return section_name

func _parse_gk3_sif_record(line: String) -> Dictionary:
	var record = {}
	var trimmed_line = line.strip_edges()
	if trimmed_line != "":
		var first_space = trimmed_line.find(" ")
		var first_comma = trimmed_line.find(",")
		var first_separator = -1
		if first_space >= 0 and first_comma >= 0:
			first_separator = min(first_space, first_comma)
		elif first_space >= 0:
			first_separator = first_space
		elif first_comma >= 0:
			first_separator = first_comma
		if first_separator > 0:
			var leading_token = trimmed_line.substr(0, first_separator).strip_edges().trim_suffix(":")
			if leading_token != "" and leading_token.find("=") < 0 and not leading_token.begins_with("["):
				record["label"] = leading_token
				record["name"] = leading_token
				trimmed_line = trimmed_line.substr(first_separator + 1).strip_edges().trim_prefix(",").strip_edges()
	var regex = RegEx.new()
	regex.compile("([A-Za-z0-9_.\\-]+)\\s*=\\s*(\\{[^}]*\\}|\\([^)]*\\)|\"[^\"]*\"|'[^']*'|[^,\\s]+)")
	var matches = regex.search_all(trimmed_line)
	var remaining = trimmed_line
	for match in matches:
		var token_key = match.get_string(1).strip_edges().to_lower()
		var token_value = _strip_gk3_sif_quotes(match.get_string(2).strip_edges())
		record[token_key] = token_value
		var start = match.get_start()
		var finish = match.get_end()
		if start >= 0 and finish > start and finish <= remaining.length():
			var mask = ""
			for _i in range(finish - start):
				mask += " "
			remaining = remaining.substr(0, start) + mask + remaining.substr(finish)

	# Capture bare flags like "default" that appear without "= value".
	var flag_regex = RegEx.new()
	flag_regex.compile("(^|[\\s,])([A-Za-z0-9_.\\-]+)(?=($|[\\s,]))")
	for flag_match in flag_regex.search_all(remaining):
		var flag_name = flag_match.get_string(2).strip_edges().to_lower()
		if flag_name == "":
			continue
		if not record.has(flag_name):
			record[flag_name] = "true"

	if record.is_empty():
		var bare = trimmed_line
		if bare != "":
			record["label"] = bare.trim_suffix(":")
			record["name"] = bare.trim_suffix(":")

	return record

func _strip_gk3_sif_quotes(value: String) -> String:
	var cleaned = value.strip_edges()
	if cleaned.length() >= 2 and ((cleaned.begins_with("\"") and cleaned.ends_with("\"")) or (cleaned.begins_with("'") and cleaned.ends_with("'"))):
		return cleaned.substr(1, cleaned.length() - 2)
	return cleaned

# Bare flags like ", initial, final" in a SIF record.
static func _sif_has_flag(line: String, flag: String) -> bool:
	for part in line.split(","):
		if part.strip_edges().to_lower() == flag:
			return true
	return false

func _parse_gk3_sif_bool(value: String) -> bool:
	var cleaned = _strip_gk3_sif_quotes(value).to_lower()
	return cleaned in ["1", "true", "yes", "on"]

func _parse_gk3_sif_vector3_text(value: String) -> Vector3:
	var cleaned = _strip_gk3_sif_quotes(value).strip_edges()
	cleaned = cleaned.replace("{", "").replace("}", "")
	cleaned = cleaned.replace("(", "").replace(")", "")
	var parts = cleaned.split(",")
	if parts.size() < 3:
		return Vector3.ZERO
	return Vector3(float(parts[0].strip_edges()), float(parts[1].strip_edges()), float(parts[2].strip_edges()))

func decode_gk3_soundtrack(data: PackedByteArray) -> Dictionary:
	var result = {"ok": false, "sounds": [], "type": "Music"}
	if data.is_empty():
		return result
	var section = ""
	for raw_line in _byte_array_to_safe_ascii(data).split("\n"):
		var line = raw_line.strip_edges()
		if line == "" or line.begins_with(";") or line.begins_with("#"):
			continue
		if line.begins_with("[") and line.length() > 2:
			section = _ini_section_header(line).strip_edges().to_lower()
			continue
		var separator = line.find("=")
		if separator < 0:
			continue
		var key = line.substr(0, separator).strip_edges().to_lower()
		var value = line.substr(separator + 1).strip_edges()
		if key == "name" and (section == "sound" or section == "prs"):
			result["sounds"].append(value)
		elif section == "soundtrack" and key == "soundtype":
			result["type"] = value
	result["ok"] = true
	return result

func decode_wav_stream(data: PackedByteArray) -> AudioStreamWAV:
	if data.size() < 44 or data.slice(0, 4).get_string_from_ascii() != "RIFF" or data.slice(8, 12).get_string_from_ascii() != "WAVE":
		return null
	var cursor = 12
	var channels = 0
	var sample_rate = 0
	var bits_per_sample = 0
	var audio_format = 0
	var pcm = PackedByteArray()
	while cursor + 8 <= data.size():
		var chunk_id = data.slice(cursor, cursor + 4).get_string_from_ascii()
		var chunk_size = _read_u32_le(data, cursor + 4)
		cursor += 8
		if chunk_size < 0 or cursor + chunk_size > data.size():
			break
		if chunk_id == "fmt " and chunk_size >= 16:
			audio_format = _read_u16_le(data, cursor)
			channels = _read_u16_le(data, cursor + 2)
			sample_rate = _read_u32_le(data, cursor + 4)
			bits_per_sample = _read_u16_le(data, cursor + 14)
		elif chunk_id == "data":
			pcm = data.slice(cursor, cursor + chunk_size)
		cursor += chunk_size + (chunk_size & 1)
	if channels <= 0 or sample_rate <= 0 or pcm.is_empty():
		return null
	var stream = AudioStreamWAV.new()
	stream.data = pcm
	if audio_format == 1 and bits_per_sample == 8:
		stream.format = AudioStreamWAV.FORMAT_8_BITS
	elif audio_format == 1 and bits_per_sample == 16:
		stream.format = AudioStreamWAV.FORMAT_16_BITS
	elif audio_format == 17:
		stream.format = AudioStreamWAV.FORMAT_IMA_ADPCM
	else:
		return null
	stream.mix_rate = sample_rate
	stream.stereo = channels > 1
	return stream

# Most shipped WAVs (976 of 1170) are MP3 in a RIFF wrapper (format tag 0x55);
# their data chunk is plain MPEG audio frames that Godot plays natively.
func decode_mp3_wav_stream(data: PackedByteArray) -> AudioStreamMP3:
	if data.size() < 20 or data.slice(0, 4).get_string_from_ascii() != "RIFF" or data.slice(8, 12).get_string_from_ascii() != "WAVE":
		return null
	var cursor = 12
	var audio_format = 0
	var frames = PackedByteArray()
	while cursor + 8 <= data.size():
		var chunk_id = data.slice(cursor, cursor + 4).get_string_from_ascii()
		var chunk_size = _read_u32_le(data, cursor + 4)
		cursor += 8
		if chunk_size < 0:
			break
		if chunk_id == "fmt " and chunk_size >= 2:
			audio_format = _read_u16_le(data, cursor)
		elif chunk_id == "data":
			# The last chunk can claim more bytes than the file holds.
			frames = data.slice(cursor, min(cursor + chunk_size, data.size()))
		cursor += chunk_size + (chunk_size & 1)
	if audio_format != 0x55 or frames.is_empty():
		return null
	var stream = AudioStreamMP3.new()
	stream.data = frames
	return stream if stream.get_length() > 0.0 else null

# PCM / IMA ADPCM, MP3-in-WAV, then (other formats) FFmpeg if it's available.
func decode_audio_stream(data: PackedByteArray, asset_name: String = "") -> AudioStream:
	var stream: AudioStream = decode_wav_stream(data)
	if stream != null:
		return stream
	stream = decode_mp3_wav_stream(data)
	if stream != null:
		return stream
	var resolved_ffmpeg = _resolve_ffmpeg_path()
	if resolved_ffmpeg == "":
		return null
	var transcoded = _transcode_audio_with_ffmpeg(data, resolved_ffmpeg, asset_name)
	if transcoded.is_empty():
		return null
	return decode_wav_stream(transcoded)

func _resolve_ffmpeg_path() -> String:
	var configured = ffmpeg_path.strip_edges()
	if configured != "":
		if configured.contains(":/") or configured.contains("\\") or configured.begins_with("/"):
			if FileAccess.file_exists(configured):
				return configured
		else:
			var probe_output = []
			if OS.execute(configured, PackedStringArray(["-version"]), probe_output, true) == 0:
				return configured
	if OS.has_feature("editor"):
		for candidate in FFMPEG_FALLBACK_PATHS:
			if FileAccess.file_exists(candidate):
				return candidate
	return ""

func _transcode_audio_with_ffmpeg(data: PackedByteArray, ffmpeg_exe: String, asset_name: String) -> PackedByteArray:
	if data.is_empty():
		return PackedByteArray()
	var output_dir = ProjectSettings.globalize_path("user://gk3_audio")
	if not DirAccess.dir_exists_absolute(output_dir):
		if DirAccess.make_dir_recursive_absolute(output_dir) != OK:
			return PackedByteArray()

	var stem = _safe_file_name(asset_name if asset_name != "" else "scene_audio")
	if stem == "":
		stem = "scene_audio"
	var input_path = output_dir.path_join(stem + ".src.wav")
	var output_path = output_dir.path_join(stem + ".pcm.wav")

	var input_file = FileAccess.open(input_path, FileAccess.WRITE)
	if not input_file:
		return PackedByteArray()
	input_file.store_buffer(data)
	input_file.close()

	var arguments = PackedStringArray([
		"-y",
		"-i", input_path,
		"-acodec", "pcm_s16le",
		"-ar", "22050",
		"-ac", "2",
		output_path,
	])
	var ffmpeg_output = []
	var exit_code = OS.execute(ffmpeg_exe, arguments, ffmpeg_output, true)
	if exit_code != 0 or not FileAccess.file_exists(output_path):
		if not ffmpeg_output.is_empty():
			push_warning("FFmpeg audio transcode failed for %s: %s" % [asset_name, "\n".join(ffmpeg_output)])
		DirAccess.remove_absolute(input_path)
		DirAccess.remove_absolute(output_path)
		return PackedByteArray()

	var output_file = FileAccess.open(output_path, FileAccess.READ)
	if not output_file:
		DirAccess.remove_absolute(input_path)
		DirAccess.remove_absolute(output_path)
		return PackedByteArray()
	var transcoded = output_file.get_buffer(output_file.get_length())
	output_file.close()
	DirAccess.remove_absolute(input_path)
	DirAccess.remove_absolute(output_path)
	return transcoded

func read_asset(game_data: Dictionary, asset_name: String, max_bytes: int = 0) -> PackedByteArray:
	var requested_name = str(asset_name).strip_edges().trim_prefix("\"").trim_suffix("\"")
	if requested_name == "":
		return PackedByteArray()
	var entry = find_asset(game_data, requested_name)
	if entry.is_empty():
		push_error("GK3 asset not found: %s" % requested_name)
		return PackedByteArray()
	if entry.get("compression", 0) == 2:
		return _read_lzo_asset(entry, requested_name)
	if entry.get("compression", 0) == 1:
		return _read_zlib_asset(entry, requested_name)
	if entry.get("compression", 0) != 0:
		push_error("Compressed GK3 asset requires a decompressor: %s (type %d)" % [requested_name, entry.get("compression", 0)])
		return PackedByteArray()
	var read_limit = entry.get("data_size", 0)
	if max_bytes > 0:
		read_limit = min(read_limit, max_bytes)
	return parse_brn_entry_data(entry.get("archive_path", ""), entry, read_limit)

# Barn compression type 1 (e.g. every .ACT): u32 uncompressed size, 4 unused
# bytes, then a zlib stream of `data_size` bytes (gengine BarnFile::CreateAssetBuffer).
func _read_zlib_asset(entry: Dictionary, asset_name: String) -> PackedByteArray:
	var f = FileAccess.open(entry.get("archive_path", ""), FileAccess.READ)
	if not f:
		push_error("Cannot open BRN file for %s" % asset_name)
		return PackedByteArray()
	f.seek(entry.get("data_offset", 0))
	var uncompressed_size = f.get_32()
	f.get_32()
	# The last asset of a barn can claim more bytes than remain; read what is there.
	var compressed = f.get_buffer(entry.get("data_size", 0))
	f.close()
	if uncompressed_size <= 0 or compressed.is_empty():
		return PackedByteArray()
	var data = compressed.decompress(uncompressed_size, FileAccess.COMPRESSION_DEFLATE)
	if data.size() != uncompressed_size:
		push_error("zlib decompression failed for %s (%d of %d bytes)" % [asset_name, data.size(), uncompressed_size])
		return PackedByteArray()
	return data

# Barn compression type 2: u32 uncompressed size, 4 unused bytes, then an LZO1X
# stream of `data_size` bytes (gengine BarnFile::CreateAssetBuffer), decoded in
# GDScript (GK3Lzo) so no helper executable is needed.
func _read_lzo_asset(entry: Dictionary, asset_name: String) -> PackedByteArray:
	var f = FileAccess.open(entry.get("archive_path", ""), FileAccess.READ)
	if not f:
		push_error("Cannot open BRN file for %s" % asset_name)
		return PackedByteArray()
	f.seek(entry.get("data_offset", 0))
	var uncompressed_size = f.get_32()
	f.get_32()
	var compressed = f.get_buffer(entry.get("data_size", 0))
	f.close()
	if uncompressed_size <= 0 or compressed.is_empty():
		return PackedByteArray()
	var data = GK3Lzo.decompress(compressed, uncompressed_size)
	if data.is_empty():
		push_error("LZO decompression failed for %s" % asset_name)
	return data

func decode_gk3_bsp(data: PackedByteArray) -> Dictionary:
	var result = {"ok": false, "vertices": PackedVector3Array(), "uvs": PackedVector2Array(), "normals": PackedVector3Array(), "indices": PackedInt32Array(), "surface_indices": {}, "surface_names": [], "lights": [], "polygon_count": 0}
	if data.size() < 56 or data.slice(0, 4).get_string_from_ascii() != "NECS":
		return result

	var cursor = 12
	var root_node = _read_u32_le(data, cursor)
	cursor += 4
	var name_count = _read_u32_le(data, cursor)
	cursor += 4
	var vertex_count = _read_u32_le(data, cursor)
	cursor += 4
	var uv_count = _read_u32_le(data, cursor)
	cursor += 4
	var vertex_index_count = _read_u32_le(data, cursor)
	cursor += 4
	var other_index_count = _read_u32_le(data, cursor)
	cursor += 4
	var surface_count = _read_u32_le(data, cursor)
	cursor += 4
	var plane_count = _read_u32_le(data, cursor)
	cursor += 4
	var node_count = _read_u32_le(data, cursor)
	cursor += 4
	var polygon_count = _read_u32_le(data, cursor)
	cursor += 4
	if name_count > 100000 or vertex_count > 1000000 or uv_count > 1000000 or vertex_index_count > 3000000 or polygon_count > 1000000:
		return result

	# Object names (32 bytes each): BSP objects are what SIF "scene"/"HitTest" models
	# refer to (e.g. r25bed01, gabeswindow_hittest); each surface names its object.
	var object_names = PackedStringArray()
	for name_index in range(name_count):
		if cursor + 32 > data.size():
			return result
		var raw_object_name = data.slice(cursor, cursor + 32)
		var object_null = raw_object_name.find(0)
		if object_null >= 0:
			raw_object_name = raw_object_name.slice(0, object_null)
		object_names.append(raw_object_name.get_string_from_ascii().strip_edges())
		cursor += 32
	var surface_names = []
	# Per surface (gengine BSP::ParseFromData): object index, 32-byte texture name,
	# lightmap UV offset (vec2), lightmap UV scale (vec2), unknown float, flags.
	var surface_lightmaps = []
	for surface_index in range(surface_count):
		if cursor + 4 + 32 + 24 > data.size():
			return result
		var surface_object = _read_u32_le(data, cursor)
		cursor += 4
		var raw_surface_name = data.slice(cursor, cursor + 32)
		var null_index = raw_surface_name.find(0)
		if null_index >= 0:
			raw_surface_name = raw_surface_name.slice(0, null_index)
		surface_names.append(raw_surface_name.get_string_from_ascii().strip_edges())
		cursor += 32
		surface_lightmaps.append({
			"offset": Vector2(data.decode_float(cursor), data.decode_float(cursor + 4)),
			"scale": Vector2(data.decode_float(cursor + 8), data.decode_float(cursor + 12)),
			"flags": _read_u32_le(data, cursor + 20),
			"object": surface_object,
		})
		cursor += 8 + 8 + 4 + 4
	cursor += node_count * 16
	var polygon_records = []
	for polygon_index in range(polygon_count):
		if cursor + 8 > data.size():
			return result
		var vertex_index_offset = _read_u16_le(data, cursor)
		var vertex_index_count_for_polygon = _read_u16_le(data, cursor + 4)
		var surface_index = _read_u16_le(data, cursor + 6)
		polygon_records.append({"offset": vertex_index_offset, "count": vertex_index_count_for_polygon, "surface": surface_index})
		cursor += 8

	cursor += plane_count * 16
	var vertices = PackedVector3Array()
	for vertex_index in range(vertex_count):
		if cursor + 12 > data.size():
			return result
		vertices.append(Vector3(data.decode_float(cursor), data.decode_float(cursor + 4), data.decode_float(cursor + 8)))
		cursor += 12

	var uvs = PackedVector2Array()
	for uv_index in range(uv_count):
		if cursor + 8 > data.size():
			return result
		var uv = Vector2(data.decode_float(cursor), data.decode_float(cursor + 4))
		uvs.append(uv)
		cursor += 8

	var source_indices = PackedInt32Array()
	for index in range(vertex_index_count):
		if cursor + 2 > data.size():
			return result
		source_indices.append(_read_u16_le(data, cursor))
		cursor += 2

	# GK3 stores optional ambient-light probes after the geometry arrays.
	cursor += other_index_count * 2
	cursor += node_count * 16
	if cursor < data.size():
		for surface_index in range(surface_count):
			if cursor + 36 > data.size():
				break
			var light_position = Vector3(data.decode_float(cursor), data.decode_float(cursor + 4), data.decode_float(cursor + 8))
			var light_radius = data.decode_float(cursor + 12)
			cursor += 28
			var light_index_count = _read_u32_le(data, cursor)
			var light_triangle_count = _read_u32_le(data, cursor + 4)
			cursor += 8
			if light_radius > 0.0 and is_finite(light_radius):
				result["lights"].append({"position": light_position, "radius": light_radius, "surface": surface_index})
			cursor += light_index_count * 2 + light_triangle_count * 6

	var triangle_indices = PackedInt32Array()
	var surface_indices = {}
	var normals = PackedVector3Array()
	normals.resize(vertices.size())
	for normal_index in range(normals.size()):
		normals[normal_index] = Vector3.ZERO
	for polygon in polygon_records:
		var start = polygon.offset
		var count = polygon.count
		if start < 0 or count < 3 or start + count > source_indices.size():
			continue
		for fan_index in range(1, count - 1):
			var i0 = source_indices[start]
			var i1 = source_indices[start + fan_index + 1]
			var i2 = source_indices[start + fan_index]
			var v0 = vertices[i0]
			var v1 = vertices[i1]
			var v2 = vertices[i2]
			# Keep GK3's polygon winding: the BSP is drawn with back faces culled
			# (gengine Renderer opaque pass, CullMode::Back), so two-sided things
			# like RC2's signposts are two polygons with their own textures
			# (RC2CHRCHSIGN / RC2CHRCHSIGNBK). Re-orienting triangles to face away
			# from the scene centre scrambled that and needed culling off, which
			# showed the front texture mirrored through the back.
			var face_normal = (v1 - v0).cross(v2 - v0)
			var face_area = face_normal.length()
			if face_area > 0.000001:
				face_normal = face_normal / face_area
			triangle_indices.append(i0)
			triangle_indices.append(i1)
			triangle_indices.append(i2)
			if not surface_indices.has(polygon.surface):
				surface_indices[polygon.surface] = PackedInt32Array()
			var surface_triangles = surface_indices[polygon.surface]
			surface_triangles.append(i0)
			surface_triangles.append(i1)
			surface_triangles.append(i2)
			surface_indices[polygon.surface] = surface_triangles
			var weight = face_area * 0.5
			for normal_vertex_index in [i0, i1, i2]:
				normals[normal_vertex_index] += face_normal * weight

	for normal_index in range(normals.size()):
		if normals[normal_index].length_squared() > 0.000001:
			normals[normal_index] = normals[normal_index].normalized()
		else:
			normals[normal_index] = Vector3.UP

	result["ok"] = true
	result["root_node"] = root_node
	result["other_index_count"] = other_index_count
	result["vertices"] = vertices
	result["uvs"] = uvs
	result["normals"] = normals
	result["indices"] = triangle_indices
	result["surface_indices"] = surface_indices
	result["surface_names"] = surface_names
	result["surface_lightmaps"] = surface_lightmaps
	result["object_names"] = object_names
	result["light_count"] = result["lights"].size()
	result["polygon_count"] = polygon_count
	return result

func _cache_file_path(category: String, key: String) -> String:
	var safe_key = _safe_file_name(key).to_lower()
	return "%s/%s/%s.res" % [CACHE_ROOT_DIR, category, safe_key]

func _load_cached_resource(path: String) -> Resource:
	if not ResourceLoader.exists(path):
		return null
	return ResourceLoader.load(path)

func _store_cached_resource(path: String, resource: Resource) -> void:
	var absolute_dir = ProjectSettings.globalize_path(path.get_base_dir())
	if not DirAccess.dir_exists_absolute(absolute_dir):
		if DirAccess.make_dir_recursive_absolute(absolute_dir) != OK:
			push_warning("Could not create asset cache directory: %s" % absolute_dir)
			return
	var err = ResourceSaver.save(resource, path)
	if err != OK:
		push_warning("Could not write asset cache file %s (error %d)" % [path, err])

# Converts a decoded .BSP into a Godot ArrayMesh on first use and caches the
# result (mesh + per-surface texture names + ambient lights) to user://gk3_cache
# so subsequent launches skip the GDScript BSP parser and mesh assembly.
#
# Lightmaps are named after the scene asset, not the BSP (gengine
# SceneGeometryData::Load): R25_A.SCN -> R25_A.MUL, with _E/_M/_N variants for
# other times of day sharing R25.BSP. UV2s depend on the atlas, so the cache is
# keyed by BSP + lightmap.
func get_or_build_scene_mesh(game_data: Dictionary, bsp_asset_name: String, lightmap_asset_name: String = "") -> Dictionary:
	var result = {"ok": false}
	if bsp_asset_name == "":
		return result
	var mul_name = lightmap_asset_name.get_basename() + ".MUL" if lightmap_asset_name != "" else ""

	# v3: meshes carry lightmap UV2s, the lightmap atlas, and BSP object ids in
	# vertex COLOR (r + g*256, see _build_mesh_from_geometry).
	var cache_key = bsp_asset_name + ("__" + mul_name if mul_name != "" else "")
	# v4: GK3 winding kept; v5: shadow-texture surfaces split out (surface_translucent).
	var cache_path = _cache_file_path("meshes_v5", cache_key)
	var cached = _load_cached_resource(cache_path)
	if cached != null and cached.mesh != null:
		return {
			"ok": true,
			"mesh": cached.mesh,
			"surface_texture_names": Array(cached.surface_texture_names),
			"surface_translucent": Array(cached.surface_translucent),
			"lights": _lights_from_cache(cached),
			"lightmap_atlas": cached.lightmap_atlas,
			"object_names": cached.object_names,
			"polygon_count": cached.polygon_count,
			"vertex_count": cached.vertex_count,
			"triangle_count": cached.triangle_count,
			"from_cache": true,
		}

	var data = read_asset(game_data, bsp_asset_name)
	if data.is_empty():
		return result
	var geometry = decode_gk3_bsp(data)
	if not geometry.get("ok", false):
		return result

	# One lightmap bitmap per BSP surface, in surface order.
	var atlas = {}
	if mul_name != "" and not find_asset(game_data, mul_name).is_empty():
		var mul_info = decode_gk3_mul(read_asset(game_data, mul_name))
		if mul_info.get("ok", false):
			atlas = build_lightmap_atlas(mul_info.get("textures", []))
	var built = _build_mesh_from_geometry(geometry, atlas)
	result = {
		"ok": true,
		"mesh": built["mesh"],
		"surface_texture_names": built["surface_texture_names"],
		"surface_translucent": built["surface_translucent"],
		"lights": geometry.get("lights", []),
		"lightmap_atlas": atlas.get("image", null),
		"object_names": geometry.get("object_names", PackedStringArray()),
		"polygon_count": geometry.get("polygon_count", 0),
		"vertex_count": geometry.get("vertices", PackedVector3Array()).size(),
		"triangle_count": geometry.get("indices", PackedInt32Array()).size() / 3,
		"from_cache": false,
	}
	_store_scene_mesh_cache(cache_path, result)
	return result

# Surfaces with these flags skip lightmapping (gengine BSPSurface::kIgnoreLightmapFlag
# and kShadowTextureFlag; see BSPSurface::Activate).
const BSP_IGNORE_LIGHTMAP_FLAG = 8 | 64
# gengine BSPSurface::kShadowTextureFlag (IsTranslucent): car/van shadows and
# other decals, drawn after the opaque world with a multiply blend, no depth
# write and no culling (gengine Renderer::Render, "Render Translucent World
# Geometry"). Without it the shadow texture shows as a pale opaque quad.
const BSP_SHADOW_TEXTURE_FLAG = 64
# Atlas texel used by surfaces without a lightmap: raw 128 x the 2x multiplier = 1.0.
const LIGHTMAP_NEUTRAL_VALUE = 128.0 / 255.0

# Packs per-surface lightmaps into one atlas (shelf packing). Every lightmap gets
# a 1px border copied from its edges so bilinear filtering matches the original's
# clamp-to-edge sampling without bleeding into neighbours. Returns
# { image, rects: Array[Rect2i] (inner rects, indexed like the input), neutral_rect }.
func build_lightmap_atlas(images: Array) -> Dictionary:
	var neutral = Image.create(2, 2, false, Image.FORMAT_RGBA8)
	neutral.fill(Color(LIGHTMAP_NEUTRAL_VALUE, LIGHTMAP_NEUTRAL_VALUE, LIGHTMAP_NEUTRAL_VALUE, 1.0))
	var all_images = [neutral] + images
	var order = range(all_images.size())
	order.sort_custom(func(a, b): return _image_height(all_images[a]) > _image_height(all_images[b]))
	var area = 0
	for img in all_images:
		if img != null:
			area += (img.get_width() + 2) * (img.get_height() + 2)
	var atlas_width = 256
	while atlas_width * atlas_width < area * 1.3 and atlas_width < 8192:
		atlas_width *= 2
	var placements = {}
	var x = 0
	var y = 0
	var shelf_height = 0
	for index in order:
		var img: Image = all_images[index]
		if img == null:
			continue
		var w = img.get_width() + 2
		var h = img.get_height() + 2
		if x + w > atlas_width:
			x = 0
			y += shelf_height
			shelf_height = 0
		placements[index] = Vector2i(x, y)
		x += w
		shelf_height = max(shelf_height, h)
	var atlas_height = 1
	while atlas_height < y + shelf_height:
		atlas_height *= 2
	var atlas = Image.create(atlas_width, atlas_height, false, Image.FORMAT_RGBA8)
	atlas.fill(Color(LIGHTMAP_NEUTRAL_VALUE, LIGHTMAP_NEUTRAL_VALUE, LIGHTMAP_NEUTRAL_VALUE, 1.0))
	var rects = []
	rects.resize(images.size())
	var neutral_rect = Rect2i()
	for index in placements:
		var img: Image = all_images[index]
		if img.get_format() != Image.FORMAT_RGBA8:
			img = img.duplicate()
			img.convert(Image.FORMAT_RGBA8)
		var w = img.get_width()
		var h = img.get_height()
		var at: Vector2i = placements[index]
		var inner = Vector2i(at.x + 1, at.y + 1)
		atlas.blit_rect(img, Rect2i(0, 0, w, h), inner)
		# Edge extension: rows, columns, then corners.
		atlas.blit_rect(img, Rect2i(0, 0, w, 1), Vector2i(inner.x, at.y))
		atlas.blit_rect(img, Rect2i(0, h - 1, w, 1), Vector2i(inner.x, inner.y + h))
		atlas.blit_rect(img, Rect2i(0, 0, 1, h), Vector2i(at.x, inner.y))
		atlas.blit_rect(img, Rect2i(w - 1, 0, 1, h), Vector2i(inner.x + w, inner.y))
		atlas.set_pixel(at.x, at.y, img.get_pixel(0, 0))
		atlas.set_pixel(inner.x + w, at.y, img.get_pixel(w - 1, 0))
		atlas.set_pixel(at.x, inner.y + h, img.get_pixel(0, h - 1))
		atlas.set_pixel(inner.x + w, inner.y + h, img.get_pixel(w - 1, h - 1))
		var rect = Rect2i(inner, Vector2i(w, h))
		if index == 0:
			neutral_rect = rect
		else:
			rects[index - 1] = rect
	return {"image": atlas, "rects": rects, "neutral_rect": neutral_rect}

static func _image_height(img) -> int:
	return img.get_height() if img != null else 0

# Builds one mesh surface per texture. Vertices are duplicated per BSP surface
# because lightmap UVs depend on the surface: uv2 = (uv + offset) * scale
# (gengine Uber.glsl), clamped to the lightmap and remapped into the atlas.
func _build_mesh_from_geometry(geometry: Dictionary, atlas: Dictionary = {}) -> Dictionary:
	var mesh = ArrayMesh.new()
	var mesh_surface_groups = {}
	for source_surface_index in geometry["surface_indices"].keys():
		var texture_name = ""
		if source_surface_index >= 0 and source_surface_index < geometry["surface_names"].size():
			texture_name = geometry["surface_names"][source_surface_index]
		var group_key = texture_name if texture_name != "" else "__surface_%d" % int(source_surface_index)
		# Translucent (shadow) surfaces get their own mesh surface and material.
		var surface_lightmaps: Array = geometry.get("surface_lightmaps", [])
		var surface_flags: int = int(surface_lightmaps[source_surface_index].get("flags", 0)) if source_surface_index < surface_lightmaps.size() else 0
		var translucent: bool = (surface_flags & BSP_SHADOW_TEXTURE_FLAG) != 0
		if translucent:
			group_key += "#translucent"
		if not mesh_surface_groups.has(group_key):
			mesh_surface_groups[group_key] = {"texture_name": texture_name, "surfaces": [], "translucent": translucent}
		mesh_surface_groups[group_key]["surfaces"].append(source_surface_index)

	var vertices: PackedVector3Array = geometry["vertices"]
	var uvs: PackedVector2Array = geometry["uvs"]
	var normals: PackedVector3Array = geometry.get("normals", PackedVector3Array())
	var has_normals = normals.size() == vertices.size()
	var lightmap_info: Array = geometry.get("surface_lightmaps", [])
	var atlas_image: Image = atlas.get("image", null)
	var atlas_size = Vector2(atlas_image.get_size()) if atlas_image != null else Vector2.ONE
	var rects: Array = atlas.get("rects", [])
	var neutral_rect: Rect2i = atlas.get("neutral_rect", Rect2i())
	var surface_texture_names = []
	var surface_translucent = []
	for group_key in mesh_surface_groups.keys():
		var group = mesh_surface_groups[group_key]
		var out_vertices = PackedVector3Array()
		var out_uvs = PackedVector2Array()
		var out_uv2s = PackedVector2Array()
		var out_normals = PackedVector3Array()
		var out_colors = PackedColorArray()
		var out_indices = PackedInt32Array()
		for source_surface_index in group["surfaces"]:
			var lm = lightmap_info[source_surface_index] if source_surface_index < lightmap_info.size() else {}
			var rect = neutral_rect
			var use_lightmap = atlas_image != null and source_surface_index < rects.size() and rects[source_surface_index] != null \
				and (int(lm.get("flags", 0)) & BSP_IGNORE_LIGHTMAP_FLAG) == 0
			if use_lightmap:
				rect = rects[source_surface_index]
			var offset: Vector2 = lm.get("offset", Vector2.ZERO)
			var scale: Vector2 = lm.get("scale", Vector2.ONE)
			var object_index = int(lm.get("object", 0))
			var object_color = Color((object_index & 255) / 255.0, ((object_index >> 8) & 255) / 255.0, 0.0, 1.0)
			var remap = {}
			for index in geometry["surface_indices"][source_surface_index]:
				if not remap.has(index):
					remap[index] = out_vertices.size()
					out_vertices.append(vertices[index])
					var uv = uvs[index] if index < uvs.size() else Vector2.ZERO
					out_uvs.append(uv)
					if has_normals:
						out_normals.append(normals[index])
					out_colors.append(object_color)
					if atlas_image != null:
						var local = Vector2(0.5, 0.5)
						if use_lightmap:
							local = ((uv + offset) * scale).clamp(Vector2.ZERO, Vector2.ONE)
						out_uv2s.append((Vector2(rect.position) + local * Vector2(rect.size)) / atlas_size)
				out_indices.append(remap[index])
		var surface_arrays = []
		surface_arrays.resize(Mesh.ARRAY_MAX)
		surface_arrays[Mesh.ARRAY_VERTEX] = out_vertices
		surface_arrays[Mesh.ARRAY_TEX_UV] = out_uvs
		if atlas_image != null:
			surface_arrays[Mesh.ARRAY_TEX_UV2] = out_uv2s
		if has_normals:
			surface_arrays[Mesh.ARRAY_NORMAL] = out_normals
		surface_arrays[Mesh.ARRAY_COLOR] = out_colors
		surface_arrays[Mesh.ARRAY_INDEX] = out_indices
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface_arrays)
		surface_texture_names.append(group.get("texture_name", ""))
		surface_translucent.append(1 if group.get("translucent", false) else 0)
	return {"mesh": mesh, "surface_texture_names": surface_texture_names, "surface_translucent": surface_translucent}

func _lights_from_cache(cached: Resource) -> Array:
	var lights = []
	var positions = cached.light_positions
	var radii = cached.light_radii
	var surfaces = cached.light_surfaces
	for i in range(positions.size()):
		lights.append({
			"position": positions[i],
			"radius": radii[i] if i < radii.size() else 0.0,
			"surface": surfaces[i] if i < surfaces.size() else -1,
		})
	return lights

func _store_scene_mesh_cache(cache_path: String, result: Dictionary) -> void:
	var cache_script = ResourceLoader.load(SCENE_MESH_CACHE_SCRIPT)
	if cache_script == null:
		return
	var cache_resource = cache_script.new()
	cache_resource.mesh = result["mesh"]
	cache_resource.surface_texture_names = PackedStringArray(result["surface_texture_names"])
	cache_resource.surface_translucent = PackedByteArray(result.get("surface_translucent", []))
	var positions = PackedVector3Array()
	var radii = PackedFloat32Array()
	var surfaces = PackedInt32Array()
	for light in result["lights"]:
		positions.append(light.get("position", Vector3.ZERO))
		radii.append(light.get("radius", 0.0))
		surfaces.append(int(light.get("surface", -1)))
	cache_resource.light_positions = positions
	cache_resource.light_radii = radii
	cache_resource.light_surfaces = surfaces
	cache_resource.polygon_count = int(result.get("polygon_count", 0))
	cache_resource.vertex_count = int(result.get("vertex_count", 0))
	cache_resource.triangle_count = int(result.get("triangle_count", 0))
	cache_resource.lightmap_atlas = result.get("lightmap_atlas", null)
	cache_resource.object_names = PackedStringArray(result.get("object_names", PackedStringArray()))
	_store_cached_resource(cache_path, cache_resource)

# Decodes a GK3 .MOD character/prop model: one or more mesh blocks, each with
# its own local i/j/k basis + position, containing one or more textured
# submeshes (vertices/normals/uvs/triangle indices). No skeleton/animation
# data is read here; GK3 uses per-vertex ("morph") animation instead, so a
# .MOD only ever describes a single static pose.
func decode_gk3_model(data: PackedByteArray) -> Dictionary:
	var result = {"ok": false, "billboard": false, "meshes": []}
	if data.size() < 48 or data.slice(0, 4).get_string_from_ascii() != "LDOM":
		return result

	var cursor = 4
	cursor += 2 # minor/major version bytes
	cursor += 2 # unknown ushort
	var num_meshes = _read_u32_le(data, cursor)
	cursor += 4
	cursor += 4 # data size
	cursor += 4 # unknown
	cursor += 4 # unknown
	var flags = _read_u32_le(data, cursor)
	cursor += 4
	if (flags & 2) != 0:
		result["billboard"] = true
	cursor += 16 # remaining flag bytes
	cursor += 4 # trailing constant (usually 8)

	if num_meshes <= 0 or num_meshes > 4096:
		return result

	for _mesh_index in range(num_meshes):
		if cursor + 4 > data.size() or data.slice(cursor, cursor + 4).get_string_from_ascii() != "HSEM":
			return result
		cursor += 4
		if cursor + 84 > data.size():
			return result
		var i_basis = Vector3(data.decode_float(cursor), data.decode_float(cursor + 4), data.decode_float(cursor + 8))
		cursor += 12
		var j_basis = Vector3(data.decode_float(cursor), data.decode_float(cursor + 4), data.decode_float(cursor + 8))
		cursor += 12
		var k_basis = Vector3(data.decode_float(cursor), data.decode_float(cursor + 4), data.decode_float(cursor + 8))
		cursor += 12
		var mesh_pos = Vector3(data.decode_float(cursor), data.decode_float(cursor + 4), data.decode_float(cursor + 8))
		cursor += 12
		var num_submeshes = _read_u32_le(data, cursor)
		cursor += 4
		cursor += 24 # bounds min/max, unused here (recomputed from the final mesh)

		var mesh_basis = Basis(i_basis, j_basis, k_basis)
		var mesh_transform = Transform3D(mesh_basis, mesh_pos)
		var submeshes = []
		for _submesh_index in range(num_submeshes):
			if cursor + 4 > data.size() or data.slice(cursor, cursor + 4).get_string_from_ascii() != "PRGM":
				return result
			cursor += 4
			if cursor + 32 > data.size():
				return result
			var raw_texture_name = data.slice(cursor, cursor + 32)
			var null_index = raw_texture_name.find(0)
			if null_index >= 0:
				raw_texture_name = raw_texture_name.slice(0, null_index)
			var texture_name = raw_texture_name.get_string_from_ascii().strip_edges()
			cursor += 32
			# Submesh color (0xAABBGGRR): the diffuse color multiplied with the
			# texture, and the whole color of untextured submeshes (gengine
			# Model::ParseFromData + MeshRenderer: white texture * color).
			var color_int = _read_u32_le(data, cursor)
			var submesh_color = Color8(color_int & 0xFF, (color_int >> 8) & 0xFF, (color_int >> 16) & 0xFF)
			cursor += 4
			cursor += 4 # unknown
			var vertex_count = _read_u32_le(data, cursor)
			cursor += 4
			var face_count = _read_u32_le(data, cursor)
			cursor += 4
			var lodk_count = _read_u32_le(data, cursor)
			cursor += 4
			cursor += 4 # unknown

			if vertex_count < 0 or vertex_count > 200000 or face_count < 0 or face_count > 400000:
				return result
			var block_bytes = vertex_count * 12 + vertex_count * 12 + vertex_count * 8 + face_count * 8
			if cursor + block_bytes > data.size():
				return result

			var vertices = PackedVector3Array()
			var local_vertices = PackedVector3Array()
			vertices.resize(vertex_count)
			local_vertices.resize(vertex_count)
			for k in range(vertex_count):
				var local_point = Vector3(data.decode_float(cursor), data.decode_float(cursor + 4), data.decode_float(cursor + 8))
				local_vertices[k] = local_point
				vertices[k] = mesh_transform * local_point
				cursor += 12

			var normals = PackedVector3Array()
			normals.resize(vertex_count)
			for k in range(vertex_count):
				normals[k] = Vector3(data.decode_float(cursor), data.decode_float(cursor + 4), data.decode_float(cursor + 8))
				cursor += 12

			var uvs = PackedVector2Array()
			uvs.resize(vertex_count)
			for k in range(vertex_count):
				uvs[k] = Vector2(data.decode_float(cursor), data.decode_float(cursor + 4))
				cursor += 8

			var indices = PackedInt32Array()
			indices.resize(face_count * 3)
			for k in range(face_count):
				indices[k * 3] = _read_u16_le(data, cursor)
				indices[k * 3 + 1] = _read_u16_le(data, cursor + 2)
				indices[k * 3 + 2] = _read_u16_le(data, cursor + 4)
				cursor += 8 # 3 indices + 1 unknown ushort

			for _lodk_index in range(lodk_count):
				if cursor + 16 > data.size() or data.slice(cursor, cursor + 4).get_string_from_ascii() != "KDOL":
					return result
				cursor += 4
				var count1 = _read_u32_le(data, cursor)
				cursor += 4
				var count2 = _read_u32_le(data, cursor)
				cursor += 4
				var count3 = _read_u32_le(data, cursor)
				cursor += 4
				var lodk_bytes = count1 * 8 + count2 * 4 + count3 * 2
				if cursor + lodk_bytes > data.size():
					return result
				cursor += lodk_bytes

			submeshes.append({
				"texture_name": texture_name,
				"color": submesh_color,
				"vertices": vertices,
				"normals": normals,
				"uvs": uvs,
				"indices": indices,
				"mesh_basis": mesh_basis,
				# Mesh-space positions: vertex animations (.ACT) replace these and
				# the mesh transform per frame (GK3ModelRig).
				"local_vertices": local_vertices,
			})
		result["meshes"].append({"submeshes": submeshes, "transform": mesh_transform})

	result["ok"] = true
	return result

# Model-space point a billboard model turns about, or null if the model isn't a
# billboard (MOD header flags & 2). gengine Billboard::GetRotatePosition:
#  - one mesh: the bottom centre of its vertices (the mean of the vertices,
#    accumulated and divided per submesh as gengine does, at the lowest y), in
#    the mesh's transform;
#  - several meshes (pine trees): the mesh origin nearest the model's bounds
#    centre.
static func billboard_pivot(model: Dictionary) -> Variant:
	if not model.get("ok", false) or not model.get("billboard", false):
		return null
	var meshes: Array = model.get("meshes", [])
	if meshes.is_empty():
		return null
	if meshes.size() == 1:
		var sum := Vector3.ZERO
		var min_y := INF
		for sub in meshes[0].get("submeshes", []):
			var points: PackedVector3Array = sub.get("local_vertices", PackedVector3Array())
			if points.is_empty():
				continue
			for point in points:
				sum += point
				min_y = minf(min_y, point.y)
			sum /= float(points.size())
		if min_y == INF:
			return null
		sum.y = min_y
		return (meshes[0].get("transform", Transform3D()) as Transform3D) * sum
	var bounds := AABB()
	var first := true
	for mesh in meshes:
		for sub in mesh.get("submeshes", []):
			for point in (sub.get("vertices", PackedVector3Array()) as PackedVector3Array):
				if first:
					bounds = AABB(point, Vector3.ZERO)
					first = false
				else:
					bounds = bounds.expand(point)
	var center := bounds.get_center()
	var best := Vector3.ZERO
	var best_distance := INF
	for mesh in meshes:
		var origin: Vector3 = (mesh.get("transform", Transform3D()) as Transform3D).origin
		var distance := origin.distance_squared_to(center)
		if distance < best_distance:
			best_distance = distance
			best = origin
	return best

# Builds (or reuses a cached) ArrayMesh for a GK3 actor/prop .MOD model,
# combining every mesh block's submeshes into one mesh (one surface each).
func get_or_build_actor_mesh(game_data: Dictionary, model_asset_name: String) -> Dictionary:
	var result = {"ok": false}
	if model_asset_name == "":
		return result

	var cache_path = _cache_file_path("actor_meshes", model_asset_name)
	var cached = _load_cached_resource(cache_path)
	if cached != null and cached.mesh != null:
		return {
			"ok": true,
			"mesh": cached.mesh,
			"surface_texture_names": Array(cached.surface_texture_names),
			"from_cache": true,
		}

	var data = read_asset(game_data, model_asset_name)
	if data.is_empty():
		return result
	var model = decode_gk3_model(data)
	if not model.get("ok", false):
		return result

	# GK3's own renderer only applies this "actor normal" transform to models
	# named with a 3-letter actor code (e.g. GAB); other props keep raw normals.
	var is_actor = model_asset_name.get_file().get_basename().length() == 3
	var mesh = ArrayMesh.new()
	var surface_texture_names = []
	for mesh_block in model.get("meshes", []):
		for submesh in mesh_block.get("submeshes", []):
			if submesh["vertices"].is_empty() or submesh["indices"].is_empty():
				continue
			var normals: PackedVector3Array = submesh["normals"]
			if is_actor:
				var mesh_basis: Basis = submesh["mesh_basis"]
				var transformed_normals = PackedVector3Array()
				transformed_normals.resize(normals.size())
				for i in range(normals.size()):
					transformed_normals[i] = (mesh_basis * normals[i]).normalized()
				normals = transformed_normals
			var surface_arrays = []
			surface_arrays.resize(Mesh.ARRAY_MAX)
			surface_arrays[Mesh.ARRAY_VERTEX] = submesh["vertices"]
			surface_arrays[Mesh.ARRAY_NORMAL] = normals
			surface_arrays[Mesh.ARRAY_TEX_UV] = submesh["uvs"]
			surface_arrays[Mesh.ARRAY_INDEX] = submesh["indices"]
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface_arrays)
			surface_texture_names.append(submesh.get("texture_name", ""))

	if surface_texture_names.is_empty():
		return result

	result = {
		"ok": true,
		"mesh": mesh,
		"surface_texture_names": surface_texture_names,
		"from_cache": false,
	}
	_store_scene_mesh_cache(cache_path, {"mesh": mesh, "surface_texture_names": surface_texture_names, "lights": [], "polygon_count": 0, "vertex_count": 0, "triangle_count": 0})
	return result


# user://gk3_cache/textures_v2 (v2: whole-image key colour fill) so repeat launches skip the per-pixel decode.
func get_cached_texture_image(game_data: Dictionary, asset_name: String) -> Image:
	if asset_name == "":
		return null
	var cache_path = _cache_file_path("textures_v2", asset_name)
	var cached = _load_cached_resource(cache_path)
	if cached is Image:
		return cached
	var data = read_asset(game_data, asset_name)
	if data.is_empty():
		return null
	var image = decode_gk3_texture(data)
	if image != null:
		_store_cached_resource(cache_path, image)
	return image

# Generates (or reuses a cached) normal map for a decoded albedo image.
func get_cached_normal_map_image(asset_name: String, source_image: Image, strength: float = 1.0) -> Image:
	if source_image == null:
		return null
	var cache_path = _cache_file_path("textures_v2", asset_name + "__normal")
	var cached = _load_cached_resource(cache_path)
	if cached is Image:
		return cached
	var normal_image = generate_normal_map_image(source_image, strength)
	if normal_image != null:
		_store_cached_resource(cache_path, normal_image)
	return normal_image

func generate_normal_map_image(source_image: Image, strength: float = 1.0) -> Image:
	if source_image == null:
		return null

	var image = source_image.duplicate()
	if image.get_format() != Image.FORMAT_RGBA8:
		image.convert(Image.FORMAT_RGBA8)

	var width = image.get_width()
	var height = image.get_height()
	if width < 2 or height < 2:
		return null

	var normal_image = Image.create(width, height, false, Image.FORMAT_RGBA8)
	for y in range(height):
		for x in range(width):
			var center = image.get_pixel(x, y)
			if center.a <= 0.001:
				normal_image.set_pixel(x, y, Color(0.5, 0.5, 1.0, 0.0))
				continue

			var h_center = center.get_luminance()
			var h_l = image.get_pixel(max(x - 1, 0), y).get_luminance()
			var h_r = image.get_pixel(min(x + 1, width - 1), y).get_luminance()
			var h_u = image.get_pixel(x, max(y - 1, 0)).get_luminance()
			var h_d = image.get_pixel(x, min(y + 1, height - 1)).get_luminance()
			var h_ul = image.get_pixel(max(x - 1, 0), max(y - 1, 0)).get_luminance()
			var h_ur = image.get_pixel(min(x + 1, width - 1), max(y - 1, 0)).get_luminance()
			var h_dl = image.get_pixel(max(x - 1, 0), min(y + 1, height - 1)).get_luminance()
			var h_dr = image.get_pixel(min(x + 1, width - 1), min(y + 1, height - 1)).get_luminance()

			var dx = ((h_r - h_l) + 0.5 * ((h_ur + h_dr) - (h_ul + h_dl))) * strength
			var dy = ((h_d - h_u) + 0.5 * ((h_dl + h_dr) - (h_ul + h_ur))) * strength
			var detail = abs(h_center - 0.5) * 0.35
			var normal = Vector3(-dx, -dy, 1.0 - detail).normalized()
			normal_image.set_pixel(x, y, Color(normal.x * 0.5 + 0.5, normal.y * 0.5 + 0.5, normal.z * 0.5 + 0.5, center.a))
	return normal_image

func extract_asset(game_data: Dictionary, asset_name: String, output_dir: String) -> bool:
	var entry = find_asset(game_data, asset_name)
	if entry.is_empty() or entry.get("compression", 0) != 0:
		return false
	var output_path = output_dir.path_join(_safe_file_name(entry.get("name", asset_name)))
	if not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(output_dir)):
		if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(output_dir)) != OK:
			return false
	return dump_brn_entry(entry.get("archive_path", ""), entry, output_path)

func inspect_brn_header(brn_path: String) -> void:
	var f = FileAccess.open(brn_path, FileAccess.READ)
	if not f:
		push_error("Cannot open BRN file for inspection: %s" % brn_path)
		return

	var hdr = f.get_buffer(32)
	f.close()
	print("BRN path: %s" % brn_path)
	print("Header hex: %s" % hdr.hex())
	if hdr.size() >= 4:
		print("Magic bytes: %d %d %d %d" % [hdr[0], hdr[1], hdr[2], hdr[3]])
		var magic_bytes = hdr.slice(0, 4)
		var magic_string = magic_bytes.get_string_from_ascii()
		print("Magic string: %s" % magic_string)
	return

func _read_u32_le(data: PackedByteArray, offset: int) -> int:
	if offset < 0 or offset + 4 > data.size():
		return -1
	return data[offset] | (data[offset + 1] << 8) | (data[offset + 2] << 16) | (data[offset + 3] << 24)

func _read_u16_le(data: PackedByteArray, offset: int) -> int:
	if offset < 0 or offset + 2 > data.size():
		return -1
	return data[offset] | (data[offset + 1] << 8)

func decode_gk3_mul(data: PackedByteArray) -> Dictionary:
	var result = {"ok": false, "textures": []}
	if data.size() < 8:
		return result
	var header = data.slice(0, 4).get_string_from_ascii()
	if header != "TLUM":
		return result
	var bitmap_count = _read_u32_le(data, 4)
	if bitmap_count <= 0:
		return result
	var cursor = 8
	var textures = []
	for index in range(bitmap_count):
		if cursor >= data.size():
			break
		var magic = _read_u16_le(data, cursor)
		if magic == 0x3136:
			var width = _read_u16_le(data, cursor + 4)
			var height = _read_u16_le(data, cursor + 6)
			var row_padding = 2 if (width & 1) != 0 else 0
			var expected_size = 8 + height * (width * 2 + row_padding)
			if expected_size > data.size() - cursor:
				break
			var image = Image.create(width, height, false, Image.FORMAT_RGBA8)
			var pixel_cursor = cursor + 8
			for y in range(height):
				for x in range(width):
					var pixel = _read_u16_le(data, pixel_cursor)
					pixel_cursor += 2
					var red = ((pixel >> 11) & 0x1f) / 31.0
					var green = ((pixel >> 5) & 0x3f) / 63.0
					var blue = (pixel & 0x1f) / 31.0
					image.set_pixel(x, y, Color(red, green, blue, 1.0))
				if (width & 1) != 0:
					pixel_cursor += 2
			cursor += expected_size
			textures.append(image)
		elif magic == 0x4D42:
			var dib_header_size = _read_u32_le(data, cursor + 14)
			if dib_header_size <= 0:
				break
			var width = _read_u32_le(data, cursor + 18)
			var height = _read_u32_le(data, cursor + 22)
			if width <= 0 or height <= 0:
				break
			var bits_per_pixel = _read_u16_le(data, cursor + 28)
			var row_size = (((bits_per_pixel * width) + 31) >> 5) * 4
			var bytes_per_pixel = bits_per_pixel >> 3
			var pixel_data_offset = _read_u32_le(data, cursor + 10)
			var image = Image.create(width, height, false, Image.FORMAT_RGBA8)
			var pixel_cursor = cursor + pixel_data_offset
			for y in range(height):
				for x in range(width):
					var offset = pixel_cursor + (height - 1 - y) * row_size + x * bytes_per_pixel
					if offset + 2 >= data.size():
						break
					var red = data[offset + 2] / 255.0
					var green = data[offset + 1] / 255.0
					var blue = data[offset] / 255.0
					image.set_pixel(x, y, Color(red, green, blue, 1.0))
			cursor += max(1, pixel_data_offset + row_size * height)
			textures.append(image)
		else:
			break
	result["ok"] = true
	result["textures"] = textures
	return result

func decode_gk3_texture(data: PackedByteArray) -> Image:
	if data.size() < 8:
		return null

	# GK3's compact texture format starts with the identifiers 0x3136 and 0x4D6E.
	if _read_u16_le(data, 0) != 0x3136 or _read_u16_le(data, 2) != 0x4D6E:
		var fallback = Image.new()
		if fallback.load_bmp_from_buffer(data) == OK:
			return _fix_transparent_edge_rgb(_apply_gk3_chroma_key(fallback))
		if fallback.load_tga_from_buffer(data) == OK:
			return _fix_transparent_edge_rgb(_apply_gk3_chroma_key(fallback))
		if fallback.load_png_from_buffer(data) == OK:
			return _fix_transparent_edge_rgb(_apply_gk3_chroma_key(fallback))
		return null

	var height = _read_u16_le(data, 4)
	var width = _read_u16_le(data, 6)
	if width <= 0 or height <= 0:
		return null

	var row_padding = 2 if (width & 1) != 0 else 0
	var expected_size = 8 + height * (width * 2 + row_padding)
	if expected_size > data.size():
		return null

	# RGB565 -> RGBA8 bytes (each channel rounded like Color.to_rgba32 of c/31,
	# c/63). GK3 uses magenta as the transparent color on alpha-test textures:
	# red and blue > 0.78 (> 24/31), green < 0.4 (< 26/63).
	var pixels := PackedByteArray()
	pixels.resize(width * height * 4)
	var cursor := 8
	var o := 0
	for y in range(height):
		for x in range(width):
			var pixel := data[cursor] | (data[cursor + 1] << 8)
			cursor += 2
			var r5 := (pixel >> 11) & 0x1f
			var g6 := (pixel >> 5) & 0x3f
			var b5 := pixel & 0x1f
			pixels[o] = (r5 * 255 + 15) / 31
			pixels[o + 1] = (g6 * 255 + 31) / 63
			pixels[o + 2] = (b5 * 255 + 15) / 31
			pixels[o + 3] = 0 if r5 > 24 and g6 < 26 and b5 > 24 else 255
			o += 4
		cursor += row_padding
	return _fix_transparent_edge_rgb(Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, pixels))

# The texture's pixels as stored: no chroma key, no edge fixing, alpha 1
# (bitmap fonts need the exact background/marker colors; GK3BitmapFont).
func decode_gk3_texture_raw(data: PackedByteArray) -> Image:
	if data.size() < 8:
		return null
	var image := Image.new()
	if _read_u16_le(data, 0) != 0x3136 or _read_u16_le(data, 2) != 0x4D6E:
		if image.load_bmp_from_buffer(data) != OK and image.load_tga_from_buffer(data) != OK and image.load_png_from_buffer(data) != OK:
			return null
		image.convert(Image.FORMAT_RGB8)
		image.convert(Image.FORMAT_RGBA8)
		return image
	var height = _read_u16_le(data, 4)
	var width = _read_u16_le(data, 6)
	var row_padding = 2 if (width & 1) != 0 else 0
	if width <= 0 or height <= 0 or 8 + height * (width * 2 + row_padding) > data.size():
		return null
	image = Image.create(width, height, false, Image.FORMAT_RGBA8)
	var cursor = 8
	for y in range(height):
		for x in range(width):
			var pixel = _read_u16_le(data, cursor)
			cursor += 2
			image.set_pixel(x, y, Color(((pixel >> 11) & 0x1f) / 31.0, ((pixel >> 5) & 0x3f) / 63.0, (pixel & 0x1f) / 31.0, 1.0))
		cursor += row_padding
	return image

func get_raw_texture_image(game_data: Dictionary, asset_name: String) -> Image:
	if find_asset(game_data, asset_name).is_empty():
		return null
	return decode_gk3_texture_raw(read_asset(game_data, asset_name))

func _apply_gk3_chroma_key(image: Image) -> Image:
	if image == null:
		return null

	if image.get_format() != Image.FORMAT_RGBA8:
		image.convert(Image.FORMAT_RGBA8)

	var width = image.get_width()
	var height = image.get_height()
	for y in range(height):
		for x in range(width):
			var c = image.get_pixel(x, y)
			if c.r > 0.78 and c.g < 0.4 and c.b > 0.78:
				image.set_pixel(x, y, Color(0.0, 0.0, 0.0, 0.0))
	return image

# Gives every transparent (keyed) pixel the colour of the nearest opaque pixels,
# alpha kept 0. Otherwise the key colour (magenta) bleeds into visible edges:
# bilinear filtering, smaller mip levels averaging the interior, and repeat
# wrapping (neighbours across the opposite border, so the fill wraps too).
# Grows outward from the opaque pixels one ring at a time; each new pixel takes
# the average of its already-filled 8 neighbours. No opaque pixel: black.
func _fix_transparent_edge_rgb(image: Image) -> Image:
	if image == null:
		return null
	if image.get_format() != Image.FORMAT_RGBA8:
		image.convert(Image.FORMAT_RGBA8)
	var width := image.get_width()
	var height := image.get_height()
	if width <= 0 or height <= 0 or image.detect_alpha() == Image.ALPHA_NONE:
		return image
	var data := image.get_data()
	var count := width * height
	var filled := PackedByteArray()
	filled.resize(count)
	for i in count:
		if data[i * 4 + 3] > 0:
			filled[i] = 1
	var queued := filled.duplicate()   # filled or already in a frontier
	# First ring: transparent pixels next to an opaque one.
	var frontier := PackedInt32Array()
	var neighbours := PackedInt32Array()
	neighbours.resize(8)
	for i in count:
		if filled[i] == 0:
			_wrapped_neighbours(i, width, height, neighbours)
			for j in neighbours:
				if filled[j] == 1:
					frontier.append(i)
					queued[i] = 1
					break
	if frontier.is_empty():   # nothing opaque
		for i in count:
			data[i * 4] = 0
			data[i * 4 + 1] = 0
			data[i * 4 + 2] = 0
		return Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, data)
	var colours := PackedInt32Array()
	while not frontier.is_empty():
		colours.resize(frontier.size() * 3)
		var next := PackedInt32Array()
		for k in frontier.size():
			var i := frontier[k]
			_wrapped_neighbours(i, width, height, neighbours)
			var r := 0
			var g := 0
			var b := 0
			var n := 0
			for j in neighbours:
				if filled[j] == 1:
					r += data[j * 4]
					g += data[j * 4 + 1]
					b += data[j * 4 + 2]
					n += 1
				elif queued[j] == 0:
					queued[j] = 1
					next.append(j)
			colours[k * 3] = r / n
			colours[k * 3 + 1] = g / n
			colours[k * 3 + 2] = b / n
		for k in frontier.size():
			var i := frontier[k]
			data[i * 4] = colours[k * 3]
			data[i * 4 + 1] = colours[k * 3 + 1]
			data[i * 4 + 2] = colours[k * 3 + 2]
			filled[i] = 1
		frontier = next
	return Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, data)

# The 8 neighbours of pixel i, wrapping at the borders (texture repeat).
func _wrapped_neighbours(i: int, width: int, height: int, out: PackedInt32Array) -> void:
	var x := i % width
	var row := i - x
	var xm := (x - 1 + width) % width
	var xp := (x + 1) % width
	var up := (row - width + width * height) % (width * height)
	var down := (row + width) % (width * height)
	out[0] = up + xm
	out[1] = up + x
	out[2] = up + xp
	out[3] = row + xm
	out[4] = row + xp
	out[5] = down + xm
	out[6] = down + x
	out[7] = down + xp

func _read_fixed_ascii(f: FileAccess, length: int) -> String:
	var bytes = f.get_buffer(length)
	var end = bytes.find(0)
	if end >= 0:
		bytes = bytes.slice(0, end)
	return bytes.get_string_from_ascii()

func _read_length_prefixed_ascii(f: FileAccess) -> String:
	var length = f.get_8()
	if length == 0:
		return ""
	var bytes = f.get_buffer(length)
	return bytes.get_string_from_ascii()

func parse_brn_index(brn_path: String) -> Dictionary:
	var info = {"path": brn_path, "ok": false, "magic": "", "entries": [], "asset_index": {}}

	var f = FileAccess.open(brn_path, FileAccess.READ)
	if not f:
		push_error("Cannot open BRN file: %s" % brn_path)
		return info

	if f.get_length() < 24:
		push_error("BRN file too small: %s" % brn_path)
		f.close()
		return info

	f.seek(0)
	var sig = f.get_buffer(8).get_string_from_ascii()
	if sig == "GK3!Barn":
		info.magic = sig
	else:
		info.magic = "UNKNOWN"

	print("BRN: %s magic: %s" % [brn_path, info.magic])

	if info.magic == "GK3!Barn":
		# Header: three values follow the signature, then the TOC offset.
		f.seek(8)
		f.get_32()
		f.get_32()
		f.get_32()
		var toc_offset = f.get_32()
		var file_size = f.get_length()
		if toc_offset < 24 or toc_offset + 4 > file_size:
			push_error("Invalid Barn TOC offset: %d" % toc_offset)
			f.close()
			return info

		info.toc_offset = toc_offset
		f.seek(toc_offset)
		var toc_count = f.get_32()
		info.toc_count = toc_count
		var toc_end = toc_offset + 4 + toc_count * 28
		if toc_count <= 0 or toc_count > 4096 or toc_end > file_size:
			push_error("Invalid Barn TOC count: %d" % toc_count)
			f.close()
			return info

		var directories = []
		for toc_index in range(toc_count):
			var block_type = f.get_32()
			f.seek(f.get_position() + 16)
			var header_offset = f.get_32()
			var data_offset = f.get_32()
			if block_type == 0x44446972:
				directories.append({"header_offset": header_offset, "data_offset": data_offset})
			elif block_type == 0x44617461:
				info.data_offset = header_offset

		for directory in directories:
			var header_offset = directory.header_offset
			var data_offset = directory.data_offset
			if header_offset < 0 or header_offset + 84 > file_size or data_offset < 0 or data_offset >= file_size:
				continue
			f.seek(header_offset)
			var referenced_barn = _read_fixed_ascii(f, 32)
			f.seek(f.get_position() + 48)
			var asset_count = f.get_32()
			if asset_count > 100000 or data_offset + asset_count * 16 > file_size:
				continue

			f.seek(data_offset)
			for asset_index in range(asset_count):
				var asset_size = f.get_32()
				var asset_offset = f.get_32()
				f.seek(f.get_position() + 5)
				var compression = f.get_8()
				var asset_name = _read_length_prefixed_ascii(f)
				f.get_8()
				if asset_name == "":
					continue

				var absolute_offset = info.get("data_offset", 0) + asset_offset
				var valid_bounds = absolute_offset >= 0 and absolute_offset < file_size and asset_size <= file_size - absolute_offset
				var entry = {
					"name": asset_name,
					"data_offset": absolute_offset,
					"data_size": asset_size,
					"compression": compression if compression != 3 else 0,
					"referenced_barn": referenced_barn,
					"valid_bounds": valid_bounds,
				}
				info.entries.append(entry)
				if referenced_barn == "" and valid_bounds:
					var normalized_name = asset_name.to_lower()
					if not info.asset_index.has(normalized_name):
						info.asset_index[normalized_name] = entry

		info.ok = true
	f.close()
	return info

func list_brn_files(path: String) -> Array:
	var b = []
	var d = DirAccess.open(path)
	if not d:
		return b

	d.list_dir_begin()
	var n = d.get_next()
	while n != "":
		if n.to_lower().ends_with(".brn"):
			b.append(n)
		n = d.get_next()
	d.list_dir_end()

	return b
