extends SceneTree

# Checks for the inventory screens: scripts/inventory_screen.gd (grid layout,
# scrolling), scripts/inventory_inspect_screen.gd (close-up, LSR pages),
# GK3ActionBar.with_inventory_verbs, and InventoryManager's INVENTORYSPRITES
# table / starting items (gengine InventoryManager, InventoryScreen,
# InventoryInspectScreen). Synthetic data only.
# Run with: godot --headless --path <project> --script res://tests/test_inventory_ui.gd

var _failures := 0
var _checks := 0

func _init() -> void:
	_test_sprite_table()
	_test_layout()
	_test_screen()
	_test_bar_verbs()
	_test_lsr()
	_test_inspect_screen()
	print("inventory_ui tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

func _test_sprite_table() -> void:
	var inv: Node = load("res://scripts/inventory_manager.gd").new()
	_check(inv.is_valid_item("ANYTHING"), "no table: every item valid")
	inv.load_sprite_table("; ////\n; // inventory images\n\nNONE = undefined\nDAGGER\t\t= dagger\nBUCHELLIS_FINGERPRINT_LABELED_WILKES\t=vitprntWilkesName\nCLUE_NOTE_1 = l'ermitage\nBINOCULARS = binocs_ // trailing\n")
	_check(inv.is_valid_item("dagger"), "listed item valid (case-insensitive)")
	_check(not inv.is_valid_item("NOT_AN_ITEM"), "unlisted item invalid")
	_check(inv.get_texture_prefix("Dagger") == "dagger", "prefix lookup")
	_check(inv.get_texture_prefix("BUCHELLIS_FINGERPRINT_LABELED_WILKES") == "vitprntWilkesName", "no space before '='")
	_check(inv.get_texture_prefix("CLUE_NOTE_1") == "l'ermitage", "apostrophe kept")
	_check(inv.get_texture_prefix("BINOCULARS") == "binocs_", "trailing // comment stripped")
	_check(inv.get_texture_prefix("UNKNOWN") == "UNDEFINED", "unknown item -> UNDEFINED prefix")
	_check(inv.is_empty(), "empty before starting items")
	inv.give_starting_items()
	_check(inv.has_item_for("Gabriel", "TAPE_RECORDER") and inv.get_items_for("GABRIEL").size() == 8, "Gabriel's 8 starting items")
	_check(inv.has_item_for("GRACE", "SKETCHPAD") and inv.get_items_for("GRACE").size() == 4, "Grace's 4 starting items")
	_check(not inv.is_empty(), "not empty after")
	inv.free()

func _test_layout() -> void:
	var canvas := Vector2(640, 480)   # max x 576, max y 360
	var sizes := []
	for i in 6:
		sizes.append(Vector2(100, 80))
	var l := GK3InventoryScreen.compute_layout(sizes, canvas, 0)
	_check(l.positions[0] == Vector2(60, 90), "first item at (60, 90)")
	_check(l.positions[1] == Vector2(170, 90), "next item 10 px to the right")
	_check(l.positions[4] == Vector2(60, 180), "wraps before 90% width (5th item -> row 2)")
	_check(l.max_scroll == 0, "two rows fit: no scroll")
	sizes.clear()
	for i in 20:
		sizes.append(Vector2(100, 80))   # 4 per row -> 5 rows at y 90,180,270,360,450
	l = GK3InventoryScreen.compute_layout(sizes, canvas, 0)
	_check(l.positions[12] == Vector2(60, 360), "row at 75% height still visible")
	_check(l.positions[16] == null, "row past 75% height hidden")
	_check(l.max_scroll == 1, "one hidden row -> max scroll 1")
	l = GK3InventoryScreen.compute_layout(sizes, canvas, 1)
	_check(l.positions[0] == null and l.positions[4] == Vector2(60, 90), "scrolled one row up")
	_check(l.positions[16] == Vector2(60, 360), "last row visible after scrolling")
	_check(l.max_scroll == 1, "max scroll stays 1")

func _test_screen() -> void:
	var screen := GK3InventoryScreen.new()
	root.add_child(screen)
	screen.size = Vector2(640, 480)
	var items := []
	for i in 20:
		items.append("item_%02d" % (19 - i))
	screen.show_inventory("GABRIEL", items, "item_05")
	_check(screen.is_showing(), "screen shows")
	_check(screen._items[0] == "ITEM_00" and screen._items[19] == "ITEM_19", "items sorted, upper-cased")
	# 80x60 fallback size: 6 per row (60 + 6*90 = 600 > 576 -> 5 per row) -> 4 rows: 90,160,230,300 -> fits.
	_check(screen.get_max_scroll() == 0, "fallback-size items fit (got %d)" % screen.get_max_scroll())
	var clicked := []
	screen.item_clicked.connect(func(item: String) -> void: clicked.append(item))
	var buttons := screen._item_holder.get_children()
	_check(buttons.size() == 20, "one button per visible item")
	(buttons[3] as TextureButton).pressed.emit()
	_check(clicked == ["ITEM_03"], "clicking emits the item")
	screen.scroll_by(5)
	_check(screen.get_scroll() == 0, "scroll clamps to max")
	var closed := [false]
	screen.closed.connect(func() -> void: closed[0] = true)
	screen.hide_inventory()
	_check(closed[0] and not screen.is_showing(), "hide emits closed")
	screen.free()

func _verbs(entries: Array) -> Array:
	return entries.map(func(e: Dictionary) -> String: return e.verb)

func _test_bar_verbs() -> void:
	var base := [
		{ "verb": "LOOK", "kind": GK3ActionBar.KIND_ACTION, "action": { "verb": "LOOK" } },
		{ "verb": "SCANNER", "kind": GK3ActionBar.KIND_ACTION, "action": { "verb": "SCANNER" } },
		{ "verb": "CANCEL", "kind": GK3ActionBar.KIND_CANCEL, "action": {} },
	]
	var grid := GK3ActionBar.with_inventory_verbs(base, false, true, true)
	_check(_verbs(grid) == ["INSPECT", "LOOK", "PICKUP", "SCANNER", "CANCEL"], "grid: INSPECT first, PICKUP after LOOK (got %s)" % [_verbs(grid)])
	_check(grid[0].kind == GK3ActionBar.KIND_INV_INSPECT and grid[2].kind == GK3ActionBar.KIND_PICKUP, "grid kinds")
	var no_look := GK3ActionBar.with_inventory_verbs(base.slice(1), false, true, true)
	_check(_verbs(no_look) == ["INSPECT", "PICKUP", "SCANNER", "CANCEL"], "no LOOK: PICKUP at the front (before INSPECT is added)")
	var closeup := GK3ActionBar.with_inventory_verbs(base, true, true, true)
	_check(_verbs(closeup) == ["INSPECT_UNDO", "LOOK", "PICKUP", "SCANNER", "CANCEL"], "close-up over inventory (got %s)" % [_verbs(closeup)])
	var closeup_scene := GK3ActionBar.with_inventory_verbs(base, true, true, false)
	_check(_verbs(closeup_scene) == ["INSPECT_UNDO", "LOOK", "PICKUP", "CANCEL"], "close-up without inventory: no SCANNER")
	var not_owned := GK3ActionBar.with_inventory_verbs(base, true, false, false)
	_check(not _verbs(not_owned).has("PICKUP"), "close-up of an item not owned: no PICKUP")
	_check(base.size() == 3, "input not modified")

func _test_lsr() -> void:
	var flags := {}
	var get_flag := func(f: String) -> bool: return flags.get(f, false)
	_check(GK3InventoryInspectScreen.lsr_initial_page(get_flag) == 1, "LSR opens at page 1")
	flags["Pisces"] = true
	_check(GK3InventoryInspectScreen.lsr_initial_page(get_flag) == 2, "after Pisces: page 2")
	flags["Libra"] = true
	_check(GK3InventoryInspectScreen.lsr_initial_page(get_flag) == 5, "after Libra: page 5")
	flags.clear()
	var p1 := GK3InventoryInspectScreen.lsr_page_buttons(1, get_flag)
	_check(p1.size() == 2 and p1[0].noun == "LSR_AQUARIUS" and p1[0].texture == "LSR_PG1_AQU_LIT", "Aquarius in progress at start")
	_check(p1[1].texture == "" and p1[1].size == Vector2(307, 178), "Pisces unstarted: invisible, sized")
	flags["Aquarius"] = true
	p1 = GK3InventoryInspectScreen.lsr_page_buttons(1, get_flag)
	_check(p1[0].texture == "LSR_PG1_AQU_FIN" and p1[1].texture == "LSR_PG1_PIS_LIT", "Aquarius done, Pisces lit")
	flags["Taurus"] = true
	var p3 := GK3InventoryInspectScreen.lsr_page_buttons(3, get_flag)
	_check(p3.size() == 3 and p3[0].texture == "LSR_PG3_GEM_LIT" and p3[1].texture == "LSR_PG3_CAN_LIT" and p3[2].texture == "", "page 3 after Taurus")
	flags["Gemini"] = true
	p3 = GK3InventoryInspectScreen.lsr_page_buttons(3, get_flag)
	_check(p3[0].texture == "LSR_PG3_GEM_FIN" and p3[1].texture == "LSR_PG3_CAN_LIT", "Cancer stays lit after Gemini")
	_check(GK3InventoryInspectScreen.lsr_page_buttons(7, get_flag).is_empty(), "no page 7")

func _test_inspect_screen() -> void:
	var screen := GK3InventoryInspectScreen.new()
	root.add_child(screen)
	screen.size = Vector2(640, 480)
	var img := Image.create(200, 100, false, Image.FORMAT_RGB8)
	screen.show_item("dagger", ImageTexture.create_from_image(img), true)
	_check(screen.is_showing() and screen.item == "DAGGER" and screen.from_inventory, "close-up shows")
	_check(screen._closeup.position == Vector2(220, 190), "close-up centered (got %s)" % screen._closeup.position)
	var clicked := []
	screen.clicked.connect(func(n: String) -> void: clicked.append(n))
	screen._closeup.pressed.emit()
	_check(clicked == ["DAGGER"], "clicking the close-up emits the item")
	screen.hide_inspect()
	var flags := { "Pisces": true }
	screen.show_item("LSR", null, true, func(f: String) -> bool: return flags.get(f, false))
	_check(screen.is_lsr() and screen.lsr_page == 2, "LSR opens at the current part")
	_check(screen._lsr_holder.get_child_count() == 2, "page 2 has two stanza buttons")
	screen._closeup.pressed.emit()
	_check(clicked.size() == 1, "LSR page itself isn't clickable")
	screen.turn_lsr_page(-1)
	screen.turn_lsr_page(-1)
	_check(screen.lsr_page == 1, "page turn clamps at 1")
	for i in 10:
		screen.turn_lsr_page(1)
	_check(screen.lsr_page == 6, "page turn clamps at 6")
	screen.free()
