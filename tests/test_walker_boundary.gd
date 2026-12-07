extends SceneTree

# Standalone checks for scripts/walker_boundary.gd with a synthetic 8-bit BMP.
# Run with: godot --headless --path <project> --script res://tests/test_walker_boundary.gd

var _failures := 0
var _checks := 0

func _init() -> void:
	_run()
	print("walker_boundary tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

# 8-bit bottom-up BMP from rows given top-down (palette indices).
func _bmp(rows: Array) -> PackedByteArray:
	var h := rows.size()
	var w: int = (rows[0] as Array).size()
	var row_size := (w + 3) / 4 * 4
	var out := PackedByteArray()
	out.resize(54 + 1024 + row_size * h)
	out[0] = 0x42; out[1] = 0x4D
	out.encode_u32(10, 54 + 1024)
	out.encode_u32(14, 40)
	out.encode_s32(18, w)
	out.encode_s32(22, h)
	out.encode_u16(26, 1)
	out.encode_u16(28, 8)
	for y in h:
		var file_row := h - 1 - y
		for x in w:
			out[54 + 1024 + file_row * row_size + x] = rows[y][x]
	return out

# 10x10 room: border 255, a wall (255) across row 5 except a gap at x = 8,
# region 3 inside, a separate island (region 2) in the top-right corner.
func _rows() -> Array:
	var rows := []
	for y in 10:
		var row := []
		for x in 10:
			var v := 3
			if x == 0 or y == 0 or x == 9 or y == 9:
				v = 255
			elif y == 5 and x != 8:
				v = 255
			row.append(v)
		rows.append(row)
	return rows

func _run() -> void:
	var parsed := GK3WalkerBoundary.parse_bmp_indices(_bmp(_rows()))
	_check(parsed.width == 10 and parsed.height == 10 and parsed.indices[0] == 255 and parsed.indices[1 * 10 + 1] == 3, "8-bit BMP rows read top-down")
	_check(GK3WalkerBoundary.parse_bmp_indices(PackedByteArray([1, 2, 3])).is_empty(), "non-BMP rejected")

	# 10x10 pixels over a 100x100 world square starting at world (0, 0): offset 0.
	var b := GK3WalkerBoundary.from_bmp(_bmp(_rows()), Vector2(100, 100), Vector2.ZERO)
	_check(b.world_to_texture(Vector3(15, 0, 15)) == Vector2i(1, 8), "world -> texture flips Z (texture y = height - z)")
	var center := b.texture_to_world(Vector2i(1, 8))
	_check(center.is_equal_approx(Vector3(15, 0, 15)), "texture -> world is the pixel centre")
	_check(b.is_world_pos_walkable(Vector3(15, 0, 15)) and not b.is_world_pos_walkable(Vector3(5, 0, 5)), "border is not walkable")
	_check(b.get_region_index(Vector3(15, 0, 15)) == 3 and b.get_region_index(Vector3(-50, 0, 0)) == 255, "regions; outside the map = 255")

	var nearest := b.find_nearest_walkable_position(Vector3(5, 7, 25))
	_check(b.is_world_pos_walkable(nearest) and nearest.is_equal_approx(Vector3(15, 7, 25)), "nearest walkable pixel centre, height kept (got %s)" % nearest)
	_check(b.find_nearest_walkable_position(Vector3(30, 1, 30)) == Vector3(30, 1, 30), "walkable points are returned as-is")

	# From the bottom half (texture rows 6..8 = world z 15..35) to the top half
	# (rows 1..4 = z 55..85): the only way is through the gap at x = 8 (world 85).
	var path := b.find_path(Vector3(15, 0, 15), Vector3(15, 0, 75))
	var points: PackedVector3Array = path.points
	_check(path.reached and points.size() >= 3, "path found around the wall (%d nodes)" % points.size())
	var through_gap := false
	for p in points:
		if p.x > 75.0 and p.z > 40.0 and p.z < 60.0:
			through_gap = true
	_check(through_gap, "path goes through the gap at world x 85")
	_check(points[points.size() - 1].is_equal_approx(Vector3(15, 0, 75)), "ends exactly on a walkable goal")
	var ok := true
	for i in range(points.size() - 1):
		ok = ok and b._line_walkable(b.world_to_texture(points[i]), b.world_to_texture(points[i + 1]), false)
	_check(ok, "every path segment is walkable")

	var direct := b.find_path(Vector3(15, 0, 15), Vector3(75, 0, 25))
	_check(direct.reached and (direct.points as PackedVector3Array).size() <= 3, "open floor: (nearly) straight after smoothing (got %d nodes)" % (direct.points as PackedVector3Array).size())

	# Block the gap pixel as a model rectangle -> no full path.
	b.set_unwalkable_rect("door", Vector2(81, 41), Vector2(89, 49))
	var blocked := b.find_path(Vector3(15, 0, 15), Vector3(15, 0, 75))
	_check(not blocked.reached and not (blocked.points as PackedVector3Array).is_empty(), "blocked: no full path, walks as close as possible")
	b.clear_unwalkable_rect("DOOR")
	_check(b.find_path(Vector3(15, 0, 15), Vector3(15, 0, 75)).reached, "unblocked again")

	# Other walkers are obstacles: a walker standing in the gap blocks the path.
	var with_walker := b.find_path(Vector3(15, 0, 15), Vector3(15, 0, 75), PackedVector3Array([Vector3(85, 0, 45)]))
	_check(not with_walker.reached, "a walker in the only gap blocks the path (gengine avoids walkers)")
	_check(b.find_path(Vector3(15, 0, 15), Vector3(15, 0, 75)).reached, "obstacles only apply to that search")

	# Region blocking.
	b.set_region_blocked(3, 9, true)
	_check(not b.is_world_pos_walkable(Vector3(15, 0, 15)), "WalkerBoundaryBlockRegion blocks the region")
	b.set_region_blocked(3, 9, false)
	_check(b.is_world_pos_walkable(Vector3(15, 0, 15)) and not b.is_world_pos_walkable(Vector3(5, 0, 5)), "unblock leaves the default 255 blocked")
