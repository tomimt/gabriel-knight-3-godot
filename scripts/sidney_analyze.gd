extends RefCounted
class_name GK3SidneyAnalyze

# GK3SidneyAnalyze — Sidney's Analyze subscreen: files, images, text, the map
# (GK3SidneyMap: the LSR chain) and the anagram parser (GK3SidneyAnagram).
# Ported from GK3.exe (analysis doc, "Sidney Analyze"); gengine SidneyAnalyze
# gave the structure, layouts and clip placement.
#
# - Analyzing a file (FUN_0061edd2) sets bit <file number> of SidAnalyzed (the
#   exe's "has been analyzed" record), then by file:
#     1-11 AnalyzeKPrint, 12-19 AnalyzeUPrint, 33-37 AnalyzeLicense
#     21/22/23 Parchment 1 / 2 / Poussin: the image + AnalyzeParch1/2 / AnalyzePous
#     24 AnalyzeTemp
#     25 Teniers: the image + AnalyzePous; first time 02o3h2zq32 + AnalyzedBasePainting3
#     26 AnalyzeHermNote + e_sidney_analysis_symbols_from_serres
#     27 AnalyzeSUM, 28/29 AnalyzeTape
#     30 the Arcadia text + ArcadiaAnalysis
# - GRAPHIC > VIEW GEOMETRY plays the file's clip (AVIs in Data, green-keyed),
#   then its final image (FUN_0062201b): the Geometry* message, the shapes it
#   finds (added with the "input complete" popup typing Shape*; FUN_0061f79d),
#   the score and the AnalyzedGeom* flag. The Teniers runs four clips with
#   messages between them; the first time, 02o2f2zq37.
# - ROTATE SHAPE (Parchment 2), ZOOM & CLARIFY (Poussin / Teniers), EXTRACT
#   ANOMALIES (Parchment 1) and ANALYZE TEXT (Parchment 2) follow FUN_0062282a /
#   FUN_006225ab / FUN_0061febd / FUN_0061fd52: messages, scores, flags,
#   BLUE_APPLES_RIDDLE, the Arcadia text file and the verse.
# - The map (file 20): START ANALYSIS shows it (FUN_006384c0) and analyzes the
#   points (FUN_00637091); GRAPHIC > USE / ERASE SHAPE and the MAP menu
#   (FUN_00635b1e) drive GK3SidneyMap.
# - TEXT > ANAGRAM PARSER (FUN_0061f640): from timeblock 312P on (index 14),
#   otherwise 02o3h2z951.

const KEY_COLOR := Color(3.0 / 255.0, 251.0 / 255.0, 3.0 / 255.0)   # clip transparency
const GREEN_KEY := Color(0, 1, 0)                                     # TENIERGEO* images
const PARCH1 := 20
const PARCH2 := 21
const POUSSIN := 22
const TENIERS_TEMP := 23
const TENIERS := 24
const HERM := 25
const SUM := 26
const ARCADIA := 29
const MAP := 19
const SHAPES := { "triangle": 37, "circle": 38, "square": 39, "hexagram": 40 }
# FUN_0064a616: flags 0x5c..0x68 in order; LSRState counts the leading set ones.
const LSR_SIGNS := ["Aquarius", "Pisces", "Aries", "Taurus", "Gemini", "Cancer", "Leo", "Virgo",
	"Libra", "Scorpio", "Ophiuchus", "Sagittarius", "Capricorn"]
const ANAGRAM_TIMEBLOCK := 14      # FUN_0061f640: timeblock index >= 14 (312P)

var screen: GK3SidneyScreen
var files: GK3SidneyFiles
var get_flag := Callable()
var set_flag := Callable()        # (name)
var get_var := Callable()
var set_var := Callable()         # (name, value)
var change_score := Callable()
var add_item := Callable()        # (item)
var ego_name := Callable()
var load_video := Callable()      # (AVI name) -> VideoStream (null if unavailable)
var open_translate := Callable()  # (file id)
var set_item := Callable()        # (item, has): Grace's inventory (FUN_004ad791 GraceHas / NotPlaced)
var has_item := Callable()        # (item) -> bool: the ego has it
var noun_verb_count := Callable() # (noun, verb) -> int
var map := GK3SidneyMap.new()
var anagram := GK3SidneyAnagram.new()

var file_id := -1
var state := "empty"              # empty / pre / image / text / audio / map

var _root: Control
var _bar: GK3SidneyScreen.SidMenuBar
var _menus := {}
var _analyze_button: GK3SidneyScreen.SidButton
var _preview: Control
var _preview_label: Label
var _preview_icon: TextureRect
var _image: TextureRect
var _overlays: Array = []          # [TextureRect] final images over the base image
var _video: VideoStreamPlayer
var _video_done := Callable()
var _text_window: Control
var _text_label: Label
var _text_name: Label
var popup: GK3SidneyScreen.SidPopup
var popup2: GK3SidneyScreen.SidPopup
var _timers: Array = []            # [[seconds, callable]]
var busy := false                  # a clip or timed sequence is running


func _flag(name: String) -> bool:
	return get_flag.is_valid() and bool(get_flag.call(name))

func _set_on(name: String) -> void:
	if set_flag.is_valid():
		set_flag.call(name)

func _score(event: String) -> void:
	if change_score.is_valid():
		change_score.call(event)

func _t(key: String) -> String:
	return screen.text("Analyze Screen", key)

# FUN_0064a616: set an LSR sign flag; LSRState = how many signs from Aquarius on
# are set without a gap.
func lsr_flag(sign: String) -> void:
	_set_on(sign)
	var n := 0
	for s in LSR_SIGNS:
		if not _flag(s):
			break
		n += 1
	if set_var.is_valid():
		set_var.call("LSRState", n)

func _after(seconds: float, callback: Callable) -> void:
	_timers.append([seconds, callback])

func analyzed_bit(id: int) -> bool:
	return get_var.is_valid() and (int(get_var.call("SidAnalyzed")) & (1 << (id + 1))) != 0

func _mark_analyzed(id: int) -> bool:
	var was := analyzed_bit(id)
	if get_var.is_valid() and set_var.is_valid():
		set_var.call("SidAnalyzed", int(get_var.call("SidAnalyzed")) | (1 << (id + 1)))
	if files != null:
		files.set_analyzed(id)
	return was


# ---- UI ----

func is_showing() -> bool:
	return _root != null and _root.visible

func build() -> void:
	if _root != null:
		return
	_root = screen.make_subscreen("Analyze")
	var main_menu := screen.make_main_menu_button(_root, hide)
	_image = TextureRect.new()
	_image.position = Vector2(10, 50)
	_image.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_image.visible = false
	_root.add_child(_image)
	_video = VideoStreamPlayer.new()
	_video.expand = true
	_video.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_video.material = _key_material(KEY_COLOR)
	_video.visible = false
	_video.finished.connect(_on_video_finished)
	_root.add_child(_video)
	map.analyze = self
	map.build(_root)
	_bar = GK3SidneyScreen.SidMenuBar.new(screen, _t("ScreenName"))
	_bar.next_dropdown_x = 24.0
	_bar.dropdown_spacing = 26.0
	screen.add_menu_bar(_root, _bar)
	var m := _bar.add_dropdown(_t("Menu1Name"))
	_bar.add_choice(m, _t("MenuItem1"), func() -> void: screen.show_files(func(id: int) -> void: open_file(id)))
	_menus.file = m
	m = _bar.add_dropdown(_t("Menu2Name"))
	_bar.add_choice(m, _t("Menu2Item1"), extract_anomalies)
	_bar.add_choice(m, _t("Menu2Item2"), translate_file)
	_bar.add_choice(m, _t("Menu2Item3"), anagram_parser)
	_bar.add_choice(m, _t("Menu2Item4"), analyze_text)
	_menus.text = m
	m = _bar.add_dropdown(_t("Menu3Name"))
	_bar.add_choice(m, _t("Menu3Item1"), view_geometry)
	_bar.add_choice(m, _t("Menu3Item2"), rotate_shape)
	_bar.add_choice(m, _t("Menu3Item3"), zoom_clarify)
	_bar.add_separator(m)
	_bar.add_choice(m, _t("Menu3Item5"), func() -> void:
		if state == "map":
			map.use_shape())
	_bar.add_choice(m, _t("Menu3Item7"), func() -> void:
		if state == "map":
			map.erase_shape())
	_menus.graphic = m
	m = _bar.add_dropdown(_t("Menu4Name"))
	_bar.add_choice(m, _t("Menu4Item1"), map.enter_points)
	_bar.add_choice(m, _t("Menu4Item2"), map.clear_points)
	_bar.add_separator(m)
	_bar.add_choice(m, _t("Menu4Item4"), map.draw_grid)
	_bar.add_choice(m, _t("Menu4Item5"), map.erase_grid)
	_menus.map = m
	_analyze_button = GK3SidneyScreen.SidButton.new(screen, _t("MenuItem2"), "SID_TEXT_18", "SID_TEXT_18_UL")
	_analyze_button.size.x = screen.text_width(_t("MenuItem2"), "SID_TEXT_18") + 12.0
	_analyze_button.position = Vector2(main_menu.position.x - 10.0 - _analyze_button.size.x, main_menu.position.y)
	_analyze_button.activated.connect(analyze)
	_root.add_child(_analyze_button)
	# File preview (gengine CreateFilePreviewWindow at (40, 203) from the bottom).
	_preview = screen.make_window(_root, Vector2(153, 167), Vector2(40, 480 - 203 - 167))
	(_preview.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 128.0 / 255.0)
	screen.make_divider(_preview, 17)
	_preview_label = screen.make_label(_preview, "", "SID_TEXT_14", Vector2(8, 2), Vector2(137, 14))
	_preview_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_preview_icon = TextureRect.new()
	_preview_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_preview.add_child(_preview_icon)
	_preview.visible = false
	# Arcadia text window: 300x70, centered, 15 px up (FUN_0061edd2).
	_text_window = screen.make_window(_root, Vector2(300, 104), ((GK3SidneyScreen.DESKTOP_SIZE - Vector2(300, 104)) / 2.0).floor())
	(_text_window.get_child(0) as GK3SidneyScreen.Box).center = Color(0, 0, 0, 128.0 / 255.0)
	screen.make_divider(_text_window, 17)
	_text_name = screen.make_label(_text_window, "", "SID_TEXT_14", Vector2(8, 2), Vector2(284, 14))
	_text_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_text_label = screen.make_label(_text_window, "", "SID_TEXT_14", Vector2(0, 17), Vector2(300, 87))
	_text_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_text_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_text_window.visible = false
	anagram.analyze = self
	anagram.build(_root)
	popup = screen.make_popup(_root)
	popup2 = screen.make_popup(_root)
	_set_state("empty")

static func _key_material(key: Color) -> ShaderMaterial:
	var shader := Shader.new()
	shader.code = """shader_type canvas_item;
uniform vec4 key_color;
void fragment() {
	vec4 c = texture(TEXTURE, UV);
	if (distance(c.rgb, key_color.rgb) < 0.12) { discard; }
	COLOR = c * COLOR;
}"""
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("key_color", key)
	return mat

func _not_yet() -> void:
	_message("NotImplemented", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER)

func show(open_id := -1) -> void:
	build()
	_root.visible = true
	if open_id >= 0 and open_id != file_id:
		open_file(open_id)
	else:
		_set_state(state)

func hide() -> void:
	if _root != null:
		_root.visible = false
		popup.hide_popup()
		popup2.hide_popup()
		anagram.close()
		screen.hide_file_windows()

func open_file(id: int) -> void:
	build()
	file_id = id
	if not GK3SidneyFiles.FILES.has(id):
		_set_state("empty")
	elif not analyzed_bit(id) and not (files != null and files.is_analyzed(id)):
		_set_state("pre")
	else:
		_set_state(_state_for(id))

static func _state_for(id: int) -> String:
	if id == MAP:
		return "map"
	match GK3SidneyFiles.file_type(id):
		GK3SidneyFiles.TYPE_IMAGE:
			return "image"
		GK3SidneyFiles.TYPE_TEXT:
			return "text"
		GK3SidneyFiles.TYPE_AUDIO:
			return "audio"
	return "pre"

func _set_state(new_state: String) -> void:
	state = new_state
	_preview.visible = false
	_image.visible = false
	_text_window.visible = false
	_clear_overlays()
	_video.stop()
	_video.visible = false
	map.set_visible(false)
	anagram.close()
	_bar.set_dropdown_enabled(_menus.file, true)
	for key in ["text", "graphic", "map"]:
		_bar.set_dropdown_enabled(_menus[key], false)
	match state:
		"pre", "audio":
			_show_preview()
			if state == "audio":
				_enable_text([false, true, false, false])
		"map":
			_enter_map()
		"image":
			_enter_image()
		"text":
			_enter_text()
	_analyze_button.set_enabled(state != "empty")

func _enable_text(items: Array) -> void:
	_bar.set_dropdown_enabled(_menus.text, true)
	for i in items.size():
		_bar.set_choice_enabled(_menus.text, i, bool(items[i]))

func _enable_graphic(items: Array) -> void:
	_bar.set_dropdown_enabled(_menus.graphic, true)
	for i in items.size():
		_bar.set_choice_enabled(_menus.graphic, i, bool(items[i]))

func _show_preview() -> void:
	_preview.visible = file_id >= 0
	if file_id < 0:
		return
	_preview_label.text = files.display_name(file_id) if files != null else ""
	var item := GK3SidneyFiles.inventory_item(file_id)
	var icon: Texture2D = null
	if item != "":
		icon = screen.texture(item + "9")
	if icon == null:
		icon = screen.texture("SIDFILE_9")
	_preview_icon.texture = icon
	if icon != null:
		_preview_icon.size = icon.get_size()
		_preview_icon.position = ((Vector2(153, 150) - icon.get_size()) / 2.0 + Vector2(0, 17)).floor()

func _show_image(texture_name: String, pos: Vector2) -> void:
	_image.texture = screen.texture(texture_name)
	_image.position = pos
	if _image.texture != null:
		_image.size = _image.texture.get_size()
	_image.visible = true

# gengine AnalyzeImage_EnterState (menu items per file).
func _enter_image() -> void:
	match file_id:
		PARCH1:
			_show_image("PARCHMENT1_BASE", Vector2(10, 50))
			_enable_text([true, false, false, false])
			_enable_graphic([true, false, false, false, false])
		PARCH2:
			_show_image("PARCHMENT2_BASE", Vector2(10, 50))
			_enable_text([false, false, false, true])
			_enable_graphic([true, true, false, false, false])
		POUSSIN:
			_show_image("POUSSIN", Vector2(10, 107))
			_enable_graphic([true, false, true, false, false])
		TENIERS:
			_show_image("TENIERS", Vector2(10, 50))
			_enable_graphic([true, false, true, false, false])
		SUM:
			_show_preview()
			_enable_text([false, true, false, false])
		_:
			_show_preview()

# FUN_006384c0: both maps; TEXT off, MAP on, GRAPHIC only USE / ERASE SHAPE
# (when there are shape files).
func _enter_map() -> void:
	map.rebuild_from_flags()
	map.set_visible(true)
	var shapes := map.has_shapes()
	_enable_graphic([false, false, false, shapes, shapes])
	_bar.set_dropdown_enabled(_menus.map, true)

func _enter_text() -> void:
	_text_window.visible = true
	_text_name.text = files.display_name(file_id) if files != null else ""
	if file_id == ARCADIA:
		_text_label.text = _t("ArcadiaText") if _flag("ArcadiaComplete") else _t("ArcadiaText2")
		_enable_text([false, true, true, false])

# Popup position: offset of its center from the desktop center (gengine's
# offsets have y up; pass them as they are).
func _message(key: String, gengine_offset := Vector2.ZERO, align := HORIZONTAL_ALIGNMENT_LEFT, no_buttons := false) -> void:
	popup.reset()
	popup.set_text(_t(key), align)
	popup.set_window_position(Vector2(gengine_offset.x, -gengine_offset.y))
	if no_buttons:
		popup.show_no_button()
	else:
		popup.show_ok()


# ---- Analyze button (FUN_0061edd2) ----

func analyze() -> void:
	if file_id < 0 or busy:
		return
	var n := file_id + 1
	var first := not _mark_analyzed(file_id)
	var target := _state_for(file_id)
	if target != state and target != "pre":
		_set_state(target)
	if n >= 1 and n <= 11:
		_message("AnalyzeKPrint", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
	elif n >= 12 and n <= 19:
		_message("AnalyzeUPrint", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
	elif n >= 33 and n <= 37:
		_message("AnalyzeLicense", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
	else:
		match file_id:
			PARCH1:
				_message("AnalyzeParch1")
			PARCH2:
				_message("AnalyzeParch2")
			POUSSIN:
				_message("AnalyzePous")
			TENIERS_TEMP:
				_message("AnalyzeTemp", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
			TENIERS:
				_message("AnalyzePous")
				if first:
					screen.run_dialogue("02o3h2zq32", 1)
					_set_on("AnalyzedBasePainting3")
			HERM:
				_message("AnalyzeHermNote", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
				_score("e_sidney_analysis_symbols_from_serres")
			SUM:
				_message("AnalyzeSUM", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
			27, 28:
				_message("AnalyzeTape", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
			ARCADIA:
				_message("ArcadiaAnalysis")
			MAP:
				map.analyze_points()
			_:
				_message("AnalyzeSidFile", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER)


# ---- Clips ----

func _play(avi: String, rect: Rect2, done: Callable) -> void:
	busy = true
	var stream: VideoStream = load_video.call(avi) as VideoStream if load_video.is_valid() else null
	_video_done = done
	if stream == null:
		_after(0.5, _on_video_finished)   # no clip: go straight to the result
		return
	_video.stream = stream
	_video.position = rect.position
	_video.size = rect.size
	_video.visible = true
	_video.play()

func _on_video_finished() -> void:
	_video.stop()
	_video.visible = false
	var done := _video_done
	_video_done = Callable()
	busy = false
	if done.is_valid():
		done.call()

func _overlay(texture_name: String, rect: Rect2, key := Color(-1, 0, 0)) -> TextureRect:
	var r := TextureRect.new()
	r.texture = screen.texture(texture_name)
	r.position = rect.position
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if r.texture != null:
		r.size = r.texture.get_size()
	if key.r >= 0.0:
		r.material = _key_material(key)
	_root.add_child(r)
	_root.move_child(r, _image.get_index() + 1)
	_overlays.append(r)
	return r

func _clear_overlays() -> void:
	for r in _overlays:
		(r as Node).queue_free()
	_overlays.clear()

func _image_rect() -> Rect2:
	return Rect2(_image.position, _image.size)

func _add_shape(shape: String) -> void:
	var id: int = SHAPES[shape]
	if files == null or files.has_file(id):
		return
	files.add_file(id)
	screen.show_input_popup(screen.text("AddData Screen", "InputComplete"), screen.text("AddData Screen", "InputPrompt"),
		_t("Shape" + shape.capitalize()))


# ---- GRAPHIC menu ----

func view_geometry() -> void:
	if busy:
		return
	match file_id:
		PARCH1:
			_play("Parch1Geo.avi", _image_rect(), func() -> void:
				_overlay("GEOMPARCH1FINAL", _image_rect())
				_message("GeometryParch1", Vector2(180, -4), HORIZONTAL_ALIGNMENT_CENTER)
				_add_shape("triangle")
				_score("e_sidney_analysis_gemoetry_parch1")
				_set_on("AnalyzedGeomParchment1"))
		PARCH2:
			_play("Parch2Geo.avi", _image_rect(), func() -> void:
				_overlay("GEOMPARCH2FINAL", _image_rect())
				_message("GeometryParch2", Vector2(180, -4), HORIZONTAL_ALIGNMENT_CENTER)
				_add_shape("circle")
				_add_shape("square")
				_score("e_sidney_analysis_gemoetry_parch2")
				_set_on("AnalyzedGeomParchment2"))
		POUSSIN:
			var r := Rect2(_image.position + Vector2(-8, -68), Vector2(431, 350))
			_play("Poussingeo.avi", r, func() -> void:
				_overlay("GEOMPOUSSINFINAL", r)
				_message("GeometryPous", Vector2(180, 0), HORIZONTAL_ALIGNMENT_CENTER)
				_set_on("SavedHexagram")
				_add_shape("hexagram")
				_score("e_sidney_analysis_gemoetry_poussin")
				_set_on("AnalyzedGeomPainting1"))
		TENIERS:
			_teniers_geometry()

func _teniers_geometry() -> void:
	var r := Rect2(_image.position + Vector2(0, -20), Vector2(464, 350))
	var pos := Vector2(190, -160)
	_message("GeometryTenier1", pos, HORIZONTAL_ALIGNMENT_CENTER, true)
	_play("TenierGeoA.avi", r, func() -> void:
		var a := _overlay("TENIERGEOA", r, GREEN_KEY)
		_message("GeometryTenier2", pos, HORIZONTAL_ALIGNMENT_CENTER, true)
		busy = true
		_after(4.0, func() -> void:
			_play("TenierGeob.avi", r, func() -> void:
				a.texture = screen.texture("TENIERGEOB")
				_message("GeometryTenier3", pos, HORIZONTAL_ALIGNMENT_CENTER, true)
				busy = true
				_after(4.0, func() -> void:
					a.texture = screen.texture("TENIERGEOC")
					screen.sound("SIDBUTTON4.WAV")
					_message("GeometryTenier4", pos, HORIZONTAL_ALIGNMENT_CENTER, true)
					_after(4.0, func() -> void:
						_play("TenierGeoD.avi", r, func() -> void:
							_overlay("GEOMTENNIERSFINAL", r)
							_message("GeometryTenier5", Vector2(190, -164), HORIZONTAL_ALIGNMENT_CENTER)
							if not _flag("AnalyzedGeomPainting3"):
								screen.run_dialogue("02o2f2zq37", 2)
								_set_on("AnalyzedGeomPainting3")))))))

func rotate_shape() -> void:
	if busy or file_id != PARCH2:
		return
	_play("parch2zoom.avi", _image_rect(), func() -> void:
		popup.reset()
		popup.set_text(_t("RotateParch2"), HORIZONTAL_ALIGNMENT_CENTER)
		_popup_image(popup, "ZION_ROT")
		popup.set_window_position(Vector2(-112, 0))
		popup.show_ok()
		_score("e_sidney_analysis_view_rotation_parch2")
		screen.run_dialogue("02oev2z4L1", 1))

func _popup_image(p: GK3SidneyScreen.SidPopup, texture_name: String) -> void:
	var tex := screen.texture(texture_name)
	p.image.texture = tex
	p.image.visible = tex != null
	if tex != null:
		p.image.size = tex.get_size()
		p.set_window_size(Vector2(tex.get_width() + 20.0, p.window.size.y + tex.get_height()))

func zoom_clarify() -> void:
	if busy:
		return
	if file_id == POUSSIN:
		_play("poussinzoom.avi", _image_rect(), func() -> void:
			popup.reset()
			popup.set_text(_t("SaveArcadia"), HORIZONTAL_ALIGNMENT_CENTER)
			_popup_image(popup, "POUSSIN_ZOOM")
			popup.set_window_position(Vector2(-106, 0))
			popup.set_button_texts({ "yes": _t("YesButton"), "no": _t("NoButton") })
			popup.show_yes_no(func() -> void:
				if files != null:
					files.add_file(ARCADIA)
				_set_on("SavedArcadiaText")
				_message("SavingArcadia", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER))
			_score("e_sidney_analysis_view_words_poussin"))
	elif file_id == TENIERS:
		_play("Tenierzoom.avi", _image_rect(), func() -> void:
			popup.reset()
			popup.set_text(_t("GetVerse"), HORIZONTAL_ALIGNMENT_CENTER)
			_popup_image(popup, "TENIERS_ZOOM")
			popup.set_window_position(Vector2(-78, -37))
			popup.set_button_texts({ "yes": _t("YesButton"), "no": _t("NoButton") })
			popup.show_yes_no(func() -> void:
				screen.sound("SIDMODEM.WAV")
				_message("RetrieveVerse", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
				busy = true
				_after(6.0, func() -> void:
					busy = false
					_message("Verse")
					screen.run_dialogue("02ocb2zq35", 1)))
			_score("e_sidney_analysis_view_words_tenier"))


# ---- TEXT menu ----

# FUN_0061febd (Parchment 1) / FUN_0061fd52 (Parchment 2): language choice.
func _language_choice(prompt: String, french: Callable) -> void:
	popup2.reset()
	popup2.set_text(_t(prompt))
	popup2.set_button_texts({ "left": _t("French"), "center": _t("English"), "right": _t("Latin") })
	popup2.show_three(func(i: int) -> void:
		if i == 0:
			popup2.hide_popup()
			french.call()
		elif i == 1:
			_message("ParchEnglish", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER)
		else:
			_message("ParchLatin", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER))

func extract_anomalies() -> void:
	if busy or file_id != PARCH1:
		return
	_language_choice("ExtractParch1", func() -> void:
		_message("Parch1French")
		if not _flag("PlayedParch1FrenchMsg"):
			_set_on("PlayedParch1FrenchMsg")
			_score("e_sidney_analysis_anomalies_parch1")
			screen.run_dialogue("02ocr2zmx3", 1))

func analyze_text() -> void:
	if busy or file_id != PARCH2:
		return
	busy = true
	screen.sound("SIDMODEM.WAV")
	_message("Text1Parch2", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
	_after(3.0, func() -> void:
		_message("Text2Parch2", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
		_after(3.0, func() -> void:
			_message("Text3Parch2", Vector2.ZERO, HORIZONTAL_ALIGNMENT_CENTER, true)
			_after(3.0, func() -> void:
				popup.hide_popup()
				busy = false
				_language_choice("Text4Parch2", func() -> void:
					_message("Parch2French")
					if not _flag("GotThemApples"):
						_set_on("GotThemApples")
						_score("e_sidney_analysis_anomalies_parch2")
						screen.run_dialogue("02ocr2z4l3", 2)
						if add_item.is_valid():
							add_item.call("BLUE_APPLES_RIDDLE")))))

func translate_file() -> void:
	if open_translate.is_valid() and file_id >= 0:
		open_translate.call(file_id)

# Anagram parser (FUN_0061f640): from timeblock index 14 (312P) on; before
# that 02o3h2z951. The text window hides while the parser shows.
func anagram_parser() -> void:
	if busy or file_id != ARCADIA:
		return
	var tb := GK3TimeblockRules.order_of(str(screen.get_timeblock.call())) + 1 if screen.get_timeblock.is_valid() else 0
	if tb < ANAGRAM_TIMEBLOCK:
		screen.run_dialogue("02o3h2z951", 1)
		return
	_text_window.visible = false
	anagram.open(_flag("ArcadiaComplete"), func() -> void:
		if state == "text":
			_text_window.visible = true)

func get_state() -> Dictionary:
	return { "file": file_id, "state": state, "map": map.get_state() }

func set_state(saved: Dictionary) -> void:
	file_id = int(saved.get("file", -1))
	state = str(saved.get("state", "empty"))
	map.set_state(saved.get("map", {}))

func advance(delta: float) -> void:
	map.advance(delta)
	anagram.advance(delta)
	if _timers.is_empty():
		return
	var due: Array = []
	for t in _timers:
		t[0] = float(t[0]) - delta
		if float(t[0]) <= 0.0:
			due.append(t)
	for t in due:
		_timers.erase(t)
		(t[1] as Callable).call()
