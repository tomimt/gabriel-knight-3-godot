extends Button
class_name GK3ArtButton

# GK3ArtButton — a text button drawn from one of GK3's own label buttons, for
# buttons the game has no art for (e.g. the hint window's "Show more").
# The help screen's EXIT_U / EXIT_H / EXIT_D (49x28) is the source:
# - The 5 px edges hold the bevel and the hover/down dotted frame (x 4 and
#   w-5, y 4 and h-5). Everything inside them is the face and the drawn
#   label "Exit".
# - blank_art fills the label area with the face color (the pixel at (8, 14):
#   BD9ED6, BD9AD6 when pressed) and keeps the edges as a nine-patch, tiled so
#   the dotted frame keeps its pattern at any width.
# - The caption is black, like the drawn labels, in the given font. It is a
#   child Label rather than the Button's own text: Labels draw GK3's bitmap fonts
#   cleanly, while Button text shaping fails on them ("fd is null") and tints
#   the colors baked into the glyphs. Disabled dims the caption.

const MARGIN_LEFT := 5
const MARGIN_TOP := 5
const MARGIN_RIGHT := 5
const MARGIN_BOTTOM := 5
const FACE_SAMPLE := Vector2i(8, 14)
const TEXT_COLOR := Color.BLACK
const DISABLED_ALPHA := 0.4

var texture_loader := Callable()   # (name) -> Texture2D
var font_style := Callable()       # (.FON name) -> { font, size, color } or {}
var base_name := "EXIT"            # <base>_U / _H / _D
var font_name := "F_ARIAL_T12"
var caption := "":
	set(value):
		caption = value
		if _label != null:
			_label.text = value

var _label: Label


# The art with its drawn label covered by the face color.
static func blank_art(image: Image) -> Image:
	var img := image.duplicate() as Image
	if img.is_compressed():
		img.decompress()
	var w := img.get_width()
	var h := img.get_height()
	if w <= MARGIN_LEFT + MARGIN_RIGHT or h <= MARGIN_TOP + MARGIN_BOTTOM:
		return img
	var face := img.get_pixelv(Vector2i(mini(FACE_SAMPLE.x, w - 1), mini(FACE_SAMPLE.y, h - 1)))
	img.fill_rect(Rect2i(MARGIN_LEFT, MARGIN_TOP, w - MARGIN_LEFT - MARGIN_RIGHT, h - MARGIN_TOP - MARGIN_BOTTOM), face)
	return img

func _init() -> void:
	focus_mode = Control.FOCUS_NONE
	_label = Label.new()
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.add_theme_color_override("font_color", TEXT_COLOR)
	_label.text = caption
	add_child(_label)
	resized.connect(_fit_label)

func _fit_label() -> void:
	_label.position = Vector2.ZERO
	_label.size = size

func _notification(what: int) -> void:
	if what == NOTIFICATION_DRAW and _label != null:
		_label.modulate.a = DISABLED_ALPHA if disabled else 1.0

func setup_art() -> void:
	var states := { "normal": "_U", "hover": "_H", "pressed": "_D", "disabled": "_U", "hover_pressed": "_D" }
	for state: String in states:
		var tex: Texture2D = texture_loader.call(base_name + str(states[state])) if texture_loader.is_valid() else null
		if tex == null:
			continue
		var box := StyleBoxTexture.new()
		box.texture = ImageTexture.create_from_image(blank_art(tex.get_image()))
		box.texture_margin_left = MARGIN_LEFT
		box.texture_margin_top = MARGIN_TOP
		box.texture_margin_right = MARGIN_RIGHT
		box.texture_margin_bottom = MARGIN_BOTTOM
		box.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_TILE_FIT
		box.content_margin_left = 6
		box.content_margin_right = 6
		add_theme_stylebox_override(state, box)
	add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	apply_font()

func apply_font() -> void:
	var st: Dictionary = font_style.call(font_name) if font_style.is_valid() else {}
	if st.is_empty():
		return
	_label.add_theme_font_override("font", st.font)
	_label.add_theme_font_size_override("font_size", int(st.size))
	_fit_label()   # after the font: a Label doesn't shrink back from the theme font's size
