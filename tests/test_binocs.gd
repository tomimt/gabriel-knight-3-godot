extends SceneTree

# Checks for scripts/binocs_overlay.gd (gengine BinocsOverlay): BINOCS.TXT
# parsing, which view angles allow zooming where, and the overlay's button
# state. Synthetic data shaped like the shipped BINOCS.TXT.
# Run with: godot --headless --path <project> --script res://tests/test_binocs.gd

const SAMPLE := """
// Binocs.txt
// comments
[CD1102P]
LOC=MA3_a,LHM_a_a,PL3
ANIM=GabPutBinoc

[CD1102PMA3_a]
ZOOMRECT=174,0,189,10
CAMANGLE=-287.38,4.5
CAMPOS=2423.19,530.67,-4351.27
FLOOR=ma3_floor
ENTERSHEEP=CD1102PMA3Ent
EXITSHEEP=CD1102PMA3Ext

[CD1102PLHM_a_a]
CAMANGLE=258.19,0.00
CAMPOS=562.72,61,86.287
ENTERSHEEP=CD1102PLHMEnt$
FLOOR=lhm_floor

[CD1102pPL3]
CAMANGLE=127.84,-3.00
CAMPOS=-53.6,29.85,358.8
ENTERSHEEP=CD1ALLPL3Ent
EXITSHEEP=CD1ALLPL3Ext
FLOOR=pl3_floor

[MA3104P]
LOC=CD1_a
ANIM=GabPutBinoc
"""

var _failures := 0
var _checks := 0

func _init() -> void:
	_test_parse()
	_test_zoom_target()
	_test_overlay()
	print("binocs tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _test_parse() -> void:
	var cases := GK3BinocsOverlay.parse_use_cases(SAMPLE)
	_check(cases.has("CD1102P") and cases.has("MA3104P"), "use cases keyed by location+timeblock")
	var cd1: Dictionary = cases.CD1102P
	_check(cd1.anim == "GabPutBinoc", "put-away anim")
	_check(cd1.zooms.keys().size() == 3 and cd1.zooms.has("MA3") and cd1.zooms.has("LHM") and cd1.zooms.has("PL3"), "zoom locations by code (got %s)" % [cd1.zooms.keys()])
	var ma3: Dictionary = cd1.zooms.MA3
	_check(ma3.scene == "MA3_a" and ma3.floor == "ma3_floor", "scene asset + floor")
	_check(ma3.angle.is_equal_approx(Vector2(-287.38, 4.5)) and ma3.pos.is_equal_approx(Vector3(2423.19, 530.67, -4351.27)), "camera angle/pos")
	_check(ma3.enter == "CD1102PMA3Ent$" and ma3.exit == "CD1102PMA3Ext$", "Sheep functions get a $")
	_check(cd1.zooms.LHM.enter == "CD1102PLHMEnt$" and cd1.zooms.LHM.exit == "", "existing $ kept, missing exit empty")
	_check(cd1.zooms.PL3.scene == "PL3", "section name matched case-insensitively (CD1102pPL3)")
	_check((cases.MA3104P.zooms as Dictionary).is_empty(), "LOC without a section -> no zoom")

func _test_zoom_target() -> void:
	var cd1: Dictionary = GK3BinocsOverlay.parse_use_cases(SAMPLE).CD1102P
	var at := func(yaw_deg: float, pitch_deg: float) -> Vector2: return Vector2(deg_to_rad(yaw_deg), deg_to_rad(pitch_deg))
	_check(GK3BinocsOverlay.zoom_target("CD1", at.call(180, 4), cd1) == "MA3", "looking at Tour Magdala")
	_check(GK3BinocsOverlay.zoom_target("CD1", at.call(180 - 360, 4), cd1) == "MA3", "yaw wraps into 0-360")
	_check(GK3BinocsOverlay.zoom_target("CD1", at.call(75, 2), cd1) == "PL3", "Red Rock")
	_check(GK3BinocsOverlay.zoom_target("CD1", at.call(110, 5), cd1) == "", "Coume Sourde not in this use case")
	_check(GK3BinocsOverlay.zoom_target("CD1", at.call(115, 12), cd1) == "LHM", "L'Homme Mort")
	_check(GK3BinocsOverlay.zoom_target("CD1", at.call(30, 2), cd1) == "", "nothing there")
	_check(GK3BinocsOverlay.zoom_target("R25", at.call(180, 4), cd1) == "", "no angles for other locations")

func _test_overlay() -> void:
	var overlay := GK3BinocsOverlay.new()
	root.add_child(overlay)
	overlay.open()
	_check(overlay.is_showing() and not overlay.zoomed_in, "opens zoomed out")
	_check(not overlay.can_zoom_in(), "zoom disabled until aimed")
	overlay.set_can_zoom_in(true)
	_check(overlay.can_zoom_in(), "zoom enabled when aimed")
	overlay.set_zoomed_in(true)
	_check(overlay._exit.disabled and overlay._zoom_out.visible and not overlay._zoom_in.visible, "zoomed in: exit disabled, zoom-out shown")
	var events := []
	overlay.zoom_out_pressed.connect(func() -> void: events.append("out"))
	overlay.exit_pressed.connect(func() -> void: events.append("exit"))
	overlay._zoom_out.pressed.emit()
	_check(events == ["out"], "zoom-out signal")
	_check(overlay.get_arrow_direction() == Vector2.ZERO, "no arrows held")
	# A held (non-toggle) button reports button_pressed; simulate with toggle mode.
	for b: TextureButton in [overlay._left, overlay._up]:
		b.toggle_mode = true
		b.button_pressed = true
	_check(overlay.get_arrow_direction() == Vector2(-1, -1), "held left+up (got %s)" % overlay.get_arrow_direction())
	overlay.close()
	_check(not overlay.is_showing(), "closes")
	overlay.free()
