extends SceneTree

# Experimental modern water (interpreter.gd): which textures count as water,
# and the water pass added to / removed from BSP and model materials.

var _checks := 0
var _failures := 0

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: ", label)

func _init() -> void:
	var script = load("res://scripts/interpreter.gd")
	_check(script.water_mode("WATER") == 0, "WATER is a surface")
	_check(script.water_mode("plocrkwtr") == 0, "case-insensitive")
	_check(script.water_mode("PloWaterMove3.BMP") == 0, "extension ignored (MTEXTURES swaps)")
	_check(script.water_mode("WATERRUNOFF") == 1 and script.water_mode("WATERFTN") == 1, "falling water")
	_check(script.water_mode("WATERGLASS") == -1 and script.water_mode("") == -1, "glasses / unnamed are not water")
	_check(script.water_shader_for_bsp().code.contains("cull_back") and not script.water_shader_for_bsp().code.contains("cull_disabled"), "BSP variant culls back faces")

	var it: Node = script.new()
	var model := StandardMaterial3D.new()
	var tex := ImageTexture.create_from_image(Image.create(2, 2, false, Image.FORMAT_RGBA8))
	model.albedo_texture = tex
	model.albedo_color = Color(0.5, 0.6, 0.7)
	model.set_meta("texture_name", "WATER")
	it._refresh_water_pass(model, true)
	var pass_material := model.next_pass as ShaderMaterial
	_check(pass_material != null and pass_material.has_meta("modern_water"), "model gets a water pass")
	_check(pass_material != null and pass_material.get_shader_parameter("albedo_texture") == tex, "pass samples the model texture")
	_check(pass_material != null and pass_material.get_shader_parameter("baked_lighting") != true and pass_material.shader != script.water_shader_for_bsp(), "model pass: scene lighting, two-sided")
	it._refresh_water_pass(model, false)
	_check(model.next_pass == null, "pass removed when the setting is off")

	var bsp := ShaderMaterial.new()
	bsp.shader = load("res://shaders/gk3_lightmapped.gdshader")
	bsp.set_shader_parameter("albedo_texture", tex)
	bsp.set_shader_parameter("lightmap_texture", tex)
	bsp.set_shader_parameter("use_object_mask", true)
	bsp.set_meta("texture_name", "PLOCRKWTR")
	it._refresh_water_pass(bsp, true)
	var bsp_pass := bsp.next_pass as ShaderMaterial
	_check(bsp_pass != null and bsp_pass.get_shader_parameter("baked_lighting") == true and bsp_pass.get_shader_parameter("lightmap_texture") == tex, "BSP pass uses the lightmap")
	_check(bsp_pass != null and bsp_pass.get_shader_parameter("use_object_mask") == true and bsp_pass.shader == script.water_shader_for_bsp(), "BSP pass keeps the object mask and culling")

	var rock := StandardMaterial3D.new()
	rock.set_meta("texture_name", "CSE_FOUNTAINBASE")
	it._refresh_water_pass(rock, true)
	_check(rock.next_pass == null, "non-water material untouched")
	it.free()

	print("modern water tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)
