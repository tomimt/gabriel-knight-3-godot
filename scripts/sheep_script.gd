extends RefCounted
class_name SheepScript

# SheepScript — parser for compiled GK3 .shp scripts.
#
# Format (gengine SheepScript.cpp Parse* methods, cross-checked against the
# GK3.exe parser FUN_005a4484):
#   offset 0:  "GK3Sheep" magic (8 bytes)
#   offset 8:  version? (4, skipped)
#   offset 12: header size (4)
#   offset 16: header size duped + contents size (8, skipped)
#   offset 24: section count (4)
#   offset 28: section offsets (4 * count), relative to end of header
#   then each section: 12-byte name + body.
#
# Sections: SysImports, StringConsts, Variables, Functions, Code.
# (SheepImports/SheepExports appear in the binary's section table but are unused
# in shipped scripts; unknown sections are skipped with a warning.)

const MAGIC := "GK3Sheep"
const SECTION_HEADER_SIZE := 12

# value types in the Variables section
const TYPE_INT := 1
const TYPE_FLOAT := 2
const TYPE_STRING := 3

var script_name := ""
var sys_imports: Array = []        # [{name, return_type, arg_types:Array[int]}]
var string_consts := {}            # data offset (int) -> String
var variables: Array = []          # [{name, type:int, int_value, float_value, string_value}]
var functions := {}                # name (String) -> bytecode offset (int)
var bytecode := PackedByteArray()
var source_text := ""               # Sheep source when compiled at runtime (NVC/SIF), for save games


static func is_compiled_sheep(data: PackedByteArray) -> bool:
	return data.size() >= 8 and data.slice(0, 8).get_string_from_ascii() == MAGIC


# Parses compiled .shp data. Returns true on success; on failure returns false
# and pushes an error with the offending section/offset.
func parse(data: PackedByteArray, name: String = "") -> bool:
	_reset()
	script_name = name

	if not is_compiled_sheep(data):
		push_error("SheepScript '%s': missing GK3Sheep magic" % name)
		return false

	if data.size() < 28:
		push_error("SheepScript '%s': truncated header (%d bytes)" % [name, data.size()])
		return false

	var header_size := _read_i32(data, 12)
	var section_count := _read_i32(data, 24)
	if section_count < 0 or section_count > 64:
		push_error("SheepScript '%s': implausible section count %d" % [name, section_count])
		return false

	var offsets := PackedInt32Array()
	offsets.resize(section_count)
	for i in section_count:
		offsets[i] = _read_i32(data, 28 + i * 4)

	var seen_sections := {}
	for i in section_count:
		var section_offset := offsets[i] + header_size
		if section_offset + SECTION_HEADER_SIZE > data.size():
			push_error("SheepScript '%s': section %d out of bounds" % [name, i])
			return false
		var raw_name := data.slice(section_offset, section_offset + SECTION_HEADER_SIZE).get_string_from_ascii()
		var section := ""
		for idx in raw_name.length():
			if raw_name.unicode_at(idx) == 0:
				break
			section += raw_name[idx]
		# The original throws on a duplicate section; treat as fatal for parity.
		if seen_sections.has(section):
			push_error("SheepScript '%s': duplicate section '%s'" % [name, section])
			return false
		seen_sections[section] = true

		var body_offset := section_offset + SECTION_HEADER_SIZE
		match section:
			"SysImports":
				if not _parse_sys_imports(data, body_offset):
					return false
			"StringConsts":
				if not _parse_string_consts(data, body_offset):
					return false
			"Variables":
				if not _parse_variables(data, body_offset):
					return false
			"Functions":
				if not _parse_functions(data, body_offset):
					return false
			"Code":
				if not _parse_code(data, body_offset):
					return false
			_:
				push_warning("SheepScript '%s': unknown section '%s', skipped" % [name, section])
	return true


func get_sys_import(index: int) -> Dictionary:
	if index < 0 or index >= sys_imports.size():
		return {}
	return sys_imports[index]

func get_string_const(offset: int) -> String:
	return string_consts.get(offset, "")

func get_function_offset(function_name: String) -> int:
	return functions.get(function_name, -1)

func get_function_at_offset(offset: int) -> String:
	for fname in functions.keys():
		if functions[fname] == offset:
			return fname
	return ""


# ---- Section parsers ----

func _parse_sys_imports(data: PackedByteArray, offset: int) -> bool:
	# body: header dupes (12) + count + count*4 offsets + entries
	var count := _read_i32(data, offset + 12)
	if count < 0 or count > 1024:
		push_error("SheepScript '%s': implausible SysImports count %d" % [script_name, count])
		return false
	var pos := offset + 16 + count * 4
	for i in count:
		var func_name := _read_name(data, pos)
		pos += 2 + _read_u16(data, pos) + 1
		var return_type := _read_i8(data, pos)
		pos += 1
		var arg_count := _read_i8(data, pos)
		pos += 1
		var arg_types := []
		for j in arg_count:
			arg_types.append(_read_i8(data, pos))
			pos += 1
		sys_imports.append({
			"name": func_name,
			"return_type": return_type,   # 0=void 1=int 2=float 3=string
			"arg_types": arg_types,
		})
	return true

func _parse_string_consts(data: PackedByteArray, offset: int) -> bool:
	# body: header dupes (8) + content size + count + count*4 offsets + data
	var content_size := _read_i32(data, offset + 8)
	var count := _read_i32(data, offset + 12)
	if count < 0 or count > 65536:
		push_error("SheepScript '%s': implausible StringConsts count %d" % [script_name, count])
		return false
	var offsets := PackedInt32Array()
	offsets.resize(count)
	for i in count:
		offsets[i] = _read_i32(data, offset + 16 + i * 4)
	var data_base := offset + 16 + count * 4
	for i in count:
		var start := data_base + offsets[i]
		var end := data_base + (offsets[i + 1] if i < count - 1 else content_size)
		if start > end or end > data.size():
			push_error("SheepScript '%s': string const %d out of bounds" % [script_name, i])
			return false
		string_consts[offsets[i]] = data.slice(start, end).get_string_from_ascii()
	return true

func _parse_variables(data: PackedByteArray, offset: int) -> bool:
	# body: header dupes (12) + count + count*4 offsets + entries
	var count := _read_i32(data, offset + 12)
	if count < 0 or count > 65536:
		push_error("SheepScript '%s': implausible Variables count %d" % [script_name, count])
		return false
	var pos := offset + 16 + count * 4
	for i in count:
		var var_name := _read_name(data, pos)
		pos += 2 + _read_u16(data, pos) + 1
		var type := _read_i32(data, pos)
		pos += 4
		var entry := { "name": var_name, "type": type, "int_value": 0, "float_value": 0.0, "string_value": "" }
		match type:
			TYPE_INT:
				entry.int_value = _read_i32(data, pos)
				pos += 4
			TYPE_FLOAT:
				entry.float_value = _read_f32(data, pos)
				pos += 4
			TYPE_STRING:
				pos += 4  # unknown int; string defaults to empty (gengine: stringValue = nullptr)
			_:
				push_error("SheepScript '%s': unknown variable type %d for '%s'" % [script_name, type, var_name])
				return false
		variables.append(entry)
	return true

func _parse_functions(data: PackedByteArray, offset: int) -> bool:
	# body: header dupes (12) + count + count*4 offsets + entries
	var count := _read_i32(data, offset + 12)
	if count < 0 or count > 65536:
		push_error("SheepScript '%s': implausible Functions count %d" % [script_name, count])
		return false
	var pos := offset + 16 + count * 4
	for i in count:
		var func_name := _read_name(data, pos)
		pos += 2 + _read_u16(data, pos) + 1
		pos += 2  # unknown
		var code_offset := _read_i32(data, pos)
		pos += 4
		functions[func_name] = code_offset
	return true

func _parse_code(data: PackedByteArray, offset: int) -> bool:
	# body: header dupes (8) + bytecode size + section count (==1) + offset + bytes
	var byte_size := _read_i32(data, offset + 8)
	var code_content_count := _read_i32(data, offset + 12)
	if code_content_count != 1:
		push_error("SheepScript '%s': expected one Code block, got %d" % [script_name, code_content_count])
		return false
	var data_start := offset + 16 + 4
	if data_start + byte_size > data.size():
		push_error("SheepScript '%s': Code section out of bounds (%d > %d)" % [script_name, data_start + byte_size, data.size()])
		return false
	bytecode = data.slice(data_start, data_start + byte_size)
	return true


# ---- Primitive readers (little-endian, matching gengine BinaryReader) ----

func _read_i32(data: PackedByteArray, pos: int) -> int:
	if pos + 4 > data.size():
		return 0
	return data.decode_s32(pos)

# Length-prefixed name: u16 length (NOT counting the terminator), the bytes, then
# a null terminator that the caller must also skip. gengine: ReadString16 + Skip(1).
func _read_name(data: PackedByteArray, pos: int) -> String:
	var name_len := _read_u16(data, pos)
	if pos + 2 + name_len > data.size():
		return ""
	return data.slice(pos + 2, pos + 2 + name_len).get_string_from_ascii()

func _read_u16(data: PackedByteArray, pos: int) -> int:
	if pos + 2 > data.size():
		return 0
	return data.decode_u16(pos)

func _read_i16(data: PackedByteArray, pos: int) -> int:
	if pos + 2 > data.size():
		return 0
	return data.decode_s16(pos)

func _read_i8(data: PackedByteArray, pos: int) -> int:
	if pos + 1 > data.size():
		return 0
	return data.decode_s8(pos)

func _read_f32(data: PackedByteArray, pos: int) -> float:
	if pos + 4 > data.size():
		return 0.0
	return data.decode_float(pos)

func _reset() -> void:
	sys_imports.clear()
	string_consts.clear()
	variables.clear()
	functions.clear()
	bytecode = PackedByteArray()
