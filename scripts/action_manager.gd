extends RefCounted
class_name GK3ActionManager

# GK3ActionManager — noun/verb/case actions from .NVC files (gengine ActionManager
# + NVC). A scene loads several NVC "action sets"; executing (noun, verb) picks the
# highest-priority action whose case is met and runs its Sheep snippet.
#
# NVC format, one action per line:
#   NOUN, VERB, CASE [, approach=..., target=..., talkto=..., script={sheep}]
#   [LOGIC]
#   CASE_NAME = {sheep condition}
#
# Case priority, lowest to highest (gengine GetHighestPriorityAction):
#   ALL < GABE_ALL/GRACE_ALL < TIME_BLOCK < OTR_TIME < (NOT_)DIALOGUE_TOPICS_LEFT
#   < TIME_BLOCK_OVERRIDE < custom [LOGIC] cases < 1ST/2ND/3RD_TIME
# Ties between custom cases: more specific NVC type wins (timeblock > range >
# day > global), then GK3's alphabetical rule (digits < '_' < letters).
#
# Approaches (walking to `target` first) are run by the interpreter
# (_execute_scene_action, gengine Scene::ExecuteAction); approach/target are parsed
# here and passed along in the action. Not yet: topic bars, talkTo chaining.

signal action_started(action: Dictionary)
signal action_finished(action: Dictionary)
# After a user action: show the topic bar for this noun (gengine ShowTopicBar).
# The owner shows the bar, or calls end_conversation() if no topics are left.
signal topic_bar_requested(noun: String)

enum ActionType { GLOBAL, DAY, TIMEBLOCK_RANGE, TIMEBLOCK }

# Loaded for every scene in the matching timeblocks (gengine ActionManager.h).
const GLOBAL_ACTION_SETS := ["GLB_ALL.NVC", "GLB_23ALL.NVC", "GLB102P.NVC", "GLB202A.NVC", "GLB210A.NVC",
	"GLB212P.NVC", "GLB202P.NVC", "GLB205P.NVC", "GLB307A.NVC", "GLB310A.NVC", "GLB312P.NVC", "GLB306P.NVC"]
const INVENTORY_ACTION_SETS := ["INV_ALL.NVC", "INV_1ALL.NVC", "INV_23ALL.NVC", "INV_3ALL.NVC", "INV110A.NVC",
	"INV102P.NVC", "INV104P.NVC", "INV202A.NVC", "INV207A.NVC", "INV210A.NVC", "INV212P.NVC", "INV202P.NVC",
	"INV205P.NVC", "INV307A.NVC", "INV312P.NVC", "INV303P.NVC"]
# Topics that may be discussed repeatedly (gengine IsCaseMet).
const VERB_KIND_NORMAL := "normal"
const VERB_KIND_TOPIC := "topic"
const VERB_KIND_INVENTORY := "inventory"
const REPEATABLE_TOPICS := ["T_HANDSHAKE_A", "T_HANDSHAKE_B", "T_HANDSHAKE_C", "T_HANDSHAKE_D", "T_HANDSHAKE_E", "T_DEAD_GUYS_X"]

var api: SheepAPI
var compiler: SheepCompiler
# name -> String: reads an NVC asset's text (e.g. asset_loader.read_asset).
var text_reader := Callable()
# verb -> bool. gengine asks VerbManager (VERBS.TXT); defaults: topics are "T_*",
# inventory verbs are anything InventoryManager says is a valid item.
var is_topic := func(verb: String) -> bool: return verb.to_upper().begins_with("T_")
var is_inventory_item := func(_verb: String) -> bool: return false
# Normal (action bar) verbs: VERBS.TXT type=Normal; default: anything not a topic.
var is_verb := func(verb: String) -> bool: return not is_topic.call(verb)

var current_action: Dictionary = {}
var action_started_msec := 0   # when current_action started (action skip stops sounds from then on)
var _current_user_initiated := false
# Name of the active conversation ("" = none; Sheep SetConversation/EndConversation).
var in_conversation := func() -> bool: return false
var last_action: Dictionary = {}

var _nvc_cache := {}           # NVC name (upper) -> parsed { actions, cases }
var _actions := {}             # noun(lower) -> verb(lower) -> case(lower) -> action
var _case_logic := {}          # case(lower) -> SheepScript
var _noun_enum := {}           # noun(lower) -> int  (n$ in case logic)
var _verb_enum := {}           # verb(lower) -> int  (v$ in case logic)
var _played_topics := {}       # "noun|verb|case" (lower) -> true
var _loaded_sets: PackedStringArray = []


func _init(sheep_api: SheepAPI, sheep_compiler: SheepCompiler, reader: Callable = Callable()) -> void:
	api = sheep_api
	compiler = sheep_compiler
	text_reader = reader


# ---- Action sets ----

func clear_action_sets() -> void:
	_actions.clear()
	_case_logic.clear()
	_noun_enum.clear()
	_verb_enum.clear()
	_loaded_sets.clear()

func get_loaded_action_sets() -> PackedStringArray:
	return _loaded_sets

func add_action_set(nvc_name: String) -> bool:
	var nvc := _load_nvc(nvc_name)
	if nvc.is_empty():
		return false
	_loaded_sets.append(nvc_name.to_upper())
	for action: Dictionary in nvc.actions:
		var noun := String(action.noun).to_lower()
		var verb := String(action.verb).to_lower()
		var case_key := String(action.case).to_lower()
		if not _actions.has(noun):
			_actions[noun] = {}
		if not _actions[noun].has(verb):
			_actions[noun][verb] = {}
		# Duplicate noun/verb/case: the first one loaded wins.
		if _actions[noun][verb].has(case_key):
			continue
		_actions[noun][verb][case_key] = action
		if not _noun_enum.has(noun):
			_noun_enum[noun] = _noun_enum.size()
		if not _verb_enum.has(verb):
			_verb_enum[verb] = _verb_enum.size()
	for case_key: String in nvc.cases:
		_case_logic[case_key] = nvc.cases[case_key]
	return true

func add_action_set_if_for_timeblock(nvc_name: String, timeblock: String) -> bool:
	if is_action_set_for_timeblock(nvc_name, timeblock):
		return add_action_set(nvc_name)
	return false

func add_global_action_sets(timeblock: String) -> void:
	for nvc_name in GLOBAL_ACTION_SETS:
		add_action_set_if_for_timeblock(nvc_name, timeblock)

func add_inventory_action_sets(timeblock: String) -> void:
	for nvc_name in INVENTORY_ACTION_SETS:
		add_action_set_if_for_timeblock(nvc_name, timeblock)

static func is_action_set_for_timeblock(nvc_name: String, timeblock: String) -> bool:
	var tb_range := parse_timeblock_range(nvc_name)
	var t := _timeblock_value(timeblock)
	return not tb_range.is_empty() and t >= 0 and tb_range.start <= t and t <= tb_range.end

# Asset names encode the timeblocks they apply to (gengine Timeblock::ParseTimeblockRange):
#   HAL_ALL (always), HAL_1ALL / HAL_12ALL (days), HAL110A04P (range), HAL106P (one).
# Returns { start, end } as day*100 + hour24, or {} if the name has no range.
static func parse_timeblock_range(asset_name: String) -> Dictionary:
	var name := asset_name.get_basename().to_lower()
	if name.length() < 7:
		return {}
	var index := 4 if name[3] == "_" else 3
	var all_at := name.find("all", index)
	if all_at >= 0:
		if all_at == index:
			return { "start": 100, "end": 923 }
		var days := []
		for i in range(index, all_at):
			if name[i] >= "0" and name[i] <= "9":
				days.append(int(name[i]))
		if days.is_empty():
			return {}
		return { "start": int(days.min()) * 100, "end": int(days.max()) * 100 + 23 }
	if index + 3 >= name.length():
		return {}
	var first := name.substr(index, 4)
	var rest := name.substr(index + 4)
	var start := _timeblock_value(first)
	var end := _timeblock_value(first[0] + rest) if rest.length() == 3 else start
	if start < 0 or end < 0:
		return {}
	return { "start": start, "end": end }

static func _timeblock_value(timeblock: String) -> int:
	var parsed := GameProgressStatic.parse(timeblock)
	return -1 if parsed.is_empty() else int(parsed.day) * 100 + int(parsed.hour24)

static func _action_type(nvc_name: String) -> int:
	var tb_range := parse_timeblock_range(nvc_name)
	if tb_range.is_empty():
		return ActionType.GLOBAL
	var start_day := int(tb_range.start) / 100
	var end_day := int(tb_range.end) / 100
	var start_hour := int(tb_range.start) % 100
	var end_hour := int(tb_range.end) % 100
	if start_day == end_day and start_hour == 0 and end_hour == 23:
		return ActionType.DAY
	if start_day == end_day and start_hour != end_hour:
		return ActionType.TIMEBLOCK_RANGE
	if tb_range.start == tb_range.end:
		return ActionType.TIMEBLOCK
	return ActionType.GLOBAL


# ---- Lookup ----

func has_action(noun: String, verb: String) -> bool:
	return not get_action(noun, verb).is_empty()

# The single action the player would get for this noun/verb right now (gengine GetAction).
func get_action(noun: String, verb: String) -> Dictionary:
	var candidate := {}
	var inventory_verb: bool = is_inventory_item.call(verb)
	for pair in ([["ANY_OBJECT", "ANY_INV_ITEM"]] if inventory_verb else []) + [["ANY_OBJECT", verb]] \
			+ ([[noun, "ANY_INV_ITEM"]] if inventory_verb else []) + [[noun, verb]]:
		var action := get_highest_priority_action(pair[0], pair[1])
		if not action.is_empty():
			candidate = action
	return candidate

# All verbs with a valid action for this noun (for building a verb bar).
func get_verbs_for_noun(noun: String) -> PackedStringArray:
	var verbs := PackedStringArray()
	for action: Dictionary in get_actions(noun):
		verbs.append(action.verb)
	return verbs

# One valid action per verb of the given kind for this noun (gengine
# ActionManager::GetActions): ANY_OBJECT actions first, overridden by the noun's
# own and by the group nouns GK3 hard-codes (e.g. EMILIO also matches
# BRIDGE_PLAYERS). Z_CHAT is dropped when TALK is offered.
func get_actions(noun: String, kind := VERB_KIND_NORMAL) -> Array:
	var by_verb := {}
	_add_actions_to_map("ANY_OBJECT", kind, by_verb)
	_add_actions_to_map(noun, kind, by_verb)
	for group in group_nouns_for(noun):
		_add_actions_to_map(group, kind, by_verb)
	if by_verb.has("talk"):
		by_verb.erase("z_chat")
	return by_verb.values()

func _add_actions_to_map(noun: String, kind: String, by_verb: Dictionary) -> void:
	for verb: String in _actions.get(noun.to_lower(), {}):
		if verb == "any_inv_item":
			continue
		var valid := false
		match kind:
			VERB_KIND_NORMAL:
				valid = is_verb.call(verb)
			VERB_KIND_TOPIC:
				valid = is_topic.call(verb)
			VERB_KIND_INVENTORY:
				valid = is_inventory_item.call(verb)
		if not valid:
			continue
		var action := get_highest_priority_action(noun, verb)
		if not action.is_empty():
			by_verb[verb] = action

# Nouns whose actions also apply to `noun` (hard-coded in GK3; gengine GetActions).
static func group_nouns_for(noun: String) -> PackedStringArray:
	var n := noun.to_upper()
	var groups := PackedStringArray()
	if n in ["LADY_HOWARD", "ESTELLE"]:
		groups.append("LADY_H_ESTELLE")
	if n in ["GRACE", "MOSELY"]:
		groups.append("GRACE_N_MOSE")
	if n in ["GABRIEL", "MOSELY"]:
		groups.append("GABE_N_MOSE")
	if n in ["WILKES", "BUCHELLI"]:
		groups.append("WILKES_N_BUCHELLI")
	if n in ["MALLORY", "MACDOUGALL"]:
		groups.append("TWO_MEN")
	if n in ["MOSELY", "BUTHANE", "BUCHELLI"]:
		groups.append("BUTHANE_MOSE_BUCHELLI")
	if n in ["DEAD_CLOTHES_HE1", "DEAD_CLOTHES_HE2"]:
		groups.append("DEAD_CLOTHES")
	if n in ["DEAD_THROAT_HE1", "DEAD_THROAT_HE2"]:
		groups.append("DEAD_THROATS")
	if n in ["DEAD_FACES_HE1", "DEAD_FACES_HE2"]:
		groups.append("DEAD_FACES")
	if n in ["FOUR_ANGELS1", "FOUR_ANGELS2", "FOUR_ANGELS3", "FOUR_ANGELS4"]:
		groups.append("FOUR_ANGELS")
	if n.begins_with("LSR_"):
		groups.append("LSR")
	if n.begins_with("BUTHANE"):
		groups.append("MADELINE")
	if n.begins_with("LADY_HOWARD") or n in ["ESTELLE", "EMILIO", "BUCHELLI"]:
		groups.append("BRIDGE_PLAYERS")
	return groups

func get_highest_priority_action(noun: String, verb: String) -> Dictionary:
	var cases: Dictionary = _actions.get(noun.to_lower(), {}).get(verb.to_lower(), {})
	var best := {}
	var best_score := 0
	var topic: bool = is_topic.call(verb)
	for case_key: String in cases:
		var action: Dictionary = cases[case_key]
		if not is_case_met(noun, verb, action.case, topic):
			continue
		var score := _case_score(case_key)
		if score == 7 and not best.is_empty() and best_score == 7:
			if _custom_case_beats(action, best):
				best = action
		if score > best_score:
			best_score = score
			best = action
	return best

func _case_score(case_key: String) -> int:
	match case_key:
		"all", "all_inv":
			return 1
		"gabe_all", "grace_all", "gabe_all_inv", "grace_all_inv":
			return 2
		"time_block":
			return 3
		"otr_time":
			return 4
		"dialogue_topics_left", "not_dialogue_topics_left":
			return 5
		"time_block_override":
			return 6
	for prefix in ["1st_time", "2cd_time", "2nd_time", "3rd_time"]:
		if case_key.begins_with(prefix):
			return 8
	if _case_logic.has(case_key):
		return 7
	push_warning("GK3ActionManager: unaccounted for case label '%s'" % case_key)
	return 0

# Two met custom cases: the more specific NVC wins, then GK3's alphabetical rule.
func _custom_case_beats(challenger: Dictionary, current: Dictionary) -> bool:
	if int(challenger.type) != int(current.type):
		return int(challenger.type) > int(current.type)
	var a := String(current.case).to_upper()
	var b := String(challenger.case).to_upper()
	if a == b:
		return true
	for i in maxi(a.length(), b.length()):
		if i >= a.length():
			return false  # identical prefix: the shorter (current) one is used
		if i >= b.length():
			return true
		if a[i] != b[i]:
			var a_digit := a[i] >= "0" and a[i] <= "9"
			var b_digit := b[i] >= "0" and b[i] <= "9"
			return (b_digit and not a_digit) or (b_digit and a_digit and b[i] < a[i]) \
				or (b[i] == "_" and a[i] != "_" and not a_digit) or (b[i] < a[i] and a[i] != "_" and not a_digit)
	return false

func is_case_met(noun: String, verb: String, case_label: String, topic := false) -> bool:
	var case_key := case_label.to_lower()
	if case_key.is_empty():
		return true
	if _case_logic.has(case_key):
		# Topics are only offered once per case, except a few repeatable ones.
		if topic and not REPEATABLE_TOPICS.has(verb.to_upper()) \
				and _played_topics.has("%s|%s|%s" % [noun.to_lower(), verb.to_lower(), case_key]):
			return false
		var n: int = _noun_enum.get(noun.to_lower(), 0)
		var v: int = _verb_enum.get(verb.to_lower(), 0)
		return api.vm.evaluate(_case_logic[case_key], n, v)
	var progress := api.progress
	match case_key:
		"all", "gabe_all", "grace_all":
			if topic:
				# "ALL" is the last thing said about a topic: met when one is left.
				var topic_count: int = _actions.get(noun.to_lower(), {}).get(verb.to_lower(), {}).size()
				return progress.get_topic_count(noun, verb) == topic_count - 1
			if case_key == "gabe_all":
				return progress.is_ego("Gabriel")
			if case_key == "grace_all":
				return progress.is_ego("Grace")
			return true
		"1st_time":
			return _noun_verb_count(noun, verb, topic) == 0
		"2cd_time", "2nd_time":
			return _noun_verb_count(noun, verb, topic) == 1
		"3rd_time":
			return _noun_verb_count(noun, verb, topic) == 2
		"otr_time":
			return _noun_verb_count(noun, verb, topic) > 0
		"dialogue_topics_left":
			return has_topics_left(noun)
		"not_dialogue_topics_left":
			return not has_topics_left(noun)
		"time_block", "time_block_override":
			return true
		"egg":
			return false  # easter eggs off
	push_warning("GK3ActionManager: unknown NVC case '%s'" % case_label)
	return false

func _noun_verb_count(noun: String, verb: String, topic: bool) -> int:
	return api.progress.get_topic_count(noun, verb) if topic else api.progress.get_noun_verb_count(noun, verb)

# Save games: which topic cases were already played (gengine mPlayedTopics).
func get_state() -> Dictionary:
	return { "played_topics": _played_topics.duplicate() }

func set_state(state: Dictionary) -> void:
	_played_topics = (state.get("played_topics", {}) as Dictionary).duplicate()

# Enum -> name (gengine ActionManager::GetNoun/GetVerb; n$/v$ and the *Int sysfuncs).
func get_noun_name(index: int) -> String:
	for noun: String in _noun_enum:
		if int(_noun_enum[noun]) == index:
			return noun
	return ""

func get_verb_name(index: int) -> String:
	for verb: String in _verb_enum:
		if int(_verb_enum[verb]) == index:
			return verb
	return ""

func has_topics_left(noun: String) -> bool:
	for verb: String in _actions.get(noun.to_lower(), {}):
		if is_topic.call(verb) and not get_highest_priority_action(noun, verb).is_empty():
			return true
	return false


# ---- Execution ----

func is_action_playing() -> bool:
	return not current_action.is_empty()

# Runs the best action for noun/verb. Returns false if there is none (or another
# action is still playing). `finish` gets the action dictionary (or {}).
func execute_action(noun: String, verb: String, finish := Callable()) -> bool:
	var action := get_action(noun, verb)
	if action.is_empty():
		if finish.is_valid():
			finish.call({})
		return false
	return execute(action, finish)

# Game timers (gengine ExecuteBackgroundAction): highest-priority action for the
# exact noun/verb, not user-initiated (no topic bar chaining afterwards).
func execute_background_action(noun: String, verb: String) -> bool:
	var action := get_highest_priority_action(noun, verb)
	if action.is_empty():
		return false
	return execute(action, Callable(), false)

# `user_initiated` actions chain into talkTo/topic bars when they finish
# (gengine ExecuteActionInternal / OnActionExecuteFinished).
func execute(action: Dictionary, finish := Callable(), user_initiated := true) -> bool:
	if is_action_playing():
		push_warning("GK3ActionManager: skipping %s - another action is in progress" % describe(action))
		return false
	current_action = action
	action_started_msec = Time.get_ticks_msec()
	_current_user_initiated = user_initiated
	action_started.emit(action)
	var script: SheepScript = action.get("script")
	if script != null:
		api.vm.execute(script, "", _on_action_finished.bind(finish), api.top_layer_tag)
	else:
		_on_action_finished(finish)
	return true

# An action that isn't in any NVC, e.g. the action bar's INSPECT ("wait
# InspectObject()"); runs through the normal action flow (gengine
# ActionManager::ExecuteCustomAction).
func execute_custom_action(noun: String, verb: String, case_label: String, script_text: String, finish := Callable()) -> bool:
	var text := "{ %s }" % script_text
	var action := {
		"noun": noun, "verb": verb, "case": case_label, "approach": "", "target": "", "talk_to": "",
		"script_text": text, "script": compiler.compile(text, "custom %s:%s" % [noun, verb]),
		"type": ActionType.GLOBAL, "set": "",
	}
	return execute(action, finish)

func _on_action_finished(finish: Callable) -> void:
	last_action = current_action
	current_action = {}
	if is_topic.call(String(last_action.verb)):
		api.progress.inc_topic_count(last_action.noun, last_action.verb)
		_played_topics["%s|%s|%s" % [String(last_action.noun).to_lower(), String(last_action.verb).to_lower(), String(last_action.case).to_lower()]] = true
	if String(last_action.verb).to_upper() == "Z_CHAT":
		api.progress.inc_chat_count(last_action.noun)
	action_finished.emit(last_action)
	if finish.is_valid():
		finish.call(last_action)
	if _current_user_initiated:
		_chain_after(last_action)

# gengine OnActionExecuteFinished, after a user action:
#   TALK                 -> topic bar for the noun
#   talkTo=X             -> X's TALK action if X has topics left, else X's topic bar
#   a topic (T_*)        -> topic bar for the noun again
#   Z_CHAT               -> end the conversation
#   in a conversation    -> topic bar for talkTo (or the noun)
func _chain_after(action: Dictionary) -> void:
	if is_action_playing():
		return  # the finish callback already started something
	var noun := String(action.get("noun", ""))
	var verb := String(action.get("verb", ""))
	var talk_to := String(action.get("talk_to", ""))
	if verb.to_upper() == "TALK":
		topic_bar_requested.emit(noun)
	elif talk_to != "":
		var talk := get_action(talk_to, "TALK")
		if not talk.is_empty() and has_topics_left(talk_to):
			execute(talk)
		else:
			topic_bar_requested.emit(talk_to)
	elif is_topic.call(verb):
		topic_bar_requested.emit(noun)
	elif verb.to_upper() == "Z_CHAT":
		end_conversation()
	elif in_conversation.call():
		topic_bar_requested.emit(talk_to if talk_to != "" else noun)

# gengine OnActionBarCanceled: every dismissed bar (and a topic bar with nothing
# left) runs GLB_ALL's CodeCallEndConv$, which ends any conversation.
func end_conversation() -> bool:
	if is_action_playing():
		return false
	return execute_custom_action("SHEEP_COMMAND", "NONE", "NONE", "wait CallSheep(\"GLB_ALL\", \"CodeCallEndConv$\")")

# Topic bar contents (gengine ShowTopicBar): the noun's topics, plus a custom
# CANCEL action if the NVC defines one. Empty = nothing left to discuss.
func get_topic_bar_actions(noun: String) -> Array:
	var topics := get_actions(noun, VERB_KIND_TOPIC)
	if topics.is_empty():
		return []
	var cancel := get_action(noun, "CANCEL")
	if not cancel.is_empty():
		topics.append(cancel)
	return topics

static func describe(action: Dictionary) -> String:
	return "%s:%s:%s" % [action.get("noun", ""), action.get("verb", ""), action.get("case", "")]


# ---- NVC parsing ----

func _load_nvc(nvc_name: String) -> Dictionary:
	var key := nvc_name.to_upper()
	if not key.ends_with(".NVC"):
		key += ".NVC"
	if _nvc_cache.has(key):
		return _nvc_cache[key]
	if not text_reader.is_valid():
		return {}
	var text: String = text_reader.call(key)
	if text.is_empty():
		return {}
	var parsed := parse_nvc(text, key)
	_nvc_cache[key] = parsed
	return parsed

# Parses NVC text. Scripts and case logic are compiled immediately (gengine
# NVC::ParseFromData); compile failures are reported and leave script = null.
func parse_nvc(text: String, nvc_name: String) -> Dictionary:
	var actions := []
	var cases := {}
	var type := _action_type(nvc_name)
	var section := ""
	for raw_line in text.replace("\r", "").split("\n"):
		var line := _strip_comment(raw_line).strip_edges()
		if line.is_empty():
			continue
		if line.begins_with("["):
			section = line.trim_prefix("[").trim_suffix("]").strip_edges().to_upper()
			continue
		if section == "LOGIC":
			var eq := line.find("=")
			if eq < 0:
				continue
			var case_name := line.substr(0, eq).strip_edges()
			var condition := GK3DataFixups.fix_nvc_logic(nvc_name, case_name, _repair_braces(line.substr(eq + 1).strip_edges()))
			var script := compiler.compile_condition(condition, "%s [LOGIC] %s" % [nvc_name, case_name])
			if script == null:
				push_warning("GK3ActionManager: %s" % "; ".join(compiler.errors))
				continue
			cases[case_name.to_lower()] = script
		elif section == "":
			var entries := _split_entries(line)
			if entries.size() < 3:
				continue
			var action := {
				"noun": entries[0].strip_edges(), "verb": entries[1].strip_edges(),
				"case": entries[2].replace("\t", "").strip_edges(),
				"approach": "", "target": "", "talk_to": "", "script_text": "", "script": null,
				"type": type, "set": nvc_name,
			}
			for i in range(3, entries.size()):
				var entry := String(entries[i])
				var eq := entry.find("=")
				if eq < 0:
					continue
				var k := entry.substr(0, eq).replace("\t", "").strip_edges().to_lower()
				var v := entry.substr(eq + 1).strip_edges()
				if k == "approach":
					action.approach = v
				elif k.begins_with("targe"):  # "Targe" accommodates a typo in shipped data
					action.target = v
				elif k == "talkto":
					action.talk_to = v
				elif k == "script":
					action.script_text = _repair_braces(v)
					action.script = compiler.compile(action.script_text, "%s %s" % [nvc_name, describe(action)])
					if action.script == null:
						push_warning("GK3ActionManager: %s" % "; ".join(compiler.errors))
			# A target without an approach defaults to walking there (gengine NVC.cpp).
			if action.target != "" and action.approach == "":
				action.approach = "WalkTo"
			actions.append(action)
	return { "actions": actions, "cases": cases }

# Splits on commas outside quotes and braces (scripts contain commas).
static func _split_entries(line: String) -> PackedStringArray:
	var out := PackedStringArray()
	var depth := 0
	var in_string := false
	var start := 0
	for i in line.length():
		var c := line[i]
		if c == "\"":
			in_string = not in_string
		elif not in_string and c == "{":
			depth += 1
		elif not in_string and c == "}":
			depth -= 1
		elif not in_string and depth == 0 and c == ",":
			out.append(line.substr(start, i - start))
			start = i + 1
	out.append(line.substr(start))
	return out

# Some shipped scripts miss their closing '}' (gengine NVC.cpp appends one).
static func _repair_braces(text: String) -> String:
	var depth := 0
	var in_string := false
	for c in text:
		if c == "\"":
			in_string = not in_string
		elif not in_string and c == "{":
			depth += 1
		elif not in_string and c == "}":
			depth -= 1
	return text + "}".repeat(maxi(depth, 0))

static func _strip_comment(line: String) -> String:
	var in_string := false
	for i in line.length() - 1:
		if line[i] == "\"":
			in_string = not in_string
		elif not in_string and line[i] == "/" and line[i + 1] == "/":
			return line.substr(0, i)
	return line


# Timeblock parsing without depending on the GameProgress autoload.
class GameProgressStatic:
	static func parse(timeblock: String) -> Dictionary:
		var tb := timeblock.strip_edges().to_upper()
		if tb.length() < 3:
			return {}
		var suffix := tb.right(1)
		if suffix != "A" and suffix != "P":
			return {}
		var digits := tb.left(-1)
		if not digits.is_valid_int():
			return {}
		var hour12 := digits.right(2).to_int()
		if hour12 < 1 or hour12 > 12:
			return {}
		var hour24 := hour12 % 12 + (12 if suffix == "P" else 0)
		return { "day": digits.left(-2).to_int(), "hour24": hour24 }
