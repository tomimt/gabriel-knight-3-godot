extends SceneTree

# Standalone checks for scripts/timeblock_screen.gd with fake textures.
# Run with: godot --headless --path <project> --script res://tests/test_timeblock_screen.gd

var _failures := 0
var _checks := 0

func _init() -> void:
	_run()
	print("timeblock_screen tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _tex(w: int, h: int) -> Texture2D:
	return ImageTexture.create_from_image(Image.create(w, h, false, Image.FORMAT_RGBA8))

func _run() -> void:
	var requested := []
	var sounds := []
	var screen := GK3TimeblockScreen.new()
	screen.texture_loader = func(n: String) -> Texture2D:
		requested.append(n.to_upper())
		if n.to_upper().begins_with("D102P_"):
			return _tex(300, 40)
		if n.to_upper().begins_with("TB_"):
			return _tex(81, 26)
		return _tex(640, 480) if n.to_upper() == "TBT102P" else null
	screen.text_loader = func(asset: String) -> String:
		return "Sequence Type=Series\nSprite List=d102p_01,d102p_02, d102p_03\n" if asset == "D102P.SEQ" else ""
	screen.play_sound = func(s: String) -> void: sounds.append(s)
	root.add_child(screen)
	var continued := [0]
	screen.continued.connect(func() -> void: continued[0] += 1)

	screen.show_timeblock("102p")
	_check(screen.is_showing() and "TBT102P" in requested, "background TBT<tb>")
	_check(screen._frames.size() == 3, "D<tb>.SEQ sprite list loaded (3 frames)")
	_check(screen._text.position == Vector2(8, 480 - 63 - 40), "text placed from the bottom-left table offset (102P = 8, 63)")
	_check(screen._continue.position == Vector2(90, 480 - 16 - 26) and screen._save.position == Vector2(180, 480 - 16 - 26), "Continue/Save positions")
	_check(sounds == ["CLOCKTIMEBLOCK.WAV"], "clock sound plays")
	_check(screen._save.disabled, "Save disabled until a save screen exists")
	screen._process(1.0)
	_check(screen._text.texture == screen._frames[2], "text sequence animates at 15 fps and holds the last frame")
	screen._continue.pressed.emit()
	_check(continued[0] == 1 and not screen.is_showing(), "Continue hides the screen and emits continued")

	sounds.clear()
	screen.show_timeblock("102P", true)
	_check(sounds.is_empty() and screen._text.texture == screen._frames[2], "loading a save: no clock, text fully shown")
	# New game: auto-continue after the timer, buttons hidden meanwhile.
	var before: int = continued[0]
	screen.show_timeblock("102P", false, 5.0)
	_check(screen._continue.disabled and screen._save.disabled, "timer: buttons disabled")
	_check(not screen._continue.visible and not screen._save.visible, "timer: buttons hidden (gengine)")
	screen._process(3.0)
	_check(screen.is_showing() and continued[0] == before, "still showing before the timer ends")
	screen._process(2.5)
	_check(not screen.is_showing() and continued[0] == before + 1, "continues by itself after 5 s (gengine StartGame)")
	screen.show_timeblock("102P")
	_check(screen._continue.visible and screen._save.visible and not screen._continue.disabled, "untimed card: buttons shown again")
	screen.free()
