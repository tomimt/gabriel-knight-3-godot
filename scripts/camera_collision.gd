class_name GK3CameraCollision
extends RefCounted

# The player camera's collision with the scene's camera bounds models (SIF
# cameraBounds= plus Sheep CameraBoundaryBlockModel), ported from gengine
# GameCamera::ResolveCollisions and Collide::SphereTriangle (Collisions.cpp).
# A 16-unit sphere (kCameraColliderRadius) sweeps along the move. Up to two
# passes slide the remaining motion along the surface it hit.
#
# The collision is one-sided: a triangle only stops motion *toward its front
# face* (normal = cross(p1 - p0, p2 - p0), gengine's clockwise/left-handed
# convention in GK3 world space), even while the sphere already overlaps it.
# A camera that starts inside or against the bounds can always move away.
# Godot's double-sided ConcavePolygonShape3D plus move_and_collide's
# depenetration trapped it instead: R29 and R31's FR_B29/FR_B31 cameras
# (leaving the bathroom) start next to the standing lamp's bounds and could
# barely move.
#
# Everything is in GK3 world space (unmirrored), as gengine has it.

const RADIUS := 16.0   # gengine GameCamera::kCameraColliderRadius

var _tris := PackedVector3Array()      # p0, p1, p2 per triangle
var _normals := PackedVector3Array()   # front normal per triangle
var _mins := PackedVector3Array()      # AABB per triangle (exact culling)
var _maxs := PackedVector3Array()

func set_faces(faces: PackedVector3Array) -> void:
	_tris = PackedVector3Array()
	_normals = PackedVector3Array()
	_mins = PackedVector3Array()
	_maxs = PackedVector3Array()
	for i in range(0, faces.size() - 2, 3):
		var p0 := faces[i]
		var p1 := faces[i + 1]
		var p2 := faces[i + 2]
		var n := (p1 - p0).cross(p2 - p0)
		if n.length_squared() < 1e-12:
			continue   # degenerate (gengine's Normalize of a zero vector gives no usable plane)
		_tris.append(p0)
		_tris.append(p1)
		_tris.append(p2)
		_normals.append(n.normalized())
		_mins.append(Vector3(minf(p0.x, minf(p1.x, p2.x)), minf(p0.y, minf(p1.y, p2.y)), minf(p0.z, minf(p1.z, p2.z))))
		_maxs.append(Vector3(maxf(p0.x, maxf(p1.x, p2.x)), maxf(p0.y, maxf(p1.y, p2.y)), maxf(p0.z, maxf(p1.z, p2.z))))

func is_empty() -> bool:
	return _normals.is_empty()

func triangle_count() -> int:
	return _normals.size()

# gengine GameCamera::ResolveCollisions: where the camera ends up moving from
# `start` by `offset`.
func resolve(start: Vector3, offset: Vector3, radius := RADIUS) -> Vector3:
	if is_empty() or offset.length_squared() == 0.0:
		return start + offset
	var position := start
	var move := offset
	var pass_count := 0
	while move.length_squared() > 0.0 and pass_count < 2:
		pass_count += 1
		var collided := false
		var smallest_t := 1.0
		var collision_normal := Vector3.ZERO
		# A triangle can only be hit (or already overlapped) within `radius` of the swept segment.
		var lo := Vector3(minf(position.x, position.x + move.x), minf(position.y, position.y + move.y), minf(position.z, position.z + move.z)) - Vector3.ONE * radius
		var hi := Vector3(maxf(position.x, position.x + move.x), maxf(position.y, position.y + move.y), maxf(position.z, position.z + move.z)) + Vector3.ONE * radius
		for t_index in _normals.size():
			var mn := _mins[t_index]
			var mx := _maxs[t_index]
			if mx.x < lo.x or mn.x > hi.x or mx.y < lo.y or mn.y > hi.y or mx.z < lo.z or mn.z > hi.z:
				continue
			var hit := sphere_triangle(position, radius, _tris[t_index * 3], _tris[t_index * 3 + 1], _tris[t_index * 3 + 2], _normals[t_index], move)
			if hit.is_empty():
				continue
			var t: float = hit.t
			# A negative t means already intersecting; it must really be so.
			if t < 0.0 and not sphere_intersects_triangle(position, radius, _tris[t_index * 3], _tris[t_index * 3 + 1], _tris[t_index * 3 + 2]):
				continue
			if t < smallest_t:
				collided = true
				smallest_t = t
				collision_normal = hit.normal
		var move_from := position
		position += move * smallest_t
		if not collided:
			break
		# Slide: project the rest of the motion onto the tangent plane at the contact.
		var target := move_from + move
		var tangent_point := target - collision_normal * collision_normal.dot(target - position)
		move = tangent_point - position
	return position

# gengine Collide::SphereTriangle: { t, normal } for a sphere at `center`
# moving by `offset` into the triangle, or {} (t is a fraction of offset; it
# can be negative when the sphere already overlaps the triangle).
static func sphere_triangle(center: Vector3, radius: float, p0: Vector3, p1: Vector3, p2: Vector3, tri_normal: Vector3, offset: Vector3) -> Dictionary:
	# Must move toward the front of the triangle.
	if tri_normal.dot(offset) >= 0.0:
		return {}
	var collided := false
	var smallest_t := INF
	var out_normal := Vector3.ZERO
	# Pass 1: sphere vs plane.
	var signed_dist := tri_normal.dot(center - p0)
	if signed_dist < -radius:
		return {}
	if signed_dist >= 0.0:
		signed_dist -= radius
		var toward := (-tri_normal).dot(offset)
		var t := signed_dist / toward
		if t > 1.0:
			return {}
		var point_on_sphere := center + offset.normalized() * radius
		var point_on_plane := point_on_sphere + offset * t
		if triangle_contains_point(p0, p1, p2, point_on_plane):
			collided = true
			smallest_t = t
			out_normal = tri_normal
	# Pass 2: sphere vs vertices (lines from each vertex against the motion).
	for v: Vector3 in [p0, p1, p2]:
		var line_p1 := v - offset
		var x := v - center
		var y := line_p1 - v
		var a := y.dot(y)
		var b := 2.0 * x.dot(y)
		var c := x.dot(x) - radius * radius
		var disc := b * b - 4.0 * a * c
		if disc < 0.0 or a == 0.0:
			continue
		var t: float
		if disc == 0.0:
			t = -b / (2.0 * a)
		else:
			var t1 := (-b + sqrt(disc)) / (2.0 * a)
			var t2 := (-b - sqrt(disc)) / (2.0 * a)
			t = minf(t1, t2)
		if t < smallest_t and t >= 0.0:
			smallest_t = t
			collided = true
			out_normal = (center - (v + y * t)).normalized()
	# Pass 3: sphere vs edges.
	var pts := [p0, p1, p2]
	for i in 3:
		var e0: Vector3 = pts[i]
		var e1: Vector3 = pts[(i + 1) % 3]
		var e2 := e1 - offset
		var plane_n := (e1 - e0).cross(e2 - e0)
		if plane_n.length_squared() == 0.0:
			continue
		plane_n = plane_n.normalized()
		var plane_signed := plane_n.dot(center - e0)
		var center_to_plane := absf(plane_signed)
		if center_to_plane >= radius:
			continue
		var closest_on_plane := center - plane_n * plane_signed
		var edge := e1 - e0
		var closest_on_edge_line := e0 + edge * ((closest_on_plane - e0).dot(edge) / edge.dot(edge))
		var side := sqrt(radius * radius - center_to_plane * center_to_plane)
		var closest_on_sphere := closest_on_plane + (closest_on_edge_line - closest_on_plane).normalized() * side
		# 2D line test on the two smallest axes of the edge plane's normal.
		var ax := absf(plane_n.x)
		var ay := absf(plane_n.y)
		var az := absf(plane_n.z)
		var a0 := 0
		var a1 := 1
		if ax > ay and ax > az:
			a0 = 1
			a1 = 2
		elif ay > az:
			a0 = 0
			a1 = 2
		var in_move := closest_on_sphere + offset
		var line_t: Variant = _line_line_2d(Vector2(closest_on_sphere[a0], closest_on_sphere[a1]), Vector2(in_move[a0], in_move[a1]), Vector2(e0[a0], e0[a1]), Vector2(e1[a0], e1[a1]))
		if line_t == null:
			continue
		var hit_point := closest_on_sphere + offset * float(line_t)
		if (e0 - hit_point).dot(e1 - hit_point) > 0.0:
			continue   # outside the edge
		if float(line_t) < smallest_t and float(line_t) >= 0.0:
			collided = true
			smallest_t = float(line_t)
			out_normal = (center - closest_on_sphere).normalized()
	if not collided:
		return {}
	return { "t": smallest_t, "normal": out_normal }

# gengine Intersect::LineLine2D: the parameter along line 0, or null if parallel.
static func _line_line_2d(l0p0: Vector2, l0p1: Vector2, l1p0: Vector2, l1p1: Vector2) -> Variant:
	var d1 := l0p1 - l0p0
	var d2 := l1p1 - l1p0
	var denom := d2.y * d1.x - d2.x * d1.y
	if is_zero_approx(denom):
		return null
	return (d2.x * (l0p0.y - l1p0.y) - d2.y * (l0p0.x - l1p0.x)) / denom

# gengine Triangle::ContainsPoint ("testing normals").
static func triangle_contains_point(p0: Vector3, p1: Vector3, p2: Vector3, point: Vector3) -> bool:
	var a := p0 - point
	var b := p1 - point
	var c := p2 - point
	var u := b.cross(c)
	var v := c.cross(a)
	var w := a.cross(b)
	return not (u.dot(v) < 0.0 or u.dot(w) < 0.0)

# gengine Intersect::TestSphereTriangle (closest point on the triangle within the radius).
static func sphere_intersects_triangle(center: Vector3, radius: float, p0: Vector3, p1: Vector3, p2: Vector3) -> bool:
	var closest := _closest_point_on_triangle(p0, p1, p2, center)
	return (closest - center).length_squared() < radius * radius

# gengine Triangle::GetClosestPoint.
static func _closest_point_on_triangle(p0: Vector3, p1: Vector3, p2: Vector3, point: Vector3) -> Vector3:
	var n := (p1 - p0).cross(p2 - p0).normalized()
	var test := point - n * n.dot(point - p0)
	if triangle_contains_point(p0, p1, p2, test):
		return test
	var c01 := _closest_on_segment(p0, p1, test)
	var c12 := _closest_on_segment(p1, p2, test)
	var c20 := _closest_on_segment(p2, p0, test)
	var d01 := (test - c01).length_squared()
	var d12 := (test - c12).length_squared()
	var d20 := (test - c20).length_squared()
	var m := minf(d01, minf(d12, d20))
	if is_equal_approx(m, d01):
		return c01
	if is_equal_approx(m, d12):
		return c12
	return c20

static func _closest_on_segment(a: Vector3, b: Vector3, p: Vector3) -> Vector3:
	var ab := b - a
	var denom := ab.dot(ab)
	if denom == 0.0:
		return a
	return a + ab * clampf((p - a).dot(ab) / denom, 0.0, 1.0)
