extends SceneTree

# Standalone checks for scripts/dialogue_manager.gd (YAK sequencing, cues,
# captions, speakers) with fake YAK playback.
# Run with: godot --headless --path <project> --script res://tests/test_dialogue.gd

var _failures := 0
var _checks := 0

func _init() -> void:
	_run()
	print("dialogue tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _run() -> void:
	_check(GK3DialogueManager.yak_name("1E4401IBI", 1) == "E1E4401IBI1", "yak name: E + plate + line")
	_check(GK3DialogueManager.yak_name("ABC", 10) == "EABCA" and GK3DialogueManager.yak_name("ABC", 35) == "EABCZ", "line numbers 10..35 are A..Z")

	var dm := GK3DialogueManager.new()
	var played := []
	var missing := ["E1E4401IBI3"]
	dm.start_yak = func(yak: String) -> bool:
		if yak in missing:
			return false
		played.append(yak)
		return true
	var captions := []
	dm.show_caption = func(text: String, speaker: String) -> void: captions.append([text, speaker])
	var finished_captions := [0]
	dm.finish_caption = func() -> void: finished_captions[0] += 1
	var speakers := []
	dm.speaker_changed = func(old: String, new: String, fidgets: bool) -> void: speakers.append([old, new, fidgets])

	var done := [0]
	dm.start_dialogue("1E4401IBI1", 2, true, func() -> void: done[0] += 1)
	_check(played == ["E1E4401IBI1"] and dm.is_playing(), "first line plays")
	dm.on_gk3_event("SPEAKER", PackedStringArray(["JEAN"]), {})
	dm.on_gk3_event("CAPTION", PackedStringArray(["Ah!  You must be Monsieur Knight", "room 25."]), {})
	_check(speakers == [["", "JEAN", true]] and captions == [["Ah!  You must be Monsieur Knight, room 25.", "JEAN"]], "speaker change + caption pieces rejoined with ', '")
	dm.on_gk3_event("DIALOGUECUE", PackedStringArray(), {})
	_check(played == ["E1E4401IBI1", "E1E4401IBI2"] and done[0] == 0 and finished_captions[0] == 1, "cue -> next line")
	dm.on_gk3_event("DIALOGUECUE", PackedStringArray(), {})
	_check(done[0] == 1 and not dm.is_playing() and dm.speaker == "JEAN", "last cue finishes the request (speaker kept with fidgets)")

	# Continue picks up the sequence; a missing YAK is skipped.
	dm.continue_dialogue(2, false, func() -> void: done[0] += 10)
	_check(played.back() == "E1E4401IBI4", "continue: line 3 is missing and skipped, line 4 plays")
	dm.on_gk3_event("DIALOGUECUE", PackedStringArray(), {})
	_check(done[0] == 11 and dm.speaker == "", "no-fidget dialogue clears the speaker at the end")

	# DIALOGUE keyword starts another plate (one line), with or without the E prefix.
	dm.on_gk3_event("DIALOGUE", PackedStringArray(["E2B4401XYZ1"]), {})
	_check(played.back() == "E2B4401XYZ1", "DIALOGUE node starts a one-line dialogue")
	dm.on_gk3_event("DIALOGUECUE", PackedStringArray(), {})
	_check(not dm.is_playing(), "nested dialogue finished")
	dm.on_gk3_event("SPEAKERCAPTION", PackedStringArray(["80", "GABRIEL", "Thanks."]), {})
	_check(captions.back() == ["Thanks.", "GABRIEL"], "SPEAKERCAPTION: end frame, speaker, text")
	# With a timed-caption host: shown for end - frame + 1 frames (GK3.exe FUN_004a2072).
	var timed := []
	dm.show_timed_caption = func(text: String, who: String, seconds: float, anim: String) -> void:
		timed.append([text, who, seconds, anim])
	dm.on_gk3_event("SPEAKERCAPTION", PackedStringArray(["452", "WILKES", "Hey", " Girlie."]), { "frame": 330, "frame_seconds": 1.0 / 30.0, "anim": "205PEND.YAK" })
	_check(timed.size() == 1 and timed[0][0] == "Hey,  Girlie." and timed[0][1] == "WILKES", "timed SPEAKERCAPTION text (commas rejoined), speaker")
	_check(timed.size() == 1 and absf(float(timed[0][2]) - 123.0 / 30.0) < 0.001 and timed[0][3] == "205PEND.YAK", "123 frames at 30 fps, anim name")
	dm.on_gk3_event("SPEAKERCAPTION", PackedStringArray(["10", "GRACE", "x"]), { "frame": 40 })
	_check(timed.size() == 2 and absf(float(timed[1][2]) - 1.0 / 15.0) < 0.001, "end before start -> one frame (default 15 fps)")
