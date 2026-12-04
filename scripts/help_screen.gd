extends Control
class_name GK3HelpScreen

# GK3HelpScreen — the game help pages (gengine HelpScreen), from the shipped
# HELPSCREEN.TXT. That file names the box art (corner/side/top sprites, back
# color and alpha), the fonts (TitleFont, KeyFont, UseFont) and the page count.
# Each page has a size, a title, next/prev/exit button positions and a list of
# sections. Each section is placed at Pos and holds one of:
#   KeyCode = UIKeyType_<action>  the key bound to that action (key_names)
#   UseText = <text>              wrapped at Width
#   Sprite  = <bitmap>
# The box is centered over a half-transparent black screen (gengine canvas
# color 0,0,0,128). Opened from the option bar's help button, F1, or the
# option bar's "Keyboard Controls" button; Esc or Exit closes it.

signal closed

# The keys bound in this port, by HELPSCREEN.TXT action (gengine
# HelpScreen::ActionIdToKey lists the original ones). Actions without a key here
# show no key label.
const KEY_NAMES := {
	"uikeytype_help": "F1",
	"uikeytype_inventory": "I",
	"uikeytype_quicksave": "F5",
	"uikeytype_quickload": "F6",
	"uikeytype_back": "Escape",
	"uikeytype_forwardcamera": "W",
	"uikeytype_backwardcamera": "S",
	"uikeytype_leftcamera": "A",
	"uikeytype_rightcamera": "D",
	"uikeytype_fastcameramod": "Shift",
}

var texture_loader := Callable()   # (name) -> Texture2D
var font_loader := Callable()      # (.FON name) -> Font or null
var text_lookup := Callable()      # (ESTRINGS key) -> String
var key_names: Dictionary = KEY_NAMES
var ui_scale := 1.0

var config := {}                   # parse() result
var page_index := 0

var _box: Control
var _title: Label
var _prev: TextureButton
var _next: TextureButton
var _exit: TextureButton
var _content: Control


# HELPSCREEN.TXT -> { alpha, back_color, title_font, key_font, use_font,
#   sprites: { bl, tl, br, tr, side, top }, buttons: { next/prev/exit: [up, down, hov] },
#   pages: [ { size, title, next_pos, prev_pos, exit_pos, sections: [ { name, pos,
#   width, key, text, sprite } ] } ] }
# Root keys come before the first [section]; ";" lines are comments; names
# are case-insensitive (gengine IniReader).
static func parse(text: String) -> Dictionary:
	var root := {}
	var sections := {}
	var current := ""
	for raw in text.split("\n"):
		var line := raw.strip_edges()
		if line == "" or line.begins_with(";"):
			continue
		if line.begins_with("["):
			var close := line.find("]")
			current = line.substr(1, (close if close > 0 else line.length()) - 1).strip_edges().to_lower()
			sections[current] = {}
			continue
		var eq := line.find("=")
		if eq <= 0:
			continue
		var key := line.substr(0, eq).strip_edges().to_lower()
		var value := line.substr(eq + 1).strip_edges()
		if current == "":
			root[key] = value
		else:
			(sections[current] as Dictionary)[key] = value
	var result := {
		"alpha": clampf(float(root.get("alpha", "1")), 0.0, 1.0),
		"back_color": _color(str(root.get("backcolor", "0/0/0"))),
		"title_font": str(root.get("titlefont", "")),
		"key_font": str(root.get("keyfont", "")),
		"use_font": str(root.get("usefont", "")),
		"sprites": {
			"bl": str(root.get("blcornersprite", "")), "tl": str(root.get("tlcornersprite", "")),
			"br": str(root.get("brcornersprite", "")), "tr": str(root.get("trcornersprite", "")),
			"side": str(root.get("sidesprite", "")), "top": str(root.get("topsprite", "")),
		},
		"buttons": {},
		"pages": [],
	}
	for button in ["next", "prev", "exit"]:
		result.buttons[button] = [str(root.get(button + "btnup", "")), str(root.get(button + "btndown", "")), str(root.get(button + "btnhov", ""))]
	var count := int(root.get("numpages", "0"))
	for i in count:
		var n := str(i + 1)
		var page := {
			"size": _vec2(str(root.get("size" + n, "600, 245"))),
			"title": str(root.get("title" + n, "")),
			"next_pos": _vec2(str(root.get("nextbtnpos" + n, ""))),
			"prev_pos": _vec2(str(root.get("prevbtnpos" + n, ""))),
			"exit_pos": _vec2(str(root.get("exitbtnpos" + n, ""))),
			"sections": [],
		}
		for section_name in str(root.get("pagesections" + n, "")).split(","):
			var key := section_name.strip_edges().to_lower()
			if key == "" or not sections.has(key):
				continue
			var s: Dictionary = sections[key]
			page.sections.append({
				"name": key,
				"pos": _vec2(str(s.get("pos", ""))),
				"width": float(s.get("width", "0")),
				"key": str(s.get("keycode", "")),
				"text": str(s.get("usetext", "")),
				"sprite": str(s.get("sprite", "")),
			})
		result.pages.append(page)
	return result

static func _vec2(text: String) -> Vector2:
	var parts := text.split(",")
	if parts.size() < 2:
		return Vector2.ZERO
	return Vector2(parts[0].strip_edges().to_float(), parts[1].strip_edges().to_float())

# "r / g / b" (0-255) -> Color.
static func _color(text: String) -> Color:
	var parts := text.split("/")
	if parts.size() < 3:
		return Color.BLACK
	return Color8(parts[0].strip_edges().to_int(), parts[1].strip_edges().to_int(), parts[2].strip_edges().to_int())

# The key label for a KeyCode action ("" = not bound in this port).
func key_label(action: String) -> String:
	return str(key_names.get(action.strip_edges().to_lower(), ""))


func _init() -> void:
	name = "HelpScreen"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 128.0 / 255.0)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	_box = Control.new()
	_box.name = "Box"
	_box.draw.connect(_draw_box)
	add_child(_box)
	_content = Control.new()
	_content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(_content)
	_title = Label.new()
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(_title)
	_prev = _make_button()
	_prev.pressed.connect(func() -> void: set_page(page_index - 1))
	_next = _make_button()
	_next.pressed.connect(func() -> void: set_page(page_index + 1))
	_exit = _make_button()
	_exit.pressed.connect(close)
	resized.connect(_place_box)

func _make_button() -> TextureButton:
	var b := TextureButton.new()
	b.focus_mode = Control.FOCUS_NONE
	_box.add_child(b)
	return b

func set_config_text(text: String) -> void:
	config = parse(text)
	var buttons: Dictionary = config.buttons
	for entry: Array in [[_next, "next", "nextgamehelp"], [_prev, "prev", "prevgamehelp"], [_exit, "exit", "exitgamehelp"]]:
		var b: TextureButton = entry[0]
		var art: Array = buttons[entry[1]]
		b.texture_normal = _tex(art[0])
		b.texture_pressed = _tex(art[1])
		b.texture_hover = _tex(art[2])
		if b.texture_normal == null:
			b.custom_minimum_size = Vector2(49, 28)
		b.tooltip_text = str(text_lookup.call(entry[2])) if text_lookup.is_valid() else ""
	_apply_font(_title, str(config.title_font))

func _tex(texture_name: String) -> Texture2D:
	if texture_name == "" or not texture_loader.is_valid():
		return null
	return texture_loader.call(texture_name)

func _apply_font(label: Label, font_name: String) -> void:
	var font: Font = font_loader.call(font_name) if font_loader.is_valid() and font_name != "" else null
	if font != null:
		label.add_theme_font_override("font", font)
		if font is FontFile:
			label.add_theme_font_size_override("font_size", GK3BitmapFont.glyph_height(font as FontFile))
		label.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

func page_count() -> int:
	return (config.get("pages", []) as Array).size()

func is_showing() -> bool:
	return visible

func open() -> void:
	visible = true
	set_page(0)

func close() -> void:
	if not visible:
		return
	visible = false
	closed.emit()

# gengine HelpScreen::SetPage.
func set_page(index: int) -> void:
	var pages: Array = config.get("pages", [])
	if pages.is_empty():
		return
	page_index = clampi(index, 0, pages.size() - 1)
	var page: Dictionary = pages[page_index]
	_box.size = page.size
	_title.position = Vector2(0, 10)
	_title.size = Vector2(page.size.x, 0)
	_title.text = str(page.title)
	_prev.visible = page_index > 0
	_next.visible = page_index < pages.size() - 1
	_prev.position = page.prev_pos
	_next.position = page.next_pos
	_exit.position = page.exit_pos
	for child in _content.get_children():
		child.queue_free()
	for section: Dictionary in page.sections:
		if str(section.key) != "":
			_content.add_child(_wrapped_label(key_label(str(section.key)), section.pos, float(section.width), str(config.key_font)))
		elif str(section.text) != "":
			_content.add_child(_wrapped_label(str(section.text), section.pos, float(section.width), str(config.use_font)))
		elif str(section.sprite) != "":
			var image := TextureRect.new()
			image.texture = _tex(str(section.sprite))
			image.position = section.pos
			image.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_content.add_child(image)
	_place_box()
	_box.queue_redraw()

# Text wrapped at `width` (gengine UILabel HorizontalOverflow::Wrap). Wrapping
# goes on before the width: a Label without it grows to its one-line width.
func _wrapped_label(text: String, pos: Vector2, width: float, font_name: String) -> Label:
	var label := Label.new()
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_constant_override("line_spacing", 0)   # the font's own line height (gengine Font)
	_apply_font(label, font_name)
	label.text = text
	label.position = pos
	if width > 0.0:
		label.custom_minimum_size = Vector2(width, 0)
		label.size = Vector2(width, 0)
	return label

func _place_box() -> void:
	_box.scale = Vector2(ui_scale, ui_scale)
	var view := size if size != Vector2.ZERO else (get_viewport_rect().size if is_inside_tree() else Vector2(640, 480))
	_box.position = ((view - _box.size * ui_scale) * 0.5).floor()

# Nine-slice box (gengine UINineSlice): back color at Alpha, sides/top tiled,
# corners on top.
func _draw_box() -> void:
	if config.is_empty():
		return
	var r := Rect2(Vector2.ZERO, _box.size)
	var back: Color = config.back_color
	back.a = float(config.alpha)
	_box.draw_rect(r, back)
	var sprites: Dictionary = config.sprites
	var top := _tex(sprites.top)
	var side := _tex(sprites.side)
	if top != null:
		var h := top.get_size().y
		_box.draw_texture_rect(top, Rect2(0, 0, r.size.x, h), true)
		_box.draw_texture_rect(top, Rect2(0, r.size.y - h, r.size.x, h), true)
	if side != null:
		var w := side.get_size().x
		_box.draw_texture_rect(side, Rect2(0, 0, w, r.size.y), true)
		_box.draw_texture_rect(side, Rect2(r.size.x - w, 0, w, r.size.y), true)
	for entry: Array in [["tl", Vector2(0, 0), Vector2(0, 0)], ["tr", Vector2(1, 0), Vector2(1, 0)], ["bl", Vector2(0, 1), Vector2(0, 1)], ["br", Vector2(1, 1), Vector2(1, 1)]]:
		var t := _tex(sprites[entry[0]])
		if t != null:
			var anchor: Vector2 = entry[1]
			_box.draw_texture(t, r.size * anchor - t.get_size() * (entry[2] as Vector2))

func _input(event: InputEvent) -> void:
	if not visible:
		return
	if event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).physical_keycode == KEY_ESCAPE:
		close()
		get_viewport().set_input_as_handled()
