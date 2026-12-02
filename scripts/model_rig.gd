extends RefCounted
class_name GK3ModelRig

# GK3ModelRig — the live pose of a .MOD model: each mesh's mesh-to-local
# transform and each submesh's mesh-space vertex positions (gengine Mesh /
# Submesh state). Vertex animations overwrite them, and the pose persists after
# an animation ends — that is how init anims leave props (R25's chair, the
# dresser doors) in place.
#
# Surfaces are built in the same order as asset_loader.get_or_build_actor_mesh
# (submeshes without vertices/indices are skipped), so materials line up.

var model_name := ""
var is_actor := false       # actors: normals rotate with the mesh (asset_loader rule)
var meshes := []            # [{ transform, submeshes: [{ positions, normals, uvs, indices, surface }] }]
var surface_count := 0
var materials := []         # per surface
var dirty := true


static func from_model(decoded: Dictionary, name: String) -> GK3ModelRig:
	var rig := GK3ModelRig.new()
	rig.model_name = name
	rig.is_actor = name.get_file().get_basename().length() == 3
	var surface := 0
	for mesh_block: Dictionary in decoded.get("meshes", []):
		var subs := []
		for sub: Dictionary in mesh_block.get("submeshes", []):
			var has_geometry: bool = not (sub.vertices as PackedVector3Array).is_empty() and not (sub.indices as PackedInt32Array).is_empty()
			subs.append({
				"positions": (sub.get("local_vertices", PackedVector3Array()) as PackedVector3Array).duplicate(),
				"normals": sub.normals,
				"uvs": sub.uvs,
				"indices": sub.indices,
				"surface": surface if has_geometry else -1,
			})
			if has_geometry:
				surface += 1
		rig.meshes.append({ "transform": mesh_block.get("transform", Transform3D.IDENTITY), "submeshes": subs })
	rig.surface_count = surface
	return rig

# gengine VertexAnimator::TakeSample: vertex poses and mesh transforms the
# animation defines at `frame` replace the current ones; the rest stay.
func apply_frame(anim: GK3VertexAnimation, frame: int) -> void:
	for m in meshes.size():
		var subs: Array = meshes[m].submeshes
		for s in subs.size():
			var positions := anim.sample_positions(frame, m, s)
			if not positions.is_empty() and positions.size() == (subs[s].positions as PackedVector3Array).size():
				subs[s].positions = positions
		var t: Variant = anim.sample_transform(frame, m)
		if t != null:
			meshes[m].transform = t
	dirty = true

# Like apply_frame, at a time between frames (gengine VertexAnimator::TakeSample(time)).
func apply_time(anim: GK3VertexAnimation, time: float, fps: int) -> void:
	for m in meshes.size():
		var subs: Array = meshes[m].submeshes
		for s in subs.size():
			var positions := anim.sample_positions_at(time, fps, m, s)
			if not positions.is_empty() and positions.size() == (subs[s].positions as PackedVector3Array).size():
				subs[s].positions = positions
		var t: Variant = anim.sample_transform_at(time, fps, m)
		if t != null:
			meshes[m].transform = t
	dirty = true

# Model-local position of a submesh vertex (mesh transform applied).
func get_local_point(mesh_index: int, submesh_index: int, vertex_index: int) -> Variant:
	if mesh_index < 0 or mesh_index >= meshes.size():
		return null
	var subs: Array = meshes[mesh_index].submeshes
	if submesh_index < 0 or submesh_index >= subs.size():
		return null
	var positions: PackedVector3Array = subs[submesh_index].positions
	if vertex_index < 0 or vertex_index >= positions.size():
		return null
	return (meshes[mesh_index].transform as Transform3D) * positions[vertex_index]

func get_mesh_transform(mesh_index: int) -> Transform3D:
	return meshes[mesh_index].transform if mesh_index >= 0 and mesh_index < meshes.size() else Transform3D.IDENTITY

# A fresh ArrayMesh for the current pose (materials set on the surfaces).
func build_mesh() -> ArrayMesh:
	var mesh := ArrayMesh.new()
	for mesh_block: Dictionary in meshes:
		var xform: Transform3D = mesh_block.transform
		for sub: Dictionary in mesh_block.submeshes:
			if int(sub.surface) < 0:
				continue
			var local: PackedVector3Array = sub.positions
			var verts := PackedVector3Array()
			verts.resize(local.size())
			for i in local.size():
				verts[i] = xform * local[i]
			var normals: PackedVector3Array = sub.normals
			if is_actor:
				var rotated := PackedVector3Array()
				rotated.resize(normals.size())
				for i in normals.size():
					rotated[i] = (xform.basis * normals[i]).normalized()
				normals = rotated
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = verts
			arrays[Mesh.ARRAY_NORMAL] = normals
			arrays[Mesh.ARRAY_TEX_UV] = sub.uvs
			arrays[Mesh.ARRAY_INDEX] = sub.indices
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			var surface := mesh.get_surface_count() - 1
			if surface < materials.size() and materials[surface] != null:
				mesh.surface_set_material(surface, materials[surface])
	dirty = false
	return mesh

# Bounds of the drawn triangles in model-local space.
func drawn_aabb() -> AABB:
	var box := AABB()
	var first := true
	for mesh_block: Dictionary in meshes:
		var xform: Transform3D = mesh_block.transform
		for sub: Dictionary in mesh_block.submeshes:
			if int(sub.surface) < 0:
				continue
			var local: PackedVector3Array = sub.positions
			for i in (sub.indices as PackedInt32Array):
				var p := xform * local[i]
				if first:
					box = AABB(p, Vector3.ZERO)
					first = false
				else:
					box = box.expand(p)
	return box


# ---- Character config (CHARACTERS.TXT hip/shoe axes) ----

# Floor position under the model, model-local (gengine
# GKActor::GetModelFloorAndShoePositions): hip x/z, lowest shoe minus shoe
# thickness. Returns null without a usable config.
func floor_point(config: Dictionary) -> Variant:
	var hip: Variant = get_local_point(config.get("hip_mesh", -1), config.get("hip_group", -1), config.get("hip_point", -1))
	var left: Variant = get_local_point(config.get("lshoe_mesh", -1), config.get("lshoe_group", -1), config.get("lshoe_point", -1))
	var right: Variant = get_local_point(config.get("rshoe_mesh", -1), config.get("rshoe_group", -1), config.get("rshoe_point", -1))
	if hip == null or left == null or right == null:
		return null
	return Vector3(hip.x, minf(left.y, right.y) - float(config.get("shoe_thickness", 0.0)), hip.z)

# Model-local facing (gengine GetModelFacingDirection, scenario B: normal of the
# hip/left shoe/right shoe mesh-origin triangle, flattened).
func facing_direction(config: Dictionary) -> Vector3:
	var hip := get_mesh_transform(config.get("hip_mesh", -1)).origin
	var left := get_mesh_transform(config.get("lshoe_mesh", -1)).origin
	var right := get_mesh_transform(config.get("rshoe_mesh", -1)).origin
	var perp := (right - left).cross(hip - left)
	perp.y = 0.0
	return perp.normalized() if perp.length_squared() > 0.000001 else Vector3(0, 0, 1)
