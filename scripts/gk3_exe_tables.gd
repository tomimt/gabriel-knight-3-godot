extends RefCounted
class_name GK3ExeTables

# GK3ExeTables — reads game-logic tables that GK3 hard-codes in GK3.exe instead of
# shipping as data files. Read at runtime from the user's own install; nothing is
# copied into this repo.
#
# Score table (evidence: docs/reverse-engineering/gk3-game-logic-analysis.md,
# "Score event table"; GOG build GK3.exe, 3,231,795 bytes, 1999-10-26):
#   - 385 char* label pointers at VA 0x6f0c14 (.data), e.g. "e_110a_r25_tape"
#   - 385 int32 point values at VA 0x685f40 (.rdata), parallel to the labels
#   - points sum to 978 (some events are mutually exclusive; max score is 965)
# The result is validated (count, "e_" prefixes, 1..100 points), so a different
# exe build yields an empty table instead of garbage.

const SCORE_LABELS_VA := 0x6f0c14
const SCORE_POINTS_VA := 0x685f40
const SCORE_COUNT := 385


# Returns { label(lowercase): points } or {} if the exe can't be read/validated.
static func load_score_table(exe_path: String) -> Dictionary:
	var exe := FileAccess.get_file_as_bytes(exe_path)
	if exe.is_empty():
		push_warning("GK3ExeTables: can't read %s" % exe_path)
		return {}
	var pe := _parse_pe(exe)
	if pe.is_empty():
		push_warning("GK3ExeTables: %s is not a PE32 image" % exe_path)
		return {}
	var labels_off := _va_to_offset(pe, SCORE_LABELS_VA)
	var points_off := _va_to_offset(pe, SCORE_POINTS_VA)
	if labels_off < 0 or points_off < 0 \
			or labels_off + SCORE_COUNT * 4 > exe.size() or points_off + SCORE_COUNT * 4 > exe.size():
		push_warning("GK3ExeTables: score table addresses not mapped in %s (different build?)" % exe_path)
		return {}
	var table := {}
	for i in SCORE_COUNT:
		var label := _read_cstring(exe, _va_to_offset(pe, exe.decode_u32(labels_off + i * 4)))
		var points := exe.decode_s32(points_off + i * 4)
		if not label.begins_with("e_") or points < 1 or points > 100:
			push_warning("GK3ExeTables: score table entry %d invalid ('%s' = %d); unsupported GK3.exe build?" % [i, label, points])
			return {}
		table[label.to_lower()] = points
	return table

# SysFunc registration records (evidence: analysis doc, "SysFunc registration
# records"; layout confirmed in the CallSys handler FUN_005a25ab). The table
# pointer at VA 0x6f5770 (read by FUN_005a18cc) points at 455 variable-length
# records:
#   +0x00 name length   +0x04 char* name   +0x08 char* signature   +0x0c thunk
#   +0x10 flags: bit 0 waitable, bit 1 thread context, bit 2 preload-aware
#   +0x14 availability: 2 = stripped (no thunk; the VM pushes 0 without calling)
#   +0x18 return type   +0x1c argc   +0x20 argc arg types; the record is padded
#   to 8 bytes (32 + 4 * argc, rounded up). Types: 0 void, 1 int, 2 float, 3 string.
# The types come from the record fields, not the signature text: four signatures
# name another function (GlanceX's reads "Glance(...)", ShowModelGroup's
# "ShowModel(...)", QuitGame's "QuitApp()", SaveTextureX's "SaveTexture(...)").
const SYSFUNC_TABLE_PTR_VA := 0x6f5770
const SYSFUNC_RECORD_COUNT := 455
const SYSFUNC_STRIPPED := 2

# Returns { name(lowercase): { name, return_type, arg_types: Array[int], waitable,
# stripped } } for every record, or {} if the exe can't be read or the table
# doesn't look right.
static func load_sysfunc_signatures(exe_path: String) -> Dictionary:
	var exe := FileAccess.get_file_as_bytes(exe_path)
	var pe := _parse_pe(exe) if not exe.is_empty() else {}
	if pe.is_empty():
		push_warning("GK3ExeTables: can't read %s" % exe_path)
		return {}
	var ptr := _va_to_offset(pe, SYSFUNC_TABLE_PTR_VA)
	var o := _va_to_offset(pe, exe.decode_u32(ptr)) if ptr >= 0 and ptr + 4 <= exe.size() else -1
	var table := {}
	while o >= 0 and o + 0x28 <= exe.size():
		var name_length := exe.decode_u32(o)
		var name := _read_cstring(exe, _va_to_offset(pe, exe.decode_u32(o + 4)), 64)
		if name_length == 0 or name.length() != name_length or not name.is_valid_ascii_identifier():
			break
		var argc := exe.decode_u32(o + 0x1c)
		var return_type := exe.decode_u32(o + 0x18)
		if argc > 16 or return_type > 3:
			break
		var arg_types := []
		for i in argc:
			arg_types.append(exe.decode_u32(o + 0x20 + i * 4))
		table[name.to_lower()] = {
			"name": name,
			"return_type": SYSFUNC_RETURN_OVERRIDES.get(name.to_lower(), return_type),
			"arg_types": arg_types,
			"waitable": (exe.decode_u32(o + 0x10) & 1) != 0,
			"stripped": exe.decode_u32(o + 0x14) == SYSFUNC_STRIPPED,
		}
		o += 0x20 + 4 * (argc + (argc & 1))
	if table.size() != SYSFUNC_RECORD_COUNT:
		push_warning("GK3ExeTables: sysfunc table has %d records, expected %d (different GK3.exe build?)" % [table.size(), SYSFUNC_RECORD_COUNT])
		if table.size() < 100:
			return {}
	return table

# Records whose exe signature says void although shipped data uses the result.
# IsActiveInvItem: CHU_ALL.NVC [LOGIC] compares it with == 0; gengine registers
# it as int (SheepAPI_Inventory.cpp).
const SYSFUNC_RETURN_OVERRIDES := { "isactiveinvitem": 1 }

# GK3.exe sits next to the Data folder in the GOG install.
# Flag names (evidence: analysis doc, "Sidney Search"): the exe's flag lookup
# (FUN_00490df2) searches 187 char* names at VA 0x6ee8f0; entry 0 is "Unknown"
# and flag n is entry n + 1 (e.g. 0x40 = SeenLHRoomSwitch).
const FLAG_NAMES_VA := 0x6ee8f0
const FLAG_NAME_COUNT := 187

# Returns the flag names (lowercase, flag index order) or [] if unreadable.
static func load_flag_names(exe_path: String) -> PackedStringArray:
	var exe := FileAccess.get_file_as_bytes(exe_path)
	if exe.is_empty():
		return PackedStringArray()
	var pe := _parse_pe(exe)
	if pe.is_empty():
		return PackedStringArray()
	var table := _va_to_offset(pe, FLAG_NAMES_VA)
	if table < 0 or table + FLAG_NAME_COUNT * 4 > exe.size():
		return PackedStringArray()
	if _read_cstring(exe, _va_to_offset(pe, exe.decode_u32(table))) != "Unknown":
		push_warning("GK3ExeTables: flag name table not found (different GK3.exe build?)")
		return PackedStringArray()
	var names := PackedStringArray()
	for i in range(1, FLAG_NAME_COUNT):
		names.append(_read_cstring(exe, _va_to_offset(pe, exe.decode_u32(table + i * 4))).to_lower())
	return names

# Location and actor names the LocTime sysfuncs accept (analysis doc, "Location
# and actor name validation"):
# - Location lookup FUN_004afb34 -> FUN_0052362c: a case-insensitive linear
#   search of 84 char* codes at VA 0x6f5f24. Entry 0 is "non". The found index is
#   the location id, so index 0 ("non") counts as invalid.
# - Actor lookup FUN_004af976 -> FUN_00490eb4:
#   - FUN_004d8a48 maps the name to a noun id. It binary-searches 0x552 sorted
#     char* nouns at VA 0x6ef254, case-insensitively; noun id = index + 1.
#     "LADY HOWARD" (with a space) is an alias for noun 0x293.
#   - FUN_00490ee9 then finds that noun id among 34 ints at VA 0x6eec9c.
#     Entry 0 is noun 0, so it can't match.
# The noun table is sorted, so a set lookup gives the same answer as the binary search.
const LOCATION_CODES_VA := 0x6f5f24
const LOCATION_CODE_COUNT := 0x54
const NOUN_NAMES_VA := 0x6ef254
const NOUN_NAME_COUNT := 0x552
const ACTOR_NOUN_IDS_VA := 0x6eec9c
const ACTOR_NOUN_ID_COUNT := 0x22
const LADY_HOWARD_ALIAS := "lady howard"
const LADY_HOWARD_NOUN := 0x293
# Timeblock codes ("110a" ...), 0x12 char* at VA 0x6f5e94; entry 0 is "" (FUN_0052358e,
# used by the MiniConsole's location/time parser FUN_004afbcf).
const TIMEBLOCK_CODES_VA := 0x6f5e94
const TIMEBLOCK_CODE_COUNT := 0x12

# Returns { "locations": { lowercase code: location id (1..83) },
# "actors": { lowercase name: actor index (1..33) },
# "timeblocks": { lowercase code: timeblock id (1..17) } }, or {} if the tables
# can't be read or don't match the expected layout.
static func load_name_tables(exe_path: String) -> Dictionary:
	var exe := FileAccess.get_file_as_bytes(exe_path)
	if exe.is_empty():
		return {}
	var pe := _parse_pe(exe)
	if pe.is_empty():
		return {}
	var locs := _va_to_offset(pe, LOCATION_CODES_VA)
	var nouns := _va_to_offset(pe, NOUN_NAMES_VA)
	var ids := _va_to_offset(pe, ACTOR_NOUN_IDS_VA)
	if locs < 0 or nouns < 0 or ids < 0 or locs + LOCATION_CODE_COUNT * 4 > exe.size() \
			or nouns + NOUN_NAME_COUNT * 4 > exe.size() or ids + ACTOR_NOUN_ID_COUNT * 4 > exe.size():
		return {}
	if _read_cstring(exe, _va_to_offset(pe, exe.decode_u32(locs))) != "non" or exe.decode_u32(ids) != 0:
		push_warning("GK3ExeTables: location/actor tables not found (different GK3.exe build?)")
		return {}
	var locations := {}
	for i in range(1, LOCATION_CODE_COUNT):
		var code := _read_cstring(exe, _va_to_offset(pe, exe.decode_u32(locs + i * 4))).to_lower()
		if not locations.has(code):   # linear search: the first match wins
			locations[code] = i
	var actors := {}
	for i in range(1, ACTOR_NOUN_ID_COUNT):
		var noun_id := exe.decode_u32(ids + i * 4)
		if noun_id < 1 or noun_id > NOUN_NAME_COUNT:
			continue
		var noun := _read_cstring(exe, _va_to_offset(pe, exe.decode_u32(nouns + (noun_id - 1) * 4))).to_lower()
		if not actors.has(noun):
			actors[noun] = i
		if noun_id == LADY_HOWARD_NOUN:
			actors[LADY_HOWARD_ALIAS] = i
	var timeblocks := {}
	var tbs := _va_to_offset(pe, TIMEBLOCK_CODES_VA)
	if tbs >= 0 and tbs + TIMEBLOCK_CODE_COUNT * 4 <= exe.size() 			and _read_cstring(exe, _va_to_offset(pe, exe.decode_u32(tbs))) == "":
		for i in range(1, TIMEBLOCK_CODE_COUNT):
			var code := _read_cstring(exe, _va_to_offset(pe, exe.decode_u32(tbs + i * 4))).to_lower()
			if code != "" and not timeblocks.has(code):
				timeblocks[code] = i
	if locations.is_empty() or actors.is_empty():
		return {}
	return { "locations": locations, "actors": actors, "timeblocks": timeblocks }

# CS2 laser heads (LaserScene init, FUN_004c2912): five head positions, three
# floats each, at VA 0x6eef6c. All five share one height, which is used as a
# sanity check against other exe builds.
const LASER_HEADS_VA := 0x6eef6c

# Returns the five head positions (GK3 world space) or [] if unreadable.
static func load_laser_heads(exe_path: String) -> Array:
	var exe := FileAccess.get_file_as_bytes(exe_path)
	if exe.is_empty():
		return []
	var pe := _parse_pe(exe)
	var table := _va_to_offset(pe, LASER_HEADS_VA) if not pe.is_empty() else -1
	if table < 0 or table + 60 > exe.size():
		return []
	var heads := []
	for i in 5:
		var o := table + i * 12
		heads.append(Vector3(exe.decode_float(o), exe.decode_float(o + 4), exe.decode_float(o + 8)))
	for h: Vector3 in heads:
		if not is_equal_approx(h.y, (heads[0] as Vector3).y) or h.length() < 50.0 or h.length() > 500.0:
			push_warning("GK3ExeTables: laser head table not found (different GK3.exe build?)")
			return []
	return heads

# TE1 chessboard (ChessScene, FUN_00456ac7 / FUN_00456f39): 64 ints at VA
# 0x6ee23c, index row * 8 + column: 0 plain, 2 sword (16 of them), 3 skull.
const CHESS_BOARD_VA := 0x6ee23c

# Returns the 64 tile kinds or [] if unreadable.
static func load_chess_board(exe_path: String) -> Array:
	var exe := FileAccess.get_file_as_bytes(exe_path)
	if exe.is_empty():
		return []
	var pe := _parse_pe(exe)
	var table := _va_to_offset(pe, CHESS_BOARD_VA) if not pe.is_empty() else -1
	if table < 0 or table + 256 > exe.size():
		return []
	var board := []
	for i in 64:
		board.append(exe.decode_u32(table + i * 4))
	if board.count(2) != 16 or board.any(func(v: int) -> bool: return v > 3):
		push_warning("GK3ExeTables: chessboard table not found (different GK3.exe build?)")
		return []
	return board

# TE5 bridge squares (BridgeScene, FUN_004463d0): nine positions, three floats
# each, at VA 0x6ec920, the translations for te5sq01..09. They all lie on the
# floor (y = 0), which is used as a sanity check against other exe builds.
const BRIDGE_SQUARES_VA := 0x6ec920

# Returns the nine square positions (GK3 world space) or [] if unreadable.
static func load_bridge_squares(exe_path: String) -> Array:
	var exe := FileAccess.get_file_as_bytes(exe_path)
	if exe.is_empty():
		return []
	var pe := _parse_pe(exe)
	var table := _va_to_offset(pe, BRIDGE_SQUARES_VA) if not pe.is_empty() else -1
	if table < 0 or table + 108 > exe.size():
		return []
	var squares := []
	for i in 9:
		var o := table + i * 12
		var p := Vector3(exe.decode_float(o), exe.decode_float(o + 4), exe.decode_float(o + 8))
		if p.y != 0.0 or p.length() < 10.0 or p.length() > 1000.0:
			push_warning("GK3ExeTables: bridge square table not found (different GK3.exe build?)")
			return []
		squares.append(p)
	return squares

static func exe_path_for_data_dir(data_dir: String) -> String:
	return data_dir.trim_suffix("/").trim_suffix("\\").get_base_dir().path_join("GK3.exe")


static func _parse_pe(exe: PackedByteArray) -> Dictionary:
	if exe.size() < 0x40 or exe[0] != 0x4D or exe[1] != 0x5A:  # "MZ"
		return {}
	var pe := exe.decode_u32(0x3C)
	if pe + 24 > exe.size() or exe.decode_u32(pe) != 0x00004550:  # "PE\0\0"
		return {}
	var section_count := exe.decode_u16(pe + 6)
	var optional_size := exe.decode_u16(pe + 20)
	var image_base := exe.decode_u32(pe + 24 + 28)
	var sections := []
	for i in section_count:
		var o := pe + 24 + optional_size + i * 40
		if o + 40 > exe.size():
			return {}
		sections.append({
			"va": exe.decode_u32(o + 12),
			"raw_size": exe.decode_u32(o + 16),
			"raw_ptr": exe.decode_u32(o + 20),
		})
	return { "image_base": image_base, "sections": sections }

static func _va_to_offset(pe: Dictionary, va: int) -> int:
	var rva: int = va - int(pe.image_base)
	for s: Dictionary in pe.sections:
		if rva >= int(s.va) and rva < int(s.va) + int(s.raw_size):
			return int(s.raw_ptr) + rva - int(s.va)
	return -1

static func _read_cstring(exe: PackedByteArray, offset: int, max_len := 128) -> String:
	if offset < 0 or offset >= exe.size():
		return ""
	var end := offset
	while end < exe.size() and end - offset < max_len and exe[end] != 0:
		end += 1
	return exe.slice(offset, end).get_string_from_ascii()
