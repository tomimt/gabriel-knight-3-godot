extends Control
class_name GK3TimeblockScreen

# GK3TimeblockScreen — the "Day 1, 10 AM" card between timeblocks (gengine
# TimeblockScreen). A 640x480 layout scaled to fit the window:
#   background  TBT<tb>.BMP
#   text        D<tb>.SEQ sprite sequence (15 fps), at a per-timeblock spot
#               measured from the bottom-left corner
#   buttons     TB_CONT (Continue, also C/Esc) and TB_SAVE (_U/_D/_H/_X bitmaps)
# The clock sound plays when it opens (unless loading a save).

signal continued
signal save_pressed

const LAYOUT_SIZE := Vector2(640, 480)
const SEQUENCE_FPS := 15.0
# gengine timeblockTextPositions (bottom-left offsets of the text sequence).
const TEXT_POSITIONS := {
	"110A": Vector2(14, 64), "112P": Vector2(14, 63), "102P": Vector2(8, 63), "104P": Vector2(14, 63),
	"106P": Vector2(14, 64), "202A": Vector2(14, 64), "207A": Vector2(14, 64), "210A": Vector2(14, 65),
	"212P": Vector2(14, 64), "202P": Vector2(14, 63), "205P": Vector2(14, 64), "307A": Vector2(14, 64),
	"310A": Vector2(14, 63), "312P": Vector2(13, 64), "303P": Vector2(14, 64), "306P": Vector2(14, 64),
	"309P": Vector2(14, 64),
}

var texture_loader := Callable()    # name -> Texture2D or null
var text_loader := Callable()       # asset name -> String ("" if missing)
var play_sound := Callable()        # sound name -> void
var save_available := false

var _canvas: Control
var _background: TextureRect
var _text: TextureRect
var _continue: TextureButton
var _save: TextureButton
var _frames: Array = []
var _anim_time := 0.0
var _timer := 0.0                   # > 0: continues by itself, buttons disabled


func _init() -> void:
	name = "TimeblockScreen"
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	visible = false
	var black := ColorRect.new()
	black.color = Color.BLACK
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(black)
	_canvas = Control.new()
	_canvas.size = LAYOUT_SIZE
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_canvas)
	_background = TextureRect.new()
	_background.size = LAYOUT_SIZE
	_background.stretch_mode = TextureRect.STRETCH_SCALE
	_background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.add_child(_background)
	_text = TextureRect.new()
	_text.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.add_child(_text)
	_continue = TextureButton.new()
	_continue.name = "Continue"
	_continue.pressed.connect(_on_continue)
	_canvas.add_child(_continue)
	_save = TextureButton.new()
	_save.name = "Save"
	_save.pressed.connect(func() -> void: save_pressed.emit())
	_canvas.add_child(_save)

func is_showing() -> bool:
	return visible

# Shows the card for `timeblock` (e.g. "102P"); emits `continued` on Continue.
# `timer` > 0 (new game: 5 s, gengine GEngine::StartGame) continues automatically.
func show_timeblock(timeblock: String, loading_save := false, timer := 0.0) -> void:
	var tb := timeblock.to_upper()
	_background.texture = _tex("TBT%s" % tb)
	_frames = _load_sequence("D%s.SEQ" % tb)
	_anim_time = float(_frames.size() - 1) if loading_save else 0.0
	_text.visible = not _frames.is_empty()
	_set_text_frame()
	var text_size: Vector2 = _text.texture.get_size() if _text.texture != null else Vector2.ZERO
	var offset: Vector2 = TEXT_POSITIONS.get(tb, Vector2.ZERO)
	_text.position = Vector2(offset.x, LAYOUT_SIZE.y - offset.y - text_size.y)
	_setup_button(_continue, "TB_CONT", Vector2(90, 16))
	_setup_button(_save, "TB_SAVE", Vector2(180, 16))
	_save.disabled = not save_available or timer > 0.0
	_timer = timer
	_continue.disabled = timer > 0.0
	# gengine TimeblockScreen::Show: on a timer (the new-game card) the buttons are
	# hidden, not just disabled; the card continues by itself.
	_continue.visible = timer <= 0.0
	_save.visible = timer <= 0.0
	if not loading_save and play_sound.is_valid():
		play_sound.call("CLOCKTIMEBLOCK.WAV")
	visible = true
	_layout()

func _tex(texture_name: String) -> Texture2D:
	return texture_loader.call(texture_name) if texture_loader.is_valid() else null

func _load_sequence(asset: String) -> Array:
	var frames := []
	var text: String = text_loader.call(asset) if text_loader.is_valid() else ""
	for raw_line in text.split("\n"):
		var line := raw_line.strip_edges()
		var eq := line.find("=")
		if eq > 0 and line.substr(0, eq).strip_edges().to_lower() == "sprite list":
			for sprite in line.substr(eq + 1).split(","):
				var tex := _tex(sprite.strip_edges())
				if tex != null:
					frames.append(tex)
	return frames

func _setup_button(button: TextureButton, prefix: String, bottom_left: Vector2) -> void:
	button.texture_normal = _tex(prefix + "_U")
	button.texture_pressed = _tex(prefix + "_D")
	button.texture_hover = _tex(prefix + "_H")
	button.texture_disabled = _tex(prefix + "_X")
	var s: Vector2 = button.texture_normal.get_size() if button.texture_normal != null else Vector2(80, 26)
	button.size = s
	button.position = Vector2(bottom_left.x, LAYOUT_SIZE.y - bottom_left.y - s.y)
	button.disabled = false

func _set_text_frame() -> void:
	if _frames.is_empty():
		_text.texture = null
		return
	_text.texture = _frames[clampi(int(_anim_time), 0, _frames.size() - 1)]
	_text.size = _text.texture.get_size()

func _process(delta: float) -> void:
	if not visible:
		return
	_layout()
	if not _frames.is_empty():
		_anim_time += SEQUENCE_FPS * delta
		_set_text_frame()
	if _timer > 0.0:
		_timer -= delta
		if _timer <= 0.0:
			_on_continue()

# Scale the 640x480 layout to fit, centered (letterboxed).
func _layout() -> void:
	var view := get_viewport_rect().size if is_inside_tree() else LAYOUT_SIZE
	var s := minf(view.x / LAYOUT_SIZE.x, view.y / LAYOUT_SIZE.y)
	_canvas.scale = Vector2(s, s)
	_canvas.position = (view - LAYOUT_SIZE * s) * 0.5

func _unhandled_key_input(event: InputEvent) -> void:
	if visible and event.is_pressed() and not event.is_echo():
		var key := (event as InputEventKey).physical_keycode
		if key == KEY_S and not _save.disabled:
			get_viewport().set_input_as_handled()
			save_pressed.emit()
		elif (key == KEY_C or key == KEY_ESCAPE) and not _continue.disabled:
			get_viewport().set_input_as_handled()
			_on_continue()

func _on_continue() -> void:
	if not visible:
		return
	visible = false
	continued.emit()
