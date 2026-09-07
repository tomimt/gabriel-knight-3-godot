extends CharacterBody3D

# The original game has no gravity/rigid-body physics; actors are clamped to
# the room floor by height, not simulated. This controller only resolves
# horizontal wall/prop collisions via move_and_slide(); interpreter.gd grounds
# the Y position every frame with a floor raycast (see _ground_player_body).
const ROTATION_SPEED = 10.0
const DECELERATION = 10.8

var movement_input := Vector3.ZERO
var move_speed := 1.8
var ground_offset := 0.24

func _physics_process(delta: float) -> void:
	velocity.y = 0.0

	if movement_input.length_squared() > 0.0001:
		velocity.x = movement_input.x * move_speed
		velocity.z = movement_input.z * move_speed
		var target_angle = atan2(movement_input.x, movement_input.z)
		rotation.y = lerp_angle(rotation.y, target_angle, clamp(ROTATION_SPEED * delta, 0.0, 1.0))
	else:
		velocity.x = move_toward(velocity.x, 0.0, DECELERATION * delta)
		velocity.z = move_toward(velocity.z, 0.0, DECELERATION * delta)

	move_and_slide()
