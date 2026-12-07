extends CharacterBody3D

# The original game has no gravity/rigid-body physics; actors are clamped to
# the room floor by height, not simulated. This controller only resolves
# horizontal wall/prop collisions via move_and_slide(); interpreter.gd grounds
# the Y position every frame with a floor raycast (see _ground_player_body).
# Movement is point-and-click (GK3's real control scheme): interpreter.gd
# raycasts a mouse click onto the floor and calls walk_to() with the result.
#
# Walks can carry a finish callback (approaches: walk, then run the action) and
# an end heading (gengine Walker WalkToExact/WalkToBestEffort + TurnToFace). A
# new walk or stop_walking() drops the previous callback, like a new gengine walk
# plan does. Paths come from the scene's walker boundary (walk_path waypoints);
# if the walker still stops making progress (blocked by furniture), the walk
# ends where it is and the callback still runs (best effort).
const ROTATION_SPEED = 10.0
const DECELERATION = 10.8
const ARRIVE_DISTANCE = 0.02      # preview units (~5 GK3 units)
const TURN_DONE_ANGLE = 0.05      # radians
const STUCK_TIME = 0.35           # seconds without progress before giving up
const STUCK_MIN_FRACTION = 0.25   # of the distance move_speed covers in STUCK_TIME

var move_speed := 1.8
# false: follow the path exactly, without colliding (gengine Walker: the walker
# boundary path is the only constraint). The interpreter turns collisions off
# when the scene has a walker boundary. With them on, the capsule could catch
# on furniture next to the path (R25 106P: the plant by the couch) and the walk
# gave up short of its spot.
var collide := true
var ground_offset := 0.24
var _target_position = null # Vector3 or null (current waypoint)
var _waypoints: Array = []    # remaining waypoints after the current one
var _exact := false
var _final_yaw := NAN
var _turning := false
var _finish := Callable()
var _stop_check := Callable()
var _stuck_timer := 0.0
var _stuck_from := Vector3.ZERO

# `final_yaw` (radians, NAN = keep the walking direction) is turned to on arrival.
# `exact` snaps onto the target when reached. `stop_check` is called every
# physics frame while walking: return a yaw (float) to stop there and turn to it,
# or null to keep going (gengine WalkToSee).
func walk_to(target: Vector3, finish := Callable(), final_yaw := NAN, exact := false, stop_check := Callable()) -> void:
	walk_path([target], finish, final_yaw, exact, stop_check)

# Like walk_to, through intermediate waypoints (walker boundary paths); the
# end-of-walk behaviour (snap, final turn, finish) applies at the last point.
func walk_path(points: Array, finish := Callable(), final_yaw := NAN, exact := false, stop_check := Callable()) -> void:
	if points.is_empty():
		stop_walking()
		_final_yaw = final_yaw
		_finish = finish
		if not is_nan(final_yaw):
			_turning = true
		elif finish.is_valid():
			_finish = Callable()
			finish.call()
		return
	_waypoints = points.slice(1)
	_target_position = points[0]
	_finish = finish
	_final_yaw = final_yaw
	_exact = exact
	_stop_check = stop_check
	_turning = false
	_stuck_timer = 0.0
	_stuck_from = global_position

func turn_to(yaw: float, finish := Callable()) -> void:
	_target_position = null
	_waypoints = []
	_stop_check = Callable()
	_final_yaw = yaw
	_finish = finish
	_turning = true

func stop_walking() -> void:
	_target_position = null
	_waypoints = []
	_turning = false
	_finish = Callable()
	_stop_check = Callable()

# Warps to the end of the current walk and finishes it, facing the final yaw
# (gengine Walker::SkipToEnd: Esc walk skip, and walks during an action skip).
func skip_to_end() -> void:
	if _target_position != null:
		var last: Vector3 = _waypoints.back() if not _waypoints.is_empty() else _target_position
		_target_position = last
		_arrive(true)
	if _turning:
		rotation.y = _final_yaw
		_turning = false
		_finished()

func is_walking() -> bool:
	return _target_position != null or _turning

func _physics_process(delta: float) -> void:
	velocity.y = 0.0

	var movement_input := Vector3.ZERO
	if _target_position != null:
		var to_target: Vector3 = _target_position - global_position
		to_target.y = 0.0
		var distance = to_target.length()
		var stop_yaw: Variant = _stop_check.call() if _stop_check.is_valid() else null
		if stop_yaw != null:
			_final_yaw = float(stop_yaw)
			_arrive(false)
		elif distance <= ARRIVE_DISTANCE and not _waypoints.is_empty():
			_target_position = _waypoints.pop_front()   # next waypoint
			_stuck_timer = 0.0
			_stuck_from = global_position
		elif distance <= ARRIVE_DISTANCE:
			_arrive(_exact)
		elif _is_stuck(delta):
			_arrive(false)
		else:
			movement_input = to_target / distance

	if movement_input.length_squared() > 0.0001:
		velocity.x = movement_input.x * move_speed
		velocity.z = movement_input.z * move_speed
		var target_angle = atan2(movement_input.x, movement_input.z)
		rotation.y = lerp_angle(rotation.y, target_angle, clamp(ROTATION_SPEED * delta, 0.0, 1.0))
	else:
		velocity.x = move_toward(velocity.x, 0.0, DECELERATION * delta)
		velocity.z = move_toward(velocity.z, 0.0, DECELERATION * delta)
		if _turning:
			rotation.y = lerp_angle(rotation.y, _final_yaw, clamp(ROTATION_SPEED * delta, 0.0, 1.0))
			if absf(angle_difference(rotation.y, _final_yaw)) <= TURN_DONE_ANGLE:
				rotation.y = _final_yaw
				_turning = false
				_finished()

	# Not while standing still: depenetration would shove the idle body out of
	# furniture it was placed against (LHI 202P GabLhiChairStand ends by the
	# desk; with the height kept from the anim, the body sank ~18 units).
	if collide:
		if velocity.length_squared() > 0.0:
			move_and_slide()
	else:
		global_position += Vector3(velocity.x, 0.0, velocity.z) * delta

func _arrive(snap: bool) -> void:
	if snap:
		global_position = Vector3(_target_position.x, global_position.y, _target_position.z)
	_target_position = null
	_waypoints = []
	_stop_check = Callable()
	velocity = Vector3.ZERO
	if not is_nan(_final_yaw):
		_turning = true
	else:
		_finished()

func _finished() -> void:
	var finish := _finish
	_finish = Callable()
	if finish.is_valid():
		finish.call()

func _is_stuck(delta: float) -> bool:
	_stuck_timer += delta
	if _stuck_timer < STUCK_TIME:
		return false
	var progressed := Vector2(global_position.x - _stuck_from.x, global_position.z - _stuck_from.z).length()
	_stuck_timer = 0.0
	_stuck_from = global_position
	return progressed < move_speed * STUCK_TIME * STUCK_MIN_FRACTION
