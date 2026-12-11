extends Control
class_name GK3Dropdown

# GK3Dropdown — the option bar's dropdown (gengine UIDropdown):
# - The current choice is centered in F_ARIAL_T8, with the RC_ARW_R / _DWN /
#   _HI expand button on the right, 1 px in from the edge.
# - The choice box below it is gray (127) with RC_BOX_TOP / RC_BOX_SIDE tiled
#   on its edges (gengine skips the corners). Choices are rows as tall as the
#   dropdown, centered F_ARIAL_T8. A hovered row turns (200, 200, 200).
# - Picking a choice, or clicking anywhere else, closes the box.
# In the original the closed field sits on the section art. This panel has no
# such art, so the closed field gets the same RC_BOX border.
#
# The box opens in `list_parent` (the owner's top overlay), so it draws and
# takes input above everything else.

signal item_selected(index: int)

const BOX_COLOR := Color8(127, 127, 127)
const HOVER_COLOR := Color8(200, 200, 200)
const FONT_NAME := "F_ARIAL_T8"

var texture_loader := Callable()   # (name) -> Texture2D
var font_style := Callable()       # (.FON name) -> { font, size, color } or {}
var list_parent: Control = null    # where the choice box opens (an overlay)

var _choices: PackedStringArray = []
var _selected := -1
var _label: Label
var _arrow: TextureButton
var _blocker: Control              # full-overlay click catcher while open
var _box: Control
var _hover := -1


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	draw.connect(_draw_border.bind(self))
	_label = Label.new()
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.clip_text = true
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_label)
	_arrow = TextureButton.new()
	_arrow.focus_mode = Control.FOCUS_NONE
	_arrow.pressed.connect(toggle_open)
	add_child(_arrow)
	resized.connect(_layout)

func setup_art() -> void:
	_arrow.texture_normal = _tex("RC_ARW_R")
	_arrow.texture_pressed = _tex("RC_ARW_DWN")
	_arrow.texture_hover = _tex("RC_ARW_HI")
	if _arrow.texture_normal == null:
		_arrow.custom_minimum_size = Vector2(17, 15)
	apply_font()
	_layout()

func apply_font() -> void:
	_style_label(_label)
	_layout()
	if _box != null:
		for child in _box.get_children():
			if child is Label:
				_style_label(child as Label)

func _style_label(label: Label) -> void:
	var st: Dictionary = font_style.call(FONT_NAME) if font_style.is_valid() else {}
	if st.is_empty():
		return
	label.add_theme_font_override("font", st.font)
	label.add_theme_font_size_override("font_size", int(st.size))
	label.add_theme_color_override("font_color", st.color)

var _textures := {}                # name -> Texture2D (the loader makes a new one per call)

func _tex(texture_name: String) -> Texture2D:
	if not texture_loader.is_valid():
		return null
	if not _textures.has(texture_name):
		_textures[texture_name] = texture_loader.call(texture_name)
	return _textures[texture_name]

func _arrow_size() -> Vector2:
	return _arrow.texture_normal.get_size() if _arrow.texture_normal != null else _arrow.custom_minimum_size

func _layout() -> void:
	var a := _arrow_size()
	_arrow.position = Vector2(size.x - a.x - 1.0, floorf((size.y - a.y) * 0.5))
	_label.position = Vector2.ZERO
	_label.size = Vector2(maxf(0.0, size.x - a.x - 1.0), size.y)

func set_items(items: Array) -> void:
	_choices = PackedStringArray(items.map(func(i: Variant) -> String: return str(i)))
	select(_selected)

func get_item_count() -> int:
	return _choices.size()

func get_item_text(index: int) -> String:
	return _choices[index] if index >= 0 and index < _choices.size() else ""

func get_selected() -> int:
	return _selected

# Sets the shown choice without emitting item_selected (OptionButton.select).
func select(index: int) -> void:
	_selected = index if index >= 0 and index < _choices.size() else -1
	_label.text = _choices[_selected] if _selected >= 0 else ""

func is_open() -> bool:
	return _box != null

func toggle_open() -> void:
	if is_open():
		close_list()
	else:
		open_list()

func open_list() -> void:
	if is_open() or _choices.is_empty():
		return
	var parent := list_parent if list_parent != null else self
	_blocker = Control.new()
	_blocker.name = "DropdownBlocker"
	_blocker.mouse_filter = Control.MOUSE_FILTER_STOP
	_blocker.set_anchors_preset(Control.PRESET_FULL_RECT)
	_blocker.gui_input.connect(func(event: InputEvent) -> void:
		var mb := event as InputEventMouseButton
		if mb != null and mb.pressed:
			close_list())
	parent.add_child(_blocker)
	_box = Control.new()
	_box.name = "DropdownBox"
	_box.mouse_filter = Control.MOUSE_FILTER_STOP
	var row_h := size.y
	_box.size = Vector2(size.x, row_h * _choices.size())
	# Below the field, in the overlay's coordinates.
	var origin := get_global_transform() * Vector2(0, size.y)
	_box.position = parent.get_global_transform().affine_inverse() * origin
	_box.draw.connect(_draw_box)
	_box.gui_input.connect(_on_box_input)
	_box.mouse_exited.connect(func() -> void:
		_hover = -1
		if _box != null:
			_box.queue_redraw())
	for i in _choices.size():
		var label := Label.new()
		label.text = _choices[i]
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.clip_text = true
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_style_label(label)   # before sizing: a label doesn't shrink back from the theme font's height
		label.position = Vector2(0, i * row_h)
		label.size = Vector2(size.x, row_h)
		_box.add_child(label)
	parent.add_child(_box)

func close_list() -> void:
	if _box != null:
		_box.queue_free()
		_box = null
	if _blocker != null:
		_blocker.queue_free()
		_blocker = null
	_hover = -1

func choose(index: int) -> void:
	close_list()
	if index < 0 or index >= _choices.size():
		return
	select(index)
	item_selected.emit(index)

func _on_box_input(event: InputEvent) -> void:
	var row_h := maxf(1.0, size.y)
	var motion := event as InputEventMouseMotion
	if motion != null:
		var h := int(motion.position.y / row_h)
		if h != _hover:
			_hover = h
			_box.queue_redraw()
		return
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		choose(int(mb.position.y / row_h))

func _draw_box() -> void:
	if _box == null:
		return
	_box.draw_rect(Rect2(Vector2.ZERO, _box.size), BOX_COLOR)
	if _hover >= 0 and _hover < _choices.size():
		_box.draw_rect(Rect2(0, _hover * size.y, _box.size.x, size.y), HOVER_COLOR)
	_draw_border(_box)

# RC_BOX_TOP on the top and bottom edges, RC_BOX_SIDE on the left and right.
func _draw_border(target: Control) -> void:
	var r := Rect2(Vector2.ZERO, target.size)
	var top := _tex("RC_BOX_TOP")
	var side := _tex("RC_BOX_SIDE")
	if top != null:
		var h := top.get_size().y
		target.draw_texture_rect(top, Rect2(0, 0, r.size.x, h), true)
		target.draw_texture_rect(top, Rect2(0, r.size.y - h, r.size.x, h), true)
	if side != null:
		var w := side.get_size().x
		target.draw_texture_rect(side, Rect2(0, 0, w, r.size.y), true)
		target.draw_texture_rect(side, Rect2(r.size.x - w, 0, w, r.size.y), true)

func _exit_tree() -> void:
	close_list()
