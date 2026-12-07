extends RefCounted
class_name GK3CursorHover

# GK3CursorHover — which mouse cursor the 3D scene shows under the mouse, from
# GK3.exe's per-frame scene hover:
# - FUN_00500b06: raycast at the mouse. Nothing hit -> the default cursor
#   (FUN_00476200(NULL) -> c_point) and the hover state (+0x88 last noun, +0x8c
#   toggle) is cleared. Otherwise the scene's custom class gets the hover first
#   (vtable +0x114: TE5 FUN_00446260, TE3 FUN_0045850e); if it handles it, the hover
#   state is cleared. Otherwise FUN_00500e7d; if that doesn't handle it, the
#   default cursor.
# - FUN_00500e7d: only objects with a valid noun count.
#   - A custom verb on the object (FUN_004da433; INSPECT becomes INSPECT_UNDO while
#     that object is inspected) shows the verb's VERBS.TXT cursor (FUN_00527855),
#     and the hover state is cleared.
#   - Otherwise an interactive object (FUN_004da33a) switches the cursor only when
#     the noun differs from the last one: c_zoom and c_zoom_2 alternate (+0x8c), so
#     neighbouring objects can be told apart. The same noun keeps the cursor.
#   - Anything else falls back to the default cursor (the hover state is cleared
#     then too).
# Cursor table at VA 0x6ee5ec: c_playaction x3, c_point, c_zoom, c_zoom_2, c_wait.

const DEFAULT := "C_POINT"
const WAIT := "C_WAIT"
const HIGHLIGHT := "C_ZOOM"
const HIGHLIGHT_2 := "C_ZOOM_2"

var last_noun := ""      # +0x88
var toggle := false      # +0x8c: the next highlight is c_zoom_2

func reset() -> void:
	last_noun = ""
	toggle = false

# One hover update. `object_name`: the object under the mouse ("" = nothing);
# `noun`: its noun if it's an interactive object with one; `custom_cursor`: what
# the scene's custom class wants ("" = not handled); `verb_cursor`: the VERBS.TXT
# cursor of the object's custom verb ("" = none). Returns the cursor to show, or
# "" to keep the current one.
func update(object_name: String, noun: String, custom_cursor := "", verb_cursor := "") -> String:
	if object_name == "" and noun == "":
		reset()
		return DEFAULT
	if custom_cursor != "":
		reset()
		return custom_cursor
	if noun == "":
		reset()
		return DEFAULT
	if verb_cursor != "":
		reset()
		return verb_cursor
	if noun.nocasecmp_to(last_noun) == 0:
		return ""
	last_noun = noun
	var cursor := HIGHLIGHT_2 if toggle else HIGHLIGHT
	toggle = not toggle
	return cursor

# FUN_004da433: an object's verb, with INSPECT shown as INSPECT_UNDO while that
# object is the one being inspected.
static func hover_verb(verb: String, object_noun: String, inspect_noun: String) -> String:
	if verb.to_upper() == "INSPECT" and inspect_noun != "" and object_noun.nocasecmp_to(inspect_noun) == 0:
		return "INSPECT_UNDO"
	return verb


# GK3.exe's wait cursor (cursor manager FUN_00474d0c: global 0x6feee4 = table
# entry 6, c_wait). A scoped guard (ctor FUN_00476d9f, dtor FUN_00476dea) wraps
# blocking work: scene changes (FUN_00520b49), restoring a save (FUN_0049a145),
# layer stack unwinds (FUN_004c474c / FUN_004c47de) and more. Begin (FUN_00475738)
# increments a count (+0x100) and shows c_wait on 0 -> 1; end (FUN_0047579c)
# decrements it and shows the normal cursor (+0x7c) on 1 -> 0. Setting the normal
# cursor during a wait (FUN_00475685) only stores it.
# Not ported: the "Auto Wait Delay" watchdog ([Cursor], default 750 ms). A timer
# on another thread, re-armed by every cursor update (FUN_004759d8), begins a wait
# when the main loop stalls (callback 0x47592c, timer 0).
class WaitStack:
	var count := 0
	var normal := ""

	# Each returns the cursor to apply now, or null to leave it as it is.
	func set_normal(cursor: String) -> Variant:
		normal = cursor
		return null if count > 0 else cursor

	func begin() -> Variant:
		count += 1
		return WAIT if count == 1 else null

	func end() -> Variant:
		if count <= 0:
			return null
		count -= 1
		return normal if count == 0 else null
