extends SceneTree

# Standalone checks for scripts/inventory_manager.gd.
# Run with: godot --headless --path <project> --script res://tests/test_inventory_manager.gd

var _failures := 0
var _checks := 0

func _init() -> void:
	_run()
	print("inventory_manager tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _run() -> void:
	var im = load("res://scripts/inventory_manager.gd").new()
	root.add_child(im)

	# Add / has (case-insensitive)
	im.add_item("Tape")
	_check(im.has_item("tape"), "has item case-insensitive")
	_check(im.has_item("TAPE"), "has item upper")
	_check(not im.has_item("Missing"), "missing item false")

	# No duplicates
	im.add_item("tape")
	_check(im.get_items().size() == 1, "no duplicate add")

	# Alphabetical ordering
	im.add_item("Apple")
	im.add_item("zebra")
	_check(im.get_items() == ["apple", "tape", "zebra"], "items alphabetical")

	# Per-actor inventories are separate
	im.add_item_for("Grace", "Notebook")
	_check(not im.has_item("notebook"), "actor item not in default inventory")
	_check(im.has_item_for("grace", "NOTEBOOK"), "actor item case-insensitive")
	_check(im.get_items_for("grace") == ["notebook"], "actor items")

	# Active item
	_check(im.get_active_item() == "", "no active item initially")
	im.set_active_item("tape")
	_check(im.get_active_item() == "tape", "active item set")
	_check(im.get_active_item_for("grace") == "", "actor has no active item")
	im.set_active_item_for("grace", "notebook")
	_check(im.get_active_item_for("GRACE") == "notebook", "actor active item")
	im.set_active_item("")
	_check(im.get_active_item() == "", "active item cleared")

	# Removing the active item clears the selection
	im.set_active_item("tape")
	im.remove_item("Tape")
	_check(not im.has_item("tape"), "item removed")
	_check(im.get_active_item() == "", "active cleared on remove")

	# Signals: add -> active -> (active-cleared + remove) on removal of active item
	var events := []
	im.item_added.connect(func(a, i): events.append(["add", a, i]))
	im.item_removed.connect(func(a, i): events.append(["remove", a, i]))
	im.active_item_changed.connect(func(a, i): events.append(["active", a, i]))
	im.add_item("Book")
	im.set_active_item("book")
	im.remove_item("book")
	_check(events.size() == 4, "signal count")
	_check(events[0] == ["add", "", "Book"], "add signal")
	_check(events[1] == ["active", "", "book"], "active signal")
	_check(events[2] == ["active", "", ""], "active-cleared signal")
	_check(events[3] == ["remove", "", "book"], "remove signal")

	# get_actors_with_item
	im.add_item_for("Grace", "Map")
	im.add_item_for("Gabe", "Map")
	var actors: Array = im.get_actors_with_item("MAP")
	actors.sort()
	_check(actors == ["gabe", "grace"], "actors with item")

	# Validity without asset data = permissive
	_check(im.is_valid_item("anything"), "valid when no asset data")

	# Save / load roundtrip
	var path := "user://test_inventory.cfg"
	im.reset()
	im.add_item("Tape")
	im.add_item_for("Grace", "Notebook")
	im.set_active_item("tape")
	im.set_active_item_for("Grace", "notebook")
	_check(im.save_state(path), "save ok")
	var im2 = load("res://scripts/inventory_manager.gd").new()
	root.add_child(im2)
	_check(im2.load_state(path), "load ok")
	_check(im2.has_item("tape"), "loaded item")
	_check(im2.has_item_for("grace", "notebook"), "loaded actor item")
	_check(im2.get_active_item() == "tape", "loaded active")
	_check(im2.get_active_item_for("grace") == "notebook", "loaded actor active")
	im2.queue_free()
	im.queue_free()
