extends Control
class_name GK3ConfirmPopup

# GK3ConfirmPopup — the yes/no message box (gengine ConfirmPopup), configured
# by the shipped MSGBOX.TXT: font, yes/no button art (up/down/hover), nine-slice
# box sprites, background color, minSize and textOffset. The box is minSize.x
# wide; its height is textOffset.y * 2 + the wrapped text + 50 (room for the
# buttons). Yes sits at (43, 15) and No at (109, 15) from the box's bottom-left.
# The screen under it is tinted black at alpha 128.
# Enter = Yes, Esc = No: gengine's addition (it notes the original popup has
# no keyboard shortcuts).
#
# Coordinates are the 640x480 layout; `ui_scale` scales the box.

signal answered(yes: bool)

var texture_loader := Callable()   # (name) -> Texture2D
var font_style := Callable()       # (.FON name) -> { font, size, color } or {}
var ui_scale := 1.0

var config := {}                   # parse() result

var _box: Control
var _label: Label
var _yes: TextureButton
var _no: TextureButton
var _callback := Callable()


# MSGBOX.TXT -> { font, yes: [up, down, hov], no: [...], ul, ur, ll, lr, vert,
#   horiz, background_color, min_size, text_offset }. "key = value" lines,
# ";" comments, keys case-insensitive (gengine IniReader, one pair per line).
static func parse(text: String) -> Dictionary:
	var v := {}
	for raw in text.split("\n"):
		var line := raw.strip_edges()
		if line == "" or line.begins_with(";"):
			continue
		var eq := line.find("=")
		if eq <= 0:
			continue
		v[line.substr(0, eq).strip_edges().to_lower()] = line.substr(eq + 1).strip_edges()
	var color := _numbers(str(v.get("backgroundcolor", "0, 0, 0")))
	var min_size := _numbers(str(v.get("minsize", "200, 50")))
	var offset := _numbers(str(v.get("textoffset", "15, 15")))
	return {
		"font": str(v.get("font", "")),
		"yes": [str(v.get("yesspriteup", "")), str(v.get("yesspritedown", "")), str(v.get("yesspritehov", ""))],
		"no": [str(v.get("nospriteup", "")), str(v.get("nospritedown", "")), str(v.get("nospritehov", ""))],
		"ul": str(v.get("ulcornersprite", "")), "ur": str(v.get("urcornersprite", "")),
		"ll": str(v.get("llcornersprite", "")), "lr": str(v.get("lrcornersprite", "")),
		"vert": str(v.get("vertsprite", "")), "horiz": str(v.get("horizsprite", "")),
		"background_color": Color8(int(color[0]), int(color[1]), int(color[2])) if color.size() >= 3 else Color.BLACK,
		"min_size": Vector2(min_size[0], min_size[1]) if min_size.size() >= 2 else Vector2(200, 50),
		"text_offset": Vector2(offset[0], offset[1]) if offset.size() >= 2 else Vector2(15, 15),
	}

static func _numbers(text: String) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for part in text.split(","):
		out.append(part.strip_edges().to_float())
	return out

# gengine ConfirmPopup::Show: the box grows with the message.
static func box_height(text_offset: Vector2, text_height: float) -> float:
	return text_offset.y * 2.0 + text_height + 50.0


func _init() -> void:
	name = "ConfirmPopup"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var tint := ColorRect.new()
	tint.color = Color(0, 0, 0, 128.0 / 255.0)
	tint.set_anchors_preset(Control.PRESET_FULL_RECT)
	tint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tint)
	_box = Control.new()
	_box.name = "Box"
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.draw.connect(_draw_box)
	add_child(_box)
	_label = Label.new()
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_constant_override("line_spacing", 0)
	_box.add_child(_label)
	_yes = _make_button()
	_yes.pressed.connect(func() -> void: _answer(true))
	_no = _make_button()
	_no.pressed.connect(func() -> void: _answer(false))
	config = parse("")
	resized.connect(_place_box)

func _make_button() -> TextureButton:
	var b := TextureButton.new()
	b.focus_mode = Control.FOCUS_NONE
	_box.add_child(b)
	return b

func set_config_text(text: String) -> void:
	config = parse(text)
	for entry: Array in [[_yes, config.yes], [_no, config.no]]:
		var b: TextureButton = entry[0]
		var art: Array = entry[1]
		b.texture_normal = _tex(art[0])
		b.texture_pressed = _tex(art[1])
		b.texture_hover = _tex(art[2])
		if b.texture_normal == null:
			b.custom_minimum_size = Vector2(50, 22)   # data without the art

var _textures := {}                # name -> Texture2D (the loader makes a new one per call)

func _tex(texture_name: String) -> Texture2D:
	if texture_name == "" or not texture_loader.is_valid():
		return null
	if not _textures.has(texture_name):
		_textures[texture_name] = texture_loader.call(texture_name)
	return _textures[texture_name]

func is_showing() -> bool:
	return visible

# Shows `message`; `callback` (yes: bool) runs after the popup hides.
func show_message(message: String, callback := Callable()) -> void:
	_callback = callback
	_apply_font()
	var min_size: Vector2 = config.min_size
	var offset: Vector2 = config.text_offset
	var text_width := maxf(1.0, min_size.x - offset.x * 2.0)
	_label.text = message
	_label.position = offset
	_label.size = Vector2(text_width, 0)
	_label.custom_minimum_size = Vector2(text_width, 0)
	_box.size = Vector2(min_size.x, maxf(min_size.y, box_height(offset, _text_height(message, text_width))))
	for entry: Array in [[_yes, 43.0], [_no, 109.0]]:
		var b: TextureButton = entry[0]
		var h := b.texture_normal.get_size().y if b.texture_normal != null else b.custom_minimum_size.y
		b.position = Vector2(float(entry[1]), _box.size.y - 15.0 - h)
	visible = true
	_place_box()
	_box.queue_redraw()

func _apply_font() -> void:
	var st: Dictionary = font_style.call(str(config.font)) if font_style.is_valid() else {}
	if st.is_empty():
		return
	_label.add_theme_font_override("font", st.font)
	_label.add_theme_font_size_override("font_size", int(st.size))
	_label.add_theme_color_override("font_color", st.color)

func _text_height(message: String, width: float) -> float:
	var font: Font = _label.get_theme_font("font")
	var font_size := _label.get_theme_font_size("font_size")
	if font == null:
		return 16.0
	return font.get_multiline_string_size(message, HORIZONTAL_ALIGNMENT_LEFT, width, font_size, -1,
		TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE).y

func _answer(yes: bool) -> void:
	if not visible:
		return
	visible = false
	var callback := _callback
	_callback = Callable()
	answered.emit(yes)
	if callback.is_valid():
		callback.call(yes)

func _place_box() -> void:
	_box.scale = Vector2(ui_scale, ui_scale)
	var view := size if size != Vector2.ZERO else Vector2(640, 480)
	_box.position = ((view - _box.size * ui_scale) * 0.5).floor()

# gengine UINineSlice: center color, tiled sides between the corners, corners.
func _draw_box() -> void:
	var r := Rect2(Vector2.ZERO, _box.size)
	_box.draw_rect(r, config.background_color)
	var ul := _tex(str(config.ul))
	var ur := _tex(str(config.ur))
	var ll := _tex(str(config.ll))
	var lr := _tex(str(config.lr))
	var horiz := _tex(str(config.horiz))
	var vert := _tex(str(config.vert))
	var c := ul.get_size() if ul != null else Vector2.ZERO
	if horiz != null:
		var h := horiz.get_size().y
		_box.draw_texture_rect(horiz, Rect2(c.x, 0, r.size.x - c.x * 2.0, h), true)
		_box.draw_texture_rect(horiz, Rect2(c.x, r.size.y - h, r.size.x - c.x * 2.0, h), true)
	if vert != null:
		var w := vert.get_size().x
		_box.draw_texture_rect(vert, Rect2(0, c.y, w, r.size.y - c.y * 2.0), true)
		_box.draw_texture_rect(vert, Rect2(r.size.x - w, c.y, w, r.size.y - c.y * 2.0), true)
	if ul != null:
		_box.draw_texture(ul, Vector2.ZERO)
	if ur != null:
		_box.draw_texture(ur, Vector2(r.size.x - ur.get_size().x, 0))
	if ll != null:
		_box.draw_texture(ll, Vector2(0, r.size.y - ll.get_size().y))
	if lr != null:
		_box.draw_texture(lr, r.size - lr.get_size())

func _input(event: InputEvent) -> void:
	if not visible:
		return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if key.physical_keycode in [KEY_ENTER, KEY_KP_ENTER]:
		_answer(true)
		get_viewport().set_input_as_handled()
	elif key.physical_keycode == KEY_ESCAPE:
		_answer(false)
		get_viewport().set_input_as_handled()
