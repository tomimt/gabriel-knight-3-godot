extends SceneTree

# Checks for scripts/gps_overlay.gd (gengine GPSOverlay): GPS.TXT parsing,
# world -> map pixel, latitude/longitude text, layout choice and the power
# on/off delay. Synthetic data shaped like the shipped GPS.TXT.
# Run with: godot --headless --path <project> --script res://tests/test_gps.gd

const SAMPLE := """
;// GPS Interface
[mcf]
name                    = gpsMCF
angXtoN                 = 0       // in degrees
worldWidth              = 3528    // in inches
mapOriginXPct           = .5073
mapOriginYPct           = .4878
sigx                    = 652
sigz                    = -101
sigLatDeg               = 42
sigLatMin               = 56
sigLatSec               = 6
sigLngDeg               = 2
sigLngMin               = 19
sigLngSec               = 39

[ler]
name                    = gpsLER
angXtoN                 = 90
worldWidth              = 2050
mapOriginXPct           = .5
mapOriginYPct           = .5

[large]
nameExt                 = _L
vLineFile               = gpsvline_L
hLineFile               = gpshline_L
targetFile              = gpstarget_L
cornerWidth             = 11
cornerHeight            = 10
mapWidth                = 205
targetWidth             = 20
textStartWidth          = 78
latHeight               = 255
lngHeight               = 229
powerBtnPos             = 181, 290
powerBtnUpSprite        = gpspower_on_up_L
"""

var _failures := 0
var _checks := 0

func _init() -> void:
	_test_parse()
	_test_math()
	_test_overlay()
	print("gps tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _test_parse() -> void:
	var d := GK3GPSOverlay.parse_gps(SAMPLE)
	_check(d.locations.has("MCF") and d.locations.has("LER") and d.layouts.has("large"), "locations and layouts")
	var mcf: Dictionary = d.locations.MCF
	_check(mcf.map == "gpsMCF" and mcf.world_width == 3528.0, "map name, world width (trailing comment stripped)")
	_check(is_equal_approx(mcf.origin_pct.y, 1.0 - 0.4878), "origin y stored as 1 - pct (gengine)")
	_check(mcf.ref_pos == Vector3(652, 0, -101) and mcf.ref_lat == [42, 56, 6.0] and mcf.ref_lng == [2, 19, 39.0], "reference point")
	var large: Dictionary = d.layouts.large
	_check(large.suffix == "_L" and large.map_width == 205.0 and large.corner == Vector2(11, 10), "layout fields")
	_check(large.power_pos == Vector2(181, 290) and large.power_up == "gpspower_on_up_L", "power button")

func _test_math() -> void:
	var d := GK3GPSOverlay.parse_gps(SAMPLE)
	var large: Dictionary = d.layouts.large
	var mcf: Dictionary = d.locations.MCF
	# Origin pixel: round(.5073*205)=104, round(.5122*205)=105.
	_check(GK3GPSOverlay.world_to_map(Vector3.ZERO, mcf, large) == Vector2(104, 105), "world origin -> origin pixel (got %s)" % GK3GPSOverlay.world_to_map(Vector3.ZERO, mcf, large))
	# 3528 inches across 205 px: 1764 inches right = +102.5 px -> 206.
	_check(GK3GPSOverlay.world_to_map(Vector3(1764, 0, 0), mcf, large) == Vector2(206, 105), "x maps right")
	_check(GK3GPSOverlay.world_to_map(Vector3(0, 0, 1764), mcf, large) == Vector2(104, 2), "+z maps up the map")
	var ler: Dictionary = d.locations.LER
	var p := GK3GPSOverlay.world_to_map(Vector3(1025, 0, 0), ler, large)
	_check(p.is_equal_approx(Vector2(102, 0)) or p.is_equal_approx(Vector2(103, 0)) or p == Vector2(102, -1), "90 deg rotation turns +x to up (got %s)" % p)
	var ref := GK3GPSOverlay.world_to_map(mcf.ref_pos, mcf, large)
	var texts := GK3GPSOverlay.lat_long(ref, mcf, large)
	_check(texts[0] == "42°56'06.00\"" and texts[1] == "02°19'39.00\"", "reference point reads its own coordinates (got %s)" % [texts])
	var east := GK3GPSOverlay.lat_long(ref + Vector2(10, 0), mcf, large)
	_check(east[0] == texts[0] and east[1] != texts[1], "x offset changes the longitude only")
	_check(GK3GPSOverlay.layout_for_width(640) == "small" and GK3GPSOverlay.layout_for_width(800) == "medium" and GK3GPSOverlay.layout_for_width(1152) == "large", "layout by width")

func _test_overlay() -> void:
	var o := GK3GPSOverlay.new()
	o.data = GK3GPSOverlay.parse_gps(SAMPLE)
	root.add_child(o)
	o.power_on("mcf")
	_check(o.is_showing() and o.is_powered_on() and o.location == "MCF", "powering on")
	_check(not o._lat.visible and o._power.disabled, "readout off during the power-on delay")
	o._process(1.1)
	_check(o._lat.visible and not o._power.disabled, "readout on after 1 s")
	o.set_ego_position(Vector3.ZERO)
	o._process(0.016)
	_check(o._lat.text != "" and o._target.position.x > 0.0, "reticle and coordinates follow the ego")
	o.power_on("XYZ")
	o.power_off()
	_check(o.is_showing() and not o.is_powered_on() and not o._lat.visible, "powering off: readout off, device still visible")
	var off := [false]
	o.powered_off.connect(func() -> void: off[0] = true)
	o._process(1.1)
	_check(not o.is_showing() and off[0], "hidden after the power-off delay")
	o.power_on("NOWHERE")
	_check(o.location in ["MCF", "LER"], "unknown location falls back to a listed one")
	o.free()
