extends SceneTree

# Standalone checks for scripts/scene_objects.gd with a synthetic BSP-like mesh.
# Run with: godot --headless --path <project> --script res://tests/test_scene_objects.gd

var _failures := 0
var _checks := 0

func _init() -> void:
	_run()
	_test_hit_test_alpha()
	_test_adopt_states()
	_test_back_faces()
	print("scene_objects tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _color(id: int) -> Color:
	return Color((id & 255) / 255.0, ((id >> 8) & 255) / 255.0, 0.0, 1.0)

# Object 0 "floor": quad at y=0. Object 1 "bed": quad at y=50.
# Object 300 "box_hittest": quad at y=80 (id > 255 exercises the high byte).
func _mesh() -> ArrayMesh:
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for spec in [[0, 0.0], [1, 50.0], [300, 80.0]]:
		var base := verts.size()
		for corner in [Vector3(-100, 0, -100), Vector3(100, 0, -100), Vector3(100, 0, 100), Vector3(-100, 0, 100)]:
			verts.append(corner + Vector3(0, spec[1], 0))
			colors.append(_color(spec[0]))
		indices.append_array([base, base + 1, base + 2, base, base + 2, base + 3])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh

func _run() -> void:
	var names := PackedStringArray()
	names.resize(301)
	names[0] = "floor"
	names[1] = "r25bed"
	names[300] = "box_hittest"
	var so := GK3SceneObjects.new()
	so.setup(_mesh(), names)
	_check(GK3SceneObjects.object_id_from_color(_color(300)) == 300, "object id round-trips through vertex color")
	_check(so.solid_faces().size() == 18, "before SIF states every object is solid")

	so.apply_sif_models([
		{ "model": "R25BED", "noun": "BED", "type": "scene" },
		{ "model": "box_hittest", "noun": "BOX", "type": "hittest" },
	])
	_check(so.is_visible("r25bed") and not so.is_visible("box_hittest"), "scene visible, hit test invisible")
	_check(so.solid_faces().size() == 12, "hit tests don't block walking")
	# (CPU-side image: texture readback is unavailable with the headless renderer)
	_check(so._mask_image.get_pixel(300 % 256, 300 / 256).r > 0.5 and so._mask_image.get_pixel(1, 0).r < 0.5, "hit test masked, bed not")

	var down := Vector3(0, -1, 0)
	var top := so.pick(Vector3(0, 200, 0), down)
	_check(top.get("noun", "") == "BOX", "ray from above hits the clickable hit test first")
	var under_box := so.pick(Vector3(0, 70, 0), down)
	_check(under_box.get("noun", "") == "BED", "below the hit test the bed is picked")
	_check(so.pick(Vector3(0, 70, 0), down, 10.0).is_empty(), "max_t (occluder) stops picking")
	_check(so.pick(Vector3(0, 40, 0), down).is_empty(), "floor has no noun -> nothing to pick")

	so.set_model_visible("r25bed", false)
	_check(not so.is_visible("r25bed") and so.pick(Vector3(0, 70, 0), down).is_empty(), "HideModel hides and disables picking")
	_check(so.solid_faces().size() == 6, "hidden objects stop colliding")
	so.set_model_visible("BOX_HITTEST", false)
	_check(so.pick(Vector3(0, 200, 0), down).is_empty(), "hiding a hit test disables it")
	so.set_model_visible("r25bed", true)
	_check(so.pick(Vector3(0, 200, 0), down).get("noun", "") == "BED", "ShowModel restores")
	_check(so.pick(Vector3(0, 200, 0), down * 3.0).get("t", 0.0) > 49.0, "t is parametric (direction length divided out)")

	# Props: triangles decide, AABB only pre-filters.
	var node := Node3D.new()
	var prop_faces := PackedVector3Array([Vector3(10, 120, 10), Vector3(20, 120, 10), Vector3(10, 120, 20)])
	so.register_box("TAPE", node, AABB(Vector3(-100, 110, -100), Vector3(200, 20, 200)), "MASKING_TAPE", "", true, prop_faces)
	_check(so.pick(Vector3(12, 200, 12), down).get("noun", "") == "MASKING_TAPE", "prop picked on its triangle")
	_check(so.pick(Vector3(-50, 200, -50), down).get("noun", "") == "BED", "inside the prop AABB but off its triangles -> not the prop")
	so.set_model_visible("tape", false)
	_check(not node.visible and so.pick(Vector3(12, 200, 12), down).get("noun", "") == "BED", "hiding a prop hides its node")
	node.free()

# CHU-style stacked hit tests (gengine BSP::RaycastPolygon): two quads of the same
# size, one per surface, at z = 1 (front) and z = 0. The front texture is opaque
# only on its left half, the back one only on its right half.
func _test_hit_test_alpha() -> void:
	var mesh := ArrayMesh.new()
	for spec in [[10, 1.0], [11, 0.0]]:
		var verts := PackedVector3Array([Vector3(0, 0, spec[1]), Vector3(10, 0, spec[1]), Vector3(10, 10, spec[1]), Vector3(0, 10, spec[1])])
		var uvs := PackedVector2Array([Vector2(0, 1), Vector2(1, 1), Vector2(1, 0), Vector2(0, 0)])
		var colors := PackedColorArray()
		for i in 4:
			colors.append(_color(spec[0]))
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = verts
		arrays[Mesh.ARRAY_TEX_UV] = uvs
		arrays[Mesh.ARRAY_COLOR] = colors
		# Front side towards +z (GK3SceneObjects.faces_ray), facing the test ray.
		arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 2, 1, 0, 3, 2])
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var images: Array[Image] = []
	for left_opaque in [true, false]:
		var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
		for y in 8:
			for x in 8:
				img.set_pixel(x, y, Color(1, 1, 1, 1.0 if (x < 4) == left_opaque else 0.0))
		images.append(img)
	var names := PackedStringArray()
	names.resize(12)
	names[10] = "front"
	names[11] = "back"
	var so := GK3SceneObjects.new()
	so.setup(mesh, names)
	so.apply_sif_models([
		{ "model": "front", "noun": "FRONT", "type": "hittest" },
		{ "model": "back", "noun": "BACK", "type": "hittest" },
	])
	var dir := Vector3(0, 0, -1)
	_check(so.pick(Vector3(2, 5, 10), dir).get("noun", "") == "FRONT", "no textures: nearest quad wins")
	_check(so.pick(Vector3(8, 5, 10), dir).get("noun", "") == "FRONT", "no textures: nearest quad wins on the right too")
	so.surface_image = func(surface: int) -> Image: return images[surface]
	_check(so.pick(Vector3(2, 5, 10), dir).get("noun", "") == "FRONT", "opaque pixel on the front quad: hit")
	_check(so.pick(Vector3(8, 5, 10), dir).get("noun", "") == "BACK", "transparent pixel: the ray goes through to the back quad")
	_check(so.pick_any(Vector3(8, 5, 10), dir) == "back", "pick_any applies the same test")
	so.apply_sif_models([{ "model": "front", "noun": "FRONT", "type": "scene" }])
	_check(so.pick(Vector3(8, 5, 10), dir).get("noun", "") == "FRONT", "scene objects ignore texture alpha")

# Override BSP (SetScene gri_b at GRI303P): the same object names in another
# BSP. Scene models keep noun/interactivity by name, hit tests stay hit tests,
# props carry over (gengine Scene::Raycast maps override hits to BSPActors).
func _test_adopt_states() -> void:
	var names := PackedStringArray()
	names.resize(301)
	names[0] = "floor"
	names[1] = "r25bed"
	names[300] = "box_hittest"
	var original := GK3SceneObjects.new()
	original.setup(_mesh(), names)
	original.apply_sif_models([
		{ "model": "r25bed", "noun": "BED", "type": "scene" },
		{ "model": "box_hittest", "noun": "BOX", "type": "hittest" },
	])
	var node := Node3D.new()
	original.register_box("tape", node, AABB(Vector3(-100, 110, -100), Vector3(200, 20, 200)), "MASKING_TAPE", "", true,
		PackedVector3Array([Vector3(10, 120, 10), Vector3(20, 120, 10), Vector3(10, 120, 20)]))
	# The override names its objects in another case/order.
	var override_names := PackedStringArray()
	override_names.resize(301)
	override_names[0] = "FLOOR"
	override_names[1] = "R25BED"
	override_names[300] = "BOX_HITTEST"
	var down := Vector3(0, -1, 0)
	var fresh := GK3SceneObjects.new()
	fresh.setup(_mesh(), override_names)
	_check(fresh.pick(Vector3(0, 70, 0), down).is_empty(), "without adopting, override objects have no nouns")
	fresh.adopt_states(original)
	_check(fresh.pick(Vector3(0, 70, 0), down).get("noun", "") == "BED", "scene model stays clickable in the override")
	_check(fresh.pick(Vector3(0, 70, 0), down).get("name", "") == "R25BED", "picked under the override's object name")
	_check(fresh.pick(Vector3(0, 100, 0), down).get("noun", "") == "BOX", "hit test stays clickable")
	_check(not fresh.is_visible("box_hittest") and fresh.is_visible("r25bed"), "hit test undrawn, scene model drawn")
	_check(fresh.pick(Vector3(12, 200, 12), down).get("noun", "") == "MASKING_TAPE", "props carry over")
	# A model hidden in the scene: drawn in the override (fresh BSP surfaces are
	# visible) but its BSPActor still can't be interacted with.
	original.set_model_visible("r25bed", false)
	var hidden := GK3SceneObjects.new()
	hidden.setup(_mesh(), override_names)
	hidden.adopt_states(original)
	_check(hidden.is_visible("r25bed") and hidden.pick(Vector3(0, 70, 0), down).is_empty(), "hidden model: drawn, not clickable")
	_check(original.get_state("r25bed").name == "r25bed", "the original's states are not modified")
	node.free()

# gengine BSP::RaycastPolygon: only front-side hits count. A camera behind a
# wall (TE6's fight cameras behind te6_walls) clicks through its unrendered back.
# The _mesh() quads face up, so a ray from below meets their backs.
func _test_back_faces() -> void:
	var names := PackedStringArray()
	names.resize(301)
	names[0] = "floor"
	names[1] = "r25bed"
	names[300] = "box_hittest"
	var so := GK3SceneObjects.new()
	so.setup(_mesh(), names)
	so.apply_sif_models([
		{ "model": "R25BED", "noun": "BED", "type": "scene" },
		{ "model": "box_hittest", "noun": "BOX", "type": "hittest" },
	])
	var a := Vector3(-100, 0, -100)
	var b := Vector3(100, 0, -100)
	var c := Vector3(100, 0, 100)
	_check(GK3SceneObjects.faces_ray(a, b, c, Vector3(0, -1, 0)), "faces_ray: the up-facing quad faces a downward ray")
	_check(not GK3SceneObjects.faces_ray(a, b, c, Vector3(0, 1, 0)), "faces_ray: an upward ray meets its back")
	var up := Vector3(0, 1, 0)
	_check(so.pick(Vector3(0, 25, 0), up).is_empty(), "pick ignores the bed seen from below")
	_check(so.pick_any(Vector3(0, -10, 0), up) == "", "pick_any ignores back faces")
	_check(so.pick_any(Vector3(0, 60, 0), Vector3(0, -1, 0)) == "r25bed", "pick_any still hits front faces")
	_check(is_inf(so.solid_hit_t(Vector3(0, -10, 0), up)), "solid_hit_t ignores back faces")
	_check(is_equal_approx(so.solid_hit_t(Vector3(0, 60, 0), Vector3(0, -2, 0)), 5.0), "solid_hit_t: nearest front face (the bed), parametric t")
	_check(is_inf(so.solid_hit_t(Vector3(0, 60, 0), Vector3(0, -1, 0), 5.0)), "solid_hit_t respects max_t")
	_check(is_equal_approx(so.solid_hit_t(Vector3(0, 100, 0), Vector3(0, -1, 0)), 50.0), "solid_hit_t skips hit tests")
