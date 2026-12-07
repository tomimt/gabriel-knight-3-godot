extends SceneTree

# Checks for scripts/camera_collision.gd (gengine GameCamera::ResolveCollisions,
# Collide::SphereTriangle): one-sided swept-sphere camera collision. Synthetic
# geometry: a 200x200 wall in the z = 0 plane facing +z.
# Run with: godot --headless --path <project> --script res://tests/test_camera_collision.gd

var _checks := 0
var _failures := 0

func _init() -> void:
	_test_wall()
	_test_vertex_and_edge()
	_test_helpers()
	print("camera collision tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

# Two triangles; winding so cross(p1 - p0, p2 - p0) = +z (the front).
func _wall() -> GK3CameraCollision:
	var a := Vector3(-100, -100, 0)
	var b := Vector3(100, -100, 0)
	var c := Vector3(100, 100, 0)
	var d := Vector3(-100, 100, 0)
	var col := GK3CameraCollision.new()
	col.set_faces(PackedVector3Array([a, b, c, a, c, d]))
	return col

func _test_wall() -> void:
	var col := _wall()
	_check(col.triangle_count() == 2, "two triangles")
	var r := col.resolve(Vector3(0, 0, 50), Vector3(0, 0, -100))
	_check(is_equal_approx(r.z, 16.0) and is_zero_approx(r.x), "stops one radius in front (got %s)" % r)
	r = col.resolve(Vector3(0, 0, 50), Vector3(0, 0, -20))
	_check(r.is_equal_approx(Vector3(0, 0, 30)), "short move unaffected (got %s)" % r)
	r = col.resolve(Vector3(0, 0, 50), Vector3(60, 0, -60))
	_check(is_equal_approx(r.z, 16.0) and r.x > 30.0, "slides along the wall (got %s)" % r)
	# One-sided: from behind the wall the camera passes through.
	r = col.resolve(Vector3(0, 0, -50), Vector3(0, 0, 100))
	_check(r.is_equal_approx(Vector3(0, 0, 50)), "back face doesn't block (got %s)" % r)
	# Already overlapping (5 units in front): moving away is free...
	r = col.resolve(Vector3(0, 0, 5), Vector3(0, 0, 30))
	_check(r.is_equal_approx(Vector3(0, 0, 35)), "can leave an overlap (got %s)" % r)
	r = col.resolve(Vector3(0, 0, 5), Vector3(20, 0, 0))
	_check(r.is_equal_approx(Vector3(20, 0, 5)), "can move along it while overlapping (got %s)" % r)
	# ...moving deeper pushes back out to the surface distance.
	r = col.resolve(Vector3(0, 0, 5), Vector3(0, 0, -3))
	_check(r.z >= 5.0 - 0.001, "no deeper into an overlapped wall (got %s)" % r)
	_check(GK3CameraCollision.new().resolve(Vector3(1, 2, 3), Vector3(1, 1, 1)) == Vector3(2, 3, 4), "no bounds: free movement")

func _test_vertex_and_edge() -> void:
	var col := _wall()
	# Moving parallel to the wall never collides (gengine: must move toward the front).
	var r := col.resolve(Vector3(110, 0, 5), Vector3(-40, 0, 0))
	_check(r.is_equal_approx(Vector3(70, 0, 5)), "parallel move is free (got %s)" % r)
	# 10 units past the x = 100 edge, moving toward the plane: the edge stops the
	# sphere when it is one radius away (z = sqrt(16^2 - 10^2)).
	var hit := GK3CameraCollision.sphere_triangle(Vector3(110, 0, 30), 16.0, Vector3(-100, -100, 0), Vector3(100, -100, 0), Vector3(100, 100, 0), Vector3(0, 0, 1), Vector3(0, 0, -40))
	var expect_t := (30.0 - sqrt(256.0 - 100.0)) / 40.0
	_check(not hit.is_empty() and absf(float(hit.t) - expect_t) < 0.001, "edge hit at the right time (got %s, want t=%f)" % [hit, expect_t])
	_check(not hit.is_empty() and (hit.normal as Vector3).x > 0.5, "edge normal points away from the edge (got %s)" % [hit])
	# resolve() then slides the rest along that normal (second pass), away from the wall.
	r = col.resolve(Vector3(110, 0, 30), Vector3(0, 0, -40))
	_check(r.x > 110.0 and r.z > 0.0, "slides off the edge (got %s)" % r)
	r = col.resolve(Vector3(130, 0, 0), Vector3(-10, 0, -1))
	_check(r.is_equal_approx(Vector3(120, 0, -1)), "far from the edge: free (got %s)" % r)

func _test_helpers() -> void:
	var p0 := Vector3(0, 0, 0)
	var p1 := Vector3(10, 0, 0)
	var p2 := Vector3(0, 10, 0)
	_check(GK3CameraCollision.triangle_contains_point(p0, p1, p2, Vector3(2, 2, 0)), "point inside")
	_check(not GK3CameraCollision.triangle_contains_point(p0, p1, p2, Vector3(8, 8, 0)), "point outside")
	_check(GK3CameraCollision.sphere_intersects_triangle(Vector3(2, 2, 5), 6.0, p0, p1, p2), "sphere overlaps")
	_check(not GK3CameraCollision.sphere_intersects_triangle(Vector3(2, 2, 7), 6.0, p0, p1, p2), "sphere clear")
