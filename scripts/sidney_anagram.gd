extends RefCounted
class_name GK3SidneyAnagram

# GK3SidneyAnagram — Analyze > TEXT > ANAGRAM PARSER on the Arcadia text
# (Ophiuchus). Ported from GK3.exe: FUN_006238f2 (open), FUN_00626342 (timer
# messages), FUN_006243dc (words found), FUN_0062452f (scramble ends),
# FUN_00624c1c (word picked), FUN_0062507b (ERASE), FUN_00625a6e / FUN_00625e57
# (letters and spellable words), FUN_006255dc / FUN_006257ca (final scramble).
# Layout after gengine SidneyAnagramParser (600x319 window).
#
# - Opening: "Et in Arcadia Ego Sum" with 161 words (Word#) once ArcadiaComplete
#   is set, else "Et in Arcadia Ego" with 36 (WordB#). After 2 s LatinMsg and
#   Latin2Msg, the letters scramble (SIDANAGRAMSCRAMBLE.WAV loops); after 4 s
#   more a word is found every 125 ms (161) / 250 ms (36); then SelectMsg.
# - Picking a word puts its Latin part in the next phrase slot and uses up its
#   letters; words that can't be spelled from the rest disappear.
# - Then, once per opening: with the full text and words 13, 41 and 147
#   (Arcam, Dei, Tango) picked, the four letters left scramble (Ophiuchus is set)
#   and resolve to IESU one by one: MatchMsg, the final word, CorrectMsg,
#   RebusMsg, TransMsg, e_sidney_analysis_complete_anagram and 02OFT2ZRNA.
#   All letters used otherwise: 02oft2zbc1. Fewer than 3 letters or no word
#   left: CheckingMsg, NoMatchMsg, 02OFT2ZRO4. (The exe's TryAgain branch
#   tests a byte nothing sets.)

const WINDOW_SIZE := Vector2(600, 319)
const MAX_LETTERS := 17
const MAX_SLOTS := 10
const SOLUTION := [12, 40, 146]          # Word13 Arcam, Word41 Dei, Word147 Tango (0-based)
const FINAL_LETTERS := "IESU"
const ROW_HEIGHT := 16.0
const SCRAMBLE_SOUND := "SIDANAGRAMSCRAMBLE.WAV"

var analyze: GK3SidneyAnalyze
var complete := false
var letters := ""              # the text's letters, upper case, no spaces
var used: Array = []           # per letter
var words: Array = []          # word list entries ("Latin (English)")
var shown: Array = []          # per word: in the list
var found := 0                 # words found so far
var phrase: Array = []         # picked word indexes (-1 = the final word)
var rows: Array = []           # message rows 0-7
var done := false              # exe +0xd10: a result was reached this opening
var locked := true             # input off (FUN_0064a3f9 / FUN_0064a472)
var scrambling: Array = []     # per letter: shows random letters
var revealed := {}             # letter index -> the final letter shown there
var _timers: Array = []        # [[seconds, callable]]
var _on_exit := Callable()
var _showing := false
var _rng := RandomNumberGenerator.new()

var _window: Control
var _parsing: Label
var _letter_labels: Array = []
var _word_list: VBoxContainer
var _scroll: ScrollContainer
var _row_labels: Array = []
var _slot_labels: Array = []
var _erase: GK3SidneyScreen.SidButton
var _exit: GK3SidneyScreen.SidButton
var _scramble_timer := 0.0


func _t(key: String) -> String:
	return analyze._t(key)

func _screen() -> GK3SidneyScreen:
	return analyze.screen

func is_showing() -> bool:
	return _showing

static func latin(entry: String) -> String:
	var cut := entry.find("(")
	return (entry.substr(0, cut) if cut >= 0 else entry).strip_edges()

static func _letters_of(text: String) -> String:
	return text.replace(" ", "").to_upper()


# ---- Logic ----

func open(full_text: bool, on_exit := Callable()) -> void:
	if _showing:
		return
	_showing = true
	_on_exit = on_exit
	complete = full_text
	var text := _t("ArcadiaText") if complete else _t("ArcadiaText2")
	letters = _letters_of(text).substr(0, MAX_LETTERS)
	used = []
	scrambling = []
	for i in letters.length():
		used.append(false)
		scrambling.append(false)
	var count := 161 if complete else 36
	words = []
	shown = []
	for i in count:
		words.append(_t(("Word%d" if complete else "WordB%d") % (i + 1)))
		shown.append(false)
	found = 0
	phrase = []
	rows = ["", "", "", "", "", "", "", ""]
	done = false
	locked = true
	revealed = {}
	_timers.clear()
	analyze._set_on("StartArcadiaAnagram")
	if _window != null:
		_parsing.text = _t("Parsing") + " " + text
		_window.visible = true
	_refresh()
	_after(2.0, _intro)

# Message 6: the Latin messages, the scramble, the word search 4 s later.
func _intro() -> void:
	_set_row(0, _t("LatinMsg"))
	_set_row(1, _t("Latin2Msg"))
	for i in letters.length():
		scrambling[i] = true
	_loop_sound(true)
	_after(4.0, _find_word)

# Message 7 (FUN_006243dc): one more word found.
func _find_word() -> void:
	if found < words.size():
		shown[found] = true
		found += 1
		_refresh()
	if found < words.size():
		_after(0.125 if words.size() > 160 else 0.25, _find_word)
	else:
		_end_scramble()

# FUN_0062452f: the letters settle, SelectMsg, input on.
func _end_scramble() -> void:
	for i in letters.length():
		scrambling[i] = false
	_loop_sound(false)
	_set_row(2, _t("SelectMsg"))
	locked = false
	_refresh()

func remaining() -> String:
	var out := ""
	for i in letters.length():
		if not bool(used[i]):
			out += letters[i]
	return out

func can_spell(entry: String) -> bool:
	var pool := remaining()
	for c in _letters_of(latin(entry)):
		var k := pool.find(c)
		if k < 0:
			return false
		pool = pool.erase(k, 1)
	return true

# Used letters follow the picked words (left to right, first free match);
# words in the list are those found that can still be spelled.
func _update_letters() -> void:
	for i in used.size():
		used[i] = false
	for w in phrase:
		var word := FINAL_LETTERS if int(w) < 0 else _letters_of(latin(words[int(w)]))
		for c in word:
			for i in letters.length():
				if not bool(used[i]) and letters[i] == c:
					used[i] = true
					break
	for i in found:
		shown[i] = can_spell(words[i])

func any_word_left() -> bool:
	for i in found:
		if bool(shown[i]):
			return true
	return false

# FUN_00624c1c.
func select_word(index: int) -> void:
	if locked or index < 0 or index >= found or not bool(shown[index]) or phrase.size() >= MAX_SLOTS:
		return
	phrase.append(index)
	_update_letters()
	_refresh()
	var left := remaining().length()
	if complete and not done and _solved():
		done = true
		locked = true
		_set_row(3, _t("CheckingMsg"))
		_final_scramble()
	elif left == 0 and not done:
		_screen().run_dialogue("02oft2zbc1", 1)
	elif (left < 3 or not any_word_left()) and not done:
		done = true
		locked = true
		_set_row(3, _t("CheckingMsg"))
		_after(3.0, func() -> void:
			_set_row(4, _t("NoMatchMsg"))
			_after(2.0, func() -> void:
				locked = false
				_refresh()
				_screen().run_dialogue("02OFT2ZRO4", 1)))

func _solved() -> bool:
	for w in SOLUTION:
		if not phrase.has(w):
			return false
	return true

# FUN_006255dc / FUN_006257ca: the letters left scramble for 5 s, then turn
# into I, E, S, U every 1.5 s.
func _final_scramble() -> void:
	var left: Array = []
	for i in letters.length():
		if not bool(used[i]):
			left.append(i)
	for i in left:
		scrambling[i] = true
	_loop_sound(true)
	analyze.lsr_flag("Ophiuchus")
	_refresh()
	_after(5.0, _reveal.bind(left, 0))

func _reveal(left: Array, n: int) -> void:
	if n < left.size():
		var i: int = left[n]
		scrambling[i] = false
		revealed[i] = FINAL_LETTERS[mini(n, 3)]
		_refresh()
	if n < 3 and n + 1 < left.size():
		_after(1.5, _reveal.bind(left, n + 1))
		return
	_loop_sound(false)
	_set_row(4, _t("MatchMsg"))
	_after(2.0, func() -> void:
		phrase.append(-1)
		_update_letters()
		_refresh()
		_after(2.0, func() -> void:
			var slot := func(k: int) -> String: return _slot_text(k)
			_set_row(5, GK3SidneyMap.c_format(_t("CorrectMsg"), [slot.call(0), slot.call(1), slot.call(2)]))
			_after(2.0, func() -> void:
				_set_row(6, _t("RebusMsg"))
				_after(2.0, func() -> void:
					_set_row(7, _t("TransMsg"))
					_after(2.0, func() -> void:
						locked = false
						_refresh()
						analyze._score("e_sidney_analysis_complete_anagram")
						_screen().run_dialogue("02OFT2ZRNA", 1))))))

func _slot_text(k: int) -> String:
	if k >= phrase.size():
		return ""
	return latin(_t("FinalWord")) if int(phrase[k]) < 0 else latin(words[int(phrase[k])])

# FUN_0062507b: rows 3-5 clear, the last word goes back.
func erase() -> void:
	if locked or phrase.is_empty():
		return
	for r in [3, 4, 5]:
		_set_row(r, "")
	phrase.pop_back()
	_update_letters()
	_refresh()

func exit() -> void:
	if locked:
		return
	close()
	var cb := _on_exit
	_on_exit = Callable()
	if cb.is_valid():
		cb.call()

# Hidden with the Analyze screen.
func close() -> void:
	if not _showing:
		return
	_showing = false
	_timers.clear()
	_loop_sound(false)
	if _window != null:
		_window.visible = false

func _set_row(r: int, value: String) -> void:
	rows[r] = value
	if _row_labels.size() > r:
		(_row_labels[r] as Label).text = value

func _after(seconds: float, callback: Callable) -> void:
	_timers.append([seconds, callback])

func _loop_sound(on: bool) -> void:
	var screen := _screen()
	if screen == null:
		return
	if on and screen.loop_sound.is_valid():
		screen.loop_sound.call(SCRAMBLE_SOUND)
	elif not on and screen.stop_sound.is_valid():
		screen.stop_sound.call(SCRAMBLE_SOUND)

func advance(delta: float) -> void:
	if not _showing:
		return
	if not _timers.is_empty():
		var due: Array = []
		for t in _timers:
			t[0] = float(t[0]) - delta
			if float(t[0]) <= 0.0:
				due.append(t)
		for t in due:
			_timers.erase(t)
			if _showing:
				(t[1] as Callable).call()
	# Scrambling letters change every 0-100 ms (FUN_00624890 / FUN_00624a68).
	_scramble_timer -= delta
	if _scramble_timer <= 0.0:
		_scramble_timer = _rng.randf_range(0.0, 0.1)
		for i in mini(letters.length(), _letter_labels.size()):
			if bool(scrambling[i]):
				(_letter_labels[i] as Label).text = char(_rng.randi_range(65, 90)) if done else letters[_rng.randi_range(0, letters.length() - 1)]


# ---- UI ----

func build(parent: Control) -> void:
	if _window != null:
		return
	var screen := _screen()
	_window = screen.make_window(parent, WINDOW_SIZE, ((GK3SidneyScreen.DESKTOP_SIZE - WINDOW_SIZE) / 2.0).floor())
	(_window.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 128.0 / 255.0)
	for y in [61, 231, 291]:
		screen.make_divider(_window, y)
	var side := screen._image(_window, "S_BOX_SIDE", Vector2(183, 61))
	side.stretch_mode = TextureRect.STRETCH_TILE
	side.size = Vector2(2, 171)
	screen.make_label(_window, _t("AnagramTitle"), "SID_TEXT_14", Vector2(15, 9), Vector2(140, 16))
	_parsing = screen.make_label(_window, "", "SID_TEXT_14", Vector2(161, 9), Vector2(430, 16))
	for i in MAX_LETTERS:
		_letter_labels.append(screen.make_label(_window, "", "SID_TEXT_14", Vector2(88 + 20 * i, 34), Vector2(16, 16)))
	_scroll = ScrollContainer.new()
	_scroll.position = Vector2(1, 62)
	_scroll.size = Vector2(182, 169)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_window.add_child(_scroll)
	var list_box := VBoxContainer.new()
	list_box.add_theme_constant_override("separation", 0)
	_scroll.add_child(list_box)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 16)
	list_box.add_child(spacer)
	_word_list = VBoxContainer.new()
	_word_list.add_theme_constant_override("separation", 0)
	list_box.add_child(_word_list)
	_header_box(Vector2(0, 61), Vector2(60, 14), _t("SelectText"))
	for r in 8:
		_row_labels.append(screen.make_label(_window, "", "SID_TEXT_14", Vector2(193, 68 + ROW_HEIGHT * r), Vector2(405, ROW_HEIGHT)))
	_header_box(Vector2(0, 231), Vector2(160, 14), _t("PhraseText"))
	for i in MAX_SLOTS:
		var line := screen._image(_window, "S_BOX_TOP", Vector2(28 + 50 * i, 262))
		line.stretch_mode = TextureRect.STRETCH_TILE
		line.size = Vector2(40, 1)
		var l := screen.make_label(_window, "", "SID_TEXT_14", Vector2(28 + 50 * i - 5, 246), Vector2(50, 15))
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_slot_labels.append(l)
	_erase = _button(_t("EraseButton"), Vector2(10, 299), erase)
	_exit = _button(_t("ExitButton"), Vector2(83, 299), exit)
	_window.visible = false

func _header_box(pos: Vector2, box_size: Vector2, value: String) -> void:
	var screen := _screen()
	var box := GK3SidneyScreen.Box.new(screen, Color.BLACK)
	box.position = pos
	box.size = box_size
	_window.add_child(box)
	screen.make_label(box, value, "SID_PDN_10_UL", Vector2(8, 2), box_size - Vector2(8, 2))

func _button(label: String, pos: Vector2, callback: Callable) -> GK3SidneyScreen.SidButton:
	var b := GK3SidneyScreen.SidButton.new(_screen(), label, "SID_PDN_10_L", "SID_PDN_10_UL")
	b.position = pos
	b.size = Vector2(60, 13)
	b.activated.connect(callback)
	_window.add_child(b)
	return b

func _refresh() -> void:
	if _window == null:
		return
	var screen := _screen()
	for i in MAX_LETTERS:
		var l: Label = _letter_labels[i]
		l.visible = i < letters.length()
		if i < letters.length():
			if not bool(scrambling[i]):
				l.text = str(revealed.get(i, letters[i]))
			screen.style_label(l, "SID_TEXT_14_UL" if bool(used[i]) else "SID_TEXT_14")
	# Word list: found and spellable words, in order.
	while _word_list.get_child_count() < found:
		var k := _word_list.get_child_count()
		var w := Label.new()
		w.text = str(words[k])
		w.custom_minimum_size = Vector2(160, 15)
		w.mouse_filter = Control.MOUSE_FILTER_STOP
		w.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		screen.style_label(w, "SID_TEXT_14")
		var row := MarginContainer.new()
		row.add_theme_constant_override("margin_left", 14)
		row.add_child(w)
		w.gui_input.connect(func(event: InputEvent) -> void:
			if event is InputEventMouseButton and event.pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
				select_word(k))
		_word_list.add_child(row)
	for k in _word_list.get_child_count():
		(_word_list.get_child(k) as Control).visible = k < found and bool(shown[k])
	_refresh_slots()
	_erase.set_enabled(not locked and not phrase.is_empty())
	_exit.set_enabled(not locked)

func _refresh_slots() -> void:
	for k in MAX_SLOTS:
		(_slot_labels[k] as Label).text = _slot_text(k)
