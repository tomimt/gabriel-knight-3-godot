extends SceneTree

# Checks for scripts/sidney_translate.gd (GK3SidneyTranslate; GK3.exe
# FUN_0065672f / FUN_00657d5a / FUN_00657ebc / FUN_00658005 / FUN_00656a79 /
# FUN_00657c7a and message 13) plus the shared Sidney popup: opening files,
# FROM/TO checks, translating, scores, the tape remarks, the Arcadia
# missing-word flow, and save state. Synthetic data.
# Run with: godot --headless --path <project> --script res://tests/test_sidney_translate.gd

var checks := 0
var failures := 0

const TEXT := """
[Main Screen]
HomeButton		= MAIN MENU
[Analyze Screen]
OKButton		= OK
YesButton		= YES
NoButton		= NO
[AddData Screen]
ScanItem27		= SUM_Note
ScanItem28		= Abbe_Tape
ScanItem29		= Buch_Tape
ScanItem30		= Arcad_Txt
ScanItem20		= Map
[Translate Screen]
ScreenName		= TRANSLATE
MenuName 		= OPEN
MenuItem1		= OPEN FILE
OpenFile		= ** Open File: %s **
Translating		= ** Translating from %s to English... **
English			= English
Latin			= Latin
French			= French
Italian			= Italian
From			= FROM:
To				= TO:
TranslateNow	= TRANSLATE NOW
NotTranslatable	= I am unable to translate this file.
WrongFrom		= Not recognized.
NoFurther		= No further translation available.
Updating		= Updating text file.
AbbeTape1		= Allo!
AbbeTape2		= Je regrette.
AbbeTapeT1		= Hello.
AbbeTapeT2		= I'm sorry.
BuchTape1		= Padre?
BuchTapeT1		= Father?
SUMScript1		= Sum
SUMScriptT1		= I am
ArcadiaText1	= Et in Arcadia Ego
ArcadiaTextT1	= And (while) in Arcadia I...
ArcSUMText1		= Et in Arcadia Ego Sum
ArcSUMTextT1	= I am also (even) in Arcadia.
Subject			= INCOMPLETE SENTENCE.
Question		= Do you want to add text?
Yes				= YES
No				= NO
Input			= String to append:
BadInput1		= Not recognized with that string.
BadInput2		= Try another string?
"""

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test()
	print("sidney_translate tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

func _make(log: Array, state: Dictionary) -> GK3SidneyScreen:
	var t := GK3SidneyFiles.parse_text(TEXT)
	var s := GK3SidneyScreen.new()
	s.files = GK3SidneyFiles.new()
	s.text_lookup = func(section: String, key: String) -> String: return str(t.get(section.to_lower(), {}).get(key.to_lower(), ""))
	s.files.text_lookup = s.text_lookup
	s.run_sheep = func(src: String, done: Callable) -> void:
		log.append("sheep " + src)
		if done.is_valid():
			done.call()
	s.play_sound = func(_n: String) -> void: pass
	s.ego_name = func() -> String: return str(state.get("ego", "Grace"))
	s.get_flag = func(n: String) -> bool: return bool(state.get("flag_" + n, false))
	s.set_flag = func(n: String, on: bool) -> void: state["flag_" + n] = on
	var tr := GK3SidneyTranslate.new()
	tr.get_flag = s.get_flag
	tr.set_flag = func(n: String) -> void: state["flag_" + n] = true
	tr.change_score = func(e: String) -> void: log.append("score " + e)
	tr.ego_name = s.ego_name
	s.translate = tr
	get_root().add_child(s)
	s.open()
	return s

func _dialogue(log: Array, id: String) -> bool:
	return log.has("sheep wait StartDialogue(\"%s\", 1)" % id)

func _test() -> void:
	var log: Array = []
	var state := {}
	var s := _make(log, state)
	var tr := s.translate
	for id in [19, 26, 27, 28, 29]:
		s.files.add_file(id)
	s.press_main("TRANSL")
	check(tr.is_showing() and not tr._window.visible, "Translate opens with no file")
	check(tr.from_language == GK3SidneyTranslate.ENGLISH and tr.to_language == GK3SidneyTranslate.LATIN, "defaults English -> Latin")
	# Opening.
	tr.open_from_list(19)
	check(tr.popup.is_open() and tr.popup.message.text == "I am unable to translate this file.", "the map isn't translatable")
	tr.popup.hide_popup()
	state.ego = "Gabriel"
	tr.open_from_list(29)
	check(_dialogue(log, "02O4Z2ZZ81") and tr.file_id != 29, "Gabriel won't open the Arcadia text")
	state.ego = "Grace"
	tr.open_from_list(27)
	check(tr._window.visible and tr._header.text == "Abbe_Tape", "Abbe tape open")
	check(tr.lines == ["** Open File: Abbe_Tape **", "", "Allo!", "Je regrette."], "source lines")
	# Wrong FROM / TO.
	tr.translate_now()
	check(tr.popup.is_open() and tr.popup.message.text == "Not recognized.", "wrong FROM language")
	tr.popup.hide_popup()
	tr.set_from(GK3SidneyTranslate.FRENCH)
	tr.translate_now()
	check(_dialogue(log, "02oc02zq91"), "Grace: in English please")
	state.ego = "Gabriel"
	tr.translate_now()
	check(_dialogue(log, "02OC02ZFH1"), "Gabriel: in English please")
	# Translating as Gabriel: remark after 2 s, flag then.
	tr.set_to(GK3SidneyTranslate.ENGLISH)
	log.clear()
	tr.translate_now()
	check(tr.lines.slice(4) == ["", "** Translating from French to English... **", "", "Hello.", "I'm sorry."], "translation appended")
	check(log.has("score e_sidney_translate_tape_abbe") and tr.translated, "score + translated")
	check(not state.get("flag_TranslatedAbbeTape", false), "tape flag not set yet")
	tr.advance(1.9)
	check(not _dialogue(log, "02od95epf2"), "remark waits 2 s")
	tr.advance(0.2)
	check(_dialogue(log, "02od95epf2") and state.get("flag_TranslatedAbbeTape", false), "Gabriel's remark + flag")
	tr.translate_now()
	check(tr.popup.is_open() and tr.popup.message.text == "No further translation available.", "no further translation")
	tr.popup.hide_popup()
	# Reopening keeps the languages; Grace gets no remark.
	state.ego = "Grace"
	tr.open_from_list(28)
	check(tr.from_language == GK3SidneyTranslate.FRENCH and tr.to_language == GK3SidneyTranslate.ENGLISH, "languages kept on open")
	tr.set_from(GK3SidneyTranslate.ITALIAN)
	log.clear()
	tr.translate_now()
	tr.advance(2.5)
	check(log.has("score e_sidney_translate_tape_buchelli") and not _dialogue(log, "02o945epf2") and not state.get("flag_TranslatedBuchTape", false), "Grace: no remark, no flag")
	# SUM note.
	tr.open_from_list(26)
	tr.set_from(GK3SidneyTranslate.LATIN)
	tr.translate_now()
	check(tr.lines.back() == "I am" and log.has("score e_sidney_translate_sum"), "SUM note")
	# Arcadia.
	tr.open_from_list(29)
	check(state.get("flag_ArcadiaTranslated", false), "opening the Arcadia text sets ArcadiaTranslated")
	log.clear()
	tr.translate_now()
	check(tr.lines.back() == "And (while) in Arcadia I..." and not log.has("score e_sidney_translate_arcadia"), "Arcadia translated, no score yet")
	check(tr.popup.is_open() and tr.popup.buttons.yes.visible and tr.popup.message.text.contains("INCOMPLETE SENTENCE."), "asks to add text")
	tr.popup.buttons.yes.activated.emit()
	check(tr.popup.is_open() and tr.popup.input.visible, "text input")
	tr.popup.submit("ego")
	check(tr.popup.is_open() and tr.popup.message.text.begins_with("Not recognized with that string."), "wrong string")
	tr.popup.buttons.yes.activated.emit()
	check(tr.popup.input.visible, "try again")
	tr.popup.submit("SUM")
	check(state.get("flag_ArcadiaComplete", false) and _dialogue(log, "02OFS2ZPF5") and log.has("score e_sidney_translate_arcadia"), "sentence completed")
	check(tr.lines.slice(-7) == ["", "Et in Arcadia Ego Sum", "", "** Translating from Latin to English... **", "", "I am also (even) in Arcadia.", ""] or tr.lines.has("I am also (even) in Arcadia."), "full sentence translated")
	check(tr.lines.back() == "Updating text file.", "updating line")
	tr.translate_now()
	check(tr.popup.message.text == "No further translation available.", "complete: no further translation")
	tr.popup.hide_popup()
	tr.open_from_list(29)
	check(tr.lines.has("Et in Arcadia Ego Sum"), "reopened: the completed sentence")
	# Arcadia retranslated while incomplete reopens first.
	state["flag_ArcadiaComplete"] = false
	tr.open_from_list(29)
	tr.translate_now()
	tr.popup.buttons.no.activated.emit()
	tr.translate_now()
	check(tr.lines.count("** Open File: Arcad_Txt **") == 1 and tr.popup.is_open(), "incomplete: translate again from a fresh view")
	tr.popup.hide_popup()
	# State.
	var other := GK3SidneyTranslate.new()
	other.set_state(tr.get_state())
	check(other.file_id == 29 and other.translated, "state round trip")
	# Files button route opens Translate with the file.
	s.close()
	s.open()
	s.press_main("FILES")
	s.select_file(27)
	check(tr.is_showing() and tr.file_id == 27, "a tape from Files opens Translate")
	s.queue_free()
