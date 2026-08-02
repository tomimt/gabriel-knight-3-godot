extends Node

# Simple GK3 data loader + basic BRN index and file list support.
var lzo_helper_path = ""

func _ready():
	print("AssetLoader ready")

func set_lzo_helper_path(path: String) -> void:
	lzo_helper_path = path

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

func find_asset(game_data: Dictionary, asset_name: String) -> Dictionary:
	var wanted = asset_name.to_lower()
	var archives = game_data.get("brn", {})
	for archive_name in _archive_priority():
		if not archives.has(archive_name):
			continue
		for entry in archives[archive_name].get("entries", []):
			if entry.get("referenced_barn", "") != "":
				continue
			if entry.get("name", "").to_lower() == wanted and entry.get("valid_bounds", false):
				var result = entry.duplicate()
				result["archive_name"] = archive_name
				result["archive_path"] = archives[archive_name].get("path", "")
				return result
	if not wanted.contains("."):
		for extension in [".bmp", ".act", ".anm", ".gas", ".mul", ".bsp"]:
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

func decode_gk3_scene_asset(data: PackedByteArray) -> Dictionary:
	var result = {"ok": false, "bsp": "", "skybox": {}}
	if data.is_empty():
		return result
	var section = ""
	for raw_line in data.get_string_from_utf8().split("\n"):
		var line = raw_line.strip_edges()
		if line == "" or line.begins_with(";") or line.begins_with("#"):
			continue
		if line.begins_with("[") and line.ends_with("]"):
			section = line.substr(1, line.length() - 2).strip_edges().to_lower()
			continue
		var separator = line.find("=")
		if separator < 0:
			continue
		var key = line.substr(0, separator).strip_edges().to_lower()
		var value = line.substr(separator + 1).strip_edges().trim_prefix("\"").trim_suffix("\"")
		if section == "" and key == "bsp":
			result["bsp"] = value
		elif section == "skybox" and key != "azimuth":
			result["skybox"][key] = value
	result["ok"] = true
	return result

func decode_gk3_sif(data: PackedByteArray) -> Dictionary:
	var result = {"ok": false, "scene": "", "ambient": [], "actors": [], "models": [], "positions": {}, "cameras": []}
	if data.is_empty():
		return result

	var text = data.get_string_from_utf8()
	var lines = text.split("\n")
	var section = ""
	var current_record = {}
	var current_section_name = ""

	for raw_line in lines:
		var line = raw_line.strip_edges()
		if line == "" or line.begins_with(";") or line.begins_with("#"):
			continue
		if line.begins_with("[") and line.ends_with("]"):
			section = line.substr(1, line.length() - 2).strip_edges().to_lower()
			current_section_name = section
			continue

		var separator = line.find("=")
		if separator < 0:
			continue
		var key = line.substr(0, separator).strip_edges().to_lower()
		var value = _strip_gk3_sif_quotes(line.substr(separator + 1).strip_edges())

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
				result["positions"][position_label] = _parse_gk3_sif_vector3_text(record["pos"])
		elif section == "cameras":
			var record = _parse_gk3_sif_record(line)
			if record.is_empty():
				continue
			var camera_name = record.get("label", record.get("name", ""))
			if camera_name != "" and record.has("pos"):
				result["cameras"].append({"name": camera_name, "pos": _parse_gk3_sif_vector3_text(record["pos"]), "angle": record.get("angle", "")})
		elif section == "ambient":
			var ambient_name = line.split("=", false, 1)[0].strip_edges()
			if ambient_name != "":
				result["ambient"].append(ambient_name)
		elif section == "inspect_cameras" or section == "room_cameras":
			var record = _parse_gk3_sif_record(line)
			if record.is_empty():
				continue
			var camera_name = record.get("label", record.get("name", ""))
			if camera_name == "":
				camera_name = record.get("noun", "")
			if camera_name != "" and record.has("pos"):
				result["cameras"].append({"name": camera_name, "pos": _parse_gk3_sif_vector3_text(record["pos"]), "angle": record.get("angle", "")})
		else:
			var separator2 = line.find("=")
			if separator2 >= 0 and line.substr(0, separator2).strip_edges().to_lower() == "scene":
				result["scene"] = _strip_gk3_sif_quotes(line.substr(separator2 + 1).strip_edges())

	result["ok"] = true
	return result

func _parse_gk3_sif_record(line: String) -> Dictionary:
	var record = {}
	var regex = RegEx.new()
	regex.compile("([A-Za-z0-9_.\\-]+)\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s]+)")
	var matches = regex.search_all(line)
	for match in matches:
		var token_key = match.get_string(1).strip_edges().to_lower()
		var token_value = _strip_gk3_sif_quotes(match.get_string(2).strip_edges())
		record[token_key] = token_value

	if record.is_empty():
		var bare = line.strip_edges()
		if bare != "":
			record["label"] = bare.trim_suffix(":")
			record["name"] = bare.trim_suffix(":")

	return record

func _strip_gk3_sif_quotes(value: String) -> String:
	var cleaned = value.strip_edges()
	if cleaned.length() >= 2 and ((cleaned.begins_with("\"") and cleaned.ends_with("\"")) or (cleaned.begins_with("'") and cleaned.ends_with("'"))):
		return cleaned.substr(1, cleaned.length() - 2)
	return cleaned

func _parse_gk3_sif_bool(value: String) -> bool:
	var cleaned = _strip_gk3_sif_quotes(value).to_lower()
	return cleaned in ["1", "true", "yes", "on"]

func _parse_gk3_sif_vector3_text(value: String) -> Vector3:
	var cleaned = _strip_gk3_sif_quotes(value).strip_edges().trim_prefix("(").trim_suffix(")")
	var parts = cleaned.split(",")
	if parts.size() < 3:
		return Vector3.ZERO
	return Vector3(float(parts[0].strip_edges()), float(parts[1].strip_edges()), float(parts[2].strip_edges()))

func decode_gk3_soundtrack(data: PackedByteArray) -> Dictionary:
	var result = {"ok": false, "sounds": [], "type": "Music"}
	if data.is_empty():
		return result
	var section = ""
	for raw_line in data.get_string_from_utf8().split("\n"):
		var line = raw_line.strip_edges()
		if line == "" or line.begins_with(";") or line.begins_with("#"):
			continue
		if line.begins_with("[") and line.ends_with("]"):
			section = line.substr(1, line.length() - 2).strip_edges().to_lower()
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

func read_asset(game_data: Dictionary, asset_name: String, max_bytes: int = 0) -> PackedByteArray:
	var entry = find_asset(game_data, asset_name)
	if entry.is_empty():
		push_error("GK3 asset not found: %s" % asset_name)
		return PackedByteArray()
	if entry.get("compression", 0) == 2:
		return _read_lzo_asset(entry, asset_name)
	if entry.get("compression", 0) != 0:
		push_error("Compressed GK3 asset requires a decompressor: %s (type %d)" % [asset_name, entry.get("compression", 0)])
		return PackedByteArray()
	var read_limit = entry.get("data_size", 0)
	if max_bytes > 0:
		read_limit = min(read_limit, max_bytes)
	return parse_brn_entry_data(entry.get("archive_path", ""), entry, read_limit)

func _read_lzo_asset(entry: Dictionary, asset_name: String) -> PackedByteArray:
	if lzo_helper_path == "" or not FileAccess.file_exists(lzo_helper_path):
		push_error("LZO helper is not configured or missing: %s" % lzo_helper_path)
		return PackedByteArray()
	var output_path = ProjectSettings.globalize_path("user://gk3_extract").path_join(_safe_file_name(asset_name) + ".decoded")
	var output_dir = output_path.get_base_dir()
	if not DirAccess.dir_exists_absolute(output_dir):
		if DirAccess.make_dir_recursive_absolute(output_dir) != OK:
			return PackedByteArray()
	var arguments = PackedStringArray([
		entry.get("archive_path", ""),
		str(entry.get("data_offset", 0)),
		str(entry.get("data_size", 0)),
		output_path,
	])
	var output = []
	var exit_code = OS.execute(lzo_helper_path, arguments, output, true)
	if exit_code != 0 or not FileAccess.file_exists(output_path):
		push_error("LZO helper failed for %s with exit code %d" % [asset_name, exit_code])
		return PackedByteArray()
	var file = FileAccess.open(output_path, FileAccess.READ)
	if not file:
		return PackedByteArray()
	var data = file.get_buffer(file.get_length())
	file.close()
	DirAccess.remove_absolute(output_path)
	return data

func decode_gk3_bsp(data: PackedByteArray) -> Dictionary:
	var result = {"ok": false, "vertices": PackedVector3Array(), "uvs": PackedVector2Array(), "indices": PackedInt32Array(), "surface_indices": {}, "surface_names": [], "lights": [], "polygon_count": 0}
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

	cursor += name_count * 32
	var surface_names = []
	for surface_index in range(surface_count):
		cursor += 4
		if cursor + 32 > data.size():
			return result
		surface_names.append(data.slice(cursor, cursor + 32).get_string_from_ascii())
		cursor += 32 + 8 + 8 + 4 + 4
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
		uv.x = 1.0 - uv.x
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
	for polygon in polygon_records:
		var start = polygon.offset
		var count = polygon.count
		if start < 0 or count < 3 or start + count > source_indices.size():
			continue
		for fan_index in range(1, count - 1):
			triangle_indices.append(source_indices[start])
			triangle_indices.append(source_indices[start + fan_index + 1])
			triangle_indices.append(source_indices[start + fan_index])
			if not surface_indices.has(polygon.surface):
				surface_indices[polygon.surface] = PackedInt32Array()
			var surface_triangles = surface_indices[polygon.surface]
			surface_triangles.append(source_indices[start])
			surface_triangles.append(source_indices[start + fan_index + 1])
			surface_triangles.append(source_indices[start + fan_index])
			surface_indices[polygon.surface] = surface_triangles

	result["ok"] = true
	result["root_node"] = root_node
	result["other_index_count"] = other_index_count
	result["vertices"] = vertices
	result["uvs"] = uvs
	result["indices"] = triangle_indices
	result["surface_indices"] = surface_indices
	result["surface_names"] = surface_names
	result["light_count"] = result["lights"].size()
	result["polygon_count"] = polygon_count
	return result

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
		var magic_string = magic_bytes.get_string_from_utf8()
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

func decode_gk3_texture(data: PackedByteArray) -> Image:
	if data.size() < 8:
		return null

	# GK3's compact texture format starts with the identifiers 0x3136 and 0x4D6E.
	if _read_u16_le(data, 0) != 0x3136 or _read_u16_le(data, 2) != 0x4D6E:
		return null

	var height = _read_u16_le(data, 4)
	var width = _read_u16_le(data, 6)
	if width <= 0 or height <= 0:
		return null

	var row_padding = 2 if (width & 1) != 0 else 0
	var expected_size = 8 + height * (width * 2 + row_padding)
	if expected_size > data.size():
		return null

	var image = Image.create(width, height, false, Image.FORMAT_RGBA8)
	var cursor = 8
	for y in range(height):
		for x in range(width):
			var pixel = _read_u16_le(data, cursor)
			cursor += 2
			var red = ((pixel >> 11) & 0x1f) / 31.0
			var green = ((pixel >> 5) & 0x3f) / 63.0
			var blue = (pixel & 0x1f) / 31.0
			# GK3 uses magenta as the transparent color on alpha-test textures.
			var alpha = 0.0 if red > 0.78 and green < 0.4 and blue > 0.78 else 1.0
			image.set_pixel(x, y, Color(red, green, blue, alpha))
		cursor += row_padding
	return image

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
	var info = {"path": brn_path, "ok": false, "magic": "", "entries": []}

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
				info.entries.append({
					"name": asset_name,
					"data_offset": absolute_offset,
					"data_size": asset_size,
					"compression": compression if compression != 3 else 0,
					"referenced_barn": referenced_barn,
					"valid_bounds": valid_bounds,
				})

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
