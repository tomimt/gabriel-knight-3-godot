extends Node

# InventoryManager — per-actor inventory state (GK3 semantics).
#
# Evidence (gengine InventoryManager.h + Sheep API bindings):
# - Items are bare name strings, looked up case-insensitively.
# - Each actor has an unordered set of items; "no actor" = the current player's
#   inventory. There is one active item per actor (or none).
# - Validity: an item is valid if INVENTORYSPRITES.TXT lists it (gengine
#   IsValidInventoryItem); the value is its texture prefix (<prefix>9 list,
#   <prefix>3 icon, <prefix>6 close-up). Without the table every item is valid.
#
# Register as an AutoLoad named "InventoryManager" (see project.godot).

signal item_added(actor: String, item: String)
signal item_removed(actor: String, item: String)
signal active_item_changed(actor: String, item: String)

# gengine InventoryManager::Init: starting items are hard-coded in the engine
# (gengine notes it found no data for them).
const STARTING_ITEMS := {
	"GABRIEL": ["DAGGER", "GABES_PASSPORT", "NOTEPAD", "PRINCE_JAMES_CARD", "R25_ROOM_KEY", "TALISMAN", "TAPE_RECORDER", "WALLET"],
	"GRACE": ["GRACE_WALLET", "GRACES_PASSPORT", "R25_ROOM_KEY_GRACE", "SKETCHPAD"],
}

# ITEM (upper) -> texture name prefix, from INVENTORYSPRITES.TXT.
var _sprite_prefixes := {}

# actor (lower) -> Dictionary of item (lower) -> true  (Dictionary as ordered set)
var _inventories := {}
# actor (lower) -> active item (lower); missing key = no active item
var _active_items := {}


# INVENTORYSPRITES.TXT: one unnamed INI section of "ITEM = prefix" lines; it
# alone uses "; //" comments (gengine InventoryManager::Init).
func load_sprite_table(text: String) -> void:
	_sprite_prefixes.clear()
	for raw_line in text.split("
"):
		var line := raw_line.strip_edges()
		var comment := line.find("//")
		if comment >= 0:
			line = line.substr(0, comment).strip_edges()
		if line == "" or line.begins_with(";") or line.begins_with("["):
			continue
		var eq := line.find("=")
		if eq <= 0:
			continue
		var key := line.substr(0, eq).strip_edges().to_upper()
		var value := line.substr(eq + 1).strip_edges()
		if key != "" and value != "":
			_sprite_prefixes[key] = value
	_sprite_prefixes["UNDEFINED"] = "UNDEFINED"

func has_sprite_table() -> bool:
	return not _sprite_prefixes.is_empty()

func is_valid_item(item_name: String) -> bool:
	if _sprite_prefixes.is_empty():
		return true   # no data loaded (script-driven tests)
	return _sprite_prefixes.has(item_name.to_upper())

# Texture name prefix for an item; unknown items use UNDEFINED's (gengine
# GetInventoryItem*Texture).
func get_texture_prefix(item_name: String) -> String:
	return str(_sprite_prefixes.get(item_name.to_upper(), _sprite_prefixes.get("UNDEFINED", "UNDEFINED")))

func give_starting_items() -> void:
	for actor: String in STARTING_ITEMS:
		for item: String in STARTING_ITEMS[actor]:
			add_item_for(actor, item)

func is_empty() -> bool:
	for actor in _inventories:
		if not (_inventories[actor] as Dictionary).is_empty():
			return false
	return true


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

func get_state() -> Dictionary:
	return { "inventories": _inventories.duplicate(true), "active_items": _active_items.duplicate(true) }

func set_state(state: Dictionary) -> void:
	_inventories = (state.get("inventories", {}) as Dictionary).duplicate(true)
	_active_items = (state.get("active_items", {}) as Dictionary).duplicate(true)
	item_added.emit("", "")   # HUD refresh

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
