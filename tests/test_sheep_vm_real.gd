extends SceneTree

# Integration check: run every real GK3 .shp script from the BRN archives through
# SheepVM. Needs the GOG data at DATA_DIR and the LZO bridge.
#   1. Static validation of the bytecode (opcodes, operands, branch targets).
#   2. Execution of every function with all sysfuncs stubbed to return 0/"".
#      Stubs aren't waitable, so wait blocks never block; this proves the VM
#      can decode and run all shipped bytecode, not that game logic is right.
#      Background loops (e.g. DriveBy_Background$) spin without real waits and
#      are expected to hit the instruction budget; they count as stopped, not failed.
# Run with: godot --headless --path <project> --script res://tests/test_sheep_vm_real.gd

const DATA_DIR := "D:/pelit/gog/Games/Gabriel Knight 3/Data"
const LZO_HELPER := "D:/godot/projects/gabriel-knight-3/native/bin/gk3_lzo_extract.exe"
const Op := SheepVM.Op

var _problems := PackedStringArray()
var _opcode_counts := {}

func _init() -> void:
	var loader = load("res://scripts/asset_loader.gd").new()
	root.add_child(loader)
	loader.set_lzo_helper_path(LZO_HELPER)
	var game_data: Dictionary = loader.load_game_data(DATA_DIR)
	if game_data.is_empty():
		print("FAIL: load_game_data returned empty")
		quit(1)
		return

	var names := {}
	for brn_name in game_data.get("brn", {}):
		for asset_name in game_data["brn"][brn_name].get("asset_index", {}):
			if String(asset_name).to_lower().ends_with(".shp"):
				names[String(game_data["brn"][brn_name]["asset_index"][asset_name].get("name", asset_name))] = true
	var shp_names := names.keys()
	shp_names.sort()
	print("found %d .shp assets" % shp_names.size())

	var scripts: Array[SheepScript] = []
	var source_files := 0
	for shp_name: String in shp_names:
		var bytes: PackedByteArray = loader.read_asset(game_data, shp_name)
		# GK3.SHP ships as Sheep *source* (Sierra's barn-layout build script), not bytecode.
		if not bytes.is_empty() and not SheepScript.is_compiled_sheep(bytes):
			print("  skipped %s: uncompiled Sheep source (%d bytes)" % [shp_name, bytes.size()])
			source_files += 1
			continue
		var s := SheepScript.new()
		if bytes.is_empty() or not s.parse(bytes, shp_name):
			_problems.append("%s: read/parse failed" % shp_name)
			continue
		scripts.append(s)
	print("parsed %d scripts" % scripts.size())

	var instructions := 0
	for s in scripts:
		instructions += _validate(s)
	print("static: %d instructions, %d problems" % [instructions, _problems.size()])
	var used := _opcode_counts.keys()
	used.sort()
	print("opcodes used: %s" % ", ".join(used.map(func(o): return "%s=%d" % [SheepVM.op_name(o), _opcode_counts[o]])))

	var static_problems := _problems.size()
	var run := _execute_all(scripts)
	for p in _problems:
		print("  PROBLEM: %s" % p)
	print("sheep_vm_real: %d scripts, %d functions run, %d finished, %d problems" % [scripts.size(), run[0], run[1], _problems.size()])
	var ok := scripts.size() + source_files == shp_names.size() and _problems.is_empty() and static_problems == 0
	quit(0 if ok else 1)


func _validate(s: SheepScript) -> int:
	var code := s.bytecode
	var starts := {}
	var branches := []
	var pc := 0
	var count := 0
	while pc < code.size():
		var op := code[pc]
		starts[pc] = true
		count += 1
		_opcode_counts[op] = _opcode_counts.get(op, 0) + 1
		var at := pc
		pc += 1
		if Op.find_key(op) == null:
			_problems.append("%s@%d: unknown opcode 0x%02x" % [s.script_name, at, op])
			continue
		if not SheepVM.OPS_WITH_OPERAND.has(op):
			continue
		if pc + 4 > code.size():
			_problems.append("%s@%d: truncated operand" % [s.script_name, at])
			break
		var operand := code.decode_s32(pc)
		pc += 4
		match op:
			Op.CALL_SYS_V, Op.CALL_SYS_I, Op.CALL_SYS_F, Op.CALL_SYS_S:
				if operand < 0 or operand >= s.sys_imports.size():
					_problems.append("%s@%d: sysimport index %d out of range" % [s.script_name, at, operand])
			Op.BRANCH, Op.BRANCH_GOTO, Op.BRANCH_IF_ZERO:
				branches.append([at, operand])
			Op.PUSH_S:
				if not s.string_consts.has(operand):
					_problems.append("%s@%d: string const offset %d missing" % [s.script_name, at, operand])
			Op.STORE_I, Op.STORE_F, Op.STORE_S, Op.LOAD_I, Op.LOAD_F, Op.LOAD_S:
				if operand < 0 or operand >= s.variables.size():
					_problems.append("%s@%d: variable index %d out of range" % [s.script_name, at, operand])
				else:
					var want := { Op.STORE_I: 1, Op.LOAD_I: 1, Op.STORE_F: 2, Op.LOAD_F: 2, Op.STORE_S: 3, Op.LOAD_S: 3 }[op] as int
					if int(s.variables[operand].type) != want:
						_problems.append("%s@%d: %s on variable '%s' of type %d" % [s.script_name, at, SheepVM.op_name(op), s.variables[operand].name, s.variables[operand].type])
	for b in branches:
		# A branch to exactly the end is a valid "fall off" target.
		if not (starts.has(b[1]) or b[1] == code.size()):
			_problems.append("%s@%d: branch target %d not on an instruction boundary" % [s.script_name, b[0], b[1]])
	for fname: String in s.functions:
		if not starts.has(int(s.functions[fname])):
			_problems.append("%s: function %s offset %d not on an instruction boundary" % [s.script_name, fname, s.functions[fname]])
	return count


func _execute_all(scripts: Array[SheepScript]) -> Array:
	var vm := SheepVM.new()
	vm.max_instructions_per_run = 200_000
	# Stub every imported sysfunc with a correctly-typed zero result.
	var stubbed := {}
	for s in scripts:
		for imp: Dictionary in s.sys_imports:
			var key := String(imp.name).to_lower()
			if stubbed.has(key):
				continue
			stubbed[key] = true
			var ret: Variant = "" if int(imp.return_type) == SheepVM.VAL_STRING else 0
			vm.register_sys_func(imp.name, func(..._args: Array): return ret)
	print("stubbed %d distinct sysfuncs" % stubbed.size())

	var functions_run := 0
	var finished := 0
	for s in scripts:
		for fname: String in s.functions:
			functions_run += 1
			var id := vm.execute(s, fname, Callable(), "test")
			if id == 0:
				_problems.append("%s: execute(%s) failed to start" % [s.script_name, fname])
			elif vm.is_thread_running(id):
				_problems.append("%s: %s still running after execute (yield or hang)" % [s.script_name, fname])
				vm.stop_execution("test")
			else:
				finished += 1
	return [functions_run, finished]
