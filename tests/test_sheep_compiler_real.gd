extends SceneTree

# Integration check: compile every Sheep fragment GK3 compiles at runtime, using
# the sysfunc signature table read from GK3.exe.
#   - NVC action scripts (script={...})
#   - NVC [LOGIC] case conditions (NAME = {...})
#   - SIF section conditions ([SECTION={...}])
# The exe has 455 SysFunc records (149 stripped); every sysfunc the shipped .shp files import is among them.
# Run with: godot --headless --path <project> --script res://tests/test_sheep_compiler_real.gd

const DATA_DIR := "D:/pelit/gog/Games/Gabriel Knight 3/Data"
const LZO_HELPER := "D:/godot/projects/gabriel-knight-3/native/bin/gk3_lzo_extract.exe"

var _problems := PackedStringArray()

func _init() -> void:
	var sigs := GK3ExeTables.load_sysfunc_signatures(GK3ExeTables.exe_path_for_data_dir(DATA_DIR))
	var waitable := sigs.values().filter(func(s: Dictionary) -> bool: return s.waitable).size()
	print("signatures: %d sysfuncs from GK3.exe (%d waitable)" % [sigs.size(), waitable])
	if sigs.size() != GK3ExeTables.SYSFUNC_RECORD_COUNT or not sigs.has("glancex") or sigs.get("glancex", {}).get("arg_types", []) != [3, 1, 1, 1, 1, 1] or not sigs.get("openconsole", {}).get("stripped", false) or not sigs.has("setboundarymap") or not sigs.get("callsheep", {}).get("waitable", false) or sigs.get("setflag", {}).get("waitable", true):
		_problems.append("signature table failed validation")

	var loader = load("res://scripts/asset_loader.gd").new()
	root.add_child(loader)
	loader.set_lzo_helper_path(LZO_HELPER)
	var game_data: Dictionary = loader.load_game_data(DATA_DIR)
	var names := {}
	for brn in game_data.get("brn", {}):
		for n in game_data["brn"][brn].get("asset_index", {}):
			var nm := String(game_data["brn"][brn]["asset_index"][n].get("name", n)).to_upper()
			if nm.ends_with(".NVC") or nm.ends_with(".SIF"):
				names[nm] = true
	var files := names.keys()
	files.sort()

	var compiler := SheepCompiler.new(sigs)
	var counts := { "script": 0, "logic": 0, "condition": 0 }
	var failed := 0
	var shown := 0
	for file: String in files:
		var text: String = loader.read_asset(game_data, file).get_string_from_ascii()
		for fragment in _fragments(text, file.ends_with(".NVC")):
			counts[fragment.kind] += 1
			var script: SheepScript
			if fragment.kind == "script":
				script = compiler.compile(fragment.text, file)
			else:
				script = compiler.compile_condition(fragment.text, file)
			if script == null:
				failed += 1
				if shown < 25:
					shown += 1
					_problems.append("%s %s %s -> %s" % [file, fragment.kind, fragment.text.substr(0, 120), "; ".join(compiler.errors)])
	print("files: %d NVC/SIF" % files.size())
	print("compiled: %d scripts, %d logic cases, %d SIF conditions; %d failed" % [counts.script, counts.logic, counts.condition, failed])
	for p in _problems:
		print("  PROBLEM: %s" % p)
	print("sheep_compiler_real: %d failed fragments" % failed)
	quit(0 if failed == 0 and _problems.is_empty() else 1)


# Pulls Sheep fragments out of NVC/SIF text (comments stripped, braces balanced).
func _fragments(text: String, is_nvc: bool) -> Array:
	var out := []
	var in_logic := false
	for raw_line in text.replace("\r", "").split("\n"):
		var line := _strip_comment(raw_line).strip_edges()
		if line.is_empty():
			continue
		if line.begins_with("["):
			in_logic = line.to_upper().begins_with("[LOGIC")
			var eq := line.find("={")
			if eq >= 0:
				var cond := _balanced(line, eq + 1)
				if cond != "":
					out.append({ "kind": "condition", "text": cond })
			continue
		if is_nvc and in_logic:
			var brace := line.find("{")
			if brace >= 0:
				out.append({ "kind": "logic", "text": _balanced(line, brace, true) })
		elif is_nvc:
			var at := line.to_lower().find("script")
			if at >= 0:
				var brace := line.find("{", at)
				if brace >= 0:
					var body := _balanced(line, brace, true)
					out.append({ "kind": "script", "text": body })
	return out

# Text from the '{' at `start` to its matching '}'. NVC lines sometimes miss the
# final '}' (gengine NVC.cpp appends one), so `close_missing` repairs that.
func _balanced(s: String, start: int, close_missing := false) -> String:
	var depth := 0
	var in_string := false
	for i in range(start, s.length()):
		var c := s[i]
		if c == "\"":
			in_string = not in_string
		elif not in_string and c == "{":
			depth += 1
		elif not in_string and c == "}":
			depth -= 1
			if depth == 0:
				return s.substr(start, i - start + 1)
	return s.substr(start) + "}".repeat(depth) if close_missing else ""

func _strip_comment(line: String) -> String:
	var in_string := false
	for i in line.length() - 1:
		if line[i] == "\"":
			in_string = not in_string
		elif not in_string and line[i] == "/" and line[i + 1] == "/":
			return line.substr(0, i)
	return line
