extends RefCounted
class_name GK3UIFonts

# GK3UIFonts — which font, size and color each kind of UI text uses, for the
# "original" (GK3 .FON bitmap fonts) and "modern" (Godot's scalable default
# font) styles, scaled for the window (GameSettings.effective_scale).
#
# Original fonts per role (gengine):
# - caption: F_<color> by speaker, from FONTCOLOR.TXT (CaptionsOverlay;
#   NOTLISTED is the default).
# - tooltip: DEFAULT.TIP "Font Name" (Tooltip).
# - gps: F_GPS_<S/M/L> (GPS.TXT fontFile).
# - ui: F_STATUS_FADE (the status line); used for general text/menus.
#
# Modern text keeps the original colors (each font's Color), with an outline
# on captions. Missing bitmap fonts fall back to the modern style.

const ROLE_UI := "ui"
const ROLE_CAPTION := "caption"
const ROLE_TOOLTIP := "tooltip"
const ROLE_GPS := "gps"

# Modern font sizes at 1x (the original 640x480 screen).
const MODERN_SIZES := { ROLE_UI: 11.0, ROLE_CAPTION: 14.0, ROLE_TOOLTIP: 10.0, ROLE_GPS: 9.0 }

var fon_loader := Callable()     # (name) -> PackedByteArray ("" ext: .FON added)
var image_loader := Callable()   # (name) -> Image, raw pixels (".BMP" added if no ext)
var text_loader := Callable()    # (name) -> String
var settings: Node = null        # GameSettings
var modern_font: Font = null     # defaults to ThemeDB.fallback_font

var _fons := {}                  # NAME -> parsed .FON ({} if missing)
var _fonts := {}                 # NAME -> FontFile or null
var _speaker_fonts := {}         # SPEAKER -> F_<color>
var _default_caption_font := "F_LAVENDER"
var _tooltip := {}               # DEFAULT.TIP fields
var _loaded_tables := false


func _modern() -> Font:
	return modern_font if modern_font != null else ThemeDB.fallback_font

func _load_tables() -> void:
	if _loaded_tables or not text_loader.is_valid():
		return
	_loaded_tables = true
	var section := ""
	for raw in str(text_loader.call("FONTCOLOR.TXT")).split("\n"):
		var line := raw.strip_edges()
		var comment := line.find("//")
		if comment >= 0:
			line = line.substr(0, comment).strip_edges()
		if line.begins_with("[") and line.length() > 2:   # a missing ']' is accepted (gengine IniReader)
			section = line.substr(1, (line.rfind("]") if line.rfind("]") > 0 else line.length()) - 1).to_upper()
			continue
		var eq := line.find("=")
		if section != "FONTCOLORS" or eq <= 0:
			continue
		var speaker := line.substr(0, eq).strip_edges().to_upper()
		var font_name := "F_" + line.substr(eq + 1).strip_edges().to_upper()
		if speaker == "NOTLISTED":
			_default_caption_font = font_name
		else:
			_speaker_fonts[speaker] = font_name
	for raw in str(text_loader.call("DEFAULT.TIP")).split("\n"):
		var eq := raw.find("=")
		if eq > 0:
			_tooltip[raw.substr(0, eq).strip_edges().to_lower()] = raw.substr(eq + 1).strip_edges()

# The .FON name for a role.
func font_name_for(role: String, speaker := "", variant := "") -> String:
	_load_tables()
	match role:
		ROLE_CAPTION:
			return str(_speaker_fonts.get(speaker.to_upper(), _default_caption_font))
		ROLE_TOOLTIP:
			return str(_tooltip.get("font name", "f_tooltip")).to_upper()
		ROLE_GPS:
			return "F_GPS_" + (variant.to_upper() if variant != "" else "L")
	return "F_STATUS_FADE"

func fon(font_name: String) -> Dictionary:
	var key := font_name.to_upper().get_basename()
	if not _fons.has(key):
		var bytes: PackedByteArray = fon_loader.call(key + ".FON") if fon_loader.is_valid() else PackedByteArray()
		_fons[key] = GK3BitmapFont.parse_fon(bytes, key) if not bytes.is_empty() else {}
	return _fons[key]

func bitmap_font(font_name: String) -> FontFile:
	var key := font_name.to_upper().get_basename()
	if not _fonts.has(key):
		var parsed := fon(key)
		var font: FontFile = null
		if not parsed.is_empty() and image_loader.is_valid():
			font = GK3BitmapFont.build(parsed, func(n: String) -> Image:
				return image_loader.call(n if n.get_extension() != "" else n.to_upper() + ".BMP"))
			if font != null:
				font.fallbacks = [_modern()]
		_fonts[key] = font
	return _fonts[key]

func original_style() -> bool:
	return settings == null or settings.is_original_font()

func scale_for(view_height: float) -> float:
	return settings.effective_scale(view_height) if settings != null else maxf(1.0, view_height / 480.0)

# { font, size, color, outline_size, outline_color, nearest } for a role.
func style(role: String, view_height: float, speaker := "", variant := "") -> Dictionary:
	var name := font_name_for(role, speaker, variant)
	var s := scale_for(view_height)
	if original_style():
		var font := bitmap_font(name)
		if font != null:
			return { "font": font, "size": GK3BitmapFont.glyph_height(font) * maxi(1, int(s)), "color": Color.WHITE,
				"outline_size": 0, "outline_color": Color.BLACK, "nearest": true }
	var parsed := fon(name)
	var color: Color = parsed.get("color", Color.WHITE) if role != ROLE_UI else Color.WHITE
	return { "font": _modern(), "size": int(round(float(MODERN_SIZES.get(role, 11.0)) * s)), "color": color,
		"outline_size": int(round(2.0 * s)) if role == ROLE_CAPTION else 0, "outline_color": Color.BLACK, "nearest": false }

func apply(control: Control, role: String, view_height: float, speaker := "", variant := "") -> void:
	var st := style(role, view_height, speaker, variant)
	control.add_theme_font_override("font", st.font)
	control.add_theme_font_size_override("font_size", st.size)
	control.add_theme_color_override("font_color", st.color)
	control.add_theme_constant_override("outline_size", st.outline_size)
	control.add_theme_color_override("font_outline_color", st.outline_color)
	control.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST if st.nearest else CanvasItem.TEXTURE_FILTER_PARENT_NODE

# A theme for all other UI: default font/size, plus tooltips styled like
# DEFAULT.TIP (background, border, text margins).
func make_theme(view_height: float) -> Theme:
	_load_tables()
	var theme := Theme.new()
	var ui := style(ROLE_UI, view_height)
	theme.default_font = ui.font
	theme.default_font_size = ui.size
	var tip := style(ROLE_TOOLTIP, view_height)
	theme.set_font("font", "TooltipLabel", tip.font)
	theme.set_font_size("font_size", "TooltipLabel", tip.size)
	theme.set_color("font_color", "TooltipLabel", tip.color)
	var panel := StyleBoxFlat.new()
	panel.bg_color = _rgb(str(_tooltip.get("background color", "255/255/255")), Color.WHITE)
	panel.border_color = _rgb(str(_tooltip.get("border color", "0/0/0")), Color.BLACK)
	panel.set_border_width_all(1)
	var margins := str(_tooltip.get("text border", "3,2,2,1")).split(",")
	var s := scale_for(view_height)
	if margins.size() == 4:
		panel.content_margin_left = float(margins[0]) * s
		panel.content_margin_top = float(margins[1]) * s
		panel.content_margin_right = float(margins[2]) * s
		panel.content_margin_bottom = float(margins[3]) * s
	theme.set_stylebox("panel", "TooltipPanel", panel)
	return theme

static func _rgb(text: String, fallback: Color) -> Color:
	var p := text.split("/")
	return Color8(int(p[0]), int(p[1]), int(p[2])) if p.size() == 3 else fallback
