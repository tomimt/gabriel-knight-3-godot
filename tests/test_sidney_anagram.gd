extends SceneTree

# Checks for scripts/sidney_anagram.gd (GK3SidneyAnagram; GK3.exe FUN_006238f2 /
# FUN_00626342 / FUN_00624c1c / FUN_0062507b / FUN_006255dc / FUN_006257ca) and
# the parser gate in GK3SidneyAnalyze (FUN_0061f640: timeblock index >= 14).
# Run with: godot --headless --path <project> --script res://tests/test_sidney_anagram.gd

var checks := 0
var failures := 0
var log: Array = []
var state := {}
var timeblock := "310A"
var text := {}

func check(cond: bool, label: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("FAIL: " + label)

func _init() -> void:
	_test()
	print("sidney_anagram tests: %d checks, %d failures" % [checks, failures])
	quit(failures)

func _make() -> GK3SidneyScreen:
	text = { "ArcadiaText": "Et in Arcadia Ego Sum", "ArcadiaText2": "Et in Arcadia Ego", "FinalWord": "Iesu (Jesus)",
		"CorrectMsg": "%s %s %s, Iesu.", "Parsing": "Parsing:" }
	for i in 161:
		text["Word%d" % (i + 1)] = "Xyzzy (Nothing)"
	for i in 36:
		text["WordB%d" % (i + 1)] = "Ego (I)"
	text["Word13"] = "Arcam (Tomb)"
	text["Word41"] = "Dei (God)"
	text["Word147"] = "Tango (I Touch)"
	text["Word12"] = "Arca (Ark)"
	text["Word95"] = "I Tego (I Conceal)"
	text["Word20"] = "Sum (I am)"
	var s := GK3SidneyScreen.new()
	s.files = GK3SidneyFiles.new()
	s.text_lookup = func(_section: String, key: String) -> String: return str(text.get(key, key))
	s.run_sheep = func(src: String, done: Callable) -> void:
		log.append(src.replace("wait StartDialogue(\"", "").replace("\", 1)", "").replace("\", 2)", ""))
		if done.is_valid():
			done.call()
	s.play_sound = func(_n: String) -> void: pass
	s.loop_sound = func(n: String) -> void: log.append("loop " + n)
	s.stop_sound = func(n: String) -> void: log.append("stop " + n)
	s.ego_name = func() -> String: return "Grace"
	s.get_timeblock = func() -> String: return timeblock
	var a := GK3SidneyAnalyze.new()
	a.get_flag = func(n: String) -> bool: return bool(state.get("flag_" + n, false))
	a.set_flag = func(n: String) -> void:
		state["flag_" + n] = true
		log.append("flag " + n)
	a.get_var = func(n: String) -> int: return int(state.get("var_" + n, 0))
	a.set_var = func(n: String, v: int) -> void: state["var_" + n] = v
	a.change_score = func(e: String) -> void: log.append("score " + e)
	s.analyze = a
	get_root().add_child(s)
	s.open()
	return s

func _run(p: GK3SidneyAnagram, seconds: float) -> void:
	var t := 0.0
	while t < seconds:
		p.advance(0.125)
		t += 0.125

func _test() -> void:
	check(GK3SidneyAnagram.latin("I Tego (I Conceal)") == "I Tego" and GK3SidneyAnagram.latin("Arcam (Tomb)") == "Arcam", "Latin part of a word entry")
	var s := _make()
	var a := s.analyze
	var p := a.anagram
	s.files.add_file(GK3SidneyAnalyze.ARCADIA)
	s.press_main("ANALYZE")
	a.open_file(GK3SidneyAnalyze.ARCADIA)
	a.analyze()
	check(a.state == "text", "Arcadia text open")

	# Gate: timeblock index 14 (312P).
	log.clear()
	a.anagram_parser()
	check(log == ["02o3h2z951"] and not p.is_showing(), "310A: not yet")
	timeblock = "312P"

	# Short text: 14 letters, 36 words.
	log.clear()
	a.anagram_parser()
	check(p.is_showing() and not a._text_window.visible and state.has("flag_StartArcadiaAnagram"), "parser opens; text window hidden; StartArcadiaAnagram")
	check(p.letters == "ETINARCADIAEGO" and p.words.size() == 36 and p.locked and p.found == 0, "Et in Arcadia Ego: 14 letters, 36 words")
	_run(p, 2.0)
	check(p.rows[0] == "LatinMsg" and p.rows[1] == "Latin2Msg" and log.has("loop SIDANAGRAMSCRAMBLE.WAV") and p.found == 0, "after 2 s: Latin messages, scramble sound")
	_run(p, 4.0 + 0.25 * 10)
	check(p.found >= 9 and p.found <= 11, "words found every 250 ms after 4 s")
	_run(p, 0.25 * 30)
	check(p.found == 36 and p.rows[2] == "SelectMsg" and not p.locked and log.has("stop SIDANAGRAMSCRAMBLE.WAV"), "all 36 found: SelectMsg, input on")
	# Every word is "Ego"; the text has one G, so after one pick none is left.
	p.select_word(0)
	check(p.phrase == [0] and p.remaining() == "TINARCADIAE", "Ego picked: its letters used")
	check(p._slot_labels[0].text == "Ego" and not bool(p.shown[1]), "phrase slot shows the Latin word; unspellable words go")
	check(not p.any_word_left() and p.done and p.locked and p.rows[3] == "CheckingMsg", "no word left: checking")
	p.select_word(1)
	check(p.phrase == [0], "hidden words can't be picked")
	_run(p, 3.0)
	check(p.rows[4] == "NoMatchMsg", "no match after 3 s")
	log.clear()
	_run(p, 2.0)
	check(log == ["02OFT2ZRO4"] and not p.locked, "02OFT2ZRO4 after 2 s more")
	p.erase()
	check(p.phrase.is_empty() and p.rows[3] == "" and p.rows[4] == "" and bool(p.shown[1]), "erase: last word back, rows 3-5 cleared")
	p.exit()
	check(not p.is_showing() and a._text_window.visible, "exit: text window back")

	# Full text: 161 words, the solution.
	state["flag_ArcadiaComplete"] = true
	for sign in ["Aquarius", "Pisces", "Aries", "Taurus", "Gemini", "Cancer", "Leo", "Virgo", "Libra", "Scorpio"]:
		state["flag_" + sign] = true
	log.clear()
	a.anagram_parser()
	check(p.letters == "ETINARCADIAEGOSUM" and p.words.size() == 161, "Et in Arcadia Ego Sum: 17 letters, 161 words")
	_run(p, 6.0 + 0.125 * 162)
	check(p.found == 161 and not p.locked, "161 words found at 125 ms")
	p.select_word(146)
	p.select_word(12)
	check(p.phrase == [146, 12] and not p.done, "Tango, Arcam")
	p.erase()
	p.select_word(12)
	p.select_word(40)
	check(p.done and p.locked and p.rows[3] == "CheckingMsg" and p.remaining() == "IESU", "Tango Arcam Dei: checking, IESU left")
	check(state.has("flag_Ophiuchus") and int(state.get("var_LSRState", 0)) == 11, "Ophiuchus at the final scramble: LSRState 11")
	_run(p, 5.0 + 1.5 * 3 + 0.125)
	check(p.rows[4] == "MatchMsg" and p.revealed.size() == 4, "letters revealed, MatchMsg")
	var shown := ""
	for i in p.letters.length():
		if p.revealed.has(i):
			shown += str(p.revealed[i])
	check(shown == "IESU", "revealed as I, E, S, U")
	_run(p, 2.0)
	check(p.phrase.back() == -1 and p._slot_labels[3].text == "Iesu", "final word in the next slot")
	_run(p, 2.0)
	check(p.rows[5] == "Tango Arcam Dei, Iesu.", "CorrectMsg with the picked words")
	_run(p, 4.0)
	check(p.rows[6] == "RebusMsg" and p.rows[7] == "TransMsg", "rebus + translation")
	log.clear()
	_run(p, 2.0)
	check(log.has("score e_sidney_analysis_complete_anagram") and log.has("02OFT2ZRNA") and not p.locked, "solved: score + 02OFT2ZRNA")

	# Wrong words on the full text: all letters used -> 02oft2zbc1.
	p.exit()
	a.anagram_parser()
	_run(p, 6.0 + 0.125 * 162)
	log.clear()
	p.select_word(94)   # I Tego: ITEGO
	p.select_word(11)   # Arca
	p.select_word(19)   # Sum
	check(p.remaining() == "NDIAE" and not p.done and bool(p.shown[40]), "I Tego Arca Sum: NDIAE left, Dei still spellable")
	p.select_word(40)
	check(p.remaining() == "NA" and p.done and p.rows[3] == "CheckingMsg", "fewer than 3 letters: checking")
	_run(p, 5.0)
	p.erase()
	p.erase()
	p.erase()
	p.erase()
	check(p.phrase.is_empty() and p.remaining().length() == 17, "erase back to empty")
	a.hide()
	check(not p.is_showing(), "hidden with the Analyze screen")
