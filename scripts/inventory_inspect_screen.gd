extends Control
class_name GK3InventoryInspectScreen

# GK3InventoryInspectScreen — an inventory item's close-up (gengine
# InventoryInspectScreen). A black screen with the <prefix>6 texture centered
# and EXITN at the bottom-left (Esc). Clicking the picture emits clicked(item),
# and the interpreter shows the item's action bar with PICKUP / INSPECT_UNDO.
#
# The Le Serpent Rouge book ("LSR") is special. It shows LSR_PG<n>_BASE with one
# clickable stanza per zodiac section, and each stanza is hidden, lit (in
# progress) or finished according to the zodiac flags. Its nouns are
# LSR_<SIGN>. TurnLSRPageLeft/Right flip between pages 1-6.

signal clicked(noun: String)
signal closed

const LAYOUT_SIZE := Vector2(640, 480)
const LSR_ITEM := "LSR"
const LSR_PAGES := 6

var texture_loader := Callable()   # Callable(name) -> Texture2D
var can_exit := Callable()         # Callable() -> bool

var item := ""
var from_inventory := false        # gengine mInspectingItemFromInventory
var lsr_page := 1

var _canvas: Control
var _closeup: TextureButton
var _lsr_holder: Control
var _exit: TextureButton
var _get_flag := Callable()


func _init() -> void:
	name = "InventoryInspectScreen"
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
	_closeup = TextureButton.new()
	_closeup.pressed.connect(func() -> void:
		if not is_lsr():
			clicked.emit(item))
	_canvas.add_child(_closeup)
	_lsr_holder = Control.new()
	_lsr_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_closeup.add_child(_lsr_holder)
	_exit = TextureButton.new()
	_exit.pressed.connect(hide_inspect)
	_canvas.add_child(_exit)
	resized.connect(_layout_canvas)


func is_showing() -> bool:
	return visible

func is_lsr() -> bool:
	return item.to_upper() == LSR_ITEM

# `closeup_texture`: the item's <prefix>6 texture (ignored for LSR).
# `get_flag`: Callable(flag) -> bool, for the LSR stanza states.
func show_item(item_name: String, closeup_texture: Texture2D, in_inventory: bool, get_flag := Callable()) -> void:
	item = item_name.to_upper()
	from_inventory = in_inventory
	_get_flag = get_flag
	_exit.texture_normal = _tex("EXITN")
	_exit.texture_pressed = _tex("EXITD")
	_exit.texture_hover = _tex("EXITHOV")
	_exit.texture_disabled = _tex("EXITDIS")
	_exit.tooltip_text = "Exit close-up"
	if _exit.texture_normal == null:
		_exit.custom_minimum_size = Vector2(40, 24)
	if is_lsr():
		lsr_page = lsr_initial_page(_flag)
		_init_lsr()
	else:
		_set_closeup(closeup_texture)
		_clear_lsr()
	visible = true
	_layout_canvas()

func hide_inspect() -> void:
	if not visible:
		return
	visible = false
	closed.emit()

func turn_lsr_page(direction: int) -> void:
	if not is_lsr():
		return
	lsr_page = clampi(lsr_page + direction, 1, LSR_PAGES)
	_init_lsr()
	_layout_canvas()

# gengine InventoryInspectScreen::Show: the book opens at the current part.
static func lsr_initial_page(get_flag: Callable) -> int:
	for entry: Array in [["Ophiuchus", 6], ["Libra", 5], ["Leo", 4], ["Taurus", 3], ["Pisces", 2]]:
		if bool(get_flag.call(entry[0])):
			return entry[1]
	return 1

# gengine InventoryInspectScreen::InitLSR: the stanza buttons for a page, as
# { noun, pos (offset of the button's bottom-left from the page's bottom-left,
# y up), size (used when there's no texture), texture ("" = invisible) }.
static func lsr_page_buttons(page: int, get_flag: Callable) -> Array:
	var f := func(flag: String) -> bool: return bool(get_flag.call(flag))
	# State helper: "" unstarted, LIT in progress, FIN finished.
	var state := func(started: bool, in_progress: bool, prefix: String) -> String:
		if not started:
			return ""
		return prefix + ("_LIT" if in_progress else "_FIN")
	var out := []
	match page:
		1:
			var aqu: bool = f.call("Aquarius")
			var pis: bool = f.call("Pisces")
			out.append({ "noun": "LSR_AQUARIUS", "pos": Vector2(150, 188), "size": Vector2.ZERO, "texture": "LSR_PG1_AQU_FIN" if aqu else "LSR_PG1_AQU_LIT" })
			out.append({ "noun": "LSR_PISCES", "pos": Vector2(150, 12), "size": Vector2(307, 178), "texture": state.call(aqu, not pis, "LSR_PG1_PIS") })
		2:
			var pis: bool = f.call("Pisces")
			var ari: bool = f.call("Aries")
			var tau: bool = f.call("Taurus")
			out.append({ "noun": "LSR_ARIES", "pos": Vector2(165, 217), "size": Vector2(294, 172), "texture": state.call(pis, not ari, "LSR_PG2_ARI") })
			out.append({ "noun": "LSR_TAURUS", "pos": Vector2(156, 23), "size": Vector2(308, 183), "texture": state.call(ari, not tau, "LSR_PG2_TAU") })
		3:
			var tau: bool = f.call("Taurus")
			var gem: bool = f.call("Gemini")
			var can: bool = f.call("Cancer")
			var leo: bool = f.call("Leo")
			out.append({ "noun": "LSR_GEMINI", "pos": Vector2(170, 162), "size": Vector2(299, 232), "texture": state.call(tau, not gem, "LSR_PG3_GEM") })
			# Cancer shows "in progress" while Gemini is in progress too.
			out.append({ "noun": "LSR_CANCER", "pos": Vector2(170, 163), "size": Vector2(299, 97), "texture": state.call(tau, (tau and not gem) or (gem and not can), "LSR_PG3_CAN") })
			# Leo: gengine's in-progress test is (Cancer && !Leo), else finished.
			out.append({ "noun": "LSR_LEO", "pos": Vector2(154, 14), "size": Vector2(311, 149), "texture": "" if not gem else ("LSR_PG3_LEO_LIT" if can and not leo else "LSR_PG3_LEO_FIN") })
		4:
			var leo: bool = f.call("Leo")
			var vir: bool = f.call("Virgo")
			var lib: bool = f.call("Libra")
			out.append({ "noun": "LSR_VIRGO", "pos": Vector2(170, 219), "size": Vector2(292, 176), "texture": state.call(leo, not vir, "LSR_PG4_VIR") })
			out.append({ "noun": "LSR_LIBRA", "pos": Vector2(155, 10), "size": Vector2(309, 209), "texture": state.call(vir, not lib, "LSR_PG4_LIB") })
		5:
			var lib: bool = f.call("Libra")
			var sco: bool = f.call("Scorpio")
			var oph: bool = f.call("Ophiuchus")
			out.append({ "noun": "LSR_SCORPIO", "pos": Vector2(172, 204), "size": Vector2(294, 191), "texture": state.call(lib, not sco, "LSR_PG5_SCO") })
			out.append({ "noun": "LSR_OPHIUCHUS", "pos": Vector2(155, 12), "size": Vector2(312, 190), "texture": state.call(sco, not oph, "LSR_PG5_OPH") })
		6:
			var oph: bool = f.call("Ophiuchus")
			var sag: bool = f.call("Sagittarius")
			var cap: bool = f.call("Capricorn")
			out.append({ "noun": "LSR_SAGITTARIUS", "pos": Vector2(149, 232), "size": Vector2(323, 166), "texture": state.call(oph, not sag, "LSR_PG6_SAG") })
			out.append({ "noun": "LSR_CAPRICORN", "pos": Vector2(135, 12), "size": Vector2(340, 221), "texture": state.call(sag, not cap, "LSR_PG6_CAP") })
	return out


func _flag(flag_name: String) -> bool:
	return bool(_get_flag.call(flag_name)) if _get_flag.is_valid() else false

func _tex(texture_name: String) -> Texture2D:
	return texture_loader.call(texture_name) if texture_loader.is_valid() and texture_name != "" else null

func _set_closeup(texture: Texture2D) -> void:
	_closeup.texture_normal = texture
	_closeup.ignore_texture_size = texture == null
	_closeup.size = texture.get_size() if texture != null else Vector2(320, 240)
	_closeup.tooltip_text = item.capitalize()

func _clear_lsr() -> void:
	for child in _lsr_holder.get_children():
		child.queue_free()

func _init_lsr() -> void:
	_set_closeup(_tex("LSR_PG%d_BASE" % lsr_page))
	_closeup.tooltip_text = ""
	_clear_lsr()
	var page_size := _closeup.size
	for b: Dictionary in lsr_page_buttons(lsr_page, _flag):
		var button := TextureButton.new()
		var tex := _tex(str(b.texture))
		button.texture_normal = tex
		var button_size: Vector2 = tex.get_size() if tex != null else b.size
		button.ignore_texture_size = true
		button.stretch_mode = TextureButton.STRETCH_SCALE
		button.size = button_size
		var pos: Vector2 = b.pos
		button.position = Vector2(pos.x, page_size.y - pos.y - button_size.y)
		var noun := str(b.noun)
		button.pressed.connect(func() -> void: clicked.emit(noun))
		_lsr_holder.add_child(button)

func _layout_canvas() -> void:
	var view := size if size != Vector2.ZERO else LAYOUT_SIZE
	var scale_factor := maxf(1.0, minf(view.x / LAYOUT_SIZE.x, view.y / LAYOUT_SIZE.y))
	_canvas.scale = Vector2(scale_factor, scale_factor)
	_canvas.size = view / scale_factor
	_closeup.position = ((_canvas.size - _closeup.size) * 0.5).floor()
	var exit_size := _exit.texture_normal.get_size() if _exit.texture_normal != null else _exit.custom_minimum_size
	_exit.position = Vector2(10, _canvas.size.y - 10 - exit_size.y)

func _unhandled_key_input(event: InputEvent) -> void:
	if not visible or not event.is_pressed() or (event as InputEventKey).physical_keycode != KEY_ESCAPE:
		return
	if can_exit.is_valid() and not bool(can_exit.call()):
		return
	get_viewport().set_input_as_handled()
	hide_inspect()
