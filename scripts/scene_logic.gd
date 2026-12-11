extends Node
class_name GK3SceneLogic

# GK3SceneLogic — the Sheep-driven side of a scene (gengine SceneData/Scene):
#   - evaluates SIF section conditions ([MODELS={IsCurrentTime("110a")}]),
#   - loads a scene's NVC action sets in gengine's order,
#   - enters the scene: bumps the ego's location count, then runs SCENE:ENTER.
#
# Owns the Sheep runtime: SheepAPI (+VM), a SheepCompiler fed with GK3.exe's
# sysfunc signatures, and the action manager. GK3.exe tables are read from the
# user's install at runtime (gk3_exe_tables.gd).

signal scene_entered(location: String, enter_action: String)

var api: SheepAPI
var compiler: SheepCompiler
var actions: GK3ActionManager
var progress: Node
var inventory: Node
var verbs := GK3VerbManager.new()   # VERBS.TXT: verb/topic/inventory keywords + icons

var _asset_loader: Node
var _game_data := {}
var _condition_cache := {}   # condition text -> SheepScript (null = failed to compile)


# progress/inventory default to the autoloads; tests pass their own.
var exe_path := ""   # the user's GK3.exe (GK3ExeTables)

func setup(asset_loader: Node, game_data: Dictionary, data_dir: String, progress_node: Node = null, inventory_node: Node = null) -> void:
	_asset_loader = asset_loader
	_game_data = game_data
	progress = progress_node if progress_node != null else get_node_or_null("/root/GameProgress")
	inventory = inventory_node if inventory_node != null else get_node_or_null("/root/InventoryManager")
	var exe_path := GK3ExeTables.exe_path_for_data_dir(data_dir)
	self.exe_path = exe_path
	var signatures := GK3ExeTables.load_sysfunc_signatures(exe_path)
	if progress != null and progress.get_score_table_size() == 0:
		progress.set_score_table(GK3ExeTables.load_score_table(exe_path))
	compiler = SheepCompiler.new(signatures)
	if api != null:
		api.queue_free()
	api = SheepAPI.new(progress, inventory)
	api.name = "SheepAPI"
	add_child(api)  # drives Sheep timers and Yield from _process
	api.set_asset_source(asset_loader, game_data)
	api.set_name_tables(GK3ExeTables.load_name_tables(exe_path))
	actions = GK3ActionManager.new(api, compiler, _read_text)
	if inventory != null:
		actions.is_inventory_item = func(verb: String) -> bool: return inventory.has_item_for(progress.get_ego(), verb)
	actions.in_conversation = func() -> bool: return api.conversation != ""
	api.enum_name = func(kind: String, index: int) -> String:
		return actions.get_noun_name(index) if kind == "noun" else actions.get_verb_name(index)
	# Game timers run background actions; TriggerNounVerb a normal one (gengine
	# GameTimers / SheepAPI TriggerNounVerb).
	api.game_timer_fired.connect(func(noun: String, verb: String) -> void: actions.execute_background_action(noun, verb))
	api.game_timers_held = actions.is_action_playing
	api.noun_verb_triggered.connect(func(noun: String, verb: String) -> void: actions.execute_action(noun, verb))
	verbs = GK3VerbManager.new()
	verbs.parse(_read_text("VERBS.TXT"))
	if verbs.get_counts()[GK3VerbManager.KIND_VERB] > 0:
		# gengine AddActionsToMap only offers keywords VERBS.TXT declares for the bar.
		actions.is_verb = verbs.is_verb
		actions.is_topic = verbs.is_topic
	_condition_cache.clear()
	print("Scene logic ready: %d sysfunc signatures, %d score events, verbs %s" % [signatures.size(), progress.get_score_table_size() if progress != null else 0, verbs.get_counts()])

func is_ready() -> bool:
	return compiler != null and api != null

func _read_text(asset_name: String) -> String:
	if _asset_loader == null or _asset_loader.find_asset(_game_data, asset_name).is_empty():
		return ""
	return _asset_loader.read_asset(_game_data, asset_name).get_string_from_ascii()


# ---- Conditions ----

# Evaluates a SIF/NVC condition such as "{IsCurrentTime(\"110a\")}". Conditions
# that fail to compile count as false (and are reported once).
func evaluate_condition(condition: String) -> bool:
	if condition.strip_edges().is_empty():
		return true
	if not is_ready():
		return true
	if not _condition_cache.has(condition):
		var script := compiler.compile_condition(condition, "SIF condition")
		if script == null:
			push_warning("GK3SceneLogic: condition %s failed to compile: %s" % [condition, "; ".join(compiler.errors)])
		_condition_cache[condition] = script
	var compiled: SheepScript = _condition_cache[condition]
	return compiled != null and api.vm.evaluate(compiled)


# ---- Scene enter ----

# Prepares game state for loading `location` (before SIFs are read, since their
# conditions query time and location).
func begin_scene(location: String, timeblock: String) -> void:
	if progress == null:
		return
	progress.set_timeblock(timeblock.to_upper())
	progress.set_location(location.to_upper())

# gengine SceneInitFile::FindCurrentEgo: the last ego actor (in a section whose
# condition passed) of the timeblock SIF, else of the general SIF.
static func sif_ego(timeblock_info: Dictionary, general_info: Dictionary) -> String:
	for info: Dictionary in [timeblock_info, general_info]:
		var ego := ""
		for actor: Dictionary in info.get("actors", []):
			if bool(actor.get("ego", false)):
				ego = str(actor.get("noun", ""))
		if ego != "":
			return ego
	return ""

# Loads the scene's action sets (gengine SceneData::LoadActions order):
# inventory sets, general SIF [ACTIONS] blocks whose condition is met and whose
# NVC name fits the timeblock, the timeblock SIF's [ACTIONS], then global sets.
# `general_actions` / `timeblock_actions` come from decode_gk3_sif()["actions"],
# already filtered by condition.
func load_actions(general_actions: Array, timeblock_actions: Array, timeblock: String) -> void:
	actions.clear_action_sets()
	actions.add_inventory_action_sets(timeblock)
	for nvc_name: String in general_actions:
		actions.add_action_set_if_for_timeblock(nvc_name, timeblock)
	for nvc_name: String in timeblock_actions:
		actions.add_action_set(nvc_name)
	actions.add_global_action_sets(timeblock)

# Enters the scene (gengine Scene::Enter): increments the ego's location count
# for this timeblock, then runs the SCENE:ENTER action. Returns the action played.
func enter_scene(location: String) -> Dictionary:
	progress.inc_location_count(progress.get_ego(), location, progress.get_timeblock())
	var enter := actions.get_action("SCENE", "ENTER")
	if not enter.is_empty():
		actions.execute(enter)
	scene_entered.emit(location, GK3ActionManager.describe(enter) if not enter.is_empty() else "")
	return enter
