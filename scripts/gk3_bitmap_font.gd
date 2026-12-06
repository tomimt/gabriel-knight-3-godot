extends RefCounted
class_name GK3BitmapFont

# GK3BitmapFont — GK3 .FON bitmap fonts as Godot FontFiles (gengine Font).
#
# A .FON is INI-style text:
# - Font: the characters, in Windows-1252 order.
# - Bitmap Name: the glyph strip; defaults to the font's own name.
# - Line Count, Char Extra, Line Extra.
# - Type: Alpha Blend (default) or Color Replacement.
# - Color / Foreground Color, Alpha Channel.
#
# The glyph strip has Line Count rows. Each row's top pixel line marks where
# glyphs start, in a marker color: the first non-background pixel of row 0,
# where the background is pixel (0,0). Glyph height is the row height minus
# that marker line. Glyph extraction ports gengine Font::Load, including its
# workarounds (near-matching marker colors, a missing marker after the last
# glyph).
#
# Colors are baked into the texture so the FontFile renders as-is (font_color
# white):
# - The background becomes transparent.
# - Color Replacement: pixels in the replace color (pixel (0,1)) become Color;
#   other pixels (shadows, outlines) keep their color.
# - Alpha Blend: pixels are multiplied by the foreground color.
# - An Alpha Channel bitmap supplies alpha from its red channel (Texture::ApplyAlphaChannel).
#
# The FontFile is a fixed-size bitmap font. It scales only by whole multiples
# (FIXED_SIZE_SCALE_INTEGER_ONLY) so the pixels stay crisp; draw it with a
# nearest texture filter.

const WHITE_SQUARE := 0x25A1
# Windows-1252 0x80-0x9F (the rest of 0x00-0xFF matches Latin-1).
const CP1252 := {
	0x80: 0x20AC, 0x82: 0x201A, 0x83: 0x0192, 0x84: 0x201E, 0x85: 0x2026, 0x86: 0x2020, 0x87: 0x2021,
	0x88: 0x02C6, 0x89: 0x2030, 0x8A: 0x0160, 0x8B: 0x2039, 0x8C: 0x0152, 0x8E: 0x017D, 0x91: 0x2018,
	0x92: 0x2019, 0x93: 0x201C, 0x94: 0x201D, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014, 0x98: 0x02DC,
	0x99: 0x2122, 0x9A: 0x0161, 0x9B: 0x203A, 0x9C: 0x0153, 0x9E: 0x017E, 0x9F: 0x0178,
}

static func _code_point(byte: int) -> int:
	if byte >= 0x80 and byte <= 0x9F:
		return int(CP1252.get(byte, WHITE_SQUARE))   # undefined bytes (e.g. 0x9D) -> white square
	return byte

# .FON bytes -> { chars: PackedInt32Array, bitmap, alpha, line_count, char_extra,
# line_extra, type ("alpha blend"/"color replacement"), color: Color }.
static func parse_fon(bytes: PackedByteArray, font_name := "") -> Dictionary:
	var fon := { "chars": PackedInt32Array(), "bitmap": font_name.get_basename(), "alpha": "", "line_count": 1,
		"char_extra": 0, "line_extra": 0, "type": "alpha blend", "color": Color.WHITE }
	var start := 0
	while start < bytes.size():
		var end := bytes.find(0x0A, start)
		if end < 0:
			end = bytes.size()
		var line := bytes.slice(start, end)
		start = end + 1
		if not line.is_empty() and line[line.size() - 1] == 0x0D:
			line = line.slice(0, line.size() - 1)
		var eq := line.find(0x3D)   # '='
		if eq <= 0:
			continue
		var key := line.slice(0, eq).get_string_from_ascii().strip_edges().to_lower()
		if key.begins_with("//") or key.begins_with(";"):
			continue
		var raw := line.slice(eq + 1)
		var value := raw.get_string_from_ascii().strip_edges()
		match key:
			"font":
				var chars := PackedInt32Array()
				for b in raw:
					chars.append(_code_point(b))
				# Trim surrounding spaces like the INI reader, keeping inner ones.
				while chars.size() > 1 and chars[chars.size() - 1] == 0x20 and chars.slice(0, chars.size() - 1).has(0x20):
					chars.remove_at(chars.size() - 1)
				fon.chars = chars
			"bitmap name":
				fon.bitmap = value
			"alpha channel":
				fon.alpha = value
			"line count":
				fon.line_count = maxi(1, value.to_int())
			"char extra":
				fon.char_extra = value.to_int()
			"line extra":
				fon.line_extra = value.to_int()
			"type":
				fon.type = value.to_lower()
			"color", "foreground color":
				if value != "":
					fon.color = _color(value)
	return fon

static func _color(text: String) -> Color:
	var p := text.split("/")
	return Color8(int(p[0]), int(p[1]) if p.size() > 1 else 0, int(p[2]) if p.size() > 2 else 0) if p.size() >= 1 else Color.WHITE

static func _rgb(image: Image, x: int, y: int) -> Vector3i:
	var c := image.get_pixel(x, y)
	return Vector3i(c.r8, c.g8, c.b8)

# Rows from one line's marker row to the next: bitmap height / Line Count
# (GK3.exe FUN_00495908, gengine Font::Load), unless GK3DataFixups corrects
# a shipped bitmap.
static func line_height(fon: Dictionary, image: Image) -> int:
	var default_height := image.get_height() / maxi(1, int(fon.get("line_count", 1)))
	return GK3DataFixups.font_line_height(str(fon.get("bitmap", "")), image.get_size(), default_height)

# gengine Font::Load glyph scan: code point -> Rect2i in the strip (marker line excluded).
# `line_h` <= 0 means height / line_count.
static func extract_glyphs(image: Image, chars: PackedInt32Array, line_count: int, line_h: int = 0) -> Dictionary:
	var glyphs := {}
	var w := image.get_width()
	var h := image.get_height()
	if w == 0 or h == 0:
		return glyphs
	var bg := _rgb(image, 0, 0)
	var x := 0
	while x < w and _rgb(image, x, 0) == bg:
		x += 1
	var marker := _rgb(image, mini(x, w - 1), 0)
	if line_h <= 0:
		line_h = h / line_count
	var y := 0
	var line := 1
	var i := 0
	while i < chars.size():
		var cp := chars[i]
		i += 1
		var start_x := x
		var found := false
		x += 1
		while x < w:
			var c := _rgb(image, x, y)
			if absi(c.x - marker.x) + absi(c.y - marker.y) + absi(c.z - marker.z) < 10:
				found = true
				break
			x += 1
		if line_count > 1 and not found:
			var worked := false
			if i == chars.size():
				# Last glyph without an end marker: it ends at the first empty column.
				x = start_x + 1
				while x < w:
					var empty := true
					for yy in range(y + 1, mini(y + line_h, h)):
						if _rgb(image, x, yy) != bg:
							empty = false
							break
					if empty:
						worked = true
						break
					x += 1
			if not worked:
				line += 1
				x = 1
				y += line_h
				if y >= h:
					push_warning("GK3BitmapFont: ran out of glyphs in the font texture")
					break
				i -= 1
				continue
		glyphs[cp] = Rect2i(start_x, y + 1, maxi(1, x - start_x), line_h - 1)
		if x >= w - 1 and line < line_count:
			line += 1
			x = 1
			y += line_h
	return glyphs

# The glyph texture with colors baked in (see header).
static func bake_texture(image: Image, fon: Dictionary, alpha_image: Image = null) -> Image:
	var out := Image.create(image.get_width(), image.get_height(), false, Image.FORMAT_RGBA8)
	var bg := _rgb(image, 0, 0)
	var replace := _rgb(image, 0, mini(1, image.get_height() - 1))
	var color: Color = fon.color
	var color_replace: bool = str(fon.type) == "color replacement"
	var use_alpha := alpha_image != null and alpha_image.get_size() == image.get_size()
	for yy in image.get_height():
		for xx in image.get_width():
			var src := image.get_pixel(xx, yy)
			var rgb := Vector3i(src.r8, src.g8, src.b8)
			var c := Color(src.r, src.g, src.b, 1.0)
			if use_alpha:
				c.a = alpha_image.get_pixel(xx, yy).r
				if color_replace:
					c = Color(color.r, color.g, color.b, c.a)
			elif rgb == bg:
				c = Color(0, 0, 0, 0)
			elif color_replace and rgb == replace:
				c = Color(color.r, color.g, color.b, 1.0)
			elif not color_replace:
				c = Color(c.r * color.r, c.g * color.g, c.b * color.b, 1.0)
			out.set_pixel(xx, yy, c)
	# The marker lines aren't part of any glyph; clear them so scaled glyphs
	# don't pick up the markers above them.
	var line_h := line_height(fon, image)
	for line in maxi(1, int(fon.get("line_count", 1))):
		for xx in image.get_width():
			out.set_pixel(xx, line * line_h, Color(0, 0, 0, 0))
	return out

# Builds the FontFile. `image_loader`: Callable(name) -> Image (raw pixels).
static func build(fon: Dictionary, image_loader: Callable) -> FontFile:
	var image: Image = image_loader.call(str(fon.bitmap))
	if image == null:
		return null
	var alpha_image: Image = image_loader.call(str(fon.alpha)) if str(fon.alpha) != "" else null
	var line_h := line_height(fon, image)
	var glyphs := extract_glyphs(image, fon.chars, int(fon.line_count), line_h)
	if glyphs.is_empty():
		return null
	var baked := bake_texture(image, fon, alpha_image)
	var glyph_h := line_h - 1
	var font := FontFile.new()
	font.fixed_size = glyph_h
	font.fixed_size_scale_mode = TextServer.FIXED_SIZE_SCALE_INTEGER_ONLY
	font.antialiasing = TextServer.FONT_ANTIALIASING_NONE
	font.allow_system_fallback = true
	var size := Vector2i(glyph_h, 0)
	font.set_texture_image(0, size, 0, baked)
	font.set_cache_ascent(0, glyph_h, glyph_h)
	font.set_cache_descent(0, glyph_h, int(fon.line_extra))
	for cp: int in glyphs:
		var r: Rect2i = glyphs[cp]
		font.set_glyph_advance(0, glyph_h, cp, Vector2(r.size.x + int(fon.char_extra), 0))
		font.set_glyph_offset(0, size, cp, Vector2(0, -glyph_h))
		font.set_glyph_size(0, size, cp, Vector2(r.size))
		font.set_glyph_uv_rect(0, size, cp, Rect2(r))
		font.set_glyph_texture_idx(0, size, cp, 0)
	return font

# A copy without fallback fonts. A fallback's taller ascent sets the line
# height and pushes the baseline down (Godot sizes lines over the whole
# fallback chain), so text placed in fixed boxes (option bar, help screen)
# uses this when the font has every character it shows.
static func without_fallbacks(font: Font) -> Font:
	if font == null or font.fallbacks.is_empty():
		return font
	var copy := font.duplicate() as Font
	copy.fallbacks = []
	return copy

static func glyph_height(font: FontFile) -> int:
	return font.fixed_size if font != null else 0
