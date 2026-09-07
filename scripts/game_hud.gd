extends Control

# Minimal in-game HUD: location/timeblock, interaction prompt, inventory strip.
var _location_label: Label
var _interaction_label: Label
var _inventory_label: Label

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_create_ui()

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
		_inventory_label.text = "Inventory: (empty)"
		row.add_child(_inventory_label)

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
