class_name GK3SkyboxMask
extends RefCounted

# Skybox hit tests (gengine Skybox::Raycast + Scene::Raycast). A skybox face
# may have a palettized "<face texture>_MASK" bitmap; a click that hits nothing
# else reads the palette index under the pointer on that face, and the SIF
# model "skybox_<index>" (type=hittest) gives its noun. E.g. CD1's lookout:
# skybox_254 = ORANGE_ROCK, which is where the binoculars are used.
#
# The face/UV mapping here must match shaders/gk3_skybox.gdshader exactly, so
# a click lands on the pixel that is drawn there.

# Cubemap face key (as in the shader) -> { width, height, indices } (row 0 = top).
var faces := {}
var azimuth := 0.0    # radians (SCN [Skybox] Azimuth)
var flip_x := -1.0    # -1 when scene geometry is mirrored on X (interpreter FLIP_SCENE_GEOMETRY_X)

func is_empty() -> bool:
	return faces.is_empty()

# An uncompressed 8-bit Windows BMP -> { width, height, indices } with row 0 at
# the top, or {} if it isn't one (the shipped masks are all 8-bit BI_RGB).
static func decode_bmp8_indices(data: PackedByteArray) -> Dictionary:
	if data.size() < 54 or data[0] != 0x42 or data[1] != 0x4D:
		return {}
	var pixel_offset := data.decode_u32(10)
	var width := data.decode_s32(18)
	var height := data.decode_s32(22)
	var bpp := data.decode_u16(28)
	var compression := data.decode_u32(30)
	if bpp != 8 or compression != 0 or width <= 0 or height == 0:
		return {}
	var bottom_up := height > 0
	height = absi(height)
	var row_size := (width + 3) & ~3
	if pixel_offset + row_size * height > data.size():
		return {}
	var indices := PackedByteArray()
	indices.resize(width * height)
	for y in height:
		var src := pixel_offset + (height - 1 - y if bottom_up else y) * row_size
		for x in width:
			indices[y * width + x] = data[src + x]
	return { "width": width, "height": height, "indices": indices }

# The interpreter rotates the up/down face images counter-clockwise before the
# shader samples them; the masks get the same turn.
static func rotate_counterclockwise(mask: Dictionary) -> Dictionary:
	var w: int = mask.width
	var h: int = mask.height
	var src: PackedByteArray = mask.indices
	var out := PackedByteArray()
	out.resize(w * h)
	# Rotated image is h wide, w tall: rotated(y, w - 1 - x) = source(x, y).
	for y in h:
		for x in w:
			out[(w - 1 - x) * h + y] = src[y * w + x]
	return { "width": h, "height": w, "indices": out }

# Palette index under a Godot world-space view direction, 0 if none
# (no mask on that face, or an unimportant part of it).
func palette_index(direction: Vector3) -> int:
	if faces.is_empty() or direction.length_squared() == 0.0:
		return 0
	var w := Vector3(direction.x * flip_x, direction.y, direction.z)
	var c := cos(azimuth)
	var s := sin(azimuth)
	var d := Vector3(c * w.x - s * w.z, w.y, s * w.x + c * w.z)
	var a := d.abs()
	var key := ""
	var uv := Vector2.ZERO
	if a.x >= a.y and a.x >= a.z:
		key = "pos_x" if d.x > 0.0 else "neg_x"
		uv = (Vector2(-d.z, -d.y) if d.x > 0.0 else Vector2(d.z, -d.y)) / a.x
	elif a.y >= a.z:
		key = "pos_y" if d.y > 0.0 else "neg_y"
		uv = (Vector2(d.x, d.z) if d.y > 0.0 else Vector2(d.x, -d.z)) / a.y
	else:
		key = "pos_z" if d.z > 0.0 else "neg_z"
		uv = (Vector2(d.x, -d.y) if d.z > 0.0 else Vector2(-d.x, -d.y)) / a.z
	var mask: Dictionary = faces.get(key, {})
	if mask.is_empty():
		return 0
	uv = uv * 0.5 + Vector2(0.5, 0.5)
	var px := clampi(int(uv.x * mask.width), 0, mask.width - 1)
	var py := clampi(int(uv.y * mask.height), 0, mask.height - 1)
	return (mask.indices as PackedByteArray)[py * mask.width + px]
