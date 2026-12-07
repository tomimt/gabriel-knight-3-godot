extends SceneTree

# Checks for scripts/gk3_bitmap_font.gd (GK3 .FON -> FontFile, gengine Font),
# scripts/game_settings.gd (font style, text scale) and scripts/ui_fonts.gd
# (per-role font choice and scaling). Synthetic glyph strips only.
# Run with: godot --headless --path <project> --script res://tests/test_fonts.gd

const BG := Color8(127, 127, 127)
const MARK := Color8(255, 0, 0)
const INK := Color8(255, 255, 255)
const SHADOW := Color8(0, 0, 0)

var _failures := 0
var _checks := 0

func _init() -> void:
	_test_parse()
	_test_glyphs()
	_test_bake_and_build()
	_test_settings()
	_test_ui_fonts()
	print("fonts tests: %d checks, %d failures" % [_checks, _failures])
	quit(_failures)

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error("FAIL: %s" % label)

# A strip with glyph markers at `markers` in each line's top row.
func _strip(width: int, line_h: int, lines: int, markers: Array) -> Image:
	var img := Image.create(width, line_h * lines, false, Image.FORMAT_RGBA8)
	img.fill(BG)
	img.set_pixel(0, 1, INK)   # replace color marker (pixel (0,1))
	for l in lines:
		for x: int in markers[l]:
			img.set_pixel(x, l * line_h, MARK)
		# Some ink and shadow inside each line.
		for x in range(2, width - 2, 3):
			img.set_pixel(x, l * line_h + 2, INK)
			img.set_pixel(x, l * line_h + 3, SHADOW)
	return img

func _test_parse() -> void:
	var text := "Font=AB C?\r\nBitmap Name=goudy\r\nLine Count=2\r\nChar Extra=1\r\nLine Extra=2\r\nType=Color Replacement\r\nColor=158/187/218\r\n//Alpha Channel=nope\r\n"
	var bytes := text.to_ascii_buffer()
	# Put a real 0x9D byte in the Font line.
	var idx := bytes.find(0x3F)   # the '?'
	if idx >= 0:
		bytes[idx] = 0x9D
	var fon := GK3BitmapFont.parse_fon(bytes, "F_TEST.FON")
	_check(fon.chars.size() == 5 and fon.chars[0] == 0x41 and fon.chars[2] == 0x20, "characters incl. inner space (got %s)" % [fon.chars])
	_check(fon.chars[4] == GK3BitmapFont.WHITE_SQUARE, "undefined 0x9D -> white square")
	_check(fon.bitmap == "goudy" and fon.line_count == 2 and fon.char_extra == 1 and fon.line_extra == 2, "fields")
	_check(fon.type == "color replacement" and fon.color == Color8(158, 187, 218), "type + color")
	_check(fon.alpha == "", "commented-out key ignored")
	var bare := GK3BitmapFont.parse_fon("Font=x\n".to_ascii_buffer(), "F_ARIAL_T8.FON")
	_check(bare.bitmap == "F_ARIAL_T8" and bare.type == "alpha blend", "bitmap defaults to the font name; alpha blend default")
	var latin := PackedByteArray([0x46, 0x6F, 0x6E, 0x74, 0x3D, 0xE9, 0x92])   # Font=é’
	var l := GK3BitmapFont.parse_fon(latin)
	_check(l.chars == PackedInt32Array([0xE9, 0x2019]), "Latin-1 + Windows-1252 code points")

func _test_glyphs() -> void:
	# Single line: markers at 1, 5, 9; the last glyph runs to the end.
	var img := _strip(20, 8, 1, [[1, 5, 9]])
	var g := GK3BitmapFont.extract_glyphs(img, PackedInt32Array([65, 66, 67]), 1)
	_check(g[65] == Rect2i(1, 1, 4, 7) and g[66] == Rect2i(5, 1, 4, 7), "glyphs between markers, marker row excluded (got %s %s)" % [g.get(65), g.get(66)])
	_check(g[67].position.x == 9 and g[67].size.x == 11, "single-line last glyph to the texture end (got %s)" % [g.get(67)])
	# Two lines: 2 glyphs per line; line 2's last glyph has no end marker -> ends at an empty column.
	var img2 := _strip(16, 8, 2, [[1, 5, 9], [1, 5]])
	for y in range(9, 16):
		for x in range(9, 16):
			img2.set_pixel(x, y, BG)   # empty after x=8 on line 2
	img2.set_pixel(6, 10, INK)
	var g2 := GK3BitmapFont.extract_glyphs(img2, PackedInt32Array([65, 66, 67, 68]), 2)
	_check(g2.has(67) and g2[67].position == Vector2i(1, 9), "multi-line: wraps to the next row (got %s)" % [g2.get(67)])
	_check(g2.has(68) and g2[68].position.x == 5 and g2[68].size.x <= 4, "last glyph without marker ends at the first empty column (got %s)" % [g2.get(68)])
	# Lines 8 rows apart in a 19-row bitmap (3 padding rows, like F_TIMES_R_I_12):
	# height / line_count (9) misses line 2's markers; an explicit line height finds them.
	var padded := _strip(16, 8, 2, [[1, 5, 9], [1, 5, 9]])
	var tall := Image.create(16, 19, false, Image.FORMAT_RGBA8)
	tall.fill(BG)
	tall.blit_rect(padded, Rect2i(0, 0, 16, 16), Vector2i.ZERO)
	var chars4 := PackedInt32Array([65, 66, 67, 68])
	var by_count := GK3BitmapFont.extract_glyphs(tall, chars4, 2)
	_check(not by_count.has(67), "height / line_count misses the second line (got %s)" % [by_count.get(67)])
	var by_height := GK3BitmapFont.extract_glyphs(tall, chars4, 2, 8)
	_check(by_height.size() == 4 and by_height[67] == Rect2i(1, 9, 4, 7), "explicit line height reads the second line (got %s)" % [by_height.get(67)])
	var fon_default := { "bitmap": "goudy", "line_count": 2 }
	_check(GK3BitmapFont.line_height(fon_default, tall) == 9, "line height defaults to height / line count")
	var italic := Image.create(491, 51, false, Image.FORMAT_RGBA8)
	_check(GK3BitmapFont.line_height({ "bitmap": "f_times_r_i_12", "line_count": 3 }, italic) == 16, "F_TIMES_R_I_12 uses the data fixup's line height")

func _test_bake_and_build() -> void:
	var img := _strip(20, 8, 1, [[1, 5, 9]])
	var fon := { "chars": PackedInt32Array([65, 66, 67]), "bitmap": "x", "alpha": "", "line_count": 1, "char_extra": 1,
		"line_extra": 2, "type": "color replacement", "color": Color8(10, 200, 30) }
	var baked := GK3BitmapFont.bake_texture(img, fon)
	_check(baked.get_pixel(3, 4).a == 0.0, "background -> transparent")
	_check(baked.get_pixel(2, 2).is_equal_approx(Color8(10, 200, 30)), "replace color -> font color")
	_check(baked.get_pixel(2, 3) == Color(0, 0, 0, 1), "shadow kept")
	var blend := fon.duplicate()
	blend.type = "alpha blend"
	blend.color = Color(0.5, 0.5, 0.5)
	_check(absf(GK3BitmapFont.bake_texture(img, blend).get_pixel(2, 2).r - 0.5) < 0.01, "alpha blend multiplies by the color")
	var alpha := Image.create(20, 8, false, Image.FORMAT_RGBA8)
	alpha.fill(Color(0.25, 0.25, 0.25))
	_check(absf(GK3BitmapFont.bake_texture(img, fon, alpha).get_pixel(3, 4).a - 0.25) < 0.01, "alpha channel bitmap: red -> alpha")
	var font := GK3BitmapFont.build(fon, func(_n: String) -> Image: return img)
	_check(font != null and font.fixed_size == 7, "FontFile with glyph height 7")
	var width := font.get_string_size("AB", HORIZONTAL_ALIGNMENT_LEFT, -1, 7).x
	_check(is_equal_approx(width, 10.0), "advance = glyph width + char extra (got %s)" % width)
	var doubled := font.get_string_size("AB", HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
	_check(is_equal_approx(doubled, 20.0), "integer scaling at 2x (got %s)" % doubled)
	_check(GK3BitmapFont.build(fon, func(_n: String) -> Image: return null) == null, "missing bitmap -> null")

func _settings_node() -> Node:
	var s: Node = load("res://scripts/game_settings.gd").new()
	s.path = "user://test_settings.cfg"
	DirAccess.remove_absolute(s.path)
	return s

func _test_settings() -> void:
	var s := _settings_node()
	s.load_settings()
	_check(s.font_style == "original" and s.text_scale == 0.0, "defaults: original font, auto scale")
	_check(s.effective_scale(648) == 1.0 and s.effective_scale(1080) == 2.0, "original auto scale: whole steps of 480 px")
	s.set_text_scale(1.5)
	_check(s.effective_scale(1080) == 1.0, "original fonts: 1.5x rounds down to 1x")
	var fired := [0]
	s.changed.connect(func() -> void: fired[0] += 1)
	s.set_font_style("modern")
	_check(fired[0] == 1 and is_equal_approx(s.effective_scale(1080), 1.5), "modern: fractional scale; changed emitted")
	s.set_text_scale(0.0)
	_check(is_equal_approx(s.effective_scale(648), 1.35), "modern auto scale follows the window (648 px -> 1.35)")
	s.set_font_style("bogus")
	_check(s.font_style == "modern", "unknown style ignored")
	_check(s.effective_ui_scale(1080) == 2.0 and s.effective_ui_scale(720) == 1.0 and s.effective_ui_scale(1440) == 3.0 and s.effective_ui_scale(400) == 1.0, "auto UI scale: floor(height / 480), at least 1")
	var display := [0]
	s.display_changed.connect(func() -> void: display[0] += 1)
	s.set_ui_scale(1.5)
	s.set_window_mode("fullscreen")
	s.set_window_mode("bogus")
	_check(s.effective_ui_scale(1080) == 1.5 and s.window_mode == "fullscreen" and display[0] == 2, "manual UI scale, window mode, display_changed")
	# Aspect ratio: the largest rect of that shape in the window (bars, no stretch).
	var gs_script = load("res://scripts/game_settings.gd")
	_check(gs_script.view_size_for(Vector2i(1920, 1080), 0.0) == Vector2i(1920, 1080), "aspect: display's own = the window")
	_check(gs_script.view_size_for(Vector2i(1920, 1080), 4.0 / 3.0) == Vector2i(1440, 1080), "aspect: 4:3 on 16:9 -> side bars")
	_check(gs_script.view_size_for(Vector2i(1920, 1080), 21.0 / 9.0) == Vector2i(1920, 823), "aspect: 21:9 on 16:9 -> top/bottom bars")
	_check(gs_script.view_size_for(Vector2i(1920, 1200), 16.0 / 9.0) == Vector2i(1920, 1080), "aspect: 16:9 on 16:10")
	s.set_aspect_ratio(4.0 / 3.0)
	s.set_aspect_ratio(1.9)   # not an offered ratio -> display's own
	_check(s.aspect_ratio == 0.0 and display[0] == 4, "aspect: unknown value falls back to the display's")
	s.set_aspect_ratio(4.0 / 3.0)
	var fired_before: int = fired[0]
	var controls := [0]
	s.controls_changed.connect(func() -> void: controls[0] += 1)
	s.set_mouse_look_speed(2.5)
	s.set_camera_move_speed(99.0)
	_check(s.mouse_look_speed == 2.5 and s.camera_move_speed == 5.0 and controls[0] == 2 and fired[0] == fired_before, "speeds set (clamped to 5x), own signal, no text refresh")
	var t: Node = load("res://scripts/game_settings.gd").new()
	t.path = s.path
	t.load_settings()
	_check(t.font_style == "modern" and t.text_scale == 0.0, "settings persist")
	_check(t.mouse_look_speed == 2.5 and t.camera_move_speed == 5.0, "speeds persist")
	_check(t.window_mode == "fullscreen" and t.ui_scale == 1.5, "display settings persist")
	_check(is_equal_approx(t.aspect_ratio, 4.0 / 3.0), "aspect ratio persists")
	var graphics := [0]
	t.graphics_changed.connect(func() -> void: graphics[0] += 1)
	t.set_modern_lighting(true)
	t.set_modern_shadows(true)
	t.set_modern_shadows(true)
	_check(t.modern_lighting and t.modern_shadows and graphics[0] == 2, "experimental lighting/shadows flags + graphics_changed")
	t.set_modern_water(true)
	_check(t.modern_water and graphics[0] == 3, "modern water flag + graphics_changed")
	_check(not t.prop_shadows, "prop shadows off by default")
	t.set_prop_shadows(true)
	t.set_prop_shadows(true)
	_check(t.prop_shadows and graphics[0] == 4, "prop shadows flag + graphics_changed")
	graphics[0] = 3
	_check(t.shadow_resolution == 8192 and not t.ambient_occlusion, "shadow resolution High, AO off by default")
	t.set_shadow_resolution(1234)
	_check(t.shadow_resolution == 8192 and graphics[0] == 3, "unknown shadow resolution ignored")
	t.set_shadow_resolution(2048)
	t.set_ambient_occlusion(true)
	_check(t.shadow_resolution == 2048 and t.ambient_occlusion and graphics[0] == 5, "shadow resolution / AO + graphics_changed")
	var t2: Node = load("res://scripts/game_settings.gd").new()
	t2.path = t.path
	t2.load_settings()
	_check(t2.modern_lighting and t2.modern_shadows and t2.modern_water and t2.prop_shadows, "experimental flags persist")
	_check(t2.shadow_resolution == 2048 and t2.ambient_occlusion, "shadow resolution / AO persist")
	t2.free()
	DirAccess.remove_absolute(s.path)
	s.free()
	t.free()

func _test_ui_fonts() -> void:
	var s := _settings_node()
	var img := _strip(20, 8, 1, [[1, 5, 9]])
	var f := GK3UIFonts.new()
	f.settings = s
	f.text_loader = func(n: String) -> String:
		if n == "FONTCOLOR.TXT":
			return "// c\n[FONTCOLORS]\nNOTLISTED=Lavender\nMOSELY=Ginger\n"
		if n == "DEFAULT.TIP":
			return "Font Name=f_tooltip\nBackground Color=255/255/255\nText Border=3,2,2,1\n"
		return ""
	f.fon_loader = func(n: String) -> PackedByteArray:
		if n == "F_GINGER.FON" or n == "F_LAVENDER.FON":
			return ("Font=ABC\nBitmap Name=goudy\nType=Color Replacement\nColor=%s\n" % ("200/100/0" if n == "F_GINGER.FON" else "189/45/131")).to_ascii_buffer()
		return PackedByteArray()
	f.image_loader = func(n: String) -> Image: return img if n == "GOUDY.BMP" else null
	_check(f.font_name_for(GK3UIFonts.ROLE_CAPTION, "mosely") == "F_GINGER", "speaker font from FONTCOLOR.TXT")
	_check(f.font_name_for(GK3UIFonts.ROLE_CAPTION, "nobody") == "F_LAVENDER", "NOTLISTED default")
	_check(f.font_name_for(GK3UIFonts.ROLE_GPS, "", "M") == "F_GPS_M" and f.font_name_for(GK3UIFonts.ROLE_TOOLTIP) == "F_TOOLTIP", "GPS / tooltip font names")
	var st := f.style(GK3UIFonts.ROLE_CAPTION, 1080, "MOSELY")
	_check(st.font is FontFile and st.size == 14 and st.nearest, "original caption: bitmap font, glyph height x2 at 1080p")
	var ui := f.style(GK3UIFonts.ROLE_UI, 1080)
	_check(ui.font == ThemeDB.fallback_font, "missing bitmap font falls back to the modern font")
	s.set_font_style("modern")
	var m := f.style(GK3UIFonts.ROLE_CAPTION, 960, "MOSELY")
	_check(m.font == ThemeDB.fallback_font and m.size == 28 and m.color == Color8(200, 100, 0) and m.outline_size == 4, "modern caption keeps the speaker color, scales, outlined")
	var theme := f.make_theme(960)
	_check(theme.default_font_size == 22 and theme.get_stylebox("panel", "TooltipPanel") is StyleBoxFlat, "theme: default size + tooltip panel")
	var label := Label.new()
	f.apply(label, GK3UIFonts.ROLE_CAPTION, 960, "MOSELY")
	_check(label.get_theme_font_size("font_size") == 28 and label.texture_filter == CanvasItem.TEXTURE_FILTER_PARENT_NODE, "apply sets overrides")
	label.free()
	var panel := GK3OptionsPanel.new()
	panel.settings = s
	root.add_child(panel)
	panel.open()
	_check(panel._font.selected == 1 and panel._scale.selected == 0, "options panel shows current settings")
	panel._on_font_selected(0)
	panel._on_scale_selected(3)
	_check(s.font_style == "original" and s.text_scale == 2.0, "options panel changes settings")
	_check(is_equal_approx(panel._look_speed.value, 1.0) and panel._move_value.text == "1.0x", "speed sliders show current settings")
	# Setting Range.value from code doesn't emit value_changed synchronously here;
	# emit it the way a drag does.
	panel._look_speed.value_changed.emit(0.5)
	panel._move_speed.value_changed.emit(3.0)
	_check(is_equal_approx(s.mouse_look_speed, 0.5) and is_equal_approx(s.camera_move_speed, 3.0) and panel._look_value.text == "0.5x", "speed sliders change settings")
	_check(panel._window.selected == 0 and panel._ui_scale.selected == 0, "display rows show windowed / auto")
	panel._window.item_selected.emit(1)
	panel._ui_scale.item_selected.emit(3)
	_check(s.window_mode == "fullscreen" and s.ui_scale == 2.0, "display rows change settings")
	_check(panel._tabs.get_tab_count() == 2 and panel._tabs.get_tab_title(0) == "General" and panel._tabs.get_tab_title(1) == "Advanced graphics", "options in General / Advanced graphics tabs")
	_check(panel._tabs.get_tab_control(0).is_ancestor_of(panel._aspect) and panel._tabs.get_tab_control(0).is_ancestor_of(panel._preview), "text and display options on General")
	_check(panel._tabs.get_tab_control(1).is_ancestor_of(panel._shadow_res) and panel._tabs.get_tab_control(1).is_ancestor_of(panel._prop_shadows), "graphics options on Advanced graphics")
	_check(panel._aspect.selected == 0, "aspect row shows the display's own")
	panel._aspect.item_selected.emit(1)
	_check(is_equal_approx(s.aspect_ratio, 4.0 / 3.0), "aspect row sets 4:3")
	_check(not panel._modern_lighting.button_pressed and not panel._modern_shadows.button_pressed, "experimental options off by default")
	_check(panel._prop_shadows.disabled and not panel._prop_shadows.button_pressed, "prop shadows off, disabled without character shadows")
	panel._modern_shadows.toggled.emit(true)
	_check(s.modern_shadows, "shadows checkbox sets the setting")
	_check(not panel._prop_shadows.disabled, "prop shadows enabled with character shadows")
	panel._prop_shadows.toggled.emit(true)
	_check(s.prop_shadows, "prop shadows checkbox sets the setting")
	_check(not panel._modern_water.button_pressed, "modern water off by default")
	_check(not panel._normal_maps.button_pressed, "generated normal maps off by default")
	panel._normal_maps.toggled.emit(true)
	_check(s.generated_normal_maps, "normal maps checkbox sets the setting")
	panel._modern_water.toggled.emit(true)
	_check(s.modern_water, "water checkbox sets the setting")
	_check(panel._shadow_res.selected == 2 and not panel._ambient_occlusion.button_pressed, "shadow row shows High, AO off")
	panel._shadow_res.item_selected.emit(1)
	panel._ambient_occlusion.toggled.emit(true)
	_check(s.shadow_resolution == 4096 and s.ambient_occlusion, "shadow row / AO checkbox change settings")
	_check(not panel._free_camera.button_pressed, "free camera off by default")
	panel._free_camera.toggled.emit(true)
	_check(s.debug_free_camera, "free camera checkbox sets the debug setting")
	var reread: Node = load("res://scripts/game_settings.gd").new()
	reread.path = s.path
	reread.load_settings()
	_check(reread.debug_free_camera, "free camera setting persists")
	reread.free()
	panel.free()
	DirAccess.remove_absolute(s.path)
	s.free()
