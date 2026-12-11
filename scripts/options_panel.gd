extends Control
class_name GK3OptionsPanel

# GK3OptionsPanel — this port's game options (GameSettings), opened from the
# option bar's Advanced Options > Graphics button. The original graphics
# subsection (3D driver, resolution, gamma, incremental rendering, ...) has
# nothing this port can change, so the button opens this panel instead. It is
# drawn with GK3's own UI parts so it looks like the rest of the game:
# - the help screen's box (HELPSCREEN.TXT: help_box_* nine-slice on black,
#   TitleFont f_arial_t12 for titles, UseFont f_arial_t8 for text) and its
#   EXIT button art;
# - the option bar's controls (RC_LAYOUT.TXT): rc_but_r / rc_but_chk /
#   rc_but_dis check boxes, RC_SO_SLIDER handles, and the RC_ARW / RC_BOX
#   dropdown (GK3Dropdown, gengine UIDropdown).
# Two columns: General (font style and text size with a caption preview, display
# mode, aspect ratio, UI size, Esc skip, mouse-look and camera speeds, hints,
# free camera) and Graphics (shadow resolution and the experimental looks).
# Changes apply and save at once. The layout is a 640x480 canvas scaled to the
# window like the other GK3 screens. The caption preview sits outside the
# canvas, so it shows captions at their real in-game size.

signal closed

const LAYOUT_SIZE := Vector2(640, 480)
const BOX := Rect2(20, 20, 600, 440)
const COLUMN_X: Array[float] = [16.0, 316.0]
const COLUMN_WIDTH := 268.0
const FIRST_ROW_Y := 60.0
const ROW_STEP := 22.0
const ROW_HEIGHT := 15.0
const DROPDOWN_WIDTH := 132.0
const SLIDER_TRACK := 90.0
const SLIDER_VALUE_WIDTH := 30.0
const PREVIEW_RECT := Rect2(16, 316, 268, 64)   # in the box
const TITLE_FONT := "F_ARIAL_T12"
const TEXT_FONT := "F_ARIAL_T8"
const DIM := Color(1, 1, 1, 0.6)

const SCALE_LABELS := ["Auto (window size)", "1x (original)", "1.5x", "2x", "3x", "4x"]

var settings: Node = null                # GameSettings
var style_preview := Callable()          # (label: Label) -> void: style like a caption
var texture_loader := Callable()         # (name) -> Texture2D
var font_style := Callable()             # (.FON name) -> { font, size, color } or {}

var _canvas: Control
var _box: Control
var _overlay: Control                    # dropdown lists open here
var _titles: Array[Label] = []
var _texts: Array[Label] = []
var _dropdowns: Array[GK3Dropdown] = []
var _checks: Array[TextureButton] = []
var _sliders: Array[Control] = []
var _exit: TextureButton
var _art_ready := false

var _font: GK3Dropdown
var _scale: GK3Dropdown
var _window: GK3Dropdown
var _aspect: GK3Dropdown
var _ui_scale: GK3Dropdown
var _esc_skip: GK3Dropdown
var _shadow_res: GK3Dropdown
var _look_speed: Control
var _move_speed: Control
var _free_camera: TextureButton
var _extended_hints: TextureButton
var _modern_lighting: TextureButton
var _modern_shadows: TextureButton
var _prop_shadows: TextureButton
var _prop_shadows_label: Label
var _modern_water: TextureButton
var _normal_maps: TextureButton
var _ambient_occlusion: TextureButton
var _note: Label
var _preview_holder: ColorRect
var _preview: Label


func _init() -> void:
	name = "OptionsPanel"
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
	_box.position = BOX.position
	_box.size = BOX.size
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.draw.connect(_draw_box)
	_canvas.add_child(_box)

	var title := _title("Options", Vector2(0, 8))
	title.size = Vector2(BOX.size.x, 0)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title("General", Vector2(COLUMN_X[0], 34))
	_title("Graphics", Vector2(COLUMN_X[1], 34))

	# General.
	var row := 0
	_font = _dropdown_row(0, row, "Font", ["Original (GK3)", "Modern"], "", _on_font_selected)
	row += 1
	_scale = _dropdown_row(0, row, "Text size", SCALE_LABELS, "", _on_scale_selected)
	row += 1
	_window = _dropdown_row(0, row, "Display (F11)", ["Windowed", "Fullscreen"], "", func(i: int) -> void:
		if settings != null:
			settings.set_window_mode("windowed" if i == 0 else "fullscreen"))
	row += 1
	_aspect = _dropdown_row(0, row, "Aspect ratio", ["Display", "4:3 (original)", "16:10", "16:9", "21:9"], "", func(i: int) -> void:
		if settings != null:
			settings.set_aspect_ratio(float(GameSettingsAspects.values()[i])))
	row += 1
	_ui_scale = _dropdown_row(0, row, "UI size (icons, screens)", SCALE_LABELS, "", func(i: int) -> void:
		if settings != null:
			settings.set_ui_scale(float(GameSettingsScales.values()[i])))
	row += 1
	_esc_skip = _dropdown_row(0, row, "Esc skips", ["Whole action (original)", "One dialogue line"],
		"Original: Esc jumps to the end of the current conversation or cutscene. One line: Esc ends only the line being spoken.",
		func(i: int) -> void:
			if settings != null:
				settings.set_esc_skip("line" if i == 1 else "action"))
	row += 1
	_look_speed = _slider_row(0, row, "Mouse look speed", func(v: float) -> void:
		if settings != null:
			settings.set_mouse_look_speed(v))
	row += 1
	_move_speed = _slider_row(0, row, "Camera speed (WASD)", func(v: float) -> void:
		if settings != null:
			settings.set_camera_move_speed(v))
	row += 1
	_extended_hints = _check_row(0, row, "Hints everywhere",
		"Not only on the driving map: the option bar's hint button gives step-by-step hints for what is left to do (a vague nudge first, then a clearer one, then the solution).",
		func(on: bool) -> void:
			if settings != null:
				settings.set_extended_hints(on))
	row += 1
	_free_camera = _check_row(0, row, "Debug: free camera", "Ignore the room's camera bounds.", func(on: bool) -> void:
		if settings != null:
			settings.set_debug_free_camera(on))
	row += 1
	_note = _text("Original fonts scale in whole steps to stay sharp.", Vector2(COLUMN_X[0], _row_y(row) + 4))
	_note.modulate = DIM

	# Graphics.
	row = 0
	_shadow_res = _dropdown_row(1, row, "Shadow resolution", ["Low (2048)", "Medium (4096)", "High (8192)"],
		"Sharpness of real-time shadows. Higher uses more video memory.",
		func(i: int) -> void:
			if settings != null:
				settings.set_shadow_resolution(int(GameSettingsShadows.values()[i])))
	row += 1
	var experimental := _text("Experimental (changes the original look):", Vector2(COLUMN_X[1], _row_y(row) + 6))
	experimental.modulate = DIM
	row += 1
	_modern_lighting = _check_row(1, row, "Modern character lighting",
		"Characters are lit by real-time lights instead of the original lighting.",
		func(on: bool) -> void:
			if settings != null:
				settings.set_modern_lighting(on))
	row += 1
	_modern_shadows = _check_row(1, row, "Real-time character shadows", "", func(on: bool) -> void:
		_set_check_enabled(_prop_shadows, _prop_shadows_label, on)
		if settings != null:
			settings.set_modern_shadows(on))
	row += 1
	_prop_shadows = _check_row(1, row, "Real-time prop shadows",
		"Objects in the scene (furniture, trees, ...) cast real-time shadows too. Needs character shadows.",
		func(on: bool) -> void:
			if settings != null:
				settings.set_prop_shadows(on))
	_prop_shadows_label = _texts[_texts.size() - 1]
	row += 1
	_modern_water = _check_row(1, row, "Modern water",
		"Fountains and streams use an animated water shader with ripples and reflections.",
		func(on: bool) -> void:
			if settings != null:
				settings.set_modern_water(on))
	row += 1
	_normal_maps = _check_row(1, row, "Generated normal maps",
		"Objects get surface relief from normal maps generated from their textures (characters too with modern lighting).",
		func(on: bool) -> void:
			if settings != null:
				settings.set_generated_normal_maps(on))
	row += 1
	_ambient_occlusion = _check_row(1, row, "Ambient occlusion",
		"Soft contact shadows in corners and under characters and objects (screen-space).",
		func(on: bool) -> void:
			if settings != null:
				settings.set_ambient_occlusion(on))
	row += 1
	var off_note := _text("All are off by default.", Vector2(COLUMN_X[1], _row_y(row) + 4))
	off_note.modulate = DIM

	_exit = TextureButton.new()
	_exit.name = "ExitButton"
	_exit.focus_mode = Control.FOCUS_NONE
	_exit.pressed.connect(close_panel)
	_box.add_child(_exit)

	_overlay = Control.new()
	_overlay.name = "Overlay"
	_overlay.size = LAYOUT_SIZE
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.add_child(_overlay)
	for d in _dropdowns:
		d.list_parent = _overlay

	# The caption preview, unscaled (placed over PREVIEW_RECT in _layout_canvas).
	_preview_holder = ColorRect.new()
	_preview_holder.name = "Preview"
	_preview_holder.color = Color.BLACK
	_preview_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview_holder.clip_contents = true
	add_child(_preview_holder)
	_preview = Label.new()
	_preview.text = "Mosely, what are you doing here?"
	_preview.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_preview.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_preview.set_anchors_preset(Control.PRESET_FULL_RECT)
	_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview_holder.add_child(_preview)
	_preview_holder.draw.connect(func() -> void: _draw_rc_border(_preview_holder))
	resized.connect(_layout_canvas)


# ---- Building blocks ----

static func _row_y(row: int) -> float:
	return FIRST_ROW_Y + row * ROW_STEP

func _title(text: String, pos: Vector2) -> Label:
	var label := Label.new()
	label.text = text
	label.position = pos
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(label)
	_titles.append(label)
	return label

func _text(text: String, pos: Vector2, tooltip := "") -> Label:
	var label := Label.new()
	label.text = text
	label.position = pos
	label.tooltip_text = tooltip
	label.mouse_filter = Control.MOUSE_FILTER_PASS if tooltip != "" else Control.MOUSE_FILTER_IGNORE
	_box.add_child(label)
	_texts.append(label)
	return label

# A row's label, vertically centered on the ROW_HEIGHT control.
func _row_label(column: int, row: int, text: String, tooltip: String) -> Label:
	var label := _text(text, Vector2(COLUMN_X[column], _row_y(row)), tooltip)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_set_box_size(label, Vector2(COLUMN_WIDTH - DROPDOWN_WIDTH - 6, ROW_HEIGHT))
	return label

# A label's fixed size, re-applied after each font change: a control keeps the
# height it grew to under the window theme's larger font.
func _set_box_size(label: Label, box_size: Vector2) -> void:
	label.set_meta("box_size", box_size)
	label.size = box_size

func _control_x(column: int, width: float) -> float:
	return COLUMN_X[column] + COLUMN_WIDTH - width

func _dropdown_row(column: int, row: int, text: String, items: Array, tooltip: String, on_select: Callable) -> GK3Dropdown:
	_row_label(column, row, text, tooltip)
	var d := GK3Dropdown.new()
	d.position = Vector2(_control_x(column, DROPDOWN_WIDTH), _row_y(row))
	d.size = Vector2(DROPDOWN_WIDTH, ROW_HEIGHT)
	d.tooltip_text = tooltip
	d.set_items(items)
	d.item_selected.connect(on_select)
	_box.add_child(d)
	_dropdowns.append(d)
	return d

# gengine CreateToggle: off = rc_but_r, on = rc_but_chk, disabled = rc_but_dis.
func _check_row(column: int, row: int, text: String, tooltip: String, on_toggle: Callable) -> TextureButton:
	var label := _row_label(column, row, text, tooltip)
	_set_box_size(label, Vector2(COLUMN_WIDTH - 24, ROW_HEIGHT))
	var b := TextureButton.new()
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = tooltip
	b.position = Vector2(_control_x(column, 17), _row_y(row))
	b.size = Vector2(17, ROW_HEIGHT)
	b.toggled.connect(on_toggle)
	_box.add_child(b)
	_checks.append(b)
	return b

func _set_check_enabled(b: TextureButton, label: Label, enabled: bool) -> void:
	b.disabled = not enabled
	if label != null:
		label.modulate = Color.WHITE if enabled else DIM

# A slider (0.1x-5x, default 1x): the RC_SO_SLIDER handle on an RC_BOX_TOP
# line, with the value to its right.
func _slider_row(column: int, row: int, text: String, on_change: Callable) -> Control:
	var width := SLIDER_TRACK + 6 + SLIDER_VALUE_WIDTH
	_set_box_size(_row_label(column, row, text, ""), Vector2(COLUMN_WIDTH - width - 6, ROW_HEIGHT))
	var slider := Control.new()
	slider.position = Vector2(_control_x(column, width), _row_y(row))
	slider.size = Vector2(SLIDER_TRACK, ROW_HEIGHT)
	slider.mouse_filter = Control.MOUSE_FILTER_STOP
	slider.set_meta("value", 1.0)
	slider.set_meta("on_change", on_change)
	slider.draw.connect(func() -> void: _draw_slider(slider))
	slider.gui_input.connect(func(event: InputEvent) -> void:
		var mb := event as InputEventMouseButton
		var motion := event as InputEventMouseMotion
		var x := -1.0
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			x = mb.position.x
		elif motion != null and (motion.button_mask & MOUSE_BUTTON_MASK_LEFT) != 0:
			x = motion.position.x
		if x >= 0.0:
			set_slider_value(slider, slider_value_at(x, SLIDER_TRACK), true)
			slider.accept_event())
	_box.add_child(slider)
	var value := _text("1.0x", Vector2(slider.position.x + SLIDER_TRACK + 6, _row_y(row)))
	value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_set_box_size(value, Vector2(SLIDER_VALUE_WIDTH, ROW_HEIGHT))
	slider.set_meta("value_label", value)
	_sliders.append(slider)
	return slider

# Slider position (0..track) -> speed, 0.1x-5x in 0.1 steps.
static func slider_value_at(x: float, track: float) -> float:
	var t := clampf(x / maxf(1.0, track), 0.0, 1.0)
	return snappedf(0.1 + t * (5.0 - 0.1), 0.1)

static func slider_x_for(value: float, track: float) -> float:
	return round((clampf(value, 0.1, 5.0) - 0.1) / (5.0 - 0.1) * track)

func set_slider_value(slider: Control, value: float, notify := false) -> void:
	var v := clampf(value, 0.1, 5.0)
	var changed := not is_equal_approx(float(slider.get_meta("value")), v)
	slider.set_meta("value", v)
	(slider.get_meta("value_label") as Label).text = "%.1fx" % v
	slider.queue_redraw()
	if notify and changed:
		(slider.get_meta("on_change") as Callable).call(v)

func get_slider_value(slider: Control) -> float:
	return float(slider.get_meta("value"))

func _draw_slider(slider: Control) -> void:
	var line := _tex("RC_BOX_TOP")
	var mid := floorf(slider.size.y * 0.5)
	if line != null:
		slider.draw_texture_rect(line, Rect2(0, mid, slider.size.x, line.get_size().y), true)
	else:
		slider.draw_line(Vector2(0, mid), Vector2(slider.size.x, mid), Color.GRAY)
	var handle := _tex("RC_SO_SLIDER")
	var hs := handle.get_size() if handle != null else Vector2(4, 8)
	var hx := slider_x_for(float(slider.get_meta("value")), slider.size.x - hs.x)
	var pos := Vector2(hx, floorf((slider.size.y - hs.y) * 0.5))
	if handle != null:
		slider.draw_texture(handle, pos)
	else:
		slider.draw_rect(Rect2(pos, hs), Color.WHITE)


# ---- Art, fonts and layout ----

var _textures := {}                      # name -> Texture2D (the loader makes a new one per call)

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
	for d in _dropdowns:
		d.texture_loader = texture_loader
		d.font_style = font_style
		d.setup_art()
	for b in _checks:
		b.texture_normal = _tex("RC_BUT_R")
		b.texture_pressed = _tex("RC_BUT_CHK")
		b.texture_disabled = _tex("RC_BUT_DIS")
		if b.texture_normal == null:
			b.custom_minimum_size = Vector2(17, 15)
	_exit.texture_normal = _tex("EXIT_U")
	_exit.texture_hover = _tex("EXIT_H")
	_exit.texture_pressed = _tex("EXIT_D")
	if _exit.texture_normal == null:
		_exit.custom_minimum_size = Vector2(49, 28)
	var exit_size := _exit.texture_normal.get_size() if _exit.texture_normal != null else _exit.custom_minimum_size
	_exit.position = Vector2(floorf((BOX.size.x - exit_size.x) * 0.5), BOX.size.y - exit_size.y - 10)
	_exit.tooltip_text = "Close"
	_box.queue_redraw()

func _apply_fonts() -> void:
	for entry: Array in [[_titles, TITLE_FONT], [_texts, TEXT_FONT]]:
		var st: Dictionary = font_style.call(str(entry[1])) if font_style.is_valid() else {}
		for label: Label in entry[0]:
			if st.is_empty():
				label.remove_theme_font_override("font")
				label.remove_theme_font_size_override("font_size")
				label.remove_theme_color_override("font_color")
			else:
				label.add_theme_font_override("font", st.font)
				label.add_theme_font_size_override("font_size", int(st.size))
				label.add_theme_color_override("font_color", st.color)
			if label.has_meta("box_size"):
				label.size = label.get_meta("box_size")
	for d in _dropdowns:
		d.apply_font()

func _canvas_scale() -> float:
	var view := size if size != Vector2.ZERO else LAYOUT_SIZE
	return maxf(1.0, minf(view.x / LAYOUT_SIZE.x, view.y / LAYOUT_SIZE.y))

func _layout_canvas() -> void:
	var view := size if size != Vector2.ZERO else LAYOUT_SIZE
	var s := _canvas_scale()
	_canvas.scale = Vector2(s, s)
	_canvas.position = ((view - LAYOUT_SIZE * s) * 0.5).floor()
	_preview_holder.position = _canvas.position + (BOX.position + PREVIEW_RECT.position) * s
	_preview_holder.size = PREVIEW_RECT.size * s
	_preview_holder.queue_redraw()

# The help screen's nine-slice (gengine HelpScreen / UINineSlice): black, the
# side/top sprites tiled on the edges, corners on top.
func _draw_box() -> void:
	var r := Rect2(Vector2.ZERO, _box.size)
	_box.draw_rect(r, Color.BLACK)
	var top := _tex("HELP_BOX_TOP")
	var side := _tex("HELP_BOX_SIDE")
	if top != null:
		var h := top.get_size().y
		_box.draw_texture_rect(top, Rect2(0, 0, r.size.x, h), true)
		_box.draw_texture_rect(top, Rect2(0, r.size.y - h, r.size.x, h), true)
	if side != null:
		var w := side.get_size().x
		_box.draw_texture_rect(side, Rect2(0, 0, w, r.size.y), true)
		_box.draw_texture_rect(side, Rect2(r.size.x - w, 0, w, r.size.y), true)
	for entry: Array in [["TL", Vector2(0, 0)], ["TR", Vector2(1, 0)], ["BL", Vector2(0, 1)], ["BR", Vector2(1, 1)]]:
		var t := _tex("HELP_BOX_CORNER_" + str(entry[0]))
		if t != null:
			var anchor: Vector2 = entry[1]
			_box.draw_texture(t, r.size * anchor - t.get_size() * anchor)
	# Column divider.
	var line := _tex("HELP_BOX_SIDE")
	if line != null:
		var x := COLUMN_X[1] - 16.0
		_box.draw_texture_rect(line, Rect2(x, 34, line.get_size().x, BOX.size.y - 34 - 50), true)

# RC_BOX edges around the caption preview, at the canvas scale.
func _draw_rc_border(target: Control) -> void:
	var s := _canvas_scale()
	var top := _tex("RC_BOX_TOP")
	var side := _tex("RC_BOX_SIDE")
	var r := Rect2(Vector2.ZERO, target.size)
	if top != null:
		target.draw_texture_rect(top, Rect2(0, 0, r.size.x, top.get_size().y * s), true)
		target.draw_texture_rect(top, Rect2(0, r.size.y - top.get_size().y * s, r.size.x, top.get_size().y * s), true)
	if side != null:
		target.draw_texture_rect(side, Rect2(0, 0, side.get_size().x * s, r.size.y), true)
		target.draw_texture_rect(side, Rect2(r.size.x - side.get_size().x * s, 0, side.get_size().x * s, r.size.y), true)


# ---- Open / close ----

func is_showing() -> bool:
	return visible

func open() -> void:
	_setup_art()
	_apply_fonts()
	if settings != null:
		set_slider_value(_look_speed, float(settings.mouse_look_speed))
		set_slider_value(_move_speed, float(settings.camera_move_speed))
		_free_camera.set_pressed_no_signal(bool(settings.debug_free_camera))
		_extended_hints.set_pressed_no_signal(bool(settings.extended_hints))
		_esc_skip.select(1 if str(settings.get("esc_skip")) == "line" else 0)
		_modern_lighting.set_pressed_no_signal(bool(settings.modern_lighting))
		_modern_shadows.set_pressed_no_signal(bool(settings.modern_shadows))
		_prop_shadows.set_pressed_no_signal(bool(settings.prop_shadows))
		_set_check_enabled(_prop_shadows, _prop_shadows_label, bool(settings.modern_shadows))
		_modern_water.set_pressed_no_signal(bool(settings.modern_water))
		_normal_maps.set_pressed_no_signal(bool(settings.generated_normal_maps))
		_ambient_occlusion.set_pressed_no_signal(bool(settings.ambient_occlusion))
		_shadow_res.select(maxi(0, GameSettingsShadows.values().find(int(settings.shadow_resolution))))
		_window.select(1 if str(settings.window_mode) == "fullscreen" else 0)
		_ui_scale.select(_index_of(GameSettingsScales.values(), float(settings.ui_scale)))
		_aspect.select(_index_of(GameSettingsAspects.values(), float(settings.aspect_ratio)))
		_font.select(0 if settings.is_original_font() else 1)
		_scale.select(_index_of(GameSettingsScales.values(), float(settings.text_scale)))
	else:
		_set_check_enabled(_prop_shadows, _prop_shadows_label, false)
	visible = true
	_layout_canvas()
	refresh_preview()

static func _index_of(values: Array, value: float) -> int:
	for i in values.size():
		if is_equal_approx(float(values[i]), value):
			return i
	return 0

func close_panel() -> void:
	if visible:
		for d in _dropdowns:
			d.close_list()
		visible = false
		closed.emit()

# Called after text settings change (also by the interpreter): restyles the
# panel's text and the caption preview.
func refresh_preview() -> void:
	if _art_ready:
		_apply_fonts()
	if style_preview.is_valid():
		style_preview.call(_preview)
	_note.visible = settings == null or settings.is_original_font()

func _on_font_selected(index: int) -> void:
	if settings != null:
		settings.set_font_style("original" if index == 0 else "modern")
	refresh_preview()

func _on_scale_selected(index: int) -> void:
	if settings != null:
		settings.set_text_scale(float(GameSettingsScales.values()[index]))
	refresh_preview()

# Esc closes an open dropdown first, then the panel.
func _input(event: InputEvent) -> void:
	if not visible:
		return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or key.physical_keycode != KEY_ESCAPE:
		return
	get_viewport().set_input_as_handled()
	for d in _dropdowns:
		if d.is_open():
			d.close_list()
			return
	close_panel()

# Test access.
func get_dropdown(dropdown_name: String) -> GK3Dropdown:
	return { "font": _font, "scale": _scale, "window": _window, "aspect": _aspect, "ui_scale": _ui_scale,
		"esc_skip": _esc_skip, "shadow_res": _shadow_res }.get(dropdown_name, null)

func get_check(check_name: String) -> TextureButton:
	return { "free_camera": _free_camera, "extended_hints": _extended_hints, "modern_lighting": _modern_lighting,
		"modern_shadows": _modern_shadows, "prop_shadows": _prop_shadows, "modern_water": _modern_water,
		"normal_maps": _normal_maps, "ambient_occlusion": _ambient_occlusion }.get(check_name, null)

func get_speed_slider(slider_name: String) -> Control:
	return _look_speed if slider_name == "look" else _move_speed


# The scale steps offered (GameSettings.TEXT_SCALES; kept here so the panel
# works without the autoload in tests).
class GameSettingsScales:
	static func values() -> Array:
		return [0.0, 1.0, 1.5, 2.0, 3.0, 4.0]

# GameSettings.ASPECT_RATIOS, for the same reason.
class GameSettingsAspects:
	static func values() -> Array:
		return [0.0, 4.0 / 3.0, 16.0 / 10.0, 16.0 / 9.0, 21.0 / 9.0]

# GameSettings.SHADOW_RESOLUTIONS, for the same reason.
class GameSettingsShadows:
	static func values() -> Array:
		return [2048, 4096, 8192]
