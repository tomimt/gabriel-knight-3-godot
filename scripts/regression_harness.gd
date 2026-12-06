extends Node
class_name GK3RegressionHarness

# GK3RegressionHarness — logic-only game runs for regression checks (roadmap
# Phase 5). Loads scenes from the real data the way interpreter.gd does
# (SIF ego -> SIF conditions -> NVC action sets -> SCENE:ENTER), runs noun/verb
# actions through the real action manager and Sheep VM, and compares score /
# flags / variables / counts / inventory against expected values.
#
# Nothing is rendered. Sysfunc requests that need the interpreter (walking,
# animation, dialogue, cameras, ...) have no listeners here, so SheepAPI completes
# them at once. Sheep location/time changes reload the scene in the harness.
# What isn't simulated: SceneFunctions "Init", SIF custom scene classes, the
# timeblock completion check on location changes (timeblock_rules.gd) and UI
# screens (Sidney, inventory close-ups, ...).
#
# Scenario text, one command per line ("#" starts a comment; names are
# case-insensitive):
#   scene <location> <timeblock>        load a scene (fresh game state on the first)
#   action <noun> <verb>                run the best action for noun/verb; error if none
#   sheep <statements>                  run a Sheep snippet, e.g. sheep SetFlag("X");
#   wait <seconds>                      advance game time (timers)
#   expect score <n>
#   expect scored <score event label>   the event was awarded
#   expect flag <name> <true|false>
#   expect var <name> <n>               game variable
#   expect nvcount <noun> <verb> <n>    for the ego
#   expect item <actor> <item> <true|false>
#   expect location <code> / expect timeblock <code> / expect ego <actor>
#   expect action <noun> <verb> <true|false>   an action is available
#   expect case <noun> <verb> <case>    the case the action would run now
#   expect chats <noun> <n>             chat count

const STEP := 0.1                # simulated seconds per settle step
const SETTLE_SECONDS := 120.0    # give up waiting for an action after this

var progress: Node
var inventory: Node
var scene_logic: GK3SceneLogic
var loader: Node
var game_data := {}

var log_lines := PackedStringArray()
var _pending := []               # queued [kind, value, done] scene changes from Sheep


func setup(asset_loader: Node, data: Dictionary, data_dir: String) -> void:
	loader = asset_loader
	game_data = data
	progress = load("res://scripts/game_progress.gd").new()
	progress.name = "HarnessProgress"
	add_child(progress)
	inventory = load("res://scripts/inventory_manager.gd").new()
	inventory.name = "HarnessInventory"
	add_child(inventory)
	scene_logic = GK3SceneLogic.new()
	scene_logic.name = "HarnessSceneLogic"
	add_child(scene_logic)
	scene_logic.setup(loader, game_data, data_dir, progress, inventory)
	# SheepAPI drives time from _process; the harness steps it itself.
	scene_logic.api.set_process(false)
	scene_logic.api.location_change_requested.connect(func(location: String, done: Callable) -> void:
		_pending.append(["location", location, done]))
	scene_logic.api.timeblock_change_requested.connect(func(timeblock: String, done: Callable) -> void:
		_pending.append(["timeblock", timeblock, done]))

func new_game() -> void:
	progress.reset()
	inventory.reset()
	if inventory.has_method("give_starting_items"):
		inventory.give_starting_items()
	scene_logic.api.vm.stop_all()
	scene_logic.actions.current_action = {}
	_pending.clear()


# ---- Scenes ----

func _sif(asset_name: String) -> Dictionary:
	if loader.find_asset(game_data, asset_name).is_empty():
		return {}
	return loader.decode_gk3_sif(loader.read_asset(game_data, asset_name))

# Loads a scene like interpreter._show_selected_scene / _enter_scene_logic.
func enter_scene(location: String, timeblock: String) -> bool:
	location = location.to_upper()
	timeblock = timeblock.to_upper()
	scene_logic.api.vm.stop_execution(scene_logic.api.top_layer_tag)
	scene_logic.begin_scene(location, timeblock)
	var general := _sif(location + ".SIF")
	var specific := _sif(location + timeblock + ".SIF")
	if general.is_empty() and specific.is_empty():
		_log("no SIF for %s %s" % [location, timeblock])
		return false
	var ego := GK3SceneLogic.sif_ego(specific, general)
	if ego != "" and not progress.is_ego(ego):
		progress.set_ego(ego)
		general = _sif(location + ".SIF")
		specific = _sif(location + timeblock + ".SIF")
	scene_logic.load_actions(general.get("actions", []), specific.get("actions", []), timeblock)
	var enter := scene_logic.enter_scene(location)
	_log("scene %s %s (ego %s): enter %s" % [location, timeblock, progress.get_ego(), GK3ActionManager.describe(enter) if not enter.is_empty() else "none"])
	settle()
	return true

func _apply_pending() -> void:
	while not _pending.is_empty():
		var change: Array = _pending.pop_front()
		var done: Callable = change[2]
		if change[0] == "location":
			enter_scene(change[1], progress.get_timeblock())
		else:
			enter_scene(progress.get_location(), change[1])
		if done.is_valid():
			done.call()


# ---- Running ----

# Steps game time until no action plays and no scene change is queued. Returns
# false if it gave up (SETTLE_SECONDS).
func settle(max_seconds := SETTLE_SECONDS) -> bool:
	var t := 0.0
	while true:
		scene_logic.api.vm.tick()
		_apply_pending()
		if not scene_logic.actions.is_action_playing() and _pending.is_empty():
			return true
		if t >= max_seconds:
			_log("still running after %.0f s: %s" % [max_seconds, GK3ActionManager.describe(scene_logic.actions.current_action)])
			return false
		scene_logic.api.advance_time(STEP)
		t += STEP
	return true

func wait(seconds: float) -> void:
	var t := 0.0
	while t < seconds:
		scene_logic.api.advance_time(STEP)
		scene_logic.api.vm.tick()
		_apply_pending()
		t += STEP

func do_action(noun: String, verb: String) -> bool:
	var action := scene_logic.actions.get_action(noun, verb)
	if action.is_empty():
		return false
	_log("action %s" % GK3ActionManager.describe(action))
	scene_logic.actions.execute(action)
	settle()
	return true

# Runs a Sheep snippet; returns the compile error or "".
func run_sheep(statements: String) -> String:
	var script := scene_logic.compiler.compile("{ %s }" % statements, "harness")
	if script == null:
		return "; ".join(scene_logic.compiler.errors)
	scene_logic.api.vm.execute(script, "", Callable(), "")
	settle()
	return ""

func _log(line: String) -> void:
	log_lines.append(line)


# ---- Expectations ----

static func _bool(text: String) -> Variant:
	match text.to_lower():
		"true", "yes", "1":
			return true
		"false", "no", "0":
			return false
	return null

# Checks one "expect" line (the words after "expect"). Returns "" if it holds,
# otherwise what was found.
func check_expectation(words: PackedStringArray) -> String:
	if words.is_empty():
		return "empty expectation"
	var kind := words[0].to_lower()
	var args := words.slice(1)
	var want_bool: Variant = _bool(args[args.size() - 1]) if args.size() > 0 else null
	match kind:
		"score":
			return _compare(progress.get_score(), int(args[0]))
		"scored":
			return "" if progress.get_state().score_events.has(args[0].to_lower()) else "not awarded"
		"flag":
			return _compare(progress.get_flag(args[0]), want_bool)
		"var":
			return _compare(progress.get_game_variable(args[0]), int(args[1]))
		"nvcount":
			return _compare(progress.get_noun_verb_count(args[0], args[1]), int(args[2]))
		"chats":
			return _compare(progress.get_chat_count(args[0]), int(args[1]))
		"item":
			return _compare(inventory.has_item_for(args[0], args[1]), want_bool)
		"location":
			return _compare(progress.get_location().to_upper(), args[0].to_upper())
		"timeblock":
			return _compare(progress.get_timeblock().to_upper(), args[0].to_upper())
		"ego":
			return _compare(progress.get_ego().to_upper(), args[0].to_upper())
		"action":
			return _compare(scene_logic.actions.has_action(args[0], args[1]), want_bool)
		"case":
			var chosen: Dictionary = scene_logic.actions.get_highest_priority_action(args[0], args[1])
			return _compare(str(chosen.get("case", "<none>")).to_upper(), args[2].to_upper())
	return "unknown expectation '%s'" % kind

static func _compare(actual: Variant, expected: Variant) -> String:
	if expected == null:
		return "bad expected value"
	return "" if actual == expected else "got %s, expected %s" % [actual, expected]


# ---- Scenarios ----

# Runs scenario text. Returns { checks, failures: [ "line N: ..." ], log }.
func run_scenario(text: String, scenario_name := "scenario") -> Dictionary:
	var checks := 0
	var failures := PackedStringArray()
	var started := false
	log_lines.clear()
	var line_no := 0
	for raw in text.split("\n"):
		line_no += 1
		var line := raw
		var hash := line.find("#")
		if hash >= 0:
			line = line.substr(0, hash)
		line = line.strip_edges()
		if line.is_empty():
			continue
		var words := line.split(" ", false)
		var command := words[0].to_lower()
		var where := "%s:%d (%s)" % [scenario_name, line_no, line]
		match command:
			"scene":
				if not started:
					new_game()
					started = true
				if words.size() < 3 or not enter_scene(words[1], words[2]):
					failures.append("%s: can't load the scene" % where)
			"action":
				if words.size() < 3 or not do_action(words[1], words[2]):
					failures.append("%s: no action" % where)
			"sheep":
				var error := run_sheep(line.substr(line.find(" ") + 1))
				if error != "":
					failures.append("%s: %s" % [where, error])
			"wait":
				wait(float(words[1]) if words.size() > 1 else 1.0)
			"expect":
				checks += 1
				var result := check_expectation(words.slice(1))
				if result != "":
					failures.append("%s: %s" % [where, result])
			_:
				failures.append("%s: unknown command" % where)
	return { "checks": checks, "failures": failures, "log": log_lines.duplicate() }
