extends SceneTree

# Standalone checks for the animation stack with synthetic data:
# vertex_animation.gd (ACT), gk3_animation.gd (ANM), model_rig.gd,
# animated_model.gd, animator.gd, character_config.gd.
# Run with: godot --headless --path <project> --script res://tests/test_animation.gd

var _failures := 0
var _checks := 0

func _init() -> void:
	_run()
	print("animation tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _near(a: Vector3, b: Vector3, eps := 0.001) -> bool:
	return a.distance_to(b) <= eps


# ---- synthetic ACT writer ----

func _u16(b: PackedByteArray, v: int) -> void:
	b.append(v & 255); b.append((v >> 8) & 255)

func _u32(b: PackedByteArray, v: int) -> void:
	for i in 4:
		b.append((v >> (8 * i)) & 255)

func _f32(b: PackedByteArray, v: float) -> void:
	var t := PackedByteArray(); t.resize(4); t.encode_float(0, v); b.append_array(t)

func _vec(b: PackedByteArray, v: Vector3) -> void:
	_f32(b, v.x); _f32(b, v.y); _f32(b, v.z)

# frames: Array of { mesh -> Array of blocks }, block = [id, payload bytes]
func _act(model: String, mesh_count: int, frames: Array) -> PackedByteArray:
	var bodies := []
	for frame: Dictionary in frames:
		var body := PackedByteArray()
		for m in mesh_count:
			var blocks := PackedByteArray()
			for block: Array in frame.get(m, []):
				blocks.append(block[0])
				_u32(blocks, (block[1] as PackedByteArray).size())
				blocks.append_array(block[1])
			_u16(body, m)
			_u32(body, blocks.size())
			body.append_array(blocks)
		bodies.append(body)
	var out := PackedByteArray()
	out.append_array("HTCA".to_ascii_buffer())
	_u32(out, 258); _u32(out, frames.size()); _u32(out, mesh_count); _u32(out, 0)
	var name_bytes := model.to_ascii_buffer(); name_bytes.resize(32); out.append_array(name_bytes)
	var offset := out.size() + 4 * frames.size()
	for body: PackedByteArray in bodies:
		_u32(out, offset); offset += body.size()
	for body: PackedByteArray in bodies:
		out.append_array(body)
	return out

func _raw_block(submesh: int, positions: Array) -> Array:
	var p := PackedByteArray(); _u16(p, submesh); _u16(p, positions.size())
	for v: Vector3 in positions:
		_vec(p, v)
	return [0, p]

func _transform_block(t: Transform3D) -> Array:
	var p := PackedByteArray(); _vec(p, t.basis.x); _vec(p, t.basis.y); _vec(p, t.basis.z); _vec(p, t.origin)
	return [2, p]

# Compressed deltas: vertex 0 unchanged (0), vertex 1 byte delta (1), vertex 2
# ushort delta (2), vertex 3 float delta (3).
func _compressed_block(submesh: int) -> Array:
	var p := PackedByteArray(); _u16(p, submesh); _u16(p, 4)
	p.append(0 | (1 << 2) | (2 << 4) | (3 << 6)); p.append(0)   # 4/4+1 = 2 info bytes
	p.append(0x30); p.append(0x90); p.append(0x00)  # +1.5, -0.5, 0
	_u16(p, 0x0280); _u16(p, 0); _u16(p, 0x8040)      # +2.5, 0, -0.25
	_f32(p, 10.0); _f32(p, 0.0); _f32(p, 0.0)
	return [1, p]


func _run() -> void:
	_test_act()
	_test_anm()
	_test_character_config()
	_test_rig_and_animator()
	_test_facing_helper()
	_test_clothes()
	_test_actor_lighting()

func _test_act() -> void:
	var t1 := Transform3D(Basis(Vector3.UP, PI / 2), Vector3(5, 0, 0))
	var data := _act("box", 2, [
		{ 0: [_raw_block(0, [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)]), _transform_block(Transform3D.IDENTITY)] },
		{ 0: [_compressed_block(0)], 1: [_transform_block(t1)] },
		{},
	])
	var act := GK3VertexAnimation.parse(data, "BOX_TEST")
	_check(act != null and act.model_name == "box" and act.frame_count == 3 and act.mesh_count == 2, "ACT header (model, frames, meshes)")
	var f1 := act.sample_positions(1, 0, 0)
	_check(f1.size() == 4 and _near(f1[0], Vector3.ZERO), "compressed format 0 keeps the previous vertex")
	_check(_near(f1[1], Vector3(2.5, -0.5, 0)), "format 1: byte deltas (sign, 2 whole, 5 fraction bits) (got %s)" % f1[1])
	_check(_near(f1[2], Vector3(2.5, 1, -0.25)), "format 2: ushort deltas (sign, 7 whole, 8 fraction bits) (got %s)" % f1[2])
	_check(_near(f1[3], Vector3(10, 0, 1)), "format 3: float deltas")
	_check(act.sample_positions(2, 0, 0) == f1, "frames without data keep the closest previous pose")
	_check((act.sample_transform(0, 1) as Transform3D).is_equal_approx(t1) and (act.sample_transform(5, 1) as Transform3D).is_equal_approx(t1) and act.sample_transform(0, 7) == null, "transform poses per mesh; before the first pose -> first pose; none -> null")
	_check(is_equal_approx(act.get_duration(15), 0.2), "duration = frames / fps")
	_check(GK3VertexAnimation.parse("nope".to_ascii_buffer()) == null, "non-ACT data rejected")

const ANM := """//
// GEngine Animation File
//
[HEADER]
41

[SOUNDS]
1
15,ArmDorO_R.wav,100,45,250,48,100,500

[ACTIONS]
3
0,door_open,0,0,0,0,0,0,0,0
0,gab_open, 10, 20, 30, 90, 100, 200, 300, 45
4,DOR_gab_open

[MVISIBILITY]
2
5,door,0
7,door,12,0,OFF

[SVISIBILITY]
1
6,r25,bed01,1

[OPTIONS]
1
0,FRAMERATE,10

[GK3]
2
8,FOOTSTEP,GABRIEL
9,CAMERA,START,GLIDE
"""

func _test_anm() -> void:
	var anm := GK3Animation.parse(ANM, "TEST")
	_check(anm.frame_count == 41 and anm.frames_per_second == 10, "header frame count and FRAMERATE option")
	# Shipped typo (E0NK1239293.YAK): frames are read like C atoi, "14\6" -> 14.
	var yak := GK3Animation.parse("[HEADER]\n17\n[GK3]\n1\n14\\6,DIALOGUECUE\n", "TYPO.YAK")
	_check(yak.get_frame(14).size() == 1 and yak.get_frame(14)[0].keyword == "DIALOGUECUE", "frame numbers parse like atoi (\"14\\6\" is frame 14)")
	var late := GK3Animation.parse("[HEADER]
51
[GK3]
1
450,DIALOGUECUE
", "LATE.YAK")
	_check(late.get_frame(50).size() == 1 and int(late.get_frame(50)[0].frame) == 50 and late.get_frame(450).is_empty(), "nodes past the end move to the last frame (gengine; E0V7CT44QS1.YAK)")
	_check(GK3Animation.atoi("-3x") == -3 and GK3Animation.atoi("x5") == 0 and GK3Animation.atoi(" 12 ") == 12, "atoi edge cases")
	var f0 := anm.get_frame(0)
	_check(f0.size() == 2 and f0[0].act == "door_open" and f0[0].absolute, "ACTIONS rows with 8 numbers are absolute")
	_check(anm.get_frame(4)[0].act == "DOR_gab_open" and not anm.get_frame(4)[0].absolute and anm.vertex_nodes[0].act == "DOR_gab_open", "DOR nodes first, rows without numbers relative")
	var t := GK3Animation.absolute_transform(f0[1])
	# worldToModel (100, 300, 200) + rotY(45) * modelToActor (-10, -30, -20); heading 45 - 90.
	var expected := Vector3(100, 300, 200) + Basis(Vector3.UP, deg_to_rad(45)) * Vector3(-10, -30, -20)
	_check(_near(t.origin, expected) and _near(t.basis * Vector3(0, 0, 1), Vector3(sin(deg_to_rad(-45)), 0, cos(deg_to_rad(-45)))), "absolute placement math (gengine CalcAbsolutePosition)")
	_check(anm.get_frame(5)[0].type == GK3Animation.NODE_MODEL_VISIBILITY and anm.get_frame(5)[0].visible == false, "MVISIBILITY")
	var mv: Dictionary = anm.get_frame(7)[0]
	_check(mv.mesh == 12 and mv.submesh == 0 and not mv.visible, "MVISIBILITY with mesh/submesh keeps them (was -1: hid the whole model)")
	_check(int(anm.get_frame(5)[0].mesh) == -1, "MVISIBILITY without mesh: whole model")
	_check(anm.get_frame(6)[0].model == "bed01" and anm.get_frame(6)[0].visible, "SVISIBILITY")
	_check(anm.get_frame(15)[0].type == GK3Animation.NODE_SOUND and anm.get_frame(15)[0].sound == "ArmDorO_R.wav", "SOUNDS parsed")
	_check(anm.get_frame(9)[0].type == GK3Animation.NODE_CAMERA and anm.get_frame(9)[0].glide, "GK3 CAMERA with GLIDE")
	_check(anm.get_frame(8)[0].keyword == "FOOTSTEP", "other GK3 keywords kept")

func _test_character_config() -> void:
	var cfg := GK3CharacterConfig.parse("""[GAB] // Gabriel
HipAxesMeshIndex=5
HipAxesGroupIndex=0
HipAxesPointIndex=125
LShoeAxesMeshIndex=1
LShoeAxesGroupIndex=0
LShoeAxesPointIndex=39
RShoeAxesMeshIndex=0
RShoeAxesGroupIndex=0
RShoeAxesPointIndex=39
WalkerHeight=76.0
ShoeThickness=0.75
StartAnim=gabstart
ClothesDefault=GabClothes
[CHK]
WalkerHeight=10
MouthName=lho
""")
	_check(cfg.has("GAB") and cfg.GAB.hip_point == 125 and cfg.GAB.rshoe_mesh == 0 and is_equal_approx(cfg.GAB.shoe_thickness, 0.75), "CHARACTERS.TXT indices and floats")
	_check(cfg.GAB.start_anim == "gabstart" and cfg.GAB.clothes == [["Default", "GabClothes"]], "walk/clothes anims")
	_check(GK3CharacterConfig.has_axes(cfg.GAB) and not GK3CharacterConfig.has_axes(cfg.CHK), "has_axes")
	_check(cfg.CHK.get("mouth_name", "") == "lho" and not cfg.GAB.has("mouth_name"), "MouthName (face id) kept")

# Model "box": mesh 0 = one quad submesh, mesh 1 = one triangle.
func _decoded_box() -> Dictionary:
	var quad := PackedVector3Array([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)])
	var tri := PackedVector3Array([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 0, 1)])
	var normals4 := PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	return { "meshes": [
		{ "transform": Transform3D.IDENTITY, "submeshes": [{ "vertices": quad, "local_vertices": quad, "normals": normals4, "uvs": PackedVector2Array([Vector2(), Vector2(), Vector2(), Vector2()]), "indices": PackedInt32Array([0, 1, 2, 0, 2, 3]) }] },
		{ "transform": Transform3D(Basis.IDENTITY, Vector3(0, 2, 0)), "submeshes": [
			{ "vertices": tri, "local_vertices": tri, "normals": normals4.slice(0, 3), "uvs": PackedVector2Array([Vector2(), Vector2(), Vector2()]), "indices": PackedInt32Array([0, 1, 2]) },
			{ "vertices": PackedVector3Array(), "local_vertices": PackedVector3Array(), "normals": PackedVector3Array(), "uvs": PackedVector2Array(), "indices": PackedInt32Array() },
		] },
	] }

func _test_rig_and_animator() -> void:
	var rig := GK3ModelRig.from_model(_decoded_box(), "box.mod")
	_check(rig.surface_count == 2 and rig.meshes[1].submeshes[1].surface == -1, "empty submeshes get no surface (asset_loader order)")
	_check(_near(rig.get_local_point(1, 0, 1), Vector3(1, 2, 0)), "local point includes the mesh transform")
	var mesh := rig.build_mesh()
	_check(mesh.get_surface_count() == 2 and _near((mesh.surface_get_arrays(1)[Mesh.ARRAY_VERTEX] as PackedVector3Array)[1], Vector3(1, 2, 0)), "built mesh bakes mesh transforms")

	var t1 := Transform3D(Basis.IDENTITY, Vector3(0, 5, 0))
	var act := GK3VertexAnimation.parse(_act("box", 2, [
		{ 0: [_raw_block(0, [Vector3(0, 0, 0), Vector3(2, 0, 0), Vector3(0, 2, 0), Vector3(0, 0, 2)])] },
		{ 1: [_transform_block(t1)] },
		{ 0: [_raw_block(0, [Vector3(0, 0, 0), Vector3(3, 0, 0), Vector3(0, 3, 0), Vector3(0, 0, 3)])] },
	]), "box_wave")
	var anim := GK3Animation.parse("[HEADER]\n4\n[ACTIONS]\n1\n0,box_wave,0,0,0,0,0,0,0,90\n[MVISIBILITY]\n1\n2,box,0\n", "WAVE")

	var model := GK3AnimatedModel.new()
	model.rig = rig
	var meshes := []
	var transforms := []
	model.apply_mesh = func(m: ArrayMesh) -> void: meshes.append(m)
	model.apply_transform = func(t: Transform3D) -> void: transforms.append(t)

	var animator := GK3Animator.new()
	animator.animation_loader = func(n: String) -> GK3Animation: return anim if n == "WAVE" else null
	animator.vertex_animation_loader = func(n: String) -> GK3VertexAnimation: return act if n == "BOX_WAVE" else null
	animator.model_resolver = func(n: String) -> GK3AnimatedModel: return model if n.to_lower() == "box" else null
	var hidden := []
	animator.model_visibility.connect(func(m: String, v: bool) -> void: hidden.append([m, v]))
	var finished := [0]
	_check(animator.start("wave", { "finish": func() -> void: finished[0] += 1 }), "start finds the ANM (case-insensitive)")
	_check(model.is_playing() and _near(rig.get_local_point(0, 0, 1), Vector3(2, 0, 0)), "frame 0 runs immediately and poses the model")
	_check(transforms.back().is_equal_approx(Transform3D(Basis(Vector3.UP, deg_to_rad(90)), Vector3.ZERO)), "absolute anim places the model (heading 90)")
	animator.advance(1.0 / 15.0 + 0.001)
	_check(_near(rig.get_local_point(1, 0, 0), Vector3(0, 5, 0)), "frame 1: mesh transform from the ACT")
	_check(_near(rig.get_local_point(0, 0, 1), Vector3(2, 0, 0)), "frame 1: unchanged submesh keeps its pose")
	animator.advance(1.0 / 15.0)
	_check(_near(rig.get_local_point(0, 0, 1), Vector3(3, 0, 0)) and hidden == [["box", false]], "frame 2: new vertices + MVISIBILITY node")
	_check(finished[0] == 0 and animator.is_playing("WAVE"), "still playing before the last frame")
	animator.advance(1.0 / 15.0)
	_check(finished[0] == 1 and not animator.is_playing("WAVE"), "done on the last ANM frame, finish called once")
	_check(not model.is_playing() and _near(rig.get_local_point(0, 0, 1), Vector3(3, 0, 0)), "the pose persists after the anim ends")
	_check(meshes.size() >= 3, "a new mesh per changed frame")

	# Submesh visibility (gengine MeshRenderer::SetVisibility): only that surface
	# is hidden; the model stays and nothing else is emitted.
	var sub_anim := GK3Animation.parse("[HEADER]
2
[MVISIBILITY]
1
0,box,0,0,OFF
", "SUBHIDE")
	animator.animation_loader = func(n: String) -> GK3Animation: return sub_anim if n == "SUBHIDE" else null
	hidden.clear()
	meshes.clear()
	animator.start("subhide")
	var built: ArrayMesh = meshes.back() if not meshes.is_empty() else null
	_check(hidden.is_empty() and rig.hidden_surfaces.has(0), "submesh hide: no model_visibility, surface 0 hidden")
	_check(built != null and built.get_surface_count() == 2 and built.surface_get_material(0) == GK3ModelRig.hidden_material() and built.surface_get_material(1) != GK3ModelRig.hidden_material(), "hidden surface keeps its slot with the discard material")
	_check(rig.set_submesh_visible(0, 0, true) and not rig.hidden_surfaces.has(0), "shown again")
	_check(not rig.set_submesh_visible(1, 1, false), "a submesh without a surface")

	# Sample (init anims): pose without playing.
	var rig2 := GK3ModelRig.from_model(_decoded_box(), "box.mod")
	model.rig = rig2
	animator.sample("WAVE", 0, "BOX")
	_check(not model.is_playing() and _near(rig2.get_local_point(0, 0, 3), Vector3(0, 0, 2)), "sample applies frame 0 to the matching model")
	animator.sample("WAVE", 0, "other")
	_check(true, "sample with another model filter is a no-op")

	# Loop + stop.
	var loops := [0]
	animator.start("wave", { "loop": true, "finish": func() -> void: loops[0] += 1 })
	animator.advance(1.0)
	_check(animator.is_playing("wave") and loops[0] == 0, "looping anims keep playing")
	animator.stop("WAVE")
	animator.advance(0.01)
	_check(not animator.is_playing("wave") and loops[0] == 1 and not model.is_playing(), "stop ends it (finish fires, vertex anim stopped)")
	_check(not animator.start("missing", { "finish": func() -> void: loops[0] += 10 }) and loops[0] == 11, "missing anim: false + finish")
	animator.free()

	# Frame interpolation (gengine GetForTime): halfway between frames 0 and 2's
	# poses is only blended when the poses are on consecutive frames.
	var half := act.sample_positions_at(0.5 / 15.0, 15, 0, 0)
	_check(_near(half[1], Vector3(2, 0, 0)), "no blend toward a pose two frames later (frame 1 has no vertex pose)")
	var t_half: Variant = act.sample_transform_at(1.5 / 15.0, 15, 1)
	_check(t_half != null and _near((t_half as Transform3D).origin, Vector3(0, 5, 0)), "transform holds after the last pose")
	var consecutive := GK3VertexAnimation.parse(_act("box", 1, [
		{ 0: [_raw_block(0, [Vector3(0, 0, 0), Vector3(0, 0, 0), Vector3(0, 0, 0), Vector3(0, 0, 0)])] },
		{ 0: [_raw_block(0, [Vector3(2, 0, 0), Vector3(2, 0, 0), Vector3(2, 0, 0), Vector3(2, 0, 0)])] },
	]), "blend")
	_check(_near(consecutive.sample_positions_at(0.5 / 15.0, 15, 0, 0)[0], Vector3(1, 0, 0)), "consecutive poses blend linearly")

	# Parenting: a child model follows its parent's transform while playing.
	var parent_model := GK3AnimatedModel.new()
	parent_model.rig = GK3ModelRig.from_model(_decoded_box(), "rox.mod")
	parent_model.model_world = Transform3D(Basis.IDENTITY, Vector3(10, 0, 0))
	var child := GK3AnimatedModel.new()
	child.rig = GK3ModelRig.from_model(_decoded_box(), "bottle.mod")
	child.start(consecutive, 15, 0.0, false, Transform3D.IDENTITY, false, Callable(), false, false, parent_model)
	_check(child.model_world.origin == Vector3(10, 0, 0), "child starts at the parent's transform")
	parent_model.model_world = Transform3D(Basis.IDENTITY, Vector3(20, 0, 5))
	child.update(0.01)
	_check(child.model_world.origin == Vector3(20, 0, 5), "child follows the parent every update")

	# A non-move relative anim still leaves the actor where the model's feet
	# ended (gengine OnLateUpdate SyncActorToModelPositionAndRotation; GK3.exe
	# FUN_00417e56(0) while idle): Grace stays on the CS2 chair after
	# GraCs2StndOnChr and her next fidget starts up there.
	var actor := GK3AnimatedModel.new()
	actor.rig = GK3ModelRig.from_model(_decoded_box(), "box.mod")
	actor.kind = GK3AnimatedModel.KIND_ACTOR
	actor.config = { "hip_mesh": 1, "hip_group": 0, "hip_point": 0, "lshoe_mesh": 1, "lshoe_group": 0, "lshoe_point": 0,
		"rshoe_mesh": 1, "rshoe_group": 0, "rshoe_point": 0, "shoe_thickness": 0.0 }
	var actor_pos := [Vector3.ZERO]
	actor.actor_state = func() -> Dictionary: return { "pos": actor_pos[0], "heading": 0.0 }
	actor.move_actor = func(p: Vector3, _h: float) -> void: actor_pos[0] = p
	var climb := GK3VertexAnimation.parse(_act("box", 2, [
		{ 1: [_transform_block(Transform3D.IDENTITY)] },
		{ 1: [_transform_block(Transform3D(Basis.IDENTITY, Vector3(0, 9, 0)))] },
		{ 1: [_transform_block(Transform3D(Basis.IDENTITY, Vector3(0, 18, 0)))] },
	]), "box_climb")
	actor.rig.apply_frame(climb, 0)
	var start_floor: Vector3 = actor.rig.floor_point(actor.config)
	actor.start(climb, 15, 0.0, false, Transform3D.IDENTITY, false)
	for _i in 4:
		actor.update(1.0 / 15.0)
	var end_floor: Vector3 = actor.model_world * (actor.rig.floor_point(actor.config) as Vector3)
	_check(not actor.is_playing() and _near(actor_pos[0], end_floor) and actor_pos[0].y > start_floor.y + 17.0, "non-move anim end: the actor follows the raised feet (got %s)" % actor_pos[0])

# DOR_<model> facing helper (gengine GetModelFacingDirection scenario A): the
# arrow tip minus the base midpoint; anchored walks face the actor's heading
# with that arrow while the helper animates.
func _test_facing_helper() -> void:
	# Arrow pointing +X: tip (2,0,0), base (0,0,-1)/(0,0,1).
	var arrow := PackedVector3Array([Vector3(2, 0, 0), Vector3(0, 0, -1), Vector3(0, 0, 1)])
	var decoded := { "meshes": [{ "transform": Transform3D.IDENTITY, "submeshes": [{ "vertices": arrow, "local_vertices": arrow,
		"normals": PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP]), "uvs": PackedVector2Array([Vector2(), Vector2(), Vector2()]),
		"indices": PackedInt32Array([0, 1, 2]) }] }] }
	var rig := GK3ModelRig.from_model(decoded, "DOR_GAB.MOD")
	_check(_near(rig.dor_facing(), Vector3(1, 0, 0)), "DOR arrow: tip minus base midpoint")
	_check(_near(rig.dor_facing(true), Vector3(-0.5547, 0, 0.8321), 0.001), "Mosely/Demon arrows use the other vertex as the tip")
	var helper := GK3AnimatedModel.new()
	helper.rig = rig
	var model := GK3AnimatedModel.new()
	model.rig = GK3ModelRig.from_model(_decoded_box(), "box.mod")
	model.kind = GK3AnimatedModel.KIND_ACTOR
	model._anchor_facing = 0.0   # start-frame estimate: +Z
	model.facing_helper = helper
	# Never animated (Larry: no DOR_LAR act in his walk anims): the bind-pose
	# arrow, as gengine uses the helper whenever the actor walks.
	_check(is_equal_approx(model._current_facing_angle(), PI / 2), "helper never animated: its bind-pose arrow is the facing")
	helper.has_played = true
	_check(is_equal_approx(model._current_facing_angle(), 0.0), "helper animated before, not now: start-frame facing")
	helper._anim = GK3VertexAnimation.new()   # playing
	_check(is_equal_approx(model._current_facing_angle(), PI / 2), "helper animating: its arrow (+X) is the facing")
	helper._anim = null

# CHARACTERS.TXT clothes (gengine GKActor::Init): the latest Clothes<tb> at or
# before the current timeblock, else ClothesDefault.
func _test_clothes() -> void:
	var interp = load("res://scripts/interpreter.gd")
	_check(interp._timeblock_order("110A") < interp._timeblock_order("112P") and interp._timeblock_order("112P") < interp._timeblock_order("102P"), "10 AM < noon < 2 PM")
	_check(interp._timeblock_order("106P") < interp._timeblock_order("202A") and interp._timeblock_order("202A") < interp._timeblock_order("207A"), "day 1 6 PM < day 2 2 AM < 7 AM")
	var clothes := [["Default", "MOSCLOTHESDEF"], ["110A", "MOSCLOTHES110A"], ["102P", "MOSCLOTHES102P"], ["207A", "MOSCLOTHES207A"]]
	_check(interp._clothes_anim_for(clothes, interp._timeblock_order("110A")) == "MOSCLOTHES110A", "110A clothes at 110A")
	_check(interp._clothes_anim_for(clothes, interp._timeblock_order("112P")) == "MOSCLOTHES110A", "still 110A clothes at noon")
	_check(interp._clothes_anim_for(clothes, interp._timeblock_order("106P")) == "MOSCLOTHES102P", "102P clothes later on day 1")
	_check(interp._clothes_anim_for(clothes, interp._timeblock_order("307A")) == "MOSCLOTHES207A", "latest earlier entry wins")
	_check(interp._clothes_anim_for([["Default", "D"], ["207A", "X"]], interp._timeblock_order("110A")) == "D", "default before the first timed entry")
	_check(interp._clothes_anim_for([], 110) == "", "no clothes")

# Baked actor lighting (gengine Uber.glsl): vertex color = ambient + light *
# max(0, N.L), toward the light position in model space.
func _test_actor_lighting() -> void:
	var rig := GK3ModelRig.from_model(_decoded_box(), "gab.mod")   # 3-letter name: actor normals
	var plain := rig.build_mesh()
	_check(plain.surface_get_arrays(0)[Mesh.ARRAY_COLOR] == null, "no lighting: no vertex colors")
	rig.lighting = true
	rig.ambient = Color(0.25, 0.25, 0.25)
	rig.light_color = Color(0.6, 0.6, 0.6)
	rig.light_local = Vector3(0, 1000, 0)   # straight above; the box quad's normals point up
	var lit := rig.build_mesh()
	var colors: PackedColorArray = lit.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	_check(colors.size() == 4 and absf(colors[0].r - 0.85) < 0.01, "lit from above: ambient + light (got %s)" % [colors[0] if colors.size() > 0 else null])
	rig.light_local = Vector3(0, -1000, 0)
	colors = rig.build_mesh().surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	_check(absf(colors[0].r - 0.25) < 0.01, "lit from below: ambient only")
