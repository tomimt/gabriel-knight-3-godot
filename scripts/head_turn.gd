class_name GK3HeadTurn
extends RefCounted

# GK3HeadTurn: an actor's head turning (TurnHead, Lookit*). GK3 turns a head by
# posing it from four per-model animations, <model>TurnHeadL/R/Up/Down: the head
# mesh's transform at frame k relative to frame 0 is layered onto the mesh, on
# top of whatever the body animation does. Evidence (GK3.exe; analysis doc
# "Head turning"):
#
#   FUN_004b438e  HeadTurn object ("HeadTurn", vtable 0x67b430).
#   FUN_004b4554  init: loads <model>TurnHeadL/R/Up/Down; each anim's angle is the
#                 head mesh's rotation from frame 0 to its last frame (FUN_004a39d7 /
#                 FUN_004a3a4f, at most pi/2). Limits = CHARACTERS.TXT HeadFOV (left,
#                 top, right, bottom), cut to the anim angles; comfortable limits =
#                 HeadComfortableFOV (default 0.75 * HeadFOV, FUN_00454bc8), cut to the
#                 limits. Frames per radian = (frames - 1) / anim angle.
#   FUN_004a3ddb  per mesh and frame: delta = frame_k * inverse(frame_0) (row vectors),
#                 i.e. a mesh-local delta applied before the mesh transform.
#   FUN_004b4c97  TurnHead: yaw = x% of the right/left limit, pitch = -y% of the
#                 top/bottom limit (positive y looks up).
#   FUN_004b5684  set fixed angles; FUN_004b4e93 back to center.
#   FUN_004b56f6  angles -> frames: yaw < 0 uses TurnHeadL, > 0 TurnHeadR; pitch < 0
#                 TurnHeadUp, > 0 TurnHeadDown. A yaw outside the limits puts both
#                 axes back to frame 0 (pitch is only used when the yaw fits).
#   FUN_004b555c / FUN_004b55f0  per axis: switching between the two anims of an
#                 axis first returns the current one to frame 0.
#   FUN_004a3b9b  the current frame steps toward the target frame, one frame per
#                 frame time of the anim (no jump).
#   FUN_004b596f  current angles = frame / frames per radian.
#   FUN_004b4b17  does (current + relative) yaw fit the limits.

const SLOT_YAW := 0
const SLOT_PITCH := 1
const ANIMS := ["L", "R", "UP", "DOWN"]

var ok := false
var fps := 15
# Radians, all positive: left, top, right, bottom.
var limits := Vector4.ZERO
var comfortable := Vector4.ZERO
var anim_angles := { "L": 0.0, "R": 0.0, "UP": 0.0, "DOWN": 0.0 }
var frames_per_radian := { "L": 0.0, "R": 0.0, "UP": 0.0, "DOWN": 0.0 }
# anim -> { frames: int, deltas: { mesh index: Array[Transform3D] (per frame) } }
var _anims := {}
# Target angles (radians): yaw > 0 = right, pitch > 0 = down.
var target := Vector2.ZERO
# Per slot: { anim: "" | "L"/"R" | "UP"/"DOWN", frame: int, goal: int, ms: float, want: int (signed frames) }
var _slots := [
	{ "anim": "", "frame": 0, "goal": 0, "ms": 0.0, "want": 0 },
	{ "anim": "", "frame": 0, "goal": 0, "ms": 0.0, "want": 0 },
]
var dirty := false


# CHARACTERS.TXT "l,t,r,b" (degrees) -> Vector4, or null when absent.
static func parse_rect(text: String) -> Variant:
	var parts := text.split(",")
	if text.strip_edges() == "" or parts.size() < 4:
		return null
	return Vector4(parts[0].to_float(), parts[1].to_float(), parts[2].to_float(), parts[3].to_float())

# HeadComfortableFOV default: CRect(0.75 * HeadFOV) (integer degrees; FUN_00454bc8).
static func default_comfortable(head_fov: Vector4) -> Vector4:
	return Vector4(int(0.75 * head_fov.x), int(0.75 * head_fov.y), int(0.75 * head_fov.z), int(0.75 * head_fov.w))

# anims: { "L"/"R"/"UP"/"DOWN": GK3VertexAnimation }; fov / comfortable_fov in degrees.
func setup(anims: Dictionary, head_fov: Vector4, comfortable_fov: Variant = null, frames_per_second := 15) -> bool:
	fps = maxi(frames_per_second, 1)
	ok = false
	for key: String in ANIMS:
		var anim: GK3VertexAnimation = anims.get(key)
		if anim == null or anim.frame_count < 2:
			return false
		var entry := { "frames": anim.frame_count, "deltas": {} }
		var angle := 0.0
		for m in anim.mesh_count:
			var f0: Variant = anim.sample_transform(0, m)
			if f0 == null:
				continue
			var inv := (f0 as Transform3D).affine_inverse()
			var per_frame: Array[Transform3D] = []
			for k in anim.frame_count:
				var fk: Variant = anim.sample_transform(k, m)
				per_frame.append(inv * (fk as Transform3D) if fk != null else Transform3D.IDENTITY)
			entry.deltas[m] = per_frame
			angle = maxf(angle, absf(per_frame[anim.frame_count - 1].basis.get_rotation_quaternion().get_angle()))
		if entry.deltas.is_empty() or angle < 0.000001:
			return false
		_anims[key] = entry
		anim_angles[key] = minf(angle, PI / 2.0)
	var fov := Vector4(deg_to_rad(head_fov.x), deg_to_rad(head_fov.y), deg_to_rad(head_fov.z), deg_to_rad(head_fov.w))
	limits = Vector4(minf(fov.x, anim_angles.L), minf(fov.y, anim_angles.UP), minf(fov.z, anim_angles.R), minf(fov.w, anim_angles.DOWN))
	var comfy_deg: Vector4 = comfortable_fov if comfortable_fov is Vector4 else default_comfortable(head_fov)
	var comfy := Vector4(deg_to_rad(comfy_deg.x), deg_to_rad(comfy_deg.y), deg_to_rad(comfy_deg.z), deg_to_rad(comfy_deg.w))
	comfortable = Vector4(minf(comfy.x, limits.x), minf(comfy.y, limits.y), minf(comfy.z, limits.z), minf(comfy.w, limits.w))
	for key: String in ANIMS:
		frames_per_radian[key] = float(int(_anims[key].frames) - 1) / float(anim_angles[key])
	ok = true
	return true

# FUN_004b4c97: TurnHead percents (-100..100) -> target angles.
func turn_head_angles(percent_x: int, percent_y: int) -> Vector2:
	var yaw := percent_x * limits.z * 0.01 if percent_x > 0 else percent_x * limits.x * 0.01
	var pitch := -percent_y * limits.y * 0.01 if percent_y > 0 else -percent_y * limits.w * 0.01
	return Vector2(yaw, pitch)

# FUN_004b5684: fixed angles.
func set_angles(angles: Vector2) -> void:
	target = angles
	_map_angles()

# FUN_004b4e93: back to center.
func center() -> void:
	target = Vector2.ZERO
	_map_angles()

# FUN_004b56f6.
func _map_angles() -> void:
	var yaw_frames := 0
	var pitch_frames := 0
	var fits := false
	if absf(target.x) < 0.000001:
		fits = true
	elif target.x < 0.0:
		if -limits.x <= target.x:
			yaw_frames = int(target.x * frames_per_radian.L)
			fits = true
	elif target.x <= limits.z:
		yaw_frames = int(target.x * frames_per_radian.R)
		fits = true
	if fits:
		if target.y < -0.000001 and -limits.y <= target.y:
			pitch_frames = int(target.y * frames_per_radian.UP)
		elif target.y > 0.000001 and target.y <= limits.w:
			pitch_frames = int(target.y * frames_per_radian.DOWN)
	_slots[SLOT_YAW].want = yaw_frames
	_slots[SLOT_PITCH].want = pitch_frames
	_apply_want(SLOT_YAW)
	_apply_want(SLOT_PITCH)

# FUN_004b555c / FUN_004b55f0: negative = L / UP, positive = R / DOWN.
func _apply_want(slot_index: int) -> void:
	var slot: Dictionary = _slots[slot_index]
	var want: int = slot.want
	var neg := "L" if slot_index == SLOT_YAW else "UP"
	var pos := "R" if slot_index == SLOT_YAW else "DOWN"
	var needed := "" if want == 0 else (neg if want < 0 else pos)
	if slot.anim != "" and int(slot.frame) > 0 and needed != slot.anim:
		slot.goal = 0     # back to center on the current anim first
		return
	if needed == "":
		slot.goal = 0
		if int(slot.frame) == 0:
			slot.anim = ""
		return
	if slot.anim != needed:
		slot.anim = needed
		slot.frame = 0
		slot.ms = 0.0
	slot.goal = clampi(absi(want), 0, int(_anims[needed].frames) - 1)

# FUN_004a3b9b: step each axis toward its goal at the anim frame rate.
func advance(delta: float) -> void:
	if not ok:
		return
	var frame_ms := 1000.0 / fps
	for i in _slots.size():
		var slot: Dictionary = _slots[i]
		var diff: int = int(slot.goal) - int(slot.frame)
		if diff == 0:
			slot.ms = 0.0
		else:
			slot.ms = float(slot.ms) + delta * 1000.0
			var steps := int(float(slot.ms) / frame_ms)
			if steps > 0:
				if steps < absi(diff):
					slot.frame = int(slot.frame) + (steps if diff > 0 else -steps)
					slot.ms = float(slot.ms) - steps * frame_ms
				else:
					slot.frame = slot.goal
					slot.ms = 0.0
				dirty = true
		# Arrived back at frame 0 with the other anim wanted: switch now.
		if int(slot.frame) == 0 and int(slot.goal) == 0 and int(slot.want) != 0:
			_apply_want(i)
		elif int(slot.frame) == 0 and int(slot.want) == 0 and slot.anim != "":
			slot.anim = ""

func is_centered() -> bool:
	return int(_slots[SLOT_YAW].frame) == 0 and int(_slots[SLOT_PITCH].frame) == 0

func is_settled() -> bool:
	return int(_slots[SLOT_YAW].frame) == int(_slots[SLOT_YAW].goal) and int(_slots[SLOT_PITCH].frame) == int(_slots[SLOT_PITCH].goal)

# FUN_004b596f: the head's current angles.
func current_angles() -> Vector2:
	var out := Vector2.ZERO
	var yaw: Dictionary = _slots[SLOT_YAW]
	if yaw.anim != "":
		out.x = int(yaw.frame) / float(frames_per_radian[yaw.anim]) * (-1.0 if yaw.anim == "L" else 1.0)
	var pitch: Dictionary = _slots[SLOT_PITCH]
	if pitch.anim != "":
		out.y = int(pitch.frame) / float(frames_per_radian[pitch.anim]) * (-1.0 if pitch.anim == "UP" else 1.0)
	return out

func slot_state(slot_index: int) -> Dictionary:
	return _slots[slot_index].duplicate()

# FUN_004b4b17: does current + relative yaw fit `rect` (limits or comfortable)?
func fits(relative: Vector2, rect: Vector4) -> bool:
	var yaw := target.x + relative.x
	return -rect.x <= yaw and yaw <= rect.z

# FUN_004b50e9: clamp absolute angles to `rect`; the yaw only when clamp_yaw.
func clamp_angles(angles: Vector2, rect: Vector4, clamp_yaw: bool) -> Vector2:
	var out := Vector2(angles.x, clampf(angles.y, -rect.y, rect.w))
	if clamp_yaw:
		out.x = clampf(angles.x, -rect.x, rect.z)
	return out

# Look body turn ('b' component; FUN_0041607b -> FUN_004163a9 -> FUN_0041d29c):
# the heading from the actor's floor position to the target, atan2(dx, dz)
# (FUN_0040aa92). The body turns in place (a walker request at its own position)
# when that is more than 6 degrees off its heading (0x3dd67750 = 0.1047 rad, stored
# to 0x6fd110 at 0x416070). Returns the new heading in radians, or null.
const BODY_TURN_THRESHOLD := 0.10471976

static func body_turn_heading(position: Vector3, heading: float, target: Vector3) -> Variant:
	var d := target - position
	if absf(d.x) < 0.0001 and absf(d.z) < 0.0001:
		return null
	var want := atan2(d.x, d.z)
	if absf(wrapf(want - heading, -PI, PI)) <= BODY_TURN_THRESHOLD:
		return null
	return want

# FUN_004a8df3: components spec -> { eyes, head, body, valid }. e/E eyes, h/H head,
# b/B body, a/A eyes and head; parsing stops at the first other character (the
# flags set so far stay).
static func parse_components(spec: String) -> Dictionary:
	var out := { "eyes": false, "head": false, "body": false, "valid": true }
	for c in spec:
		match c:
			"e", "E":
				out.eyes = true
			"h", "H":
				out.head = true
			"b", "B":
				out.body = true
			"a", "A":
				out.eyes = true
				out.head = true
			_:
				out.valid = false
				break
	return out

# FUN_0041607b (head part): one look update toward a target given in the body
# frame (from the head; x right, y up, z forward). Non-quick looks keep the head
# inside the comfortable limits, quick ones inside the full limits. The yaw is
# only clamped when the body may turn (else a target past the limits sends the
# head back to center, FUN_004b56f6). Returns whether the target fits.
func track(body_vector: Vector3, quick: bool, body_can_turn: bool) -> bool:
	var angles := Vector2(atan2(body_vector.x, body_vector.z), atan2(-body_vector.y, body_vector.z))
	var rect := limits if quick else comfortable
	var inside := fits(angles - target, rect)
	set_angles(clamp_angles(angles, rect, body_can_turn))
	return inside

# mesh index -> mesh-local delta (yaw anim, then pitch anim), for meshes posed.
func mesh_deltas() -> Dictionary:
	var out := {}
	for slot: Dictionary in _slots:
		if slot.anim == "" or int(slot.frame) == 0:
			continue
		var deltas: Dictionary = _anims[slot.anim].deltas
		for m: int in deltas:
			var d: Transform3D = (deltas[m] as Array)[int(slot.frame)]
			out[m] = (out[m] as Transform3D) * d if out.has(m) else d
	return out
