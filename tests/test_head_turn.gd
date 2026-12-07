extends SceneTree

# Checks for GK3HeadTurn (TurnHead / Lookit head turning; GK3.exe FUN_004b4554 /
# FUN_004a3ddb / FUN_004b4c97 / FUN_004b56f6 / FUN_004b555c / FUN_004a3b9b /
# FUN_004b596f / FUN_004b4b17 / FUN_004b50e9 / FUN_004a8df3). Synthetic anims.
# Run with: godot --headless --path <project> --script res://tests/test_head_turn.gd

var checks := 0
var failures := 0

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test_setup()
	_test_turn_head()
	_test_stepping()
	_test_switch_sides()
	_test_out_of_range()
	_test_deltas()
	_test_track()
	_test_components()
	_test_body_turn()
	print("head_turn tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

const HEAD := 2
const BASE := Vector3(0, 60, 0)    # head mesh origin (the neck pivot is the mesh origin here)

# A head anim: mesh HEAD rotates about `axis` from 0 to `degrees` over `frames`
# frames (mesh 0 is untouched). Frame 0 sits at BASE with a small base rotation,
# to check deltas are relative to frame 0.
func _anim(axis: Vector3, degrees: float, frames: int) -> GK3VertexAnimation:
	var anim := GK3VertexAnimation.new()
	anim.frame_count = frames
	anim.mesh_count = 3
	var base := Transform3D(Basis(Vector3.UP, 0.3), BASE)
	var poses: Array = []
	for k in frames:
		var angle := deg_to_rad(degrees) * k / float(frames - 1)
		poses.append({ "frame": k, "transform": base * Transform3D(Basis(axis, angle), Vector3.ZERO) })
	anim.transform_poses[HEAD] = poses
	return anim

func _head(fov := Vector4(55, 30, 55, 30), comfy: Variant = null) -> GK3HeadTurn:
	var h := GK3HeadTurn.new()
	var ok := h.setup({
		"L": _anim(Vector3.UP, 60.0, 11),      # 60 deg over 10 frames
		"R": _anim(Vector3.UP, -40.0, 9),      # 40 deg over 8 frames
		"UP": _anim(Vector3.RIGHT, -30.0, 7),
		"DOWN": _anim(Vector3.RIGHT, 20.0, 5),
	}, fov, comfy, 15)
	check(ok, "setup")
	return h

func _test_setup() -> void:
	var h := _head()
	check(absf(h.anim_angles.L - deg_to_rad(60)) < 0.001 and absf(h.anim_angles.R - deg_to_rad(40)) < 0.001, "anim angles: %s" % [h.anim_angles])
	# Limits: HeadFOV cut to the anim angles (left 55 < 60, right 40 < 55, top 30, bottom 20 < 30).
	check(absf(h.limits.x - deg_to_rad(55)) < 0.001 and absf(h.limits.z - deg_to_rad(40)) < 0.001, "yaw limits")
	check(absf(h.limits.y - deg_to_rad(30)) < 0.001 and absf(h.limits.w - deg_to_rad(20)) < 0.001, "pitch limits")
	# Comfortable: int(0.75 * HeadFOV) = 41, 22, 41, 22, cut to the limits.
	check(absf(h.comfortable.x - deg_to_rad(41)) < 0.001 and absf(h.comfortable.z - deg_to_rad(40)) < 0.001 and absf(h.comfortable.w - deg_to_rad(20)) < 0.001, "comfortable: %s" % h.comfortable)
	check(absf(h.frames_per_radian.L - 10.0 / deg_to_rad(60)) < 0.001, "frames per radian = (frames - 1) / angle")
	check(GK3HeadTurn.parse_rect("55,30,55,30") == Vector4(55, 30, 55, 30) and GK3HeadTurn.parse_rect("") == null, "parse_rect")
	var none := GK3HeadTurn.new()
	check(not none.setup({ "L": _anim(Vector3.UP, 60.0, 11) }, Vector4(55, 30, 55, 30)), "missing anims -> no head turn")

func _test_turn_head() -> void:
	var h := _head()
	var a := h.turn_head_angles(50, 0)
	check(absf(a.x - 0.5 * h.limits.z) < 0.0001 and a.y == 0.0, "x > 0: % of the right limit")
	a = h.turn_head_angles(-100, 100)
	check(absf(a.x + h.limits.x) < 0.0001 and absf(a.y + h.limits.y) < 0.0001, "x < 0 left, y > 0 up (negative pitch)")
	a = h.turn_head_angles(0, -50)
	check(absf(a.y - 0.5 * h.limits.w) < 0.0001, "y < 0: down, % of the bottom limit")

func _test_stepping() -> void:
	var h := _head()
	h.set_angles(Vector2(-deg_to_rad(27), 0))    # 27 deg left = frame 4.5 of TurnHeadL
	check(h.slot_state(GK3HeadTurn.SLOT_YAW).anim == "L" and h.slot_state(GK3HeadTurn.SLOT_YAW).goal == 4, "frames truncate: %s" % [h.slot_state(0)])
	h.advance(0.05)
	check(h.slot_state(0).frame == 0, "less than a frame time: no step")
	h.advance(0.02)
	check(h.slot_state(0).frame == 1 and h.dirty, "one frame per 1/15 s")
	h.advance(0.14)
	check(h.slot_state(0).frame == 3, "two more frames")
	h.advance(1.0)
	check(h.slot_state(0).frame == 4 and h.is_settled(), "stops at the goal")
	var cur := h.current_angles()
	check(absf(cur.x + 4.0 / h.frames_per_radian.L) < 0.0001, "current angle from the frame: %s" % cur)
	h.center()
	h.advance(1.0)
	check(h.is_centered() and h.slot_state(0).anim == "", "back to center")

func _test_switch_sides() -> void:
	var h := _head()
	h.set_angles(Vector2(-deg_to_rad(30), 0))
	h.advance(1.0)
	h.set_angles(Vector2(deg_to_rad(20), 0))    # right: TurnHeadL goes back to 0 first
	check(h.slot_state(0).anim == "L" and h.slot_state(0).goal == 0, "returns on the current anim first")
	h.advance(1.0)
	check(h.slot_state(0).anim == "R", "then switches anims: %s" % [h.slot_state(0)])
	h.advance(1.0)
	check(h.slot_state(0).frame == int(deg_to_rad(20) * h.frames_per_radian.R), "and turns right")

func _test_out_of_range() -> void:
	var h := _head()
	h.set_angles(Vector2(deg_to_rad(50), -deg_to_rad(10)))    # past the 40 deg right limit
	check(h.slot_state(0).goal == 0 and h.slot_state(1).goal == 0, "yaw past the limit centers both axes")
	h.set_angles(Vector2(deg_to_rad(10), -deg_to_rad(10)))
	check(h.slot_state(1).anim == "UP" and h.slot_state(1).goal == int(deg_to_rad(10) * h.frames_per_radian.UP), "pitch up")
	h.set_angles(Vector2(0, deg_to_rad(25)))    # past the 20 deg down limit
	check(h.slot_state(1).goal == 0, "pitch past its limit: 0")

func _test_deltas() -> void:
	var h := _head()
	check(h.mesh_deltas().is_empty(), "no delta at frame 0")
	h.set_angles(Vector2(-h.limits.x, 0))
	h.advance(5.0)
	var deltas := h.mesh_deltas()
	check(deltas.size() == 1 and deltas.has(HEAD), "only meshes the anim moves")
	# Frame 0 transform * delta = the anim's own transform at that frame.
	var anim := _anim(Vector3.UP, 60.0, 11)
	var frame: int = h.slot_state(0).frame
	var f0: Transform3D = anim.sample_transform(0, HEAD)
	var fk: Transform3D = anim.sample_transform(frame, HEAD)
	check((f0 * (deltas[HEAD] as Transform3D)).is_equal_approx(fk), "mesh-local delta reproduces the frame")
	# The delta rotates about the mesh origin: it keeps a body anim's head position.
	var other_pose := Transform3D(Basis(Vector3.RIGHT, 0.2), Vector3(5, 50, 3))
	check(((other_pose * (deltas[HEAD] as Transform3D)).origin - other_pose.origin).length() < 0.0001, "pivot stays at the mesh origin")
	var rig := GK3ModelRig.new()
	rig.meshes = [{ "transform": Transform3D.IDENTITY, "submeshes": [] }]
	rig.dirty = false
	rig.set_mesh_deltas(deltas)
	check(rig.dirty and rig.mesh_deltas == deltas, "rig takes the deltas")

func _test_track() -> void:
	var h := _head()
	# Straight ahead, slightly right: fits; the head turns toward it.
	check(h.track(Vector3(10, 0, 100), false, false), "ahead fits")
	check(absf(h.target.x - atan2(10.0, 100.0)) < 0.0001, "yaw = atan2(x, z)")
	# Above: negative pitch (up), clamped to the comfortable top.
	h.track(Vector3(0, 100, 100), false, false)
	check(absf(h.target.y + h.comfortable.y) < 0.0001, "up, clamped to comfortable: %s" % h.target)
	h.track(Vector3(0, 100, 100), true, false)
	check(absf(h.target.y + h.limits.y) < 0.0001, "quick: full limits")
	# Behind to the left: doesn't fit; without a body turn the yaw isn't clamped (head centers).
	check(not h.track(Vector3(-100, 0, -10), false, false), "behind doesn't fit")
	check(h.slot_state(0).goal == 0, "unclamped yaw past the limit -> center")
	h.track(Vector3(-100, 0, -10), false, true)
	check(absf(h.target.x + h.comfortable.x) < 0.0001, "with a body turn the yaw is clamped")

func _test_components() -> void:
	var c := GK3HeadTurn.parse_components("he")
	check(c.head and c.eyes and not c.body and c.valid, "he")
	c = GK3HeadTurn.parse_components("A")
	check(c.head and c.eyes, "a = eyes + head")
	c = GK3HeadTurn.parse_components("bx h")
	check(c.body and not c.head and not c.valid, "parsing stops at a bad character")

func _test_body_turn() -> void:
	var pos := Vector3(10, 0, 10)
	# Target straight ahead (heading 0 = +z): no turn.
	check(GK3HeadTurn.body_turn_heading(pos, 0.0, Vector3(10, 50, 100)) == null, "ahead: no body turn")
	# 5 degrees off: within the 6 degree threshold.
	var five := Vector3(sin(deg_to_rad(5)), 0, cos(deg_to_rad(5))) * 100.0
	check(GK3HeadTurn.body_turn_heading(pos, 0.0, pos + five) == null, "5 degrees: no turn")
	var seven := Vector3(sin(deg_to_rad(7)), 0, cos(deg_to_rad(7))) * 100.0
	var h: Variant = GK3HeadTurn.body_turn_heading(pos, 0.0, pos + seven)
	check(h != null and absf(float(h) - deg_to_rad(7)) < 0.0001, "7 degrees: turn to the target heading")
	# Behind, across the +-pi wrap: heading 170 degrees, target at -170.
	var t := pos + Vector3(sin(deg_to_rad(-170)), 0, cos(deg_to_rad(-170))) * 100.0
	h = GK3HeadTurn.body_turn_heading(pos, deg_to_rad(170), t)
	check(h != null and absf(wrapf(float(h) - deg_to_rad(-170), -PI, PI)) < 0.0001, "20 degrees across the wrap: turn")
	check(GK3HeadTurn.body_turn_heading(pos, deg_to_rad(177), pos + Vector3(sin(deg_to_rad(-178)), 0, cos(deg_to_rad(-178))) * 100.0) == null, "5 degrees across the wrap: no turn")
	check(GK3HeadTurn.body_turn_heading(pos, 0.0, pos + Vector3(0, 30, 0)) == null, "target straight above: no heading")
