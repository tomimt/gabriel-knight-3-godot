extends SceneTree

# asset_loader.decode_gk3_scene_asset: SCN BSP name, [SKYBOX] faces and azimuth
# (gengine SceneAsset::ParseFromData); decode_gk3_sif floor=. Synthetic data.

var _checks := 0
var _failures := 0

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: ", label)

func _init() -> void:
	var loader = load("res://scripts/asset_loader.gd").new()
	var text := "; scene\nBSP=RC1\n\n[SKYBOX]\nLeft=RLC_LF\nRight=\"RLC_RT\"\nFront=RLC_FR\nBack=RLC_BK\nUp=RLC_UP\nAzimuth=-37.5\n"
	var info: Dictionary = loader.decode_gk3_scene_asset(text.to_ascii_buffer())
	_check(bool(info.get("ok", false)), "decodes")
	_check(str(info.get("bsp", "")) == "RC1", "bsp name")
	var sky: Dictionary = info.get("skybox", {})
	_check(sky.size() == 5, "five faces, azimuth not a face")
	_check(str(sky.get("left", "")) == "RLC_LF", "left face")
	_check(str(sky.get("right", "")) == "RLC_RT", "quoted face name unquoted")
	_check(not sky.has("down"), "missing face absent")
	_check(is_equal_approx(float(info.get("skybox_azimuth", 0.0)), -37.5), "azimuth in degrees")

	var plain: Dictionary = loader.decode_gk3_scene_asset("BSP=R25\n".to_ascii_buffer())
	_check((plain.get("skybox", {}) as Dictionary).is_empty(), "no skybox section")
	_check(float(plain.get("skybox_azimuth", 1.0)) == 0.0, "azimuth defaults to 0")
	_check(not bool(loader.decode_gk3_scene_asset(PackedByteArray()).get("ok", true)), "empty data fails")
	# No BSP= line: the BSP is named after the SCN (gengine SceneAsset default).
	var no_bsp := "Version=0x202
[MODELS]
dinchair03=1
".to_ascii_buffer()
	_check(str(loader.decode_gk3_scene_asset(no_bsp, "DIN_106P(C)_207A-202P_205P(B).SCN").get("bsp", "")) == "DIN_106P(C)_207A-202P_205P(B)", "BSP defaults to the SCN name")
	_check(str(loader.decode_gk3_scene_asset(no_bsp).get("bsp", "x")) == "", "no name given -> no default")
	_check(str(loader.decode_gk3_scene_asset("BSP=din
".to_ascii_buffer(), "DIN_302A.SCN").get("bsp", "")) == "din", "explicit BSP= wins")

	# SIF [GENERAL] floor= (gengine BSP::SetFloorObjectName): floor heights come from it alone.
	var sif: Dictionary = loader.decode_gk3_sif("[GENERAL]
scene=din
floor=din_floor
camerabounds=dincambnds
".to_ascii_buffer())
	_check(str(sif.get("floor", "")) == "din_floor", "SIF floor model")
	_check(not loader.decode_gk3_sif("[GENERAL]
scene=din
".to_ascii_buffer()).has("floor"), "no floor= -> no floor key")
	# Sound names: a bare name means <name>.WAV, never find_asset's extension
	# guessing (TE4Fire would find TE4FIRE.GAS before TE4Fire.WAV).
	_check(loader.sound_asset_name("TE4Fire") == "TE4Fire.WAV", "bare sound name -> .WAV")
	_check(loader.sound_asset_name("MAPBUTTON.WAV") == "MAPBUTTON.WAV", "sound name with extension kept")
	_check(loader.sound_asset_name("sidbutn-1.wav") == "sidbutn-1.wav", "lower-case extension kept")
	loader.free()
	print("scene asset tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)
