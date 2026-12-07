extends SceneTree

# GK3OptionBar (scripts/option_bar.gd): RC_LAYOUT.TXT parsing, placement,
# sections and button states; and the GameSettings audio / gameplay options it
# drives. Synthetic layout text and no textures.
# Run with: godot --headless --path <project> --script res://tests/test_option_bar.gd

const LAYOUT := """
; // main section
backSprite			= rc_panel
scorePos			= 7,20
dayPos				= 107,20
timePos				= 164,20
scoreSize			= 54,14
daySize				= 49,14
timeSize			= 81,14
closedPos			= 5,39
openPos				= 5,39
invExitPos			= 5,39
currInvPos			= 68,5
radioPos			= 40,39
hintPos				= 40,39
cameraPos			= 75,39
cinePos				= 110,39
cineoffPos			= 110,39
helpPos				= 145,39
optionsPos			= 180,39
exitPos				= 215,39
camFirstPos			= 4,6
camOffset			= 82,62
camSize				= 80,60
camLinkPos			= 83,75
optSliderMin			= 175, 13
optSliderMax			= 243, 13
optSavePos			= 6, 8
optRestorePos			= 70, 8
optAdvancedPos			= 6, 29
optQuitPos			= 179, 29
optLinkPos			= 153, 75
advOptLinkPos			= 153, 127
advOptSoundPos			= 4, 3
advOptGraphicsPos		= 90, 3
advOptGamePos			= 175, 3
subOptLinkPos			= 153, 163
soundOptGlobalPos		= 226, 18
optSoundGlobalSliderMin		=  61, 27
optSoundGlobalSliderMax		= 129, 27
optSoundSfxSliderMin		=  61, 68
optSoundSfxSliderMax		= 129, 68
gameOptGlidePos			= 228, 13
gameOptCaptionsPos		= 228, 35
"""

var _checks := 0
var _failures := 0
var _live := { "action_playing": false, "driving_screen": false, "hint_available": false }

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		print("FAIL: ", label)

func _init() -> void:
	_test_statics()
	_test_settings()
	_test_bar()
	print("option bar tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _test_statics() -> void:
	var layout := GK3OptionBar.parse_layout(LAYOUT)
	_check(str(layout.get("backsprite", "")) == "rc_panel", "parse: keys lowercased, values trimmed")
	_check(not layout.has("; // main section"), "parse: ';' comments skipped")
	_check(GK3OptionBar.layout_vec2(layout, "scorePos") == Vector2(7, 20), "vec2: scorePos")
	_check(GK3OptionBar.layout_vec2(layout, "optSliderMin") == Vector2(175, 13), "vec2: spaces after the comma")
	_check(GK3OptionBar.layout_vec2(layout, "missing") == Vector2.ZERO, "vec2: missing -> zero")
	_check(GK3OptionBar.format_score(5, 965) == "005/965", "score: %03i/%03i")
	var dt := GK3OptionBar.split_day_time("Day 1, 10:00 AM")
	_check(dt[0] == "Day 1" and dt[1] == "10:00 AM", "day/time split at ','")
	_check(GK3OptionBar.split_day_time("110A")[1] == "", "day/time: no comma -> empty time")
	_check(GK3OptionBar.camera_cell_rect(layout, 0) == Rect2(4, 6, 80, 60), "camera cell 0")
	_check(GK3OptionBar.camera_cell_rect(layout, 2) == Rect2(168, 6, 80, 60), "camera cell 2: third in the row")
	_check(GK3OptionBar.camera_cell_rect(layout, 4) == Rect2(86, 68, 80, 60), "camera cell 4: second row")
	_check(GK3OptionBar.place_bar(Vector2(320, 240), Vector2(252, 75), Vector2(640, 480)) == Vector2(194, 202), "placed centered on the mouse")
	_check(GK3OptionBar.place_bar(Vector2(5, 5), Vector2(252, 75), Vector2(640, 480)) == Vector2.ZERO, "kept on screen: top-left")
	_check(GK3OptionBar.place_bar(Vector2(639, 479), Vector2(252, 75), Vector2(640, 480)) == Vector2(388, 405), "kept on screen: bottom-right")
	# Room camera thumbnails use the SIF view (interpreter._apply_room_camera_view).
	var interp = load("res://scripts/interpreter.gd")
	var xf: Transform3D = interp.room_camera_transform(Vector3(1, 2, 3), "{90, 10}")
	_check(xf.origin == Vector3(1, 2, 3), "room camera: position")
	_check(xf.basis.get_euler().is_equal_approx(Vector3(deg_to_rad(-10.0), PI - deg_to_rad(90.0), 0.0)), "room camera: yaw PI - y, pitch -p")
	_check((interp.room_camera_transform(Vector3.ZERO, "") as Transform3D).basis.get_euler().is_equal_approx(Vector3(-0.35, 0, 0)), "room camera: no angle -> default pitch")

func _settings_node() -> Node:
	var s: Node = load("res://scripts/game_settings.gd").new()
	s.path = "user://test_option_bar_settings.cfg"
	DirAccess.remove_absolute(s.path)
	return s

func _test_settings() -> void:
	var s := _settings_node()
	_check(s.cinematics and s.camera_glide and s.captions, "defaults: cinematics, glide, captions on")
	_check(is_equal_approx(s.get_volume("music"), 1.0) and not s.is_muted("music"), "defaults: full volume, unmuted")
	s.set_volume("sfx", 0.25)
	s.set_muted("dialogue", true)
	s.set_cinematics(false)
	s.set_camera_glide(false)
	s.set_captions(false)
	var sfx_bus := AudioServer.get_bus_index("SFX")
	_check(sfx_bus >= 0 and AudioServer.get_bus_index("Dialogue") >= 0 and AudioServer.get_bus_index("Music") >= 0, "buses created")
	_check(is_equal_approx(AudioServer.get_bus_volume_db(sfx_bus), linear_to_db(0.25)), "SFX bus volume applied")
	_check(AudioServer.is_bus_mute(AudioServer.get_bus_index("Dialogue")), "Dialogue bus muted")
	_check(AudioServer.get_bus_send(sfx_bus) == &"Master", "buses send to Master")
	s.set_volume("bogus", 0.5)
	_check(not s.volumes.has("bogus"), "unknown audio kind ignored")
	var t: Node = load("res://scripts/game_settings.gd").new()
	t.path = s.path
	t.load_settings()
	_check(is_equal_approx(t.get_volume("sfx"), 0.25) and t.is_muted("dialogue"), "audio settings saved")
	_check(not t.cinematics and not t.camera_glide and not t.captions, "gameplay settings saved")
	_check(t.bus_for("dialogue") == &"Dialogue" and t.bus_for("music") == &"Music" and t.bus_for("whatever") == &"SFX", "bus_for")
	s.set_volume("sfx", 0.0)
	_check(AudioServer.is_bus_mute(sfx_bus), "zero volume mutes the bus")
	s.set_volume("sfx", 1.0)
	s.set_muted("dialogue", false)
	DirAccess.remove_absolute(s.path)
	s.free()
	t.free()

func _test_bar() -> void:
	var settings := _settings_node()   # not in the tree: its _ready resizes the window
	var bar := GK3OptionBar.new()
	bar.set_layout_text(LAYOUT)
	bar.settings = settings
	bar.state_provider = func() -> Dictionary: return _live
	bar.text_lookup = func(key: String) -> String: return { "tb_camera": "Room cameras", "CinematicDisable": "off!" }.get(key, "")
	var thumbs: Array = [ImageTexture.create_from_image(Image.create(8, 6, false, Image.FORMAT_RGB8)), ImageTexture.create_from_image(Image.create(8, 6, false, Image.FORMAT_RGB8))]
	bar.camera_thumbnails = func() -> Array: return thumbs
	root.add_child(bar)
	var events := []
	for sig in ["inventory_requested", "help_requested", "save_requested", "graphics_requested", "closed"]:
		var name: String = sig
		bar.connect(sig, func() -> void: events.append(name))
	var cameras := []
	bar.camera_requested.connect(func(i: int) -> void: cameras.append(i))
	var cine := []
	bar.cinematics_changed.connect(func(on: bool) -> void: cine.append(on))

	bar.open({ "score": 12, "max_score": 965, "timeblock_name": "Day 2, 2:00 PM", "cinematics": true }, Vector2(320, 240))
	_check(bar.is_showing(), "open: showing")
	_check(bar._score.text == "012/965" and bar._day.text == "Day 2" and bar._time.text == "2:00 PM", "open: score/day/time")
	_check(bar._bar.position == Vector2(194, 202), "open: centered on the mouse")
	_check(bar._buttons["closed"].visible and not bar._buttons["open"].visible and not bar._buttons["invExit"].visible, "inventory closed: 'closed' button")
	_check(not bar._buttons["currInv"].visible, "no active item: no item button")
	_check(bar._buttons["hint"].visible and not bar._buttons["radio"].visible, "hint button outside 309P")
	_check(bar._buttons["hint"].disabled, "hint disabled off the driving map")
	_check(bar._buttons["cine"].visible and not bar._buttons["cineoff"].visible, "cinematics on: 'turn off' button")
	_check(bar._buttons["camera"].tooltip_text == "Room cameras", "tooltips from tb_<id>")

	# Cameras dropdown: below the bar, a slot per thumbnail.
	bar._buttons["camera"].pressed.emit()
	_check(bar._cameras_section.visible and bar._cameras_section.position == Vector2(0, bar._bar.size.y), "cameras: below the bar")
	_check(bar._camera_slots[0].visible and bar._camera_slots[1].visible and not bar._camera_slots[2].visible, "cameras: one slot per view")
	bar._camera_slots[1].pressed.emit()
	_check(cameras == [1] and not bar.is_showing(), "camera pick: emits the index and closes")

	# Options -> advanced -> sound; cameras close when options open.
	bar.open({ "inventory_showing": true, "radio": true, "cinematics": false }, Vector2(320, 240))
	_check(bar._buttons["open"].visible and not bar._buttons["closed"].visible, "inventory showing: 'open' (close inventory) button")
	_check(bar._buttons["radio"].visible and not bar._buttons["hint"].visible, "309P: radio replaces the hint")
	_check(bar._buttons["cineoff"].visible, "cinematics off: 'turn on' button")
	bar._buttons["camera"].pressed.emit()
	bar._buttons["options"].pressed.emit()
	_check(bar._options_section.visible and not bar._cameras_section.visible, "options closes cameras")
	settings.set_volume("master", 0.5)
	bar._buttons["options"].pressed.emit()
	bar._buttons["options"].pressed.emit()
	_check(is_equal_approx(bar.get_slider_value("optSlider"), 0.5), "options: volume slider shows the master volume")
	bar._buttons["optAdvanced"].pressed.emit()
	_check(bar._advanced_section.visible and bar._advanced_section.position.y == bar._options_section.position.y + bar._options_section.size.y, "advanced: below options")
	bar._buttons["advOptSound"].pressed.emit()
	_check(bar._sound_section.visible, "sound section opens")
	bar._on_master_volume(0.75)
	_check(is_equal_approx(settings.get_volume("master"), 0.75) and is_equal_approx(bar.get_slider_value("optSoundGlobalSlider"), 0.75), "two master sliders stay in step")
	bar._toggles["soundOptGlobal"].toggled.emit(true)
	_check(settings.is_muted("master"), "mute toggle -> settings")
	bar._buttons["advOptGame"].pressed.emit()
	_check(bar._game_section.visible and not bar._sound_section.visible, "game section replaces sound")
	bar._toggles["gameOptCaptions"].toggled.emit(false)
	_check(not settings.captions, "captions toggle -> settings")
	bar._buttons["options"].pressed.emit()
	_check(not bar._advanced_section.visible and not bar._game_section.visible, "closing options closes its subsections")

	# Cinematics toggle: no close, a notice, the other button.
	bar._buttons["cineoff"].pressed.emit()
	_check(cine == [true] and bar.is_showing() and bar._buttons["cine"].visible, "cinematics on: stays open, button swaps")
	bar._buttons["cine"].pressed.emit()
	_check(cine == [true, false] and bar._notice.visible and bar._notice.text == "off!", "cinematics off: notice text")

	# During an action / on the driving map.
	_live = { "action_playing": true, "driving_screen": false, "hint_available": true }
	bar._update_interactable()
	_check(bar._buttons["options"].disabled and bar._buttons["closed"].disabled and bar._buttons["help"].disabled, "action: options/inventory/help disabled")
	_check(bar._buttons["hint"].disabled and not bar._buttons["cine"].disabled, "action: hint off, cinematics still on")
	_live = { "action_playing": false, "driving_screen": true, "hint_available": true }
	bar._update_interactable()
	_check(not bar._buttons["hint"].disabled and bar._buttons["cine"].disabled, "driving map: hint on, cinematics off")
	_live = { "action_playing": false, "driving_screen": false, "hint_available": false }

	# Buttons that close the bar emit after closing.
	events.clear()
	bar.open({}, Vector2(100, 100))
	bar._buttons["help"].pressed.emit()
	_check(events == ["closed", "help_requested"] and not bar.is_showing(), "help: closes, then emits")
	bar.open({}, Vector2(100, 100))
	bar._buttons["options"].pressed.emit()
	bar._buttons["optAdvanced"].pressed.emit()
	bar._buttons["advOptGraphics"].pressed.emit()
	_check(events.has("graphics_requested") and not bar.is_showing(), "graphics: opens the options panel")

	# Any key closes.
	bar.open({}, Vector2(100, 100))
	var key := InputEventKey.new()
	key.pressed = true
	key.physical_keycode = KEY_A
	bar._input(key)
	_check(not bar.is_showing(), "any key closes")
	settings.set_captions(true)
	settings.set_cinematics(true)
	settings.set_muted("master", false)
	settings.set_volume("master", 1.0)
	DirAccess.remove_absolute(settings.path)
	bar.queue_free()
	settings.free()
