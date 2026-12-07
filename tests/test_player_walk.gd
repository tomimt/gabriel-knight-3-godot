extends SceneTree

# Checks for scripts/player_character.gd path walking without collisions
# (collide = false, as with a walker boundary; gengine Walker follows the path
# exactly): the walk reaches every waypoint and snaps onto an exact target,
# and the finish callback runs once.
# Run with: godot --headless --path <project> --script res://tests/test_player_walk.gd

var _checks := 0
var _failures := 0

var _ran := false

# Runs on the first frame, once the body can be inside the tree (global_position).
func _process(_delta: float) -> bool:
	if _ran:
		return false
	_ran = true
	_test_path_walk()
	print("player walk tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)
	return false

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _test_path_walk() -> void:
	var body: CharacterBody3D = load("res://scripts/player_character.gd").new()
	root.add_child(body)
	body.collide = false
	body.global_position = Vector3.ZERO
	var finished := [0]
	var target := Vector3(-1.0, 0.0, 2.5)
	body.walk_path([Vector3(1.0, 0.0, 1.0), target], func() -> void: finished[0] += 1, NAN, true)
	_check(body.is_walking(), "walking after walk_path")
	var passed_waypoint := false
	for _i in 600:
		body._physics_process(1.0 / 60.0)
		if body.global_position.distance_to(Vector3(1.0, 0.0, 1.0)) < 0.05:
			passed_waypoint = true
		if not body.is_walking():
			break
	_check(passed_waypoint, "went through the waypoint")
	_check(not body.is_walking(), "walk ended")
	_check(Vector2(body.global_position.x, body.global_position.z).distance_to(Vector2(target.x, target.z)) < 0.001, "exact walk ends on the target (got %s)" % body.global_position)
	_check(finished[0] == 1, "finish callback ran once")
	_check(is_zero_approx(body.global_position.y), "no vertical drift")
	body.free()
