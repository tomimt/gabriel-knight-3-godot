extends RefCounted
class_name GK3SceneObjects

# GK3SceneObjects — the named objects inside a scene's BSP (beds, doors, paintings,
# hit-test boxes) and the props/actors placed in it, with the state that SIF
# models and Sheep give them (gengine Scene::CreateSceneModel, BSPActor):
#   type=scene    visible + clickable BSP object (noun/verb), "hidden" = neither
#   type=HitTest  never drawn; clickable unless "hidden"
#   skybox_<n>    a HitTest on the skybox: palette index n of the face masks
#                 (gengine Scene::CreateSceneModel mSkyboxHitTests; GK3SkyboxMask)
#   props/actors  their own meshes (registered by the interpreter as boxes for picking)
# All positions here are GK3 world space (the BSP's own coordinates).

signal visibility_changed

const TYPE_SCENE := "scene"
const TYPE_HITTEST := "hittest"

var object_names := PackedStringArray()
var _index_by_name := {}        # lower name -> object id
var _states := {}               # object id -> { name, noun, verb, type, visible, interactive }
var _triangles := {}            # object id -> PackedVector3Array (world space, 3 per tri)
var _uvs := {}                  # object id -> PackedVector2Array (parallel to _triangles)
var _tri_surfaces := {}         # object id -> PackedInt32Array (mesh surface per triangle)
# (mesh surface index) -> Image or null: the surface's texture, magenta keyed to
# alpha 0. Hit tests are transparent where it is (see _hit_test_passes).
var surface_image := Callable()
var _surface_images := {}
var _boxes := {}                # lower name -> { node, aabb (world), noun, verb, visible }
var _sky := {}                  # palette index -> { name, noun, verb, interactive }
var _mask_image: Image
var _undrawn := {}              # object id -> true (drawn by an overlay instead)
var mask_texture: ImageTexture


# Builds per-object triangle lists from a BSP mesh whose vertex COLOR holds the
# object id (asset_loader._build_mesh_from_geometry).
func setup(mesh: ArrayMesh, names: PackedStringArray) -> void:
	object_names = names
	_index_by_name.clear()
	for i in names.size():
		_index_by_name[names[i].to_lower()] = i
	_states.clear()
	_triangles.clear()
	_uvs.clear()
	_tri_surfaces.clear()
	_surface_images.clear()
	_boxes.clear()
	_sky.clear()
	_undrawn.clear()
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray()
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV] if arrays[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
		if colors.size() != verts.size():
			continue
		for t in range(0, indices.size() - 2, 3):
			var id := object_id_from_color(colors[indices[t]])
			if not _triangles.has(id):
				_triangles[id] = PackedVector3Array()
				_uvs[id] = PackedVector2Array()
				_tri_surfaces[id] = PackedInt32Array()
			var tris: PackedVector3Array = _triangles[id]
			var tri_uvs: PackedVector2Array = _uvs[id]
			var surfs: PackedInt32Array = _tri_surfaces[id]
			for k in 3:
				tris.append(verts[indices[t + k]])
				tri_uvs.append(uv[indices[t + k]] if uv.size() == verts.size() else Vector2.ZERO)
			surfs.append(s)
			_triangles[id] = tris
			_uvs[id] = tri_uvs
			_tri_surfaces[id] = surfs
	var width := 256
	var height := maxi(1, ceili(float(maxi(names.size(), 1)) / width))
	_mask_image = Image.create(width, height, false, Image.FORMAT_R8)
	mask_texture = ImageTexture.create_from_image(_mask_image)

static func object_id_from_color(c: Color) -> int:
	return int(round(c.r * 255.0)) + int(round(c.g * 255.0)) * 256

func has_object(name: String) -> bool:
	return _index_by_name.has(name.to_lower())

# Model names (BSP objects, then props/actors) whose noun is `noun`, for inspect
# cameras labelled by model (gengine Scene::GetSceneObjectByNoun).
func names_for_noun(noun: String) -> PackedStringArray:
	var out := PackedStringArray()
	for id: int in _states:
		if str(_states[id].noun).nocasecmp_to(noun) == 0:
			out.append(str(_states[id].name))
	for key: String in _boxes:
		if str(_boxes[key].noun).nocasecmp_to(noun) == 0:
			out.append(key)
	return out

# World-space bounds of a prop/actor or BSP object by model name (approach
# targets); an empty AABB if the name is unknown.
func get_world_aabb(name: String) -> AABB:
	var key := name.to_lower()
	if _boxes.has(key):
		return _boxes[key].aabb
	var id: int = _index_by_name.get(key, -1)
	if id < 0 or not _triangles.has(id):
		return AABB()
	var tris: PackedVector3Array = _triangles[id]
	var box := AABB(tris[0], Vector3.ZERO)
	for p in tris:
		box = box.expand(p)
	return box


# ---- SIF models ----

# Applies SIF [MODELS] records (already filtered by condition). Later records
# for the same model override earlier ones, like gengine's resolved SceneData.
func apply_sif_models(models: Array) -> void:
	for model: Dictionary in models:
		var type := str(model.get("type", TYPE_SCENE)).to_lower()
		if type != TYPE_SCENE and type != TYPE_HITTEST:
			continue
		var name := str(model.get("model", "")).to_lower()
		var hidden: bool = model.get("hidden", false)
		if type == TYPE_HITTEST and name.begins_with("skybox_"):
			# gengine: the palette index is the name after "skybox_" (StringUtil::ToInt).
			_sky[name.substr(7).to_int() & 0xff] = { "name": name, "noun": str(model.get("noun", "")),
				"verb": str(model.get("verb", "")), "interactive": not hidden }
			continue
		if not _index_by_name.has(name):
			continue
		_states[_index_by_name[name]] = {
			"name": object_names[_index_by_name[name]],
			"noun": str(model.get("noun", "")),
			"verb": str(model.get("verb", "")),
			"type": type,
			# Hit tests are never drawn; hidden scene models are neither drawn nor clickable.
			"visible": type == TYPE_SCENE and not hidden,
			"interactive": not hidden,
		}
	_update_mask()

# The skybox hit test for a mask palette index, as a pick result
# ({ name, noun, verb, t = INF }), or {} (index 0, unknown or hidden).
func pick_sky(palette_index: int) -> Dictionary:
	var sky: Dictionary = _sky.get(palette_index, {})
	if palette_index <= 0 or sky.is_empty() or not sky.interactive or str(sky.noun).is_empty():
		return {}
	return { "name": sky.name, "noun": sky.noun, "verb": sky.verb, "t": INF }

func has_sky_hit_tests() -> bool:
	return not _sky.is_empty()

func get_state(name: String) -> Dictionary:
	var id: int = _index_by_name.get(name.to_lower(), -1)
	return _states.get(id, {})

func is_visible(name: String) -> bool:
	var id: int = _index_by_name.get(name.to_lower(), -1)
	if id < 0:
		return _boxes.has(name.to_lower()) and _boxes[name.to_lower()].visible
	return _states.get(id, {}).get("visible", true)

# ShowModel/HideModel and ShowSceneModel/HideSceneModel. BSP objects toggle their
# mask bit (and clickability, except hit tests); props/actors toggle their node.
func set_model_visible(name: String, visible: bool) -> bool:
	var key := name.to_lower()
	if key.begins_with("skybox_") and _sky.has(key.substr(7).to_int() & 0xff):
		_sky[key.substr(7).to_int() & 0xff].interactive = visible   # never drawn, like other hit tests
		return true
	if _boxes.has(key):
		_boxes[key].visible = visible
		var node: Node3D = _boxes[key].node
		if is_instance_valid(node):
			node.visible = visible
		return true
	var id: int = _index_by_name.get(key, -1)
	if id < 0:
		return false
	var state: Dictionary = _states.get(id, { "name": object_names[id], "noun": "", "verb": "", "type": TYPE_SCENE, "visible": true, "interactive": true })
	if state.type == TYPE_HITTEST:
		state.interactive = visible  # hit tests stay invisible either way
	else:
		state.visible = visible
		state.interactive = visible
	_states[id] = state
	_update_mask()
	return true

# Takes over the scene's object states for an override BSP (Sheep SetScene,
# binoculars; gengine Scene::OverrideSceneAsset). Props/actors and skybox hit
# tests stay as they are. BSP objects match by name: gengine Scene::Raycast hits
# the override BSP and maps the hit name to the scene's BSPActors, so a SIF
# scene model keeps its noun, verb and interactivity (GRI303P: the light switch
# swaps in gri_b, and the car, doors and crates stay clickable). Hit tests stay
# hit tests (OverrideSceneAsset re-enables them, undrawn). Hidden scene models
# stay hidden. gengine draws every surface of the fresh BSP, but TE4 shows that
# is wrong: DemonStone$ swaps in te4b (the same room, lit), whose
# te4lmirror_scene / te4rrmirror_scene / te4pointer_scene (static copies that
# TE4.SIF hides: the mirrorl/mirrorr/te4pointer props animate instead) would
# then be drawn over the props. Objects the scene has no state for are drawn.
func adopt_states(original: GK3SceneObjects) -> void:
	_boxes = original._boxes
	_sky = original._sky
	for id: int in original._states:
		var state: Dictionary = original._states[id]
		var key := str(state.get("name", "")).to_lower()
		if not _index_by_name.has(key):
			continue
		var copy := state.duplicate()
		copy.name = object_names[_index_by_name[key]]
		_states[_index_by_name[key]] = copy
	_update_mask()

func set_hit_test_enabled(name: String, enabled: bool) -> void:
	var id: int = _index_by_name.get(name.to_lower(), -1)
	if id >= 0 and _states.has(id):
		_states[id].interactive = enabled

# Hide/show an object's drawing only (picking and collision unchanged), e.g.
# while an STEXTURES overlay redraws it with another texture.
func set_object_drawn(name: String, drawn: bool) -> void:
	var id: int = _index_by_name.get(name.to_lower(), -1)
	if id < 0:
		return
	if drawn:
		_undrawn.erase(id)
	else:
		_undrawn[id] = true
	_update_mask()

func _update_mask() -> void:
	if _mask_image == null:
		return
	_mask_image.fill(Color(0, 0, 0))
	for id: int in _states:
		if not _states[id].visible:
			_mask_image.set_pixel(id % _mask_image.get_width(), id / _mask_image.get_width(), Color(1, 0, 0))
	for id: int in _undrawn:
		_mask_image.set_pixel(id % _mask_image.get_width(), id / _mask_image.get_width(), Color(1, 0, 0))
	mask_texture.update(_mask_image)
	visibility_changed.emit()


# ---- Props / actors ----

# Props/actors: `faces` are the model's triangles in world space (3 per tri),
# `world_aabb` their bounds (used as a quick ray pre-filter).
func register_box(name: String, node: Node3D, world_aabb: AABB, noun: String, verb := "", visible := true, faces := PackedVector3Array()) -> void:
	_boxes[name.to_lower()] = { "node": node, "aabb": world_aabb, "noun": noun, "verb": verb, "visible": visible, "faces": faces }

func unregister_box(name: String) -> void:
	_boxes.erase(name.to_lower())

func set_box_geometry(name: String, world_aabb: AABB, faces: PackedVector3Array) -> void:
	if _boxes.has(name.to_lower()):
		_boxes[name.to_lower()].aabb = world_aabb
		_boxes[name.to_lower()].faces = faces


# ---- Collision and picking ----

# Triangles that should block walking: visible geometry, not hit tests.
func solid_faces() -> PackedVector3Array:
	var faces := PackedVector3Array()
	for id: int in _triangles:
		var state: Dictionary = _states.get(id, {})
		if not state.is_empty() and (state.type == TYPE_HITTEST or not state.visible):
			continue
		faces.append_array(_triangles[id])
	return faces

# True when a world-space ray meets the triangle's front side. gengine
# BSP::RaycastPolygon only counts front-side hits (a click from a camera behind a
# wall goes through the wall's unrendered back). The BSP triangles here wind the
# other way from gengine's (a floor seen from above has (b - a) x (c - a)
# pointing down), so front-facing means a positive dot with the ray.
static func faces_ray(a: Vector3, b: Vector3, c: Vector3, direction: Vector3) -> bool:
	return (b - a).cross(c - a).dot(direction) > 0.0

# Nearest front-facing hit on solid BSP geometry (what solid_faces() returns)
# along a world-space ray, as the ray parameter t; INF if none nearer than
# max_t. This is the click occluder: the physics collision shape is
# double-sided for walking.
func solid_hit_t(origin: Vector3, direction: Vector3, max_t := INF) -> float:
	var best_t := max_t
	for id: int in _triangles:
		var state: Dictionary = _states.get(id, {})
		if not state.is_empty() and (state.type == TYPE_HITTEST or not state.visible):
			continue
		var tris: PackedVector3Array = _triangles[id]
		for i in range(0, tris.size() - 2, 3):
			if not faces_ray(tris[i], tris[i + 1], tris[i + 2], direction):
				continue
			var hit: Variant = Geometry3D.ray_intersects_triangle(origin, direction, tris[i], tris[i + 1], tris[i + 2])
			if hit != null:
				var t: float = ((hit as Vector3) - origin).dot(direction) / direction.length_squared()
				if t > 0.0 and t < best_t:
					best_t = t
	return best_t if best_t < max_t else INF

# Name of the nearest hit-testable BSP object along a world-space ray, noun or
# not (GK3.exe click hooks see the hit object's name, e.g. TE1's "te1tilefloor").
# With include_boxes, visible props/actors count too (TE5's te5sq squares are
# noun-less props).
func pick_any(origin: Vector3, direction: Vector3, max_t := INF, include_boxes := false) -> String:
	var best := ""
	var best_t := max_t
	if include_boxes:
		for key: String in _boxes:
			var box: Dictionary = _boxes[key]
			if not box.visible or (box.aabb as AABB).intersects_ray(origin, direction) == null:
				continue
			var box_tris: PackedVector3Array = box.get("faces", PackedVector3Array())
			for i in range(0, box_tris.size() - 2, 3):
				var box_hit: Variant = Geometry3D.ray_intersects_triangle(origin, direction, box_tris[i], box_tris[i + 1], box_tris[i + 2])
				if box_hit != null:
					var bt: float = (box_hit - origin).dot(direction) / direction.length_squared()
					if bt > 0.0 and bt < best_t:
						best_t = bt
						best = key
	# Every BSP object counts, SIF entry or not; hit tests too (they are drawn
	# never but hit-tested unless hidden, e.g. TE5's te5_hittest_floor).
	for id: int in _triangles:
		var state: Dictionary = _states.get(id, {})
		if not bool(state.get("interactive", true)) or id >= object_names.size():
			continue
		var tris: PackedVector3Array = _triangles[id]
		var hit_test := str(state.get("type", "")) == TYPE_HITTEST
		for i in range(0, tris.size() - 2, 3):
			if not faces_ray(tris[i], tris[i + 1], tris[i + 2], direction):
				continue
			var hit: Variant = Geometry3D.ray_intersects_triangle(origin, direction, tris[i], tris[i + 1], tris[i + 2])
			if hit != null:
				var t: float = (hit - origin).dot(direction) / direction.length_squared()
				if t > 0.0 and t < best_t and (not hit_test or _hit_test_passes(id, i, hit)):
					best_t = t
					best = object_names[id]
	return best

# Nearest clickable thing along a world-space ray (t is parametric: origin +
# t * direction, so it survives the preview<->world affine map): BSP objects with a noun
# (including hit tests) and registered prop/actor boxes. Returns
# { name, noun, verb, t } or {}; `max_t` stops at an occluding wall/floor hit.
func pick(origin: Vector3, direction: Vector3, max_t := INF) -> Dictionary:
	var best := {}
	var best_t := max_t
	for id: int in _states:
		var state: Dictionary = _states[id]
		if not state.interactive or str(state.noun).is_empty() or not _triangles.has(id):
			continue
		var tris: PackedVector3Array = _triangles[id]
		var hit_test := str(state.type) == TYPE_HITTEST
		for i in range(0, tris.size() - 2, 3):
			if not faces_ray(tris[i], tris[i + 1], tris[i + 2], direction):
				continue
			var hit: Variant = Geometry3D.ray_intersects_triangle(origin, direction, tris[i], tris[i + 1], tris[i + 2])
			if hit != null:
				var t: float = (hit - origin).dot(direction) / direction.length_squared()
				if t > 0.0 and t < best_t and (not hit_test or _hit_test_passes(id, i, hit)):
					best_t = t
					best = { "name": state.name, "noun": state.noun, "verb": state.verb, "t": t }
	for key: String in _boxes:
		var box: Dictionary = _boxes[key]
		if not box.visible or str(box.noun).is_empty():
			continue
		# The AABB is only a pre-filter (it can be much larger than the model);
		# the model's own triangles decide.
		if (box.aabb as AABB).intersects_ray(origin, direction) == null:
			continue
		var box_tris: PackedVector3Array = box.get("faces", PackedVector3Array())
		for i in range(0, box_tris.size(), 3):
			var hit: Variant = Geometry3D.ray_intersects_triangle(origin, direction, box_tris[i], box_tris[i + 1], box_tris[i + 2])
			if hit != null:
				var t: float = (hit - origin).dot(direction) / direction.length_squared()
				if t > 0.0 and t < best_t:
					best_t = t
					best = { "name": key, "noun": box.noun, "verb": box.verb, "t": t }
	return best

# A hit-test polygon only counts where its texture is opaque: a ray through a
# magenta (color-key) pixel goes on to what's behind (gengine BSP::RaycastPolygon).
# CHU's four angel hit tests are the same quad stacked four times; each texture is
# opaque over one angel only. `vert` is the triangle's first vertex index.
func _hit_test_passes(id: int, vert: int, hit: Vector3) -> bool:
	if not surface_image.is_valid() or not _tri_surfaces.has(id):
		return true
	var surface: int = (_tri_surfaces[id] as PackedInt32Array)[vert / 3]
	if not _surface_images.has(surface):
		_surface_images[surface] = surface_image.call(surface)
	var img: Image = _surface_images[surface]
	if img == null or img.get_width() == 0:
		return true
	var tris: PackedVector3Array = _triangles[id]
	var uvs: PackedVector2Array = _uvs[id]
	var bary := Geometry3D.get_triangle_barycentric_coords(hit, tris[vert], tris[vert + 1], tris[vert + 2])
	var uv := uvs[vert] * bary.x + uvs[vert + 1] * bary.y + uvs[vert + 2] * bary.z
	var x := posmod(int(floor(uv.x * img.get_width())), img.get_width())
	var y := posmod(int(floor(uv.y * img.get_height())), img.get_height())
	return img.get_pixel(x, y).a >= 0.5
