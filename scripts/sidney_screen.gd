extends Control
class_name GK3SidneyScreen

# GK3SidneyScreen — the Sidney computer in R25 (gengine Sidney, SidneyFiles UI,
# SidneyAddData, SidneyButton, SidneyFakeInputPopup; Sheep ShowSidney).
#
# A 640x480 desktop (S_MAIN_SCN) scaled to fit the window, with the room
# decoration images around it. Eight buttons along the top open the
# subscreens. Gabriel refuses Search, E-Mail and Analyze; Files opens the file
# list. Add Data waits for an item to be scanned from the inventory, and Exit
# leaves Sidney (the host returns to R25 and runs R25_ALL ExitSidney$).
#
# Add Data (gengine SidneyAddData): the "awaiting input" box shows for 2 s,
# then the inventory opens with the UsingScanner flag set and SidScanner = 0.
# The inventory NVC's SCANNER actions (case IN_SIDNEY_ADD_DATA) set SidScanner =
# file id + 1 and close the inventory. After that:
#   - no valid id: "input aborted" (2 s)
#   - already scanned: ego says so
#   - otherwise: SIDSCAN.WAV, "scanning item" blinking (2 s), the file is added,
#     and the "input complete" popup types the file name, then presses OK.
#
# Subscreens (Search, E-Mail, Analyze, Translate, Make ID, Suspects) are not
# here yet; their buttons show a notice.

signal closed                      # Exit pressed (host: back to R25, ExitSidney$)
signal subscreen_requested(name: String, file_id: int)

const DESKTOP_SIZE := Vector2(640, 480)
const MAIN_BUTTONS := ["SEARCH", "EMAIL", "FILES", "ANALYZE", "TRANSL", "ADDATA", "MAKEID", "SUSPT"]
const MAIN_BUTTON_START := 5.0      # gengine Sidney ctor: kButtonStart / kButtonSpacing, y 24
const MAIN_BUTTON_SPACING := 79.0
const MAIN_BUTTON_Y := 24.0
# Gabriel's refusals (gengine Sidney ctor).
const GABE_REFUSALS := { "SEARCH": "02O6I2ZQR1", "EMAIL": "02O1E2ZQR1", "ANALYZE": "02O7A2ZQR1" }
const ADD_DATA_BLINK := 0.5         # gengine kAddDataColorToggleInterval
const TYPE_INTERVAL := Vector2(0.2, 0.5)   # SidneyFakeInputPopup kMinMaxTypeInterval

# ---- Host callbacks ----
var texture_loader := Callable()   # (name) -> Texture2D
var font_info := Callable()        # (FON name) -> { font, size, color }
var text_lookup := Callable()      # (section, key) -> String
var run_sheep := Callable()        # (source, done)
var play_sound := Callable()       # (name)
var loop_sound := Callable()       # (name): play it looped until stop_sound
var stop_sound := Callable()       # (name)
var ego_name := Callable()         # () -> String
var get_timeblock := Callable()    # () -> String
var get_flag := Callable()         # (name) -> bool
var set_flag := Callable()         # (name, on)
var get_var := Callable()          # (name) -> int
var set_var := Callable()          # (name, value)
var is_busy := Callable()          # () -> bool: inventory / close-up showing or an action playing
var random := RandomNumberGenerator.new()

var files: GK3SidneyFiles = null
var email: GK3SidneyEmail = null   # set up by the host (needs game state hooks)
var translate: GK3SidneyTranslate = null
var make_id: GK3SidneyMakeId = null
var suspects: GK3SidneySuspects = null
var search: GK3SidneySearch = null
var analyze: GK3SidneyAnalyze = null

var _desktop: Control
var _main_buttons := {}
var _file_window: Control
# Desktop layers above every subscreen, in gengine's canvas order: subscreen
# content (0) < file list (SidneyFiles canvas 2) < menu bars (SidneyMenuBar
# canvas 3) < popups (SidneyPopup canvas 4). Godot picks GUI input by tree
# order, not z_index, so the bars and popups are lifted out of their subscreen.
var _menu_layer: Control
var _popup_layer: Control
var _file_list: VBoxContainer
var _file_select := Callable()
var _add_box: Control
var _add_label: Label
var _add_blink := -1.0
var _adding := false
var _popup: Control
var _popup_labels: Array = []
var _popup_ok: SidButton
var _typing := ""
var _typed := 0
var _type_timer := 0.0
var _popup_done := Callable()
var _showing := false
var _notice: Label
var _notice_timer := 0.0
var exit_location := ""            # set by exit_by_message(): where closing leads ("" = R25)


# ---- Reusable pieces ----

# Gray (or gold, when highlighted) border box with a solid center (gengine
# SidneyUtil::GetGrayBoxParams / GetGoldBoxParams nine-slices).
class Box:
	extends Control
	var screen: GK3SidneyScreen
	var gold := false
	var center := Color(0, 0, 0, 0)

	func _init(owner_screen: GK3SidneyScreen, center_color := Color(0, 0, 0, 0)) -> void:
		screen = owner_screen
		center = center_color
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func set_gold(on: bool) -> void:
		if on != gold:
			gold = on
			queue_redraw()

	func _draw() -> void:
		var s := "_L" if gold else ""
		var tl := screen.texture("S_BOX_CORNER_TL" + s)
		var tr := screen.texture("S_BOX_CORNER_TR" + s)
		var bl := screen.texture("S_BOX_CORNER_BL" + s)
		var br := screen.texture("S_BOX_CORNER_BR" + s)
		var top := screen.texture("S_BOX_TOP" + s)
		var side := screen.texture("S_BOX_SIDE" + s)
		if center.a > 0.0:
			draw_rect(Rect2(Vector2.ZERO, size), center)
		var th := top.get_height() if top != null else 1
		var sw := side.get_width() if side != null else 1
		if top != null:
			draw_texture_rect(top, Rect2(0, 0, size.x, th), true)
			draw_texture_rect(top, Rect2(0, size.y - th, size.x, th), true)
		if side != null:
			draw_texture_rect(side, Rect2(0, 0, sw, size.y), true)
			draw_texture_rect(side, Rect2(size.x - sw, 0, sw, size.y), true)
		if tl != null:
			draw_texture(tl, Vector2.ZERO)
		if tr != null:
			draw_texture(tr, Vector2(size.x - tr.get_width(), 0))
		if bl != null:
			draw_texture(bl, Vector2(0, size.y - bl.get_height()))
		if br != null:
			draw_texture(br, size - br.get_size())

# gengine SidneyButton: black box with a gray border that turns gold on hover;
# pressing blinks the border for 0.3 s (with a sound), then runs the callback.
class SidButton:
	extends Control
	signal activated
	var screen: GK3SidneyScreen
	var label: Label
	var box: Box
	var font_name := "SID_PDN_10_L"
	var disabled_font_name := "SID_PDN_10_UL"
	var press_sound := "SIDBUTTON5.WAV"
	var enabled := true
	var selected := false
	var _anim := 0.0
	var _hover := false

	func _init(owner_screen: GK3SidneyScreen, text: String, font := "SID_PDN_10_L", disabled_font := "") -> void:
		screen = owner_screen
		font_name = font
		disabled_font_name = disabled_font if disabled_font != "" else font
		mouse_filter = Control.MOUSE_FILTER_STOP
		var bg := ColorRect.new()
		bg.color = Color.BLACK
		bg.set_anchors_preset(Control.PRESET_FULL_RECT)
		bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(bg)
		label = Label.new()
		label.text = text
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.set_anchors_preset(Control.PRESET_FULL_RECT)
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.clip_text = true
		add_child(label)
		box = Box.new(owner_screen)
		box.set_anchors_preset(Control.PRESET_FULL_RECT)
		add_child(box)
		mouse_entered.connect(func() -> void: _hover = true)
		mouse_exited.connect(func() -> void: _hover = false)
		_apply_font()
		size.y = maxf(size.y, screen.font_height(font_name))

	func _apply_font() -> void:
		screen.style_label(label, font_name if enabled else disabled_font_name)

	func set_enabled(on: bool) -> void:
		enabled = on
		_apply_font()

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			accept_event()
			press()

	func press() -> void:
		if _anim > 0.0 or not enabled:
			return
		screen.sound(press_sound)
		_anim = 0.3

	func is_animating() -> bool:
		return _anim > 0.0

	func advance(delta: float) -> void:
		if not enabled:
			box.set_gold(false)
		elif _anim <= 0.0:
			box.set_gold(_hover or selected)
		else:
			_anim -= delta
			box.set_gold(int(_anim * 20.0) % 2 == 0)
			if _anim <= 0.0:
				activated.emit()

	func _process(delta: float) -> void:
		advance(delta)


# gengine SidneyMenuBar: the bar across the top of a subscreen (S_BAR_STRETCH
# at y 25), the screen name in a raised strip at the top right (SID_EMB_18),
# and dropdown menus (SID_EMB_10 labels with a down arrow) whose choices are
# Sidney buttons that open while the label or a choice is hovered.
class SidMenuBar:
	extends Control
	var screen: GK3SidneyScreen
	var interactive := true
	var next_dropdown_x := 14.0
	var dropdown_spacing := 15.0
	var _bar: Control
	var _dropdowns: Array = []   # { label, arrow, background, choices: [SidButton], next_y, enabled }

	func _init(owner_screen: GK3SidneyScreen, title: String) -> void:
		screen = owner_screen
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		size = DESKTOP_SIZE
		var bar_tex := screen.texture("S_BAR_STRETCH")
		_bar = TextureRect.new()
		_bar.texture = bar_tex
		_bar.stretch_mode = TextureRect.STRETCH_TILE
		_bar.position = Vector2(0, 25)
		_bar.size = Vector2(DESKTOP_SIZE.x, bar_tex.get_height() if bar_tex != null else 13)
		_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_bar)
		# Screen name strip at the top right, a bit wider than the name.
		var name_label := Label.new()
		name_label.text = title
		name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		screen.style_label(name_label, "SID_EMB_18")
		var text_w := screen.text_width(title, "SID_EMB_18")
		var strip := TextureRect.new()
		strip.texture = screen.texture("S_BAR_TOPSTRIP_LR")
		strip.stretch_mode = TextureRect.STRETCH_TILE
		strip.size = Vector2(text_w + 10.0, 10.0)
		strip.position = Vector2(DESKTOP_SIZE.x - strip.size.x, 16)
		strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(strip)
		var angle := screen._image(self, "S_BAR_TOPANGLE_LR")
		angle.position = Vector2(strip.position.x - angle.size.x, 16)
		name_label.position = Vector2(DESKTOP_SIZE.x - 6.0 - text_w, 15)
		name_label.size = Vector2(text_w, 18)
		add_child(name_label)

	func add_dropdown(label_text: String) -> int:
		var label := Label.new()
		label.text = label_text
		label.position = Vector2(next_dropdown_x, 0)
		var w := screen.text_width(label_text, "SID_EMB_10") + 16.0
		label.size = Vector2(w, 13)
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.mouse_filter = Control.MOUSE_FILTER_STOP
		screen.style_label(label, "SID_EMB_10")
		_bar.add_child(label)
		var arrow := TextureRect.new()
		arrow.texture = screen.texture("S_DWNARW")
		arrow.size = Vector2(7, 6)
		arrow.position = Vector2(w - 6 - 7, 13 - 3 - 6)
		arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
		label.add_child(arrow)
		var background := ColorRect.new()
		background.color = Color8(66, 65, 66)
		background.position = Vector2(1, 13)
		background.size = Vector2.ZERO
		background.visible = false
		label.add_child(background)
		_dropdowns.append({ "label": label, "arrow": arrow, "background": background, "choices": [], "next_y": 0.0, "enabled": true })
		next_dropdown_x += w + dropdown_spacing
		return _dropdowns.size() - 1

	func add_choice(index: int, label_text: String, callback: Callable) -> SidButton:
		var d: Dictionary = _dropdowns[index]
		var button := SidButton.new(screen, label_text, "SID_PDN_10_L", "SID_PDN_10_UL")
		button.label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.label.position.x = 6
		var w := int(maxf(80.0, screen.text_width(label_text, "SID_PDN_10_L") + 24.0))
		if w % 2 != 0:
			w += 1
		for c in d.choices:
			w = maxi(w, int(c.size.x))
		button.size = Vector2(w, button.size.y + 2)
		# gengine (y up): anchored at -13 + nextChoiceYPos, which goes 0, -14, -28...
		# Each choice hangs below the previous one (Godot y grows down).
		button.position = Vector2(0, 13 + float(d.next_y))
		# gengine: one random SIDBUTTON1-5 sound (the original seems to pick one per run).
		button.press_sound = "SIDBUTTON%d.WAV" % screen.random.randi_range(1, 5)
		button.activated.connect(func() -> void:
			if callback.is_valid():
				callback.call()
			close_all())
		button.visible = false
		(d.label as Control).add_child(button)
		d.choices.append(button)
		d.next_y = float(d.next_y) + 14.0
		for c in d.choices:
			c.size.x = w
		(d.background as Control).size = Vector2(w - 2, float(d.next_y) - 1.0)
		return button

	func clear_choices(index: int) -> void:
		var d: Dictionary = _dropdowns[index]
		for c in d.choices:
			(c as Control).queue_free()
		(d.choices as Array).clear()
		d.next_y = 0.0
		(d.background as Control).size = Vector2.ZERO

	func add_separator(index: int) -> void:
		_dropdowns[index].next_y = float(_dropdowns[index].next_y) + 13.0

	func set_dropdown_enabled(index: int, on: bool) -> void:
		var d: Dictionary = _dropdowns[index]
		d.enabled = on
		screen.style_label(d.label, "SID_EMB_10" if on else "SID_NO_EMB_10")
		(d.arrow as TextureRect).texture = screen.texture("S_DWNARW" if on else "S_DWNARW_NOEMB")

	func set_choice_enabled(index: int, choice: int, on: bool) -> void:
		(_dropdowns[index].choices[choice] as SidButton).set_enabled(on)

	func dropdown_count() -> int:
		return _dropdowns.size()

	func choices(index: int) -> Array:
		return _dropdowns[index].choices

	func close_all() -> void:
		for d in _dropdowns:
			for c in d.choices:
				c.visible = false
			d.background.visible = false

	# Open a dropdown while its label, one of its choices (or a choice's press
	# animation) or its background is under the mouse (gengine SidneyMenuBar::Update).
	func update_dropdowns() -> void:
		var mouse := get_global_mouse_position()
		for d in _dropdowns:
			var show := false
			if interactive and bool(d.enabled):
				show = (d.label as Control).get_global_rect().has_point(mouse)
				if not show and not (d.choices as Array).is_empty() and (d.choices.back() as Control).visible:
					for c in d.choices:
						if (c as Control).get_global_rect().has_point(mouse) or c.is_animating():
							show = true
							break
					if not show and (d.background as Control).get_global_rect().has_point(mouse):
						show = true
			for c in d.choices:
				c.visible = show
			d.background.visible = show

	func _process(_delta: float) -> void:
		update_dropdowns()


# gengine SidneyPopup: a message window that blocks input below it (250x172,
# centered by default; the height follows the message). Variants: OK, YES/NO,
# three choices, or a text field (8 characters, Enter submits). The window
# position is the offset of its center from the desktop center.
class SidPopup:
	extends Control
	var screen: GK3SidneyScreen
	var window: Control
	var message: Label
	var image: TextureRect
	var input: LineEdit
	var buttons := {}            # ok / yes / no / left / center / right -> SidButton
	var _offset := Vector2.ZERO
	var _window_size := Vector2(250, 172)
	var _submit := Callable()
	var _callbacks := {}

	func _init(owner_screen: GK3SidneyScreen) -> void:
		screen = owner_screen
		size = DESKTOP_SIZE
		mouse_filter = Control.MOUSE_FILTER_STOP
		visible = false
		window = Control.new()
		window.mouse_filter = Control.MOUSE_FILTER_STOP
		add_child(window)
		var box := Box.new(owner_screen, Color.BLACK)
		box.set_anchors_preset(Control.PRESET_FULL_RECT)
		window.add_child(box)
		message = Label.new()
		message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		message.mouse_filter = Control.MOUSE_FILTER_IGNORE
		screen.style_label(message, "SID_TEXT_14")
		window.add_child(message)
		image = TextureRect.new()
		image.position = Vector2(10, 10)
		image.visible = false
		window.add_child(image)
		input = LineEdit.new()
		input.max_length = 8
		input.flat = true
		input.visible = false
		input.add_theme_font_override("font", screen._font("SID_TEXT_14").font)
		input.add_theme_font_size_override("font_size", int(screen._font("SID_TEXT_14").size))
		input.add_theme_color_override("font_color", screen._font("SID_TEXT_14").color)
		input.add_theme_color_override("caret_color", Color8(198, 170, 41))
		for style in ["normal", "focus", "read_only"]:
			input.add_theme_stylebox_override(style, StyleBoxEmpty.new())
		input.text_submitted.connect(func(value: String) -> void: submit(value))
		window.add_child(input)
		for b in [["ok", 0.0, 80.0], ["yes", -48.0, 80.0], ["no", 48.0, 80.0], ["left", -70.0, 60.0], ["center", 0.0, 60.0], ["right", 70.0, 60.0]]:
			var button := SidButton.new(owner_screen, "")
			button.size = Vector2(b[2], 13)
			button.set_meta("x", b[1])
			var id: String = b[0]
			button.activated.connect(func() -> void: _pressed(id))
			window.add_child(button)
			buttons[id] = button
		reset()

	func reset() -> void:
		_offset = Vector2.ZERO
		_window_size = Vector2(250, 172)
		message.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		message.position = Vector2(7.5, 7.5)
		image.visible = false
		input.visible = false
		input.text = ""
		_submit = Callable()
		_callbacks.clear()
		buttons.ok.label.text = screen.text("Analyze Screen", "OKButton")
		buttons.yes.label.text = screen.text("Analyze Screen", "YesButton")
		buttons.no.label.text = screen.text("Analyze Screen", "NoButton")
		_layout()

	func set_window_position(offset: Vector2) -> void:
		_offset = offset
		_layout()

	func set_window_size(window_size: Vector2) -> void:
		_window_size = window_size
		_layout()

	func set_text(value: String, alignment := HORIZONTAL_ALIGNMENT_LEFT) -> void:
		message.text = value
		message.horizontal_alignment = alignment
		# Margins 30 + 6 between message and buttons (gengine SidneyPopup::SetText).
		_window_size.y = screen.text_height(value, "SID_TEXT_14", _window_size.x - 15.0) + 36.0
		_layout()

	func set_button_texts(texts: Dictionary) -> void:
		for id in texts:
			(buttons[id] as SidButton).label.text = str(texts[id])

	func _layout() -> void:
		window.size = _window_size
		window.position = ((DESKTOP_SIZE - _window_size) / 2.0 + _offset).floor()
		if not input.visible:
			message.position = Vector2(7.5, 7.5) if not image.visible else Vector2(7.5, image.size.y + 15.0)
			message.size = Vector2(_window_size.x - 15.0, maxf(1.0, _window_size.y - message.position.y - 7.5))
		for id in buttons:
			var b: SidButton = buttons[id]
			b.position = Vector2(_window_size.x / 2.0 + float(b.get_meta("x")) - b.size.x / 2.0, _window_size.y - 8.0 - b.size.y).floor()

	func _show(ids: Array) -> void:
		for id in buttons:
			(buttons[id] as SidButton).visible = ids.has(id)
		visible = true
		_layout()

	func show_no_button() -> void:
		_show([])

	func show_ok(callback := Callable()) -> void:
		_callbacks = { "ok": callback }
		_show(["ok"])

	func show_yes_no(yes_callback: Callable, no_callback := Callable()) -> void:
		_callbacks = { "yes": yes_callback, "no": no_callback }
		_show(["yes", "no"])

	# Three choices; pressing one doesn't close the popup (gengine ShowThreeButton).
	func show_three(callback: Callable) -> void:
		_callbacks = { "left": callback.bind(0), "center": callback.bind(1), "right": callback.bind(2) }
		_show(["left", "center", "right"])

	# One line of text with the input field after it, centered vertically.
	func show_text_input(submit_callback: Callable) -> void:
		_submit = submit_callback
		_show([])
		var line_h := screen.font_height("SID_TEXT_14")
		var msg_w := screen.text_width(message.text, "SID_TEXT_14")
		message.position = Vector2(15, (_window_size.y - line_h) / 2.0)
		message.size = Vector2(_window_size.x / 2.0, line_h)
		input.visible = true
		input.position = Vector2(15.0 + msg_w + 5.0, (_window_size.y - line_h) / 2.0 - 2.0)
		input.size = Vector2(_window_size.x - 20.0 - 15.0 - msg_w, line_h + 4.0)
		if input.is_inside_tree():
			input.grab_focus()

	func submit(value: String) -> void:
		if not input.visible:
			return
		var callback := _submit
		hide_popup()
		if callback.is_valid():
			callback.call(value)

	func hide_popup() -> void:
		visible = false
		if input.is_inside_tree():
			input.release_focus()
		input.visible = false

	func _pressed(id: String) -> void:
		var callback: Callable = _callbacks.get(id, Callable())
		if id in ["ok", "yes", "no"]:
			hide_popup()
		if callback.is_valid():
			callback.call()

	func is_open() -> bool:
		return visible


# ---- Subscreen helpers (gengine SidneyUtil) ----

# The S_BKGND background that covers the desktop and takes the input.
func make_subscreen(subscreen_name: String) -> Control:
	var root := Control.new()
	root.name = subscreen_name
	root.size = DESKTOP_SIZE
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	root.visible = false
	var bg := _image(root, "S_BKGND")
	bg.size = DESKTOP_SIZE
	_desktop.add_child(root)
	# Keep the file list window, menu bars and popups above subscreens.
	for top in [_file_window, _add_box, _menu_layer, _popup_layer, _popup, _notice]:
		if top != null:
			_desktop.move_child(top, -1)
	return root

# A subscreen's menu bar, drawn (and clickable) above the subscreen's windows
# and the file list, as gengine's canvas order 3 has it.
func add_menu_bar(subscreen: Control, bar: SidMenuBar) -> void:
	_lift(bar, subscreen, _menu_layer)
	subscreen.set_meta("menu_bar", bar)

func make_popup(parent: Control) -> SidPopup:
	var p := SidPopup.new(self)
	_lift(p, parent, _popup_layer)
	return p

# Puts `node` on a desktop layer, in a holder shown only while `home` (its
# subscreen) is, and freed with it.
func _lift(node: Control, home: Control, layer: Control) -> void:
	if layer == null:
		home.add_child(node)
		return
	var holder := Control.new()
	holder.name = "%s_%s" % [home.name, layer.get_child_count()]
	holder.size = DESKTOP_SIZE
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	holder.visible = home.visible
	home.visibility_changed.connect(func() -> void: holder.visible = home.visible)
	home.tree_exiting.connect(holder.queue_free)
	layer.add_child(holder)
	holder.add_child(node)

# MAIN MENU, 10 px from the bottom-right corner (SidneyUtil::CreateMainMenuButton).
func make_main_menu_button(parent: Control, callback: Callable) -> SidButton:
	var label_text := text("Main Screen", "HomeButton")
	var button := SidButton.new(self, label_text, "SID_TEXT_18")
	button.size.x = text_width(label_text, "SID_TEXT_18") + 12.0
	button.position = DESKTOP_SIZE - button.size - Vector2(10, 10)
	button.press_sound = "SIDEXIT.WAV"
	button.activated.connect(callback)
	parent.add_child(button)
	return button

# CLOSEWIN close button at (2, 2) of a window.
func make_close_button(parent: Control, callback: Callable) -> TextureButton:
	var b := TextureButton.new()
	b.texture_normal = texture("CLOSEWIN_UP")
	b.texture_pressed = texture("CLOSEWIN_DOWN")
	b.texture_hover = texture("CLOSEWIN_HOVER")
	b.position = Vector2(2, 2)
	if b.texture_normal != null:
		b.size = b.texture_normal.get_size()
	b.pressed.connect(callback)
	parent.add_child(b)
	return b

# A gray-boxed window with a black center.
func make_window(parent: Control, window_size: Vector2, pos: Vector2) -> Control:
	var w := Control.new()
	w.size = window_size
	w.position = pos
	w.mouse_filter = Control.MOUSE_FILTER_STOP
	var box := Box.new(self, Color.BLACK)
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	w.add_child(box)
	parent.add_child(w)
	return w

# A horizontal S_BOX_TOP divider line across a window at y.
func make_divider(parent: Control, y: float) -> TextureRect:
	var d := _image(parent, "S_BOX_TOP", Vector2(0, y))
	d.stretch_mode = TextureRect.STRETCH_TILE
	d.size = Vector2(parent.size.x, maxf(1.0, d.size.y))
	return d

func text_width(value: String, font_name: String) -> float:
	var f := _font(font_name)
	return (f.font as Font).get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, int(f.size)).x

func make_label(parent: Control, value: String, font_name: String, pos: Vector2, label_size: Vector2) -> Label:
	return _label(parent, value, font_name, pos, label_size)

# Height of text wrapped at a width (the original wraps labels at fixed widths).
func text_height(value: String, font_name: String, width: float) -> float:
	var f := _font(font_name)
	var line_h := font_height(font_name)
	if value == "":
		return line_h
	var lines := (f.font as Font).get_multiline_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, width, int(f.size)).y / maxf(1.0, (f.font as Font).get_height(int(f.size)))
	return maxf(line_h, roundf(lines) * (f.font as Font).get_height(int(f.size)))

# A label that wraps at `width`, sized to its wrapped height (or `height` if given).
func wrapped_label(parent: Control, value: String, font_name: String, pos: Vector2, width: float, height := -1.0) -> Label:
	var l := Label.new()
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	style_label(l, font_name)
	l.text = value
	l.position = pos
	l.size = Vector2(width, height if height > 0.0 else text_height(value, font_name, width))
	parent.add_child(l)
	l.size = Vector2(width, height if height > 0.0 else text_height(value, font_name, width))
	return l

func run_dialogue(dialogue_id: String, lines: int, done := Callable()) -> void:
	_sheep("wait StartDialogue(\"%s\", %d)" % [dialogue_id, lines], done)

# ---- Helpers used by the pieces ----

var _textures := {}

func texture(texture_name: String) -> Texture2D:
	var key := texture_name.to_upper()
	if not _textures.has(key):
		_textures[key] = texture_loader.call(key) as Texture2D if texture_loader.is_valid() else null
	return _textures[key]

func text(section: String, key: String) -> String:
	return str(text_lookup.call(section, key)) if text_lookup.is_valid() else ""

func sound(sound_name: String) -> void:
	if play_sound.is_valid():
		play_sound.call(sound_name)

func _font(font_name: String) -> Dictionary:
	var info: Variant = font_info.call(font_name) if font_info.is_valid() else null
	if info is Dictionary and info.get("font") != null:
		return info
	return { "font": ThemeDB.fallback_font, "size": 12, "color": Color(1, 0.85, 0.3) }

# Layout height: the original glyph height, also when drawn with the modern font.
func font_height(font_name: String) -> float:
	var f := _font(font_name)
	return float(f.get("height", f.size))

func style_label(label: Label, font_name: String) -> void:
	var f := _font(font_name)
	label.add_theme_font_override("font", f.font)
	label.add_theme_font_size_override("font_size", int(f.size))
	label.add_theme_color_override("font_color", f.color)
	label.add_theme_constant_override("line_spacing", 0)

func _label(parent: Control, text_value: String, font_name: String, pos: Vector2, label_size: Vector2) -> Label:
	var l := Label.new()
	l.text = text_value
	l.position = pos
	l.size = label_size
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.clip_text = true
	style_label(l, font_name)
	parent.add_child(l)
	return l

func _image(parent: Control, texture_name: String, pos := Vector2.ZERO) -> TextureRect:
	var r := TextureRect.new()
	r.texture = texture(texture_name)
	r.position = pos
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if r.texture != null:
		r.size = r.texture.get_size()
	parent.add_child(r)
	return r

func _ego_is_gabriel() -> bool:
	return ego_name.is_valid() and str(ego_name.call()).nocasecmp_to("Gabriel") == 0

func _sheep(source: String, done := Callable()) -> void:
	if run_sheep.is_valid():
		run_sheep.call(source, done)
	elif done.is_valid():
		done.call()


# ---- Build ----

func _init() -> void:
	name = "SidneyScreen"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

func _ready() -> void:
	resized.connect(_layout)

func _build() -> void:
	if _desktop != null:
		return
	var bg := ColorRect.new()
	bg.color = Color.BLACK
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	_desktop = Control.new()
	_desktop.name = "Desktop"
	_desktop.size = DESKTOP_SIZE
	_desktop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_desktop)
	# Room decoration around the desktop (gengine Sidney ctor; the lama photo
	# only above 480 lines). Drawn behind the desktop image.
	var decor := [["S_SID_BKGD1024_TOP_A", "top"], ["S_SID_BKGD1024_BOTTOM_A", "bottom"],
		["S_SID_BKGD1024_LEFT_A", "left"], ["S_SID_BKGD1024_RIGHT_A", "right"]]
	for d in decor:
		var r := _image(_desktop, d[0])
		var s := r.size
		match d[1]:
			"top": r.position = Vector2((DESKTOP_SIZE.x - s.x) * 0.5, -s.y)
			"bottom": r.position = Vector2((DESKTOP_SIZE.x - s.x) * 0.5, DESKTOP_SIZE.y)
			"left": r.position = Vector2(-s.x, (DESKTOP_SIZE.y - s.y) * 0.5)
			"right": r.position = Vector2(DESKTOP_SIZE.x, (DESKTOP_SIZE.y - s.y) * 0.5)
	var main := _image(_desktop, "S_MAIN_SCN")
	main.size = DESKTOP_SIZE
	var lama := _image(_desktop, "S_SID_BKGD800_LAMA_A")
	lama.name = "Lama"
	lama.position = Vector2(0, DESKTOP_SIZE.y - lama.size.y)
	# Main button bar.
	for i in MAIN_BUTTONS.size():
		var id: String = MAIN_BUTTONS[i]
		var b := TextureButton.new()
		b.name = id
		b.texture_normal = texture("B_%s_U" % id)
		b.texture_hover = texture("B_%s_H" % id)
		b.texture_pressed = texture("B_%s_D" % id)
		b.texture_disabled = texture("B_%s_X" % id)
		b.position = Vector2(MAIN_BUTTON_START + MAIN_BUTTON_SPACING * i, MAIN_BUTTON_Y)
		if b.texture_normal != null:
			b.size = b.texture_normal.get_size()
		b.pressed.connect(func() -> void: press_main(id))
		_desktop.add_child(b)
		_main_buttons[id] = b
	# Exit, 10 px from the bottom-right corner.
	var exit := SidButton.new(self, text("Main Screen", "MenuItem9"), "SID_TEXT_18")
	exit.name = "ExitButton"
	exit.size.x = 80
	exit.position = DESKTOP_SIZE - exit.size - Vector2(10, 10)
	exit.press_sound = "SIDBUTTON3.WAV"
	exit.activated.connect(close)
	_desktop.add_child(exit)
	_build_file_window()
	_build_add_data()
	for layer_name in ["MenuBars", "Popups"]:
		var layer := Control.new()
		layer.name = layer_name
		layer.size = DESKTOP_SIZE
		layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_desktop.add_child(layer)
		if layer_name == "MenuBars":
			_menu_layer = layer
		else:
			_popup_layer = layer
	_build_popup()
	_notice = _label(_desktop, "", "SID_TEXT_14", Vector2(0, 440), Vector2(DESKTOP_SIZE.x, 16))
	_notice.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

# gengine SidneyFiles::FileListWindow: 154x350 at (40, 66), close button,
# title, a scrolling list of "-Directory" headers and "  File" entries.
func _build_file_window() -> void:
	_file_window = Control.new()
	_file_window.name = "FileList"
	_file_window.position = Vector2(40, 66)
	_file_window.size = Vector2(154, 350)
	_file_window.mouse_filter = Control.MOUSE_FILTER_STOP
	_file_window.visible = false
	_desktop.add_child(_file_window)
	var box := Box.new(self, Color.BLACK)
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	_file_window.add_child(box)
	var divider := _image(_file_window, "S_BOX_TOP", Vector2(0, 20))
	divider.size.x = 154
	divider.stretch_mode = TextureRect.STRETCH_TILE
	var title := _label(_file_window, text("Analyze Screen", "FileList"), "SID_TEXT_18", Vector2(0, 2), Vector2(154, 20))
	title.name = "Title"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var close_button := TextureButton.new()
	close_button.texture_normal = texture("CLOSEWIN_UP")
	close_button.texture_pressed = texture("CLOSEWIN_DOWN")
	close_button.texture_hover = texture("CLOSEWIN_HOVER")
	close_button.position = Vector2(2, 2)
	if close_button.texture_normal != null:
		close_button.size = close_button.texture_normal.get_size()
	close_button.pressed.connect(hide_file_windows)
	_file_window.add_child(close_button)
	var scroll := ScrollContainer.new()
	scroll.position = Vector2(0, 21)
	scroll.size = Vector2(153, 328)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_file_window.add_child(scroll)
	_file_list = VBoxContainer.new()
	_file_list.add_theme_constant_override("separation", 0)
	scroll.add_child(_file_list)

func _build_add_data() -> void:
	_add_box = Control.new()
	_add_box.name = "AddData"
	_add_box.size = Vector2(248, 44)
	_add_box.position = (DESKTOP_SIZE - _add_box.size) * 0.5
	_add_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_add_box.visible = false
	_desktop.add_child(_add_box)
	var outer := Box.new(self, Color(0, 0, 0, 160.0 / 255.0))
	outer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_add_box.add_child(outer)
	var inner := Box.new(self, Color(0, 0, 0, 180.0 / 255.0))
	inner.size = Vector2(220, 17)
	inner.position = (_add_box.size - inner.size) * 0.5
	_add_box.add_child(inner)
	_add_label = _label(inner, "", "SID_TEXT_14_GRN", Vector2(10, 0), Vector2(200, 16))
	_add_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

# gengine SidneyFakeInputPopup: 241x105, header / prompt / typed text, OK button.
func _build_popup() -> void:
	_popup = Control.new()
	_popup.name = "InputPopup"
	_popup.size = Vector2(241, 105)
	_popup.position = ((DESKTOP_SIZE - _popup.size) * 0.5).floor()
	_popup.mouse_filter = Control.MOUSE_FILTER_STOP
	_popup.visible = false
	_desktop.add_child(_popup)
	var box := Box.new(self, Color.BLACK)
	box.set_anchors_preset(Control.PRESET_FULL_RECT)
	_popup.add_child(box)
	for y in [12, 34, 56]:
		_popup_labels.append(_label(_popup, "", "SID_TEXT_14", Vector2(15, y), Vector2(226, 20)))
	_popup_ok = SidButton.new(self, text("AddData Screen", "OKButton"), "SID_PDN_10_L")
	_popup_ok.position = Vector2(15, 77)
	_popup_ok.size = Vector2(40, 13)
	_popup_ok.enabled = false
	_popup_ok.activated.connect(func() -> void:
		_popup.visible = false
		_popup_ok.enabled = false
		var done := _popup_done
		_popup_done = Callable()
		if done.is_valid():
			done.call())
	_popup.add_child(_popup_ok)

# The desktop at the largest scale that fits (whole numbers when >= 1, so the
# bitmap fonts stay crisp), centered.
func _layout() -> void:
	if _desktop == null:
		return
	var area := size if size.x > 0 and size.y > 0 else DESKTOP_SIZE
	var s := minf(area.x / DESKTOP_SIZE.x, area.y / DESKTOP_SIZE.y)
	if s >= 1.0:
		s = floorf(s)
	_desktop.scale = Vector2(s, s)
	_desktop.position = ((area - DESKTOP_SIZE * s) * 0.5).floor()
	var lama := _desktop.get_node_or_null("Lama") as CanvasItem
	if lama != null:
		lama.visible = area.y > 480


# ---- Show / hide ----

func is_showing() -> bool:
	return _showing

func open() -> void:
	_build()
	_showing = true
	exit_location = ""
	visible = true
	_layout()
	if email != null:
		email.screen = self
		email.build()   # the NEW E-MAIL label shows on every subscreen
		email.check_received()
	_check_mosely_print()

# GK3.exe FUN_00649ad1 (Sidney opening): with GotPMoselyPrint set, from 205P on,
# Mosely's print (file 8 = id 7) is added if missing, with the "input complete"
# popup typing ScanItem8.
func _check_mosely_print() -> void:
	if files == null or files.has_file(7) or not get_flag.is_valid() or not bool(get_flag.call("GotPMoselyPrint")):
		return
	var tb := GK3TimeblockRules.order_of(str(get_timeblock.call())) if get_timeblock.is_valid() else -1
	if tb < GK3TimeblockRules.order_of("205P"):
		return
	files.add_file(7)
	show_input_popup(text("AddData Screen", "InputComplete"), text("AddData Screen", "InputPrompt"), files.display_name(7))

# Exit button (gengine Sidney::Hide).
func close() -> void:
	if not _showing:
		return
	_showing = false
	visible = false
	hide_file_windows()
	_hide_subscreens()
	_add_box.visible = false
	_popup.visible = false
	closed.emit()

# Message 9999 to the shell (GK3.exe handler at 0x631935, sent when certain
# Analyze map / Search dialogues finish): Sidney closes; with LockedHexagram set
# it's the normal exit to R25, otherwise SetLocation("hal").
func exit_by_message() -> void:
	var locked := get_flag.is_valid() and bool(get_flag.call("LockedHexagram"))
	exit_location = "" if locked else "HAL"
	close()

func _hide_subscreens() -> void:
	if email != null:
		email.hide()
	if translate != null:
		translate.hide()
	if make_id != null:
		make_id.hide()
	if suspects != null:
		suspects.hide()
	if search != null:
		search.hide()
	if analyze != null:
		analyze.hide()

func subscreen_showing() -> String:
	if email != null and email.is_showing():
		return "EMAIL"
	if translate != null and translate.is_showing():
		return "TRANSL"
	if make_id != null and make_id.is_showing():
		return "MAKEID"
	if suspects != null and suspects.is_showing():
		return "SUSPT"
	if search != null and search.is_showing():
		return "SEARCH"
	if analyze != null and analyze.is_showing():
		return "ANALYZE"
	return ""

# Opens a subscreen (optionally with a file); false if it isn't ported yet.
func open_subscreen(id: String, file_id := -1) -> bool:
	match id:
		"EMAIL":
			if email == null:
				return false
			_hide_subscreens()
			email.show()
		"TRANSL":
			if translate == null:
				return false
			_hide_subscreens()
			translate.screen = self
			translate.files = files
			translate.show(file_id)
		"MAKEID":
			if make_id == null:
				return false
			_hide_subscreens()
			make_id.screen = self
			make_id.show()
		"ANALYZE":
			if analyze == null:
				return false
			_hide_subscreens()
			analyze.screen = self
			analyze.files = files
			analyze.show(file_id)
		"SEARCH":
			if search == null:
				return false
			_hide_subscreens()
			search.screen = self
			search.show()
		"SUSPT":
			if suspects == null:
				return false
			_hide_subscreens()
			suspects.screen = self
			suspects.files = files
			suspects.show()
			if file_id >= 0:
				suspects.open_file(file_id + 1)
		_:
			return false
	return true

func show_notice(message: String) -> void:
	if _notice != null:
		_notice.text = message
		_notice_timer = 3.0


# ---- Main buttons ----

func press_main(id: String) -> void:
	if not _showing or _adding or _popup.visible:
		return
	sound("SIDENTER.WAV")
	if GABE_REFUSALS.has(id) and _ego_is_gabriel():
		_sheep("wait StartDialogue(\"%s\", 1)" % GABE_REFUSALS[id])
		return
	match id:
		"FILES":
			show_files(func(file_id: int) -> void:
				sound("SIDENTER.WAV")
				var target := _subscreen_for(file_id)
				if not open_subscreen(target, file_id):
					subscreen_requested.emit(target, file_id))
		"ADDATA":
			hide_file_windows()
			start_add_data()
		_:
			hide_file_windows()
			if not open_subscreen(id):
				subscreen_requested.emit(id, -1)

# Where opening a file leads (gengine Sidney ctor, Files button).
static func _subscreen_for(file_id: int) -> String:
	match GK3SidneyFiles.file_type(file_id):
		GK3SidneyFiles.TYPE_IMAGE:
			return "ANALYZE"
		GK3SidneyFiles.TYPE_TEXT, GK3SidneyFiles.TYPE_AUDIO:
			return "TRANSL"
		GK3SidneyFiles.TYPE_LICENSE, GK3SidneyFiles.TYPE_FINGERPRINT:
			return "SUSPT"
	return ""


# ---- File list ----

func show_files(on_select := Callable()) -> void:
	_build()
	# Grace's one-time hint when there's nothing to open (gengine SidneyFiles::Show).
	if get_flag.is_valid() and not bool(get_flag.call("PlayedEmptyFilelistDialog")) and not _ego_is_gabriel():
		if files == null or files.is_empty():
			_sheep("wait StartDialogue(\"026Y22Z291\", 1)")
		if set_flag.is_valid():
			set_flag.call("PlayedEmptyFilelistDialog", true)
	_file_select = on_select
	(_file_window.get_node("Title") as Label).text = text("Analyze Screen", "FileList")
	for child in _file_list.get_children():
		child.queue_free()
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 8)
	_file_list.add_child(spacer)
	for d in GK3SidneyFiles.DIRECTORIES:
		if d[0] == GK3SidneyFiles.TYPE_SHAPE:
			continue
		_file_list.add_child(_list_entry("-" + text("Main Screen", d[1]), "SID_TEXT_14_UL", -1))
		if files != null:
			for id in files.files_of_type(d[0]):
				_file_list.add_child(_list_entry("  " + files.display_name(id), "SID_TEXT_14", id))
	_file_window.visible = true

func _list_entry(entry_text: String, font_name: String, file_id: int) -> Control:
	var l := Label.new()
	l.text = entry_text
	l.custom_minimum_size = Vector2(128, 16)
	l.clip_text = true
	style_label(l, font_name)
	var row := MarginContainer.new()
	row.add_theme_constant_override("margin_left", 10)
	row.add_child(l)
	if file_id >= 0:
		row.mouse_filter = Control.MOUSE_FILTER_STOP
		row.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		row.gui_input.connect(func(event: InputEvent) -> void:
			if event is InputEventMouseButton and event.pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
				select_file(file_id))
	return row

# A choice list in the file list window (the Analyze map's Shape List / Grid
# List). Picking an entry closes the window and calls on_select(index).
func show_list(title: String, entries: Array, on_select: Callable) -> void:
	_build()
	_file_select = on_select
	(_file_window.get_node("Title") as Label).text = title
	for child in _file_list.get_children():
		child.queue_free()
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 8)
	_file_list.add_child(spacer)
	for i in entries.size():
		_file_list.add_child(_list_entry("  " + str(entries[i]), "SID_TEXT_14", i))
	_file_window.visible = true

func select_file(file_id: int) -> void:
	_file_window.visible = false
	if _file_select.is_valid():
		_file_select.call(file_id)

func hide_file_windows() -> void:
	if _file_window != null:
		_file_window.visible = false

func is_file_list_showing() -> bool:
	return _file_window != null and _file_window.visible


# ---- Add Data (gengine SidneyAddData) ----

func is_adding_data() -> bool:
	return _adding

func start_add_data() -> void:
	# Nothing to scan yet at 207A.
	if get_timeblock.is_valid() and str(get_timeblock.call()).to_upper() == "207A":
		_sheep("wait StartDialogue(\"0264G2ZPF1\", 2)")
		return
	_show_add_box("WaitForInput", false)
	_sheep("wait SetTimerSeconds(2); ShowInventory();", func() -> void:
		_add_box.visible = false
		_adding = true
		if set_flag.is_valid():
			set_flag.call("UsingScanner", true)
		if set_var.is_valid():
			set_var.call("SidScanner", 0))

func _show_add_box(key: String, blink: bool) -> void:
	_add_box.visible = true
	_add_label.text = text("AddData Screen", key)
	style_label(_add_label, "SID_TEXT_14_GRN")
	_add_label.set_meta("green", true)
	_add_blink = ADD_DATA_BLINK if blink else -1.0

# Called every frame while adding: once the inventory is closed and nothing plays.
func _finish_add_data() -> void:
	if is_busy.is_valid() and bool(is_busy.call()):
		return
	if set_flag.is_valid():
		set_flag.call("UsingScanner", false)
	_adding = false
	var id := (int(get_var.call("SidScanner")) if get_var.is_valid() else 0) - 1
	if id < 0 or id > GK3SidneyFiles.max_id():
		_show_add_box("AbortInput", false)
		_sheep("wait SetTimerSeconds(2);", func() -> void: _add_box.visible = false)
	elif files != null and files.has_file(id):
		_sheep("wait StartDialogue(\"%s\", 1)" % ("02O4G2K6R1" if _ego_is_gabriel() else "02O4G716R1"))
	else:
		_show_add_box("ScanningItem", true)
		sound("SIDSCAN.WAV")
		_sheep("wait SetTimerSeconds(2);", func() -> void:
			if files != null:
				files.add_file(id)
			_add_box.visible = false
			show_input_popup(text("AddData Screen", "InputComplete"), text("AddData Screen", "InputPrompt"),
				files.display_name(id) if files != null else text("AddData Screen", "ScanItem%d" % (id + 1))))

# gengine SidneyFakeInputPopup::Show: types the text one letter every 0.2-0.5 s
# (with key sounds), waits 1 s, then presses OK.
func show_input_popup(header: String, prompt: String, to_type: String, done := Callable()) -> void:
	_popup_labels[0].text = header
	_popup_labels[1].text = prompt
	_popup_labels[2].text = ""
	_typing = to_type
	_typed = 0
	_type_timer = random.randf_range(TYPE_INTERVAL.x, TYPE_INTERVAL.y)
	_popup_done = done
	_popup.visible = true

func is_popup_showing() -> bool:
	return _popup != null and _popup.visible

func _advance_typing(delta: float) -> void:
	if _type_timer <= 0.0:
		return
	_type_timer -= delta
	if _type_timer > 0.0:
		return
	if _typed < _typing.length():
		_typed += 1
		_popup_labels[2].text = _typing.substr(0, _typed)
		_type_timer = random.randf_range(TYPE_INTERVAL.x, TYPE_INTERVAL.y) if _typed < _typing.length() else 1.0
		sound("COMPKEYSIN%d.WAV" % random.randi_range(1, 4))
	else:
		_popup_ok.enabled = true
		_popup_ok.press()
		sound("COMPKEYSPACE.WAV")


# ---- Frame update ----

func advance(delta: float) -> void:
	if email != null:
		email.advance(delta)
	if translate != null:
		translate.advance(delta)
	if suspects != null:
		suspects.advance(delta)
	if analyze != null:
		analyze.advance(delta)
	if not _showing:
		return
	if _adding:
		_finish_add_data()
	elif _add_box.visible and _add_blink > 0.0:
		_add_blink -= delta
		if _add_blink <= 0.0:
			var green := not bool(_add_label.get_meta("green", true))
			style_label(_add_label, "SID_TEXT_14_GRN" if green else "SID_TEXT_14")
			_add_label.set_meta("green", green)
			_add_blink = ADD_DATA_BLINK
	_advance_typing(delta)
	if _notice_timer > 0.0:
		_notice_timer -= delta
		if _notice_timer <= 0.0:
			_notice.text = ""

func _process(delta: float) -> void:
	advance(delta)
