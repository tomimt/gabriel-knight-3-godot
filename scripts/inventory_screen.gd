extends Control
class_name GK3InventoryScreen

# GK3InventoryScreen — the inventory grid (gengine InventoryScreen).
# The scene stays visible behind a half-transparent black tint. Item list
# textures sit in rows from (60, 90), 10 px apart, up to 90% of the width and 75%
# of the height. Rows that don't fit scroll by whole rows with the up/down
# arrows on the right. INV_HIGHLIGHT marks the active item, and EXITN (bottom-left
# or Esc) closes the screen. Clicking an item emits item_clicked; the
# interpreter shows the item's action bar with the PICKUP/INSPECT verbs.
#
# Layout is in a 640x480-based canvas scaled to the window (like the timeblock
# screen), so the original pixel constants keep their proportions.

signal item_clicked(item: String)
signal closed

const LAYOUT_SIZE := Vector2(640, 480)
const START := Vector2(60, 90)
const SPACING := Vector2(10, 10)
const HIGHLIGHT_OFFSET := Vector2(-4, -2)   # gengine kActiveHighlightXOffset; +2 up

# Callable(item: String) -> Texture2D (list texture), and (name) -> Texture2D for UI art.
var item_texture_loader := Callable()
var texture_loader := Callable()
# Callable() -> bool: false while an action plays (gengine GK3UI::CanExitScreen).
var can_exit := Callable()

var actor := ""
var _items: Array = []
var _active := ""
var _scroll := 0
var _max_scroll := 0

var _canvas: Control
var _item_holder: Control
var _highlight: TextureRect
var _exit: TextureButton
var _scroll_up: TextureButton
var _scroll_down: TextureButton


func _init() -> void:
	name = "InventoryScreen"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var tint := ColorRect.new()
	tint.color = Color(0, 0, 0, 0.5)
	tint.set_anchors_preset(Control.PRESET_FULL_RECT)
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tint)
	_canvas = Control.new()
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_canvas)
	_item_holder = Control.new()
	_item_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.add_child(_item_holder)
	_highlight = TextureRect.new()
	_highlight.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_highlight.visible = false
	_canvas.add_child(_highlight)
	_exit = TextureButton.new()
	_exit.pressed.connect(hide_inventory)
	_canvas.add_child(_exit)
	_scroll_up = TextureButton.new()
	_scroll_up.pressed.connect(func() -> void: scroll_by(-1))
	_canvas.add_child(_scroll_up)
	_scroll_down = TextureButton.new()
	_scroll_down.pressed.connect(func() -> void: scroll_by(1))
	_canvas.add_child(_scroll_down)
	resized.connect(_layout_canvas)


func is_showing() -> bool:
	return visible

# gengine InventoryScreen::Show: the scroll position resets each time.
func show_inventory(actor_name: String, items: Array, active_item: String) -> void:
	if visible:
		return
	actor = actor_name
	_scroll = 0
	_setup_art()
	visible = true
	_layout_canvas()
	refresh(items, active_item)

func hide_inventory() -> void:
	if not visible:
		return
	visible = false
	closed.emit()

# Items are listed sorted by name (gengine keeps them in a std::set).
func refresh(items: Array, active_item: String) -> void:
	_items = items.map(func(i: Variant) -> String: return str(i).to_upper())
	_items.sort()
	_active = active_item.to_upper()
	_rebuild()

func scroll_by(rows: int) -> void:
	var next := clampi(_scroll + rows, 0, _max_scroll)
	if next != _scroll:
		_scroll = next
		_rebuild()

func get_scroll() -> int:
	return _scroll

func get_max_scroll() -> int:
	return _max_scroll

# gengine InventoryScreen::RefreshLayout as a pure function. `sizes`: item
# texture sizes; returns { positions: Array (Vector2 top-left, or null when
# scrolled off), max_scroll: int }.
static func compute_layout(sizes: Array, canvas_size: Vector2, scroll: int) -> Dictionary:
	var max_x := canvas_size.x * 0.9
	var max_y := canvas_size.y * 0.75
	var x := START.x
	var y := START.y
	var row := 0
	var first_visible_row := -1
	var last_visible_row := 0
	var positions := []
	for size: Vector2 in sizes:
		if x + size.x > max_x:
			x = START.x
			y += size.y + SPACING.y
			row += 1
		var actual_y := y - scroll * (size.y + SPACING.y)
		if actual_y >= START.y and actual_y <= max_y:
			if first_visible_row == -1:
				first_visible_row = row
			last_visible_row = row
			positions.append(Vector2(x, actual_y))
		else:
			positions.append(null)
		x += size.x + SPACING.x
	var hidden_rows := maxi(first_visible_row, 0) + (row - last_visible_row)
	return { "positions": positions, "max_scroll": hidden_rows }


func _setup_art() -> void:
	_exit.texture_normal = _tex("EXITN")
	_exit.texture_pressed = _tex("EXITD")
	_exit.texture_hover = _tex("EXITHOV")
	_exit.texture_disabled = _tex("EXITDIS")
	_exit.tooltip_text = "Exit inventory"
	_highlight.texture = _tex("INV_HIGHLIGHT")
	_scroll_up.texture_normal = _tex("INV_SCROLLUP_STD")
	_scroll_up.texture_pressed = _tex("INV_SCROLLUP_DWN")
	_scroll_down.texture_normal = _tex("INV_SCROLLDN_STD")
	_scroll_down.texture_pressed = _tex("INV_SCROLLDN_DWN")
	for button: TextureButton in [_exit, _scroll_up, _scroll_down]:
		if button.texture_normal == null:
			button.custom_minimum_size = Vector2(40, 24)   # data without the art

func _tex(texture_name: String) -> Texture2D:
	return texture_loader.call(texture_name) if texture_loader.is_valid() else null

func _item_tex(item: String) -> Texture2D:
	return item_texture_loader.call(item) if item_texture_loader.is_valid() else null

func _canvas_size() -> Vector2:
	return _canvas.size

func _layout_canvas() -> void:
	var view := size if size != Vector2.ZERO else LAYOUT_SIZE
	var scale_factor := maxf(1.0, minf(view.x / LAYOUT_SIZE.x, view.y / LAYOUT_SIZE.y))
	_canvas.scale = Vector2(scale_factor, scale_factor)
	_canvas.size = view / scale_factor
	var canvas_size := _canvas.size
	var exit_size := _exit.texture_normal.get_size() if _exit.texture_normal != null else _exit.custom_minimum_size
	_exit.position = Vector2(10, canvas_size.y - 10 - exit_size.y)
	var up_size := _scroll_up.texture_normal.get_size() if _scroll_up.texture_normal != null else _scroll_up.custom_minimum_size
	var down_size := _scroll_down.texture_normal.get_size() if _scroll_down.texture_normal != null else _scroll_down.custom_minimum_size
	var right := canvas_size.x * 0.95
	_scroll_up.position = Vector2(right - up_size.x, START.y)
	_scroll_down.position = Vector2(right - down_size.x, canvas_size.y * 0.75)
	if visible:
		_rebuild()

func _rebuild() -> void:
	for child in _item_holder.get_children():
		child.queue_free()
	_highlight.visible = false
	var textures := []
	var sizes := []
	for item: String in _items:
		var tex := _item_tex(item)
		textures.append(tex)
		sizes.append(tex.get_size() if tex != null else Vector2(80, 60))
	var layout := compute_layout(sizes, _canvas_size(), _scroll)
	_max_scroll = int(layout.max_scroll)
	if _scroll > _max_scroll:
		_scroll = _max_scroll
		layout = compute_layout(sizes, _canvas_size(), _scroll)
	for i in _items.size():
		var pos: Variant = layout.positions[i]
		if pos == null:
			continue
		var item: String = _items[i]
		var button := TextureButton.new()
		button.texture_normal = textures[i]
		button.position = pos
		button.size = sizes[i]
		button.ignore_texture_size = true
		button.stretch_mode = TextureButton.STRETCH_SCALE
		button.tooltip_text = item.capitalize()
		if textures[i] == null:
			var label := Label.new()
			label.text = item.capitalize()
			label.autowrap_mode = TextServer.AUTOWRAP_WORD
			label.size = sizes[i]
			label.mouse_filter = Control.MOUSE_FILTER_IGNORE
			button.add_child(label)
		button.pressed.connect(func() -> void: item_clicked.emit(item))
		_item_holder.add_child(button)
		if item == _active:
			_highlight.position = (pos as Vector2) + HIGHLIGHT_OFFSET
			_highlight.visible = _highlight.texture != null
	_scroll_up.visible = _max_scroll > 0
	_scroll_down.visible = _max_scroll > 0

func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and _max_scroll > 0:
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			scroll_by(-1)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			scroll_by(1)

func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not event.is_pressed() or (event as InputEventKey).physical_keycode != KEY_ESCAPE:
		return
	# Only when this is the top screen (the close-up sits above it) and no action plays.
	if can_exit.is_valid() and not bool(can_exit.call()):
		return
	get_viewport().set_input_as_handled()
	hide_inventory()
