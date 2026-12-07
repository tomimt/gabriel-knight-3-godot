extends SceneTree

# Standalone checks for scripts/sheep_api.gd. Every sysfunc is invoked through
# hand-assembled bytecode so argument/return marshalling is exercised too.
# Run with: godot --headless --path <project> --script res://tests/test_sheep_api.gd

const Op := SheepVM.Op

var _failures := 0
var _checks := 0

var api: SheepAPI
var gp: Node
var inv: Node
var captured: Array = []

func _init() -> void:
	_run()
	print("sheep_api tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)


# ---- Fixture ----

func _fresh() -> void:
	if api != null:
		api.free()
		gp.free()
		inv.free()
	gp = load("res://scripts/game_progress.gd").new()
	inv = load("res://scripts/inventory_manager.gd").new()
	api = SheepAPI.new(gp, inv)
	api.rng.seed = 12345
	captured.clear()
	api.vm.register_sys_func("Capture", func(v: Variant) -> void: captured.append(v))

# Builds a one-function script. `calls` is a list of [name, ret_type, arg_types, args];
# each call's result is passed to Capture (void calls capture nothing).
# `wrap_wait` puts all calls inside a BeginWait/EndWait block.
func _script(calls: Array, wrap_wait := false, script_name := "TEST.SHP", extra_funcs := {}) -> SheepScript:
	var s := SheepScript.new()
	s.script_name = script_name
	var strings := {}
	var code := PackedByteArray()
	var imports := {}
	var import_of := func(name: String, ret: int, arg_types: Array) -> int:
		if not imports.has(name):
			imports[name] = s.sys_imports.size()
			s.sys_imports.append({"name": name, "return_type": ret, "arg_types": arg_types})
		return imports[name]
	var emit_i := func(op: int, v: int) -> void:
		code.append(op)
		var at := code.size()
		code.resize(at + 4)
		code.encode_s32(at, v)
	var emit_f := func(v: float) -> void:
		code.append(Op.PUSH_F)
		var at := code.size()
		code.resize(at + 4)
		code.encode_float(at, v)
	var capture_types := {0: [1], 1: [1], 2: [2], 3: [3]}
	if wrap_wait:
		code.append(Op.BEGIN_WAIT)
	for c in calls:
		var name: String = c[0]
		var ret: int = c[1]
		var arg_types: Array = c[2]
		var args: Array = c[3]
		for i in args.size():
			match arg_types[i]:
				1: emit_i.call(Op.PUSH_I, int(args[i]))
				2: emit_f.call(float(args[i]))
				3:
					var off := 0
					for k in strings: off = maxi(off, k + String(strings[k]).length() + 1)
					strings[off] = String(args[i])
					emit_i.call(Op.PUSH_S, off)
					code.append(Op.GET_STRING)
		emit_i.call(Op.PUSH_I, args.size())
		emit_i.call([Op.CALL_SYS_V, Op.CALL_SYS_I, Op.CALL_SYS_F, Op.CALL_SYS_S][ret], import_of.call(name, ret, arg_types))
		if ret == 0:
			code.append(Op.POP)
		else:
			emit_i.call(Op.PUSH_I, 1)
			emit_i.call(Op.CALL_SYS_V, import_of.call("Capture", 0, capture_types[ret]))
			code.append(Op.POP)
	if wrap_wait:
		code.append(Op.END_WAIT)
	code.append(Op.RETURN_V)
	s.bytecode = code
	s.string_consts = strings
	s.functions = {"main$": 0}
	s.functions.merge(extra_funcs)
	return s

# Runs a single call and returns its captured result (or null for void).
func _call(name: String, ret: int, arg_types: Array, args: Array) -> Variant:
	captured.clear()
	api.vm.execute(_script([[name, ret, arg_types, args]]), "main$")
	return captured[0] if not captured.is_empty() else null


# ---- Tests ----

func _run() -> void:
	_test_score()
	_test_flags_and_variables()
	_test_counts_and_ego()
	_test_timeblock_and_location()
	_test_location_handlers()
	_test_actor_locations()
	_test_name_validation()
	_test_timers()
	_test_call_sheep()
	_test_tags()
	_test_inventory()
	_test_misc()
	_test_registration_coverage()
	_test_scene_sysfuncs()
	if api != null:
		api.free()
		gp.free()
		inv.free()

func _test_score() -> void:
	_fresh()
	gp.set_score_table({"e_110a_r25_tape": 2, "E_Test_Big": 10})
	_call("ChangeScore", 0, [3], ["E_110A_R25_TAPE"])
	_call("ChangeScore", 0, [3], ["e_110a_r25_tape"])  # dedup
	_check(_call("GetScore", 1, [], []) == 2, "ChangeScore awards table points once")
	_call("ChangeScore", 0, [3], ["e_not_a_real_event"])
	_check(gp.get_score() == 2, "ChangeScore rejects labels missing from the table")
	_call("IncreaseScore", 0, [1], [5])
	_call("ChangeScore", 0, [3], ["e_test_big"])
	_check(gp.get_score() == 17, "IncreaseScore + table lookup (got %d)" % gp.get_score())
	_call("SetScore", 0, [1], [5000])
	_check(gp.get_score() == 965, "SetScore clamps to max")

func _test_flags_and_variables() -> void:
	_fresh()
	_check(_call("GetFlag", 1, [3], ["SeenIntro"]) == 0, "unknown flag reads 0")
	_call("SetFlag", 0, [3], ["SeenIntro"])
	_check(_call("GetFlag", 1, [3], ["seenintro"]) == 1, "SetFlag/GetFlag case-insensitive")
	_call("ClearFlag", 0, [3], ["SEENINTRO"])
	_check(_call("GetFlag", 1, [3], ["SeenIntro"]) == 0, "ClearFlag")
	_call("SetGameVariableInt", 0, [3, 1], ["Visits", 4])
	_call("IncGameVariableInt", 0, [3], ["visits"])
	_check(_call("GetGameVariableInt", 1, [3], ["VISITS"]) == 5, "game variables")

func _test_counts_and_ego() -> void:
	_fresh()
	_check(_call("GetEgoName", 3, [], []) == "Gabriel", "default ego is Gabriel")
	_call("IncNounVerbCount", 0, [3, 3], ["Tape", "Play"])
	_call("IncNounVerbCount", 0, [3, 3], ["tape", "play"])
	_check(_call("GetNounVerbCount", 1, [3, 3], ["TAPE", "PLAY"]) == 2, "noun-verb count for ego")
	_call("SetEgo", 0, [3], ["Grace"])
	_check(_call("IsCurrentEgo", 1, [3], ["grace"]) == 1, "SetEgo/IsCurrentEgo")
	_check(_call("GetNounVerbCount", 1, [3, 3], ["Tape", "Play"]) == 0, "noun-verb counts are per ego")
	_call("SetNounVerbCountBoth", 0, [3, 3, 1], ["Door", "Open", 3])
	_call("IncNounVerbCountBoth", 0, [3, 3], ["Door", "Open"])
	_check(gp.get_noun_verb_count("door", "open", "Gabriel") == 4 and gp.get_noun_verb_count("door", "open", "Grace") == 4, "*Both updates both egos")
	_call("SetNounVerbCount", 0, [3, 3, 1], ["Lamp", "Look", 7])
	_check(gp.get_noun_verb_count("lamp", "look", "grace") == 7 and gp.get_noun_verb_count("lamp", "look", "gabriel") == 0, "SetNounVerbCount uses current ego")
	_call("SetTopicCount", 0, [3, 3, 1], ["Mosely", "T_Grail", 2])
	_check(_call("GetTopicCount", 1, [3, 3], ["mosely", "t_grail"]) == 2, "topic count")
	_call("SetChatCount", 0, [3, 1], ["Mosely", 3])
	_check(_call("GetChatCount", 1, [3], ["MOSELY"]) == 3, "chat count")

func _test_timeblock_and_location() -> void:
	_fresh()
	gp.set_timeblock("110A")
	_check(_call("IsCurrentTime", 1, [3], ["110a"]) == 1, "IsCurrentTime case-insensitive")
	var changes := [0]
	gp.timeblock_changed.connect(func(_n, _l): changes[0] += 1)
	_call("SetTime", 0, [3], ["110A"])
	_check(changes[0] == 0, "SetTime to the current timeblock is a no-op")
	_call("SetTime", 0, [3], ["102p"])
	_check(gp.get_timeblock() == "102P" and _call("WasLastTime", 1, [3], ["110A"]) == 1, "SetTime without handler updates state")
	_call("SetLocation", 0, [3], ["R25"])
	_call("SetLocation", 0, [3], ["LBY"])
	_check(_call("IsCurrentLocation", 1, [3], ["lby"]) == 1 and _call("WasLastLocation", 1, [3], ["r25"]) == 1, "SetLocation without handler + current/last")
	_call("SetLocationTime", 0, [3, 3], ["DIN", "104P"])
	_check(gp.get_location() == "DIN" and gp.get_timeblock() == "104P", "SetLocationTime")
	gp.inc_location_count("Gabriel", "DIN")
	gp.inc_location_count("Gabriel", "DIN")
	_check(_call("GetEgoCurrentLocationCount", 1, [], []) == 2, "GetEgoCurrentLocationCount")
	_call("SetEgoLocationCount", 0, [3, 1], ["DIN", 9])
	_check(_call("GetEgoLocationCount", 1, [3], ["din"]) == 9, "SetEgoLocationCount sets current-timeblock count")
	_check(gp.get_location_count_all_timeblocks("gabriel", "din") == 2, "...but not the all-time count")
	_check(_call("WasEgoEverInLocation", 1, [3], ["DIN"]) == 1 and _call("WasEgoEverInLocation", 1, [3], ["CD1"]) == 0, "WasEgoEverInLocation")

func _test_location_handlers() -> void:
	_fresh()
	var pending: Array[Callable] = []
	api.location_change_requested.connect(func(loc: String, done: Callable):
		pending.append(done)
		gp.set_location(loc))
	# wait { SetLocation("R25"); Capture(GetScore()) }
	var s := _script([["SetLocation", 0, [3], ["R25"]], ["GetScore", 1, [], []]], true)
	var id := api.vm.execute(s, "main$")
	_check(gp.get_location() == "R25" and pending.size() == 1, "handler receives location + done")
	_check(api.vm.is_thread_running(id), "script waits for the location change")
	pending[0].call()
	_check(not api.vm.is_thread_running(id) and captured == [0], "script resumes when handler calls done")

func _test_actor_locations() -> void:
	_fresh()
	gp.set_location("R25")
	_check(_call("IsActorOffstage", 1, [3], ["Mosely"]) == 1, "actors start offstage")
	_call("SetActorLocation", 0, [3, 3], ["Mosely", "LBY"])
	_check(_call("IsActorAtLocation", 1, [3, 3], ["MOSELY", "lby"]) == 1, "SetActorLocation/IsActorAtLocation")
	# GK3.exe FUN_004a8b65: offstage = anywhere but the current location.
	gp.set_location("DIN")
	_check(_call("IsActorOffstage", 1, [3], ["mosely"]) == 1, "actor elsewhere is offstage")
	gp.set_location("LBY")
	_check(_call("IsActorOffstage", 1, [3], ["mosely"]) == 0, "actor at the current location is onstage")
	_check(_call("IsActorAtLocation", 1, [3, 3], ["mosely", ""]) == 0, "IsActorAtLocation with no location = IsActorOffstage")
	_call("SetActorOffstage", 0, [3], ["Mosely"])
	_check(_call("IsActorAtLocation", 1, [3, 3], ["Mosely", "LBY"]) == 0, "SetActorOffstage")
	_call("SetActorLocation", 0, [3, 3], ["Mosely", ""])
	_check(_call("IsActorOffstage", 1, [3], ["mosely"]) == 1, "empty location = offstage")

# Synthetic exe name tables (GK3ExeTables.load_name_tables layout).
func _test_name_validation() -> void:
	_fresh()
	api.set_name_tables({ "locations": { "lby": 33, "din": 27, "r25": 30 }, "actors": { "mosely": 26, "gabriel": 11, "lady_howard": 17, "lady howard": 17 } })
	gp.set_location("LBY")
	_call("SetActorLocation", 0, [3, 3], ["Mosely", "XYZ"])
	_check(gp.get_actor_location("mosely") == "", "invalid location: SetActorLocation does nothing")
	_call("SetActorLocation", 0, [3, 3], ["Nobody", "LBY"])
	_check(not gp.is_actor_onstage("nobody"), "invalid actor: SetActorLocation does nothing")
	_call("SetActorLocation", 0, [3, 3], ["Lady Howard", "lby"])
	_check(_call("IsActorAtLocation", 1, [3, 3], ["LADY HOWARD", "LBY"]) == 1, "LADY HOWARD alias")
	_check(_call("IsActorOffstage", 1, [3], ["Nobody"]) == 0, "invalid actor: IsActorOffstage returns 0")
	_check(_call("IsActorAtLocation", 1, [3, 3], ["Lady Howard", "XYZ"]) == 0, "invalid location: IsActorAtLocation returns 0")
	_check(_call("IsCurrentLocation", 1, [3], ["XYZ"]) == 0 and _call("IsCurrentLocation", 1, [3], ["lby"]) == 1, "IsCurrentLocation validates")
	_call("SetLocation", 0, [3], ["XYZ"])
	_check(gp.get_location() == "LBY", "invalid location: SetLocation does nothing")
	_call("SetLocationTime", 0, [3, 3], ["XYZ", "104P"])
	_check(gp.get_location() == "LBY" and gp.get_timeblock() != "104P", "invalid location: SetLocationTime does nothing")
	_call("SetEgoLocationCount", 0, [3, 1], ["XYZ", 4])
	_check(gp.get_location_count("Gabriel", "XYZ") == 0 and _call("GetEgoLocationCount", 1, [3], ["XYZ"]) == 0, "invalid location: ego location counts")
	_check(_call("WasEgoEverInLocation", 1, [3], ["XYZ"]) == 0, "invalid location: WasEgoEverInLocation")
	api.set_name_tables({})
	_check(api.is_valid_location("XYZ") and not api.is_valid_location("") and api.is_valid_actor("anyone"), "no tables: any non-empty name")

func _test_timers() -> void:
	_fresh()
	# wait SetTimerSeconds(1.5); GetScore() -> captured
	var s := _script([["SetTimerSeconds", 0, [2], [1.5]], ["SetTimerMs", 0, [1], [500]]], true)
	var code := s.bytecode
	var id := api.vm.execute(s, "main$")
	_check(api.vm.is_thread_running(id) and api.get_pending_timer_count() == 2, "timers block the wait")
	api.advance_time(1.0)
	_check(api.vm.is_thread_running(id) and api.get_pending_timer_count() == 1, "500ms timer done, 1.5s still pending")
	api.advance_time(0.6)
	_check(not api.vm.is_thread_running(id), "thread resumes after both timers")
	# Time multiplier speeds timers up.
	api.time_multiplier = 2.0
	id = api.vm.execute(_script([["SetTimerSeconds", 0, [2], [1.0]]], true), "main$")
	api.advance_time(0.5)
	_check(not api.vm.is_thread_running(id), "time multiplier scales timers")
	_check(_call("GetTimeMultiplier", 2, [], []) == 2.0, "GetTimeMultiplier")
	# Outside a wait block the timer is ignored.
	api.time_multiplier = 1.0
	_call("SetTimerSeconds", 0, [2], [1.0])
	_check(api.get_pending_timer_count() == 0, "timer outside wait block ignored")
	# Game timers fire a noun-verb signal later.
	var fired := []
	api.game_timer_fired.connect(func(n, v): fired.append("%s:%s" % [n, v]))
	_call("SetGameTimer", 0, [3, 3, 1], ["Phone", "Ring", 2000])
	api.advance_time(1.9)
	_check(fired.is_empty(), "game timer not yet fired")
	api.advance_time(0.2)
	_check(fired == ["Phone:Ring"], "game timer fires noun-verb")
	_check(code.size() > 0, "timer script assembled")

func _test_call_sheep() -> void:
	_fresh()
	# CHILD.SHP: child$ waits on a timer then increments a variable.
	var child := _script([["SetTimerSeconds", 0, [2], [1.0]], ["IncGameVariableInt", 0, [3], ["ChildRan"]]], true, "CHILD.SHP")
	child.functions = {"child$": 0}
	api.register_script("child", child)
	# Parent: wait CallSheep("Child", "child") (no '$'); then GetGameVariableInt -> captured
	var parent := _script([["CallSheep", 0, [3, 3], ["Child", "child"]]], true)
	var id := api.vm.execute(parent, "main$")
	_check(api.vm.is_thread_running(id), "parent waits on CallSheep'd child")
	api.advance_time(1.1)
	_check(not api.vm.is_thread_running(id) and gp.get_game_variable("ChildRan") == 1, "child finished, parent resumed")
	# Missing script: error flagged, parent continues.
	captured.clear()
	id = api.vm.execute(_script([["CallSheep", 0, [3, 3], ["NoSuchFile", "x"]], ["GetScore", 1, [], []]], true), "main$")
	_check(not api.vm.is_thread_running(id) and captured == [0], "CallSheep on a missing file doesn't block")
	# Call() runs another function of the current script.
	var both := _script([["Call", 0, [3], ["other"]]], true, "SELF.SHP")
	var other_offset := both.bytecode.size()
	var other := _script([["IncGameVariableInt", 0, [3], ["OtherRan"]]])
	both.bytecode.append_array(other.bytecode)
	both = _merge_functions(both, other, other_offset, "other$")  # share one import table
	api.vm.execute(both, "main$")
	_check(gp.get_game_variable("OtherRan") == 1, "Call() runs a function in the same script")
	# CallDefaultSheep runs the first function.
	var dflt := _script([["IncGameVariableInt", 0, [3], ["DefaultRan"]]], false, "DFLT.SHP")
	api.register_script("DFLT.SHP", dflt)
	_call("CallDefaultSheep", 0, [3], ["dflt"])
	_check(gp.get_game_variable("DefaultRan") == 1, "CallDefaultSheep")

# Appends `extra`'s code to `base` with a shared import table by re-indexing calls.
func _merge_functions(base: SheepScript, extra: SheepScript, at: int, fname: String) -> SheepScript:
	var remap := {}
	for i in extra.sys_imports.size():
		var imp: Dictionary = extra.sys_imports[i]
		var found := -1
		for j in base.sys_imports.size():
			if base.sys_imports[j].name == imp.name:
				found = j
		if found < 0:
			found = base.sys_imports.size()
			base.sys_imports.append(imp)
		remap[i] = found
	var pc := at
	while pc < base.bytecode.size():
		var op := base.bytecode[pc]
		if op >= Op.CALL_SYS_V and op <= Op.CALL_SYS_S:
			base.bytecode.encode_s32(pc + 1, remap[base.bytecode.decode_s32(pc + 1)])
		elif op == Op.PUSH_S:
			var off := base.bytecode.decode_s32(pc + 1)
			var new_off := 10000 + off
			base.string_consts[new_off] = extra.string_consts[off]
			base.bytecode.encode_s32(pc + 1, new_off)
		pc += 5 if SheepVM.OPS_WITH_OPERAND.has(op) else 1
	base.functions[fname] = at
	return base

func _test_tags() -> void:
	_fresh()
	api.top_layer_tag = "SceneLayer"
	var tags := []
	api.vm.register_sys_func("RecordTag", func() -> void: tags.append(api.vm.get_current_tag()))
	_call("SetGlobalSheep", 0, [], [])
	var s := _script([["SetGlobalSheep", 0, [], []], ["RecordTag", 0, [], []], ["SetTopSheep", 0, [], []], ["RecordTag", 0, [], []]])
	api.vm.execute(s, "main$", Callable(), "Original")
	_check(tags == ["Global", "SceneLayer"], "SetGlobalSheep/SetTopSheep retag the thread (got %s)" % [tags])
	_check(_call("GetCurrentSheepName", 3, [], []) == "TEST", "GetCurrentSheepName strips extension")
	_check(_call("GetCurrentSheepFunction", 3, [], []) == "main$", "GetCurrentSheepFunction")

func _test_inventory() -> void:
	_fresh()
	_call("EgoTakeInvItem", 0, [3], ["Tape"])
	_check(_call("DoesEgoHaveInvItem", 1, [3], ["tape"]) == 1 and _call("DoesGabeHaveInvItem", 1, [3], ["TAPE"]) == 1, "EgoTakeInvItem gives ego (Gabriel) the item")
	_check(_call("IsActiveInvItem", 1, [3], ["Tape"]) == 1, "taken item becomes active")
	_call("SetInvItemStatus", 0, [3, 3], ["Tape", "GraceHas"])
	_check(_call("DoesGraceHaveInvItem", 1, [3], ["tape"]) == 1 and _call("DoesGabeHaveInvItem", 1, [3], ["tape"]) == 0, "GraceHas moves the item")
	_call("SetInvItemStatus", 0, [3, 3], ["Tape", "BothHave"])
	_check(inv.has_item_for("Gabriel", "tape") and inv.has_item_for("Grace", "tape"), "BothHave")
	_call("SetInvItemStatus", 0, [3, 3], ["Tape", "Used"])
	_check(not inv.has_item_for("Gabriel", "tape") and not inv.has_item_for("Grace", "tape"), "Used removes from both")
	_call("SetInvItemStatus", 0, [3, 3], ["Tape", "Bogus"])
	_check(not inv.has_item_for("Gabriel", "tape"), "invalid status ignored")
	_call("EgoTakeInvItem", 0, [3], ["Pen"])
	_call("EgoTakeInvItem", 0, [3], ["Poster"])
	_call("CombineInvItems", 0, [3, 3, 3], ["Pen", "Poster", "Disguise"])
	_check(inv.get_items_for("Gabriel") == ["disguise"] and inv.get_active_item_for("Gabriel") == "disguise", "CombineInvItems replaces inputs, activates result")
	_call("SetEgoActiveInvItem", 0, [3], [""])
	var shown := []
	api.inventory_requested.connect(func(v): shown.append(v))
	_call("ShowInventory", 0, [], [])
	_call("HideInventory", 0, [], [])
	_check(shown == [true, false], "Show/HideInventory signals")

func _test_misc() -> void:
	_fresh()
	var seen := {}
	for i in 200:
		seen[_call("GetRandomInt", 1, [1, 1], [1, 3])] = true
	_check(seen.keys().size() == 3 and seen.has(1) and seen.has(3), "GetRandomInt is inclusive (got %s)" % [seen.keys()])
	var f: float = _call("GetRandomFloat", 2, [2, 2], [0.5, 0.75])
	_check(f >= 0.5 and f <= 0.75, "GetRandomFloat in range")
	var modal := []
	api.verb_modal_changed.connect(func(m): modal.append(m))
	_call("SetVerbModal", 0, [1], [1])
	_call("SetVerbModal", 0, [1], [0])
	_check(modal == [true, false] and not api.verb_modal, "SetVerbModal")
	_call("StartVerbCancel", 0, [], [])
	_check(api.verb_cancel_allowed, "StartVerbCancel")
	var triggered := []
	api.noun_verb_triggered.connect(func(n, v): triggered.append([n, v]))
	_call("TriggerNounVerb", 0, [3, 3], ["Door", "Open"])
	_check(triggered == [["Door", "Open"]], "TriggerNounVerb signal")
	var scene_calls := []
	api.scene_function_requested.connect(func(n: String, done: Callable):
		scene_calls.append(n)
		if done.is_valid():
			done.call())
	_call("CallSceneFunction", 0, [3], ["bec202p_opendoor"])
	_check(scene_calls == ["bec202p_opendoor"], "CallSceneFunction signal")

# Every sysfunc the API claims must be registered on the VM.
func _test_registration_coverage() -> void:
	_fresh()
	var expected := ["Call", "CallSheep", "CallDefaultSheep", "CallGlobal", "CallGlobalSheep", "GetCurrentSheepFunction",
		"GetCurrentSheepName", "SetGlobalSheep", "SetTopSheep", "PreloadSheep", "GetScore", "IncreaseScore", "SetScore",
		"ChangeScore", "GetFlag", "SetFlag", "ClearFlag", "GetGameVariableInt", "SetGameVariableInt", "IncGameVariableInt",
		"GetNounVerbCount", "IncNounVerbCount", "SetNounVerbCount", "IncNounVerbCountBoth", "SetNounVerbCountBoth",
		"TriggerNounVerb", "GetTopicCount", "SetTopicCount", "GetChatCount", "SetChatCount", "SetVerbModal",
		"StartVerbCancel", "StopVerbCancel", "SetGameTimer", "SetTimerMs", "SetTimerSeconds", "GetTimeMultiplier",
		"SetTimeMultiplier", "GetRandomInt", "GetRandomFloat", "IsCurrentTime", "WasLastTime", "IsCurrentLocation",
		"WasLastLocation", "SetLocation", "SetTime", "SetLocationTime", "GetEgoCurrentLocationCount",
		"GetEgoLocationCount", "SetEgoLocationCount", "WasEgoEverInLocation", "IsActorAtLocation", "IsActorOffstage",
		"SetActorLocation", "SetActorOffstage", "SetEgo", "IsCurrentEgo", "GetEgoName", "CallSceneFunction",
		"DoesEgoHaveInvItem", "DoesGabeHaveInvItem", "DoesGraceHaveInvItem", "IsActiveInvItem", "EgoTakeInvItem",
		"SetEgoActiveInvItem", "CombineInvItems", "SetInvItemStatus", "ShowInventory", "HideInventory",
		"InventoryInspect", "InventoryUninspect"]
	var missing := expected.filter(func(n): return not api.vm.has_sys_func(n))
	_check(missing.is_empty(), "all %d API sysfuncs registered (missing %s)" % [expected.size(), missing])

# Scene queries/requests and the stubs that gengine also leaves empty.
func _test_scene_sysfuncs() -> void:
	_fresh()
	var queries := []
	api.scene_query = func(kind: String, args: Array) -> Variant:
		queries.append([kind, args])
		return kind == "actor_exists" and str(args[0]) == "JEAN"
	_check(_call("DoesActorExist", 1, [3], ["JEAN"]) == 1 and _call("DoesActorExist", 1, [3], ["NOBODY"]) == 0, "DoesActorExist via scene_query")
	_check(_call("IsActorNear", 1, [3, 3, 2], ["GABRIEL", "TO_DESK", 50.0]) == 0 and queries.back() == ["actor_near", ["GABRIEL", "TO_DESK", 50.0]], "IsActorNear passes actor/position/distance")
	_check(_call("IsCameraGlideEnabled", 1, [], []) == 1, "IsCameraGlideEnabled = 1")
	var requests := []
	api.scene_request.connect(func(kind: String, args: Array, done: Callable) -> void:
		requests.append([kind, args])
		if done.is_valid():
			done.call())
	_call("SetMood", 0, [3, 3], ["JEAN", "Angry"])
	_check(requests.back() == ["set_mood", ["JEAN", "Angry"]], "SetMood -> scene request")
	_call("SetModelLighting", 0, [3, 2, 1, 1, 1], ["gab", 0.5, 200, 100, 50])
	_check(requests.back()[0] == "model_lighting" and requests.back()[1][2] == 200, "SetModelLighting -> scene request with color")
	_call("PlaySoundTrack", 0, [3], ["LBYMUSIC"])
	_check(requests.back() == ["play_soundtrack", ["LBYMUSIC"]], "PlaySoundTrack")
	_call("PlayFullScreenMovieX", 0, [3, 1], ["DAY3-2", 0])
	_check(requests.back() == ["movie", ["DAY3-2", 0]], "PlayFullScreenMovieX passes autoclose")
	_call("PlayFullScreenMovie", 0, [3], ["DAY2-1.bik"])
	_check(requests.back() == ["movie", ["DAY2-1.bik", 1]], "PlayFullScreenMovie autocloses")
	_call("PlayMovie", 0, [3], ["intro"])
	_check(requests.back() == ["movie", ["intro", 1, false]], "PlayMovie is not fullscreen")
	_call("TurnHead", 0, [3, 1, 1, 1], ["GABRIEL", 10, 10, 100])
	_check(true, "TurnHead is a stub (as in gengine)")
	# Enum counters resolve names through enum_name.
	api.enum_name = func(kind: String, index: int) -> String: return "BED" if kind == "noun" and index == 3 else ("LOOK" if index == 7 else "")
	gp.set_noun_verb_count("BED", "LOOK", 2)
	_check(_call("GetNounVerbCountInt", 1, [1, 1], [3, 7]) == 2, "GetNounVerbCountInt maps enums to BED/LOOK")
	var expected := ["SetMood", "ClearMood", "TurnHead", "Glance", "IsActorNear", "IsWalkingActorNear", "DoesActorExist",
		"DoesModelExist", "SetForcedCameraCuts", "ClearForcedCameraCuts", "SetModelLighting", "EnableModelShadow",
		"DisableModelShadow", "PlaySoundTrack", "StopSoundTrack", "StopAllSoundTracks", "ActionWaitClearRegion",
		"PlayFullScreenMovie", "PlayFullScreenMovieX", "PlayMovie", "ShowDeathLayer", "FinishedScreen", "CutToCameraAngle",
		"GlideToCameraAngle", "StartDialogue", "WalkTo", "StartAnimation", "SetIdleGAS", "GetTopicCountInt",
		"ShowSidney", "ShowBinocs", "TurnLSRPageLeft", "LookitActor", "SetCameraFOV"]
	var missing := expected.filter(func(n): return not api.vm.has_sys_func(n))
	_check(missing.is_empty(), "scene/dialogue/walk/camera sysfuncs registered (missing %s)" % [missing])
