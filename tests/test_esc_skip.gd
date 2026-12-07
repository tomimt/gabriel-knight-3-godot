extends SceneTree

# Esc skip pieces: GK3Animator.skip_yak (one-line mode), player_character
# skip_to_end (walk skip) and the GameSettings esc_skip option.
# Run with: godot --headless --path <project> --script res://tests/test_esc_skip.gd

var _failures := 0
var _checks := 0

const LINE1 := """[HEADER]
30
[SOUNDS]
2
0,E1A1.WAV,100
20,LATE.WAV,100
[OPTIONS]
1
0,FRAMERATE,15
[GK3]
5
1,SPEAKER,GABRIEL
2,CAPTION,Hello there.
10,LIPSYNCH,GABRIEL,MOUTH03
25,DIALOGUECUE
28,LIPSYNCH,GABRIEL,MOUTH00
"""

const LINE2 := """[HEADER]
20
[SOUNDS]
1
0,E1A2.WAV,100
[GK3]
2
1,SPEAKER,MOSELY
15,DIALOGUECUE
"""

func _init() -> void:
	_test_skip_yak()
	_test_setting()

# The walker needs to be inside the tree (global_position): first frame.
func _process(_delta: float) -> bool:
	_test_walk_skip()
	print("esc_skip tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)
	return true

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _test_skip_yak() -> void:
	var anims := { "E1A1.YAK": GK3Animation.parse(LINE1, "E1A1.YAK"), "E1A2.YAK": GK3Animation.parse(LINE2, "E1A2.YAK") }
	var animator := GK3Animator.new()
	animator.animation_loader = func(n: String) -> GK3Animation: return anims.get(n.to_upper())
	var sounds := []
	var events := []
	animator.sound_requested.connect(func(node: Dictionary) -> void: sounds.append(str(node.sound)))
	var dm := GK3DialogueManager.new()
	dm.start_yak = func(yak: String) -> bool: return animator.start(yak + ".YAK", { "is_yak": true })
	animator.gk3_event.connect(func(keyword: String, args: PackedStringArray, params: Dictionary) -> void:
		events.append(keyword + ":" + ",".join(args))
		dm.on_gk3_event(keyword, args, params))
	var done := [0]
	dm.start_dialogue("1A1", 2, true, func() -> void: done[0] += 1)
	_check(sounds == ["E1A1.WAV"] and animator.is_playing("E1A1.YAK"), "line 1 plays its VO")
	animator.advance(3.0 / 15.0)
	_check(events.has("CAPTION:Hello there."), "line 1 caption shown before the skip")

	events.clear()
	_check(animator.skip_yak() == "E1A1.YAK", "skip_yak ends the newest YAK and names it")
	_check(not animator.is_playing("E1A1.YAK"), "line 1 no longer plays")
	_check(events.has("DIALOGUECUE:") and events.has("LIPSYNCH:GABRIEL,MOUTH00"), "remaining cue and final mouth still run")
	_check(not sounds.has("LATE.WAV"), "the skipped YAK's later sounds don't play")
	_check(animator.is_playing("E1A2.YAK") and sounds.back() == "E1A2.WAV", "the cue started line 2")
	_check(dm.is_playing() and done[0] == 0, "dialogue not finished after line 1")

	events.clear()
	_check(animator.skip_yak() == "E1A2.YAK", "second skip ends line 2")
	_check(done[0] == 1 and not dm.is_playing(), "last line skipped -> dialogue finishes")
	_check(animator.skip_yak() == "", "nothing left to skip")

	# A YAK started directly (Sheep StartYak) gets its finish callback.
	var finished := [0]
	animator.start("E1A2.YAK", { "is_yak": true, "finish": func() -> void: finished[0] += 1 })
	animator.skip_yak()
	_check(finished[0] == 1, "skipping a StartYak YAK calls its finish")
	# Non-YAK animations are not skipped.
	animator.start("E1A1.YAK", {})
	_check(animator.skip_yak() == "" and animator.is_playing("E1A1.YAK"), "a non-YAK animation isn't a line")
	animator.free()

func _test_walk_skip() -> void:
	var body: CharacterBody3D = load("res://scripts/player_character.gd").new()
	root.add_child(body)
	body.collide = false
	var finished := [0]
	var target := Vector3(5.0, 0.0, 5.0)
	body.walk_path([Vector3(1.0, 0.0, 1.0), Vector3(3.0, 0.0, 1.0), target], func() -> void: finished[0] += 1, 1.25, true)
	_check(body.is_walking(), "walking")
	body.skip_to_end()
	_check(not body.is_walking() and finished[0] == 1, "skip_to_end finishes the walk once")
	_check(Vector2(body.global_position.x, body.global_position.z).distance_to(Vector2(5.0, 5.0)) < 0.001, "at the last waypoint")
	_check(is_equal_approx(body.rotation.y, 1.25), "facing the final yaw")
	body.skip_to_end()
	_check(finished[0] == 1, "skip when idle does nothing")
	body.queue_free()

func _test_setting() -> void:
	var s: Node = load("res://scripts/game_settings.gd").new()
	s.path = "user://test_esc_skip_settings.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(s.path))
	s.load_settings()
	_check(s.esc_skip == "action", "default: whole action (original)")
	s.set_esc_skip("line")
	s.set_esc_skip("bogus")
	_check(s.esc_skip == "line", "set line; unknown modes ignored")
	var t: Node = load("res://scripts/game_settings.gd").new()
	t.path = s.path
	t.load_settings()
	_check(t.esc_skip == "line", "saved and reloaded")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(s.path))
	s.free()
	t.free()
