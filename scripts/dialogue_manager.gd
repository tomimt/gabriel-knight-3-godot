extends RefCounted
class_name GK3DialogueManager

# GK3DialogueManager — dialogue lines from YAK animations (gengine
# DialogueManager). A "license plate" such as 1E4401IBI1 names a sequence: the
# last character is the first line's number (0-9, then A-Z = 10..35); each line
# is the localized YAK "E" + plate + number (E1E4401IBI1.YAK). A YAK is an ANM:
# VO sound, SPEAKER/CAPTION keywords, LIPSYNCH mouth frames, and a DIALOGUECUE
# that plays the next line (or finishes the request when no lines are left).
#
# Host callables:
#   start_yak(yak_name) -> bool      play a YAK animation (false = missing)
#   show_caption(text, speaker) / finish_caption()
#   show_timed_caption(text, speaker, seconds, anim)   SPEAKERCAPTION lines
#   speaker_changed(old, new, uses_fidgets)   talk/listen fidget switching

const LOCALE_PREFIX := "E"

var start_yak := Callable()
var show_caption := Callable()
var finish_caption := Callable()
var show_timed_caption := Callable()   # (text, speaker, seconds, anim)
var speaker_changed := Callable()

var speaker := ""
var _plate := ""
var _sequence := 0
var _remaining := 0
var _uses_fidgets := true
var _finish_callbacks: Array[Callable] = []


func is_playing() -> bool:
	return not _finish_callbacks.is_empty()

# gengine DialogueManager::StartDialogue.
func start_dialogue(license_plate: String, num_lines: int, play_fidgets: bool, done := Callable()) -> void:
	if license_plate.is_empty():
		if done.is_valid():
			done.call()
		return
	var plate := license_plate.to_upper()
	var seq_char := plate.substr(plate.length() - 1)
	_sequence = seq_char.to_int() if seq_char >= "0" and seq_char <= "9" else seq_char.unicode_at(0) - "A".unicode_at(0) + 10
	_plate = plate.substr(0, plate.length() - 1)
	_remaining = num_lines
	_uses_fidgets = play_fidgets
	_finish_callbacks.append(done)
	_play_next_line()

# gengine DialogueManager::ContinueDialogue.
func continue_dialogue(num_lines: int, play_fidgets: bool, done := Callable()) -> void:
	_remaining = num_lines
	_uses_fidgets = play_fidgets
	_finish_callbacks.append(done)
	_play_next_line()

static func yak_name(plate: String, sequence: int) -> String:
	var suffix := str(sequence) if sequence < 10 else char("A".unicode_at(0) + sequence - 10)
	return LOCALE_PREFIX + plate + suffix

func _play_next_line() -> void:
	_remaining -= 1
	var yak := yak_name(_plate, _sequence)
	_sequence += 1
	if not start_yak.is_valid() or not start_yak.call(yak):
		push_warning("GK3DialogueManager: couldn't load yak %s, skipping the line" % yak)
		trigger_cue()

# gengine TriggerDialogueCue: the YAK's DIALOGUECUE frame.
func trigger_cue() -> void:
	if finish_caption.is_valid():
		finish_caption.call()
	if _remaining <= 0:
		if not _uses_fidgets:
			speaker = ""
		_call_finish()
		return
	_play_next_line()

func _call_finish() -> void:
	if _finish_callbacks.is_empty():
		return
	var done: Callable = _finish_callbacks.pop_front()
	if done.is_valid():
		done.call()

# gengine SetSpeaker (YAK SPEAKER keyword).
func set_speaker(noun: String) -> void:
	if speaker.nocasecmp_to(noun) == 0:
		return
	var old := speaker
	speaker = noun
	if speaker_changed.is_valid():
		speaker_changed.call(old, noun, _uses_fidgets)

# YAK [GK3] keyword events from the animator (only YAK animations drive cues).
func on_gk3_event(keyword: String, args: PackedStringArray, params: Dictionary) -> void:
	match keyword:
		"SPEAKER":
			if not args.is_empty():
				set_speaker(args[0])
		"CAPTION":
			if show_caption.is_valid() and not args.is_empty():
				show_caption.call(", ".join(args), speaker)
		"SPEAKERCAPTION":
			# <frame>, SpeakerCaption, <end frame>, <noun>, <caption>: shown for
			# end - frame + 1 frames (GK3.exe FUN_004a2072), stacked with others.
			if args.size() >= 3:
				var frames := args[0].to_int() + 1 - int(params.get("frame", 0))
				var seconds := maxf(frames, 1) * float(params.get("frame_seconds", 1.0 / 15.0))
				if show_timed_caption.is_valid():
					show_timed_caption.call(", ".join(args.slice(2)), args[1], seconds, str(params.get("anim", "")))
				elif show_caption.is_valid():
					show_caption.call(", ".join(args.slice(2)), args[1])
		"DIALOGUECUE":
			trigger_cue()
		"DIALOGUE":
			if not args.is_empty():
				var plate := args[0]
				if plate.substr(0, 1).to_upper() == LOCALE_PREFIX:
					plate = plate.substr(1)
				start_dialogue(plate, 1, false)
