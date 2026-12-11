extends Node
class_name GK3Animator

# GK3Animator — plays .ANM animations (gengine Animator). Frame 0 runs when an
# animation starts, then one ANM frame per 1/fps seconds; the animation is done
# on its last frame (loops wrap to frame 0 one frame early, like gengine).
# Vertex nodes start .ACT animations on the scene model named by the ACT
# (GK3AnimatedModel, resolved through `model_resolver`); visibility and camera
# nodes are reported through signals. Sounds/dialogue nodes are ignored for now.

signal scene_model_visibility(model: String, visible: bool)
signal model_visibility(model: String, visible: bool)
signal camera_requested(camera: String, glide: bool)
# ANM [SOUNDS] row: { sound, volume, args } plus "anim" (name) and "is_yak".
signal sound_requested(node: Dictionary)
# [MTEXTURES] / [STEXTURES]
signal model_texture_requested(model: String, mesh: int, submesh: int, texture: String)
signal scene_texture_requested(scene: String, model: String, texture: String)
# [GK3] keywords other than CAMERA (SPEAKER, CAPTION, LIPSYNCH, DIALOGUECUE, ...).
signal gk3_event(keyword: String, args: PackedStringArray, params: Dictionary)

# name -> GK3Animation / GK3VertexAnimation (or null); set by the owner.
var animation_loader := Callable()
var vertex_animation_loader := Callable()
# model name -> GK3AnimatedModel (or null)
var model_resolver := Callable()

var _states := []                 # active animation states
var _models := {}                 # lower model name -> GK3AnimatedModel (seen so far)
var _anim_cache := {}
var _act_cache := {}


func load_animation(anim_name: String) -> GK3Animation:
	var key := anim_name.to_upper().trim_suffix(".ANM")
	if not _anim_cache.has(key):
		_anim_cache[key] = animation_loader.call(key) if animation_loader.is_valid() else null
	return _anim_cache[key]

func load_vertex_animation(act_name: String) -> GK3VertexAnimation:
	var key := act_name.to_upper().trim_suffix(".ACT")
	if not _act_cache.has(key):
		_act_cache[key] = vertex_animation_loader.call(key) if vertex_animation_loader.is_valid() else null
	return _act_cache[key]

# ACT headers may name the model with or without ".MOD".
static func model_key(model_name: String) -> String:
	var key := model_name.strip_edges().to_lower()
	return key.get_basename() if key.ends_with(".mod") else key

func _model(model_name: String) -> GK3AnimatedModel:
	var key := model_key(model_name)
	model_name = key
	if _models.has(key) and _models[key] != null:
		return _models[key]
	var model: GK3AnimatedModel = model_resolver.call(model_name) if model_resolver.is_valid() else null
	if model != null:
		_models[key] = model
	return model

# Forget animations and scene models (scene change). Their nodes are being
# freed, so nothing is stopped or called back; the scene's Sheep threads end too.
func reset() -> void:
	_states.clear()
	_models.clear()

# `params`: loop (bool), allow_move (bool), finish (Callable), start_frame (int),
# anchor (bool: actor vertex anims play in place, see GK3AnimatedModel),
# from_autoscript (bool: GAS fidget anim, lower priority than scripted anims).
# Returns false (and calls finish) if the animation can't be loaded.
func start(anim_name: String, params := {}) -> bool:
	var anim := load_animation(anim_name)
	var finish: Callable = params.get("finish", Callable())
	if anim == null:
		push_warning("GK3Animator: animation '%s' not found" % anim_name)
		if finish.is_valid():
			finish.call()
		return false
	var state := {
		"anim": anim, "loop": params.get("loop", false), "allow_move": params.get("allow_move", false),
		"finish": finish, "frame": int(params.get("start_frame", 0)), "executing": 0, "timer": 0.0, "done": false,
		"anchor": params.get("anchor", false),
		"from_autoscript": params.get("from_autoscript", false),
		"is_yak": params.get("is_yak", false),
		"no_parenting": params.get("no_parenting", false),
	}
	if not state.is_yak:
		_stop_superseded(anim, state.anchor)
	_states.append(state)
	for f in range(0, int(state.frame) + 1):
		_execute_frame(state, f)
	return true

# Keywords a skipped YAK doesn't run (its lines would only flash up).
const SKIPPED_KEYWORDS := ["CAPTION", "SPEAKERCAPTION"]

# Ends the newest playing YAK now (Esc in one-line skip mode). Its remaining
# frames run at once without sounds or captions, so its DIALOGUECUE (the next
# line), SPEAKER changes and last LIPSYNCH (mouth at rest) still happen; then
# its finish callback runs. Returns the YAK's name, or "" if none plays.
func skip_yak() -> String:
	var state: Dictionary = {}
	for i in range(_states.size() - 1, -1, -1):
		if not _states[i].done and _states[i].get("is_yak", false):
			state = _states[i]
			break
	if state.is_empty():
		return ""
	var anim: GK3Animation = state.anim
	state["skipping"] = true
	for f in range(int(state.frame) + 1, anim.frame_count):
		state.frame = f   # not "catching up": the frame's events run
		_execute_frame(state, f)
	state.done = true
	_states.erase(state)
	var finish: Callable = state.finish
	if finish.is_valid():
		finish.call()
	return anim.name

func is_playing(anim_name: String) -> bool:
	var key := anim_name.to_upper().trim_suffix(".ANM")
	for state: Dictionary in _states:
		if not state.done and (state.anim as GK3Animation).name.to_upper() == key:
			return true
	return false

func stop(anim_name: String) -> void:
	var key := anim_name.to_upper().trim_suffix(".ANM")
	for state: Dictionary in _states:
		if not state.done and (state.anim as GK3Animation).name.to_upper() == key:
			_stop_state(state)

func stop_all() -> void:
	for state: Dictionary in _states:
		_stop_state(state)

# GK3.exe takes an actor away from a running ANM when something else needs it,
# and releases that ANM's Sheep wait so its script goes on at once:
# - FUN_0041fddc runs FUN_00420229 just before an ANM starts. It looks up, in
#   the global animation manager ([[0x6ff838]+0x444]+0x20), every playing ANM
#   that is the same animation or names one of its models (FUN_00421059,
#   FUN_00421033; FUN_00420dcf checks resource flag bit 2, "playing", which
#   FUN_00548e70 tests and FUN_00549520 clears on stop) and stops it with
#   FUN_00420cd6(anim, 0xffff, 1).
# - FUN_0041d94a, when an actor starts a walk, stops the ANM that holds the
#   actor with FUN_00420b6f(actor, 0xfffe, 1).
# The 1 reaches FUN_00421132 -> FUN_0041fe43(1) -> FUN_00420132 (add ecx,0x74;
# jmp FUN_00406d0c), which queues the stopped ANM's wait handle on the Sheep
# release list (FUN_0053b3d0). Only the GAS-type owners (FUN_0042dbc3,
# FUN_0042dcf7) and scene teardown (FUN_00420974) stop without releasing.
# Example: TE6 Talisman_Background$ is still stunning the demon on the floor
# when Gabriel climbs the sarcophagus. The demon's walk and the coffin anims
# cut the floor anims short, so that thread is done before the coffin fight
# goes on, instead of playing its full-length stun and grab over it.
# The GAS player starts its anims through the same FUN_004209ea
# (FUN_0042f471; FUN_0042e2c4 is only a name lookup, not a priority gate), so a
# GAS anim takes a scripted ANM's actor too. That is why scripts StopFidget
# before their own anims. TE6 Sarc_BackGround$ calls StartIdleFidget every loop:
# the demon's fidget cuts the leftover floor anims short within frames of the
# climb, long before Gabriel can use the talisman again (otherwise the floor
# thread's ClearFlag Te6Talisman wipes the coffin talisman). gengine instead
# keeps a GAS anim from overriding a scripted one (GKActor::StartAnimation).
# In the port, the running ANMs that get stopped are scripted ones: GAS anims
# and walk cycles (`anchor`) have their own owners (GAS player, walker, which
# stop them), and YAKs (dialogue) never take part. Walk starts only stop others.
func _stop_superseded(anim: GK3Animation, walk: bool) -> void:
	var models := _anim_models(anim)
	for other: Dictionary in _states:
		if other.done or other.anchor or other.from_autoscript or other.is_yak:
			continue
		var other_anim: GK3Animation = other.anim
		var same: bool = not walk and other_anim.name.to_upper() == anim.name.to_upper()
		if same or _shares_model(_anim_models(other_anim), models):
			# Done states are erased and their finish runs at the end of the next
			# advance(): the waiting Sheep thread resumes then.
			_stop_state(other)

func _anim_models(anim: GK3Animation) -> Dictionary:
	var models := {}
	for node: Dictionary in anim.vertex_nodes:
		var act := load_vertex_animation(node.act)
		if act != null:
			models[model_key(act.model_name)] = true
	return models

static func _shares_model(a: Dictionary, b: Dictionary) -> bool:
	for key in a:
		if b.has(key):
			return true
	return false

# gengine AnimationState::Stop: stops the vertex anims that already started.
func _stop_state(state: Dictionary) -> void:
	if state.done:
		return
	var anim: GK3Animation = state.anim
	for node: Dictionary in anim.vertex_nodes:
		if int(node.frame) <= int(state.frame):
			var act := load_vertex_animation(node.act)
			if act != null:
				var model := _model(act.model_name)
				if model != null:
					model.stop(act)
	state.done = true

# gengine Animator::Sample: applies a frame's vertex poses without playing
# (init anims). `model_filter` limits it to one model.
func sample(anim_name: String, frame := 0, model_filter := "") -> void:
	var anim := load_animation(anim_name)
	if anim == null:
		return
	for node: Dictionary in anim.get_frame(frame):
		if node.type != GK3Animation.NODE_VERTEX:
			continue
		var act := load_vertex_animation(node.act)
		if act == null or (model_filter != "" and model_key(act.model_name) != model_key(model_filter)):
			continue
		var model := _model(act.model_name)
		if model != null:
			model.sample(act, frame, node.absolute, GK3Animation.absolute_transform(node) if node.absolute else Transform3D.IDENTITY)

func _process(delta: float) -> void:
	advance(delta)

# Advances animations and models by `delta` seconds (tests call this directly).
func advance(delta: float) -> void:
	for state: Dictionary in _states.duplicate():
		if state.done:
			continue
		var anim: GK3Animation = state.anim
		state.timer += delta
		var per_frame := anim.get_frame_duration()
		while state.timer >= per_frame:
			state.timer -= per_frame
			state.frame += 1
			if state.loop and anim.frame_count > 1:
				state.frame %= anim.frame_count - 1
			if state.frame >= anim.frame_count:
				break
			_execute_frame(state, state.frame)
		if state.frame >= anim.frame_count - 1 and not state.loop:
			state.done = true
	for model: GK3AnimatedModel in _models.values():
		if model != null:
			model.update(delta)
	# Finish callbacks after everything moved (gengine OnLateUpdate).
	for state: Dictionary in _states.duplicate():
		if state.done:
			_states.erase(state)
			var finish: Callable = state.finish
			if finish.is_valid():
				finish.call()

func _execute_frame(state: Dictionary, frame: int) -> void:
	state.executing = frame
	var anim: GK3Animation = state.anim
	var catching_up: bool = int(state.frame) != frame
	for node: Dictionary in anim.get_frame(frame):
		match str(node.type):
			GK3Animation.NODE_VERTEX:
				_play_vertex_node(state, node)
			GK3Animation.NODE_SCENE_VISIBILITY:
				if not catching_up:
					scene_model_visibility.emit(str(node.model), bool(node.visible))
			GK3Animation.NODE_MODEL_VISIBILITY:
				if int(node.mesh) >= 0 and int(node.submesh) >= 0:
					# One submesh (gengine MeshRenderer::SetVisibility); applied even
					# when catching up, like a pose.
					var target: GK3AnimatedModel = _model(str(node.model))
					if target != null and target.rig.set_submesh_visible(int(node.mesh), int(node.submesh), bool(node.visible)):
						target._commit()
				elif not catching_up:
					model_visibility.emit(str(node.model), bool(node.visible))
			GK3Animation.NODE_CAMERA:
				if not catching_up:
					camera_requested.emit(str(node.camera), bool(node.glide))
			GK3Animation.NODE_SOUND:
				if not catching_up and not state.get("skipping", false):
					var sound := node.duplicate()
					sound["anim"] = anim.name
					sound["is_yak"] = state.get("is_yak", false)
					sound_requested.emit(sound)
			GK3Animation.NODE_MODEL_TEXTURE:
				model_texture_requested.emit(str(node.model), int(node.mesh), int(node.submesh), str(node.texture))
			GK3Animation.NODE_SCENE_TEXTURE:
				scene_texture_requested.emit(str(node.scene), str(node.model), str(node.texture))
			GK3Animation.NODE_GK3:
				if not catching_up and not (state.get("skipping", false) and str(node.keyword) in SKIPPED_KEYWORDS):
					gk3_event.emit(str(node.keyword), node.args, { "anim": anim.name, "is_yak": state.get("is_yak", false), "frame": int(node.get("frame", 0)), "frame_seconds": 1.0 / float(anim.frames_per_second) })

# gengine VertexAnimNode::Play (no parenting yet).
func _play_vertex_node(state: Dictionary, node: Dictionary) -> void:
	var act := load_vertex_animation(node.act)
	if act == null:
		return
	var model := _model(act.model_name)
	if model == null:
		return
	var anim: GK3Animation = state.anim
	var start_time := 0.0
	if int(state.executing) < int(state.frame):
		start_time = float(int(state.frame) - int(state.executing)) / anim.frames_per_second
	start_time += float(state.timer)
	var absolute: bool = node.absolute
	# Parenting (gengine VertexAnimNode::Play): a relative anim whose animation
	# name starts with another model's name (e.g. ROX_SPRAYANDWIPE for the spray
	# bottle) follows that model: carried props.
	var parent: GK3AnimatedModel = null
	if not absolute and not state.get("no_parenting", false) and not act.model_name.to_lower().begins_with("dor"):
		var prefix := anim.name.substr(0, 3)
		if model_key(prefix) != model_key(act.model_name):
			parent = _model(prefix)
	model.start(act, anim.frames_per_second, start_time, absolute,
		GK3Animation.absolute_transform(node) if absolute else Transform3D.IDENTITY, bool(state.allow_move), Callable(),
		bool(state.get("anchor", false)), bool(state.get("from_autoscript", false)), parent)
