extends SceneTree

# Billboard models (MOD header flags & 2): asset_loader.billboard_pivot picks
# the point they turn about and interpreter.billboard_transform turns them to
# the camera (gengine Billboard::GetRotatePosition / OnLateUpdate). Synthetic
# models only.

var _checks := 0
var _failures := 0

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: ", label)

func _quad(offset: Vector3) -> Dictionary:
	var local := PackedVector3Array([Vector3(-1, 0, 0), Vector3(1, 0, 0), Vector3(1, 4, 0), Vector3(-1, 4, 0)])
	var world := PackedVector3Array()
	for p in local:
		world.append(p + offset)
	return {"local_vertices": local, "vertices": world}

func _init() -> void:
	var loader = load("res://scripts/asset_loader.gd")
	var interp = load("res://scripts/interpreter.gd")

	# Not a billboard / not decoded.
	_check(loader.billboard_pivot({"ok": true, "billboard": false, "meshes": [{"submeshes": [_quad(Vector3.ZERO)], "transform": Transform3D()}]}) == null, "non-billboard -> null")
	_check(loader.billboard_pivot({"ok": false, "billboard": true, "meshes": []}) == null, "undecoded -> null")

	# One mesh: bottom centre of the quad, in the mesh transform.
	var xf := Transform3D(Basis(), Vector3(10, 2, -5))
	var single: Variant = loader.billboard_pivot({"ok": true, "billboard": true, "meshes": [{"submeshes": [_quad(Vector3(10, 2, -5))], "transform": xf}]})
	_check(single is Vector3 and (single as Vector3).is_equal_approx(Vector3(10, 2, -5)), "single mesh: bottom centre (%s)" % [single])

	# Several meshes: the mesh origin nearest the bounds centre.
	var meshes := []
	for x in [0.0, 5.0, 10.0]:
		meshes.append({"submeshes": [_quad(Vector3(x, 0, 0))], "transform": Transform3D(Basis(), Vector3(x, 0, 0))})
	var multi: Variant = loader.billboard_pivot({"ok": true, "billboard": true, "meshes": meshes})
	_check(multi is Vector3 and (multi as Vector3).is_equal_approx(Vector3(5, 0, 0)), "several meshes: origin nearest the centre (%s)" % [multi])

	# Turning: +Z follows the camera's flattened forward, the pivot stays put.
	var pivot := Vector3(3, 0, 1)
	var anchor := Vector3(3, 0, 1)
	for forward in [Vector3(0, 0, 1), Vector3(1, 0, 0), Vector3(-1, -0.5, -1), Vector3(0.3, 0.9, -0.2)]:
		var placed: Transform3D = interp.billboard_transform(pivot, anchor, forward)
		var flat := Vector3(forward.x, 0, forward.z).normalized()
		_check((placed.basis * Vector3(0, 0, 1)).is_equal_approx(flat), "+Z along %s" % [forward])
		_check((placed.basis * Vector3.UP).is_equal_approx(Vector3.UP), "stays upright for %s" % [forward])
		_check((placed * pivot).is_equal_approx(anchor), "pivot stays at the anchor for %s" % [forward])

	# Lighting (gengine GKProp/Uber.glsl): 126 grey ambient + 0.6 * max(0, N.L).
	var amb := 126.0 / 255.0
	_check(is_equal_approx(interp.billboard_light_factor(Vector3(0, 0, -1), Vector3(0, 0, -50)), amb + 0.6), "facing the light: ambient + 0.6")
	_check(is_equal_approx(interp.billboard_light_factor(Vector3(0, 0, -1), Vector3(0, 0, 50)), amb), "facing away: ambient only")
	_check(is_equal_approx(interp.billboard_light_factor(Vector3(0, 0, -1), Vector3(0, 10, 0)), amb), "light overhead, upright quad: ambient only")
	_check(interp.billboard_light_factor(Vector3(0, 0, -1), Vector3(0, 0, -1)) < 1.1, "never far above the texture")
	# Normal: mean vertex normal in model space (mesh basis applied); double-sided -> -Z.
	var turned := Basis(Vector3.UP, PI / 2)
	var n1: Vector3 = interp.billboard_normal({"meshes": [{"submeshes": [{"normals": PackedVector3Array([Vector3(0, 0, 1), Vector3(0, 0, 1)]), "mesh_basis": turned}]}]})
	_check(n1.is_equal_approx(turned * Vector3(0, 0, 1)), "normal through the mesh basis (%s)" % [n1])
	var n2: Vector3 = interp.billboard_normal({"meshes": [{"submeshes": [{"normals": PackedVector3Array([Vector3(0, 0, 1), Vector3(0, 0, -1)])}]}]})
	_check(n2.is_equal_approx(Vector3(0, 0, -1)), "double-sided falls back to -Z (%s)" % [n2])
	print("billboard tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)
