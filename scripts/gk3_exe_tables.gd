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

# GK3.exe sits next to the Data folder in the GOG install.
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
