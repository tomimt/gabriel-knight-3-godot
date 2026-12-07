extends RefCounted
class_name GK3SaveManager

# GK3SaveManager — save game files (gengine SaveManager). Our own format; the
# original GK3 saves (an RTTI dump of every object) aren't readable. Like
# gengine, a save holds the progress state plus the current scene's state and
# blocked Sheep threads, and loading reloads the scene and re-applies them.
#
# File (user://saves/saveNNNN.gk3sav, quick save: quicksave.gk3sav): the magic
# "GK3S", then two Godot variants written with FileAccess.store_var:
#   1. header  { version, description, location, timeblock, score, max_score,
#                unix_time, date_text, quick, thumbnail (PNG bytes, 160x120) }
#   2. state   { progress, inventory, actions, sheep, scene }  (see interpreter)

static var SAVE_DIR := "user://saves"   # tests point this elsewhere
const EXTENSION := "gk3sav"
const QUICK_SAVE_FILE := "quicksave." + EXTENSION
const VERSION := 1
const MAGIC := "GK3S"
const THUMBNAIL_SIZE := Vector2i(160, 120)


static func ensure_dir() -> void:
	if not DirAccess.dir_exists_absolute(SAVE_DIR):
		DirAccess.make_dir_recursive_absolute(SAVE_DIR)

# Saves sorted newest first: [{ path, header }].
static func list_saves() -> Array:
	var saves := []
	var dir := DirAccess.open(SAVE_DIR)
	if dir == null:
		return saves
	for file_name in dir.get_files():
		if file_name.get_extension().to_lower() != EXTENSION:
			continue
		var path := SAVE_DIR.path_join(file_name)
		var header := read_header(path)
		if not header.is_empty():
			saves.append({ "path": path, "header": header })
	saves.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a.header.get("unix_time", 0)) > float(b.header.get("unix_time", 0)))
	return saves

static func quick_save_path() -> String:
	return SAVE_DIR.path_join(QUICK_SAVE_FILE)

# Next free saveNNNN path (gengine: save%04i.gk3).
static func next_save_path() -> String:
	ensure_dir()
	var highest := -1
	var dir := DirAccess.open(SAVE_DIR)
	if dir != null:
		for file_name in dir.get_files():
			if file_name.begins_with("save") and file_name.get_extension().to_lower() == EXTENSION:
				highest = maxi(highest, file_name.get_basename().substr(4).to_int())
	return SAVE_DIR.path_join("save%04d.%s" % [highest + 1, EXTENSION])

# Header fields for a save (thumbnail from a screenshot, cropped to 4:3).
static func make_header(description: String, progress_state: Dictionary, screenshot: Image, quick := false, max_score := 965) -> Dictionary:
	var thumb := PackedByteArray()
	if screenshot != null and not screenshot.is_empty():
		var img := screenshot.duplicate()
		var crop_w := mini(img.get_width(), img.get_height() * 4 / 3)
		var crop_h := mini(img.get_height(), crop_w * 3 / 4)
		img = img.get_region(Rect2i((img.get_width() - crop_w) / 2, (img.get_height() - crop_h) / 2, crop_w, crop_h))
		img.resize(THUMBNAIL_SIZE.x, THUMBNAIL_SIZE.y, Image.INTERPOLATE_BILINEAR)
		thumb = img.save_png_to_buffer()
	return {
		"version": VERSION, "description": description,
		"location": str(progress_state.get("location", "")), "timeblock": str(progress_state.get("timeblock", "")),
		"score": int(progress_state.get("score", 0)), "max_score": max_score,
		"unix_time": Time.get_unix_time_from_system(), "date_text": Time.get_datetime_string_from_system(false, true),
		"quick": quick, "thumbnail": thumb,
	}

static func write(path: String, header: Dictionary, state: Dictionary) -> bool:
	ensure_dir()
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_error("GK3SaveManager: can't write %s (%s)" % [path, error_string(FileAccess.get_open_error())])
		return false
	f.store_buffer(MAGIC.to_ascii_buffer())
	f.store_var(header)
	f.store_var(state)
	f.close()
	return true

# Opens a save positioned after the magic, or null if it isn't one.
static func _open_save(path: String) -> FileAccess:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return null
	if f.get_length() < 8 or f.get_buffer(4).get_string_from_ascii() != MAGIC:
		f.close()
		return null
	return f

static func read_header(path: String) -> Dictionary:
	var f := _open_save(path)
	if f == null:
		return {}
	var header: Variant = f.get_var()
	f.close()
	return header if header is Dictionary and int((header as Dictionary).get("version", 0)) >= 1 else {}

static func read_state(path: String) -> Dictionary:
	var f := _open_save(path)
	if f == null:
		return {}
	f.get_var()
	var state: Variant = f.get_var()
	f.close()
	return state if state is Dictionary else {}

static func thumbnail_texture(header: Dictionary) -> Texture2D:
	var bytes: PackedByteArray = header.get("thumbnail", PackedByteArray())
	if bytes.is_empty():
		return null
	var img := Image.new()
	return ImageTexture.create_from_image(img) if img.load_png_from_buffer(bytes) == OK else null

static func delete_save(path: String) -> void:
	DirAccess.remove_absolute(path)
