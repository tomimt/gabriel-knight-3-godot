extends RefCounted
class_name GK3SidneyTranslate

# GK3SidneyTranslate — Sidney's Translate subscreen. Ported from GK3.exe
# (analysis doc, "Sidney Translate"); gengine SidneyTranslate gave the structure.
#
# Translatable files (1-based file numbers; ESIDNEY.TXT [Translate Screen] text
# prefixes from the exe table at 0x72a14c):
#   27 SUM note       Latin    SUMScript    score e_sidney_translate_sum
#   28 Abbe's tape    French   AbbeTape     score e_sidney_translate_tape_abbe
#   29 Buchelli tape  Italian  BuchTape     score e_sidney_translate_tape_buchelli
#   30 Arcadia text   Latin    ArcadiaText  (ArcSUMText once ArcadiaComplete)
# <prefix>N are the source lines, <prefix>TN the English ones.
#
# - Opening (FUN_0065672f / FUN_00657d5a): other files get NotTranslatable;
#   Gabriel won't open the Arcadia text (02O4Z2ZZ81). Opening shows
#   "** Open File: x **" and the source lines; opening the Arcadia text sets
#   ArcadiaTranslated. The language choice is kept.
# - FROM / TO buttons (English, Latin, French, Italian; defaults English ->
#   Latin) and TRANSLATE NOW (FUN_00657ebc):
#     wrong FROM language          -> WrongFrom popup
#     TO not English               -> "in English" line (Grace 02oc02zq91,
#                                     otherwise 02OC02ZFH1)
#     Arcadia, not ArcadiaComplete -> reopen + translate again (asks again)
#     already translated           -> NoFurther popup
#     otherwise                    -> translate
# - Translating (FUN_00658005) appends a blank line, "** Translating from X to
#   English... **", a blank line and the English lines, and scores the file's
#   event. The Arcadia text then asks to add text (Subject / Question, YES/NO).
#   The first translation of a tape starts a 2 s timer: for anyone but Grace,
#   it sets TranslatedAbbeTape / TranslatedBuchTape and plays Gabriel's
#   remark (02od95epf2 / 02o945epf2).
# - Adding text (FUN_00656a79): the string must match SUMScript1 ("Sum");
#   otherwise BadInput1/2 with YES to try again. A match (FUN_00657c7a) appends
#   the full sentence, sets ArcadiaComplete, translates it, appends "Updating
#   text file.", plays Grace's 02OFS2ZPF5 and scores e_sidney_translate_arcadia.

const ENGLISH := 0
const LATIN := 1
const FRENCH := 2
const ITALIAN := 3
const LANGUAGE_KEYS := ["English", "Latin", "French", "Italian"]

const FILES := {   # file id (0-based) -> [language, text prefix, score event]
	26: [LATIN, "SUMScript", "e_sidney_translate_sum"],
	27: [FRENCH, "AbbeTape", "e_sidney_translate_tape_abbe"],
	28: [ITALIAN, "BuchTape", "e_sidney_translate_tape_buchelli"],
	29: [LATIN, "ArcadiaText", ""],
}
const ARCADIA := 29
const ABBE_TAPE := 27
const BUCH_TAPE := 28
const REMARK_DELAY := 2.0

var screen: GK3SidneyScreen
var files: GK3SidneyFiles
var get_flag := Callable()       # (name) -> bool
var set_flag := Callable()       # (name)
var change_score := Callable()   # (event)
var ego_name := Callable()       # () -> String

var file_id := -1
var translated := false          # performed for the open file
var from_language := ENGLISH
var to_language := LATIN
var lines: Array = []            # text in the window

var _root: Control
var _window: Control
var _header: Label
var _text: Label
var _scroll: ScrollContainer
var _from_buttons: Array = []
var _to_buttons: Array = []
var popup: GK3SidneyScreen.SidPopup
var _scroll_target := -1.0       # where the newly added text starts
var _remark_timer := -1.0
var _remark_file := -1


func _t(key: String) -> String:
	return screen.text("Translate Screen", key)

func _flag(name: String) -> bool:
	return get_flag.is_valid() and bool(get_flag.call(name))

func _ego() -> String:
	return str(ego_name.call()) if ego_name.is_valid() else "Grace"

# <prefix>1..n until a key is missing (gengine GenerateBodyText).
func _text_lines(prefix: String) -> Array:
	var result: Array = []
	var i := 1
	while true:
		var line := _t("%s%d" % [prefix, i])
		if line == "":
			break
		result.append(line)
		i += 1
	return result

func _prefix(id: int) -> String:
	if id == ARCADIA and _flag("ArcadiaComplete"):
		return "ArcSUMText"
	return str(FILES[id][1])


# ---- UI ----

func is_showing() -> bool:
	return _root != null and _root.visible

func build() -> void:
	if _root != null:
		return
	_root = screen.make_subscreen("Translate")
	screen.make_main_menu_button(_root, hide)
	var bar := GK3SidneyScreen.SidMenuBar.new(screen, _t("ScreenName"))
	bar.next_dropdown_x = 24.0
	bar.dropdown_spacing = 26.0
	screen.add_menu_bar(_root, bar)
	var open_menu := bar.add_dropdown(_t("MenuName"))
	bar.add_choice(open_menu, _t("MenuItem1"), func() -> void:
		screen.show_files(func(id: int) -> void: open_from_list(id)))
	# 526x340 window, centered 15 px below the middle.
	var size := Vector2(526, 340)
	_window = screen.make_window(_root, size, ((GK3SidneyScreen.DESKTOP_SIZE - size) / 2.0 + Vector2(0, 15)).floor())
	(_window.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 128.0 / 255.0)
	_window.visible = false
	screen.make_divider(_window, 17)
	screen.make_divider(_window, 256)
	_header = screen.make_label(_window, "", "SID_TEXT_14", Vector2(8, 3), Vector2(size.x - 16, 14))
	_header.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	var black := ColorRect.new()
	black.color = Color.BLACK
	black.position = Vector2(1, 18)
	black.size = Vector2(524, 237)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_window.add_child(black)
	_scroll = ScrollContainer.new()
	_scroll.position = Vector2(1, 18)
	_scroll.size = Vector2(524, 237)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_window.add_child(_scroll)
	var holder := Control.new()
	_scroll.add_child(holder)
	# Show the newly added text once the scroll range has grown.
	_scroll.get_v_scroll_bar().changed.connect(func() -> void:
		if _scroll_target >= 0.0:
			_scroll.scroll_vertical = int(_scroll_target))
	_text = screen.wrapped_label(holder, "", "SID_TEXT_14", Vector2(16, 16), 492.0)
	# Language selection (FUN_0065741e): FROM at x 32, TO at x 147, from y 271, 16 apart.
	screen.make_label(_window, _t("From"), "SID_PDN_10_UL", Vector2(48, 258), Vector2(100, 10))
	screen.make_label(_window, _t("To"), "SID_PDN_10_UL", Vector2(170, 258), Vector2(100, 10))
	screen._image(_window, "S_FROM_TO", Vector2(105, 271))
	for i in 4:
		var language: int = i
		var f := _small_button(_t(LANGUAGE_KEYS[i]).to_upper(), Vector2(32, 271 + 16 * i), 70)
		f.activated.connect(func() -> void: set_from(language))
		_from_buttons.append(f)
		var t := _small_button(_t(LANGUAGE_KEYS[i]).to_upper(), Vector2(147, 271 + 16 * i), 70)
		t.activated.connect(func() -> void: set_to(language))
		_to_buttons.append(t)
	var now := _small_button(_t("TranslateNow"), Vector2(306, 291), screen.text_width(_t("TranslateNow"), "SID_PDN_10_L") + 10.0)
	now.activated.connect(translate_now)
	popup = screen.make_popup(_root)
	_select_buttons()

func _small_button(label_text: String, pos: Vector2, width: float) -> GK3SidneyScreen.SidButton:
	var b := GK3SidneyScreen.SidButton.new(screen, label_text, "SID_PDN_10_L", "SID_PDN_10_UL")
	b.size = Vector2(width, 13)
	b.position = pos
	_window.add_child(b)
	return b

func show(open_id := -1) -> void:
	build()
	_root.visible = true
	if open_id >= 0:
		open_from_list(open_id)
	elif file_id >= 0 and lines.is_empty():
		# Restored from a save: rebuild the view of the open file.
		var was_translated := translated
		open_file(file_id)
		if was_translated:
			_append_translation()

func hide() -> void:
	if _root != null:
		_root.visible = false
		if popup != null:
			popup.hide_popup()

func set_from(language: int) -> void:
	from_language = language
	_select_buttons()

func set_to(language: int) -> void:
	to_language = language
	_select_buttons()

func _select_buttons() -> void:
	for i in 4:
		(_from_buttons[i] as GK3SidneyScreen.SidButton).selected = i == from_language
		(_to_buttons[i] as GK3SidneyScreen.SidButton).selected = i == to_language

func _show_popup(key: String) -> void:
	popup.reset()
	popup.set_text(_t(key), HORIZONTAL_ALIGNMENT_CENTER)
	popup.show_ok()

# FUN_0065672f: a file picked from the list.
func open_from_list(id: int) -> void:
	build()
	if not FILES.has(id):
		_show_popup("NotTranslatable")
	elif id == ARCADIA and _ego().nocasecmp_to("Gabriel") == 0:
		screen.run_dialogue("02O4Z2ZZ81", 1)
	else:
		open_file(id)

# FUN_00657d5a.
func open_file(id: int) -> void:
	file_id = id
	translated = false
	var name := files.display_name(id) if files != null else str(id)
	_header.text = name
	lines = [_t("OpenFile").replace("%s", name), ""]
	if id == ARCADIA and set_flag.is_valid():
		set_flag.call("ArcadiaTranslated")
	lines.append_array(_text_lines(_prefix(id)))
	_refresh()
	_window.visible = true

# from_line > 0: scroll so that line (the start of the new text) is at the top.
func _refresh(from_line := -1) -> void:
	_text.text = "\n".join(PackedStringArray(lines))
	_text.size.y = screen.text_height(_text.text, "SID_TEXT_14", 492.0)
	(_text.get_parent() as Control).custom_minimum_size = Vector2(524, _text.size.y + 32)
	if from_line > 0:
		var before := "\n".join(PackedStringArray(lines.slice(0, from_line)))
		_scroll_target = 16.0 + screen.text_height(before, "SID_TEXT_14", 492.0)
		_scroll.scroll_vertical = int(_scroll_target)
	else:
		_scroll_target = -1.0
		_scroll.scroll_vertical = 0

# FUN_00657ebc.
func translate_now() -> void:
	if not FILES.has(file_id):
		return
	if from_language != int(FILES[file_id][0]):
		_show_popup("WrongFrom")
	elif to_language != ENGLISH:
		screen.run_dialogue("02oc02zq91" if _ego().nocasecmp_to("Grace") == 0 else "02OC02ZFH1", 1)
	elif file_id == ARCADIA and not _flag("ArcadiaComplete"):
		open_file(file_id)
		_translate()
	elif translated:
		_show_popup("NoFurther")
	else:
		_translate()

func _append_translation() -> void:
	var language := _t(LANGUAGE_KEYS[int(FILES[file_id][0])])
	var start := lines.size()
	lines.append("")
	lines.append(_t("Translating").replace("%s", language))
	lines.append("")
	lines.append_array(_text_lines(_prefix(file_id) + "T"))
	_refresh(start)

# FUN_00658005.
func _translate() -> void:
	_append_translation()
	if file_id == ARCADIA and not _flag("ArcadiaComplete"):
		_ask_to_add_text()
	if (file_id == ABBE_TAPE and not _flag("TranslatedAbbeTape")) or (file_id == BUCH_TAPE and not _flag("TranslatedBuchTape")):
		_remark_timer = REMARK_DELAY
		_remark_file = file_id
	var score := str(FILES[file_id][2])
	if score != "" and change_score.is_valid():
		change_score.call(score)
	translated = true

# FUN_006569f9.
func _ask_to_add_text() -> void:
	popup.reset()
	popup.set_text("\n  " + _t("Subject") + "\n\n  " + _t("Question"))
	# Popup geometry from gengine (offsets from the screen center; y is up there).
	popup.set_window_position(Vector2(88, -135))
	popup.set_window_size(Vector2(280, 120))
	popup.set_button_texts({ "yes": _t("Yes"), "no": _t("No") })
	popup.show_yes_no(_prompt_for_text)

func _prompt_for_text() -> void:
	popup.reset()
	popup.set_text(_t("Input"))
	popup.set_window_position(Vector2(88, -148))
	popup.set_window_size(Vector2(250, 60))
	popup.show_text_input(submit_text)

# FUN_00656a79: compared with SUMScript1, case-insensitively.
func submit_text(value: String) -> void:
	if value.strip_edges().nocasecmp_to(_t("SUMScript1")) == 0:
		_complete_sentence()
	else:
		popup.reset()
		popup.set_text(_t("BadInput1") + "\n\n" + _t("BadInput2"))
		popup.set_window_position(Vector2(88, -135))
		popup.set_window_size(Vector2(280, 120))
		popup.set_button_texts({ "yes": _t("Yes"), "no": _t("No") })
		popup.show_yes_no(_prompt_for_text)

# FUN_00657c7a.
func _complete_sentence() -> void:
	var start := lines.size()
	lines.append("")
	lines.append_array(_text_lines("ArcSUMText"))
	if set_flag.is_valid():
		set_flag.call("ArcadiaComplete")
	_append_translation()
	translated = true
	lines.append("")
	lines.append(_t("Updating"))
	_refresh(start)
	screen.run_dialogue("02OFS2ZPF5", 1)
	if change_score.is_valid():
		change_score.call("e_sidney_translate_arcadia")

func get_state() -> Dictionary:
	return { "file": file_id, "translated": translated }

func set_state(state: Dictionary) -> void:
	file_id = int(state.get("file", -1))
	translated = bool(state.get("translated", false))
	lines.clear()

func advance(delta: float) -> void:
	if _remark_timer > 0.0:
		_remark_timer -= delta
		if _remark_timer <= 0.0:
			# Message 13: only when the ego isn't Grace.
			if _ego().nocasecmp_to("Grace") != 0:
				var abbe := _remark_file == ABBE_TAPE
				if set_flag.is_valid():
					set_flag.call("TranslatedAbbeTape" if abbe else "TranslatedBuchTape")
				screen.run_dialogue("02od95epf2" if abbe else "02o945epf2", 1)
