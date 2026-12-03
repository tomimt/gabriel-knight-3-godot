extends Control
class_name GK3DebugConsole

# GK3DebugConsole — GK3.exe's MiniConsole: a one-line Sheep command box.
#
# The retail exe has no full scrollback console: none of GAME.CFG's [Console]
# keys ("Scrollback Lines", "Console Initial Lines", ...) are in the exe (gengine's
# ConsoleUI copies that dev-build console). The [MiniConsole] class is still there:
# - Toggle, FUN_004269db (a layer key handler; the console object is its +0x4c,
#   mMiniConsole): the key must be UIKeyType_Console (key table index 11,
#   REGISTRY SPEC.TXT "Console Key" '`'), with modifier bits (FUN_004999bf: 0x08
#   Shift, 0x10 Ctrl, 0x20 Alt) & 0x38 == 0x18, i.e. Ctrl+Shift without Alt.
#   The console is created on first use (FUN_00463661) and then shown/hidden.
# - Layout, FUN_0046383b / FUN_00462683 / FUN_00462c32: GAME.CFG [MiniConsole]
#   "Console X/Y Offset" in percent of the screen width/height, "Console Width"
#   in percent of the width, a tiled "Console Background" unless "Console
#   Transparent". A display line ("Display Font", "Display Border") above the
#   command line ("Command Font", "Command Caret Color", "Command Border").
# - Keys, FUN_00462f4e: with any modifier held the key goes to the edit box as is.
#   Enter executes, Esc closes, Up/Down pick an older/newer history line.
#   The history index resets to -1 whenever the console is shown.
# - Execute, FUN_00463044: an empty line does nothing. Otherwise the line is tried
#   as a location/time jump (FUN_004ae3c5, see parse_jump); if it isn't one, it is
#   compiled as Sheep named "`Console`:<n>" (FUN_00509bba -> FUN_00509b23) and run
#   as a normal (async) call. The history is updated, then the console closes.
#
# What the exe shows in the display line isn't recovered; the port shows the
# result of the last command there.

signal closed

# FUN_0046383b / FUN_00462683 / FUN_00462c32 defaults (used when GAME.CFG lacks a key).
const DEFAULTS := {
	"console x offset": "5", "console y offset": "5", "console width": "45",
	"console background": "minisnaky", "console transparent": "no",
	"display font": "f_mconsole_display", "display border": "5",
	"command font": "f_mconsole_command", "command caret color": "200/200/255",
	"command border": "5", "command max history": "20",
}

var run_sheep := Callable()        # (source: String, script_name: String) -> String error ("" = ok)
var jump := Callable()             # (location: String, timeblock: String) -> void; "" = keep
var font_for := Callable()         # (font name) -> { font, size, height, color } or {}
var texture_loader := Callable()   # (name) -> Texture2D
var locations := {}                # lowercase code -> id (GK3ExeTables.load_name_tables)
var timeblocks := {}               # lowercase code -> id

var config := {}                   # [MiniConsole] keys, lowercase
var history := PackedStringArray() # newest first
var history_index := -1
var max_history := 20
var command_count := 0             # the n in "`Console`:<n>"

var _background: TextureRect
var _display: Label
var _command: LineEdit


# ---- Config ----

# GAME.CFG [MiniConsole] as { lowercase key: value }, with the exe defaults.
static func parse_config(game_cfg: String) -> Dictionary:
	var out := DEFAULTS.duplicate()
	var section := ""
	for raw in game_cfg.split("\n"):
		var line := raw
		var comment := line.find("//")
		if comment >= 0:
			line = line.substr(0, comment)
		line = line.strip_edges()
		if line.begins_with("["):
			section = line.trim_prefix("[").trim_suffix("]").strip_edges().to_lower()
			continue
		var eq := line.find("=")
		if section == "miniconsole" and eq > 0:
			out[line.substr(0, eq).strip_edges().to_lower()] = line.substr(eq + 1).strip_edges()
	return out

static func config_int(cfg: Dictionary, key: String) -> int:
	return int(str(cfg.get(key, DEFAULTS.get(key, "0"))))

static func config_bool(cfg: Dictionary, key: String) -> bool:
	return str(cfg.get(key, "no")).to_lower() in ["yes", "true", "1"]

static func config_color(cfg: Dictionary, key: String) -> Color:
	var parts := str(cfg.get(key, DEFAULTS.get(key, ""))).split("/")
	if parts.size() != 3:
		return Color.WHITE
	return Color8(int(parts[0]), int(parts[1]), int(parts[2]))

# The console rect for a screen size (FUN_0046383b: percent of width/height).
static func console_rect(cfg: Dictionary, screen: Vector2, line_height: float) -> Rect2:
	var display_border := config_int(cfg, "display border")
	var command_border := config_int(cfg, "command border")
	var height := line_height + display_border * 2 + line_height + command_border * 2
	return Rect2(screen.x * config_int(cfg, "console x offset") / 100.0,
		screen.y * config_int(cfg, "console y offset") / 100.0,
		screen.x * config_int(cfg, "console width") / 100.0, height)


# ---- Location/time jump (FUN_004ae3c5) ----

static func _is_space(c: String) -> bool:
	return c == " " or c == "\t" or c == "\n" or c == "\r" or c == "\v" or c == "\f"

# FUN_004afb60 (location, 3 chars) / FUN_004afbcf (timeblock, 4 chars): skip spaces,
# look up the next `width` chars (case-insensitively) in the table. Returns
# [id, position after the code]; position -1 = failed (the exe's NULL). At the end
# of the text (or with a NULL position) the id is 0 and the position is unchanged.
static func _parse_code(text: String, pos: int, width: int, table: Dictionary) -> Array:
	if pos < 0 or pos >= text.length():
		return [0, pos]
	while pos < text.length() and _is_space(text[pos]):
		pos += 1
	var code := text.substr(pos, width).to_lower()
	var id := int(table.get(code, 0))
	if id == 0:
		return [0, -1]
	return [id, pos + code.length()]

# A console line as a location/time jump: "R25", "110A", "R25 110A", "110a r25".
# A letter first means location then timeblock, a digit first the reverse; each may
# be left out at the end of the line. Anything after the second code is ignored.
# Returns { location, timeblock } (upper case, "" = not given) or {} if not a jump.
static func parse_jump(text: String, location_table: Dictionary, timeblock_table: Dictionary) -> Dictionary:
	var pos := 0
	while pos < text.length() and _is_space(text[pos]):
		pos += 1
	if pos >= text.length():
		return {}
	var c := text[pos]
	var loc := 0
	var tb := 0
	if c.to_lower() != c.to_upper():   # isalpha
		var r := _parse_code(text, pos, 3, location_table)
		loc = r[0]
		r = _parse_code(text, r[1], 4, timeblock_table)
		tb = r[0]
		pos = r[1]
	elif c >= "0" and c <= "9":
		var r := _parse_code(text, pos, 4, timeblock_table)
		tb = r[0]
		r = _parse_code(text, r[1], 3, location_table)
		loc = r[0]
		pos = r[1]
	if pos < 0 or (loc == 0 and tb == 0):
		return {}
	return { "location": _code_for(location_table, loc).to_upper(), "timeblock": _code_for(timeblock_table, tb).to_upper() }

static func _code_for(table: Dictionary, id: int) -> String:
	if id == 0:
		return ""
	for code: String in table:
		if int(table[code]) == id:
			return code
	return ""


# ---- Sheep ----

# The line as a Sheep snippet: braces are added when missing (as gengine's console).
static func sheep_source(text: String) -> String:
	var source := text.strip_edges()
	if not source.begins_with("{"):
		source = "{ " + source
	if not source.ends_with("}"):
		source += " }"
	return source


# ---- History (FUN_00463044 / FUN_00462dc6) ----

# After executing `text`: not browsing (-1) adds it unless it equals the newest
# entry (case-insensitively), dropping the oldest past the max. Browsing an older
# entry (index > 0) moves that entry to the front; the newest (0) stays as is.
func record_history(text: String) -> void:
	if history_index == -1:
		if history.is_empty() or history[0].nocasecmp_to(text) != 0:
			history.insert(0, text)
			while history.size() > max_history:
				history.remove_at(history.size() - 1)
	elif history_index > 0 and history_index < history.size():
		var entry := history[history_index]
		history.remove_at(history_index)
		history.insert(0, entry)
	history_index = -1

# Picks a history entry, clamped to the list; returns the text to show ("" = no change).
func select_history(index: int) -> String:
	if history.is_empty():
		return ""
	index = clampi(index, 0, history.size() - 1)
	if index == history_index:
		return ""
	history_index = index
	return history[index]


# ---- Execute ----

# Runs a line; returns false for an empty line (the console stays open).
func execute(text: String) -> bool:
	if text.strip_edges().is_empty():
		return false
	var target := parse_jump(text, locations, timeblocks)
	var status := ""
	if not target.is_empty():
		if jump.is_valid():
			jump.call(target.location, target.timeblock)
		status = "-> %s %s" % [target.location, target.timeblock]
	else:
		var script_name := "`Console`:%d" % command_count
		command_count += 1
		var error := str(run_sheep.call(sheep_source(text), script_name)) if run_sheep.is_valid() else "no Sheep runtime"
		status = text if error == "" else "error: " + error
	record_history(text)
	if _display != null:
		_display.text = status
	return true


# ---- UI ----

func _init() -> void:
	name = "DebugConsole"
	visible = false
	mouse_filter = Control.MOUSE_FILTER_STOP
	_background = TextureRect.new()
	_background.stretch_mode = TextureRect.STRETCH_TILE
	_background.set_anchors_preset(Control.PRESET_FULL_RECT)
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_background)
	_display = Label.new()
	_display.clip_text = true
	_display.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_display)
	_command = LineEdit.new()
	_command.flat = true
	_command.context_menu_enabled = false
	_command.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	_command.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	_command.gui_input.connect(_on_command_input)
	add_child(_command)

func setup(game_cfg: String) -> void:
	config = parse_config(game_cfg)
	max_history = maxi(1, config_int(config, "command max history"))
	var background := str(config.get("console background", ""))
	var tex: Texture2D = null
	if not config_bool(config, "console transparent") and background != "" and texture_loader.is_valid():
		tex = texture_loader.call(background.to_upper() + ".BMP")
	_background.texture = tex
	_background.visible = tex != null
	_style(_display, str(config.get("display font", "")))
	_style(_command, str(config.get("command font", "")))
	_command.add_theme_color_override("caret_color", config_color(config, "command caret color"))

func _style(control: Control, font_name: String) -> void:
	var st: Dictionary = font_for.call(font_name) if font_for.is_valid() else {}
	if st.is_empty():
		return
	control.add_theme_font_override("font", st.font)
	control.add_theme_font_size_override("font_size", int(st.size))
	control.add_theme_color_override("font_color", st.color)
	control.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST

func _line_height() -> float:
	var st: Dictionary = font_for.call(str(config.get("command font", ""))) if font_for.is_valid() else {}
	return float(st.get("height", 12)) if not st.is_empty() else 12.0

# Lays the console out for the screen size; `ui_scale` scales the 640x480 pixel sizes.
func layout(screen: Vector2, ui_scale := 1.0) -> void:
	var line := _line_height() * ui_scale
	var rect := console_rect(config, screen, line)
	var display_border := config_int(config, "display border") * ui_scale
	var command_border := config_int(config, "command border") * ui_scale
	rect.size.y = line * 2 + (display_border + command_border) * 2
	position = rect.position
	size = rect.size
	_display.position = Vector2(display_border, display_border)
	_display.size = Vector2(rect.size.x - display_border * 2, line)
	_command.position = Vector2(command_border, line + display_border * 2 + command_border - line * 0.25)
	_command.size = Vector2(rect.size.x - command_border * 2, line * 1.5)

func is_open() -> bool:
	return visible

func open() -> void:
	visible = true
	history_index = -1
	_command.grab_focus()

func close() -> void:
	if not visible:
		return
	visible = false
	_command.release_focus()
	closed.emit()

func toggle() -> void:
	if visible:
		close()
	else:
		open()

# FUN_004269db's key test: the console key with Ctrl+Shift and no Alt.
static func is_toggle_event(event: InputEvent) -> bool:
	var key := event as InputEventKey
	return key != null and key.pressed and not key.echo and key.physical_keycode == KEY_QUOTELEFT \
		and key.ctrl_pressed and key.shift_pressed and not key.alt_pressed

func _on_command_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed:
		return
	if key.shift_pressed or key.ctrl_pressed or key.alt_pressed:
		return   # FUN_00462f4e: modifiers -> plain edit-box handling
	match key.keycode:
		KEY_ENTER, KEY_KP_ENTER:
			if execute(_command.text):
				_command.clear()
				close()
			accept_event()
		KEY_ESCAPE:
			close()
			accept_event()
		KEY_UP, KEY_DOWN:
			var text := select_history(history_index + (1 if key.keycode == KEY_UP else -1))
			if text != "":
				_command.text = text
				_command.caret_column = text.length()
			accept_event()
