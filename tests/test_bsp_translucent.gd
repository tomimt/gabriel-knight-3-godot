extends SceneTree

# asset_loader._build_mesh_from_geometry: BSP surfaces with kShadowTextureFlag
# (64; gengine BSPSurface::IsTranslucent) get their own mesh surface, marked in
# surface_translucent, even when they share a texture with opaque surfaces.
# Synthetic geometry.

var _checks := 0
var _failures := 0

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: ", label)

func _init() -> void:
	var loader = load("res://scripts/asset_loader.gd").new()
	var quad := PackedVector3Array([Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(1, 0, 1), Vector3(0, 0, 1)])
	var geometry := {
		"vertices": quad,
		"uvs": PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)]),
		# Surfaces 0 and 1 share "GRASS"; 1 is a shadow surface. 2 is the car shadow.
		"surface_names": ["GRASS", "GRASS", "VANSHADOW"],
		"surface_indices": { 0: [0, 1, 2], 1: [0, 2, 3], 2: [1, 2, 3] },
		"surface_lightmaps": [{ "flags": 0 }, { "flags": 64 }, { "flags": 64 | 8 }],
	}
	var built: Dictionary = loader._build_mesh_from_geometry(geometry)
	var names: Array = built.surface_texture_names
	var translucent: Array = built.surface_translucent
	_check(built.mesh.get_surface_count() == 3 and names.size() == 3 and translucent.size() == 3, "three mesh surfaces (shared texture split by the flag)")
	var opaque_grass := -1
	var shadow_grass := -1
	var van := -1
	for i in names.size():
		if names[i] == "GRASS" and int(translucent[i]) == 0:
			opaque_grass = i
		elif names[i] == "GRASS":
			shadow_grass = i
		elif names[i] == "VANSHADOW":
			van = i
	_check(opaque_grass >= 0 and shadow_grass >= 0, "GRASS has an opaque and a translucent surface")
	_check(van >= 0 and int(translucent[van]) == 1, "flag 64 (with 8) is translucent")
	_check(built.mesh.surface_get_array_len(opaque_grass) == 3 and built.mesh.surface_get_array_len(shadow_grass) == 3, "each keeps only its own triangles")
	# The plain opaque case is unchanged: one surface per texture.
	geometry.surface_lightmaps = [{ "flags": 0 }, { "flags": 1 }, { "flags": 8 }]
	built = loader._build_mesh_from_geometry(geometry)
	_check(built.mesh.get_surface_count() == 2 and not (built.surface_translucent as Array).has(1), "without flag 64: grouped by texture, nothing translucent")
	loader.free()
	print("bsp translucent tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)
