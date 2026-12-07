extends SceneTree

# Standalone checks for scripts/game_progress.gd.
# Run with: godot --headless --path <project> --script res://tests/test_game_progress.gd

var _failures := 0
var _checks := 0

func _init() -> void:
	_run()
	print("game_progress tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _run() -> void:
	var gp = load("res://scripts/game_progress.gd").new()
	root.add_child(gp)

	# Score
	_check(gp.get_score() == 0, "initial score 0")
	_check(gp.get_max_score() == 965, "max score 965")
	gp.increase_score(10)
	_check(gp.get_score() == 10, "score after increase")
	gp.set_score(2000)
	_check(gp.get_score() == 965, "score clamped to max")
	gp.set_score(-5)
	_check(gp.get_score() == 0, "score clamped to 0")

	# Score events dedupe by label (case-insensitive)
	gp.reset()
	gp.change_score("e_110a_r25_tape", 20)
	gp.change_score("E_110A_R25_TAPE", 20)
	_check(gp.get_score() == 20, "score event awarded once")
	_check(gp.has_score_event("e_110a_r25_tape"), "has_score_event")

	# Flags: case-insensitive, unknown reads false
	_check(not gp.get_flag("NeverSet"), "unknown flag reads false")
	gp.set_flag("MetGrace")
	_check(gp.get_flag("metgrace"), "flag get case-insensitive")
	_check(gp.get_flag("METGRACE"), "flag get upper")
	gp.clear_flag("MetGrace")
	_check(not gp.get_flag("metgrace"), "flag cleared")

	# Game variables
	_check(gp.get_game_variable("MissingVar") == 0, "missing var reads 0")
	gp.set_game_variable("BookCount", 3)
	_check(gp.get_game_variable("bookcount") == 3, "var set/get")
	gp.inc_game_variable("BookCount")
	_check(gp.get_game_variable("BOOKCOUNT") == 4, "var inc")

	# Counters
	_check(gp.get_chat_count("Grace") == 0, "chat count starts 0")
	gp.inc_chat_count("Grace")
	gp.inc_chat_count("grace")
	_check(gp.get_chat_count("GRACE") == 2, "chat count case-insensitive")
	gp.inc_topic_count("Grace", "Serres")
	_check(gp.get_topic_count("grace", "serres") == 1, "topic count")
	gp.inc_noun_verb_count("Tape", "Play")
	_check(gp.get_noun_verb_count("tape", "play") == 1, "noun-verb count")

	# Timeblock parsing
	var p = gp.parse_timeblock("110A")
	_check(p.get("day") == 1 and p.get("hour24") == 10, "parse 110A")
	p = gp.parse_timeblock("102P")
	_check(p.get("day") == 1 and p.get("hour24") == 14, "parse 102P")
	p = gp.parse_timeblock("312A")
	_check(p.get("day") == 3 and p.get("hour24") == 0, "parse 312A (midnight)")
	p = gp.parse_timeblock("212P")
	_check(p.get("day") == 2 and p.get("hour24") == 12, "parse 212P (noon)")
	_check(gp.parse_timeblock("junk").is_empty(), "invalid timeblock empty")
	_check(gp.parse_timeblock("113A").is_empty(), "invalid hour 13 rejected")

	# Timeblock change signals
	gp.reset()
	var seen := []
	gp.timeblock_changed.connect(func(n, l): seen.append([n, l]))
	gp.set_timeblock("110A")
	gp.set_timeblock("102P")
	_check(seen.size() == 2, "timeblock signal fired twice")
	_check(seen[1][0] == "102P" and seen[1][1] == "110A", "signal carries new and last")
	_check(gp.get_timeblock() == "102P", "current timeblock")
	_check(gp.get_last_timeblock() == "110A", "last timeblock")
	_check(gp.get_timeblock_display_name() == "Day 1, 14:PM", "display name")

	# Save / load roundtrip
	gp.reset()
	gp.set_timeblock("110A")
	gp.set_flag("MetGrace")
	gp.change_score("e_test", 5)
	var path := "user://test_game_progress.cfg"
	_check(gp.save_state(path), "save ok")
	var gp2 = load("res://scripts/game_progress.gd").new()
	root.add_child(gp2)
	_check(gp2.load_state(path), "load ok")
	_check(gp2.get_timeblock() == "110A", "loaded timeblock")
	_check(gp2.get_flag("metgrace"), "loaded flag")
	_check(gp2.get_score() == 5, "loaded score")
	gp2.queue_free()
	gp.queue_free()
