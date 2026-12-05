extends RefCounted
class_name GK3SidneySearch

# GK3SidneySearch — Sidney's Search subscreen (Grace only; Gabriel refuses in the
# shell). Ported from GK3.exe (analysis doc, "Sidney Search"); gengine
# SidneySearch gave the structure and the screen layout.
#
# - SIDSEARCH.TXT: [Page.html] text=term,term,... A search must match a term
#   (case-insensitive); otherwise NotFound.
# - Pages are the shipped HTML files, rendered with the F_TIMES bitmap fonts
#   (B / I / U / FONT SIZE=+2, links in F_TIMES_L), SIDNEYBULLET for <LI>,
#   HORIZONTALRULE for <HR>, <IMG SRC> textures. A link to a missing page does
#   nothing.
# - Viewing a page (FUN_0064f7f1):
#   - the 15 scoring pages (list built by FUN_0064f1f5) score once;
#   - the page goes into the history (10 at most);
#   - if the page's base name is a flag name (FUN_00490df2 over the exe's flag
#     table), that flag is set;
#   - SIDNEYDIALOG.TXT triggers: skipped when Onetime and the trigger's Flag is
#     already set. LSR / LSRMax compare the LSRState variable, which counts as -1
#     unless the ego has the LSR item. Flags= must hold (a "!" prefix means
#     not set). Then every ME line plays in order and Flag is set.
#   - The templefloorplan trigger, with LockedHexagram set and the
#     COORDINATE_FIXING_DEVICE used on GRACE (noun/verb count > 0): its last
#     line sends message 9999 to the shell (FUN_0064994c(0)), so Sidney closes
#     when it ends (GK3SidneyScreen.exit_by_message).

const SCORE_PAGES := {   # page base name -> score event (exe list; events by score-table order)
	"vampire": "e_sidney_search_vampires", "holygrail": "e_sidney_search_grail",
	"quaternity": "e_sidney_search_quaternity", "stmichael": "e_sidney_search_st_michael",
	"pythagoras": "e_sidney_search_pythagoras", "asmodeus": "e_sidney_search_asmodeus",
	"chessboard": "e_sidney_search_chessboard", "duality": "e_sidney_search_duality",
	"solomon": "e_sidney_search_solomon", "stvincent": "e_sidney_search_st_vincent",
	"templeentry": "e_sidney_search_temple_solomon", "templefloorplan": "e_sidney_analysis_send_email_for_floor_plan",
	"soul": "e_sidney_search_soul", "hexagram": "e_sidney_search_hexagram", "seal": "e_sidney_search_seal",
}
const VALID_TAGS := ["html", "head", "title", "body", "p", "font", "hr", "a", "i", "b", "u", "br", "li",
	"img", "ul", "ol", "tt", "div", "center", "table", "tr", "td"]
const MAX_HISTORY := 10
const PAGE_WIDTH := 520.0

var screen: GK3SidneyScreen
var html_loader := Callable()      # (page file name) -> String ("" if missing)
var flag_names: Dictionary = {}    # lowercase flag name -> true (exe flag table)
var get_flag := Callable()
var set_flag := Callable()         # (name)
var get_var := Callable()          # (name) -> int
var has_item := Callable()         # (item) -> bool
var noun_verb_count := Callable()  # (noun, verb) -> int
var change_score := Callable()

var terms := {}                    # lowercase term -> page file
var triggers := {}                 # lowercase page base -> trigger dict
var history: Array = []
var history_index := -1
var current_page := ""
var input_text := ""
var _scored := {}

var _root: Control
var _bar: GK3SidneyScreen.SidMenuBar
var _history_menu := -1
var _input: LineEdit
var _page: RichTextLabel
var _page_bg: Control
var _link_label: Label
var _back: GK3SidneyScreen.SidButton
var _forward: GK3SidneyScreen.SidButton
var popup: GK3SidneyScreen.SidPopup


# ---- Data ----

static func page_key(page: String) -> String:
	var name := page.get_file().to_lower()
	var dot := name.find(".")
	return name.substr(0, dot) if dot >= 0 else name

static func parse_terms(text: String) -> Dictionary:
	var result := {}
	var sections := GK3SidneyFiles.parse_text(text)
	for page in sections:
		for term in str(sections[page].get("text", "")).split(","):
			var t := term.strip_edges().to_lower()
			if t != "":
				result[t] = str(page)
	return result

static func parse_triggers(text: String) -> Dictionary:
	var result := {}
	var sections := GK3SidneyFiles.parse_text(text)
	for page in sections:
		var s: Dictionary = sections[page]
		var mes := PackedStringArray()
		for m in str(s.get("me", "")).split(","):
			if m.strip_edges() != "":
				mes.append(m.strip_edges())
		var flags: Array = []
		for f in str(s.get("flags", "")).split(","):
			var name := f.strip_edges()
			if name != "":
				flags.append([name.trim_prefix("!"), name.begins_with("!")])
		result[page_key(str(page))] = {
			"mes": mes, "flag": str(s.get("flag", "")).strip_edges(), "flags": flags,
			"lsr": int(s.get("lsr", "-1")) if str(s.get("lsr", "")).strip_edges() != "" else -1,
			"lsr_max": int(s.get("lsrmax", "999")) if str(s.get("lsrmax", "")).strip_edges() != "" else 999,
			"onetime": str(s.get("onetime", "0")).strip_edges() == "1",
		}
	return result

# Tolerant HTML tokenizer: [{ tag, close, attrs } or { text }]. Only known tags
# are tags; line breaks become spaces; a few entities are decoded.
static func tokenize(html: String) -> Array:
	var tokens: Array = []
	var text := ""
	var i := 0
	var n := html.length()
	while i < n:
		var c := html[i]
		if c == "<":
			var end := html.find(">", i + 1)
			var next_open := html.find("<", i + 1)
			if end > 0 and (next_open < 0 or end < next_open):
				var inner := html.substr(i + 1, end - i - 1).strip_edges()
				var close := inner.begins_with("/")
				if close:
					inner = inner.substr(1).strip_edges()
				var parts := inner.split(" ", false)
				var tag := str(parts[0]).to_lower() if parts.size() > 0 else ""
				if VALID_TAGS.has(tag):
					if text != "":
						tokens.append({ "text": _entities(text) })
						text = ""
					var attrs := {}
					for p in parts.slice(1):
						var eq := str(p).find("=")
						if eq > 0:
							attrs[str(p).substr(0, eq).to_lower()] = str(p).substr(eq + 1).strip_edges().trim_prefix("\"").trim_suffix("\"")
					tokens.append({ "tag": tag, "close": close, "attrs": attrs })
					i = end + 1
					continue
		if c == "\n" or c == "\r" or c == "\t":
			if text != "" and not text.ends_with(" "):
				text += " "
		else:
			text += c
		i += 1
	if text.strip_edges() != "":
		tokens.append({ "text": _entities(text) })
	return tokens

static func _entities(t: String) -> String:
	return t.replace("&nbsp;", " ").replace("&nbsp", " ").replace("&quot;", "\"").replace("&quot", "\"") \
		.replace("&sup1;", "'").replace("&sup2;", "\"").replace("&sup3;", "\"").replace("&eacute;", "é") \
		.replace("&aelig;", "æ").replace("&amp;", "&").replace("&gt;", ">").replace("&lt;", "<")

# A link's page file: path dropped; "#..." anchors aren't pages.
static func link_target(href: String) -> String:
	var h := href.strip_edges()
	if h == "" or h.begins_with("#"):
		return ""
	var slash := h.rfind("/")
	if slash >= 0:
		h = h.substr(slash + 1)
	return h


# ---- Searching / pages ----

func search(term: String) -> bool:
	var page: String = terms.get(term.strip_edges().to_lower(), "")
	if page == "":
		popup.reset()
		popup.set_text(screen.text("Search Screen", "NotFound"), HORIZONTAL_ALIGNMENT_CENTER)
		popup.show_ok()
		return false
	return open_page(page, true)

func _html(page: String) -> String:
	if not html_loader.is_valid():
		return ""
	var base := page.get_basename() if page.get_extension() != "" else page
	for candidate in [page, base + ".html", base + ".htm", base + ".HTML", base + ".HTM"]:
		var t := str(html_loader.call(candidate))
		if t != "":
			return t
	return ""

# FUN_0064f7f1.
func open_page(page: String, add_history: bool) -> bool:
	var html := _html(page)
	if html == "":
		return false
	var key := page_key(page)
	if SCORE_PAGES.has(key) and not _scored.has(key):
		_scored[key] = true
		if change_score.is_valid():
			change_score.call(SCORE_PAGES[key])
	if add_history:
		if history_index < history.size() - 1:
			history = history.slice(0, history_index + 1)
		history.append(page)
		if history.size() > MAX_HISTORY:
			history.remove_at(0)
		history_index = history.size() - 1
	current_page = page
	if flag_names.has(key) and set_flag.is_valid():
		set_flag.call(key)
	var exit_after := key == "templefloorplan" and _flag("LockedHexagram") and _grace_fixed_coordinates()
	_run_trigger(key, screen.exit_by_message if exit_after and screen != null else Callable())
	_render(html)
	_refresh_history()
	return true

func _flag(name: String) -> bool:
	return get_flag.is_valid() and bool(get_flag.call(name))

func _grace_fixed_coordinates() -> bool:
	return noun_verb_count.is_valid() and int(noun_verb_count.call("GRACE", "COORDINATE_FIXING_DEVICE")) > 0

func _run_trigger(key: String, done := Callable()) -> void:
	if not triggers.has(key):
		return
	var t: Dictionary = triggers[key]
	if bool(t.onetime) and str(t.flag) != "" and _flag(str(t.flag)):
		return
	var lsr := int(get_var.call("LSRState")) if get_var.is_valid() else 0
	if not (has_item.is_valid() and bool(has_item.call("LSR"))):
		lsr = -1
	if int(t.lsr) != -1 and (lsr < int(t.lsr) or lsr > int(t.lsr_max)):
		return
	for f in t.flags:
		if _flag(str(f[0])) == bool(f[1]):
			return
	var lines: Array = []
	for me in t.mes:
		lines.append("wait StartDialogue(\"%s\", 1)" % me)
	if str(t.flag) != "" and set_flag.is_valid():
		set_flag.call(str(t.flag))
	if not lines.is_empty():
		screen._sheep("; ".join(PackedStringArray(lines)), done)

func back() -> void:
	if history_index > 0:
		history_index -= 1
		open_page(history[history_index], false)

func forward() -> void:
	if history_index < history.size() - 1:
		history_index += 1
		open_page(history[history_index], false)

func reset() -> void:
	input_text = ""
	if _input != null:
		_input.text = ""
	current_page = ""
	if _page_bg != null:
		_page_bg.visible = false


# ---- UI ----

func is_showing() -> bool:
	return _root != null and _root.visible

func build() -> void:
	if _root != null:
		return
	_root = screen.make_subscreen("Search")
	screen.make_main_menu_button(_root, hide)
	_bar = GK3SidneyScreen.SidMenuBar.new(screen, screen.text("Search Screen", "ScreenName"))
	_bar.next_dropdown_x = 405.0
	screen.add_menu_bar(_root, _bar)
	_history_menu = _bar.add_dropdown("History")
	# Search bar: 520x48 at (60, 88).
	var bar_box := screen.make_window(_root, Vector2(PAGE_WIDTH, 48), Vector2(60, 88))
	(bar_box.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 128.0 / 255.0)
	var reset_button := GK3SidneyScreen.SidButton.new(screen, screen.text("Search Screen", "Reset"), "SID_PDN_10_L", "SID_PDN_10_UL")
	reset_button.size = Vector2(80, 13)
	reset_button.position = Vector2(14, 17)
	reset_button.activated.connect(reset)
	bar_box.add_child(reset_button)
	var search_button := GK3SidneyScreen.SidButton.new(screen, screen.text("Search Screen", "Search"), "SID_PDN_10_L", "SID_PDN_10_UL")
	search_button.size = Vector2(80, 13)
	search_button.position = Vector2(426, 17)
	search_button.activated.connect(func() -> void: search(_input.text))
	bar_box.add_child(search_button)
	var field := screen.make_window(bar_box, Vector2(320, 15), Vector2(100, 17))
	_input = LineEdit.new()
	_input.position = Vector2(4, -2)
	_input.size = Vector2(316, 18)
	_input.max_length = 35
	var f := screen._font("F_TIMES")
	_input.add_theme_font_override("font", f.font)
	_input.add_theme_font_size_override("font_size", int(f.size))
	_input.add_theme_color_override("font_color", Color.WHITE)
	_input.add_theme_color_override("caret_color", Color.WHITE)
	for style in ["normal", "focus", "read_only"]:
		_input.add_theme_stylebox_override(style, StyleBoxEmpty.new())
	_input.text_submitted.connect(func(value: String) -> void: search(value))
	_input.text_changed.connect(func(value: String) -> void: input_text = value)
	field.add_child(_input)
	# Page area: 520x254 at (60, 136), half-transparent black.
	_page_bg = ColorRect.new()
	(_page_bg as ColorRect).color = Color(0, 0, 0, 128.0 / 255.0)
	_page_bg.position = Vector2(60, 136)
	_page_bg.size = Vector2(PAGE_WIDTH, 254)
	_page_bg.visible = false
	_root.add_child(_page_bg)
	_page = RichTextLabel.new()
	_page.position = Vector2(0, 0)
	_page.size = Vector2(PAGE_WIDTH, 254)
	_page.bbcode_enabled = false
	_page.scroll_active = true
	_page.selection_enabled = false
	_page.meta_underlined = false
	_page.add_theme_constant_override("line_separation", 0)
	_page.meta_clicked.connect(func(meta: Variant) -> void:
		var target := link_target(str(meta))
		if target != "":
			open_page(target, true))
	_page.meta_hover_started.connect(func(meta: Variant) -> void: _link_label.text = link_target(str(meta)).to_lower())
	_page.meta_hover_ended.connect(func(_meta: Variant) -> void: _link_label.text = "")
	_page_bg.add_child(_page)
	# Navigation bar: 520x28 at (60, 390).
	var nav := screen.make_window(_root, Vector2(PAGE_WIDTH, 28), Vector2(60, 390))
	(nav.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 128.0 / 255.0)
	_back = GK3SidneyScreen.SidButton.new(screen, screen.text("Search Screen", "Back"), "SID_PDN_10_L", "SID_PDN_10_UL")
	_back.size = Vector2(80, 13)
	_back.position = Vector2(63, 8)
	_back.activated.connect(back)
	nav.add_child(_back)
	_forward = GK3SidneyScreen.SidButton.new(screen, screen.text("Search Screen", "Forward"), "SID_PDN_10_L", "SID_PDN_10_UL")
	_forward.size = Vector2(80, 13)
	_forward.position = Vector2(155, 8)
	_forward.activated.connect(forward)
	nav.add_child(_forward)
	_link_label = screen.make_label(nav, "", "F_TIMES", Vector2(250, 6), Vector2(PAGE_WIDTH - 255, 16))
	_link_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	popup = screen.make_popup(_root)
	_refresh_history()

func show() -> void:
	build()
	_root.visible = true
	_input.text = input_text
	if _input.is_inside_tree():
		_input.grab_focus()
	if current_page == "" and history_index >= 0 and history_index < history.size():
		open_page(history[history_index], false)

func hide() -> void:
	if _root != null:
		_root.visible = false
		if popup != null:
			popup.hide_popup()
		if _input.is_inside_tree():
			_input.release_focus()

func _refresh_history() -> void:
	if _bar == null:
		return
	_bar.clear_choices(_history_menu)
	for i in range(history.size() - 1, -1, -1):
		var page: String = history[i]
		var index := i
		_bar.add_choice(_history_menu, "%d. %s" % [i + 1, page.to_lower()], func() -> void:
			history_index = index
			open_page(page, false))
	_back.set_enabled(history_index > 0)
	_forward.set_enabled(history_index >= 0 and history_index < history.size() - 1)

# The page font for the current style stack.
static func page_font(size2: bool, bold: bool, italic: bool, underline: bool, link: bool) -> String:
	if link:
		return "F_TIMES_L"
	if italic:
		return "F_TIMES_I"
	var name := "F_TIMES"
	if bold:
		name += "_B"
	if underline:
		name += "_U"
	if size2:
		name += "_2"
	return name

func _render(html: String) -> void:
	_page.clear()
	_page_bg.visible = true
	var size := 0
	var size_stack: Array = []
	var bold := 0
	var italic := 0
	var underline := 0
	var link := ""
	var in_head := false
	var at_line_start := true
	for t in tokenize(html):
		if t.has("text"):
			if in_head:
				continue
			var txt := str(t.text)
			if at_line_start:
				txt = txt.lstrip(" ")
			if txt == "":
				continue
			var f := screen._font(page_font(size >= 2, bold > 0, italic > 0, underline > 0, link != ""))
			_page.push_font(f.font, int(f.size))
			_page.push_color(f.color)
			if link != "":
				_page.push_meta(link)
			_page.add_text(txt)
			if link != "":
				_page.pop()
			_page.pop()
			_page.pop()
			at_line_start = false
			continue
		var tag := str(t.tag)
		var close := bool(t.close)
		match tag:
			"head":
				in_head = not close
			"font":
				if close:
					size = int(size_stack.pop_back()) if not size_stack.is_empty() else 0
				else:
					size_stack.append(size)
					var raw := str(t.attrs.get("size", "0"))
					size = maxi(0, size + int(raw.trim_prefix("+")))
			"b":
				bold = maxi(0, bold + (-1 if close else 1))
			"i":
				italic = maxi(0, italic + (-1 if close else 1))
			"u":
				underline = maxi(0, underline + (-1 if close else 1))
			"a":
				link = "" if close else str(t.attrs.get("href", ""))
			"p", "br":
				if not close:
					_page.newline()
					at_line_start = true
			"li":
				if not close:
					if not at_line_start:
						_page.newline()
					var bullet := screen.texture("SIDNEYBULLET")
					if bullet != null:
						_page.add_image(bullet)
					_page.add_text(" ")
					at_line_start = false
			"hr":
				if not close:
					if not at_line_start:
						_page.newline()
					var rule := screen.texture("HORIZONTALRULE")
					if rule != null:
						_page.add_image(rule, int(PAGE_WIDTH - 12), rule.get_height())
					_page.newline()
					at_line_start = true
			"img":
				if not close:
					var img := screen.texture(str(t.attrs.get("src", "")).get_basename())
					if img != null:
						if not at_line_start:
							_page.newline()
						_page.add_image(img)
						_page.newline()
						at_line_start = true
	_page.scroll_to_line(0)

func get_state() -> Dictionary:
	return { "history": history.duplicate(), "index": history_index, "input": input_text, "scored": _scored.keys() }

func set_state(state: Dictionary) -> void:
	history = (state.get("history", []) as Array).duplicate()
	history_index = int(state.get("index", -1))
	input_text = str(state.get("input", ""))
	current_page = ""
	_scored.clear()
	for k in state.get("scored", []):
		_scored[str(k)] = true
