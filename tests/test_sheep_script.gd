extends SceneTree

# Standalone checks for scripts/sheep_script.gd.
# Run with: godot --headless --path <project> --script res://tests/test_sheep_script.gd

var _failures := 0
var _checks := 0

func _init() -> void:
	_run()
	print("sheep_script tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)


# Builds a minimal compiled .shp blob matching the gengine writer layout.
func _build_shp(with_code := true) -> PackedByteArray:
	var out := PackedByteArray()
	out.append_array("GK3Sheep".to_ascii_buffer())
	out.append_array(_i32(1))            # version?
	out.append_array(_i32(0))            # header size placeholder (filled below)
	out.append_array(_i32(0))            # header size duped
	out.append_array(_i32(0))            # contents size (unused by parser)
	out.append_array(_i32(0))            # section count placeholder (filled below)

	# Header = 24 bytes of fixed fields + count (4) + count*4 offsets. The parser
	# adds header_size to each section offset, so offsets are relative to header end.
	var sections := ["SysImports", "StringConsts", "Variables", "Functions"]
	if with_code:
		sections.append("Code")
	var header_size := 28 + 4 * sections.size()
	out.encode_s32(12, header_size)
	out.encode_s32(16, header_size)
	out.encode_s32(24, sections.size())
	var offsets := PackedInt32Array()
	var bodies := []
	var names := []
	var cursor := 0
	for s in sections:
		var body := _build_section(s)
		offsets.append(cursor)
		names.append(s)
		bodies.append(body)
		cursor += 12 + body.size()
	for o in offsets:
		out.append_array(_i32(o))
	for idx in bodies.size():
		var name_buf := PackedByteArray()
		name_buf.append_array(names[idx].to_ascii_buffer())
		while name_buf.size() < 12:
			name_buf.append(0)
		out.append_array(name_buf)
		out.append_array(bodies[idx])
	return out

func _build_section(section: String) -> PackedByteArray:
	var b := PackedByteArray()
	match section:
		"SysImports":
			b.append_array(_i32(12))           # header size
			b.append_array(_i32(12))           # duped
			b.append_array(_i32(0))            # byte size of all imports
			b.append_array(_i32(1))            # count
			b.append_array(_i32(0))            # offset table
			b.append_array(_i16(8))            # name length, excl. null (gengine ReadString16 + Skip(1))
			b.append_array("GetScore".to_ascii_buffer()); b.append(0)
			b.append(1)                        # return type int
			b.append(0)                        # arg count
		"StringConsts":
			b.append_array(_i32(8))            # header size
			b.append_array(_i32(8))            # duped
			var content := "hello world"       # 11 bytes
			b.append_array(_i32(content.length()))   # content size
			b.append_array(_i32(1))            # count
			b.append_array(_i32(0))            # offset 0
			b.append_array(content.to_ascii_buffer())
		"Variables":
			b.append_array(_i32(12))
			b.append_array(_i32(12))
			b.append_array(_i32(0))
			b.append_array(_i32(2))            # count
			b.append_array(_i32(0)); b.append_array(_i32(0))
			b.append_array(_i16(4)); b.append_array("flag".to_ascii_buffer()); b.append(0)
			b.append_array(_i32(1))            # type int
			b.append_array(_i32(42))
			b.append_array(_i16(5)); b.append_array("ratio".to_ascii_buffer()); b.append(0)
			b.append_array(_i32(2))            # type float
			b.append_array(_f32(2.5))
		"Functions":
			b.append_array(_i32(12))
			b.append_array(_i32(12))
			b.append_array(_i32(0))
			b.append_array(_i32(1))            # count
			b.append_array(_i32(0))
			b.append_array(_i16(5))            # name length, excl. null ("main$")
			b.append_array("main$".to_ascii_buffer()); b.append(0)
			b.append_array(_i16(0))            # unknown
			b.append_array(_i32(0))            # code offset
		"Code":
			b.append_array(_i32(8))
			b.append_array(_i32(8))
			b.append_array(_i32(4))            # bytecode size
			b.append_array(_i32(1))            # one code block
			b.append_array(_i32(0))            # offset
			b.append_array(PackedByteArray([1, 2, 3, 4]))
	return b

func _i32(v: int) -> PackedByteArray:
	var b := PackedByteArray(); b.resize(4); b.encode_s32(0, v); return b
func _i16(v: int) -> PackedByteArray:
	var b := PackedByteArray(); b.resize(2); b.encode_s16(0, v); return b
func _f32(v: float) -> PackedByteArray:
	var b := PackedByteArray(); b.resize(4); b.encode_float(0, v); return b


func _run() -> void:
	# Magic check
	_check(SheepScript.is_compiled_sheep("GK3Sheepxxxx".to_ascii_buffer()), "magic accepted")
	_check(not SheepScript.is_compiled_sheep("nope".to_ascii_buffer()), "magic rejected")
	_check(not SheepScript.is_compiled_sheep(PackedByteArray()), "empty rejected")

	var script := SheepScript.new()
	_check(not script.parse("junk junk junk".to_ascii_buffer(), "bad"), "garbage rejected")

	var data := _build_shp()
	_check(SheepScript.is_compiled_sheep(data), "built blob recognized")
	_check(script.parse(data, "test"), "parse ok")

	# SysImports
	_check(script.sys_imports.size() == 1, "one sysimport")
	if script.sys_imports.size() == 1:
		var imp: Dictionary = script.sys_imports[0]
		_check(imp.name == "GetScore", "sysimport name")
		_check(imp.return_type == 1, "sysimport returns int")
		_check(imp.arg_types.is_empty(), "sysimport no args")
	_check(script.get_sys_import(0).get("name", "") == "GetScore", "get_sys_import")
	_check(script.get_sys_import(5).is_empty(), "get_sys_import out of range")

	# StringConsts
	_check(script.get_string_const(0) == "hello world", "string const at 0")
	_check(script.get_string_const(99) == "", "missing string const empty")

	# Variables
	_check(script.variables.size() == 2, "two variables")
	if script.variables.size() == 2:
		_check(script.variables[0].name == "flag", "var 0 name")
		_check(script.variables[0].type == 1, "var 0 type int")
		_check(script.variables[0].int_value == 42, "var 0 value")
		_check(script.variables[1].name == "ratio", "var 1 name")
		_check(script.variables[1].type == 2, "var 1 type float")
		_check(absf(script.variables[1].float_value - 2.5) < 0.001, "var 1 value")

	# Functions
	_check(script.get_function_offset("main$") == 0, "function offset")
	_check(script.get_function_offset("missing") == -1, "missing function -1")
	_check(script.get_function_at_offset(0) == "main$", "function at offset")

	# Code
	_check(script.bytecode == PackedByteArray([1, 2, 3, 4]), "bytecode extracted")

	# Duplicate section rejected (original throws). Header = 28 + 4*2 = 36.
	var dup := PackedByteArray()
	dup.append_array("GK3Sheep".to_ascii_buffer())
	dup.append_array(_i32(1)); dup.append_array(_i32(36)); dup.append_array(_i32(36)); dup.append_array(_i32(0))
	dup.append_array(_i32(2))                  # 2 sections
	dup.append_array(_i32(0))                  # first section at offset 0
	var body := _build_section("Code")
	dup.append_array(_i32(12 + body.size()))   # second section right after -> same name
	while dup.size() < 36:
		dup.append(0)
	for i in 2:
		var name_buf := PackedByteArray()
		name_buf.append_array("Code".to_ascii_buffer())
		while name_buf.size() < 12:
			name_buf.append(0)
		dup.append_array(name_buf)
		dup.append_array(body)
	_check(not script.parse(dup, "dup"), "duplicate section rejected")
