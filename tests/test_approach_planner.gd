extends SceneTree

# Standalone checks for scripts/approach_planner.gd (gengine Scene::ExecuteAction
# approach selection) with synthetic positions/models in GK3 world space.
# Run with: godot --headless --path <project> --script res://tests/test_approach_planner.gd

var _failures := 0
var _checks := 0

func _init() -> void:
	_run()
	print("approach_planner tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

const POSITIONS := {
	"DRESSER_POS": { "pos": Vector3(100, 0, 50), "heading": "{90}" },
}
var MODELS := {
	"r25dresser": AABB(Vector3(200, 0, 200), Vector3(40, 80, 20)),   # center (220, 40, 210)
	"r25painting": AABB(Vector3(-30, 60, 10), Vector3(20, 20, 2)),   # center (-20, 70, 11)
}

func _ctx(ego: Vector3, clicked := "") -> Dictionary:
	return {
		"ego_position": ego,
		"position_lookup": func(n: String) -> Dictionary: return POSITIONS.get(n.to_upper(), {}),
		"model_aabb": func(n: String) -> AABB: return MODELS.get(n.to_lower(), AABB()),
		"clicked_model": clicked,
	}

func _run() -> void:
	var P := GK3ApproachPlanner
	_check(is_equal_approx(P.heading_from_direction(Vector3(0, 0, 1)), 0.0), "+Z is heading 0")
	_check(is_equal_approx(P.heading_from_direction(Vector3(1, 0, 0)), 90.0), "+X is heading 90")
	_check(is_equal_approx(P.heading_from_direction(Vector3(-1, 5, 0)), 270.0), "-X is heading 270 (y ignored)")

	var plan := P.plan({ "approach": "", "target": "" }, _ctx(Vector3.ZERO))
	_check(plan.kind == P.KIND_NONE, "no approach -> run immediately")

	plan = P.plan({ "approach": "WalkTo", "target": "dresser_pos" }, _ctx(Vector3.ZERO))
	_check(plan.kind == P.KIND_WALK and plan.position == Vector3(100, 0, 50) and is_equal_approx(plan.heading, 90.0) and plan.exact, "WalkTo: exact walk to the SIF position, ending on its heading")
	plan = P.plan({ "approach": "WALKTO", "target": "NOWHERE" }, _ctx(Vector3.ZERO))
	_check(plan.kind == P.KIND_NONE, "WalkTo to an unknown position runs immediately")

	plan = P.plan({ "approach": "NearModel", "target": "R25DRESSER" }, _ctx(Vector3(0, 0, 0)))
	_check(plan.kind == P.KIND_WALK and plan.position == Vector3(220, 0, 210) and is_nan(plan.heading) and not plan.exact, "NearModel far away: walk toward the model (at ego height), no end heading")
	plan = P.plan({ "approach": "NearModel", "target": "r25dresser" }, _ctx(Vector3(200, 20, 180)))
	_check(plan.kind == P.KIND_TURN and is_equal_approx(plan.heading, P.heading_from_direction(Vector3(20, 0, 30))), "NearModel within 60 units: just turn to it")

	plan = P.plan({ "approach": "TurnToModel", "target": "r25painting" }, _ctx(Vector3(-20, 0, -89)))
	_check(plan.kind == P.KIND_TURN and is_equal_approx(plan.heading, 0.0), "TurnToModel faces the AABB center")
	plan = P.plan({ "approach": "TurnToModel", "target": "ghost" }, _ctx(Vector3.ZERO))
	_check(plan.kind == P.KIND_NONE, "TurnToModel to a missing model runs immediately")

	plan = P.plan({ "approach": "WalkToSee", "target": "r25painting" }, _ctx(Vector3.ZERO))
	_check(plan.kind == P.KIND_WALK_TO_SEE and plan.aabb == MODELS["r25painting"], "WalkToSee hands the target AABB to the walker")

	plan = P.plan({ "approach": "Anim", "target": "gabR25OpenDresser" }, _ctx(Vector3.ZERO, "r25dresser"))
	_check(plan.kind == P.KIND_WALK and plan.position == Vector3(220, 0, 210) and plan.has("fallback"), "Anim: approaches the clicked model until animations load")

	var ctx_walkable := _ctx(Vector3(0, 0, 0))
	ctx_walkable["nearest_walkable"] = func(p: Vector3) -> Vector3: return Vector3(p.x, p.y, 180.0)
	plan = P.plan({ "approach": "NearModel", "target": "r25dresser" }, ctx_walkable)
	_check(plan.kind == P.KIND_WALK and plan.position == Vector3(220, 0, 180), "NearModel walks to the boundary's nearest walkable point to the model")

	var ctx_anim := _ctx(Vector3(0, 3, 0), "r25dresser")
	ctx_anim["anim_start_pose"] = func(n: String) -> Dictionary: return { "pos": Vector3(30, 40, 232), "heading": 359.5 } if n == "GabR25Arm1" else {}
	plan = P.plan({ "approach": "ANIM", "target": "GabR25Arm1" }, ctx_anim)
	_check(plan.kind == P.KIND_WALK and plan.position == Vector3(30, 3, 232) and is_equal_approx(plan.heading, 359.5) and plan.exact and not plan.has("fallback"), "Anim with animation data: exact walk to the anim's start pose (at ego height)")

	for unused in ["Near", "Region", "TurnTo"]:
		_check(P.plan({ "approach": unused, "target": "DRESSER_POS" }, _ctx(Vector3.ZERO)).kind == P.KIND_NONE, "%s (unused in GK3) runs immediately" % unused)

	var probes := P.view_probe_points(MODELS["r25dresser"])
	_check(probes.size() == 6 and probes.has(Vector3(220, 80, 210)) and probes.has(Vector3(200, 40, 210)), "six AABB face centers")
	_check(is_nan(P.parse_heading("")) and is_equal_approx(P.parse_heading("{45}"), 45.0), "heading parsing")
