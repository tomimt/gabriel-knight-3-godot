extends RefCounted
class_name GK3VertexAnimation

# GK3VertexAnimation — a .ACT vertex animation for one .MOD model (gengine
# VertexAnimation::ParseFromData). Per keyframe and mesh it may carry:
#   - vertex positions per submesh (mesh space; raw floats or deltas against the
#     previous pose, compressed to 1/2/4 bytes per axis),
#   - the mesh-to-local transform (i/j/k basis + position),
#   - the mesh's bounds.
# Frames without data keep the previous pose ("closest previous pose" rule).

var model_name := ""
var frame_count := 0
var mesh_count := 0
# mesh index -> submesh index -> Array of { frame, positions } (ascending frames)
var vertex_poses := {}
# mesh index -> Array of { frame, transform }
var transform_poses := {}
# mesh index -> Array of { frame, aabb }
var aabb_poses := {}
var name := ""


static func parse(data: PackedByteArray, asset_name := "") -> GK3VertexAnimation:
	if data.size() < 52 or data.slice(0, 4).get_string_from_ascii() != "HTCA":
		push_warning("GK3VertexAnimation: %s is not an ACT file" % asset_name)
		return null
	var anim := GK3VertexAnimation.new()
	anim.name = asset_name
	var cursor := 8  # identifier + version (258)
	anim.frame_count = data.decode_u32(cursor)
	anim.mesh_count = data.decode_u32(cursor + 4)
	cursor += 12     # + content size
	var raw_name := data.slice(cursor, cursor + 32)
	var nul := raw_name.find(0)
	anim.model_name = (raw_name.slice(0, nul) if nul >= 0 else raw_name).get_string_from_ascii().strip_edges()
	cursor += 32
	var offsets := PackedInt64Array()
	for i in anim.frame_count:
		offsets.append(data.decode_u32(cursor))
		cursor += 4
	var last_positions := {}   # mesh * 1000 + submesh -> PackedVector3Array
	for frame in anim.frame_count:
		if frame < offsets.size() and offsets[frame] > 0:
			cursor = int(offsets[frame])
		for _m in anim.mesh_count:
			if cursor + 6 > data.size():
				return anim
			var mesh_index := data.decode_u16(cursor)
			var byte_count := int(data.decode_u32(cursor + 2))
			cursor += 6
			var block_end := cursor + byte_count
			while cursor < block_end:
				var data_id := data[cursor]
				var block_bytes := int(data.decode_u32(cursor + 1))
				cursor += 5
				var next := cursor + block_bytes
				match data_id:
					0, 1:
						var submesh := data.decode_u16(cursor)
						var vertex_count := data.decode_u16(cursor + 2)
						var p := cursor + 4
						var key := mesh_index * 1000 + submesh
						var positions := PackedVector3Array()
						positions.resize(vertex_count)
						if data_id == 0:
							for k in vertex_count:
								positions[k] = Vector3(data.decode_float(p), data.decode_float(p + 4), data.decode_float(p + 8))
								p += 12
						else:
							var prev: PackedVector3Array = last_positions.get(key, PackedVector3Array())
							if prev.size() < vertex_count:
								prev.resize(vertex_count)
							var info_size := vertex_count / 4 + 1
							var info := data.slice(p, p + info_size)
							p += info_size
							for k in vertex_count:
								var format := (info[k / 4] >> ((k % 4) * 2)) & 3
								match format:
									0:
										positions[k] = prev[k]
									1:
										positions[k] = prev[k] + Vector3(_unpack_byte(data[p]), _unpack_byte(data[p + 1]), _unpack_byte(data[p + 2]))
										p += 3
									2:
										positions[k] = prev[k] + Vector3(_unpack_ushort(data.decode_u16(p)), _unpack_ushort(data.decode_u16(p + 2)), _unpack_ushort(data.decode_u16(p + 4)))
										p += 6
									3:
										positions[k] = prev[k] + Vector3(data.decode_float(p), data.decode_float(p + 4), data.decode_float(p + 8))
										p += 12
						last_positions[key] = positions
						if not anim.vertex_poses.has(mesh_index):
							anim.vertex_poses[mesh_index] = {}
						if not anim.vertex_poses[mesh_index].has(submesh):
							anim.vertex_poses[mesh_index][submesh] = []
						anim.vertex_poses[mesh_index][submesh].append({ "frame": frame, "positions": positions })
					2:
						var i_axis := Vector3(data.decode_float(cursor), data.decode_float(cursor + 4), data.decode_float(cursor + 8))
						var j_axis := Vector3(data.decode_float(cursor + 12), data.decode_float(cursor + 16), data.decode_float(cursor + 20))
						var k_axis := Vector3(data.decode_float(cursor + 24), data.decode_float(cursor + 28), data.decode_float(cursor + 32))
						var origin := Vector3(data.decode_float(cursor + 36), data.decode_float(cursor + 40), data.decode_float(cursor + 44))
						if not anim.transform_poses.has(mesh_index):
							anim.transform_poses[mesh_index] = []
						anim.transform_poses[mesh_index].append({ "frame": frame, "transform": Transform3D(Basis(i_axis, j_axis, k_axis), origin) })
					3:
						var mn := Vector3(data.decode_float(cursor), data.decode_float(cursor + 4), data.decode_float(cursor + 8))
						var mx := Vector3(data.decode_float(cursor + 12), data.decode_float(cursor + 16), data.decode_float(cursor + 20))
						if not anim.aabb_poses.has(mesh_index):
							anim.aabb_poses[mesh_index] = []
						anim.aabb_poses[mesh_index].append({ "frame": frame, "aabb": AABB(mn, mx - mn) })
					_:
						push_warning("GK3VertexAnimation: %s unexpected block %d" % [asset_name, data_id])
				cursor = next
			cursor = block_end
	return anim

# Sign bit, 2 whole bits, 5 fraction bits (gengine DecompressFloatFromByte).
static func _unpack_byte(value: int) -> float:
	var magnitude := float((value & 0x7F) >> 5) + float(value & 0x1F) / 32.0
	return -magnitude if (value & 0x80) != 0 else magnitude

# Sign bit, 7 whole bits, 8 fraction bits (gengine DecompressFloatFromUShort).
static func _unpack_ushort(value: int) -> float:
	var magnitude := float((value & 0x7FFF) >> 8) + float(value & 0xFF) / 256.0
	return -magnitude if (value & 0x8000) != 0 else magnitude

# gengine VertexAnimationPose::GetForFrame: exact frame, else the closest
# previous pose; before the first pose, the first pose.
static func _pose_for_frame(poses: Array, frame: int) -> Dictionary:
	if poses.is_empty():
		return {}
	var chosen: Dictionary = poses[0]
	for pose: Dictionary in poses:
		if int(pose.frame) > frame:
			break
		chosen = pose
	return chosen

func sample_positions(frame: int, mesh_index: int, submesh_index: int) -> PackedVector3Array:
	var pose := _pose_for_frame(vertex_poses.get(mesh_index, {}).get(submesh_index, []), frame)
	return pose.get("positions", PackedVector3Array())

# The mesh's transform at `frame`, or null if this animation doesn't set it.
func sample_transform(frame: int, mesh_index: int) -> Variant:
	var pose := _pose_for_frame(transform_poses.get(mesh_index, []), frame)
	return pose.get("transform", null)

func sample_position(frame: int, mesh_index: int, submesh_index: int, vertex_index: int) -> Variant:
	var positions := sample_positions(frame, mesh_index, submesh_index)
	return positions[vertex_index] if vertex_index >= 0 and vertex_index < positions.size() else null

# gengine VertexAnimationPose::GetForTime: the pose at `time` and the next one
# with the blend factor, only when the next pose is for the very next frame
# (otherwise the current pose holds). Returns [current, next_or_empty, t].
static func _poses_for_time(poses: Array, time: float, fps: int) -> Array:
	if poses.is_empty():
		return [{}, {}, 0.0]
	var spf := 1.0 / float(maxi(fps, 1))
	var i := 0
	while i + 1 < poses.size() and spf * int(poses[i + 1].frame) <= time:
		i += 1
	var current: Dictionary = poses[i]
	if i + 1 >= poses.size() or int(poses[i + 1].frame) != int(current.frame) + 1:
		return [current, {}, 0.0]
	var t0 := spf * int(current.frame)
	return [current, poses[i + 1], clampf((time - t0) / spf, 0.0, 1.0)]

# Vertex positions at `time` (interpolated), or empty if none are defined.
func sample_positions_at(time: float, fps: int, mesh_index: int, submesh_index: int) -> PackedVector3Array:
	var r := _poses_for_time(vertex_poses.get(mesh_index, {}).get(submesh_index, []), time, fps)
	var a: PackedVector3Array = (r[0] as Dictionary).get("positions", PackedVector3Array())
	var next: Dictionary = r[1]
	if next.is_empty() or a.is_empty():
		return a
	var b: PackedVector3Array = next.positions
	if b.size() != a.size():
		return a
	var t: float = r[2]
	var out := PackedVector3Array()
	out.resize(a.size())
	for k in a.size():
		out[k] = a[k].lerp(b[k], t)
	return out

# Mesh transform at `time` (interpolated), or null.
func sample_transform_at(time: float, fps: int, mesh_index: int) -> Variant:
	var r := _poses_for_time(transform_poses.get(mesh_index, []), time, fps)
	var current: Dictionary = r[0]
	if current.is_empty():
		return null
	var next: Dictionary = r[1]
	if next.is_empty():
		return current.transform
	return (current.transform as Transform3D).interpolate_with(next.transform, r[2])

func get_duration(frames_per_second: int) -> float:
	return float(frame_count) / float(maxi(frames_per_second, 1))
