extends Control
class_name GK3SaveLoadScreen

# GK3SaveLoadScreen — pick a save slot to save into or a save to restore
# (gengine SaveLoadScreen; plain Godot controls instead of the original art).
# Save mode: a new slot or an existing one (overwrite) plus a description.

signal save_requested(path: String, description: String)
signal load_requested(path: String)
signal closed

const MODE_SAVE := "save"
const MODE_LOAD := "load"

var mode := MODE_LOAD
var _saves: Array = []
var _list: ItemList
var _title: Label
var _description: LineEdit
var _confirm: Button
var _delete: Button


func _init() -> void:
	name = "SaveLoadScreen"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.75)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.custom_minimum_size = Vector2(620, 460)
	panel.position = -panel.custom_minimum_size * 0.5
	add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)
	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 22)
	box.add_child(_title)
	_list = ItemList.new()
	_list.custom_minimum_size = Vector2(600, 330)
	_list.fixed_icon_size = Vector2i(80, 60)
	_list.item_selected.connect(_on_selected)
	_list.item_activated.connect(func(_i: int) -> void: _on_confirm())
	box.add_child(_list)
	_description = LineEdit.new()
	_description.placeholder_text = "Description"
	_description.text_submitted.connect(func(_t: String) -> void: _on_confirm())
	box.add_child(_description)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	box.add_child(buttons)
	_delete = Button.new()
	_delete.text = "Delete"
	_delete.pressed.connect(_on_delete)
	buttons.add_child(_delete)
	var cancel := Button.new()
	cancel.text = "Cancel"
	cancel.pressed.connect(close)
	buttons.add_child(cancel)
	_confirm = Button.new()
	_confirm.pressed.connect(_on_confirm)
	buttons.add_child(_confirm)

func is_showing() -> bool:
	return visible

func open(screen_mode: String) -> void:
	mode = screen_mode
	_title.text = "Save Game" if mode == MODE_SAVE else "Restore Game"
	_confirm.text = "Save" if mode == MODE_SAVE else "Restore"
	_description.visible = mode == MODE_SAVE
	refresh()
	visible = true
	if mode == MODE_SAVE:
		_description.grab_focus()

func refresh() -> void:
	_saves = GK3SaveManager.list_saves()
	_list.clear()
	if mode == MODE_SAVE:
		_list.add_item("<New save>")
	for save: Dictionary in _saves:
		var h: Dictionary = save.header
		var text := "%s\n%s  %s   score %d/%d   %s" % [str(h.get("description", "")), str(h.get("location", "")), str(h.get("timeblock", "")),
			int(h.get("score", 0)), int(h.get("max_score", 0)), str(h.get("date_text", ""))]
		_list.add_item(text, GK3SaveManager.thumbnail_texture(h))
	if _list.item_count > 0:
		_list.select(0)
		_on_selected(0)
	else:
		_description.text = ""
	_update_buttons()

func _selected_save() -> Dictionary:
	var sel := _list.get_selected_items()
	if sel.is_empty():
		return {}
	var index := sel[0] - (1 if mode == MODE_SAVE else 0)
	return _saves[index] if index >= 0 and index < _saves.size() else {}

func _on_selected(_index: int) -> void:
	var save := _selected_save()
	if mode == MODE_SAVE:
		_description.text = str(save.header.get("description", "")) if not save.is_empty() else ""
	_update_buttons()

func _update_buttons() -> void:
	var save := _selected_save()
	_delete.disabled = save.is_empty()
	_confirm.disabled = mode == MODE_LOAD and save.is_empty()

func _on_confirm() -> void:
	var save := _selected_save()
	if mode == MODE_SAVE:
		var description := _description.text.strip_edges()
		if description == "":
			description = Time.get_datetime_string_from_system(false, true)
		var path: String = save.path if not save.is_empty() else GK3SaveManager.next_save_path()
		visible = false
		save_requested.emit(path, description)
	elif not save.is_empty():
		visible = false
		load_requested.emit(str(save.path))

func _on_delete() -> void:
	var save := _selected_save()
	if not save.is_empty():
		GK3SaveManager.delete_save(str(save.path))
		refresh()

func close() -> void:
	if visible:
		visible = false
		closed.emit()

func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event.is_pressed() and (event as InputEventKey).physical_keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		close()
