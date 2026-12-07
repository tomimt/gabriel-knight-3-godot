extends SceneTree

# GK3HintRules (scripts/hint_rules.gd): driving-map hint locations per
# timeblock (gengine HintManager::ShowHint). Synthetic game state.
# Run with: godot --headless --path <project> --script res://tests/test_hint_rules.gd

var _checks := 0
var _failures := 0
var nv := {}
var topics := {}
var vars := {}
var flags := {}
var items := {}
var at := {}
var visits := {}

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: ", label)

func _reset() -> void:
	nv = {}; topics = {}; vars = {}; flags = {}; items = {}; at = {}; visits = {}

func _q() -> Dictionary:
	return {
		"nv": func(n: String, v: String) -> int: return int(nv.get(n.to_upper() + "|" + v.to_upper(), 0)),
		"topic": func(n: String, t: String) -> int: return int(topics.get(n.to_upper() + "|" + t.to_upper(), 0)),
		"var": func(n: String) -> int: return int(vars.get(n.to_upper(), 0)),
		"flag": func(n: String) -> bool: return bool(flags.get(n.to_upper(), false)),
		"has_item": func(i: String) -> bool: return bool(items.get(i.to_upper(), false)),
		"actor_at": func(a: String, l: String) -> bool: return at.get(a.to_upper(), "") == l.to_upper(),
		"location_count": func(a: String, l: String) -> int: return int(visits.get(a.to_upper() + "|" + l.to_upper(), 0)),
	}

func _hints(tb: String) -> Array:
	return Array(GK3HintRules.hint_locations(tb, _q()))

func _init() -> void:
	_reset()
	_check(_hints("110A").is_empty(), "no hints outside the listed timeblocks")
	_check(_hints("102P") == ["PLO", "LHE", "TR1"], "102P fresh: lot, Larry, train")
	nv = { "BUTHANE|FOLLOW": 1, "WILKES|FOLLOW": 1, "ARRIVALS_IN_CU|THINK": 1, "TAXI_DRIVER|WALLET": 2 }
	topics = { "LARRY|T_TEMPLARS": 2 }
	_check(_hints("102P").is_empty(), "102P all done: nothing")
	_check(_hints("104P") == ["PLO"], "104P: Wilkes/binoculars still to do")
	topics["WILKES|T_INTRODUCE"] = 1
	nv["VIEW_OF_LHOMME_MORE|BINOCULARS"] = 1
	_check(_hints("104P") == ["RLC"], "104P all done: back to RLC")
	nv.erase("ARRIVALS_IN_CU|THINK")
	topics["MARCIE|T_TRAIN_FROM_NAPLES"] = 1
	_check(_hints("104P") == ["RLC"], "104P: Marcie counts as investigating the train")

	_reset()
	for entry: Array in [[0, "RLC"], [3, "RLC"], [4, "PLO"], [5, "LHE"], [6, "RLC"]]:
		vars = { "TWOMENSTATE": entry[0] }
		_check(_hints("106P") == [entry[1]], "106P TwoMenState %d -> %s" % entry)

	_reset()
	_check(_hints("202P") == ["LHE", "ARM"], "202P first part")
	vars = { "FIVEMINTIMER202P": 6 }
	nv = { "KNEE_INDENTS|THINK": 2 }
	at = { "ESTELLE": "MAP" }
	_check(_hints("202P") == ["PLO", "RLC"], "202P: follow Estelle, talk to Grace and Mosely")
	at = {}
	topics = { "GRACE_N_MOSE|T_BOOK": 2 }
	_check(_hints("202P") == ["RLC", "CSE"], "202P: wake-up call/ID and Montreaux")
	topics["JEAN|T_WAKEUPCALL"] = 1
	items = { "FAKE_ID_REPORTER": true }
	topics["MONTREAUX|T_VITICULTURE"] = 2
	_check(_hints("202P") == ["RLC"], "202P all done: back to R25")
	items["FAKE_ID_NYT_REP"] = true
	_check(_hints("202P") == ["RLC", "RLC"], "202P: an NYT ID isn't a good ID")

	_reset()
	_check(_hints("202A") == ["PLO"], "202A without the manuscript")
	items = { "BLOODLINE_MANUSCRIPT": true }
	_check(_hints("202A") == ["RLC"], "202A with it")

	_reset()
	_check(_hints("307A") == ["RLC", "LER"], "307A fresh")
	flags = { "USECOORDLER": true }
	nv = { "CLUE_NOTE_1|PICKUP": 1 }
	_check(_hints("307A") == ["RLC"], "307A: L'Ermitage done")

	_reset()
	_check(_hints("310A") == ["LHE", "LHM"], "310A fresh")
	topics = { "LARRY|T_MANUSCRIPT": 1 }
	visits = { "GABRIEL|WDB": 1 }
	_check(_hints("310A") == ["RLC"], "310A done")

	_reset()
	_check(_hints("312P") == ["RLC", "MCB", "BEC"], "312P fresh")
	flags = { "MARKEDTHESITE": true }
	_check(_hints("312P") == ["RLC", "MCB", "BEC", "TRE"], "312P: the site is on the map")
	nv = { "CLUE_NOTE_2|PICKUP": 1, "CLUE_NOTE_3|PICKUP": 1, "CLUE_NOTE_4|PICKUP": 1 }
	_check(_hints("312P") == ["RLC", "WOD", "PLO"], "312P: binoculars, then spy on Buchelli")
	items = { "BINOCULARS": true }
	nv["VIEW_OF_ORANGE_ROCK|BINOCULARS"] = 1
	_check(_hints("312P") == ["RLC"], "312P all done")

	_reset()
	_check(_hints("303P") == ["BMB"], "303P: get the manuscript")
	items = { "BLOODLINE_MANUSCRIPT": true }
	_check(_hints("303P") == ["RLC"], "303P: meet Prince James")
	visits = { "GABRIEL|BET": 1 }
	_check(_hints("303P") == ["CSE"], "303P: confront Montreaux")
	_check(_hints("303p") == ["CSE"], "timeblock is case-insensitive")
	_check(Array(GK3HintRules.hint_locations("102P", {})) == ["PLO", "LHE", "TR1"], "missing queries read as 0 / false")
	print("hint rules tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)
