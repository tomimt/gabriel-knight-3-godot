extends Node

# GameProgress — GK3 game-state singleton (score, timeblocks, flags, counters).
#
# Evidence from GK3.exe (docs/reverse-engineering/gk3-game-logic-analysis.md):
# - Max score is 965; score events are label-keyed and deduplicated
#   (labels like "e_110a_r25_tape").
# - Flag names are case-insensitive; unknown names resolve to an "Unknown"
#   sentinel index and reads return false (never crash).
# - Timeblocks are "day + hour + AM/PM" strings, e.g. "110A" = day 1, 10 AM.
# - Score event points live in a table hard-coded in GK3.exe (385 events); load it
#   with set_score_table(GK3ExeTables.load_score_table(...)).
# - Noun-verb and topic counts are per ego actor (gengine GameProgress keys them
#   by Scene::GetEgoName(); the *Both sysfuncs update Gabriel and Grace).
# - Location state mirrors gengine LocationManager: current/last location, actor
#   locations (absent = offstage), visit counts per actor+location overall and
#   per actor+location+timeblock.
#
# Register as an AutoLoad named "GameProgress" (see project.godot).

signal score_changed(new_score: int)
signal timeblock_changed(new_timeblock: String, last_timeblock: String)
signal flag_changed(flag_name: String, is_set: bool)
signal ego_changed(ego_name: String)
signal location_changed(new_location: String, last_location: String)

const MAX_SCORE := 965
const DEFAULT_EGO := "Gabriel"

var _score := 0
var _score_events := {}      # label (lower) -> points already awarded
var _score_table := {}       # label (lower) -> points (from GK3.exe)
var _flags := {}             # name (lower) -> bool
var _game_variables := {}    # name (lower) -> int
var _chat_counts := {}       # noun (lower) -> int
var _topic_counts := {}      # "actor|noun|topic" (lower) -> int
var _noun_verb_counts := {}  # "actor|noun|verb" (lower) -> int

var _timeblock := ""
var _last_timeblock := ""
var _changing_timeblock := false

var _ego := DEFAULT_EGO
var _location := ""
var _last_location := ""
var _actor_locations := {}            # actor (lower) -> location (lower); absent = offstage
var _location_counts := {}            # "actor|location" (lower) -> visits, all timeblocks
var _location_timeblock_counts := {}  # "actor|location|timeblock" (lower) -> visits
# Port addition ("hints everywhere", GK3HintPanel): hint step id -> hints revealed.
# Saved with the game, so a reloaded save doesn't hand out the solution again.
var hint_tiers := {}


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
# With points < 0 (the Sheep ChangeScore path) the points come from the score
# table; labels missing from it are rejected ("Illegal score name" in gengine).
# Returns true if points were awarded.
func change_score(label: String, points := -1) -> bool:
	var key := label.to_lower()
	if points < 0:
		if not _score_table.has(key):
			push_error("GameProgress: illegal score name '%s'" % label)
			return false
		points = _score_table[key]
	if _score_events.has(key):
		return false
	_score_events[key] = points
	increase_score(points)
	return true

# label -> points, as returned by GK3ExeTables.load_score_table.
func set_score_table(table: Dictionary) -> void:
	_score_table.clear()
	for label: String in table:
		_score_table[label.to_lower()] = int(table[label])

func get_score_table_size() -> int:
	return _score_table.size()

func is_valid_score_event(label: String) -> bool:
	return _score_table.has(label.to_lower())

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
	# Chat counts are reset on time block change (gengine GameProgress::SetTimeblock).
	_chat_counts.clear()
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
	# The fallback when ESTRINGS has no "Day<timeblock>" text: "Day 2, 2:00 PM".
	var hour12 := int(parsed.hour24) % 12
	return "Day %d, %d:00 %s" % [parsed.day, 12 if hour12 == 0 else hour12, "AM" if parsed.ampm == "A" else "PM"]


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

# Topic and noun-verb counts are tracked per actor; actor "" = the current ego.

func get_chat_count(noun: String) -> int:
	return _chat_counts.get(noun.to_lower(), 0)

func inc_chat_count(noun: String) -> void:
	var key := noun.to_lower()
	_chat_counts[key] = _chat_counts.get(key, 0) + 1

func set_chat_count(noun: String, count: int) -> void:
	_chat_counts[noun.to_lower()] = count

func get_topic_count(noun: String, topic: String, actor := "") -> int:
	return _topic_counts.get(_actor_key(actor, noun, topic), 0)

func inc_topic_count(noun: String, topic: String, actor := "") -> void:
	var key := _actor_key(actor, noun, topic)
	_topic_counts[key] = _topic_counts.get(key, 0) + 1

func set_topic_count(noun: String, topic: String, count: int, actor := "") -> void:
	_topic_counts[_actor_key(actor, noun, topic)] = count

func get_noun_verb_count(noun: String, verb: String, actor := "") -> int:
	return _noun_verb_counts.get(_actor_key(actor, noun, verb), 0)

func inc_noun_verb_count(noun: String, verb: String, actor := "") -> void:
	var key := _actor_key(actor, noun, verb)
	_noun_verb_counts[key] = _noun_verb_counts.get(key, 0) + 1

func set_noun_verb_count(noun: String, verb: String, count: int, actor := "") -> void:
	_noun_verb_counts[_actor_key(actor, noun, verb)] = count

func _actor_key(actor: String, a: String, b: String) -> String:
	return "%s|%s|%s" % [(actor if actor != "" else _ego).to_lower(), a.to_lower(), b.to_lower()]


# ---- Ego (the player-controlled actor: "Gabriel" or "Grace") ----

func get_ego() -> String:
	return _ego

func is_ego(actor: String) -> bool:
	return _ego.nocasecmp_to(actor) == 0

func set_ego(actor: String) -> void:
	if actor.is_empty() or _ego == actor:
		return
	_ego = actor
	ego_changed.emit(_ego)


# ---- Locations (gengine LocationManager state; codes are 3 letters, e.g. "R25") ----

func get_location() -> String:
	return _location

func get_last_location() -> String:
	return _last_location

func set_location(location: String) -> void:
	if location == _location:
		return
	_last_location = _location
	_location = location
	location_changed.emit(_location, _last_location)

func get_actor_location(actor: String) -> String:
	return _actor_locations.get(actor.to_lower(), "")

func is_actor_at_location(actor: String, location: String) -> bool:
	return get_actor_location(actor).nocasecmp_to(location) == 0 and is_actor_onstage(actor)

func is_actor_onstage(actor: String) -> bool:
	return _actor_locations.has(actor.to_lower())

# Empty location = offstage (gengine SetActorLocation).
func set_actor_location(actor: String, location: String) -> void:
	if location.is_empty():
		_actor_locations.erase(actor.to_lower())
	else:
		_actor_locations[actor.to_lower()] = location.to_lower()

func set_actor_offstage(actor: String) -> void:
	_actor_locations.erase(actor.to_lower())

# Called by the scene loader when an actor enters a location.
func inc_location_count(actor: String, location: String, timeblock := "") -> void:
	var key := "%s|%s" % [actor.to_lower(), location.to_lower()]
	_location_counts[key] = _location_counts.get(key, 0) + 1
	var tb_key := "%s|%s" % [key, (timeblock if timeblock != "" else _timeblock).to_lower()]
	_location_timeblock_counts[tb_key] = _location_timeblock_counts.get(tb_key, 0) + 1

func get_location_count(actor: String, location: String, timeblock := "") -> int:
	var key := "%s|%s|%s" % [actor.to_lower(), location.to_lower(), (timeblock if timeblock != "" else _timeblock).to_lower()]
	return _location_timeblock_counts.get(key, 0)

# Sets only the current-timeblock count, not the all-time one (gengine behavior).
func set_location_count(actor: String, location: String, count: int, timeblock := "") -> void:
	var key := "%s|%s|%s" % [actor.to_lower(), location.to_lower(), (timeblock if timeblock != "" else _timeblock).to_lower()]
	_location_timeblock_counts[key] = count

func get_location_count_all_timeblocks(actor: String, location: String) -> int:
	return _location_counts.get("%s|%s" % [actor.to_lower(), location.to_lower()], 0)


# ---- Persistence ----

# Whole progress state as a Dictionary (save games; GK3SaveManager).
func get_state() -> Dictionary:
	return {
		"score": _score, "score_events": _score_events.duplicate(true), "flags": _flags.duplicate(true),
		"game_variables": _game_variables.duplicate(true), "chat_counts": _chat_counts.duplicate(true),
		"topic_counts": _topic_counts.duplicate(true), "noun_verb_counts": _noun_verb_counts.duplicate(true),
		"timeblock": _timeblock, "last_timeblock": _last_timeblock, "changing_timeblock": _changing_timeblock,
		"ego": _ego, "location": _location, "last_location": _last_location,
		"actor_locations": _actor_locations.duplicate(true), "location_counts": _location_counts.duplicate(true),
		"location_timeblock_counts": _location_timeblock_counts.duplicate(true),
		"hint_tiers": hint_tiers.duplicate(),
	}

func set_state(state: Dictionary) -> void:
	_score = int(state.get("score", 0))
	_score_events = (state.get("score_events", {}) as Dictionary).duplicate(true)
	_flags = (state.get("flags", {}) as Dictionary).duplicate(true)
	_game_variables = (state.get("game_variables", {}) as Dictionary).duplicate(true)
	_chat_counts = (state.get("chat_counts", {}) as Dictionary).duplicate(true)
	_topic_counts = (state.get("topic_counts", {}) as Dictionary).duplicate(true)
	_noun_verb_counts = (state.get("noun_verb_counts", {}) as Dictionary).duplicate(true)
	_timeblock = str(state.get("timeblock", ""))
	_last_timeblock = str(state.get("last_timeblock", ""))
	_changing_timeblock = bool(state.get("changing_timeblock", false))
	_ego = str(state.get("ego", DEFAULT_EGO))
	_location = str(state.get("location", ""))
	hint_tiers = (state.get("hint_tiers", {}) as Dictionary).duplicate()
	_last_location = str(state.get("last_location", ""))
	_actor_locations = (state.get("actor_locations", {}) as Dictionary).duplicate(true)
	_location_counts = (state.get("location_counts", {}) as Dictionary).duplicate(true)
	_location_timeblock_counts = (state.get("location_timeblock_counts", {}) as Dictionary).duplicate(true)
	score_changed.emit(_score)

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
	cfg.set_value("ego", "name", _ego)
	cfg.set_value("location", "current", _location)
	cfg.set_value("location", "last", _last_location)
	cfg.set_value("location", "actors", _actor_locations)
	cfg.set_value("location", "counts", _location_counts)
	cfg.set_value("location", "timeblock_counts", _location_timeblock_counts)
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
	_ego = String(cfg.get_value("ego", "name", DEFAULT_EGO))
	_location = String(cfg.get_value("location", "current", ""))
	_last_location = String(cfg.get_value("location", "last", ""))
	_actor_locations = cfg.get_value("location", "actors", {})
	_location_counts = cfg.get_value("location", "counts", {})
	_location_timeblock_counts = cfg.get_value("location", "timeblock_counts", {})
	return true

func reset() -> void:
	_score = 0
	hint_tiers.clear()
	_score_events.clear()
	_flags.clear()
	_game_variables.clear()
	_chat_counts.clear()
	_topic_counts.clear()
	_noun_verb_counts.clear()
	_timeblock = ""
	_last_timeblock = ""
	_changing_timeblock = false
	_ego = DEFAULT_EGO
	_location = ""
	_last_location = ""
	_actor_locations.clear()
	_location_counts.clear()
	_location_timeblock_counts.clear()
	# The score table is static game data, not progress; reset() keeps it.
