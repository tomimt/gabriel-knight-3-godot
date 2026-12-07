class_name GK3FaceEyes
extends RefCounted

# GK3FaceEyes: the eyes drawn into an actor's face texture (FACES.TXT). Evidence
# (GK3.exe; analysis doc "Face eyes"):
#
#   FUN_0040d5dd  [Eyes] table: <bitmap> = AxB [, DownSampleOnly]. A and B are the
#                 subpixel counts; without DownSampleOnly the bitmap is upsampled
#                 first. Every shipped eye is 4x4, DownSampleOnly (100x104).
#   FUN_004b1e85  builds the subpixel grid: cell size = (W/A - 1) x (H/B - 1)
#                 (24x25); cell (sx, sy) is the bitmap region of (cell w * A) x
#                 (cell h * B) pixels that starts at (A-1-sx, B-1-sy), box-filtered
#                 down by A x B (two 2:1 passes for 4x4). A higher cell index
#                 samples further left/up, so the eye moves right/down.
#   FUN_00454196  face eye keys: Left/Right Eye Name, Left/Right Eye Offset, Left/Right
#                 Eye Bias (not inherited); Max Look Distance, Max Jitter Distance,
#                 Eye (Short) Field Of View, Eye Separation, Head Radius, Head Center
#                 Offset, Jitter Frequency (inherited from [DEFAULT]; built-in jitter
#                 frequency 1000,4000).
#   FUN_004546a2  Eyelids Name (default <face>_EYELIDS), Eyelids Offset, Eyelids
#                 Alpha Channel, Blink Frequency (inherited; built-in 5000,12000),
#                 Blink Anims.
#   FUN_0040d251  eye position = Eye Bias + look offset clamped to +-Max Look Distance.
#   FUN_0040dbe6  pixel = truncate(position, minus 0.999 when negative); subpixel =
#                 truncate((position - pixel) * A) (B for y).
#   FUN_0040dd11  the jitter (whole subpixels) is added with carry into the pixel;
#                 the cell is drawn at Eye Offset + pixel.
#   FUN_0040c94b  EyeJitter: x = trunc(rand * (2 * max + 1)) - max (y alike).
#   FUN_0040c926  Enable/DisableEyeJitter; disabling also zeroes the jitter.
#   FUN_0040d955  each jitter interval (FUN_00410f89: min + rand * (max - min) ms)
#                 rolls a new jitter unless disabled.
#   FUN_0040ca3d  Glance(percentX, percentY, ms): look = -percent * Max Look
#                 Distance / 100 for both eyes, as a timed face action.
#
# 3D look targets (Lookit 'e'):
#   FUN_0040c274  eye centers in the head frame: (-+Eye Separation / 2, 0,
#                 sqrt(Head Radius^2 - (Eye Separation / 2)^2)).
#   FUN_0040c4ff  per eye angles to a head-frame target (FUN_00540d40 / FUN_00540db0):
#                 yaw = atan2(dx, dz), pitch = atan2(dy, dz) with |dz| at least
#                 1.5 * Head Radius; yaw within +-pi/2 (both eyes follow the left
#                 one's clamp), pitch folded into +-pi/2.
#   FUN_0040c3bb  the eyes alone reach a target when both eyes' angles are within
#                 +-FOV/2 (Eye Field Of View, or Eye Short Field Of View for a non-quick
#                 look that may turn the head).
#   FUN_0040c642  angles -> look: a = FOV/2 - angle, clamped to 0..FOV; look =
#                 a * Max Look / (FOV/2) - Max Look (= -angle / (FOV/2) * Max Look);
#                 reached when either eye's yaw needed no clamp; left/right swapped.
#   FUN_0040dec3  each frame: the look for the target, centered when not reached.

# FACES.TXT keys a face copies from [DEFAULT] when it doesn't set them.
const INHERITED := ["max look distance", "max jitter distance", "eye field of view",
	"eye short field of view", "eye separation", "head radius", "head center offset",
	"jitter frequency", "blink frequency"]
const BUILT_IN := { "jitter frequency": "1000,4000", "blink frequency": "5000,12000" }


# Parses FACES.TXT into { SECTION: { lower key: value } }.
static func parse_faces(text: String) -> Dictionary:
	var faces := {}
	var section := ""
	for raw in text.split("\n"):
		var line := raw.strip_edges()
		var comment := line.find("//")
		if comment >= 0:
			line = line.substr(0, comment).strip_edges()
		if line.begins_with("["):
			section = line.substr(1, line.find("]") - 1).strip_edges().to_upper()
			faces[section] = {}
		elif section != "" and line.find("=") > 0:
			faces[section][line.substr(0, line.find("=")).strip_edges().to_lower()] = line.substr(line.find("=") + 1).strip_edges()
	return faces

# A face's config with the inherited [DEFAULT] keys (and the exe's built-ins) filled in.
static func resolve(faces: Dictionary, face_id: String) -> Dictionary:
	var own: Dictionary = faces.get(face_id.to_upper(), {})
	if own.is_empty():
		return {}
	var config := own.duplicate()
	var defaults: Dictionary = faces.get("DEFAULT", {})
	for key: String in INHERITED:
		if not config.has(key):
			if defaults.has(key):
				config[key] = defaults[key]
			elif BUILT_IN.has(key):
				config[key] = BUILT_IN[key]
	return config

# [Eyes] entry for a bitmap: { a, b, downsample_only }; 4x4 DownSampleOnly if absent.
static func eye_format(faces: Dictionary, bitmap: String) -> Dictionary:
	var eyes: Dictionary = faces.get("EYES", {})
	var text := str(eyes.get(bitmap.get_basename().to_lower(), "4x4, DownSampleOnly"))
	var parts := text.split(",")
	var size := parts[0].strip_edges().to_lower().split("x")
	return {
		"a": maxi(1, size[0].to_int()) if size.size() > 0 else 4,
		"b": maxi(1, size[1].to_int()) if size.size() > 1 else 4,
		"downsample_only": parts.size() > 1 and parts[1].strip_edges().nocasecmp_to("DownSampleOnly") == 0,
	}

static func vec2(config: Dictionary, key: String) -> Vector2:
	var parts := str(config.get(key, "0,0")).split(",")
	return Vector2(parts[0].strip_edges().to_float(), parts[1].strip_edges().to_float() if parts.size() > 1 else 0.0)


# ---- Subpixel grid (FUN_004b1e85) ----

# Returns { cells: Array[Image] (index sy * a + sx), w, h, a, b } or {}.
static func build_grid(src: Image, a: int, b: int, downsample_only: bool) -> Dictionary:
	if src == null or src.is_empty():
		return {}
	var image := src.duplicate() as Image
	image.convert(Image.FORMAT_RGBA8)
	if a == 1 and b == 1:
		return { "cells": [image], "w": image.get_width(), "h": image.get_height(), "a": 1, "b": 1 }
	if not downsample_only:
		image.resize(image.get_width() * a, image.get_height() * b, Image.INTERPOLATE_NEAREST)
	var w := image.get_width() / a - 1
	var h := image.get_height() / b - 1
	if w <= 0 or h <= 0:
		return {}
	var cells: Array = []
	for sy in b:
		for sx in a:
			var cell := Image.create(w, h, false, Image.FORMAT_RGBA8)
			var ox := a - 1 - sx
			var oy := b - 1 - sy
			for y in h:
				for x in w:
					var sum := Color(0, 0, 0, 0)
					for j in b:
						for i in a:
							sum += image.get_pixel(ox + x * a + i, oy + y * b + j)
					cell.set_pixel(x, y, sum / float(a * b))
			cells.append(cell)
	return { "cells": cells, "w": w, "h": h, "a": a, "b": b }


# ---- Placement ----

# FUN_0040d251: bias + look clamped to +-max_look.
static func eye_position(bias: Vector2, look: Vector2, max_look: Vector2) -> Vector2:
	return bias + Vector2(clampf(look.x, -max_look.x, max_look.x), clampf(look.y, -max_look.y, max_look.y))

# FUN_0040dbe6 + FUN_0040dd11: { pixel: Vector2i, cell: Vector2i } for a position
# (pixels) and a jitter (subpixels).
static func place(position: Vector2, jitter: Vector2i, a: int, b: int) -> Dictionary:
	var px := _pixel(position.x)
	var py := _pixel(position.y)
	var sx := int((position.x - px) * a)
	var sy := int((position.y - py) * b)
	sx += jitter.x
	sy += jitter.y
	while sx < 0:
		sx += a
		px -= 1
	while sx >= a:
		sx -= a
		px += 1
	while sy < 0:
		sy += b
		py -= 1
	while sy >= b:
		sy -= b
		py += 1
	return { "pixel": Vector2i(px, py), "cell": Vector2i(sx, sy) }

static func _pixel(v: float) -> int:
	return int(v - 0.999) if v < 0.0 else int(v)

# FUN_0040c94b.
static func roll_jitter(max_jitter: Vector2, rng: RandomNumberGenerator) -> Vector2i:
	var mx := int(max_jitter.x)
	var my := int(max_jitter.y)
	return Vector2i(int(rng.randf() * (2 * mx + 1)) - mx, int(rng.randf() * (2 * my + 1)) - my)

# FUN_00410f89: seconds to the next jitter.
static func roll_jitter_interval(frequency: Vector2, rng: RandomNumberGenerator) -> float:
	return (frequency.x + int(rng.randf() * maxf(frequency.y - frequency.x, 0.0))) / 1000.0

# Base eyelids with the Eyelids Alpha Channel (white = lid, black = eye shows).
static func apply_alpha(eyelids: Image, alpha: Image) -> Image:
	var out := eyelids.duplicate() as Image
	out.convert(Image.FORMAT_RGBA8)
	if alpha == null:
		return out
	for y in mini(out.get_height(), alpha.get_height()):
		for x in mini(out.get_width(), alpha.get_width()):
			var c := out.get_pixel(x, y)
			c.a *= alpha.get_pixel(x, y).get_luminance()
			out.set_pixel(x, y, c)
	return out


# The eye opening of the base eyelids: the Eyelids Alpha Channel inverted (black =
# the eye shows -> opaque). Eye cells are only drawn through it: the eye bitmaps
# carry a dark socket border (100x104 -> 24x25 cells, larger than the eyelid ring
# and partly outside the eyelids rect) that must not reach the face. All 32 faces
# with eyes in FACES.TXT have an alpha channel. The exe draws the eyes as face
# layers (+0x10c / +0x170, FUN_0040dd11) with the eyelids blend spec
# (FUN_004618eb: Function, Source/Destination Opacity, Alpha Channel); the
# compositor's masking itself wasn't traced. This reproduces the original look:
# moving eyes inside the opening, the painted face everywhere else.
static func eye_opening(alpha: Image) -> Image:
	if alpha == null or alpha.is_empty():
		return null
	var mask := Image.create(alpha.get_width(), alpha.get_height(), false, Image.FORMAT_L8)
	for y in alpha.get_height():
		for x in alpha.get_width():
			var v := 1.0 - alpha.get_pixel(x, y).get_luminance()
			mask.set_pixel(x, y, Color(v, v, v))
	return mask

# Copy of `cell` with alpha from the opening mask; `cell_at` / `mask_at` are face
# texture positions. Pixels outside the mask are transparent.
static func masked_cell(cell: Image, cell_at: Vector2i, mask: Image, mask_at: Vector2i) -> Image:
	var out := cell.duplicate() as Image
	out.convert(Image.FORMAT_RGBA8)
	for y in out.get_height():
		for x in out.get_width():
			var m := Vector2i(x, y) + cell_at - mask_at
			var a := 0.0
			if m.x >= 0 and m.y >= 0 and m.x < mask.get_width() and m.y < mask.get_height():
				a = mask.get_pixel(m.x, m.y).r
			var c := out.get_pixel(x, y)
			c.a *= a
			out.set_pixel(x, y, c)
	return out


# ---- 3D look targets ----

# FUN_0040c274: [left, right] eye centers in the head frame (x right, y up, z forward).
static func eye_centers(separation: float, head_radius: float) -> Array:
	var half := separation * 0.5
	var z := sqrt(maxf(head_radius * head_radius - half * half, 0.0))
	return [Vector3(-half, 0.0, z), Vector3(half, 0.0, z)]

# FUN_0040c4ff: [left, right] (yaw, pitch) from each eye to `target` (head frame).
static func eye_angles(target: Vector3, centers: Array, head_radius: float) -> Array:
	var min_z := head_radius * 1.5
	var out := []
	for c: Vector3 in centers:
		var dz := target.z - c.z
		if dz >= 0.0 and dz < min_z:
			dz = min_z
		elif dz < 0.0 and dz > -min_z:
			dz = -min_z
		var pitch := -atan2(-(target.y - c.y), dz)
		if pitch > PI / 2.0:
			pitch = PI - pitch
		elif pitch < -PI / 2.0:
			pitch = -PI - pitch
		out.append(Vector2(atan2(target.x - c.x, dz), pitch))
	var left: Vector2 = out[0]
	var bound := 0.0
	if left.x < -PI / 2.0:
		bound = -PI / 2.0
	elif left.x > PI / 2.0:
		bound = PI / 2.0
	if bound != 0.0:
		out[0] = Vector2(bound, (out[0] as Vector2).y)
		out[1] = Vector2(bound, (out[1] as Vector2).y)
	return out

# FUN_0040c3bb: both eyes within +-fov/2 (radians) on both axes.
static func eyes_reach(angles: Array, fov: Vector2) -> bool:
	for a: Vector2 in angles:
		if absf(a.x) > fov.x * 0.5 or absf(a.y) > fov.y * 0.5:
			return false
	return true

# FUN_0040c642 / FUN_0040c8eb: { left: Vector2, right: Vector2, reached: bool } looks
# (pixels) for the eye angles; fov in radians, max_look in pixels.
static func look_for_angles(angles: Array, fov: Vector2, max_look: Vector2) -> Dictionary:
	var half := fov * 0.5
	var looks := []
	var reached := false
	for a: Vector2 in angles:
		var x := wrapf(half.x - a.x, -PI, PI)
		var y := wrapf(half.y - a.y, -PI, PI)
		if x >= 0.0 and x <= fov.x:
			reached = true
		x = clampf(x, 0.0, fov.x)
		y = clampf(y, 0.0, fov.y)
		looks.append(Vector2(x * max_look.x / half.x - max_look.x if half.x > 0.0 else 0.0,
			y * max_look.y / half.y - max_look.y if half.y > 0.0 else 0.0))
	return { "left": looks[1], "right": looks[0], "reached": reached }

# Degrees "x,y" config value -> radians.
static func fov_radians(config: Dictionary, key: String, fallback: Vector2) -> Vector2:
	if not config.has(key):
		return fallback
	var v := vec2(config, key)
	return Vector2(deg_to_rad(v.x), deg_to_rad(v.y))
