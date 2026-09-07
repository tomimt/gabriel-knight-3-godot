extends Control

signal action_selected

const ACTION_PLAY = "play"
const ACTION_RESTORE = "restore"
const ACTION_INTRO = "intro"
const ACTION_QUIT = "quit"
const PATH_CONFIG_FILE = "res://config/gabriel_knight_3_paths.cfg"
const ASSET_LOADER_SCRIPT = "res://scripts/asset_loader.gd"

const _MENU_BUTTON_ORDER = [ACTION_QUIT, ACTION_RESTORE, ACTION_PLAY, ACTION_INTRO]
const _MENU_BUTTON_IDS = {
	ACTION_PLAY: "TITLE_PLAY",
	ACTION_RESTORE: "TITLE_RESTORE",
	ACTION_INTRO: "TITLE_INTRO",
	ACTION_QUIT: "TITLE_QUIT",
}
const _MENU_BUTTON_NODE_NAMES = {
	ACTION_PLAY: "PlayButton",
	ACTION_RESTORE: "RestoreButton",
	ACTION_INTRO: "IntroButton",
	ACTION_QUIT: "QuitButton",
}

var selected_action := ""
var _status_label: Label
var _default_button: BaseButton
var _buttons: Array[BaseButton] = []
var _center_container: CenterContainer
var _fallback_panel: PanelContainer
var _background_art: TextureRect
var _gfx_overlay: Control
var _gfx_buttons := {}
var _asset_loader = null
var _game_data: Dictionary = {}
var _menu_music_player: AudioStreamPlayer
var _menu_music_stream: AudioStream
var _menu_music_name := ""

func _ready() -> void:
	top_level = true
	_create_ui()
	_apply_fullscreen_layout()
	if not get_viewport().is_connected("size_changed", Callable(self, "_on_viewport_size_changed")):
		get_viewport().size_changed.connect(_on_viewport_size_changed)
	grab_default_focus()
	call_deferred("_load_original_menu_graphics")

func _on_viewport_size_changed() -> void:
	_apply_fullscreen_layout()
	_layout_original_menu_buttons()

func _apply_fullscreen_layout() -> void:
	position = Vector2.ZERO
	size = get_viewport_rect().size

func grab_default_focus() -> void:
	if _default_button != null:
		_default_button.grab_focus()

func show_status(text: String) -> void:
	if _status_label != null:
		_status_label.text = text

func set_interaction_enabled(enabled: bool) -> void:
	for button in _buttons:
		button.disabled = not enabled
	if enabled:
		_start_menu_music_if_ready()
	else:
		_stop_menu_music()
	if enabled:
		grab_default_focus()

func _create_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	offset_left = 0.0
	offset_top = 0.0
	offset_right = 0.0
	offset_bottom = 0.0

	var backdrop := get_node_or_null("Backdrop") as ColorRect
	if backdrop == null:
		backdrop = ColorRect.new()
		backdrop.name = "Backdrop"
		backdrop.color = Color(0.03, 0.03, 0.03, 1.0)
		backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
		add_child(backdrop)

	_background_art = get_node_or_null("BackgroundArt") as TextureRect
	if _background_art == null:
		_background_art = TextureRect.new()
		_background_art.name = "BackgroundArt"
		_background_art.set_anchors_preset(Control.PRESET_FULL_RECT)
		_background_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_background_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_background_art.visible = false
		add_child(_background_art)

	_gfx_overlay = get_node_or_null("GfxOverlay") as Control
	if _gfx_overlay == null:
		_gfx_overlay = Control.new()
		_gfx_overlay.name = "GfxOverlay"
		_gfx_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
		_gfx_overlay.mouse_filter = Control.MOUSE_FILTER_PASS
		_gfx_overlay.visible = false
		add_child(_gfx_overlay)

	_center_container = get_node_or_null("CenterContainer") as CenterContainer
	if _center_container == null:
		_center_container = CenterContainer.new()
		_center_container.name = "CenterContainer"
		_center_container.set_anchors_preset(Control.PRESET_FULL_RECT)
		_center_container.mouse_filter = Control.MOUSE_FILTER_PASS
		add_child(_center_container)

	_fallback_panel = _center_container.get_node_or_null("Panel") as PanelContainer
	if _fallback_panel == null:
		_fallback_panel = PanelContainer.new()
		_fallback_panel.name = "Panel"
		_fallback_panel.custom_minimum_size = Vector2(420, 360)
		_center_container.add_child(_fallback_panel)

	var content := _fallback_panel.get_node_or_null("Content") as VBoxContainer
	if content == null:
		content = VBoxContainer.new()
		content.name = "Content"
		content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		content.size_flags_vertical = Control.SIZE_EXPAND_FILL
		content.alignment = BoxContainer.ALIGNMENT_CENTER
		content.add_theme_constant_override("separation", 12)
		_fallback_panel.add_child(content)

	var title := content.get_node_or_null("Title") as Label
	if title == null:
		title = Label.new()
		title.name = "Title"
		title.text = "Gabriel Knight 3"
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		title.add_theme_font_size_override("font_size", 34)
		content.add_child(title)

	var subtitle := content.get_node_or_null("Subtitle") as Label
	if subtitle == null:
		subtitle = Label.new()
		subtitle.name = "Subtitle"
		subtitle.text = "Blood of the Sacred, Blood of the Damned"
		subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		subtitle.add_theme_font_size_override("font_size", 16)
		content.add_child(subtitle)

	if content.get_node_or_null("HSeparator") == null:
		content.add_child(HSeparator.new())

	_default_button = _get_or_create_action_button(content, ACTION_PLAY, "New Game (P)")
	_get_or_create_action_button(content, ACTION_RESTORE, "Restore (R)")
	_get_or_create_action_button(content, ACTION_INTRO, "Intro (I)")
	_get_or_create_action_button(content, ACTION_QUIT, "Quit (Q)")

	_status_label = content.get_node_or_null("StatusLabel") as Label
	if _status_label == null:
		_status_label = Label.new()
		_status_label.name = "StatusLabel"
		_status_label.text = "Select an option"
		_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_status_label.custom_minimum_size = Vector2(360, 40)
		_status_label.modulate = Color(0.9, 0.9, 0.9, 1.0)
		content.add_child(_status_label)

func _get_or_create_action_button(parent: VBoxContainer, action: String, text: String) -> BaseButton:
	var node_name = str(_MENU_BUTTON_NODE_NAMES.get(action, ""))
	var button := parent.get_node_or_null(node_name) as BaseButton
	if button == null:
		button = _create_action_button(parent, text, action)
	else:
		button.focus_mode = Control.FOCUS_ALL
		button.pressed.connect(func() -> void:
			_on_action_pressed(action)
		)
		_buttons.append(button)
	return button

func _create_action_button(parent: VBoxContainer, text: String, action: String) -> BaseButton:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(300, 42)
	button.focus_mode = Control.FOCUS_ALL
	button.pressed.connect(func() -> void:
		_on_action_pressed(action)
	)
	_buttons.append(button)
	parent.add_child(button)
	return button

func _on_action_pressed(action: String) -> void:
	selected_action = action
	print("Title menu action selected: %s" % action)
	emit_signal("action_selected")

func _load_original_menu_graphics() -> void:
	show_status("Loading original menu graphics...")
	var loader_script = ResourceLoader.load(ASSET_LOADER_SCRIPT)
	if not loader_script:
		show_status("Select an option")
		return
	_asset_loader = loader_script.new()
	if not _asset_loader:
		show_status("Select an option")
		return

	var paths = _read_path_config()
	if paths.is_empty():
		show_status("Select an option")
		return

	if _asset_loader.has_method("set_lzo_helper_path") and str(paths.get("lzo_helper", "")) != "":
		_asset_loader.set_lzo_helper_path(str(paths.get("lzo_helper", "")))
	if _asset_loader.has_method("set_ffmpeg_path") and str(paths.get("ffmpeg", "")) != "":
		_asset_loader.set_ffmpeg_path(str(paths.get("ffmpeg", "")))

	var data_dir = str(paths.get("data_dir", ""))
	if data_dir == "" or not DirAccess.dir_exists_absolute(data_dir):
		show_status("Select an option")
		return

	_game_data = _asset_loader.load_game_data(data_dir)
	if not _game_data.get("ok", false):
		show_status("Select an option")
		return
	_prepare_menu_music()

	var background_texture = _load_menu_texture(_asset_loader, _game_data, "TITLE.BMP")
	if background_texture == null:
		show_status("Select an option")
		return

	var created_buttons = _build_original_menu_buttons(_asset_loader, _game_data)
	if not created_buttons:
		show_status("Select an option")
		return

	_background_art.texture = background_texture
	_background_art.visible = true
	_gfx_overlay.visible = true
	if _center_container != null:
		_center_container.visible = false
	show_status("Select an option")
	_layout_original_menu_buttons()
	if _gfx_buttons.has(ACTION_PLAY):
		_default_button = _gfx_buttons[ACTION_PLAY]
		grab_default_focus()
	_start_menu_music_if_ready()

func _build_original_menu_buttons(loader, game_data: Dictionary) -> bool:
	for action in _MENU_BUTTON_ORDER:
		var base_name = str(_MENU_BUTTON_IDS.get(action, ""))
		if base_name == "":
			return false
		var tex_up = _load_menu_texture(loader, game_data, base_name + "_U.BMP")
		var tex_down = _load_menu_texture(loader, game_data, base_name + "_D.BMP")
		var tex_hover = _load_menu_texture(loader, game_data, base_name + "_H.BMP")
		var tex_disabled = _load_menu_texture(loader, game_data, base_name + "_X.BMP")
		if tex_up == null or tex_down == null or tex_hover == null:
			return false

		var button = TextureButton.new()
		button.focus_mode = Control.FOCUS_ALL
		button.texture_normal = tex_up
		button.texture_pressed = tex_down
		button.texture_hover = tex_hover
		button.texture_focused = tex_hover
		if tex_disabled != null:
			button.texture_disabled = tex_disabled
		button.pressed.connect(_on_action_pressed.bind(action))
		button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		button.size = tex_up.get_size()
		_gfx_overlay.add_child(button)
		_buttons.append(button)
		_gfx_buttons[action] = button
	return true

func _layout_original_menu_buttons() -> void:
	if not _background_art.visible or _background_art.texture == null:
		return
	if _gfx_buttons.is_empty():
		return

	var viewport_size = get_viewport_rect().size
	var texture_size = _background_art.texture.get_size()
	if texture_size.x <= 0 or texture_size.y <= 0:
		return

	var scale_factor = min(viewport_size.x / texture_size.x, viewport_size.y / texture_size.y)
	var bg_size = texture_size * scale_factor
	var bg_origin = (viewport_size - bg_size) * 0.5

	var button_y = 27.0 + (bg_size.y - 480.0) * 0.0917
	var button_x = -33.0 - (bg_size.y - 480.0) * 0.16
	var spacing = round(min(18.0 + (bg_size.x - 640.0) * 0.15, 100.0))
	var right_edge = bg_origin.x + bg_size.x + button_x
	var baseline = bg_origin.y + bg_size.y - button_y

	for action in _MENU_BUTTON_ORDER:
		if not _gfx_buttons.has(action):
			continue
		var button: TextureButton = _gfx_buttons[action]
		var button_size = button.get_combined_minimum_size()
		if button_size.x <= 0.0 or button_size.y <= 0.0:
			button_size = button.size
		button.position = Vector2(right_edge - button_size.x, baseline - button_size.y)
		right_edge -= button_size.x + spacing

func _load_menu_texture(loader, game_data: Dictionary, asset_name: String) -> Texture2D:
	var bytes = loader.read_asset(game_data, asset_name)
	if bytes.is_empty():
		return null
	var image = loader.decode_gk3_texture(bytes)
	if image == null:
		return null
	return ImageTexture.create_from_image(image)

func _read_path_config() -> Dictionary:
	var config = ConfigFile.new()
	if config.load(PATH_CONFIG_FILE) != OK:
		return {}
	var data_dir = str(config.get_value("paths", "DataDir", "")).strip_edges()
	if data_dir == "":
		data_dir = str(config.get_value("paths", "data_dir", "")).strip_edges()
	if data_dir != "":
		data_dir = data_dir.replace("\\", "/").trim_suffix("/")
	var lzo_helper = str(config.get_value("paths", "LzoHelper", "")).strip_edges()
	if lzo_helper.begins_with("res://"):
		lzo_helper = ProjectSettings.globalize_path(lzo_helper)
	var ffmpeg = str(config.get_value("paths", "FFmpeg", "ffmpeg")).strip_edges()
	if ffmpeg.begins_with("res://"):
		ffmpeg = ProjectSettings.globalize_path(ffmpeg)
	return {
		"data_dir": data_dir,
		"lzo_helper": lzo_helper,
		"ffmpeg": ffmpeg,
	}

func _prepare_menu_music() -> void:
	if _asset_loader == null or _game_data.is_empty():
		return
	if _menu_music_stream != null:
		return

	var soundtrack_data = _asset_loader.read_asset(_game_data, "TITLETHEME.STK")
	if soundtrack_data.is_empty():
		return
	var soundtrack = _asset_loader.decode_gk3_soundtrack(soundtrack_data)
	if not soundtrack.get("ok", false):
		return

	for sound_name in soundtrack.get("sounds", []):
		var cue_name = str(sound_name).strip_edges()
		if cue_name == "":
			continue
		var resolved_name = _resolve_soundtrack_audio_asset_name(cue_name)
		if resolved_name == "":
			continue
		var audio_data = _asset_loader.read_asset(_game_data, resolved_name)
		if audio_data.is_empty():
			continue
		var stream = _asset_loader.decode_audio_stream(audio_data, resolved_name)
		if stream != null:
			_menu_music_stream = stream
			_menu_music_name = resolved_name
			print("Title menu music ready: %s" % _menu_music_name)
			return

	# Fallback: try well-known title music file names if cue names are symbolic.
	for guess in ["TITLETHEME.WAV", "THEME.WAV", "TITLE.WAV"]:
		var resolved_guess = _resolve_soundtrack_audio_asset_name(guess)
		if resolved_guess == "":
			continue
		var guess_data = _asset_loader.read_asset(_game_data, resolved_guess)
		if guess_data.is_empty():
			continue
		var guess_stream = _asset_loader.decode_audio_stream(guess_data, resolved_guess)
		if guess_stream != null:
			_menu_music_stream = guess_stream
			_menu_music_name = resolved_guess
			print("Title menu music fallback ready: %s" % _menu_music_name)
			return

func _resolve_soundtrack_audio_asset_name(cue_name: String) -> String:
	var candidate = cue_name.strip_edges().trim_prefix("\"").trim_suffix("\"")
	if candidate == "":
		return ""
	if not _asset_loader.find_asset(_game_data, candidate).is_empty():
		return candidate
	if not candidate.contains("."):
		for extension in [".WAV", ".wav", ".VOX", ".vox"]:
			var with_extension = candidate + extension
			if not _asset_loader.find_asset(_game_data, with_extension).is_empty():
				return with_extension
	# Cue names like "Theme" may not map directly to a file; skip them quietly.
	return ""

func _start_menu_music_if_ready() -> void:
	if _menu_music_stream == null:
		return
	if _menu_music_player == null:
		_menu_music_player = AudioStreamPlayer.new()
		_menu_music_player.name = "TitleMenuMusic"
		_menu_music_player.volume_db = -6.0
		add_child(_menu_music_player)
	if _menu_music_player.stream != _menu_music_stream:
		_menu_music_player.stream = _menu_music_stream
	if not _menu_music_player.playing:
		_menu_music_player.play()

func _stop_menu_music() -> void:
	if _menu_music_player != null and _menu_music_player.playing:
		_menu_music_player.stop()

func _exit_tree() -> void:
	_stop_menu_music()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_P:
				_on_action_pressed(ACTION_PLAY)
			KEY_R:
				_on_action_pressed(ACTION_RESTORE)
			KEY_I:
				_on_action_pressed(ACTION_INTRO)
			KEY_Q:
				_on_action_pressed(ACTION_QUIT)
