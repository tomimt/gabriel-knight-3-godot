extends Node

# InventoryManager — per-actor inventory state (GK3 semantics).
#
# Evidence (gengine InventoryManager.h + Sheep API bindings):
# - Items are bare name strings, looked up case-insensitively.
# - Each actor has an unordered set of items; "no actor" = the current player's
#   inventory. There is one active item per actor (or none).
# - Validity is art-driven: an item is valid if its textures exist.
#
# Register as an AutoLoad named "InventoryManager" (see project.godot).

signal item_added(actor: String, item: String)
signal item_removed(actor: String, item: String)
signal active_item_changed(actor: String, item: String)

# The original game resolves these through the asset system; we ask the
# asset_loader whether the corresponding textures exist.
var _asset_loader: Node = null
var _game_data := {}  # asset_loader.load_game_data() result, set via set_game_data

# actor (lower) -> Dictionary of item (lower) -> true  (Dictionary as ordered set)
var _inventories := {}
# actor (lower) -> active item (lower); missing key = no active item
var _active_items := {}


func set_game_data(game_data: Dictionary, asset_loader: Node = null) -> void:
	_game_data = game_data
	_asset_loader = asset_loader


func is_valid_item(item_name: String) -> bool:
	# An item is valid if its list texture exists in the BRN index. The original
	# uses <prefix>_LIST texture presence; GK3 item assets are "INV_<item>...". If
	# no asset data is loaded yet, treat the item as valid (script-driven testing).
	if _game_data.is_empty() or _asset_loader == null:
		return true
	var probe: Dictionary = _asset_loader.find_asset_with_prefix_and_extension(_game_data, "INV_" + item_name.to_upper(), ".BMP")
	if probe.is_empty():
		probe = _asset_loader.find_asset_with_prefix_and_extension(_game_data, "INV_" + item_name.to_upper(), ".TGA")
	return not probe.is_empty()


func add_item(item_name: String) -> void:
	add_item_for("", item_name)

func add_item_for(actor_name: String, item_name: String) -> void:
	var actor := actor_name.to_lower()
	var item := item_name.to_lower()
	if not _inventories.has(actor):
		_inventories[actor] = {}
	if _inventories[actor].has(item):
		return
	_inventories[actor][item] = true
	item_added.emit(actor_name, item_name)


func remove_item(item_name: String) -> void:
	remove_item_for("", item_name)

func remove_item_for(actor_name: String, item_name: String) -> void:
	var actor := actor_name.to_lower()
	var item := item_name.to_lower()
	if not _inventories.has(actor) or not _inventories[actor].has(item):
		return
	_inventories[actor].erase(item)
	# Removing the active item clears the selection, matching the original UI flow.
	# Signal order note: active_item_changed fires before item_removed so listeners
	# see a consistent state (no dangling active selection) during the removal.
	if _active_items.get(actor, "") == item:
		_active_items.erase(actor)
		active_item_changed.emit(actor_name, "")
	item_removed.emit(actor_name, item_name)


func has_item(item_name: String) -> bool:
	return has_item_for("", item_name)

func has_item_for(actor_name: String, item_name: String) -> bool:
	var actor := actor_name.to_lower()
	return _inventories.has(actor) and _inventories[actor].has(item_name.to_lower())


func get_active_item() -> String:
	return get_active_item_for("")

func get_active_item_for(actor_name: String) -> String:
	return _active_items.get(actor_name.to_lower(), "")

func set_active_item(item_name: String) -> void:
	set_active_item_for("", item_name)

func set_active_item_for(actor_name: String, item_name: String) -> void:
	var actor := actor_name.to_lower()
	var item := item_name.to_lower()
	if item != "" and not has_item_for(actor_name, item_name):
		push_warning("Activating item '%s' that actor '%s' does not have" % [item_name, actor_name])
	if _active_items.get(actor, "") == item:
		return
	if item == "":
		_active_items.erase(actor)
	else:
		_active_items[actor] = item
	active_item_changed.emit(actor_name, item_name)


# Items in alphabetical order (original used std::set for UI ordering).
func get_items() -> Array:
	return get_items_for("")

func get_items_for(actor_name: String) -> Array:
	var actor := actor_name.to_lower()
	if not _inventories.has(actor):
		return []
	var items: Array = _inventories[actor].keys()
	items.sort()
	return items


func get_actors_with_item(item_name: String) -> Array:
	var item := item_name.to_lower()
	var result := []
	for actor in _inventories.keys():
		if _inventories[actor].has(item):
			result.append(actor)
	return result


# ---- Persistence ----

func save_state(path: String = "user://inventory.cfg") -> bool:
	var cfg := ConfigFile.new()
	# ConfigFile section keys are case-insensitive and "" is not a valid key, so the
	# default (player) inventory is stored under the reserved key "__player".
	for actor in _inventories.keys():
		var key: String = actor if actor != "" else "__player"
		cfg.set_value("actor_items", key, _inventories[actor].keys())
	for actor in _active_items.keys():
		var key: String = actor if actor != "" else "__player"
		cfg.set_value("actor_active", key, _active_items[actor])
	return cfg.save(path) == OK

func load_state(path: String = "user://inventory.cfg") -> bool:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return false
	_inventories.clear()
	_active_items.clear()
	for key in cfg.get_section_keys("actor_items"):
		var actor: String = "" if key == "__player" else String(key).to_lower()
		var dict := {}
		for item in cfg.get_value("actor_items", key, []):
			dict[String(item).to_lower()] = true
		_inventories[actor] = dict
	for key in cfg.get_section_keys("actor_active"):
		var actor: String = "" if key == "__player" else String(key).to_lower()
		_active_items[actor] = String(cfg.get_value("actor_active", key, "")).to_lower()
	return true

func reset() -> void:
	_inventories.clear()
	_active_items.clear()
