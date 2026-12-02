extends Control
class_name GK3FingerprintScreen

# GK3FingerprintScreen — the fingerprint kit (gengine FingerprintScreen; Sheep
# ShowFingerprintInterface(noun)).
#
# FP_BASE shows the kit on the left and the object on the right. To lift a print:
#   1. Pick up the brush.
#   2. Dip it in the dust.
#   3. Hold the mouse button and scrub over the object until a print shows
#      (alpha += mouse movement * dt * 0.2). Fully uncovered plays its VO.
#   4. Pick up the tape and click the print.
#   5. Put the tape on the card (the cloth area). That grants the print's
#      inventory item, flag and score, and plays the object's "collected" VO in
#      order. With every print collected, the screen closes.
# Objects without prints play a "no prints" line after scrubbing 800 px, then close.
#
# OBJECTS is gengine's reconstruction of GK3's table (FingerprintScreen
# constructor). GK3.exe has these strings but builds the table in code, so it
# can't be read from the exe like the score table; see CLAUDE.md. Positions are
# gengine's: offsets from the right panel's bottom-left (prints), or anchored
# Left/Center inside the panel (object image).

signal closed

const LAYOUT_SIZE := Vector2(640, 480)
const MAX_PRINTS := 3
const NO_PRINT_DISTANCE := 800.0
const ALREADY_COLLECTED_PLATE := "2FL8S27SG1"

enum CursorState { NORMAL, BRUSH, DUSTED_BRUSH, TAPE, TAPE_WITH_PRINT }
const CURSORS := {
	CursorState.NORMAL: "",
	CursorState.BRUSH: "C_FPBRUSH",
	CursorState.DUSTED_BRUSH: "C_FPBRUSH_WDUST",
	CursorState.TAPE: "C_FPTAPE_NOFP",
	CursorState.TAPE_WITH_PRINT: "C_FPTAPE_FP",
}

# Panel rect inside FP_BASE (gengine: top-right anchored at (-2, -2), 249x476).
const PANEL := Rect2(389, 2, 249, 476)

static func _print(texture: String, pos: Vector2, uncover := "", item := "", flag := "", score := "", flag_grace := "", custom := "") -> Dictionary:
	return { "texture": texture, "pos": pos, "uncover": uncover, "item": item, "flag": flag, "flag_grace": flag_grace, "score": score, "custom": custom }

# noun (or noun_<timeblock>) -> object. anchor "left" (default) or "center";
# offset = gengine anchoredPosition (y up).
static var OBJECTS := {
	"HBHG_BOOK": { "texture": "FP_HOLYGBOOK.BMP", "no_print": "10LCQ59291" },
	"HAND_MIRROR": { "texture": "FP_LHOMIR.BMP", "anchor": "center",
		"prints": [_print("FP_LHOMIR_P1.BMP", Vector2(159, 134), "2O8A805PF1", "HOWARDS_FINGERPRINT", "GotMirrorHowardPrint", "e_210a_r31_fingerprint_kit_mirror")] },
	"GUN_IN_CASE": { "texture": "FP_COLT45.BMP", "offset": Vector2(0, 12), "collect": ["0A89N052H2"],
		"prints": [_print("FP_COLT45_P1.BMP", Vector2(65, 279), "0J8ES05291", "BUTHANES_FINGERPRINT", "GotGunButhanePrint", "e_210a_r29_fingerprint_kit_on_gun")] },
	"CIG_PACK_IN_DRAWER": { "texture": "FP_CIGS.BMP", "collect": ["0A89N052H2"],
		"prints": [_print("FP_CIGS_P1.BMP", Vector2(101, 201), "0D83M05ML1", "ABBE_FINGERPRINT", "GotCigPackAbbePrint", "e_210a_fingerprint_kit_cigarette_pack")] },
	"SUITCASE": { "texture": "FP_SUITCA.BMP", "offset": Vector2(0, -8), "collect": ["0A89N052H2"],
		"prints": [_print("FP_SUITCA_P1.BMP", Vector2(111, 370), "0A89N052H1", "BUCHELLIS_FINGERPRINT", "GotSuitcaseBuchelliPrint", "e_210a_r21_fingerprint_kit_suitcase")] },
	"JESUS_PICTURE": { "texture": "FP_JESUS.BMP", "no_print": "0K86F05PF1" },
	"BOOK_IN_DRAWER": { "texture": "FP_BOOKIMMORTALS.BMP",
		"prints": [_print("FP_BOOKIMMORTALS_P1.BMP", Vector2(113, 144), "08BBY59411", "MONTREAUX_FINGERPRINT", "GotImmortalsMontreauxPrint", "e_212p_cs2_fingerprint_kit_immortals_book")] },
	"DIRTY_GLASS_WILKES": { "texture": "FP_OCTSHOT.BMP", "anchor": "center", "offset": Vector2(0, 8),
		"prints": [_print("FP_OCTSHOT_P1.BMP", Vector2(81, 214), "0A89N052H2", "WILKES_FINGERPRINT", "", "e_202p_lby_fingerprint_kit_wilke_glass", "", "wilkes_glass")] },
	"DIRTY_GLASS_BUCHELLI": { "texture": "FP_SQRSHOT.BMP", "anchor": "center",
		"prints": [_print("FP_SQRSHOT_P1.BMP", Vector2(150, 202), "0A89N052H2", "BUCHELLIS_FINGERPRINT", "", "", "", "buchelli_glass")] },
	"POP_BOTTLE": { "texture": "FP_SODA.BMP", "anchor": "center",
		"prints": [_print("FP_SODA_P1.BMP", Vector2(147, 150), "", "", "GotPMoselyPrint", "e_202p_r25_fingerprint_kit_soda_bottle")] },
	"LSR_ENVELOPE_INV": { "texture": "FP_LSRENV.BMP",
		"prints": [_print("FP_LSRENV_P1.BMP", Vector2(178, 305), "10LEM59291", "ESTELLES_FINGERPRINT_LSR", "GotLEstellePrint", "e_205p_inventory_fingerprint_kit_envelope")] },
	"DIRTY_WINE_GLASS_BUCHELLI": { "texture": "FP_BUCHGLASS.BMP", "collect": ["1077H59291"],
		"prints": [_print("FP_BUCHGLASS_P1.BMP", Vector2(82, 149), "", "BUCHELLIS_FINGERPRINT", "GotWineBuchelliPrint", "")] },
	"GLASS": { "texture": "FP_GLASS.BMP", "no_print": "1EPXH59291" },
	"BLOODLINE_MANUSCRIPT_202A": { "texture": "FP_BLOMAN.BMP", "collect": ["1037H59291"],
		"prints": [_print("FP_BLOMAN_P6.BMP", Vector2(206, 301), "", "LARRYS_FINGERPRINT", "GotMLarryPrint", "e_302a_inventory_fingerprint_kit_manuscript")] },
	"BLOODLINE_MANUSCRIPT_312P": { "texture": "FP_BLOMAN.BMP", "collect": ["1077H59292", "1077H59293", "1077H59294"],
		"prints": [
			_print("FP_BLOMAN_P1.BMP", Vector2(200, 243), "1EP02593L1", "UNKNOWN_PRINT_1", "GotMMoselyPrint", "e_312p_bmb_fingerprint_kit_manuscript1"),
			_print("FP_BLOMAN_P2.BMP", Vector2(205, 98), "1077H59291", "UNKNOWN_PRINT_2", "GotMButhanePrint", "e_312p_bmb_fingerprint_kit_manuscript2"),
			_print("FP_BLOMAN_P3.BMP", Vector2(199, 344), "1077H59291", "UNKNOWN_PRINT_3", "GotMBuchelliPrint", "e_312p_bmb_fingerprint_kit_manuscript3"),
		] },
	"WATER_BOTTLE_ON_MOPED": { "texture": "FP_WATBTL.BMP", "anchor": "center", "collect": ["0A89N052H2"],
		"prints": [_print("FP_WATBTL_P1.BMP", Vector2(132, 278), "", "ESTELLES_FINGERPRINT", "GotWaterBottleEstellePrint", "e_303p_wod_fingerprint_kit_water_bottle", "GotWaterBottleEstellePrintGrace")] },
}

# Game hooks (set by the interpreter; tests use fakes).
var image_loader := Callable()      # (name) -> Image
var run_dialogue := Callable()      # (plate, lines, done: Callable)
var show_topic_bar := Callable()    # (noun, on_choice: Callable(verb))
var set_cursor := Callable()        # (cursor name, "" = default)
var get_flag := Callable()          # (name) -> bool
var set_flag := Callable()          # (name)
var change_score := Callable()      # (label)
var add_item := Callable()          # (item)
var get_var := Callable()           # (name) -> int
var set_var := Callable()           # (name, value)
var ego_name := Callable()          # () -> String
var can_exit := Callable()          # () -> bool

var object: Dictionary = {}
var cursor_state := CursorState.NORMAL
var prints: Array = []              # [{ alpha, collected, rect (canvas) }]
var collected_count := 0
var tape_print := -1
var distance_dusted := 0.0

var _canvas: Control
var _base: TextureRect
var _brush: TextureButton
var _object_image: TextureRect
var _print_nodes: Array[TextureButton] = []
var _exit: TextureButton
var _last_mouse := Vector2.ZERO


func _init() -> void:
	name = "FingerprintScreen"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var black := ColorRect.new()
	black.color = Color.BLACK
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(black)
	_canvas = Control.new()
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_canvas)
	_base = TextureRect.new()
	_base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.add_child(_base)
	# Click areas over FP_BASE (gengine bottom-left anchored rects, converted).
	_area(Rect2(149, 229, 127, 108), on_dust_pressed)
	_area(Rect2(278, 223, 106, 154), on_tape_pressed)
	_area(Rect2(0, 226, 140, 160), on_cloth_pressed)
	_area(PANEL, on_panel_pressed)
	_object_image = TextureRect.new()
	_object_image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.add_child(_object_image)
	for i in MAX_PRINTS:
		var p := TextureButton.new()
		p.ignore_texture_size = true
		p.stretch_mode = TextureButton.STRETCH_SCALE
		p.focus_mode = Control.FOCUS_NONE
		var index := i
		p.pressed.connect(func() -> void: on_print_pressed(index))
		_canvas.add_child(p)
		_print_nodes.append(p)
	_brush = TextureButton.new()
	_brush.focus_mode = Control.FOCUS_NONE
	_brush.pressed.connect(on_brush_pressed)
	_canvas.add_child(_brush)
	_exit = TextureButton.new()
	_exit.focus_mode = Control.FOCUS_NONE
	_exit.pressed.connect(hide_screen)
	_canvas.add_child(_exit)
	resized.connect(_layout)

func _area(rect: Rect2, callback: Callable) -> void:
	var b := Button.new()
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	b.position = rect.position
	b.size = rect.size
	b.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	b.add_theme_stylebox_override("hover", StyleBoxEmpty.new())
	b.add_theme_stylebox_override("pressed", StyleBoxEmpty.new())
	b.pressed.connect(callback)
	_canvas.add_child(b)

func is_showing() -> bool:
	return visible

# The object for a noun: its own entry, or <noun>_<timeblock> (gengine Show).
static func find_object(noun: String, timeblock: String) -> Dictionary:
	var key := noun.to_upper()
	if OBJECTS.has(key):
		return OBJECTS[key]
	return OBJECTS.get(key + "_" + timeblock.to_upper(), {})

func show_object(noun: String, timeblock: String) -> void:
	object = find_object(noun, timeblock)
	if object.is_empty():
		push_warning("ShowFingerprintInterface: no fingerprint object for %s" % noun)
	_base.texture = _tex("FP_BASE.BMP")
	_brush.texture_normal = _tex("FP_BRUSH.BMP")
	_exit.texture_normal = _tex("EXITN.BMP")
	_exit.texture_pressed = _tex("EXITD.BMP")
	_exit.texture_hover = _tex("EXITHOV.BMP")
	_exit.texture_disabled = _tex("EXITDIS.BMP")
	if _exit.texture_normal == null:
		_exit.custom_minimum_size = Vector2(40, 24)
	_object_image.texture = _tex(str(object.get("texture", ""))) if not object.is_empty() else null
	prints.clear()
	collected_count = 0
	var list: Array = object.get("prints", [])
	for i in MAX_PRINTS:
		var node := _print_nodes[i]
		node.visible = i < list.size()
		if i >= list.size():
			continue
		var fp: Dictionary = list[i]
		node.texture_normal = _tex(str(fp.texture), true)
		node.modulate = Color(1, 1, 1, 0)
		var collected := _flag(str(fp.flag)) or _flag(str(fp.flag_grace))
		if collected:
			collected_count += 1
		prints.append({ "alpha": 0.0, "collected": collected, "rect": Rect2() })
	put_down_brush()
	distance_dusted = 0.0
	tape_print = -1
	visible = true
	_layout()

func hide_screen() -> void:
	if not visible:
		return
	visible = false
	_set_cursor_state(CursorState.NORMAL)
	closed.emit()


# ---- State machine (gengine On*Pressed) ----

func pick_up_brush() -> void:
	_set_cursor_state(CursorState.BRUSH)
	_brush.visible = false

func put_down_brush() -> void:
	_set_cursor_state(CursorState.NORMAL)
	_brush.visible = true

func on_background_pressed() -> void:
	if cursor_state == CursorState.BRUSH or cursor_state == CursorState.DUSTED_BRUSH:
		put_down_brush()

func on_brush_pressed() -> void:
	if cursor_state == CursorState.NORMAL:
		pick_up_brush()
	elif cursor_state == CursorState.BRUSH or cursor_state == CursorState.DUSTED_BRUSH:
		put_down_brush()

func on_dust_pressed() -> void:
	if cursor_state == CursorState.BRUSH:
		_set_cursor_state(CursorState.DUSTED_BRUSH)

func on_tape_pressed() -> void:
	match cursor_state:
		CursorState.NORMAL:
			_set_cursor_state(CursorState.TAPE)
		CursorState.TAPE:
			_set_cursor_state(CursorState.NORMAL)
		CursorState.BRUSH, CursorState.DUSTED_BRUSH:
			put_down_brush()

func on_panel_pressed() -> void:
	if cursor_state == CursorState.BRUSH:
		put_down_brush()

func on_print_pressed(index: int) -> void:
	if index >= prints.size() or float(prints[index].alpha) < 1.0:
		return
	if cursor_state == CursorState.BRUSH:
		put_down_brush()
	elif cursor_state == CursorState.TAPE:
		_set_cursor_state(CursorState.TAPE_WITH_PRINT)
		tape_print = index

# The tape (with a print) goes on the card.
func on_cloth_pressed() -> void:
	if cursor_state == CursorState.TAPE_WITH_PRINT:
		if bool(prints[tape_print].collected):
			_dialogue(ALREADY_COLLECTED_PLATE, 1, Callable())
			_set_cursor_state(CursorState.NORMAL)
			return
		prints[tape_print].collected = true
		collected_count += 1
		var fp: Dictionary = object.prints[tape_print]
		match str(fp.custom):
			"wilkes_glass":
				_collect_dirty_glass(true)
				return
			"buchelli_glass":
				_collect_dirty_glass(false)
				return
		_grant(fp)
		var index := tape_print
		var vo := collected_count - 1
		var collect: Array = object.get("collect", [])
		if vo < collect.size():
			_dialogue(str(collect[vo]), 1, func() -> void: _on_collected(index))
		else:
			_on_collected(index)
	elif cursor_state == CursorState.BRUSH or cursor_state == CursorState.DUSTED_BRUSH:
		put_down_brush()

func _on_collected(_index: int) -> void:
	for p: Dictionary in prints:
		if not bool(p.collected):
			_set_cursor_state(CursorState.NORMAL)
			return
	hide_screen()

func _grant(fp: Dictionary) -> void:
	if str(fp.item) != "" and add_item.is_valid():
		add_item.call(str(fp.item))
	var flag := str(fp.flag)
	if str(_call(ego_name, [], "")).to_upper() == "GRACE" and str(fp.flag_grace) != "":
		flag = str(fp.flag_grace)
	if flag != "" and set_flag.is_valid():
		set_flag.call(flag)
	if str(fp.score) != "" and change_score.is_valid():
		change_score.call(str(fp.score))

# Scrubbing with the dusted brush (call while the mouse button is held).
# `pos`: pointer in canvas coordinates; `moved`: pointer travel this frame in
# canvas pixels (gengine uses window pixels).
func dust(pos: Vector2, moved: float, delta: float) -> void:
	if object.is_empty() or cursor_state != CursorState.DUSTED_BRUSH:
		return
	var list: Array = object.get("prints", [])
	if list.is_empty():
		if PANEL.has_point(pos) and distance_dusted < NO_PRINT_DISTANCE:
			distance_dusted += moved
			if distance_dusted > NO_PRINT_DISTANCE:
				_dialogue(str(object.get("no_print", "")), 1, hide_screen)
		return
	for i in prints.size():
		if not (prints[i].rect as Rect2).has_point(pos):
			continue
		var before := float(prints[i].alpha)
		var alpha := clampf(before + moved * delta * 0.2, 0.0, 1.0)
		prints[i].alpha = alpha
		_print_nodes[i].modulate = Color(1, 1, 1, alpha)
		if before < 1.0 and alpha >= 1.0 and str(list[i].uncover) != "":
			_dialogue(str(list[i].uncover), 1, Callable())

# gengine OnCollectWilkesDirtyGlass / OnCollectBuchelliDirtyGlass. Game variable
# DirtyGlassPrint: 0 none, 1 Buchelli, 2 Wilkes, 3 Buchelli labeled Wilkes,
# 4 Wilkes labeled Buchelli, 5 both.
func _collect_dirty_glass(wilkes: bool) -> void:
	_set_cursor_state(CursorState.NORMAL)
	var me := 2 if wilkes else 1
	var mislabeled_me := 4 if wilkes else 3          # this print, under the other name
	var other_mislabeled := 3 if wilkes else 4       # the other glass mislabeled earlier
	var other_correct := 1 if wilkes else 2
	var fp: Dictionary = OBJECTS["DIRTY_GLASS_WILKES" if wilkes else "DIRTY_GLASS_BUCHELLI"].prints[0]
	var mislabeled_item := "WILKES_FINGERPRINT_LABELED_BUCHELLI" if wilkes else "BUCHELLIS_FINGERPRINT_LABELED_WILKES"
	var state := int(_call(get_var, ["DirtyGlassPrint"], 0))
	if _flag("GotSuitcaseBuchelliPrint"):
		_set_var("DirtyGlassPrint", me if state == 0 else 5)
		if wilkes:
			_dialogue("1EK4259NS1", 1, func() -> void:
				_grant(fp)
				hide_screen())
		else:
			_dialogue("1EK0259NS1", 1, hide_screen)
		return
	if state == 0:
		_dialogue("1EK0259291", 1, func() -> void:
			if not show_topic_bar.is_valid():
				hide_screen()
				return
			show_topic_bar.call("Crow" if wilkes else "Dagger", func(verb: String) -> void:
				if verb.to_upper() == ("T_WILKES" if wilkes else "T_BUCHELLI"):
					_set_var("DirtyGlassPrint", me)
					_grant(fp)
				else:
					_set_var("DirtyGlassPrint", mislabeled_me)
					if add_item.is_valid():
						add_item.call(mislabeled_item)
				_dialogue("1EK0259292", 1, hide_screen)))
	elif state == other_correct:
		_set_var("DirtyGlassPrint", 5)
		_grant(fp)
		hide_screen()
	elif state == other_mislabeled:
		_set_var("DirtyGlassPrint", 5)
		if add_item.is_valid():
			add_item.call(mislabeled_item)
		hide_screen()


func _set_cursor_state(state: int) -> void:
	cursor_state = state
	if set_cursor.is_valid():
		set_cursor.call(CURSORS.get(state, ""))

func _dialogue(plate: String, lines: int, done: Callable) -> void:
	if plate != "" and run_dialogue.is_valid():
		run_dialogue.call(plate, lines, done)
	elif done.is_valid():
		done.call()

func _flag(flag_name: String) -> bool:
	return flag_name != "" and bool(_call(get_flag, [flag_name], false))

func _set_var(var_name: String, value: int) -> void:
	if set_var.is_valid():
		set_var.call(var_name, value)

static func _call(c: Callable, args: Array, fallback: Variant) -> Variant:
	return c.callv(args) if c.is_valid() else fallback

# Print textures use black as the transparent color (gengine SetTransparentColor).
func _tex(texture_name: String, black_transparent := false) -> Texture2D:
	if texture_name == "" or not image_loader.is_valid():
		return null
	var image: Image = image_loader.call(texture_name)
	if image == null:
		return null
	if black_transparent:
		image = image.duplicate()
		image.convert(Image.FORMAT_RGBA8)
		for y in image.get_height():
			for x in image.get_width():
				var c := image.get_pixel(x, y)
				if c.r8 == 0 and c.g8 == 0 and c.b8 == 0:
					image.set_pixel(x, y, Color(0, 0, 0, 0))
	return ImageTexture.create_from_image(image)

func _size(t: Texture2D, fallback: Vector2) -> Vector2:
	return t.get_size() if t != null else fallback

func _layout() -> void:
	var view := size if size != Vector2.ZERO else LAYOUT_SIZE
	var scale_factor := maxf(1.0, minf(view.x / LAYOUT_SIZE.x, view.y / LAYOUT_SIZE.y))
	_canvas.scale = Vector2(scale_factor, scale_factor)
	_canvas.position = ((view - LAYOUT_SIZE * scale_factor) * 0.5).floor()
	_canvas.size = LAYOUT_SIZE
	_base.position = Vector2.ZERO
	_base.size = LAYOUT_SIZE
	var brush_size := _size(_brush.texture_normal, Vector2(171, 45))
	_brush.position = Vector2(128, LAYOUT_SIZE.y - 90 - brush_size.y)
	_brush.size = brush_size
	var exit_size := _size(_exit.texture_normal, _exit.custom_minimum_size)
	_exit.position = Vector2(5, LAYOUT_SIZE.y - 9 - exit_size.y)
	# Object image: anchored Left (pivot left-middle) or Center inside the panel.
	var obj_size := _size(_object_image.texture, Vector2.ZERO)
	var offset: Vector2 = object.get("offset", Vector2.ZERO)
	var center_y := PANEL.position.y + PANEL.size.y * 0.5 - offset.y
	var x := PANEL.position.x + offset.x
	if str(object.get("anchor", "left")) == "center":
		x = PANEL.position.x + PANEL.size.x * 0.5 - obj_size.x * 0.5 + offset.x
	_object_image.position = Vector2(x, center_y - obj_size.y * 0.5)
	_object_image.size = obj_size
	# Prints: from the panel's bottom-left corner.
	var list: Array = object.get("prints", [])
	for i in prints.size():
		var node := _print_nodes[i]
		var s := _size(node.texture_normal, Vector2(24, 24))
		var p: Vector2 = list[i].pos
		node.position = Vector2(PANEL.position.x + p.x, PANEL.position.y + PANEL.size.y - p.y - s.y)
		node.size = s
		prints[i].rect = Rect2(node.position, s)

func _gui_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
		on_background_pressed()

func _process(delta: float) -> void:
	if not visible:
		return
	var mouse := _canvas.get_local_mouse_position()
	if cursor_state == CursorState.DUSTED_BRUSH and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		dust(mouse, mouse.distance_to(_last_mouse), delta)
	_last_mouse = mouse

func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not event.is_pressed() or (event as InputEventKey).physical_keycode != KEY_ESCAPE:
		return
	if can_exit.is_valid() and not bool(can_exit.call()):
		return
	get_viewport().set_input_as_handled()
	hide_screen()
