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
# records"): 300 records in .data between VA 0x6f1294 and 0x6f5754. Each starts
# with a name pointer and a signature pointer, e.g. "CallSheep" +
# "CallSheep(string sheepFileName, string functionName)"; non-void signatures
# start with the return type ("int GetScore()"). The dword at +12 has bit 0 set
# exactly for the functions gengine marks WAITABLE (hypothesis, checked on a
# sample: CallSheep/WalkTo/StartAnimation/StartVoiceOver/SetTimerSeconds/Call
# set; SetFlag/CutToCameraAngle/GetScore/IsCurrentTime clear).
const SYSFUNC_RECORDS_START_VA := 0x6f1200
const SYSFUNC_RECORDS_END_VA := 0x6f5800

# Returns { name(lowercase): { name, return_type, arg_types: Array[int], waitable } }
# with types 0=void 1=int 2=float 3=string, or {} if the exe can't be read.
static func load_sysfunc_signatures(exe_path: String) -> Dictionary:
	var exe := FileAccess.get_file_as_bytes(exe_path)
	var pe := _parse_pe(exe) if not exe.is_empty() else {}
	if pe.is_empty():
		push_warning("GK3ExeTables: can't read %s" % exe_path)
		return {}
	var start := _va_to_offset(pe, SYSFUNC_RECORDS_START_VA)
	var end := _va_to_offset(pe, SYSFUNC_RECORDS_END_VA)
	if start < 0 or end < 0:
		return {}
	var type_ids := { "void": 0, "int": 1, "float": 2, "string": 3 }
	# Type words are matched case-insensitively and the space after them is
	# optional: the exe has "CallSceneFunction(String parameter)" and
	# "SetBoundaryMap(..., float offsetX, floatOffsetY)".
	var sig_re := RegEx.create_from_string("^(?:((?i:int|float|string)) )?([A-Za-z][A-Za-z0-9_]*)\\(((?:(?i:int|float|string) ?[A-Za-z0-9_]+(?:, )?)*)\\)$")
	var table := {}
	var o := start
	while o + 16 <= end:
		var name := _read_cstring(exe, _va_to_offset(pe, exe.decode_u32(o)), 64)
		if name.is_empty() or not name.is_valid_ascii_identifier():
			o += 4
			continue
		var signature := _read_cstring(exe, _va_to_offset(pe, exe.decode_u32(o + 4)), 200)
		var m := sig_re.search(signature)
		if m == null or m.get_string(2) != name:
			o += 4
			continue
		var arg_types := []
		for arg in m.get_string(3).split(", ", false):
			var lower := arg.to_lower()
			for type_word in ["string", "float", "int"]:
				if lower.begins_with(type_word):
					arg_types.append(type_ids[type_word])
					break
		var return_type: int = type_ids[m.get_string(1).to_lower()] if m.get_string(1) != "" else 0
		table[name.to_lower()] = {
			"name": name,
			"return_type": SYSFUNC_RETURN_OVERRIDES.get(name.to_lower(), return_type),
			"arg_types": arg_types,
			"waitable": (exe.decode_u32(o + 12) & 1) != 0,
		}
		o += 4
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
