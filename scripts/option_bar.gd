extends Control
class_name GK3OptionBar

# GK3OptionBar — the right-click option bar (gengine OptionBar), built from the
# shipped RC_LAYOUT.TXT and its RC_* sprites. GK3.exe's constructor
# (FUN_004ea018) reads the same "rc_layout" keys and the CinematicEnable /
# CinematicDisable strings shown when cinematics are toggled.
#
# Main section (RC_PANEL): score "%03i/%03i", day and time (the timeblock
# display name split at ','), the active inventory item, and the buttons:
#   closed / open / invExit  open the inventory / close it / close the current
#                            screen (same spot; one shows at a time)
#   hint / radio             hint (only when one is available), or the radio,
#                            which replaces it in Day 3, 9 PM (same spot)
#   camera                   room cameras: a dropdown of up to 6 views (80x60)
#   cine / cineoff           turn cinematic cameras off / on
#   help, options, exit
# Options section (RC_SO_DROPDOWN): overall volume, save, restore, advanced and
# quit. The advanced section (OPTSC) opens sound (SOUNDSC: volumes and mutes),
# graphics and game (GAMESC: camera glide, captions, keyboard controls)
# subsections. The original graphics subsection (3D driver, resolution,
# incremental rendering, texture filtering) has no counterpart here, so the
# graphics button opens the Options panel instead; "Keyboard Controls" opens
# the help screen.
#
# Behavior (gengine OptionBar::Show / OnUpdate / Hide):
# - Opens centered on the mouse and is kept on screen. Its background can be
#   dragged.
# - Any key, a click outside it, or another right click closes it.
# - Inventory, cameras, help and options can't be used during an action or on
#   the driving screen. The hint needs one to be available. The cinematics
#   toggle only stops working on the driving screen.
# - Sections stack directly below their parent. Opening cameras closes options
#   and the reverse.
#
# The interpreter owns everything the buttons do. It sets the callables and
# connects the signals.

signal inventory_requested
signal inventory_exit_requested
signal screen_exit_requested
signal active_item_requested
signal hint_requested
signal radio_requested
signal cinematics_changed(enabled: bool)
signal help_requested
signal camera_requested(index: int)
signal save_requested
signal restore_requested
signal quit_requested
signal graphics_requested
signal controls_requested
signal closed

const MAX_CAMERAS := 6
const NOTICE_SECONDS := 4.0

var texture_loader := Callable()   # (name) -> Texture2D
var text_lookup := Callable()      # (ESTRINGS key) -> String ("" if missing)
var status_font: Font = null       # RC_GOUDY12
var status_font_size := 16
var settings: Node = null          # GameSettings: volumes, mutes, glide, captions
# () -> { action_playing, driving_screen, hint_available }, polled every frame.
var state_provider := Callable()
# () -> Array of Texture2D: room camera views, in order (at most MAX_CAMERAS used).
var camera_thumbnails := Callable()

var layout := {}
var ui_scale := 1.0

var _built := false
var _bar: TextureRect
var _score: Label
var _day: Label
var _time: Label
var _buttons := {}                 # button id -> TextureButton
var _cameras_section: TextureRect
var _camera_link: TextureRect
var _camera_slots: Array[TextureButton] = []
var _options_section: TextureRect
var _options_link: TextureRect
var _advanced_section: TextureRect
var _advanced_link: TextureRect
var _sound_section: TextureRect
var _game_section: TextureRect
var _sub_link: TextureRect
var _sliders := {}                 # id -> slider Control
var _toggles := {}                 # id -> TextureButton
var _notice: Label
var _notice_timer := 0.0
var _dragging := false
var _drag_offset := Vector2.ZERO
var _cinematics := true
var _hint_visible := false


# ---- Layout file (static, testable) ----

# RC_LAYOUT.TXT -> { lowercased key: value string }. ';' starts a comment;
# one key = value per line (gengine IniReader::ReadAllAsMap without sections).
static func parse_layout(text: String) -> Dictionary:
	var result := {}
	for raw in text.split("\n"):
		var line := raw.strip_edges()
		var comment := line.find(";")
		if comment >= 0:
			line = line.substr(0, comment).strip_edges()
		var eq := line.find("=")
		if eq <= 0:
			continue
		result[line.substr(0, eq).strip_edges().to_lower()] = line.substr(eq + 1).strip_edges()
	return result

# "x, y" -> Vector2 (missing -> ZERO).
static func layout_vec2(values: Dictionary, key: String) -> Vector2:
	var parts := str(values.get(key.to_lower(), "")).split(",")
	if parts.size() < 2:
		return Vector2.ZERO
	return Vector2(parts[0].strip_edges().to_float(), parts[1].strip_edges().to_float())

static func format_score(score: int, max_score: int) -> String:
	return "%03d/%03d" % [score, max_score]

# gengine CreateMainSection: "Day 1, 10:00 AM" -> ["Day 1", "10:00 AM"].
static func split_day_time(display_name: String) -> PackedStringArray:
	var parts := display_name.split(",", true, 1)
	var day := parts[0].strip_edges() if parts.size() > 0 else ""
	var time := parts[1].strip_edges() if parts.size() > 1 else ""
	return PackedStringArray([day, time])

# Room camera dropdown cell i (gengine left it empty; RC_LAYOUT camFirstPos,
# camOffset, camSize): three per row on RC_DROPDOWN.
static func camera_cell_rect(values: Dictionary, index: int) -> Rect2:
	var first := layout_vec2(values, "camFirstPos")
	var step := layout_vec2(values, "camOffset")
	var size := layout_vec2(values, "camSize")
	@warning_ignore("integer_division")
	return Rect2(first + Vector2(step.x * (index % 3), step.y * (index / 3)), size)

# Bar origin for a mouse position: centered on it, rounded, then moved inside
# the view (gengine Show + KeepOnScreen / MoveInsideRect).
static func place_bar(mouse: Vector2, bar_size: Vector2, view_size: Vector2) -> Vector2:
	var origin := (mouse - (bar_size * 0.5).round())
	return keep_inside(origin, bar_size, view_size)

static func keep_inside(origin: Vector2, bar_size: Vector2, view_size: Vector2) -> Vector2:
	var limit := (view_size - bar_size).max(Vector2.ZERO)
	return origin.clamp(Vector2.ZERO, limit)


# ---- Building ----

func _init() -> void:
	name = "OptionBar"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false

func set_layout_text(text: String) -> void:
	layout = parse_layout(text)

func _tex(texture_name: String) -> Texture2D:
	if texture_name == "" or not texture_loader.is_valid():
		return null
	return texture_loader.call(texture_name)

func _text(key: String) -> String:
	return str(text_lookup.call(key)) if text_lookup.is_valid() else ""

func _image(texture_name: String, parent: Control, pos := Vector2.ZERO) -> TextureRect:
	var rect := TextureRect.new()
	rect.texture = _tex(texture_name)
	rect.position = pos
	rect.stretch_mode = TextureRect.STRETCH_KEEP
	rect.mouse_filter = Control.MOUSE_FILTER_STOP
	if rect.texture != null:
		rect.size = rect.texture.get_size()
	parent.add_child(rect)
	return rect

# gengine CreateButton: <id>Pos, <id>SpriteUp/Down/Dis/Hov, tooltip "tb_<id>".
func _button(id: String, parent: Control) -> TextureButton:
	var b := TextureButton.new()
	b.name = id
	b.focus_mode = Control.FOCUS_NONE
	b.position = layout_vec2(layout, id + "Pos")
	b.texture_normal = _tex(str(layout.get((id + "SpriteUp").to_lower(), "")))
	b.texture_pressed = _tex(str(layout.get((id + "SpriteDown").to_lower(), "")))
	b.texture_disabled = _tex(str(layout.get((id + "SpriteDis").to_lower(), "")))
	b.texture_hover = _tex(str(layout.get((id + "SpriteHov").to_lower(), "")))
	if b.texture_normal == null:
		b.custom_minimum_size = Vector2(32, 32)
	b.tooltip_text = _text("tb_" + id)
	parent.add_child(b)
	_buttons[id] = b
	return b

# gengine CreateToggle: off = SpriteUp, on = SpriteDown, disabled = SpriteDis.
func _toggle(id: String, parent: Control) -> TextureButton:
	var b := _button(id, parent)
	b.toggle_mode = true
	b.texture_hover = null
	_toggles[id] = b
	return b

# gengine CreateSlider: the RC_SO_SLIDER handle moves between <id>Min and <id>Max.
func _slider(id: String, parent: Control, on_change: Callable) -> Control:
	var slider := Control.new()
	slider.name = id
	var min_pos := layout_vec2(layout, id + "Min")
	var max_pos := layout_vec2(layout, id + "Max")
	var handle := _image("RC_SO_SLIDER", slider)
	handle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var handle_size := handle.size if handle.texture != null else Vector2(4, 8)
	slider.position = min_pos
	slider.size = Vector2(max_pos.x - min_pos.x + handle_size.x, handle_size.y)
	slider.mouse_filter = Control.MOUSE_FILTER_STOP
	slider.set_meta("value", 0.0)
	slider.set_meta("track", max_pos.x - min_pos.x)
	slider.gui_input.connect(func(event: InputEvent) -> void:
		var pressed: bool = event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT and event.pressed
		var dragged: bool = event is InputEventMouseMotion and ((event as InputEventMouseMotion).button_mask & MOUSE_BUTTON_MASK_LEFT) != 0
		if pressed or dragged:
			var track: float = maxf(1.0, float(slider.get_meta("track")))
			var value := clampf(((event as InputEventMouse).position.x - handle_size.x * 0.5) / track, 0.0, 1.0)
			set_slider_value(id, value)
			on_change.call(value)
			slider.accept_event())
	parent.add_child(slider)
	_sliders[id] = slider
	return slider

func set_slider_value(id: String, value: float) -> void:
	var slider: Control = _sliders.get(id, null)
	if slider == null:
		return
	slider.set_meta("value", clampf(value, 0.0, 1.0))
	var handle := slider.get_child(0) as Control
	handle.position.x = round(float(slider.get_meta("track")) * clampf(value, 0.0, 1.0))

func get_slider_value(id: String) -> float:
	var slider: Control = _sliders.get(id, null)
	return float(slider.get_meta("value")) if slider != null else 0.0

func _label(pos_key: String, size_key: String, tooltip_key: String) -> Label:
	var label := Label.new()
	# RC_GOUDY12's cap/digit band sits 1 px low in its 15 px cell; one unit up
	# centres the text in the 14 px boxes of RC_PANEL.
	label.position = layout_vec2(layout, pos_key) - Vector2(0, 1)
	label.size = layout_vec2(layout, size_key)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	label.clip_text = true
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	label.tooltip_text = _text(tooltip_key)
	if status_font != null:
		label.add_theme_font_override("font", status_font)
		label.add_theme_font_size_override("font_size", status_font_size)
	label.add_theme_constant_override("line_spacing", 0)
	label.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_bar.add_child(label)
	return label

func _section(sprite_key: String, parent: Control) -> TextureRect:
	var section := _image(str(layout.get(sprite_key.to_lower(), "")), parent)
	section.visible = false
	return section

func _build() -> void:
	if _built:
		return
	_built = true
	# Main section.
	_bar = _image(str(layout.get("backsprite", "RC_PANEL")), self)
	_bar.name = "Bar"
	if _bar.texture == null:
		_bar.size = Vector2(252, 75)
	_bar.gui_input.connect(_on_bar_input)
	_score = _label("scorePos", "scoreSize", "tb_score")
	_day = _label("dayPos", "daySize", "tb_time")
	_time = _label("timePos", "timeSize", "tb_time")
	var curr := _button("currInv", _bar)
	curr.ignore_texture_size = true
	curr.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	curr.custom_minimum_size = Vector2.ZERO
	curr.size = Vector2(32, 32)
	curr.pressed.connect(func() -> void: _emit_and_close(active_item_requested))
	_button("closed", _bar).pressed.connect(func() -> void: _emit_and_close(inventory_requested))
	_button("open", _bar).pressed.connect(func() -> void: _emit_and_close(inventory_exit_requested))
	_button("invExit", _bar).pressed.connect(func() -> void: _emit_and_close(screen_exit_requested))
	_button("hint", _bar).pressed.connect(func() -> void: _emit_and_close(hint_requested))
	_button("radio", _bar).pressed.connect(func() -> void: _emit_and_close(radio_requested))
	_button("camera", _bar).pressed.connect(func() -> void:
		_options_section.visible = false
		_set_cameras_open(not _cameras_section.visible))
	_button("cine", _bar).pressed.connect(func() -> void: _set_cinematics(false))
	_button("cineoff", _bar).pressed.connect(func() -> void: _set_cinematics(true))
	_button("help", _bar).pressed.connect(func() -> void: _emit_and_close(help_requested))
	_button("options", _bar).pressed.connect(func() -> void:
		_set_cameras_open(false)
		_options_section.visible = not _options_section.visible
		_refresh_volume_sliders()
		_relayout())
	_button("exit", _bar).pressed.connect(close)

	# Cameras section.
	_cameras_section = _section("camBackSprite", _bar)
	for i in MAX_CAMERAS:
		var cell := camera_cell_rect(layout, i)
		var slot := TextureButton.new()
		slot.focus_mode = Control.FOCUS_NONE
		slot.ignore_texture_size = true
		slot.stretch_mode = TextureButton.STRETCH_SCALE
		slot.position = cell.position
		slot.size = cell.size
		var index := i
		slot.pressed.connect(func() -> void:
			camera_requested.emit(index)
			close())
		_cameras_section.add_child(slot)
		_camera_slots.append(slot)
	_camera_link = _image(str(layout.get("camlinksprite", "")), _bar, layout_vec2(layout, "camLinkPos"))
	_camera_link.visible = false

	# Options section.
	_options_section = _section("optBackSprite", _bar)
	_slider("optSlider", _options_section, _on_master_volume)
	_button("optSave", _options_section).pressed.connect(func() -> void: _emit_and_close(save_requested))
	_button("optRestore", _options_section).pressed.connect(func() -> void: _emit_and_close(restore_requested))
	_button("optAdvanced", _options_section).pressed.connect(func() -> void:
		_advanced_section.visible = not _advanced_section.visible
		_relayout())
	_button("optQuit", _options_section).pressed.connect(func() -> void: _emit_and_close(quit_requested))
	_options_link = _image(str(layout.get("camlinksprite", "")), _bar, layout_vec2(layout, "optLinkPos"))
	_options_link.visible = false

	# Advanced options and its subsections.
	_advanced_section = _section("advOptBackSprite", _bar)
	_button("advOptSound", _advanced_section).pressed.connect(func() -> void:
		var show := not _sound_section.visible
		_game_section.visible = false
		_sound_section.visible = show
		if show:
			_refresh_sound_section()
		_relayout())
	_button("advOptGraphics", _advanced_section).pressed.connect(func() -> void: _emit_and_close(graphics_requested))
	_button("advOptGame", _advanced_section).pressed.connect(func() -> void:
		var show := not _game_section.visible
		_sound_section.visible = false
		_game_section.visible = show
		if show:
			_refresh_game_section()
		_relayout())
	_advanced_link = _image(str(layout.get("camlinksprite", "")), _bar, layout_vec2(layout, "advOptLinkPos"))
	_advanced_link.visible = false

	_sound_section = _section("soundOptBackSprite", _bar)
	_slider("optSoundGlobalSlider", _sound_section, _on_master_volume)
	_slider("optSoundSfxSlider", _sound_section, func(v: float) -> void: _set_volume("sfx", v))
	_slider("optSoundDialogueSlider", _sound_section, func(v: float) -> void: _set_volume("dialogue", v))
	_slider("optSoundMusicSlider", _sound_section, func(v: float) -> void: _set_volume("music", v))
	for entry: Array in [["soundOptGlobal", "master"], ["soundOptSfx", "sfx"], ["soundOptDialogue", "dialogue"], ["soundOptMusic", "music"]]:
		var kind: String = entry[1]
		_toggle(entry[0], _sound_section).toggled.connect(func(on: bool) -> void:
			if settings != null and settings.has_method("set_muted"):
				settings.set_muted(kind, on))
	_game_section = _section("gameOptBackSprite", _bar)
	_toggle("gameOptGlide", _game_section).toggled.connect(func(on: bool) -> void:
		if settings != null and settings.has_method("set_camera_glide"):
			settings.set_camera_glide(on))
	_toggle("gameOptCaptions", _game_section).toggled.connect(func(on: bool) -> void:
		if settings != null and settings.has_method("set_captions"):
			settings.set_captions(on))
	_button("gameOptControls", _game_section).pressed.connect(func() -> void: _emit_and_close(controls_requested))
	_sub_link = _image(str(layout.get("camlinksprite", "")), _bar, layout_vec2(layout, "subOptLinkPos"))
	_sub_link.visible = false

	_notice = Label.new()
	_notice.name = "Notice"
	_notice.visible = false
	_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_notice.add_theme_color_override("font_outline_color", Color.BLACK)
	_notice.add_theme_constant_override("outline_size", 4)
	add_child(_notice)


# ---- Showing ----

func is_showing() -> bool:
	return visible

# state: { score, max_score, timeblock_name, active_item_texture, inventory_showing,
#          exitable_screen, radio, cinematics }
func open(state: Dictionary, mouse: Vector2) -> void:
	_build()
	_bar.scale = Vector2(ui_scale, ui_scale)
	_score.text = format_score(int(state.get("score", 0)), int(state.get("max_score", 0)))
	var day_time := split_day_time(str(state.get("timeblock_name", "")))
	_day.text = day_time[0]
	_time.text = day_time[1]
	var item_texture: Texture2D = state.get("active_item_texture", null)
	var curr: TextureButton = _buttons["currInv"]
	curr.visible = item_texture != null
	curr.texture_normal = item_texture
	if item_texture != null:
		curr.size = item_texture.get_size()
	_cinematics = bool(state.get("cinematics", true))
	_refresh_cinematics()
	var inventory_showing := bool(state.get("inventory_showing", false))
	var exitable := bool(state.get("exitable_screen", false))
	_buttons["open"].visible = inventory_showing and not exitable
	_buttons["invExit"].visible = exitable
	_buttons["closed"].visible = not inventory_showing and not exitable
	var radio := bool(state.get("radio", false))
	_buttons["radio"].visible = radio
	_hint_visible = not radio
	_buttons["hint"].visible = _hint_visible
	for section: Control in [_cameras_section, _options_section, _advanced_section, _sound_section, _game_section]:
		section.visible = false
	_notice.visible = false
	_notice_timer = 0.0
	_dragging = false
	visible = true
	_relayout()
	_bar.position = place_bar(mouse, _bar_extent(), _view_size())
	_update_interactable()

func close() -> void:
	if not visible:
		return
	visible = false
	_dragging = false
	closed.emit()

func _emit_and_close(sig: Signal) -> void:
	close()
	sig.emit()

func _view_size() -> Vector2:
	if size != Vector2.ZERO or not is_inside_tree():
		return size if size != Vector2.ZERO else Vector2(640, 480)
	return get_viewport_rect().size

# The bar plus its open sections, in screen pixels.
func _bar_extent() -> Vector2:
	var extent := _bar.size
	for section: Control in [_cameras_section, _options_section, _advanced_section, _sound_section, _game_section]:
		if section.visible:
			extent.y = maxf(extent.y, section.position.y + section.size.y)
	return extent * ui_scale

# Sections sit directly below their parent: cameras/options below the bar,
# advanced below options, sound/game below advanced.
func _relayout() -> void:
	var y := _bar.size.y
	_cameras_section.position = Vector2(0, y)
	_options_section.position = Vector2(0, y)
	var y2 := y + _options_section.size.y
	_advanced_section.visible = _advanced_section.visible and _options_section.visible
	_advanced_section.position = Vector2(0, y2)
	var y3 := y2 + _advanced_section.size.y
	_sound_section.visible = _sound_section.visible and _advanced_section.visible
	_game_section.visible = _game_section.visible and _advanced_section.visible
	_sound_section.position = Vector2(0, y3)
	_game_section.position = Vector2(0, y3)
	_camera_link.visible = _cameras_section.visible
	_options_link.visible = _options_section.visible
	_advanced_link.visible = _advanced_section.visible
	_sub_link.visible = _sound_section.visible or _game_section.visible
	# Links are drawn over the section tops.
	for link: Control in [_camera_link, _options_link, _advanced_link, _sub_link]:
		_bar.move_child(link, -1)
	if visible:
		_bar.position = keep_inside(_bar.position, _bar_extent(), _view_size())

func _set_cameras_open(open_it: bool) -> void:
	_cameras_section.visible = open_it
	if open_it:
		var textures: Array = camera_thumbnails.call() if camera_thumbnails.is_valid() else []
		for i in _camera_slots.size():
			var slot := _camera_slots[i]
			slot.visible = i < textures.size() and textures[i] != null
			slot.texture_normal = textures[i] if slot.visible else null
	_relayout()

func _set_cinematics(enabled: bool) -> void:
	_cinematics = enabled
	_refresh_cinematics()
	cinematics_changed.emit(enabled)
	show_notice(_text("CinematicEnable" if enabled else "CinematicDisable"))

func _refresh_cinematics() -> void:
	_buttons["cine"].visible = _cinematics
	_buttons["cineoff"].visible = not _cinematics

func show_notice(text: String) -> void:
	if text == "" or _notice == null:
		return
	_notice.text = text
	_notice.visible = true
	_notice_timer = NOTICE_SECONDS
	_place_notice()

func _place_notice() -> void:
	var width := _bar.size.x * ui_scale
	_notice.size = Vector2(width, 0)
	_notice.custom_minimum_size = Vector2(width, 0)
	var below := _bar.position + Vector2(0, _bar_extent().y + 4)
	var height := _notice.get_combined_minimum_size().y
	if below.y + height > _view_size().y:
		below.y = _bar.position.y - height - 4
	_notice.position = below


# ---- Settings sections ----

func _on_master_volume(value: float) -> void:
	# Two sliders show the overall volume; keep them in step (gengine).
	set_slider_value("optSlider", value)
	set_slider_value("optSoundGlobalSlider", value)
	_set_volume("master", value)

func _set_volume(kind: String, value: float) -> void:
	if settings != null and settings.has_method("set_volume"):
		settings.set_volume(kind, value)

func _volume(kind: String) -> float:
	return float(settings.get_volume(kind)) if settings != null and settings.has_method("get_volume") else 1.0

func _muted(kind: String) -> bool:
	return bool(settings.is_muted(kind)) if settings != null and settings.has_method("is_muted") else false

func _refresh_volume_sliders() -> void:
	set_slider_value("optSlider", _volume("master"))

func _refresh_sound_section() -> void:
	set_slider_value("optSoundGlobalSlider", _volume("master"))
	set_slider_value("optSoundSfxSlider", _volume("sfx"))
	set_slider_value("optSoundDialogueSlider", _volume("dialogue"))
	set_slider_value("optSoundMusicSlider", _volume("music"))
	for entry: Array in [["soundOptGlobal", "master"], ["soundOptSfx", "sfx"], ["soundOptDialogue", "dialogue"], ["soundOptMusic", "music"]]:
		(_toggles[entry[0]] as TextureButton).set_pressed_no_signal(_muted(entry[1]))

func _refresh_game_section() -> void:
	var glide := bool(settings.get("camera_glide")) if settings != null and settings.get("camera_glide") != null else true
	var captions := bool(settings.get("captions")) if settings != null and settings.get("captions") != null else true
	(_toggles["gameOptGlide"] as TextureButton).set_pressed_no_signal(glide)
	(_toggles["gameOptCaptions"] as TextureButton).set_pressed_no_signal(captions)


# ---- Per-frame and input ----

func _process(delta: float) -> void:
	if not visible:
		return
	_update_interactable()
	if _notice_timer > 0.0:
		_notice_timer -= delta
		if _notice_timer <= 0.0:
			_notice.visible = false
	_bar.position = keep_inside(_bar.position, _bar_extent(), _view_size())
	if _notice.visible:
		_place_notice()

# gengine OptionBar::OnUpdate.
func _update_interactable() -> void:
	var state: Dictionary = state_provider.call() if state_provider.is_valid() else {}
	var action := bool(state.get("action_playing", false))
	var driving := bool(state.get("driving_screen", false))
	var blocked := action or driving
	for id in ["currInv", "closed", "camera", "help", "options"]:
		(_buttons[id] as TextureButton).disabled = blocked
	_buttons["hint"].disabled = action or not bool(state.get("hint_available", false))
	_buttons["radio"].disabled = action
	_buttons["cine"].disabled = driving
	_buttons["cineoff"].disabled = driving
	if blocked:
		if _cameras_section.visible:
			_set_cameras_open(false)
		if _options_section.visible:
			_options_section.visible = false
			_relayout()

func is_hint_button_shown() -> bool:
	return _hint_visible

func _gui_input(event: InputEvent) -> void:
	# A click outside the bar closes it (gengine's full-screen scene blocker).
	if event is InputEventMouseButton and event.pressed:
		close()
		accept_event()

func _input(event: InputEvent) -> void:
	if not visible:
		return
	# Any key closes it (gengine IsAnyKeyPressedOutsideTextInputAndConsole).
	if event is InputEventKey and event.pressed and not event.echo:
		close()
		_handled()
	elif event is InputEventMouseButton and event.pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_RIGHT:
		close()
		_handled()
	elif event is InputEventMouseButton and not event.pressed and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		_dragging = false
	elif event is InputEventMouseMotion and _dragging:
		_bar.position = keep_inside(get_local_mouse_position() - _drag_offset, _bar_extent(), _view_size())

func _handled() -> void:
	if is_inside_tree():
		get_viewport().set_input_as_handled()

# The background drags the bar (gengine UIDrag).
func _on_bar_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT and event.pressed:
		_dragging = true
		_drag_offset = get_local_mouse_position() - _bar.position
		_bar.accept_event()
