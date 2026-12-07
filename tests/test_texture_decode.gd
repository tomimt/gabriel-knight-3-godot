extends SceneTree

# asset_loader.decode_gk3_texture: RGB565 decode, the magenta transparency key,
# and the key-colour fill (no magenta left under transparent pixels, wrapping at
# the borders). Synthetic data.

var _checks := 0
var _failures := 0

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: ", label)

# A GK3 compact texture: 0x3136 0x4D6E, height, width, RGB565 rows (odd widths
# padded by 2 bytes).
func _texture(width: int, height: int, pixels: Array) -> PackedByteArray:
	var data := PackedByteArray()
	for v in [0x3136, 0x4D6E, height, width]:
		data.append(v & 0xFF)
		data.append(v >> 8)
	for y in height:
		for x in width:
			var p: int = pixels[y * width + x]
			data.append(p & 0xFF)
			data.append(p >> 8)
		if width & 1:
			data.append_array(PackedByteArray([0, 0]))
	return data

func _is_magenta(c: Color) -> bool:
	return c.r > 0.78 and c.g < 0.4 and c.b > 0.78

func _init() -> void:
	var loader = load("res://scripts/asset_loader.gd").new()
	const KEY := 0xF81F    # magenta
	const GREEN := 0x07E0
	const RED := 0xF800

	# 5x4: one green column at x=0, the rest keyed.
	var pixels := []
	for y in 4:
		for x in 5:
			pixels.append(GREEN if x == 0 else KEY)
	var image: Image = loader.decode_gk3_texture(_texture(5, 4, pixels))
	_check(image != null and image.get_width() == 5 and image.get_height() == 4, "decodes 5x4 (odd width padding)")
	_check(is_equal_approx(image.get_pixel(0, 0).a, 1.0) and image.get_pixel(0, 0).g > 0.99, "opaque green kept")
	var no_magenta := true
	var all_keyed_transparent := true
	for y in 4:
		for x in range(1, 5):
			var c := image.get_pixel(x, y)
			if c.a != 0.0:
				all_keyed_transparent = false
			if _is_magenta(c):
				no_magenta = false
	_check(all_keyed_transparent, "magenta pixels transparent")
	_check(no_magenta, "no magenta left under transparent pixels (interior too)")
	_check(image.get_pixel(2, 1).g > 0.99, "interior keyed pixel takes the nearest opaque colour")
	_check(image.get_pixel(4, 2).g > 0.99, "wraps: x=4 neighbours x=0 across the border")

	# Two colours: a keyed pixel between them averages its filled neighbours.
	image = loader.decode_gk3_texture(_texture(3, 1, [RED, KEY, GREEN]))
	var mid := image.get_pixel(1, 0)
	_check(mid.a == 0.0 and mid.r > 0.45 and mid.g > 0.45 and mid.b < 0.05, "average of red and green")

	# All keyed: black, transparent.
	image = loader.decode_gk3_texture(_texture(2, 2, [KEY, KEY, KEY, KEY]))
	var c0 := image.get_pixel(1, 1)
	_check(c0.a == 0.0 and c0.r == 0.0 and c0.g == 0.0 and c0.b == 0.0, "all keyed -> black")

	# No keyed pixels: unchanged.
	image = loader.decode_gk3_texture(_texture(2, 1, [RED, GREEN]))
	_check(image.get_pixel(0, 0).r > 0.99 and image.get_pixel(1, 0).g > 0.99 and image.get_pixel(1, 0).a == 1.0, "opaque texture unchanged")
	loader.free()

	print("texture decode tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)
