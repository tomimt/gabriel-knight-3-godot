extends Control

# Minimal in-game HUD: location/timeblock, interaction prompt, inventory button
# + active item icon (stand-ins for the option bar's inventory buttons), score.
# Superseded by the right-click option bar (option_bar.gd), so the bar is off by
# default. The node stays: the interpreter still feeds it prompts and visibility,
# and bar_enabled = true brings the footer back.

signal inventory_pressed
signal active_item_pressed

@export var bar_enabled := false:
	set(value):
		bar_enabled = value
		_apply_bar_enabled()

var item_icon_loader := Callable()   # Callable(item) -> Texture2D (<prefix>3 icon)
var _inventory_button: Button
var _active_item_button: TextureButton
var _location_label: Label
var _interaction_label: Label
var _inventory_label: Label
var _score_label: Label

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_create_ui()
	_apply_bar_enabled()

func _apply_bar_enabled() -> void:
	var bar := get_node_or_null("HudBar") as Control
	if bar != null:
		bar.visible = bar_enabled

func _create_ui() -> void:
	var bar = get_node_or_null("HudBar") as PanelContainer
	if bar == null:
		bar = PanelContainer.new()
		bar.name = "HudBar"
		bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		bar.offset_top = -56.0
		bar.mouse_filter = Control.MOUSE_FILTER_PASS
		add_child(bar)

	var row = bar.get_node_or_null("Row") as HBoxContainer
	if row == null:
		row = HBoxContainer.new()
		row.name = "Row"
		row.add_theme_constant_override("separation", 24)
		bar.add_child(row)

	_location_label = row.get_node_or_null("LocationLabel") as Label
	if _location_label == null:
		_location_label = Label.new()
		_location_label.name = "LocationLabel"
		_location_label.text = ""
		row.add_child(_location_label)

	_interaction_label = row.get_node_or_null("InteractionLabel") as Label
	if _interaction_label == null:
		_interaction_label = Label.new()
		_interaction_label.name = "InteractionLabel"
		_interaction_label.text = ""
		_interaction_label.modulate = Color(0.95, 0.85, 0.4)
		_interaction_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_interaction_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		row.add_child(_interaction_label)

	_inventory_label = row.get_node_or_null("InventoryLabel") as Label
	if _inventory_label == null:
		_inventory_label = Label.new()
		_inventory_label.name = "InventoryLabel"
		_inventory_label.text = ""
		row.add_child(_inventory_label)
	_inventory_label.visible = false   # debug text list; the button and icon replace it

	_active_item_button = row.get_node_or_null("ActiveItemButton") as TextureButton
	if _active_item_button == null:
		_active_item_button = TextureButton.new()
		_active_item_button.name = "ActiveItemButton"
		_active_item_button.ignore_texture_size = true
		_active_item_button.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
		_active_item_button.custom_minimum_size = Vector2(44, 40)
		_active_item_button.visible = false
		_active_item_button.pressed.connect(func() -> void: active_item_pressed.emit())
		row.add_child(_active_item_button)

	_inventory_button = row.get_node_or_null("InventoryButton") as Button
	if _inventory_button == null:
		_inventory_button = Button.new()
		_inventory_button.name = "InventoryButton"
		_inventory_button.text = "Inventory (I)"
		_inventory_button.focus_mode = Control.FOCUS_NONE
		_inventory_button.pressed.connect(func() -> void: inventory_pressed.emit())
		row.add_child(_inventory_button)

	_score_label = row.get_node_or_null("ScoreLabel") as Label
	if _score_label == null:
		_score_label = Label.new()
		_score_label.name = "ScoreLabel"
		_score_label.text = "Score: 0"
		row.add_child(_score_label)

	var gp: Node = _get_game_progress()
	if gp != null:
		if not gp.score_changed.is_connected(_on_score_changed):
			gp.score_changed.connect(_on_score_changed)
		_on_score_changed(gp.get_score())

	var im: Node = _get_inventory_manager()
	if im != null:
		if not im.item_added.is_connected(_on_inventory_changed):
			im.item_added.connect(_on_inventory_changed.unbind(2))
		if not im.item_removed.is_connected(_on_inventory_changed):
			im.item_removed.connect(_on_inventory_changed.unbind(2))
		im.active_item_changed.connect(_on_inventory_changed.unbind(2))
		_refresh_inventory_strip()

func _get_game_progress() -> Node:
	var tree := get_tree()
	if tree == null or tree.root == null:
		return null
	return tree.root.get_node_or_null("GameProgress")

func _on_inventory_changed() -> void:
	_refresh_inventory_strip()

func _refresh_inventory_strip() -> void:
	var im: Node = _get_inventory_manager()
	if im == null:
		return
	# Scripts give items to "Gabriel"/"Grace"; show the current ego's inventory.
	var gp: Node = get_tree().root.get_node_or_null("GameProgress") if get_tree() != null else null
	var ego: String = str(gp.get_ego()) if gp != null and gp.has_method("get_ego") else ""
	set_inventory_items(im.get_items_for(ego) if ego != "" else im.get_items())
	refresh_active_item()

# The ego's active item icon (gengine OptionBar "currInv" button).
func refresh_active_item() -> void:
	if _active_item_button == null:
		return
	var im: Node = _get_inventory_manager()
	var gp: Node = _get_game_progress()
	var ego: String = str(gp.get_ego()) if gp != null and gp.has_method("get_ego") else ""
	var item: String = str(im.get_active_item_for(ego)) if im != null else ""
	var tex: Texture2D = item_icon_loader.call(item) if item != "" and item_icon_loader.is_valid() else null
	_active_item_button.texture_normal = tex
	_active_item_button.tooltip_text = item.capitalize()
	_active_item_button.visible = item != ""

func _get_inventory_manager() -> Node:
	var tree := get_tree()
	if tree == null or tree.root == null:
		return null
	return tree.root.get_node_or_null("InventoryManager")

func _on_score_changed(new_score: int) -> void:
	if _score_label != null:
		_score_label.text = "Score: %d" % new_score

func set_location_text(text: String) -> void:
	if _location_label != null:
		_location_label.text = text

func show_interaction_prompt(text: String) -> void:
	if _interaction_label != null:
		_interaction_label.text = text

func clear_interaction_prompt() -> void:
	show_interaction_prompt("")

func set_inventory_items(items: Array) -> void:
	if _inventory_label == null:
		return
	if items.is_empty():
		_inventory_label.text = "Inventory: (empty)"
	else:
		_inventory_label.text = "Inventory: %s" % ", ".join(items)
