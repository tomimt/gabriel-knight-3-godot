extends RefCounted
class_name GK3ApproachPlanner

# GK3ApproachPlanner — what ego does before an NVC action's script runs
# (gengine Scene::ExecuteAction). Pure planning in GK3 world space; the
# interpreter carries out the plan (walk/turn) and then executes the action.
#
#   WalkTo      target = SIF position: walk there exactly, end on its heading
#   NearModel   target = model: walk next to it; within 60 units just turn to it
#   TurnToModel target = model (or BSP object): turn to face its AABB center
#   WalkToSee   target = model: walk until it is in view, then turn to face it
#   Anim        target = animation: walk to the anim's first-frame pose
#               (ctx.anim_start_pose); without it, approach the clicked object
#               like NearModel.
#   Near/Region/TurnTo  never used in GK3: run immediately.
# A missing target runs the action immediately, as in gengine.

const KIND_NONE := "none"
const KIND_WALK := "walk"
const KIND_TURN := "turn"
const KIND_WALK_TO_SEE := "walk_to_see"

const NEAR_MODEL_TURN_DISTANCE := 60.0  # gengine NearModel: closer than this = turn only
const WALK_TO_SEE_MAX_DISTANCE := 200.0 # gengine IsWalkToSeeTargetInView
const WALK_TO_SEE_TURN_DOT := 0.8       # gengine WalkToSee: turn only if not roughly facing


# `ctx`:
#   ego_position: Vector3        ego's floor position (world)
#   position_lookup: Callable    SIF position name -> { pos: Vector3, heading } or {}
#   model_aabb: Callable         model/object name -> AABB (world), size zero if unknown
#   clicked_model: String        model that was clicked (Anim fallback)
#   anim_start_pose: Callable    animation name -> { pos, heading } or {} (Anim)
#   nearest_walkable: Callable   world pos -> nearest walkable world pos (NearModel)
# Returns { kind, ... }:
#   walk:        position (Vector3), heading (degrees, NAN = keep), exact (bool)
#   turn:        heading (degrees)
#   walk_to_see: aabb (AABB)
static func plan(action: Dictionary, ctx: Dictionary) -> Dictionary:
	var approach := str(action.get("approach", "")).to_lower()
	var target := str(action.get("target", ""))
	var ego: Vector3 = ctx.get("ego_position", Vector3.ZERO)
	match approach:
		"walkto":
			var entry: Dictionary = _lookup_position(ctx, target)
			if entry.is_empty():
				return _none("position '%s' not found" % target)
			return { "kind": KIND_WALK, "position": entry.get("pos", Vector3.ZERO), "heading": parse_heading(entry.get("heading", NAN)), "exact": true }
		"nearmodel":
			return _near(_model_aabb(ctx, target), ego, target, ctx)
		"anim":
			# Walk to where the anim's first frame has ego standing (gengine
			# WalkToAnimationStart), if the animation data is available.
			var start_lookup: Callable = ctx.get("anim_start_pose", Callable())
			var start_pose: Dictionary = start_lookup.call(target) if start_lookup.is_valid() else {}
			if not start_pose.is_empty():
				var pos: Vector3 = start_pose.pos
				return { "kind": KIND_WALK, "position": Vector3(pos.x, ego.y, pos.z), "heading": float(start_pose.heading), "exact": true }
			var clicked := str(ctx.get("clicked_model", ""))
			var near := _near(_model_aabb(ctx, clicked), ego, clicked, ctx)
			near["fallback"] = "anim %s (no animation data yet)" % target
			return near
		"turntomodel":
			var aabb := _model_aabb(ctx, target)
			if aabb.size == Vector3.ZERO:
				return _none("model '%s' not found" % target)
			return { "kind": KIND_TURN, "heading": heading_from_direction(aabb.get_center() - ego) }
		"walktosee":
			var see := _model_aabb(ctx, target)
			if see.size == Vector3.ZERO:
				return _none("WalkToSee target '%s' not found" % target)
			return { "kind": KIND_WALK_TO_SEE, "aabb": see }
	return _none("")

static func _near(aabb: AABB, ego: Vector3, target: String, ctx := {}) -> Dictionary:
	if aabb.size == Vector3.ZERO:
		return _none("model '%s' not found" % target)
	var center := aabb.get_center()
	if ego.distance_squared_to(center) < NEAR_MODEL_TURN_DISTANCE * NEAR_MODEL_TURN_DISTANCE:
		return { "kind": KIND_TURN, "heading": heading_from_direction(center - ego) }
	# gengine walks to the walker boundary's nearest walkable point to the center
	# (ctx.nearest_walkable); without a boundary, toward the center until blocked.
	var walk_pos := Vector3(center.x, ego.y, center.z)
	var nearest: Callable = ctx.get("nearest_walkable", Callable())
	if nearest.is_valid():
		var p: Vector3 = nearest.call(walk_pos)
		walk_pos = Vector3(p.x, ego.y, p.z)
	return { "kind": KIND_WALK, "position": walk_pos, "heading": NAN, "exact": false }

static func _none(reason: String) -> Dictionary:
	return { "kind": KIND_NONE, "reason": reason }

static func _lookup_position(ctx: Dictionary, name: String) -> Dictionary:
	var lookup: Callable = ctx.get("position_lookup", Callable())
	if name.is_empty() or not lookup.is_valid():
		return {}
	return lookup.call(name)

static func _model_aabb(ctx: Dictionary, name: String) -> AABB:
	var lookup: Callable = ctx.get("model_aabb", Callable())
	if name.is_empty() or not lookup.is_valid():
		return AABB()
	return lookup.call(name)

# GK3 heading in degrees: 0 = +Z, 90 = +X (gengine Heading::FromDirection).
static func heading_from_direction(direction: Vector3) -> float:
	return fposmod(rad_to_deg(atan2(direction.x, direction.z)), 360.0)

static func parse_heading(raw: Variant) -> float:
	if raw is float or raw is int:
		return float(raw)
	var text := str(raw).replace("{", "").replace("}", "").strip_edges()
	return text.to_float() if text.is_valid_float() else NAN

# The six AABB face centers gengine casts at to decide if a WalkToSee target is
# visible (IsWalkToSeeTargetInView).
static func view_probe_points(aabb: AABB) -> PackedVector3Array:
	var c := aabb.get_center()
	var mn := aabb.position
	var mx := aabb.end
	return PackedVector3Array([
		Vector3(c.x, mx.y, c.z), Vector3(mx.x, c.y, c.z), Vector3(c.x, c.y, mx.z),
		Vector3(c.x, mn.y, c.z), Vector3(mn.x, c.y, c.z), Vector3(c.x, c.y, mn.z),
	])
