extends Node

# GameProgress — GK3 game-state singleton (score, timeblocks, flags, counters).
#
# Evidence from GK3.exe (docs/reverse-engineering/gk3-game-logic-analysis.md):
# - Max score is 965; score events are label-keyed and deduplicated
#   (labels like "e_110a_r25_tape").
# - Flag names are case-insensitive; unknown names resolve to an "Unknown"
#   sentinel index and reads return false (never crash).
# - Timeblocks are "day + hour + AM/PM" strings, e.g. "110A" = day 1, 10 AM.
#
# Register as an AutoLoad named "GameProgress" (see project.godot).

signal score_changed(new_score: int)
signal timeblock_changed(new_timeblock: String, last_timeblock: String)
signal flag_changed(flag_name: String, is_set: bool)

const MAX_SCORE := 965

var _score := 0
var _score_events := {}      # label (lower) -> points already awarded
var _flags := {}             # name (lower) -> bool
var _game_variables := {}    # name (lower) -> int
var _chat_counts := {}       # noun (lower) -> int
var _topic_counts := {}      # "noun|topic" (lower) -> int
var _noun_verb_counts := {}  # "noun|verb" (lower) -> int

var _timeblock := ""
var _last_timeblock := ""
var _changing_timeblock := false


# ---- Score ----

func get_score() -> int:
	return _score

func get_max_score() -> int:
	return MAX_SCORE

func set_score(score: int) -> void:
	_score = clampi(score, 0, MAX_SCORE)
	score_changed.emit(_score)

func increase_score(points: int) -> void:
	set_score(_score + points)

# Awards points for a named score event once (deduplicated by label).
# Matches gengine GameProgress::ChangeScore label semantics.
func change_score(label: String, points: int) -> void:
	var key := label.to_lower()
	if _score_events.has(key):
		return
	_score_events[key] = points
	increase_score(points)

func has_score_event(label: String) -> bool:
	return _score_events.has(label.to_lower())


# ---- Timeblock ----

func get_timeblock() -> String:
	return _timeblock

func get_last_timeblock() -> String:
	return _last_timeblock

func is_changing_timeblock() -> bool:
	return _changing_timeblock

# "110A" = day 1, 10 AM. "102P" = day 1, 2 PM.
func set_timeblock(timeblock: String) -> void:
	if timeblock == _timeblock:
		return
	_last_timeblock = _timeblock
	_timeblock = timeblock
	timeblock_changed.emit(_timeblock, _last_timeblock)

func begin_timeblock_change() -> void:
	_changing_timeblock = true

func end_timeblock_change(new_timeblock: String) -> void:
	_changing_timeblock = false
	set_timeblock(new_timeblock)

static func parse_timeblock(timeblock: String) -> Dictionary:
	# Returns { day: int, hour24: int, ampm: String } or empty on failure.
	var tb := timeblock.strip_edges().to_upper()
	if tb.length() < 3:
		return {}
	var suffix := tb.right(1)
	if suffix != "A" and suffix != "P":
		return {}
	var digits := tb.left(-1)
	if not digits.is_valid_int():
		return {}
	# GK3: day is all but the last two digits; hour is last two digits (12h clock).
	var day := digits.left(-2).to_int()
	var hour12 := digits.right(2).to_int()
	if hour12 < 1 or hour12 > 12:
		return {}
	var hour24 := hour12 % 12
	if suffix == "P":
		hour24 += 12
	return { "day": day, "hour24": hour24, "ampm": suffix }

func get_timeblock_display_name() -> String:
	return get_timeblock_display_name_for(_timeblock)

static func get_timeblock_display_name_for(timeblock: String) -> String:
	var parsed := parse_timeblock(timeblock)
	if parsed.is_empty():
		return timeblock
	return "Day %d, %d:%s" % [parsed.day, parsed.hour24, "AM" if parsed.ampm == "A" else "PM"]


# ---- Flags (case-insensitive; unknown names read as false) ----

func get_flag(flag_name: String) -> bool:
	return _flags.get(flag_name.to_lower(), false)

func set_flag(flag_name: String) -> void:
	var key := flag_name.to_lower()
	if _flags.get(key, false):
		return
	_flags[key] = true
	flag_changed.emit(flag_name, true)

func clear_flag(flag_name: String) -> void:
	var key := flag_name.to_lower()
	if not _flags.get(key, false):
		return
	_flags[key] = false
	flag_changed.emit(flag_name, false)


# ---- General-purpose game variables ----

func get_game_variable(var_name: String) -> int:
	return _game_variables.get(var_name.to_lower(), 0)

func set_game_variable(var_name: String, value: int) -> void:
	_game_variables[var_name.to_lower()] = value

func inc_game_variable(var_name: String) -> void:
	var key := var_name.to_lower()
	_game_variables[key] = _game_variables.get(key, 0) + 1


# ---- Chat / topic / noun-verb counts (dialogue + interaction tracking) ----

func get_chat_count(noun: String) -> int:
	return _chat_counts.get(noun.to_lower(), 0)

func inc_chat_count(noun: String) -> void:
	var key := noun.to_lower()
	_chat_counts[key] = _chat_counts.get(key, 0) + 1

func get_topic_count(noun: String, topic: String) -> int:
	return _topic_counts.get(_topic_key(noun, topic), 0)

func inc_topic_count(noun: String, topic: String) -> void:
	var key := _topic_key(noun, topic)
	_topic_counts[key] = _topic_counts.get(key, 0) + 1

func get_noun_verb_count(noun: String, verb: String) -> int:
	return _noun_verb_counts.get(_noun_verb_key(noun, verb), 0)

func inc_noun_verb_count(noun: String, verb: String) -> void:
	var key := _noun_verb_key(noun, verb)
	_noun_verb_counts[key] = _noun_verb_counts.get(key, 0) + 1

static func _topic_key(noun: String, topic: String) -> String:
	return "%s|%s" % [noun.to_lower(), topic.to_lower()]

static func _noun_verb_key(noun: String, verb: String) -> String:
	return "%s|%s" % [noun.to_lower(), verb.to_lower()]


# ---- Persistence ----

func save_state(path: String = "user://game_progress.cfg") -> bool:
	var cfg := ConfigFile.new()
	cfg.set_value("score", "score", _score)
	cfg.set_value("score", "events", _score_events)
	cfg.set_value("flags", "flags", _flags)
	cfg.set_value("variables", "values", _game_variables)
	cfg.set_value("counts", "chat", _chat_counts)
	cfg.set_value("counts", "topic", _topic_counts)
	cfg.set_value("counts", "noun_verb", _noun_verb_counts)
	cfg.set_value("timeblock", "current", _timeblock)
	cfg.set_value("timeblock", "last", _last_timeblock)
	return cfg.save(path) == OK

func load_state(path: String = "user://game_progress.cfg") -> bool:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return false
	_score = int(cfg.get_value("score", "score", 0))
	_score_events = cfg.get_value("score", "events", {})
	_flags = cfg.get_value("flags", "flags", {})
	_game_variables = cfg.get_value("variables", "values", {})
	_chat_counts = cfg.get_value("counts", "chat", {})
	_topic_counts = cfg.get_value("counts", "topic", {})
	_noun_verb_counts = cfg.get_value("counts", "noun_verb", {})
	_timeblock = String(cfg.get_value("timeblock", "current", ""))
	_last_timeblock = String(cfg.get_value("timeblock", "last", ""))
	return true

func reset() -> void:
	_score = 0
	_score_events.clear()
	_flags.clear()
	_game_variables.clear()
	_chat_counts.clear()
	_topic_counts.clear()
	_noun_verb_counts.clear()
	_timeblock = ""
	_last_timeblock = ""
	_changing_timeblock = false
