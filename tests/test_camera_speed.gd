extends SceneTree

# interpreter.camera_move_speed: the free camera moves at a fixed speed in GK3
# world units (gengine GameCamera kSpeed 500, x2 fast), whatever the scene's
# preview scale (each BSP is normalized to 6 preview units).

var _checks := 0
var _failures := 0

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: ", label)

func _init() -> void:
	var script = load("res://scripts/interpreter.gd")
	# Preview scales measured in the real scenes: B25 (bathroom), R25, PLO.
	for preview_scale in [0.03027, 0.00429, 0.00103]:
		var speed: float = script.camera_move_speed(preview_scale, false)
		_check(is_equal_approx(speed / preview_scale, 500.0), "500 world units/s at scale %s" % preview_scale)
		var fast: float = script.camera_move_speed(preview_scale, true)
		_check(is_equal_approx(fast, speed * 2.0), "Shift doubles at scale %s" % preview_scale)
	_check(script.camera_move_speed(0.03027, false) > script.camera_move_speed(0.00429, false), "small room: more preview units/s")
	print("camera speed tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)
