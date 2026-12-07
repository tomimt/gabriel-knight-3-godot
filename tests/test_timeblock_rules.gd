extends SceneTree

# Checks for scripts/timeblock_rules.gd (GK3TimeblockRules, GK3.exe
# FUN_00492266): every timeblock chains to the next, the location gate, each
# condition kind, the 210A location rewrite, chaining through consecutive
# complete timeblocks, the "never an earlier timeblock" guard, and full
# walk-throughs of 110A, 112P, 102P and 104P.
# Run with: godot --headless --path <project> --script res://tests/test_timeblock_rules.gd

var checks := 0
var failures := 0
var items := {}

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _rules(tb: String, location: String) -> GK3TimeblockRules:
	var gp = load("res://scripts/game_progress.gd").new()
	gp.set_ego("GABRIEL")
	gp.set_timeblock(tb)
	gp.set_location(location)
	var rules := GK3TimeblockRules.new()
	rules.progress = gp
	items.clear()
	rules.has_item = func(item: String) -> bool: return items.has(item.to_upper())
	return rules

func _init() -> void:
	_test_chain()
	_test_110a_112p()
	_test_102p_104p()
	_test_day2()
	_test_day3()
	_test_chaining()
	print("timeblock_rules tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

func _test_chain() -> void:
	var order: Array = GK3TimeblockRules.ORDER
	check(GK3TimeblockRules.RULES.size() == order.size() - 1, "one rule per timeblock before the finale")
	for i in order.size() - 1:
		check(str(GK3TimeblockRules.RULES.get(order[i], {}).get("next", "")) == order[i + 1], "%s -> %s" % [order[i], order[i + 1]])
	check(GK3TimeblockRules.new().check().is_empty(), "no progress: nothing")
	check(_rules("309P", "R25").check().is_empty(), "309P has no rule")
	check(not _rules("110A", "RC1").holds(["bogus"]), "unknown condition is false")

func _test_110a_112p() -> void:
	var r := _rules("110A", "RC1")
	var gp = r.progress
	check(r.check().is_empty(), "110A: nothing done")
	gp.inc_noun_verb_count("COFFEE_POT", "POUR")
	gp.inc_noun_verb_count("SAN_GREAL_WORDS", "LOOK")
	gp.inc_noun_verb_count("REGISTER", "READ")
	gp.inc_noun_verb_count("OTR_PHONE_1", "PRINCE_JAMES_CARD")   # any of the three phones
	gp.inc_topic_count("BUTHANE", "T_CHECK_IN")
	gp.inc_topic_count("GIRARD", "T_HOLY_GRAIL")
	gp.inc_topic_count("LADY_H_ESTELLE", "T_INTRODUCE")
	gp.inc_topic_count("EMILIO", "T_INTRODUCE")
	check(r.check().is_empty(), "110A: Buthane check-in asked once")
	gp.inc_topic_count("BUTHANE", "T_CHECK_IN")
	var result := r.check()
	check(result.get("timeblock", "") == "112P" and result.get("location", "x") == "", "110A -> 112P")
	gp.set_location("R25")
	check(_fresh(gp).check().is_empty(), "110A: only at RC1")

	r = _rules("112P", "rc1")
	gp = r.progress
	gp.inc_topic_count("ABBE", "T_TEMPLARS")
	gp.inc_topic_count("MOSELY", "T_GRACE")
	gp.inc_topic_count("MOSELY", "T_SCHATTENJAGER")
	gp.inc_noun_verb_count("REGISTER", "READ")
	check(r.check().is_empty(), "112P: register read once, no room switch")
	gp.set_flag("SeenLHRoomSwitch")
	check(r.check().get("timeblock", "") == "102P", "112P: room switch seen (location case-insensitive)")

func _fresh(gp) -> GK3TimeblockRules:
	var r := GK3TimeblockRules.new()
	r.progress = gp
	return r

func _test_102p_104p() -> void:
	var r := _rules("102P", "MAP")
	var gp = r.progress
	gp.inc_topic_count("LARRY", "T_TEMPLARS")
	gp.inc_noun_verb_count("WILKES", "FOLLOW")
	gp.inc_noun_verb_count("BUTHANE", "FOLLOW")
	check(r.check().is_empty(), "102P: FOLLOW 1 (chases not finished on the map)")
	gp.inc_noun_verb_count("WILKES", "FOLLOW")
	gp.inc_noun_verb_count("BUTHANE", "FOLLOW")
	check(r.check().get("timeblock", "") == "104P", "102P: Larry + both chases")

	r = _rules("104P", "MOP")
	gp = r.progress
	gp.inc_topic_count("LARRY", "T_TEMPLARS")
	gp.inc_topic_count("WILKES", "T_INTRODUCE")
	gp.inc_noun_verb_count("VIEW_OF_LHOMME_MORE", "BINOCULARS")
	check(r.check().is_empty(), "104P: needs the train station lead too")
	gp.inc_noun_verb_count("ARRIVALS_IN_CU", "THINK")
	check(r.check().is_empty(), "104P: lead needs the taxi driver bribe")
	gp.inc_noun_verb_count("TAXI_DRIVER", "WALLET")
	check(r.check().get("timeblock", "") == "106P", "104P complete")

func _test_day2() -> void:
	var r := _rules("106P", "R25")
	r.progress.inc_topic_count("GRACE_N_MOSE", "T_ABBE")
	r.progress.set_game_variable("HandshakeSteps", 5)
	check(r.check().is_empty(), "106P: handshake not finished")
	r.progress.set_game_variable("HandshakeSteps", 6)
	check(r.check().get("timeblock", "") == "207A", "106P complete")

	r = _rules("207A", "R25")
	r.progress.inc_topic_count("BUTHANE", "T_LE_SERPENT_ROUGE")
	r.progress.inc_topic_count("MOSELY", "T_TREASURE")
	check(r.check().get("timeblock", "") == "210A", "207A: both topics exactly once")
	r.progress.inc_topic_count("MOSELY", "T_TREASURE")
	check(_fresh(r.progress).check().is_empty(), "207A: topic_is is exact")

	r = _rules("210A", "LBY")
	var gp = r.progress
	for nv in [["PARCHMENTS", "PICKUP"], ["GUN_CASE", "OPEN"], ["MAGAZINE", "READ"], ["MAP_IN_CLOSET", "PICKUP"], ["MAID", "FOLLOW"]]:
		gp.inc_noun_verb_count(nv[0], nv[1])
	check(r.check().is_empty(), "210A: parchments / map picked up once")
	gp.inc_noun_verb_count("PARCHMENTS", "PICKUP")
	gp.inc_noun_verb_count("MAP_IN_CLOSET", "PICKUP")
	var result := r.check()
	check(result.get("timeblock", "") == "212P" and result.get("location", "") == "CSE", "210A -> 212P at CSE")

	r = _rules("202P", "R25")
	r.progress.set_game_variable("FiveMinTimer202p", 7)
	check(r.check().is_empty(), "202P: Estelle not followed")
	r.progress.inc_noun_verb_count("ESTELLE", "FOLLOW")
	check(r.check().get("timeblock", "") == "205P", "202P complete")

	r = _rules("205P", "HAL")
	r.progress.set_game_variable("LSRState", 5)
	check(r.check().is_empty(), "205P: LSRState 5")
	r.progress.set_game_variable("LSRState", 7)
	check(r.check().get("timeblock", "") == "202A", "205P: LSRState >= 6")

	r = _rules("202A", "R25")
	check(r.check().is_empty(), "202A: no manuscript")
	items["BLOODLINE_MANUSCRIPT"] = true
	check(r.check().get("timeblock", "") == "307A", "202A: manuscript")

func _test_day3() -> void:
	var r := _rules("307A", "HAL")
	r.progress.set_flag("End307a")
	check(r.check().get("timeblock", "") == "310A", "307A flag")
	r = _rules("310A", "R25")
	for topic in ["T_WILKES", "T_UNICORN", "T_THRONE", "T_MANUSCRIPT", "T_PRINCE_JAMES_MEN"]:
		r.progress.inc_topic_count("GRACE", topic)
	check(r.check().is_empty(), "310A: needs T_HOLY_GRAIL too")
	r.progress.inc_topic_count("GRACE", "T_HOLY_GRAIL")
	check(r.check().get("timeblock", "") == "312P", "310A complete")
	r = _rules("312P", "DIN")
	r.progress.inc_noun_verb_count("VIEW_OF_ORANGE_ROCK", "BINOCULARS")
	check(r.check().is_empty(), "312P: binoculars 1")
	r.progress.inc_noun_verb_count("VIEW_OF_ORANGE_ROCK", "BINOCULARS")
	check(r.check().get("timeblock", "") == "303P", "312P: binoculars exactly 2")
	r = _rules("306P", "R25")
	check(r.check().is_empty(), "306P: R27 not visited")
	r.progress.inc_location_count("GABRIEL", "R27")
	check(r.check().get("timeblock", "") == "309P", "306P: visited R27")

func _test_chaining() -> void:
	# 106P and 207A both complete at R25: one change straight to 210A (FUN_005206ad loop).
	var r := _rules("106P", "R25")
	r.progress.set_game_variable("HandshakeSteps", 6)
	r.progress.inc_topic_count("GRACE_N_MOSE", "T_ABBE")
	r.progress.inc_topic_count("BUTHANE", "T_LE_SERPENT_ROUGE")
	r.progress.inc_topic_count("MOSELY", "T_TREASURE")
	check(r.check().get("timeblock", "") == "210A", "chains 106P -> 207A -> 210A")
	check(r.last_completed == "207A", "last completed recorded")
	var guard := _rules("110A", "RC1")
	guard.last_completed = "112P"
	for nv in [["COFFEE_POT", "POUR"], ["SAN_GREAL_WORDS", "LOOK"], ["REGISTER", "READ"], ["PHONE", "PRINCE_JAMES_CARD"]]:
		guard.progress.inc_noun_verb_count(nv[0], nv[1])
	for t in [["BUTHANE", "T_CHECK_IN"], ["BUTHANE", "T_CHECK_IN"], ["GIRARD", "T_HOLY_GRAIL"], ["LADY_H_ESTELLE", "T_INTRODUCE"], ["EMILIO", "T_INTRODUCE"]]:
		guard.progress.inc_topic_count(t[0], t[1])
	check(guard.check().is_empty(), "never completes a timeblock before the last completed one")
