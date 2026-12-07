extends Control
class_name GK3OptionsPanel

# GK3OptionsPanel — game options (GameSettings) in two tabs. General: font
# style (original GK3 bitmap fonts / modern) and text size with a caption
# preview, display mode, aspect ratio, UI size, and the mouse-look and camera
# movement speeds. Advanced graphics: shadow resolution and the experimental
# graphics options. Changes apply and save at once.

signal closed

const SCALE_LABELS := ["Auto (window size)", "1x (original)", "1.5x", "2x", "3x", "4x"]

var settings: Node = null                # GameSettings
var style_preview := Callable()          # (label: Label) -> void: style like a caption

var _font: OptionButton
var _scale: OptionButton
var _preview: Label
var _note: Label
var _look_speed: HSlider
var _move_speed: HSlider
var _look_value: Label
var _move_value: Label
var _free_camera: CheckBox
var _extended_hints: CheckBox
var _esc_skip: OptionButton
var _modern_lighting: CheckBox
var _modern_shadows: CheckBox
var _prop_shadows: CheckBox
var _modern_water: CheckBox
var _normal_maps: CheckBox
var _shadow_res: OptionButton
var _ambient_occlusion: CheckBox
var _window: OptionButton
var _ui_scale: OptionButton
var _aspect: OptionButton
var _tabs: TabContainer


func _init() -> void:
	name = "OptionsPanel"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.6)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)
	var title := Label.new()
	title.text = "Options"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)
	_tabs = TabContainer.new()
	_tabs.use_hidden_tabs_for_min_size = true   # same panel size on every tab
	box.add_child(_tabs)
	# General: text, display and controls.
	var general := _add_tab("General")
	var grid := _add_grid(general)
	var font_label := Label.new()
	font_label.text = "Font"
	grid.add_child(font_label)
	_font = OptionButton.new()
	_font.add_item("Original (GK3)")
	_font.add_item("Modern")
	_font.item_selected.connect(_on_font_selected)
	grid.add_child(_font)
	var scale_label := Label.new()
	scale_label.text = "Text size"
	grid.add_child(scale_label)
	_scale = OptionButton.new()
	for t in SCALE_LABELS:
		_scale.add_item(t)
	_scale.item_selected.connect(_on_scale_selected)
	grid.add_child(_scale)
	var window_label := Label.new()
	window_label.text = "Display (F11)"
	grid.add_child(window_label)
	_window = OptionButton.new()
	_window.add_item("Windowed")
	_window.add_item("Fullscreen")
	_window.item_selected.connect(func(i: int) -> void:
		if settings != null:
			settings.set_window_mode("windowed" if i == 0 else "fullscreen"))
	grid.add_child(_window)
	var aspect_label := Label.new()
	aspect_label.text = "Aspect ratio"
	grid.add_child(aspect_label)
	_aspect = OptionButton.new()
	for t in ["Display", "4:3 (original)", "16:10", "16:9", "21:9"]:
		_aspect.add_item(t)
	_aspect.item_selected.connect(func(i: int) -> void:
		if settings != null:
			settings.set_aspect_ratio(float(GameSettingsAspects.values()[i])))
	grid.add_child(_aspect)
	var ui_label := Label.new()
	ui_label.text = "UI size (icons, screens)"
	grid.add_child(ui_label)
	_ui_scale = OptionButton.new()
	for t in ["Auto (window size)", "1x (original)", "1.5x", "2x", "3x", "4x"]:
		_ui_scale.add_item(t)
	_ui_scale.item_selected.connect(func(i: int) -> void:
		if settings != null:
			settings.set_ui_scale(float(GameSettingsScales.values()[i])))
	grid.add_child(_ui_scale)
	var skip_label := Label.new()
	skip_label.text = "Esc skips"
	grid.add_child(skip_label)
	_esc_skip = OptionButton.new()
	_esc_skip.add_item("Whole action (original)")
	_esc_skip.add_item("One dialogue line")
	_esc_skip.tooltip_text = "Original: Esc jumps to the end of the current conversation or cutscene. One line: Esc ends only the line being spoken."
	_esc_skip.item_selected.connect(func(i: int) -> void:
		if settings != null:
			settings.set_esc_skip("line" if i == 1 else "action"))
	grid.add_child(_esc_skip)
	_look_speed = _add_speed_row(grid, "Mouse look speed")
	_look_value = grid.get_child(grid.get_child_count() - 1).get_child(1)
	_look_speed.value_changed.connect(func(v: float) -> void:
		_look_value.text = "%.1fx" % v
		if settings != null:
			settings.set_mouse_look_speed(v))
	_move_speed = _add_speed_row(grid, "Camera move speed (WASD)")
	_move_value = grid.get_child(grid.get_child_count() - 1).get_child(1)
	_move_speed.value_changed.connect(func(v: float) -> void:
		_move_value.text = "%.1fx" % v
		if settings != null:
			settings.set_camera_move_speed(v))
	_free_camera = CheckBox.new()
	_free_camera.text = "Debug: free camera (ignore camera bounds)"
	_free_camera.toggled.connect(func(on: bool) -> void:
		if settings != null:
			settings.set_debug_free_camera(on))
	general.add_child(_free_camera)
	_extended_hints = CheckBox.new()
	_extended_hints.text = "Hints everywhere (not only on the driving map)"
	_extended_hints.tooltip_text = "The option bar's hint button gives step-by-step hints for what is left to do: a vague nudge first, then a clearer one, then the solution."
	_extended_hints.toggled.connect(func(on: bool) -> void:
		if settings != null:
			settings.set_extended_hints(on))
	general.add_child(_extended_hints)
	_note = Label.new()
	_note.text = "Original fonts scale in whole steps to stay sharp."
	_note.modulate = Color(1, 1, 1, 0.7)
	general.add_child(_note)
	var preview_box := PanelContainer.new()
	var preview_bg := StyleBoxFlat.new()
	preview_bg.bg_color = Color(0.08, 0.08, 0.1)
	preview_bg.set_content_margin_all(12)
	preview_box.add_theme_stylebox_override("panel", preview_bg)
	general.add_child(preview_box)
	_preview = Label.new()
	_preview.text = "Mosely, what are you doing here?"
	_preview.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	preview_box.add_child(_preview)
	# Advanced graphics: real-time shadows and the experimental (non-original) looks.
	var graphics := _add_tab("Advanced graphics")
	var graphics_grid := _add_grid(graphics)
	var shadow_label := Label.new()
	shadow_label.text = "Shadow resolution"
	graphics_grid.add_child(shadow_label)
	_shadow_res = OptionButton.new()
	for t in ["Low (2048)", "Medium (4096)", "High (8192)"]:
		_shadow_res.add_item(t)
	_shadow_res.tooltip_text = "Sharpness of real-time shadows. Higher uses more video memory."
	_shadow_res.item_selected.connect(func(i: int) -> void:
		if settings != null:
			settings.set_shadow_resolution(int(GameSettingsShadows.values()[i])))
	graphics_grid.add_child(_shadow_res)
	_modern_lighting = CheckBox.new()
	_modern_lighting.text = "Experimental: modern character lighting"
	_modern_lighting.tooltip_text = "Characters are lit by real-time lights instead of the original lighting."
	_modern_lighting.toggled.connect(func(on: bool) -> void:
		if settings != null:
			settings.set_modern_lighting(on))
	graphics.add_child(_modern_lighting)
	_modern_shadows = CheckBox.new()
	_modern_shadows.text = "Experimental: real-time character shadows"
	_modern_shadows.toggled.connect(func(on: bool) -> void:
		_prop_shadows.disabled = not on
		if settings != null:
			settings.set_modern_shadows(on))
	graphics.add_child(_modern_shadows)
	_prop_shadows = CheckBox.new()
	_prop_shadows.text = "Experimental: real-time prop shadows"
	_prop_shadows.tooltip_text = "Objects in the scene (furniture, trees, ...) cast real-time shadows too. Needs character shadows."
	_prop_shadows.disabled = true
	_prop_shadows.toggled.connect(func(on: bool) -> void:
		if settings != null:
			settings.set_prop_shadows(on))
	graphics.add_child(_prop_shadows)
	_modern_water = CheckBox.new()
	_modern_water.text = "Experimental: modern water"
	_modern_water.tooltip_text = "Fountains and streams use an animated water shader with ripples and reflections."
	_modern_water.toggled.connect(func(on: bool) -> void:
		if settings != null:
			settings.set_modern_water(on))
	graphics.add_child(_modern_water)
	_normal_maps = CheckBox.new()
	_normal_maps.text = "Experimental: generated normal maps"
	_normal_maps.tooltip_text = "Objects get surface relief from normal maps generated from their textures (characters too with modern lighting)."
	_normal_maps.toggled.connect(func(on: bool) -> void:
		if settings != null:
			settings.set_generated_normal_maps(on))
	graphics.add_child(_normal_maps)
	_ambient_occlusion = CheckBox.new()
	_ambient_occlusion.text = "Experimental: ambient occlusion"
	_ambient_occlusion.tooltip_text = "Soft contact shadows in corners and under characters and objects (screen-space)."
	_ambient_occlusion.toggled.connect(func(on: bool) -> void:
		if settings != null:
			settings.set_ambient_occlusion(on))
	graphics.add_child(_ambient_occlusion)
	var graphics_note := Label.new()
	graphics_note.text = "Experimental options change the original look. All are off by default."
	graphics_note.modulate = Color(1, 1, 1, 0.7)
	graphics.add_child(graphics_note)
	var close := Button.new()
	close.text = "Close"
	close.pressed.connect(close_panel)
	box.add_child(close)

# A tab page (a padded VBox) titled `title`.
func _add_tab(title: String) -> VBoxContainer:
	var margin := MarginContainer.new()
	margin.name = title.replace(" ", "")
	for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
		margin.add_theme_constant_override(side, 10)
	_tabs.add_child(margin)
	_tabs.set_tab_title(_tabs.get_tab_count() - 1, title)
	var page := VBoxContainer.new()
	page.add_theme_constant_override("separation", 10)
	margin.add_child(page)
	return page

func _add_grid(page: VBoxContainer) -> GridContainer:
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 16)
	page.add_child(grid)
	return grid

# A label + [slider, value] row; returns the slider (0.1x-5x, default 1x).
func _add_speed_row(grid: GridContainer, text: String) -> HSlider:
	var label := Label.new()
	label.text = text
	grid.add_child(label)
	var row := HBoxContainer.new()
	var slider := HSlider.new()
	slider.min_value = 0.1
	slider.max_value = 5.0
	slider.step = 0.1
	slider.value = 1.0
	slider.custom_minimum_size = Vector2(160, 0)
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)
	var value := Label.new()
	value.text = "1.0x"
	value.custom_minimum_size = Vector2(44, 0)
	row.add_child(value)
	grid.add_child(row)
	return slider

func open() -> void:
	if settings != null:
		_look_speed.set_value_no_signal(float(settings.mouse_look_speed))
		_move_speed.set_value_no_signal(float(settings.camera_move_speed))
		_look_value.text = "%.1fx" % float(settings.mouse_look_speed)
		_move_value.text = "%.1fx" % float(settings.camera_move_speed)
		_free_camera.set_pressed_no_signal(bool(settings.debug_free_camera))
		_extended_hints.set_pressed_no_signal(bool(settings.extended_hints))
		_esc_skip.select(1 if str(settings.get("esc_skip")) == "line" else 0)
		_modern_lighting.set_pressed_no_signal(bool(settings.modern_lighting))
		_modern_shadows.set_pressed_no_signal(bool(settings.modern_shadows))
		_prop_shadows.set_pressed_no_signal(bool(settings.prop_shadows))
		_prop_shadows.disabled = not bool(settings.modern_shadows)
		_modern_water.set_pressed_no_signal(bool(settings.modern_water))
		_normal_maps.set_pressed_no_signal(bool(settings.generated_normal_maps))
		_ambient_occlusion.set_pressed_no_signal(bool(settings.ambient_occlusion))
		_shadow_res.select(maxi(0, GameSettingsShadows.values().find(int(settings.shadow_resolution))))
		_window.select(1 if str(settings.window_mode) == "fullscreen" else 0)
		var ui_index := 0
		for i in GameSettingsScales.values().size():
			if is_equal_approx(float(GameSettingsScales.values()[i]), float(settings.ui_scale)):
				ui_index = i
		_ui_scale.select(ui_index)
		var aspect_index := 0
		for i in GameSettingsAspects.values().size():
			if is_equal_approx(float(GameSettingsAspects.values()[i]), float(settings.aspect_ratio)):
				aspect_index = i
		_aspect.select(aspect_index)
		_font.select(0 if settings.is_original_font() else 1)
		var index := 0
		for i in GameSettingsScales.values().size():
			if is_equal_approx(float(GameSettingsScales.values()[i]), float(settings.text_scale)):
				index = i
		_scale.select(index)
	refresh_preview()
	visible = true

func close_panel() -> void:
	if visible:
		visible = false
		closed.emit()

func refresh_preview() -> void:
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

func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event.is_pressed() and (event as InputEventKey).physical_keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		close_panel()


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
