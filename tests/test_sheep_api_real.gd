extends SceneTree

# Integration check for scripts/sheep_api.gd against the real GOG install.
#   1. Score table: read from GK3.exe, validated (385 events).
#   2. Every literal label passed to ChangeScore in shipped scripts is in the table.
#      Location/actor name tables are read from GK3.exe, and every literal location or
#      actor name passed to the LocTime sysfuncs must be valid.
#   3. Every function of every shipped script runs through the real API. Sysfuncs
#      the API doesn't implement yet are counted (vm.unimplemented_calls). Waits on
#      timers are driven by simulated time; functions still running after that are
#      background loops (expected) and get stopped.
# Run with: godot --headless --path <project> --script res://tests/test_sheep_api_real.gd

const DATA_DIR := "D:/pelit/gog/Games/Gabriel Knight 3/Data"
const LZO_HELPER := "D:/godot/projects/gabriel-knight-3/native/bin/gk3_lzo_extract.exe"
const Op := SheepVM.Op
const SIMULATED_SECONDS := 120

var _problems := PackedStringArray()

func _init() -> void:
	var loader = load("res://scripts/asset_loader.gd").new()
	root.add_child(loader)
	loader.set_lzo_helper_path(LZO_HELPER)
	var game_data: Dictionary = loader.load_game_data(DATA_DIR)
	if game_data.is_empty():
		print("FAIL: load_game_data returned empty")
		quit(1)
		return

	# 1. Score table from the exe.
	var table := GK3ExeTables.load_score_table(GK3ExeTables.exe_path_for_data_dir(DATA_DIR))
	var total := 0
	for k in table:
		total += int(table[k])
	print("score table: %d events, %d points total" % [table.size(), total])
	if table.size() != GK3ExeTables.SCORE_COUNT or int(table.get("e_110a_r25_tape", 0)) != 2:
		_problems.append("score table failed validation")

	# Load every compiled script.
	var scripts: Array[SheepScript] = []
	var seen := {}
	for brn_name in game_data.get("brn", {}):
		for asset_name in game_data["brn"][brn_name].get("asset_index", {}):
			var nm := String(game_data["brn"][brn_name]["asset_index"][asset_name].get("name", asset_name))
			if not nm.to_lower().ends_with(".shp") or seen.has(nm.to_lower()):
				continue
			seen[nm.to_lower()] = true
			var bytes: PackedByteArray = loader.read_asset(game_data, nm)
			var s := SheepScript.new()
			if SheepScript.is_compiled_sheep(bytes) and s.parse(bytes, nm):
				scripts.append(s)
	scripts.sort_custom(func(a: SheepScript, b: SheepScript) -> bool: return a.script_name < b.script_name)
	print("loaded %d compiled scripts" % scripts.size())

	# 2. ChangeScore labels.
	var labels := _change_score_labels(scripts)
	var unknown := labels.keys().filter(func(l: String) -> bool: return not table.has(l.to_lower()))
	print("ChangeScore: %d distinct literal labels, %d not in table" % [labels.size(), unknown.size()])
	for l in unknown:
		_problems.append("ChangeScore label '%s' (in %s) missing from score table" % [l, labels[l]])

	# 2b. Location/actor names (GK3ExeTables.load_name_tables).
	var names_tables := GK3ExeTables.load_name_tables(GK3ExeTables.exe_path_for_data_dir(DATA_DIR))
	var locs: Dictionary = names_tables.get("locations", {})
	var actors: Dictionary = names_tables.get("actors", {})
	print("name tables: %d locations, %d actor names" % [locs.size(), actors.size()])
	if locs.size() != 83 or int(locs.get("r25", 0)) != 30 or actors.size() != 34 or int(actors.get("gabriel", 0)) != 11 or not actors.has("lady howard"):
		_problems.append("location/actor name tables failed validation")
	var literal_checks := 0
	for entry: Array in _name_literals(scripts):
		literal_checks += 1
		var table_for: Dictionary = locs if entry[0] == "location" else actors
		if not table_for.has(String(entry[1]).to_lower()):
			_problems.append("%s '%s' (%s in %s) not in the exe %s table" % [entry[0], entry[1], entry[2], entry[3], entry[0]])
	print("LocTime literals: %d checked" % literal_checks)

	# 2c. Movie names: every PlayFullScreenMovie(X) / PlayMovie literal must be a
	# Bink/AVI in Data once its extension is stripped (interpreter.movie_base_name).
	var interp = load("res://scripts/interpreter.gd")
	var data_movies := {}
	for f in DirAccess.get_files_at(DATA_DIR):
		if f.get_extension().to_lower() in ["bik", "avi"]:
			data_movies[f.get_basename().to_lower()] = f
	var movie_calls := _movie_literals(scripts)
	for entry: Array in movie_calls:
		if not data_movies.has(String(interp.movie_base_name(String(entry[0]))).to_lower()):
			_problems.append("movie '%s' (%s in %s) has no Bink/AVI in Data" % entry)
	print("movie calls: %d literal names checked" % movie_calls.size())
	if movie_calls.size() != 13:
		_problems.append("expected 13 movie calls in the shipped scripts, found %d" % movie_calls.size())

	# 3. Run everything through the real API.
	var gp: Node = load("res://scripts/game_progress.gd").new()
	var inv: Node = load("res://scripts/inventory_manager.gd").new()
	gp.set_score_table(table)
	gp.set_timeblock("110A")
	var api := SheepAPI.new(gp, inv)
	api.rng.seed = 1
	api.set_asset_source(loader, game_data)
	api.set_name_tables(names_tables)
	for s in scripts:
		api.register_script(s.script_name, s)
	var functions_run := 0
	var finished := 0
	var background := PackedStringArray()
	for s in scripts:
		for fname: String in s.functions:
			functions_run += 1
			var id := api.vm.execute(s, fname, Callable(), "test")
			for i in SIMULATED_SECONDS:
				if not api.vm.is_thread_running(id):
					break
				api.advance_time(1.0)
				api.vm.tick()
			if id == 0:
				_problems.append("%s: execute(%s) failed to start" % [s.script_name, fname])
			elif api.vm.is_thread_running(id):
				background.append("%s:%s" % [s.script_name.get_basename(), fname])
			else:
				finished += 1
			api.vm.stop_execution("test")
			api.advance_time(1000.0)  # flush timers belonging to stopped threads
	print("ran %d functions: %d finished, %d still running after %ds (background loops)" % [functions_run, finished, background.size(), SIMULATED_SECONDS])
	print("  background: %s" % ", ".join(background))
	print("final state: score %d, %d flags set, timeblock %s, location %s" % [gp.get_score(), gp._flags.values().count(true), gp.get_timeblock(), gp.get_location()])

	var imported := {}
	for s in scripts:
		for imp: Dictionary in s.sys_imports:
			imported[String(imp.name).to_lower()] = imp.name
	var implemented := imported.keys().filter(func(n: String) -> bool: return api.vm.has_sys_func(n))
	print("sysfuncs: %d imported by shipped scripts, %d implemented, %d unimplemented" % [imported.size(), implemented.size(), imported.size() - implemented.size()])
	print("  not implemented: %s" % ", ".join(imported.keys().filter(func(n: String) -> bool: return not api.vm.has_sys_func(n))))
	var calls: Dictionary = api.vm.unimplemented_calls
	var names := calls.keys()
	names.sort_custom(func(a, b) -> bool: return calls[a] > calls[b])
	print("unimplemented calls hit: %s" % ", ".join(names.map(func(n) -> String: return "%s=%d" % [n, calls[n]])))

	for p in _problems:
		print("  PROBLEM: %s" % p)
	print("sheep_api_real: %d problems" % _problems.size())
	api.free()
	gp.free()
	inv.free()
	quit(0 if _problems.is_empty() else 1)


# Movie sysfunc calls whose first argument is a literal: [[name, sysfunc, script]].
# PlayFullScreenMovieX pushes `PushS name; GetString; PushI autoclose; PushI 2`.
func _movie_literals(scripts: Array[SheepScript]) -> Array:
	var out: Array = []
	for s in scripts:
		var code := s.bytecode
		var pc := 0
		var starts: Array[int] = []
		while pc < code.size():
			starts.append(pc)
			var op := code[pc]
			if op >= Op.CALL_SYS_V and op <= Op.CALL_SYS_S and pc + 5 <= code.size():
				var fname := String(s.get_sys_import(code.decode_s32(pc + 1)).get("name", ""))
				if fname in ["PlayFullScreenMovie", "PlayFullScreenMovieX", "PlayMovie"]:
					var k := starts.size() - (4 if fname == "PlayFullScreenMovieX" else 3)
					if k >= 1 and code[starts[k]] == Op.GET_STRING and code[starts[k - 1]] == Op.PUSH_S:
						out.append([s.get_string_const(code.decode_s32(starts[k - 1] + 1)), fname, s.script_name])
					else:
						_problems.append("%s in %s: movie name is not a literal" % [fname, s.script_name])
			pc += 5 if SheepVM.OPS_WITH_OPERAND.has(op) else 1
	return out

# Finds `PushS off; GetString; PushI 1; CallSysV ChangeScore` and returns label -> script.
func _change_score_labels(scripts: Array[SheepScript]) -> Dictionary:
	var labels := {}
	for s in scripts:
		var code := s.bytecode
		var pc := 0
		var starts: Array[int] = []
		while pc < code.size():
			starts.append(pc)
			var op := code[pc]
			if op == Op.CALL_SYS_V and pc + 5 <= code.size():
				var imp := s.get_sys_import(code.decode_s32(pc + 1))
				var n := starts.size()
				if String(imp.get("name", "")) == "ChangeScore" and n >= 4 \
						and code[starts[n - 2]] == Op.PUSH_I and code[starts[n - 3]] == Op.GET_STRING \
						and code[starts[n - 4]] == Op.PUSH_S:
					var label := s.get_string_const(code.decode_s32(starts[n - 4] + 1))
					labels[label] = s.script_name
			pc += 5 if SheepVM.OPS_WITH_OPERAND.has(op) else 1
	return labels

# Sysfunc -> [kind per argument]: "location" / "actor" args are checked, "" ones skipped.
const NAME_ARGS := {
	"IsCurrentLocation": ["location"], "WasLastLocation": ["location"], "SetLocation": ["location"],
	"SetLocationTime": ["location", ""], "GetEgoLocationCount": ["location"],
	"SetEgoLocationCount": ["location", ""], "WasEgoEverInLocation": ["location"],
	"IsActorAtLocation": ["actor", "location"], "IsActorOffstage": ["actor"],
	"SetActorLocation": ["actor", "location"], "SetActorOffstage": ["actor"],
}

# Literal arguments of NAME_ARGS calls: [[kind, name, sysfunc, script]]. Arguments
# must be plain literals (PushS+GetString / PushI / PushF); other calls are skipped.
# An empty location means "offstage" where the exe allows it (SetActorLocation /
# IsActorAtLocation), so it isn't reported.
func _name_literals(scripts: Array[SheepScript]) -> Array:
	var out: Array = []
	for s in scripts:
		var code := s.bytecode
		var pc := 0
		var starts: Array[int] = []
		while pc < code.size():
			starts.append(pc)
			var op := code[pc]
			if op >= Op.CALL_SYS_V and op <= Op.CALL_SYS_S and pc + 5 <= code.size():
				var fname := String(s.get_sys_import(code.decode_s32(pc + 1)).get("name", ""))
				var n := starts.size()
				if NAME_ARGS.has(fname) and n >= 2 and code[starts[n - 2]] == Op.PUSH_I:
					var kinds: Array = NAME_ARGS[fname]
					var args: Array = []
					var k := n - 3
					for i in kinds.size():
						if k >= 1 and code[starts[k]] == Op.GET_STRING and code[starts[k - 1]] == Op.PUSH_S:
							args.push_front(s.get_string_const(code.decode_s32(starts[k - 1] + 1)))
							k -= 2
						elif k >= 0 and (code[starts[k]] == Op.PUSH_I or code[starts[k]] == Op.PUSH_F):
							args.push_front(null)
							k -= 1
						else:
							args.clear()
							break
					if args.size() == kinds.size():
						for i in kinds.size():
							if kinds[i] == "" or args[i] == null:
								continue
							if kinds[i] == "location" and String(args[i]) == "" and fname in ["SetActorLocation", "IsActorAtLocation"]:
								continue
							out.append([kinds[i], args[i], fname, s.script_name])
			pc += 5 if SheepVM.OPS_WITH_OPERAND.has(op) else 1
	return out
