extends Control
class_name GK3ActionBar

# GK3ActionBar — the row of verb icons shown when an object is clicked
# (gengine ActionBar). Order: [INSPECT][verbs A-Z][active inventory item][CANCEL].
# INSPECT/INSPECT_UNDO (camera inspect) is added by with_inspect().
# A fullscreen blocker sits behind the buttons: clicking outside the bar cancels
# it, and scene clicks don't go through while it is up. Any key dismisses it.
#
# Icons come from VERBS.TXT via `icon_loader` (Callable: texture name -> Texture2D
# or null); verbs without textures fall back to a text button.

signal entry_chosen(entry: Dictionary)
signal canceled

const KIND_ACTION := "action"
const KIND_INVENTORY := "inventory"
const KIND_CANCEL := "cancel"
const KIND_INSPECT := "inspect"   # built-in INSPECT / INSPECT_UNDO (camera inspect)
const KIND_PICKUP := "pickup"               # inventory: make the item active
const KIND_INV_INSPECT := "inv_inspect"     # inventory: show the item's close-up
const KIND_INV_UNINSPECT := "inv_uninspect" # close-up: back out of it

# Inventory items whose verb differs from the item name (hard-coded in GK3;
# gengine ActionBar::Show).
const INVENTORY_VERB_OVERRIDES := {
	"FINGERPRINT_KIT_GRACES": "FINGERPRINT_KIT",
	"PREPARATION_H_TUBE": "PREPARATION_H",
}

var icon_loader := Callable()
var allow_dismiss := true      # Sheep SetVerbModal(0/1): click outside / keys may dismiss
var _last_center := Vector2(-1, -1)

var _holder: HBoxContainer
var _entries: Array = []


# The bar's buttons for these actions (gengine ActionBar::Show), as
# { verb, kind, action } entries. `actions` are action dictionaries
# (GK3ActionManager.get_actions); `inventory_action` is the noun's action for
# the active item's verb ({} if none).
static func build_entries(actions: Array, noun: String, inventory_showing := false, active_item := "", inventory_action := {}, allow_cancel := true) -> Array:
	var sorted := actions.duplicate()
	sorted.sort_custom(_sort_actions)
	var entries := []
	var cancel_action := {}
	for action: Dictionary in sorted:
		var verb := str(action.get("verb", "")).to_upper()
		# PICKUP means "make active" in the inventory; you can't pick up what you have.
		if inventory_showing and verb == "PICKUP":
			continue
		# A custom CANCEL action from the NVC replaces the default cancel button.
		if verb == "CANCEL":
			cancel_action = action
			continue
		entries.append({ "verb": verb, "kind": KIND_ACTION, "action": action })
	var item := active_item.to_upper()
	if item != "" and item != noun.to_upper():
		entries.append({ "verb": INVENTORY_VERB_OVERRIDES.get(item, item), "kind": KIND_INVENTORY, "action": inventory_action })
	# Always last; Sheep StopVerbCancel removes it (gengine mAllowCancel).
	if allow_cancel:
		entries.append({ "verb": "CANCEL", "kind": KIND_CANCEL, "action": cancel_action })
	return entries

# gengine Scene::Interact adds the camera inspect button to every bar: INSPECT
# (or INSPECT_UNDO while this noun is being inspected) at the front, unless the
# NVC already offers it; the other one is removed so both never show together.
static func with_inspect(entries: Array, inspecting: bool) -> Array:
	var wanted := "INSPECT_UNDO" if inspecting else "INSPECT"
	var unwanted := "INSPECT" if inspecting else "INSPECT_UNDO"
	var out := []
	var has_wanted := false
	for entry: Dictionary in entries:
		if entry.verb == unwanted:
			continue
		if entry.verb == wanted:
			has_wanted = true
		out.append(entry)
	if not has_wanted:
		out.push_front({ "verb": wanted, "kind": KIND_INSPECT, "action": {} })
	return out

# Verbs the inventory screens add to an item's bar.
# - Inventory grid (gengine InventoryScreen::OnItemClicked): PICKUP ("make
#   active") right after LOOK (or first), then INSPECT (close-up) at the front.
# - Close-up (InventoryInspectScreen::OnClicked): PICKUP likewise if the item is
#   owned and the bar has none, and INSPECT_UNDO at the front. SCANNER is removed
#   when the close-up isn't on top of the inventory screen.
static func with_inventory_verbs(entries: Array, closeup: bool, item_owned: bool, inventory_showing: bool) -> Array:
	var out := entries.duplicate()
	var has_verb := func(verb: String) -> bool:
		return out.any(func(e: Dictionary) -> bool: return e.verb == verb)
	if closeup and not inventory_showing:
		out = out.filter(func(e: Dictionary) -> bool: return e.verb != "SCANNER")
	if not closeup or (item_owned and not has_verb.call("PICKUP")):
		var look := -1
		for i in out.size():
			if out[i].verb == "LOOK":
				look = i
				break
		out.insert(look + 1, { "verb": "PICKUP", "kind": KIND_PICKUP, "action": {} })
	if not closeup:
		out.push_front({ "verb": "INSPECT", "kind": KIND_INV_INSPECT, "action": {} })
	elif not has_verb.call("INSPECT_UNDO"):
		out.push_front({ "verb": "INSPECT_UNDO", "kind": KIND_INV_UNINSPECT, "action": {} })
	return out

# INSPECT/INSPECT_UNDO first, then by verb (gengine SortActions).
static func _sort_actions(a: Dictionary, b: Dictionary) -> bool:
	var va := str(a.get("verb", "")).to_upper()
	var vb := str(b.get("verb", "")).to_upper()
	var a_inspect := va == "INSPECT" or va == "INSPECT_UNDO"
	var b_inspect := vb == "INSPECT" or vb == "INSPECT_UNDO"
	if a_inspect != b_inspect:
		return a_inspect
	return va < vb


func _init() -> void:
	name = "ActionBar"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	_holder = HBoxContainer.new()
	_holder.name = "Buttons"
	_holder.add_theme_constant_override("separation", 0)
	_holder.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(_holder)

func is_showing() -> bool:
	return visible

# `entries` from build_entries; `icons` maps entry index -> icon dictionary
# (VERBS.TXT up/down/hover/disable). The bar is centered on `at`, kept on screen;
# without `at` (topic bars) it reappears where the last bar was, or mid-screen
# (gengine ActionBar::Show with centerOnPointer = false).
func show_entries(entries: Array, icons: Array, at: Variant = null) -> void:
	hide_bar(false)
	_entries = entries
	for i in entries.size():
		var entry: Dictionary = entries[i]
		var icon: Dictionary = icons[i] if i < icons.size() else {}
		var button := _make_button(str(entry.verb), icon)
		button.pressed.connect(_on_button_pressed.bind(i))
		_holder.add_child(button)
	visible = true
	_holder.reset_size()
	var size_now := _holder.get_combined_minimum_size()
	var view := get_viewport_rect().size if is_inside_tree() else Vector2(INF, INF)
	var center: Vector2
	if at is Vector2:
		center = at
	elif _last_center.x >= 0.0:
		center = _last_center
	else:
		center = view * 0.5 if view.x < INF else Vector2.ZERO
	_last_center = center
	var pos := center - size_now * 0.5
	pos.x = clampf(pos.x, 0.0, maxf(0.0, view.x - size_now.x))
	pos.y = clampf(pos.y, 0.0, maxf(0.0, view.y - size_now.y))
	_holder.position = pos

func _make_button(verb: String, icon: Dictionary) -> BaseButton:
	var up := _load_icon(str(icon.get("up", "")))
	var tooltip := verb.capitalize()
	if up == null:
		var text_button := Button.new()
		text_button.text = tooltip
		text_button.tooltip_text = tooltip
		text_button.name = verb
		return text_button
	var button := TextureButton.new()
	button.name = verb
	button.texture_normal = up
	button.texture_pressed = _load_icon(str(icon.get("down", "")))
	button.texture_hover = _load_icon(str(icon.get("hover", "")))
	button.texture_disabled = _load_icon(str(icon.get("disable", "")))
	button.tooltip_text = tooltip
	# GK3 icons are square, sized by their width (gengine ActionBar::AddButton).
	button.custom_minimum_size = Vector2(up.get_width(), up.get_width())
	button.ignore_texture_size = true
	button.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	return button

func _load_icon(texture_name: String) -> Texture2D:
	if texture_name.is_empty() or not icon_loader.is_valid():
		return null
	return icon_loader.call(texture_name)

func hide_bar(cancel: bool) -> void:
	for child in _holder.get_children():
		_holder.remove_child(child)
		child.queue_free()
	var was_visible := visible
	visible = false
	_entries = []
	if cancel and was_visible:
		canceled.emit()

func dismiss() -> void:
	if allow_dismiss and visible:
		hide_bar(true)

func _on_button_pressed(index: int) -> void:
	if index < 0 or index >= _entries.size():
		return
	var entry: Dictionary = _entries[index]
	hide_bar(false)
	if entry.kind == KIND_CANCEL and (entry.action as Dictionary).is_empty():
		canceled.emit()
		return
	entry_chosen.emit(entry)

func _gui_input(event: InputEvent) -> void:
	# Click on the blocker (outside the buttons) cancels.
	if event is InputEventMouseButton and event.pressed:
		dismiss()
		accept_event()

func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event.is_pressed() and not event.is_echo():
		dismiss()
		get_viewport().set_input_as_handled()
