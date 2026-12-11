extends Node
class_name SheepAPI

# SheepAPI — the system functions ("sysfuncs") Sheep scripts call, registered on a
# SheepVM. Ported from gengine SheepAPI*.cpp; names/signatures match the import
# tables of the shipped .shp files.
#
# Implemented families (real semantics, backed by GameProgress/InventoryManager):
#   Sheep core  Call, CallSheep, CallDefaultSheep, CallGlobal, CallGlobalSheep,
#               GetCurrentSheepFunction, GetCurrentSheepName, SetGlobalSheep,
#               SetTopSheep, PreloadSheep
#   GameLogic   score, flags, game variables, noun-verb/topic/chat counts, timers,
#               verb modality, time multiplier, random numbers
#   LocTime     current/last time + location, actor locations, ego location counts,
#               SetLocation/SetTime/SetLocationTime
#   Scene/ego   SetEgo, IsCurrentEgo, GetEgoName, CallSceneFunction
#   Inventory   ego/Gabriel/Grace item queries, take/combine/status/active item
#
# Engine-facing requests are signals carrying a `done` Callable the handler must
# call when finished (it may be invalid when the script isn't waiting). When no
# handler is connected the request completes immediately, updating GameProgress
# state where the request implies it. Everything else (animation, camera,
# dialogue, sound, models, walking) is still unregistered: the VM warns once per
# name, returns 0/"" and counts calls in vm.unimplemented_calls.
#
# Usage:
#   var api := SheepAPI.new()
#   add_child(api)                        # drives timers and Yield from _process
#   api.set_asset_source(loader, game_data)
#   api.vm.execute(api.load_script("R25"), "...")

signal location_change_requested(location: String, done: Callable)
signal timeblock_change_requested(timeblock: String, done: Callable)
signal scene_function_requested(function_name: String, done: Callable)
signal game_timer_fired(noun: String, verb: String)
signal noun_verb_triggered(noun: String, verb: String)
signal verb_modal_changed(is_modal: bool)
signal verb_cancel_changed(allowed: bool)
signal inventory_requested(show: bool)
signal inventory_inspect_requested(item: String)  # "" = uninspect
signal lsr_page_turn_requested(direction: int)     # -1 left, +1 right (close-up of LSR)
# Scene objects (handled by the interpreter): ego/actor placement and model visibility.
signal actor_position_requested(actor: String, position: String, init_ego: bool)
# SetEgo: another scene actor becomes the controlled one (see the SetEgo registration).
signal ego_actor_requested(actor: String)
signal model_visibility_requested(model: String, visible: bool)
signal hit_test_enable_requested(model: String, enabled: bool)
# Camera inspect (SheepAPI_Camera.cpp). noun "" = the active (last clicked)
# object; camera "" = the noun's inspect camera or a computed view.
signal inspect_requested(noun: String, camera: String, done: Callable)
signal uninspect_requested(done: Callable)
# Animation (SheepAPI_Animation.cpp). mode: "start" (waits), "move" (waits; the
# actor keeps its final position), "loop", "stop", "stop_all".
signal animation_requested(anim: String, mode: String, done: Callable)
# done: release the caller once enter/exit anims finished.
signal conversation_changed(conversation: String, done: Callable)
# Walker boundary edits (SheepAPI_Scene.cpp): kind = block_model, unblock_model,
# block_region, unblock_region.
signal walker_boundary_requested(kind: String, model: String, region: int, boundary_region: int)
# Fidgets (SheepAPI_Actors.cpp). kind: set_idle/set_talk/set_listen (gas),
# start_idle/start_talk/start_listen, stop (waits for cleanup anims),
# start_prop/stop_prop (target = prop model or noun).
signal fidget_requested(kind: String, target: String, gas: String, done: Callable)
# Dialogue (SheepAPI_Dialogue.cpp). kind: start, start_no_fidgets, continue,
# continue_no_fidgets, voice_over (plate, lines), yak (name), caption (text).
signal dialogue_requested(kind: String, name: String, lines: int, done: Callable)
# Sound (SheepAPI_Sound.cpp). kind: play (waits until the sound ends), stop, stop_all.
signal sound_requested(kind: String, sound: String, done: Callable)
# Walking (SheepAPI_Scene.cpp / Actors). kind: walk_to (position), walk_near
# (position), walk_near_model, walk_to_see_model (model), walk_to_animation (anim).
signal walk_requested(kind: String, actor: String, target: String, done: Callable)
signal walk_anims_requested(actor: String, start: String, cont: String, turn_left: String, turn_right: String)
# Camera angles (SheepAPI_Camera.cpp): kind cut / glide (glide waits).
signal camera_angle_requested(kind: String, camera: String, done: Callable)
# Everything else the scene handles (moods, soundtracks, shadows, model lighting,
# camera flags, movies, clear-region walks, UI screens). `done` is valid for
# waitable requests and must be called when they finish.
signal scene_request(kind: String, args: Array, done: Callable)

# gengine tags threads with layer names; scene changes stop the top layer's threads.
const GLOBAL_TAG := "Global"
const GABRIEL := "Gabriel"
const GRACE := "Grace"
const INV_STATUSES := ["notplaced", "placed", "used", "gracehas", "gabehas", "bothhave"]

var vm := SheepVM.new()
var progress: Node = null    # GameProgress (autoload by default)
var inventory: Node = null   # InventoryManager (autoload by default)
var rng := RandomNumberGenerator.new()
var top_layer_tag := "Scene"
var time_multiplier := 1.0
var verb_modal := false
var verb_cancel_allowed := true   # gengine ActionBar mAllowCancel defaults to true
# Active conversation (SetConversation/EndConversation; gengine DialogueManager).
# Enter/exit anims and conversation cameras are not played yet.
var conversation := ""
# (kind, args) -> Variant for scene queries: actor_exists, model_exists,
# actor_near (actor, position, distance), walking_actor_near (same).
var scene_query := Callable()
# (kind "noun"/"verb", index) -> name, from the action manager's enums.
var enum_name := Callable()
# Set by the UI while the inventory (or inventory inspect) screen is on top.
var inventory_showing := false
var sidney_file_exists := Callable()   # (internal file name) -> bool (GK3SidneyFiles)
# (query: "exists" | "visible", model name) -> bool, answered by the scene.
var scene_model_query := Callable()

# Valid location codes / actor names from GK3.exe (GK3ExeTables.load_name_tables):
# lowercase name -> exe id. Empty = no tables (exe unreadable); then any
# non-empty name is accepted.
var valid_locations := {}
var valid_actors := {}
var valid_timeblocks := {}   # lowercase timeblock code -> id (GK3.exe table; the MiniConsole parser)

# name -> SheepScript. Override script_loader to load from somewhere else.
var script_loader := Callable()
var _script_cache := {}
var _asset_loader: Node = null
var _game_data := {}

# [{ remaining: float (seconds), callback: Callable }]
var _timers: Array = []
# () -> bool: true while expired game timers must wait (an action is playing).
var game_timers_held := Callable()


func _init(progress_node: Node = null, inventory_node: Node = null) -> void:
	progress = progress_node
	inventory = inventory_node
	rng.randomize()
	_register_all()

func _ready() -> void:
	if progress == null:
		progress = get_node_or_null("/root/GameProgress")
	if inventory == null:
		inventory = get_node_or_null("/root/InventoryManager")

func _process(delta: float) -> void:
	advance_time(delta)
	vm.tick()


# ---- Hosting ----

func set_asset_source(asset_loader: Node, game_data: Dictionary) -> void:
	_asset_loader = asset_loader
	_game_data = game_data
	_script_cache.clear()

# Loads and caches a compiled script by asset name ("R25" or "R25.SHP").
func load_script(script_name: String) -> SheepScript:
	var key := script_name.to_lower()
	if not key.contains("."):
		key += ".shp"
	if _script_cache.has(key):
		return _script_cache[key]
	var script: SheepScript = null
	if script_loader.is_valid():
		script = script_loader.call(key)
	elif _asset_loader != null:
		var bytes: PackedByteArray = _asset_loader.read_asset(_game_data, key)
		if not bytes.is_empty():
			script = SheepScript.new()
			if not script.parse(bytes, key.to_upper()):
				script = null
	if script != null:
		_script_cache[key] = script
	return script

func register_script(script_name: String, script: SheepScript) -> void:
	var key := script_name.to_lower()
	if not key.contains("."):
		key += ".shp"
	_script_cache[key] = script

# Advances game timers. Called from _process; tests call it directly.
# An expired game timer (SetGameTimer) waits while an action plays and fires
# once none does (gengine GameTimers::Update: `secondsRemaining <= 0 &&
# !gActionManager.IsActionPlaying()`). Firing it into a running action would
# drop its background action. TE6: during the radio's voice-over (RadioButton$)
# Fight_Background$ sets SCENE:DAGGER; dropped, nothing ran the fight any more.
func advance_time(delta: float) -> void:
	if _timers.is_empty():
		return
	var step := delta * time_multiplier
	var due: Array = []
	var keep: Array = []
	for t in _timers:
		t.remaining -= step
		if t.remaining > 0.0:
			keep.append(t)
		else:
			due.append(t)
	_timers = keep
	for t: Dictionary in due:
		# Checked per timer: the first one's action holds the rest (gengine).
		if t.has("game_timer") and game_timers_held.is_valid() and bool(game_timers_held.call()):
			_timers.append(t)
			continue
		var callback: Callable = t.callback
		if callback.is_valid():
			callback.call()

func get_pending_timer_count() -> int:
	return _timers.size()

# ---- Save games ----

# Script-level state: game timers, blocked threads, verb bar flags, conversation.
func get_state() -> Dictionary:
	var game_timers := []
	for t: Dictionary in _timers:
		if t.has("game_timer"):
			game_timers.append({ "noun": t.game_timer[0], "verb": t.game_timer[1], "remaining": t.remaining })
	return {
		"game_timers": game_timers, "threads": vm.get_persist_threads(),
		"verb_modal": verb_modal, "verb_cancel_allowed": verb_cancel_allowed, "conversation": conversation,
	}

# Restores timers and flags; threads are restored separately (after the scene
# has loaded, like gengine) with restore_threads().
func set_state(state: Dictionary) -> void:
	_timers = _timers.filter(func(t: Dictionary) -> bool: return not t.has("game_timer"))
	for t: Dictionary in state.get("game_timers", []):
		_set_game_timer(str(t.noun), str(t.verb), int(float(t.remaining) * 1000.0))
	verb_modal = bool(state.get("verb_modal", false))
	verb_cancel_allowed = bool(state.get("verb_cancel_allowed", true))
	conversation = str(state.get("conversation", ""))

# `compile_source(source, name) -> SheepScript` for runtime-compiled scripts.
func restore_threads(state: Dictionary, compile_source: Callable) -> int:
	return vm.restore_threads(state.get("threads", []), func(script_name: String, source_text: String) -> SheepScript:
		if source_text != "" and compile_source.is_valid():
			return compile_source.call(source_text, script_name)
		return load_script(script_name))

func _add_timer(seconds: float, callback: Callable) -> void:
	_timers.append({ "remaining": seconds, "callback": callback })

static func _complete(done: Callable) -> void:
	if done.is_valid():
		done.call()

func _ego() -> String:
	return progress.get_ego() if progress != null else GABRIEL


# ---- Registration ----

func _register_all() -> void:
	var r := vm.register_sys_func
	# Sheep core (SheepAPI.cpp)
	r.call("Call", _call, true)
	r.call("CallSheep", _call_sheep, true)
	r.call("CallDefaultSheep", _call_default_sheep, true)
	r.call("CallGlobal", _call_global, true)
	r.call("CallGlobalSheep", _call_global_sheep, true)
	r.call("GetCurrentSheepFunction", func() -> String: return vm.get_current_function())
	r.call("GetCurrentSheepName", _get_current_sheep_name)
	r.call("SetGlobalSheep", func() -> void: vm.set_current_tag(GLOBAL_TAG))
	r.call("SetTopSheep", func() -> void: vm.set_current_tag(top_layer_tag))
	# Load-time hint only. GK3.exe preloads by scanning functions with call kind 2
	# (FUN_005099f7: attach-or-start, gotos skipped); the port loads on demand.
	r.call("PreloadSheep", func(_a: String, _b: String) -> void: pass)
	# GameLogic (SheepAPI_GameLogic.cpp)
	r.call("GetScore", func() -> int: return progress.get_score())
	r.call("IncreaseScore", func(points: int) -> void: progress.increase_score(points))
	r.call("SetScore", func(score: int) -> void: progress.set_score(score))
	r.call("ChangeScore", _change_score)
	r.call("GetFlag", func(flag: String) -> int: return 1 if progress.get_flag(flag) else 0)
	r.call("SetFlag", func(flag: String) -> void: progress.set_flag(flag))
	r.call("ClearFlag", func(flag: String) -> void: progress.clear_flag(flag))
	r.call("GetGameVariableInt", func(name: String) -> int: return progress.get_game_variable(name))
	r.call("SetGameVariableInt", func(name: String, value: int) -> void: progress.set_game_variable(name, value))
	r.call("IncGameVariableInt", func(name: String) -> void: progress.inc_game_variable(name))
	r.call("GetNounVerbCount", func(noun: String, verb: String) -> int: return progress.get_noun_verb_count(noun, verb))
	r.call("IncNounVerbCount", func(noun: String, verb: String) -> void: progress.inc_noun_verb_count(noun, verb))
	r.call("SetNounVerbCount", func(noun: String, verb: String, count: int) -> void: progress.set_noun_verb_count(noun, verb, count))
	r.call("IncNounVerbCountBoth", _inc_noun_verb_count_both)
	r.call("SetNounVerbCountBoth", _set_noun_verb_count_both)
	r.call("TriggerNounVerb", func(noun: String, verb: String) -> void: noun_verb_triggered.emit(noun, verb))
	r.call("GetTopicCount", func(noun: String, topic: String) -> int: return progress.get_topic_count(noun, topic))
	r.call("SetTopicCount", func(noun: String, topic: String, count: int) -> void: progress.set_topic_count(noun, topic, count))
	r.call("GetChatCount", func(noun: String) -> int: return progress.get_chat_count(noun))
	r.call("SetChatCount", func(noun: String, count: int) -> void: progress.set_chat_count(noun, count))
	r.call("SetVerbModal", _set_verb_modal)
	r.call("StartVerbCancel", func() -> void: _set_verb_cancel(true))
	r.call("StopVerbCancel", func() -> void: _set_verb_cancel(false))
	r.call("SetGameTimer", _set_game_timer)
	r.call("SetTimerMs", func(ms: int) -> void: _set_wait_timer(ms * 0.001), true)
	r.call("SetTimerSeconds", func(seconds: float) -> void: _set_wait_timer(seconds), true)
	r.call("GetTimeMultiplier", func() -> float: return time_multiplier)
	r.call("SetTimeMultiplier", func(m: float) -> void: time_multiplier = maxf(m, 0.0))
	r.call("GetRandomInt", func(lo: int, hi: int) -> int: return rng.randi_range(mini(lo, hi), maxi(lo, hi)))  # inclusive
	r.call("GetRandomFloat", func(lo: float, hi: float) -> float: return rng.randf_range(lo, hi))
	# LocTime (SheepAPI_LocTime.cpp)
	r.call("IsCurrentTime", func(tb: String) -> int: return _eq(progress.get_timeblock(), tb))
	r.call("WasLastTime", func(tb: String) -> int: return _eq(progress.get_last_timeblock(), tb))
	# Locations and actors are checked against the exe tables, as GK3.exe does
	# (FUN_004afb34 / FUN_004af976). A bad name is a sysfunc error: logged, and the
	# call returns 0 / does nothing.
	r.call("IsCurrentLocation", func(loc: String) -> int:    # FUN_004acc3b
		return _eq(progress.get_location(), loc) if _check_location(loc, "IsCurrentLocation") else 0)
	r.call("WasLastLocation", func(loc: String) -> int:      # FUN_004acf29
		return _eq(progress.get_last_location(), loc) if _check_location(loc, "WasLastLocation") else 0)
	r.call("SetLocation", _set_location, true)               # FUN_004ae274
	r.call("SetTime", _set_time, true)
	r.call("SetLocationTime", _set_location_time, true)      # FUN_004ae2a2
	r.call("GetEgoCurrentLocationCount", func() -> int: return progress.get_location_count(_ego(), progress.get_location()))
	r.call("GetEgoLocationCount", func(loc: String) -> int:  # FUN_004a89b6
		return progress.get_location_count(_ego(), loc) if _check_location(loc, "GetEgoLocationCount") else 0)
	r.call("SetEgoLocationCount", func(loc: String, count: int) -> void:  # FUN_004a98d9
		if _check_location(loc, "SetEgoLocationCount"):
			progress.set_location_count(_ego(), loc, count))
	r.call("WasEgoEverInLocation", func(loc: String) -> int:  # FUN_004a9edc
		if not _check_location(loc, "WasEgoEverInLocation"):
			return 0
		return 1 if progress.get_location_count_all_timeblocks(_ego(), loc) > 0 else 0)
	r.call("IsActorAtLocation", _is_actor_at_location)
	r.call("IsActorOffstage", func(actor: String) -> int: return _is_actor_at_location(actor, ""))  # FUN_004a97d1
	r.call("SetActorLocation", _set_actor_location)
	r.call("SetActorOffstage", func(actor: String) -> void: _set_actor_location(actor, ""))  # FUN_004a97be
	# Not registered: no shipped script uses SetActorOnMap / IsActorOnMap
	# (FUN_004a97e6 / FUN_004a9834: a per-actor driving-map flag; setting it also
	# puts the actor offstage).
	# Scene / ego (SheepAPI_Scene.cpp)
	# SetEgo only changes which scene actor the player controls (gengine
	# Scene::SetEgo sets mEgo). The ego *name* that IsCurrentEgo, GetEgoName,
	# inventory and noun/verb counts use stays the scene's (Scene::mEgoName, set
	# on scene load). TE4 depends on it: GetGold$ gives Gabriel the glove, then
	# SetEgo("Gabriel_Disguised"); putting it back is GLOVE_TABLE + GILT_GLOVE
	# under GABE_ALL (IsCurrentEgo("Gabriel")), and the bowls take GILT_GLOVE.
	r.call("SetEgo", func(actor: String) -> void: ego_actor_requested.emit(actor))
	r.call("IsCurrentEgo", func(actor: String) -> int: return 1 if progress.is_ego(actor) else 0)
	r.call("GetEgoName", func() -> String: return _ego())
	r.call("CallSceneFunction", _call_scene_function, true)
	r.call("InitEgoPosition", func(position: String) -> void: actor_position_requested.emit("", position, true))
	r.call("SetActorPosition", func(actor: String, position: String) -> void: actor_position_requested.emit(actor, position, false))
	r.call("ShowModel", func(model: String) -> void: model_visibility_requested.emit(model, true))
	r.call("HideModel", func(model: String) -> void: model_visibility_requested.emit(model, false))
	r.call("ShowSceneModel", func(model: String) -> void: model_visibility_requested.emit(model, true))
	r.call("HideSceneModel", func(model: String) -> void: model_visibility_requested.emit(model, false))
	r.call("EnableHitTestModel", func(model: String) -> void: hit_test_enable_requested.emit(model, true))
	r.call("DisableHitTestModel", func(model: String) -> void: hit_test_enable_requested.emit(model, false))
	r.call("DoesSceneModelExist", func(model: String) -> int: return 1 if _query_scene("exists", model) else 0)
	r.call("IsSceneModelVisible", func(model: String) -> int: return 1 if _query_scene("visible", model) else 0)
	# Camera inspect (SheepAPI_Camera.cpp)
	r.call("InspectObject", func() -> void: _inspect("", ""), true)
	r.call("DefaultInspect", func(noun: String) -> void: _inspect(noun, ""), true)
	r.call("InspectModelUsingAngle", func(noun: String, camera: String) -> void: _inspect(noun, camera))
	r.call("Uninspect", _uninspect, true)
	# Fidgets (SheepAPI_Actors.cpp); the Set*GAS/Start* ones are waitable but don't wait.
	r.call("SetIdleGAS", func(actor: String, gas: String) -> void: _fidget("set_idle", actor, gas, false), true)
	r.call("SetTalkGAS", func(actor: String, gas: String) -> void: _fidget("set_talk", actor, gas, false), true)
	r.call("SetListenGAS", func(actor: String, gas: String) -> void: _fidget("set_listen", actor, gas, false), true)
	r.call("StartIdleFidget", func(actor: String) -> void: _fidget("start_idle", actor, "", false), true)
	r.call("StartTalkFidget", func(actor: String) -> void: _fidget("start_talk", actor, "", false), true)
	r.call("StartListenFidget", func(actor: String) -> void: _fidget("start_listen", actor, "", false), true)
	r.call("StopFidget", func(actor: String) -> void: _fidget("stop", actor, "", true), true)
	r.call("StartPropFidget", func(model: String) -> void: _fidget("start_prop", model, "", false))
	r.call("StopPropFidget", func(model: String) -> void: _fidget("stop_prop", model, "", true), true)
	# Dialogue (SheepAPI_Dialogue.cpp)
	r.call("StartDialogue", func(plate: String, lines: int) -> void: _dialogue("start", plate, lines, true), true)
	r.call("StartDialogueNoFidgets", func(plate: String, lines: int) -> void: _dialogue("start_no_fidgets", plate, lines, true), true)
	r.call("ContinueDialogue", func(lines: int) -> void: _dialogue("continue", "", lines, true), true)
	r.call("ContinueDialogueNoFidgets", func(lines: int) -> void: _dialogue("continue_no_fidgets", "", lines, true), true)
	r.call("StartVoiceOver", func(plate: String, lines: int) -> void: _dialogue("voice_over", plate, lines, true), true)
	r.call("StartYak", func(yak: String) -> void: _dialogue("yak", yak, 1, true), true)
	r.call("StartMom", func(mom: String) -> void: _dialogue("mom", mom, 1, true), true)
	r.call("SetDefaultDialogueCamera", func(_camera: String) -> void: pass)
	r.call("AddCaptionDefault", func(text: String) -> void: _dialogue("caption", text, 0, false))
	r.call("AddCaptionEgo", func(text: String) -> void: _dialogue("caption", text, 0, false))
	r.call("AddCaptionVoiceOver", func(text: String) -> void: _dialogue("caption", text, 0, false))
	r.call("ClearCaptionText", func() -> void: _dialogue("caption", "", 0, false))
	# Camera angles (SheepAPI_Camera.cpp)
	r.call("CutToCameraAngle", func(camera: String) -> void: _camera_angle("cut", camera, false))
	r.call("ForceCutToCameraAngle", func(camera: String) -> void: _camera_angle("force_cut", camera, false))
	r.call("GlideToCameraAngle", func(camera: String) -> void: _camera_angle("glide", camera, true), true)
	# Not in gengine: X variants with a glide duration / an explicit angle+position.
	r.call("GlideToCameraAngleX", func(camera: String, _seconds: float) -> void: _camera_angle("glide", camera, true), true)
	r.call("CutToCameraAngleX", func(yaw: float, pitch: float, x: float, y: float, z: float) -> void: _request("camera_cut_x", [yaw, pitch, x, y, z], false))
	# Sound (SheepAPI_Sound.cpp)
	r.call("PlaySound", func(sound: String) -> void: _sound("play", sound, true), true)
	r.call("StopSound", func(sound: String) -> void: _sound("stop", sound, false))
	r.call("StopAllSounds", func() -> void: _sound("stop_all", "", false))
	# Walking (SheepAPI_Scene.cpp; WalkNear/WalkNearModel/WalkToSeeModel are
	# stubs in gengine, done best-effort here)
	r.call("WalkTo", func(actor: String, position: String) -> void: _walk("walk_to", actor, position), true)
	r.call("WalkNear", func(actor: String, position: String) -> void: _walk("walk_near", actor, position), true)
	r.call("WalkNearModel", func(actor: String, model: String) -> void: _walk("walk_near_model", actor, model), true)
	r.call("WalkToSeeModel", func(actor: String, model: String) -> void: _walk("walk_to_see_model", actor, model), true)
	r.call("WalkToAnimation", func(actor: String, anim: String) -> void: _walk("walk_to_animation", actor, anim), true)
	r.call("SetWalkAnim", func(actor: String, start: String, cont: String, turn_left: String, turn_right: String) -> void:
		walk_anims_requested.emit(actor, start, cont, turn_left, turn_right))
	r.call("TurnToModel", func(_actor: String, _model: String) -> void: pass, true)  # stub in gengine too
	# Head turning (GK3.exe FUN_0050adc8 -> FUN_004a9b94; GK3HeadTurn).
	r.call("TurnHead", func(actor: String, x: int, y: int, ms: int) -> void: _request("turn_head", [actor, x, y, ms], true), true)
	# Eyes (GK3.exe sysfuncs FUN_0050a71a / FUN_0050a732 / FUN_0050a76a / FUN_0050a7ce).
	r.call("Glance", func(actor: String, x: int, y: int, ms: int) -> void: _request("glance", [actor, Vector2i(x, y), Vector2i(x, y), ms], true), true)
	r.call("GlanceX", func(actor: String, lx: int, ly: int, rx: int, ry: int, ms: int) -> void: _request("glance", [actor, Vector2i(lx, ly), Vector2i(rx, ry), ms], true), true)
	r.call("EnableEyeJitter", func(actor: String) -> void: _request("eye_jitter", [actor, "enable"], false))
	r.call("DisableEyeJitter", func(actor: String) -> void: _request("eye_jitter", [actor, "disable"], false))
	r.call("EyeJitter", func(actor: String) -> void: _request("eye_jitter", [actor, "jitter"], false))
	# Look-at (GK3.exe FUN_0050a8d0.. thunks -> FUN_004a8ce9 / FUN_004a8ef5 /
	# FUN_004a91d3 / FUN_004a9337 / FUN_004a93ea -> FUN_004a94b5). *Quick passes 1.
	r.call("LookitActor", func(actor: String, other: String, spec: String, secs: float) -> void: _lookit(actor, { "actor": other }, spec, secs, false))
	r.call("LookitActorQuick", func(actor: String, other: String, spec: String, secs: float) -> void: _lookit(actor, { "actor": other }, spec, secs, true))
	r.call("LookitModel", func(actor: String, model: String, spec: String, secs: float) -> void: _lookit(actor, { "model": model }, spec, secs, false))
	r.call("LookitModelQuick", func(actor: String, model: String, spec: String, secs: float) -> void: _lookit(actor, { "model": model }, spec, secs, true))
	r.call("LookitNoun", func(actor: String, noun: String, spec: String, secs: float) -> void: _lookit(actor, { "noun": noun }, spec, secs, false))
	r.call("LookitNounQuick", func(actor: String, noun: String, spec: String, secs: float) -> void: _lookit(actor, { "noun": noun }, spec, secs, true))
	r.call("LookitPoint", func(actor: String, x: float, y: float, z: float, spec: String, secs: float) -> void: _lookit(actor, { "point": Vector3(x, y, z) }, spec, secs, false))
	r.call("LookitCancel", func(actor: String) -> void: _request("lookit_cancel", [actor], false))
	# Not registered: no shipped script uses these (exe thunks for reference).
	#   LookitModelX / LookitModelQuickX (0x50a9b4 / 0x50a9f9 -> FUN_004a8f97: model mesh +
	#     box modifier + offset target), LookitLock (0x50a93c -> FUN_004a8e69, mode 2),
	#   LookitUnlock (0x50ab6e -> FUN_004a9567, mode 4), LookitMouse / LookitPlayer
	#     (0x50aa3e / 0x50aab8, dev-only).
	r.call("StartMorphAnimation", func(_anim: String, _start: int, _frames: int) -> void: pass, true)
	r.call("SetCameraAngleType", func(_camera: String, _type: String) -> void: pass)
	r.call("UploadSceneLightmaps", func(_scene: String) -> void: pass)
	r.call("ClearDefaultDialogueCamera", func() -> void: pass)
	r.call("AddActor", func(_name: String) -> void: pass)
	r.call("AddModel", func(_name: String) -> void: pass)
	r.call("AddPosition", func(_name: String) -> void: pass)
	# The option bar's camera glide setting (GameSettings.camera_glide; on without the autoload).
	r.call("IsCameraGlideEnabled", func() -> int:
		var tree := Engine.get_main_loop() as SceneTree
		var settings: Node = tree.root.get_node_or_null("GameSettings") if tree != null else null
		return 0 if settings != null and not bool(settings.get("camera_glide")) else 1)
	# Enum-based counters (SheepAPI_GameLogic.cpp)
	r.call("GetNounVerbCountInt", func(noun: int, verb: int) -> int:
		return progress.get_noun_verb_count(_enum_name("noun", noun), _enum_name("verb", verb)))
	r.call("GetTopicCountInt", func(noun: int, verb: int) -> int:
		return progress.get_topic_count(_enum_name("noun", noun), _enum_name("verb", verb)))
	r.call("LookitSceneModel", func(actor: String, model: String, spec: String, secs: float) -> void: _lookit(actor, { "model": model }, spec, secs, false))
	r.call("LookitSceneModelQuick", func(actor: String, model: String, spec: String, secs: float) -> void: _lookit(actor, { "model": model }, spec, secs, true))
	r.call("DoesSidneyFileExist", func(file: String) -> int: return 1 if sidney_file_exists.is_valid() and bool(sidney_file_exists.call(file)) else 0)
	# gengine SheepAPI_GK3 TurnLSRPage*: flip the LSR close-up's page.
	r.call("TurnLSRPageLeft", func() -> void: lsr_page_turn_requested.emit(-1))
	r.call("TurnLSRPageRight", func() -> void: lsr_page_turn_requested.emit(1))
	# Scene queries (SheepAPI_Scene.cpp)
	r.call("DoesActorExist", func(actor: String) -> int: return 1 if _query("actor_exists", [actor]) else 0)
	r.call("DoesModelExist", func(model: String) -> int: return 1 if _query("model_exists", [model]) else 0)
	r.call("IsActorNear", func(actor: String, position: String, distance: float) -> int: return 1 if _query("actor_near", [actor, position, distance]) else 0)
	r.call("IsWalkingActorNear", func(actor: String, position: String, distance: float) -> int: return 1 if _query("walking_actor_near", [actor, position, distance]) else 0)
	# Scene requests
	r.call("SetMood", func(actor: String, mood: String) -> void: _request("set_mood", [actor, mood], false))
	r.call("ClearMood", func(actor: String) -> void: _request("clear_mood", [actor], false))
	r.call("SetForcedCameraCuts", func(flag: int) -> void: _request("forced_camera_cuts", [flag != 0], false))
	r.call("ClearForcedCameraCuts", func() -> void: _request("forced_camera_cuts", [false], false))
	r.call("EnableCameraBoundaries", func() -> void: _request("camera_boundaries", [true], false))
	r.call("DisableCameraBoundaries", func() -> void: _request("camera_boundaries", [false], false))
	r.call("CameraBoundaryBlockModel", func(model: String) -> void: _request("camera_boundary_model", [model, true], false))
	r.call("CameraBoundaryUnblockModel", func(model: String) -> void: _request("camera_boundary_model", [model, false], false))
	r.call("SetCameraFOV", func(fov: float) -> void: _request("camera_fov", [fov], false))
	r.call("SetModelLighting", func(model: String, ambient_range: float, red: int, green: int, blue: int) -> void: _request("model_lighting", [model, ambient_range, red, green, blue], false))
	r.call("EnableModelShadow", func(model: String) -> void: _request("model_shadow", [model, true], false))
	r.call("DisableModelShadow", func(model: String) -> void: _request("model_shadow", [model, false], false))
	r.call("PlaySoundTrack", func(name: String) -> void: _request("play_soundtrack", [name], false))
	r.call("StopSoundTrack", func(name: String) -> void: _request("stop_soundtrack", [name], true), true)
	r.call("StopAllSoundTracks", func() -> void: _request("stop_all_soundtracks", [], false))
	r.call("ActionWaitClearRegion", func(actor: String, region: int, accuracy: float, exit_position: String) -> void: _request("clear_region", [actor, region, accuracy, exit_position], true), true)
	r.call("ClearRegion", func(actor: String, region: int, accuracy: float, exit_position: String) -> void: _request("clear_region", [actor, region, accuracy, exit_position], true), true)
	r.call("PlayFullScreenMovie", func(movie: String) -> void: _request("movie", [movie, 1], true), true)
	r.call("PlayFullScreenMovieX", func(movie: String, autoclose: int) -> void: _request("movie", [movie, autoclose], true), true)
	# Not used by the shipped scripts (MiniConsole only): native size, autoclose
	# (gengine SheepAPI_Rendering PlayMovie -> PlayVideoWithCaptions(name, false, true)).
	r.call("PlayMovie", func(movie: String) -> void: _request("movie", [movie, 1, false], true), true)
	r.call("ShowDeathLayer", func() -> void: _request("death_screen", [], false))
	r.call("FinishedScreen", func() -> void: _request("finished_screen", [], false))
	r.call("SetScene", func(scene: String) -> void: _request("set_scene", [scene], false))
	r.call("SetSceneNoPreloadTextures", func(scene: String) -> void: _request("set_scene", [scene], false))
	r.call("SetBoundaryMap", func(texture: String, w: float, h: float, x: float, z: float) -> void: _request("boundary_map", [texture, w, h, x, z], false))
	# GK3 UI subsystems.
	r.call("ShowSidney", func() -> void: _request("sidney", [], false))
	r.call("ShowBinocs", func() -> void: _request("binocs", [], false))
	r.call("ShowFingerprintInterface", func(noun: String) -> void: _request("fingerprint", [noun], false))
	r.call("ShowDrivingInterface", func() -> void: _request("driving", [0], false))
	# WAITABLE in gengine, but ShowDrivingScreen returns at once.
	r.call("FollowOnDrivingMap", func(follow: int) -> void: _request("driving", [follow], false))
	# Walker boundary (SheepAPI_Scene.cpp)
	r.call("WalkerBoundaryBlockModel", func(model: String) -> void: walker_boundary_requested.emit("block_model", model, 0, 0))
	r.call("WalkerBoundaryUnblockModel", func(model: String) -> void: walker_boundary_requested.emit("unblock_model", model, 0, 0))
	r.call("WalkerBoundaryBlockRegion", func(region: int, boundary_region: int) -> void: walker_boundary_requested.emit("block_region", "", region, boundary_region))
	r.call("WalkerBoundaryUnblockRegion", func(region: int, boundary_region: int) -> void: walker_boundary_requested.emit("unblock_region", "", region, boundary_region))
	# Dialogue (SheepAPI_Dialogue.cpp)
	r.call("SetConversation", func(conversation_name: String) -> void: _set_conversation(conversation_name), true)
	r.call("EndConversation", func() -> void: _set_conversation(""), true)
	# Animation (SheepAPI_Animation.cpp)
	r.call("StartAnimation", func(anim: String) -> void: _animation(anim, "start"), true)
	r.call("StartMoveAnimation", func(anim: String) -> void: _animation(anim, "move"), true)
	r.call("LoopAnimation", func(anim: String) -> void: _animation(anim, "loop"))
	r.call("StopAnimation", func(anim: String) -> void: _animation(anim, "stop"))
	r.call("StopAllAnimations", func() -> void: _animation("", "stop_all"))
	# Inventory (SheepAPI_Inventory.cpp)
	r.call("DoesEgoHaveInvItem", func(item: String) -> int: return 1 if inventory.has_item_for(_ego(), item) else 0)
	r.call("DoesGabeHaveInvItem", func(item: String) -> int: return 1 if inventory.has_item_for(GABRIEL, item) else 0)
	r.call("DoesGraceHaveInvItem", func(item: String) -> int: return 1 if inventory.has_item_for(GRACE, item) else 0)
	r.call("IsActiveInvItem", func(item: String) -> int: return _eq(inventory.get_active_item_for(_ego()), item))
	r.call("EgoTakeInvItem", _ego_take_inv_item)
	r.call("SetEgoActiveInvItem", _set_ego_active_inv_item)
	r.call("CombineInvItems", _combine_inv_items)
	r.call("SetInvItemStatus", _set_inv_item_status)
	r.call("ShowInventory", func() -> void: inventory_requested.emit(true))
	r.call("HideInventory", func() -> void: inventory_requested.emit(false))
	r.call("InventoryInspect", func(item: String) -> void: inventory_inspect_requested.emit(item))
	r.call("InventoryUninspect", func() -> void: inventory_inspect_requested.emit(""))
	r.call("IsTopLayerInventory", func() -> int: return 1 if inventory_showing else 0)

# Location/actor name checks (see valid_locations).
func set_name_tables(tables: Dictionary) -> void:
	valid_locations = tables.get("locations", {})
	valid_actors = tables.get("actors", {})
	valid_timeblocks = tables.get("timeblocks", {})

func is_valid_location(location: String) -> bool:
	if valid_locations.is_empty():
		return location != ""
	return valid_locations.has(location.to_lower())

func is_valid_actor(actor: String) -> bool:
	if valid_actors.is_empty():
		return actor != ""
	return valid_actors.has(actor.to_lower())

func _check_location(location: String, function_name: String) -> bool:
	if is_valid_location(location):
		return true
	push_warning("SheepAPI: %s: '%s' is not a valid location name" % [function_name, location])
	return false

func _check_actor(actor: String, function_name: String) -> bool:
	if is_valid_actor(actor):
		return true
	push_warning("SheepAPI: %s: '%s' is not a valid actor name" % [function_name, actor])
	return false

# IsActorAtLocation (FUN_004a8b65). Location "" (IsActorOffstage) asks whether the
# actor is anywhere but the current location: actors placed elsewhere count as
# offstage, not only ones with no location.
func _is_actor_at_location(actor: String, location: String) -> int:
	if not _check_actor(actor, "IsActorAtLocation") or (location != "" and not _check_location(location, "IsActorAtLocation")):
		return 0
	var actor_location: String = progress.get_actor_location(actor)
	if location == "":
		return 0 if actor_location.nocasecmp_to(progress.get_location()) == 0 else 1
	return 1 if progress.is_actor_at_location(actor, location) else 0

# SetActorLocation (FUN_004a9774). Location "" puts the actor offstage.
func _set_actor_location(actor: String, location: String) -> void:
	if not _check_actor(actor, "SetActorLocation") or (location != "" and not _check_location(location, "SetActorLocation")):
		return
	progress.set_actor_location(actor, location)

static func _eq(a: String, b: String) -> int:
	return 1 if a.nocasecmp_to(b) == 0 else 0


# ---- Sheep core ----

func _with_dollar(function_name: String) -> String:
	# GK3 data is inconsistent about the '$' suffix (gengine CallSheep; GK3.exe FUN_004abf91).
	return function_name if function_name.is_empty() or function_name.ends_with("$") else function_name + "$"

func _query_scene(what: String, model: String) -> bool:
	return bool(scene_model_query.call(what, model)) if scene_model_query.is_valid() else false

func _get_current_sheep_name() -> String:
	var script := vm.get_current_script()
	return script.script_name.get_basename() if script != null else ""

func _call(function_name: String) -> void:
	var script := vm.get_current_script()
	if script != null:
		vm.execute(script, _with_dollar(function_name), vm.add_wait(), vm.get_current_tag())

func _call_global(function_name: String) -> void:
	var script := vm.get_current_script()
	if script != null:
		vm.execute(script, _with_dollar(function_name), vm.add_wait(), GLOBAL_TAG)

func _call_sheep(file_name: String, function_name: String) -> void:
	var script := load_script(file_name)
	if script == null:
		push_error("SheepAPI: unable to find sheep file '%s'" % file_name)
		vm.flag_execution_error()
		return
	vm.execute(script, _with_dollar(function_name), vm.add_wait(), vm.get_current_tag())

func _call_global_sheep(file_name: String, function_name: String) -> void:
	var script := load_script(file_name)
	if script == null:
		vm.flag_execution_error()
		return
	vm.execute(script, _with_dollar(function_name), vm.add_wait(), GLOBAL_TAG)

func _call_default_sheep(file_name: String) -> void:
	var script := load_script(file_name)
	if script != null:
		vm.execute(script, "", vm.add_wait(), vm.get_current_tag())


# ---- GameLogic ----

func _change_score(label: String) -> void:
	progress.change_score(label)

func _inc_noun_verb_count_both(noun: String, verb: String) -> void:
	progress.inc_noun_verb_count(noun, verb, GABRIEL)
	progress.inc_noun_verb_count(noun, verb, GRACE)

func _set_noun_verb_count_both(noun: String, verb: String, count: int) -> void:
	progress.set_noun_verb_count(noun, verb, count, GABRIEL)
	progress.set_noun_verb_count(noun, verb, count, GRACE)

func _set_verb_modal(modal_state: int) -> void:
	verb_modal = modal_state != 0
	verb_modal_changed.emit(verb_modal)

func _set_verb_cancel(allowed: bool) -> void:
	verb_cancel_allowed = allowed
	verb_cancel_changed.emit(allowed)

# A timer that triggers a noun-verb action later (gengine GameTimers).
func _set_game_timer(noun: String, verb: String, milliseconds: int) -> void:
	_add_timer(milliseconds * 0.001, func() -> void: game_timer_fired.emit(noun, verb))
	_timers.back()["game_timer"] = [noun, verb]   # saved with the game (gengine GameTimers)

# SetTimerMs/SetTimerSeconds: only meaningful inside a wait block.
func _set_wait_timer(seconds: float) -> void:
	if not vm.is_in_wait_block():
		push_warning("SheepAPI: timer of %.3fs requested outside a wait block; ignored" % seconds)
		vm.flag_execution_error()
		return
	_add_timer(seconds, vm.add_wait())


# ---- LocTime ----

func _set_location(location: String) -> void:
	if not _check_location(location, "SetLocation"):
		return
	var done := vm.add_wait()
	if location_change_requested.get_connections().is_empty():
		progress.set_location(location)
		_complete(done)
	else:
		location_change_requested.emit(location, done)

func _set_time(timeblock: String) -> void:
	# Already in that timeblock: nothing to do (gengine SetTime).
	if progress.get_timeblock().nocasecmp_to(timeblock) == 0:
		return
	var done := vm.add_wait()
	if timeblock_change_requested.get_connections().is_empty():
		progress.set_timeblock(timeblock.to_upper())
		_complete(done)
	else:
		timeblock_change_requested.emit(timeblock, done)

# Sets the location without loading it; the timeblock change then loads it.
func _set_location_time(location: String, timeblock: String) -> void:
	if not _check_location(location, "SetLocationTime"):
		return
	progress.set_location(location)
	_set_time(timeblock)


# ---- Scene ----

# Hard-coded per-scene C++ helpers in the original (gengine SceneFunctions).
func _call_scene_function(function_name: String) -> void:
	var done := vm.add_wait()
	if scene_function_requested.get_connections().is_empty():
		push_warning("SheepAPI: no handler for scene function '%s'" % function_name)
		_complete(done)
	else:
		scene_function_requested.emit(function_name, done)


# ---- Camera inspect ----

func _inspect(noun: String, camera: String) -> void:
	var done := vm.add_wait()
	if inspect_requested.get_connections().is_empty():
		_complete(done)
	else:
		inspect_requested.emit(noun, camera, done)

func _uninspect() -> void:
	var done := vm.add_wait()
	if uninspect_requested.get_connections().is_empty():
		_complete(done)
	else:
		uninspect_requested.emit(done)


# ---- Dialogue / sound / walking ----

func _dialogue(kind: String, name: String, lines: int, waits: bool) -> void:
	var done := vm.add_wait() if waits else Callable()
	if dialogue_requested.get_connections().is_empty():
		_complete(done)
	else:
		dialogue_requested.emit(kind, name, lines, done)

func _enum_name(kind: String, index: int) -> String:
	return str(enum_name.call(kind, index)) if enum_name.is_valid() else ""

# gengine DialogueManager::SetConversation / EndConversation (waitable: enter /
# exit anims of the participants).
func _set_conversation(conversation_name: String) -> void:
	if conversation_name == "" and conversation == "":
		return
	conversation = conversation_name
	var done := vm.add_wait()
	if conversation_changed.get_connections().is_empty():
		_complete(done)
	else:
		conversation_changed.emit(conversation, done)

func _query(kind: String, args: Array) -> bool:
	return bool(scene_query.call(kind, args)) if scene_query.is_valid() else false

func _request(kind: String, args: Array, waits: bool) -> void:
	var done := vm.add_wait() if waits else Callable()
	if scene_request.get_connections().is_empty():
		_complete(done)
	else:
		scene_request.emit(kind, args, done)

func _lookit(actor: String, target: Dictionary, spec: String, seconds: float, quick: bool) -> void:
	_request("lookit", [actor, target, spec, seconds, quick], false)

func _camera_angle(kind: String, camera: String, waits: bool) -> void:
	var done := vm.add_wait() if waits else Callable()
	if camera_angle_requested.get_connections().is_empty():
		_complete(done)
	else:
		camera_angle_requested.emit(kind, camera, done)

func _sound(kind: String, sound: String, waits: bool) -> void:
	var done := vm.add_wait() if waits else Callable()
	if sound_requested.get_connections().is_empty():
		_complete(done)
	else:
		sound_requested.emit(kind, sound, done)

func _walk(kind: String, actor: String, target: String) -> void:
	var done := vm.add_wait()
	if walk_requested.get_connections().is_empty():
		_complete(done)
	else:
		walk_requested.emit(kind, actor, target, done)


# ---- Fidgets ----

func _fidget(kind: String, target: String, gas: String, waits: bool) -> void:
	var done := vm.add_wait() if waits else Callable()
	if fidget_requested.get_connections().is_empty():
		_complete(done)
	else:
		fidget_requested.emit(kind, target, gas, done)


# ---- Animation ----

func _animation(anim: String, mode: String) -> void:
	var done := vm.add_wait() if mode == "start" or mode == "move" else Callable()
	if animation_requested.get_connections().is_empty():
		_complete(done)
	else:
		animation_requested.emit(anim, mode, done)


# ---- Inventory ----

func _require_valid_item(item: String) -> bool:
	if inventory.is_valid_item(item):
		return true
	push_error("SheepAPI: '%s' is not a valid inventory item name" % item)
	return false

func _ego_take_inv_item(item: String) -> void:
	if not _require_valid_item(item):
		return
	inventory.add_item_for(_ego(), item)
	inventory.set_active_item_for(_ego(), item)

func _set_ego_active_inv_item(item: String) -> void:
	if not _require_valid_item(item):
		return
	# InventoryManager warns (but allows it) if the ego doesn't have the item.
	inventory.set_active_item_for(_ego(), item)

# Doesn't check possession: removes the inputs, adds the result, makes it active.
func _combine_inv_items(first: String, second: String, combined: String) -> void:
	var ok := _require_valid_item(first)
	ok = _require_valid_item(second) and ok
	ok = _require_valid_item(combined) and ok
	if not ok:
		return
	inventory.remove_item_for(_ego(), first)
	inventory.remove_item_for(_ego(), second)
	inventory.add_item_for(_ego(), combined)
	inventory.set_active_item_for(_ego(), combined)

func _set_inv_item_status(item: String, status: String) -> void:
	var ok := _require_valid_item(item)
	var s := status.to_lower()
	if not INV_STATUSES.has(s):
		push_error("SheepAPI: '%s' is not a valid inventory status" % status)
		ok = false
	if not ok:
		return
	match s:
		"notplaced", "placed", "used":
			inventory.remove_item_for(GABRIEL, item)
			inventory.remove_item_for(GRACE, item)
		"gracehas":
			inventory.add_item_for(GRACE, item)
			inventory.remove_item_for(GABRIEL, item)
		"gabehas":
			inventory.add_item_for(GABRIEL, item)
			inventory.remove_item_for(GRACE, item)
		"bothhave":
			inventory.add_item_for(GABRIEL, item)
			inventory.add_item_for(GRACE, item)
