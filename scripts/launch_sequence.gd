extends Control

signal launch_sequence_finished

const OPENING_VIDEO_RESOURCE_DIR = "res://assets/videos/opening"
const OPENING_CAPTIONS_RESOURCE_DIR = "res://assets/videos/opening/captions"
const PLAYABLE_VIDEO_EXTENSIONS = [".ogv", ".webm"]
const MANIFEST_CONFIG_FILE = "res://config/opening_cinematics.cfg"
const LAUNCH_STATE_FILE = "user://launch_state.cfg"
# Used when opening_cinematics.cfg isn't in the build (plain .cfg files are only
# exported if the preset's include filter lists them): the manifest's enabled
# clips, Sierra.avi every launch and intro.bik on the first run (G-Engine order).
const DEFAULT_MANIFEST := """
[clip_sierra_logo]
order=5
id="sierra_logo"
source="Sierra.avi"
preferred_output="sierra.ogv"
[clip_intro]
order=10
id="intro"
source="intro.bik"
preferred_output="intro.ogv"
first_run_only=true
"""
const ASSET_LOADER_SCRIPT = "res://scripts/asset_loader.gd"
const FFMPEG_PROBE_PATHS = [   # editor builds only
	"C:/ffmpeg/bin/ffmpeg.exe",
	"C:/Program Files/ffmpeg/bin/ffmpeg.exe",
	"C:/Program Files (x86)/ffmpeg/bin/ffmpeg.exe",
]
const KNOWN_OPENING_NAMES = [
	"intro",
	"opening",
	"gk3intro",
	"day1-1",
	"day1_intro",
]

var clip_id_filter := ""
var force_include_first_run := false
var update_launch_run_state := true

var _video_player: VideoStreamPlayer
var _backdrop: ColorRect
var _status_label: Label
# Shown for a few seconds when a movie was skipped because it needs converting
# and there is no ffmpeg.exe next to the executable.
const FFMPEG_NOTICE := "FFmpeg needed for video conversion"
const FFMPEG_NOTICE_SECONDS := 3.0
# Set when a conversion was skipped for lack of FFmpeg (read by the callers).
var ffmpeg_missing := false
var _skip_hint_label: Label
var _caption_label: Label
var _skip_requested = false
var _active_captions: Array = []
var _last_caption_text = ""
var _launch_run_count = 1
var _caption_asset_loader = null
var _caption_game_data_cache = {}

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_create_ui()
	_apply_fullscreen_layout()
	if not get_viewport().is_connected("size_changed", Callable(self, "_on_viewport_size_changed")):
		get_viewport().size_changed.connect(_on_viewport_size_changed)
	_run_sequence()

func _create_ui() -> void:
	_backdrop = get_node_or_null("Backdrop") as ColorRect
	if _backdrop == null:
		_backdrop = ColorRect.new()
		_backdrop.name = "Backdrop"
		_backdrop.color = Color(0, 0, 0, 1)
		_backdrop.z_index = 0
		add_child(_backdrop)

	_video_player = get_node_or_null("OpeningVideoPlayer") as VideoStreamPlayer
	if _video_player == null:
		_video_player = VideoStreamPlayer.new()
		_video_player.name = "OpeningVideoPlayer"
		_video_player.expand = true
		_video_player.autoplay = false
		_video_player.z_index = 10
		add_child(_video_player)
	_video_player.finished.connect(_on_video_finished)

	_status_label = get_node_or_null("LaunchStatus") as Label
	if _status_label == null:
		_status_label = Label.new()
		_status_label.name = "LaunchStatus"
		_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_status_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_status_label.text = "Preparing opening cinematics..."
		_status_label.add_theme_font_size_override("font_size", 20)
		_status_label.modulate = Color(0.95, 0.95, 0.95)
		_status_label.z_index = 20
		add_child(_status_label)

	_skip_hint_label = get_node_or_null("SkipHint") as Label
	if _skip_hint_label == null:
		_skip_hint_label = Label.new()
		_skip_hint_label.name = "SkipHint"
		_skip_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_skip_hint_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		_skip_hint_label.offset_bottom = -28
		_skip_hint_label.text = "Press Esc, Enter, or Space to skip"
		_skip_hint_label.add_theme_font_size_override("font_size", 14)
		_skip_hint_label.modulate = Color(0.8, 0.8, 0.8)
		_skip_hint_label.z_index = 25
		add_child(_skip_hint_label)

	_caption_label = get_node_or_null("CinematicCaption") as Label
	if _caption_label == null:
		_caption_label = Label.new()
		_caption_label.name = "CinematicCaption"
		_caption_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_caption_label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		_caption_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_caption_label.offset_left = 64
		_caption_label.offset_right = -64
		_caption_label.offset_bottom = -60
		_caption_label.add_theme_font_size_override("font_size", 24)
		_caption_label.modulate = Color(0.98, 0.98, 0.9)
		_caption_label.text = ""
		_caption_label.z_index = 30
		add_child(_caption_label)

func _on_viewport_size_changed() -> void:
	_apply_fullscreen_layout()

# Full-rect anchors (as in launch_sequence.tscn) keep everything sized to the
# viewport; setting size by hand on anchored controls only logs warnings.
func _apply_fullscreen_layout() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for c in [_backdrop, _video_player, _status_label]:
		if c != null:
			(c as Control).set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if _skip_hint_label != null:
		_skip_hint_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_skip_hint_label.offset_bottom = -28.0
	if _caption_label != null:
		_caption_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_caption_label.offset_left = 64.0
		_caption_label.offset_right = -64.0
		_caption_label.offset_bottom = -60.0

func _run_sequence() -> void:
	_launch_run_count = _load_launch_run_count()
	var clip_specs = _build_launch_clips()
	if ffmpeg_missing:
		_status_label.text = FFMPEG_NOTICE
		_status_label.visible = true
		print(FFMPEG_NOTICE)
		await get_tree().create_timer(FFMPEG_NOTICE_SECONDS).timeout
		_status_label.visible = false
		if clip_specs.is_empty():
			if update_launch_run_state:
				_store_launch_run_count(_launch_run_count + 1)
			_finish_sequence()
			return
	if clip_specs.is_empty():
		_status_label.text = _diagnose_missing_opening_cinematics()
		print(_status_label.text)
		await get_tree().create_timer(0.6).timeout
		if update_launch_run_state:
			_store_launch_run_count(_launch_run_count + 1)
		_finish_sequence()
		return

	for clip_spec in clip_specs:
		if _skip_requested:
			break
		var played = await _play_clip(clip_spec)
		if not played:
			continue

	if update_launch_run_state:
		_store_launch_run_count(_launch_run_count + 1)
	_finish_sequence()

func _build_launch_clips() -> Array:
	var config_paths = _read_path_config()
	var manifest_clips = _load_manifest_clips(config_paths)
	if clip_id_filter != "":
		manifest_clips = _filter_clips_by_id(manifest_clips, clip_id_filter)
	if not manifest_clips.is_empty():
		return manifest_clips

	# Manifest missing or empty: fallback to filesystem discovery.
	var discovered = _discover_opening_clips()
	var fallback_clips = []
	for clip_path in discovered:
		if clip_id_filter != "" and not _clip_path_matches_filter(clip_path, clip_id_filter):
			continue
		fallback_clips.append({
			"id": clip_path.get_file().get_basename(),
			"source_name": clip_path.get_file(),
			"video_path": clip_path,
			"caption_path": "",
			"caption_format": "",
			"caption_fps": 15.0,
			"skippable": true,
			"required": false,
		})
	return fallback_clips

func _discover_opening_clips() -> PackedStringArray:
	var config_paths = _read_path_config()
	var data_dir = str(config_paths.get("data_dir", ""))
	var clips = PackedStringArray()
	var duplicate_guard = {}

	var dir = DirAccess.open(OPENING_VIDEO_RESOURCE_DIR)
	if dir:
		dir.list_dir_begin()
		var entry = dir.get_next()
		while entry != "":
			if not dir.current_is_dir():
				var lower_name = entry.to_lower()
				for extension in PLAYABLE_VIDEO_EXTENSIONS:
					if lower_name.ends_with(extension):
						var clip_path = OPENING_VIDEO_RESOURCE_DIR.path_join(entry)
						if not duplicate_guard.has(clip_path):
							duplicate_guard[clip_path] = true
							clips.append(clip_path)
						break
			entry = dir.get_next()
		dir.list_dir_end()

	if data_dir != "":
		var data_dir_access = DirAccess.open(data_dir)
		if data_dir_access:
			data_dir_access.list_dir_begin()
			var data_entry = data_dir_access.get_next()
			while data_entry != "":
				if not data_dir_access.current_is_dir():
					var data_lower = data_entry.to_lower()
					for extension in PLAYABLE_VIDEO_EXTENSIONS:
						if data_lower.ends_with(extension):
							var external_path = data_dir.path_join(data_entry)
							if not duplicate_guard.has(external_path):
								duplicate_guard[external_path] = true
								clips.append(external_path)
							break
				data_entry = data_dir_access.get_next()
			data_dir_access.list_dir_end()

	if clips.size() > 1:
		clips.sort_custom(func(a: String, b: String) -> bool:
			return _opening_sort_key(a) < _opening_sort_key(b)
		)
	print("Opening cinematic candidates: %s" % ", ".join(clips))
	return clips

func _load_manifest_clips(config_paths: Dictionary) -> Array:
	var manifest = ConfigFile.new()
	if manifest.load(MANIFEST_CONFIG_FILE) != OK:
		print("%s not in this build; using the default opening clips" % MANIFEST_CONFIG_FILE)
		manifest = ConfigFile.new()
		if manifest.parse(DEFAULT_MANIFEST) != OK:
			return []

	var clips = []
	var sections = manifest.get_sections()
	for section_name in sections:
		if not section_name.begins_with("clip_"):
			continue
		var enabled = bool(manifest.get_value(section_name, "enabled", true))
		if not enabled:
			continue
		var order = int(manifest.get_value(section_name, "order", 999))
		var clip_id = str(manifest.get_value(section_name, "id", section_name.trim_prefix("clip_"))).strip_edges()
		var source_name = str(manifest.get_value(section_name, "source", "")).strip_edges()
		if source_name == "":
			source_name = clip_id + ".bik"
		var preferred_output = str(manifest.get_value(section_name, "preferred_output", clip_id + ".ogv")).strip_edges()
		var caption_path = str(manifest.get_value(section_name, "caption", "")).strip_edges()
		var caption_format = str(manifest.get_value(section_name, "caption_format", "auto")).strip_edges().to_lower()
		var caption_fps = float(manifest.get_value(section_name, "caption_fps", 15.0))
		var skippable = bool(manifest.get_value(section_name, "skippable", true))
		var required = bool(manifest.get_value(section_name, "required", false))
		var first_run_only = bool(manifest.get_value(section_name, "first_run_only", false))
		if first_run_only and _launch_run_count > 1 and not force_include_first_run:
			continue

		var resolved_video_path = _resolve_clip_video_path(config_paths, source_name, preferred_output)
		if resolved_video_path == "" and required:
			push_warning("Required clip is missing and cannot be converted: %s" % source_name)
		if resolved_video_path == "":
			continue

		var resolved_caption = _resolve_caption_path(config_paths, caption_path, source_name, resolved_video_path)
		clips.append({
			"order": order,
			"id": clip_id,
			"source_name": source_name,
			"video_path": resolved_video_path,
			"caption_path": resolved_caption,
			"caption_format": caption_format,
			"caption_fps": caption_fps,
			"skippable": skippable,
			"required": required,
			"first_run_only": first_run_only,
		})

	if clips.size() <= 1:
		return clips
	clips.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a.get("order", 999)) == int(b.get("order", 999)):
			return str(a.get("id", "")) < str(b.get("id", ""))
		return int(a.get("order", 999)) < int(b.get("order", 999))
	)
	return clips

func _filter_clips_by_id(clips: Array, filter_id: String) -> Array:
	var wanted = filter_id.strip_edges().to_lower()
	if wanted == "":
		return clips
	var filtered = []
	for clip in clips:
		var clip_id = str(clip.get("id", "")).strip_edges().to_lower()
		var source_name = str(clip.get("source_name", "")).strip_edges().to_lower()
		var video_file = str(clip.get("video_path", "")).get_file().get_basename().to_lower()
		if clip_id == wanted or source_name.get_basename() == wanted or video_file == wanted:
			filtered.append(clip)
	return filtered

func _clip_path_matches_filter(path: String, filter_id: String) -> bool:
	var wanted = filter_id.strip_edges().to_lower()
	if wanted == "":
		return true
	var file_stem = path.get_file().get_basename().to_lower()
	return file_stem == wanted

func _resolve_clip_video_path(config_paths: Dictionary, source_name: String, preferred_output: String) -> String:
	var data_dir = str(config_paths.get("data_dir", ""))
	var bridge_exe = str(config_paths.get("bink_bridge", ""))
	var ffmpeg_exe = str(config_paths.get("ffmpeg", ""))

	# 1) Try preferred output in resource folder.
	var local_output_res = OPENING_VIDEO_RESOURCE_DIR.path_join(preferred_output)
	if ResourceLoader.exists(local_output_res):
		return local_output_res

	# 2) Try preferred output in DataDir.
	if data_dir != "":
		var data_output = data_dir.path_join(preferred_output)
		if FileAccess.file_exists(data_output):
			return data_output

	# 3) Try converting source movie into user://gk3_videos.
	if data_dir == "":
		return ""
	var source_path = data_dir.path_join(source_name)
	if not FileAccess.file_exists(source_path):
		return ""

	var output_dir = ProjectSettings.globalize_path("user://gk3_videos")
	if not DirAccess.dir_exists_absolute(output_dir):
		if DirAccess.make_dir_recursive_absolute(output_dir) != OK:
			return ""
	var output_path = output_dir.path_join(preferred_output)
	if not _ensure_video_converted(source_path, output_path, bridge_exe, ffmpeg_exe, data_dir):
		return ""
	return output_path

func _resolve_caption_path(config_paths: Dictionary, configured_caption: String, source_name: String, video_path: String) -> String:
	var data_dir = str(config_paths.get("data_dir", ""))
	if configured_caption != "":
		if configured_caption.begins_with("res://"):
			if ResourceLoader.exists(configured_caption):
				return configured_caption
			return configured_caption
		if configured_caption.contains(":/") or configured_caption.begins_with("/"):
			if FileAccess.file_exists(configured_caption):
				return configured_caption
			return configured_caption
		var local_caption = OPENING_CAPTIONS_RESOURCE_DIR.path_join(configured_caption)
		if ResourceLoader.exists(local_caption):
			return local_caption
		if data_dir != "":
			var data_caption = data_dir.path_join(configured_caption)
			if FileAccess.file_exists(data_caption):
				return data_caption
		# Keep configured caption token so BRN lookup can try this as an asset name.
		return configured_caption

	var stem = source_name.get_basename()
	for extension in [".srt", ".txt", ".yak"]:
		var local_guess = OPENING_CAPTIONS_RESOURCE_DIR.path_join(stem + extension)
		if ResourceLoader.exists(local_guess):
			return local_guess
	if data_dir != "":
		for extension in [".srt", ".txt", ".yak"]:
			var data_guess = data_dir.path_join(stem + extension)
			if FileAccess.file_exists(data_guess):
				return data_guess

	var video_stem = video_path.get_file().get_basename()
	for extension in [".srt", ".txt", ".yak"]:
		var local_guess2 = OPENING_CAPTIONS_RESOURCE_DIR.path_join(video_stem + extension)
		if ResourceLoader.exists(local_guess2):
			return local_guess2
	return ""

func _ensure_video_converted(source_path: String, output_path: String, bridge_exe: String, ffmpeg_exe: String, data_dir: String) -> bool:
	var resolved_ffmpeg = _resolve_ffmpeg_executable(ffmpeg_exe, data_dir)
	if FileAccess.file_exists(output_path):
		if not _needs_yuv420_reencode(output_path, resolved_ffmpeg):
			return true
		print("Re-encoding incompatible video output to yuv420p: %s" % output_path)

	# Prefer native bridge when present.
	if bridge_exe != "" and FileAccess.file_exists(bridge_exe):
		var bridge_args = PackedStringArray([source_path, output_path])
		if ffmpeg_exe != "":
			bridge_args.append(ffmpeg_exe)
		var bridge_output = []
		var bridge_exit_code = OS.execute(bridge_exe, bridge_args, bridge_output, true)
		if bridge_exit_code == 0 and FileAccess.file_exists(output_path):
			if not _needs_yuv420_reencode(output_path, resolved_ffmpeg):
				return true
			print("Bridge output requires yuv420 re-encode: %s" % output_path)
			if _reencode_to_yuv420(output_path, resolved_ffmpeg):
				return true
			push_warning("Could not re-encode bridge output to yuv420p: %s" % output_path)
			return false
		push_warning("Bridge conversion failed for %s with exit code %d" % [source_path, bridge_exit_code])

	# Fallback: direct ffmpeg invocation for .bik/.avi source movies.
	if resolved_ffmpeg == "":
		ffmpeg_missing = true
		push_warning("%s: place ffmpeg.exe next to the executable to play %s" % [FFMPEG_NOTICE, source_path.get_file()])
		return false

	var ffmpeg_args = PackedStringArray([
		"-y",
		"-i", source_path,
		"-c:v", "libtheora",
		"-pix_fmt", "yuv420p",
		"-q:v", "7",
		"-c:a", "libvorbis",
		"-q:a", "5",
		output_path,
	])
	var ffmpeg_output = []
	var ffmpeg_exit_code = OS.execute(resolved_ffmpeg, ffmpeg_args, ffmpeg_output, true)
	if ffmpeg_exit_code != 0:
		push_warning("FFmpeg conversion failed for %s with exit code %d" % [source_path, ffmpeg_exit_code])
		if not ffmpeg_output.is_empty():
			push_warning("FFmpeg output: %s" % "\n".join(ffmpeg_output))
		return false
	return FileAccess.file_exists(output_path)

func _needs_yuv420_reencode(video_path: String, ffmpeg_path: String) -> bool:
	if ffmpeg_path == "":
		return false
	var probe_output = []
	var _exit_code = OS.execute(ffmpeg_path, PackedStringArray(["-hide_banner", "-i", video_path]), probe_output, true)
	# ffmpeg returns non-zero when probing without output; we only inspect text.
	var probe_text = "\n".join(probe_output).to_lower()
	if probe_text.contains("yuv444p"):
		return true
	# Known-good playback format for our Theora path.
	if probe_text.contains("yuv420p"):
		return false
	# Unknown pixel format: keep existing output unless we know it is incompatible.
	return false

func _reencode_to_yuv420(video_path: String, ffmpeg_path: String) -> bool:
	if ffmpeg_path == "":
		return false
	var temp_path = video_path + ".tmp.ogv"
	var args = PackedStringArray([
		"-y",
		"-i", video_path,
		"-c:v", "libtheora",
		"-pix_fmt", "yuv420p",
		"-q:v", "7",
		"-c:a", "libvorbis",
		"-q:a", "5",
		temp_path,
	])
	var output = []
	var exit_code = OS.execute(ffmpeg_path, args, output, true)
	if exit_code != 0 or not FileAccess.file_exists(temp_path):
		if not output.is_empty():
			push_warning("yuv420 re-encode output: %s" % "\n".join(output))
		return false
	if DirAccess.remove_absolute(video_path) != OK:
		return false
	if DirAccess.rename_absolute(temp_path, video_path) != OK:
		return false
	return true

# FFmpeg is optional: GK3Paths finds <exe dir>/ffmpeg.exe (or a configured one).
# Editor builds also try the usual install folders.
func _resolve_ffmpeg_executable(configured_ffmpeg: String, _data_dir: String) -> String:
	var value = configured_ffmpeg.strip_edges()
	if value != "" and FileAccess.file_exists(value):
		return value
	if GK3Paths.is_dev_build():
		for candidate in FFMPEG_PROBE_PATHS:
			if FileAccess.file_exists(candidate):
				return candidate
	return ""

func _diagnose_missing_opening_cinematics() -> String:
	var config_paths = _read_path_config()
	var data_dir = str(config_paths.get("data_dir", ""))
	if data_dir == "":
		return "No opening cinematic found. DataDir is not configured. Continuing..."
	if not DirAccess.dir_exists_absolute(data_dir):
		return "No opening cinematic found. DataDir path is missing. Continuing..."
	var ffmpeg_path = _resolve_ffmpeg_executable(str(config_paths.get("ffmpeg", "")), data_dir)
	var bridge_path = str(config_paths.get("bink_bridge", ""))
	if bridge_path != "" and FileAccess.file_exists(bridge_path):
		return "No opening cinematic found. Bridge conversion failed; continuing..."
	if ffmpeg_path == "":
		return "No opening cinematic found. Found only .bik/.avi in Data; install/configure FFmpeg. Continuing..."
	return "No opening cinematic found. Check opening_cinematics.cfg entries. Continuing..."

# GK3Paths: <exe dir>/Data and <exe dir>/ffmpeg.exe standalone, the dev config in
# the editor. (The LZO helper is gone: GK3Lzo decodes in GDScript.)
func _read_path_config() -> Dictionary:
	var paths := GK3Paths.resolve()
	paths["lzo_helper"] = ""
	return paths

func _opening_sort_key(path: String) -> String:
	var file_name = path.get_file().to_lower()
	var stem = file_name.get_basename().to_lower()
	var priority = KNOWN_OPENING_NAMES.size() + 1
	for index in range(KNOWN_OPENING_NAMES.size()):
		if stem == KNOWN_OPENING_NAMES[index]:
			priority = index
			break
	return "%03d_%s" % [priority, file_name]

func _play_clip(clip_spec: Dictionary) -> bool:
	var clip_path = str(clip_spec.get("video_path", ""))
	var source_name = str(clip_spec.get("source_name", clip_path.get_file()))
	var skippable = bool(clip_spec.get("skippable", true))
	# The file name is only logged; the status label would sit on top of the video.
	print("Playing %s" % source_name)
	_status_label.text = ""
	_status_label.visible = false
	_skip_hint_label.visible = skippable
	_skip_requested = false
	_load_captions_for_clip(clip_spec)

	var stream = _load_video_stream_for_path(clip_path)
	if not stream or not (stream is VideoStream):
		push_warning("Opening clip is not a loadable VideoStream: %s" % clip_path)
		_hide_captions()
		return false

	_video_player.stream = stream
	_video_player.play()
	if not _video_player.is_playing():
		push_warning("VideoStreamPlayer failed to start: %s" % clip_path)
		_hide_captions()
		return false

	while _video_player.is_playing():
		if skippable and _skip_requested:
			_video_player.stop()
			break
		_update_active_caption()
		await get_tree().process_frame

	_hide_captions()
	return true

func _load_video_stream_for_path(clip_path: String) -> VideoStream:
	if clip_path.begins_with("res://"):
		return ResourceLoader.load(clip_path)
	if clip_path.to_lower().ends_with(".ogv") and FileAccess.file_exists(clip_path):
		var theora_stream = VideoStreamTheora.new()
		theora_stream.file = clip_path
		return theora_stream
	return null

func _load_captions_for_clip(clip_spec: Dictionary) -> void:
	_active_captions = []
	_last_caption_text = ""
	_caption_label.text = ""

	var caption_path = str(clip_spec.get("caption_path", ""))
	if caption_path == "":
		return
	var caption_format = str(clip_spec.get("caption_format", "auto")).to_lower()
	var caption_fps = float(clip_spec.get("caption_fps", 15.0))
	if caption_format == "auto":
		caption_format = caption_path.get_extension().to_lower()

	var caption_text = _load_caption_text(caption_path)
	if caption_text == "":
		push_warning("Could not load caption text: %s" % caption_path)
		return

	if caption_format == "srt":
		_active_captions = _parse_srt_captions(caption_text)
	elif caption_format == "yak":
		_active_captions = _parse_yak_like_captions(caption_text, caption_fps)
	else:
		_active_captions = _parse_simple_text_captions(caption_text)

	print("Loaded %d captions from %s" % [_active_captions.size(), caption_path])

func _load_caption_text(caption_path: String) -> String:
	var file = FileAccess.open(caption_path, FileAccess.READ)
	if file:
		var text = file.get_as_text()
		file.close()
		return text

	# Try treating caption_path as an asset name from BRN archives (e.g. DAY3-1.yak).
	if caption_path.to_lower().ends_with(".yak"):
		var config_paths = _read_path_config()
		return _load_text_asset_from_brn(caption_path, config_paths)
	return ""

func _load_text_asset_from_brn(asset_name: String, config_paths: Dictionary) -> String:
	var data_dir = str(config_paths.get("data_dir", ""))
	if data_dir == "":
		return ""

	if _caption_asset_loader == null:
		var asset_loader_script = ResourceLoader.load(ASSET_LOADER_SCRIPT)
		if not asset_loader_script:
			return ""
		_caption_asset_loader = asset_loader_script.new()
		if _caption_asset_loader == null:
			return ""
		var lzo_helper_path = str(config_paths.get("lzo_helper", ""))
		if lzo_helper_path != "" and _caption_asset_loader.has_method("set_lzo_helper_path"):
			_caption_asset_loader.set_lzo_helper_path(lzo_helper_path)

	if _caption_game_data_cache.is_empty():
		_caption_game_data_cache = _caption_asset_loader.load_game_data(data_dir)
		if not _caption_game_data_cache.get("ok", false):
			return ""

	var asset_data = _caption_asset_loader.read_asset(_caption_game_data_cache, asset_name)
	if asset_data.is_empty():
		return ""
	if _caption_asset_loader.has_method("_byte_array_to_safe_ascii"):
		return _caption_asset_loader._byte_array_to_safe_ascii(asset_data)
	return asset_data.get_string_from_utf8()

func _update_active_caption() -> void:
	if _active_captions.is_empty():
		return
	var now = _video_player.stream_position
	var next_text = ""
	for caption_entry in _active_captions:
		var start_time = float(caption_entry.get("start", -1.0))
		var end_time = float(caption_entry.get("end", -1.0))
		if now >= start_time and now <= end_time:
			next_text = str(caption_entry.get("text", ""))
			break
	if next_text != _last_caption_text:
		_last_caption_text = next_text
		_caption_label.text = next_text

func _hide_captions() -> void:
	_active_captions.clear()
	_last_caption_text = ""
	_caption_label.text = ""

func _parse_srt_captions(raw_text: String) -> Array:
	var entries = []
	var text = raw_text.replace("\r\n", "\n")
	var blocks = text.split("\n\n", false)
	for block in blocks:
		var lines = block.split("\n", false)
		if lines.size() < 2:
			continue
		var time_line = lines[1] if lines[0].strip_edges().is_valid_int() else lines[0]
		var arrow_index = time_line.find("-->")
		if arrow_index < 0:
			continue
		var start_text = time_line.substr(0, arrow_index).strip_edges().replace(",", ".")
		var end_text = time_line.substr(arrow_index + 3).strip_edges().replace(",", ".")
		var start_time = _parse_timecode_to_seconds(start_text)
		var end_time = _parse_timecode_to_seconds(end_text)
		var caption_lines = []
		var start_index = 2 if lines[0].strip_edges().is_valid_int() else 1
		for i in range(start_index, lines.size()):
			caption_lines.append(lines[i].strip_edges())
		var caption = "\n".join(caption_lines).strip_edges()
		if caption == "":
			continue
		entries.append({"start": start_time, "end": end_time, "text": caption})
	return entries

func _parse_simple_text_captions(raw_text: String) -> Array:
	var entries = []
	var text = raw_text.replace("\r\n", "\n")
	for line in text.split("\n", false):
		var trimmed = line.strip_edges()
		if trimmed == "" or trimmed.begins_with("#"):
			continue
		# Format: start|end|text
		var parts = trimmed.split("|", false, 2)
		if parts.size() < 3:
			continue
		var start_time = float(parts[0].strip_edges())
		var end_time = float(parts[1].strip_edges())
		var caption = parts[2].strip_edges()
		entries.append({"start": start_time, "end": end_time, "text": caption})
	return entries

func _parse_yak_like_captions(raw_text: String, fps: float) -> Array:
	var entries = []
	var lines = raw_text.replace("\r\n", "\n").split("\n", false)
	for line in lines:
		var trimmed = line.strip_edges()
		if trimmed == "" or trimmed.begins_with(";") or trimmed.begins_with("#"):
			continue
		var tokens = _split_caption_tokens(trimmed)
		if tokens.size() < 3:
			continue
		if not tokens[0].is_valid_int():
			continue
		var frame = int(tokens[0])
		var keyword = String(tokens[1]).to_upper()
		if keyword == "CAPTION":
			var caption_text = " ".join(tokens.slice(2))
			var start_time = float(frame) / max(1.0, fps)
			var end_time = start_time + 2.5
			entries.append({"start": start_time, "end": end_time, "text": caption_text})
		elif keyword == "SPEAKERCAPTION" and tokens.size() >= 5:
			var end_frame_text = String(tokens[2])
			if not end_frame_text.is_valid_int():
				continue
			var end_frame = int(end_frame_text)
			var speaker = String(tokens[3])
			var caption_text2 = " ".join(tokens.slice(4))
			var start_time2 = float(frame) / max(1.0, fps)
			var end_time2 = float(end_frame) / max(1.0, fps)
			entries.append({"start": start_time2, "end": end_time2, "text": "%s: %s" % [speaker, caption_text2]})
	return entries

func _split_caption_tokens(line: String) -> Array:
	var normalized = line.replace(",", " ")
	var raw_tokens = normalized.split(" ", false)
	var tokens = []
	for token in raw_tokens:
		var trimmed = token.strip_edges()
		if trimmed != "":
			tokens.append(trimmed)
	return tokens

func _parse_timecode_to_seconds(value: String) -> float:
	var compact = value.strip_edges()
	var parts = compact.split(":")
	if parts.size() == 3:
		return float(parts[0]) * 3600.0 + float(parts[1]) * 60.0 + float(parts[2])
	if parts.size() == 2:
		return float(parts[0]) * 60.0 + float(parts[1])
	return float(compact)

func _load_launch_run_count() -> int:
	var state = ConfigFile.new()
	if state.load(LAUNCH_STATE_FILE) != OK:
		return 1
	var value = int(state.get_value("launch", "run_count", 1))
	return max(value, 1)

func _store_launch_run_count(next_value: int) -> void:
	var state = ConfigFile.new()
	state.set_value("launch", "run_count", max(next_value, 1))
	var err = state.save(LAUNCH_STATE_FILE)
	if err != OK:
		push_warning("Could not save launch state to %s (error %d)" % [LAUNCH_STATE_FILE, err])

func _on_video_finished() -> void:
	# Keep for diagnostics; progression is driven by _play_clip polling.
	print("Opening clip finished")

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE or event.keycode == KEY_ENTER or event.keycode == KEY_SPACE:
			_skip_requested = true

func _finish_sequence() -> void:
	_hide_captions()
	hide()
	emit_signal("launch_sequence_finished")
	queue_free()
