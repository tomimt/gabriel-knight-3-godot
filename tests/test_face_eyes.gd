extends SceneTree

# Checks for GK3FaceEyes (FACES.TXT eyes; GK3.exe FUN_0040d5dd / FUN_004b1e85 /
# FUN_00454196 / FUN_0040d251 / FUN_0040dbe6 / FUN_0040dd11 / FUN_0040c94b).
# Synthetic bitmaps and config text.
# Run with: godot --headless --path <project> --script res://tests/test_face_eyes.gd

var checks := 0
var failures := 0

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test_config()
	_test_grid()
	_test_place()
	_test_jitter()
	_test_alpha()
	_test_eye_opening()
	_test_look_target()
	print("face_eyes tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

const FACES := """
[Eyes]
Eye_GreenX   = 4x4, DownSampleOnly
Eye_Odd      = 2x2
[DEFAULT]
Max Look Distance       = 2.0,2.0
Max Jitter Distance     = 1,1
Blink Frequency         = 5000,12000
Left Eye Bias           = 9,9      // not inherited
[GAB]
Left Eye Name           = Eye_GreenX   // comment
Left Eye Offset         = 102,102
Left Eye Bias           =  0.4,0.8
Max Jitter Distance     = 2,2
[NOD]
Right Eye Name          = Eye_GreenX
"""

func _test_config() -> void:
	var faces := GK3FaceEyes.parse_faces(FACES)
	check(faces.has("GAB") and faces.GAB["left eye name"] == "Eye_GreenX", "parse, comments stripped")
	var gab := GK3FaceEyes.resolve(faces, "gab")
	check(GK3FaceEyes.vec2(gab, "max jitter distance") == Vector2(2, 2), "own value wins")
	check(GK3FaceEyes.vec2(gab, "max look distance") == Vector2(2, 2), "inherited from DEFAULT")
	check(GK3FaceEyes.vec2(gab, "left eye bias") == Vector2(0.4, 0.8), "own bias")
	var nod := GK3FaceEyes.resolve(faces, "NOD")
	check(not nod.has("left eye bias"), "eye bias is not inherited")
	check(nod["jitter frequency"] == "1000,4000", "built-in jitter frequency")
	check(nod["blink frequency"] == "5000,12000", "blink frequency inherited")
	check(GK3FaceEyes.resolve(faces, "XYZ").is_empty(), "unknown face")
	var fmt := GK3FaceEyes.eye_format(faces, "EYE_GREENX.BMP")
	check(fmt.a == 4 and fmt.b == 4 and fmt.downsample_only, "4x4 DownSampleOnly")
	var odd := GK3FaceEyes.eye_format(faces, "eye_odd")
	check(odd.a == 2 and not odd.downsample_only, "2x2 upsampled")

# A 12x8 bitmap whose red channel encodes x and green encodes y.
func _coords_image(w: int, h: int) -> Image:
	var img := Image.create(w, h, false, Image.FORMAT_RGBAF)
	for y in h:
		for x in w:
			img.set_pixel(x, y, Color(x / 100.0, y / 100.0, 0, 1))
	return img

func _test_grid() -> void:
	var grid := GK3FaceEyes.build_grid(_coords_image(12, 8), 4, 4, true)
	check(grid.w == 2 and grid.h == 1 and grid.cells.size() == 16, "cell size W/A-1 x H/B-1")
	# Cell (0,0) starts at source (3,3): pixel (0,0) averages x 3..6, y 3..6 -> 4.5.
	var c00: Color = (grid.cells[0] as Image).get_pixel(0, 0)
	check(absf(c00.r * 100.0 - 4.5) < 0.6 and absf(c00.g * 100.0 - 4.5) < 0.6, "cell (0,0) samples from (3,3): %s" % c00)
	# Cell (3,0) starts at source (0,3).
	var c30: Color = (grid.cells[3] as Image).get_pixel(0, 0)
	check(absf(c30.r * 100.0 - 1.5) < 0.6, "cell (3,0) samples from x 0: %s" % c30)
	# Cell (0,3) starts at y 0.
	var c03: Color = (grid.cells[12] as Image).get_pixel(1, 0)
	check(absf(c03.g * 100.0 - 1.5) < 0.6 and absf(c03.r * 100.0 - 8.5) < 0.6, "cell (0,3), pixel 1: %s" % c03)
	var up := GK3FaceEyes.build_grid(_coords_image(3, 3), 2, 2, false)
	check(up.w == 2 and up.h == 2 and up.cells.size() == 4, "upsampled first (3x3 -> 6x6 -> 2x2 cells)")
	var one := GK3FaceEyes.build_grid(_coords_image(5, 5), 1, 1, true)
	check(one.cells.size() == 1 and one.w == 5, "1x1: the bitmap itself")

func _test_place() -> void:
	check(GK3FaceEyes.eye_position(Vector2(0.4, 0.8), Vector2.ZERO, Vector2(2, 2)) == Vector2(0.4, 0.8), "no look: bias")
	check(GK3FaceEyes.eye_position(Vector2(0.5, 0), Vector2(5, -5), Vector2(2, 2)) == Vector2(2.5, -2), "look clamped")
	var p := GK3FaceEyes.place(Vector2(0.4, 0.8), Vector2i.ZERO, 4, 4)
	check(p.pixel == Vector2i(0, 0) and p.cell == Vector2i(1, 3), "GAB left: cell (1,3): %s" % [p])
	p = GK3FaceEyes.place(Vector2(0.4, 0.8), Vector2i(2, 2), 4, 4)
	check(p.pixel == Vector2i(0, 1) and p.cell == Vector2i(3, 1), "jitter carries into the pixel: %s" % [p])
	p = GK3FaceEyes.place(Vector2(-2.5, 1.0), Vector2i(-1, 0), 4, 4)
	check(p.pixel == Vector2i(-3, 1) and p.cell == Vector2i(1, 0), "negative position and jitter: %s" % [p])
	p = GK3FaceEyes.place(Vector2(-0.0005, 0), Vector2i.ZERO, 4, 4)
	check(p.pixel == Vector2i(0, 0), "the exe's 0.999 rounding keeps tiny negatives at 0")

func _test_jitter() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 3
	var seen := {}
	for i in 300:
		var j := GK3FaceEyes.roll_jitter(Vector2(2, 1), rng)
		if not seen.has(j):
			check(j.x >= -2 and j.x <= 2 and j.y >= -1 and j.y <= 1, "jitter in range: %s" % j)
		seen[j] = true
	check(seen.size() == 15, "all 5x3 jitter offsets occur: %d" % seen.size())
	var t := GK3FaceEyes.roll_jitter_interval(Vector2(1000, 4000), rng)
	check(t >= 1.0 and t < 4.0, "interval within the frequency")
	check(GK3FaceEyes.roll_jitter(Vector2.ZERO, rng) == Vector2i.ZERO, "max 0 -> no jitter")

# The eye cell only shows through the eyelid opening (alpha black), never outside
# the eyelids rect.
func _test_eye_opening() -> void:
	var alpha := Image.create(3, 1, false, Image.FORMAT_RGBA8)
	alpha.set_pixel(0, 0, Color.WHITE)
	alpha.set_pixel(1, 0, Color.BLACK)
	alpha.set_pixel(2, 0, Color(0.5, 0.5, 0.5))
	var opening := GK3FaceEyes.eye_opening(alpha)
	check(opening.get_pixel(0, 0).r < 0.01 and opening.get_pixel(1, 0).r > 0.99, "opening = inverted alpha")
	check(GK3FaceEyes.eye_opening(null) == null, "no alpha channel: no opening")
	var cell := Image.create(4, 2, false, Image.FORMAT_RGBA8)
	cell.fill(Color(0.35, 0.2, 0.22, 1))
	# Cell at face (9, 5); eyelids rect at (10, 5), 3x1.
	var shown := GK3FaceEyes.masked_cell(cell, Vector2i(9, 5), opening, Vector2i(10, 5))
	check(shown.get_pixel(0, 0).a == 0.0, "left of the eyelids rect: hidden")
	check(shown.get_pixel(1, 0).a < 0.01, "under the lid (alpha white): hidden")
	check(shown.get_pixel(2, 0).a > 0.99, "in the opening: shown")
	check(absf(shown.get_pixel(3, 0).a - 0.5) < 0.02, "soft edge: partial")
	check(shown.get_pixel(2, 1).a == 0.0, "below the eyelids rect: hidden")

func _test_alpha() -> void:
	var lids := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	lids.fill(Color(1, 0, 0, 1))
	var alpha := Image.create(2, 1, false, Image.FORMAT_RGBA8)
	alpha.set_pixel(0, 0, Color.WHITE)
	alpha.set_pixel(1, 0, Color.BLACK)
	var out := GK3FaceEyes.apply_alpha(lids, alpha)
	check(out.get_pixel(0, 0).a > 0.99 and out.get_pixel(1, 0).a < 0.01, "white = lid, black = eye shows")
	check(GK3FaceEyes.apply_alpha(lids, null).get_pixel(1, 0).a > 0.99, "no alpha channel")

func _test_look_target() -> void:
	var centers := GK3FaceEyes.eye_centers(2.5, 4.0)
	check(centers[0].is_equal_approx(Vector3(-1.25, 0, sqrt(16.0 - 1.5625))) and centers[1].x == 1.25, "eye centers")
	var fov := Vector2(deg_to_rad(120), deg_to_rad(90))
	# Straight ahead, far: both eyes nearly 0; looks ~0, reached.
	var ahead := GK3FaceEyes.eye_angles(Vector3(0, 0, 1000), centers, 4.0)
	check(absf(ahead[0].x) < 0.01 and absf(ahead[0].y) < 0.0001, "ahead: ~0 angles")
	var r := GK3FaceEyes.look_for_angles(ahead, fov, Vector2(2, 2))
	check(r.reached and (r.left as Vector2).length() < 0.05, "ahead: centered look")
	# 30 deg right: look x = -30/60 * 2 = -1 (eyes move toward texture left).
	var t := Vector3(sin(deg_to_rad(30)), 0, cos(deg_to_rad(30))) * 10000.0
	r = GK3FaceEyes.look_for_angles(GK3FaceEyes.eye_angles(t, centers, 4.0), fov, Vector2(2, 2))
	check(absf((r.left as Vector2).x + 1.0) < 0.01 and absf((r.right as Vector2).x + 1.0) < 0.01, "right target: look -1: %s" % [r])
	# Above: positive pitch, negative (upward) look y.
	var up := GK3FaceEyes.eye_angles(Vector3(0, 100, 100), centers, 4.0)
	check(absf(up[0].y - atan2(100.0, 100.0 - centers[0].z)) < 0.0001, "pitch = atan2(dy, dz): %s" % up[0])
	r = GK3FaceEyes.look_for_angles(up, fov, Vector2(2, 2))
	check((r.left as Vector2).y < -1.0, "above: look up")
	# Close targets: |dz| is at least 1.5 * Head Radius.
	var near := GK3FaceEyes.eye_angles(Vector3(0, 6, centers[0].z + 0.1), centers, 4.0)
	check(absf(near[0].y - atan2(6.0, 6.0)) < 0.0001, "min dz = 1.5 * radius")
	# Behind: yaw clamped to +-pi/2 for both eyes; not reached; clamped to max look.
	var behind := GK3FaceEyes.eye_angles(Vector3(-50, 0, -100), centers, 4.0)
	check(is_equal_approx(behind[0].x, -PI / 2.0) and is_equal_approx(behind[1].x, -PI / 2.0), "behind: yaw clamped")
	r = GK3FaceEyes.look_for_angles(behind, fov, Vector2(2, 2))
	check(not r.reached and (r.left as Vector2).x == 2.0, "behind: not reached, look at max: %s" % [r])
	# Left/right swap: the left eye's (x < 0) look goes to "right".
	r = GK3FaceEyes.look_for_angles([Vector2(0.1, 0), Vector2(-0.1, 0)], fov, Vector2(2, 2))
	check((r.right as Vector2).x < 0.0 and (r.left as Vector2).x > 0.0, "left/right swapped")
	# Eyes alone reach within +-FOV/2.
	check(GK3FaceEyes.eyes_reach(ahead, Vector2(deg_to_rad(80), deg_to_rad(30))), "reach ahead")
	check(not GK3FaceEyes.eyes_reach(GK3FaceEyes.eye_angles(t, centers, 4.0), Vector2(deg_to_rad(50), deg_to_rad(30))), "30 deg is past a 50 deg short FOV")
	check(GK3FaceEyes.fov_radians({ "eye field of view": "120,90" }, "eye field of view", Vector2.ZERO).is_equal_approx(fov), "fov in radians")
