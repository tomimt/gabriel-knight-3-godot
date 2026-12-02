extends RefCounted
class_name GK3WalkerBoundary

# GK3WalkerBoundary — where walkers may walk (gengine WalkerBoundary). A small
# 8-bit palettized BMP (SIF [GENERAL] boundary=<tex>, size={w,h}, offset={x,z})
# is laid over the X/Z plane. Each pixel's palette index is a "region": 0..7 are
# walkable (the index grows toward the walls), 255 is outside; 8/9 hug the edges
# and are treated as blocked too. Sheep can block more regions or model
# rectangles (WalkerBoundaryBlockRegion/BlockModel).
#
# Paths: breadth-first search over the pixel grid (8-neighbour, every Nth pixel,
# N = 4 halving down to 1 when no path is found), then nodes are pushed away from
# walls (toward lower indices) and straight-line-walkable nodes are removed.

const DEFAULT_UNWALKABLE := [255, 9, 8]

var width := 0
var height := 0
var indices := PackedByteArray()     # y = 0 is the top row (gengine palette index layout)
var size := Vector2.ONE              # world X/Z extent covered by the texture
var offset := Vector2.ZERO           # added to world X/Z before scaling
var unwalkable_regions := {}         # region -> true
var unwalkable_rects := {}           # lower name -> Rect2 (texture space, inclusive)
var _node_skip := 4
# Other walkers during a path search (gengine WalkerBoundary::mWalkers): pixels
# within WALKER_RADIUS of them are not walkable.
const WALKER_RADIUS := 20.0
var _obstacles := PackedVector3Array()


# 8-bit BMP -> { width, height, indices } (rows top-down), or {} if unsupported.
static func parse_bmp_indices(data: PackedByteArray) -> Dictionary:
	if data.size() < 54 or data[0] != 0x42 or data[1] != 0x4D:
		return {}
	var pixel_offset := data.decode_u32(10)
	var w := data.decode_s32(18)
	var h := data.decode_s32(22)
	var bpp := data.decode_u16(28)
	var compression := data.decode_u32(30)
	if bpp != 8 or compression != 0 or w <= 0 or h == 0:
		return {}
	var rows := absi(h)
	var row_size := (w + 3) / 4 * 4
	if pixel_offset + row_size * rows > data.size():
		return {}
	var out := PackedByteArray()
	out.resize(w * rows)
	for file_row in rows:
		# Bottom-up unless the height is negative.
		var y := rows - 1 - file_row if h > 0 else file_row
		var src := pixel_offset + file_row * row_size
		for x in w:
			out[y * w + x] = data[src + x]
	return { "width": w, "height": rows, "indices": out }

static func from_bmp(data: PackedByteArray, world_size: Vector2, world_offset: Vector2) -> GK3WalkerBoundary:
	var parsed := parse_bmp_indices(data)
	if parsed.is_empty() or world_size.x <= 0.0 or world_size.y <= 0.0:
		return null
	var boundary := GK3WalkerBoundary.new()
	boundary.width = parsed.width
	boundary.height = parsed.height
	boundary.indices = parsed.indices
	boundary.size = world_size
	boundary.offset = world_offset
	return boundary

func _init() -> void:
	for region in DEFAULT_UNWALKABLE:
		unwalkable_regions[region] = true


# ---- Coordinates (gengine WorldPosToTexturePos / TexturePosToWorldPos) ----

func world_to_texture(world: Vector3) -> Vector2i:
	var tx := (world.x + offset.x) / size.x * width
	var ty := height - (world.z + offset.y) / size.y * height
	return Vector2i(int(tx), int(ty))

# Pixel centre in world space (y = 0; callers keep their own height).
func texture_to_world(p: Vector2i) -> Vector3:
	var tx := (p.x + 0.5) / width * size.x - offset.x
	var tz := (height - (p.y + 0.5)) / height * size.y - offset.y
	return Vector3(tx, 0.0, tz)

func region_at(p: Vector2i) -> int:
	if p.x < 0 or p.x >= width or p.y < 0 or p.y >= height:
		return 255
	return indices[p.y * width + p.x]

func get_region_index(world: Vector3) -> int:
	return region_at(world_to_texture(world))

func is_texture_pos_walkable(p: Vector2i) -> bool:
	if unwalkable_regions.has(region_at(p)):
		return false
	for rect: Rect2 in unwalkable_rects.values():
		if p.x >= rect.position.x and p.x <= rect.end.x and p.y >= rect.position.y and p.y <= rect.end.y:
			return false
	if not _obstacles.is_empty():
		var w := texture_to_world(p)
		for o in _obstacles:
			if Vector2(w.x - o.x, w.z - o.z).length_squared() <= WALKER_RADIUS * WALKER_RADIUS:
				return false
	return true

func is_world_pos_walkable(world: Vector3) -> bool:
	return is_texture_pos_walkable(world_to_texture(world))


# ---- Blocking (Sheep WalkerBoundaryBlockRegion / BlockModel) ----

func set_region_blocked(region: int, boundary_region: int, blocked: bool) -> void:
	for r in [region, boundary_region]:
		if blocked:
			unwalkable_regions[r] = true
		else:
			unwalkable_regions.erase(r)

# World X/Z rectangle (min/max corners) made unwalkable under `name`.
func set_unwalkable_rect(name: String, world_min: Vector2, world_max: Vector2) -> void:
	var a := world_to_texture(Vector3(world_min.x, 0.0, world_min.y))
	var b := world_to_texture(Vector3(world_max.x, 0.0, world_max.y))
	var lo := Vector2(mini(a.x, b.x), mini(a.y, b.y))
	var hi := Vector2(maxi(a.x, b.x), maxi(a.y, b.y))
	unwalkable_rects[name.to_lower()] = Rect2(lo, hi - lo)

func clear_unwalkable_rect(name: String) -> void:
	unwalkable_rects.erase(name.to_lower())


# ---- Queries ----

func find_nearest_walkable_texture_pos(world: Vector3) -> Vector2i:
	var target := world_to_texture(world)
	if is_texture_pos_walkable(target):
		return target
	# gengine scans every pixel for the closest walkable one; search square rings
	# outward instead (same answer), clipped to the map, and stop once no closer
	# pixel can exist — outdoor maps are up to ~400x500.
	var best := target
	var best_dist := INF
	var max_ring := maxi(absi(target.x), absi(target.x - width)) + maxi(absi(target.y), absi(target.y - height)) + 1
	for ring in range(1, max_ring + 1):
		if float(ring - 1) * float(ring - 1) > best_dist:
			break
		var x0 := maxi(target.x - ring, 0)
		var x1 := mini(target.x + ring, width - 1)
		var y0 := maxi(target.y - ring + 1, 0)
		var y1 := mini(target.y + ring - 1, height - 1)
		for dy in [-ring, ring]:
			var y: int = target.y + dy
			if y < 0 or y >= height:
				continue
			for x in range(x0, x1 + 1):
				best_dist = _consider(Vector2i(x, y), target, best_dist)
				if _last_considered_better:
					best = _last_considered
		for dx in [-ring, ring]:
			var x: int = target.x + dx
			if x < 0 or x >= width:
				continue
			for y in range(y0, y1 + 1):
				best_dist = _consider(Vector2i(x, y), target, best_dist)
				if _last_considered_better:
					best = _last_considered
	return best

var _last_considered := Vector2i.ZERO
var _last_considered_better := false

func _consider(p: Vector2i, target: Vector2i, best_dist: float) -> float:
	_last_considered_better = false
	if p.x < 0 or p.y < 0 or p.x >= width or p.y >= height or not is_texture_pos_walkable(p):
		return best_dist
	var d := Vector2(p - target).length_squared()
	if d < best_dist:
		_last_considered = p
		_last_considered_better = true
		return d
	return best_dist

# gengine FindNearestWalkablePosition: the point itself if walkable, else the
# nearest walkable pixel centre (height kept from `world`).
func find_nearest_walkable_position(world: Vector3) -> Vector3:
	if is_world_pos_walkable(world):
		return world
	var p := texture_to_world(find_nearest_walkable_texture_pos(world))
	return Vector3(p.x, world.y, p.z)

# World path from `from` to `to` (both snapped onto walkable pixels), start
# first. If no full path exists it ends at the reachable node closest to the
# goal; `reached` in the result says which. Returns { points, reached }.
func find_path(from: Vector3, to: Vector3, obstacles := PackedVector3Array()) -> Dictionary:
	_obstacles = obstacles
	var result := _find_path(from, to)
	_obstacles = PackedVector3Array()
	return result

func _find_path(from: Vector3, to: Vector3) -> Dictionary:
	var goal := world_to_texture(to) if is_world_pos_walkable(to) else find_nearest_walkable_texture_pos(to)
	var start := world_to_texture(from) if is_world_pos_walkable(from) else find_nearest_walkable_texture_pos(from)
	var path := PackedVector2Array()
	var found := false
	# gengine keeps the halved step for later searches; GDScript BFS at step 1 is
	# slow on big outdoor maps, so every search starts coarse again.
	_node_skip = 4
	while true:
		var result := _find_path_bfs(start, goal, _node_skip)
		path = result.path
		found = result.found
		if found or _node_skip <= 1:
			break
		_node_skip /= 2
	var nodes: Array[Vector2i] = []
	for p in path:
		nodes.append(Vector2i(p))
	_push_away_from_walls(nodes)
	_remove_redundant_nodes(nodes)
	var points := PackedVector3Array()
	for p in nodes:
		points.append(texture_to_world(p))
	# Keep exact endpoints where they are walkable (the grid only snaps).
	if found and not points.is_empty() and is_world_pos_walkable(to):
		points[points.size() - 1] = Vector3(to.x, 0.0, to.z)
	return { "points": points, "reached": found }

# gengine FindPathBFS. Returns { path (start -> goal), found }.
func _find_path_bfs(start: Vector2i, goal: Vector2i, skip: int) -> Dictionary:
	var s := Vector2i(start.x / skip * skip, start.y / skip * skip)
	var g := Vector2i(goal.x / skip * skip, goal.y / skip * skip)
	if s == g:
		return { "path": PackedVector2Array([Vector2(start), Vector2(goal)]), "found": true }
	var parents := PackedInt32Array()
	parents.resize(width * height)
	parents.fill(-1)
	var start_index := s.y * width + s.x
	var goal_index := g.y * width + g.x
	parents[start_index] = start_index
	var queue := PackedInt32Array([start_index])
	var head := 0
	var closest := start_index
	var closest_dist := INF
	var found := false
	var dirs := [Vector2i(0, skip), Vector2i(0, -skip), Vector2i(skip, 0), Vector2i(-skip, 0),
		Vector2i(skip, skip), Vector2i(skip, -skip), Vector2i(-skip, skip), Vector2i(-skip, -skip)]
	while head < queue.size():
		var current := queue[head]
		head += 1
		if current == goal_index:
			found = true
			break
		var cp := Vector2i(current % width, current / width)
		var d := Vector2(g - cp).length_squared()
		if d < closest_dist:
			closest_dist = d
			closest = current
		for dir: Vector2i in dirs:
			var n := cp + dir
			if n.x < 0 or n.x >= width or n.y < 0 or n.y >= height:
				continue
			var ni := n.y * width + n.x
			if parents[ni] != -1:
				continue
			if not _line_walkable(cp, n, false):
				continue
			parents[ni] = current
			queue.append(ni)
	var end := goal_index if found else closest
	var reversed := PackedVector2Array()
	if found:
		reversed.append(Vector2(goal))
		end = parents[goal_index]
	var cur := end
	while cur != start_index and cur >= 0:
		reversed.append(Vector2(cur % width, cur / width))
		cur = parents[cur]
	reversed.append(Vector2(start))
	reversed.reverse()
	return { "path": reversed, "found": found }

# Steps from a toward b one pixel at a time (gengine MoveToward); with `strict`
# the near-wall indices 7..127 also count as blocked (path smoothing).
func _line_walkable(a: Vector2i, b: Vector2i, strict: bool) -> bool:
	var c := a
	while c != b:
		c.x += signi(b.x - c.x)
		c.y += signi(b.y - c.y)
		if not is_texture_pos_walkable(c):
			return false
		if strict:
			var region := region_at(c)
			if region > 6 and region < 128:
				return false
	return true

# gengine FindPath: inner nodes slide toward lower region indices (away from
# walls) until index < 4.
func _push_away_from_walls(nodes: Array[Vector2i]) -> void:
	var offsets := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, -1), Vector2i(-1, 1)]
	for i in range(1, nodes.size() - 1):
		var p: Vector2i = nodes[i]
		var index := region_at(p)
		if index >= 128:
			continue
		while true:
			var moved := false
			for o: Vector2i in offsets:
				var q: Vector2i = p + o
				if region_at(q) < index and is_texture_pos_walkable(q):
					p = q
					moved = true
					break
			if not moved:
				break
			index = region_at(p)
			if index < 4:
				break
		nodes[i] = p

# gengine FindPath smoothing: drop a middle node when its neighbours see each
# other in a straight walkable line (at most 4 in a row before moving on).
func _remove_redundant_nodes(nodes: Array[Vector2i]) -> void:
	var start := 0
	var erased := 0
	while start + 2 < nodes.size():
		if _line_walkable(nodes[start], nodes[start + 2], true):
			nodes.remove_at(start + 1)
			erased += 1
			if erased > 3:
				start += 1
				erased = 0
		else:
			start += 1
			erased = 0
