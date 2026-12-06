extends RefCounted
class_name GK3AnimatedModel

# GK3AnimatedModel — one scene model that vertex animations can play on
# (gengine VertexAnimator + the GKProp/GKActor StartAnimation hooks).
#
# `model_world` is the model's transform in GK3 world space (gengine's "model
# actor"). The interpreter supplies callables that bind it to Godot nodes:
#   apply_transform(Transform3D)  place the visual model at model_world
#   apply_mesh(ArrayMesh)         show the rebuilt posed mesh
#   actor_state() -> { pos, heading }  actor floor position/heading (actors only)
#   move_actor(pos, heading)      sync the actor to the model after a move anim
#   pose_changed()                e.g. refresh picking geometry
# Animations step at the ANM frame rate without interpolation.

# Blend between ACT frames every rendered frame (gengine samples by time);
# false = step at the ANM frame rate.
static var interpolate := true

const KIND_PROP := "prop"
const KIND_ACTOR := "actor"

var rig: GK3ModelRig
var kind := KIND_PROP
var config := {}                 # CHARACTERS.TXT entry for actors ({} = none)
var model_world := Transform3D.IDENTITY

var apply_transform := Callable()
var apply_mesh := Callable()
var actor_state := Callable()
var move_actor := Callable()
var pose_changed := Callable()
# Called when a non-GAS anim starts on this model (gengine: StopFidget / pause GAS).
var scripted_anim_started := Callable()
# Called after a vertex anim on this model stopped (e.g. to resume idle fidgets).
var anim_stopped := Callable()

var _anim: GK3VertexAnimation = null
var _fps := 15
var _timer := 0.0
var _frame := -1
var _allow_move := false
var _stop_callback := Callable()
# Anchored anims (walk cycles) play in place: every frame the model's floor
# point is pinned to the actor and its facing to the actor's heading, so the
# anim's root motion is replaced by the walker's own movement.
var _anchored := false
var _anchor_facing := 0.0
# The actor's DOR_<model> facing helper (gengine GKActor mModelFacingHelper):
# walk anims animate it alongside the body, and while it plays its arrow gives
# the model's walking direction. Without it, the facing comes from the
# hip/shoe triangle at the anim's first frame, which is skewed mid-stride.
var facing_helper: GK3AnimatedModel = null
var facing_helper_reversed := false   # Mosely/Demon arrows point the other way
var has_played := false   # started an anim at least once (facing helpers: still in the bind pose)
var _from_autoscript := false
# Parent model (e.g. a newspaper carried by Emilio): this model follows the
# parent's transform every frame (gengine VertexAnimator::OnLateUpdate).
var _parent: GK3AnimatedModel = null


func is_playing() -> bool:
	return _anim != null

func playing_animation() -> GK3VertexAnimation:
	return _anim

# gengine GKProp/GKActor::StartAnimation. `absolute_transform` is used when
# `absolute`; relative anims on actors start at the actor's position/heading.
func start(anim: GK3VertexAnimation, fps: int, start_time: float, absolute: bool, absolute_transform: Transform3D, allow_move: bool, stop_callback := Callable(), anchored := false, from_autoscript := false, parent: GK3AnimatedModel = null) -> void:
	# A GAS (autoscript) anim never overrides a scripted one.
	if from_autoscript and is_playing() and not _from_autoscript:
		return
	if not from_autoscript and scripted_anim_started.is_valid():
		scripted_anim_started.call()
	stop()
	has_played = true
	_from_autoscript = from_autoscript
	_parent = parent if parent != self else null
	_anim = anim
	_fps = maxi(fps, 1)
	_timer = start_time
	_anchored = anchored and kind == KIND_ACTOR and not config.is_empty()
	_allow_move = (allow_move or absolute) and not _anchored
	_stop_callback = stop_callback
	_frame = -1
	_sample_at_timer()
	if _anchored:
		var facing := rig.facing_direction(config)
		_anchor_facing = atan2(facing.x, facing.z)
		model_world = _anchored_transform()
	elif _parent != null:
		model_world = _parent.model_world
	elif absolute:
		model_world = absolute_transform
	elif kind == KIND_ACTOR:
		model_world = _model_transform_for_actor()
	_commit()

# gengine *::SampleAnimation (init anims): pose at `frame`, place if absolute.
func sample(anim: GK3VertexAnimation, frame: int, absolute: bool, absolute_transform: Transform3D) -> void:
	rig.apply_frame(anim, frame)
	if absolute:
		model_world = absolute_transform
	elif kind == KIND_ACTOR:
		model_world = _model_transform_for_actor()
	_commit()
	if kind == KIND_ACTOR and absolute:
		_sync_actor_to_model()

# Stops the playing anim (all if `anim` is null or matches).
func stop(anim: GK3VertexAnimation = null) -> void:
	if _anim == null or (anim != null and anim != _anim):
		return
	_anim = null
	_parent = null
	# The actor ends up where the model's feet are, move anim or not: gengine's
	# OnVertexAnimationStop reverts a non-move anim's actor, but OnLateUpdate
	# then runs SyncActorToModelPositionAndRotation every frame (GK3.exe
	# FUN_0041838e likewise re-derives the actor from the feet each frame while
	# not walking: FUN_00417e56(0)). So the next relative anim (a fidget) starts
	# from the pose this one left, e.g. Grace standing on the CS2 chair
	# (GraCs2StndOnChr, then her GraCs2ChairIdle fidgets). Walk cycles (anchored)
	# follow the walker instead.
	if kind == KIND_ACTOR and not _anchored:
		_sync_actor_to_model()
	var callback := _stop_callback
	_stop_callback = Callable()
	if callback.is_valid():
		callback.call()
	if anim_stopped.is_valid():
		anim_stopped.call()

func update(delta: float) -> void:
	if _anim == null:
		return
	_timer += delta
	var duration := _anim.get_duration(_fps)
	_sample_at_timer()
	if _anim != null and (_anchored or _parent != null):
		model_world = _anchored_transform() if _anchored else _parent.model_world
		if apply_transform.is_valid():
			apply_transform.call(model_world)
	if _timer >= duration:
		stop(_anim)

func _anchored_transform() -> Transform3D:
	var floor_local: Variant = rig.floor_point(config)
	if floor_local == null or not actor_state.is_valid():
		return model_world
	var state: Dictionary = actor_state.call()
	var basis := Basis(Vector3.UP, deg_to_rad(float(state.get("heading", 0.0))) - _current_facing_angle())
	return Transform3D(basis, (state.get("pos", Vector3.ZERO) as Vector3) - basis * (floor_local as Vector3))

# Model-local facing angle for anchored playback: the facing helper's arrow
# while it animates (scenario A, every frame), else the start frame's.
# gengine uses the helper while walking even when it doesn't animate (scenario
# A: IsPlaying() || IsWalkingExceptTurn(); the helper keeps the model's
# rotation): Larry's walk anims have no DOR_LAR act, so his bind-pose arrow
# gives the facing. The hip/shoe triangle of a mid-stride frame made him walk
# out of LHE 202P at an angle.
func _current_facing_angle() -> float:
	if facing_helper != null and (facing_helper.is_playing() or not facing_helper.has_played):
		var dir: Variant = facing_helper.rig.dor_facing(facing_helper_reversed)
		if dir != null:
			return atan2((dir as Vector3).x, (dir as Vector3).z)
	return _anchor_facing

func _sample_at_timer() -> void:
	var frame := clampi(int(_timer * _fps), 0, maxi(_anim.frame_count - 1, 0))
	if interpolate:
		_frame = frame
		rig.apply_time(_anim, clampf(_timer, 0.0, _anim.get_duration(_fps)), _fps)
	else:
		if frame == _frame:
			return
		_frame = frame
		rig.apply_frame(_anim, frame)
	if _anchored:
		model_world = _anchored_transform()
	_commit()

func _commit() -> void:
	if apply_mesh.is_valid() and rig.dirty:
		apply_mesh.call(rig.build_mesh())
	if apply_transform.is_valid():
		apply_transform.call(model_world)
	if pose_changed.is_valid():
		pose_changed.call()

# Puts the model so its floor point sits on the actor and it faces the actor's
# heading (gengine SetModelPositionToActorPosition + ...RotationToActorRotation).
func _model_transform_for_actor() -> Transform3D:
	if not actor_state.is_valid():
		return model_world
	var state: Dictionary = actor_state.call()
	var actor_pos: Vector3 = state.get("pos", Vector3.ZERO)
	var heading := deg_to_rad(float(state.get("heading", 0.0)))
	var floor_local: Variant = rig.floor_point(config) if not config.is_empty() else null
	if floor_local == null:
		# No CHARACTERS.TXT entry: models face -Z with their origin on the floor.
		return Transform3D(Basis(Vector3.UP, heading + PI), actor_pos)
	var facing := rig.facing_direction(config)
	var yaw := heading - atan2(facing.x, facing.z)
	var basis := Basis(Vector3.UP, yaw)
	return Transform3D(basis, actor_pos - basis * (floor_local as Vector3))

# The actor was placed explicitly (InitEgoPosition / SetActorPosition): the
# model follows it, so a still-running move anim doesn't sync the actor back to
# where the model used to be (gengine GKActor::SetPosition ->
# SetModelPositionToActorPosition).
func actor_repositioned() -> void:
	if kind != KIND_ACTOR:
		return
	model_world = _model_transform_for_actor()
	if apply_transform.is_valid():
		apply_transform.call(model_world)

# gengine SyncActorToModelPositionAndRotation.
func _sync_actor_to_model() -> void:
	if not move_actor.is_valid() or config.is_empty():
		return
	var floor_local: Variant = rig.floor_point(config)
	if floor_local == null:
		return
	var floor_world := model_world * (floor_local as Vector3)
	var facing := model_world.basis * rig.facing_direction(config)
	facing.y = 0.0
	move_actor.call(floor_world, GK3ApproachPlanner.heading_from_direction(facing))
	# The actor moved under the model: keep the model where it is.
	if apply_transform.is_valid():
		apply_transform.call(model_world)

# Where the actor must stand for an anim to start seamlessly (gengine
# GKActor::WalkToAnimationStart): hip point and facing of the anim's first
# frame, placed by the node's absolute transform. Returns {} without config.
func animation_start_pose(anim: GK3VertexAnimation, node: Dictionary) -> Dictionary:
	if config.is_empty():
		return {}
	var hip_mesh: int = config.get("hip_mesh", -1)
	var t: Variant = anim.sample_transform(0, hip_mesh)
	var hip: Variant = anim.sample_position(0, hip_mesh, config.get("hip_group", -1), config.get("hip_point", -1))
	if t == null or hip == null:
		return {}
	var mesh_xform: Transform3D = t
	var left: Variant = anim.sample_transform(0, config.get("lshoe_mesh", -1))
	var right: Variant = anim.sample_transform(0, config.get("rshoe_mesh", -1))
	var hip_origin := mesh_xform.origin
	var left_origin: Vector3 = (left as Transform3D).origin if left != null else hip_origin
	var right_origin: Vector3 = (right as Transform3D).origin if right != null else hip_origin
	if node.get("absolute", false):
		var to_world := GK3Animation.absolute_transform(node)
		# gengine uses the world-to-model heading only for this placement.
		to_world.basis = Basis(Vector3.UP, deg_to_rad(float(node.get("world_to_model_heading", 0.0))))
		mesh_xform = to_world * mesh_xform
		hip_origin = to_world * hip_origin
		left_origin = to_world * left_origin
		right_origin = to_world * right_origin
	var walk_pos := mesh_xform * (hip as Vector3)
	var perp := (right_origin - left_origin).cross(hip_origin - left_origin)
	perp.y = 0.0
	# gengine takes the hip mesh's yaw (Heading::FromQuaternion: isolate the Y
	# rotation, then +Z) or that + 180°, whichever matches the model's facing (the
	# hip/shoe triangle normal) — "models usually face -Z, but not always". Picking
	# the candidate closest to the normal states that directly (comparing against
	# the hip Y axis came out reversed here: R25 GabR25Arm1 faced away from the
	# armoire).
	var rotation := mesh_xform.basis.get_rotation_quaternion()
	var yaw_only := Quaternion(0.0, rotation.y, 0.0, rotation.w).normalized()
	var heading := GK3ApproachPlanner.heading_from_direction(yaw_only * Vector3(0, 0, 1))
	if perp.length_squared() > 0.000001:
		var facing_heading := GK3ApproachPlanner.heading_from_direction(perp)
		if absf(angle_difference(deg_to_rad(heading), deg_to_rad(facing_heading))) > PI / 2:
			heading = fposmod(heading + 180.0, 360.0)
	return { "pos": walk_pos, "heading": heading }
