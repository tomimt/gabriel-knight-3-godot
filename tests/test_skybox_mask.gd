extends SceneTree

# Checks for scripts/skybox_mask.gd (gengine Skybox::Raycast) and the skybox
# hit tests in GK3SceneObjects (SIF "skybox_<palette index>" models, e.g. CD1's
# ORANGE_ROCK = skybox_254). Synthetic bitmaps.
# Run with: godot --headless --path <project> --script res://tests/test_skybox_mask.gd

var _checks := 0
var _failures := 0

func _init() -> void:
	_test_decode()
	_test_rotate()
	_test_palette_index()
	_test_scene_objects()
	print("skybox mask tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

# An 8-bit BI_RGB BMP, rows stored bottom-up and padded to 4 bytes.
# `rows` is top row first.
func _bmp8(width: int, rows: Array, top_down := false) -> PackedByteArray:
	var height := rows.size()
	var row_size := (width + 3) & ~3
	var pixel_offset := 54 + 256 * 4
	var data := PackedByteArray()
	data.resize(pixel_offset + row_size * height)
	data[0] = 0x42
	data[1] = 0x4D
	data.encode_u32(2, data.size())
	data.encode_u32(10, pixel_offset)
	data.encode_u32(14, 40)
	data.encode_s32(18, width)
	data.encode_s32(22, -height if top_down else height)
	data.encode_u16(26, 1)
	data.encode_u16(28, 8)
	data.encode_u32(30, 0)
	for y in height:
		var stored := y if top_down else height - 1 - y
		for x in width:
			data[pixel_offset + stored * row_size + x] = rows[y][x]
	return data

func _test_decode() -> void:
	var mask := GK3SkyboxMask.decode_bmp8_indices(_bmp8(3, [[1, 2, 3], [4, 5, 6]]))
	_check(mask.width == 3 and mask.height == 2, "size")
	_check(mask.indices == PackedByteArray([1, 2, 3, 4, 5, 6]), "bottom-up rows with padding -> top row first (got %s)" % [mask.indices])
	var td := GK3SkyboxMask.decode_bmp8_indices(_bmp8(3, [[1, 2, 3], [4, 5, 6]], true))
	_check(td.indices == PackedByteArray([1, 2, 3, 4, 5, 6]), "top-down BMP")
	var not_8bit := _bmp8(3, [[1, 2, 3]])
	not_8bit.encode_u16(28, 24)
	_check(GK3SkyboxMask.decode_bmp8_indices(not_8bit).is_empty(), "non-8-bit rejected")
	_check(GK3SkyboxMask.decode_bmp8_indices(PackedByteArray([1, 2, 3])).is_empty(), "garbage rejected")
	var truncated := _bmp8(3, [[1, 2, 3], [4, 5, 6]])
	truncated.resize(truncated.size() - 2)
	_check(GK3SkyboxMask.decode_bmp8_indices(truncated).is_empty(), "truncated rejected")

func _test_rotate() -> void:
	# Same turn as interpreter._rotate_image_counterclockwise: rotated(y, w-1-x) = src(x, y).
	var r := GK3SkyboxMask.rotate_counterclockwise({ "width": 3, "height": 2, "indices": PackedByteArray([1, 2, 3, 4, 5, 6]) })
	_check(r.width == 2 and r.height == 3, "rotated size")
	_check(r.indices == PackedByteArray([3, 6, 2, 5, 1, 4]), "counter-clockwise (got %s)" % [r.indices])

func _grid4() -> Dictionary:
	var indices := PackedByteArray()
	for i in 16:
		indices.append(i + 1)   # pixel (x, y) = y * 4 + x + 1
	return { "width": 4, "height": 4, "indices": indices }

func _test_palette_index() -> void:
	var sky := GK3SkyboxMask.new()
	_check(sky.palette_index(Vector3(1, 0, 0)) == 0, "no masks -> 0")
	sky.flip_x = 1.0
	sky.faces["pos_x"] = _grid4()
	# +X face: uv = (-z, -y) / |x|, v = 0 at the top row (gk3_skybox.gdshader).
	_check(sky.palette_index(Vector3(1, 0.5, -0.5)) == 1 * 4 + 3 + 1, "+X face, upper right pixel")
	_check(sky.palette_index(Vector3(1, -0.99, 0.99)) == 3 * 4 + 0 + 1, "+X face, bottom-left corner")
	_check(sky.palette_index(Vector3(2, 0, 0)) == 2 * 4 + 2 + 1, "direction length doesn't matter")
	_check(sky.palette_index(Vector3(-1, 0, 0)) == 0, "face without a mask -> 0")
	_check(sky.palette_index(Vector3.ZERO) == 0, "zero direction -> 0")
	# Mirrored scene geometry flips X, as the shader's flip_x does.
	sky.flip_x = -1.0
	_check(sky.palette_index(Vector3(-1, 0, 0)) != 0 and sky.palette_index(Vector3(1, 0, 0)) == 0, "flip_x mirrors the face")
	# Azimuth: d = (c*x - s*z, y, s*x + c*z); a quarter turn brings -Z onto +X.
	sky.flip_x = 1.0
	sky.azimuth = PI / 2.0
	_check(sky.palette_index(Vector3(0, 0, -1)) == 2 * 4 + 2 + 1, "azimuth rotates the lookup")
	_check(sky.palette_index(Vector3(1, 0, 0)) == 0, "azimuth: +X now reads another face")

func _test_scene_objects() -> void:
	var so := GK3SceneObjects.new()
	so.apply_sif_models([
		{ "model": "skybox_254", "noun": "ORANGE_ROCK", "type": "hittest" },
		{ "model": "SKYBOX_253", "noun": "RLC_IN_PAN", "type": "HitTest", "verb": "LOOK" },
		{ "model": "skybox_252", "noun": "VIEW_OF_LHOMME_MORE", "type": "hittest", "hidden": true },
		{ "model": "skybox_251", "noun": "NOT_A_HITTEST", "type": "scene" },
	])
	_check(so.has_sky_hit_tests(), "skybox hit tests registered without BSP objects")
	var rock := so.pick_sky(254)
	_check(rock.get("noun", "") == "ORANGE_ROCK" and rock.get("name", "") == "skybox_254", "palette index -> noun (got %s)" % [rock])
	_check(so.pick_sky(253).get("verb", "") == "LOOK", "case-insensitive name, verb kept")
	_check(so.pick_sky(252).is_empty(), "hidden hit test not pickable")
	_check(so.pick_sky(251).is_empty(), "type=scene skybox_ model isn't a sky hit test")
	_check(so.pick_sky(0).is_empty() and so.pick_sky(17).is_empty(), "index 0 / unknown -> nothing")
	_check(so.set_model_visible("Skybox_252", true) and so.pick_sky(252).get("noun", "") == "VIEW_OF_LHOMME_MORE", "ShowModel enables a sky hit test")
	so.set_model_visible("skybox_254", false)
	_check(so.pick_sky(254).is_empty(), "HideModel disables it")
