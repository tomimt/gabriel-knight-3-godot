extends Control
class_name GK3SaveLoadScreen

# GK3SaveLoadScreen — pick a save slot to save into or a save to restore
# (gengine SaveLoadScreen), drawn with the original art on a black screen:
# - LOADSAVE.BMP (640x480) is the frame, with the NAME / DAY/TIME / SCORE header.
# - SAVE* (save mode) or RESTORE* (load mode) at the top right; RESTOREDIS when
#   there's nothing to restore.
# - EXIT* at the bottom left.
# - The list (34, 72), 396x376: rows of 17 px, at most 21 on screen, in three
#   columns 179 / 147 / 60 px wide with 5 px gaps, in F_SSERIF_T8.FON. The
#   selected row has a gray (127) highlight behind each column.
# - The selected save's 160x120 thumbnail at (466, 120).
# - The scrollbar at (430, 67), 385 px tall: SAVELOAD_SCROLLUP/DN_STD/DWN
#   arrows around a tiled SAVELOAD_SCROLLBACK track. The handle (a 2 px beveled
#   box) shows only when the list scrolls and moves the list a whole row at a
#   time. Its height is the visible share of the list (gengine uses 1/(rows off
#   screen), which fills the track when one row is off screen).
# These positions match the gaps and dividers drawn in LOADSAVE.BMP.
#
# Behavior (gengine SaveLoadScreen):
# - Saves are listed oldest first. Save mode adds an "[Empty]" slot at the end.
#   The list opens scrolled to the bottom with the last row selected.
# - In save mode, clicking the selected row (or pressing Save) on the empty
#   slot opens the name field in that row. On an existing save it first asks
#   "OverwriteSave" (MSGBOX.TXT popup) and then edits the old name. Save (or
#   Enter) with the field open saves.
# - Up/Down move the selection (scrolling as needed), Enter presses Save or
#   Restore, and Esc exits. Save/Restore/Exit play SIDBUTN-1.WAV.
# The name field takes at most 32 characters (gengine's stand-in for the
# original's width limit).
#
# Layout is in a 640x480 canvas scaled to the window (like the inventory
# screen), so the original pixel positions keep their proportions.

signal save_requested(path: String, description: String)
signal load_requested(path: String)
signal closed

const MODE_SAVE := "save"
const MODE_LOAD := "load"

const LAYOUT_SIZE := Vector2(640, 480)
const LIST_POS := Vector2(34, 72)
const LIST_SIZE := Vector2(396, 376)
const COLUMN_WIDTHS := [179.0, 147.0, 60.0]
const COLUMN_GAP := 5.0
const ROW_HEIGHT := 17.0
const MAX_ROWS := 21
const TEXT_OFFSET := Vector2(2, 2)
const NAME_MAX_LENGTH := 32
const HIGHLIGHT_COLOR := Color8(127, 127, 127)
const CARET_COLOR := Color8(198, 170, 41)
const THUMBNAIL_RECT := Rect2(466, 120, 160, 120)
const SCROLLBAR_POS := Vector2(430, 67)
const SCROLLBAR_HEIGHT := 385.0
const HANDLE_BORDER := 2.0
const HANDLE_CENTER := Color8(123, 77, 8)
const HANDLE_LIGHT := Color8(181, 125, 0)    # top and left border
const HANDLE_DARK := Color8(90, 28, 33)      # bottom and right border
const LIST_FONT := "F_SSERIF_T8"
const BUTTON_SOUND := "SIDBUTN-1.WAV"
const EMPTY_SLOT_TEXT := "[Empty]"
const GameProgressScript := preload("res://scripts/game_progress.gd")

var texture_loader := Callable()   # (name) -> Texture2D
var font_style := Callable()       # (.FON name) -> { font, size, color } or {}
var text_lookup := Callable()      # (ESTRINGS key) -> String
var play_sound := Callable()       # (sound name) -> void
var msgbox_text := ""              # MSGBOX.TXT for the overwrite popup

var mode := MODE_LOAD
var _saves: Array = []             # oldest first: [{ path, header }]
var _selected := -1                # entry index (the empty slot is _saves.size())
var _scroll := 0                   # entry index of the top row
var _art_ready := false

var _canvas: Control
var _background: TextureRect
var _exit: TextureButton
var _save: TextureButton
var _restore: TextureButton
var _list: Control
var _highlight: Control
var _rows: Array[Control] = []
var _name_input: LineEdit
var _thumbnail: TextureRect
var _scroll_up: TextureButton
var _scroll_down: TextureButton
var _track: Control
var _track_texture: Texture2D
var _dragging := false
var _drag_offset := 0.0
var _popup: GK3ConfirmPopup


# Pure helpers (gengine SaveLoadScreen::PopulateSaveList / OnScrollbarValueChanged).

# Entries that don't fit on screen (0 when everything fits).
static func max_scroll_for(entry_count: int) -> int:
	return maxi(0, entry_count - MAX_ROWS)

# The scroll offset a normalized scrollbar value selects: the last whole-row
# threshold the value has reached.
static func scroll_for_value(value: float, max_scroll: int) -> int:
	if max_scroll <= 0:
		return 0
	var offset := 0
	for i in range(max_scroll + 1):
		if value >= float(i) / max_scroll:
			offset = i
		else:
			break
	return offset

# Name, day/time and score columns. Day/time is the localized "Day<timeblock>"
# string (gengine GameProgress::GetTimeblockDisplayName; `lookup` is the
# ESTRINGS lookup), falling back to GameProgress's own text. Score is "%03i / %03i".
static func row_texts(header: Dictionary, lookup := Callable()) -> PackedStringArray:
	var timeblock := str(header.get("timeblock", ""))
	var day_time := str(lookup.call("Day" + timeblock)) if lookup.is_valid() and timeblock != "" else ""
	if day_time == "" and timeblock != "":
		day_time = GameProgressScript.get_timeblock_display_name_for(timeblock)
	return PackedStringArray([
		str(header.get("description", "")),
		day_time,
		"%03d / %03d" % [int(header.get("score", 0)), int(header.get("max_score", 0))],
	])


func _init() -> void:
	name = "SaveLoadScreen"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var black := ColorRect.new()   # gengine canvas color black
	black.color = Color.BLACK
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(black)
	_canvas = Control.new()
	_canvas.name = "Canvas"
	_canvas.size = LAYOUT_SIZE
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_canvas)
	_background = TextureRect.new()
	_background.size = LAYOUT_SIZE
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.add_child(_background)

	var thumb_back := ColorRect.new()
	thumb_back.color = Color.BLACK
	thumb_back.position = THUMBNAIL_RECT.position
	thumb_back.size = THUMBNAIL_RECT.size
	thumb_back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.add_child(thumb_back)
	_thumbnail = TextureRect.new()
	_thumbnail.position = THUMBNAIL_RECT.position
	_thumbnail.size = THUMBNAIL_RECT.size
	_thumbnail.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_thumbnail.stretch_mode = TextureRect.STRETCH_SCALE
	_thumbnail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.add_child(_thumbnail)

	_list = Control.new()
	_list.name = "SaveList"
	_list.position = LIST_POS
	_list.size = LIST_SIZE
	_list.clip_contents = true
	_list.mouse_filter = Control.MOUSE_FILTER_PASS
	_list.gui_input.connect(_on_list_input)
	_canvas.add_child(_list)
	_highlight = Control.new()
	_highlight.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_list.add_child(_highlight)
	var x := 0.0
	for w: float in COLUMN_WIDTHS:
		var part := ColorRect.new()
		part.color = HIGHLIGHT_COLOR
		part.position = Vector2(x, 0)
		part.size = Vector2(w, ROW_HEIGHT)
		part.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_highlight.add_child(part)
		x += w + COLUMN_GAP
	for i in MAX_ROWS:
		_rows.append(_make_row(i))
	_name_input = LineEdit.new()
	_name_input.name = "SaveNameInput"
	_name_input.max_length = NAME_MAX_LENGTH
	_name_input.size = Vector2(COLUMN_WIDTHS[0], ROW_HEIGHT)
	_name_input.custom_minimum_size = Vector2(COLUMN_WIDTHS[0], ROW_HEIGHT)
	_name_input.caret_blink = true
	_name_input.caret_blink_interval = 0.5
	_name_input.context_menu_enabled = false
	_name_input.add_theme_color_override("caret_color", CARET_COLOR)
	_name_input.add_theme_constant_override("caret_width", 2)
	_name_input.add_theme_constant_override("minimum_character_width", 0)
	for style_name in ["normal", "focus", "read_only"]:
		_name_input.add_theme_stylebox_override(style_name, StyleBoxEmpty.new())
	_name_input.visible = false
	_list.add_child(_name_input)

	_exit = _make_button("ExitButton")
	_exit.pressed.connect(_on_exit_pressed)
	_save = _make_button("SaveButton")
	_save.pressed.connect(_on_save_pressed)
	_restore = _make_button("RestoreButton")
	_restore.pressed.connect(_on_restore_pressed)

	var bar := Control.new()
	bar.name = "Scrollbar"
	bar.position = SCROLLBAR_POS
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.add_child(bar)
	_track = Control.new()
	_track.mouse_filter = Control.MOUSE_FILTER_STOP
	_track.draw.connect(_draw_track)
	_track.gui_input.connect(_on_track_input)
	bar.add_child(_track)
	_scroll_up = TextureButton.new()
	_scroll_up.focus_mode = Control.FOCUS_NONE
	_scroll_up.pressed.connect(func() -> void: _scroll_by(-1))
	bar.add_child(_scroll_up)
	_scroll_down = TextureButton.new()
	_scroll_down.focus_mode = Control.FOCUS_NONE
	_scroll_down.pressed.connect(func() -> void: _scroll_by(1))
	bar.add_child(_scroll_down)

	_popup = GK3ConfirmPopup.new()
	add_child(_popup)
	resized.connect(_layout_canvas)

func _make_row(index: int) -> Control:
	var row := Control.new()
	row.name = "Row%d" % index
	row.position = Vector2(0, index * ROW_HEIGHT)
	row.size = Vector2(LIST_SIZE.x, ROW_HEIGHT)
	row.mouse_filter = Control.MOUSE_FILTER_PASS
	row.gui_input.connect(func(event: InputEvent) -> void:
		var mb := event as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			_on_row_pressed(index))
	var x := 0.0
	for w: float in COLUMN_WIDTHS:
		var label := Label.new()
		label.position = Vector2(x, 0) + TEXT_OFFSET
		label.size = Vector2(w - TEXT_OFFSET.x, ROW_HEIGHT - TEXT_OFFSET.y)
		label.clip_text = true
		label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(label)
		x += w + COLUMN_GAP
	_list.add_child(row)
	return row

func _make_button(button_name: String) -> TextureButton:
	var b := TextureButton.new()
	b.name = button_name
	b.focus_mode = Control.FOCUS_NONE
	_canvas.add_child(b)
	return b

func _tex(texture_name: String) -> Texture2D:
	return texture_loader.call(texture_name) if texture_loader.is_valid() else null

func _text(key: String, fallback: String) -> String:
	var value := str(text_lookup.call(key)) if text_lookup.is_valid() else ""
	return value if value != "" else fallback

func _sound() -> void:
	if play_sound.is_valid():
		play_sound.call(BUTTON_SOUND)

# The art is loaded on first open (the data is ready by then).
func _setup_art() -> void:
	if _art_ready:
		return
	_art_ready = true
	_background.texture = _tex("LOADSAVE")
	for entry: Array in [[_exit, "EXIT"], [_save, "SAVE"], [_restore, "RESTORE"]]:
		var b: TextureButton = entry[0]
		var base: String = entry[1]
		b.texture_normal = _tex(base + "N")
		b.texture_pressed = _tex(base + "D")
		b.texture_hover = _tex(base + "HOV")
		b.texture_disabled = _tex(base + "DIS")
		if b.texture_normal == null:
			b.custom_minimum_size = Vector2(58, 26) if base == "EXIT" else Vector2(145, 39)   # data without the art
	_exit.tooltip_text = _text("exitloadsave", "Return to Game")
	_save.tooltip_text = _text("savegame", "Save Game")
	_restore.tooltip_text = _text("loadgame", "Load Game")
	_scroll_up.texture_normal = _tex("SAVELOAD_SCROLLUP_STD")
	_scroll_up.texture_pressed = _tex("SAVELOAD_SCROLLUP_DWN")
	_scroll_down.texture_normal = _tex("SAVELOAD_SCROLLDN_STD")
	_scroll_down.texture_pressed = _tex("SAVELOAD_SCROLLDN_DWN")
	_track_texture = _tex("SAVELOAD_SCROLLBACK")
	_popup.texture_loader = texture_loader
	_popup.font_style = font_style
	if msgbox_text != "":
		_popup.set_config_text(msgbox_text)
	_place_static()

func _button_size(b: TextureButton) -> Vector2:
	return b.texture_normal.get_size() if b.texture_normal != null else b.custom_minimum_size

# gengine anchors (pivot = anchor corner): Exit bottom-left (5, 19); Save and
# Restore top-right (-22, -31); scrollbar arrows top and bottom of the bar.
func _place_static() -> void:
	var exit_size := _button_size(_exit)
	_exit.position = Vector2(5, LAYOUT_SIZE.y - 19 - exit_size.y)
	for b: TextureButton in [_save, _restore]:
		b.position = Vector2(LAYOUT_SIZE.x - 22 - _button_size(b).x, 31)
	var up_size := _scroll_up.texture_normal.get_size() if _scroll_up.texture_normal != null else Vector2(22, 20)
	var down_size := _scroll_down.texture_normal.get_size() if _scroll_down.texture_normal != null else Vector2(22, 20)
	var width := _track_texture.get_size().x if _track_texture != null else up_size.x
	_scroll_up.position = Vector2.ZERO
	_scroll_down.position = Vector2(0, SCROLLBAR_HEIGHT - down_size.y)
	if _scroll_up.texture_normal == null:
		_scroll_up.custom_minimum_size = up_size
		_scroll_down.custom_minimum_size = down_size
	_track.position = Vector2(0, up_size.y)
	_track.size = Vector2(width, SCROLLBAR_HEIGHT - up_size.y - down_size.y)

func _apply_fonts() -> void:
	var st: Dictionary = font_style.call(LIST_FONT) if font_style.is_valid() else {}
	var controls: Array[Control] = [_name_input]
	for row in _rows:
		for label in row.get_children():
			controls.append(label as Control)
	for c in controls:
		if st.is_empty():
			c.remove_theme_font_override("font")
			c.remove_theme_font_size_override("font_size")
			c.remove_theme_color_override("font_color")
			continue
		c.add_theme_font_override("font", st.font)
		c.add_theme_font_size_override("font_size", int(st.size))
		c.add_theme_color_override("font_color", st.color)

func _layout_canvas() -> void:
	var view := size if size != Vector2.ZERO else LAYOUT_SIZE
	var s := maxf(1.0, minf(view.x / LAYOUT_SIZE.x, view.y / LAYOUT_SIZE.y))
	_canvas.scale = Vector2(s, s)
	_canvas.position = ((view - LAYOUT_SIZE * s) * 0.5).floor()
	_popup.ui_scale = s


func is_showing() -> bool:
	return visible

func is_editing_name() -> bool:
	return _name_input.visible

func is_confirm_showing() -> bool:
	return _popup.visible

func entry_count() -> int:
	return _saves.size() + (1 if mode == MODE_SAVE else 0)

func get_selected() -> int:
	return _selected

func get_scroll() -> int:
	return _scroll

func get_saves() -> Array:
	return _saves

# Visible row texts, top to bottom (for tests).
func get_row_texts() -> Array:
	var out := []
	for row in _rows:
		if row.visible:
			out.append(row.get_children().map(func(l: Node) -> String: return (l as Label).text))
	return out

func open(screen_mode: String) -> void:
	mode = screen_mode
	_setup_art()
	_apply_fonts()
	_save.visible = mode == MODE_SAVE
	_restore.visible = mode != MODE_SAVE
	_stop_editing()
	_popup.visible = false
	visible = true
	_layout_canvas()
	refresh()

# gengine PopulateSaveList(justShown = true): bottom of the list, last entry selected.
func refresh() -> void:
	_saves = GK3SaveManager.list_saves()
	_saves.reverse()   # list_saves is newest first; the screen lists oldest first
	_restore.disabled = _saves.is_empty()
	_scroll = max_scroll_for(entry_count())
	_selected = entry_count() - 1
	_populate()

func _populate() -> void:
	_scroll = clampi(_scroll, 0, max_scroll_for(entry_count()))
	for i in MAX_ROWS:
		var row := _rows[i]
		var entry := _scroll + i
		row.visible = entry < entry_count()
		if not row.visible:
			continue
		var texts := row_texts(_saves[entry].header, text_lookup) if entry < _saves.size() else PackedStringArray([EMPTY_SLOT_TEXT, "", ""])
		var labels := row.get_children()
		for c in labels.size():
			(labels[c] as Label).text = texts[c]
		# The row being renamed shows the field instead of its name.
		if _name_input.visible and entry == _selected:
			(labels[0] as Label).text = ""
	_update_selection()
	_track.queue_redraw()

func _update_selection() -> void:
	var row := _selected - _scroll
	_highlight.visible = _selected >= 0 and row >= 0 and row < MAX_ROWS
	_highlight.position = Vector2(0, row * ROW_HEIGHT)
	var tex: Texture2D = null
	if _selected >= 0 and _selected < _saves.size():
		tex = GK3SaveManager.thumbnail_texture(_saves[_selected].header)
	_thumbnail.texture = tex
	var scrollable := max_scroll_for(entry_count()) > 0 and not _name_input.visible
	_scroll_up.disabled = not scrollable
	_scroll_down.disabled = not scrollable

func select(entry: int) -> void:
	if entry < 0 or entry >= entry_count():
		return
	_selected = entry
	if entry < _scroll:
		_scroll = entry
	elif entry >= _scroll + MAX_ROWS:
		_scroll = entry - MAX_ROWS + 1
	_populate()

func _scroll_by(rows: int) -> void:
	if _name_input.visible:
		return
	_scroll = clampi(_scroll + rows, 0, max_scroll_for(entry_count()))
	_populate()

# gengine OnListEntryButtonPressed.
func _on_row_pressed(row: int) -> void:
	if _name_input.visible or _popup.visible:
		return
	var entry := _scroll + row
	if entry >= entry_count():
		return
	var again := entry == _selected
	select(entry)
	if again and mode == MODE_SAVE:
		_begin_save_at_selection()

# The empty slot opens the name field; an existing save asks to overwrite first.
func _begin_save_at_selection() -> void:
	if _selected >= _saves.size():
		_start_editing()
	else:
		_popup.show_message(_text("OverwriteSave", "Overwrite existing save file?"), func(yes: bool) -> void:
			if yes:
				_start_editing())

# gengine ActivateTextInput: the empty slot starts blank, an existing save
# keeps its name.
func _start_editing() -> void:
	var row := _selected - _scroll
	if row < 0 or row >= MAX_ROWS:
		return
	_name_input.text = str(_saves[_selected].header.get("description", "")) if _selected < _saves.size() else ""
	_name_input.position = Vector2(0, row * ROW_HEIGHT) + TEXT_OFFSET
	# A control keeps the height it grew to before the font override (the
	# window theme's larger font); shrink it back to one row.
	_name_input.size = Vector2(COLUMN_WIDTHS[0] - TEXT_OFFSET.x, ROW_HEIGHT - TEXT_OFFSET.y)
	_name_input.visible = true
	_populate()
	_name_input.grab_focus()
	_name_input.caret_column = _name_input.text.length()

func _stop_editing() -> void:
	if _name_input.has_focus():
		_name_input.release_focus()
	_name_input.visible = false

func set_name_text(text: String) -> void:
	_name_input.text = text.substr(0, NAME_MAX_LENGTH)

# gengine OnSaveButtonPressed.
func _on_save_pressed() -> void:
	if mode != MODE_SAVE or _popup.visible:
		return
	_sound()
	if not _name_input.visible:
		_begin_save_at_selection()
		return
	var description := _name_input.text.strip_edges()
	if description == "":
		description = Time.get_datetime_string_from_system(false, true)
	var path: String = str(_saves[_selected].path) if _selected < _saves.size() else GK3SaveManager.next_save_path()
	_stop_editing()
	visible = false
	save_requested.emit(path, description)

# gengine OnLoadButtonPressed.
func _on_restore_pressed() -> void:
	if mode != MODE_LOAD or _popup.visible or _selected < 0 or _selected >= _saves.size():
		return
	_sound()
	visible = false
	load_requested.emit(str(_saves[_selected].path))

func _on_exit_pressed() -> void:
	_sound()
	close()

func close() -> void:
	if visible:
		_stop_editing()
		_popup.visible = false
		visible = false
		closed.emit()

func press_save() -> void:
	_on_save_pressed()

func press_restore() -> void:
	_on_restore_pressed()


# ---- Scrollbar ----

func _handle_rect() -> Rect2:
	var max_scroll := max_scroll_for(entry_count())
	var track_h := _track.size.y
	var h := clampf(track_h * MAX_ROWS / float(entry_count()), 8.0, track_h) if max_scroll > 0 else track_h
	var y := (track_h - h) * (float(_scroll) / max_scroll) if max_scroll > 0 else 0.0
	return Rect2(0, y, _track.size.x, h)

func _draw_track() -> void:
	var r := Rect2(Vector2.ZERO, _track.size)
	if _track_texture != null:
		_track.draw_texture_rect(_track_texture, r, true)
	if max_scroll_for(entry_count()) <= 0 or _name_input.visible:
		return
	var h := _handle_rect()
	var b := HANDLE_BORDER
	_track.draw_rect(h, HANDLE_DARK)
	_track.draw_rect(Rect2(h.position, Vector2(h.size.x - b, h.size.y - b)), HANDLE_LIGHT)
	_track.draw_rect(Rect2(h.position + Vector2(b, b), h.size - Vector2(b, b) * 2.0), HANDLE_CENTER)

func _on_track_input(event: InputEvent) -> void:
	var max_scroll := max_scroll_for(entry_count())
	if max_scroll <= 0 or _name_input.visible:
		return
	var mb := event as InputEventMouseButton
	if mb != null and mb.button_index == MOUSE_BUTTON_LEFT:
		var h := _handle_rect()
		_dragging = mb.pressed and h.has_point(mb.position)
		_drag_offset = mb.position.y - h.position.y
		return
	var motion := event as InputEventMouseMotion
	if motion != null and _dragging:
		var h := _handle_rect()
		var travel := _track.size.y - h.size.y
		var value := clampf((motion.position.y - _drag_offset) / travel, 0.0, 1.0) if travel > 0.0 else 0.0
		var next := scroll_for_value(value, max_scroll)
		if next != _scroll:
			_scroll = next
			_populate()

func _on_list_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed:
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_scroll_by(-1)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_scroll_by(1)


# gengine SaveLoadScreen::OnUpdate keys. _input, so the name field doesn't
# swallow Enter/Esc. The popup (a child) handles its own keys first.
func _input(event: InputEvent) -> void:
	if not visible or _popup.visible:
		return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	match key.physical_keycode:
		KEY_ESCAPE:
			_on_exit_pressed()
		KEY_ENTER, KEY_KP_ENTER:
			if mode == MODE_SAVE:
				_on_save_pressed()
			else:
				_on_restore_pressed()
		KEY_UP:
			if _name_input.visible:
				return
			select(_selected - 1)
		KEY_DOWN:
			if _name_input.visible:
				return
			select(_selected + 1)
		_:
			return
	get_viewport().set_input_as_handled()
