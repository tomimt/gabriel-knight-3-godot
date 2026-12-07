extends SceneTree

# Standalone checks for scripts/action_manager.gd with synthetic NVC text.
# Run with: godot --headless --path <project> --script res://tests/test_action_manager.gd

var _failures := 0
var _checks := 0

const SIGS := {
	"getflag": { "name": "GetFlag", "return_type": 1, "arg_types": [3] },
	"setflag": { "name": "SetFlag", "return_type": 0, "arg_types": [3] },
	"incnounverbcount": { "name": "IncNounVerbCount", "return_type": 0, "arg_types": [3, 3] },
	"getegocurrentlocationcount": { "name": "GetEgoCurrentLocationCount", "return_type": 1, "arg_types": [] },
	"settimerseconds": { "name": "SetTimerSeconds", "return_type": 0, "arg_types": [2] },
	"iscurrenttime": { "name": "IsCurrentTime", "return_type": 1, "arg_types": [3] },
	"callsheep": { "name": "CallSheep", "return_type": 0, "arg_types": [3, 3] },
}

var files := {}
var gp: Node
var inv: Node
var api: SheepAPI
var am: GK3ActionManager

func _init() -> void:
	_run()
	if api != null:
		api.free(); gp.free(); inv.free()
	print("action_manager tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _fresh() -> void:
	if api != null:
		api.free(); gp.free(); inv.free()
	gp = load("res://scripts/game_progress.gd").new()
	inv = load("res://scripts/inventory_manager.gd").new()
	api = SheepAPI.new(gp, inv)
	gp.set_timeblock("110A")
	am = GK3ActionManager.new(api, SheepCompiler.new(SIGS), func(n: String) -> String: return files.get(n, ""))

func _case_of(noun: String, verb: String) -> String:
	return String(am.get_action(noun, verb).get("case", ""))


func _run() -> void:
	_test_timeblock_ranges()
	_test_parsing()
	_test_priority()
	_test_custom_case_ties()
	_test_execution()
	_test_scene_enter_like_r25()
	_test_talk_chaining()

func _test_timeblock_ranges() -> void:
	var r := GK3ActionManager.parse_timeblock_range
	_check(r.call("HAL_ALL.NVC") == {"start": 100, "end": 923}, "_ALL = always")
	_check(r.call("HAL_12ALL") == {"start": 100, "end": 223}, "_12ALL = days 1-2")
	_check(r.call("GLB_23ALL") == {"start": 200, "end": 323}, "_23ALL = days 2-3")
	_check(r.call("HAL110A04P") == {"start": 110, "end": 116}, "110A04P = range")
	_check(r.call("R25106P.NVC") == {"start": 118, "end": 118}, "single timeblock")
	_check(GK3ActionManager.is_action_set_for_timeblock("CEM110A12P.NVC", "110A") and not GK3ActionManager.is_action_set_for_timeblock("CEM110A12P.NVC", "102P"), "range membership")
	_check(GK3ActionManager.is_action_set_for_timeblock("GLB_23ALL.NVC", "207A") and not GK3ActionManager.is_action_set_for_timeblock("GLB_23ALL.NVC", "110A"), "day membership")

func _test_parsing() -> void:
	_fresh()
	var nvc := am.parse_nvc("// header\nDOOR,  OPEN,   ALL,  approach=WalkTo, target=TO_HALL, script={wait SetTimerSeconds(1); SetFlag(\"a,b\");}\n" +
		"LAMP,LOOK,GABE_ALL, Target=lamp01, script={SetFlag(\"x\");\n[LOGIC]\nLAMP_ON = {GetFlag(\"lamp\")\n", "R25110A.NVC")
	_check(nvc.actions.size() == 2, "two actions parsed")
	var door: Dictionary = nvc.actions[0]
	_check(door.noun == "DOOR" and door.case == "ALL" and door.approach == "WalkTo" and door.target == "TO_HALL", "fields parsed")
	_check(door.script != null and String(door.script_text).contains("\"a,b\""), "commas inside scripts don't split entries")
	_check(nvc.actions[1].script != null and nvc.actions[1].approach == "WalkTo", "missing '}' repaired; target implies WalkTo")
	_check(nvc.cases.has("lamp_on"), "LOGIC case compiled")
	_check(int(door.type) == GK3ActionManager.ActionType.TIMEBLOCK, "action type from NVC name")

func _test_priority() -> void:
	_fresh()
	files["TEST_ALL.NVC"] = "\n".join([
		"BED, LOOK, ALL, script={SetFlag(\"all\");}",
		"BED, LOOK, GABE_ALL, script={SetFlag(\"gabe\");}",
		"BED, LOOK, OTR_TIME, script={SetFlag(\"otr\");}",
		"BED, LOOK, 1ST_TIME, script={IncNounVerbCount(\"BED\",\"LOOK\");}",
		"BED, LOOK, TIME_BLOCK_OVERRIDE, script={SetFlag(\"tbo\");}",
		"BED, SIT, ALL, script={SetFlag(\"sit\");}",
		"BED, SIT, GRACE_ALL, script={SetFlag(\"grace\");}",
		"BED, SIT, IS_MADE, script={SetFlag(\"made\");}",
		"[LOGIC]",
		"IS_MADE = {GetFlag(\"made_bed\")}",
	])
	_check(am.add_action_set("TEST_ALL.NVC"), "action set loads")
	_check(_case_of("bed", "look") == "1ST_TIME", "1ST_TIME beats everything on first use")
	gp.inc_noun_verb_count("BED", "LOOK")
	_check(_case_of("BED", "LOOK") == "TIME_BLOCK_OVERRIDE", "TIME_BLOCK_OVERRIDE beats OTR_TIME/GABE_ALL/ALL")
	_check(_case_of("BED", "SIT") == "ALL", "GRACE_ALL not met for Gabriel; custom case false")
	gp.set_flag("made_bed")
	_check(_case_of("BED", "SIT") == "IS_MADE", "met custom case beats ALL")
	gp.set_ego("Grace")
	_check(_case_of("BED", "SIT") == "IS_MADE", "custom case beats GRACE_ALL too")
	gp.clear_flag("made_bed")
	_check(_case_of("BED", "SIT") == "GRACE_ALL", "GRACE_ALL beats ALL for Grace")
	_check(am.get_action("BED", "JUMP").is_empty() and am.get_action("CHAIR", "LOOK").is_empty(), "unknown noun/verb -> no action")
	_check(Array(am.get_verbs_for_noun("bed")) == ["LOOK", "SIT"] or Array(am.get_verbs_for_noun("bed")) == ["SIT", "LOOK"], "verbs for noun")

func _test_custom_case_ties() -> void:
	_fresh()
	files["TST_ALL.NVC"] = "BOX, OPEN, CASE_B, script={SetFlag(\"b\");}\nBOX, OPEN, CASE_A, script={SetFlag(\"a\");}\nBOX, OPEN, CASE_1, script={SetFlag(\"1\");}\nCUP, LOOK, GLOBAL_CASE, script={SetFlag(\"g\");}\n[LOGIC]\nCASE_A = {1}\nCASE_B = {1}\nCASE_1 = {1}\nGLOBAL_CASE = {1}"
	files["TST110A.NVC"] = "CUP, LOOK, SPECIFIC_CASE, script={SetFlag(\"s\");}\n[LOGIC]\nSPECIFIC_CASE = {1}"
	am.add_action_set("TST_ALL.NVC")
	am.add_action_set("TST110A.NVC")
	_check(_case_of("BOX", "OPEN") == "CASE_1", "tie: digit sorts before letters")
	_check(_case_of("CUP", "LOOK") == "SPECIFIC_CASE", "tie: timeblock NVC beats global NVC")

func _test_execution() -> void:
	_fresh()
	files["E_ALL.NVC"] = "DOOR, OPEN, ALL, script={wait SetTimerSeconds(1); SetFlag(\"opened\");}\nMOSELY, Z_CHAT, ALL, script={SetFlag(\"chat\");}\nMOSELY, T_GRAIL, MOSELY_TOPIC, script={SetFlag(\"talked\");}\n[LOGIC]\nMOSELY_TOPIC = {1}"
	am.add_action_set("E_ALL.NVC")
	var finished := []
	_check(am.execute_action("DOOR", "OPEN", func(a: Dictionary) -> void: finished.append(GK3ActionManager.describe(a))), "action starts")
	_check(am.is_action_playing() and not gp.get_flag("opened"), "action waits on its timer")
	_check(not am.execute_action("MOSELY", "Z_CHAT"), "only one action at a time")
	api.advance_time(1.1)
	_check(gp.get_flag("opened") and finished == ["DOOR:OPEN:ALL"] and not am.is_action_playing(), "action finishes, callback fires")
	am.execute_action("MOSELY", "Z_CHAT")
	_check(gp.get_chat_count("MOSELY") == 1, "Z_CHAT increments chat count")
	_check(am.has_topics_left("MOSELY"), "topic available")
	am.execute_action("MOSELY", "T_GRAIL")
	_check(gp.get_topic_count("MOSELY", "T_GRAIL") == 1 and not am.has_topics_left("MOSELY"), "topics count and are offered once")
	_check(not am.execute_action("NOBODY", "LOOK"), "missing action returns false")

func _test_scene_enter_like_r25() -> void:
	# Mirrors R25: _ALL "ALL" enter vs 110A "TIME_BLOCK_START" custom case on first visit.
	_fresh()
	files["R25_ALL.NVC"] = "SCENE, ENTER, ALL, script={SetFlag(\"PlaceEgo\");}"
	files["R25110A.NVC"] = "SCENE, ENTER, TIME_BLOCK_START, script={SetFlag(\"YawnScene\");}\n[LOGIC]\nTIME_BLOCK_START ={(GetEgoCurrentLocationCount() == 1)}"
	am.add_action_set("R25_ALL.NVC")
	am.add_action_set("R25110A.NVC")
	gp.set_location("R25")
	gp.inc_location_count("Gabriel", "R25")
	am.execute_action("SCENE", "ENTER")
	_check(gp.get_flag("YawnScene") and not gp.get_flag("PlaceEgo"), "first entry plays the timeblock-start scene")
	gp.inc_location_count("Gabriel", "R25")
	am.execute_action("SCENE", "ENTER")
	_check(gp.get_flag("PlaceEgo"), "later entries fall back to ALL")

# gengine OnActionExecuteFinished chaining after user actions.
func _test_talk_chaining() -> void:
	_fresh()
	files["T_ALL.NVC"] = "
".join([
		"EMILIO, TALK, ALL, script={SetFlag(\"hello\");}",
		"EMILIO, T_WEATHER, ALL, script={SetFlag(\"weather\");}",
		"EMILIO, T_GRAIL, ALL",
		"EMILIO, CANCEL, ALL",
		"EMILIO, Z_CHAT, ALL",
		"PHONE, PICKUP, ALL, talkto=EMILIO",
		"JEAN, TALK, ALL",
		"BELL, RING, ALL, talkto=JEAN",
		"SCENE, TICK, ALL, script={SetFlag(\"ticked\");}",
	])
	am.add_action_set("T_ALL.NVC")
	var bars := []
	am.topic_bar_requested.connect(func(n: String) -> void: bars.append(n))
	var calls := []
	api.vm.register_sys_func("CallSheep", func(sheep: String, fn: String) -> void: calls.append("%s:%s" % [sheep, fn]), true)

	am.execute_action("EMILIO", "TALK")
	_check(bars == ["EMILIO"], "TALK finishes -> topic bar for the noun")
	var topic_verbs := am.get_topic_bar_actions("EMILIO").map(func(a: Dictionary) -> String: return String(a.verb).to_upper())
	topic_verbs.sort()
	_check(topic_verbs == ["CANCEL", "T_GRAIL", "T_WEATHER"], "topic bar: topics + the NVC's custom CANCEL (got %s)" % [topic_verbs])
	am.execute_action("EMILIO", "T_WEATHER")
	_check(bars == ["EMILIO", "EMILIO"] and gp.get_flag("weather"), "a topic finishes -> topic bar again")
	_check(am.get_topic_bar_actions("EMILIO").size() == 2, "a played topic is not offered again")

	bars.clear()
	am.execute_action("PHONE", "PICKUP")
	_check(gp.get_flag("hello") and bars == ["EMILIO"], "talkTo with topics left -> runs X's TALK (which then shows X's topics)")
	bars.clear()
	am.execute_action("BELL", "RING")
	_check(bars == ["JEAN"], "talkTo without topics left -> X's topic bar (empty: the owner ends the conversation)")
	_check(am.get_topic_bar_actions("JEAN").is_empty(), "no topics -> empty topic bar")

	bars.clear()
	am.execute_action("EMILIO", "Z_CHAT")
	_check(bars.is_empty() and calls == ["GLB_ALL:CodeCallEndConv$"], "Z_CHAT ends the conversation (GLB_ALL CodeCallEndConv$)")
	_check(not am.is_action_playing(), "end-conversation action finished")

	bars.clear()
	am.in_conversation = func() -> bool: return true
	am.execute_action("SCENE", "TICK")
	_check(bars == ["SCENE"], "any user action during a conversation -> topic bar")
	bars.clear()
	_check(am.execute_background_action("SCENE", "TICK") and bars.is_empty(), "background (timer) actions don't chain")
	am.in_conversation = func() -> bool: return false
