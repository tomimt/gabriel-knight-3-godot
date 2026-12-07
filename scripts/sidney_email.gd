extends RefCounted
class_name GK3SidneyEmail

# GK3SidneyEmail — Sidney's E-Mail subscreen. Ported from GK3.exe (analysis
# doc, "Sidney E-Mail"); gengine SidneyEmail gave the structure.
#
# - Mail: ESIDNEYEMAIL.TXT [EMail1]..[EMail6] (From/To/CC/Date/Subject, Body<n>,
#   "<space>" = blank line). EMail1-3 are always there. Whenever Sidney opens
#   (FUN_00649ad1) the others are (re)checked:
#     EMail4  from 312P
#     EMail5  from 306P, once the Serres hermetic symbols file (26) is analyzed
#             (bit 26 of the SidAnalyzed game variable)
#     EMail6  while the Egg flag is set
#   Any unread received mail plays NEWEMAIL and blinks "NEW E-MAIL" every 0.5 s.
# - List (FUN_0062c34c): 250x150 window, unread subjects in green
#   (sid_text_14_grn), read in yellow (sid_text_14).
# - Viewing (FUN_0062c546) marks the mail read. EMail4 sets OpenedTempleDiagram
#   and scores e_sidney_email_open_temple_diagram; the first view of EMail5 sets
#   OpenedHermeticDiagram, scores e_sidney_email_open_symbols_from_serres and
#   plays Grace's 02dg4583L2 (2 lines) after 3 s. NEXT/PREVIOUS skip mail not
#   received.
# - Buttons (FUN_0062c72c): REPLY answers EMail1-3 with their own lines, EMail4-5
#   with 02OXR0OPF1, EMail6 not at all; COMPOSE / PRINT always answer. Each has
#   a Gabriel variant (…ZQR1) when the ego isn't Grace.
# - EMail4 / EMail5 bodies are laid out in code (FUN_0062eba1 / FUN_0062fa0b);
#   positions here follow those functions' arithmetic.

const COUNT := 6
const GRACE_REPLIES := { 1: "02O1V0OPF1", 2: "02O240OPF1", 3: "02O570OPF1", 4: "02OXR0OPF1", 5: "02OXR0OPF1" }
const GABE_REPLY := "02OXL2ZQR1"
const COMPOSE := { "grace": "02OXI2ZZ51", "gabe": "02OXI2ZQR1" }
const PRINT := { "grace": "02OXJ2ZZ51", "gabe": "02OXJ2ZQR1" }
const HERMETIC_LINE := "02dg4583L2"
const HERMETIC_DELAY := 3.0
const BLINK := 0.5
const HERM_SYMBOLS_FILE := 26   # 1-based file number (id 25)

var emails := {}        # n (1..6) -> { from, to, cc, date, subject, body: [String] }
var received := {}      # n -> true
var read := {}          # n -> true
var current := 0        # mail being viewed

# Host hooks (from GK3SidneyScreen and the interpreter).
var screen: GK3SidneyScreen
var get_flag := Callable()        # (name) -> bool
var set_flag := Callable()        # (name)
var get_var := Callable()         # (name) -> int
var change_score := Callable()    # (event)
var timeblock_order := Callable() # () -> int (GK3TimeblockRules.order_of)
var is_grace := Callable()        # () -> bool

var _root: Control
var _list: Control
var _list_rows: VBoxContainer
var _view: Control
var _fields := {}
var _body: Control
var _scroll: ScrollContainer
var _next: GK3SidneyScreen.SidButton
var _prev: GK3SidneyScreen.SidButton
var _new_label: Label
var _blink := -1.0
var _play_new_sound := false
var _hermetic_timer := -1.0


static func parse_emails(text: String) -> Dictionary:
	var sections := GK3SidneyFiles.parse_text(text)
	var result := {}
	for n in range(1, COUNT + 1):
		var s: Dictionary = sections.get("email%d" % n, {})
		if s.is_empty():
			continue
		var body: Array = []
		var keys: Array = []
		for k in s:
			if str(k).begins_with("body"):
				keys.append(int(str(k).substr(4)))
		keys.sort()
		for i in keys:
			while body.size() < i:
				body.append("")
			var value := str(s["body%d" % i])
			body[i - 1] = "" if value.to_lower() == "<space>" else value
		result[n] = { "from": str(s.get("from", "")), "to": str(s.get("to", "")), "cc": str(s.get("cc", "")),
			"date": str(s.get("date", "")), "subject": str(s.get("subject", "")), "body": body }
	return result

# FUN_00649ad1: which mail is there when Sidney opens.
func check_received() -> void:
	for n in [1, 2, 3]:
		received[n] = true
	var tb := int(timeblock_order.call()) if timeblock_order.is_valid() else 0
	_set_received(4, tb >= GK3TimeblockRules.order_of("312P"))
	var analyzed := ((int(get_var.call("SidAnalyzed")) if get_var.is_valid() else 0) & (1 << HERM_SYMBOLS_FILE)) != 0
	_set_received(5, tb >= GK3TimeblockRules.order_of("306P") and analyzed)
	_set_received(6, get_flag.is_valid() and bool(get_flag.call("Egg")))
	if has_unread():
		_play_new_sound = true

func _set_received(n: int, on: bool) -> void:
	if on:
		received[n] = true
	else:
		received.erase(n)

func has_unread() -> bool:
	for n in received:
		if not read.has(n):
			return true
	return false

func received_list() -> Array:
	var list := received.keys()
	list.sort()
	return list

func get_state() -> Dictionary:
	return { "read": read.keys() }

func set_state(state: Dictionary) -> void:
	read.clear()
	for n in state.get("read", []):
		read[int(n)] = true


# ---- UI ----

func is_showing() -> bool:
	return _root != null and _root.visible

func build() -> void:
	if _root != null:
		return
	_root = screen.make_subscreen("Email")
	screen.make_main_menu_button(_root, hide)
	var bar := GK3SidneyScreen.SidMenuBar.new(screen, screen.text("EMail Screen", "ScreenName"))
	screen.add_menu_bar(_root, bar)
	var open_menu := bar.add_dropdown(screen.text("EMail Screen", "Menu1Name"))
	bar.add_choice(open_menu, screen.text("EMail Screen", "Menu1Item1"), show_list)
	_build_list()
	_build_view()
	_new_label = screen.make_label(screen._desktop, screen.text("EMail Screen", "NewEMail"), "SID_PDN_10_GRN",
		Vector2(GK3SidneyScreen.DESKTOP_SIZE.x - 104, 3), Vector2(100, 20))
	_new_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_new_label.visible = false

func _build_list() -> void:
	var size := Vector2(250, 150)
	_list = screen.make_window(_root, size, Vector2((GK3SidneyScreen.DESKTOP_SIZE.x - size.x) / 2.0,
		(GK3SidneyScreen.DESKTOP_SIZE.y - size.y) / 2.0 + 15.0).floor())
	screen.make_divider(_list, 20)
	var header := screen.make_label(_list, screen.text("EMail Screen", "EMailList"), "SID_TEXT_18", Vector2(0, 0), Vector2(size.x, 20))
	header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	screen.make_close_button(_list, func() -> void:
		screen.sound("SIDEXIT.WAV")
		hide())
	_list_rows = VBoxContainer.new()
	_list_rows.position = Vector2(8, 28)
	_list_rows.add_theme_constant_override("separation", 0)
	_list.add_child(_list_rows)

func _build_view() -> void:
	var size := Vector2(531, 358)
	_view = screen.make_window(_root, size, ((GK3SidneyScreen.DESKTOP_SIZE - size) / 2.0).floor())
	screen.make_divider(_view, 100)
	screen.make_divider(_view, size.y - 29 - 1)
	for f in [["From", 11, 90, 202], ["To", 30, 90, 202], ["CC", 49, 90, 202], ["Subject", 78, 90, 202]]:
		screen.make_label(_view, screen.text("EMail Screen", f[0]), "SID_TEXT_14", Vector2(10, f[1]), Vector2(80, 16))
		_fields[f[0]] = _field_box(Vector2(f[2], f[1] - 2), f[3])
	_fields["Date"] = _field_box(Vector2(303, 28), 136)
	var logo := screen._image(_view, "S_SCHAT_LOGO")
	logo.position = Vector2(size.x - 7 - logo.size.x, 13)
	_scroll = ScrollContainer.new()
	_scroll.position = Vector2(2, 101)
	_scroll.size = Vector2(527, 227)
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_view.add_child(_scroll)
	_body = Control.new()
	_body.custom_minimum_size = Vector2(510, 10)
	_scroll.add_child(_body)
	var buttons := [["Next", 63, 66, func() -> void: step(1)], ["Previous", 141, 66, func() -> void: step(-1)],
		["Reply", 219, 66, reply], ["Compose", 297, 66, compose], ["Print", 375, 66, print_mail],
		["Exit", 469, 50, show_list]]
	for b in buttons:
		var button := GK3SidneyScreen.SidButton.new(screen, screen.text("EMail Screen", b[0]))
		button.size = Vector2(b[2], 13)
		button.position = Vector2(b[1], size.y - 8 - 13)
		button.activated.connect(b[3])
		_view.add_child(button)
		if b[0] == "Next":
			_next = button
		elif b[0] == "Previous":
			_prev = button

func _field_box(pos: Vector2, width: float) -> Label:
	var box := screen.make_window(_view, Vector2(width, 18), pos)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var l := screen.make_label(box, "", "SID_TEXT_14", Vector2(4, 1), Vector2(width - 8, 15))
	return l

func show() -> void:
	build()
	_root.visible = true
	show_list()

func hide() -> void:
	if _root != null:
		_root.visible = false

func show_list() -> void:
	_view.visible = false
	_list.visible = true
	for child in _list_rows.get_children():
		child.queue_free()
	for n in received_list():
		var l := Label.new()
		l.text = str(emails.get(n, {}).get("subject", "EMail%d" % n))
		l.mouse_filter = Control.MOUSE_FILTER_STOP
		l.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		screen.style_label(l, "SID_TEXT_14" if read.has(n) else "SID_TEXT_14_GRN")
		var mail: int = n
		l.gui_input.connect(func(event: InputEvent) -> void:
			if event is InputEventMouseButton and event.pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
				view(mail))
		_list_rows.add_child(l)

func list_subjects() -> Array:
	var subjects: Array = []
	if _list_rows != null:
		for child in _list_rows.get_children():
			if not child.is_queued_for_deletion():
				subjects.append([(child as Label).text, (child as Label).get_theme_color("font_color")])
	return subjects

# FUN_0062c546.
func view(n: int) -> void:
	current = n
	read[n] = true
	_list.visible = false
	_view.visible = true
	var mail: Dictionary = emails.get(n, {})
	for key in ["From", "To", "CC", "Date", "Subject"]:
		(_fields[key] as Label).text = str(mail.get(key.to_lower(), ""))
	_next.set_enabled(_neighbour(1) != 0)
	_prev.set_enabled(n != 1)
	_build_body(n, mail)
	_scroll.scroll_vertical = 0
	if n == 4:
		_flag("OpenedTempleDiagram")
		_score("e_sidney_email_open_temple_diagram")
	elif n == 5 and not (get_flag.is_valid() and bool(get_flag.call("OpenedHermeticDiagram"))):
		_flag("OpenedHermeticDiagram")
		_score("e_sidney_email_open_symbols_from_serres")
		_hermetic_timer = HERMETIC_DELAY

func _flag(name: String) -> void:
	if set_flag.is_valid():
		set_flag.call(name)

func _score(event: String) -> void:
	if change_score.is_valid():
		change_score.call(event)

# The next / previous received mail (0 = none).
func _neighbour(direction: int) -> int:
	var n := current + direction
	while n >= 1 and n <= COUNT:
		if received.has(n):
			return n
		n += direction
	return 0

func step(direction: int) -> void:
	var n := _neighbour(direction)
	if n != 0:
		view(n)

func _grace() -> bool:
	return not is_grace.is_valid() or bool(is_grace.call())

func reply() -> void:
	if not _grace():
		screen.run_dialogue(GABE_REPLY, 1)
	elif GRACE_REPLIES.has(current):
		screen.run_dialogue(GRACE_REPLIES[current], 1)

func compose() -> void:
	screen.run_dialogue(COMPOSE.grace if _grace() else COMPOSE.gabe, 1)

func print_mail() -> void:
	screen.run_dialogue(PRINT.grace if _grace() else PRINT.gabe, 1)

func _body_label(value: String, pos: Vector2, width := 510.0) -> Label:
	return screen.wrapped_label(_body, value, "SID_TEXT_14", pos, width)

func _build_body(n: int, mail: Dictionary) -> void:
	for child in _body.get_children():
		child.queue_free()
	var line_h := screen.font_height("SID_TEXT_14")
	var bottom := 0.0
	if n == 4:
		bottom = _build_temple(line_h)
	elif n == 5:
		bottom = _build_hermetic(line_h)
	else:
		var y := 8.0
		for line in mail.get("body", []):
			var l := _body_label(str(line), Vector2(8, y))
			y += l.size.y
		bottom = y
	_body.custom_minimum_size = Vector2(510, bottom + 8)

# FUN_0062eba1: "Temple of Solomon Layout" in a 300 px wide area: title centered
# at y 15, then three 100 px boxes at x 100 (90, 180, 90 tall, sharing borders),
# each with its three lines centered.
func _build_temple(line_h: float) -> float:
	var t := func(i: int) -> String: return screen.text("EMail Screen", "SolomonFile%d" % i)
	var title := _body_label(t.call(1), Vector2(0, 15), 300)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var boxes := [[48.0, 90.0], [137.0, 180.0], [316.0, 90.0]]
	for i in 3:
		var box := GK3SidneyScreen.Box.new(screen)
		box.position = Vector2(100, boxes[i][0])
		box.size = Vector2(100, boxes[i][1])
		_body.add_child(box)
		var lines := "%s\n%s\n%s" % [t.call(i * 3 + 2), t.call(i * 3 + 3), t.call(i * 3 + 4)]
		var l := screen.wrapped_label(box, lines, "SID_TEXT_14", Vector2(1, 0), 98.0, boxes[i][1])
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return 316.0 + 90.0

# FUN_0062fa0b: the symbol search result. Two header lines, the four SID_SYMB
# images stacked 14 px in, each with its meaning centered beside it, then the
# three "aka" lines under the last one.
func _build_hermetic(line_h: float) -> float:
	var t := func(i: int) -> String: return screen.text("EMail Screen", "HermFile%d" % i)
	var x := 10.0
	var y := 10.0
	_body_label(t.call(1), Vector2(x, y), 480)
	x += 14.0
	y += line_h * 2.0
	_body_label(t.call(2), Vector2(x, y), 480)
	x += 14.0
	y += line_h
	var symbol := screen.texture("SID_SYMB_1")
	var img_size := symbol.get_size() if symbol != null else Vector2(94, 94)
	var tops: Array = []
	var offsets := [0.0, img_size.y - 10.0, img_size.y - 10.0, img_size.y - 20.0]
	for i in 4:
		y += offsets[i]
		var r := screen._image(_body, "SID_SYMB_%d" % (i + 1), Vector2(x, y))
		tops.append(y)
	var text_x := x + 14.0 + img_size.x
	var centre := (img_size.y - line_h) / 2.0
	for i in 4:
		_body_label(t.call(i + 3), Vector2(text_x, tops[i] + centre), 300)
	var aka_x := text_x + 21.0
	var aka_y: float = tops[3] + centre
	for i in 3:
		aka_y += 4.0 + line_h
		_body_label(t.call(i + 7), Vector2(aka_x, aka_y), 300)
	return maxf(aka_y + line_h, tops[3] + img_size.y)


# ---- Frame update (always, so the label blinks on every subscreen) ----

func advance(delta: float) -> void:
	if _new_label == null:
		return
	if screen.is_showing() and has_unread():
		if _play_new_sound:
			screen.sound("NEWEMAIL.WAV")
			_play_new_sound = false
		if _blink < 0.0:
			_blink = BLINK
			_new_label.visible = true
		_blink -= delta
		if _blink <= 0.0:
			_new_label.visible = not _new_label.visible
			_blink = BLINK
	else:
		_blink = -1.0
		_new_label.visible = false
		_play_new_sound = false
	if _hermetic_timer > 0.0:
		_hermetic_timer -= delta
		if _hermetic_timer <= 0.0:
			screen.run_dialogue(HERMETIC_LINE, 2)
