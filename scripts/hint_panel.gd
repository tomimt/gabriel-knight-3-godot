extends Control
class_name GK3HintPanel

# GK3HintPanel — the "hints everywhere" window (GK3HintBook; opened by the
# option bar's hint button outside the driving map). One step at a time: its
# first hint, "Show more" for the next tier (the last is the solution), and
# Prev / Next to go through the other open steps (both wrap around). How far
# each step was revealed is kept in `tiers` (id -> hints shown), saved with
# the game.
#
# A port addition, drawn like the help screen (HELPSCREEN.TXT): the
# help_box_* nine-slice on black over a half-transparent tint, TitleFont
# f_arial_t12 for the title, UseFont f_arial_t8 for the text, and its
# PREV / NEXT / EXIT buttons (help screen positions: Prev at x 5, Next at
# the right edge, 35 px from the bottom). "Show more" has no art in the game:
# it is a GK3ArtButton made from the EXIT art. Text follows the Original/Modern
# font style. The layout is a 640x480 canvas scaled to the window; the box
# grows with the hint text.

signal closed

const LAYOUT_SIZE := Vector2(640, 480)
const BOX_WIDTH := 520.0
const MIN_BOX_HEIGHT := 190.0
const MAX_BOX_HEIGHT := 440.0
const TEXT_POS := Vector2(20, 50)
const TEXT_WIDTH := 480.0
const BUTTON_ROW_FROM_BOTTOM := 35.0   # help screen: buttons at height - 35
const BUTTON_SIZE := Vector2(49, 28)
const MORE_WIDTH := 120.0
const BUTTON_GAP := 12.0
const TITLE_FONT := "F_ARIAL_T12"
const TEXT_FONT := "F_ARIAL_T8"
const DIM := Color(1, 1, 1, 0.6)
const NOTHING_LEFT := "Nothing left to hint at here right now. Try another place, or look around for anything you haven't examined or talked about yet."

var tiers := {}            # step id -> number of hints revealed (1..3)
var texture_loader := Callable()   # (name) -> Texture2D
var font_style := Callable()       # (.FON name) -> { font, size, color } or {}

var _steps: Array = []     # GK3HintBook entries
var _index := 0
var _art_ready := false
var _textures := {}

var _canvas: Control
var _box: Control
var _title: Label
var _counter: Label
var _text: Label
var _prev: TextureButton
var _next: TextureButton
var _exit: TextureButton
var _more: GK3ArtButton


func _init() -> void:
	name = "HintPanel"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var tint := ColorRect.new()   # the help screen's canvas tint (0, 0, 0, 128)
	tint.color = Color(0, 0, 0, 128.0 / 255.0)
	tint.set_anchors_preset(Control.PRESET_FULL_RECT)
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tint)
	_canvas = Control.new()
	_canvas.name = "Canvas"
	_canvas.size = LAYOUT_SIZE
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_canvas)
	_box = Control.new()
	_box.name = "Box"
	_box.size = Vector2(BOX_WIDTH, MIN_BOX_HEIGHT)
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.draw.connect(_draw_box)
	_canvas.add_child(_box)
	_title = _label("Hint", HORIZONTAL_ALIGNMENT_CENTER)
	_title.position = Vector2(0, 10)
	_counter = _label("", HORIZONTAL_ALIGNMENT_CENTER)
	_counter.position = Vector2(0, 30)
	_counter.modulate = DIM
	_text = _label("", HORIZONTAL_ALIGNMENT_LEFT)
	_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_text.position = TEXT_POS
	_prev = _art_button()
	_prev.name = "PrevButton"
	_prev.tooltip_text = "Previous hint"
	_prev.pressed.connect(prev_step)
	_next = _art_button()
	_next.name = "NextButton"
	_next.tooltip_text = "Next hint"
	_next.pressed.connect(next_step)
	_exit = _art_button()
	_exit.name = "ExitButton"
	_exit.tooltip_text = "Close"
	_exit.pressed.connect(close_panel)
	_more = GK3ArtButton.new()
	_more.name = "MoreButton"
	_more.caption = "Show more"
	_more.pressed.connect(show_more)
	_box.add_child(_more)
	resized.connect(_layout)

func _label(text: String, align: HorizontalAlignment) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = align
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_constant_override("line_spacing", 0)
	_box.add_child(label)
	return label

func _art_button() -> TextureButton:
	var b := TextureButton.new()
	b.focus_mode = Control.FOCUS_NONE
	_box.add_child(b)
	return b

func _tex(texture_name: String) -> Texture2D:
	if not texture_loader.is_valid():
		return null
	if not _textures.has(texture_name):
		_textures[texture_name] = texture_loader.call(texture_name)
	return _textures[texture_name]

func _setup_art() -> void:
	if _art_ready:
		return
	_art_ready = true
	for entry: Array in [[_prev, "PREV"], [_next, "NEXT"], [_exit, "EXIT"]]:
		var b: TextureButton = entry[0]
		b.texture_normal = _tex(str(entry[1]) + "_U")
		b.texture_hover = _tex(str(entry[1]) + "_H")
		b.texture_pressed = _tex(str(entry[1]) + "_D")
		if b.texture_normal == null:
			b.custom_minimum_size = BUTTON_SIZE   # data without the art
	_more.texture_loader = texture_loader
	_more.font_style = font_style
	_more.setup_art()

func _apply_fonts() -> void:
	for entry: Array in [[[_title], TITLE_FONT], [[_counter, _text], TEXT_FONT]]:
		var st: Dictionary = font_style.call(str(entry[1])) if font_style.is_valid() else {}
		for label: Label in entry[0]:
			if st.is_empty():
				continue
			label.add_theme_font_override("font", st.font)
			label.add_theme_font_size_override("font_size", int(st.size))
			label.add_theme_color_override("font_color", st.color)
	_more.apply_font()

func _layout() -> void:
	var view := size if size != Vector2.ZERO else LAYOUT_SIZE
	var s := maxf(1.0, minf(view.x / LAYOUT_SIZE.x, view.y / LAYOUT_SIZE.y))
	_canvas.scale = Vector2(s, s)
	_canvas.position = ((view - LAYOUT_SIZE * s) * 0.5).floor()
	_box.position = ((LAYOUT_SIZE - _box.size) * 0.5).floor()

# Sizes the box to the text and places the buttons along its bottom.
func _layout_box() -> void:
	var font: Font = _text.get_theme_font("font")
	var font_size := _text.get_theme_font_size("font_size")
	var text_h := 16.0
	if font != null and _text.text != "":
		text_h = font.get_multiline_string_size(_text.text, HORIZONTAL_ALIGNMENT_LEFT, TEXT_WIDTH, font_size, -1,
			TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE).y
	var h := box_height_for(text_h)
	_box.size = Vector2(BOX_WIDTH, h)
	# Labels keep the size they grew to under the window theme's larger font,
	# so set the sizes after the font overrides.
	_title.size = Vector2(BOX_WIDTH, 0)
	_counter.size = Vector2(BOX_WIDTH, 0)
	_text.size = Vector2(TEXT_WIDTH, text_h)
	var y := h - BUTTON_ROW_FROM_BOTTOM
	_prev.position = Vector2(5, y)
	_next.position = Vector2(BOX_WIDTH - 5 - _button_size(_next).x, y)
	var exit_w := _button_size(_exit).x
	var pair := MORE_WIDTH + BUTTON_GAP + exit_w
	var x := floorf((BOX_WIDTH - pair) * 0.5)
	_more.position = Vector2(x, y)
	_more.size = Vector2(MORE_WIDTH, BUTTON_SIZE.y)
	_exit.position = Vector2(x + MORE_WIDTH + BUTTON_GAP, y)
	_layout()
	_box.queue_redraw()

# Title and counter on top, the text, a gap, then the button row.
static func box_height_for(text_height: float) -> float:
	return clampf(TEXT_POS.y + text_height + 16.0 + BUTTON_ROW_FROM_BOTTOM, MIN_BOX_HEIGHT, MAX_BOX_HEIGHT)

func _button_size(b: TextureButton) -> Vector2:
	return b.texture_normal.get_size() if b.texture_normal != null else b.custom_minimum_size

# The help screen's nine-slice (gengine HelpScreen / UINineSlice).
func _draw_box() -> void:
	var r := Rect2(Vector2.ZERO, _box.size)
	_box.draw_rect(r, Color.BLACK)
	var top := _tex("HELP_BOX_TOP")
	var side := _tex("HELP_BOX_SIDE")
	if top != null:
		var th := top.get_size().y
		_box.draw_texture_rect(top, Rect2(0, 0, r.size.x, th), true)
		_box.draw_texture_rect(top, Rect2(0, r.size.y - th, r.size.x, th), true)
	if side != null:
		var sw := side.get_size().x
		_box.draw_texture_rect(side, Rect2(0, 0, sw, r.size.y), true)
		_box.draw_texture_rect(side, Rect2(r.size.x - sw, 0, sw, r.size.y), true)
	for entry: Array in [["TL", Vector2(0, 0)], ["TR", Vector2(1, 0)], ["BL", Vector2(0, 1)], ["BR", Vector2(1, 1)]]:
		var t := _tex("HELP_BOX_CORNER_" + str(entry[0]))
		if t != null:
			var anchor: Vector2 = entry[1]
			_box.draw_texture(t, r.size * anchor - t.get_size() * anchor)


# Shows the open steps (GK3HintBook.relevant), starting with the first.
func open(steps: Array) -> void:
	_steps = steps
	_index = 0
	_setup_art()
	_apply_fonts()
	visible = true
	_refresh()

func close_panel() -> void:
	if visible:
		visible = false
		closed.emit()

func is_showing() -> bool:
	return visible

func step_count() -> int:
	return _steps.size()

func current_index() -> int:
	return _index

func current_id() -> String:
	return str(_steps[_index].id) if _index < _steps.size() else ""

# Hints of the current step revealed so far (at least the first).
func revealed() -> int:
	if _index >= _steps.size():
		return 0
	var step: Dictionary = _steps[_index]
	return clampi(int(tiers.get(str(step.id), 1)), 1, (step.hints as Array).size())

func current_text() -> String:
	return _text.text

func more_label() -> String:
	return _more.caption

func is_more_enabled() -> bool:
	return not _more.disabled

func are_steps_browsable() -> bool:
	return not _next.disabled and not _prev.disabled

func show_more() -> void:
	if _index >= _steps.size():
		return
	var step: Dictionary = _steps[_index]
	tiers[str(step.id)] = mini(revealed() + 1, (step.hints as Array).size())
	_refresh()

func next_step() -> void:
	if _steps.size() > 1:
		_index = (_index + 1) % _steps.size()
		_refresh()

func prev_step() -> void:
	if _steps.size() > 1:
		_index = (_index - 1 + _steps.size()) % _steps.size()
		_refresh()

func _set_step_buttons(enabled: bool) -> void:
	for b: TextureButton in [_prev, _next]:
		b.disabled = not enabled
		b.modulate = Color.WHITE if enabled else Color(1, 1, 1, 0.35)   # the art has no disabled state

func _refresh() -> void:
	if _steps.is_empty():
		_counter.text = ""
		_text.text = NOTHING_LEFT
		_more.disabled = true
		_more.caption = "Show more"
		_set_step_buttons(false)
		_layout_box()
		return
	var step: Dictionary = _steps[_index]
	var hints: Array = step.hints
	var shown := revealed()
	tiers[str(step.id)] = shown
	var parts := PackedStringArray()
	for i in shown:
		parts.append(("Solution: " if i == hints.size() - 1 and hints.size() == GK3HintBook.TIERS else "") + str(hints[i]))
	_text.text = "\n\n".join(parts)
	_counter.text = "Step %d of %d   -   hint %d of %d" % [_index + 1, _steps.size(), shown, hints.size()]
	_more.disabled = shown >= hints.size()
	_more.caption = "Show solution" if shown == hints.size() - 1 and hints.size() == GK3HintBook.TIERS else "Show more"
	_set_step_buttons(_steps.size() > 1)
	_layout_box()
